use zafe_core::changes::DeclineAnswer;

use super::*;

const EVERYONE: [usize; 3] = [0, 1, 2];

async fn decline(member: &mut Member, change: [u8; 32]) -> Result<DeclineAnswer, PayError> {
    member
        .at(async |desk| desk.decline_change(&change, &mut rng()).await)
        .await?
}

async fn decline_policy(member: &mut Member, change: [u8; 32]) -> Result<DeclineAnswer, PayError> {
    member
        .at(async |desk| desk.decline_policy_change(&change, &mut rng()).await)
        .await?
}

async fn change_policy(member: &mut Member, rules: Option<Rules>) -> [u8; 32] {
    member
        .at(async |desk| desk.change_policy(rules, &mut rng()).await)
        .await
        .unwrap()
        .unwrap()
}

async fn approve_policy(member: &mut Member, change: [u8; 32]) {
    member
        .at(async |desk| desk.approve_policy_change(&change, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
}

async fn policy_view(member: &mut Member, change: [u8; 32]) -> PolicyChangeView {
    let seen = member
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let mut changes = seen.policy.changes.into_iter();
    changes.find(|view| view.id == change).unwrap()
}

fn decliners(declined: &[([u8; 32], u64)]) -> Vec<[u8; 32]> {
    declined.iter().map(|(who, _)| *who).collect()
}

async fn removal(seed: u64, policy: Option<PolicyTerms>) -> (World, [u8; 32]) {
    let mut world = world((2, 3), seed, policy, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    for who in [0, 1] {
        world.members[who].ready(change).await.unwrap();
    }
    (world, change)
}

fn declines(change: [u8; 32]) -> VaultEvent {
    VaultEvent::ChangeDecline { change, at: NOW }
}

fn declines_policy(change: [u8; 32]) -> VaultEvent {
    VaultEvent::PolicyDecline { change, at: NOW }
}

#[tokio::test]
async fn everyone_sees_who_declined_a_change_and_it_still_happens() {
    let (mut world, change) = removal(97_001, None).await;
    let leaver = world.members[2].pk();
    let before = view_of(&mut world.members[1], change).await;
    let answer = decline(&mut world.members[2], change).await.unwrap();
    assert_eq!(answer, DeclineAnswer::Declined);
    for who in EVERYONE {
        let view = view_of(&mut world.members[who], change).await;
        assert_eq!(view.declined, [(leaver, NOW)], "{who}");
        assert_eq!(view.status, ChangeStatus::Formed);
    }
    let after = view_of(&mut world.members[1], change).await;
    assert_eq!(
        after,
        ChangeView {
            declined: after.declined.clone(),
            ..before
        },
        "a decline changes nothing else"
    );
    let applied = world.members[2].state().await.applied;
    let again = decline(&mut world.members[2], change).await.unwrap();
    assert_eq!(again, DeclineAnswer::Declined);
    assert_eq!(world.members[2].state().await.applied, applied);
    for who in [0, 1] {
        world.members[who].approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    let view = view_of(&mut world.members[0], change).await;
    assert!(matches!(view.status, ChangeStatus::Done { .. }));
    assert_eq!(decliners(&view.declined), [leaver]);
    let late = decline(&mut world.members[2], change).await;
    assert!(matches!(late, Err(PayError::Moved)), "{late:?}");
}

#[tokio::test]
async fn an_approval_replaces_a_decline_and_a_decline_never_takes_an_approval_back() {
    let (mut world, change) = removal(97_002, None).await;
    let second = world.members[1].pk();
    decline(&mut world.members[1], change).await.unwrap();
    assert_eq!(
        decliners(&view_of(&mut world.members[0], change).await.declined),
        [second]
    );
    world.members[1].approve_change(change).await.unwrap();
    let approved = view_of(&mut world.members[0], change).await;
    assert_eq!(approved.declined, []);
    assert_eq!(approved.approvers, [second]);
    let applied = world.members[1].state().await.applied;
    let answer = decline(&mut world.members[1], change).await.unwrap();
    assert_eq!(answer, DeclineAnswer::ApprovalStands);
    assert_eq!(world.members[1].state().await.applied, applied);
    world.members[1].log(&declines(change)).await.unwrap();
    let forced = view_of(&mut world.members[0], change).await;
    assert_eq!(forced, approved, "an entry by a changed app shows nothing");
    world.members[0].approve_change(change).await.unwrap();
    assert!(matches!(
        world.members[2].change(change).await,
        ChangeStatus::Approved { .. }
    ));
}

#[tokio::test]
async fn once_a_move_lapsed_a_member_who_approved_it_can_decline_the_next_one() {
    let (mut world, change) = removal(97_003, Some(policy())).await;
    for who in [0, 1] {
        world.members[who].approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = world.members[2].change(change).await
    else {
        panic!("the move waits");
    };
    let answer = decline(&mut world.members[1], change).await.unwrap();
    assert_eq!(answer, DeclineAnswer::ApprovalStands);
    world.chain.mine_to(sends_at + 2 * DAY + 31);
    assert_eq!(world.members[2].change(change).await, ChangeStatus::Lapsed);
    let answer = decline(&mut world.members[1], change).await.unwrap();
    assert_eq!(answer, DeclineAnswer::Declined);
    let (first, second) = (world.members[0].pk(), world.members[1].pk());
    let view = view_of(&mut world.members[2], change).await;
    assert_eq!(decliners(&view.declined), [second]);
    assert_eq!(view.approvers, [first]);
    world.members[0].approve_change(change).await.unwrap();
    let view = view_of(&mut world.members[2], change).await;
    assert_eq!(decliners(&view.declined), [second]);
    world.members[1].approve_change(change).await.unwrap();
    let view = view_of(&mut world.members[2], change).await;
    assert_eq!(view.declined, []);
    assert!(matches!(view.status, ChangeStatus::Approved { .. }));
}

#[tokio::test]
async fn a_decline_counts_only_for_its_author_and_its_change() {
    let mut world = world((2, 3), 97_004, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let one = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    let other = world.members[1].propose(&[leaver], 0, 2).await.unwrap();
    assert_ne!(
        one, other,
        "the same terms proposed again are another change"
    );
    let looser = Rules {
        limit: 20 * ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    };
    let rules = change_policy(&mut world.members[0], Some(looser)).await;
    let payment = world.members[0].pay(ZEC).await.unwrap();
    let stranger = Identity::generate(&mut rng()).public().sig_pk;
    let mut state = world.members[2].state().await;
    let next = state.applied;
    let known = state.clone();
    let refused = [
        (stranger, declines(one), VaultError::NotAMember(next)),
        (
            stranger,
            declines_policy(rules),
            VaultError::NotAMember(next),
        ),
        (leaver, declines([7; 32]), VaultError::UnknownChange(next)),
        (leaver, declines(rules), VaultError::UnknownChange(next)),
        (
            leaver,
            declines(*payment.as_ref()),
            VaultError::UnknownChange(next),
        ),
        (
            leaver,
            declines_policy(one),
            VaultError::BadPolicyChange(next),
        ),
        (
            world.members[0].pk(),
            declines_policy(rules),
            VaultError::AlreadyApproved(next),
        ),
    ];
    for (author, event, why) in refused {
        assert_eq!(state.apply(next, author, event), Err(why));
    }
    assert_eq!(state.changes, known.changes);
    assert_eq!(state.policy_changes, known.policy_changes);
    world.members[2].log(&declines(one)).await.unwrap();
    let mut state = world.members[2].state().await;
    let index = state.applied;
    assert_eq!(
        state.apply(index, leaver, declines(one)),
        Err(VaultError::AlreadyDeclined(index))
    );
    assert_eq!(state.change(&one).unwrap().declined, [(leaver, NOW)]);
    assert_eq!(state.change(&other).unwrap().declined, []);
    let event = VaultEvent::ChangeTakeBack {
        change: one,
        at: NOW,
    };
    let author = world.members[0].pk();
    state.apply(state.applied, author, event).unwrap();
    let late = state.apply(state.applied, world.members[1].pk(), declines(one));
    assert!(matches!(late, Err(VaultError::BadChange(..))), "{late:?}");
}

#[tokio::test]
async fn repeating_a_decline_adds_nothing_to_what_phones_read() {
    let (mut world, change) = removal(97_005, None).await;
    let leaver = world.members[2].pk();
    let mut state = world.members[1].state().await;
    state
        .apply(state.applied, leaver, declines(change))
        .unwrap();
    let once = (state.changes.clone(), state.payments.len());
    for _ in 0..1_000 {
        state
            .apply(state.applied, leaver, declines(change))
            .unwrap_err();
    }
    assert_eq!((state.changes.clone(), state.payments.len()), once);
}

#[tokio::test]
async fn a_change_can_be_declined_before_its_new_member_is_there() {
    let mut world = world((2, 3), 97_006, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let second = world.members[1].pk();
    decline(&mut world.members[1], change).await.unwrap();
    let view = view_of(&mut world.members[2], change).await;
    assert_eq!(view.status, ChangeStatus::Gathering);
    assert_eq!(view.declined, [(second, NOW)]);
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 97_106);
    world.compare(change, &[0, 1], &joiner).await;
    let material = world.admit(0, &joiner).await;
    for who in [0, 1] {
        world.members[who].ready(change).await.unwrap();
    }
    let view = view_of(&mut world.members[2], change).await;
    assert_eq!(view.status, ChangeStatus::Formed);
    assert_eq!(view.declined, [(second, NOW)]);
    for who in [0, 1] {
        world.members[who].approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    let next = world.members[0].propose(&[second], 0, 2).await.unwrap();
    let mut state = world.members[0].state().await;
    assert_eq!(state.descriptor, material.descriptor);
    let index = state.applied;
    for (author, id, why) in [
        (leaver, next, VaultError::NotAMember(index)),
        (second, change, VaultError::UnknownChange(index)),
    ] {
        assert_eq!(state.apply(index, author, declines(id)), Err(why));
    }
}

#[tokio::test]
async fn a_declined_policy_change_is_seen_and_still_passes() {
    let mut world = world((2, 3), 97_007, Some(policy()), &[30 * ZEC]).await;
    let stricter = Rules {
        limit: ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    };
    let [first, second, third] = EVERYONE.map(|who| world.members[who].pk());
    let change = change_policy(&mut world.members[0], Some(stricter)).await;
    for who in [1, 2] {
        let answer = decline_policy(&mut world.members[who], change).await;
        assert_eq!(answer.unwrap(), DeclineAnswer::Declined);
    }
    let answer = decline_policy(&mut world.members[0], change).await;
    assert_eq!(answer.unwrap(), DeclineAnswer::ApprovalStands);
    let view = policy_view(&mut world.members[0], change).await;
    assert_eq!(view.declined, [(second, NOW), (third, NOW)]);
    assert_eq!(decliners(&view.approvals), [first]);
    assert!(!view.accepted && !view.lapsed);
    approve_policy(&mut world.members[1], change).await;
    let view = policy_view(&mut world.members[2], change).await;
    assert_eq!(view.declined, [(third, NOW)]);
    assert_eq!(decliners(&view.approvals), [first, second]);
    assert!(view.accepted);
    let mut state = world.members[2].state().await;
    let index = state.applied;
    for (author, why) in [
        (second, VaultError::AlreadyApproved(index)),
        (third, VaultError::BadPolicyChange(index)),
    ] {
        assert_eq!(
            state.apply(index, author, declines_policy(change)),
            Err(why)
        );
    }
}
