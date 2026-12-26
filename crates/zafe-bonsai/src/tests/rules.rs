use proptest::prelude::*;

use super::support::*;
use crate::{
    chain::{Chain, Tip, BLOCKS_PER_DAY, HALT_BLOCKS, TIP_LEAD_BLOCKS},
    check::Refusal,
    keys::{Statement, StatementSignature},
    rules::{
        expiry_without_wait, is_as_strict, is_not_too_far, leaves_full_delay, waiting, Delay,
        Period, PolicyChange, PolicyRefusal, RuleBook, Rules, Starts, TimeError, APPROVAL_BLOCKS,
        SEND_BLOCKS,
    },
    spending::Left,
    vault::Vault,
};

const VAULT_ID: [u8; 32] = [8; 32];

fn limits(zec: u64, delay: Delay) -> Option<Rules> {
    limits_over(zec, Period::SevenDays, delay)
}

fn limits_over(zec: u64, period: Period, delay: Delay) -> Option<Rules> {
    Some(Rules {
        limit: zec * ZEC,
        period,
        delay,
    })
}

fn book() -> RuleBook {
    RuleBook::new(VAULT_ID, limits(50, Delay::ThreeDays))
}

fn signed(change: &PolicyChange, vault: &Vault, numbers: &[u8]) -> Vec<StatementSignature> {
    numbers
        .iter()
        .map(|number| change.sign(vault, &seed(*number)).unwrap())
        .collect()
}

fn accepted(book: &RuleBook, rules: Option<Rules>, tip: u32) -> RuleBook {
    let vault = vault(0, 2, &[1, 2, 3]);
    let change = book.propose(rules, tip, tip).unwrap();
    let at = Tip {
        height: tip,
        time_secs: NOW,
    };
    assert_eq!(book.may_sign(&change, at, tip, NOW), Ok(()));
    book.accept(&change, &vault, &signed(&change, &vault, &[1, 3]))
        .unwrap()
}

#[test]
fn stricter_rules_start_at_once() {
    for rules in [
        limits(49, Delay::ThreeDays),
        limits(50, Delay::SevenDays),
        limits(0, Delay::SevenDays),
        limits_over(50, Period::ThirtyDays, Delay::ThreeDays),
        limits_over(10, Period::ThirtyDays, Delay::SevenDays),
    ] {
        let next = accepted(&book(), rules, TIP);
        assert_eq!(next.in_force(TIP), rules);
    }
    let off = RuleBook::new(VAULT_ID, None);
    let on = accepted(&off, limits(1_000_000, Delay::OneDay), TIP);
    assert_eq!(on.in_force(TIP), limits(1_000_000, Delay::OneDay));
}

#[test]
fn looser_and_mixed_rules_start_after_the_old_delay() {
    for rules in [
        None,
        limits(51, Delay::ThreeDays),
        limits(50, Delay::OneDay),
        limits(10, Delay::OneDay),
        limits(90, Delay::SevenDays),
        limits_over(50, Period::OneDay, Delay::ThreeDays),
        limits_over(1, Period::OneDay, Delay::SevenDays),
        limits_over(51, Period::ThirtyDays, Delay::ThreeDays),
        limits_over(50, Period::ThirtyDays, Delay::OneDay),
    ] {
        let next = accepted(&book(), rules, TIP);
        let start = TIP + APPROVAL_BLOCKS + Delay::ThreeDays.blocks();
        assert_eq!(next.in_force(start - 1), limits(50, Delay::ThreeDays));
        assert_eq!(next.in_force(start), rules);
        assert_eq!(next.next_start(TIP), Some((start, rules)));
    }
}

fn spent(days_ago: u32, zec: u64) -> Left {
    Left {
        id: crate::TxId::from_bytes([0; 32]),
        height: TIP - days_ago * BLOCKS_PER_DAY,
        amount: zec * ZEC,
        waited: false,
    }
}

fn must_wait(world: &World, zec: u64) -> bool {
    let payees = [legacy_payee(zec * ZEC - 20_000)];
    let draft = honest_draft(world, &world.coins[..1], &payees, None);
    let refusals = world.refusals(&forge(world, &draft), &payees);
    assert!(refusals.is_empty() || refusals == [Refusal::MustWait]);
    !refusals.is_empty()
}

#[test]
fn a_longer_period_counts_older_payments_at_once() {
    let mut world = World::new();
    world.left = vec![spent(2, 30), spent(10, 15)];
    world.rules = RuleBook::new(VAULT_ID, limits_over(50, Period::OneDay, Delay::OneDay));
    assert!(!must_wait(&world, 50));
    world.rules = accepted(&world.rules, limits(50, Delay::OneDay), TIP);
    assert!(!must_wait(&world, 20));
    assert!(must_wait(&world, 21));
    let longer = limits_over(50, Period::ThirtyDays, Delay::OneDay);
    world.rules = accepted(&world.rules, longer, TIP);
    assert!(!must_wait(&world, 5));
    assert!(must_wait(&world, 6));
}

#[test]
fn a_shorter_period_counts_the_long_way_until_it_starts() {
    let mut world = World::new();
    let old = limits_over(50, Period::ThirtyDays, Delay::OneDay);
    let new = limits_over(50, Period::OneDay, Delay::OneDay);
    let proposed = TIP - APPROVAL_BLOCKS - Delay::OneDay.blocks() + 1;
    world.left = vec![spent(10, 45)];
    world.rules = accepted(&RuleBook::new(VAULT_ID, old), new, proposed);
    assert_eq!(world.rules.in_force(TIP), old);
    assert!(must_wait(&world, 6));
    world.rules = accepted(&RuleBook::new(VAULT_ID, old), new, proposed - 1);
    assert_eq!(world.rules.in_force(TIP), new);
    assert!(!must_wait(&world, 50));
}

#[test]
fn a_pending_change_can_be_cancelled() {
    let pending = accepted(&book(), None, TIP);
    let kept = accepted(&pending, limits(50, Delay::ThreeDays), TIP + 10);
    assert_eq!(kept.next_start(TIP), None);
    assert_eq!(kept.in_force(u32::MAX), limits(50, Delay::ThreeDays));
}

#[test]
fn looser_rules_may_not_claim_to_start_at_once() {
    let mut change = book().propose(None, TIP, TIP).unwrap();
    change.starts = Starts::AtOnce;
    assert_eq!(
        book().may_sign(&change, tip(), TIP, NOW),
        Err(PolicyRefusal::LoosensAtOnce)
    );
}

#[test]
fn stricter_rules_may_not_be_put_off() {
    let mut change = book()
        .propose(limits(1, Delay::SevenDays), TIP, TIP)
        .unwrap();
    change.starts = Starts::AtHeight(TIP + 4 * BLOCKS_PER_DAY);
    assert_eq!(
        book().may_sign(&change, tip(), TIP, NOW),
        Err(PolicyRefusal::StricterMustNotWait)
    );
}

#[test]
fn a_loosening_is_signed_only_with_the_full_delay_ahead() {
    let change = book().propose(None, TIP, TIP).unwrap();
    let at = |height| Tip {
        height,
        time_secs: NOW,
    };
    let last = TIP + APPROVAL_BLOCKS;
    let first = TIP - TIP_LEAD_BLOCKS - HALT_BLOCKS;
    assert_eq!(book().may_sign(&change, at(first), first, NOW), Ok(()));
    assert_eq!(
        book().may_sign(&change, at(first), last + 1, NOW),
        Err(PolicyRefusal::StartsTooSoon)
    );
    assert_eq!(book().may_sign(&change, at(last), last, NOW), Ok(()));
    assert_eq!(
        book().may_sign(&change, at(last + 1), last + 1, NOW),
        Err(PolicyRefusal::StartsTooSoon)
    );
    assert_eq!(
        book().may_sign(&change, at(first - 1), first - 1, NOW),
        Err(PolicyRefusal::StartsTooLate)
    );
    assert_eq!(
        book().may_sign(&change, at(TIP), TIP, NOW + 3600),
        Err(PolicyRefusal::StaleTip)
    );
}

#[test]
fn an_old_statement_cannot_be_used_again() {
    let vault = vault(0, 2, &[1, 2, 3]);
    let start = book();
    let old = start.propose(None, TIP, TIP).unwrap();
    let signatures = signed(&old, &vault, &[1, 2]);
    let loosened = start.accept(&old, &vault, &signatures).unwrap();
    let back = accepted(&loosened, limits(50, Delay::ThreeDays), TIP + 10);
    assert_eq!(back.in_force(TIP + 10), start.in_force(TIP + 10));
    for book in [&loosened, &back] {
        assert_eq!(
            book.accept(&old, &vault, &signatures),
            Err(PolicyRefusal::NotCurrent)
        );
        assert_eq!(
            book.may_sign(&old, tip(), TIP, NOW),
            Err(PolicyRefusal::NotCurrent)
        );
    }
    let elsewhere = RuleBook::new([9; 32], limits(50, Delay::ThreeDays));
    assert_eq!(
        elsewhere.accept(&old, &vault, &signatures),
        Err(PolicyRefusal::OtherVault)
    );
}

#[test]
fn a_change_takes_k_different_members() {
    let vault = vault(0, 2, &[1, 2, 3]);
    let change = book().propose(None, TIP, TIP).unwrap();
    let good = signed(&change, &vault, &[1, 2, 4]);
    let mut junk = good[1].clone();
    junk.signature[9] ^= 1;
    let mut other = change;
    other.rules = limits(1, Delay::OneDay);
    let of_other = signed(&other, &vault, &[2]).remove(0);
    for second in [good[0].clone(), good[2].clone(), junk, of_other] {
        assert_eq!(
            book().accept(&change, &vault, &[good[0].clone(), second]),
            Err(PolicyRefusal::NotEnoughApprovals {
                found: 1,
                required: 2
            })
        );
    }
    assert!(book().accept(&change, &vault, &good).is_ok());
}

#[test]
fn a_policy_signature_is_never_a_payment_signature() {
    let digest = [9u8; 32];
    let signature = seed(1)
        .sign_statement(REGTEST, 0, Statement::PolicyChange, &digest)
        .unwrap();
    assert!(signature.verifies(Statement::PolicyChange, &digest));
    assert!(!signature.verifies(Statement::KeysAhead, &digest));
    let as_payment =
        transparent::bundle::pq::bonsai::Signature::from_bytes(&signature.signature).unwrap();
    assert!(!crate::keys::public_key(&person(1)).verify(&digest, &as_payment));
}

#[test]
fn every_signed_field_changes_the_message() {
    let change = book().propose(None, TIP, TIP).unwrap();
    let mut variants = vec![change; 8];
    variants[1].vault_id[0] ^= 1;
    variants[2].replaces[0] ^= 1;
    variants[3].rules = limits(1, Delay::OneDay);
    variants[4].rules = limits(1, Delay::ThreeDays);
    variants[5].rules = limits(2, Delay::OneDay);
    variants[6].starts = Starts::AtOnce;
    variants[7].rules = limits_over(1, Period::OneDay, Delay::OneDay);
    let messages: std::collections::HashSet<_> =
        variants.iter().map(PolicyChange::message).collect();
    assert_eq!(messages.len(), variants.len());
    assert_eq!(&change.message()[..2], &[1, 0]);
}

#[test]
fn upgrades_cut_plain_payments_and_postpone_waiting_ones() {
    let near = |upgrade| Chain::new(network(2), Some(upgrade));
    assert_eq!(
        expiry_without_wait(&near(TIP + WINDOW + 1), TIP, WINDOW),
        Ok(TIP + WINDOW)
    );
    assert_eq!(
        expiry_without_wait(&near(TIP + WINDOW), TIP, WINDOW),
        Ok(TIP + WINDOW - 1)
    );
    let soon = TIP + APPROVAL_BLOCKS;
    assert_eq!(
        expiry_without_wait(&near(soon), TIP, WINDOW),
        Err(TimeError::CrossesUpgrade { upgrade: soon })
    );
    let last = TIP + APPROVAL_BLOCKS + Delay::OneDay.blocks() + SEND_BLOCKS;
    assert!(waiting(&near(last + 1), TIP, Delay::OneDay).is_ok());
    assert_eq!(
        waiting(&near(last), TIP, Delay::OneDay),
        Err(TimeError::CrossesUpgrade { upgrade: last })
    );
}

fn any_rules() -> impl Strategy<Value = Option<Rules>> {
    let delay = prop::sample::select(vec![Delay::OneDay, Delay::ThreeDays, Delay::SevenDays]);
    let period = prop::sample::select(vec![Period::OneDay, Period::SevenDays, Period::ThirtyDays]);
    prop::option::of(
        (0u64..5, period, delay).prop_map(|(limit, period, delay)| Rules {
            limit,
            period,
            delay,
        }),
    )
}

proptest! {
    #[test]
    fn strictness_is_a_partial_order(a in any_rules(), b in any_rules(), c in any_rules()) {
        prop_assert!(is_as_strict(a, a));
        if is_as_strict(a, b) && is_as_strict(b, c) {
            prop_assert!(is_as_strict(a, c));
        }
        if is_as_strict(a, b) && is_as_strict(b, a) {
            prop_assert_eq!(a, b);
        }
    }

    #[test]
    fn a_proposed_change_never_loosens_before_the_old_delay(old in any_rules(), new in any_rules(), waited in 0u32..200_000) {
        let book = RuleBook::new(VAULT_ID, old);
        let change = book.propose(new, TIP, TIP).unwrap();
        prop_assert_eq!(book.may_sign(&change, tip(), TIP, NOW), Ok(()));
        match change.starts {
            Starts::AtOnce => prop_assert!(is_as_strict(new, old)),
            Starts::AtHeight(start) => {
                prop_assert!(!is_as_strict(new, old));
                let delay = old.unwrap().delay;
                let later = Tip { height: TIP + waited, time_secs: NOW };
                if book.may_sign(&change, later, later.height, NOW).is_ok() {
                    prop_assert!(start >= later.height + delay.blocks());
                }
            }
        }
    }

    #[test]
    fn whoever_signs_a_waiting_payment_has_the_delay_ahead(start in 1u32..400_000_000, signed_after in 0u32..200_000, days in 0usize..3) {
        let delay = [Delay::OneDay, Delay::ThreeDays, Delay::SevenDays][days];
        let waiting = waiting(&Chain::new(network(1), None), start, delay).unwrap();
        prop_assert_eq!(waiting.expiry - waiting.lock_height, SEND_BLOCKS);
        prop_assert!(is_not_too_far(waiting.lock_height, start, delay));
        let tip = start + signed_after;
        prop_assert_eq!(leaves_full_delay(waiting.lock_height, tip, delay), signed_after <= APPROVAL_BLOCKS);
    }
}
