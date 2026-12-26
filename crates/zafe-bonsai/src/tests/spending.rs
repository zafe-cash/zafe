use proptest::prelude::*;

use super::support::*;
use crate::{
    check::Refusal,
    payment::{balance, coins_for_payment, Balance, Coin, PaymentError},
    rules::{Delay, Period},
    spending::{
        period_total, CoinId, Ended, Holds, KnownTo, Left, Live, ThisPayment, REORG_MARGIN_BLOCKS,
    },
    TxId,
};

fn total(left: &[Left], live: &[Live], coins: &[u8], outflow: u64) -> u64 {
    total_over(Period::SevenDays, left, live, coins, outflow)
}

fn total_over(period: Period, left: &[Left], live: &[Live], coins: &[u8], outflow: u64) -> u64 {
    let coins: Vec<CoinId> = coins.iter().map(|number| coin(*number, COIN).id).collect();
    let this = ThisPayment {
        id: TxId::from_bytes([200; 32]),
        order: 200,
        coins: &coins,
        outflow,
    };
    period_total(
        left,
        (live, &[]),
        &this,
        &person(11),
        (TIP, KnownTo(TIP)),
        period,
    )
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
                    order: position as u64,
                    id: checked.id(),
                    coins: checked.coins.clone(),
                    values: vec![COIN; checked.coins.len()],
                    nullifiers: Vec::new(),
                    outflow: checked.outflow,
                    waits: false,
                    expiry: checked.expiry,
                    proposer: person(1),
                    approvers: vec![person(approver)],
                    stays_out_of_moves: false,
                    stands: false,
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
    let mut mine_later = mine.clone();
    mine_later.order = 201;
    assert_eq!(total(&[], &[mine], &[3], 5), 35);
    assert_eq!(total(&[], &[mine_later], &[3], 5), 35);
}

#[test]
fn an_open_payment_counts_against_later_ones_only() {
    for approvers in [&[][..], &[12], &[13]] {
        assert_eq!(total(&[], &[live(1, &[1], 30, 12, approvers)], &[3], 5), 35);
    }
    assert_eq!(total(&[], &[live(201, &[1], 30, 12, &[12])], &[3], 5), 5);
    assert_eq!(total(&[], &[live(201, &[1], 30, 12, &[13])], &[3], 5), 35);
}

#[test]
fn a_later_payment_that_shares_a_coin_adds_nothing_but_the_larger() {
    let earlier = live(1, &[1], 30, 12, &[12]);
    assert_eq!(total(&[], &[earlier], &[1, 3], 5), 30);
}

fn left(height: u32, amount: u64) -> Left {
    Left {
        id: TxId::from_bytes([0; 32]),
        height,
        amount,
        waited: false,
    }
}

#[test]
fn money_that_left_counts_for_the_period() {
    for period in [Period::OneDay, Period::SevenDays, Period::ThirtyDays] {
        let left = [
            left(TIP - period.blocks(), 1000),
            left(TIP - period.blocks() + 1, 100),
            left(TIP, 10),
        ];
        assert_eq!(total_over(period, &left, &[], &[1], 1), 111);
    }
    assert_eq!(Period::OneDay.blocks(), 3_456);
    assert_eq!(Period::SevenDays.blocks(), 24_192);
    assert_eq!(Period::ThirtyDays.blocks(), 103_680);
}

#[test]
fn payments_that_waited_do_not_count() {
    let mut waited = left(TIP - 5, 1000);
    waited.waited = true;
    assert_eq!(total(&[waited, left(TIP - 5, 7)], &[], &[1], 1), 8);
    let mut waiting = live(1, &[1], 1000, 12, &[13]);
    waiting.waits = true;
    assert_eq!(total(&[], &[waiting], &[2], 1), 1);
}

fn holds<'a>(live: &'a [Live], me: &'a [u8; 40]) -> Holds<'a> {
    Holds {
        live,
        me,
        known_to: KnownTo(TIP),
    }
}

#[test]
fn a_waiting_payment_still_holds_its_coins() {
    let coins = [coin(1, COIN), coin(2, COIN)];
    let mut waiting = live(1, &[1], 30, 12, &[13]);
    waiting.waits = true;
    let live = [waiting];
    assert_eq!(holds(&live, &person(11)).free(&coins, &[]), [coins[1]]);
    assert_eq!(holds(&live, &person(11)).free(&coins, &[live[0].id]), coins);
}

#[test]
fn a_new_payment_never_picks_a_held_coin_by_itself() {
    let world = World::new();
    let coins = [coin(1, 90 * ZEC), coin(2, 5 * ZEC)];
    let live = [live(1, &[1], 30, 12, &[13])];
    let me = person(11);
    let spend_of = |number: u8| Ended {
        id: TxId::from_bytes([number; 32]),
        coins: vec![coin(number, 1).id],
        only_without_it: Vec::new(),
        cant_be_beside: Vec::new(),
        outflow: 0,
        payees: Vec::new(),
    };
    let choose = |free_to_spend: &[TxId], instead_of: &[Ended], delay| {
        coins_for_payment(
            &world.chain,
            &world.vault,
            &coins,
            &holds(&live, &me),
            free_to_spend,
            instead_of,
            &[legacy_payee(ZEC)],
            &timing(delay),
        )
    };
    for delay in [None, Some(Delay::OneDay)] {
        let free = [live[0].id];
        assert_eq!(choose(&[], &[], delay), Ok(vec![coins[1]]));
        assert_eq!(choose(&free, &[], delay), Ok(vec![coins[1]]));
        assert_eq!(choose(&free, &[spend_of(1)], delay), Ok(vec![coins[0]]));
        for (free, spent) in [(&free[..], spend_of(3)), (&[], spend_of(1))] {
            assert_eq!(
                choose(free, std::slice::from_ref(&spent), delay),
                Err(PaymentError::NothingToReplace(spent.id))
            );
        }
    }
    let too_much = coins_for_payment(
        &world.chain,
        &world.vault,
        &coins,
        &holds(&live, &me),
        &[],
        &[],
        &[legacy_payee(20 * ZEC)],
        &timing(None),
    );
    assert!(matches!(too_much, Err(PaymentError::NotEnough { .. })));
}

#[test]
fn the_balance_says_what_is_held_and_what_can_be_used() {
    let world = World::new();
    let coins = [
        coin(1, 90 * ZEC),
        coin(2, 5 * ZEC),
        coin(3, 7 * ZEC),
        coin(4, 9),
    ];
    let live = [
        live(1, &[1], 30, 12, &[13]),
        live(2, &[2], 30, 11, &[11]),
        live(3, &[3], 30, 12, &[12]),
    ];
    let read = |me: &[u8; 40]| {
        balance(&world.chain, &world.vault, &coins, &holds(&live, me), TIP).unwrap()
    };
    let total = 102 * ZEC + 9;
    assert_eq!(
        read(&person(11)),
        Balance {
            total,
            held: 90 * ZEC,
            available: 7 * ZEC
        }
    );
    assert_eq!(read(&person(14)).available, 12 * ZEC);
}

#[test]
fn a_waiting_payment_leaves_as_much_as_it_can() {
    let world = World::new();
    let me = person(11);
    let left_over = |coins: &[Coin], amount: u64, delay| {
        let chosen = coins_for_payment(
            &world.chain,
            &world.vault,
            coins,
            &holds(&[], &me),
            &[],
            &[],
            &[legacy_payee(amount)],
            &timing(delay),
        )
        .unwrap();
        let mut payment = live(1, &[], amount, 12, &[13]);
        payment.coins = chosen.iter().map(|coin| coin.id).collect();
        let live = [payment];
        balance(&world.chain, &world.vault, coins, &holds(&live, &me), TIP)
            .unwrap()
            .available
    };
    let one = [coin(1, 200 * ZEC)];
    assert_eq!(left_over(&one, 80 * ZEC, Some(Delay::OneDay)), 0);
    let four: Vec<_> = (1..=4).map(|number| coin(number, 50 * ZEC)).collect();
    assert_eq!(left_over(&four, 80 * ZEC, Some(Delay::OneDay)), 100 * ZEC);
    assert_eq!(left_over(&four, 40 * ZEC, Some(Delay::OneDay)), 150 * ZEC);
    let uneven = [
        coin(1, 142 * ZEC),
        coin(2, 50 * ZEC),
        coin(3, 31 * ZEC),
        coin(4, 20 * ZEC),
    ];
    assert_eq!(left_over(&uneven, 80 * ZEC, Some(Delay::OneDay)), 162 * ZEC);
    assert_eq!(left_over(&uneven, 80 * ZEC, None), 101 * ZEC);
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
    fn a_longer_period_never_lets_more_out(entries in prop::collection::vec((0u32..120_000, 0u64..1000, any::<bool>()), 0..20), payments in some_payments(6), outflow in 0u64..1000, limit in 0u64..5000) {
        let left: Vec<_> = entries.iter().map(|(ago, amount, waited)| Left { id: TxId::from_bytes([0; 32]), height: TIP - ago, amount: *amount, waited: *waited }).collect();
        let live = as_live(&payments);
        let allows = |period| total_over(period, &left, &live, &[20], outflow) <= limit;
        prop_assert!(!allows(Period::SevenDays) || allows(Period::OneDay));
        prop_assert!(!allows(Period::ThirtyDays) || allows(Period::SevenDays));
    }

    #[test]
    fn the_held_coins_are_the_least_that_cover_the_payment(values in prop::collection::vec(1u64..60, 1..9), amount in 1u64..200) {
        let world = World::new();
        let coins: Vec<_> = values.iter().enumerate().map(|(position, value)| coin(position as u8 + 1, value * ZEC)).collect();
        let me = person(11);
        let chosen = coins_for_payment(&world.chain, &world.vault, &coins, &holds(&[], &me), &[], &[], &[legacy_payee(amount * ZEC)], &timing(Some(Delay::OneDay)));
        let least = (1u32..1 << coins.len())
            .map(|subset| (0..coins.len()).filter(|position| subset & (1 << position) != 0).map(|position| coins[position].value).sum::<u64>())
            .filter(|total| *total > amount * ZEC)
            .min();
        match least {
            Some(least) => prop_assert_eq!(chosen.unwrap().iter().map(|coin| coin.value).sum::<u64>(), least),
            None => prop_assert!(chosen.is_err()),
        }
    }

    #[test]
    fn amounts_never_wrap(amounts in prop::collection::vec(any::<u64>(), 1..5)) {
        let left: Vec<_> = amounts.iter().map(|amount| Left { id: TxId::from_bytes([0; 32]), height: TIP, amount: *amount, waited: false }).collect();
        let expected = amounts.iter().fold(0u64, |sum, amount| sum.saturating_add(*amount));
        prop_assert_eq!(total(&left, &[], &[1], 0), expected);
    }
}
