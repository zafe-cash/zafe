use super::*;
use zafe_bonsai::payment::propose_whole_move;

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
