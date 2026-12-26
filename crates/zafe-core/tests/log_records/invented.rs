use zafe_bonsai::spending::CoinId;

use super::*;

async fn a_server_invents_the_end_of(
    world: &mut World,
    id: TxId,
    lies: bool,
    pays_vault: bool,
) -> (Vec<u8>, Vec<[u8; 32]>) {
    let live = world.members[0]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .live
        .clone();
    let mut real = Vec::new();
    let mut invented = Vec::new();
    world
        .chain
        .set(|node| real = std::mem::take(&mut node.mempool));
    assert_eq!(real.len(), 1);
    if lies {
        let stranger = payee(1).address;
        let to = if pays_vault {
            world.address.clone()
        } else {
            stranger
        };
        for (coin, value) in live.coins.iter().zip(&live.values) {
            let fake = common::chain::spend_signed_by_strangers(*coin, &[(&to, *value - ZEC)]);
            invented.push(*common::chain::read(&fake).txid().as_ref());
            world.chain.set(|node| node.mempool.push(fake));
        }
    }
    world.chain.mine(40);
    (real.remove(0), invented)
}

fn coins_spent(bytes: &[u8]) -> Vec<([u8; 32], u32)> {
    common::chain::read(bytes)
        .transparent_bundle()
        .unwrap()
        .pq_inputs()
        .iter()
        .map(|input| (*input.prevout().hash(), input.prevout().n()))
        .collect()
}

async fn second_payment(
    name: &str,
    world: &mut World,
    first: TxId,
    real: &[u8],
    invented: &[[u8; 32]],
) -> (bool, bool) {
    let status = world.members[1].status(first).await;
    let second = world.members[0].pay(8 * ZEC).await;
    eprintln!("{name}: first is {status:?}; second proposed: {second:?}");
    let second = second.unwrap();
    let live = world.members[1]
        .state()
        .await
        .payment(&second)
        .unwrap()
        .live
        .clone();
    let coins: Vec<_> = live
        .coins
        .iter()
        .map(|coin| (coin.txid, coin.index))
        .collect();
    let clash = coins_spent(real).iter().any(|coin| coins.contains(coin));
    let uses_invented = coins.iter().any(|(txid, _)| invented.contains(txid));
    let result = world.members[1].approve(second).await;
    let waits = world.members[1].is_waiting(second).await;
    eprintln!("{name}: approved {result:?}; waits {waits}; shares a coin with the first {clash}; spends an invented coin {uses_invented}");
    result.unwrap();
    assert!(
        !uses_invented,
        "{name}: the second payment could never be mined"
    );
    (waits, clash)
}

async fn paid_again(seed: u64, name: &str, lies: bool) -> (bool, bool, bool) {
    let mut world = world(seed, None, &[20 * ZEC, 20 * ZEC]).await;
    let first = world.members[0].pay(8 * ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    let (real, invented) = a_server_invents_the_end_of(&mut world, first, lies, false).await;
    let is_over = matches!(
        world.members[1].status(first).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    );
    let (waits, clash) = second_payment(name, &mut world, first, &real, &invented).await;
    (is_over, waits, clash)
}

#[tokio::test]
async fn b1_control_without_the_lie() {
    let (is_over, _, _) = paid_again(901, "B1 control", false).await;
    assert!(!is_over);
}

#[tokio::test]
async fn b1_a_spend_without_our_signatures_never_ends_a_payment() {
    let (is_over, _, _) = paid_again(901, "B1 lie", true).await;
    assert!(
        !is_over,
        "an approved payment ended by a transaction nobody signed"
    );
}

async fn over_the_limit(seed: u64, name: &str, lies: bool, pays_vault: bool) -> (bool, bool) {
    let mut world = world(seed, Some(policy()), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
    let first = world.members[0].pay(8 * ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    assert!(!world.members[1].is_waiting(first).await);
    let (real, invented) = a_server_invents_the_end_of(&mut world, first, lies, pays_vault).await;
    second_payment(name, &mut world, first, &real, &invented).await
}

#[tokio::test]
async fn b2_control_without_the_lie() {
    let (waits, clash) = over_the_limit(902, "B2 control", false, true).await;
    assert!(waits || clash);
}

#[tokio::test]
async fn b2_a_spend_without_our_signatures_never_frees_the_limit() {
    let (waits, clash) = over_the_limit(902, "B2 lie", true, true).await;
    assert!(
        waits || clash,
        "16 of a limit of 10 can leave without a wait"
    );
}

async fn hidden_deposit(seed: u64, name: &str, lies: bool) -> (bool, bool) {
    let mut world = world(seed, Some(policy()), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
    let first = world.members[0].pay(8 * ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    let live = world.members[1]
        .state()
        .await
        .payment(&first)
        .unwrap()
        .live
        .clone();
    let mut real = Vec::new();
    world.chain.set(|node| {
        real = std::mem::take(&mut node.mempool);
        let position = node
            .mined
            .iter()
            .position(|(_, bytes)| {
                live.coins
                    .iter()
                    .any(|coin| coin.txid == *common::chain::read(bytes).txid().as_ref())
            })
            .unwrap();
        if lies {
            node.hides = vec![position];
        }
        node.later_secs = 2 * 86_400;
    });
    world.chain.mine(200);
    for member in &mut world.members {
        member.now = NOW + 2 * 86_400;
    }
    second_payment(name, &mut world, first, &real[0], &[]).await
}

#[tokio::test]
async fn a1_control_without_the_lie() {
    let (waits, clash) = hidden_deposit(903, "A1 control", false).await;
    assert!(waits || clash);
}

#[tokio::test]
async fn a1_a_payment_i_approved_counts_when_its_deposit_disappears() {
    let (waits, clash) = hidden_deposit(903, "A1 lie", true).await;
    assert!(
        waits || clash,
        "16 of a limit of 10 can leave without a wait"
    );
}

fn with_broken_scripts(bytes: &[u8], place: impl Fn(usize) -> usize) -> Vec<u8> {
    let transaction = common::chain::read(bytes);
    let mut broken = bytes.to_vec();
    for input in transaction.transparent_bundle().unwrap().pq_inputs() {
        let script = &input.script_sig().0 .0;
        let at = bytes
            .windows(script.len())
            .position(|part| part == &script[..])
            .unwrap();
        broken[at + place(script.len())] ^= 1;
    }
    let after = common::chain::read(&broken);
    assert_eq!(after.txid(), transaction.txid());
    assert_ne!(broken, bytes);
    broken
}

async fn shown_mined_with_broken_signatures(seed: u64, hides_the_deposit: bool) -> PaymentStatus {
    let mut world = world(seed, None, &[20 * ZEC, 20 * ZEC]).await;
    let first = world.members[0].pay(8 * ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    let spent = {
        let state = world.members[0].state().await;
        state.payment(&first).unwrap().live.coins.clone()
    };
    world.chain.set(|node| {
        let real = node.mempool.remove(0);
        node.mempool
            .push(with_broken_scripts(&real, |len| match hides_the_deposit {
                true => len - 20,
                false => len / 4,
            }));
        if hides_the_deposit {
            node.hides = positions_of(node, &spent);
        }
    });
    world.chain.mine(40);
    world.members[1].status(first).await
}

fn positions_of(node: &common::chain::Node, coins: &[CoinId]) -> Vec<usize> {
    let is_one = |bytes: &[u8]| {
        let id = common::chain::read(bytes).txid();
        coins.iter().any(|coin| coin.txid == *id.as_ref())
    };
    let mined = node.mined.iter().enumerate();
    mined
        .filter(|(_, (_, bytes))| is_one(bytes))
        .map(|(position, _)| position)
        .collect()
}

#[tokio::test]
async fn a_logged_payment_with_broken_signatures_isnt_mined() {
    let status = shown_mined_with_broken_signatures(904, false).await;
    assert_eq!(status, PaymentStatus::Approved);
}

#[tokio::test]
async fn a_logged_payment_with_broken_signatures_and_a_hidden_deposit_isnt_mined() {
    let status = shown_mined_with_broken_signatures(905, true).await;
    assert!(!matches!(status, PaymentStatus::Mined { .. }), "{status:?}");
}

async fn overview(member: &mut Member) -> zafe_core::overview::Overview {
    member
        .at(async |desk| zafe_core::overview::Overview::of(desk))
        .await
        .unwrap()
        .unwrap()
}

async fn lied_to(seed: u64) -> (World, TxId, Vec<u8>) {
    let mut world = world(seed, None, &[20 * ZEC, 20 * ZEC]).await;
    let first = world.members[0].pay(8 * ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    let before = overview(&mut world.members[1]).await;
    let (real, _) = a_server_invents_the_end_of(&mut world, first, true, true).await;
    let seen = overview(&mut world.members[1]).await;
    assert_eq!(seen.unproven.len(), 1);
    assert_eq!(seen.unproven[0].claims, 20 * ZEC);
    assert_eq!((seen.unapproved, seen.received.len()), (Vec::new(), 2));
    assert_eq!(seen.balance, before.balance);
    assert_eq!(seen.address_left, None);
    (world, first, real)
}

fn tells_the_truth(node: &mut common::chain::Node, invented: usize) {
    node.mined.remove(invented);
}

#[tokio::test]
async fn an_invention_goes_away_once_the_server_tells_the_truth() {
    for deep in [false, true] {
        let (mut world, first, real) = lied_to(906).await;
        if deep {
            world.chain.mine(500);
            assert_eq!(overview(&mut world.members[1]).await.unproven.len(), 1);
        }
        world.chain.set(|node| {
            tells_the_truth(node, 2);
            node.mempool.push(real);
        });
        world.chain.mine(1);
        let seen = overview(&mut world.members[1]).await;
        assert_eq!((seen.unproven.len(), seen.unapproved.len()), (0, 0));
        let status = world.members[1].status(first).await;
        assert!(matches!(status, PaymentStatus::Mined { .. }), "{status:?}");
    }
}

#[tokio::test]
async fn an_invention_goes_away_with_the_server_that_told_it() {
    let (mut world, first, _) = lied_to(907).await;
    world.chain.mine(500);
    assert_eq!(overview(&mut world.members[1]).await.unproven.len(), 1);
    let honest = chain_like(&world.chain);
    honest.set(|node| tells_the_truth(node, 2));
    world.members[1].chain = honest;
    assert_eq!(overview(&mut world.members[1]).await.unproven, []);
    let status = world.members[1].status(first).await;
    assert_eq!(status, PaymentStatus::Approved);
}
