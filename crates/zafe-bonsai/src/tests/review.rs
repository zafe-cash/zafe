use pczt::{roles::signer::Signer, Pczt};
use sapling::prover::mock::{MockOutputProver, MockSpendProver};
use transparent::builder::{NoPqKeys, TransparentSigningSet};
use zcash_keys::keys::transparent::pq::receiver_output;
use zcash_primitives::transaction::{
    builder::{BuildConfig, Builder, V7CoinbaseConfig},
    fees::zip317::FeeRule,
    zip248::CoinbaseBundle,
    TxVersion,
};
use zcash_protocol::{consensus::BlockHeight, value::Zatoshis};

use super::{refusals::large, support::*};
use crate::{
    approve::{approve, finish, read_live, Approval, ApprovalError, Finished},
    chain::{Line, Tip, BLOCKS_PER_DAY, PACE_BLOCKS},
    check::{check_cancel, check_move, Cancels, Intent, Refusal},
    history::{read_history, Mined},
    keys::{origin, public_key},
    members::{sign_keys_ahead, KeysAhead, NextSet},
    payment::{
        paid_as, propose_cancel, propose_payment, propose_transfer, split_change, PaidAs, Payee,
        PaymentError, Timing,
    },
    rules::{Delay, Rules, APPROVAL_BLOCKS},
    vault::Vault,
};

fn blindly(pczt: &Pczt, vault: &Vault, number: u8) -> Approval {
    let mut keyring = seed(number).signer().unwrap();
    let key = public_key(&member(number, vault.set()).public_key);
    keyring.register(origin(REGTEST, vault.set()).unwrap(), key);
    let mut signer = Signer::new(pczt.clone(), REGTEST).unwrap();
    let selections: Vec<_> = (0..pczt.transparent().pq_inputs().len())
        .map(|input| (input, key))
        .collect();
    signer.sign_pq_keys(&selections, &keyring).unwrap();
    Approval {
        payment: pczt.txid().unwrap(),
        member: *key.as_bytes(),
        signatures: signer
            .finish()
            .transparent()
            .pq_inputs()
            .iter()
            .map(|input| input.partial_signatures()[key.as_bytes()].to_vec())
            .collect(),
    }
}

fn finished_by(world: &World, bytes: &[u8], who: &[u8]) -> Result<Finished, ApprovalError> {
    let pczt = Pczt::parse(bytes).unwrap();
    let approvals: Vec<_> = who
        .iter()
        .map(|number| blindly(&pczt, &world.vault, *number))
        .collect();
    let keys = (!pczt.ironwood().actions().is_empty()).then(proof_keys);
    finish(&pczt, &world.vault, &approvals, keys, &mut rng(6))
}

#[test]
fn a_wrong_binding_key_is_refused_because_nobody_could_finish_it() {
    let world = World::new();
    let payees = [shielded_payee(11, 3 * ZEC, "hello")];
    let mut bytes = forge(
        &world,
        &honest_draft(&world, &world.coins[..1], &payees, None),
    );
    let key = bytes.len() - 32;
    bytes[key..].fill(0);
    bytes[key] = 1;
    assert_eq!(
        world.refusals(&bytes, &payees),
        [Refusal::WrongShieldedBalance]
    );
    assert!(finished_by(&world, &bytes, &[1, 2]).is_err());
}

#[test]
fn a_payment_is_checked_again_when_it_is_signed() {
    let mut world = World::with_rules();
    let payees = [legacy_payee(WEEKLY)];
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins[..1], &payees, Some(Delay::OneDay)),
    );
    let sign = |world: &World| approve(&world.view(), &bytes, Intent::Pay(&payees), &[], &seed(1));
    assert!(sign(&world).is_ok());
    world.tip.height = TIP + 2 * BLOCKS_PER_DAY;
    assert_eq!(
        sign(&world),
        Err(ApprovalError::Refused(vec![Refusal::TooLateToSign]))
    );
}

#[test]
fn an_old_address_of_the_vault_is_never_a_payee() {
    let mut world = World::with_rules();
    let old = vault(0, 2, &[1, 2, 3]);
    world.vault = vault(1, 2, &[1, 2, 4]);
    world.me = member(1, 1);
    let payees = [Payee {
        address: old.address(),
        amount: WEEKLY - ZEC,
        memo: None,
    }];
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins[..1], &payees, None),
    );
    world.past = vec![old];
    let refusal = PaymentError::PaysTheVault(0);
    assert_eq!(
        world.refusals(&bytes, &payees),
        [Refusal::BadPayee(refusal.clone())]
    );
    let proposed = propose_payment(
        &world.chain,
        &world.vault,
        &world.past,
        &world.coins[..1],
        &payees,
        &timing(None),
        &mut rng(1),
    );
    assert_eq!(proposed.unwrap_err(), refusal);
}

#[test]
fn a_loosening_finished_late_still_leaves_every_phone_the_full_delay() {
    let world = World::with_rules();
    let change = world.rules.propose(None, TIP, TIP).unwrap();
    let honest = change.sign(&world.vault, &seed(1)).unwrap();
    let late = Tip {
        height: TIP + 60 * BLOCKS_PER_DAY,
        time_secs: NOW,
    };
    assert!(world
        .rules
        .may_sign(&change, late, late.height, NOW)
        .is_err());
    let dishonest = change.sign(&world.vault, &seed(3)).unwrap();
    let signed = [honest, dishonest];
    let book = world.rules.accept(&change, &world.vault, &signed).unwrap();
    let seen_late = book.as_seen(|_| late.height);
    let last = late.height + BLOCKS_PER_DAY - 1;
    assert_eq!(seen_late.in_force(late.height), Some(rules()));
    assert_eq!(seen_late.in_force(last), Some(rules()));
    assert_eq!(seen_late.in_force(last + 1), None);
    let seen_in_time = book.as_seen(|_| TIP + 5);
    assert_eq!(
        seen_in_time.in_force(TIP + 2 * BLOCKS_PER_DAY - 1),
        Some(rules())
    );
    assert_eq!(seen_in_time.in_force(TIP + 2 * BLOCKS_PER_DAY), None);
}

#[test]
fn a_change_that_became_a_loosening_meanwhile_waits_too() {
    let world = World::with_rules();
    let tighter = Rules {
        limit: ZEC,
        delay: Delay::OneDay,
        ..rules()
    };
    let strict_delay = Rules {
        delay: Delay::SevenDays,
        ..rules()
    };
    let start = book(Some(strict_delay));
    let mixed = start.propose(Some(tighter), TIP, TIP).unwrap();
    let sign = |change: &crate::rules::PolicyChange| {
        [1, 2].map(|number| change.sign(&world.vault, &seed(number)).unwrap())
    };
    let scheduled = start.accept(&mixed, &world.vault, &sign(&mixed)).unwrap();
    let back = scheduled.propose(Some(strict_delay), TIP, TIP).unwrap();
    let returned = scheduled.accept(&back, &world.vault, &sign(&back)).unwrap();
    let first = mixed.hash();
    let late = TIP + 30 * BLOCKS_PER_DAY;
    let seen = returned.as_seen(|hash| if *hash == first { TIP } else { late });
    assert_eq!(seen.in_force(late), Some(tighter));
    assert_eq!(seen.in_force(late + BLOCKS_PER_DAY), Some(strict_delay));
}

#[test]
fn a_payment_from_coins_that_dont_exist_counts_for_nothing() {
    let mut world = World::with_rules();
    world.vault = vault(0, 3, &[1, 2, 3, 4, 5]);
    let payees = [legacy_payee(WEEKLY)];
    let count = |world: &mut World, value: u64, expiry: u32| {
        let coins = [coin(99, value)];
        let mut draft = honest_draft(world, &coins, &payees, None);
        draft.targets[0].amount = value - 60 * ZEC;
        draft.home_values = split_change(value - draft.targets[0].amount - draft.fee, 4);
        draft.expiry = expiry;
        let bytes = forge(world, &draft);
        let approval = [blindly(&Pczt::parse(&bytes).unwrap(), &world.vault, 4)];
        let live = read_live(
            &bytes,
            &world.vault,
            &[&world.vault],
            person(5),
            &approval,
            1,
        )
        .unwrap();
        assert!(live.approved_by_another());
        world.live = vec![live];
        let small = [legacy_payee(ZEC)];
        let pczt = forge(world, &honest_draft(world, &world.coins[..1], &small, None));
        world.check(&pczt, &small).unwrap().period_total
    };
    let alone = count(&mut world, 20_000_000 * ZEC, TIP + WINDOW);
    assert!(alone < 2 * ZEC);
    assert_eq!(count(&mut world, COIN, 499_999_999), alone);
    assert!(count(&mut world, COIN, TIP + WINDOW) > alone + 40 * ZEC);
}

#[test]
fn a_move_never_leaves_a_coin_this_phone_knew_about() {
    let mut world = World::new();
    world.coins[1].height = TIP - 6 * BLOCKS_PER_DAY;
    let mut ahead = KeysAhead::default();
    ahead.announce(&member(1, 0), &[member(1, 1)]).unwrap();
    ahead.announce(&member(2, 0), &[member(2, 1)]).unwrap();
    let next = NextSet::review(&world.vault, vault(1, 2, &[1, 2, 4]), &ahead, 0).unwrap();
    let short = Timing {
        tip: tip(),
        window: 2000,
        delay: None,
    };
    let one = propose_transfer(
        &world.chain,
        &world.vault,
        next.vault(),
        &world.coins[..1],
        &short,
        &mut rng(4),
    )
    .unwrap();
    let pczts = [one.pczt];
    assert_eq!(
        check_move(&world.view(), &pczts, &next, &[], TIP).unwrap_err(),
        [Refusal::LeavesCoins(world.coins.len() - 1)]
    );
    world.coins.truncate(2);
    world.coins[1].height = TIP + 1;
    assert!(check_move(&world.view(), &pczts, &next, &[], TIP).is_ok());
}

#[test]
fn a_leaving_member_cant_block_the_person_who_replaces_them() {
    let current = vault(0, 2, &[1, 2, 3]);
    let mut ahead = KeysAhead::default();
    for number in [1u8, 2, 3] {
        ahead
            .announce(&member(number, 0), &[member(number, 1)])
            .unwrap();
    }
    let mut copy = member(4, 1);
    copy.seed_fingerprint = member(3, 0).seed_fingerprint;
    copy.set = 7_000;
    let id = [8; 32];
    let signed = sign_keys_ahead(&seed(3), REGTEST, 0, &id, &[copy]).unwrap();
    ahead.top_up(&id, &member(3, 0), &[copy], &signed).unwrap();
    assert!(NextSet::review(&current, vault(1, 2, &[1, 2, 4]), &ahead, 0).is_ok());
}

#[test]
fn padding_already_used_elsewhere_is_refused() {
    let mut world = World::new();
    let payees = [shielded_payee(11, 3 * ZEC, "hello")];
    let make = |position: usize| {
        forge(
            &world,
            &honest_draft(&world, &[world.coins[position]], &payees, None),
        )
    };
    let (one, two) = (make(0), make(1));
    let live = |bytes: &[u8], approver| {
        let approval = [blindly(
            &Pczt::parse(bytes).unwrap(),
            &world.vault,
            approver,
        )];
        read_live(
            bytes,
            &world.vault,
            &[&world.vault],
            person(1),
            &approval,
            1,
        )
        .unwrap()
    };
    let (proposed, approved) = (live(&one, 1), live(&one, 2));
    let reused = [Refusal::ReusedPadding(0), Refusal::ReusedPadding(1)];
    world.me = member(3, 0);
    world.live = vec![proposed];
    assert_eq!(world.refusals(&two, &payees), []);
    world.live = vec![approved.clone()];
    assert_eq!(world.refusals(&two, &payees), reused);
    assert_eq!(world.refusals(&one, &payees), []);
    world.live.clear();
    world.nullifiers = approved.nullifiers;
    assert_eq!(world.refusals(&two, &payees), reused);
}

#[test]
fn a_payment_to_a_sapling_address_says_it_is_public() {
    let world = World::new();
    let params = network(2);
    let sapling =
        zcash_keys::keys::UnifiedSpendingKey::from_seed(&params, &[3; 32], zip32::AccountId::ZERO)
            .unwrap()
            .to_unified_full_viewing_key()
            .sapling()
            .unwrap()
            .default_address()
            .1;
    let public = transparent::address::TransparentAddress::PublicKeyHash([7; 20]);
    let mixed = zcash_keys::address::UnifiedAddress::from_receivers(
        None,
        Some(sapling),
        Some(public),
        None,
        None,
    )
    .unwrap()
    .encode(&params);
    let payees = [Payee {
        address: mixed,
        amount: ZEC,
        memo: None,
    }];
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins[..1], &payees, None),
    );
    assert_eq!(
        world.check(&bytes, &payees).unwrap().paid_as,
        [PaidAs::PublicThoughShielded]
    );
    let kind = |payee: Payee| paid_as(&params, &payee.address);
    assert_eq!(kind(legacy_payee(ZEC)), Some(PaidAs::Public));
    assert_eq!(kind(quantum_payee(ZEC)), Some(PaidAs::Public));
    assert_eq!(kind(shielded_payee(11, ZEC, "")), Some(PaidAs::Shielded));
}

#[test]
fn an_empty_sapling_part_with_leftovers_is_refused() {
    let world = World::new();
    let payees = [legacy_payee(ZEC)];
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins[..1], &payees, None),
    );
    let mut other = bytes[..bytes.len() - 36].to_vec();
    other.push(1);
    other.extend([0; 35]);
    assert!(finished_by(&world, &bytes, &[1, 2]).is_ok());
    assert!(finished_by(&world, &other, &[1, 2]).is_err());
    assert_eq!(world.refusals(&bytes, &payees), []);
    assert_eq!(world.refusals(&other, &payees), [Refusal::ForeignPool]);
}

fn mining_reward(world: &World, amount: u64) -> Mined {
    let height = BlockHeight::from_u32(TIP - 50);
    let amount = Zatoshis::const_from_u64(amount);
    let bundle = CoinbaseBundle::from_parts(height, amount, Vec::new(), Vec::new(), None).unwrap();
    let mut builder = Builder::new(
        network(2),
        height,
        BuildConfig::V7Coinbase(V7CoinbaseConfig::new(bundle, Zatoshis::ZERO)),
    )
    .with_expiry_height(height);
    builder
        .propose_version::<std::convert::Infallible>(TxVersion::V7)
        .unwrap();
    builder.add_transparent_pq_output(receiver_output(&world.vault.receiver(), amount));
    let built = builder
        .build(
            &TransparentSigningSet::new(),
            &NoPqKeys,
            &[],
            &[],
            rng(1),
            &MockSpendProver,
            &MockOutputProver,
            &FeeRule::standard(),
        )
        .unwrap();
    let mut bytes = Vec::new();
    built.transaction().write(&mut bytes).unwrap();
    Mined {
        height: TIP - 50,
        bytes,
    }
}

#[test]
fn a_mining_reward_is_never_offered_as_a_coin() {
    let world = World::new();
    let history = read_history(&[&world.vault], &[mining_reward(&world, ZEC)]).unwrap();
    assert_eq!(history.coins, []);
    assert_eq!(history.mining_rewards.len(), 1);
    assert_eq!(history.mining_rewards[0].1.value, ZEC);
    assert_eq!(history.movements[0].received, ZEC);
}

#[test]
fn the_line_a_height_is_held_against_never_adds_up_its_slack() {
    let day = 24 * 3600;
    let line = Line {
        height: TIP,
        at_secs: NOW,
    };
    assert_eq!(line.highest(NOW), TIP + PACE_BLOCKS);
    assert_eq!(line.lowest(NOW), TIP - PACE_BLOCKS);
    let within_the_day = (0..1000).fold(line, |line, minute| {
        line.follow(line.highest(NOW + minute * 60), NOW + minute * 60)
    });
    assert_eq!(within_the_day, line);
    let pushed = (1..=100).fold(line, |line, days| {
        let now = NOW + days * day;
        line.follow(line.highest(now), now)
    });
    let hundred_days = 100 * BLOCKS_PER_DAY;
    assert!(pushed.height <= TIP + hundred_days + hundred_days * 3 / 100);
    let held_back = (1..=100).fold(line, |line, days| line.follow(TIP, NOW + days * day));
    assert!(held_back.height >= TIP + hundred_days - hundred_days * 3 / 100 - 100);
}

#[test]
fn the_line_follows_an_honest_chain_that_is_a_little_slow_or_fast() {
    for per_mille in [980, 995, 1000, 1005, 1020] {
        let mut line = Line {
            height: TIP,
            at_secs: NOW,
        };
        for day in 1..=1000u32 {
            let now = NOW + u64::from(day) * 24 * 3600;
            let height =
                TIP + u32::try_from(u64::from(day * BLOCKS_PER_DAY) * per_mille / 1000).unwrap();
            assert!((line.lowest(now)..=line.highest(now)).contains(&height));
            line = line.follow(height, now);
            assert_eq!(line.height, height);
        }
    }
}

#[test]
fn a_wait_is_measured_from_where_the_chain_must_be_by_now() {
    let mut world = World::with_rules();
    let bytes = forge(
        &world,
        &honest_draft(&world, &world.coins, &large(), Some(Delay::OneDay)),
    );
    world.wait_from = Some(TIP + APPROVAL_BLOCKS + 1);
    assert_eq!(world.refusals(&bytes, &large()), [Refusal::TooLateToSign]);
}

#[test]
fn a_cancel_is_signed_whatever_the_clock_says() {
    let mut world = World::with_rules();
    let coins: Vec<_> = world.coins.iter().map(|coin| coin.id).collect();
    let cancel = propose_cancel(
        &world.chain,
        &world.vault,
        &coins,
        &world.coins,
        world.tip,
        WINDOW,
        &mut rng(9),
    )
    .unwrap();
    let values: Vec<_> = world.coins.iter().map(|coin| coin.value).collect();
    let cancels = Cancels {
        coins: &coins,
        values: &values,
        expiry: TIP + WINDOW,
    };
    for now in [0, NOW, NOW + 400 * 24 * 3600] {
        world.now_secs = now;
        assert!(check_cancel(&world.view(), &cancel.pczt, cancels).is_ok());
    }
}
