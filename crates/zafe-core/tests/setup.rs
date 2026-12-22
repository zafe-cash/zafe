use std::{path::PathBuf, time::Duration};

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    file_key::FileKey,
    node::{create_vault, join_vault, membership, seal, wait_for_safety_words, Invite, NodeError},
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
    let invite = create_vault(&relay, &ids[0], "Grants", 2, 3, &mut rng)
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
    assert_eq!(words[0].split(' ').count(), zafe_core::sas::WORDS);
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
            create_vault(&relay, &me, "Grants", threshold, members, &mut rng).await,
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
    let invite = create_vault(&relay, &ids[0], "Grants", 2, 3, &mut rng)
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
        relay_url: Some(relay.base_url().to_owned()),
        join_token: token,
        creator: ids[0].public().sig_pk,
        threshold: 2,
        members: ids.len() as u16,
        name: "Grants".into(),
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
    use zafe_core::node::SeqCounter;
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
    let commitment = zafe_core::sas::commitment(&invite.vault_id, &m.public().sig_pk, &value);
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
    create_vault(&relay, &me, "Grants", 2, 3, &mut rng)
        .await
        .unwrap();
    let again = create_vault(&relay, &me, "Grants", 2, 3, &mut rng).await;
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
