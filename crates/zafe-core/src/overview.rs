use std::collections::BTreeSet;

use zafe_bonsai::{chain::Tip, payment::Balance, TxId};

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
        PaymentStatus::Expired => Stage::Expired,
    }
}

fn payees_of(payment: &LoggedPayment) -> Vec<PayeeTerms> {
    match &payment.purpose {
        Purpose::Pay(payees) => payees.clone(),
        Purpose::ToOurselves => Vec::new(),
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

fn view_of(state: &VaultState, payment: &LoggedPayment, status: PaymentStatus) -> PaymentView {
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
            payments: desk
                .payments()
                .into_iter()
                .map(|(payment, status)| view_of(state, payment, status))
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
