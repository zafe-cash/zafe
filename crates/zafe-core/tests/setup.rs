pub mod common;

use std::{path::PathBuf, time::Duration};

use common::{
    regtest_terms,
    relay_vault::{setup_at, Setup},
};
use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    file_key::FileKey,
    join::JoinInvite,
    member_keys::{KeyRecord, PolicyTerms},
    node::{
        create_vault, join_vault, load_state, membership, seal, setup_envelope,
        wait_for_safety_words, Invite, NodeError, SeqCounter, SetupMessage, SetupProgress,
        SetupStage, VaultMaterial,
    },
    pq::PqKeys,
    relay_client::{RelayClient, RelayClientError},
};
use zafe_proto::Identity;
use zafe_relay::{
    limits::{Limits, Rate},
    quota::Quotas,
};

async fn start_relay(limits: Limits) -> String {
    start_relay_with(limits, Quotas::hosted()).await
}

async fn start_relay_with(limits: Limits, quotas: Quotas) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        axum::serve(
            listener,
            zafe_relay::Relay::new()
                .with_limits(limits)
                .with_quotas(quotas)
                .router(),
        )
        .await
        .unwrap();
    });
    format!("http://{addr}")
}

struct Member {
    id: Identity,
    dir: PathBuf,
}

impl Member {
    fn new(id: &Identity) -> Self {
        Self {
            id: Identity::from_seeds(id.seeds().clone()),
            dir: tempfile::tempdir().unwrap().keep(),
        }
    }

    fn key(&self, invite: &Invite) -> FileKey {
        FileKey::derive(&self.id.public().sig_pk, &invite.vault_id)
    }

    async fn words(&self, relay: &RelayClient, invite: &Invite) -> Result<String, NodeError> {
        let key = self.key(invite);
        wait_for_safety_words(
            relay,
            &self.id,
            invite,
            &self.dir,
            &key,
            Duration::from_secs(30),
        )
        .await
    }
}

#[tokio::test]
async fn members_compare_the_same_words_and_a_later_visit_shows_them_again() {
    let relay = RelayClient::new(start_relay(Limits::hosted()).await);
    let mut rng = StdRng::seed_from_u64(60);
    let ids: Vec<Identity> = (0..3).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(&relay, &ids[0], "Grants", 2, 3, regtest_terms(), &mut rng)
        .await
        .unwrap();
    let invite = Invite::decode(&invite.encode()).unwrap();
    assert!(matches!(
        seal(&relay, &ids[0], &invite).await,
        Err(NodeError::NotReady(_))
    ));
    for id in &ids[1..] {
        join_vault(&relay, id, &invite).await.unwrap();
    }
    seal(&relay, &ids[0], &invite).await.unwrap();
    let members: Vec<Member> = ids.iter().map(Member::new).collect();
    let words = futures::future::join_all(members.iter().map(|m| m.words(&relay, &invite)))
        .await
        .into_iter()
        .map(Result::unwrap)
        .collect::<Vec<_>>();
    assert_eq!(words[0].split(' ').count(), zafe_core::sas::SETUP_WORDS);
    assert!(words.iter().all(|w| *w == words[0]));
    assert_eq!(members[1].words(&relay, &invite).await.unwrap(), words[0]);
}

#[tokio::test]
async fn a_vault_size_outside_the_limits_is_refused_before_the_relay() {
    let relay = RelayClient::new("http://127.0.0.1:9");
    let mut rng = StdRng::seed_from_u64(59);
    let me = Identity::generate(&mut rng);
    for (threshold, members) in [(1, 1), (1, 2), (3, 2), (2, 11), (0, 3)] {
        assert!(matches!(
            create_vault(
                &relay,
                &me,
                "Grants",
                threshold,
                members,
                regtest_terms(),
                &mut rng
            )
            .await,
            Err(NodeError::Protocol(_))
        ));
    }
}

#[tokio::test]
async fn a_send_overtaken_by_a_later_seq_is_sealed_again() {
    use zafe_core::node::{send_fresh, SeqCounter};
    use zafe_proto::envelope::{Envelope, Kind};

    let relay = RelayClient::new(start_relay(Limits::hosted()).await);
    let mut rng = StdRng::seed_from_u64(70);
    let ids: Vec<Identity> = (0..3).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(&relay, &ids[0], "Grants", 2, 3, regtest_terms(), &mut rng)
        .await
        .unwrap();
    for id in &ids[1..] {
        join_vault(&relay, id, &invite).await.unwrap();
    }
    let me = &ids[1];
    let public =
        |seq| Envelope::public(me, invite.label, seq, Kind::SafetyCommit, &[0; 32]).unwrap();
    let mut seq = SeqCounter::default();
    let (earlier, later) = (seq.next_seq(), seq.next_seq());
    relay.send(me, &public(later)).await.unwrap();
    assert!(matches!(
        relay.send(me, &public(earlier)).await,
        Err(RelayClientError::Status { status: 409, .. })
    ));

    let mut first = true;
    send_fresh(&relay, me, &mut SeqCounter::default(), |n| {
        let n = if std::mem::take(&mut first) {
            earlier
        } else {
            n
        };
        Ok(public(n))
    })
    .await
    .unwrap();

    const MICROS: u64 = 1_000_000;
    let a_clock_ahead = |secs: u64| public(SeqCounter::default().next_seq() + secs * MICROS);
    relay.send(me, &a_clock_ahead(290)).await.unwrap();
    send_fresh(&relay, me, &mut SeqCounter::default(), |n| Ok(public(n)))
        .await
        .unwrap();
    assert!(matches!(
        relay.send(me, &a_clock_ahead(24 * 3600)).await,
        Err(RelayClientError::Status { status: 400, .. })
    ));
}

async fn view(
    relay: &RelayClient,
    ids: &[&Identity],
    vault_id: [u8; 16],
    label: [u8; 16],
) -> Invite {
    let token = [label[0]; 32];
    relay
        .create_mailbox(ids[0], label, &token, ids.len() as u16)
        .await
        .unwrap();
    for id in &ids[1..] {
        relay.join(id, label, token).await.unwrap();
    }
    let members = ids.iter().map(|id| id.public().sig_pk).collect();
    relay.seal(ids[0], label, members).await.unwrap();
    Invite {
        vault_id,
        label,
        relay_url: relay.base_url().to_owned(),
        join_token: token,
        creator: ids[0].public().sig_pk,
        threshold: 2,
        members: ids.len() as u16,
        name: "Grants".into(),
        terms: regtest_terms(),
    }
}

async fn all_words(
    relay: &RelayClient,
    a: &Member,
    others: &[&Identity],
    invite: &Invite,
) -> String {
    let others: Vec<Member> = others.iter().map(|id| Member::new(id)).collect();
    let (mine, theirs) = tokio::join!(
        a.words(relay, invite),
        futures::future::join_all(others.iter().map(|m| m.words(relay, invite)))
    );
    let mine = mine.unwrap();
    assert!(theirs.into_iter().all(|w| w.unwrap() == mine));
    mine
}

#[tokio::test]
async fn a_member_list_switched_after_the_reveal_stops_the_setup() {
    let relay = RelayClient::new(start_relay(Limits::hosted()).await);
    let mut rng = StdRng::seed_from_u64(74);
    let ids: Vec<Identity> = (0..4).map(|_| Identity::generate(&mut rng)).collect();
    let (b, c, m) = (&ids[1], &ids[2], &ids[3]);
    let a = Member::new(&ids[0]);
    let vault_id = [9; 16];
    let honest = view(&relay, &[&ids[0], b, c], vault_id, [1; 16]).await;
    all_words(&relay, &a, &[b, c], &honest).await;

    let switched = view(&relay, &[&ids[0], b, m], vault_id, [2; 16]).await;
    assert!(matches!(
        membership(&relay, &a.id, &switched, &a.dir, &a.key(&switched)).await,
        Err(NodeError::Verification(_))
    ));
}

#[tokio::test]
async fn a_commitment_served_again_after_the_reveal_stops_the_setup() {
    use zafe_proto::envelope::{Envelope, Kind};
    let relay = RelayClient::new(start_relay(Limits::hosted()).await);
    let mut rng = StdRng::seed_from_u64(77);
    let ids: Vec<Identity> = (0..3).map(|_| Identity::generate(&mut rng)).collect();
    let (b, m) = (&ids[1], &ids[2]);
    let a = Member::new(&ids[0]);
    let invite = view(&relay, &[&ids[0], b, m], [9; 16], [3; 16]).await;
    let words = all_words(&relay, &a, &[b, m], &invite).await;

    let theirs: Vec<u64> = relay
        .inbox(&a.id, invite.label, 0)
        .await
        .unwrap()
        .into_iter()
        .filter(|(_, e)| e.header.from == m.public().sig_pk)
        .map(|(cursor, _)| cursor)
        .collect();
    relay.ack_inbox(&a.id, invite.label, &theirs).await.unwrap();
    let value = [5; 32];
    let commitment =
        zafe_core::sas::commitment(&invite.vault_id, &m.public().sig_pk, &value, &[0; 32]);
    let mut seq = SeqCounter::default();
    for (kind, payload) in [
        (Kind::SafetyCommit, commitment),
        (Kind::SafetyReveal, value),
    ] {
        let envelope = Envelope::public(m, invite.label, seq.next_seq(), kind, &payload).unwrap();
        relay.send(m, &envelope).await.unwrap();
    }
    let again = membership(&relay, &a.id, &invite, &a.dir, &a.key(&invite)).await;
    assert!(
        matches!(again, Err(NodeError::Verification(_))),
        "words {:?} instead of {words}",
        again.map(|m| m.safety_words)
    );

    zafe_core::node::forget_setup(&a.dir).unwrap();
    assert!(!a.dir.join(zafe_core::state_dir::SAFETY_PIN).exists());
}

#[tokio::test]
async fn rejoining_a_setup_never_reveals_the_old_value_again() {
    use zafe_proto::envelope::Kind;
    let relay = RelayClient::new(start_relay(Limits::hosted()).await);
    let mut rng = StdRng::seed_from_u64(79);
    let ids: Vec<Identity> = (0..3).map(|_| Identity::generate(&mut rng)).collect();
    let (b, c) = (&ids[1], &ids[2]);
    let a = Member::new(&ids[0]);
    let (b_side, c_side) = (Member::new(b), Member::new(c));
    let invite = view(&relay, &[&ids[0], b, c], [9; 16], [4; 16]).await;
    let key = b_side.key(&invite);
    let (b_words, c_words, words) = tokio::join!(
        b_side.words(&relay, &invite),
        c_side.words(&relay, &invite),
        all_words(&relay, &a, &[], &invite),
    );
    assert_eq!((b_words.unwrap(), c_words.unwrap()), (words.clone(), words));

    std::fs::remove_dir_all(&a.dir).unwrap();
    let _ = membership(&relay, &a.id, &invite, &a.dir, &a.key(&invite)).await;

    let (label, a_pub) = (invite.label, *a.id.public());
    let from_a = |kind| {
        let relay = &relay;
        async move {
            relay
                .inbox(c, label, 0)
                .await
                .unwrap()
                .into_iter()
                .filter(|(_, e)| e.header.kind == kind && e.header.from == a_pub.sig_pk)
                .map(|(_, e)| e.open(c, &a_pub).unwrap())
                .collect::<Vec<_>>()
        }
    };
    let commits = from_a(Kind::SafetyCommit).await;
    assert_eq!(commits.len(), 2, "a new commitment after rejoining");
    assert_ne!(commits[0], commits[1]);
    let reveals = from_a(Kind::SafetyReveal).await;
    assert!(
        reveals.iter().skip(1).all(|r| *r != reveals[0]),
        "the old value is never sent again"
    );
    assert!(matches!(
        membership(&relay, &b_side.id, &invite, &b_side.dir, &key).await,
        Err(NodeError::Verification(_))
    ));
}

#[tokio::test]
async fn a_rate_limited_client_gets_a_typed_error() {
    let relay = RelayClient::new(
        start_relay(Limits {
            per_key: Some(Rate::new(1, 2)),
            ..Limits::none()
        })
        .await,
    );
    let mut rng = StdRng::seed_from_u64(61);
    let me = Identity::generate(&mut rng);
    create_vault(&relay, &me, "Grants", 2, 3, regtest_terms(), &mut rng)
        .await
        .unwrap();
    let again = create_vault(&relay, &me, "Grants", 2, 3, regtest_terms(), &mut rng).await;
    assert!(
        matches!(
            again,
            Err(NodeError::Relay(
                zafe_core::relay_client::RelayClientError::RateLimited {
                    retry_after_secs: 60
                }
            ))
        ),
        "{again:?}"
    );
}

#[tokio::test]
async fn a_full_relay_gets_a_typed_error() {
    use zafe_core::relay_client::RelayClientError;
    use zafe_proto::{Envelope, Kind};

    let relay = RelayClient::new(
        start_relay_with(
            Limits::hosted(),
            Quotas {
                envelopes_per_pair: Some(1),
                ..Quotas::none()
            },
        )
        .await,
    );
    let mut rng = StdRng::seed_from_u64(62);
    let a = Identity::generate(&mut rng);
    let b = Identity::generate(&mut rng);
    let mailbox = [7u8; 16];
    relay
        .create_mailbox(&a, mailbox, &[1; 32], 2)
        .await
        .unwrap();
    relay.join(&b, mailbox, [1; 32]).await.unwrap();
    let envelope = |seq| {
        Envelope::sealed(
            &a,
            b.public(),
            mailbox,
            seq,
            Kind::SafetyCommit,
            b"hi",
            &mut StdRng::seed_from_u64(seq),
        )
        .unwrap()
    };
    relay.send(&a, &envelope(1)).await.unwrap();
    let err = relay.send(&a, &envelope(2)).await.unwrap_err();
    assert!(
        matches!(&err, RelayClientError::StorageFull { detail } if detail.contains("inbox")),
        "{err:?}"
    );
}

fn some_policy() -> PolicyTerms {
    PolicyTerms {
        limit: 100_000_000,
        period_days: 7,
        delay_days: 1,
    }
}

async fn a_setup(seed: u64) -> (RelayClient, Setup) {
    let relay = RelayClient::new(start_relay(Limits::none()).await);
    let mut terms = regtest_terms();
    terms.policy = Some(some_policy());
    let setup = setup_at(&relay, 2, 3, seed, terms).await;
    (relay, setup)
}

fn stage(progress: Result<SetupProgress, NodeError>) -> SetupStage {
    match progress.unwrap() {
        SetupProgress::Waiting { stage, .. } => stage,
        SetupProgress::Done(_) => panic!("already done"),
    }
}

fn wrong(progress: Result<SetupProgress, NodeError>) -> Vec<[u8; 32]> {
    match progress.unwrap() {
        SetupProgress::Waiting { wrong, .. } => wrong,
        SetupProgress::Done(_) => panic!("already done"),
    }
}

fn done(progress: Result<SetupProgress, NodeError>) -> VaultMaterial {
    match progress.unwrap() {
        SetupProgress::Done(material) => *material,
        waiting => panic!("{waiting:?}"),
    }
}

#[tokio::test]
async fn a_setup_goes_on_step_by_step_and_every_member_gets_the_same_vault() {
    let (relay, setup) = a_setup(80).await;
    assert_eq!(stage(setup.step(&relay, 1).await), SetupStage::Keys);
    assert_eq!(stage(setup.step(&relay, 0).await), SetupStage::Keys);
    assert_eq!(stage(setup.step(&relay, 2).await), SetupStage::Signatures);
    assert_eq!(stage(setup.step(&relay, 1).await), SetupStage::Signatures);
    let creator = done(setup.step(&relay, 0).await);
    let again = done(setup.step(&relay, 0).await);
    assert!(
        creator.to_bytes().unwrap() == again.to_bytes().unwrap(),
        "a creator that stopped before saving gets the same log key"
    );
    let others = [
        done(setup.step(&relay, 1).await),
        done(setup.step(&relay, 2).await),
    ];
    for other in &others {
        assert_eq!(other.descriptor, creator.descriptor);
        assert_eq!(other.policies, creator.policies);
        assert_eq!(other.log_key().as_bytes(), creator.log_key().as_bytes());
    }
    assert_eq!(creator.descriptor.policy, Some(some_policy()));
    let (_, state) = load_state(&relay, &setup.ids[2], &others[1]).await.unwrap();
    assert_eq!(state.vault.required(), 2);
    assert_eq!(state.vault.members().len(), 3);
    assert!(state.policy.in_force(1).is_some());
}

#[tokio::test]
async fn keys_are_sent_only_after_the_right_words() {
    use zafe_proto::envelope::Kind;
    let (relay, mut setup) = a_setup(81).await;
    let right = std::mem::replace(&mut setup.words, "some other four words".into());
    assert!(matches!(
        setup.step(&relay, 0).await,
        Err(NodeError::WordsDiffer)
    ));
    let sent = relay
        .inbox(&setup.ids[1], setup.invite.label, 0)
        .await
        .unwrap();
    assert!(sent.iter().all(|(_, e)| e.header.kind != Kind::Setup));
    setup.words = right.to_uppercase();
    assert_eq!(stage(setup.step(&relay, 0).await), SetupStage::Keys);
}

#[tokio::test]
async fn a_member_with_other_settings_never_gets_to_the_words() {
    let relay = RelayClient::new(start_relay(Limits::none()).await);
    let mut rng = StdRng::seed_from_u64(82);
    let ids: Vec<Identity> = (0..2).map(|_| Identity::generate(&mut rng)).collect();
    let refs: Vec<&Identity> = ids.iter().collect();
    let honest = view(&relay, &refs, [9; 16], [8; 16]).await;
    let mut looser = honest.clone();
    looser.terms.policy = Some(some_policy());
    let mut lower = honest.clone();
    lower.name = "Grant".into();
    for changed in [looser, lower] {
        let members = [Member::new(&ids[0]), Member::new(&ids[1])];
        let (one, two) = tokio::join!(
            members[0].words(&relay, &honest),
            members[1].words(&relay, &changed)
        );
        assert!(
            matches!(one, Err(NodeError::Verification(_)))
                || matches!(two, Err(NodeError::Verification(_)))
        );
    }
}

async fn send_as(relay: &RelayClient, setup: &Setup, from: usize, message: &SetupMessage) {
    let others: Vec<usize> = (0..setup.ids.len()).filter(|to| *to != from).collect();
    send_to(relay, setup, from, &others, message).await;
}

async fn send_to(
    relay: &RelayClient,
    setup: &Setup,
    from: usize,
    others: &[usize],
    message: &SetupMessage,
) {
    let mut rng = StdRng::seed_from_u64(1);
    for &to in others {
        let envelope = setup_envelope(
            &setup.ids[from],
            setup.ids[to].public(),
            PqKeys::derive(setup.ids[to].seeds()).public(),
            &setup.invite,
            SeqCounter::default().next_seq(),
            message,
            &mut rng,
        )
        .unwrap();
        relay.send(&setup.ids[from], &envelope).await.unwrap();
    }
}

#[tokio::test]
async fn keys_the_words_dont_cover_stop_the_setup() {
    let (relay, setup) = a_setup(83).await;
    let stranger = Identity::generate(&mut StdRng::seed_from_u64(4));
    let other = KeyRecord::of(
        &stranger,
        zcash_protocol::consensus::NetworkType::Regtest,
        0,
    );
    send_as(&relay, &setup, 2, &SetupMessage::Keys(other.unwrap())).await;
    assert!(matches!(
        setup.step(&relay, 0).await,
        Err(NodeError::Verification(_))
    ));
}

fn record_of(id: &Identity) -> KeyRecord {
    KeyRecord::of(id, zcash_protocol::consensus::NetworkType::Regtest, 0).unwrap()
}

#[tokio::test]
async fn a_members_own_seed_with_a_swapped_key_stops_the_setup() {
    let swaps: [fn(&mut KeyRecord); 2] = [
        |record| record.key.0[39] ^= 1,
        |record| record.ahead[19].0[39] ^= 1,
    ];
    for swap in swaps {
        let (relay, setup) = a_setup(87).await;
        let mut record = record_of(&setup.ids[2]);
        swap(&mut record);
        send_as(&relay, &setup, 2, &SetupMessage::Keys(record)).await;
        assert!(matches!(
            setup.step(&relay, 0).await,
            Err(NodeError::Verification(why)) if why.contains("sent other keys")
        ));
    }
}

fn description(setup: &Setup) -> zafe_core::vault::VaultDescriptor {
    let mut ids: Vec<&Identity> = setup.ids.iter().collect();
    ids.sort_by_key(|id| id.public().sig_pk);
    let members = ids.iter().map(|id| zafe_core::vault::MemberInfo {
        identity: *id.public(),
        name: hex::encode(&id.public().sig_pk[..4]),
        keys: record_of(id),
        pq_key: PqKeys::derive(id.seeds()).public().to_bytes(),
    });
    let invite = &setup.invite;
    zafe_core::vault::VaultDescriptor::new(
        invite.vault_id,
        &invite.name,
        invite.threshold,
        &invite.terms,
        members.collect(),
    )
    .unwrap()
}

#[tokio::test]
async fn members_compare_the_commitment_and_the_description_not_only_the_identifier() {
    for case in ["honest", "commitment", "key", "key ahead"] {
        let (relay, setup) = a_setup(88).await;
        let honest = description(&setup);
        let mut theirs = honest.clone();
        match case {
            "key" => theirs.members[0].keys.key.0[39] ^= 1,
            "key ahead" => theirs.members[0].keys.ahead[0].0[39] ^= 1,
            _ => {}
        }
        if case == "key" {
            assert!(theirs.vault().is_err());
        }
        let mut commitment = theirs.commitment;
        if case == "commitment" {
            commitment[31] ^= 1;
        }
        let message = theirs.signing_message().unwrap();
        let signed = SetupMessage::Signed {
            policy_id: honest.policy_id,
            commitment,
            descriptor_hash: theirs.hash().unwrap(),
            signature: setup.ids[2].sign(&message).to_vec(),
        };
        send_as(&relay, &setup, 2, &signed).await;
        for i in [2, 1] {
            let _ = setup.step(&relay, i).await;
        }
        let creator = setup.step(&relay, 0).await;
        if case == "honest" {
            assert_eq!(stage(creator), SetupStage::Signatures);
            let _ = setup.step(&relay, 1).await.unwrap();
            assert_eq!(done(setup.step(&relay, 0).await).descriptor, honest);
        } else {
            let theirs = setup.ids[2].public().sig_pk;
            assert_eq!(wrong(creator), vec![theirs], "{case}");
        }
    }
}

#[tokio::test]
async fn a_member_that_built_another_vault_is_named_and_waited_for() {
    let (relay, setup) = a_setup(85).await;
    let elsewhere = SetupMessage::Signed {
        policy_id: [1; 32],
        commitment: [4; 32],
        descriptor_hash: [2; 32],
        signature: vec![3; 64],
    };
    send_as(&relay, &setup, 2, &elsewhere).await;
    for i in [2, 1] {
        let _ = setup.step(&relay, i).await.unwrap();
    }
    let theirs = setup.ids[2].public().sig_pk;
    assert_eq!(wrong(setup.step(&relay, 0).await), vec![theirs]);
    assert_eq!(wrong(setup.step(&relay, 1).await), vec![theirs]);
}

fn signed_by(setup: &Setup, member: usize) -> SetupMessage {
    let honest = description(setup);
    SetupMessage::Signed {
        policy_id: honest.policy_id,
        commitment: honest.commitment,
        descriptor_hash: honest.hash().unwrap(),
        signature: setup.ids[member]
            .sign(&honest.signing_message().unwrap())
            .to_vec(),
    }
}

fn a_bad_signature() -> SetupMessage {
    SetupMessage::Signed {
        policy_id: [1; 32],
        commitment: [4; 32],
        descriptor_hash: [2; 32],
        signature: vec![3; 64],
    }
}

#[tokio::test]
async fn a_bad_signature_sent_to_one_member_doesnt_shut_it_out_of_the_finished_vault() {
    let (relay, setup) = a_setup(89).await;
    let keys = SetupMessage::Keys(record_of(&setup.ids[2]));
    send_as(&relay, &setup, 2, &keys).await;
    send_to(&relay, &setup, 2, &[0], &signed_by(&setup, 2)).await;
    send_to(&relay, &setup, 2, &[1], &a_bad_signature()).await;
    assert_eq!(stage(setup.step(&relay, 0).await), SetupStage::Keys);
    let mallory = setup.ids[2].public().sig_pk;
    assert_eq!(wrong(setup.step(&relay, 1).await), vec![mallory]);
    let creator = done(setup.step(&relay, 0).await);
    let member = done(setup.step(&relay, 1).await);
    assert_eq!(member.descriptor, creator.descriptor);
    assert_eq!(member.log_key().as_bytes(), creator.log_key().as_bytes());
}

#[tokio::test]
async fn keys_sent_again_wrong_after_a_signature_dont_shut_a_member_out() {
    let (relay, setup) = a_setup(90).await;
    for i in [2, 0, 1] {
        let _ = setup.step(&relay, i).await.unwrap();
    }
    let _ = setup.step(&relay, 2).await.unwrap();
    let stranger = record_of(&Identity::generate(&mut StdRng::seed_from_u64(4)));
    send_to(&relay, &setup, 2, &[1], &SetupMessage::Keys(stranger)).await;
    let creator = done(setup.step(&relay, 0).await);
    assert_eq!(
        done(setup.step(&relay, 1).await).descriptor,
        creator.descriptor
    );
}

#[tokio::test]
async fn the_vault_may_exist_once_this_members_part_is_out() {
    use zafe_core::node::vault_may_exist;
    let (relay, setup) = a_setup(91).await;
    let may_exist = |i: usize| vault_may_exist(setup.dirs[i].path());
    for i in [1, 0] {
        assert_eq!(stage(setup.step(&relay, i).await), SetupStage::Keys);
        assert!(!may_exist(i));
    }
    let _ = setup.step(&relay, 2).await.unwrap();
    let _ = setup.step(&relay, 1).await.unwrap();
    assert!(may_exist(1) && may_exist(2));
    assert!(!may_exist(0), "only the creator can finish the vault");
    let _ = done(setup.step(&relay, 0).await);
    assert!(may_exist(0));
}

#[tokio::test]
async fn a_creator_that_stopped_after_making_the_vault_finishes_it_again() {
    let (relay, setup) = a_setup(93).await;
    for i in [2, 1, 0, 2, 1] {
        let _ = setup.step(&relay, i).await.unwrap();
    }
    let first = done(setup.step(&relay, 0).await);
    let again = zafe_core::node::setup_step(
        &relay.clone().with_log_cache(None),
        &setup.ids[0],
        &setup.invite,
        setup.dirs[0].path(),
        &setup.key(0),
        &setup.words,
        &mut StdRng::seed_from_u64(77),
    )
    .await;
    let again = done(again);
    assert_eq!(again.log_key().as_bytes(), first.log_key().as_bytes());
    assert_eq!(
        done(setup.step(&relay, 1).await).descriptor,
        again.descriptor
    );
}

#[tokio::test]
async fn a_new_vault_names_the_signers_whose_app_never_opened_it() {
    use zafe_core::node::{set_name, signers_without_vault};
    let (relay, setup) = a_setup(92).await;
    for i in [2, 1, 0, 2, 1] {
        let _ = setup.step(&relay, i).await.unwrap();
    }
    let creator = done(setup.step(&relay, 0).await);
    let key = |i: usize| setup.ids[i].public().sig_pk;
    let missing = || async {
        let found = signers_without_vault(&relay, &setup.ids[0], &creator).await;
        std::collections::BTreeSet::from_iter(found.unwrap())
    };
    assert_eq!(missing().await, [key(1), key(2)].into());

    let one = done(setup.step(&relay, 1).await);
    let mut rng = StdRng::seed_from_u64(5);
    set_name(&relay, &setup.ids[1], &one, "Ravi", &mut rng)
        .await
        .unwrap();
    assert_eq!(missing().await, [key(2)].into());

    let two = done(setup.step(&relay, 2).await);
    let (log, _) = load_state(&relay, &setup.ids[2], &two).await.unwrap();
    let anchor = zafe_core::node::LogAnchor::of(&log);
    relay
        .leave_note(&setup.ids[2], two.label(), &anchor, 1)
        .await
        .unwrap();
    assert!(missing().await.is_empty());
}

#[tokio::test]
async fn only_the_creator_hands_out_the_log_key() {
    let (relay, setup) = a_setup(86).await;
    let mallory = SetupMessage::LogKey {
        epoch: 0,
        key: [7; 32],
        create_token: None,
    };
    send_as(&relay, &setup, 2, &mallory).await;
    for i in [1, 2, 0] {
        let _ = setup.step(&relay, i).await.unwrap();
    }
    assert_eq!(stage(setup.step(&relay, 1).await), SetupStage::Signatures);
    let _ = setup.step(&relay, 2).await.unwrap();
    assert_eq!(stage(setup.step(&relay, 1).await), SetupStage::LogKey);
    let creator = done(setup.step(&relay, 0).await);
    let member = done(setup.step(&relay, 1).await);
    assert_eq!(member.log_key().as_bytes(), creator.log_key().as_bytes());
}

#[test]
fn an_invite_with_strange_settings_is_refused() {
    let invite = Invite {
        vault_id: [1; 16],
        label: [2; 16],
        relay_url: "http://127.0.0.1:9".into(),
        join_token: [3; 32],
        creator: [4; 32],
        threshold: 2,
        members: 3,
        name: "Grants".into(),
        terms: regtest_terms(),
    };
    let refused = |invite: &Invite| {
        matches!(
            Invite::decode(&invite.encode()),
            Err(NodeError::BadTerms(_))
        )
    };
    assert!(!refused(&invite));
    let mut other = invite.clone();
    other.terms.network = "moonnet".into();
    assert!(refused(&other));
    other = invite.clone();
    other.terms.proposal_expiry_blocks = 200_000;
    assert!(refused(&other));
    other = invite.clone();
    other.terms.policy = Some(PolicyTerms {
        period_days: 8,
        ..some_policy()
    });
    assert!(refused(&other));
    for name in STRANGE_NAMES {
        other = invite.clone();
        other.name = name.into();
        assert!(refused(&other), "{name:?}");
    }
}

const STRANGE_NAMES: [&str; 5] = [
    "Ops\n2 of 3",
    "Ops\u{202E}3 fo 2",
    "Ops\u{2028}Checked by Zafe",
    " Ops",
    "",
];

#[test]
fn an_invite_to_a_change_with_a_strange_name_is_refused() {
    let invite = |name: &str| JoinInvite {
        relay_url: "http://127.0.0.1:9".into(),
        room: [2; 16],
        join_token: [3; 32],
        change: [5; 32],
        proposer: [4; 32],
        network: "main".into(),
        name: name.into(),
        threshold: 2,
        members: 3,
        set: 1,
        policy: None,
    };
    let read = |name: &str| JoinInvite::decode(&invite(name).encode());
    assert!(read("Grants").is_ok());
    for name in STRANGE_NAMES {
        assert!(
            matches!(read(name), Err(NodeError::BadTerms(_))),
            "{name:?}"
        );
    }
}
