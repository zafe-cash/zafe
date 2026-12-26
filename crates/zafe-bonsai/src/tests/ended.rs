use super::support::*;
use crate::{
    check::Refusal,
    payment::{Payee, PayeeAddress, PayeeId},
    rules::Period,
    spending::{period_total, CoinId, Ended, KnownTo, Left, Live, ThisPayment},
    TxId,
};

const THIS: u64 = 200;

fn id(number: u8) -> TxId {
    TxId::from_bytes([number; 32])
}

fn coins(numbers: &[u8]) -> Vec<CoinId> {
    let ids = numbers.iter().map(|number| coin(*number, COIN).id);
    ids.collect()
}

fn ids_of(payee: &Payee) -> Vec<PayeeId> {
    PayeeAddress::ids(&network(2), [payee.address.as_str()].into_iter())
}

fn ended(number: u8, spends: &[u8], only_without_it: &[u8], beside: &[u8], outflow: u64) -> Ended {
    Ended {
        id: id(number),
        coins: coins(spends),
        only_without_it: coins(only_without_it),
        cant_be_beside: beside.iter().map(|number| id(*number)).collect(),
        outflow,
        payees: ids_of(&legacy_payee(1)),
        may_still_go_out: true,
    }
}

fn left(number: u8, amount: u64) -> Left {
    Left {
        id: id(number),
        height: TIP,
        amount,
        waited: false,
    }
}

fn total(left: &[Left], live: &[Live], ended: &[Ended], spends: &[u8], outflow: u64) -> u64 {
    let this = ThisPayment {
        id: id(200),
        order: THIS,
        coins: &coins(spends),
        outflow,
    };
    period_total(
        left,
        (live, ended),
        &this,
        &person(11),
        (TIP, KnownTo(TIP)),
        Period::SevenDays,
    )
}

#[test]
fn a_payment_that_was_cancelled_counts_unless_this_one_rules_it_out() {
    let cancelled = [ended(1, &[1, 2], &[10], &[50], 8)];
    assert_eq!(total(&[], &[], &cancelled, &[3], 5), 13);
    assert_eq!(total(&[], &[], &cancelled, &[10], 5), 8);
    assert_eq!(total(&[], &[], &cancelled, &[2, 3], 5), 8);
    assert_eq!(total(&[], &[], &cancelled, &[10], 9), 9);
}

#[test]
fn a_payment_and_what_took_its_place_are_not_both_counted() {
    let replaced = ended(1, &[1], &[10], &[50], 8);
    let one = std::slice::from_ref(&replaced);
    assert_eq!(total(&[left(50, 8)], &[], one, &[3], 1), 9);
    assert_eq!(total(&[left(50, 3)], &[], one, &[3], 1), 9);
    assert_eq!(total(&[left(50, 8), left(51, 2)], &[], one, &[3], 1), 11);
}

#[test]
fn two_payments_one_cancel_ended_can_both_come_back() {
    let both = [
        ended(1, &[1], &[10], &[50], 8),
        ended(2, &[2], &[10], &[50], 8),
    ];
    assert_eq!(total(&[left(50, 8)], &[], &both, &[3], 1), 17);
    assert_eq!(total(&[left(50, 8)], &[], &both, &[10], 1), 16);
    let rivals = [both[0].clone(), ended(2, &[1], &[10], &[50], 7)];
    assert_eq!(total(&[left(50, 8)], &[], &rivals, &[3], 1), 9);
}

#[test]
fn a_payment_just_ended_is_counted_once() {
    let shallow = live(1, &[1], 8, 11, &[11, 12]);
    let same = ended(1, &[1], &[10], &[50], 8);
    let same = Ended {
        id: shallow.id,
        ..same
    };
    assert_eq!(total(&[], &[shallow], &[same], &[10], 5), 8);
}

fn refusals_with(change: impl Fn(&mut Ended), spends: u8) -> Vec<Refusal> {
    let mut world = World::new();
    let mut before = ended(9, &[7], &[1], &[50], 8);
    change(&mut before);
    world.ended = vec![before];
    let payees = [legacy_payee(ZEC)];
    let draft = honest_draft(&world, &[coin(spends, COIN)], &payees, None);
    world.refusals(&forge(&world, &draft), &payees)
}

#[test]
fn the_same_payee_is_paid_again_only_when_that_rules_the_first_out() {
    let again = [Refusal::MaySendTwice(id(9))];
    assert_eq!(refusals_with(|_| {}, 2), again);
    assert_eq!(refusals_with(|_| {}, 1), []);
    assert_eq!(refusals_with(|before| before.outflow = 0, 2), again);
}

#[test]
fn other_payees_and_what_is_surely_over_are_left_alone() {
    let other = legacy_payee_at(9, ZEC);
    assert_eq!(
        refusals_with(|before| before.payees = ids_of(&other), 2),
        []
    );
    assert_eq!(
        refusals_with(|before| before.may_still_go_out = false, 2),
        []
    );
}

#[test]
fn a_proposer_who_leaves_the_ended_payment_out_of_the_limit_is_refused() {
    let mut world = World::with_rules();
    let other = legacy_payee_at(9, ZEC);
    let before = Ended {
        payees: ids_of(&other),
        ..ended(9, &[7], &[1], &[50], rules().limit)
    };
    let payees = [legacy_payee(ZEC)];
    for (spends, doubted, expected) in [
        (2, vec![before.clone()], vec![Refusal::MustWait]),
        (1, vec![before], vec![]),
        (2, vec![], vec![]),
    ] {
        world.ended = Vec::new();
        let draft = honest_draft(&world, &[coin(spends, COIN)], &payees, None);
        let forged = forge(&world, &draft);
        world.ended = doubted;
        assert_eq!(world.refusals(&forged, &payees), expected, "coin {spends}");
    }
}
