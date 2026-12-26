use std::{
    cmp::Reverse,
    collections::{BTreeMap, BTreeSet},
    fmt,
    sync::{Arc, Mutex, OnceLock, PoisonError},
    time::{Duration, Instant},
};

use rand::{CryptoRng, RngCore};
use zafe_bonsai::{
    approve::{
        approve, approve_cancel, approve_with_cancel, finish, Approval, ApprovalError, ProofKeys,
    },
    chain::{Tip, BLOCKS_PER_DAY, BLOCKS_PER_HOUR},
    check::{check, check_cancel, Cancels, Checked, Intent, Refusal, View},
    keys::{KeyError, MemberKey, MemberSeed},
    payment::{
        self, paid_as, Balance, Coin, PaidAs, Payee, PayeeAddress, PayeeId, PaymentError, Proposal,
        Timing,
    },
    rules::{Delay, PolicyChange, PolicyRefusal, RuleBook, Rules, TimeError, SEND_BLOCKS},
    spending::{
        period_total, CoinId, Ended, Holds, KnownTo, Left, Live, ThisPayment, REORG_MARGIN_BLOCKS,
    },
    vault::Vault,
    Pczt, TxId,
};
use zafe_proto::{Chain, Identity, MailboxId};
use zcash_protocol::memo::MemoBytes;

use crate::{
    chain_access::{
        chain_from_copy, read_chain, unreachable, ChainError, ChainServer, ChainView, Clock,
        NotSentBecause, ReadyPayment, SendError, VaultFiles,
    },
    changes::{ChangeStatus, DeclineAnswer, InTheWay},
    contact::keep_in_touch,
    join::RoomMail,
    member_keys::member_seed,
    network::ZafeNetwork,
    node::{self, NodeError, VaultMaterial},
    overview::Overview,
    reading::{Asked, OwnKey, Past, Reading, Viewer},
    relay_client::{RelayClient, RelayClientError},
    second_server::{operator_of, SecondWord, SecondWords},
    vault::{
        LoggedPayment, PayeeTerms, PolicyChangeTerms, Purpose, ReadyCancel, RecordId,
        VaultDescriptor, VaultEvent, VaultState,
    },
    zrng::zrng,
};

const REPEATS: u32 = 20;
pub const KEEP_SENT_BLOCKS: u32 = BLOCKS_PER_DAY;
const EARLIER_LOG_RETRY: Duration = Duration::from_secs(60);
const MOST_RIVALS: usize = 8;
const MOST_REPLACED: usize = 8;
const PLANS: usize = 3;

#[derive(Debug, thiserror::Error)]
pub enum PayError {
    #[error(transparent)]
    Node(#[from] NodeError),
    #[error(transparent)]
    Chain(#[from] ChainError),
    #[error(transparent)]
    Payment(#[from] PaymentError),
    #[error("this phone refuses the payment: {}", list(.0))]
    Refused(Vec<Refusal>),
    #[error(transparent)]
    Approval(#[from] ApprovalError),
    #[error(transparent)]
    Policy(#[from] PolicyRefusal),
    #[error(transparent)]
    Time(#[from] TimeError),
    #[error(transparent)]
    Key(#[from] KeyError),
    #[error("the vault's keys: {0}")]
    BadVault(String),
    #[error("no such payment")]
    UnknownPayment,
    #[error("no such change of the spending policy")]
    UnknownPolicyChange,
    #[error("this phone already approved it")]
    AlreadyApproved,
    #[error("its proposer took the payment back")]
    TakenBack,
    #[error("the payment is over: {0:?}")]
    Over(PaymentStatus),
    #[error("the server's block height doesn't fit the clock: try another server or wait")]
    OffTheClock,
    #[error("a memo has at most 512 bytes")]
    MemoTooLong,
    #[error("back up this member first: the vault's address is shown after that")]
    BackupFirst,
    #[error("no such change of members")]
    UnknownChange,
    #[error("the change of members: {0}")]
    Change(String),
    #[error("the new members haven't all joined yet")]
    NotFormed,
    #[error("the change was taken back")]
    ChangeTakenBack,
    #[error("compare the safety words with {} first", hex::encode(&.0[..4]))]
    WordsNotConfirmed([u8; 32]),
    #[error("the safety words don't match: don't approve, and ask the proposer to start again")]
    WordsDiffer,
    #[error("the new member {} isn't the one this phone compared words with", hex::encode(&.0[..4]))]
    NotThePersonCompared([u8; 32]),
    #[error("{ready} of the new members are ready; it takes {needed}, and everyone who joins")]
    NotReady { ready: usize, needed: usize },
    #[error("save the new vault on this phone and back it up first")]
    SaveFirst,
    #[error("this member doesn't stay in the vault")]
    NotStaying,
    #[error("the spending policy changed or is about to: propose the change of members again")]
    PolicyChanged,
    #[error("a change of the spending policy is on its way: wait until it is in force")]
    PolicyChangePending,
    #[error("the vault is changing members: wait until that is done or called off")]
    MembersChanging,
    #[error("payments that can still go out would leave money the remaining members can't move")]
    PaymentsInTheWay(InTheWay),
    #[error("this member proposed as many changes of this vault as one member may")]
    TooManyProposals,
    #[error("{now} zatoshis at old addresses would be out of reach after this change")]
    StuckAtOldAddresses { now: u64 },
    #[error("the vault moved to its new members")]
    Moved,
    #[error("this payment is part of a change of members")]
    PartOfAChange,
    #[error("the move doesn't fit one log entry")]
    TooManyCoins,
    #[error("the log key for the new members isn't the one in the log: ask the proposer")]
    WrongLogKey,
    #[error("nothing is left at an old address")]
    NoLateCoins,
    #[error("too few current members hold the old keys to move what is at the old address")]
    TooFewOldKeys,
    #[error("the vault has new members and a new server: ask one of them for the vault")]
    AskAMember,
    #[error("a payment is still being cancelled: finish that first")]
    CancelFirst(TxId),
    #[error("{payment} pays the same address and may still go out until block {until}")]
    MaySendTwice { payment: TxId, until: u32 },
    #[error("the payment would go out on other terms than shown: look again")]
    QuoteChanged,
    #[error("the vault's log can't be read: {0}")]
    NoLog(String),
}

fn list(refusals: &[Refusal]) -> String {
    let texts: Vec<String> = refusals.iter().map(ToString::to_string).collect();
    texts.join("; ")
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PaymentStatus {
    Open,
    TakenBack,
    Declined,
    Cancelled,
    Waiting { sends_at: u32 },
    Approved,
    Mined { height: u32 },
    CoinsSpentElsewhere { height: u32 },
    NotApprovedInTime,
    Expired,
    CantTellYet,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SendResult {
    Accepted,
    Refused(NotSent),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NotSent {
    pub because: NotSentBecause,
    pub said: Option<String>,
}

impl fmt::Display for NotSent {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match &self.said {
            Some(said) => write!(f, "the network refused the transaction: {said}"),
            None => f.write_str("no Zcash server has taken it yet"),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tried {
    pub payment: TxId,
    pub result: SendResult,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TermsBefore {
    pub fee: u64,
    pub change: u64,
    pub is_public: bool,
    pub waits: bool,
    pub is_approved: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Shown {
    pub fee: u64,
    pub sends_at: Option<u32>,
    pub replaces: Vec<TxId>,
}

impl Shown {
    fn still_describes(&self, now: &Checked, replaces: &[TxId]) -> bool {
        let same_wait = match (self.sends_at, now.wait) {
            (None, None) => true,
            (Some(shown), Some(wait)) => shown.abs_diff(wait.lock_height) <= BLOCKS_PER_HOUR,
            _ => false,
        };
        let same_replaced = self.replaces.len() == replaces.len()
            && replaces.iter().all(|id| self.replaces.contains(id));
        now.fee <= self.fee && same_wait && same_replaced
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ProposedAgain {
    pub id: TxId,
    pub author: [u8; 32],
    pub i_approved: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Cancelled {
    TakenBack,
    Asked {
        missing: usize,
        refused: Option<NotSent>,
    },
    Replaced(TxId),
}

#[derive(Clone, Copy)]
pub(crate) enum StillFine<'a> {
    Always,
    Approving(&'a TxId),
    Backing(&'a RecordId, &'a [TxId]),
    New(&'a VaultEvent),
    Moving(&'a crate::changes::Moving),
    Forming(&'a VaultEvent, &'a [u8; 32]),
}

pub(crate) struct WayOut {
    pub id: TxId,
    record: RecordId,
    replaces: Vec<TxId>,
}

#[derive(Default)]
struct Judged {
    cancels: Mutex<BTreeMap<RecordId, bool>>,
    records: Mutex<BTreeMap<RecordId, bool>>,
}

fn once(
    judged: &Mutex<BTreeMap<RecordId, bool>>,
    record: RecordId,
    judge: impl FnOnce() -> bool,
) -> bool {
    let mut judged = judged.lock().expect("not poisoned");
    *judged.entry(record).or_insert_with(judge)
}

pub(crate) struct Facts {
    pub(crate) network: ZafeNetwork,
    pub(crate) vaults: Vec<Vault>,
    pub(crate) current: usize,
    pub(crate) view: ChainView,
    pub(crate) now_secs: u64,
    pub(crate) window: u32,
    pub(crate) seen_at: BTreeMap<[u8; 32], u32>,
    pub(crate) moves_seen: BTreeMap<[u8; 32], u32>,
    pub(crate) approved_before: Vec<Left>,
    ended_before: Vec<Ended>,
    second_words: SecondWords,
    viewer: Option<Viewer>,
    judged: Judged,
}

impl Facts {
    pub(crate) fn vault(&self) -> &Vault {
        &self.vaults[self.current]
    }

    pub(crate) fn coins(&self) -> Vec<Coin> {
        self.view.history.coins_of(self.current)
    }

    fn past(&self) -> Vec<Vault> {
        self.others(self.current)
    }

    fn others(&self, spends: usize) -> Vec<Vault> {
        self.vaults
            .iter()
            .enumerate()
            .filter(|(position, _)| *position != self.current && *position != spends)
            .map(|(_, vault)| vault.clone())
            .collect()
    }

    pub(crate) fn height(&self) -> u32 {
        self.view.tip.height
    }

    pub(crate) fn wait_from(&self) -> u32 {
        self.view.wait_from
    }

    pub(crate) fn known_to(&self) -> KnownTo {
        self.view.known_to()
    }

    pub(crate) fn is_deep(&self, height: u32) -> bool {
        self.known_to().is_deep(height)
    }

    pub(crate) fn has_read_everything(&self) -> Result<(), PayError> {
        if self.view.is_a_copy {
            return Err(ChainError::from(unreachable("the Zcash server doesn't answer")).into());
        }
        match self.view.unread() {
            Some(unread) => Err(ChainError::from(unread).into()),
            None => Ok(()),
        }
    }

    pub(crate) fn is_live(&self, live: &Live) -> bool {
        let history = &self.view.history;
        live.can_be_mined(self.known_to())
            && history.mined_at(&live.id).is_none()
            && !history
                .spent_elsewhere(&live.id, &live.coins)
                .is_some_and(|height| self.is_deep(height))
    }

    pub(crate) fn is_possible(&self, live: &Live) -> bool {
        live.is_possible(&self.view.history.received, self.wait_from(), self.window)
    }

    pub(crate) fn seen_by(self, viewer: Viewer) -> Self {
        Self {
            viewer: Some(viewer),
            ..self
        }
    }

    fn is_approved_here(&self, payment: &LoggedPayment) -> bool {
        let is_mine = |me: MemberKey| payment.live.approvers.contains(&me.public_key);
        self.viewer
            .is_some_and(|viewer| viewer.key_in(&payment.vault).is_ok_and(is_mine))
    }

    pub(crate) fn stands(&self, payment: &LoggedPayment) -> bool {
        payment.is_fully_approved() || self.is_approved_here(payment)
    }

    pub(crate) fn still_counts(&self, payment: &LoggedPayment) -> bool {
        self.stands(payment) || self.is_possible(&payment.live)
    }

    pub(crate) fn may_have_run_out(&self, payment: &LoggedPayment) -> bool {
        let live = &payment.live;
        let history = &self.view.history;
        matches!(payment.purpose, Purpose::Pay(_))
            && !live.approvers.is_empty()
            && self.height() >= live.expiry
            && self.view.surely_reached <= live.expiry.saturating_add(REORG_MARGIN_BLOCKS)
            && history.mined_at(&live.id).is_none()
            && history.spent_elsewhere(&live.id, &live.coins).is_none()
    }

    pub(crate) fn left(&self) -> Vec<Left> {
        let mut left = self.view.history.left(self.window);
        left.extend(&self.approved_before);
        left
    }

    pub(crate) fn second_word(&self, id: &TxId) -> Option<&SecondWord> {
        self.second_words
            .get(id.as_ref())
            .filter(|word| operator_of(&word.server) != operator_of(&self.view.server))
    }

    pub(crate) fn is_confirmed(&self, id: &TxId) -> bool {
        self.second_word(id).is_some_and(|word| word.is_final)
    }

    pub(crate) fn ended(&self, state: &VaultState) -> Vec<Ended> {
        let mut ended = self.ended_in(state);
        ended.extend(self.ended_before.iter().cloned());
        ended
    }

    fn ended_in(&self, state: &VaultState) -> Vec<Ended> {
        let held: BTreeSet<CoinId> = self
            .live(state)
            .iter()
            .filter(|payment| payment.can_be_mined(self.known_to()))
            .flat_map(|payment| payment.coins.iter().copied())
            .collect();
        self.every_payment(state)
            .into_iter()
            .filter(|payment| payment.any(|record| matches!(record.purpose, Purpose::Pay(_))))
            .filter_map(|payment| {
                self.ended_by_another(&payment)
                    .or_else(|| self.ran_out_unseen(&payment, &held))
            })
            .collect()
    }

    fn ended_by_another(&self, payment: &EveryRecord) -> Option<Ended> {
        let (live, history) = (&payment.shown().live, &self.view.history);
        let last = live.expiry.saturating_add(REORG_MARGIN_BLOCKS);
        let is_over = history.mined_at(&live.id).is_some() || self.view.is_surely_past(last);
        let fits = |record: &LoggedPayment| !self.contradicts_the_chain(&record.live);
        let is_signed = payment.any(|record| fits(record) && !record.live.approvers.is_empty());
        if !is_signed || is_over {
            return None;
        }
        history.spender_of(&live.id, &live.coins)?;
        let only = history.only_without(&live.id, &live.coins);
        let stands = payment.any(|record| fits(record) && self.stands(record));
        let largest = payment.believed.iter().map(|record| record.live.outflow);
        Some(Ended {
            id: live.id,
            coins: live.coins.clone(),
            only_without_it: only.coins,
            outflow: match stands && !live.waits {
                true => largest.max().unwrap_or(0),
                false => 0,
            },
            payees: payment.payees(&self.network),
            may_still_go_out: stands && !self.is_ended_for_both_servers(&only.transactions, live),
            cant_be_beside: only.transactions,
        })
    }

    fn is_ended_for_both_servers(&self, against: &[TxId], live: &Live) -> bool {
        let spends_its_coin = |id: &&TxId| {
            let mut coins = live.coins.iter();
            coins.any(|coin| {
                let spender = self.view.history.spender_of(&live.id, &[*coin]);
                spender.is_some_and(|(spender, _)| spender == **id)
            })
        };
        against
            .iter()
            .filter(spends_its_coin)
            .any(|id| self.is_confirmed(id))
    }

    fn ran_out_unseen(&self, payment: &EveryRecord, held: &BTreeSet<CoinId>) -> Option<Ended> {
        let live = &payment.shown().live;
        let last = live.expiry.saturating_add(REORG_MARGIN_BLOCKS);
        let ran_out = payment.any(LoggedPayment::is_fully_approved)
            && self.known_to().covers(last)
            && !payment.any(|record| self.may_have_run_out(record))
            && self.view.history.mined_at(&live.id).is_none();
        let coins = self.coins();
        let still_there =
            |coin: &CoinId| !held.contains(coin) && coins.iter().any(|known| known.id == *coin);
        (ran_out && live.coins.iter().any(still_there)).then(|| Ended {
            id: live.id,
            coins: live.coins.clone(),
            only_without_it: Vec::new(),
            cant_be_beside: Vec::new(),
            outflow: 0,
            payees: payment.payees(&self.network),
            may_still_go_out: true,
        })
    }

    pub(crate) fn count_what_was_approved_before(&mut self, earlier: &[VaultState]) {
        self.ended_before = earlier
            .iter()
            .flat_map(|state| self.ended_in(state))
            .collect();
        let is_spent = |payment: &&LoggedPayment| {
            let live = &payment.live;
            let spent = self.view.history.spent_elsewhere(&live.id, &live.coins);
            spent.is_some()
        };
        self.approved_before = earlier
            .iter()
            .flat_map(|state| self.every_payment(state))
            .filter_map(|payment| payment.find(LoggedPayment::is_fully_approved))
            .filter(|payment| !payment.live.waits)
            .filter(|payment| self.is_live(&payment.live) && !is_spent(payment))
            .filter(|payment| !self.contradicts_the_chain(&payment.live))
            .map(|payment| Left {
                id: payment.live.id,
                height: self.height(),
                amount: payment.live.outflow,
                waited: false,
            })
            .collect();
    }

    fn contradicts_the_chain(&self, live: &Live) -> bool {
        live.coins.iter().zip(&live.values).any(|(id, value)| {
            let mut received = self.view.history.received.iter();
            received.any(|coin| coin.id == *id && coin.value != *value)
        })
    }

    pub(crate) fn live(&self, state: &VaultState) -> Vec<Live> {
        self.live_among(state, |_| true, |_| true)
    }

    fn live_among(
        &self,
        state: &VaultState,
        counts: impl Fn(&LoggedPayment) -> bool,
        keeps_its_hold: impl Fn(&LoggedPayment) -> bool,
    ) -> Vec<Live> {
        let read = |payment: &Arc<LoggedPayment>| {
            let may_have_run_out = self.may_have_run_out(payment);
            let is_in_play = counts(payment)
                && (self.is_live(&payment.live) || may_have_run_out)
                && self.still_counts(payment);
            is_in_play.then(|| {
                let mut live = payment.live.clone();
                live.stands = self.stands(payment);
                if may_have_run_out {
                    live.expiry = live.expiry.max(self.height());
                }
                live.stays_out_of_moves &=
                    keeps_its_hold(payment) && self.can_be_cancelled(payment);
                live
            })
        };
        state
            .transactions
            .values()
            .filter_map(|transaction| {
                let records = transaction.records.iter();
                let known = records.filter_map(|record| state.payments.get(record));
                as_one(known.filter_map(read).collect())
            })
            .collect()
    }

    pub(crate) fn shown<'a>(&self, state: &'a VaultState, id: &TxId) -> Option<&'a LoggedPayment> {
        let records: Vec<&LoggedPayment> = state
            .records_of(id)
            .map(AsRef::as_ref)
            .filter(|payment| !payment.is_a_move())
            .collect();
        if let [only] = records[..] {
            return Some(only);
        }
        records.into_iter().max_by_key(|payment| {
            let is_true = self.is_true(payment);
            let approvals = match is_true {
                true => 0,
                false => payment.approvals.len(),
            };
            (
                payment.is_fully_approved(),
                !payment.is_taken_back(),
                is_true,
                approvals,
                Reverse(payment.index),
            )
        })
    }

    pub(crate) fn shown_payments<'a>(&self, state: &'a VaultState) -> Vec<&'a LoggedPayment> {
        let mut known: Vec<&LoggedPayment> = state
            .transactions
            .keys()
            .filter_map(|id| self.shown(state, &TxId::from_bytes(*id)))
            .collect();
        known.sort_by_key(|payment| payment.index);
        known
    }

    pub(crate) fn every_payment<'a>(&self, state: &'a VaultState) -> Vec<EveryRecord<'a>> {
        self.shown_payments(state)
            .into_iter()
            .map(|shown| self.every_record_with(state, shown))
            .collect()
    }

    pub(crate) fn every_record<'a>(
        &self,
        state: &'a VaultState,
        id: &TxId,
    ) -> Option<EveryRecord<'a>> {
        self.shown(state, id)
            .map(|shown| self.every_record_with(state, shown))
    }

    fn every_record_with<'a>(
        &self,
        state: &'a VaultState,
        shown: &'a LoggedPayment,
    ) -> EveryRecord<'a> {
        let records: Vec<&LoggedPayment> = state
            .records_of(&shown.live.id)
            .map(AsRef::as_ref)
            .filter(|record| !record.is_a_move())
            .collect();
        let is_believed =
            |record: &&LoggedPayment| record.is_fully_approved() || self.is_true(record);
        let believed: Vec<&LoggedPayment> = match records.len() {
            1 => Vec::new(),
            _ => records.iter().copied().filter(is_believed).collect(),
        };
        EveryRecord {
            shown,
            believed: match believed.is_empty() {
                true => records.clone(),
                false => believed,
            },
            records,
        }
    }

    fn is_true(&self, payment: &LoggedPayment) -> bool {
        self.is_possible(&payment.live)
            && once(&self.judged.records, payment.record, || {
                self.finds_nothing_false(payment)
            })
    }

    fn finds_nothing_false(&self, payment: &LoggedPayment) -> bool {
        let payees = match &payment.purpose {
            Purpose::Pay(payees) => read_payees(payees),
            _ => Ok(Vec::new()),
        };
        let Ok(payees) = payees else {
            return false;
        };
        let (current, intent) = match &payment.purpose {
            Purpose::Pay(_) => (payment.vault.as_ref(), Intent::Pay(&payees)),
            Purpose::ToOurselves => (payment.vault.as_ref(), Intent::ToOurselves),
            Purpose::FromOld { .. } => (self.vault(), Intent::FromOldAddress),
            Purpose::Move { .. } => return false,
        };
        let is_true = self.on_its_own(payment, current, |view| {
            match check(view, &payment.pczt, intent, &[]) {
                Ok(_) => true,
                Err(refusals) => refusals.iter().all(Refusal::says_nothing_about_the_record),
            }
        });
        is_true && (payment.cancel.is_none() || self.can_be_cancelled(payment))
    }

    fn named_in(state: &VaultState, record: &LoggedPayment) -> Vec<TxId> {
        let shares_a_coin = |id: &TxId| {
            let mut records = state.records_of(id);
            records.any(|other| other.live.shares_a_coin(&record.live.coins))
        };
        match record.is_a_move() {
            true => Vec::new(),
            false => record
                .replaces
                .iter()
                .copied()
                .filter(|id| *id != record.live.id && shares_a_coin(id))
                .collect(),
        }
    }

    pub(crate) fn replaced_by(&self, state: &VaultState, payment: &LoggedPayment) -> Vec<TxId> {
        let mut replaced: Vec<TxId> = state
            .records_of(&payment.live.id)
            .flat_map(|record| Self::named_in(state, record))
            .collect();
        replaced.sort_unstable();
        replaced.dedup();
        replaced
    }

    pub(crate) fn can_be_cancelled(&self, payment: &LoggedPayment) -> bool {
        let Some(cancel) = &payment.cancel else {
            return false;
        };
        if cancel.signatures.len() >= usize::from(payment.vault.required()) {
            return true;
        }
        once(&self.judged.cancels, payment.record, || {
            self.on_its_own(payment, payment.vault.as_ref(), |view| {
                check_cancel(view, &cancel.pczt, cancels(&payment.live)).is_ok()
            })
        })
    }

    fn on_its_own(
        &self,
        payment: &LoggedPayment,
        current: &Vault,
        holds: impl FnOnce(&View<'_, ZafeNetwork>) -> bool,
    ) -> bool {
        let vault = payment.vault.as_ref();
        let Some(position) = self.vaults.iter().position(|known| known == vault) else {
            return false;
        };
        let Some(me) = vault.members().first() else {
            return false;
        };
        let past: Vec<Vault> = self
            .vaults
            .iter()
            .filter(|known| *known != vault)
            .cloned()
            .collect();
        holds(&View {
            chain: &self.view.chain,
            tip: self.view.tip,
            wait_from: self.wait_from(),
            known_to: self.known_to(),
            unread: self.view.unread(),
            now_secs: self.now_secs,
            vault,
            current,
            past: &past,
            me: *me,
            coins: &self.view.history.coins_of(position),
            received: &self.view.history.received,
            nullifiers: &[],
            rules: &RuleBook::new([0; 32], None),
            left: &[],
            live: &[],
            ended: &[],
            window: self.window,
        })
    }

    pub(crate) fn still_replaced(&self, state: &VaultState, replaces: &[TxId]) -> Vec<TxId> {
        let live = self.live(state);
        replaces
            .iter()
            .filter(|id| state.payment(id).is_none() || live.iter().any(|one| one.id == **id))
            .copied()
            .collect()
    }

    pub(crate) fn approve_by(&self, state: &VaultState, live: &Live) -> Option<u32> {
        let sends_at = live.expiry.saturating_sub(SEND_BLOCKS);
        live.waits
            .then(|| self.last_approval_before(state, sends_at))
    }

    fn last_approval_before(&self, state: &VaultState, sends_at: u32) -> u32 {
        self.policy(state)
            .in_force(self.height())
            .map_or(0, |rules| sends_at.saturating_sub(rules.delay.blocks()))
    }

    pub(crate) fn status(&self, state: &VaultState, payment: &LoggedPayment) -> PaymentStatus {
        let live = &payment.live;
        let history = &self.view.history;
        if let Some(height) = history.mined_at(&live.id) {
            PaymentStatus::Mined { height }
        } else if let Some(height) = history.spent_elsewhere(&live.id, &live.coins) {
            PaymentStatus::CoinsSpentElsewhere { height }
        } else if self.known_to().covers(live.expiry) {
            PaymentStatus::Expired
        } else if self.height() >= live.expiry {
            PaymentStatus::CantTellYet
        } else if payment.is_cancelled() {
            PaymentStatus::Cancelled
        } else if state.is_approved(payment) {
            let sends_at = live.expiry.saturating_sub(SEND_BLOCKS);
            if live.waits && self.height() < sends_at {
                PaymentStatus::Waiting { sends_at }
            } else {
                PaymentStatus::Approved
            }
        } else if payment.is_taken_back() {
            PaymentStatus::TakenBack
        } else if state.is_declined(payment) {
            PaymentStatus::Declined
        } else if self
            .approve_by(state, live)
            .is_some_and(|last| self.wait_from() > last)
        {
            PaymentStatus::NotApprovedInTime
        } else {
            PaymentStatus::Open
        }
    }

    fn check(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        pczt: &[u8],
        purpose: &Purpose,
        replaces: &[TxId],
    ) -> Result<Checked, PayError> {
        let replaces = self.still_replaced(state, replaces);
        self.with_view(state, who, purpose, |view, intent| {
            check(view, pczt, intent, &replaces).map_err(PayError::Refused)
        })
    }

    pub(crate) fn check_logged(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        payment: &LoggedPayment,
        replaces: &[TxId],
    ) -> Result<Checked, PayError> {
        let pczt = &payment.pczt;
        let replaces = &self.still_replaced(state, replaces);
        self.with_view(state, who, &payment.purpose, |view, intent| {
            let checked = check(view, pczt, intent, replaces).map_err(PayError::Refused)?;
            if let Some(cancel) = &payment.cancel {
                check_cancel(view, &cancel.pczt, cancels(&payment.live))
                    .map_err(PayError::Refused)?;
            }
            Ok(checked)
        })
    }

    fn approve(
        &self,
        state: &VaultState,
        seed: &MemberSeed,
        payment: &LoggedPayment,
        replaces: &[TxId],
    ) -> Result<(Approval, Option<Approval>), PayError> {
        let pczt = &payment.pczt;
        let replaces = &self.still_replaced(state, replaces);
        self.with_view(state, seed, &payment.purpose, |view, intent| {
            let approved = match &payment.cancel {
                None => approve(view, pczt, intent, replaces, seed).map(|payment| (payment, None)),
                Some(cancel) => {
                    approve_with_cancel(view, pczt, intent, replaces, &cancel.pczt, seed)
                        .map(|both| (both.payment, Some(both.cancel)))
                }
            };
            approved.map_err(refused)
        })
    }

    fn approve_cancel(
        &self,
        state: &VaultState,
        seed: &MemberSeed,
        payment: &LoggedPayment,
        cancel: &ReadyCancel,
    ) -> Result<Approval, PayError> {
        self.with_view(state, seed, &Purpose::ToOurselves, |view, _| {
            approve_cancel(view, &cancel.pczt, cancels(&payment.live), seed).map_err(refused)
        })
    }

    pub(crate) fn policy(&self, state: &VaultState) -> RuleBook {
        state.policy.as_seen(|change| {
            self.seen_at
                .get(change)
                .copied()
                .unwrap_or(self.wait_from())
        })
    }

    fn with_view<T>(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        purpose: &Purpose,
        act: impl FnOnce(&View<'_, ZafeNetwork>, Intent<'_>) -> Result<T, PayError>,
    ) -> Result<T, PayError> {
        let payees = match purpose {
            Purpose::Pay(payees) => read_payees(payees)?,
            Purpose::ToOurselves | Purpose::FromOld { .. } | Purpose::Move { .. } => Vec::new(),
        };
        let (spends, intent) = match purpose {
            Purpose::Pay(_) => (self.current, Intent::Pay(&payees)),
            Purpose::ToOurselves => (self.current, Intent::ToOurselves),
            Purpose::FromOld { set } => {
                let old = self.vaults[..self.current]
                    .iter()
                    .position(|vault| vault.set() == *set);
                (old.ok_or(PayError::NoLateCoins)?, Intent::FromOldAddress)
            }
            Purpose::Move { .. } => return Err(PayError::PartOfAChange),
        };
        match purpose {
            Purpose::ToOurselves => {
                self.view_on_any_clock(state, who, spends, None, None, |view| {
                    let chain = view.chain.without_announcements();
                    let view = View {
                        chain: &chain,
                        ..view.clone()
                    };
                    act(&view, intent)
                })
            }
            _ => self.view_at(state, who, spends, |view| act(view, intent)),
        }
    }

    pub(crate) fn view_at<T>(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        spends: usize,
        act: impl FnOnce(&View<'_, ZafeNetwork>) -> Result<T, PayError>,
    ) -> Result<T, PayError> {
        self.view_without(state, who, spends, None, act)
    }

    pub(crate) fn view_without<T>(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        spends: usize,
        ignored: Option<&[u8; 32]>,
        act: impl FnOnce(&View<'_, ZafeNetwork>) -> Result<T, PayError>,
    ) -> Result<T, PayError> {
        self.view_as_of(state, who, spends, ignored, None, act)
    }

    pub(crate) fn view_as_of<T>(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        spends: usize,
        ignored: Option<&[u8; 32]>,
        as_of: Option<AsOf>,
        act: impl FnOnce(&View<'_, ZafeNetwork>) -> Result<T, PayError>,
    ) -> Result<T, PayError> {
        if self.view.clock == Clock::Ahead {
            return Err(PayError::OffTheClock);
        }
        self.view_on_any_clock(state, who, spends, ignored, as_of, act)
    }

    fn view_on_any_clock<T>(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        spends: usize,
        ignored: Option<&[u8; 32]>,
        as_of: Option<AsOf>,
        act: impl FnOnce(&View<'_, ZafeNetwork>) -> Result<T, PayError>,
    ) -> Result<T, PayError> {
        let is_in_time = |payment: &LoggedPayment| {
            as_of.is_none_or(|as_of| payment.index < as_of.index || payment.is_fully_approved())
        };
        let is_ignored = |payment: &LoggedPayment| match &payment.purpose {
            Purpose::Move { change } => ignored == Some(change),
            _ => false,
        };
        let live = self.live_among(
            state,
            |payment| is_in_time(payment) && !is_ignored(payment),
            |payment| {
                as_of.is_none_or(|as_of| {
                    payment.held_before(as_of.index) || !as_of.forgets_later_holds
                })
            },
        );
        let coins = self.view.history.coins_of(spends);
        let left = self.left();
        let ended = self.ended(state);
        let nullifiers = self.view.history.nullifiers();
        let rules = self.policy(state);
        let past = self.others(spends);
        let view = View {
            chain: &self.view.chain,
            tip: self.view.tip,
            wait_from: self.wait_from(),
            known_to: self.known_to(),
            unread: self.view.unread(),
            now_secs: self.now_secs,
            vault: &self.vaults[spends],
            current: self.vault(),
            past: &past,
            me: who.key_in(&self.vaults[spends])?,
            coins: &coins,
            received: &self.view.history.received,
            nullifiers: &nullifiers,
            rules: &rules,
            left: &left,
            live: &live,
            ended: &ended,
            window: self.window,
        };
        act(&view)
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct AsOf {
    pub index: u64,
    pub forgets_later_holds: bool,
}

fn as_one(records: Vec<Live>) -> Option<Live> {
    let most_agreed = records.iter().max_by_key(|live| {
        (
            live.approved_by_another(),
            live.approvers.len(),
            Reverse(live.order),
        )
    });
    let mut one = most_agreed?.clone();
    for live in records {
        one.order = one.order.min(live.order);
        one.outflow = one.outflow.max(live.outflow);
        one.expiry = one.expiry.max(live.expiry);
        one.stays_out_of_moves |= live.stays_out_of_moves;
        one.stands |= live.stands;
        for approver in live.approvers {
            if !one.approvers.contains(&approver) {
                one.approvers.push(approver);
            }
        }
    }
    Some(one)
}

fn cancels(payment: &Live) -> Cancels<'_> {
    Cancels {
        coins: &payment.coins,
        values: &payment.values,
        expiry: payment.expiry,
    }
}

pub(crate) fn refused(error: ApprovalError) -> PayError {
    match error {
        ApprovalError::Refused(refusals) => PayError::Refused(refusals),
        other => PayError::Approval(other),
    }
}

pub(crate) fn own_key(vault: &Vault, seed: &MemberSeed) -> Result<MemberKey, PayError> {
    vault
        .own_key(seed)
        .map_err(|error| PayError::BadVault(error.to_string()))
}

fn read_payees(payees: &[PayeeTerms]) -> Result<Vec<Payee>, PayError> {
    payees
        .iter()
        .map(|payee| {
            let memo = if payee.memo.is_empty() {
                None
            } else {
                Some(MemoBytes::from_bytes(&payee.memo).map_err(|_| PayError::MemoTooLong)?)
            };
            Ok(Payee {
                address: payee.address.clone(),
                amount: payee.amount,
                memo,
            })
        })
        .collect()
}

fn proof_keys(pczt: &Pczt) -> Option<&'static ProofKeys> {
    static KEYS: OnceLock<ProofKeys> = OnceLock::new();
    (!pczt.ironwood().actions().is_empty()).then(|| KEYS.get_or_init(ProofKeys::build))
}

pub fn vaults_of(material: &VaultMaterial) -> Result<(ZafeNetwork, Vec<Vault>, usize), PayError> {
    VaultKeys::from(material).vaults()
}

#[derive(Clone, Copy)]
pub(crate) struct VaultKeys<'a> {
    pub(crate) descriptor: &'a VaultDescriptor,
    pub(crate) policies: &'a [Vec<u8>],
}

impl<'a> From<&'a VaultMaterial> for VaultKeys<'a> {
    fn from(material: &'a VaultMaterial) -> Self {
        Self {
            descriptor: &material.descriptor,
            policies: &material.policies,
        }
    }
}

impl VaultKeys<'_> {
    fn vaults(&self) -> Result<(ZafeNetwork, Vec<Vault>, usize), PayError> {
        use zcash_protocol::consensus::Parameters;
        let bad = |error: String| PayError::BadVault(error);
        let network = ZafeNetwork::from_name(&self.descriptor.network)
            .ok_or_else(|| bad("unknown network".into()))?;
        let vaults = self
            .policies
            .iter()
            .map(|policy| Vault::from_policy_bytes(network.network_type(), policy))
            .collect::<Result<Vec<_>, _>>()
            .map_err(|error| bad(error.to_string()))?;
        let described = self
            .descriptor
            .vault()
            .map_err(|error| bad(error.to_string()))?;
        let current = vaults
            .iter()
            .position(|vault| *vault == described)
            .ok_or_else(|| bad("the current keys are missing".into()))?;
        Ok((network, vaults, current))
    }

    fn in_use(&self, next: Vec<Vault>) -> Result<(ZafeNetwork, Vec<Vault>, usize), PayError> {
        let (network, mut vaults, current) = self.vaults()?;
        for vault in next {
            if !vaults.contains(&vault) {
                vaults.push(vault);
            }
        }
        Ok((network, vaults, current))
    }
}

pub fn vault_address(state: &VaultState, me: &Identity) -> Result<String, PayError> {
    address_for(state, &me.public().sig_pk)
}

pub(crate) fn address_for(state: &VaultState, member: &[u8; 32]) -> Result<String, PayError> {
    let is_backed_up = state
        .backups
        .get(member)
        .is_some_and(|backup| backup.epoch == state.descriptor.epoch);
    if is_backed_up {
        Ok(state.vault.address())
    } else {
        Err(PayError::BackupFirst)
    }
}

pub fn send_error(error: SendError) -> SendResult {
    let because = error.cause();
    SendResult::Refused(NotSent {
        because,
        said: match error {
            SendError::Refused(said) => Some(said),
            SendError::Server(error) => {
                tracing::warn!("sending: {error}");
                None
            }
        },
    })
}

pub async fn send_ready<S: ChainServer>(
    server: &mut S,
    material: &VaultMaterial,
    files: &VaultFiles,
    now_secs: u64,
) -> Result<Vec<Tried>, PayError> {
    let facts = read_facts(server, material.into(), Vec::new(), files, now_secs).await?;
    send_kept(server, &facts, files).await
}

pub(crate) async fn read_facts<S: ChainServer>(
    server: &mut S,
    keys: VaultKeys<'_>,
    next: Vec<Vault>,
    files: &VaultFiles,
    now_secs: u64,
) -> Result<Facts, PayError> {
    let (network, vaults, current) = keys.in_use(next)?;
    let view = read_chain(
        server,
        network,
        &vaults.iter().collect::<Vec<_>>(),
        files,
        now_secs,
    )
    .await?;
    Ok(Facts {
        network,
        vaults,
        current,
        view,
        now_secs,
        window: keys.descriptor.proposal_expiry_blocks,
        seen_at: files.changes_seen()?,
        moves_seen: files.moves_seen()?,
        approved_before: Vec::new(),
        ended_before: Vec::new(),
        second_words: files.second_words()?,
        viewer: None,
        judged: Judged::default(),
    })
}

pub(crate) async fn facts_to_cancel<S: ChainServer>(
    server: &mut S,
    keys: VaultKeys<'_>,
    next: Vec<Vault>,
    files: &VaultFiles,
    now_secs: u64,
) -> Result<Facts, PayError> {
    let read = read_facts(server, keys, next.clone(), files, now_secs);
    let error = match tokio::time::timeout(LONGEST_READ_BEFORE_THE_COPY, read).await {
        Ok(Err(PayError::Chain(error))) if !matches!(error, ChainError::Files(_)) => {
            error.to_string()
        }
        Ok(read) => return read,
        Err(_) => "it took too long".to_owned(),
    };
    tracing::warn!("cancelling without the Zcash server's word: {error}");
    match facts_from_copy(keys, next.clone(), files, Some(now_secs)) {
        Ok(Some(facts)) => Ok(facts),
        _ => facts_from_the_log_alone(keys, next, now_secs),
    }
}

pub(crate) fn facts_from_the_log_alone(
    keys: VaultKeys<'_>,
    next: Vec<Vault>,
    now_secs: u64,
) -> Result<Facts, PayError> {
    let (network, vaults, current) = keys.in_use(next)?;
    Ok(Facts {
        network,
        vaults,
        current,
        view: ChainView::nothing_known(network),
        now_secs,
        window: keys.descriptor.proposal_expiry_blocks,
        seen_at: BTreeMap::new(),
        moves_seen: BTreeMap::new(),
        approved_before: Vec::new(),
        ended_before: Vec::new(),
        second_words: SecondWords::new(),
        viewer: None,
        judged: Judged::default(),
    })
}

pub(crate) fn facts_from_copy(
    keys: VaultKeys<'_>,
    next: Vec<Vault>,
    files: &VaultFiles,
    now_secs: Option<u64>,
) -> Result<Option<Facts>, PayError> {
    let (network, vaults, current) = keys.in_use(next)?;
    let Some(view) = chain_from_copy(network, &vaults.iter().collect::<Vec<_>>(), files)? else {
        return Ok(None);
    };
    Ok(Some(Facts {
        network,
        vaults,
        current,
        now_secs: now_secs.unwrap_or(view.tip.time_secs),
        view,
        window: keys.descriptor.proposal_expiry_blocks,
        seen_at: files.changes_seen()?,
        moves_seen: files.moves_seen()?,
        approved_before: Vec::new(),
        ended_before: Vec::new(),
        second_words: files.second_words()?,
        viewer: None,
        judged: Judged::default(),
    }))
}

fn with_kept_cancels(mut state: VaultState, me: &Identity, files: &VaultFiles) -> VaultState {
    state.note_kept_cancels(me.public().sig_pk, |cancel| files.has_ready(cancel));
    state
}

async fn send_kept<S: ChainServer>(
    server: &mut S,
    facts: &Facts,
    files: &VaultFiles,
) -> Result<Vec<Tried>, PayError> {
    let (view, history) = (&facts.view, &facts.view.history);
    let kept = files.all_ready()?;
    let mut tried = Vec::new();
    for ready in &kept {
        let id = TxId::from_bytes(ready.id);
        let coins: Vec<_> = ready
            .coins
            .iter()
            .map(|(txid, index)| zafe_bonsai::spending::CoinId {
                txid: *txid,
                index: *index,
            })
            .collect();
        if view.is_surely_past(ready.expiry.saturating_add(REORG_MARGIN_BLOCKS)) {
            files.forget_ready(&ready.id)?;
            continue;
        }
        let settled = history
            .mined_at(&id)
            .or_else(|| history.spent_elsewhere(&id, &coins));
        let is_long_settled = settled.is_some_and(|height| {
            facts
                .known_to()
                .covers(height.saturating_add(KEEP_SENT_BLOCKS))
        });
        if is_long_settled && ready.replaces.is_empty() && view.is_sure() {
            files.forget_ready(&ready.id)?;
            continue;
        }
        let is_cancelled = kept
            .iter()
            .any(|other| other.replaces.contains(&ready.id) && !view.is_surely_past(other.expiry));
        let has_run_out = match ready.replaces.is_empty() {
            true => facts.height() >= ready.expiry,
            false => view.is_surely_past(ready.expiry),
        };
        let is_settled = settled.is_some() && (ready.replaces.is_empty() || view.is_sure());
        if is_settled || is_cancelled || has_run_out || facts.height() < ready.lock_height {
            continue;
        }
        let result = match server.send(&ready.bytes).await {
            Ok(()) => SendResult::Accepted,
            Err(error) => send_error(error),
        };
        if result == SendResult::Accepted {
            files.note_sent(&ready.id)?;
        }
        tried.push(Tried {
            payment: id,
            result,
        });
    }
    Ok(tried)
}

fn meets_a_ready_cancel(facts: &Facts, state: &VaultState, replaces: &[TxId]) -> bool {
    replaces
        .iter()
        .filter_map(|id| facts.every_record(state, id))
        .any(|payment| {
            payment.any(|record| {
                record.is_cancelled()
                    && state.can_send_cancel(record)
                    && facts.status(state, record) == PaymentStatus::Cancelled
            })
        })
}

type Plan = (Vec<u8>, Purpose, Vec<TxId>);

struct Stop {
    id: TxId,
    stopped: Vec<TxId>,
    is_agreed: bool,
}

pub(crate) struct EveryRecord<'a> {
    shown: &'a LoggedPayment,
    records: Vec<&'a LoggedPayment>,
    believed: Vec<&'a LoggedPayment>,
}

impl<'a> EveryRecord<'a> {
    pub(crate) fn id(&self) -> TxId {
        self.shown.live.id
    }

    pub(crate) fn coins(&self) -> &'a [CoinId] {
        &self.shown.live.coins
    }

    pub(crate) fn shown(&self) -> &'a LoggedPayment {
        self.shown
    }

    pub(crate) fn find(&self, is: impl Fn(&LoggedPayment) -> bool) -> Option<&'a LoggedPayment> {
        self.records.iter().copied().find(|record| is(record))
    }

    pub(crate) fn any(&self, is: impl Fn(&LoggedPayment) -> bool) -> bool {
        self.find(is).is_some()
    }

    fn payees(&self, network: &ZafeNetwork) -> Vec<PayeeId> {
        let mut payees: Vec<PayeeId> = self
            .believed
            .iter()
            .filter_map(|record| match &record.purpose {
                Purpose::Pay(payees) => Some(payee_ids(network, payees)),
                _ => None,
            })
            .flatten()
            .collect();
        payees.sort_unstable();
        payees.dedup();
        payees
    }
}

fn payee_ids(network: &ZafeNetwork, payees: &[PayeeTerms]) -> Vec<PayeeId> {
    PayeeAddress::ids(network, payees.iter().map(|payee| payee.address.as_str()))
}

fn pays_the_same(network: &ZafeNetwork, payment: &LoggedPayment, payees: &[PayeeTerms]) -> bool {
    let Purpose::Pay(theirs) = &payment.purpose else {
        return false;
    };
    let terms = |payees: &[PayeeTerms]| -> Vec<(u64, Vec<u8>)> {
        let of = |payee: &PayeeTerms| (payee.amount, payee.memo.clone());
        payees.iter().map(of).collect()
    };
    payee_ids(network, theirs) == payee_ids(network, payees) && terms(theirs) == terms(payees)
}

pub async fn resend_earlier<S: ChainServer>(
    server: &mut S,
    material: &VaultMaterial,
    earlier: &VaultFiles,
    now_secs: u64,
) -> Result<Vec<Tried>, PayError> {
    let Some(before) = material.before.as_deref() else {
        return Ok(Vec::new());
    };
    if earlier.all_ready()?.is_empty() {
        return Ok(Vec::new());
    }
    send_ready(server, before, earlier, now_secs).await
}

const BUSY_TRIES: usize = 3;
const LONGEST_READ_BEFORE_THE_COPY: std::time::Duration = std::time::Duration::from_secs(40);
const LONGEST_BUSY_WAIT_SECS: u64 = 3;

async fn wait_for_the_relay(secs: u64) {
    let secs = secs.clamp(1, LONGEST_BUSY_WAIT_SECS);
    tokio::time::sleep(std::time::Duration::from_secs(secs)).await;
}

pub struct Desk<'a, S> {
    pub(crate) no_log: Option<NodeError>,
    pub(crate) relay: &'a RelayClient,
    pub(crate) relay_before: Option<RelayClient>,
    pub(crate) me: &'a Identity,
    pub(crate) material: &'a VaultMaterial,
    pub(crate) server: &'a mut S,
    pub(crate) files: &'a VaultFiles,
    pub(crate) seed: MemberSeed,
    pub(crate) log: Chain,
    pub(crate) reading: Reading,
    pub(crate) earlier_files: Option<VaultFiles>,
    pub(crate) rooms: Mutex<BTreeMap<[u8; 32], Arc<RoomMail>>>,
    pub(crate) refused: Mutex<Option<PayError>>,
}

impl<S> std::ops::Deref for Desk<'_, S> {
    type Target = Reading;

    fn deref(&self) -> &Reading {
        &self.reading
    }
}

pub(crate) fn next_vaults(state: &VaultState, ids: &[[u8; 32]]) -> Vec<Vault> {
    state
        .changes
        .iter()
        .filter(|change| ids.contains(&change.id))
        .filter_map(|change| change.formed.as_ref())
        .map(|formed| formed.next.vault().clone())
        .collect()
}

async fn fetch_missing_earlier_logs(relay: &RelayClient, me: &Identity, material: &VaultMaterial) {
    static TRIED: Mutex<BTreeMap<(MailboxId, [u8; 32]), Instant>> = Mutex::new(BTreeMap::new());
    if relay.log_cache().is_none() {
        return;
    }
    let mut next = material.descriptor.vault_id;
    for before in material.earlier() {
        let is_whole = match node::state_from_copy(relay, before) {
            Ok(Some((state, _))) => ends_with(&state, &next),
            Ok(None) => false,
            Err(_) => true,
        };
        next = before.descriptor.vault_id;
        if is_whole {
            continue;
        }
        let vault = before.descriptor.vault_id;
        let is_due = {
            let mut tried = TRIED.lock().unwrap_or_else(PoisonError::into_inner);
            let last = tried.insert((vault, me.public().sig_pk), Instant::now());
            last.is_none_or(|last| last.elapsed() > EARLIER_LOG_RETRY)
        };
        if !is_due {
            continue;
        }
        let there = relay.at(&before.relay.url);
        if let Err(error) = Box::pin(node::load_state(&there, me, before)).await {
            tracing::warn!("reading the earlier vault's log: {error}");
        }
    }
}

fn ends_with(state: &VaultState, next: &MailboxId) -> bool {
    let required = state.vault.required();
    state.changes.iter().any(|change| {
        crate::vault::next_vault_id(&change.id) == *next && change.approved(required).is_some()
    })
}

fn past_of(relay: &RelayClient, material: &VaultMaterial) -> Past {
    let mut next = material.descriptor.vault_id;
    let mut past = Past {
        states: Vec::new(),
        before: before_of(material),
        is_unread: false,
    };
    for before in material.earlier() {
        let state = node::state_from_copy(relay, before).ok().flatten();
        past.is_unread |= !state
            .as_ref()
            .is_some_and(|(state, _)| ends_with(state, &next));
        past.states.extend(state.map(|(state, _)| state));
        next = before.descriptor.vault_id;
    }
    past
}

pub fn last_seen(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    files: &VaultFiles,
) -> Result<Option<Overview>, PayError> {
    let Some((_, state)) = node::log_from_copy(relay, material)? else {
        return Ok(None);
    };
    let past = past_of(relay, material);
    let state = with_kept_cancels(state, me, files);
    Reading::from_copy(material.into(), Viewer::member(me), state, past, files)?
        .map(|reading| Overview::of(&reading))
        .transpose()
}

fn relay_before(relay: &RelayClient, material: &VaultMaterial) -> Option<RelayClient> {
    let before = material.before.as_deref()?;
    Some(relay.at(&before.relay.url))
}

fn before_of(material: &VaultMaterial) -> Option<MailboxId> {
    let before = material.before.as_deref()?;
    Some(before.descriptor.vault_id)
}

impl<'a, S: ChainServer> Desk<'a, S> {
    pub async fn open(
        relay: &'a RelayClient,
        me: &'a Identity,
        material: &'a VaultMaterial,
        server: &'a mut S,
        files: &'a VaultFiles,
        now_secs: u64,
    ) -> Result<Desk<'a, S>, PayError> {
        let loaded = Box::pin(node::load_state(relay, me, material)).await?;
        Box::pin(fetch_missing_earlier_logs(relay, me, material)).await;
        let asked = Asked {
            now_secs,
            chain_copy_will_do: false,
        };
        Self::open_with(relay, me, material, server, files, asked, loaded).await
    }

    pub async fn open_with_or_without_the_relay(
        relay: &'a RelayClient,
        me: &'a Identity,
        material: &'a VaultMaterial,
        server: &'a mut S,
        files: &'a VaultFiles,
        now_secs: u64,
    ) -> Result<Desk<'a, S>, PayError> {
        let asked = Asked {
            now_secs,
            chain_copy_will_do: false,
        };
        Self::open_from_copies(relay, me, material, server, files, asked).await
    }

    pub async fn open_to_cancel(
        relay: &'a RelayClient,
        me: &'a Identity,
        material: &'a VaultMaterial,
        server: &'a mut S,
        files: &'a VaultFiles,
        now_secs: u64,
    ) -> Result<Desk<'a, S>, PayError> {
        let asked = Asked {
            now_secs,
            chain_copy_will_do: true,
        };
        Self::open_from_copies(relay, me, material, server, files, asked).await
    }

    async fn open_from_copies(
        relay: &'a RelayClient,
        me: &'a Identity,
        material: &'a VaultMaterial,
        server: &'a mut S,
        files: &'a VaultFiles,
        asked: Asked,
    ) -> Result<Desk<'a, S>, PayError> {
        let patiently = async {
            let mut read = Box::pin(node::load_state(relay, me, material)).await;
            for _ in 0..BUSY_TRIES {
                match read.as_ref().err().and_then(node::relay_busy_for) {
                    Some(wait) if asked.chain_copy_will_do => wait_for_the_relay(wait).await,
                    _ => break,
                }
                read = Box::pin(node::load_state(relay, me, material)).await;
            }
            read
        };
        let read = match asked.chain_copy_will_do {
            true => tokio::time::timeout(LONGEST_READ_BEFORE_THE_COPY, patiently)
                .await
                .unwrap_or(Err(NodeError::Timeout("the vault's server"))),
            false => patiently.await,
        };
        let (loaded, no_log) = match read {
            Ok(loaded) => (loaded, None),
            Err(error) => match node::log_from_copy(relay, material) {
                Ok(Some((log, state))) => ((log, with_kept_cancels(state, me, files)), Some(error)),
                _ => return Err(error.into()),
            },
        };
        let mut desk = Self::open_with(relay, me, material, server, files, asked, loaded).await?;
        desk.no_log = no_log;
        Ok(desk)
    }

    pub fn no_log(&mut self) -> Option<NodeError> {
        self.no_log.take()
    }

    async fn open_with(
        relay: &'a RelayClient,
        me: &'a Identity,
        material: &'a VaultMaterial,
        server: &'a mut S,
        files: &'a VaultFiles,
        asked: Asked,
        (log, state): (Chain, VaultState),
    ) -> Result<Desk<'a, S>, PayError> {
        let past = past_of(relay, material);
        let viewer = Viewer::member(me);
        let reading =
            Reading::open(server, material.into(), viewer, state, past, files, asked).await?;
        Ok(Self {
            no_log: None,
            earlier_files: None,
            rooms: Mutex::default(),
            refused: Mutex::default(),
            relay,
            relay_before: relay_before(relay, material),
            me,
            material,
            server,
            files,
            seed: member_seed(me),
            log,
            reading,
        })
    }

    pub async fn resend_earlier(&mut self, earlier: &VaultFiles) -> Result<Vec<Tried>, PayError> {
        self.keep_earlier(earlier);
        let Some(before) = self.material.before.as_deref() else {
            return Ok(Vec::new());
        };
        let now = self.facts.now_secs;
        if self.waiting_before().is_empty() {
            return resend_earlier(self.server, self.material, earlier, now).await;
        }
        let there = self.relay_before.as_ref().unwrap_or(self.relay);
        let mut old = Box::pin(Desk::open_with_or_without_the_relay(
            there,
            self.me,
            before,
            &mut *self.server,
            earlier,
            now,
        ))
        .await?;
        Box::pin(old.sync(&mut rand::rngs::OsRng)).await
    }

    pub fn keep_earlier(&mut self, earlier: &VaultFiles) {
        self.earlier_files = Some(earlier.clone());
    }

    pub async fn read_log_before(&mut self) {
        let Some(before) = self.material.before.as_deref() else {
            return;
        };
        if self.waiting_before().is_empty() {
            return;
        }
        let there = self.relay_before.as_ref().unwrap_or(self.relay);
        match Box::pin(node::load_state(there, self.me, before)).await {
            Ok((_, newer)) => {
                let is_same = |state: &&mut VaultState| {
                    state.descriptor.vault_id == newer.descriptor.vault_id
                };
                if let Some(state) = self.reading.earlier.iter_mut().find(is_same) {
                    *state = newer;
                }
                let Reading { facts, earlier, .. } = &mut self.reading;
                facts.count_what_was_approved_before(earlier);
            }
            Err(error) => tracing::warn!("reading the earlier vault's log: {error}"),
        }
    }

    async fn desk_before(&mut self) -> Result<Option<Desk<'_, S>>, PayError> {
        let Some((before, files)) = self
            .material
            .before
            .as_deref()
            .zip(self.earlier_files.as_ref())
        else {
            return Ok(None);
        };
        let now = self.facts.now_secs;
        Box::pin(Desk::open_to_cancel(
            self.relay_before.as_ref().unwrap_or(self.relay),
            self.me,
            before,
            &mut *self.server,
            files,
            now,
        ))
        .await
        .map(Some)
    }
}

struct Likelihood {
    id: TxId,
    author: [u8; 32],
    is_mine: bool,
    approvals: usize,
    outflow: u64,
    order: u64,
}

fn each_author_in_turn(mut given_up: Vec<Likelihood>) -> Vec<TxId> {
    given_up.sort_by_key(|one| {
        let size = (one.is_mine, one.approvals, one.outflow);
        (Reverse(size), one.order)
    });
    let mut of_each_author: BTreeMap<[u8; 32], usize> = BTreeMap::new();
    let mut placed: Vec<_> = given_up
        .into_iter()
        .map(|one| {
            let turn = of_each_author.entry(one.author).or_default();
            *turn += 1;
            ((!one.is_mine, *turn), one.id)
        })
        .collect();
    placed.sort_by_key(|(place, _)| *place);
    placed.into_iter().map(|(_, id)| id).collect()
}

impl Reading {
    pub fn state(&self) -> &VaultState {
        &self.state
    }

    fn is_only_before(&self, id: &TxId) -> bool {
        self.state.payment(id).is_none()
            && self
                .state_before()
                .is_some_and(|state| state.payment(id).is_some())
    }

    pub fn terms_before(&self, id: &TxId) -> Option<TermsBefore> {
        if !self.is_only_before(id) {
            return None;
        }
        let payment = self.facts.shown(self.state_before()?, id)?;
        let Purpose::Pay(payees) = &payment.purpose else {
            return None;
        };
        let fee = payment.fee()?;
        let paid: u64 = payees.iter().map(|payee| payee.amount).sum();
        let spent: u64 = payment.live.values.iter().sum();
        let public = |payee: &PayeeTerms| {
            paid_as(&self.facts.network, &payee.address) != Some(PaidAs::Shielded)
        };
        Some(TermsBefore {
            fee,
            change: spent.checked_sub(paid)?.checked_sub(fee)?,
            is_public: payees.iter().any(public),
            waits: payment.live.waits,
            is_approved: payment.is_fully_approved(),
        })
    }

    pub fn state_before(&self) -> Option<&VaultState> {
        let before = self.before?;
        self.earlier
            .iter()
            .find(|state| state.descriptor.vault_id == before)
    }

    pub fn waiting_before(&self) -> Vec<(&LoggedPayment, PaymentStatus)> {
        let Some(state) = self.state_before() else {
            return Vec::new();
        };
        self.facts
            .shown_payments(state)
            .into_iter()
            .map(|payment| (payment, self.facts.status(state, payment)))
            .filter(|(_, status)| {
                matches!(
                    status,
                    PaymentStatus::Open
                        | PaymentStatus::Waiting { .. }
                        | PaymentStatus::Approved
                        | PaymentStatus::Cancelled
                        | PaymentStatus::CantTellYet
                )
            })
            .collect()
    }

    pub fn earlier_states(&self) -> &[VaultState] {
        &self.earlier
    }

    pub fn chain(&self) -> &ChainView {
        &self.facts.view
    }

    pub fn network(&self) -> &ZafeNetwork {
        &self.facts.network
    }

    pub fn rules(&self) -> Option<Rules> {
        self.facts.policy(&self.state).in_force(self.facts.height())
    }

    pub fn approve_by(&self, payment: &LoggedPayment) -> Option<u32> {
        self.facts.approve_by(&self.state, &payment.live)
    }

    pub fn last_approval_before(&self, sends_at: u32) -> u32 {
        self.facts.last_approval_before(&self.state, sends_at)
    }

    pub fn counted(&self) -> Result<u64, PayError> {
        let Some(rules) = self.rules() else {
            return Ok(0);
        };
        let nothing = ThisPayment {
            id: TxId::from_bytes([0; 32]),
            order: 0,
            coins: &[],
            outflow: 0,
        };
        Ok(period_total(
            &self.facts.left(),
            (&self.facts.live(&self.state), &[]),
            &nothing,
            &self.my_id()?,
            (self.facts.height(), self.facts.known_to()),
            rules.period,
        ))
    }

    pub fn rule_book(&self) -> RuleBook {
        self.facts.policy(&self.state)
    }

    pub fn competing(&self, coins: &[CoinId]) -> Vec<TxId> {
        self.shown_payments()
            .into_iter()
            .filter(|other| other.live.shares_a_coin(coins) && !other.is_taken_back())
            .filter(|other| {
                matches!(
                    self.status(other),
                    PaymentStatus::Open | PaymentStatus::Waiting { .. } | PaymentStatus::Approved
                )
            })
            .map(|other| other.live.id)
            .collect()
    }

    pub fn status(&self, payment: &LoggedPayment) -> PaymentStatus {
        match self.facts.status(&self.state, payment) {
            PaymentStatus::Waiting { .. } | PaymentStatus::Approved
                if self.keeps_its_cancel(payment) =>
            {
                PaymentStatus::Cancelled
            }
            status => status,
        }
    }

    fn keeps_its_cancel(&self, payment: &LoggedPayment) -> bool {
        payment
            .cancel
            .as_ref()
            .is_some_and(|cancel| self.files.has_ready(&cancel.id))
    }

    pub fn payments(&self) -> Vec<(&LoggedPayment, PaymentStatus)> {
        let mut payments: Vec<_> = self
            .one_record_each(&self.state)
            .map(|payment| (payment.as_ref(), self.status(payment)))
            .collect();
        payments.sort_by_key(|(payment, _)| payment.index);
        payments
    }

    pub(crate) fn shown_payments(&self) -> Vec<&LoggedPayment> {
        self.facts.shown_payments(&self.state)
    }

    pub fn replaced_by(&self, state: &VaultState, payment: &LoggedPayment) -> Vec<TxId> {
        self.facts.replaced_by(state, payment)
    }

    pub fn proposed_again(
        &self,
        state: &VaultState,
        payment: &LoggedPayment,
    ) -> Option<ProposedAgain> {
        let Purpose::Pay(payees) = &payment.purpose else {
            return None;
        };
        let again = self
            .shown_payments_in(state)
            .into_iter()
            .filter(|other| other.index > payment.index)
            .filter(|other| other.replaces.contains(&payment.live.id))
            .filter(|other| other.live.shares_a_coin(&payment.live.coins))
            .filter(|other| pays_the_same(&self.facts.network, other, payees))
            .filter(|other| other.is_fully_approved() || self.facts.is_true(other))
            .filter(|other| {
                matches!(
                    self.facts.status(state, other),
                    PaymentStatus::Open
                        | PaymentStatus::Waiting { .. }
                        | PaymentStatus::Approved
                        | PaymentStatus::Mined { .. }
                )
            })
            .max_by_key(|other| other.index)?;
        Some(ProposedAgain {
            id: again.live.id,
            author: again.author,
            i_approved: self.facts.is_approved_here(again),
        })
    }

    pub fn shown_in<'s>(&self, state: &'s VaultState, id: &TxId) -> Option<&'s LoggedPayment> {
        self.facts.shown(state, id)
    }

    pub fn record_for<'s>(
        &self,
        state: &'s VaultState,
        id: &TxId,
    ) -> Option<&'s std::sync::Arc<LoggedPayment>> {
        self.shown_in(state, id)
            .and_then(|known| state.payments.get(&known.record))
            .or_else(|| state.payment(id))
    }

    pub fn one_record_each<'a>(
        &'a self,
        state: &'a VaultState,
    ) -> impl Iterator<Item = &'a std::sync::Arc<LoggedPayment>> {
        state
            .transactions
            .keys()
            .filter_map(move |id| self.record_for(state, &TxId::from_bytes(*id)))
    }

    pub fn shown_payments_in<'s>(&self, state: &'s VaultState) -> Vec<&'s LoggedPayment> {
        self.facts.shown_payments(state)
    }

    pub(crate) fn my_id(&self) -> Result<zafe_bonsai::keys::MemberId, PayError> {
        Ok(self.viewer.key_in(self.facts.vault())?.public_key)
    }

    fn every_payment(&self) -> Vec<EveryRecord<'_>> {
        self.facts.every_payment(&self.state)
    }

    fn cancels_asked_of_others(&self) -> Vec<Stop> {
        self.every_payment()
            .into_iter()
            .filter(|payment| self.facts.is_live(&payment.shown().live))
            .flat_map(|payment| payment.records)
            .filter(|record| record.purpose == Purpose::ToOurselves)
            .map(|record| Stop {
                id: record.live.id,
                stopped: Facts::named_in(&self.state, record),
                is_agreed: record.is_fully_approved(),
            })
            .filter(|stop| !stop.stopped.is_empty())
            .collect()
    }

    fn being_cancelled_by_others(&self) -> Vec<TxId> {
        let is_agreed = |id: &TxId| {
            let known = self.facts.every_record(&self.state, id);
            known.is_some_and(|payment| payment.any(LoggedPayment::is_fully_approved))
        };
        let mut open = Vec::new();
        for mut stop in self.cancels_asked_of_others() {
            stop.stopped.retain(|id| !is_agreed(id));
            if !is_agreed(&stop.id) && !stop.stopped.is_empty() {
                open.append(&mut stop.stopped);
                open.push(stop.id);
            }
        }
        open
    }

    fn is_given_up(&self, payment: &EveryRecord) -> bool {
        payment.any(|record| self.facts.may_have_run_out(record)) || self.was_never_agreed(payment)
    }

    fn was_never_agreed(&self, payment: &EveryRecord) -> bool {
        let is_settled = |record: &LoggedPayment| {
            self.state.is_approved(record) || self.state.can_send_cancel(record)
        };
        let is_let_go = |record: &LoggedPayment| {
            matches!(
                self.status(record),
                PaymentStatus::Declined | PaymentStatus::NotApprovedInTime
            )
        };
        let is_over = payment.any(LoggedPayment::is_taken_back)
            || (payment.any(is_let_go) && !payment.any(LoggedPayment::is_cancelled));
        is_over && !payment.any(is_settled) && self.facts.is_live(&payment.shown().live)
    }

    fn cancelling(&self) -> impl Iterator<Item = EveryRecord<'_>> {
        let mut agreed = self.cancels_asked_of_others();
        agreed.retain(|stop| stop.is_agreed);
        self.every_payment().into_iter().filter(move |payment| {
            let is_stopped = |stop: &Stop| stop.stopped.contains(&payment.id());
            self.is_worth_waiting_for(payment)
                || (agreed.iter().any(is_stopped) && self.facts.is_live(&payment.shown().live))
        })
    }

    fn cancelling_before(&self) -> impl Iterator<Item = EveryRecord<'_>> {
        self.earlier.iter().flat_map(|state| {
            let is_running = |payment: &EveryRecord| {
                payment.any(|record| {
                    self.facts.status(state, record) == PaymentStatus::Cancelled
                        && self.facts.still_counts(record)
                        && self.facts.can_be_cancelled(record)
                })
            };
            let is_signed = |payment: &EveryRecord| payment.any(|record| self.facts.stands(record));
            self.facts
                .every_payment(state)
                .into_iter()
                .filter(is_running)
                .filter(is_signed)
        })
    }

    fn is_worth_waiting_for(&self, payment: &EveryRecord) -> bool {
        let is_being_cancelled = payment.any(|record| {
            self.status(record) == PaymentStatus::Cancelled
                && self.facts.still_counts(record)
                && self.facts.can_be_cancelled(record)
        });
        let is_signed = payment.any(|record| self.facts.stands(record));
        is_being_cancelled && (is_signed || self.is_its_authors_first_today(payment.shown()))
    }

    fn is_its_authors_first_today(&self, payment: &LoggedPayment) -> bool {
        let history = &self.facts.view.history;
        !self.shown_payments().into_iter().any(|other| {
            let live = &other.live;
            let ended = history
                .mined_at(&live.id)
                .or_else(|| history.spent_elsewhere(&live.id, &live.coins))
                .unwrap_or(live.expiry);
            other.author == payment.author
                && other.index < payment.index
                && other.is_cancelled()
                && ended.saturating_add(BLOCKS_PER_DAY) > self.facts.height()
        })
    }

    pub(crate) fn given_up(&self) -> Vec<TxId> {
        self.every_payment()
            .into_iter()
            .filter(|payment| self.is_given_up(payment))
            .map(|payment| payment.id())
            .collect()
    }

    fn pays_one_of(&self, payment: &EveryRecord, payees: &[PayeeTerms]) -> bool {
        let theirs = payment.payees(&self.facts.network);
        let payees = payee_ids(&self.facts.network, payees);
        theirs.iter().any(|payee| payees.contains(payee))
    }

    fn refused_here(&self, payees: &[PayeeTerms]) -> Vec<TxId> {
        let ended = self.facts.ended(&self.state);
        let is_refused = |payment: &LoggedPayment| {
            let theirs = match &payment.purpose {
                Purpose::Pay(theirs) => payee_ids(&self.facts.network, theirs),
                _ => return false,
            };
            ended.iter().any(|before| {
                before.may_still_go_out
                    && before.id != payment.live.id
                    && before.pays_one_of(&theirs)
                    && !before.is_ruled_out_by(&payment.live.coins)
            })
        };
        self.every_payment()
            .into_iter()
            .filter(|payment| !payment.any(|record| self.facts.stands(record)))
            .map(|payment| payment.shown())
            .filter(|payment| self.status(payment) == PaymentStatus::Open)
            .filter(|payment| pays_the_same(&self.facts.network, payment, payees))
            .filter(|payment| is_refused(payment))
            .map(|payment| payment.live.id)
            .collect()
    }

    fn given_up_to(&self, payees: &[PayeeTerms], refused: &[TxId]) -> Vec<TxId> {
        let being_cancelled = self.being_cancelled_by_others();
        let mut given_up = self.every_payment();
        given_up.retain(|payment| {
            let id = payment.id();
            self.is_given_up(payment) || refused.contains(&id) || being_cancelled.contains(&id)
        });
        let coins: Vec<CoinId> = given_up
            .iter()
            .filter(|payment| self.pays_one_of(payment, payees))
            .flat_map(|payment| payment.coins().iter().copied())
            .collect();
        given_up
            .into_iter()
            .filter(|payment| payment.coins().iter().any(|coin| coins.contains(coin)))
            .map(|payment| payment.id())
            .collect()
    }

    fn likeliest_first(&self, ids: Vec<TxId>) -> Vec<TxId> {
        let me = self.my_id().ok();
        let given_up = ids
            .iter()
            .filter_map(|id| self.facts.every_record(&self.state, id))
            .map(|payment| {
                let shown = payment.shown();
                let approvals = payment.records.iter().map(|one| one.live.approvers.len());
                Likelihood {
                    id: payment.id(),
                    author: shown.author,
                    is_mine: me
                        .is_some_and(|me| payment.any(|one| one.live.approvers.contains(&me))),
                    approvals: approvals.max().unwrap_or(0),
                    outflow: shown.live.outflow,
                    order: shown.live.order,
                }
            });
        each_author_in_turn(given_up.collect())
    }

    fn with_a_free_coin(&self, ids: &[TxId]) -> Result<Vec<TxId>, PayError> {
        let live = self.facts.live(&self.state);
        let holds = Holds {
            live: &live,
            me: &self.my_id()?,
            known_to: self.facts.known_to(),
        };
        let mut kept = ids.to_vec();
        loop {
            let free = holds.free(&self.facts.coins(), &kept);
            let before = kept.len();
            kept.retain(|id| {
                live.iter().any(|payment| {
                    payment.id == *id && free.iter().any(|coin| payment.coins.contains(&coin.id))
                })
            });
            if kept.len() == before {
                return Ok(kept);
            }
        }
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub fn material(&self) -> &VaultMaterial {
        self.material
    }

    fn draft_replacing(
        &self,
        purpose: &Purpose,
        payees: &[Payee],
        ids: &[TxId],
    ) -> Result<(Draft, Vec<TxId>), PayError> {
        let mut count = ids.len();
        loop {
            let replaces = self.with_a_free_coin(&ids[..count])?;
            match self.draft(purpose, payees, &replaces) {
                Err(PayError::Payment(PaymentError::TooLarge { .. })) if count > 0 => count -= 1,
                drafted => {
                    return drafted
                        .map(|draft| self.naming_all_it_ends(purpose, payees, draft, replaces))
                }
            }
        }
    }

    fn naming_all_it_ends(
        &self,
        purpose: &Purpose,
        payees: &[Payee],
        mut draft: Draft,
        mut replaces: Vec<TxId>,
    ) -> (Draft, Vec<TxId>) {
        let given_up: Vec<EveryRecord<'_>> = self
            .every_payment()
            .into_iter()
            .filter(|payment| self.is_given_up(payment))
            .collect();
        loop {
            let ended = given_up
                .iter()
                .filter(|payment| payment.shown().live.shares_a_coin(&draft.coins))
                .map(EveryRecord::id)
                .filter(|id| !replaces.contains(id));
            let all: Vec<TxId> = replaces.iter().copied().chain(ended).collect();
            let is_fine = all.len() == replaces.len()
                || self
                    .facts
                    .check(&self.state, &self.seed, &draft.pczt, purpose, &all)
                    .is_ok();
            if is_fine {
                return (draft, all);
            }
            match self.draft(purpose, payees, &all) {
                Ok(next) => (draft, replaces) = (next, all),
                Err(_) => return (draft, replaces),
            }
        }
    }
}

impl Reading {
    pub fn balance(&self) -> Result<Balance, PayError> {
        let given_up = self.given_up();
        let live: Vec<Live> = self
            .facts
            .live(&self.state)
            .into_iter()
            .filter(|live| !given_up.contains(&live.id))
            .collect();
        let holds = Holds {
            live: &live,
            me: &self.my_id()?,
            known_to: self.facts.known_to(),
        };
        Ok(payment::balance(
            &self.facts.view.chain,
            self.facts.vault(),
            &self.facts.coins(),
            &holds,
            self.facts.height(),
        )?)
    }

    pub(crate) fn find(&self, id: &TxId) -> Result<&LoggedPayment, PayError> {
        self.facts
            .shown(&self.state, id)
            .or_else(|| self.state.payment(id).map(AsRef::as_ref))
            .ok_or(PayError::UnknownPayment)
    }

    pub fn review_watched(&self, id: &TxId) -> Result<Checked, PayError> {
        self.review_as(&self.viewer, id)
    }

    fn review_as(&self, who: &impl OwnKey, id: &TxId) -> Result<Checked, PayError> {
        let payment = self.find(id)?;
        self.facts.check_logged(
            &self.state,
            who,
            payment,
            &self.facts.replaced_by(&self.state, payment),
        )
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub fn review(&self, id: &TxId) -> Result<Checked, PayError> {
        self.review_as(&self.seed, id)
    }

    fn build(
        &self,
        payees: &[Payee],
        replaces: &[TxId],
        instead_of: &[Ended],
        delay: Option<Delay>,
    ) -> Result<Proposal, PayError> {
        let mut proposal = self.build_ahead(payees, replaces, instead_of, delay, 0)?;
        for blocks in 1..=REPEATS {
            if self.state.payment(&proposal.id).is_none() {
                break;
            }
            proposal = self.build_ahead(payees, replaces, instead_of, delay, blocks)?;
        }
        Ok(proposal)
    }

    fn build_ahead(
        &self,
        payees: &[Payee],
        replaces: &[TxId],
        instead_of: &[Ended],
        delay: Option<Delay>,
        blocks: u32,
    ) -> Result<Proposal, PayError> {
        let live = self.facts.live(&self.state);
        let me = self.my_id()?;
        let holds = Holds {
            live: &live,
            me: &me,
            known_to: self.facts.known_to(),
        };
        let from = match delay {
            Some(_) => self.facts.wait_from(),
            None => self.facts.height(),
        };
        let timing = Timing {
            tip: Tip {
                height: from.saturating_add(blocks),
                ..self.facts.view.tip
            },
            window: self.facts.window,
            delay,
        };
        let chain = &self.facts.view.chain;
        let vault = self.facts.vault();
        let coins = payment::coins_for_payment(
            chain,
            vault,
            &self.facts.coins(),
            &holds,
            replaces,
            instead_of,
            payees,
            &timing,
        )?;
        Ok(payment::propose_payment(
            chain,
            vault,
            &self.facts.past(),
            &coins,
            payees,
            &timing,
            &mut zrng(),
        )?)
    }

    fn draft(
        &self,
        purpose: &Purpose,
        payees: &[Payee],
        replaces: &[TxId],
    ) -> Result<Draft, PayError> {
        let refused = |proposal: &Proposal| {
            self.facts
                .check(&self.state, &self.seed, &proposal.pczt, purpose, replaces)
                .map(drop)
        };
        let (paid_before, signed_by_few) = match purpose {
            Purpose::Pay(payees) => self.paid_before(payees)?,
            _ => (Vec::new(), Vec::new()),
        };
        let at_once = self.build(payees, replaces, &paid_before, None)?;
        let at_once = self.where_it_costs_nothing(at_once, &signed_by_few, replaces, |more| {
            self.build(payees, replaces, &[&paid_before, more].concat(), None)
        });
        match (refused(&at_once), self.rules()) {
            (Ok(()), _) => Ok(Draft::at_once(at_once)),
            (Err(PayError::Refused(why)), Some(rules)) if why == [Refusal::MustWait] => {
                let rivals = self.rivals()?;
                for count in 1..=rivals.len() {
                    let instead_of = [&paid_before, &rivals[..count]].concat();
                    match self.build(payees, replaces, &instead_of, None) {
                        Ok(either) if refused(&either).is_ok() => {
                            return Ok(Draft::at_once(either))
                        }
                        Ok(_) => {}
                        Err(_) => break,
                    }
                }
                let later = self.build(payees, replaces, &paid_before, Some(rules.delay))?;
                let later = self.where_it_costs_nothing(later, &signed_by_few, replaces, |more| {
                    let instead_of = [&paid_before, more].concat();
                    self.build(payees, replaces, &instead_of, Some(rules.delay))
                });
                refused(&later)?;
                Ok(Draft {
                    pczt: later.pczt,
                    coins: later.coins,
                    waits: true,
                })
            }
            (Err(error), _) => Err(error),
        }
    }

    fn where_it_costs_nothing(
        &self,
        plain: Proposal,
        signed_by_few: &[Ended],
        replaces: &[TxId],
        build: impl Fn(&[Ended]) -> Result<Proposal, PayError>,
    ) -> Proposal {
        let claimed: BTreeSet<CoinId> = self
            .facts
            .live(&self.state)
            .iter()
            .filter(|payment| !replaces.contains(&payment.id))
            .filter(|payment| payment.can_be_mined(self.facts.known_to()))
            .flat_map(|payment| payment.coins.iter().copied())
            .collect();
        let count_claimed =
            |coins: &[CoinId]| coins.iter().filter(|coin| claimed.contains(coin)).count();
        let (mut best, mut taken) = (plain, Vec::new());
        for ended in signed_by_few {
            if ended.is_ruled_out_by(&best.coins) {
                taken.push(ended.clone());
                continue;
            }
            let more = [taken.as_slice(), std::slice::from_ref(ended)].concat();
            match build(&more) {
                Ok(with)
                    if with.fee <= best.fee
                        && with.coins.len() <= best.coins.len()
                        && count_claimed(&with.coins) <= count_claimed(&best.coins) =>
                {
                    (best, taken) = (with, more);
                }
                _ => {}
            }
        }
        best
    }

    fn with_a_free_coin_left(&self) -> Result<Vec<Ended>, PayError> {
        let live = self.facts.live(&self.state);
        let holds = Holds {
            live: &live,
            me: &self.my_id()?,
            known_to: self.facts.known_to(),
        };
        let free = holds.free(&self.facts.coins(), &[]);
        let mut ended = self.facts.ended(&self.state);
        ended.retain(|payment| free.iter().any(|coin| payment.is_ruled_out_by(&[coin.id])));
        Ok(ended)
    }

    fn paid_before(&self, payees: &[PayeeTerms]) -> Result<(Vec<Ended>, Vec<Ended>), PayError> {
        let payees = payee_ids(&self.facts.network, payees);
        let mut ended = self.with_a_free_coin_left()?;
        ended.retain(|payment| payment.pays_one_of(&payees));
        let (required, mut signed_by_few): (Vec<Ended>, Vec<Ended>) = ended
            .into_iter()
            .partition(|payment| payment.may_still_go_out);
        signed_by_few.truncate(MOST_REPLACED);
        Ok((required, signed_by_few))
    }

    fn rivals(&self) -> Result<Vec<Ended>, PayError> {
        let me = self.my_id()?;
        let live = self.facts.live(&self.state);
        let holds = Holds {
            live: &live,
            me: &me,
            known_to: self.facts.known_to(),
        };
        let free = holds.free(&self.facts.coins(), &[]);
        let mut rivals = self.facts.ended(&self.state);
        let still_live = live
            .iter()
            .filter(|payment| !payment.waits && !payment.holds_for(&me, holds.known_to))
            .filter(|payment| !rivals.iter().any(|ended| ended.id == payment.id))
            .map(|payment| Ended {
                id: payment.id,
                coins: payment.coins.clone(),
                only_without_it: Vec::new(),
                cant_be_beside: Vec::new(),
                outflow: payment.outflow,
                payees: Vec::new(),
                may_still_go_out: true,
            })
            .collect::<Vec<_>>();
        rivals.extend(still_live);
        rivals.retain(|payment| {
            payment.outflow > 0 && free.iter().any(|coin| payment.is_ruled_out_by(&[coin.id]))
        });
        rivals.sort_by_key(|payment| (Reverse(payment.outflow), payment.id));
        rivals.truncate(MOST_RIVALS);
        Ok(rivals)
    }

    fn plan(&self, payees: Vec<PayeeTerms>) -> Result<Plan, PayError> {
        let same_payee = self
            .cancelling()
            .find(|payment| self.pays_one_of(payment, &payees));
        if let Some(blocking) = same_payee {
            return Err(PayError::CancelFirst(blocking.id()));
        }
        self.not_while_cancelling_before(&payees)?;
        let (pczt, purpose, replaces) = self
            .plan_around(payees)
            .map_err(|error| self.name_what_may_still_go_out(error))?;
        let coins = self
            .facts
            .check(&self.state, &self.seed, &pczt, &purpose, &replaces)?
            .coins;
        let same_coins = self
            .cancelling()
            .find(|payment| payment.shown().live.shares_a_coin(&coins));
        if let Some(blocking) = same_coins {
            return Err(PayError::CancelFirst(blocking.id()));
        }
        Ok((pczt, purpose, replaces))
    }

    fn name_what_may_still_go_out(&self, error: PayError) -> PayError {
        let named = match &error {
            PayError::Refused(why) => why.iter().find_map(|refusal| match refusal {
                Refusal::MaySendTwice(id) => Some(*id),
                _ => None,
            }),
            _ => None,
        };
        let logs = std::iter::once(&self.state).chain(&self.earlier);
        let known = named.and_then(|id| logs.into_iter().find_map(|state| state.payment(&id)));
        match known {
            Some(payment) => PayError::MaySendTwice {
                payment: payment.live.id,
                until: self.height_past(payment.live.expiry),
            },
            None => error,
        }
    }

    fn not_while_cancelling_before(&self, payees: &[PayeeTerms]) -> Result<(), PayError> {
        let mut same_payee = self
            .cancelling_before()
            .filter(|payment| self.pays_one_of(payment, payees));
        match same_payee.next() {
            Some(blocking) => Err(PayError::CancelFirst(blocking.id())),
            None => Ok(()),
        }
    }

    fn plan_around(&self, payees: Vec<PayeeTerms>) -> Result<Plan, PayError> {
        let read = read_payees(&payees)?;
        let refused = self.refused_here(&payees);
        let same = self.given_up_to(&payees, &refused);
        let mut every = self.given_up();
        let also: Vec<TxId> = refused.iter().chain(&same).copied().collect();
        for id in also {
            if !every.contains(&id) {
                every.push(id);
            }
        }
        let first = |ids: Vec<TxId>| {
            let (mut now, later): (Vec<TxId>, Vec<TxId>) =
                ids.into_iter().partition(|id| refused.contains(id));
            now.extend(later);
            now
        };
        let same = first(self.likeliest_first(same));
        let every = first(self.likeliest_first(every));
        let purpose = Purpose::Pay(payees);
        self.facts.may_act(&self.state, &purpose)?;
        let most = |ids: &[TxId]| ids[..ids.len().min(MOST_REPLACED)].to_vec();
        let mut waiting = None;
        let mut refused = None;
        for ids in [most(&same), most(&every), every] {
            match self.draft_replacing(&purpose, &read, &ids) {
                Ok((draft, replaces)) if !draft.waits => {
                    return Ok((draft.pczt, purpose, replaces))
                }
                Ok(drafted) => {
                    waiting.get_or_insert(drafted);
                }
                Err(error) => {
                    refused.get_or_insert(error);
                }
            }
        }
        match (waiting, refused) {
            (Some((draft, replaces)), _) => Ok((draft.pczt, purpose, replaces)),
            (None, Some(error)) => Err(error),
            (None, None) => Err(PayError::Payment(PaymentError::NoCoins)),
        }
    }

    pub fn quote(&self, payees: Vec<PayeeTerms>) -> Result<(Checked, Vec<TxId>), PayError> {
        let (pczt, purpose, replaces) = self.plan(payees)?;
        let checked = self
            .facts
            .check(&self.state, &self.seed, &pczt, &purpose, &replaces)?;
        Ok((checked, replaces))
    }

    pub fn draft_payment(&self, payees: Vec<PayeeTerms>) -> Result<Vec<u8>, PayError> {
        let read = read_payees(&payees)?;
        Ok(self.draft(&Purpose::Pay(payees), &read, &[])?.pczt)
    }

    pub async fn pay<R: RngCore + CryptoRng>(
        &mut self,
        payees: Vec<PayeeTerms>,
        rng: &mut R,
    ) -> Result<(TxId, Vec<Tried>), PayError> {
        self.pay_on(payees, None, rng).await
    }

    pub async fn pay_as_quoted<R: RngCore + CryptoRng>(
        &mut self,
        payees: Vec<PayeeTerms>,
        shown: &Shown,
        rng: &mut R,
    ) -> Result<(TxId, Vec<Tried>), PayError> {
        self.pay_on(payees, Some(shown), rng).await
    }

    fn plan_as_shown(
        &self,
        payees: Vec<PayeeTerms>,
        shown: Option<&Shown>,
    ) -> Result<Plan, PayError> {
        let (pczt, purpose, replaces) = self.plan(payees)?;
        if let Some(shown) = shown {
            let now = self
                .facts
                .check(&self.state, &self.seed, &pczt, &purpose, &replaces)?;
            if !shown.still_describes(&now, &replaces) {
                return Err(PayError::QuoteChanged);
            }
        }
        Ok((pczt, purpose, replaces))
    }

    async fn pay_on<R: RngCore + CryptoRng>(
        &mut self,
        payees: Vec<PayeeTerms>,
        shown: Option<&Shown>,
        rng: &mut R,
    ) -> Result<(TxId, Vec<Tried>), PayError> {
        self.read_log_before().await;
        for _ in 1..PLANS {
            let (pczt, purpose, replaces) = self.plan_as_shown(payees.clone(), shown)?;
            match self.propose(pczt, purpose, replaces, rng).await {
                Err(PayError::Node(NodeError::NoLongerFine(_))) => {}
                done => return done,
            }
        }
        let (pczt, purpose, replaces) = self.plan_as_shown(payees, shown)?;
        self.propose(pczt, purpose, replaces, rng).await
    }

    fn build_cancel(&self, payment: &Checked) -> Result<Vec<u8>, PayError> {
        let tip = self.facts.view.tip;
        let proposal = payment::propose_cancel(
            &self.facts.view.chain,
            self.facts.vault(),
            &payment.coins,
            &self.facts.coins(),
            tip,
            payment.expiry.saturating_sub(tip.height),
            &mut zrng(),
        )?;
        Ok(proposal.pczt)
    }

    pub(crate) async fn propose<R: RngCore + CryptoRng>(
        &mut self,
        pczt: Vec<u8>,
        purpose: Purpose,
        replaces: Vec<TxId>,
        rng: &mut R,
    ) -> Result<(TxId, Vec<Tried>), PayError> {
        self.facts.may_act(&self.state, &purpose)?;
        let checked = self
            .facts
            .check(&self.state, &self.seed, &pczt, &purpose, &replaces)?;
        let id = checked.id();
        let mut replaces = replaces;
        replaces.retain(|replaced| *replaced != id);
        let cancel = match checked.wait {
            Some(_) => Some(self.build_cancel(&checked)?),
            None => None,
        };
        let event = VaultEvent::Payment {
            pczt,
            purpose,
            replaces: replaces.iter().map(|id| *id.as_ref()).collect(),
            cancel,
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::New(&event), rng).await?;
        let mine = self.me.public().sig_pk;
        let is_shown_as_meant = self
            .find(&id)
            .is_ok_and(|shown| self.says_it_stops(shown, &replaces, &[]));
        let my_stop = self
            .state
            .records_of(&id)
            .filter(|known| known.author == mine && known.purpose == Purpose::ToOurselves)
            .filter(|known| known.replaces == replaces && !is_shown_as_meant)
            .max_by_key(|known| known.index)
            .map(|known| known.record);
        let approved = match my_stop {
            Some(record) => self.back(&record, &replaces, rng).await,
            None => self.approve(&id, rng).await,
        };
        let tried = approved.unwrap_or_else(|error| {
            tracing::warn!("the payment is proposed but not approved yet: {error}");
            Vec::new()
        });
        Ok((id, tried))
    }

    pub(crate) async fn append<R: RngCore + CryptoRng>(
        &mut self,
        event: &VaultEvent,
        still_fine: StillFine<'_>,
        rng: &mut R,
    ) -> Result<(), PayError> {
        if let Some(error) = &self.no_log {
            if let Some(retry_after_secs) = node::relay_busy_for(error) {
                return Err(
                    NodeError::Relay(RelayClientError::RateLimited { retry_after_secs }).into(),
                );
            }
            return Err(PayError::NoLog(error.to_string()));
        }
        let Reading { facts, state, .. } = &mut self.reading;
        let (facts, seed, material) = (&*facts, &self.seed, self.material);
        let me = self.me.public().sig_pk;
        let in_the_way = std::sync::Mutex::new(None);
        let guard = |state: &VaultState| {
            let checked = match still_fine {
                StillFine::Always => return Ok(()),
                StillFine::Approving(id) => may_approve(facts, state, seed, id).map(drop),
                StillFine::Backing(record, replaces) => {
                    may_back(facts, state, seed, record, replaces).map(drop)
                }
                StillFine::New(VaultEvent::Payment {
                    pczt,
                    purpose,
                    replaces,
                    ..
                }) => {
                    let replaces: Vec<TxId> =
                        replaces.iter().map(|id| TxId::from_bytes(*id)).collect();
                    if meets_a_ready_cancel(facts, state, &replaces) {
                        return Err(NodeError::NoLongerFine("its cancel is ready".into()));
                    }
                    facts
                        .may_act(state, purpose)
                        .and_then(|()| facts.check(state, seed, pczt, purpose, &replaces))
                        .map(drop)
                }
                StillFine::New(_) => return Ok(()),
                StillFine::Moving(moving) => facts
                    .may_change(state, &me, material, &moving.change)
                    .and_then(|()| facts.checked_moves(state, seed, moving).map(drop)),
                StillFine::Forming(event, formed) => {
                    let mut ahead = state.clone();
                    let applied = ahead.apply(ahead.applied, me, event.clone());
                    let same = applied.is_ok()
                        && ahead.changes.iter().any(|change| {
                            change
                                .formed
                                .as_ref()
                                .is_some_and(|known| known.vault_hash == *formed)
                        });
                    match same {
                        true => Ok(()),
                        false => Err(PayError::Change(
                            "the vault changed while the new members were being named".into(),
                        )),
                    }
                }
            };
            checked.map_err(|error| {
                let text = error.to_string();
                if let (PayError::PaymentsInTheWay(found), Ok(mut kept)) =
                    (error, in_the_way.lock())
                {
                    *kept = Some(found);
                }
                NodeError::NoLongerFine(text)
            })
        };
        let appended = Box::pin(node::append_event_if(
            self.relay,
            self.me,
            self.material,
            &mut self.log,
            state,
            event,
            &guard,
            rng,
        ))
        .await;
        let found = in_the_way.lock().ok().and_then(|mut kept| kept.take());
        match (appended, found) {
            (Err(NodeError::NoLongerFine(_)), Some(found)) => {
                Err(PayError::PaymentsInTheWay(found))
            }
            (appended, _) => Ok(appended.map(drop)?),
        }
    }

    async fn append_when_there_is_room<R: RngCore + CryptoRng>(
        &mut self,
        event: &VaultEvent,
        rng: &mut R,
    ) -> Result<(), PayError> {
        for _ in 0..BUSY_TRIES {
            match self.append(event, StillFine::Always, rng).await {
                Err(PayError::Node(error)) if self.no_log.is_none() => {
                    let wait = node::relay_busy_for(&error).ok_or(error)?;
                    wait_for_the_relay(wait).await;
                }
                done => return done,
            }
        }
        self.append(event, StillFine::Always, rng).await
    }

    pub async fn approve<R: RngCore + CryptoRng>(
        &mut self,
        id: &TxId,
        rng: &mut R,
    ) -> Result<Vec<Tried>, PayError> {
        may_approve(&self.facts, &self.state, &self.seed, id)?;
        if let Purpose::Pay(payees) = self.find(id)?.purpose.clone() {
            self.read_log_before().await;
            self.not_while_cancelling(id, &payees)?;
            self.not_while_cancelling_before(&payees)?;
        }
        let replaces = self.facts.replaced_by(&self.state, self.find(id)?);
        let record = self.find(id)?.record;
        self.approve_as(&record, &replaces, StillFine::Approving(id), rng)
            .await
    }

    async fn approve_as<R: RngCore + CryptoRng>(
        &mut self,
        record: &RecordId,
        replaces: &[TxId],
        still_fine: StillFine<'_>,
        rng: &mut R,
    ) -> Result<Vec<Tried>, PayError> {
        let payment = self
            .state
            .payments
            .get(record)
            .ok_or(PayError::UnknownPayment)?;
        let (approval, cancel) = self
            .facts
            .approve(&self.state, &self.seed, payment, replaces)?;
        let event = VaultEvent::Approval {
            record: payment.record,
            approval: approval.encode(),
            cancel: cancel.map(|cancel| cancel.encode()),
            at: self.facts.now_secs,
        };
        self.append(&event, still_fine, rng).await?;
        self.sync(rng).await
    }

    fn not_while_cancelling(&self, id: &TxId, payees: &[PayeeTerms]) -> Result<(), PayError> {
        let coins = &self.find(id)?.live.coins;
        let blocking = self
            .cancelling()
            .filter(|payment| payment.id() != *id && !payment.shown().live.shares_a_coin(coins))
            .find(|payment| self.pays_one_of(payment, payees));
        match blocking {
            Some(blocking) => Err(PayError::CancelFirst(blocking.id())),
            None => Ok(()),
        }
    }

    pub async fn decline<R: RngCore + CryptoRng>(
        &mut self,
        id: &TxId,
        rng: &mut R,
    ) -> Result<(), PayError> {
        self.find(id)?;
        let event = VaultEvent::Decline {
            payment: *id.as_ref(),
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::Always, rng).await
    }

    pub async fn cancel<R: RngCore + CryptoRng>(
        &mut self,
        id: &TxId,
        rng: &mut R,
    ) -> Result<Cancelled, PayError> {
        if self.is_only_before(id) {
            if let Some(mut old) = self.desk_before().await? {
                return Box::pin(old.cancel(id, rng)).await;
            }
        }
        let payment = self.find(id)?;
        if payment.is_a_move() {
            return Err(PayError::PartOfAChange);
        }
        let has_moved = matches!(
            self.facts.busy(&self.state),
            Some((_, ChangeStatus::Done { .. }))
        );
        if has_moved && payment.cancel.is_none() {
            return Err(PayError::Moved);
        }
        let status = self.status(payment);
        let mine = self.me.public().sig_pk;
        let is_ready_to_stop = payment.cancel.is_some()
            && !(payment.is_cancelled() && self.state.can_send_cancel(payment));
        let mut over = None;
        match status {
            PaymentStatus::Open | PaymentStatus::Declined
                if payment.cancel.is_none() && self.state.can_be_taken_back(payment, &mine) =>
            {
                let event = VaultEvent::TakeBack {
                    record: payment.record,
                    at: self.facts.now_secs,
                };
                self.append_when_there_is_room(&event, rng).await?;
                return Ok(Cancelled::TakenBack);
            }
            PaymentStatus::Open
            | PaymentStatus::Declined
            | PaymentStatus::NotApprovedInTime
            | PaymentStatus::Cancelled
            | PaymentStatus::Waiting { .. }
            | PaymentStatus::Approved => {}
            told @ (PaymentStatus::Mined { .. }
            | PaymentStatus::CoinsSpentElsewhere { .. }
            | PaymentStatus::Expired
            | PaymentStatus::CantTellYet)
                if is_ready_to_stop && !self.facts.view.is_surely_past(payment.live.expiry) =>
            {
                over = Some(told);
            }
            PaymentStatus::Expired | PaymentStatus::CantTellYet if !self.facts.view.is_sure() => {}
            over => return Err(PayError::Over(over)),
        }
        let asked = self.stop(id, rng).await?;
        let is_on_chain = |over: &PaymentStatus| {
            matches!(
                over,
                PaymentStatus::Mined { .. } | PaymentStatus::CoinsSpentElsewhere { .. }
            )
        };
        let is_sure = self.facts.view.is_sure();
        if let Some(over) = over.filter(|over| is_sure && is_on_chain(over)) {
            return Err(PayError::Over(over));
        }
        if let Some(asked) = asked {
            return Ok(asked);
        }
        let (coin, also) = self.coin_to_take_back(id)?;
        if let Some(known) = self.way_out_of(&[*id], &also) {
            self.back_way_out(&known, rng).await?;
            return Ok(Cancelled::Replaced(known.id));
        }
        let proposal = payment::propose_cancel(
            &self.facts.view.chain.without_announcements(),
            self.facts.vault(),
            &[coin.id],
            &[coin],
            self.facts.view.tip,
            self.facts.window,
            &mut zrng(),
        )?;
        let replaces = [vec![*id], also].concat();
        let (id, _) = self
            .propose(proposal.pczt, Purpose::ToOurselves, replaces, rng)
            .await?;
        Ok(Cancelled::Replaced(id))
    }

    fn coin_to_take_back(&self, id: &TxId) -> Result<(Coin, Vec<TxId>), PayError> {
        let live = self.facts.live(&self.state);
        let me = self.my_id()?;
        let holds = Holds {
            live: &live,
            me: &me,
            known_to: self.facts.known_to(),
        };
        let its_own = &self.find(id)?.live.coins;
        let largest = |coins: Vec<Coin>| {
            coins
                .into_iter()
                .filter(|coin| its_own.contains(&coin.id))
                .max_by_key(|coin| coin.value)
        };
        let all = self.facts.coins();
        if let Some(coin) = largest(holds.free(&all, &[*id])) {
            return Ok((coin, Vec::new()));
        }
        let coin = largest(all).ok_or(PaymentError::NoCoins)?;
        Ok((coin, self.others_holding(&[*id], &[coin])?))
    }

    pub(crate) fn others_holding(
        &self,
        replaces: &[TxId],
        coins: &[Coin],
    ) -> Result<Vec<TxId>, PayError> {
        let me = self.my_id()?;
        let known_to = self.facts.known_to();
        let ids: Vec<CoinId> = coins.iter().map(|coin| coin.id).collect();
        Ok(self
            .facts
            .live(&self.state)
            .into_iter()
            .filter(|other| !replaces.contains(&other.id))
            .filter(|other| other.holds_for(&me, known_to) && other.shares_a_coin(&ids))
            .map(|other| other.id)
            .collect())
    }

    pub(crate) fn way_out_of(&self, replaces: &[TxId], also: &[TxId]) -> Option<WayOut> {
        let me = self.my_id().ok()?;
        let tip = self.facts.height();
        let replaced: Vec<&LoggedPayment> = replaces
            .iter()
            .filter_map(|id| self.state.payment(id))
            .map(AsRef::as_ref)
            .collect();
        let soonest = replaced.iter().map(|payment| payment.live.expiry).min()?;
        let long_enough = tip.saturating_add(BLOCKS_PER_DAY.min(self.facts.window / 2));
        let replaced_by = |other: &LoggedPayment| -> Vec<TxId> {
            let shares = |id: &&TxId| {
                let known = self.state.payment(id);
                **id != other.live.id
                    && known.is_some_and(|known| known.live.shares_a_coin(&other.live.coins))
            };
            replaces
                .iter()
                .chain(also)
                .filter(shares)
                .copied()
                .collect()
        };
        let mut found: Vec<&LoggedPayment> = self
            .state
            .payments
            .values()
            .map(AsRef::as_ref)
            .filter(|other| {
                other.purpose == Purpose::ToOurselves
                    && other.live.expiry >= soonest.min(long_enough)
                    && self.facts.is_live(&other.live)
                    && !other.is_taken_back()
                    && replaced
                        .iter()
                        .all(|payment| payment.live.shares_a_coin(&other.live.coins))
                    && self.says_it_stops(other, replaces, also)
            })
            .filter(|other| {
                let mine = replaced_by(other);
                other.live.approvers.contains(&me)
                    || may_back(&self.facts, &self.state, &self.seed, &other.record, &mine).is_ok()
            })
            .collect();
        found.sort_by_key(|other| (Reverse(other.live.approvers.len()), other.index));
        found.first().map(|other| WayOut {
            id: other.live.id,
            record: other.record,
            replaces: replaced_by(other),
        })
    }

    fn says_it_stops(&self, other: &LoggedPayment, stopped: &[TxId], also: &[TxId]) -> bool {
        let is_a_move = |id: &TxId| self.state.records_of(id).any(|known| known.is_a_move());
        let is_asked_for = |id: &TxId| stopped.contains(id) || also.contains(id);
        let named = Facts::named_in(&self.state, other);
        stopped.iter().all(|id| named.contains(id))
            && other
                .replaces
                .iter()
                .all(|id| is_asked_for(id) || !is_a_move(id))
    }

    pub(crate) async fn back_way_out<R: RngCore + CryptoRng>(
        &mut self,
        way_out: &WayOut,
        rng: &mut R,
    ) -> Result<(), PayError> {
        let me = self.my_id()?;
        let known = self.state.payments.get(&way_out.record);
        if known.is_some_and(|known| known.live.approvers.contains(&me)) {
            return Ok(());
        }
        self.back(&way_out.record, &way_out.replaces, rng)
            .await
            .map(drop)
    }

    async fn back<R: RngCore + CryptoRng>(
        &mut self,
        record: &RecordId,
        replaces: &[TxId],
        rng: &mut R,
    ) -> Result<Vec<Tried>, PayError> {
        let still_fine = StillFine::Backing(record, replaces);
        self.approve_as(record, replaces, still_fine, rng).await
    }

    async fn back_cancels<R: RngCore + CryptoRng>(&mut self, rng: &mut R) {
        let Ok(me) = self.my_id() else {
            return;
        };
        let short: Vec<TxId> = self
            .shown_payments()
            .into_iter()
            .filter(|payment| {
                payment.is_cancelled()
                    && !self.state.can_send_cancel(payment)
                    && !self.facts.view.is_surely_past(payment.live.expiry)
            })
            .filter(|payment| {
                let signed = |cancel: &ReadyCancel| cancel.is_signed_by(&me);
                !payment.cancel.as_ref().is_some_and(signed)
            })
            .map(|payment| payment.live.id)
            .collect();
        for id in short {
            if let Err(error) = self.sign_cancel(&id, rng).await {
                tracing::warn!("signing a cancel someone asked for: {error}");
            }
        }
    }

    async fn sign_cancel<R: RngCore + CryptoRng>(
        &mut self,
        id: &TxId,
        rng: &mut R,
    ) -> Result<(), PayError> {
        let payment = self.find(id)?;
        let Some(cancel) = &payment.cancel else {
            return Ok(());
        };
        let signature = self
            .facts
            .approve_cancel(&self.state, &self.seed, payment, cancel)?;
        let event = VaultEvent::Cancel {
            record: payment.record,
            signature: Some(signature.encode()),
            at: self.facts.now_secs,
        };
        self.append_when_there_is_room(&event, rng).await
    }

    async fn stop<R: RngCore + CryptoRng>(
        &mut self,
        id: &TxId,
        rng: &mut R,
    ) -> Result<Option<Cancelled>, PayError> {
        let payment = self.find(id)?;
        let Some(cancel) = &payment.cancel else {
            return Ok(None);
        };
        let cancel_id = cancel.id;
        let kept = self.keep_cancel(payment, cancel)?;
        let mut tried = Vec::new();
        if kept {
            tried = send_kept(self.server, &self.reading.facts, self.files).await?;
        }
        match self.log_cancel(id, rng).await {
            Ok(()) => {}
            Err(error) if kept => {
                tracing::warn!("the cancel is on its way and isn't in the log yet: {error}");
                return Ok(Some(Cancelled::Asked {
                    missing: 0,
                    refused: self.refusal_of(&cancel_id, tried),
                }));
            }
            Err(error) => return Err(error),
        }
        tried.extend(self.sync(rng).await?);
        let payment = self.find(id)?;
        if self.state.is_approved(payment) && !self.state.can_send_cancel(payment) {
            return Ok(None);
        }
        let required = usize::from(self.facts.vault().required());
        Ok(payment.cancel.as_ref().map(|cancel| {
            let missing = required.saturating_sub(cancel.signatures.len());
            Cancelled::Asked {
                missing,
                refused: match missing {
                    0 => self.refusal_of(&cancel.id, tried),
                    _ => None,
                },
            }
        }))
    }

    fn refusal_of(&self, cancel: &TxId, tried: Vec<Tried>) -> Option<NotSent> {
        let results: Vec<SendResult> = tried
            .into_iter()
            .filter(|tried| tried.payment == *cancel)
            .map(|tried| tried.result)
            .collect();
        if results.contains(&SendResult::Accepted)
            || self.facts.view.history.mined_at(cancel).is_some()
        {
            return None;
        }
        let why = results.into_iter().rev().find_map(refusal);
        Some(why.unwrap_or(NotSent {
            because: NotSentBecause::NoAnswer,
            said: None,
        }))
    }

    fn keep_cancel(&self, payment: &LoggedPayment, cancel: &ReadyCancel) -> Result<bool, PayError> {
        if self.has_kept(&cancel.id) {
            return Ok(true);
        }
        let mut signatures = cancel.signatures.clone();
        if !cancel.is_signed_by(&self.my_id()?) {
            let mine = self
                .facts
                .approve_cancel(&self.state, &self.seed, payment, cancel);
            match mine {
                Ok(mine) => signatures.push(mine),
                Err(error) => tracing::warn!("signing a cancel: {error}"),
            }
        }
        if signatures.len() < usize::from(payment.vault.required()) {
            return Ok(false);
        }
        self.files
            .keep_ready(&self.finish_cancel(payment, cancel, &signatures)?)?;
        self.files.forget_ready(payment.live.id.as_ref())?;
        Ok(true)
    }

    async fn log_cancel<R: RngCore + CryptoRng>(
        &mut self,
        id: &TxId,
        rng: &mut R,
    ) -> Result<(), PayError> {
        let me = self.my_id()?;
        let payment = self.find(id)?;
        let is_signed = payment
            .cancel
            .as_ref()
            .is_some_and(|cancel| cancel.is_signed_by(&me));
        if !is_signed {
            match self.sign_cancel(id, rng).await {
                Ok(()) => return Ok(()),
                Err(PayError::Node(error)) if node::relay_may_answer_later(&error) => {
                    return Err(error.into())
                }
                Err(error) => tracing::warn!("signing a cancel: {error}"),
            }
        }
        if self.find(id)?.is_cancelled() {
            return Ok(());
        }
        let event = VaultEvent::Cancel {
            record: self.find(id)?.record,
            signature: None,
            at: self.facts.now_secs,
        };
        self.append_when_there_is_room(&event, rng).await
    }

    async fn log_kept_cancels<R: RngCore + CryptoRng>(&mut self, rng: &mut R) {
        let unlogged: Vec<TxId> = self
            .shown_payments()
            .into_iter()
            .filter(|payment| !payment.is_cancelled())
            .filter(|payment| {
                payment
                    .cancel
                    .as_ref()
                    .is_some_and(|cancel| self.files.has_ready(&cancel.id))
            })
            .map(|payment| payment.live.id)
            .collect();
        for id in unlogged {
            if let Err(error) = self.log_cancel(&id, rng).await {
                tracing::warn!("noting a sent cancel in the log: {error}");
            }
        }
    }

    pub async fn change_policy<R: RngCore + CryptoRng>(
        &mut self,
        rules: Option<Rules>,
        rng: &mut R,
    ) -> Result<[u8; 32], PayError> {
        let change = self.facts.policy(&self.state).propose(
            rules,
            self.facts.height(),
            self.facts.wait_from(),
        )?;
        let hash = change.hash();
        if self.policy_change(&hash).is_ok() {
            self.approve_policy_change(&hash, rng).await?;
            return Ok(hash);
        }
        let signature = self.sign_policy_change(&change)?;
        let event = VaultEvent::PolicyChange {
            change: PolicyChangeTerms::of(&change),
            signature,
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::Always, rng).await?;
        Ok(hash)
    }

    fn policy_change(&self, hash: &[u8; 32]) -> Result<&PolicyChange, PayError> {
        self.state
            .policy_changes
            .iter()
            .map(|logged| &logged.change)
            .find(|change| change.hash() == *hash)
            .ok_or(PayError::UnknownPolicyChange)
    }

    pub async fn decline_policy_change<R: RngCore + CryptoRng>(
        &mut self,
        hash: &[u8; 32],
        rng: &mut R,
    ) -> Result<DeclineAnswer, PayError> {
        let me = self.my_pk();
        let mut known = self.state.policy_changes.iter();
        let logged = known
            .find(|logged| logged.change.hash() == *hash)
            .ok_or(PayError::UnknownPolicyChange)?;
        if logged.approved_at.iter().any(|(who, _)| *who == me) {
            return Ok(DeclineAnswer::ApprovalStands);
        }
        if logged.declined.iter().any(|(who, _)| *who == me) {
            return Ok(DeclineAnswer::Declined);
        }
        let event = VaultEvent::PolicyDecline {
            change: *hash,
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::Always, rng).await?;
        Ok(DeclineAnswer::Declined)
    }

    fn sign_policy_change(&self, change: &PolicyChange) -> Result<Vec<u8>, PayError> {
        if self.facts.view.clock == Clock::Ahead {
            return Err(PayError::OffTheClock);
        }
        self.facts.may_change_policy(&self.state)?;
        self.facts.policy(&self.state).may_sign(
            change,
            self.facts.view.tip,
            self.facts.wait_from(),
            self.facts.now_secs,
        )?;
        Ok(change.sign(self.facts.vault(), &self.seed)?.signature)
    }

    pub async fn approve_policy_change<R: RngCore + CryptoRng>(
        &mut self,
        hash: &[u8; 32],
        rng: &mut R,
    ) -> Result<(), PayError> {
        let signature = self.sign_policy_change(self.policy_change(hash)?)?;
        let event = VaultEvent::PolicyApproval {
            change: *hash,
            signature,
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::Always, rng).await?;
        note_changes(&mut self.reading.facts, &self.reading.state, self.files)
    }

    pub async fn sync<R: RngCore + CryptoRng>(
        &mut self,
        rng: &mut R,
    ) -> Result<Vec<Tried>, PayError> {
        if self.no_log.is_some() {
            self.keep_approved();
            return send_kept(self.server, &self.reading.facts, self.files).await;
        }
        self.log_kept_cancels(rng).await;
        if self.facts.view.is_empty() {
            self.back_cancels(rng).await;
            return send_kept(self.server, &self.reading.facts, self.files).await;
        }
        let told = Box::pin(keep_in_touch(
            self.relay,
            self.me,
            self.material,
            self.files,
            (&self.log, &self.state),
            self.facts.now_secs,
        ))
        .await;
        if let Err(error) = told {
            tracing::warn!("reading the other members' notes: {error}");
        }
        self.back_cancels(rng).await;
        if let Err(error) = Box::pin(self.tend_changes(rng)).await {
            tracing::warn!("tending a change of members: {error}");
        }
        self.keep_approved();
        let tried = send_kept(self.server, &self.reading.facts, self.files).await?;
        let unlogged: Vec<TxId> = self
            .state
            .payments
            .values()
            .filter(|payment| payment.sent.is_none() && self.state.is_approved(payment))
            .map(|payment| payment.live.id)
            .filter(|id| self.files.was_sent(id))
            .collect();
        for id in unlogged {
            let event = VaultEvent::Sent {
                payment: *id.as_ref(),
                at: self.facts.now_secs,
            };
            if let Err(error) = self.append(&event, StillFine::Always, rng).await {
                tracing::warn!("noting a sent payment in the log: {error}");
            }
        }
        Ok(tried)
    }

    fn keep_approved(&self) {
        let is_move = |payment: &&Arc<LoggedPayment>| payment.is_a_move();
        let moves = self.state.payments.values().filter(is_move);
        for payment in moves.map(AsRef::as_ref).chain(self.shown_payments()) {
            if let Err(error) = self.keep_if_approved(payment) {
                tracing::warn!("keeping an approved payment: {error}");
            }
        }
    }

    fn keep_if_approved(&self, payment: &LoggedPayment) -> Result<(), PayError> {
        let id = &payment.live.id;
        let mined = self.facts.view.history.mined_at(id);
        let may_come_back = payment.is_a_move()
            && mined.is_some_and(|height| {
                !self
                    .facts
                    .known_to()
                    .covers(height.saturating_add(KEEP_SENT_BLOCKS))
            });
        let is_over = (!self.facts.is_live(&payment.live) && !may_come_back)
            || self.facts.height() >= payment.live.expiry;
        let finished = match &payment.cancel {
            Some(cancel) if cancel.asked_by.is_some() => {
                if !self.state.moves_with_consent(id) {
                    self.files.forget_ready(id.as_ref())?;
                }
                let is_done = self.facts.view.is_surely_past(payment.live.expiry)
                    || !self.state.can_send_cancel(payment);
                if is_done || self.has_kept(&cancel.id) {
                    return Ok(());
                }
                self.finish_cancel(payment, cancel, &cancel.signatures)
            }
            _ => {
                let is_done =
                    is_over || !self.state.is_approved(payment) || self.keeps_its_cancel(payment);
                if is_done || self.has_kept(id) {
                    return Ok(());
                }
                self.finish(payment, &payment.approvals, &self.stopped_by(payment))
            }
        };
        Ok(self.files.keep_ready(&finished?)?)
    }

    fn has_kept(&self, id: &TxId) -> bool {
        matches!(self.files.ready(id), Ok(Some(_)))
    }

    fn finish_cancel(
        &self,
        payment: &LoggedPayment,
        cancel: &ReadyCancel,
        signatures: &[Approval],
    ) -> Result<ReadyPayment, PayError> {
        self.finish_as(
            &payment.vault,
            &cancel.pczt,
            signatures,
            &cancel.coins,
            &[payment.live.id],
        )
    }

    fn finish(
        &self,
        payment: &LoggedPayment,
        approvals: &[Approval],
        replaces: &[TxId],
    ) -> Result<ReadyPayment, PayError> {
        self.finish_as(
            &payment.vault,
            &payment.pczt,
            approvals,
            &payment.live.coins,
            replaces,
        )
    }

    fn stopped_by(&self, payment: &LoggedPayment) -> Vec<TxId> {
        let mut stopped = self.facts.replaced_by(&self.state, payment);
        if payment.purpose == Purpose::ToOurselves {
            let sharing = self
                .state
                .payments
                .values()
                .filter(|other| other.live.shares_a_coin(&payment.live.coins))
                .map(|other| other.live.id);
            stopped.extend(sharing);
        }
        stopped.sort_unstable();
        stopped.dedup();
        stopped.retain(|id| *id != payment.live.id);
        stopped
    }

    fn finish_as(
        &self,
        vault: &Vault,
        pczt: &[u8],
        approvals: &[Approval],
        coins: &[CoinId],
        replaces: &[TxId],
    ) -> Result<ReadyPayment, PayError> {
        let pczt =
            Pczt::parse(pczt).map_err(|error| ApprovalError::Finishing(format!("{error:?}")))?;
        let finished = finish(&pczt, vault, approvals, proof_keys(&pczt), &mut zrng())?;
        Ok(ReadyPayment {
            id: *finished.id.as_ref(),
            bytes: finished.bytes,
            lock_height: finished.lock_height,
            expiry: finished.expiry,
            coins: coins.iter().map(|coin| (coin.txid, coin.index)).collect(),
            replaces: replaces.iter().map(|id| *id.as_ref()).collect(),
        })
    }
}

fn refusal(result: SendResult) -> Option<NotSent> {
    match result {
        SendResult::Refused(why) => Some(why),
        SendResult::Accepted => None,
    }
}

struct Draft {
    pczt: Vec<u8>,
    coins: Vec<CoinId>,
    waits: bool,
}

impl Draft {
    fn at_once(proposal: Proposal) -> Self {
        Self {
            pczt: proposal.pczt,
            coins: proposal.coins,
            waits: false,
        }
    }
}

pub(crate) fn note_changes(
    facts: &mut Facts,
    state: &VaultState,
    files: &VaultFiles,
) -> Result<(), PayError> {
    let tip = facts.view.tip;
    if !facts.view.is_sure() || !tip.is_fresh(facts.now_secs) {
        return Ok(());
    }
    let mut is_new = false;
    for change in state.policy.accepted() {
        facts.seen_at.entry(change.hash()).or_insert_with(|| {
            is_new = true;
            facts.view.wait_from
        });
    }
    if is_new {
        files.keep_changes_seen(&facts.seen_at)?;
    }
    let mut is_new = false;
    for moves in state.changes.iter().flat_map(|change| &change.moves) {
        facts.moves_seen.entry(moves.id).or_insert_with(|| {
            is_new = true;
            facts.view.tip.height
        });
    }
    if is_new {
        files.keep_moves_seen(&facts.moves_seen)?;
    }
    Ok(())
}

pub(crate) fn may_approve(
    facts: &Facts,
    state: &VaultState,
    seed: &MemberSeed,
    id: &TxId,
) -> Result<Checked, PayError> {
    let payment = facts
        .shown(state, id)
        .or_else(|| state.payment(id).map(AsRef::as_ref))
        .ok_or(PayError::UnknownPayment)?;
    let named = facts.replaced_by(state, payment);
    may_approve_record(facts, state, seed, payment, &named)
}

fn may_back(
    facts: &Facts,
    state: &VaultState,
    seed: &MemberSeed,
    record: &RecordId,
    replaces: &[TxId],
) -> Result<Checked, PayError> {
    let known = state.payments.get(record);
    let payment = known.ok_or(PayError::UnknownPayment)?;
    may_approve_record(facts, state, seed, payment, replaces)
}

fn may_approve_record(
    facts: &Facts,
    state: &VaultState,
    seed: &MemberSeed,
    payment: &LoggedPayment,
    named: &[TxId],
) -> Result<Checked, PayError> {
    facts.may_act(state, &payment.purpose)?;
    let me = own_key(&payment.vault, seed)?.public_key;
    if payment.live.approvers.contains(&me) {
        return Err(PayError::AlreadyApproved);
    }
    match facts.status(state, payment) {
        PaymentStatus::TakenBack => return Err(PayError::TakenBack),
        over @ (PaymentStatus::Cancelled
        | PaymentStatus::Mined { .. }
        | PaymentStatus::CoinsSpentElsewhere { .. }
        | PaymentStatus::Declined
        | PaymentStatus::NotApprovedInTime
        | PaymentStatus::Expired
        | PaymentStatus::CantTellYet) => return Err(PayError::Over(over)),
        PaymentStatus::Open | PaymentStatus::Waiting { .. } | PaymentStatus::Approved => {}
    }
    facts.check_logged(state, seed, payment, named)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn given_up(name: u8, author: u8, approvals: usize, outflow: u64) -> Likelihood {
        Likelihood {
            id: TxId::from_bytes([name; 32]),
            author: [author; 32],
            is_mine: false,
            approvals,
            outflow,
            order: name.into(),
        }
    }

    fn names(given_up: Vec<Likelihood>) -> Vec<u8> {
        each_author_in_turn(given_up)
            .iter()
            .map(|id| id.as_ref()[0])
            .collect()
    }

    const FLOODER: u8 = 1;
    const HONEST: u8 = 2;

    #[test]
    fn nobody_crowds_out_another_authors_likeliest_payment() {
        let flood = (10..40).map(|name| given_up(name, FLOODER, 2, 1_000 + u64::from(name)));
        let honest = [given_up(50, HONEST, 1, 7), given_up(51, HONEST, 1, 9)];
        let order = names(flood.chain(honest).collect());
        assert_eq!(order[..4], [39, 51, 38, 50]);
        assert_eq!(order.len(), 32);
    }

    #[test]
    fn an_authors_turns_follow_likelihood_and_not_the_order_they_came_in() {
        let ones = || {
            vec![
                given_up(1, FLOODER, 1, 5),
                given_up(2, FLOODER, 2, 5),
                given_up(3, FLOODER, 2, 9),
                given_up(4, FLOODER, 2, 9),
            ]
        };
        assert_eq!(names(ones()), [3, 4, 2, 1]);
        assert_eq!(names(ones().into_iter().rev().collect()), [3, 4, 2, 1]);
    }

    #[test]
    fn what_i_approved_comes_before_every_other_authors_first() {
        let mut mine = [given_up(60, HONEST, 1, 1), given_up(61, HONEST, 1, 2)];
        for one in &mut mine {
            one.is_mine = true;
        }
        let others = [given_up(1, FLOODER, 3, 100), given_up(2, HONEST, 3, 100)];
        assert_eq!(
            names(others.into_iter().chain(mine).collect()),
            [61, 60, 1, 2]
        );
    }
}
