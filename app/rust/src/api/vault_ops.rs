use std::{collections::BTreeSet, sync::Arc};

use flutter_rust_bridge::frb;
use rand::rngs::OsRng;
use zafe_bonsai::{
    check::{Checked, Refusal, RefusalKind},
    history::NotOurs,
    payment::PaidAs,
    rules::{last_approval_height, Rules, Starts},
    signed::NotProven,
    TxId,
};
use zafe_core::{
    chain_access::{Clock, NotSentBecause},
    changes::DeclineAnswer,
    contact::Contact,
    history,
    node::{self, NodeError},
    overview::{Overview, PaymentView, Spender, Stage},
    payments::{self, Cancelled, PayError, SendResult, Shown, TermsBefore},
    second_server::Backing,
    vault::{PayeeTerms, Step, StepKind},
};

use super::{
    error::{ZafeError, ZafeErrorKind},
    names::{to_map, SignerName},
    payees::{book_of, PayeeBook},
    payments::{check_address, memo_bytes},
    vault::{runtime, vault_relay, SpendingPolicy},
};
use crate::{
    desk::{Needs, Seat},
    linked_seat::LinkedSeat,
    seen::{infos_of, Before, Logged, Seen},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum VaultSourceKind {
    Member,
    Linked,
}

pub struct VaultSource {
    pub kind: VaultSourceKind,
    pub seeds: Vec<u8>,
    pub bytes: Vec<u8>,
}

pub(crate) enum Viewing {
    Member(Box<Seat>),
    Linked(Box<LinkedSeat>),
}

impl Viewing {
    fn person(&self) -> [u8; 32] {
        match self {
            Viewing::Member(seat) => seat.me.public().sig_pk,
            Viewing::Linked(seat) => seat.view.owner.sig_pk,
        }
    }

    fn overview(&self, lightwalletd_url: &str) -> Result<Arc<Seen>, ZafeError> {
        match self {
            Viewing::Member(seat) => seat.overview(lightwalletd_url),
            Viewing::Linked(seat) => seat.overview(lightwalletd_url),
        }
    }

    pub(super) fn recent_overview(&self, lightwalletd_url: &str) -> Result<Arc<Seen>, ZafeError> {
        match self {
            Viewing::Member(seat) => seat.recent_overview(lightwalletd_url),
            Viewing::Linked(seat) => seat.recent_overview(lightwalletd_url),
        }
    }

    pub(super) fn last_seen(&self) -> Result<Option<Seen>, ZafeError> {
        match self {
            Viewing::Member(seat) => seat.last_seen(),
            Viewing::Linked(seat) => seat.last_seen(),
        }
    }

    fn last_read_at(&self) -> Option<u64> {
        match self {
            Viewing::Member(seat) => seat.last_read_at(),
            Viewing::Linked(seat) => seat.last_read_at(),
        }
    }

    pub(crate) fn reload_history(&self) -> Result<(), ZafeError> {
        match self {
            Viewing::Member(seat) => seat.reload_history(),
            Viewing::Linked(seat) => seat.reload_history(),
        }
    }

    fn contact(&self) -> Result<Option<Contact>, ZafeError> {
        match self {
            Viewing::Member(seat) => seat.contact(),
            Viewing::Linked(seat) => seat.contact(),
        }
    }

    fn ask_second_server(&self, lightwalletd_url: &str, second: &str) -> Result<bool, ZafeError> {
        let seen = self.recent_overview(lightwalletd_url)?;
        match self {
            Viewing::Member(seat) => seat.ask_second_server(&seen, second),
            Viewing::Linked(seat) => seat.ask_second_server(&seen, second),
        }
    }

    fn confirm_height(&self, lightwalletd_url: &str, second_url: &str) -> Result<u32, ZafeError> {
        match self {
            Viewing::Member(seat) => seat.confirm_height(lightwalletd_url, second_url),
            Viewing::Linked(seat) => seat.confirm_height(lightwalletd_url, second_url),
        }
    }
}

impl VaultSource {
    pub(crate) fn acting_seat(&self) -> Result<Seat, ZafeError> {
        match self.kind {
            VaultSourceKind::Member => Seat::open(&self.seeds, &self.bytes),
            VaultSourceKind::Linked => Err(ZafeError::new(
                ZafeErrorKind::OnYourPhone,
                "a linked computer only looks: do this on the phone",
            )),
        }
    }

    pub(crate) fn viewing(&self) -> Result<Viewing, ZafeError> {
        Ok(match self.kind {
            VaultSourceKind::Member => {
                Viewing::Member(Box::new(Seat::open(&self.seeds, &self.bytes)?))
            }
            VaultSourceKind::Linked => {
                Viewing::Linked(Box::new(LinkedSeat::open(&self.seeds, &self.bytes)?))
            }
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProposalStage {
    Open,
    Waiting,
    Approved,
    Rejected,
    NotApproved,
    Stopped,
    Cancelling,
    Cancelled,
    Lost,
    Expired,
    CantTellYet,
    Sending,
    Sent,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProposalStep {
    Approved,
    Declined,
    CancelAsked,
    CancelSigned,
    TakenBack,
    Sent,
}

pub struct ProposalStepInfo {
    pub step: ProposalStep,
    pub author: String,
    pub at: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SpenderKind {
    ItsCancel,
    Payment,
    CancelOfPayment,
    Unknown,
    MemberChange,
}

pub struct SpenderInfo {
    pub kind: SpenderKind,
    pub id: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RefusalReason {
    Over,
    CantJudge,
    DontApprove,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RefusalDetail {
    Clock,
    UnknownMoney,
    NewerFormat,
    OverTheLimit,
    PolicyChanged,
    TooLate,
    Rival,
    MaySendTwice,
    Other,
}

pub struct CancelResult {
    pub replaced_by: Option<String>,
    pub missing_signatures: u32,
    pub problem: Option<CancelProblem>,
    pub network_said: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CancelProblem {
    CoinsMayBeSpent,
    Refused,
    NoAnswer,
}

impl From<NotSentBecause> for CancelProblem {
    fn from(because: NotSentBecause) -> Self {
        match because {
            NotSentBecause::CoinsMayBeSpent => Self::CoinsMayBeSpent,
            NotSentBecause::Refused => Self::Refused,
            NotSentBecause::NoAnswer => Self::NoAnswer,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MyVote {
    None,
    Approved,
    Rejected,
}

pub struct PaymentInput {
    pub address: String,
    pub amount_zat: u64,
    pub memo: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaymentInfo {
    pub address: String,
    pub amount_zat: u64,
    pub memo: String,
}

#[frb]
pub struct ProposalInfo {
    pub id: String,
    pub author: String,
    pub is_mine: bool,
    pub payments: Vec<PaymentInfo>,
    pub total_zat: u64,
    pub stage: ProposalStage,
    pub approvals: Vec<String>,
    pub rejections: Vec<String>,
    pub my_vote: MyVote,
    pub threshold: u16,
    pub rejection_threshold: u16,
    pub created_at: u64,
    pub txid: Option<String>,
    pub expiry_height: u32,
    pub sends_at_height: Option<u32>,
    pub holds_zat: u64,
    pub steps: Vec<ProposalStepInfo>,
    pub cancel_signers: Vec<String>,
    pub spender: Option<SpenderInfo>,
    pub settled_height: Option<u32>,
    pub settled_time_secs: Option<u64>,
    pub sent_anyway: bool,
    pub one_member_cancels: bool,
    pub canceller: Option<String>,
    pub replaced_by: Option<String>,
    pub competes_with: Vec<String>,
    pub approve_by_height: Option<u32>,
    pub nobody_asked_to_cancel: bool,
    #[frb(default = false)]
    pub is_at_the_old_address: bool,
    pub still_held: Option<StillHeld>,
    pub may_go_out_until_height: Option<u32>,
    pub server_doubt: Option<ServerDoubt>,
    pub proposed_again: Option<ProposedAgainInfo>,
}

pub struct ProposedAgainInfo {
    pub id: String,
    pub author: String,
    pub i_approved: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ServerDoubt {
    OneServer,
    SecondDiffers,
}

#[frb(ignore)]
pub(crate) fn doubt_of(backing: Backing) -> Option<ServerDoubt> {
    match backing {
        Backing::Settled => None,
        Backing::OneServer => Some(ServerDoubt::OneServer),
        Backing::SecondDiffers => Some(ServerDoubt::SecondDiffers),
    }
}

pub struct StillHeld {
    pub amount_zat: u64,
    pub until_height: u32,
}

pub struct ReviewInfo {
    pub verified: bool,
    pub problem: String,
    pub refusal: Option<RefusalReason>,
    pub detail: Option<RefusalDetail>,
    pub rival: Option<String>,
    pub fee_zat: u64,
    pub change_zat: u64,
    pub is_public: bool,
    pub waits: bool,
}

pub struct PaymentQuote {
    pub fee_zat: u64,
    pub sends_at_height: Option<u32>,
    pub approve_by_height: Option<u32>,
    pub counted_zat: u64,
    pub competes_with: Vec<String>,
    pub replaces: Vec<String>,
    pub cancel_first: Option<String>,
    pub may_send_twice_until: Option<u32>,
    pub change_zat: Option<u64>,
}

pub struct PolicyApprovalInfo {
    pub author: String,
    pub at: u64,
}

pub struct ChangeDeclineInfo {
    pub member: String,
    pub at: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChangeDeclineResult {
    Declined,
    ApprovalStands,
}

impl From<DeclineAnswer> for ChangeDeclineResult {
    fn from(answer: DeclineAnswer) -> Self {
        match answer {
            DeclineAnswer::Declined => Self::Declined,
            DeclineAnswer::ApprovalStands => Self::ApprovalStands,
        }
    }
}

#[flutter_rust_bridge::frb(ignore)]
pub(crate) fn declines(declined: &[([u8; 32], u64)]) -> Vec<ChangeDeclineInfo> {
    declined
        .iter()
        .map(|(member, at)| ChangeDeclineInfo {
            member: hex::encode(member),
            at: *at,
        })
        .collect()
}

pub struct PolicyChangeQuote {
    pub starts_at_height: Option<u32>,
    pub approve_by_height: Option<u32>,
}

#[frb]
pub struct PolicyChangeInfo {
    pub id: String,
    pub author: String,
    pub created_at: u64,
    pub policy: Option<SpendingPolicy>,
    pub starts_at_height: Option<u32>,
    pub approve_by_height: Option<u32>,
    pub approvals: Vec<PolicyApprovalInfo>,
    #[frb(default = "const []")]
    pub declined: Vec<ChangeDeclineInfo>,
    pub approved_by_me: bool,
    pub accepted: bool,
    pub lapsed: bool,
}

pub struct PolicyInfo {
    pub height: u32,
    pub now: Option<SpendingPolicy>,
    pub counted_zat: u64,
    pub next_height: Option<u32>,
    pub next: Option<SpendingPolicy>,
    pub changes: Vec<PolicyChangeInfo>,
}

pub struct ApproveResult {
    pub completed: bool,
}

pub struct Balance {
    pub height: u32,
    pub tip_time_secs: u64,
    pub spendable_zat: u64,
    pub held_zat: u64,
    pub total_zat: u64,
}

pub struct ReceivedInfo {
    pub txid: String,
    pub amount_zat: u64,
    pub mined_height: u32,
    pub block_time_secs: u32,
    pub confirmations: u32,
    pub memo: String,
    pub is_coinbase: bool,
}

pub struct TxChainFacts {
    pub mined_height: u32,
    pub block_time_secs: u32,
    pub confirmations: u32,
}

pub struct SpendPayee {
    pub address: Option<String>,
    pub amount_zat: u64,
}

pub struct UnapprovedSpendInfo {
    pub txid: String,
    pub mined_height: u32,
}

pub struct UnapprovedSpendDetail {
    pub txid: String,
    pub mined_height: u32,
    pub left_zat: u64,
    pub block_time_secs: u32,
    pub payees: Vec<SpendPayee>,
    pub has_hidden_payees: bool,
}

fn check_payments(network: &str, payments: &[PaymentInput]) -> Result<(), ZafeError> {
    if payments.is_empty() {
        return Err(ZafeError::invalid("Add at least one payment"));
    }
    for p in payments {
        let check = check_address(network.to_owned(), p.address.clone());
        if !check.valid {
            return Err(ZafeError::invalid(check.reason));
        }
        if p.amount_zat == 0 {
            return Err(ZafeError::invalid("Amount must be more than zero"));
        }
        memo_bytes(&p.memo)?;
    }
    Ok(())
}

fn payees(network: &str, inputs: Vec<PaymentInput>) -> Result<Vec<PayeeTerms>, ZafeError> {
    check_payments(network, &inputs)?;
    Ok(inputs
        .into_iter()
        .map(|input| PayeeTerms {
            address: input.address.trim().to_owned(),
            amount: input.amount_zat,
            memo: input.memo.into_bytes(),
        })
        .collect())
}

fn read_id(text: &str) -> Result<TxId, ZafeError> {
    let mut bytes: [u8; 32] = hex::decode(text)
        .ok()
        .and_then(|bytes| bytes.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("bad payment id"))?;
    bytes.reverse();
    Ok(TxId::from_bytes(bytes))
}

fn info_of_step(step: &Step) -> ProposalStepInfo {
    ProposalStepInfo {
        step: match step.kind {
            StepKind::Approved => ProposalStep::Approved,
            StepKind::Declined => ProposalStep::Declined,
            StepKind::CancelAsked => ProposalStep::CancelAsked,
            StepKind::CancelSigned => ProposalStep::CancelSigned,
            StepKind::TakenBack => ProposalStep::TakenBack,
            StepKind::Sent => ProposalStep::Sent,
        },
        author: hex::encode(step.author),
        at: step.at,
    }
}

fn info_of_spender(spender: Spender) -> SpenderInfo {
    let (kind, id) = match spender {
        Spender::ItsCancel(id) => (SpenderKind::ItsCancel, id.to_string()),
        Spender::Payment(id) => (SpenderKind::Payment, id.to_string()),
        Spender::CancelOf(id) => (SpenderKind::CancelOfPayment, id.to_string()),
        Spender::Unknown(id) => (SpenderKind::Unknown, id.to_string()),
        Spender::MemberChange(change) => (SpenderKind::MemberChange, hex::encode(change)),
    };
    SpenderInfo { kind, id }
}

fn info_of(payment: &PaymentView, me: [u8; 32]) -> ProposalInfo {
    let all = |keys: &[[u8; 32]]| keys.iter().map(hex::encode).collect();
    let stage = match payment.stage {
        Stage::Open => ProposalStage::Open,
        Stage::Declined => ProposalStage::Rejected,
        Stage::NotApproved => ProposalStage::NotApproved,
        Stage::Stopped => ProposalStage::Stopped,
        Stage::Cancelling => ProposalStage::Cancelling,
        Stage::Cancelled => ProposalStage::Cancelled,
        Stage::Lost => ProposalStage::Lost,
        Stage::Waiting { .. } => ProposalStage::Waiting,
        Stage::Approved => ProposalStage::Approved,
        Stage::Sending => ProposalStage::Sending,
        Stage::Sent => ProposalStage::Sent,
        Stage::Expired => ProposalStage::Expired,
        Stage::CantTellYet => ProposalStage::CantTellYet,
    };
    let id = payment.id.to_string();
    ProposalInfo {
        author: hex::encode(payment.author),
        is_mine: payment.author == me,
        payments: infos_of(&payment.payees),
        total_zat: payment.payees.iter().map(|payee| payee.amount).sum(),
        stage,
        approvals: all(&payment.approvers),
        rejections: all(&payment.decliners),
        my_vote: if payment.approvers.contains(&me) {
            MyVote::Approved
        } else if payment.decliners.contains(&me) {
            MyVote::Rejected
        } else {
            MyVote::None
        },
        threshold: u16::from(payment.approvals_needed),
        rejection_threshold: payment.declines_needed as u16,
        created_at: payment.at,
        txid: matches!(stage, ProposalStage::Sending | ProposalStage::Sent).then(|| id.clone()),
        expiry_height: payment.expiry,
        sends_at_height: payment.sends_at,
        holds_zat: payment.holds,
        steps: payment.steps.iter().map(info_of_step).collect(),
        cancel_signers: all(&payment.cancel_signers),
        spender: payment.spender.map(info_of_spender),
        settled_height: payment.settled.map(|facts| facts.height),
        settled_time_secs: payment.settled.and_then(|facts| facts.time_secs),
        sent_anyway: payment.sent_anyway,
        one_member_cancels: payment.one_member_cancels,
        canceller: payment.canceller.map(hex::encode),
        replaced_by: payment.cancelled_by.map(|id| id.to_string()),
        competes_with: payment
            .competes_with
            .iter()
            .map(ToString::to_string)
            .collect(),
        approve_by_height: payment.approve_by,
        nobody_asked_to_cancel: payment.nobody_asked_to_cancel,
        is_at_the_old_address: payment.is_at_an_earlier_address,
        still_held: None,
        may_go_out_until_height: None,
        server_doubt: None,
        proposed_again: payment.proposed_again.map(|again| ProposedAgainInfo {
            id: again.id.to_string(),
            author: hex::encode(again.author),
            i_approved: again.i_approved,
        }),
        id,
    }
}

pub fn vault_address(source: VaultSource, lightwalletd_url: String) -> Result<String, ZafeError> {
    let seat = match source.viewing()? {
        Viewing::Member(seat) => seat,
        Viewing::Linked(seat) => return seat.address(&lightwalletd_url),
    };
    let state = runtime().block_on(async {
        let relay = vault_relay(&seat.material);
        let (_, state) = node::load_state(&relay, &seat.me, &seat.material).await?;
        Ok::<_, NodeError>(state)
    })?;
    Ok(payments::vault_address(&state, &seat.me)?)
}

pub fn vault_balance(source: VaultSource, lightwalletd_url: String) -> Result<Balance, ZafeError> {
    Ok(balance_in(&*source.viewing()?.overview(&lightwalletd_url)?))
}

fn balance_in(seen: &Overview) -> Balance {
    Balance {
        height: seen.tip.height,
        tip_time_secs: seen.tip.time_secs,
        spendable_zat: seen.balance.available,
        held_zat: seen.balance.held,
        total_zat: seen.balance.total,
    }
}

pub struct LastSeen {
    pub at_secs: Option<u64>,
    pub balance: Balance,
    pub proposals: Vec<ProposalInfo>,
    pub received: Vec<ReceivedInfo>,
    pub policy: PolicyInfo,
    pub sent_before: SentBefore,
    pub payees: PayeeBook,
}

pub fn last_seen(source: VaultSource) -> Result<Option<LastSeen>, ZafeError> {
    let seat = source.viewing()?;
    Ok(seat.last_seen()?.map(|seen| LastSeen {
        at_secs: seat.last_read_at(),
        balance: balance_in(&seen),
        proposals: proposals_in(&seen, seat.person()),
        received: received_in(&seen),
        policy: policy_in(&seen, seat.person()),
        sent_before: sent_before_in(&seen, seat.person()),
        payees: book_of(&seen.payees),
    }))
}

pub fn payee_book(source: VaultSource, lightwalletd_url: String) -> Result<PayeeBook, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(book_of(&seen.payees))
}

pub fn list_proposals(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<ProposalInfo>, ZafeError> {
    let seat = source.viewing()?;
    let seen = seat.overview(&lightwalletd_url)?;
    Ok(proposals_in(&seen, seat.person()))
}

fn proposals_in(seen: &Seen, me: [u8; 32]) -> Vec<ProposalInfo> {
    seen.payments
        .iter()
        .rev()
        .map(|payment| ProposalInfo {
            still_held: seen.held_after(&payment.id).map(|held| StillHeld {
                amount_zat: held.amount,
                until_height: held.until,
            }),
            may_go_out_until_height: seen.may_go_out_until(&payment.id),
            server_doubt: seen.doubt(&payment.id),
            ..info_of(payment, me)
        })
        .collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PastKind {
    Paid,
    Cancelled,
    MovedToNewSigners,
    BroughtFromOldAddress,
    StayedInTheVault,
}

pub struct PastPayment {
    pub kind: PastKind,
    pub proposal: ProposalInfo,
    pub fee_zat: u64,
}

pub struct UnloggedSpend {
    pub txid: String,
    pub left_zat: u64,
    pub mined_height: u32,
    pub block_time_secs: u32,
    pub confirmations: u32,
    pub is_unapproved: bool,
}

pub struct SentBefore {
    pub payments: Vec<PastPayment>,
    pub unlogged: Vec<UnloggedSpend>,
}

pub fn sent_before_member_changes(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<SentBefore, ZafeError> {
    let seat = source.viewing()?;
    let seen = seat.recent_overview(&lightwalletd_url)?;
    Ok(sent_before_in(&seen, seat.person()))
}

#[frb(ignore)]
pub fn sent_before_in(seen: &Seen, me: [u8; 32]) -> SentBefore {
    let mut sent = SentBefore {
        payments: Vec::new(),
        unlogged: Vec::new(),
    };
    for before in seen.sent_before() {
        match before {
            Before::Logged(logged) => {
                let doubt = read_id(&logged.id).ok().and_then(|id| seen.doubt(&id));
                sent.payments.push(past_payment(&logged, me, doubt));
            }
            Before::Unlogged {
                id,
                left,
                facts,
                is_unapproved,
            } => sent.unlogged.push(UnloggedSpend {
                txid: id.to_string(),
                left_zat: left,
                mined_height: facts.height,
                block_time_secs: secs(facts.time_secs),
                confirmations: facts.confirmations,
                is_unapproved,
            }),
        }
    }
    sent
}

fn past_payment(logged: &Logged, me: [u8; 32], doubt: Option<ServerDoubt>) -> PastPayment {
    let all = |keys: &[[u8; 32]]| keys.iter().map(hex::encode).collect();
    let is_cancelled = logged.kind == PastKind::Cancelled;
    let mined = logged.mined.to_string();
    PastPayment {
        kind: logged.kind,
        fee_zat: logged.fee,
        proposal: ProposalInfo {
            id: logged.id.clone(),
            author: logged.author.map(hex::encode).unwrap_or_default(),
            is_mine: logged.author == Some(me),
            total_zat: logged.payees.iter().map(|payee| payee.amount_zat).sum(),
            payments: logged.payees.clone(),
            stage: match is_cancelled {
                true => ProposalStage::Cancelled,
                false => ProposalStage::Sent,
            },
            approvals: all(&logged.approvers),
            rejections: all(&logged.decliners),
            my_vote: if logged.approvers.contains(&me) {
                MyVote::Approved
            } else if logged.decliners.contains(&me) {
                MyVote::Rejected
            } else {
                MyVote::None
            },
            threshold: logged.threshold,
            rejection_threshold: 0,
            created_at: logged.at,
            txid: (!is_cancelled).then(|| mined.clone()),
            expiry_height: logged.expiry,
            sends_at_height: logged.sends_at,
            holds_zat: 0,
            steps: logged.steps.iter().map(info_of_step).collect(),
            cancel_signers: Vec::new(),
            spender: is_cancelled.then_some(SpenderInfo {
                kind: SpenderKind::ItsCancel,
                id: mined,
            }),
            settled_height: Some(logged.facts.height),
            settled_time_secs: logged.facts.time_secs,
            sent_anyway: logged.sent_anyway,
            one_member_cancels: false,
            canceller: logged.canceller.map(hex::encode),
            replaced_by: None,
            competes_with: Vec::new(),
            approve_by_height: None,
            nobody_asked_to_cancel: is_cancelled && logged.canceller.is_none(),
            is_at_the_old_address: true,
            still_held: None,
            may_go_out_until_height: None,
            server_doubt: doubt,
            proposed_again: None,
        },
    }
}

pub fn received_payments(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<ReceivedInfo>, ZafeError> {
    Ok(received_in(
        &*source.viewing()?.recent_overview(&lightwalletd_url)?,
    ))
}

fn received_in(seen: &Overview) -> Vec<ReceivedInfo> {
    seen.received
        .iter()
        .map(|received| ReceivedInfo {
            txid: received.id.to_string(),
            amount_zat: received.amount,
            mined_height: received.facts.height,
            block_time_secs: secs(received.facts.time_secs),
            confirmations: received.facts.confirmations,
            memo: String::new(),
            is_coinbase: received.is_mining_reward,
        })
        .collect()
}

fn secs(time: Option<u64>) -> u32 {
    time.and_then(|time| u32::try_from(time).ok()).unwrap_or(0)
}

pub fn unapproved_spends(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<UnapprovedSpendInfo>, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(seen
        .unapproved
        .iter()
        .map(|spend| UnapprovedSpendInfo {
            txid: spend.id.to_string(),
            mined_height: spend.facts.height,
        })
        .collect())
}

pub struct MoneyOut {
    pub txid: String,
    pub left_zat: u64,
}

pub fn money_out_on_chain(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<MoneyOut>, ZafeError> {
    source.acting_seat()?.money_out_on_chain(&lightwalletd_url)
}

pub fn spent_txids(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<String>, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    let received: BTreeSet<TxId> = seen.received.iter().map(|coin| coin.id).collect();
    Ok(seen
        .on_chain
        .iter()
        .filter(|(id, _)| !received.contains(id))
        .map(|(id, _)| id.to_string())
        .collect())
}

pub fn unapproved_spend_details(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<UnapprovedSpendDetail>, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(seen
        .unapproved
        .iter()
        .map(|spend| UnapprovedSpendDetail {
            txid: spend.id.to_string(),
            mined_height: spend.facts.height,
            left_zat: spend.left,
            block_time_secs: secs(spend.facts.time_secs),
            payees: spend
                .paid_out
                .public
                .iter()
                .map(|(address, amount)| SpendPayee {
                    address: address.clone(),
                    amount_zat: *amount,
                })
                .collect(),
            has_hidden_payees: spend.paid_out.is_partly_shielded,
        })
        .collect())
}

pub fn seat_since_height(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Option<u32>, ZafeError> {
    let seat = source.viewing()?;
    Ok(seat.recent_overview(&lightwalletd_url)?.seat_since)
}

pub struct EarlierPayment {
    pub address: String,
    pub amount_zat: u64,
    pub mined_height: u32,
    pub block_time_secs: u32,
}

pub struct EarlierPayments {
    pub is_known: bool,
    pub is_unread: bool,
    pub payments: Vec<EarlierPayment>,
}

pub fn payments_before_member_changes(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<EarlierPayments, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(EarlierPayments {
        is_known: seen.knows_earlier_payments,
        is_unread: seen.earlier_payments_unread,
        payments: seen
            .paid_before
            .iter()
            .map(|paid| EarlierPayment {
                address: paid.address.clone(),
                amount_zat: paid.amount,
                mined_height: paid.facts.height,
                block_time_secs: secs(paid.facts.time_secs),
            })
            .collect(),
    })
}

fn facts_in(seen: &Overview, id: &TxId) -> TxChainFacts {
    let found = seen.on_chain.iter().find(|(known, _)| known == id);
    found.map_or(
        TxChainFacts {
            mined_height: 0,
            block_time_secs: 0,
            confirmations: 0,
        },
        |(_, facts)| TxChainFacts {
            mined_height: facts.height,
            block_time_secs: secs(facts.time_secs),
            confirmations: facts.confirmations,
        },
    )
}

pub fn tx_chain_facts(
    source: VaultSource,
    lightwalletd_url: String,
    txid: String,
) -> Result<TxChainFacts, ZafeError> {
    let id = read_id(&txid)?;
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(facts_in(&seen, &id))
}

pub fn quote_payment(
    source: VaultSource,
    lightwalletd_url: String,
    payments: Vec<PaymentInput>,
) -> Result<PaymentQuote, ZafeError> {
    let seat = source.acting_seat()?;
    let payees = payees(&seat.material.descriptor.network, payments)?;
    seat.at_desk(&lightwalletd_url, async |desk| {
        desk.read_log_before().await;
        let (quote, replaces) = match desk.quote(payees) {
            Err(PayError::CancelFirst(blocking)) => {
                return Ok(PaymentQuote {
                    fee_zat: 0,
                    sends_at_height: None,
                    approve_by_height: None,
                    counted_zat: 0,
                    competes_with: Vec::new(),
                    replaces: Vec::new(),
                    cancel_first: Some(blocking.to_string()),
                    may_send_twice_until: None,
                    change_zat: None,
                })
            }
            Err(PayError::MaySendTwice { payment, until }) => {
                return Ok(PaymentQuote {
                    fee_zat: 0,
                    sends_at_height: None,
                    approve_by_height: None,
                    counted_zat: 0,
                    competes_with: Vec::new(),
                    replaces: Vec::new(),
                    cancel_first: Some(payment.to_string()),
                    may_send_twice_until: Some(until),
                    change_zat: None,
                })
            }
            quoted => quoted?,
        };
        Ok(PaymentQuote {
            fee_zat: quote.fee,
            sends_at_height: quote.wait.map(|wait| wait.lock_height),
            approve_by_height: quote
                .wait
                .map(|wait| desk.last_approval_before(wait.lock_height)),
            counted_zat: quote.period_total,
            competes_with: desk
                .competing(&quote.coins)
                .iter()
                .map(ToString::to_string)
                .collect(),
            replaces: replaces.iter().map(ToString::to_string).collect(),
            cancel_first: None,
            may_send_twice_until: None,
            change_zat: Some(quote.change),
        })
    })
}

fn info_of_rules(rules: Rules) -> SpendingPolicy {
    SpendingPolicy {
        limit_zat: rules.limit,
        period_days: rules.period.days(),
        delay_days: rules.delay.days(),
    }
}

fn read_rules(policy: Option<SpendingPolicy>) -> Result<Option<Rules>, ZafeError> {
    policy
        .map(|policy| {
            policy
                .terms()
                .rules()
                .ok_or_else(|| ZafeError::invalid("not a policy this app knows"))
        })
        .transpose()
}

fn starts_at(starts: Starts) -> Option<u32> {
    match starts {
        Starts::AtOnce => None,
        Starts::AtHeight(height) => Some(height),
    }
}

pub fn vault_policy(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<PolicyInfo, ZafeError> {
    let seat = source.viewing()?;
    let seen = seat.recent_overview(&lightwalletd_url)?;
    Ok(policy_in(&seen, seat.person()))
}

fn policy_in(seen: &Overview, me: [u8; 32]) -> PolicyInfo {
    let next = seen.policy.next;
    PolicyInfo {
        height: seen.tip.height,
        now: seen.policy.now.map(info_of_rules),
        counted_zat: seen.policy.counted,
        next_height: next.map(|(height, _)| height),
        next: next.and_then(|(_, rules)| rules).map(info_of_rules),
        changes: seen
            .policy
            .changes
            .iter()
            .map(|change| PolicyChangeInfo {
                id: hex::encode(change.id),
                author: hex::encode(change.author),
                created_at: change.at,
                policy: change.rules.map(info_of_rules),
                starts_at_height: starts_at(change.starts),
                approve_by_height: change.approve_by,
                approvals: change
                    .approvals
                    .iter()
                    .map(|(author, at)| PolicyApprovalInfo {
                        author: hex::encode(author),
                        at: *at,
                    })
                    .collect(),
                declined: declines(&change.declined),
                approved_by_me: change.approvals.iter().any(|(author, _)| *author == me),
                accepted: change.accepted,
                lapsed: change.lapsed,
            })
            .collect(),
    }
}

pub fn quote_policy_change(
    source: VaultSource,
    lightwalletd_url: String,
    policy: Option<SpendingPolicy>,
) -> Result<PolicyChangeQuote, ZafeError> {
    let rules = read_rules(policy)?;
    source
        .acting_seat()?
        .at_desk(&lightwalletd_url, async |desk| {
            let chain = desk.chain();
            let change = desk
                .rule_book()
                .propose(rules, chain.tip.height, chain.wait_from)
                .map_err(PayError::from)?;
            Ok(PolicyChangeQuote {
                starts_at_height: starts_at(change.starts),
                approve_by_height: desk
                    .rules()
                    .and_then(|now| last_approval_height(change.starts, now.delay)),
            })
        })
}

pub fn propose_policy_change(
    source: VaultSource,
    lightwalletd_url: String,
    policy: Option<SpendingPolicy>,
) -> Result<String, ZafeError> {
    let rules = read_rules(policy)?;
    source
        .acting_seat()?
        .at_desk(&lightwalletd_url, async |desk| {
            Ok(hex::encode(desk.change_policy(rules, &mut OsRng).await?))
        })
}

pub fn approve_policy_change(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<(), ZafeError> {
    let id = policy_change_id(&change_id)?;
    source
        .acting_seat()?
        .at_desk(&lightwalletd_url, async |desk| {
            Ok(desk.approve_policy_change(&id, &mut OsRng).await?)
        })
}

fn policy_change_id(text: &str) -> Result<[u8; 32], ZafeError> {
    hex::decode(text)
        .ok()
        .and_then(|bytes| bytes.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("bad policy change id"))
}

pub fn decline_policy_change(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<ChangeDeclineResult, ZafeError> {
    let id = policy_change_id(&change_id)?;
    source
        .acting_seat()?
        .at_desk(&lightwalletd_url, async |desk| {
            Ok(desk.decline_policy_change(&id, &mut OsRng).await?.into())
        })
}

pub fn propose_payment(
    source: VaultSource,
    lightwalletd_url: String,
    payments: Vec<PaymentInput>,
) -> Result<String, ZafeError> {
    let seat = source.acting_seat()?;
    let payees = payees(&seat.material.descriptor.network, payments)?;
    seat.at_desk(&lightwalletd_url, async |desk| {
        let (id, _) = desk.pay(payees, &mut OsRng).await?;
        Ok(id.to_string())
    })
}

pub fn propose_payment_as_quoted(
    source: VaultSource,
    lightwalletd_url: String,
    payments: Vec<PaymentInput>,
    quote: PaymentQuote,
) -> Result<String, ZafeError> {
    let seat = source.acting_seat()?;
    let payees = payees(&seat.material.descriptor.network, payments)?;
    let shown = Shown {
        fee: quote.fee_zat,
        sends_at: quote.sends_at_height,
        replaces: quote
            .replaces
            .iter()
            .map(|id| read_id(id))
            .collect::<Result<_, _>>()?,
    };
    seat.at_desk(&lightwalletd_url, async |desk| {
        let (id, _) = desk.pay_as_quoted(payees, &shown, &mut OsRng).await?;
        Ok(id.to_string())
    })
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HeightCheck {
    NotChecked,
    Fits,
    Behind,
    Ahead,
    WrongTime,
}

pub struct ChainClockInfo {
    pub check: HeightCheck,
    pub server_height: u32,
    pub height: u32,
    pub waits_from_height: u32,
    pub read_to_height: u32,
    pub unchecked: Option<UncheckedInfo>,
}

pub struct UncheckedInfo {
    pub since_secs: u64,
    pub stopped_by: Option<String>,
}

pub fn chain_clock(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<ChainClockInfo, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(ChainClockInfo {
        check: match seen.clock {
            Clock::NotChecked => HeightCheck::NotChecked,
            Clock::Fits => HeightCheck::Fits,
            Clock::Behind => HeightCheck::Behind,
            Clock::Ahead => HeightCheck::Ahead,
            Clock::WrongTime => HeightCheck::WrongTime,
        },
        server_height: seen.server_height,
        height: seen.tip.height,
        waits_from_height: seen.wait_from,
        read_to_height: seen.read_to,
        unchecked: seen.unchecked.as_ref().map(|unchecked| UncheckedInfo {
            since_secs: unchecked.since_secs,
            stopped_by: unchecked.stopped_by.clone(),
        }),
    })
}

pub fn confirm_height(
    source: VaultSource,
    lightwalletd_url: String,
    second_url: String,
) -> Result<u32, ZafeError> {
    source
        .viewing()?
        .confirm_height(&lightwalletd_url, &second_url)
}

pub fn ask_second_server(
    source: VaultSource,
    lightwalletd_url: String,
    second_url: String,
) -> Result<bool, ZafeError> {
    source
        .viewing()?
        .ask_second_server(&lightwalletd_url, &second_url)
}

pub enum UnprovenReason {
    NotSignedByTheVault,
    CantTell,
}

pub struct UnprovenSpendInfo {
    pub tx_id: String,
    pub height: u32,
    pub claims_zat: u64,
    pub reason: UnprovenReason,
}

pub fn unproven_spends(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<UnprovenSpendInfo>, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(seen
        .unproven
        .iter()
        .map(|spend| UnprovenSpendInfo {
            tx_id: spend.id.to_string(),
            height: spend.height,
            claims_zat: spend.claims,
            reason: match spend.why {
                NotProven::NotSigned => UnprovenReason::NotSignedByTheVault,
                NotProven::CantTell => UnprovenReason::CantTell,
            },
        })
        .collect())
}

pub enum SetAsideReason {
    Unreadable,
    NotForThisVault,
    ShownTooEarly,
}

pub struct SetAsideInfo {
    pub height: u32,
    pub tx_id: Option<String>,
    pub reason: SetAsideReason,
}

pub fn set_aside_transactions(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<SetAsideInfo>, ZafeError> {
    let seen = source.viewing()?.recent_overview(&lightwalletd_url)?;
    Ok(seen
        .set_aside
        .iter()
        .map(|aside| {
            let (tx_id, reason) = match &aside.why {
                NotOurs::Unreadable(_) => (None, SetAsideReason::Unreadable),
                NotOurs::Unrelated(id) => (Some(id.to_string()), SetAsideReason::NotForThisVault),
                NotOurs::TooEarly(id) => (Some(id.to_string()), SetAsideReason::ShownTooEarly),
            };
            SetAsideInfo {
                height: aside.height,
                tx_id,
                reason,
            }
        })
        .collect())
}

pub struct HeardFrom {
    pub signer: String,
    pub last_heard_at: Option<u64>,
    pub knows_other_entries: bool,
}

pub struct ContactInfo {
    pub read_at: u64,
    pub others: Vec<HeardFrom>,
    pub quiet_since: Option<u64>,
}

pub fn vault_contact(source: VaultSource, now_secs: u64) -> Result<Option<ContactInfo>, ZafeError> {
    Ok(source.viewing()?.contact()?.map(|contact| ContactInfo {
        read_at: contact.read_at,
        quiet_since: contact.quiet_since(now_secs),
        others: contact
            .others
            .iter()
            .map(|other| HeardFrom {
                signer: hex::encode(other.member),
                last_heard_at: other.at,
                knows_other_entries: other.knows_other_entries,
            })
            .collect(),
    }))
}

pub fn review_proposal(
    source: VaultSource,
    lightwalletd_url: String,
    proposal_id: String,
) -> Result<ReviewInfo, ZafeError> {
    let id = read_id(&proposal_id)?;
    match source.viewing()? {
        Viewing::Member(seat) => seat.at_desk(&lightwalletd_url, async |desk| {
            match desk.terms_before(&id) {
                Some(old) => Ok(review_before(&old)),
                None => review_of(desk.review(&id)),
            }
        }),
        Viewing::Linked(seat) => {
            seat.read(&lightwalletd_url, |seen| match seen.terms_before(&id) {
                Some(old) => Ok(review_before(&old)),
                None => review_of(seen.review_watched(&id)),
            })
        }
    }
}

fn review_before(old: &TermsBefore) -> ReviewInfo {
    ReviewInfo {
        verified: old.is_approved,
        problem: String::new(),
        refusal: None,
        detail: None,
        rival: None,
        fee_zat: old.fee,
        change_zat: old.change,
        is_public: old.is_public,
        waits: old.waits,
    }
}

fn review_of(checked: Result<Checked, PayError>) -> Result<ReviewInfo, ZafeError> {
    match checked {
        Ok(checked) => Ok(ReviewInfo {
            verified: true,
            problem: String::new(),
            refusal: None,
            detail: None,
            rival: None,
            fee_zat: checked.fee,
            change_zat: checked.change,
            is_public: checked.paid_as.iter().any(|paid| *paid != PaidAs::Shielded),
            waits: checked.wait.is_some(),
        }),
        Err(PayError::Refused(refusals)) => Ok(ReviewInfo {
            verified: false,
            problem: refusals
                .iter()
                .map(ToString::to_string)
                .collect::<Vec<_>>()
                .join("; "),
            refusal: strongest(&refusals).map(|refusal| reason_of(refusal.kind())),
            detail: strongest(&refusals).map(detail_of),
            rival: refusals.iter().find_map(|refusal| match refusal {
                Refusal::CoinHeld(rival) | Refusal::MaySendTwice(rival) => Some(rival.to_string()),
                _ => None,
            }),
            fee_zat: 0,
            change_zat: 0,
            is_public: false,
            waits: false,
        }),
        Err(PayError::OffTheClock) => Ok(ReviewInfo {
            verified: false,
            problem: PayError::OffTheClock.to_string(),
            refusal: Some(RefusalReason::CantJudge),
            detail: Some(RefusalDetail::Clock),
            rival: None,
            fee_zat: 0,
            change_zat: 0,
            is_public: false,
            waits: false,
        }),
        Err(error) => Err(error.into()),
    }
}

fn strongest(refusals: &[Refusal]) -> Option<&Refusal> {
    refusals.iter().max_by_key(|refusal| refusal.kind())
}

fn detail_of(refusal: &Refusal) -> RefusalDetail {
    match refusal {
        Refusal::StaleTip => RefusalDetail::Clock,
        Refusal::UnknownCoin(_) => RefusalDetail::UnknownMoney,
        Refusal::Unreadable(_)
        | Refusal::WrongVersion
        | Refusal::WrongBranch
        | Refusal::UnknownData => RefusalDetail::NewerFormat,
        Refusal::MustWait => RefusalDetail::OverTheLimit,
        Refusal::MustNotWait | Refusal::WaitTooLong => RefusalDetail::PolicyChanged,
        Refusal::TooLateToSign | Refusal::Expired => RefusalDetail::TooLate,
        Refusal::CoinHeld(_) => RefusalDetail::Rival,
        Refusal::MaySendTwice(_) => RefusalDetail::MaySendTwice,
        _ => RefusalDetail::Other,
    }
}

fn reason_of(kind: RefusalKind) -> RefusalReason {
    match kind {
        RefusalKind::Over => RefusalReason::Over,
        RefusalKind::CantJudge => RefusalReason::CantJudge,
        RefusalKind::DontApprove => RefusalReason::DontApprove,
    }
}

pub fn approve_proposal(
    source: VaultSource,
    lightwalletd_url: String,
    proposal_id: String,
) -> Result<ApproveResult, ZafeError> {
    let id = read_id(&proposal_id)?;
    source
        .acting_seat()?
        .at_desk(&lightwalletd_url, async |desk| {
            desk.approve(&id, &mut OsRng).await?;
            let seen = Overview::of(desk)?;
            let stage = seen.payment(&id).map(|payment| payment.stage);
            Ok(ApproveResult {
                completed: matches!(stage, Some(Stage::Approved | Stage::Sending | Stage::Sent)),
            })
        })
}

pub fn reject_proposal(
    source: VaultSource,
    lightwalletd_url: String,
    proposal_id: String,
) -> Result<(), ZafeError> {
    let id = read_id(&proposal_id)?;
    source
        .acting_seat()?
        .at_desk(&lightwalletd_url, async |desk| {
            Ok(desk.decline(&id, &mut OsRng).await?)
        })
}

pub fn cancel_proposal(
    source: VaultSource,
    lightwalletd_url: String,
    proposal_id: String,
) -> Result<CancelResult, ZafeError> {
    let id = read_id(&proposal_id)?;
    let seat = source.acting_seat()?;
    seat.at_desk_with(&lightwalletd_url, Needs::ItsCopies, async |desk| {
        let nothing = CancelResult {
            replaced_by: None,
            missing_signatures: 0,
            problem: None,
            network_said: None,
        };
        let cancelled = match desk.cancel(&id, &mut OsRng).await {
            Err(PayError::NoLog(why)) => {
                return Err(match desk.no_log() {
                    Some(unreachable) => unreachable.into(),
                    None => PayError::NoLog(why).into(),
                })
            }
            cancelled => cancelled?,
        };
        Ok(match cancelled {
            Cancelled::TakenBack => nothing,
            Cancelled::Asked { missing, refused } => CancelResult {
                missing_signatures: missing as u32,
                problem: refused.as_ref().map(|why| why.because.into()),
                network_said: refused.and_then(|why| why.said),
                ..nothing
            },
            Cancelled::Replaced(cancel) => CancelResult {
                replaced_by: Some(cancel.to_string()),
                ..nothing
            },
        })
    })
}

pub fn send_proposal(
    source: VaultSource,
    lightwalletd_url: String,
    proposal_id: String,
) -> Result<String, ZafeError> {
    let id = read_id(&proposal_id)?;
    let seat = source.acting_seat()?;
    seat.at_desk_with(&lightwalletd_url, Needs::ItsLogCopy, async |desk| {
        let tried = desk.sync(&mut OsRng).await?;
        let mine = tried.into_iter().find(|tried| tried.payment == id);
        let seen = Overview::of(desk)?;
        let payment = seen.payment(&id).ok_or(PayError::UnknownPayment)?;
        match (payment.stage, mine.map(|tried| tried.result)) {
            (Stage::Sending | Stage::Sent, _) | (_, Some(SendResult::Accepted)) => Ok(proposal_id),
            (_, Some(SendResult::Refused(why))) => Err(ZafeError::from(&why)),
            (Stage::Waiting { .. }, None) => Err(ZafeError::new(
                ZafeErrorKind::NotReady,
                "this payment is still waiting out its delay",
            )),
            _ => Err(ZafeError::new(
                ZafeErrorKind::NotReady,
                "this payment can't be sent now",
            )),
        }
    })
}

pub fn export_history_csv(
    source: VaultSource,
    lightwalletd_url: String,
    names: Vec<SignerName>,
) -> Result<String, ZafeError> {
    let seen = source.viewing()?.overview(&lightwalletd_url)?;
    Ok(history::to_csv(seen.rows.clone(), &to_map(names)))
}
