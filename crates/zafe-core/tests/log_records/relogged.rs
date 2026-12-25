use super::*;
use zafe_bonsai::{
    approve::Approval,
    payment::{propose_cancel, propose_payment, Coin, Payee},
    rules::SEND_BLOCKS,
};

const ATTACKER: usize = 0;
const BLOCKS_AHEAD: u32 = 6;

pub(super) async fn rival_vault(world: &mut World, seed: u64) -> ([u8; 32], Vault) {
    let others = [world.members[1].pk(), world.members[2].pk()];
    let change = world.members[ATTACKER]
        .propose(&others, 1, 2)
        .await
        .unwrap();
    let invite = world.members[ATTACKER].invite(change).await;
    let puppet = Newcomer::new(&world.relay, &invite, seed);
    world.compare(change, &[ATTACKER], &puppet).await;
    world.admit(ATTACKER, &puppet).await;
    let state = world.members[ATTACKER].state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    (change, formed.next.vault().clone())
}

pub(super) struct Planted {
    pub(super) id: TxId,
    pub(super) pczt: Vec<u8>,
    pub(super) amount: u64,
    pub(super) expiry: u32,
}

pub(super) async fn pay_everything_to(
    member: &mut Member,
    to: &Vault,
    coins: &[Coin],
    delay: Option<Delay>,
) -> Planted {
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let timing = Timing {
        tip: bench.tip,
        window: 7 * DAY,
        delay,
    };
    let whole =
        propose_transfer(&bench.chain, &bench.vault, to, coins, &timing, &mut zrng()).unwrap();
    let total: u64 = coins.iter().map(|coin| coin.value).sum();
    let amount = total - whole.fee;
    let proposal = propose_payment(
        &bench.chain,
        &bench.vault,
        &[],
        coins,
        &[Payee {
            address: to.address(),
            amount,
            memo: None,
        }],
        &timing,
        &mut zrng(),
    )
    .unwrap();
    let cancel = delay.map(|_| {
        propose_cancel(
            &bench.chain,
            &bench.vault,
            &proposal.coins,
            &bench.coins,
            bench.tip,
            proposal.expiry - bench.tip.height,
            &mut zrng(),
        )
        .unwrap()
        .pczt
    });
    let event = VaultEvent::Payment {
        pczt: proposal.pczt.clone(),
        purpose: Purpose::Pay(vec![PayeeTerms {
            address: to.address(),
            amount,
            memo: Vec::new(),
        }]),
        replaces: Vec::new(),
        cancel,
        at: NOW,
    };
    member.log(&event).await.unwrap();
    Planted {
        id: proposal.id,
        pczt: proposal.pczt,
        amount,
        expiry: proposal.expiry,
    }
}

pub(super) async fn their_signature(
    member: &mut Member,
    to: &Vault,
    payment: &Planted,
) -> Approval {
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    zafe_bonsai::approve::approve(
        &bench.view(),
        &payment.pczt,
        zafe_bonsai::check::Intent::Pay(&[Payee {
            address: to.address(),
            amount: payment.amount,
            memo: None,
        }]),
        &[],
        &member_seed(&member.id),
    )
    .unwrap()
}

pub(super) async fn log_it_again_as_a_move(
    member: &mut Member,
    change: [u8; 32],
    payment: &Planted,
) -> bool {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let own = their_signature(member, formed.next.vault(), payment).await;
    let statement = zafe_bonsai::members::sign_members(
        &member_seed(&member.id),
        &state.vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[payment.id],
    )
    .unwrap();
    let event = VaultEvent::ChangeMove {
        change,
        pczts: vec![payment.pczt.clone()],
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: vec![own.encode()],
        },
        at: NOW,
    };
    member.log(&event).await.is_ok()
}

async fn waiting_payment_and_one_cancel(seed: u64, is_relogged: bool) -> (String, PaymentStatus) {
    let mut world = world((2, 3), seed, Some(policy()), &[30 * ZEC]).await;
    let (change, theirs) = rival_vault(&mut world, seed + 1000).await;
    let coins = world.members[ATTACKER]
        .at(async |desk| desk.coins_now())
        .await
        .unwrap();
    let payment = pay_everything_to(
        &mut world.members[ATTACKER],
        &theirs,
        &coins,
        Some(Delay::OneDay),
    )
    .await;
    world.members[ATTACKER].approve(payment.id).await.unwrap();
    world.members[1].approve(payment.id).await.unwrap();
    let shown = world.members[2].payment(payment.id).await;
    assert!(matches!(shown, PaymentStatus::Waiting { .. }), "{shown:?}");
    if is_relogged {
        assert!(log_it_again_as_a_move(&mut world.members[ATTACKER], change, &payment).await);
    }
    let mut taps = Vec::new();
    for who in [2, 1] {
        let tapped = world.members[who]
            .at(async |desk| desk.cancel(&payment.id, &mut rng()).await)
            .await
            .unwrap();
        taps.push(format!("{tapped:?}"));
    }
    for member in &mut world.members[1..] {
        member.sync().await;
    }
    world.chain.mine_to(payment.expiry - SEND_BLOCKS);
    for member in &mut world.members[1..] {
        member.sync().await;
    }
    let state = world.members[1].state().await;
    let known = state.payment(&payment.id).unwrap();
    println!(
        "taps {taps:?}; now logged as {:?} with {} approvals, a cancel ready: {}",
        known.purpose,
        known.approvals.len(),
        known.cancel.is_some()
    );
    world.chain.mine(1);
    (
        format!("{taps:?}"),
        world.members[2].payment(payment.id).await,
    )
}

#[tokio::test]
async fn control_one_member_cancels_a_payment_to_a_rival_vault() {
    let (taps, end) = waiting_payment_and_one_cancel(8001, false).await;
    assert!(
        !matches!(end, PaymentStatus::Mined { .. }),
        "{taps} {end:?}"
    );
}

#[tokio::test]
async fn a_waiting_payment_logged_again_as_a_move_can_still_be_cancelled() {
    let (taps, end) = waiting_payment_and_one_cancel(8002, true).await;
    assert!(
        !matches!(end, PaymentStatus::Mined { .. }),
        "two honest taps gave {taps} and the payment ended {end:?}"
    );
}

async fn four_payments_within_the_limit(seed: u64, is_relogged: bool) -> (Vec<String>, u64) {
    let mut world = world((2, 3), seed, Some(policy()), &[9 * ZEC; 4]).await;
    let (change, theirs) = rival_vault(&mut world, seed + 1000).await;
    let coins = world.members[ATTACKER]
        .at(async |desk| desk.coins_now())
        .await
        .unwrap();
    let mut honest = Vec::new();
    let mut ready = Vec::new();
    for coin in coins {
        let attacker = &mut world.members[ATTACKER];
        let payment = pay_everything_to(attacker, &theirs, &[coin], None).await;
        let answer = world.members[1].approve(payment.id).await;
        honest.push(format!("{answer:?}"));
        if answer.is_err() {
            continue;
        }
        let state = world.members[ATTACKER].state().await;
        let own = their_signature(&mut world.members[ATTACKER], &theirs, &payment).await;
        let mut approvals = state.payment(&payment.id).unwrap().approvals.clone();
        approvals.push(own);
        let pczt = zafe_bonsai::Pczt::parse(&payment.pczt).unwrap();
        let finished =
            zafe_bonsai::approve::finish(&pczt, &state.vault, &approvals, None, &mut zrng())
                .unwrap();
        ready.push((finished.bytes, payment.amount));
        if is_relogged {
            assert!(log_it_again_as_a_move(&mut world.members[ATTACKER], change, &payment).await);
        }
    }
    let counted = world.members[1]
        .at(async |desk| desk.counted())
        .await
        .unwrap()
        .unwrap();
    println!("counted by an honest phone before sending: {counted}; answers {honest:?}");
    let mut left = 0;
    for (bytes, amount) in ready {
        if send_bytes(&world.chain, &bytes).await {
            left += amount;
        }
    }
    world.chain.mine(1);
    (honest, left)
}

#[tokio::test]
async fn control_the_limit_holds_across_payments_to_a_rival_vault() {
    let (honest, left) = four_payments_within_the_limit(8003, false).await;
    assert!(left <= 10 * ZEC, "{left} left at once: {honest:?}");
}

#[tokio::test]
async fn payments_logged_again_as_moves_still_count_toward_the_limit() {
    let (honest, left) = four_payments_within_the_limit(8004, true).await;
    assert!(
        left <= 10 * ZEC,
        "{left} zatoshis left at once with a limit of 10 ZEC: {honest:?}"
    );
}

async fn call_off_against_a_planter(seed: u64, is_planted: bool) -> (Vec<String>, ChangeStatus) {
    let mut world = world((2, 3), seed, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (change, _joiner, _) = world.replace_the_third(seed + 50).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move should wait");
    };
    if is_planted {
        for ahead in 0..BLOCKS_AHEAD {
            plant_the_same_transaction_with_false_values(&mut world, 1, change, ahead).await;
        }
    }
    let mut answers = Vec::new();
    for _ in 0..BLOCKS_AHEAD {
        for who in [2, 0] {
            let answer = world.members[who]
                .at(async |desk| desk.call_off_change(&change, &mut rng()).await)
                .await
                .unwrap();
            println!("call off at {} by {who}: {answer:?}", world.chain.height());
            answers.push(format!("{answer:?}"));
        }
        world.chain.mine(1);
    }
    world.chain.mine_to(sends_at);
    for member in &mut world.members {
        member.sync().await;
    }
    world.chain.mine(1);
    (answers, world.members[0].change(change).await)
}

async fn plant_the_same_transaction_with_false_values(
    world: &mut World,
    who: usize,
    change: [u8; 32],
    ahead: u32,
) {
    let member = &mut world.members[who];
    let state = member.state().await;
    let replaces = state.change(&change).unwrap().moves[0]
        .payments
        .iter()
        .map(|id| *id.as_ref())
        .collect();
    let mut bench = Bench::of(member, None, 7 * DAY).await;
    bench
        .coins
        .sort_by_key(|coin| std::cmp::Reverse(coin.value));
    let mut coins = bench.coins.clone();
    coins[0].value -= 1;
    coins[1].value += 1;
    let timing = Timing {
        tip: zafe_bonsai::chain::Tip {
            height: bench.tip.height + ahead,
            ..bench.tip
        },
        window: state.descriptor.proposal_expiry_blocks,
        delay: None,
    };
    let make = |coins: &[Coin]| {
        propose_transfer(
            &bench.chain,
            &bench.vault,
            &bench.vault,
            coins,
            &timing,
            &mut zrng(),
        )
        .unwrap()
    };
    let (honest, planted) = (make(&bench.coins), make(&coins));
    assert_eq!(honest.id, planted.id, "values aren't part of the ID");
    println!(
        "call off planted {ahead} ahead of {}: {}",
        bench.tip.height, planted.id
    );
    member
        .log(&VaultEvent::Payment {
            pczt: planted.pczt,
            purpose: Purpose::ToOurselves,
            replaces,
            cancel: None,
            at: NOW,
        })
        .await
        .unwrap();
}

#[tokio::test]
async fn control_two_members_call_a_change_off() {
    let (answers, end) = call_off_against_a_planter(8005, false).await;
    assert!(!matches!(end, ChangeStatus::Done { .. }), "{answers:?}");
}

#[tokio::test]
async fn two_members_call_a_change_off_though_its_id_was_used_first() {
    let (answers, end) = call_off_against_a_planter(8006, true).await;
    assert!(
        !matches!(end, ChangeStatus::Done { .. }),
        "two of two needed members tapped Call off: {answers:?}; the change ended {end:?}"
    );
}

#[tokio::test]
async fn a_copy_of_someones_payment_cant_be_logged_and_taken_back_against_them() {
    let mut world = world((2, 3), 8007, None, &[30 * ZEC]).await;
    let id = world.members[1].pay(ZEC).await.unwrap();
    let state = world.members[ATTACKER].state().await;
    let honest = state.payment(&id).unwrap().clone();
    let copy = VaultEvent::Payment {
        pczt: honest.pczt.clone(),
        purpose: honest.purpose.clone(),
        replaces: Vec::new(),
        cancel: None,
        at: NOW,
    };
    world.members[ATTACKER].log(&copy).await.unwrap();
    let state = world.members[ATTACKER].state().await;
    let records: Vec<_> = state.records_of(&id).map(|known| known.record).collect();
    assert_eq!(records.len(), 2);
    for record in records {
        let event = VaultEvent::TakeBack { record, at: NOW };
        assert!(matches!(
            world.members[ATTACKER].log(&event).await,
            Err(NodeError::Invalid(VaultError::CannotTakeBack(_)))
        ));
    }
    world.members[2].approve(id).await.unwrap();
    world.chain.mine(1);
    let ended = world.members[1].payment(id).await;
    assert!(matches!(ended, PaymentStatus::Mined { .. }), "{ended:?}");
}
