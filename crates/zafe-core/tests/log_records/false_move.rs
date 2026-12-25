use super::*;
use zafe_bonsai::payment::{propose_cancel, propose_whole_move};

const BLOCKS_AHEAD: u32 = 6;

async fn plant_the_honest_move_with_false_values(
    member: &mut Member,
    change: [u8; 32],
    ahead: u32,
) {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let window = state
        .descriptor
        .proposal_expiry_blocks
        .min(zafe_bonsai::rules::APPROVAL_BLOCKS);
    let mut bench = Bench::of(member, None, 7 * DAY).await;
    bench.tip.height += ahead;
    let timing = Timing {
        tip: bench.tip,
        window,
        delay: None,
    };
    let to = formed.next.vault();
    let make = |bench: &Bench| {
        propose_whole_move(
            &bench.chain,
            &bench.vault,
            to,
            &bench.coins,
            &timing,
            &mut zrng(),
        )
        .unwrap()
    };
    let honest = make(&bench).id;
    bench.coins[0].value -= 1;
    bench.coins[1].value += 1;
    let planted = make(&bench);
    assert_eq!(planted.id, honest);
    println!("move planted {ahead} ahead: {}", planted.id);
    let seed = member_seed(&member.id);
    let pczts = vec![planted.pczt];
    let approvals = zafe_bonsai::approve::approve_move(
        &bench.view(),
        &pczts,
        &formed.next,
        &[],
        bench.tip.height,
        &seed,
    )
    .unwrap();
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &bench.vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[planted.id],
    )
    .unwrap();
    let event = VaultEvent::ChangeMove {
        change,
        pczts,
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    };
    member.log(&event).await.unwrap();
}

async fn a_change_that_removes_the_planter(
    seed: u64,
    is_planted: bool,
) -> (Vec<String>, ChangeStatus) {
    let mut world = world((2, 3), seed, None, &[30 * ZEC, 20 * ZEC]).await;
    let leaving = [world.members[1].pk(), world.members[2].pk()];
    let change = world.members[0].propose(&leaving, 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, seed + 50);
    world.compare(change, &[0, 1], &joiner).await;
    world.admit(0, &joiner).await;
    world.members[0].ready(change).await.unwrap();
    if is_planted {
        for ahead in 0..BLOCKS_AHEAD {
            plant_the_honest_move_with_false_values(&mut world.members[2], change, ahead).await;
        }
    }
    let mut answers = Vec::new();
    for _ in 0..BLOCKS_AHEAD + 2 {
        for who in [0, 1] {
            let answer = world.members[who].approve_change(change).await;
            println!(
                "approve change at {} by {who}: {answer:?}",
                world.chain.height()
            );
            answers.push(format!("{answer:?}"));
        }
        world.chain.mine(1);
    }
    (answers, world.members[0].change(change).await)
}

#[tokio::test]
async fn control_two_members_remove_a_third() {
    let (answers, end) = a_change_that_removes_the_planter(8200, false).await;
    assert!(
        matches!(end, ChangeStatus::Done { .. }),
        "{answers:?} {end:?}"
    );
}

#[tokio::test]
async fn a_member_being_removed_cant_use_up_the_moves_id() {
    let (answers, end) = a_change_that_removes_the_planter(8201, true).await;
    assert!(
        answers[..2 * BLOCKS_AHEAD as usize].iter().any(|answer| answer.starts_with("Ok")),
        "the two members needed tapped Approve at each of {BLOCKS_AHEAD} heights: {answers:?}; the change ended {end:?}"
    );
}

pub(super) async fn log_the_moves_as_payments_and_cancel(
    member: &mut Member,
    change: [u8; 32],
    is_signable: bool,
) -> usize {
    let state = member.state().await;
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let moves = state
        .payments
        .values()
        .filter(|known| known.purpose == Purpose::Move { change } && known.live.waits);
    let mut logged = 0;
    for known in moves {
        let cancel = propose_cancel(
            &bench.chain,
            &bench.vault,
            &known.live.coins,
            &bench.coins,
            bench.tip,
            known.live.expiry - bench.tip.height,
            &mut zrng(),
        );
        let Ok(cancel) = cancel else {
            continue;
        };
        let event = VaultEvent::Payment {
            pczt: known.pczt.clone(),
            purpose: Purpose::Pay(vec![payee(ZEC)]),
            replaces: Vec::new(),
            cancel: Some(match is_signable {
                true => cancel.pczt,
                false => false_cancel::with_another_fee(&cancel.pczt),
            }),
            at: NOW,
        };
        if member.log(&event).await.is_err() {
            continue;
        }
        let id = known.live.id;
        let state = member.state().await;
        let record = state
            .records_of(&id)
            .filter(|known| known.cancel.is_some())
            .last()
            .unwrap()
            .record;
        let event = VaultEvent::Cancel {
            record,
            signature: None,
            at: NOW,
        };
        member.log(&event).await.unwrap();
        logged += 1;
    }
    logged
}

async fn a_waiting_move_called_a_cancelled_payment(seed: u64, is_signable: bool) {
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
    let leaver = &mut world.members[2];
    assert!(log_the_moves_as_payments_and_cancel(leaver, change, is_signable).await > 0);
    for _ in 0..2 {
        world.members[0].sync().await;
        world.members[1].sync().await;
        world.chain.mine(1);
    }
    world.chain.mine_to(sends_at);
    world.members[0].sync().await;
    world.members[1].sync().await;
    world.chain.mine(1);
    let end = world.members[0].change(change).await;
    assert!(matches!(end, ChangeStatus::Done { .. }), "{end:?}");
    if !is_signable {
        let left = sorted_values(&mut world.members[0]).await;
        assert_eq!(left, Vec::<u64>::new(), "money stayed behind");
    }
}

async fn sorted_values(member: &mut Member) -> Vec<u64> {
    let coins = member.at(async |desk| desk.coins_now()).await.unwrap();
    coins.iter().map(|coin| coin.value).collect()
}

#[tokio::test]
async fn a_cancel_nobody_can_sign_doesnt_drop_an_approved_move() {
    a_waiting_move_called_a_cancelled_payment(8210, false).await;
}

#[tokio::test]
async fn a_signable_cancel_of_an_approved_move_takes_its_coin_and_the_change_completes() {
    a_waiting_move_called_a_cancelled_payment(8211, true).await;
}
