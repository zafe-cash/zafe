use proptest::prelude::*;
use zcash_keys::address::UnifiedAddress;
use zcash_primitives::transaction::fees::zip317::FeeRule;
use zcash_protocol::consensus::BlockHeight;

use super::support::*;
use crate::{
    payment::{
        coins_for_payment, configure, cost_of_spending_a_coin, propose_move, propose_payment,
        propose_transfer, split_change, worth_moving, Coin, Payee, PaymentError, Proposal,
    },
    rules::Delay,
    spending::{Holds, KnownTo},
};

fn propose(world: &World, coins: &[Coin], payees: &[Payee]) -> Result<Proposal, PaymentError> {
    propose_payment(
        &world.chain,
        &world.vault,
        &[],
        coins,
        payees,
        &timing(None),
        &mut rng(1),
    )
}

#[test]
fn fees_match_the_testnet_runs() {
    let world = World::new();
    let spend_all = |memos: usize| {
        let mut payees = vec![legacy_payee(1)];
        payees.extend((0..memos).map(|_| shielded_payee(11, 0, "policy")));
        payees[0].amount = 54;
        let mut draft = honest_draft(&world, &world.coins[..1], &payees, None);
        draft.home_values.clear();
        configure(&world.chain, &draft)
            .unwrap()
            .get_fee(&FeeRule::standard())
            .map(u64::from)
            .unwrap()
    };
    assert_eq!(spend_all(0), 20_000);
    assert_eq!(spend_all(3), 23_000);
    assert_eq!(
        cost_of_spending_a_coin(&world.chain, &world.vault, TIP),
        Ok(20_000)
    );
}

#[test]
fn our_fee_is_the_librarys_fee() {
    for (required, members) in [(2, &[1u8, 2, 3][..]), (3, &[1, 2, 3, 4, 5])] {
        let mut world = World::new();
        world.vault = vault(0, required, members);
        world.coins = (1..=9).map(|number| coin(number, COIN)).collect();
        for coins in [1, 2, 3, 9] {
            for payees in [
                vec![legacy_payee(ZEC)],
                vec![quantum_payee(ZEC), shielded_payee(11, ZEC, "one")],
                (0..40).map(|n| legacy_payee_at(n, ZEC)).collect(),
            ] {
                let draft = honest_draft(&world, &world.coins[..coins], &payees, None);
                let theirs = configure(&world.chain, &draft)
                    .unwrap()
                    .get_fee(&FeeRule::standard())
                    .unwrap();
                assert_eq!(u64::from(theirs), draft.fee);
            }
        }
    }
}

#[test]
fn change_comes_back_in_up_to_four_coins() {
    let world = World::new();
    let left_with = |change: u64| {
        let value = ZEC + 20_000 + change;
        propose(&world, &[coin(1, value)], &[legacy_payee(ZEC)]).map(|proposal| proposal.change)
    };
    assert_eq!(left_with(800_000), Ok(vec![200_000; 4]));
    assert_eq!(left_with(799_999).unwrap().len(), 3);
    assert_eq!(left_with(400_000), Ok(vec![200_000; 2]));
    assert_eq!(left_with(399_999), Ok(vec![399_999]));
    assert_eq!(left_with(57), Ok(vec![57]));
    assert_eq!(
        left_with(56),
        Err(PaymentError::LeftoverTooSmall { leftover: 56 })
    );
    assert_eq!(left_with(0), Ok(vec![]));
}

#[test]
fn payments_that_cannot_be_made() {
    let world = World::new();
    let coins = &world.coins[..1];
    let refused = |coins: &[Coin], payee: Payee| propose(&world, coins, &[payee]).unwrap_err();
    assert_eq!(refused(&[], legacy_payee(ZEC)), PaymentError::NoCoins);
    assert_eq!(
        refused(&[coins[0], coins[0]], legacy_payee(ZEC)),
        PaymentError::RepeatedCoin
    );
    assert_eq!(
        refused(coins, legacy_payee(COIN)),
        PaymentError::NotEnough { short: 20_000 }
    );
    assert_eq!(
        refused(coins, legacy_payee(53)),
        PaymentError::AmountTooSmall(0)
    );
    assert_eq!(
        refused(coins, quantum_payee(56)),
        PaymentError::AmountTooSmall(0)
    );
    assert_eq!(
        propose(&world, coins, &[]).unwrap_err(),
        PaymentError::NoCoins
    );
    assert_eq!(
        propose_move(
            &world.chain,
            &world.vault,
            &vault(1, 2, &[1, 2]),
            &[coin(1, 20_000)],
            &timing(None),
            &mut rng(1)
        ),
        Err(PaymentError::NoCoins)
    );
    let mut early = World::new();
    early.chain = crate::chain::Chain::new(network(TIP + 2), None);
    assert_eq!(
        propose(&early, coins, &[legacy_payee(ZEC)]),
        Err(PaymentError::NotYetPossible)
    );
    let mut memo = legacy_payee(ZEC);
    memo.memo = shielded_payee(11, 1, "x").memo;
    assert_eq!(refused(coins, memo), PaymentError::MemoNotPossible(0));
    let mut ourselves = legacy_payee(ZEC);
    ourselves.address = world.vault.address();
    assert_eq!(refused(coins, ourselves), PaymentError::PaysTheVault(0));
    let many: Vec<_> = (1..=20).map(|number| coin(number, COIN)).collect();
    assert!(matches!(
        refused(&many, legacy_payee(ZEC)),
        PaymentError::TooLarge { .. }
    ));
}

#[test]
fn addresses_that_expire_first_are_refused() {
    let world = World::new();
    let expiring = |height: Option<u32>, time| {
        let address = UnifiedAddress::from_receivers(
            Some(shielded_address(11)),
            None,
            None,
            height.map(BlockHeight::from_u32),
            time,
        )
        .unwrap();
        let payee = Payee {
            address: address.encode(&network(2)),
            amount: ZEC,
            memo: None,
        };
        propose(&world, &world.coins, &[payee])
    };
    let seconds = u64::from(WINDOW) * 25;
    assert!(expiring(Some(TIP + WINDOW), Some(NOW + seconds)).is_ok());
    for refused in [
        expiring(Some(TIP + WINDOW - 1), None),
        expiring(None, Some(NOW + seconds - 1)),
    ] {
        assert_eq!(refused, Err(PaymentError::ExpiringAddress(0)));
    }
}

#[test]
fn coins_are_chosen_largest_first_unless_the_payment_waits() {
    let world = World::new();
    let available = [coin(1, ZEC), coin(2, 5 * ZEC), coin(3, 3 * ZEC)];
    let choose = |amount, delay| {
        coins_for_payment(
            &world.chain,
            &world.vault,
            &available,
            &Holds {
                live: &[],
                me: &world.me.public_key,
                known_to: KnownTo(TIP),
            },
            &[],
            &[],
            &[legacy_payee(amount)],
            &timing(delay),
        )
    };
    assert_eq!(choose(4 * ZEC, None), Ok(vec![available[1]]));
    let waits = Some(Delay::OneDay);
    assert_eq!(choose(2 * ZEC, None), Ok(vec![available[1]]));
    assert_eq!(choose(2 * ZEC, waits), Ok(vec![available[2]]));
    assert_eq!(choose(3 * ZEC, waits), Ok(vec![available[2], available[0]]));
    assert_eq!(choose(5 * ZEC, None), Ok(vec![available[1], available[2]]));
    assert!(matches!(
        choose(9 * ZEC, None),
        Err(PaymentError::NotEnough { .. })
    ));
}

#[test]
fn a_flood_of_dust_never_enters_a_payment_or_raises_what_it_needs() {
    let world = World::new();
    let real = [coin(1, 5 * ZEC), coin(2, 3 * ZEC)];
    let mut flooded = real.to_vec();
    flooded.extend((0..20_000).map(|index| {
        let mut dust = coin(3, 5_000);
        dust.id.index = index;
        dust
    }));
    let holds = Holds {
        live: &[],
        me: &world.me.public_key,
        known_to: KnownTo(TIP),
    };
    for delay in [None, Some(Delay::OneDay)] {
        let choose = |coins: &[Coin], amount| {
            coins_for_payment(
                &world.chain,
                &world.vault,
                coins,
                &holds,
                &[],
                &[],
                &[legacy_payee(amount)],
                &timing(delay),
            )
        };
        for amount in [ZEC, 7 * ZEC, 8 * ZEC - 100_000, 8 * ZEC, 9 * ZEC] {
            assert_eq!(choose(&flooded, amount), choose(&real, amount));
        }
    }
}

#[test]
fn a_flood_of_coins_just_worth_moving_keeps_choosing_quick() {
    let world = World::new();
    let cost = cost_of_spending_a_coin(&world.chain, &world.vault, TIP).unwrap();
    let mut coins = vec![coin(1, 5 * ZEC), coin(2, 3 * ZEC)];
    coins.extend((0..20_000).map(|index| {
        let mut small = coin(3, cost + 1_000);
        small.id.index = index;
        small
    }));
    let holds = Holds {
        live: &[],
        me: &world.me.public_key,
        known_to: KnownTo(TIP),
    };
    for delay in [None, Some(Delay::OneDay)] {
        for (amount, inputs) in [(ZEC, Some(1)), (7 * ZEC, Some(2)), (9 * ZEC, None)] {
            let started = std::time::Instant::now();
            let chosen = coins_for_payment(
                &world.chain,
                &world.vault,
                &coins,
                &holds,
                &[],
                &[],
                &[legacy_payee(amount)],
                &timing(delay),
            );
            println!("{amount} {delay:?}: {:?}", started.elapsed());
            match inputs {
                Some(inputs) => assert_eq!(chosen.unwrap().len(), inputs),
                None => assert!(matches!(chosen, Err(PaymentError::TooLarge { .. }))),
            }
        }
    }
}

#[test]
fn coins_worth_less_than_their_fee_stay_behind() {
    let world = World::new();
    let coins = [coin(1, 20_056), coin(2, 20_057), coin(3, 5)];
    assert_eq!(
        worth_moving(&world.chain, &world.vault, &coins, TIP),
        Ok(vec![coins[1]])
    );
}

#[test]
fn size_estimates_cover_the_real_transaction() {
    let world = World::new();
    let payees = [legacy_payee(ZEC), shielded_payee(11, ZEC, "size")];
    let draft = honest_draft(&world, &world.coins, &payees, None);
    let estimate = crate::payment::Shape {
        vault: &world.vault,
        inputs: 2,
        targets: &draft.targets,
        home_coins: 4,
    }
    .bytes()
    .unwrap();
    let pczt = forge(&world, &draft);
    let intent = crate::check::Intent::Pay(&payees);
    let approvals = [
        world.approve_as(1, &pczt, intent),
        world.approve_as(2, &pczt, intent),
    ];
    let finished = crate::approve::finish(
        &pczt::Pczt::parse(&pczt).unwrap(),
        &world.vault,
        &approvals,
        Some(proof_keys()),
        &mut rng(3),
    )
    .unwrap();
    assert!(finished.bytes.len() <= estimate);
    assert!(estimate - finished.bytes.len() < 1500);
}

#[test]
fn joining_coins_makes_four_or_fewer() {
    let world = World::new();
    let coins: Vec<_> = (1..=10).map(|number| coin(number, ZEC)).collect();
    let joined = propose_transfer(
        &world.chain,
        &world.vault,
        &world.vault,
        &coins,
        &timing(None),
        &mut rng(1),
    )
    .unwrap();
    assert_eq!(joined.change.len(), 4);
    assert_eq!(joined.change.iter().sum::<u64>() + joined.fee, 10 * ZEC);
}

proptest! {
    #[test]
    fn split_change_keeps_every_zatoshi(total in any::<u64>(), coins in 1usize..5) {
        let split = split_change(total, coins);
        prop_assert_eq!(split.len(), coins);
        prop_assert_eq!(split.iter().map(|value| u128::from(*value)).sum::<u128>(), u128::from(total));
        prop_assert!(split.iter().max().unwrap() - split.iter().min().unwrap() <= 1);
    }
}

#[test]
fn a_move_of_64_coins_is_one_payment_a_coin_and_fits_a_log_entry() {
    use crate::{
        keys::SIGNATURE_BYTES,
        payment::{most_coins_at_once, propose_in_batches, MOST_MOVED_COINS},
    };
    let largest_entry = 1024 * 1024 - 64 * 1024;
    let everyone: Vec<u8> = (1..=10).collect();
    for (required, members, fits) in [(2, &everyone[..3], 18), (10, &everyone[..], 3)] {
        let from = vault(0, required, members);
        let to = vault(1, required, members);
        let coins: Vec<Coin> = (0..MOST_MOVED_COINS as u8)
            .map(|number| coin(number, ZEC + u64::from(number)))
            .collect();
        let world = World::new();
        let one_each =
            propose_move(&world.chain, &from, &to, &coins, &timing(None), &mut rng(1)).unwrap();
        let batched =
            propose_in_batches(&world.chain, &from, &to, &coins, &timing(None), &mut rng(1))
                .unwrap();
        assert_eq!(one_each.len(), MOST_MOVED_COINS);
        assert!(one_each
            .iter()
            .all(|payment| payment.coins.len() == 1 && payment.change.len() == 1));
        assert_eq!(most_coins_at_once(&from).unwrap(), fits);
        let unsigned: usize = one_each.iter().map(|payment| payment.pczt.len()).sum();
        let entry = unsigned + (MOST_MOVED_COINS + 1) * SIGNATURE_BYTES;
        assert!(entry < largest_entry, "{entry}");
        let fee = |payments: &[Proposal]| payments.iter().map(|payment| payment.fee).sum::<u64>();
        let (apart, together) = (fee(&one_each), fee(&batched));
        assert!(
            apart >= together && apart * 100 <= together * 102,
            "{apart} {together}"
        );
        eprintln!(
            "{required} of {}: entry {entry} bytes, fees {apart} apart and {together} in {} payments",
            members.len(),
            batched.len()
        );
    }
}
