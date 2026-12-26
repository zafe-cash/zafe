use pczt::{
    roles::{creator::Creator, signer::Signer, updater::Updater},
    Pczt,
};
use zcash_keys::keys::UnifiedSpendingKey;
use zcash_primitives::transaction::{
    builder::{BuildConfig, Builder, BundlePadding},
    TxVersion,
};
use zcash_protocol::{
    consensus::{BlockHeight, BranchId, NetworkConstants, MAIN_NETWORK},
    memo::MemoBytes,
    value::Zatoshis,
    TxId,
};

use super::support::*;
use crate::{
    chain::{Chain, Unread, BLOCKS_PER_DAY, HALT_BLOCKS, TIP_LEAD_BLOCKS},
    check::{check, check_move, Intent, Refusal, View},
    members::{KeysAhead, NextSet},
    payment::{
        assemble, configure, hold_until, propose_move, propose_transfer, seal_naming, PaymentError,
        MOST_MOVED_COINS, WAITING_SEQUENCE,
    },
    rules::{Delay, Period, Rules, APPROVAL_BLOCKS},
    spending::KnownTo,
};

fn payees() -> Vec<crate::payment::Payee> {
    vec![legacy_payee(3 * ZEC)]
}

#[test]
fn the_honest_payment_passes() {
    let world = World::new();
    let draft = honest_draft(&world, &world.coins, &payees(), None);
    let checked = world.check(&forge(&world, &draft), &payees()).unwrap();
    assert_eq!(checked.spent, 2 * COIN);
    assert_eq!(checked.outflow, 3 * ZEC + checked.fee);
    assert_eq!(checked.change + checked.outflow, 2 * COIN);
    assert_eq!(checked.payees, payees());
}

#[test]
fn oversized_bytes() {
    let world = World::new();
    assert_eq!(
        world.refusals(&vec![0; 300_001], &payees()),
        [Refusal::TooLarge]
    );
}

#[test]
fn oversized_transaction() {
    let mut world = World::new();
    world.coins = (1..=20).map(|number| coin(number, COIN)).collect();
    let draft = honest_draft(&world, &world.coins, &payees(), None);
    let bytes = forge(&world, &draft);
    assert!(bytes.len() < 300_000);
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::TooLarge]);
}

#[test]
fn garbage() {
    let world = World::new();
    assert!(matches!(
        world.refusals(b"garbage", &payees())[..],
        [Refusal::Unreadable(_)]
    ));
}

#[test]
fn version_6() {
    let world = World::new();
    let bytes = Creator::new(
        u32::from(BranchId::Nu8),
        TIP + 100,
        REGTEST.coin_type(),
        None,
        None,
    )
    .unwrap()
    .build()
    .unwrap()
    .serialize()
    .unwrap();
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::WrongVersion]);
}

#[test]
fn another_branch() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    world.chain = Chain::new(network(TIP + 1_000_000), None);
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::WrongBranch]);
}

#[test]
fn another_network() {
    let world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let chain = Chain::new(MAIN_NETWORK, None);
    let view = View {
        chain: &chain,
        tip: world.tip,
        wait_from: world.tip.height,
        known_to: KnownTo(world.tip.height),
        unread: None,
        now_secs: world.now_secs,
        vault: &world.vault,
        me: world.me,
        coins: &world.coins,
        current: &world.vault,
        past: &[],
        received: &[],
        nullifiers: &[],
        rules: &world.rules,
        left: &[],
        live: &[],
        ended: &[],
        window: WINDOW,
    };
    assert_eq!(
        check(&view, &bytes, Intent::Pay(&payees()), &[]).unwrap_err(),
        [Refusal::WrongNetwork]
    );
}

#[test]
fn a_phone_outside_the_vault() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    world.me = member(4, 0);
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::NotAMember]);
}

#[test]
fn a_tip_far_from_the_clock() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    for now in [NOW + 1800, NOW - 1800] {
        world.now_secs = now;
        assert!(world.check(&bytes, &payees()).is_ok());
    }
    for now in [NOW + 1801, NOW - 1801] {
        world.now_secs = now;
        assert_eq!(world.refusals(&bytes, &payees()), [Refusal::StaleTip]);
    }
}

#[test]
fn a_payment_that_can_still_change() {
    let world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let open = (8..80)
        .filter(|position| bytes[*position] == 0)
        .filter_map(|position| {
            let mut edited = bytes.clone();
            edited[position] = 1;
            Pczt::parse(&edited)
                .ok()
                .filter(|pczt| *pczt.global().tx_modifiable() == 1)
                .map(|_| edited)
        })
        .next()
        .unwrap();
    assert_eq!(world.refusals(&open, &payees()), [Refusal::StillOpen]);
}

#[test]
fn unknown_data() {
    let world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let open = || Updater::new(Pczt::parse(&bytes).unwrap()).unwrap();
    let whole = open().update_global_with(|mut global| {
        global.set_proprietary("zafe".into(), vec![1]);
    });
    let input = open()
        .update_transparent_with(|mut updater| {
            updater.update_pq_input_with(0, |mut input| {
                input.set_proprietary("zafe".into(), vec![1]);
                Ok(())
            })
        })
        .unwrap();
    let output = open()
        .update_transparent_with(|mut updater| {
            updater.update_output_with(0, |mut output| {
                output.set_user_address("someone else".into());
                Ok(())
            })
        })
        .unwrap();
    let change = open()
        .update_transparent_with(|mut updater| {
            updater.update_pq_output_with(0, |mut output| {
                output.set_user_address("someone else".into());
                Ok(())
            })
        })
        .unwrap();
    for updated in [whole, input, output, change] {
        let bytes = updated.finish().serialize().unwrap();
        assert_eq!(world.refusals(&bytes, &payees()), [Refusal::UnknownData]);
    }
}

#[test]
fn a_payment_that_is_already_signed() {
    let world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let checked = world.check(&bytes, &payees()).unwrap();
    let mut keyring = seed(1).signer().unwrap();
    keyring.register(
        crate::keys::origin(REGTEST, 0).unwrap(),
        crate::keys::public_key(&person(1)),
    );
    let mut signer = Signer::new(checked.pczt().clone(), REGTEST).unwrap();
    signer.sign_pq_keys(checked.selections(), &keyring).unwrap();
    let signed = signer.finish().serialize().unwrap();
    assert_eq!(
        world.refusals(&signed, &payees()),
        [Refusal::AlreadyAuthorized]
    );
}

#[test]
fn an_ordinary_transparent_coin() {
    let world = World::new();
    let draft = honest_draft(&world, &world.coins, &payees(), None);
    let mut builder = configure(&world.chain, &draft).unwrap();
    let key = secp256k1::SecretKey::from_secret_bytes([5; 32]).unwrap();
    let public = secp256k1::PublicKey::from_secret_key(&key);
    let address = transparent::address::TransparentAddress::from_pubkey(&public);
    builder
        .add_transparent_p2pkh_input(
            public,
            transparent::bundle::OutPoint::new([77; 32], 0),
            transparent::bundle::TxOut::new(Zatoshis::ZERO, address.script().into()),
        )
        .unwrap();
    let parts = assemble(builder, draft.fee, &mut rng(1)).unwrap();
    let bytes = sealed(parts, &world.vault);
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::ForeignInput]);
}

#[test]
fn a_sapling_part() {
    let world = World::new();
    let mut parts = parts(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let params = network(2);
    let account = zip32::AccountId::ZERO;
    let (_, address) = UnifiedSpendingKey::from_seed(&params, &[3; 32], account)
        .unwrap()
        .to_unified_full_viewing_key()
        .sapling()
        .unwrap()
        .default_address();
    let mut builder = Builder::new(
        params,
        BlockHeight::from_u32(TIP + 1),
        BuildConfig::Standard {
            sapling_anchor: Some(sapling::Anchor::empty_tree()),
            orchard_anchor: None,
            ironwood_anchor: None,
            orchard_padding: BundlePadding::DEFAULT,
            ironwood_padding: BundlePadding::DEFAULT,
        },
    );
    builder
        .propose_version::<std::convert::Infallible>(TxVersion::V7)
        .unwrap();
    builder
        .add_sapling_output::<std::convert::Infallible>(
            None,
            address,
            Zatoshis::ZERO,
            MemoBytes::empty(),
        )
        .unwrap();
    let draft = honest_draft(&world, &world.coins, &payees(), None);
    for input in configure(&world.chain, &draft)
        .unwrap()
        .transparent_pq_inputs()
    {
        builder.add_transparent_pq_input(input.clone());
    }
    let extra = assemble(builder, 2 * COIN, &mut rng(3)).unwrap();
    parts.sapling = extra.sapling;
    let bytes = sealed(parts, &world.vault);
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::ForeignPool]);
}

#[test]
fn no_vault_coin_at_all() {
    let world = World::new();
    let bytes = Creator::new_v7(
        BranchId::Nu8,
        BlockHeight::from_u32(TIP + 100),
        REGTEST.coin_type(),
    )
    .unwrap()
    .build()
    .unwrap()
    .serialize()
    .unwrap();
    let refusals = world.refusals(&bytes, &payees());
    assert!(refusals.contains(&Refusal::NoInputs));
}

#[test]
fn another_vaults_coin() {
    let world = World::new();
    let other = vault(0, 2, &[1, 2, 4]);
    let mut draft = honest_draft(&world, &world.coins[..1], &payees(), None);
    draft.from = &other;
    assert_eq!(
        world.refusals(&forge(&world, &draft), &payees()),
        [Refusal::ForeignCoin(0)]
    );
}

#[test]
fn a_coin_this_phone_never_saw() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    world.coins.pop();
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::UnknownCoin(1)]);
}

#[test]
fn a_coin_with_another_value() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    world.coins[0].value += 1;
    assert_eq!(
        world.refusals(&bytes, &payees()),
        [Refusal::WrongCoinValue(0)]
    );
}

#[test]
fn a_coin_without_its_script() {
    let world = World::new();
    let mut parts = parts(&world, &honest_draft(&world, &world.coins, &payees(), None));
    edit_inputs(&mut parts, |position, mut input| {
        if position == 1 {
            input.body = None;
        }
        input
    });
    assert_eq!(
        world.refusals(&sealed(parts, &world.vault), &payees()),
        [Refusal::WrongScript(1)]
    );
}

#[test]
fn key_origins_that_are_not_the_members() {
    let world = World::new();
    let honest = world.vault.wire_origins().unwrap();
    let mut missing = honest.clone();
    missing.pop();
    let mut elsewhere = honest.clone();
    elsewhere[2].1 = vault(1, 2, &[1, 2, 3]).wire_origins().unwrap()[2].1.clone();
    for origins in [missing, elsewhere] {
        let parts = parts(
            &world,
            &honest_draft(&world, &world.coins[..1], &payees(), None),
        );
        let bytes = seal_naming(parts, &origins, REGTEST.coin_type(), &mut rng(2))
            .unwrap()
            .serialize()
            .unwrap();
        assert_eq!(
            world.refusals(&bytes, &payees()),
            [Refusal::WrongKeyOrigins(0)]
        );
    }
}

#[test]
fn a_payee_that_cannot_be_paid() {
    let world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let mut wrong = payees();
    wrong[0].address = "not an address".into();
    assert_eq!(
        world.refusals(&bytes, &wrong),
        [Refusal::BadPayee(PaymentError::UnusableAddress(0))]
    );
}

#[test]
fn an_extra_output() {
    let world = World::new();
    let shown = payees();
    for (extra, expected) in [
        (legacy_payee_at(8, ZEC), Refusal::UnexpectedOutput(1)),
        (quantum_payee(ZEC), Refusal::UnexpectedPqOutput(0)),
    ] {
        let mut hidden = shown.clone();
        hidden.push(extra);
        let draft = honest_draft(&world, &world.coins, &hidden, None);
        assert_eq!(world.refusals(&forge(&world, &draft), &shown), [expected]);
    }
}

#[test]
fn a_payee_who_gets_nothing() {
    let world = World::new();
    let mut shown = payees();
    let draft = honest_draft(&world, &world.coins, &shown, None);
    shown.push(legacy_payee_at(8, ZEC));
    assert_eq!(
        world.refusals(&forge(&world, &draft), &shown),
        [Refusal::MissingPayees(1)]
    );
}

#[test]
fn a_changed_amount_or_payee() {
    let world = World::new();
    let shown = payees();
    for swapped in [legacy_payee(3 * ZEC + 1), legacy_payee_at(8, 3 * ZEC)] {
        let draft = honest_draft(&world, &world.coins, &[swapped], None);
        assert_eq!(
            world.refusals(&forge(&world, &draft), &shown),
            [Refusal::UnexpectedOutput(0), Refusal::MissingPayees(1)]
        );
    }
}

#[test]
fn change_that_is_split_badly() {
    let world = World::new();
    let mut lopsided = honest_draft(&world, &world.coins, &payees(), None);
    lopsided.home_values[0] += 100;
    lopsided.home_values[1] -= 100;
    let mut shattered = honest_draft(&world, &world.coins, &payees(), None);
    let total: u64 = shattered.home_values.iter().sum();
    shattered.home_values = crate::payment::split_change(total, 5);
    for draft in [lopsided, shattered] {
        assert_eq!(
            world.refusals(&forge(&world, &draft), &payees()),
            [Refusal::WrongChange]
        );
    }
}

#[test]
fn a_fee_that_is_too_high_or_too_low() {
    let world = World::new();
    for step in [1i64, -1] {
        let mut draft = honest_draft(&world, &world.coins, &payees(), None);
        let expected = draft.fee;
        draft.fee = expected.checked_add_signed(4 * step).unwrap();
        for value in &mut draft.home_values {
            *value = value.checked_add_signed(-step).unwrap();
        }
        assert_eq!(
            world.refusals(&forge(&world, &draft), &payees()),
            [Refusal::WrongFee {
                expected,
                actual: draft.fee
            }]
        );
    }
}

#[test]
fn burned_money() {
    let world = World::new();
    let mut draft = honest_draft(&world, &world.coins, &payees(), None);
    let fee = draft.fee;
    draft.fee += 4000;
    for value in &mut draft.home_values {
        *value -= 1000;
    }
    let parts = parts(&world, &draft).with_v7_amounts(
        Zatoshis::const_from_u64(fee),
        Zatoshis::const_from_u64(4000),
    );
    assert_eq!(
        world.refusals(&sealed(parts, &world.vault), &payees()),
        [Refusal::Burns(4000)]
    );
}

pub(super) fn large() -> Vec<crate::payment::Payee> {
    vec![legacy_payee(WEEKLY)]
}

#[test]
fn over_the_limit_without_a_wait() {
    let world = World::with_rules();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &large(), None));
    assert_eq!(world.refusals(&bytes, &large()), [Refusal::MustWait]);
}

#[test]
fn a_payment_within_the_limit_may_go_at_once_or_wait() {
    let world = World::with_rules();
    for delay in [None, Some(Delay::OneDay)] {
        let bytes = forge(
            &world,
            &honest_draft(&world, &world.coins, &payees(), delay),
        );
        assert!(world.check(&bytes, &payees()).is_ok());
    }
}

#[test]
fn a_lock_height_with_final_sequences() {
    let world = World::with_rules();
    for final_inputs in [vec![0], vec![1], vec![0, 1]] {
        let draft = honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay));
        for final_sequence in [None, Some(u32::MAX)] {
            let mut parts = parts(&world, &draft);
            edit_inputs(&mut parts, |position, mut input| {
                if final_inputs.contains(&position) {
                    input.sequence = final_sequence;
                }
                input
            });
            let bytes = sealed(parts, &world.vault);
            for number in [1, 2, 3] {
                let mut view = world.view();
                view.me = member(number, 0);
                assert_eq!(
                    check(&view, &bytes, Intent::Pay(&large()), &[]).unwrap_err(),
                    [Refusal::WaitSwitchedOff]
                );
            }
        }
    }
}

#[test]
fn an_unknown_sequence() {
    let world = World::with_rules();
    let mut parts = parts(
        &world,
        &honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay)),
    );
    edit_inputs(&mut parts, |_, mut input| {
        input.sequence = Some(5);
        input
    });
    assert_eq!(
        world.refusals(&sealed(parts, &world.vault), &large()),
        [Refusal::UnknownSequence]
    );
}

#[test]
fn a_waiting_sequence_without_a_lock_height() {
    let world = World::with_rules();
    let mut parts = parts(&world, &honest_draft(&world, &world.coins, &large(), None));
    hold_until(&mut parts, 0, WAITING_SEQUENCE).unwrap();
    assert_eq!(
        world.refusals(&sealed(parts, &world.vault), &large()),
        [Refusal::WaitWithoutHeight]
    );
}

#[test]
fn an_input_that_quietly_lowers_the_lock_height() {
    let world = World::with_rules();
    let draft = honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay));
    let mut parts = parts(&world, &draft);
    edit_inputs(&mut parts, |_, mut input| {
        input.required_height = Some(1);
        input
    });
    let bytes = sealed(parts, &world.vault);
    let shown = Pczt::parse(&bytes).unwrap();
    assert_eq!(*shown.global().fallback_lock_time(), draft.lock_height);
    assert_eq!(
        world.refusals(&bytes, &large()),
        [Refusal::TooLateToSign, Refusal::WrongExpiry]
    );
}

#[test]
fn a_wait_nobody_asked_for() {
    let mut world = World::with_rules();
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins, &payees(), Some(Delay::OneDay)),
    );
    world.rules = book(None);
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::MustNotWait]);
}

#[test]
fn a_waiting_payment_to_ourselves() {
    let world = World::with_rules();
    let proposal = propose_transfer(
        &world.chain,
        &world.vault,
        &world.vault,
        &world.coins,
        &timing(Some(Delay::OneDay)),
        &mut rng(4),
    )
    .unwrap();
    assert_eq!(
        check(&world.view(), &proposal.pczt, Intent::ToOurselves, &[]).unwrap_err(),
        [Refusal::MustNotWait]
    );
}

#[test]
fn a_signature_without_the_full_delay_ahead() {
    let mut world = World::with_rules();
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay)),
    );
    world.tip.height = TIP + APPROVAL_BLOCKS;
    assert!(world.check(&bytes, &large()).is_ok());
    world.tip.height += 1;
    assert_eq!(world.refusals(&bytes, &large()), [Refusal::TooLateToSign]);
}

#[test]
fn a_shorter_wait_than_the_policy() {
    let mut world = World::with_rules();
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay)),
    );
    world.rules = book(Some(Rules {
        period: Period::SevenDays,
        limit: WEEKLY,
        delay: Delay::ThreeDays,
    }));
    assert_eq!(world.refusals(&bytes, &large()), [Refusal::TooLateToSign]);
}

#[test]
fn a_longer_wait_than_the_policy() {
    let mut world = World::with_rules();
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay)),
    );
    world.tip.height = TIP - TIP_LEAD_BLOCKS - HALT_BLOCKS;
    assert!(world.check(&bytes, &large()).is_ok());
    world.tip.height -= 1;
    assert_eq!(world.refusals(&bytes, &large()), [Refusal::WaitTooLong]);
}

#[test]
fn an_expired_payment() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    world.tip.height = TIP + WINDOW - 1;
    assert!(world.check(&bytes, &payees()).is_ok());
    world.tip.height += 1;
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::Expired]);
}

#[test]
fn an_expiry_that_is_too_late() {
    let world = World::with_rules();
    let mut at_once = honest_draft(&world, &world.coins, &payees(), None);
    at_once.expiry += TIP_LEAD_BLOCKS + 1;
    assert_eq!(
        world.refusals(&forge(&world, &at_once), &payees()),
        [Refusal::WrongExpiry]
    );
    for step in [1i32, -1] {
        let mut waiting = honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay));
        waiting.expiry = waiting.expiry.checked_add_signed(step).unwrap();
        assert_eq!(
            world.refusals(&forge(&world, &waiting), &large()),
            [Refusal::WrongExpiry]
        );
    }
}

#[test]
fn a_payment_that_outlives_an_upgrade() {
    let mut world = World::with_rules();
    for (shown, delay) in [(payees(), None), (large(), Some(Delay::OneDay))] {
        world.chain = chain();
        let draft = honest_draft(&world, &world.coins, &shown, delay);
        let (expiry, bytes) = (draft.expiry, forge(&world, &draft));
        world.chain = Chain::new(network(2), Some(expiry + 1));
        assert!(world.check(&bytes, &shown).is_ok());
        world.chain = Chain::new(network(2), Some(expiry));
        assert_eq!(
            world.refusals(&bytes, &shown),
            [Refusal::CrossesUpgrade(expiry)]
        );
    }
}

#[test]
fn a_coin_another_payment_holds() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let holder = live(50, &[2, 9], ZEC, 2, &[2, 3]);
    let id = holder.id;
    world.live = vec![holder.clone()];
    assert_eq!(world.refusals(&bytes, &payees()), [Refusal::CoinHeld(id)]);
    assert!(check(&world.view(), &bytes, Intent::Pay(&payees()), &[id]).is_ok());

    world.live[0].approvers = vec![person(2)];
    assert!(world.check(&bytes, &payees()).is_ok());
    world.live[0] = holder;
    world.live[0].expiry = TIP - 31;
    assert!(world.check(&bytes, &payees()).is_ok());
}

#[test]
fn a_replacement_that_shares_no_coin() {
    let mut world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let unrelated = live(50, &[9], ZEC, 2, &[2, 3]);
    let unknown = TxId::from_bytes([51; 32]);
    world.live = vec![unrelated.clone()];
    for claimed in [unrelated.id, unknown] {
        assert_eq!(
            check(&world.view(), &bytes, Intent::Pay(&payees()), &[claimed]).unwrap_err(),
            [Refusal::ReplacesNothing(claimed)]
        );
    }
}

#[test]
fn old_coins_going_anywhere_but_the_current_address() {
    let mut world = World::new();
    world.vault = vault(1, 2, &[1, 2, 3]);
    world.me = member(1, 1);
    let current = vault(2, 2, &[1, 2, 4]);
    let older = vault(0, 2, &[1, 2, 3]);
    let to = |world: &World, home| {
        propose_transfer(
            &world.chain,
            &world.vault,
            home,
            &world.coins,
            &timing(None),
            &mut rng(4),
        )
        .unwrap()
        .pczt
    };
    let refusals = |world: &World, bytes: &[u8], intent| {
        check(&world.view(), bytes, intent, &[])
            .err()
            .unwrap_or_default()
    };
    let forward = to(&world, &current);
    let backward = to(&world, &older);
    let home = to(&world, &world.vault);
    let paying = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));

    let shown = payees();
    world.current = Some(current);
    assert_eq!(refusals(&world, &forward, Intent::FromOldAddress), []);
    assert!(refusals(&world, &backward, Intent::FromOldAddress)
        .contains(&Refusal::UnexpectedPqOutput(0)));
    for (bytes, intent) in [(&paying, Intent::Pay(&shown)), (&home, Intent::ToOurselves)] {
        assert_eq!(
            refusals(&world, bytes, intent),
            [Refusal::NotTheCurrentAddress]
        );
    }
    world.current = Some(older);
    assert_eq!(
        refusals(&world, &backward, Intent::FromOldAddress),
        [Refusal::NotTheCurrentAddress]
    );
}

#[test]
fn a_move_from_an_old_address() {
    let mut world = World::with_rules();
    let next = next_set(&world);
    let pczts = [propose_transfer(
        &world.chain,
        &world.vault,
        next.vault(),
        &world.coins,
        &timing(Some(Delay::OneDay)),
        &mut rng(4),
    )
    .unwrap()
    .pczt];
    assert!(check_move(&world.view(), &pczts, &next, &[], TIP).is_ok());
    world.current = Some(vault(2, 2, &[1, 2, 3]));
    assert_eq!(
        check_move(&world.view(), &pczts, &next, &[], TIP).unwrap_err(),
        [Refusal::NotTheCurrentAddress]
    );
}

#[test]
fn a_move_waits_until_every_block_is_read() {
    let mut world = World::with_rules();
    let next = next_set(&world);
    world.coins.clear();
    assert!(check_move(&world.view(), &[], &next, &[], TIP).is_ok());
    let unread = Unread {
        read_to: TIP - 1,
        server_height: TIP,
    };
    world.unread = Some(unread);
    assert_eq!(
        check_move(&world.view(), &[], &next, &[], TIP).unwrap_err(),
        [Refusal::StillReading(unread)]
    );
    world.unread = None;
    world.tip.time_secs = NOW - 3600;
    assert_eq!(
        check_move(&world.view(), &[], &next, &[], TIP).unwrap_err(),
        [Refusal::StaleTip]
    );
}

fn next_set(world: &World) -> NextSet {
    let mut ahead = KeysAhead::default();
    ahead.announce(&member(1, 0), &[member(1, 1)]).unwrap();
    ahead.announce(&member(2, 0), &[member(2, 1)]).unwrap();
    NextSet::review(&world.vault, vault(1, 2, &[1, 2, 4]), &ahead, 0).unwrap()
}

#[test]
fn a_move_that_forgets_a_coin() {
    let mut world = World::with_rules();
    let next = next_set(&world);
    let moving = |coins: &[_], delay| {
        propose_move(
            &world.chain,
            &world.vault,
            next.vault(),
            coins,
            &timing(delay),
            &mut rng(4),
        )
        .unwrap()
        .into_iter()
        .map(|one| one.pczt)
        .collect::<Vec<_>>()
    };
    let partial = moving(&world.coins[..1], Some(Delay::OneDay));
    let whole = moving(&world.coins, Some(Delay::OneDay));
    let hasty = moving(&world.coins, None);
    assert_eq!(
        check_move(&world.view(), &partial, &next, &[], TIP).unwrap_err(),
        [Refusal::LeavesCoins(1)]
    );
    assert_eq!(
        check_move(&world.view(), &hasty, &next, &[], TIP).unwrap_err(),
        [Refusal::MustWait]
    );
    assert_eq!(
        check_move(
            &world.view(),
            &[whole.clone(), vec![whole[0].clone()]].concat(),
            &next,
            &[],
            TIP
        )
        .unwrap_err(),
        [Refusal::CoinTwice]
    );
    let mut late = coin(3, COIN);
    late.height = TIP + 1;
    world.coins.push(late);
    let moved = check_move(&world.view(), &whole, &next, &[], TIP).unwrap();
    assert_eq!(moved.left_behind, [late]);
    world.rules = book(None);
    world.coins.pop();
    assert!(check_move(&world.view(), &hasty, &next, &[], TIP).is_ok());
    assert_eq!(BLOCKS_PER_DAY, 3456);
}

#[test]
fn a_move_over_a_held_coin_names_what_it_replaces() {
    let mut world = World::with_rules();
    let next = next_set(&world);
    let pczts: Vec<_> = propose_move(
        &world.chain,
        &world.vault,
        next.vault(),
        &world.coins,
        &timing(Some(Delay::OneDay)),
        &mut rng(4),
    )
    .unwrap()
    .into_iter()
    .map(|one| one.pczt)
    .collect();
    let holder = live(50, &[2], ZEC, 2, &[3]);
    world.live = vec![holder.clone()];
    assert_eq!(
        check_move(&world.view(), &pczts, &next, &[], TIP).unwrap_err(),
        [Refusal::CoinHeld(holder.id)]
    );
    let moved = check_move(&world.view(), &pczts, &next, &[holder.id], TIP).unwrap();
    let mut approved = live(51, &[1, 2], 0, 1, &[1, 3]);
    approved.id = moved.payments[0].id();
    world.live = vec![approved];
    assert!(check_move(&world.view(), &pczts, &next, &[], TIP).is_ok());
}

#[test]
fn a_move_leaves_out_what_another_payment_can_take_first() {
    let mut world = World::with_rules();
    world.coins.push(coin(3, COIN));
    let next = next_set(&world);
    let moving = |coins: &[_]| -> Vec<Vec<u8>> {
        propose_move(
            &world.chain,
            &world.vault,
            next.vault(),
            coins,
            &timing(Some(Delay::OneDay)),
            &mut rng(4),
        )
        .unwrap()
        .into_iter()
        .map(|one| one.pczt)
        .collect()
    };
    let without_the_third = moving(&world.coins[..2]);
    let whole = moving(&world.coins);
    let mut waiting = live(50, &[3], ZEC, 2, &[2, 3]);
    waiting.stays_out_of_moves = true;
    let approved = live(51, &[3], ZEC, 2, &[2, 3]);
    let open = live(52, &[3], ZEC, 2, &[2]);
    let only_its_proposer = live(53, &[3], ZEC, 2, &[2]);
    let mut being_cancelled = live(54, &[3], ZEC, 2, &[2]);
    being_cancelled.stays_out_of_moves = true;
    for takes_it_first in [waiting, approved.clone(), being_cancelled] {
        world.live = vec![takes_it_first.clone()];
        let moved = check_move(&world.view(), &without_the_third, &next, &[], TIP).unwrap();
        assert_eq!(moved.left_behind, [world.coins[2]]);
        assert_eq!(
            check_move(&world.view(), &whole, &next, &[], TIP).unwrap_err(),
            [Refusal::CoinHeld(takes_it_first.id)]
        );
    }
    world.live = vec![approved.clone()];
    assert_eq!(
        check_move(&world.view(), &whole, &next, &[approved.id], TIP).unwrap_err(),
        [Refusal::CoinHeld(approved.id)]
    );
    for can_wait in [open, only_its_proposer] {
        world.live = vec![can_wait];
        assert_eq!(
            check_move(&world.view(), &without_the_third, &next, &[], TIP).unwrap_err(),
            [Refusal::LeavesCoins(1)]
        );
    }
}

#[test]
fn a_move_takes_the_largest_coins_when_there_are_too_many() {
    let mut world = World::with_rules();
    world.coins = (1..=MOST_MOVED_COINS as u8 + 3)
        .map(|number| coin(number, u64::from(number) * ZEC))
        .collect();
    let next = next_set(&world);
    let moving = |coins: &[_]| -> Vec<Vec<u8>> {
        propose_move(
            &world.chain,
            &world.vault,
            next.vault(),
            coins,
            &timing(Some(Delay::OneDay)),
            &mut rng(4),
        )
        .unwrap()
        .into_iter()
        .map(|one| one.pczt)
        .collect()
    };
    let moved = check_move(&world.view(), &moving(&world.coins), &next, &[], TIP).unwrap();
    assert_eq!(moved.left_behind, world.coins[..3]);
    let the_smallest = moving(&world.coins[..MOST_MOVED_COINS]);
    assert_eq!(
        check_move(&world.view(), &the_smallest, &next, &[], TIP).unwrap_err(),
        [Refusal::LeavesCoins(3)]
    );
}

#[test]
fn an_empty_vault_moves_nothing() {
    let mut world = World::with_rules();
    let next = next_set(&world);
    assert_eq!(
        check_move(&world.view(), &[], &next, &[], TIP).unwrap_err(),
        [Refusal::LeavesCoins(2)]
    );
    world.coins = vec![coin(1, 100)];
    let moved = check_move(&world.view(), &[], &next, &[], TIP).unwrap();
    assert!(moved.payments.is_empty());
    assert_eq!(moved.left_behind, world.coins);
}

#[test]
fn a_coin_listed_twice_cannot_even_be_built() {
    let world = World::new();
    let coins = [world.coins[0], world.coins[0]];
    let draft = honest_draft(&world, &coins, &payees(), None);
    let refused = assemble(
        configure(&world.chain, &draft).unwrap(),
        draft.fee,
        &mut rng(1),
    );
    assert!(matches!(refused, Err(PaymentError::Library { .. })));
}

#[test]
fn a_large_move_is_split_into_payments_that_each_fit() {
    let mut world = World::new();
    world.rules = book(None);
    world.coins = (1..=40).map(|number| coin(number, COIN)).collect();
    let next = next_set(&world);
    let proposals = propose_move(
        &world.chain,
        &world.vault,
        next.vault(),
        &world.coins,
        &timing(None),
        &mut rng(4),
    )
    .unwrap();
    assert!(proposals.len() >= 2);
    let mut moved: Vec<_> = proposals
        .iter()
        .flat_map(|proposal| proposal.coins.clone())
        .collect();
    moved.sort();
    moved.dedup();
    assert_eq!(moved.len(), 40);
    let pczts: Vec<_> = proposals.into_iter().map(|one| one.pczt).collect();
    let checked = check_move(&world.view(), &pczts, &next, &[], TIP).unwrap();
    assert!(checked.left_behind.is_empty());
    assert_eq!(checked.payments.len(), pczts.len());
}
