use serde::{Deserialize, Serialize};
use zcash_protocol::TxId;

use crate::{
    chain::{HALT_BLOCKS, TIP_LEAD_BLOCKS},
    keys::MemberId,
    payment::{Coin, WAITING_SEQUENCE},
    rules::{Delay, Period, APPROVAL_BLOCKS, SEND_BLOCKS},
};

pub const REORG_MARGIN_BLOCKS: u32 = 30;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct KnownTo(pub u32);

impl KnownTo {
    pub fn covers(self, height: u32) -> bool {
        self.0 >= height
    }

    pub fn is_deep(self, height: u32) -> bool {
        height.saturating_add(REORG_MARGIN_BLOCKS) <= self.0
    }
}

const LONGEST_WAIT_BLOCKS: u32 = APPROVAL_BLOCKS + Delay::SevenDays.blocks() + SEND_BLOCKS;
const EXACT_GROUP_LIMIT: usize = 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct CoinId {
    pub txid: [u8; 32],
    pub index: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Left {
    pub height: u32,
    pub amount: u64,
    pub waited: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Live {
    pub order: u64,
    pub id: TxId,
    pub coins: Vec<CoinId>,
    pub values: Vec<u64>,
    pub nullifiers: Vec<[u8; 32]>,
    pub outflow: u64,
    pub waits: bool,
    pub expiry: u32,
    pub proposer: MemberId,
    pub approvers: Vec<MemberId>,
    pub stays_out_of_moves: bool,
    pub stands: bool,
}

impl Live {
    pub fn approved_by_another(&self) -> bool {
        self.approvers
            .iter()
            .any(|approver| *approver != self.proposer)
    }

    pub fn can_be_mined(&self, known_to: KnownTo) -> bool {
        u64::from(known_to.0) <= u64::from(self.expiry) + u64::from(REORG_MARGIN_BLOCKS)
    }

    pub fn still_counts(&self, received: &[Coin], height: u32, window: u32) -> bool {
        self.stands || self.is_possible(received, height, window)
    }

    pub fn is_possible(&self, received: &[Coin], height: u32, window: u32) -> bool {
        let longest = window.max(LONGEST_WAIT_BLOCKS);
        let expires_in_time = u64::from(self.expiry)
            <= u64::from(height)
                + u64::from(TIP_LEAD_BLOCKS)
                + u64::from(HALT_BLOCKS)
                + u64::from(longest);
        expires_in_time
            && self.coins.len() == self.values.len()
            && self.coins.iter().zip(&self.values).all(|(id, value)| {
                received
                    .iter()
                    .any(|coin| coin.id == *id && coin.value == *value)
            })
    }

    pub fn holds(&self, coin: CoinId, value: u64) -> bool {
        self.coins
            .iter()
            .zip(&self.values)
            .any(|held| held == (&coin, &value))
    }

    pub fn shares_a_coin(&self, coins: &[CoinId]) -> bool {
        self.coins.iter().any(|coin| coins.contains(coin))
    }

    pub fn outruns_a_move(&self, required: u8) -> bool {
        self.approvers.len() >= usize::from(required) || self.stays_out_of_moves
    }

    pub fn counts_for(&self, me: &MemberId, order: u64, known_to: KnownTo) -> bool {
        self.holds_for(me, known_to) || (self.order < order && self.can_be_mined(known_to))
    }

    pub fn holds_for(&self, me: &MemberId, known_to: KnownTo) -> bool {
        (self.approved_by_another() || self.approvers.contains(me)) && self.can_be_mined(known_to)
    }
}

pub fn that_count(live: &[Live], received: &[Coin], height: u32, window: u32) -> Vec<Live> {
    live.iter()
        .filter(|payment| payment.still_counts(received, height, window))
        .cloned()
        .collect()
}

pub fn is_waiting(lock_height: u32, expiry: u32, mut sequences: impl Iterator<Item = u32>) -> bool {
    lock_height != 0
        && lock_height.checked_add(SEND_BLOCKS) == Some(expiry)
        && sequences.all(|sequence| sequence == WAITING_SEQUENCE)
}

pub fn outflow(spent: u64, returned: u64, pays_others: bool) -> u64 {
    if pays_others {
        spent.saturating_sub(returned)
    } else {
        0
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Holds<'a> {
    pub live: &'a [Live],
    pub me: &'a MemberId,
    pub known_to: KnownTo,
}

impl Holds<'_> {
    pub fn free(&self, coins: &[Coin], replaces: &[TxId]) -> Vec<Coin> {
        coins
            .iter()
            .filter(|coin| {
                !self.live.iter().any(|payment| {
                    !replaces.contains(&payment.id)
                        && payment.holds_for(self.me, self.known_to)
                        && payment.coins.contains(&coin.id)
                })
            })
            .copied()
            .collect()
    }

    pub fn held_by_the_vault(&self, coins: &[Coin]) -> u64 {
        coins
            .iter()
            .filter(|coin| {
                self.live.iter().any(|payment| {
                    payment.approved_by_another()
                        && payment.can_be_mined(self.known_to)
                        && payment.coins.contains(&coin.id)
                })
            })
            .fold(0, |sum, coin| sum.saturating_add(coin.value))
    }
}

pub struct ThisPayment<'a> {
    pub id: TxId,
    pub order: u64,
    pub coins: &'a [CoinId],
    pub outflow: u64,
}

pub fn period_total(
    left: &[Left],
    live: &[Live],
    this: &ThisPayment<'_>,
    me: &MemberId,
    (height, known_to): (u32, KnownTo),
    period: Period,
) -> u64 {
    let gone = left
        .iter()
        .filter(|entry| !entry.waited)
        .filter(|entry| u64::from(entry.height) + u64::from(period.blocks()) > u64::from(height))
        .fold(0u64, |sum, entry| sum.saturating_add(entry.amount));
    let mut payments: Vec<(&[CoinId], u64)> = live
        .iter()
        .filter(|payment| !payment.waits && payment.id != this.id)
        .filter(|payment| payment.counts_for(me, this.order, known_to))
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
