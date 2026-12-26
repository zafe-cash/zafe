use serde::{Deserialize, Serialize};
use transparent::{
    bundle::{
        pq::{self, verification::BonsaiSignatureChecker},
        OutPoint,
    },
    sighash::TransparentSigningContext,
};
use zcash_primitives::transaction::{
    sighash::{V7SighashData, V7SignatureContext},
    Transaction,
};
use zcash_protocol::{value::Zatoshis, TxId};

use crate::{
    payment::{zatoshis, Coin},
    spending::CoinId,
    vault::Vault,
};

#[derive(Debug)]
pub(crate) enum InputError {
    Digest(String),
    NotAuthorized(usize),
}

pub(crate) fn digest_of(
    digests: &V7SighashData,
    context: V7SignatureContext,
) -> Result<[u8; 32], InputError> {
    digests
        .signature_hash(&context)
        .map(|digest| *digest.as_ref())
        .map_err(|error| InputError::Digest(format!("{error:?}")))
}

pub(crate) fn output_of(vault: &Vault, value: u64) -> Option<pq::Output<Zatoshis>> {
    let value = zatoshis(value).ok()?;
    Some(pq::Output::new(
        value,
        pq::Scheme::BONSAI,
        vault.commitment(),
    ))
}

pub(crate) fn check_every_input(
    transaction: &Transaction,
    coins: Vec<(OutPoint, pq::Output<Zatoshis>)>,
) -> Result<V7SighashData, InputError> {
    let digests = V7SighashData::from_transaction(
        transaction,
        &(),
        &TransparentSigningContext::new(Vec::new(), coins.clone()),
    )
    .map_err(|error| InputError::Digest(format!("{error:?}")))?;
    let inputs = transaction
        .transparent_bundle()
        .map(|bundle| bundle.pq_inputs())
        .unwrap_or_default();
    if inputs.len() != coins.len() {
        return Err(InputError::Digest("not one coin for each input".into()));
    }
    for (index, (input, (_, coin))) in inputs.iter().zip(&coins).enumerate() {
        let checker = BonsaiSignatureChecker::new(
            digest_of(&digests, V7SignatureContext::Pq { index })?,
            transaction.lock_time(),
            input.sequence(),
        );
        coin.verify_spend(input.script_sig(), &checker)
            .map_err(|_| InputError::NotAuthorized(index))?;
    }
    Ok(digests)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum NotProven {
    NotSigned,
    CantTell,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct SignedCoin {
    vault: usize,
    id: CoinId,
    value: u64,
}

impl SignedCoin {
    fn is(&self, (vault, coin): &(usize, Coin)) -> bool {
        (self.vault, self.id, self.value) == (*vault, coin.id, coin.value)
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) enum Verdict {
    SpendsNothingOfOurs,
    Signed(Vec<SignedCoin>),
    NotProven(NotProven),
}

impl Verdict {
    pub(crate) fn on(
        transaction: &Transaction,
        vaults: &[&Vault],
        known: impl Fn(&CoinId) -> Option<(usize, u64)>,
    ) -> Self {
        let Some(bundle) = transaction.transparent_bundle() else {
            return Self::SpendsNothingOfOurs;
        };
        let mut signed = Vec::new();
        let mut coins = Vec::new();
        for input in bundle.pq_inputs() {
            let prevout = input.prevout();
            let id = CoinId {
                txid: *prevout.hash(),
                index: prevout.n(),
            };
            let Some((vault, value)) = known(&id) else {
                continue;
            };
            let Some(output) = vaults.get(vault).and_then(|vault| output_of(vault, value)) else {
                return Self::NotProven(NotProven::CantTell);
            };
            signed.push(SignedCoin { vault, id, value });
            coins.push((OutPoint::new(*prevout.hash(), prevout.n()), output));
        }
        if signed.is_empty() {
            return Self::SpendsNothingOfOurs;
        }
        let has_other_coins = coins.len() != bundle.pq_inputs().len() || !bundle.vin().is_empty();
        if has_other_coins {
            return Self::NotProven(NotProven::CantTell);
        }
        match check_every_input(transaction, coins) {
            Ok(_) => Self::Signed(signed),
            Err(InputError::NotAuthorized(_)) => Self::NotProven(NotProven::NotSigned),
            Err(InputError::Digest(_)) => Self::NotProven(NotProven::CantTell),
        }
    }

    pub(crate) fn proves(
        &self,
        by: TxId,
        coins: &[(usize, Coin)],
    ) -> Result<ProvenSpend, NotProven> {
        let is_proven = match self {
            Self::NotProven(why) => return Err(*why),
            Self::SpendsNothingOfOurs => coins.is_empty(),
            Self::Signed(signed) => {
                signed.len() == coins.len()
                    && signed
                        .iter()
                        .zip(coins)
                        .all(|(signed, coin)| signed.is(coin))
            }
        };
        is_proven
            .then(|| ProvenSpend {
                by,
                coins: coins.iter().map(|(_, coin)| *coin).collect(),
            })
            .ok_or(NotProven::CantTell)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProvenSpend {
    by: TxId,
    coins: Vec<Coin>,
}

impl ProvenSpend {
    pub fn by(&self) -> TxId {
        self.by
    }

    pub fn coins(&self) -> &[Coin] {
        &self.coins
    }

    pub fn is_empty(&self) -> bool {
        self.coins.is_empty()
    }

    pub fn total(&self) -> u64 {
        self.coins
            .iter()
            .fold(0, |sum, coin| sum.saturating_add(coin.value))
    }
}
