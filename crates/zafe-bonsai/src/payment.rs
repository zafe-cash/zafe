use orchard::{Address as ShieldedAddress, Anchor};
use pczt::{
    roles::{creator::Creator, io_finalizer::IoFinalizer, updater::Updater},
    Pczt,
};
use rand_chacha::{rand_core::SeedableRng, ChaCha20Rng};
use rand_core::CryptoRng;
use serde::{Deserialize, Serialize};
use transparent::{
    address::TransparentAddress,
    builder::PqInputInfo,
    bundle::{pq, OutPoint, TxOut},
    pczt::{PqInput, PqKeyOrigin},
};
use zcash_address::unified::{PqP2shReceiver, PqScheme};
use zcash_keys::{
    address::{Address, TransparentReceiver},
    keys::transparent::pq::receiver_output,
};
use zcash_primitives::transaction::{
    builder::{BuildConfig, Builder, BundlePadding, PcztParts},
    fees::{
        transparent::{InputSize, InputView, OutputView, PQ_OUTPUT_DUST_THRESHOLD},
        zip317, FeeRule,
    },
    TxVersion,
};
use zcash_protocol::{
    consensus::{BlockHeight, NetworkConstants, Parameters},
    memo::MemoBytes,
    value::Zatoshis,
    TxId,
};

use crate::{
    chain::{Chain, Tip, BLOCKS_PER_HOUR},
    keys::MemberId,
    rules::{self, Delay, TimeError},
    spending::{CoinId, Ended, Holds, Live},
    vault::Vault,
};

pub const MAX_PAYMENT_BYTES: usize = 300_000;
pub const MAX_CHANGE_COINS: usize = 4;
pub const MOST_MOVED_COINS: usize = 64;
pub const FINAL_SEQUENCE: u32 = u32::MAX;
pub const WAITING_SEQUENCE: u32 = u32::MAX - 1;
pub const LEGACY_DUST: u64 = 54;

const SAMPLE_VALUE: u64 = 100_000_000;
const SEARCH_STEPS: usize = 100_000;
const CHANGE_WORTH_SPENDS: u64 = 10;
const MIN_SHIELDED_ACTIONS: usize = 2;
const SECS_PER_BLOCK: u64 = 3600 / BLOCKS_PER_HOUR as u64;
const FIXED_BYTES: usize = 300;
const PQ_OUTPUT_BYTES: usize = 42;
const SHIELDED_FIXED_BYTES: usize = 3_000;
const SHIELDED_ACTION_BYTES: usize = 3_160;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Coin {
    pub id: CoinId,
    pub value: u64,
    pub height: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Payee {
    pub address: String,
    pub amount: u64,
    pub memo: Option<MemoBytes>,
}

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum PaymentError {
    #[error("the payment has no coins")]
    NoCoins,
    #[error("a coin appears twice")]
    RepeatedCoin,
    #[error("payee {0}: the address can't be read or paid from a vault")]
    UnusableAddress(usize),
    #[error("payee {0}: the address expires before the payment does")]
    ExpiringAddress(usize),
    #[error("payee {0}: only shielded addresses take a memo")]
    MemoNotPossible(usize),
    #[error("payee {0}: the amount is too small")]
    AmountTooSmall(usize),
    #[error("payee {0}: this is the vault's own address")]
    PaysTheVault(usize),
    #[error("the coins are {short} zatoshis short")]
    NotEnough { short: u64 },
    #[error("{leftover} zatoshis are left over, too few for a change coin")]
    LeftoverTooSmall { leftover: u64 },
    #[error("no coin of {0} is left to replace it with")]
    NothingToReplace(TxId),
    #[error("the payment needs about {bytes} bytes; join coins first")]
    TooLarge { bytes: usize },
    #[error("payments from this vault aren't possible at this height")]
    NotYetPossible,
    #[error("an amount is out of range")]
    AmountOutOfRange,
    #[error(transparent)]
    Time(#[from] TimeError),
    #[error("{step}: {reason}")]
    Library { step: &'static str, reason: String },
}

pub(crate) fn library<E: std::fmt::Debug>(step: &'static str) -> impl FnOnce(E) -> PaymentError {
    move |error| PaymentError::Library {
        step,
        reason: format!("{error:?}"),
    }
}

const LEGACY_BEGINNING: usize = 2;
const BECH32_SEPARATOR: char = '1';

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PaidAs {
    Shielded,
    Public,
    PublicThoughShielded,
}

pub fn paid_as<P: Parameters>(params: &P, address: &str) -> Option<PaidAs> {
    match Address::decode(params, address)? {
        Address::Transparent(_) => Some(PaidAs::Public),
        Address::Unified(unified) => match (unified.orchard(), unified.transparent()) {
            (Some(_), _) => Some(PaidAs::Shielded),
            (None, Some(_)) if unified.sapling().is_some() => Some(PaidAs::PublicThoughShielded),
            (None, Some(_)) => Some(PaidAs::Public),
            (None, None) => None,
        },
        _ => None,
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum Destination {
    Transparent(TransparentAddress),
    Pq(PqP2shReceiver),
    Shielded(ShieldedAddress),
}

fn destination_of(address: &Address) -> Option<Destination> {
    match address {
        Address::Transparent(address) => Some(Destination::Transparent(*address)),
        Address::Unified(unified) => match (unified.orchard(), unified.transparent()) {
            (Some(address), _) => Some(Destination::Shielded(*address)),
            (None, Some(TransparentReceiver::PqP2sh(receiver)))
                if receiver.scheme() == PqScheme::BONSAI =>
            {
                Some(Destination::Pq(*receiver))
            }
            (None, Some(TransparentReceiver::Legacy(address))) => {
                Some(Destination::Transparent(*address))
            }
            _ => None,
        },
        _ => None,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct PayeeId([u8; 32]);

impl PayeeId {
    pub fn bytes(&self) -> [u8; 32] {
        self.0
    }

    fn of(paid: &Destination) -> Self {
        let mut hash = blake2b_simd::Params::new()
            .hash_length(32)
            .personal(b"ZafePayeeId_____")
            .to_state();
        match paid {
            Destination::Transparent(TransparentAddress::PublicKeyHash(key)) => {
                hash.update(&[0]).update(key)
            }
            Destination::Transparent(TransparentAddress::ScriptHash(script)) => {
                hash.update(&[1]).update(script)
            }
            Destination::Pq(receiver) => hash.update(&[2]).update(receiver.commitment()),
            Destination::Shielded(address) => {
                hash.update(&[3]).update(&address.to_raw_address_bytes())
            }
        };
        Self(hash.finalize().as_bytes().try_into().expect("32 bytes"))
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayeeAddress {
    pub text: String,
    pub shared_beginning: usize,
    pub payee: PayeeId,
}

impl PayeeAddress {
    pub fn ids<'a, P: Parameters>(
        params: &P,
        addresses: impl Iterator<Item = &'a str>,
    ) -> Vec<PayeeId> {
        addresses
            .filter_map(|address| Self::read(params, address))
            .map(|address| address.payee)
            .collect()
    }

    pub fn read<P: Parameters>(params: &P, address: &str) -> Option<Self> {
        let address = address.trim();
        let decoded = Address::decode(params, address)?;
        let payee = PayeeId::of(&destination_of(&decoded)?);
        let (text, shared_beginning) = match decoded {
            Address::Transparent(_) => (address.to_owned(), LEGACY_BEGINNING),
            _ => {
                let text = address.to_ascii_lowercase();
                let separator = text.rfind(BECH32_SEPARATOR)?;
                (text, separator + 1)
            }
        };
        Some(Self {
            text,
            shared_beginning,
            payee,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Target {
    pub destination: Destination,
    pub amount: u64,
    pub memo: MemoBytes,
}

pub(crate) fn read_payees<P: Parameters>(
    params: &P,
    ours: &[&Vault],
    payees: &[Payee],
    tip: Tip,
    expiry: u32,
) -> Result<Vec<Target>, PaymentError> {
    payees
        .iter()
        .enumerate()
        .map(|(position, payee)| read_payee(params, ours, payee, tip, expiry, position))
        .collect()
}

fn read_payee<P: Parameters>(
    params: &P,
    ours: &[&Vault],
    payee: &Payee,
    tip: Tip,
    expiry: u32,
    position: usize,
) -> Result<Target, PaymentError> {
    let decoded = Address::decode(params, &payee.address);
    match &decoded {
        Some(Address::Unified(unified)) => {
            let seconds = u64::from(expiry.saturating_sub(tip.height)) * SECS_PER_BLOCK;
            let expires_first = unified
                .expiry_height()
                .is_some_and(|height| u32::from(height) < expiry)
                || unified
                    .expiry_time()
                    .is_some_and(|time| time < tip.time_secs.saturating_add(seconds));
            if expires_first {
                return Err(PaymentError::ExpiringAddress(position));
            }
        }
        Some(_) => {}
        None => return Err(PaymentError::UnusableAddress(position)),
    }
    let destination = decoded
        .as_ref()
        .and_then(destination_of)
        .ok_or(PaymentError::UnusableAddress(position))?;
    let smallest = match destination {
        Destination::Transparent(_) => LEGACY_DUST,
        Destination::Pq(_) => u64::from(PQ_OUTPUT_DUST_THRESHOLD),
        Destination::Shielded(_) => 0,
    };
    if payee.amount < smallest {
        return Err(PaymentError::AmountTooSmall(position));
    }
    if ours
        .iter()
        .any(|vault| destination == Destination::Pq(vault.receiver()))
    {
        return Err(PaymentError::PaysTheVault(position));
    }
    if payee.memo.is_some() && !matches!(destination, Destination::Shielded(_)) {
        return Err(PaymentError::MemoNotPossible(position));
    }
    Ok(Target {
        destination,
        amount: payee.amount,
        memo: payee.memo.clone().unwrap_or_else(MemoBytes::empty),
    })
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Shape<'a> {
    pub vault: &'a Vault,
    pub inputs: usize,
    pub targets: &'a [Target],
    pub home_coins: usize,
}

impl Shape<'_> {
    pub fn shielded_actions(&self) -> usize {
        let shielded = self
            .targets
            .iter()
            .filter(|target| matches!(target.destination, Destination::Shielded(_)))
            .count();
        if shielded == 0 {
            0
        } else {
            shielded.max(MIN_SHIELDED_ACTIONS)
        }
    }

    fn output_sizes(&self) -> Vec<usize> {
        self.targets
            .iter()
            .filter_map(|target| match &target.destination {
                Destination::Transparent(address) => {
                    Some(TxOut::new(Zatoshis::ZERO, address.script().into()).serialized_size())
                }
                Destination::Pq(_) => Some(PQ_OUTPUT_BYTES),
                Destination::Shielded(_) => None,
            })
            .chain((0..self.home_coins).map(|_| PQ_OUTPUT_BYTES))
            .collect()
    }

    pub fn fee<P: Parameters>(&self, params: &P, height: u32) -> Result<u64, PaymentError> {
        let input = InputSize::Pq(input_bytes(self.vault)?);
        zip317::FeeRule::standard()
            .fee_required(
                params,
                BlockHeight::from_u32(height),
                (0..self.inputs).map(|_| input.clone()),
                self.output_sizes(),
                0,
                0,
                0,
                self.shielded_actions(),
            )
            .map(u64::from)
            .map_err(library("calculating the fee"))
    }

    pub fn bytes(&self) -> Result<usize, PaymentError> {
        let shielded = match self.shielded_actions() {
            0 => 0,
            actions => SHIELDED_FIXED_BYTES + actions * SHIELDED_ACTION_BYTES,
        };
        Ok(FIXED_BYTES
            + self.inputs * input_bytes(self.vault)?
            + self.output_sizes().iter().sum::<usize>()
            + shielded)
    }
}

fn input_info(vault: &Vault, coin: &Coin) -> Result<PqInputInfo<Zatoshis>, PaymentError> {
    PqInputInfo::from_parts(
        OutPoint::new(coin.id.txid, coin.id.index),
        pq::Output::new(
            zatoshis(coin.value)?,
            pq::Scheme::BONSAI,
            vault.commitment(),
        ),
        vault.body().to_body(),
    )
    .map_err(library("reading a coin"))
}

fn input_bytes(vault: &Vault) -> Result<usize, PaymentError> {
    let sample = Coin {
        id: CoinId {
            txid: [1; 32],
            index: 0,
        },
        value: 0,
        height: 0,
    };
    match input_info(vault, &sample)?.serialized_size(TxVersion::V7) {
        InputSize::Pq(bytes) => Ok(bytes),
        other => Err(library("sizing a coin")(other)),
    }
}

pub fn cost_of_spending_a_coin<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    height: u32,
) -> Result<u64, PaymentError> {
    Shape {
        vault,
        inputs: 1,
        targets: &[],
        home_coins: 1,
    }
    .fee(chain.params(), height)
}

pub(crate) fn zatoshis(value: u64) -> Result<Zatoshis, PaymentError> {
    Zatoshis::from_u64(value).map_err(|_| PaymentError::AmountOutOfRange)
}

pub(crate) fn sum(values: impl IntoIterator<Item = u64>) -> Result<u64, PaymentError> {
    values
        .into_iter()
        .try_fold(0u64, |total, value| total.checked_add(value))
        .filter(|total| Zatoshis::from_u64(*total).is_ok())
        .ok_or(PaymentError::AmountOutOfRange)
}

pub fn split_change(total: u64, coins: usize) -> Vec<u64> {
    let Some(count) = u64::try_from(coins).ok().filter(|count| *count > 0) else {
        return Vec::new();
    };
    (0..count)
        .map(|position| total / count + u64::from(position < total % count))
        .collect()
}

#[derive(Clone, Debug)]
pub(crate) struct Draft<'a> {
    pub from: &'a Vault,
    pub home: &'a Vault,
    pub coins: Vec<Coin>,
    pub targets: Vec<Target>,
    pub home_values: Vec<u64>,
    pub fee: u64,
    pub lock_height: Option<u32>,
    pub expiry: u32,
    pub height: u32,
}

#[derive(Clone, Debug)]
struct ExactFee(Zatoshis);

impl FeeRule for ExactFee {
    type Error = std::convert::Infallible;

    fn fee_required<P: Parameters>(
        &self,
        _: &P,
        _: BlockHeight,
        _: impl IntoIterator<Item = InputSize>,
        _: impl IntoIterator<Item = usize>,
        _: usize,
        _: usize,
        _: usize,
        _: usize,
    ) -> Result<Zatoshis, Self::Error> {
        Ok(self.0)
    }
}

pub(crate) fn configure<P: Parameters + Clone>(
    chain: &Chain<P>,
    draft: &Draft<'_>,
) -> Result<Builder<P, ()>, PaymentError> {
    let shielded = draft
        .targets
        .iter()
        .any(|target| matches!(target.destination, Destination::Shielded(_)));
    let mut builder = Builder::new(
        chain.params().clone(),
        BlockHeight::from_u32(draft.height),
        BuildConfig::Standard {
            sapling_anchor: None,
            orchard_anchor: None,
            ironwood_anchor: shielded.then(Anchor::empty_tree),
            orchard_padding: BundlePadding::DEFAULT,
            ironwood_padding: BundlePadding::DEFAULT,
        },
    )
    .with_expiry_height(BlockHeight::from_u32(draft.expiry));
    builder
        .propose_version::<std::convert::Infallible>(TxVersion::V7)
        .map_err(library("choosing the transaction version"))?;
    for coin in &draft.coins {
        builder.add_transparent_pq_input(input_info(draft.from, coin)?);
    }
    for target in &draft.targets {
        let amount = zatoshis(target.amount)?;
        match &target.destination {
            Destination::Transparent(address) => builder
                .add_transparent_output(address, amount)
                .map_err(library("adding a payee"))?,
            Destination::Pq(receiver) => {
                builder.add_transparent_pq_output(receiver_output(receiver, amount));
            }
            Destination::Shielded(address) => builder
                .add_ironwood_output::<std::convert::Infallible>(
                    None,
                    *address,
                    amount,
                    target.memo.clone(),
                )
                .map_err(library("adding a shielded payee"))?,
        }
    }
    for value in &draft.home_values {
        builder
            .add_transparent_pq_output(receiver_output(&draft.home.receiver(), zatoshis(*value)?));
    }
    Ok(builder)
}

pub(crate) fn assemble<P: Parameters + Clone>(
    builder: Builder<P, ()>,
    fee: u64,
    rng: &mut impl CryptoRng,
) -> Result<PcztParts<P>, PaymentError> {
    Ok(builder
        .build_for_pczt(rng, &ExactFee(zatoshis(fee)?))
        .map_err(library("building the payment"))?
        .pczt_parts)
}

pub(crate) fn hold_until<P: Parameters>(
    parts: &mut PcztParts<P>,
    lock_height: u32,
    sequence: u32,
) -> Result<(), PaymentError> {
    parts.lock_time = lock_height;
    let Some(bundle) = parts.transparent.as_mut() else {
        return Err(PaymentError::NoCoins);
    };
    for input in bundle.pq_inputs_mut() {
        *input = PqInput::parse(
            *input.prevout_txid(),
            *input.prevout_index(),
            Some(sequence),
            *input.required_time_lock_time(),
            *input.required_height_lock_time(),
            input.input_script().clone(),
            u64::from(*input.value()),
            input.format().to_byte(),
            input.scheme().to_byte(),
            *input.commitment().as_bytes(),
            input.body().clone(),
            input.partial_signatures().clone(),
            input.key_origins().clone(),
            input.proprietary().clone(),
        )
        .map_err(library("setting the wait"))?;
    }
    Ok(())
}

pub(crate) fn seal<P: Parameters>(
    parts: PcztParts<P>,
    from: &Vault,
    rng: &mut impl CryptoRng,
) -> Result<Pczt, PaymentError> {
    let origins = from
        .wire_origins()
        .map_err(library("naming the members' keys"))?;
    seal_naming(parts, &origins, from.network().coin_type(), rng)
}

pub(crate) fn seal_naming<P: Parameters>(
    parts: PcztParts<P>,
    origins: &[(MemberId, PqKeyOrigin)],
    coin_type: u32,
    rng: &mut impl CryptoRng,
) -> Result<Pczt, PaymentError> {
    let created = Creator::build_from_parts(parts).map_err(library("creating the payment"))?;
    let inputs = created.transparent().pq_inputs().len();
    let named = Updater::new(created)
        .map_err(library("checking the payment"))?
        .update_transparent_with(|mut updater| {
            (0..inputs).try_for_each(|position| {
                updater.update_pq_input_with(position, |mut input| {
                    origins
                        .iter()
                        .cloned()
                        .try_for_each(|(key, origin)| input.set_key_origin(key, origin, coin_type))
                })
            })
        })
        .map_err(library("naming the members' keys"))?
        .finish();
    IoFinalizer::new(named)
        .finalize_io(rng)
        .map_err(library("closing the payment"))
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Proposal {
    pub id: TxId,
    pub pczt: Vec<u8>,
    pub coins: Vec<CoinId>,
    pub fee: u64,
    pub change: Vec<u64>,
    pub lock_height: Option<u32>,
    pub expiry: u32,
}

pub(crate) fn finish_draft<P: Parameters + Clone>(
    chain: &Chain<P>,
    draft: &Draft<'_>,
    rng: &mut impl CryptoRng,
) -> Result<Pczt, PaymentError> {
    let mut parts = assemble(configure(chain, draft)?, draft.fee, rng)?;
    if let Some(lock_height) = draft.lock_height {
        hold_until(&mut parts, lock_height, WAITING_SEQUENCE)?;
    }
    seal(parts, draft.from, rng)
}

#[derive(Clone, Copy, Debug)]
pub struct Timing {
    pub tip: Tip,
    pub window: u32,
    pub delay: Option<Delay>,
}

impl Timing {
    fn heights<P: Parameters + Clone>(
        &self,
        chain: &Chain<P>,
    ) -> Result<(Option<u32>, u32), PaymentError> {
        if !chain.supports_vaults_at(self.tip.height.saturating_add(1)) {
            return Err(PaymentError::NotYetPossible);
        }
        Ok(match self.delay {
            None => (
                None,
                rules::expiry_without_wait(chain, self.tip.height, self.window)?,
            ),
            Some(delay) => {
                let waiting = rules::waiting(chain, self.tip.height, delay)?;
                (Some(waiting.lock_height), waiting.expiry)
            }
        })
    }
}

fn plan<'a, P: Parameters + Clone>(
    chain: &Chain<P>,
    from: &'a Vault,
    home: &'a Vault,
    coins: &[Coin],
    targets: Vec<Target>,
    timing: &Timing,
) -> Result<Draft<'a>, PaymentError> {
    plan_split(chain, from, home, coins, targets, timing, MAX_CHANGE_COINS)
}

fn plan_split<'a, P: Parameters + Clone>(
    chain: &Chain<P>,
    from: &'a Vault,
    home: &'a Vault,
    coins: &[Coin],
    targets: Vec<Target>,
    timing: &Timing,
    most_home_coins: usize,
) -> Result<Draft<'a>, PaymentError> {
    if coins.is_empty() {
        return Err(PaymentError::NoCoins);
    }
    let repeated = coins
        .iter()
        .enumerate()
        .any(|(position, coin)| coins[..position].iter().any(|other| other.id == coin.id));
    if repeated {
        return Err(PaymentError::RepeatedCoin);
    }
    let (lock_height, expiry) = timing.heights(chain)?;
    let height = timing.tip.height + 1;
    let total = sum(coins.iter().map(|coin| coin.value))?;
    let paid = sum(targets.iter().map(|target| target.amount))?;
    let worth_splitting =
        cost_of_spending_a_coin(chain, from, height)?.saturating_mul(CHANGE_WORTH_SPENDS);
    let fee_with = |home_coins| {
        Shape {
            vault: from,
            inputs: coins.len(),
            targets: &targets,
            home_coins,
        }
        .fee(chain.params(), height)
    };
    let mut chosen = None;
    for home_coins in (1..=most_home_coins).rev() {
        let fee = fee_with(home_coins)?;
        let Some(change) = total
            .checked_sub(paid)
            .and_then(|left| left.checked_sub(fee))
        else {
            continue;
        };
        let smallest = change / home_coins as u64;
        let enough = if home_coins == 1 {
            u64::from(PQ_OUTPUT_DUST_THRESHOLD)
        } else {
            worth_splitting
        };
        if smallest >= enough {
            chosen = Some((fee, split_change(change, home_coins)));
            break;
        }
    }
    let (fee, home_values) = match chosen {
        Some(chosen) => chosen,
        None => {
            let fee = fee_with(0)?;
            let needed = sum([paid, fee])?;
            if total < needed {
                return Err(PaymentError::NotEnough {
                    short: needed - total,
                });
            }
            if total > needed || targets.is_empty() {
                return Err(PaymentError::LeftoverTooSmall {
                    leftover: total - needed,
                });
            }
            (fee, Vec::new())
        }
    };
    let bytes = Shape {
        vault: from,
        inputs: coins.len(),
        targets: &targets,
        home_coins: home_values.len(),
    }
    .bytes()?;
    if bytes > MAX_PAYMENT_BYTES {
        return Err(PaymentError::TooLarge { bytes });
    }
    Ok(Draft {
        from,
        home,
        coins: coins.to_vec(),
        targets,
        home_values,
        fee,
        lock_height,
        expiry,
        height,
    })
}

pub(crate) fn sample<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    tip: Tip,
) -> Result<Pczt, PaymentError> {
    let coins = [Coin {
        id: CoinId {
            txid: [1; 32],
            index: 0,
        },
        value: SAMPLE_VALUE,
        height: tip.height,
    }];
    let height = tip.height.saturating_add(1);
    let shape = Shape {
        vault,
        inputs: 1,
        targets: &[],
        home_coins: 1,
    };
    let fee = shape.fee(chain.params(), height)?;
    let draft = Draft {
        from: vault,
        home: vault,
        coins: coins.to_vec(),
        targets: Vec::new(),
        home_values: vec![SAMPLE_VALUE.saturating_sub(fee)],
        fee,
        lock_height: None,
        expiry: height,
        height,
    };
    finish_draft(chain, &draft, &mut ChaCha20Rng::from_seed([0; 32]))
}

fn publish<P: Parameters + Clone>(
    chain: &Chain<P>,
    draft: Draft<'_>,
    rng: &mut impl CryptoRng,
) -> Result<Proposal, PaymentError> {
    let pczt = finish_draft(chain, &draft, rng)?;
    Ok(Proposal {
        id: pczt.txid().map_err(library("naming the payment"))?,
        pczt: pczt.serialize().map_err(library("writing the payment"))?,
        coins: draft.coins.iter().map(|coin| coin.id).collect(),
        fee: draft.fee,
        change: draft.home_values,
        lock_height: draft.lock_height,
        expiry: draft.expiry,
    })
}

pub fn propose_payment<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    past: &[Vault],
    coins: &[Coin],
    payees: &[Payee],
    timing: &Timing,
    rng: &mut impl CryptoRng,
) -> Result<Proposal, PaymentError> {
    if payees.is_empty() {
        return Err(PaymentError::NoCoins);
    }
    let (_, expiry) = timing.heights(chain)?;
    let ours: Vec<&Vault> = past.iter().chain([vault]).collect();
    let targets = read_payees(chain.params(), &ours, payees, timing.tip, expiry)?;
    publish(
        chain,
        plan(chain, vault, vault, coins, targets, timing)?,
        rng,
    )
}

pub fn propose_transfer<P: Parameters + Clone>(
    chain: &Chain<P>,
    from: &Vault,
    to: &Vault,
    coins: &[Coin],
    timing: &Timing,
    rng: &mut impl CryptoRng,
) -> Result<Proposal, PaymentError> {
    publish(
        chain,
        plan(chain, from, to, coins, Vec::new(), timing)?,
        rng,
    )
}

pub fn propose_cancel<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    cancelled: &[CoinId],
    coins: &[Coin],
    tip: Tip,
    window: u32,
    rng: &mut impl CryptoRng,
) -> Result<Proposal, PaymentError> {
    let coin = coins
        .iter()
        .filter(|coin| cancelled.contains(&coin.id))
        .max_by_key(|coin| coin.value)
        .ok_or(PaymentError::NoCoins)?;
    let timing = Timing {
        tip,
        window,
        delay: None,
    };
    let draft = plan_split(chain, vault, vault, &[*coin], Vec::new(), &timing, 1)?;
    publish(chain, draft, rng)
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Balance {
    pub total: u64,
    pub held: u64,
    pub available: u64,
}

pub fn balance<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    coins: &[Coin],
    holds: &Holds<'_>,
    height: u32,
) -> Result<Balance, PaymentError> {
    let free = holds.free(coins, &[]);
    let usable = worth_moving(chain, vault, &free, height.saturating_add(1))?;
    Ok(Balance {
        total: sum(coins.iter().map(|coin| coin.value))?,
        held: holds.held_by_the_vault(coins),
        available: sum(usable.iter().map(|coin| coin.value))?,
    })
}

pub fn coins_for_payment<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    coins: &[Coin],
    holds: &Holds<'_>,
    replaces: &[TxId],
    instead_of: &[Ended],
    payees: &[Payee],
    timing: &Timing,
) -> Result<Vec<Coin>, PaymentError> {
    let (_, expiry) = timing.heights(chain)?;
    let targets = read_payees(chain.params(), &[vault], payees, timing.tip, expiry)?;
    let mut free = holds.free(coins, replaces);
    free.sort_by(|a, b| b.value.cmp(&a.value).then(a.id.cmp(&b.id)));
    let is_replaced = |payment: &Live| {
        replaces.contains(&payment.id) || instead_of.iter().any(|other| other.id == payment.id)
    };
    let is_unclaimed = |coin: &Coin| {
        !holds.live.iter().any(|payment| {
            !is_replaced(payment)
                && payment.can_be_mined(holds.known_to)
                && payment.coins.contains(&coin.id)
        })
    };
    let chosen = one_coin_of_each(&free, holds.live, replaces, instead_of, is_unclaimed)?;
    free.retain(|coin| !chosen.iter().any(|other| other.id == coin.id));
    let free = worth_moving(chain, vault, &free, timing.tip.height.saturating_add(1))?;
    let unclaimed: Vec<Coin> = free
        .iter()
        .filter(|coin| is_unclaimed(coin))
        .copied()
        .collect();
    enough_coins(chain, vault, &chosen, unclaimed, &targets, timing)
        .or_else(|_| enough_coins(chain, vault, &chosen, free, &targets, timing))
}

fn enough_coins<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    fixed: &[Coin],
    free: Vec<Coin>,
    targets: &[Target],
    timing: &Timing,
) -> Result<Vec<Coin>, PaymentError> {
    let mut chosen = fixed.to_vec();
    if timing.delay.is_some() {
        if let Some(least) = holding_least(chain, vault, &chosen, &free, targets, timing)? {
            return Ok(least);
        }
    }
    let attempt =
        |coins: &[Coin]| plan(chain, vault, vault, coins, targets.to_vec(), timing).map(drop);
    let mut last = attempt(&chosen);
    let room = most_inputs(vault, targets)?.saturating_sub(chosen.len());
    for coin in free.iter().take(room) {
        if !needs_more(&last) {
            break;
        }
        chosen.push(*coin);
        last = attempt(&chosen);
    }
    let paid = sum(targets.iter().map(|target| target.amount))?;
    let all = sum(fixed.iter().chain(&free).map(|coin| coin.value))?;
    if free.len() > room && all > paid && needs_more(&last) {
        return Err(PaymentError::TooLarge {
            bytes: MAX_PAYMENT_BYTES,
        });
    }
    last.map(|()| chosen)
}

fn most_inputs(vault: &Vault, targets: &[Target]) -> Result<usize, PaymentError> {
    let shape = |inputs| Shape {
        vault,
        inputs,
        targets,
        home_coins: 0,
    };
    let mut inputs = 0;
    while shape(inputs + 1).bytes()? <= MAX_PAYMENT_BYTES {
        inputs += 1;
    }
    Ok(inputs)
}

fn needs_more(attempt: &Result<(), PaymentError>) -> bool {
    matches!(
        attempt,
        Err(PaymentError::NoCoins
            | PaymentError::NotEnough { .. }
            | PaymentError::LeftoverTooSmall { .. })
    )
}

fn one_coin_of_each(
    free: &[Coin],
    live: &[Live],
    replaces: &[TxId],
    instead_of: &[Ended],
    is_unclaimed: impl Fn(&Coin) -> bool,
) -> Result<Vec<Coin>, PaymentError> {
    let mut chosen: Vec<Coin> = Vec::new();
    let mut add_one_of =
        |id: TxId, rules_it_out: &dyn Fn(&CoinId) -> bool| -> Result<(), PaymentError> {
            if chosen.iter().any(|coin| rules_it_out(&coin.id)) {
                return Ok(());
            }
            let mut fitting = free.iter().filter(|coin| rules_it_out(&coin.id));
            let largest = fitting.clone().next();
            let coin = match replaces.contains(&id) {
                true => largest,
                false => fitting.find(|coin| is_unclaimed(coin)).or(largest),
            };
            chosen.push(*coin.ok_or(PaymentError::NothingToReplace(id))?);
            Ok(())
        };
    for id in replaces {
        let replaced = live
            .iter()
            .find(|payment| payment.id == *id)
            .ok_or(PaymentError::NothingToReplace(*id))?;
        add_one_of(*id, &|coin| replaced.coins.contains(coin))?;
    }
    for ended in instead_of {
        add_one_of(ended.id, &|coin| ended.is_ruled_out_by(&[*coin]))?;
    }
    Ok(chosen)
}

fn holding_least<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    fixed: &[Coin],
    free: &[Coin],
    targets: &[Target],
    timing: &Timing,
) -> Result<Option<Vec<Coin>>, PaymentError> {
    let height = timing.tip.height.saturating_add(1);
    let paid = sum(targets.iter().map(|target| target.amount))?;
    let mut needed = Vec::new();
    for inputs in 0..=fixed.len() + free.len() {
        let shape = Shape {
            vault,
            inputs,
            targets,
            home_coins: 1,
        };
        let largest = Shape {
            home_coins: MAX_CHANGE_COINS,
            ..shape
        };
        if largest.bytes()? > MAX_PAYMENT_BYTES {
            break;
        }
        needed.push(sum([
            paid,
            shape.fee(chain.params(), height)?,
            u64::from(PQ_OUTPUT_DUST_THRESHOLD),
        ])?);
    }
    let cost = cost_of_spending_a_coin(chain, vault, height)?;
    let worth: Vec<Coin> = free
        .iter()
        .filter(|coin| coin.value > cost)
        .copied()
        .collect();
    let mut search = LeastHeld {
        free: &worth,
        needed: &needed,
        best: None,
        steps: SEARCH_STEPS,
    };
    let start = sum(fixed.iter().map(|coin| coin.value))?;
    search.start_from_the_smallest_enough(fixed.len(), start);
    search.visit(0, &mut Vec::new(), fixed.len(), start);
    Ok(search.best.map(|(_, picked)| {
        fixed
            .iter()
            .copied()
            .chain(picked.into_iter().map(|position| worth[position]))
            .collect()
    }))
}

struct LeastHeld<'a> {
    free: &'a [Coin],
    needed: &'a [u64],
    best: Option<(u64, Vec<usize>)>,
    steps: usize,
}

impl LeastHeld<'_> {
    fn is_enough(&self, inputs: usize, total: u64) -> bool {
        inputs > 0
            && self
                .needed
                .get(inputs)
                .is_some_and(|needed| total >= *needed)
    }

    fn start_from_the_smallest_enough(&mut self, inputs: usize, total: u64) {
        self.best = (0..self.free.len())
            .rev()
            .find(|position| {
                self.is_enough(inputs + 1, total.saturating_add(self.free[*position].value))
            })
            .map(|position| {
                (
                    total.saturating_add(self.free[position].value),
                    vec![position],
                )
            });
    }

    fn visit(&mut self, from: usize, picked: &mut Vec<usize>, inputs: usize, total: u64) {
        if self.steps == 0 {
            return;
        }
        self.steps -= 1;
        if self.best.as_ref().is_some_and(|(least, _)| total >= *least) {
            return;
        }
        if self.is_enough(inputs, total) {
            self.best = Some((total, picked.clone()));
            return;
        }
        let room = self.needed.len().saturating_sub(inputs + 1);
        for position in from..self.free.len() {
            let reachable = self.free[position..]
                .iter()
                .take(room)
                .fold(total, |sum, coin| sum.saturating_add(coin.value));
            if !self
                .needed
                .get(inputs + 1)
                .is_some_and(|needed| reachable >= *needed)
            {
                return;
            }
            picked.push(position);
            self.visit(
                position + 1,
                picked,
                inputs + 1,
                total.saturating_add(self.free[position].value),
            );
            picked.pop();
        }
    }
}

pub fn worth_moving<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    coins: &[Coin],
    height: u32,
) -> Result<Vec<Coin>, PaymentError> {
    let cost = cost_of_spending_a_coin(chain, vault, height)?;
    let smallest = cost.saturating_add(u64::from(PQ_OUTPUT_DUST_THRESHOLD));
    Ok(coins
        .iter()
        .filter(|coin| coin.value >= smallest)
        .copied()
        .collect())
}

pub fn propose_move<P: Parameters + Clone>(
    chain: &Chain<P>,
    from: &Vault,
    to: &Vault,
    coins: &[Coin],
    timing: &Timing,
    rng: &mut impl CryptoRng,
) -> Result<Vec<Proposal>, PaymentError> {
    let mut moving = worth_moving(chain, from, coins, timing.tip.height.saturating_add(1))?;
    if moving.is_empty() {
        return Err(PaymentError::NoCoins);
    }
    moving.sort_by_key(|coin| (std::cmp::Reverse(coin.value), coin.id));
    moving.truncate(MOST_MOVED_COINS);
    moving
        .chunks(1)
        .map(|coins| {
            let draft = plan_split(chain, from, to, coins, Vec::new(), timing, 1)?;
            publish(chain, draft, rng)
        })
        .collect()
}

pub fn propose_in_batches<P: Parameters + Clone>(
    chain: &Chain<P>,
    from: &Vault,
    to: &Vault,
    coins: &[Coin],
    timing: &Timing,
    rng: &mut impl CryptoRng,
) -> Result<Vec<Proposal>, PaymentError> {
    let mut moving = worth_moving(chain, from, coins, timing.tip.height.saturating_add(1))?;
    if moving.is_empty() {
        return Err(PaymentError::NoCoins);
    }
    moving.sort_by_key(|coin| (std::cmp::Reverse(coin.value), coin.id));
    moving.truncate(MOST_MOVED_COINS);
    moving
        .chunks(most_coins_at_once(from)?)
        .map(|coins| propose_transfer(chain, from, to, coins, timing, rng))
        .collect()
}

pub fn propose_combined<P: Parameters + Clone>(
    chain: &Chain<P>,
    vault: &Vault,
    coins: &[Coin],
    timing: &Timing,
    rng: &mut impl CryptoRng,
) -> Result<Proposal, PaymentError> {
    let draft = plan_split(chain, vault, vault, coins, Vec::new(), timing, 1)?;
    publish(chain, draft, rng)
}

pub fn most_coins_at_once(vault: &Vault) -> Result<usize, PaymentError> {
    let shape = |inputs| Shape {
        vault,
        inputs,
        targets: &[],
        home_coins: MAX_CHANGE_COINS,
    };
    let mut batch = 1;
    while batch < MOST_MOVED_COINS && shape(batch + 1).bytes()? <= MAX_PAYMENT_BYTES {
        batch += 1;
    }
    Ok(batch)
}

pub fn propose_whole_move<P: Parameters + Clone>(
    chain: &Chain<P>,
    from: &Vault,
    to: &Vault,
    coins: &[Coin],
    timing: &Timing,
    rng: &mut impl CryptoRng,
) -> Result<Proposal, PaymentError> {
    let mut moving = worth_moving(chain, from, coins, timing.tip.height.saturating_add(1))?;
    if moving.is_empty() {
        return Err(PaymentError::NoCoins);
    }
    moving.sort_by_key(|coin| (std::cmp::Reverse(coin.value), coin.id));
    moving.truncate(most_coins_at_once(from)?);
    propose_transfer(chain, from, to, &moving, timing, rng)
}
