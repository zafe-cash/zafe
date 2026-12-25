use pczt::Pczt;
use transparent::builder::{PqSigner, PqSigningOutcome, PqSigningRequest};
use zcash_primitives::transaction::Transaction;

use super::support::*;
use crate::{
    approve::{check_finished, finish, read_live, Approval, ApprovalError, Finished, Tally},
    chain::Tip,
    check::{check, check_cancel, check_move, Cancels, Intent, Refusal, View},
    members::{KeysAhead, NextSet},
    payment::{propose_cancel, propose_move, propose_payment, Payee, WAITING_SEQUENCE},
    rules::{Delay, APPROVAL_BLOCKS, SEND_BLOCKS},
    spending::CoinId,
    vault::Vault,
};

fn pay(world: &World, coins: usize, payees: &[Payee], delay: Option<Delay>) -> Vec<u8> {
    propose_payment(
        &world.chain,
        &world.vault,
        &[],
        &world.coins[..coins],
        payees,
        &timing(delay),
        &mut rng(5),
    )
    .unwrap()
    .pczt
}

fn complete(world: &World, pczt: &[u8], approvals: &[Approval]) -> Result<Finished, ApprovalError> {
    let parsed = Pczt::parse(pczt).unwrap();
    let keys = (!parsed.ironwood().actions().is_empty()).then(proof_keys);
    finish(&parsed, &world.vault, approvals, keys, &mut rng(6))
}

fn read(finished: &Finished) -> Transaction {
    Transaction::read_and_validate_v7(&finished.bytes[..]).unwrap()
}

#[test]
fn two_of_three_pay_at_once() {
    let world = World::new();
    let payees = [legacy_payee(3 * ZEC), quantum_payee(2 * ZEC)];
    let pczt = pay(&world, 2, &payees, None);
    let approvals = [
        world.approve_as(3, &pczt, Intent::Pay(&payees)),
        world.approve_as(1, &pczt, Intent::Pay(&payees)),
    ];
    let finished = complete(&world, &pczt, &approvals).unwrap();
    let transaction = read(&finished);
    let bundle = transaction.transparent_bundle().unwrap();
    assert_eq!(transaction.lock_time(), 0);
    assert_eq!(bundle.pq_inputs().len(), 2);
    assert!(bundle
        .pq_inputs()
        .iter()
        .all(|input| input.sequence() == u32::MAX));
    assert_eq!(bundle.vout().len(), 1);
    assert_eq!(bundle.pq_outputs().len(), 5);
    assert_eq!(u32::from(transaction.expiry_height()), TIP + WINDOW);
    assert_eq!(finished.signers, [person(3), person(1)]);
    assert!(finished.can_be_sent(TIP));
}

#[test]
fn two_of_three_pay_after_a_wait() {
    let world = World::with_rules();
    let payees = [legacy_payee(WEEKLY + 1)];
    let pczt = pay(&world, 1, &payees, Some(Delay::OneDay));
    let approvals = [
        world.approve_as(1, &pczt, Intent::Pay(&payees)),
        world.approve_as(2, &pczt, Intent::Pay(&payees)),
    ];
    let finished = complete(&world, &pczt, &approvals).unwrap();
    let transaction = read(&finished);
    let lock_height = TIP + APPROVAL_BLOCKS + Delay::OneDay.blocks();
    assert_eq!(transaction.lock_time(), lock_height);
    assert_eq!(
        u32::from(transaction.expiry_height()),
        lock_height + SEND_BLOCKS
    );
    assert!(transaction
        .transparent_bundle()
        .unwrap()
        .pq_inputs()
        .iter()
        .all(|input| input.sequence() == WAITING_SEQUENCE));
    assert!(!finished.can_be_sent(lock_height - 1));
    assert!(finished.can_be_sent(lock_height));
    assert!(!finished.can_be_sent(lock_height + SEND_BLOCKS));
}

#[test]
fn three_of_five_pay_shielded_and_public_after_a_wait() {
    let mut world = World::with_rules();
    world.vault = vault(0, 3, &[1, 2, 3, 4, 5]);
    let payees = [
        shielded_payee(11, 30 * ZEC, "March invoice"),
        shielded_payee(12, 0, "a note with no money"),
        shielded_payee(13, 25 * ZEC, ""),
        legacy_payee(ZEC),
    ];
    let pczt = pay(&world, 1, &payees, Some(Delay::OneDay));
    let approvals: Vec<_> = [5, 2, 4, 1]
        .iter()
        .map(|number| world.approve_as(*number, &pczt, Intent::Pay(&payees)))
        .collect();
    assert_eq!(
        complete(&world, &pczt, &approvals[..2]),
        Err(ApprovalError::NotEnough {
            found: 2,
            required: 3
        })
    );
    let finished = complete(&world, &pczt, &approvals).unwrap();
    assert_eq!(finished.signers, [person(5), person(2), person(4)]);
    let transaction = read(&finished);
    let shielded = transaction.ironwood_bundle().unwrap();
    assert_eq!(shielded.actions().len(), 3);
    assert_ne!(transaction.lock_time(), 0);
    for (number, amount) in [(11, 30 * ZEC), (13, 25 * ZEC)] {
        let key = orchard::keys::SpendingKey::from_bytes([number; 32]).unwrap();
        let ivk = orchard::keys::FullViewingKey::from(&key).to_ivk(orchard::keys::Scope::External);
        let found = shielded.decrypt_outputs_with_keys(&[ivk]);
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].2.value().inner(), amount);
    }
}

#[test]
fn a_single_shielded_payee_is_padded_and_paid() {
    let world = World::new();
    let payees = [shielded_payee(11, ZEC, "hello")];
    let pczt = pay(&world, 1, &payees, None);
    let approvals = [
        world.approve_as(1, &pczt, Intent::Pay(&payees)),
        world.approve_as(2, &pczt, Intent::Pay(&payees)),
    ];
    let parsed = Pczt::parse(&pczt).unwrap();
    assert_eq!(
        finish(&parsed, &world.vault, &approvals, None, &mut rng(6)),
        Err(ApprovalError::ProofKeysNeeded)
    );
    let finished = complete(&world, &pczt, &approvals).unwrap();
    assert_eq!(
        read(&finished).ironwood_bundle().unwrap().actions().len(),
        2
    );
}

#[test]
fn a_junk_kth_approval_is_skipped() {
    let world = World::new();
    let payees = [legacy_payee(ZEC)];
    let pczt = pay(&world, 2, &payees, None);
    let first = world.approve_as(1, &pczt, Intent::Pay(&payees));
    let mut junk = world.approve_as(2, &pczt, Intent::Pay(&payees));
    junk.signatures[1][100] ^= 1;
    let third = world.approve_as(3, &pczt, Intent::Pay(&payees));
    assert_eq!(
        complete(&world, &pczt, &[first.clone(), junk.clone()]),
        Err(ApprovalError::NotEnough {
            found: 1,
            required: 2
        })
    );
    assert_eq!(
        complete(&world, &pczt, &[first.clone(), first.clone()]),
        Err(ApprovalError::NotEnough {
            found: 1,
            required: 2
        })
    );
    let finished = complete(&world, &pczt, &[first, junk, third]).unwrap();
    assert_eq!(finished.signers, [person(1), person(3)]);
}

#[test]
fn an_approval_counts_only_whole_and_for_its_payment() {
    let world = World::new();
    let payees = [legacy_payee(ZEC)];
    let pczt = pay(&world, 2, &payees, None);
    let approval = world.approve_as(1, &pczt, Intent::Pay(&payees));
    let tally = Tally::new(&Pczt::parse(&pczt).unwrap(), &world.vault).unwrap();
    assert!(tally.is_valid(&approval));

    let mut short = approval.clone();
    short.signatures.pop();
    let mut swapped = approval.clone();
    swapped.signatures.swap(0, 1);
    let mut elsewhere = approval.clone();
    elsewhere.payment = crate::TxId::from_bytes([1; 32]);
    let mut borrowed = approval.clone();
    borrowed.member = person(2);
    let mut stranger = approval.clone();
    stranger.member = person(4);
    let mut signer = seed(4).signer().unwrap();
    signer.register(
        crate::keys::origin(REGTEST, 0).unwrap(),
        crate::keys::public_key(&person(4)),
    );
    let payment = pczt::roles::signer::Signer::new(Pczt::parse(&pczt).unwrap(), REGTEST).unwrap();
    let requests: Vec<_> = (0..2)
        .map(|input| {
            PqSigningRequest::new(
                crate::keys::public_key(&person(4)),
                payment.pq_sighash(input).unwrap(),
            )
        })
        .collect();
    let PqSigningOutcome::Signed(signatures) = signer.sign(&requests).unwrap() else {
        unreachable!()
    };
    let outsider = Approval {
        payment: approval.payment,
        member: person(4),
        signatures: signatures
            .iter()
            .map(|signature| signature.as_bytes().to_vec())
            .collect(),
    };
    for wrong in [outsider, short, swapped, elsewhere, borrowed, stranger] {
        assert!(!tally.is_valid(&wrong));
    }
}

#[test]
fn approvals_round_trip_and_refuse_other_versions() {
    let world = World::new();
    let payees = [legacy_payee(ZEC)];
    let pczt = pay(&world, 2, &payees, None);
    let approval = world.approve_as(1, &pczt, Intent::Pay(&payees));
    let bytes = approval.encode();
    assert_eq!(bytes.len(), 2 + 32 + 40 + 2 * 7812);
    assert_eq!(Approval::decode(&bytes), Ok(approval));
    let mut newer = bytes.clone();
    newer[0] = 2;
    assert_eq!(Approval::decode(&newer), Err(ApprovalError::Unreadable));
    assert_eq!(
        Approval::decode(&bytes[..bytes.len() - 1]),
        Err(ApprovalError::Unreadable)
    );
}

#[test]
fn a_seed_signs_only_for_its_own_member() {
    let world = World::new();
    let payees = [legacy_payee(ZEC)];
    let pczt = pay(&world, 1, &payees, None);
    assert_eq!(
        crate::approve::approve(&world.view(), &pczt, Intent::Pay(&payees), &[], &seed(2)),
        Err(ApprovalError::OtherSeed)
    );
}

#[test]
fn a_finished_transaction_must_be_the_approved_one() {
    let world = World::new();
    let payees = [legacy_payee(ZEC)];
    let pczt = pay(&world, 1, &payees, None);
    let other = pay(&world, 2, &payees, None);
    let approvals = [
        world.approve_as(1, &pczt, Intent::Pay(&payees)),
        world.approve_as(2, &pczt, Intent::Pay(&payees)),
    ];
    let finished = complete(&world, &pczt, &approvals).unwrap();
    let check = |bytes: &[u8], pczt: &[u8]| {
        check_finished(
            bytes,
            &Pczt::parse(pczt).unwrap(),
            &world.vault,
            None,
            &mut rng(7),
        )
    };
    assert_eq!(check(&finished.bytes, &pczt), Ok(()));
    assert_eq!(
        check(&finished.bytes, &other),
        Err(ApprovalError::AnotherPayment)
    );
    let signature = approvals[0].signatures[0].as_slice();
    let start = finished
        .bytes
        .windows(64)
        .position(|window| window == &signature[..64])
        .unwrap();
    let mut spoiled = finished.bytes.clone();
    spoiled[start + 500] ^= 1;
    assert_eq!(
        check(&spoiled, &pczt),
        Err(ApprovalError::InputNotAuthorized(0))
    );
    assert_eq!(
        check(&vec![0; 300_001], &pczt),
        Err(ApprovalError::TooLarge)
    );
}

#[test]
fn a_lock_without_its_sequence_is_never_finished() {
    let world = World::with_rules();
    let payees = [legacy_payee(WEEKLY + 1)];
    let mut draft = honest_draft(&world, &world.coins[..1], &payees, Some(Delay::OneDay));
    let lock_height = draft.lock_height.take().unwrap();
    let mut open = parts(&world, &draft);
    open.lock_time = lock_height;
    let pczt = Pczt::parse(&sealed(open, &world.vault)).unwrap();
    let approvals: Vec<_> = [1u8, 2]
        .iter()
        .map(|number| sign_blindly(&pczt, &world.vault, *number))
        .collect();
    assert_eq!(
        finish(&pczt, &world.vault, &approvals, None, &mut rng(6)),
        Err(ApprovalError::WaitLost)
    );
}

fn sign_blindly(pczt: &Pczt, vault: &Vault, number: u8) -> Approval {
    let mut keyring = seed(number).signer().unwrap();
    let key = crate::keys::public_key(&person(number));
    keyring.register(crate::keys::origin(REGTEST, vault.set()).unwrap(), key);
    let mut signer = pczt::roles::signer::Signer::new(pczt.clone(), REGTEST).unwrap();
    let inputs = pczt.transparent().pq_inputs().len();
    let selections: Vec<_> = (0..inputs).map(|input| (input, key)).collect();
    signer.sign_pq_keys(&selections, &keyring).unwrap();
    Approval {
        payment: pczt.txid().unwrap(),
        member: person(number),
        signatures: signer
            .finish()
            .transparent()
            .pq_inputs()
            .iter()
            .map(|input| input.partial_signatures()[&person(number)].to_vec())
            .collect(),
    }
}

#[test]
fn a_waiting_payment_is_cancelled_with_one_of_its_coins() {
    let mut world = World::with_rules();
    let payees = [legacy_payee(60 * ZEC), legacy_payee_at(8, 60 * ZEC)];
    let pczt = pay(&world, 2, &payees, Some(Delay::OneDay));
    let approvals = [world.approve_as(2, &pczt, Intent::Pay(&payees))];
    let waiting = read_live(
        &pczt,
        &world.vault,
        &[&world.vault],
        person(1),
        &approvals,
        1,
    )
    .unwrap();
    assert!(waiting.approved_by_another());
    assert!(waiting.outflow > 120 * ZEC && waiting.outflow < 121 * ZEC);
    world.live.push(waiting.clone());
    let cancel = propose_cancel(
        &world.chain,
        &world.vault,
        &waiting.coins,
        &world.coins,
        tip(),
        WINDOW,
        &mut rng(8),
    )
    .unwrap();
    assert_eq!(cancel.coins.len(), 1);
    let checked = check(
        &world.view(),
        &cancel.pczt,
        Intent::ToOurselves,
        &[waiting.id],
    )
    .unwrap();
    assert_eq!((checked.outflow, checked.wait), (0, None));
}

#[test]
fn a_ready_cancel_only_returns_one_coin_of_its_payment() {
    let world = World::with_rules();
    let payees = [legacy_payee(60 * ZEC)];
    let pczt = pay(&world, 1, &payees, Some(Delay::OneDay));
    let payment = check(&world.view(), &pczt, Intent::Pay(&payees), &[]).unwrap();
    let blocks = payment.expiry - TIP;
    let build = |coins: &[CoinId], blocks: u32| {
        propose_cancel(
            &world.chain,
            &world.vault,
            coins,
            &world.coins,
            tip(),
            blocks,
            &mut rng(12),
        )
        .unwrap()
        .pczt
    };
    let values: Vec<u64> = payment
        .coins
        .iter()
        .filter_map(|id| world.coins.iter().find(|coin| coin.id == *id))
        .map(|coin| coin.value)
        .collect();
    let cancels = Cancels {
        coins: &payment.coins,
        values: &values,
        expiry: payment.expiry,
    };
    let refusals = |pczt: &[u8]| check_cancel(&world.view(), pczt, cancels).unwrap_err();

    let right = build(&payment.coins, blocks);
    for height in [0, TIP, payment.expiry + 10_000, u32::MAX - 1] {
        let view = View {
            tip: Tip { height, ..tip() },
            coins: &[],
            ..world.view()
        };
        check_cancel(&view, &right, cancels).unwrap();
    }
    assert_eq!(
        refusals(&build(&payment.coins, blocks - 1)),
        [Refusal::WrongExpiry]
    );
    let unrelated: Vec<CoinId> = world
        .coins
        .iter()
        .map(|coin| coin.id)
        .filter(|id| !payment.coins.contains(id))
        .collect();
    assert_eq!(
        refusals(&build(&unrelated, blocks)),
        [Refusal::UnknownCoin(0)]
    );
    let pays_someone = pay(&world, 1, &payees[..1], None);
    assert!(refusals(&pays_someone)
        .iter()
        .any(|refusal| matches!(refusal, Refusal::UnexpectedOutput(_))));
    assert!(refusals(&pczt).contains(&Refusal::MustNotWait));
}

#[test]
fn all_coins_move_to_the_next_set_and_late_ones_follow() {
    let mut world = World::with_rules();
    world.coins = (1..=40).map(|number| coin(number, COIN)).collect();
    world.coins.push(coin(41, 10_000));
    let mut ahead = KeysAhead::default();
    ahead.announce(&member(1, 0), &[member(1, 1)]).unwrap();
    ahead.announce(&member(2, 0), &[member(2, 1)]).unwrap();
    let next = NextSet::review(&world.vault, vault(1, 2, &[1, 2, 4]), &ahead, 0).unwrap();
    let proposals = propose_move(
        &world.chain,
        &world.vault,
        next.vault(),
        &world.coins,
        &timing(Some(Delay::OneDay)),
        &mut rng(9),
    )
    .unwrap();
    assert!(proposals.len() > 1);
    let pczts: Vec<_> = proposals.into_iter().map(|one| one.pczt).collect();
    let moved = check_move(&world.view(), &pczts, &next, &[], TIP).unwrap();
    assert_eq!(moved.left_behind, [coin(41, 10_000)]);
    assert!(moved.payments.iter().all(|payment| payment.wait.is_some()));

    let smallest = moved.payments.last().unwrap();
    let approvals: Vec<_> = [1u8, 2]
        .iter()
        .map(|number| sign_blindly(smallest.pczt(), &world.vault, *number))
        .collect();
    let finished = finish(
        smallest.pczt(),
        &world.vault,
        &approvals,
        None,
        &mut rng(10),
    )
    .unwrap();
    assert!(finished.bytes.len() <= 300_000);

    let late = [coin(50, ZEC)];
    let follow = propose_move(
        &world.chain,
        &world.vault,
        next.vault(),
        &late,
        &timing(None),
        &mut rng(11),
    )
    .unwrap();
    world.coins = late.to_vec();
    world.current = Some(next.vault().clone());
    let checked = check(&world.view(), &follow[0].pczt, Intent::FromOldAddress, &[]).unwrap();
    assert_eq!(checked.outflow, 0);
}

#[test]
fn a_finished_transaction_with_a_spoiled_proof_is_refused() {
    let world = World::new();
    let payees = [shielded_payee(11, ZEC, "hello")];
    let pczt = pay(&world, 1, &payees, None);
    let approvals = [
        world.approve_as(1, &pczt, Intent::Pay(&payees)),
        world.approve_as(2, &pczt, Intent::Pay(&payees)),
    ];
    let finished = complete(&world, &pczt, &approvals).unwrap();
    let transaction = read(&finished);
    let shielded = transaction.ironwood_bundle().unwrap();
    let proof = shielded.authorization().proof().as_ref();
    let start = finished
        .bytes
        .windows(64)
        .position(|window| window == &proof[..64])
        .unwrap();
    let mut spoiled = finished.bytes.clone();
    spoiled[start + proof.len() - 40] ^= 1;
    let check = |bytes: &[u8]| {
        check_finished(
            bytes,
            &Pczt::parse(&pczt).unwrap(),
            &world.vault,
            Some(proof_keys()),
            &mut rng(7),
        )
    };
    assert_eq!(check(&finished.bytes), Ok(()));
    assert_eq!(check(&spoiled), Err(ApprovalError::BadProof));
}
