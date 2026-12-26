use super::*;
use zafe_bonsai::payment::propose_cancel;

async fn log_to_ourselves(
    member: &mut Member,
    pczt: Vec<u8>,
    names: &[TxId],
) -> Result<u64, NodeError> {
    member
        .log(&VaultEvent::Payment {
            pczt,
            purpose: Purpose::ToOurselves,
            replaces: names.iter().map(|id| *id.as_ref()).collect(),
            cancel: None,
            at: NOW,
        })
        .await
}

async fn guess_the_cancel(member: &mut Member, payment: TxId, names: &[TxId]) -> TxId {
    let coins = member
        .state()
        .await
        .payment(&payment)
        .unwrap()
        .live
        .coins
        .clone();
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let cancel = propose_cancel(
        &bench.chain,
        &bench.vault,
        &coins,
        &bench.coins,
        bench.tip,
        7 * DAY,
        &mut zrng(),
    )
    .unwrap();
    log_to_ourselves(member, cancel.pczt, names).await.unwrap();
    cancel.id
}

async fn cancel(member: &mut Member, id: TxId) -> TxId {
    let answer = member
        .at(async |desk| desk.cancel(&id, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let Cancelled::Replaced(stop) = answer else {
        panic!("{answer:?}");
    };
    stop
}

async fn finish_the_change_outside_the_app(member: &mut Member, change: [u8; 32]) {
    let state = member.state().await;
    let known = state.change(&change).unwrap().clone();
    let formed = known.formed.clone().unwrap();
    let moves = &known.moves[0];
    let pczts: Vec<Vec<u8>> = moves
        .records
        .iter()
        .map(|record| state.payments[record].pczt.clone())
        .collect();
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let seed = member_seed(&member.id);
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
        &moves.payments,
    )
    .unwrap();
    let event = VaultEvent::ChangeApproval {
        change,
        moves: moves.id,
        approval: ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    };
    member.log(&event).await.unwrap();
}

#[tokio::test]
async fn cancelling_a_payment_never_calls_off_a_change_a_dishonest_member_named() {
    let mut world = world((2, 4), 8300, Some(policy()), &[30 * ZEC]).await;
    let leaving = [world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    world.members[0].sync().await;
    for member in &mut world.members[..3] {
        member.save_next(change).await.unwrap();
        member.ready(change).await.unwrap();
    }
    let payment = world.members[1].pay(ZEC).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let moving = state.change(&change).unwrap().moves[0].payments[0];
    let names = [payment, moving];
    let guessed = guess_the_cancel(&mut world.members[1], payment, &names).await;

    world.chain.set(|node| node.swallows = true);
    for who in [2, 3] {
        assert_eq!(cancel(&mut world.members[who], payment).await, guessed);
    }
    finish_the_change_outside_the_app(&mut world.members[1], change).await;
    world.chain.set(|node| node.swallows = false);
    world.members[2].sync().await;
    world.chain.mine(1);

    let status = world.members[2].payment(guessed).await;
    assert!(matches!(status, PaymentStatus::Mined { .. }), "{status:?}");
    let state = world.members[2].state().await;
    let signed: Vec<(bool, usize)> = state
        .records_of(&guessed)
        .map(|known| (known.replaces.contains(&moving), known.approvals.len()))
        .collect();
    let view = view_of(&mut world.members[2], change).await;
    assert!(
        !view.was_called_off && !state.agreed_to_stop(&guessed, &moving),
        "{:?}, approvals by record: {signed:?}",
        view.status
    );
    assert_eq!(signed, [(true, 0), (false, 2)]);
}

#[tokio::test]
async fn an_unapproved_move_called_a_cancel_still_warns_about_the_address() {
    let mut world = world((2, 3), 8302, None, &[30 * ZEC]).await;
    let (change, _joiner, _) = world.replace_the_third(8352).await;
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let id = state.change(&change).unwrap().moves[0].payments[0];
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let known = state.payment(&id).unwrap().clone();
    let bench = Bench::of(&mut world.members[2], None, 7 * DAY).await;
    let theirs = zafe_bonsai::approve::approve_move(
        &bench.view(),
        std::slice::from_ref(&known.pczt),
        &formed.next,
        &[],
        bench.tip.height,
        &member_seed(&world.members[2].id),
    )
    .unwrap();
    let approvals = [known.approvals.clone(), theirs].concat();
    let pczt = zafe_bonsai::Pczt::parse(&known.pczt).unwrap();
    let sent =
        zafe_bonsai::approve::finish(&pczt, &bench.vault, &approvals, None, &mut zrng()).unwrap();
    assert!(send_bytes(&world.chain, &sent.bytes).await);
    world.chain.mine(1);
    assert_eq!(address_left(&mut world.members[0]).await, Some(id));
    let relabelled = log_to_ourselves(&mut world.members[1], known.pczt.clone(), &[]).await;
    relabelled.unwrap();
    assert_eq!(address_left(&mut world.members[0]).await, Some(id));
}
