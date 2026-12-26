use std::collections::BTreeMap;

use orchard::{
    bundle::BundleVersion,
    note::{ExtractedNoteCommitment, Note, NoteVersion, Rho},
    note_encryption::{IronwoodDomain, IronwoodNoteEncryption},
    pczt::{Action, Bundle as ShieldedBundle},
    primitives::redpallas::VerificationKey,
    value::{NoteValue, ValueCommitTrapdoor, ValueCommitment},
    Anchor,
};
use pczt::{
    roles::{
        signer::Signer,
        verifier::{OrchardError, Verifier},
    },
    zip48::pq::verify_pq_policy,
    Pczt,
};
use transparent::{
    address::Script,
    bundle::pq::{bonsai::PublicKey, Format, Scheme},
};
use zcash_note_encryption::Domain;
use zcash_protocol::{
    consensus::{BranchId, NetworkConstants, Parameters},
    constants::{V7_TX_VERSION, V7_VERSION_GROUP_ID},
    TxId,
};

use crate::{
    chain::{Chain, Tip, Unread, TIP_LEAD_BLOCKS},
    keys::MemberKey,
    members::NextSet,
    payment::{
        self, Coin, Destination, PaidAs, Payee, PayeeAddress, PaymentError, Shape, Target,
        FINAL_SEQUENCE, MAX_CHANGE_COINS, MAX_PAYMENT_BYTES, WAITING_SEQUENCE,
    },
    rules::{is_not_too_far, leaves_full_delay, RuleBook, Rules, SEND_BLOCKS},
    spending::{period_total, that_count, CoinId, Ended, KnownTo, Left, Live, ThisPayment},
    vault::{cosigner_id, Vault},
};

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum Refusal {
    #[error("the payment is larger than 300,000 bytes")]
    TooLarge,
    #[error("the payment can't be read: {0}")]
    Unreadable(String),
    #[error("not a version 7 transaction")]
    WrongVersion,
    #[error("made for other network rules")]
    WrongBranch,
    #[error("made for another network")]
    WrongNetwork,
    #[error("this phone isn't a member of the vault")]
    NotAMember,
    #[error("the tip is too far from this phone's clock")]
    StaleTip,
    #[error("the payment can still be changed")]
    StillOpen,
    #[error("the payment carries data this app doesn't know")]
    UnknownData,
    #[error("the payment already carries signatures or a proof")]
    AlreadyAuthorized,
    #[error("the payment spends ordinary transparent coins")]
    ForeignInput,
    #[error("the payment has a Sapling or Orchard part")]
    ForeignPool,
    #[error("the payment spends nothing")]
    NoInputs,
    #[error("input {0} isn't this vault's coin")]
    ForeignCoin(usize),
    #[error("input {0} spends a coin this phone doesn't know")]
    UnknownCoin(usize),
    #[error("input {0} states another value than the coin has")]
    WrongCoinValue(usize),
    #[error("input {0} has another script than the vault's")]
    WrongScript(usize),
    #[error("input {0} names other keys than the members'")]
    WrongKeyOrigins(usize),
    #[error("the payment uses a coin twice")]
    CoinTwice,
    #[error("a payee can't be paid: {0}")]
    BadPayee(PaymentError),
    #[error("output {0} pays someone who isn't shown")]
    UnexpectedOutput(usize),
    #[error("post-quantum output {0} pays someone who isn't shown")]
    UnexpectedPqOutput(usize),
    #[error("shielded output {0} pays someone who isn't shown")]
    UnexpectedShieldedOutput(usize),
    #[error("{0} payees get nothing")]
    MissingPayees(usize),
    #[error("the change isn't split as it should be")]
    WrongChange,
    #[error("shielded action {0} spends a note")]
    ShieldedSpend(usize),
    #[error("shielded output {0} can't be opened by its payee")]
    ShieldedOutputUnreadable(usize),
    #[error("the shielded part isn't built as it should be")]
    WrongShieldedShape,
    #[error("shielded action {0} reuses another payment's padding")]
    ReusedPadding(usize),
    #[error("the shielded amounts don't add up")]
    WrongShieldedBalance,
    #[error("the fee is {actual}, not {expected}")]
    WrongFee { expected: u64, actual: u64 },
    #[error("the payment burns {0} zatoshis")]
    Burns(u64),
    #[error("an input switches the wait off")]
    WaitSwitchedOff,
    #[error("an input has an unknown sequence")]
    UnknownSequence,
    #[error("a wait without a start height")]
    WaitWithoutHeight,
    #[error("the payment is over the limit and doesn't wait")]
    MustWait,
    #[error("this payment never waits")]
    MustNotWait,
    #[error("the full delay is no longer ahead")]
    TooLateToSign,
    #[error("the wait is longer than the policy's")]
    WaitTooLong,
    #[error("the payment has expired")]
    Expired,
    #[error("the payment doesn't expire when it should")]
    WrongExpiry,
    #[error("the payment outlives the network upgrade at block {0}")]
    CrossesUpgrade(u32),
    #[error("another payment holds a coin: {0}")]
    CoinHeld(TxId),
    #[error("it can't replace {0}: they share no coin")]
    ReplacesNothing(TxId),
    #[error("{0} may still go out, and nothing here rules that out")]
    MaySendTwice(TxId),
    #[error("the cancel doesn't spend one coin of the payment")]
    CancelsNothing,
    #[error("coins may only go to the vault's current address")]
    NotTheCurrentAddress,
    #[error("the move leaves {0} coins behind")]
    LeavesCoins(usize),
    #[error("the move must be one payment")]
    NotOnePayment,
    #[error("the move must be one payment for each coin")]
    NotOneCoinEach,
    #[error("the vault's transactions are read up to block {} of {}", .0.read_to, .0.server_height)]
    StillReading(Unread),
    #[error("the vault's policy check failed: {0}")]
    Policy(String),
    #[error("the payment can't be signed: {0}")]
    Unsignable(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum RefusalKind {
    Over,
    CantJudge,
    DontApprove,
}

impl Refusal {
    pub fn says_nothing_about_the_record(&self) -> bool {
        matches!(
            self,
            Self::WrongBranch
                | Self::StaleTip
                | Self::StillReading(_)
                | Self::UnknownCoin(_)
                | Self::ReusedPadding(_)
                | Self::MustWait
                | Self::MustNotWait
                | Self::TooLateToSign
                | Self::WaitTooLong
                | Self::Expired
                | Self::WrongExpiry
                | Self::CrossesUpgrade(_)
                | Self::CoinHeld(_)
                | Self::ReplacesNothing(_)
                | Self::MaySendTwice(_)
        )
    }

    pub fn kind(&self) -> RefusalKind {
        match self {
            Self::MustWait
            | Self::MustNotWait
            | Self::TooLateToSign
            | Self::WaitTooLong
            | Self::Expired
            | Self::CoinHeld(_)
            | Self::ReplacesNothing(_)
            | Self::MaySendTwice(_)
            | Self::LeavesCoins(_)
            | Self::NotOnePayment
            | Self::NotOneCoinEach => RefusalKind::Over,
            Self::Unreadable(_)
            | Self::WrongVersion
            | Self::WrongBranch
            | Self::UnknownData
            | Self::NotAMember
            | Self::StaleTip
            | Self::StillReading(_)
            | Self::UnknownCoin(_)
            | Self::CrossesUpgrade(_)
            | Self::Policy(_) => RefusalKind::CantJudge,
            Self::TooLarge
            | Self::WrongNetwork
            | Self::StillOpen
            | Self::AlreadyAuthorized
            | Self::ForeignInput
            | Self::ForeignPool
            | Self::NoInputs
            | Self::ForeignCoin(_)
            | Self::WrongCoinValue(_)
            | Self::WrongScript(_)
            | Self::WrongKeyOrigins(_)
            | Self::CoinTwice
            | Self::BadPayee(_)
            | Self::UnexpectedOutput(_)
            | Self::UnexpectedPqOutput(_)
            | Self::UnexpectedShieldedOutput(_)
            | Self::MissingPayees(_)
            | Self::WrongChange
            | Self::ShieldedSpend(_)
            | Self::ShieldedOutputUnreadable(_)
            | Self::WrongShieldedShape
            | Self::ReusedPadding(_)
            | Self::WrongShieldedBalance
            | Self::WrongFee { .. }
            | Self::Burns(_)
            | Self::WaitSwitchedOff
            | Self::UnknownSequence
            | Self::WaitWithoutHeight
            | Self::WrongExpiry
            | Self::CancelsNothing
            | Self::NotTheCurrentAddress
            | Self::Unsignable(_) => RefusalKind::DontApprove,
        }
    }
}

#[derive(Clone, Debug)]
pub struct View<'a, P> {
    pub chain: &'a Chain<P>,
    pub tip: Tip,
    pub wait_from: u32,
    pub known_to: KnownTo,
    pub unread: Option<Unread>,
    pub now_secs: u64,
    pub vault: &'a Vault,
    pub current: &'a Vault,
    pub past: &'a [Vault],
    pub me: MemberKey,
    pub coins: &'a [Coin],
    pub received: &'a [Coin],
    pub nullifiers: &'a [[u8; 32]],
    pub rules: &'a RuleBook,
    pub left: &'a [Left],
    pub live: &'a [Live],
    pub ended: &'a [Ended],
    pub window: u32,
}

impl<P> View<'_, P> {
    fn ours(&self) -> Vec<&Vault> {
        self.past.iter().chain([self.vault, self.current]).collect()
    }

    fn rules_in_force(&self) -> Option<Rules> {
        self.rules.in_force(self.tip.height)
    }

    fn order_of(&self, id: &TxId) -> u64 {
        self.live
            .iter()
            .find(|payment| payment.id == *id)
            .map_or(u64::MAX, |payment| payment.order)
    }

    fn that_count(&self) -> Vec<Live> {
        that_count(self.live, self.received, self.wait_from, self.window)
    }

    fn holding(&self) -> Vec<Live> {
        self.that_count()
            .into_iter()
            .filter(|payment| payment.holds_for(&self.me.public_key, self.known_to))
            .collect()
    }
}

#[derive(Clone, Copy, Debug)]
pub enum Intent<'a> {
    Pay(&'a [Payee]),
    ToOurselves,
    FromOldAddress,
}

#[derive(Clone, Copy, Debug)]
enum Goal<'a> {
    Pay(&'a [Payee]),
    Home,
    Cancel(Cancels<'a>),
    Forward,
    Move(&'a NextSet),
}

#[derive(Clone, Copy, Debug)]
pub struct Cancels<'a> {
    pub coins: &'a [CoinId],
    pub values: &'a [u64],
    pub expiry: u32,
}

impl Cancels<'_> {
    fn coins_as_signed(&self) -> Vec<Coin> {
        self.coins
            .iter()
            .zip(self.values)
            .map(|(id, value)| Coin {
                id: *id,
                value: *value,
                height: 0,
            })
            .collect()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Wait {
    pub lock_height: u32,
}

#[derive(Clone, Debug)]
pub struct Checked {
    pczt: Pczt,
    id: TxId,
    vault: Vault,
    me: MemberKey,
    selections: Vec<(usize, PublicKey)>,
    pub coins: Vec<CoinId>,
    pub spent: u64,
    pub payees: Vec<Payee>,
    pub paid_as: Vec<PaidAs>,
    pub change: u64,
    pub fee: u64,
    pub outflow: u64,
    pub period_total: u64,
    pub wait: Option<Wait>,
    pub expiry: u32,
    pub replaces: Vec<TxId>,
}

impl Checked {
    pub fn id(&self) -> TxId {
        self.id
    }

    pub fn pczt(&self) -> &Pczt {
        &self.pczt
    }

    pub fn vault(&self) -> &Vault {
        &self.vault
    }

    pub fn me(&self) -> &MemberKey {
        &self.me
    }

    pub(crate) fn selections(&self) -> &[(usize, PublicKey)] {
        &self.selections
    }
}

#[derive(Clone, Debug)]
pub struct CheckedMove {
    pub payments: Vec<Checked>,
    pub left_behind: Vec<Coin>,
    pub gone: Vec<CoinId>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MoveTerms {
    pub seen_at: u32,
    pub is_whole: bool,
    pub one_coin_each: bool,
}

pub const DEEP_BLOCKS: u32 = crate::spending::REORG_MARGIN_BLOCKS;
pub const MOST_LEFT_PER_CENT: u64 = 1;

pub fn may_stay_behind(left: u64, moved: u64) -> bool {
    u128::from(left) * 100 <= u128::from(moved) * u128::from(MOST_LEFT_PER_CENT)
}

pub fn check<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczt: &[u8],
    intent: Intent<'_>,
    replaces: &[TxId],
) -> Result<Checked, Vec<Refusal>> {
    let goal = match intent {
        Intent::Pay(payees) => Goal::Pay(payees),
        Intent::ToOurselves => Goal::Home,
        Intent::FromOldAddress => Goal::Forward,
    };
    check_goal(view, pczt, goal, replaces)
}

pub fn check_cancel<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczt: &[u8],
    cancels: Cancels<'_>,
) -> Result<Checked, Vec<Refusal>> {
    let chain = view.chain.without_announcements();
    let coins = cancels.coins_as_signed();
    let whatever_the_height = View {
        chain: &chain,
        tip: Tip {
            height: cancels.expiry.saturating_sub(1),
            time_secs: view.now_secs,
        },
        coins: &coins,
        ..view.clone()
    };
    let checked = check_goal(&whatever_the_height, pczt, Goal::Cancel(cancels), &[])?;
    match checked.coins[..] {
        [coin] if cancels.coins.contains(&coin) => Ok(checked),
        _ => Err(vec![Refusal::CancelsNothing]),
    }
}

pub fn check_move<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczts: &[Vec<u8>],
    next: &NextSet,
    replaces: &[TxId],
    seen_at: u32,
) -> Result<CheckedMove, Vec<Refusal>> {
    let terms = MoveTerms {
        seen_at,
        is_whole: false,
        one_coin_each: false,
    };
    check_move_on(view, pczts, next, replaces, terms)
}

fn spent_coins_named<P>(view: &View<'_, P>, pczts: &[Vec<u8>]) -> Vec<Coin> {
    pczts
        .iter()
        .filter_map(|bytes| Pczt::parse(bytes).ok())
        .flat_map(|pczt| {
            pczt.transparent()
                .pq_inputs()
                .iter()
                .map(|input| CoinId {
                    txid: *input.prevout_txid(),
                    index: *input.prevout_index(),
                })
                .collect::<Vec<_>>()
        })
        .filter(|id| !view.coins.iter().any(|coin| coin.id == *id))
        .filter_map(|id| view.received.iter().find(|coin| coin.id == id).copied())
        .collect()
}

pub fn check_move_on<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczts: &[Vec<u8>],
    next: &NextSet,
    replaces: &[TxId],
    terms: MoveTerms,
) -> Result<CheckedMove, Vec<Refusal>> {
    if let Some(unread) = view.unread {
        return Err(vec![Refusal::StillReading(unread)]);
    }
    let seen_at = terms.seen_at;
    let mut refusals = Vec::new();
    if pczts.is_empty() && !view.tip.is_fresh(view.now_secs) {
        refusals.push(Refusal::StaleTip);
    }
    let mut payments: Vec<Checked> = Vec::new();
    let spent = match terms.is_whole {
        true => Vec::new(),
        false => spent_coins_named(view, pczts),
    };
    let known: Vec<Coin> = view.coins.iter().chain(&spent).copied().collect();
    let with_spent = View {
        chain: view.chain,
        tip: view.tip,
        wait_from: view.wait_from,
        known_to: view.known_to,
        unread: view.unread,
        now_secs: view.now_secs,
        vault: view.vault,
        current: view.current,
        past: view.past,
        me: view.me,
        coins: &known,
        received: view.received,
        nullifiers: view.nullifiers,
        rules: view.rules,
        left: view.left,
        live: view.live,
        ended: view.ended,
        window: view.window,
    };
    if terms.is_whole && pczts.len() > 1 {
        refusals.push(Refusal::NotOnePayment);
    }
    let coins_in =
        |bytes: &Vec<u8>| Pczt::parse(bytes).map_or(0, |pczt| pczt.transparent().pq_inputs().len());
    if terms.one_coin_each && pczts.iter().any(|pczt| coins_in(pczt) != 1) {
        refusals.push(Refusal::NotOneCoinEach);
    }
    for pczt in pczts {
        match check_goal(&with_spent, pczt, Goal::Move(next), &[]) {
            Ok(checked) => payments.push(checked),
            Err(found) => {
                for refusal in found {
                    if !refusals.contains(&refusal) {
                        refusals.push(refusal);
                    }
                }
            }
        }
    }
    let gone: Vec<CoinId> = spent.iter().map(|coin| coin.id).collect();
    let moved: Vec<CoinId> = payments
        .iter()
        .flat_map(|payment| payment.coins.iter().copied())
        .filter(|coin| !gone.contains(coin))
        .collect();
    if !refusals.is_empty() {
        return Err(refusals);
    }
    if has_repeats(&moved) {
        refusals.push(Refusal::CoinTwice);
    }
    let ids: Vec<TxId> = payments.iter().map(Checked::id).collect();
    held_coins(view, &ids, &moved, replaces, &mut refusals);
    for payment in view.that_count() {
        let wins_anyway =
            payment.can_be_mined(view.known_to) && payment.outruns_a_move(view.vault.required());
        let held = Refusal::CoinHeld(payment.id);
        let is_new = !ids.contains(&payment.id) && !refusals.contains(&held);
        if wins_anyway && is_new && payment.shares_a_coin(&moved) {
            refusals.push(held);
        }
    }
    let worth = payment::worth_moving(
        view.chain,
        view.vault,
        view.coins,
        view.tip.height.saturating_add(1),
    )
    .map_err(|error| vec![Refusal::BadPayee(error)])?;
    let kept = kept_from_a_move(view, &ids, replaces);
    let smallest_moved = view
        .coins
        .iter()
        .filter(|coin| moved.contains(&coin.id))
        .map(|coin| coin.value)
        .min()
        .unwrap_or(0);
    let is_full = moved.len() >= payment::MOST_MOVED_COINS;
    let forgotten = match terms.is_whole {
        false => worth
            .iter()
            .filter(|coin| coin.height <= seen_at && !moved.contains(&coin.id))
            .filter(|coin| !kept.contains(&coin.id))
            .filter(|coin| !(is_full && coin.value <= smallest_moved))
            .count(),
        true => {
            let left: Vec<&Coin> = worth
                .iter()
                .filter(|coin| !moved.contains(&coin.id))
                .filter(|coin| view.known_to.is_deep(coin.height))
                .collect();
            let left_sum = left
                .iter()
                .fold(0u64, |sum, coin| sum.saturating_add(coin.value));
            let moved_sum = view
                .coins
                .iter()
                .filter(|coin| moved.contains(&coin.id))
                .fold(0u64, |sum, coin| sum.saturating_add(coin.value));
            match may_stay_behind(left_sum, moved_sum) {
                true => 0,
                false => left.len(),
            }
        }
    };
    if moved.len() > payment::MOST_MOVED_COINS {
        refusals.push(Refusal::TooLarge);
    }
    if forgotten > 0 {
        refusals.push(Refusal::LeavesCoins(forgotten));
    }
    if !refusals.is_empty() {
        return Err(refusals);
    }
    for payment in &mut payments {
        payment.replaces = replaces.to_vec();
    }
    let left_behind = view
        .coins
        .iter()
        .filter(|coin| !moved.contains(&coin.id))
        .copied()
        .collect();
    Ok(CheckedMove {
        payments,
        left_behind,
        gone,
    })
}

pub fn kept_from_a_move<P>(view: &View<'_, P>, these: &[TxId], replaces: &[TxId]) -> Vec<CoinId> {
    view.that_count()
        .into_iter()
        .filter(|payment| payment.can_be_mined(view.known_to))
        .filter(|payment| !these.contains(&payment.id) && !replaces.contains(&payment.id))
        .filter(|payment| payment.outruns_a_move(view.vault.required()))
        .flat_map(|payment| payment.coins)
        .collect()
}

pub fn plan_move<P>(view: &View<'_, P>) -> (Vec<Coin>, Vec<Live>) {
    let required = view.vault.required();
    let kept: Vec<Live> = view
        .that_count()
        .into_iter()
        .filter(|payment| payment.can_be_mined(view.known_to))
        .filter(|payment| payment.outruns_a_move(required))
        .collect();
    let replaced: Vec<Live> = view
        .holding()
        .into_iter()
        .filter(|payment| !payment.outruns_a_move(required))
        .collect();
    let coins = view
        .coins
        .iter()
        .filter(|coin| !kept.iter().any(|payment| payment.coins.contains(&coin.id)))
        .copied()
        .collect();
    (coins, replaced)
}

fn has_repeats(coins: &[CoinId]) -> bool {
    coins
        .iter()
        .enumerate()
        .any(|(position, coin)| coins[..position].contains(coin))
}

fn held_coins<P>(
    view: &View<'_, P>,
    these: &[TxId],
    coins: &[CoinId],
    replaces: &[TxId],
    refusals: &mut Vec<Refusal>,
) {
    for payment in view.holding() {
        if !these.contains(&payment.id)
            && payment.shares_a_coin(coins)
            && !replaces.contains(&payment.id)
        {
            refusals.push(Refusal::CoinHeld(payment.id));
        }
    }
    for replaced in replaces {
        let shares = view
            .live
            .iter()
            .any(|payment| payment.id == *replaced && payment.shares_a_coin(coins));
        if !shares {
            refusals.push(Refusal::ReplacesNothing(*replaced));
        }
    }
}

fn may_send_twice<'a, P: Parameters>(
    view: &View<'a, P>,
    id: &TxId,
    coins: &[CoinId],
    payees: &[Payee],
) -> Vec<&'a Ended> {
    let addresses = payees.iter().map(|payee| payee.address.as_str());
    let payees = PayeeAddress::ids(view.chain.params(), addresses);
    view.ended
        .iter()
        .filter(|ended| ended.may_still_go_out && ended.id != *id)
        .filter(|ended| ended.pays_one_of(&payees))
        .filter(|ended| !ended.is_ruled_out_by(coins))
        .collect()
}

struct Transfers {
    targets: Vec<Target>,
    home: Vault,
}

struct Remaining<'a> {
    targets: Vec<&'a Target>,
}

impl Remaining<'_> {
    fn take(&mut self, matches: impl Fn(&Target) -> bool) -> bool {
        match self.targets.iter().position(|target| matches(target)) {
            Some(position) => {
                self.targets.remove(position);
                true
            }
            None => false,
        }
    }
}

fn check_goal<P: Parameters + Clone>(
    view: &View<'_, P>,
    bytes: &[u8],
    goal: Goal<'_>,
    replaces: &[TxId],
) -> Result<Checked, Vec<Refusal>> {
    let mut refusals = Vec::new();
    if bytes.len() > MAX_PAYMENT_BYTES {
        return Err(vec![Refusal::TooLarge]);
    }
    let unreadable = |reason: String| vec![Refusal::Unreadable(reason)];
    let mut pczt = Pczt::parse(bytes).map_err(|error| unreadable(format!("{error:?}")))?;
    pczt.resolve_fields()
        .map_err(|error| unreadable(format!("{error:?}")))?;

    let next_height = view.tip.height.saturating_add(1);
    let global = pczt.global();
    if (*global.tx_version(), *global.version_group_id()) != (V7_TX_VERSION, V7_VERSION_GROUP_ID) {
        return Err(vec![Refusal::WrongVersion]);
    }
    if BranchId::try_from(*global.consensus_branch_id()) != Ok(view.chain.branch_at(next_height))
        || !view.chain.supports_vaults_at(next_height)
    {
        return Err(vec![Refusal::WrongBranch]);
    }
    if *global.coin_type() != view.chain.network().coin_type()
        || view.vault.network() != view.chain.network()
    {
        return Err(vec![Refusal::WrongNetwork]);
    }
    if !view.vault.members().contains(&view.me) {
        return Err(vec![Refusal::NotAMember]);
    }
    let effects = pczt
        .clone()
        .into_effects()
        .map_err(|error| unreadable(format!("{error:?}")))?;
    let expiry = u32::from(effects.expiry_height());
    let lock_height = effects.lock_time();

    if !matches!(goal, Goal::Cancel(_) | Goal::Home) && !view.tip.is_fresh(view.now_secs) {
        refusals.push(Refusal::StaleTip);
    }
    if *global.tx_modifiable() != 0 {
        refusals.push(Refusal::StillOpen);
    }
    if carries_unknown_data(&pczt) {
        refusals.push(Refusal::UnknownData);
    }
    if carries_authorization(&pczt) {
        refusals.push(Refusal::AlreadyAuthorized);
    }
    if !pczt.transparent().inputs().is_empty() {
        refusals.push(Refusal::ForeignInput);
    }
    if !pczt.sapling().spends().is_empty()
        || !pczt.sapling().outputs().is_empty()
        || !pczt.orchard().actions().is_empty()
        || !has_our_empty_pools(view, &pczt)
    {
        refusals.push(Refusal::ForeignPool);
    }

    let (coins, spent) = check_inputs(view, &pczt, &mut refusals);
    let transfers = match expected_transfers(view, goal, expiry) {
        Ok(transfers) => transfers,
        Err(refusal) => {
            refusals.push(refusal);
            return Err(refusals);
        }
    };
    let mut remaining = Remaining {
        targets: transfers.targets.iter().collect(),
    };
    let change = check_outputs(&pczt, &transfers.home, &mut remaining, &mut refusals);
    check_shielded(&pczt, &mut remaining, &mut refusals);
    check_padding(view, &pczt, &mut refusals);
    if !remaining.targets.is_empty() {
        refusals.push(Refusal::MissingPayees(remaining.targets.len()));
    }

    let shape = Shape {
        vault: view.vault,
        inputs: coins.len(),
        targets: &transfers.targets,
        home_coins: change.len(),
    };
    let fee = u64::from(
        global
            .fee()
            .unwrap_or(zcash_protocol::value::Zatoshis::ZERO),
    );
    match shape.fee(view.chain.params(), next_height) {
        Ok(expected) if expected == fee => {}
        Ok(expected) => refusals.push(Refusal::WrongFee {
            expected,
            actual: fee,
        }),
        Err(error) => refusals.push(Refusal::Unsignable(error.to_string())),
    }
    let burned = u64::from(global.zip233_amount());
    if burned != 0 {
        refusals.push(Refusal::Burns(burned));
    }
    match shape.bytes() {
        Ok(size) if size <= MAX_PAYMENT_BYTES => {}
        _ => refusals.push(Refusal::TooLarge),
    }

    let id = pczt
        .txid()
        .map_err(|error| unreadable(format!("{error:?}")))?;
    let change_total = change
        .iter()
        .fold(0u64, |sum, value| sum.saturating_add(*value));
    let outflow = match goal {
        Goal::Pay(_) => spent.saturating_sub(change_total),
        Goal::Home | Goal::Cancel(_) | Goal::Forward | Goal::Move(_) => 0,
    };
    let counted = period_total(
        view.left,
        (&view.that_count(), view.ended),
        &ThisPayment {
            id,
            order: view.order_of(&id),
            coins: &coins,
            outflow,
        },
        &view.me.public_key,
        (view.tip.height, view.known_to),
        view.rules_in_force()
            .map(|rules| rules.period)
            .unwrap_or_default(),
    );
    let sequences: Vec<u32> = effects
        .transparent_bundle()
        .map(|bundle| {
            bundle
                .pq_inputs()
                .iter()
                .map(|input| input.sequence())
                .collect()
        })
        .unwrap_or_default();
    let wait = check_times(
        view,
        goal,
        lock_height,
        expiry,
        &sequences,
        counted,
        &mut refusals,
    );
    if !matches!(goal, Goal::Move(_) | Goal::Cancel(_)) {
        held_coins(view, &[id], &coins, replaces, &mut refusals);
    }
    if let Goal::Pay(payees) = goal {
        for ended in may_send_twice(view, &id, &coins, payees) {
            refusals.push(Refusal::MaySendTwice(ended.id));
        }
    }

    if !refusals.is_empty() {
        return Err(refusals);
    }
    let selections = check_signable(view, &pczt).map_err(|refusal| vec![refusal])?;
    Ok(Checked {
        pczt,
        id,
        vault: view.vault.clone(),
        me: view.me,
        selections,
        coins,
        spent,
        payees: match goal {
            Goal::Pay(payees) => payees.to_vec(),
            _ => Vec::new(),
        },
        paid_as: match goal {
            Goal::Pay(payees) => payees
                .iter()
                .filter_map(|payee| payment::paid_as(view.chain.params(), &payee.address))
                .collect(),
            _ => Vec::new(),
        },
        change: change_total,
        fee,
        outflow,
        period_total: counted,
        wait,
        expiry,
        replaces: replaces.to_vec(),
    })
}

fn carries_unknown_data(pczt: &Pczt) -> bool {
    let transparent = pczt.transparent();
    let shielded = pczt.ironwood().actions();
    !pczt.global().proprietary().is_empty()
        || transparent
            .pq_inputs()
            .iter()
            .any(|input| !input.proprietary().is_empty())
        || transparent
            .outputs()
            .iter()
            .any(|output| !output.proprietary().is_empty() || output.user_address().is_some())
        || transparent.pq_outputs().iter().any(|output| {
            !output.proprietary().is_empty()
                || output.user_address().is_some()
                || output.body().is_some()
                || !output.key_origins().is_empty()
        })
        || shielded.iter().any(|action| {
            !action.spend().proprietary().is_empty()
                || !action.output().proprietary().is_empty()
                || action.output().user_address().is_some()
        })
}

fn carries_authorization(pczt: &Pczt) -> bool {
    pczt.transparent()
        .pq_inputs()
        .iter()
        .any(|input| input.input_script().is_some() || !input.partial_signatures().is_empty())
        || pczt.ironwood().zkproof().is_some()
}

fn check_inputs<P>(
    view: &View<'_, P>,
    pczt: &Pczt,
    refusals: &mut Vec<Refusal>,
) -> (Vec<CoinId>, u64) {
    let commitment = *view.vault.commitment().as_bytes();
    let body = view.vault.body().to_body().0;
    let origins: Option<BTreeMap<_, _>> = view
        .vault
        .wire_origins()
        .ok()
        .map(|origins| origins.into_iter().collect());
    let mut coins = Vec::new();
    let mut spent = 0u64;
    for (position, input) in pczt.transparent().pq_inputs().iter().enumerate() {
        let id = CoinId {
            txid: *input.prevout_txid(),
            index: *input.prevout_index(),
        };
        spent = spent.saturating_add(*input.value());
        coins.push(id);
        let is_ours = *input.commitment() == commitment
            && *input.format() == Format::V0.to_byte()
            && *input.scheme() == Scheme::BONSAI.to_byte();
        if !is_ours {
            refusals.push(Refusal::ForeignCoin(position));
            continue;
        }
        match view.coins.iter().find(|coin| coin.id == id) {
            None => refusals.push(Refusal::UnknownCoin(position)),
            Some(coin) if coin.value != *input.value() => {
                refusals.push(Refusal::WrongCoinValue(position));
            }
            Some(_) => {}
        }
        if input.body().as_ref() != Some(&body) {
            refusals.push(Refusal::WrongScript(position));
        }
        let names_the_members = origins.as_ref().is_some_and(|origins| {
            origins.len() == input.key_origins().len()
                && origins.iter().all(|(key, expected)| {
                    input.key_origins().get(key).is_some_and(|origin| {
                        origin.seed_fingerprint() == expected.seed_fingerprint()
                            && origin.zip_number() == expected.zip_number()
                            && origin.path() == expected.path()
                            && origin.scheme() == expected.scheme()
                            && origin.mode() == expected.mode()
                    })
                })
        });
        if !names_the_members {
            refusals.push(Refusal::WrongKeyOrigins(position));
        }
    }
    if coins.is_empty() {
        refusals.push(Refusal::NoInputs);
    }
    if has_repeats(&coins) {
        refusals.push(Refusal::CoinTwice);
    }
    (coins, spent)
}

fn expected_transfers<P: Parameters + Clone>(
    view: &View<'_, P>,
    goal: Goal<'_>,
    expiry: u32,
) -> Result<Transfers, Refusal> {
    let home = match goal {
        Goal::Home | Goal::Cancel(_) | Goal::Pay(_) => view.vault,
        Goal::Forward => view.current,
        Goal::Move(next) => next.vault(),
    };
    let is_right_way = match goal {
        Goal::Pay(_) | Goal::Home | Goal::Cancel(_) => view.vault == view.current,
        Goal::Forward => home.set() > view.vault.set(),
        Goal::Move(_) => view.vault == view.current && home.set() > view.vault.set(),
    };
    if !is_right_way {
        return Err(Refusal::NotTheCurrentAddress);
    }
    let targets = match goal {
        Goal::Pay(payees) => {
            payment::read_payees(view.chain.params(), &view.ours(), payees, view.tip, expiry)
                .map_err(Refusal::BadPayee)?
        }
        _ => Vec::new(),
    };
    Ok(Transfers {
        targets,
        home: home.clone(),
    })
}

fn check_outputs(
    pczt: &Pczt,
    home: &Vault,
    remaining: &mut Remaining<'_>,
    refusals: &mut Vec<Refusal>,
) -> Vec<u64> {
    for (position, output) in pczt.transparent().outputs().iter().enumerate() {
        let expected = remaining.take(|target| match &target.destination {
            Destination::Transparent(address) => {
                Script::from(address.script()).0 .0 == *output.script_pubkey()
                    && target.amount == *output.value()
            }
            _ => false,
        });
        if !expected {
            refusals.push(Refusal::UnexpectedOutput(position));
        }
    }
    let home_commitment = *home.commitment().as_bytes();
    let mut change = Vec::new();
    for (position, output) in pczt.transparent().pq_outputs().iter().enumerate() {
        let is_known_kind = *output.format() == Format::V0.to_byte()
            && *output.scheme() == Scheme::BONSAI.to_byte();
        if is_known_kind && *output.commitment() == home_commitment {
            change.push(*output.value());
            continue;
        }
        let expected = is_known_kind
            && remaining.take(|target| match &target.destination {
                Destination::Pq(receiver) => {
                    receiver.commitment() == output.commitment() && target.amount == *output.value()
                }
                _ => false,
            });
        if !expected {
            refusals.push(Refusal::UnexpectedPqOutput(position));
        }
    }
    let total = change
        .iter()
        .fold(0u64, |sum, value| sum.saturating_add(*value));
    let mut sorted = change.clone();
    sorted.sort_by(|a, b| b.cmp(a));
    if change.len() > MAX_CHANGE_COINS || sorted != payment::split_change(total, change.len()) {
        refusals.push(Refusal::WrongChange);
    }
    change
}

fn check_shielded(pczt: &Pczt, remaining: &mut Remaining<'_>, refusals: &mut Vec<Refusal>) {
    let actions = pczt.ironwood().actions().len();
    let payees = remaining
        .targets
        .iter()
        .filter(|target| matches!(target.destination, Destination::Shielded(_)))
        .count();
    let version = BundleVersion::ironwood_v3();
    if actions == 0 {
        if *pczt.ironwood().value_sum() != (0, false) {
            refusals.push(Refusal::WrongShieldedBalance);
        }
        return;
    }
    let is_expected_shape = payees > 0
        && actions == payees.max(2)
        && Some(*pczt.ironwood().flags()) == version.default_flags().to_byte(version)
        && *pczt.ironwood().anchor() == Some(Anchor::empty_tree().to_bytes());
    if !is_expected_shape {
        refusals.push(Refusal::WrongShieldedShape);
    }
    let stated = *pczt.ironwood().value_sum();
    let outcome = Verifier::new(pczt.clone()).map(|verifier| {
        verifier.with_ironwood::<std::convert::Infallible, _>(|bundle| {
            check_actions(bundle, stated, remaining, refusals);
            Ok(())
        })
    });
    match outcome {
        Ok(Ok(_)) => {}
        Ok(Err(OrchardError::Custom(never))) => match never {},
        Ok(Err(error)) => refusals.push(Refusal::Unreadable(format!("{error:?}"))),
        Err(error) => refusals.push(Refusal::Unreadable(format!("{error:?}"))),
    }
}

fn check_actions(
    bundle: &ShieldedBundle,
    stated: (u64, bool),
    remaining: &mut Remaining<'_>,
    refusals: &mut Vec<Refusal>,
) {
    let can_be_finished = bundle.bsk().is_some()
        && bundle
            .actions()
            .iter()
            .all(|action| action.spend().witness().is_some());
    if !can_be_finished {
        refusals.push(Refusal::WrongShieldedShape);
    }
    let mut paid = 0u64;
    for (position, action) in bundle.actions().iter().enumerate() {
        if !is_empty_spend(action) {
            refusals.push(Refusal::ShieldedSpend(position));
        }
        if action.verify_cv_net().is_err() {
            refusals.push(Refusal::WrongShieldedBalance);
        }
        let Some(note) = output_note(action) else {
            refusals.push(Refusal::ShieldedOutputUnreadable(position));
            continue;
        };
        let value = note.value().inner();
        paid = paid.saturating_add(value);
        let is_padding = value == 0 && opens_with(action, note, [0; 512]);
        let known_payee = |target: &Target| {
            target.destination == Destination::Shielded(note.recipient()) && target.amount == value
        };
        let has_payee = remaining.targets.iter().any(|target| known_payee(target));
        let taken = remaining.take(|target| {
            known_payee(target) && opens_with(action, note, *target.memo.as_array())
        });
        if taken || (is_padding && !has_payee) {
            continue;
        }
        refusals.push(if has_payee {
            Refusal::ShieldedOutputUnreadable(position)
        } else {
            Refusal::UnexpectedShieldedOutput(position)
        });
    }
    let blinding: ValueCommitTrapdoor = bundle
        .actions()
        .iter()
        .filter_map(|action| action.rcv().as_ref())
        .sum();
    let nothing = NoteValue::from_raw(0) - NoteValue::from_raw(0);
    let expected = ValueCommitment::derive(nothing, blinding).to_bytes();
    let binding = bundle
        .bsk()
        .as_ref()
        .map(|key| <[u8; 32]>::from(&VerificationKey::from(key)));
    let is_readable =
        can_be_finished && bundle.actions().iter().all(|action| action.rcv().is_some());
    if is_readable && binding != Some(expected) {
        refusals.push(Refusal::WrongShieldedBalance);
    }
    if stated != (paid, paid != 0) {
        refusals.push(Refusal::WrongShieldedBalance);
    }
}

fn check_padding<P>(view: &View<'_, P>, pczt: &Pczt, refusals: &mut Vec<Refusal>) {
    let Ok(id) = pczt.txid() else {
        return;
    };
    let others = view.holding();
    let mut seen: Vec<[u8; 32]> = view.nullifiers.to_vec();
    seen.extend(
        others
            .iter()
            .filter(|payment| payment.id != id)
            .flat_map(|payment| payment.nullifiers.iter().copied()),
    );
    for (position, action) in pczt.ironwood().actions().iter().enumerate() {
        let nullifier = *action.spend().nullifier();
        if seen.contains(&nullifier) {
            refusals.push(Refusal::ReusedPadding(position));
        }
        seen.push(nullifier);
    }
}

fn has_our_empty_pools<P: Parameters + Clone>(view: &View<'_, P>, pczt: &Pczt) -> bool {
    payment::sample(view.chain, view.vault, view.tip)
        .is_ok_and(|ours| ours.sapling() == pczt.sapling() && ours.orchard() == pczt.orchard())
}

fn is_empty_spend(action: &Action) -> bool {
    let spend = action.spend();
    spend.value().map(|value| value.inner()) == Some(0)
        && spend.spend_auth_sig().is_some()
        && spend.verify_nullifier(None).is_ok()
        && spend.verify_rk(None).is_ok()
}

fn output_note(action: &Action) -> Option<Note> {
    let output = action.output();
    output.verify_note_commitment(action.spend()).ok()?;
    let rho = Rho::from_bytes(&action.spend().nullifier().to_bytes()).into_option()?;
    let note = Note::from_parts(
        (*output.recipient())?,
        (*output.value())?,
        rho,
        (*output.rseed())?,
        NoteVersion::V3,
    )
    .into_option()?;
    (ExtractedNoteCommitment::from(note.commitment()) == *output.cmx()).then_some(note)
}

fn opens_with(action: &Action, note: Note, memo: [u8; 512]) -> bool {
    let sent = action.output().encrypted_note();
    let expected = IronwoodNoteEncryption::new(None, note, memo);
    IronwoodDomain::epk_bytes(expected.epk()).0 == sent.epk_bytes
        && expected.encrypt_note_plaintext().0 == sent.enc_ciphertext.0
}

fn check_times<P: Parameters + Clone>(
    view: &View<'_, P>,
    goal: Goal<'_>,
    lock_height: u32,
    expiry: u32,
    sequences: &[u32],
    counted: u64,
    refusals: &mut Vec<Refusal>,
) -> Option<Wait> {
    let tip = view.tip.height;
    if let Some(upgrade) = view.chain.upgrade_within(tip.saturating_add(1), expiry) {
        refusals.push(Refusal::CrossesUpgrade(upgrade));
    }
    let known = |sequence: &u32| [FINAL_SEQUENCE, WAITING_SEQUENCE].contains(sequence);
    if !sequences.iter().all(known) {
        refusals.push(Refusal::UnknownSequence);
        return None;
    }
    let is_final = |sequence: &u32| *sequence == FINAL_SEQUENCE;
    if lock_height == 0 && sequences.iter().all(is_final) {
        if let Goal::Cancel(cancels) = goal {
            if expiry != cancels.expiry {
                refusals.push(Refusal::WrongExpiry);
            }
        } else if expiry <= tip {
            refusals.push(Refusal::Expired);
        } else if u64::from(expiry)
            > u64::from(view.wait_from) + u64::from(TIP_LEAD_BLOCKS) + u64::from(view.window)
        {
            refusals.push(Refusal::WrongExpiry);
        }
        let must_wait = match (goal, view.rules_in_force()) {
            (_, None) | (Goal::Home | Goal::Cancel(_) | Goal::Forward, _) => false,
            (Goal::Move(_), Some(_)) => true,
            (Goal::Pay(_), Some(rules)) => counted > rules.limit,
        };
        if must_wait {
            refusals.push(Refusal::MustWait);
        }
        return None;
    }
    if lock_height == 0 {
        refusals.push(Refusal::WaitWithoutHeight);
        return None;
    }
    if sequences.iter().any(is_final) {
        refusals.push(Refusal::WaitSwitchedOff);
        return None;
    }
    let rules = match (goal, view.rules_in_force()) {
        (Goal::Pay(_) | Goal::Move(_), Some(rules)) => rules,
        _ => {
            refusals.push(Refusal::MustNotWait);
            return None;
        }
    };
    if !leaves_full_delay(lock_height, view.wait_from, rules.delay) {
        refusals.push(Refusal::TooLateToSign);
    }
    if !is_not_too_far(lock_height, view.wait_from, rules.delay) {
        refusals.push(Refusal::WaitTooLong);
    }
    if u64::from(expiry) != u64::from(lock_height) + u64::from(SEND_BLOCKS) {
        refusals.push(Refusal::WrongExpiry);
    }
    Some(Wait { lock_height })
}

fn check_signable<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczt: &Pczt,
) -> Result<Vec<(usize, PublicKey)>, Refusal> {
    let own = cosigner_id(&view.me).map_err(|error| Refusal::Unsignable(error.to_string()))?;
    let verified = verify_pq_policy(pczt, view.chain.network(), view.vault.policy(), &own)
        .map_err(|error| Refusal::Policy(error.to_string()))?;
    let selections = verified.selections();
    if selections.len() != pczt.transparent().pq_inputs().len() {
        return Err(Refusal::Policy("an input isn't this vault's".into()));
    }
    let signer = Signer::new(pczt.clone(), view.chain.network())
        .map_err(|error| Refusal::Unsignable(format!("{error:?}")))?;
    if !pczt.ironwood().actions().is_empty() {
        let mut unsigned = None;
        Verifier::new(pczt.clone())
            .map_err(|error| Refusal::Unsignable(format!("{error:?}")))?
            .with_ironwood::<std::convert::Infallible, _>(|bundle| {
                unsigned = bundle
                    .actions()
                    .iter()
                    .enumerate()
                    .position(|(index, action)| {
                        let signed =
                            signer.ironwood_sighash(index).is_ok_and(|digest| {
                                action.spend().spend_auth_sig().as_ref().is_some_and(|sig| {
                                    action.spend().rk().verify(&digest, sig).is_ok()
                                })
                            });
                        !signed
                    });
                Ok(())
            })
            .map_err(|error| Refusal::Unsignable(format!("{error:?}")))?;
        if let Some(position) = unsigned {
            return Err(Refusal::ShieldedSpend(position));
        }
    }
    Ok(selections)
}
