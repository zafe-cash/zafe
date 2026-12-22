use proptest::prelude::*;

use super::support::*;
use crate::{
    chain::BLOCKS_PER_WEEK,
    check::Refusal,
    week::{week_total, without_spent, CoinId, Left, Live, ThisPayment, REORG_MARGIN_BLOCKS},
    TxId,
};

fn total(left: &[Left], live: &[Live], coins: &[u8], outflow: u64) -> u64 {
    let coins: Vec<CoinId> = coins.iter().map(|number| coin(*number, COIN).id).collect();
    let this = ThisPayment {
        id: TxId::from_bytes([200; 32]),
        coins: &coins,
        outflow,
    };
    week_total(left, live, &this, &person(11), TIP)
}

#[test]
fn a_different_approver_for_each_payment_does_not_stretch_the_limit() {
    let mut world = World::with_rules();
    world.vault = vault(0, 2, &[1, 2, 3, 4, 5]);
    world.coins = (1..=4).map(|number| coin(number, COIN)).collect();
    let amount = WEEKLY - ZEC;
    let mut allowed = 0;
    for (position, approver) in [2u8, 3, 4, 5].into_iter().enumerate() {
        let payees = [legacy_payee_at(approver, amount)];
        let coins = [world.coins[position]];
        let bytes = forge(&world, &honest_draft(&world, &coins, &payees, None));
        world.me = member(approver, 0);
        match world.check(&bytes, &payees) {
            Ok(checked) => {
                allowed += 1;
                world.live.push(Live {
                    id: checked.id(),
                    coins: checked.coins.clone(),
                    outflow: checked.outflow,
                    expiry: checked.expiry,
                    proposer: person(1),
                    approvers: vec![person(approver)],
                });
            }
            Err(refusals) => assert_eq!(refusals, [Refusal::MustWait]),
        }
    }
    assert_eq!(allowed, 1);
}

#[test]
fn my_own_approved_proposal_counts_for_me() {
    let mine = live(1, &[1], 30, 11, &[11]);
    let theirs = live(2, &[2], 40, 12, &[12]);
    assert_eq!(total(&[], &[mine, theirs], &[3], 5), 35);
}

#[test]
fn a_payment_only_its_proposer_approved_does_not_count() {
    assert_eq!(total(&[], &[live(1, &[1], 30, 12, &[12])], &[3], 5), 5);
    assert_eq!(total(&[], &[live(1, &[1], 30, 12, &[])], &[3], 5), 5);
    assert_eq!(total(&[], &[live(1, &[1], 30, 12, &[13])], &[3], 5), 35);
}

#[test]
fn money_that_left_counts_for_a_week() {
    let left = [
        Left {
            height: TIP - BLOCKS_PER_WEEK,
            amount: 1000,
        },
        Left {
            height: TIP - BLOCKS_PER_WEEK + 1,
            amount: 100,
        },
        Left {
            height: TIP,
            amount: 10,
        },
    ];
    assert_eq!(total(&left, &[], &[1], 1), 111);
}

#[test]
fn payments_sharing_a_coin_count_once() {
    let first = live(1, &[1], 30, 12, &[13]);
    let second = live(2, &[1, 2], 50, 12, &[13]);
    assert_eq!(total(&[], &[first.clone(), second.clone()], &[9], 0), 50);
    assert_eq!(total(&[], &[first.clone(), second.clone()], &[1], 40), 50);
    assert_eq!(total(&[], &[first, second], &[1], 60), 60);
}

#[test]
fn a_small_payment_between_two_others_hides_neither() {
    let bridge = live(2, &[1, 2], 1, 12, &[13]);
    let ends = [
        live(1, &[1], 50, 12, &[13]),
        bridge,
        live(3, &[2], 50, 12, &[13]),
    ];
    assert_eq!(total(&[], &ends, &[9], 0), 100);
}

#[test]
fn expired_payments_stop_counting_after_a_margin() {
    let mut old = live(1, &[1], 30, 12, &[13]);
    old.expiry = TIP - REORG_MARGIN_BLOCKS;
    assert_eq!(total(&[], &[old.clone()], &[9], 1), 31);
    old.expiry -= 1;
    assert_eq!(total(&[], &[old], &[9], 1), 1);
}

#[test]
fn payments_whose_coin_is_gone_are_dropped() {
    let payments = vec![
        live(1, &[1, 2], 30, 12, &[13]),
        live(2, &[3], 30, 12, &[13]),
    ];
    let kept = without_spent(payments, &[coin(2, COIN).id]);
    assert_eq!(kept.len(), 1);
    assert_eq!(kept[0].coins, [coin(3, COIN).id]);
}

fn some_payments(most: usize) -> impl Strategy<Value = Vec<(Vec<u8>, u64)>> {
    prop::collection::vec((prop::collection::vec(1u8..12, 1..4), 0u64..1000), 0..most)
}

fn as_live(payments: &[(Vec<u8>, u64)]) -> Vec<Live> {
    payments
        .iter()
        .enumerate()
        .map(|(position, (coins, outflow))| live(position as u8 + 1, coins, *outflow, 12, &[13]))
        .collect()
}

fn by_trying_everything(payments: &[(Vec<u8>, u64)]) -> u64 {
    (0u32..1 << payments.len())
        .filter_map(|chosen| {
            let mut used = Vec::new();
            let mut sum = 0;
            for (position, (coins, outflow)) in payments.iter().enumerate() {
                if chosen & (1 << position) == 0 {
                    continue;
                }
                let mut coins = coins.clone();
                coins.sort();
                coins.dedup();
                if coins.iter().any(|coin| used.contains(coin)) {
                    return None;
                }
                used.extend(coins);
                sum += outflow;
            }
            Some(sum)
        })
        .max()
        .unwrap()
}

proptest! {
    #[test]
    fn the_total_is_the_most_that_can_leave(payments in some_payments(9), this in (prop::collection::vec(1u8..12, 1..4), 0u64..1000)) {
        let mut all = payments.clone();
        all.push(this.clone());
        prop_assert_eq!(total(&[], &as_live(&payments), &this.0, this.1), by_trying_everything(&all));
    }

    #[test]
    fn one_more_payment_never_lowers_the_total(payments in some_payments(30), this in (prop::collection::vec(1u8..12, 1..4), 0u64..1000)) {
        let live = as_live(&payments);
        let fewer = &live[..live.len().saturating_sub(1)];
        if live.len() < 19 {
            prop_assert!(total(&[], &live, &this.0, this.1) >= total(&[], fewer, &this.0, this.1));
        }
        prop_assert!(total(&[], &live, &this.0, this.1) >= this.1);
    }

    #[test]
    fn amounts_never_wrap(amounts in prop::collection::vec(any::<u64>(), 1..5)) {
        let left: Vec<_> = amounts.iter().map(|amount| Left { height: TIP, amount: *amount }).collect();
        let expected = amounts.iter().fold(0u64, |sum, amount| sum.saturating_add(*amount));
        prop_assert_eq!(total(&left, &[], &[1], 0), expected);
    }
}
