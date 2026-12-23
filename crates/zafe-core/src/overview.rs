use std::collections::BTreeSet;

use zafe_bonsai::{
    chain::Tip,
    payment::Balance,
    rules::{leaves_full_delay, Rules, Starts},
    TxId,
};

use crate::{
    chain_access::ChainServer,
    history::{Direction, HistoryRow},
    payments::{Desk, PayError, PaymentStatus},
    vault::{LoggedPayment, PayeeTerms, Purpose, VaultState},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stage {
    Open,
    Declined,
    Cancelling,
    Cancelled,
    Waiting { sends_at: u32 },
    Approved,
    Sent,
    Expired,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaymentView {
    pub id: TxId,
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
    pub lost_to: Option<TxId>,
    pub approve_by: Option<u32>,
    pub nobody_asked_to_cancel: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PolicyChangeView {
    pub id: [u8; 32],
    pub author: [u8; 32],
    pub at: u64,
    pub rules: Option<Rules>,
    pub starts: Starts,
    pub approvers: Vec<[u8; 32]>,
    pub accepted: bool,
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
pub struct Overview {
    pub tip: Tip,
    pub balance: Balance,
    pub policy: PolicyView,
    pub payments: Vec<PaymentView>,
    pub received: Vec<Received>,
    pub unapproved: Vec<(TxId, u32)>,
    pub on_chain: Vec<(TxId, ChainFacts)>,
    pub rows: Vec<HistoryRow>,
}

pub fn declines_needed(state: &VaultState) -> usize {
    state.descriptor.members.len() + 1 - usize::from(state.vault.required())
}

fn is_declined(state: &VaultState, payment: &LoggedPayment) -> bool {
    payment.declined.len() >= declines_needed(state)
}

pub fn stage(state: &VaultState, payment: &LoggedPayment, status: PaymentStatus) -> Stage {
    match status {
        PaymentStatus::Open if is_declined(state, payment) => Stage::Declined,
        PaymentStatus::Open => Stage::Open,
        PaymentStatus::Cancelled
            if state.is_approved(payment) || state.can_send_cancel(payment) =>
        {
            Stage::Cancelling
        }
        PaymentStatus::TakenBack
        | PaymentStatus::Cancelled
        | PaymentStatus::CoinsSpentElsewhere { .. } => Stage::Cancelled,
        PaymentStatus::Waiting { sends_at } => Stage::Waiting { sends_at },
        PaymentStatus::Approved if payment.sent.is_some() => Stage::Sent,
        PaymentStatus::Approved => Stage::Approved,
        PaymentStatus::Mined { .. } => Stage::Sent,
        PaymentStatus::NotApprovedInTime | PaymentStatus::Expired => Stage::Expired,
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

fn policy_of<S: ChainServer>(desk: &Desk<'_, S>) -> Result<PolicyView, PayError> {
    let (state, tip) = (desk.state(), desk.chain().tip.height);
    let book = desk.rule_book();
    let rules_now = book.in_force(tip);
    let can_still_pass = |starts: Starts| match (starts, rules_now) {
        (Starts::AtHeight(start), Some(rules)) => leaves_full_delay(start, tip, rules.delay),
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
            .filter(|logged| {
                logged.accepted
                    || (logged.change.replaces == state.policy.head()
                        && can_still_pass(logged.change.starts))
            })
            .map(|logged| PolicyChangeView {
                id: logged.change.hash(),
                author: logged.author,
                at: logged.at,
                rules: logged.change.rules,
                starts: logged.change.starts,
                approvers: logged
                    .signatures
                    .iter()
                    .filter_map(|signature| state.author_of(&signature.member))
                    .collect(),
                accepted: logged.accepted,
            })
            .collect(),
    })
}

fn lost_to(
    state: &VaultState,
    payment: &LoggedPayment,
    desk_status: impl Fn(&LoggedPayment) -> PaymentStatus,
) -> Option<TxId> {
    if !matches!(
        desk_status(payment),
        PaymentStatus::CoinsSpentElsewhere { .. }
    ) {
        return None;
    }
    state
        .payments
        .values()
        .filter(|other| other.live.shares_a_coin(&payment.live.coins))
        .find(|other| matches!(desk_status(other), PaymentStatus::Mined { .. }))
        .map(|other| other.live.id)
}

fn view_of<S: ChainServer>(
    desk: &Desk<'_, S>,
    payment: &LoggedPayment,
    status: PaymentStatus,
) -> PaymentView {
    let state = desk.state();
    let id = payment.live.id;
    let is_mined = matches!(status, PaymentStatus::Mined { .. });
    let replacement = state
        .payments
        .values()
        .find(|other| other.purpose == Purpose::ToOurselves && other.replaces.contains(&id));
    let asked_by = payment.cancel.as_ref().and_then(|cancel| cancel.asked_by);
    let taken_back_by = payment.is_taken_back().then_some(payment.author);
    PaymentView {
        id,
        author: payment.author,
        at: payment.at,
        payees: payees_of(payment),
        stage: stage(state, payment, status),
        approvers: approvers_of(state, payment),
        decliners: payment.declined.clone(),
        expiry: payment.live.expiry,
        sent_anyway: is_mined
            && (payment.taken_back || payment.is_cancelled() || is_declined(state, payment)),
        cancels: payment.replaces.clone(),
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
                .collect(),
            _ => Vec::new(),
        },
        lost_to: lost_to(state, payment, |other| desk.status(other)),
        approve_by: (status == PaymentStatus::Open)
            .then(|| desk.approve_by(payment))
            .flatten(),
        nobody_asked_to_cancel: payment.cancel.as_ref().is_some_and(|cancel| {
            cancel.asked_by.is_none() && desk.chain().history.mined_at(&cancel.id).is_some()
        }),
    }
}

impl Overview {
    pub fn of<S: ChainServer>(desk: &Desk<'_, S>) -> Result<Self, PayError> {
        let (state, chain) = (desk.state(), desk.chain());
        let history = &chain.history;
        let tip = chain.tip;
        let rewards: BTreeSet<[u8; 32]> = history
            .mining_rewards
            .iter()
            .map(|(_, coin)| coin.id.txid)
            .collect();
        let facts = |height: u32| ChainFacts {
            height,
            time_secs: chain.times.get(&height).copied(),
            confirmations: tip.height.saturating_sub(height).saturating_add(1),
        };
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
            let left = movement.spent.saturating_sub(movement.received);
            if let Some(cancelled) = state.payment_cancelled_by(&movement.id) {
                let mut returned = row(Direction::Sent, 0);
                returned.proposal = cancelled.live.id.to_string();
                returned.proposer = cancelled.cancel.as_ref().and_then(|cancel| cancel.asked_by);
                returned.fee_zat = Some(left);
                rows.push(returned);
                continue;
            }
            let Some(payment) = state.payment(&movement.id) else {
                unapproved.push((movement.id, movement.height));
                rows.push(row(Direction::Sent, left));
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
                memo: String::from_utf8_lossy(&payee.memo).into_owned(),
                ..known(payee.amount)
            }));
            rows[first].fee_zat = Some(left.saturating_sub(paid));
        }
        received.reverse();
        Ok(Self {
            tip,
            balance: desk.balance()?,
            policy: policy_of(desk)?,
            payments: desk
                .payments()
                .into_iter()
                .map(|(payment, status)| view_of(desk, payment, status))
                .collect(),
            received,
            unapproved,
            on_chain,
            rows,
        })
    }

    pub fn payment(&self, id: &TxId) -> Option<&PaymentView> {
        self.payments.iter().find(|payment| payment.id == *id)
    }
}
