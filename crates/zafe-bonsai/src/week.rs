use zcash_protocol::TxId;

use crate::{chain::BLOCKS_PER_WEEK, keys::MemberId};

pub const REORG_MARGIN_BLOCKS: u32 = 30;
const EXACT_GROUP_LIMIT: usize = 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CoinId {
    pub txid: [u8; 32],
    pub index: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Left {
    pub height: u32,
    pub amount: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Live {
    pub id: TxId,
    pub coins: Vec<CoinId>,
    pub outflow: u64,
    pub expiry: u32,
    pub proposer: MemberId,
    pub approvers: Vec<MemberId>,
}

impl Live {
    pub fn approved_by_another(&self) -> bool {
        self.approvers
            .iter()
            .any(|approver| *approver != self.proposer)
    }

    pub fn can_be_mined(&self, tip: u32) -> bool {
        u64::from(tip) <= u64::from(self.expiry) + u64::from(REORG_MARGIN_BLOCKS)
    }

    pub fn shares_a_coin(&self, coins: &[CoinId]) -> bool {
        self.coins.iter().any(|coin| coins.contains(coin))
    }

    pub fn holds_for(&self, me: &MemberId, tip: u32) -> bool {
        (self.approved_by_another() || self.approvers.contains(me)) && self.can_be_mined(tip)
    }
}

pub fn without_spent(live: Vec<Live>, spent: &[CoinId]) -> Vec<Live> {
    live.into_iter()
        .filter(|payment| !payment.shares_a_coin(spent))
        .collect()
}

pub struct ThisPayment<'a> {
    pub id: TxId,
    pub coins: &'a [CoinId],
    pub outflow: u64,
}

pub fn week_total(
    left: &[Left],
    live: &[Live],
    this: &ThisPayment<'_>,
    me: &MemberId,
    tip: u32,
) -> u64 {
    let gone = left
        .iter()
        .filter(|entry| u64::from(entry.height) + u64::from(BLOCKS_PER_WEEK) > u64::from(tip))
        .fold(0u64, |sum, entry| sum.saturating_add(entry.amount));
    let mut payments: Vec<(&[CoinId], u64)> = live
        .iter()
        .filter(|payment| payment.id != this.id && payment.holds_for(me, tip))
        .map(|payment| (&payment.coins[..], payment.outflow))
        .collect();
    payments.push((this.coins, this.outflow));
    gone.saturating_add(most_that_can_leave(&payments))
}

fn most_that_can_leave(payments: &[(&[CoinId], u64)]) -> u64 {
    let clash = |a: usize, b: usize| {
        payments[a]
            .0
            .iter()
            .any(|coin| payments[b].0.contains(coin))
    };
    let mut unseen: Vec<usize> = (0..payments.len()).collect();
    let mut total = 0u64;
    while let Some(start) = unseen.pop() {
        let mut group = vec![start];
        let mut next = 0;
        while next < group.len() {
            let (joined, rest): (Vec<_>, Vec<_>) = unseen
                .iter()
                .partition(|candidate| clash(group[next], **candidate));
            group.extend(joined);
            unseen = rest;
            next += 1;
        }
        let most = if group.len() <= EXACT_GROUP_LIMIT {
            heaviest_compatible(&group, payments, &clash)
        } else {
            group
                .iter()
                .fold(0u64, |sum, member| sum.saturating_add(payments[*member].1))
        };
        total = total.saturating_add(most);
    }
    total
}

fn heaviest_compatible(
    group: &[usize],
    payments: &[(&[CoinId], u64)],
    clash: &impl Fn(usize, usize) -> bool,
) -> u64 {
    let Some((first, rest)) = group.split_first() else {
        return 0;
    };
    let compatible: Vec<usize> = rest
        .iter()
        .copied()
        .filter(|other| !clash(*first, *other))
        .collect();
    let with = payments[*first]
        .1
        .saturating_add(heaviest_compatible(&compatible, payments, clash));
    if compatible.len() == rest.len() {
        with
    } else {
        with.max(heaviest_compatible(rest, payments, clash))
    }
}
