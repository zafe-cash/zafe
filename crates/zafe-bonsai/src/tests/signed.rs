use zcash_primitives::transaction::Transaction;

use super::support::*;
use crate::{
    approve::finish,
    check::Intent,
    history::{
        add_up, read_entries, read_history, Entry, History, HistoryError, KnownCoins, Mined,
        Unproven,
    },
    payment::{propose_payment, Coin, Payee},
    signed::NotProven,
};

fn paid(world: &World, coins: &[Coin], payees: &[Payee], height: u32) -> Mined {
    let proposal = propose_payment(
        &world.chain,
        &world.vault,
        &[],
        coins,
        payees,
        &timing(None),
        &mut rng(5),
    )
    .unwrap();
    let approvals = [1, 2].map(|who| world.approve_as(who, &proposal.pczt, Intent::Pay(payees)));
    let pczt = pczt::Pczt::parse(&proposal.pczt).unwrap();
    let finished = finish(
        &pczt,
        &world.vault,
        &approvals,
        Some(proof_keys()),
        &mut rng(6),
    );
    Mined {
        height,
        bytes: finished.unwrap().bytes,
    }
}

fn funded(amounts: &[u64]) -> (World, Vec<Mined>) {
    let mut world = World::new();
    let mut other = World::new();
    other.vault = vault(0, 2, &[1, 2, 5]);
    let payees: Vec<Payee> = amounts
        .iter()
        .map(|amount| Payee {
            address: world.vault.address(),
            amount: *amount,
            memo: None,
        })
        .collect();
    let funding: Vec<Mined> = payees
        .iter()
        .zip(&other.coins)
        .map(|(payee, coin)| paid(&other, &[*coin], std::slice::from_ref(payee), TIP - 10))
        .collect();
    world.coins = read(&world, &funding).coins_of(0);
    assert_eq!(world.coins.len(), amounts.len());
    (world, funding)
}

fn read(world: &World, mined: &[Mined]) -> History {
    read_history(&[&world.vault], mined).unwrap()
}

fn transaction(mined: &Mined) -> Transaction {
    Transaction::read_and_validate_v7(&mined.bytes[..]).unwrap()
}

#[derive(Clone, Copy)]
enum Broken {
    Signature,
    Script,
}

fn broken(mined: &Mined, input: usize, what: Broken) -> Mined {
    let before = transaction(mined);
    let script = &before.transparent_bundle().unwrap().pq_inputs()[input]
        .script_sig()
        .0
         .0;
    let start = mined
        .bytes
        .windows(script.len())
        .position(|part| part == &script[..])
        .unwrap();
    let mut other = mined.clone();
    let place = match what {
        Broken::Signature => script.len() / 4,
        Broken::Script => script.len() - 20,
    };
    other.bytes[start + place] ^= 1;
    assert_eq!(transaction(&other).txid(), before.txid());
    other
}

fn why(history: &History) -> Vec<NotProven> {
    history.unproven.iter().map(|one| one.why).collect()
}

fn says_nothing_was_spent(history: &History, world: &World, spend: &Mined) {
    let id = transaction(spend).txid();
    let coins: Vec<_> = world.coins.iter().map(|coin| coin.id).collect();
    assert_eq!(history.coins_of(0), world.coins);
    assert_eq!(history.received.len(), world.coins.len());
    assert_eq!(history.left(WINDOW), []);
    assert_eq!(history.mined_at(&id), None);
    assert_eq!(
        history.spender_of(&zcash_protocol::TxId::from_bytes([0; 32]), &coins),
        None
    );
    assert!(history.nullifiers().is_empty() && history.set_aside.is_empty());
    assert!(history.movements.iter().all(|one| one.spends.is_empty()));
}

#[test]
fn a_spend_counts_only_with_the_signatures_of_the_vault() {
    let (world, mut shown) = funded(&[90 * ZEC]);
    let payees = [legacy_payee(ZEC), shielded_payee(11, ZEC, "hello")];
    let real = paid(&world, &world.coins, &payees, TIP);
    for what in [Broken::Signature, Broken::Script] {
        let invented = broken(&real, 0, what);
        let history = read(&world, &[shown.clone(), vec![invented.clone()]].concat());
        assert_eq!(
            history.unproven,
            [Unproven {
                id: transaction(&real).txid(),
                height: TIP,
                why: NotProven::NotSigned,
                claims: 90 * ZEC,
            }]
        );
        says_nothing_was_spent(&history, &world, &invented);
    }
    shown.push(real.clone());
    let history = read(&world, &shown);
    assert_eq!(history.unproven, []);
    assert_eq!(history.mined_at(&transaction(&real).txid()), Some(TIP));
    assert!(history.left(WINDOW)[0].amount > 2 * ZEC);
    assert!(!history.nullifiers().is_empty());
}

#[test]
fn every_input_has_to_be_signed() {
    let (world, shown) = funded(&[5 * ZEC, 6 * ZEC]);
    let real = paid(&world, &world.coins, &[legacy_payee(10 * ZEC)], TIP);
    assert_eq!(
        transaction(&real)
            .transparent_bundle()
            .unwrap()
            .pq_inputs()
            .len(),
        2
    );
    for input in 0..2 {
        let invented = broken(&real, input, Broken::Signature);
        let history = read(&world, &[shown.clone(), vec![invented.clone()]].concat());
        assert_eq!(why(&history), [NotProven::NotSigned]);
        says_nothing_was_spent(&history, &world, &invented);
    }
}

#[test]
fn a_spend_beside_a_coin_nobody_knows_cant_be_judged() {
    let (world, shown) = funded(&[5 * ZEC, 6 * ZEC]);
    let real = paid(&world, &world.coins, &[legacy_payee(10 * ZEC)], TIP);
    let hidden = transaction(&shown[1]).txid();
    let input = transaction(&real)
        .transparent_bundle()
        .unwrap()
        .pq_inputs()
        .iter()
        .position(|input| input.prevout().hash() == hidden.as_ref())
        .unwrap();
    let one = std::slice::from_ref(&shown[0]);
    assert_eq!(
        read_history(
            &[&world.vault],
            &[one, std::slice::from_ref(&real)].concat()
        ),
        Err(HistoryError::HiddenCoin(transaction(&real).txid()))
    );
    let mixed = broken(&real, input, Broken::Script);
    let history = read(&world, &[one, &[mixed]].concat());
    assert_eq!(why(&history), [NotProven::CantTell]);
    assert_eq!(history.unproven[0].claims, 5 * ZEC);
    assert_eq!(history.coins_of(0).len(), 1);
}

#[test]
fn with_its_coins_hidden_a_payment_isnt_mined_by_its_change_alone() {
    let (world, _) = funded(&[90 * ZEC]);
    let real = paid(&world, &world.coins, &[legacy_payee(ZEC)], TIP);
    let history = read(&world, &[broken(&real, 0, Broken::Script)]);
    assert_eq!(history.mined_at(&transaction(&real).txid()), None);
}

#[test]
fn an_invention_beside_the_truth_changes_nothing() {
    let (world, shown) = funded(&[90 * ZEC]);
    let real = paid(&world, &world.coins, &[legacy_payee(ZEC)], TIP);
    let truth = read(&world, &[shown.clone(), vec![real.clone()]].concat());
    let same = broken(&real, 0, Broken::Signature);
    let earlier = Mined {
        height: TIP - 5,
        ..same.clone()
    };
    let other = paid(&world, &world.coins, &[legacy_payee(2 * ZEC)], TIP);
    let other = broken(&other, 0, Broken::Signature);
    for (lie, told) in [(same, 0), (earlier, 0), (other, 1)] {
        for lies in [vec![lie.clone(), real.clone()], vec![real.clone(), lie]] {
            let mut history = read(&world, &[shown.clone(), lies].concat());
            assert_eq!(history.unproven.len(), told);
            history.unproven.clear();
            assert_eq!(history, truth);
        }
    }
}

#[test]
fn what_an_invention_pays_isnt_a_coin_and_its_children_wait_for_it() {
    let (world, shown) = funded(&[90 * ZEC]);
    let parent = paid(&world, &world.coins, &[legacy_payee(ZEC)], TIP);
    let both = [shown.clone(), vec![parent.clone()]].concat();
    let mut later = World::new();
    later.coins = read(&world, &both).coins_of(0);
    let child = paid(&later, &later.coins[..1], &[legacy_payee(ZEC)], TIP + 1);
    let invented = broken(&parent, 0, Broken::Signature);
    let lie = [shown.clone(), vec![child.clone(), invented.clone()]].concat();
    let history = read(&world, &lie);
    assert_eq!(why(&history), [NotProven::NotSigned, NotProven::CantTell]);
    says_nothing_was_spent(&history, &world, &invented);

    let known = read_entries(&[&world.vault], &mut KnownCoins::default(), &lie);
    let keeps = |entry: &&Entry| entry.height() != TIP;
    let kept: Vec<Entry> = known.iter().filter(keeps).cloned().collect();
    let again = read_entries(
        &[&world.vault],
        &mut KnownCoins::of(&kept),
        std::slice::from_ref(&parent),
    );
    let told = add_up(&[kept, again].concat()).unwrap();
    let truth = read(&world, &[both, vec![child]].concat());
    assert_eq!(told, truth);
}

#[test]
fn a_kept_proof_only_fits_the_coins_it_was_made_for() {
    let (world, shown) = funded(&[90 * ZEC]);
    let real = paid(&world, &world.coins, &[legacy_payee(ZEC)], TIP);
    let other = vault(0, 2, &[2, 3, 4]);
    let mined = [shown, vec![real]].concat();
    let ours = read_entries(&[&world.vault], &mut KnownCoins::default(), &mined);
    let moved = read_entries(&[&other, &world.vault], &mut KnownCoins::default(), &mined);
    assert_eq!(add_up(&ours).unwrap().unproven, []);
    let mixed = [moved[0].clone(), ours[1].clone()];
    let history = add_up(&mixed).unwrap();
    assert_eq!(why(&history), [NotProven::CantTell]);
}
