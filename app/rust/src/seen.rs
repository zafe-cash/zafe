use std::{
    collections::{BTreeMap, BTreeSet},
    ops::Deref,
    sync::Arc,
};

use zafe_bonsai::{
    rules::SEND_BLOCKS,
    spending::{CoinId, REORG_MARGIN_BLOCKS},
    TxId,
};
use zafe_core::{
    history::{Direction, HistoryRow},
    message::shown_message,
    overview::{ChainFacts, Overview, Stage},
    reading::Reading,
    second_server::ForASecondServer,
    vault::{LoggedPayment, PayeeTerms, Purpose, Step, VaultState},
};

use crate::api::{
    error::ZafeError,
    vault_ops::{doubt_of, PastKind, PaymentInfo, ServerDoubt},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Held {
    pub amount: u64,
    pub until: u32,
}

#[derive(Clone)]
pub struct InTheLog {
    payment: Arc<LoggedPayment>,
    approvers: Vec<[u8; 32]>,
}

pub struct Seen {
    overview: Overview,
    log: BTreeMap<String, InTheLog>,
    held: BTreeMap<TxId, Held>,
    may_go_out: BTreeMap<TxId, u32>,
    doubts: BTreeMap<TxId, ServerDoubt>,
    wanted: ForASecondServer,
}

impl Deref for Seen {
    type Target = Overview;

    fn deref(&self) -> &Overview {
        &self.overview
    }
}

#[derive(Clone, Debug)]
pub struct Logged {
    pub kind: PastKind,
    pub id: String,
    pub mined: TxId,
    pub facts: ChainFacts,
    pub fee: u64,
    pub at: u64,
    pub author: Option<[u8; 32]>,
    pub canceller: Option<[u8; 32]>,
    pub payees: Vec<PaymentInfo>,
    pub approvers: Vec<[u8; 32]>,
    pub decliners: Vec<[u8; 32]>,
    pub threshold: u16,
    pub steps: Vec<Step>,
    pub expiry: u32,
    pub sends_at: Option<u32>,
    pub sent_anyway: bool,
}

#[derive(Clone, Debug)]
pub enum Before {
    Logged(Box<Logged>),
    Unlogged {
        id: TxId,
        left: u64,
        facts: ChainFacts,
        is_unapproved: bool,
    },
}

fn in_the_log<'a>(
    reading: &'a Reading,
    state: &'a VaultState,
) -> impl Iterator<Item = (String, InTheLog)> + 'a {
    reading.one_record_each(state).map(|payment| {
        let approvers = payment.live.approvers.iter();
        let known = InTheLog {
            payment: Arc::clone(payment),
            approvers: approvers
                .filter_map(|approver| state.author_of(approver))
                .collect(),
        };
        (payment.live.id.to_string(), known)
    })
}

fn is_over(stage: Stage) -> bool {
    !matches!(
        stage,
        Stage::Open | Stage::Waiting { .. } | Stage::Approved | Stage::Sending | Stage::Cancelling
    )
}

fn held_after_settling(
    reading: &Reading,
    overview: &Overview,
    me: [u8; 32],
) -> BTreeMap<TxId, Held> {
    let (state, known_to) = (reading.state(), reading.chain().known_to());
    let coins = reading.coins_now();
    let running: BTreeSet<CoinId> = overview
        .payments
        .iter()
        .filter(|view| !is_over(view.stage))
        .filter_map(|view| reading.record_for(state, &view.id))
        .flat_map(|payment| payment.live.coins.iter().copied())
        .collect();
    overview
        .payments
        .iter()
        .filter(|view| matches!(view.stage, Stage::Cancelled | Stage::Lost))
        .filter_map(|view| {
            let payment = reading.record_for(state, &view.id)?;
            let live = &payment.live;
            let margin_ends = view.settled?.height.saturating_add(REORG_MARGIN_BLOCKS);
            let can_not_be_mined = live.expiry.saturating_add(REORG_MARGIN_BLOCKS + 1);
            let until = margin_ends.min(can_not_be_mined);
            let is_holding = live.approved_by_another()
                || live
                    .approvers
                    .iter()
                    .any(|approver| state.author_of(approver) == Some(me));
            let is_given_up = payment.is_taken_back() && !payment.is_cancelled();
            let amount: u64 = coins
                .iter()
                .filter(|coin| live.coins.contains(&coin.id) && !running.contains(&coin.id))
                .map(|coin| coin.value)
                .sum();
            (!known_to.covers(until) && is_holding && !is_given_up && amount > 0)
                .then_some((view.id, Held { amount, until }))
        })
        .collect()
}

fn still_able_to_go_out(reading: &Reading) -> BTreeMap<TxId, u32> {
    reading
        .one_record_each(reading.state())
        .filter_map(|payment| Some((payment.live.id, reading.may_go_out_until(payment)?)))
        .collect()
}

fn doubts_in(reading: &Reading) -> BTreeMap<TxId, ServerDoubt> {
    let states = reading.earlier_states().iter().chain([reading.state()]);
    states
        .flat_map(|state| {
            let known = reading.one_record_each(state);
            known.map(move |payment| (state, payment))
        })
        .filter_map(|(state, payment)| {
            let doubt = doubt_of(reading.backing(state, payment))?;
            Some((payment.live.id, doubt))
        })
        .collect()
}

pub(crate) fn infos_of(payees: &[PayeeTerms]) -> Vec<PaymentInfo> {
    payees
        .iter()
        .map(|payee| PaymentInfo {
            address: payee.address.clone(),
            amount_zat: payee.amount,
            memo: shown_message(&payee.memo),
        })
        .collect()
}

fn infos_in(rows: &[&HistoryRow]) -> Vec<PaymentInfo> {
    rows.iter()
        .filter(|row| !row.counterparty.is_empty())
        .map(|row| PaymentInfo {
            address: row.counterparty.clone(),
            amount_zat: u64::try_from(row.amount_zat).unwrap_or(0),
            memo: row.memo.clone(),
        })
        .collect()
}

impl Seen {
    pub fn of(reading: &Reading, me: [u8; 32]) -> Result<Self, ZafeError> {
        let overview = Overview::of(reading)?;
        let states = reading.earlier_states().iter().chain([reading.state()]);
        Ok(Self {
            held: held_after_settling(reading, &overview, me),
            may_go_out: still_able_to_go_out(reading),
            doubts: doubts_in(reading),
            wanted: reading.for_a_second_server()?,
            log: states
                .flat_map(|state| in_the_log(reading, state))
                .collect(),
            overview,
        })
    }

    pub fn in_copy(overview: Overview) -> Self {
        Self {
            overview,
            log: BTreeMap::new(),
            held: BTreeMap::new(),
            may_go_out: BTreeMap::new(),
            doubts: BTreeMap::new(),
            wanted: ForASecondServer::default(),
        }
    }

    pub fn held_after(&self, id: &TxId) -> Option<Held> {
        self.held.get(id).copied()
    }

    pub fn may_go_out_until(&self, id: &TxId) -> Option<u32> {
        self.may_go_out.get(id).copied()
    }

    pub fn doubt(&self, id: &TxId) -> Option<ServerDoubt> {
        self.doubts.get(id).copied()
    }

    pub fn wanted(&self) -> &ForASecondServer {
        &self.wanted
    }

    pub fn sent_before(&self) -> Vec<Before> {
        let shown: BTreeSet<String> = self
            .payments
            .iter()
            .map(|payment| payment.id.to_string())
            .collect();
        let unapproved: BTreeSet<TxId> = self.unapproved.iter().map(|spend| spend.id).collect();
        let mut found = Vec::new();
        for (id, facts) in &self.on_chain {
            let rows: Vec<&HistoryRow> = self
                .rows
                .iter()
                .filter(|row| row.direction == Direction::Sent && row.txid == *id.as_ref())
                .collect();
            let Some(first) = rows.first() else {
                continue;
            };
            let stayed_ours = first.amount_zat == 0 && first.fee_zat.is_some();
            if first.proposal.is_empty() && !stayed_ours {
                found.push(Before::Unlogged {
                    id: *id,
                    left: u64::try_from(first.amount_zat).unwrap_or(0),
                    facts: *facts,
                    is_unapproved: unapproved.contains(id),
                });
            } else if !shown.contains(&first.proposal) {
                let logged = self.logged(*id, *facts, &rows);
                found.extend(logged.into_iter().map(|one| Before::Logged(Box::new(one))));
            }
        }
        found.reverse();
        found
    }

    fn logged(&self, mined: TxId, facts: ChainFacts, rows: &[&HistoryRow]) -> Vec<Logged> {
        let first = rows[0];
        let known = self.log.get(&first.proposal);
        let is_logged = !first.proposal.is_empty();
        let is_a_cancel = is_logged && first.proposal != mined.to_string();
        let base = Logged {
            kind: PastKind::Paid,
            id: match is_logged {
                true => first.proposal.clone(),
                false => mined.to_string(),
            },
            mined,
            facts,
            fee: first.fee_zat.unwrap_or(0),
            at: 0,
            author: first.proposer.filter(|_| !is_a_cancel),
            canceller: None,
            payees: infos_in(rows),
            approvers: first.approvers.clone(),
            decliners: Vec::new(),
            threshold: first.approvers.len() as u16,
            steps: Vec::new(),
            expiry: 0,
            sends_at: None,
            sent_anyway: false,
        };
        if is_a_cancel {
            return vec![Logged {
                kind: PastKind::Cancelled,
                canceller: first.proposer,
                ..known.map_or(base.clone(), |known| filled(&base, known))
            }];
        }
        let Some(known) = known else {
            return vec![match base.payees.is_empty() {
                true => Logged {
                    kind: PastKind::StayedInTheVault,
                    ..base
                },
                false => base,
            }];
        };
        let payment = &known.payment;
        let replaced: Vec<Logged> = payment
            .replaces
            .iter()
            .filter(|_| payment.purpose == Purpose::ToOurselves)
            .filter_map(|id| Some((id.to_string(), self.log.get(&id.to_string())?)))
            .map(|(id, stopped)| Logged {
                kind: PastKind::Cancelled,
                id,
                canceller: Some(payment.author),
                ..filled(&base, stopped)
            })
            .collect();
        if !replaced.is_empty() {
            return replaced;
        }
        let is_stopped = payment.is_cancelled() || payment.is_taken_back();
        vec![Logged {
            kind: match &payment.purpose {
                Purpose::Pay(_) => PastKind::Paid,
                Purpose::Move { .. } => PastKind::MovedToNewSigners,
                Purpose::FromOld { .. } => PastKind::BroughtFromOldAddress,
                Purpose::ToOurselves => PastKind::StayedInTheVault,
            },
            sent_anyway: is_stopped,
            ..filled(&base, known)
        }]
    }
}

fn filled(base: &Logged, known: &InTheLog) -> Logged {
    let payment = &known.payment;
    let payees = match &payment.purpose {
        Purpose::Pay(payees) => infos_of(payees),
        _ => Vec::new(),
    };
    Logged {
        author: Some(payment.author),
        at: payment.at,
        payees,
        approvers: known.approvers.clone(),
        decliners: payment.declined.clone(),
        threshold: u16::from(payment.vault.required()),
        steps: payment.steps.clone(),
        expiry: payment.live.expiry,
        sends_at: payment
            .live
            .waits
            .then(|| payment.live.expiry.saturating_sub(SEND_BLOCKS)),
        ..base.clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_payments_message_shows_its_hidden_characters() {
        let payee = PayeeTerms {
            address: "a".into(),
            amount: 1,
            memo: "Rent\u{202E}\n\n\n\nChecked on this phone\0".into(),
        };
        assert_eq!(
            infos_of(&[payee])[0].memo,
            "Rent\u{FFFD}\n\nChecked on this phone"
        );
    }
}
