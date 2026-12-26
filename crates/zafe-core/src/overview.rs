use std::collections::BTreeSet;

use zafe_bonsai::{
    chain::Tip,
    history::{PaidOut, SetAside, Unproven},
    payment::Balance,
    rules::{last_approval_height, leaves_full_delay, Rules, Starts, SEND_BLOCKS},
    TxId,
};

use crate::{
    address_left::address_left,
    chain_access::{ChainServer, ChainView, Clock, Unchecked},
    changes::{Candidate, ChangeStatus, InTheWay, LateCoins, Tap},
    history::{Direction, HistoryRow},
    message::shown_message,
    node,
    pairs::Crowd,
    payees::PayeeBook,
    payments::{Desk, PayError, PaymentStatus, ProposedAgain},
    reading::Reading,
    second_server::Backing,
    vault::{LoggedChange, LoggedPayment, PayeeTerms, Purpose, Step, VaultState},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stage {
    Open,
    Declined,
    NotApproved,
    Stopped,
    Cancelling,
    Cancelled,
    Lost,
    Waiting { sends_at: u32 },
    Approved,
    Sending,
    Sent,
    Expired,
    CantTellYet,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Spender {
    ItsCancel(TxId),
    Payment(TxId),
    MemberChange([u8; 32]),
    CancelOf(TxId),
    Unknown(TxId),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaymentView {
    pub id: TxId,
    pub is_at_an_earlier_address: bool,
    pub author: [u8; 32],
    pub at: u64,
    pub payees: Vec<PayeeTerms>,
    pub stage: Stage,
    pub approvers: Vec<[u8; 32]>,
    pub decliners: Vec<[u8; 32]>,
    pub expiry: u32,
    pub sent_anyway: bool,
    pub cancels: Vec<TxId>,
    pub cancelled_by: Option<TxId>,
    pub one_member_cancels: bool,
    pub canceller: Option<[u8; 32]>,
    pub competes_with: Vec<TxId>,
    pub spender: Option<Spender>,
    pub approvals_needed: u8,
    pub declines_needed: usize,
    pub settled: Option<ChainFacts>,
    pub sends_at: Option<u32>,
    pub holds: u64,
    pub steps: Vec<Step>,
    pub cancel_signers: Vec<[u8; 32]>,
    pub approve_by: Option<u32>,
    pub nobody_asked_to_cancel: bool,
    pub proposed_again: Option<ProposedAgain>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PolicyChangeView {
    pub id: [u8; 32],
    pub author: [u8; 32],
    pub at: u64,
    pub rules: Option<Rules>,
    pub starts: Starts,
    pub approvals: Vec<([u8; 32], u64)>,
    pub declined: Vec<([u8; 32], u64)>,
    pub approve_by: Option<u32>,
    pub accepted: bool,
    pub lapsed: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PolicyView {
    pub now: Option<Rules>,
    pub counted: u64,
    pub next: Option<(u32, Option<Rules>)>,
    pub changes: Vec<PolicyChangeView>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChainFacts {
    pub height: u32,
    pub time_secs: Option<u64>,
    pub confirmations: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Received {
    pub id: TxId,
    pub amount: u64,
    pub is_mining_reward: bool,
    pub facts: ChainFacts,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Unapproved {
    pub id: TxId,
    pub left: u64,
    pub paid_out: PaidOut,
    pub facts: ChainFacts,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaidBefore {
    pub address: String,
    pub amount: u64,
    pub facts: ChainFacts,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Overview {
    pub tip: Tip,
    pub clock: Clock,
    pub server_height: u32,
    pub read_to: u32,
    pub unchecked: Option<Unchecked>,
    pub wait_from: u32,
    pub balance: Balance,
    pub policy: PolicyView,
    pub payments: Vec<PaymentView>,
    pub received: Vec<Received>,
    pub unapproved: Vec<Unapproved>,
    pub address_left: Option<TxId>,
    pub paid_before: Vec<PaidBefore>,
    pub payees: PayeeBook,
    pub knows_earlier_payments: bool,
    pub earlier_payments_unread: bool,
    pub seat_since: Option<u32>,
    pub stuck: Vec<LateCoins>,
    pub on_chain: Vec<(TxId, ChainFacts)>,
    pub rows: Vec<HistoryRow>,
    pub set_aside: Vec<SetAside>,
    pub unproven: Vec<Unproven>,
}

pub fn stage(
    payment: &LoggedPayment,
    status: PaymentStatus,
    spender: Option<Spender>,
    sent_from_here: bool,
) -> Stage {
    match status {
        PaymentStatus::Declined => Stage::Declined,
        PaymentStatus::Open => Stage::Open,
        PaymentStatus::Cancelled => Stage::Cancelling,
        PaymentStatus::TakenBack => Stage::Stopped,
        PaymentStatus::CoinsSpentElsewhere { .. } => match spender {
            Some(Spender::ItsCancel(_)) => Stage::Cancelled,
            Some(Spender::Payment(_) | Spender::CancelOf(_))
                if payment.is_cancelled() || payment.is_taken_back() =>
            {
                Stage::Cancelled
            }
            _ => Stage::Lost,
        },
        PaymentStatus::Expired if payment.is_cancelled() || payment.is_taken_back() => {
            Stage::Cancelled
        }
        PaymentStatus::Waiting { sends_at } => Stage::Waiting { sends_at },
        PaymentStatus::Approved if sent_from_here => Stage::Sending,
        PaymentStatus::Approved => Stage::Approved,
        PaymentStatus::Mined { .. } => Stage::Sent,
        PaymentStatus::NotApprovedInTime => Stage::NotApproved,
        PaymentStatus::Expired => Stage::Expired,
        PaymentStatus::CantTellYet => Stage::CantTellYet,
    }
}

fn payees_of(payment: &LoggedPayment) -> Vec<PayeeTerms> {
    match &payment.purpose {
        Purpose::Pay(payees) => payees.clone(),
        Purpose::ToOurselves | Purpose::Move { .. } | Purpose::FromOld { .. } => Vec::new(),
    }
}

fn approvers_of(state: &VaultState, payment: &LoggedPayment) -> Vec<[u8; 32]> {
    payment
        .live
        .approvers
        .iter()
        .filter_map(|approver| state.author_of(approver))
        .collect()
}

fn policy_of(desk: &Reading) -> Result<PolicyView, PayError> {
    let (state, tip) = (desk.state(), desk.chain().tip.height);
    let wait_from = desk.chain().wait_from;
    let book = desk.rule_book();
    let rules_now = book.in_force(tip);
    let can_still_pass = |starts: Starts| match (starts, rules_now) {
        (Starts::AtHeight(start), Some(rules)) => leaves_full_delay(start, wait_from, rules.delay),
        (Starts::AtHeight(_), None) => false,
        (Starts::AtOnce, _) => true,
    };
    Ok(PolicyView {
        now: rules_now,
        counted: desk.counted()?,
        next: book.next_start(tip),
        changes: state
            .policy_changes
            .iter()
            .map(|logged| PolicyChangeView {
                id: logged.change.hash(),
                author: logged.author,
                at: logged.at,
                rules: logged.change.rules,
                starts: logged.change.starts,
                approvals: logged.approved_at.clone(),
                declined: logged.declined.clone(),
                approve_by: rules_now
                    .and_then(|rules| last_approval_height(logged.change.starts, rules.delay)),
                accepted: logged.accepted,
                lapsed: !logged.accepted
                    && (logged.change.replaces != state.policy.head()
                        || !can_still_pass(logged.change.starts)),
            })
            .collect(),
    })
}

fn spender_of(desk: &Reading, payment: &LoggedPayment, status: PaymentStatus) -> Option<Spender> {
    if !matches!(status, PaymentStatus::CoinsSpentElsewhere { .. }) {
        return None;
    }
    let (id, state) = (payment.live.id, desk.state());
    let (spender, _) = desk.chain().history.spender_of(&id, &payment.live.coins)?;
    let is_its_cancel = payment
        .cancel
        .as_ref()
        .is_some_and(|cancel| cancel.id == spender);
    let logged = desk
        .shown_in(state, &spender)
        .or_else(|| state.payment(&spender).map(AsRef::as_ref));
    let sends_it_home = |other: &LoggedPayment| {
        other.purpose == Purpose::ToOurselves && desk.replaced_by(state, other).contains(&id)
    };
    Some(match logged {
        _ if is_its_cancel => Spender::ItsCancel(spender),
        Some(other) if sends_it_home(other) => Spender::ItsCancel(spender),
        Some(other) => match other.purpose {
            Purpose::Move { change } => Spender::MemberChange(change),
            _ => Spender::Payment(spender),
        },
        None => match state.payment_cancelled_by(&spender) {
            Some(other) => Spender::CancelOf(other.live.id),
            None => Spender::Unknown(spender),
        },
    })
}

fn facts_at(chain: &ChainView, height: u32) -> ChainFacts {
    ChainFacts {
        height,
        time_secs: chain.times.get(&height).copied(),
        confirmations: (chain.known_to().0)
            .saturating_sub(height)
            .saturating_add(1),
    }
}

fn cancel_signers_of(state: &VaultState, payment: &LoggedPayment) -> Vec<[u8; 32]> {
    payment
        .cancel
        .iter()
        .flat_map(|cancel| &cancel.signatures)
        .filter_map(|signature| state.author_of(&signature.member))
        .collect()
}

fn view_of(desk: &Reading, payment: &LoggedPayment, status: PaymentStatus) -> PaymentView {
    view_in(desk, desk.state(), payment, status)
}

fn view_in(
    desk: &Reading,
    state: &VaultState,
    payment: &LoggedPayment,
    status: PaymentStatus,
) -> PaymentView {
    let id = payment.live.id;
    let spender = spender_of(desk, payment, status);
    let is_mined = matches!(status, PaymentStatus::Mined { .. });
    let replacement = desk.shown_payments_in(state).into_iter().find(|other| {
        other.purpose == Purpose::ToOurselves && desk.replaced_by(state, other).contains(&id)
    });
    let asked_by = payment.cancel.as_ref().and_then(|cancel| cancel.asked_by);
    let taken_back_by = payment.is_taken_back().then_some(payment.author);
    PaymentView {
        id,
        is_at_an_earlier_address: !std::ptr::eq(state, desk.state()),
        author: payment.author,
        at: payment.at,
        payees: payees_of(payment),
        stage: stage(payment, status, spender, desk.sent_from_here(&id)),
        spender,
        approvals_needed: payment.vault.required(),
        declines_needed: desk.key_holders(&payment.vault) + 1
            - usize::from(payment.vault.required()).min(desk.key_holders(&payment.vault)),
        settled: match status {
            PaymentStatus::Mined { height } | PaymentStatus::CoinsSpentElsewhere { height } => {
                Some(facts_at(desk.chain(), height))
            }
            _ => None,
        },
        sends_at: payment
            .live
            .waits
            .then(|| payment.live.expiry.saturating_sub(SEND_BLOCKS)),
        cancel_signers: cancel_signers_of(state, payment),
        holds: payment.live.values.iter().sum(),
        steps: payment.steps.clone(),
        approvers: approvers_of(state, payment),
        decliners: payment.declined.clone(),
        expiry: payment.live.expiry,
        sent_anyway: is_mined && !state.still_wants(payment),
        cancels: desk.replaced_by(state, payment),
        one_member_cancels: payment.cancel.is_some(),
        cancelled_by: replacement.map(|other| other.live.id),
        canceller: asked_by
            .or(taken_back_by)
            .or(replacement.map(|other| other.author)),
        competes_with: match status {
            PaymentStatus::Open | PaymentStatus::Waiting { .. } | PaymentStatus::Approved => desk
                .competing(&payment.live.coins)
                .into_iter()
                .filter(|other| *other != id)
                .filter(|other| desk.shown_in(state, other).is_some())
                .collect(),
            _ => Vec::new(),
        },
        approve_by: (status == PaymentStatus::Open)
            .then(|| desk.approve_by(payment))
            .flatten(),
        nobody_asked_to_cancel: payment.cancel.as_ref().is_some_and(|cancel| {
            cancel.asked_by.is_none() && desk.chain().history.mined_at(&cancel.id).is_some()
        }),
        proposed_again: match status {
            PaymentStatus::Open | PaymentStatus::Declined | PaymentStatus::NotApprovedInTime => {
                desk.proposed_again(state, payment)
            }
            _ => None,
        },
    }
}

fn paid_before(desk: &Reading) -> Vec<PaidBefore> {
    let chain = desk.chain();
    desk.earlier_states()
        .iter()
        .flat_map(|state| desk.shown_payments_in(state))
        .filter_map(|payment| Some((payment, chain.history.mined_at(&payment.live.id)?)))
        .flat_map(|(payment, height)| {
            payees_of(payment).into_iter().map(move |payee| PaidBefore {
                address: payee.address.clone(),
                amount: payee.amount,
                facts: facts_at(chain, height),
            })
        })
        .collect()
}

impl Overview {
    pub fn of(desk: &Reading) -> Result<Self, PayError> {
        let (state, chain) = (desk.state(), desk.chain());
        let history = &chain.history;
        let tip = chain.tip;
        let rewards: BTreeSet<[u8; 32]> = history
            .mining_rewards
            .iter()
            .map(|(_, coin)| coin.id.txid)
            .collect();
        let facts = |height: u32| facts_at(chain, height);
        let mut received = Vec::new();
        let mut unapproved = Vec::new();
        let mut on_chain = Vec::new();
        let mut rows = Vec::new();
        for movement in &history.movements {
            let facts = facts(movement.height);
            let row = |direction, amount: u64| HistoryRow {
                date: facts.time_secs,
                txid: *movement.id.as_ref(),
                direction,
                counterparty: String::new(),
                contact: String::new(),
                amount_zat: i128::from(amount),
                fee_zat: None,
                memo: String::new(),
                proposal: String::new(),
                proposer: None,
                approvers: Vec::new(),
            };
            on_chain.push((movement.id, facts));
            if movement.spends.is_empty() {
                received.push(Received {
                    id: movement.id,
                    amount: movement.received,
                    is_mining_reward: rewards.contains(movement.id.as_ref()),
                    facts,
                });
                rows.push(row(Direction::Received, movement.received));
                continue;
            }
            let left = movement.spends.total().saturating_sub(movement.received);
            let cancelled = std::iter::once(state)
                .chain(desk.earlier_states())
                .find_map(|known| known.payment_cancelled_by(&movement.id));
            if let Some(cancelled) = cancelled {
                let mut returned = row(Direction::Sent, 0);
                returned.proposal = cancelled.live.id.to_string();
                returned.proposer = cancelled.cancel.as_ref().and_then(|cancel| cancel.asked_by);
                returned.fee_zat = Some(left);
                rows.push(returned);
                continue;
            }
            let logged = std::iter::once(state)
                .chain(desk.earlier_states())
                .find_map(|known| {
                    let logged = desk
                        .shown_in(known, &movement.id)
                        .or_else(|| known.payment(&movement.id).map(AsRef::as_ref));
                    Some((known, logged?))
                });
            let Some((state, payment)) = logged else {
                let stayed_ours = movement.outflow == 0;
                let is_unapproved = !desk.predates_this_phone(movement.height)
                    && !(desk.lacks_earlier_logs() && stayed_ours);
                if is_unapproved {
                    unapproved.push(Unapproved {
                        id: movement.id,
                        left,
                        paid_out: movement.paid_out.clone(),
                        facts,
                    });
                }
                rows.push(match stayed_ours && !is_unapproved {
                    true => HistoryRow {
                        fee_zat: Some(left),
                        ..row(Direction::Sent, 0)
                    },
                    false => row(Direction::Sent, left),
                });
                continue;
            };
            let payees = payees_of(payment);
            let paid: u64 = payees.iter().map(|payee| payee.amount).sum();
            let known = |amount| HistoryRow {
                proposal: payment.live.id.to_string(),
                proposer: Some(payment.author),
                approvers: approvers_of(state, payment),
                ..row(Direction::Sent, amount)
            };
            let first = rows.len();
            if payees.is_empty() {
                rows.push(known(0));
            }
            rows.extend(payees.iter().map(|payee| HistoryRow {
                counterparty: payee.address.clone(),
                memo: shown_message(&payee.memo),
                ..known(payee.amount)
            }));
            rows[first].fee_zat = Some(left.saturating_sub(paid));
        }
        received.reverse();
        Ok(Self {
            tip,
            clock: chain.clock,
            server_height: chain.server_height,
            read_to: chain.read_to,
            unchecked: chain.unchecked.clone(),
            wait_from: chain.wait_from,
            balance: desk.balance()?,
            policy: policy_of(desk)?,
            payments: desk
                .payments()
                .into_iter()
                .filter(|(payment, _)| !payment.is_a_move())
                .map(|(payment, status)| view_of(desk, payment, status))
                .chain(desk.state_before().into_iter().flat_map(|before| {
                    desk.waiting_before()
                        .into_iter()
                        .map(move |(payment, status)| view_in(desk, before, payment, status))
                }))
                .collect(),
            received,
            unapproved,
            address_left: address_left(history, desk.facts.current, state),
            paid_before: paid_before(desk),
            payees: PayeeBook::of(desk),
            knows_earlier_payments: !desk.lacks_earlier_logs(),
            earlier_payments_unread: desk.is_unread,
            seat_since: desk.seat_since(),
            stuck: desk
                .late_coins()?
                .into_iter()
                .filter(|late| late.holders < usize::from(late.required))
                .collect(),
            on_chain,
            rows,
            set_aside: chain.history.set_aside.clone(),
            unproven: chain.history.unproven.clone(),
        })
    }

    pub fn payment(&self, id: &TxId) -> Option<&PaymentView> {
        self.payments.iter().find(|payment| payment.id == *id)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum JoinerStage {
    Invited,
    Joined,
    WordsToCompare,
    WordsConfirmed,
    Named,
    Ready,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct JoinerView {
    pub identity: Option<[u8; 32]>,
    pub stage: JoinerStage,
    pub words: Option<String>,
    pub has_started: bool,
    pub confirmed_by_me: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChangeAction {
    Nothing,
    WaitForJoiners,
    CompareWords,
    SaveAndBackUp,
    WaitForOthers,
    Approve,
    Follow,
    Left,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChangeView {
    pub id: [u8; 32],
    pub proposer: [u8; 32],
    pub at: u64,
    pub status: ChangeStatus,
    pub leaving: Vec<[u8; 32]>,
    pub staying: Vec<[u8; 32]>,
    pub joiners: Vec<JoinerView>,
    pub crowd: Crowd,
    pub old_size: (u16, u16),
    pub new_size: (u16, u16),
    pub everyone_must_approve: bool,
    pub ready: Vec<[u8; 32]>,
    pub ready_needed: u16,
    pub approvers: Vec<[u8; 32]>,
    pub declined: Vec<([u8; 32], u64)>,
    pub approve_by: Option<u32>,
    pub sends_at: Option<u32>,
    pub moving: u64,
    pub left_behind: u64,
    pub late_coins_can_follow: bool,
    pub stuck_if_approved: u64,
    pub in_the_way: InTheWay,
    pub stuck_at_earlier: Vec<LateCoins>,
    pub joining: u16,
    pub wait_blocks: u32,
    pub can_follow: bool,
    pub follows_at: Option<u32>,
    pub was_called_off: bool,
    pub backing: Backing,
    pub is_put_away: bool,
    pub can_take_back: bool,
    pub action: ChangeAction,
}

fn joiners_of(change: &LoggedChange, candidates: &[Candidate]) -> Vec<JoinerView> {
    let mut joiners: Vec<JoinerView> = match &change.formed {
        Some(formed) => formed
            .joiners
            .iter()
            .map(|joiner| {
                let candidate = candidates
                    .iter()
                    .find(|candidate| candidate.identity == joiner.identity);
                let is_ready = formed.ready.contains(&joiner.keys.key.0);
                JoinerView {
                    identity: Some(joiner.identity.sig_pk),
                    stage: if is_ready {
                        JoinerStage::Ready
                    } else {
                        JoinerStage::Named
                    },
                    words: candidate
                        .and_then(|candidate| candidate.compared.as_ref())
                        .map(|compared| compared.words.clone()),
                    has_started: candidate.is_some_and(|candidate| candidate.has_started),
                    confirmed_by_me: candidate.is_some_and(|candidate| candidate.confirmed),
                }
            })
            .collect(),
        None => candidates
            .iter()
            .map(|candidate| JoinerView {
                identity: Some(candidate.identity.sig_pk),
                stage: match (&candidate.compared, candidate.confirmed) {
                    (None, _) => JoinerStage::Joined,
                    (Some(_), false) => JoinerStage::WordsToCompare,
                    (Some(_), true) => JoinerStage::WordsConfirmed,
                },
                words: candidate
                    .compared
                    .as_ref()
                    .map(|compared| compared.words.clone()),
                has_started: candidate.has_started,
                confirmed_by_me: candidate.confirmed,
            })
            .collect(),
    };
    while joiners.len() < usize::from(change.terms.joining) {
        joiners.push(JoinerView {
            identity: None,
            stage: JoinerStage::Invited,
            words: None,
            has_started: false,
            confirmed_by_me: false,
        });
    }
    joiners
}

fn spent(payment: &LoggedPayment) -> u64 {
    payment.live.values.iter().sum()
}

fn arrived(payment: &LoggedPayment) -> u64 {
    spent(payment).saturating_sub(payment.fee().unwrap_or(0))
}

#[derive(Default)]
struct Mine {
    tap: Option<Tap>,
    has_saved: bool,
}

fn change_view(
    desk: &Reading,
    change: &LoggedChange,
    candidates: &[Candidate],
    mine: &Mine,
) -> Result<ChangeView, PayError> {
    let state = desk.state();
    let me = desk.viewer.id;
    let status = desk.change_status(change);
    let old = &state.descriptor;
    let staying: Vec<[u8; 32]> = old
        .members
        .iter()
        .map(|member| member.identity.sig_pk)
        .filter(|pk| change.stays(pk))
        .collect();
    let new_members = staying.len() as u16 + change.terms.joining;
    let settled = desk.settled_set(change);
    let most_signed = change
        .moves
        .iter()
        .rev()
        .max_by_key(|moves| moves.approvers.len());
    let moves = settled.or(most_signed);
    let payments: Vec<&LoggedPayment> = moves
        .into_iter()
        .flat_map(|moves| state.moved_by(moves))
        .map(AsRef::as_ref)
        .collect();
    let now = desk.coins_now();
    let tap = &mine.tap;
    let (moving, chosen): (u64, Vec<_>) = match (settled, tap) {
        (Some(_), _) if !matches!(status, ChangeStatus::Lapsed) => (
            match status {
                ChangeStatus::Done { .. } => payments.iter().copied().map(arrived).sum(),
                _ => payments.iter().copied().map(spent).sum(),
            },
            payments
                .iter()
                .flat_map(|payment| payment.live.coins.clone())
                .collect(),
        ),
        (_, Some(tap)) => (
            now.iter()
                .filter(|coin| tap.coins.contains(&coin.id))
                .map(|coin| coin.value)
                .sum(),
            tap.coins.clone(),
        ),
        _ => {
            let coins = desk.would_move()?;
            (
                coins.iter().map(|coin| coin.value).sum(),
                coins.iter().map(|coin| coin.id).collect(),
            )
        }
    };
    let left_behind: u64 = now
        .iter()
        .filter(|coin| !chosen.contains(&coin.id))
        .map(|coin| coin.value)
        .sum();
    let ready: Vec<[u8; 32]> = change
        .formed
        .iter()
        .flat_map(|formed| {
            formed
                .descriptor
                .members
                .iter()
                .filter(|member| formed.ready.contains(&member.keys.key.0))
                .map(|member| member.identity.sig_pk)
        })
        .collect();
    let declined = desk.declined(change);
    let approvers: Vec<[u8; 32]> = moves
        .iter()
        .flat_map(|moves| &moves.approvers)
        .filter_map(|member| state.author_of(member))
        .filter(|approver| declined.iter().all(|(who, _)| who != approver))
        .collect();
    let joiners = joiners_of(change, candidates);
    let i_stay = change.stays(&me);
    let words_open = joiners.iter().any(|joiner| !joiner.confirmed_by_me);
    let all_joined = joiners
        .iter()
        .all(|joiner| joiner.stage == JoinerStage::Ready);
    let wants_words = joiners
        .iter()
        .any(|joiner| joiner.words.is_some() && !joiner.confirmed_by_me);
    let is_short = !all_joined || ready.len() < usize::from(change.terms.threshold);
    let is_signed = tap.as_ref().is_some_and(|tap| tap.is_signed_already);
    let action = match status {
        ChangeStatus::Done { .. } if i_stay => ChangeAction::Follow,
        ChangeStatus::Done { .. } => ChangeAction::Left,
        ChangeStatus::Approved { .. } | ChangeStatus::TakenBack => ChangeAction::Nothing,
        _ if desk.is_decided_elsewhere(change) => ChangeAction::Nothing,
        _ if wants_words => ChangeAction::CompareWords,
        ChangeStatus::Gathering => ChangeAction::WaitForJoiners,
        _ if words_open => ChangeAction::WaitForJoiners,
        _ if i_stay && (!ready.contains(&me) || !mine.has_saved) => ChangeAction::SaveAndBackUp,
        _ if is_short || is_signed => ChangeAction::WaitForOthers,
        _ => ChangeAction::Approve,
    };
    let my_key = old.member(&me).map(|member| member.keys.key.0);
    Ok(ChangeView {
        id: change.id,
        proposer: change.author,
        at: change.at,
        status,
        leaving: change.terms.leaving.clone(),
        old_size: (old.threshold, old.members.len() as u16),
        new_size: (change.terms.threshold, new_members),
        everyone_must_approve: change.terms.threshold == new_members
            && usize::from(old.threshold) != old.members.len(),
        ready,
        ready_needed: change.terms.threshold,
        approvers,
        declined,
        approve_by: payments
            .first()
            .filter(|_| matches!(status, ChangeStatus::Formed))
            .and_then(|payment| desk.approve_by(payment)),
        sends_at: match status {
            ChangeStatus::Approved { sends_at } => sends_at,
            _ => None,
        },
        moving,
        left_behind,
        late_coins_can_follow: staying.len() >= usize::from(old.threshold),
        stuck_if_approved: match staying.len() >= usize::from(old.threshold) {
            true => 0,
            false => left_behind,
        },
        in_the_way: match status {
            ChangeStatus::Gathering | ChangeStatus::Formed | ChangeStatus::Lapsed => {
                desk.in_the_way(&change.terms.leaving)?
            }
            _ => InTheWay::default(),
        },
        stuck_at_earlier: match status {
            ChangeStatus::Gathering | ChangeStatus::Formed | ChangeStatus::Lapsed => {
                desk.stuck_at_earlier(&change.terms.leaving)?
            }
            _ => Vec::new(),
        },
        joining: change.terms.joining,
        wait_blocks: desk.wait_blocks(),
        can_follow: i_stay
            && desk
                .follows_at(change)
                .is_some_and(|at| desk.chain().known_to().covers(at)),
        follows_at: desk.follows_at(change),
        was_called_off: desk.was_called_off(change),
        backing: desk.backing_of_change(change),
        is_put_away: desk.is_put_away(&change.id),
        can_take_back: change.author == me
            && !change.taken_back
            && matches!(status, ChangeStatus::Gathering | ChangeStatus::Formed)
            && my_key.is_some_and(|key| !change.signed_by_another(&key)),
        staying,
        joiners,
        crowd: Crowd::Usual,
        action,
    })
}

pub async fn changes_of<S: ChainServer>(desk: &Desk<'_, S>) -> Result<Vec<ChangeView>, PayError> {
    if let Some(refused) = desk.take_refusal() {
        return Err(refused);
    }
    let mut views = Vec::new();
    for change in &desk.state().changes {
        let is_open = matches!(
            desk.change_status(change),
            ChangeStatus::Gathering | ChangeStatus::Formed | ChangeStatus::Lapsed
        );
        let candidates = match is_open && change.terms.joining > 0 {
            true => match Box::pin(desk.candidates(&change.id)).await {
                Ok(candidates) => candidates,
                Err(PayError::Node(error)) if node::relay_may_answer_later(&error) => {
                    return Err(error.into())
                }
                Err(error) => {
                    tracing::warn!("reading who joined: {error}");
                    Vec::new()
                }
            },
            false => Vec::new(),
        };
        let may_sign = matches!(
            desk.change_status(change),
            ChangeStatus::Formed | ChangeStatus::Lapsed
        ) && !change.taken_back;
        let mine = Mine {
            tap: may_sign.then(|| desk.tap(&change.id).ok()).flatten(),
            has_saved: desk.has_saved(change),
        };
        let view = change_view(desk, change, &candidates, &mine)?;
        views.push(ChangeView {
            crowd: match candidates.is_empty() {
                true => Crowd::Usual,
                false => desk.crowd(&change.id)?,
            },
            ..view
        });
    }
    Ok(views)
}

pub fn changes_watched(reading: &Reading) -> Result<Vec<ChangeView>, PayError> {
    reading
        .state()
        .changes
        .iter()
        .map(|change| {
            let seen = change_view(reading, change, &[], &Mine::default())?;
            Ok(ChangeView {
                can_follow: false,
                can_take_back: false,
                action: ChangeAction::Nothing,
                ..seen
            })
        })
        .collect()
}
