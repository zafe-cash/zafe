use rust_lib_zafe::{
    api::vault_ops::{sent_before_in, PastKind, ProposalStage},
    seen::Seen,
};
use zafe_bonsai::{chain::Tip, payment::Balance, TxId};
use zafe_core::{
    chain_access::Clock,
    history::{Direction, HistoryRow},
    overview::{ChainFacts, Overview, PolicyView, Unapproved},
};

const ANA: [u8; 32] = [1; 32];
const BEN: [u8; 32] = [2; 32];

fn id(n: u8) -> TxId {
    let mut bytes = [0; 32];
    bytes[0] = n;
    TxId::from_bytes(bytes)
}

fn row(txid: TxId, proposal: Option<TxId>, amount: i128) -> HistoryRow {
    HistoryRow {
        date: Some(u64::from(txid.as_ref()[0]) * 100),
        txid: *txid.as_ref(),
        direction: Direction::Sent,
        counterparty: String::new(),
        contact: String::new(),
        amount_zat: amount,
        fee_zat: None,
        memo: String::new(),
        proposal: proposal.map(|id| id.to_string()).unwrap_or_default(),
        proposer: proposal.map(|_| ANA),
        approvers: vec![ANA, BEN],
    }
}

fn paid(txid: TxId, to: &str, amount: i128) -> HistoryRow {
    HistoryRow {
        counterparty: to.into(),
        ..row(txid, Some(txid), amount)
    }
}

fn overview(rows: Vec<HistoryRow>, unapproved: &[TxId]) -> Overview {
    let facts = |id: &TxId| ChainFacts {
        height: u32::from(id.as_ref()[0]),
        time_secs: Some(u64::from(id.as_ref()[0]) * 100),
        confirmations: 1,
    };
    let mut on_chain: Vec<(TxId, ChainFacts)> = rows
        .iter()
        .map(|row| TxId::from_bytes(row.txid))
        .map(|id| (id, facts(&id)))
        .collect();
    on_chain.dedup();
    Overview {
        earlier_payments_unread: false,
        unproven: Vec::new(),
        payees: Default::default(),
        address_left: None,
        tip: Tip {
            height: 100,
            time_secs: 10_000,
        },
        clock: Clock::Fits,
        server_height: 100,
        read_to: 100,
        unchecked: None,
        wait_from: 100,
        balance: Balance::default(),
        policy: PolicyView {
            now: None,
            counted: 0,
            next: None,
            changes: Vec::new(),
        },
        payments: Vec::new(),
        received: Vec::new(),
        unapproved: unapproved
            .iter()
            .map(|id| Unapproved {
                id: *id,
                left: 5,
                paid_out: Default::default(),
                facts: facts(id),
            })
            .collect(),
        paid_before: Vec::new(),
        knows_earlier_payments: true,
        seat_since: None,
        stuck: Vec::new(),
        on_chain,
        rows,
        set_aside: Vec::new(),
    }
}

#[test]
fn every_way_money_left_is_told_once_newest_first() {
    let rows = vec![
        paid(id(1), "one", 10),
        paid(id(1), "two", 20),
        row(id(2), Some(id(9)), 0),
        row(id(3), Some(id(3)), 0),
        row(id(4), None, 7),
        row(id(5), None, 5),
    ];
    let sent = sent_before_in(&Seen::in_copy(overview(rows, &[id(5)])), BEN);
    let told: Vec<_> = sent
        .payments
        .iter()
        .map(|past| (past.kind, past.proposal.id.clone(), past.proposal.total_zat))
        .collect();
    assert_eq!(
        told,
        [
            (PastKind::StayedInTheVault, id(3).to_string(), 0),
            (PastKind::Cancelled, id(9).to_string(), 0),
            (PastKind::Paid, id(1).to_string(), 30),
        ]
    );
    let cancelled = &sent.payments[1].proposal;
    assert_eq!(cancelled.stage, ProposalStage::Cancelled);
    assert_eq!(cancelled.canceller, Some(hex::encode(ANA)));
    assert_eq!(cancelled.spender.as_ref().unwrap().id, id(2).to_string());
    assert_eq!(sent.payments[2].proposal.payments.len(), 2);
    assert_eq!(sent.payments[2].proposal.txid, Some(id(1).to_string()));
    let unlogged: Vec<_> = sent
        .unlogged
        .iter()
        .map(|spend| (spend.txid.clone(), spend.left_zat, spend.is_unapproved))
        .collect();
    assert_eq!(
        unlogged,
        [(id(5).to_string(), 5, true), (id(4).to_string(), 7, false)]
    );
}

#[test]
fn a_move_from_a_log_nobody_gave_this_device_is_not_a_payment() {
    let moved = HistoryRow {
        fee_zat: Some(7),
        ..row(id(6), None, 0)
    };
    let sent = sent_before_in(&Seen::in_copy(overview(vec![moved], &[])), BEN);
    assert!(sent.unlogged.is_empty());
    let [past] = &sent.payments[..] else {
        panic!("one row");
    };
    assert_eq!(past.kind, PastKind::StayedInTheVault);
    assert_eq!(past.fee_zat, 7);
    assert_eq!(past.proposal.id, id(6).to_string());
    assert_eq!(past.proposal.txid, Some(id(6).to_string()));
}
