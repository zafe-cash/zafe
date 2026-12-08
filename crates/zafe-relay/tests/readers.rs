use std::sync::{
    atomic::{AtomicU64, Ordering},
    Arc,
};

use axum::{
    body::Body,
    http::{Request, StatusCode},
    Router,
};
use http_body_util::BodyExt;
use rand::{rngs::StdRng, SeedableRng};
use tower::ServiceExt;
use zafe_proto::{
    relay::{
        decode_body, encode_body, join_token_hash, CreateMailbox, InboxAck, InboxAckResponse,
        InboxRead, InboxResponse, Join, LabelledAppend, LabelledReplace, LogRead, LogResponse,
        MailboxInfo, MailboxesRead, MailboxesResponse, MembersRead, PostEnvelope, PushPlatform,
        ReaderGrant, ReaderList, ReaderRevoke, ReadersResponse, RegisterPush, Reseed, Seal,
        SeatCancel, SeatCancelPost, SeatFinish, SeatFinishPost, SeatMoveApproval, SetThreshold,
        Signed, WaitRequest, WaitResponse, READER_REVOKED, TOO_MANY_READERS,
    },
    Envelope, Identity, IdentityPublic, Kind, LogEntry, LogKey, MailboxId, Recipient,
};
use zafe_relay::{expiry::Expiry, quota::Quotas, Relay};

const VAULT: MailboxId = [1; 16];
const DAY: u64 = 86_400;
const T0: u64 = 1_790_000_000;
const TOKEN: [u8; 32] = [4; 32];

struct World {
    app: Router,
    relay: Relay,
    now: Arc<AtomicU64>,
    ids: Vec<Identity>,
    readers: Vec<Identity>,
    db: std::path::PathBuf,
    _dir: tempfile::TempDir,
    rng: StdRng,
    seq: u64,
}

impl World {
    fn now(&self) -> u64 {
        self.now.load(Ordering::SeqCst)
    }

    fn advance(&self, secs: u64) {
        self.now.fetch_add(secs, Ordering::SeqCst);
    }

    async fn call(&self, path: &str, body: Vec<u8>) -> (StatusCode, Vec<u8>) {
        let response = self
            .app
            .clone()
            .oneshot(Request::post(path).body(Body::from(body)).unwrap())
            .await
            .unwrap();
        let status = response.status();
        let body = response.into_body().collect().await.unwrap().to_bytes();
        (status, body.to_vec())
    }

    async fn signed<T: serde::Serialize + serde::de::DeserializeOwned>(
        &self,
        path: &str,
        who: &Identity,
        payload: T,
    ) -> (StatusCode, Vec<u8>) {
        let body = Signed::new(who, payload).unwrap().to_bytes().unwrap();
        self.call(path, body).await
    }

    async fn grant(&self, owner: &Identity, reader: &Identity) -> (StatusCode, Vec<u8>) {
        let grant = ReaderGrant {
            mailbox: VAULT,
            vault_id: VAULT,
            reader: *reader.public(),
            timestamp: self.now(),
        };
        self.signed("/v1/reader/grant", owner, grant).await
    }

    async fn revoke(&self, by: &Identity, reader: &Identity) -> StatusCode {
        let revoke = ReaderRevoke {
            mailbox: VAULT,
            reader: reader.public().sig_pk,
            timestamp: self.now(),
        };
        self.signed("/v1/reader/revoke", by, revoke).await.0
    }

    async fn list(&self, owner: &Identity) -> Vec<zafe_proto::relay::ReaderInfo> {
        let list = ReaderList {
            mailbox: VAULT,
            timestamp: self.now(),
        };
        let (status, body) = self.signed("/v1/reader/list", owner, list).await;
        assert_eq!(status, StatusCode::OK);
        decode_body::<ReadersResponse>(&body).unwrap().readers
    }

    async fn read_log(&self, who: &Identity) -> (StatusCode, Vec<u8>) {
        let read = LogRead {
            mailbox: VAULT,
            from: 0,
            timestamp: self.now(),
        };
        self.signed("/v1/log/read", who, read).await
    }

    async fn inbox(&self, who: &Identity) -> (StatusCode, Vec<(u64, Envelope)>) {
        let read = InboxRead {
            mailbox: VAULT,
            after: 0,
            timestamp: self.now(),
        };
        let (status, body) = self.signed("/v1/inbox", who, read).await;
        let envelopes = match status {
            StatusCode::OK => decode_body::<InboxResponse>(&body).unwrap().decoded(),
            _ => Vec::new(),
        };
        (status, envelopes)
    }

    async fn ack(&self, who: &Identity, cursors: Vec<u64>) -> (StatusCode, u64) {
        let ack = InboxAck {
            mailbox: VAULT,
            cursors,
            timestamp: self.now(),
        };
        let (status, body) = self.signed("/v1/inbox/ack", who, ack).await;
        let deleted = match status {
            StatusCode::OK => decode_body::<InboxAckResponse>(&body).unwrap().deleted,
            _ => 0,
        };
        (status, deleted)
    }

    async fn send(
        &mut self,
        from: &Identity,
        to: Recipient,
        to_identity: Option<&IdentityPublic>,
    ) -> (StatusCode, Vec<u8>) {
        self.send_kind(from, to, to_identity, Kind::LinkSync).await
    }

    async fn send_kind(
        &mut self,
        from: &Identity,
        to: Recipient,
        to_identity: Option<&IdentityPublic>,
        kind: Kind,
    ) -> (StatusCode, Vec<u8>) {
        self.send_sized(from, to, to_identity, kind, 64).await
    }

    async fn send_sized(
        &mut self,
        from: &Identity,
        to: Recipient,
        to_identity: Option<&IdentityPublic>,
        kind: Kind,
        len: usize,
    ) -> (StatusCode, Vec<u8>) {
        self.seq += 1;
        let body = vec![0u8; len];
        let envelope = match (to, to_identity) {
            (Recipient::One(_), Some(id)) => {
                Envelope::sealed(from, id, VAULT, self.seq, kind, &body, &mut self.rng).unwrap()
            }
            _ => Envelope::public(from, VAULT, self.seq, Kind::Approval, &[0u8; 64]).unwrap(),
        };
        let envelope = envelope.to_bytes().unwrap();
        self.signed("/v1/envelope/send", from, PostEnvelope { envelope })
            .await
    }

    fn sql<T: rusqlite::types::FromSql>(&self, query: &str) -> T {
        let conn = rusqlite::Connection::open(&self.db).unwrap();
        conn.query_row(query, [], |r| r.get(0)).unwrap()
    }
}

async fn world_with(quotas: Quotas, expiry: Expiry, seed: u64) -> World {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let now = Arc::new(AtomicU64::new(T0));
    let clock = now.clone();
    let relay = Relay::open_with_clock(&db, Arc::new(move || clock.load(Ordering::SeqCst)))
        .unwrap()
        .with_quotas(quotas)
        .with_expiry(expiry);
    let app = relay.clone().router();
    let mut rng = StdRng::seed_from_u64(seed);
    let ids: Vec<Identity> = (0..3).map(|_| Identity::generate(&mut rng)).collect();
    let readers: Vec<Identity> = (0..4).map(|_| Identity::generate(&mut rng)).collect();
    let mut w = World {
        app,
        relay,
        now,
        ids,
        readers,
        db,
        _dir: dir,
        rng,
        seq: 0,
    };
    open_vault(&mut w).await;
    w
}

async fn world(seed: u64) -> World {
    world_with(Quotas::none(), Expiry::none(), seed).await
}

async fn open_vault(w: &mut World) {
    let ids = &w.ids;
    let create = CreateMailbox {
        mailbox: VAULT,
        join_token_hash: join_token_hash(&TOKEN),
        max_members: ids.len() as u16,
    };
    assert_eq!(
        w.signed("/v1/mailbox/create", &ids[0], create).await.0,
        StatusCode::OK
    );
    let threshold = SetThreshold {
        mailbox: VAULT,
        threshold: 2,
    };
    assert_eq!(
        w.signed("/v1/mailbox/threshold", &ids[0], threshold)
            .await
            .0,
        StatusCode::OK
    );
    for id in &ids[1..] {
        let join = Join {
            mailbox: VAULT,
            join_token: TOKEN,
        };
        assert_eq!(
            w.signed("/v1/mailbox/join", id, join).await.0,
            StatusCode::OK
        );
    }
    let seal = Seal {
        mailbox: VAULT,
        members: ids.iter().map(|i| i.public().sig_pk).collect(),
    };
    assert_eq!(
        w.signed("/v1/mailbox/seal", &ids[0], seal).await.0,
        StatusCode::OK
    );
    let key = LogKey::generate(0, &mut w.rng);
    let first = LogEntry::create(&ids[0], &key, VAULT, 0, [0; 32], b"created", &mut w.rng).unwrap();
    let append = LabelledAppend::new(VAULT, &first, w.now()).unwrap();
    assert_eq!(
        w.signed("/v1/log/append-labelled", &ids[0], append).await.0,
        StatusCode::OK
    );
}

#[tokio::test]
async fn a_reader_reads_the_log_waits_and_reads_and_acks_only_its_own_inbox() {
    let mut w = world(1).await;
    let (owner, reader) = (&w.ids[0], &w.readers[0]);
    assert_eq!(w.read_log(reader).await.0, StatusCode::FORBIDDEN);
    assert_eq!(w.grant(owner, reader).await.0, StatusCode::OK);
    assert_eq!(w.grant(owner, reader).await.0, StatusCode::OK, "idempotent");

    let (status, body) = w.read_log(reader).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(decode_body::<LogResponse>(&body).unwrap().entries.len(), 1);

    let members = MembersRead {
        mailbox: VAULT,
        timestamp: w.now(),
    };
    let (status, body) = w.signed("/v1/mailbox/info", reader, members.clone()).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(decode_body::<MailboxInfo>(&body).unwrap().members.len(), 3);
    assert_eq!(
        w.signed("/v1/mailbox/members", reader, members).await.0,
        StatusCode::OK
    );

    let mine = MailboxesRead { timestamp: w.now() };
    let (status, body) = w.signed("/v1/mailboxes", reader, mine).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(
        decode_body::<MailboxesResponse>(&body).unwrap().mailboxes,
        vec![VAULT]
    );

    let reader_pub = *w.readers[0].public();
    let owner_pub = *w.ids[0].public();
    let (owner, reader) = (w.ids[0].clone_for_test(), w.readers[0].clone_for_test());
    assert_eq!(
        w.send(&owner, Recipient::One(reader_pub.sig_pk), Some(&reader_pub))
            .await
            .0,
        StatusCode::OK
    );
    let other = w.ids[1].clone_for_test();
    let to_other = *other.public();
    assert_eq!(
        w.send(&owner, Recipient::One(to_other.sig_pk), Some(&to_other))
            .await
            .0,
        StatusCode::OK
    );

    let wait = WaitRequest {
        mailbox: VAULT,
        log_len: 0,
        inbox_after: 0,
        max_wait_secs: 0,
        timestamp: w.now(),
    };
    let (status, body) = w.signed("/v1/wait", &reader, wait).await;
    assert_eq!(status, StatusCode::OK);
    let news = decode_body::<WaitResponse>(&body).unwrap();
    assert_eq!(news.log_len, 1);
    assert!(news.inbox_cursor > 0);

    let (status, inbox) = w.inbox(&reader).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(inbox.len(), 1, "only what was sent to the reader");
    assert_eq!(inbox[0].1.header.from, owner_pub.sig_pk);

    let (_, members_inbox) = w.inbox(&other).await;
    let theirs: Vec<u64> = members_inbox.iter().map(|(c, _)| *c).collect();
    assert_eq!(
        w.ack(&reader, theirs.clone()).await,
        (StatusCode::OK, 0),
        "a reader can't ack another key's deliveries"
    );
    assert_eq!(w.inbox(&other).await.1.len(), 1);
    assert_eq!(w.ack(&reader, vec![inbox[0].0]).await, (StatusCode::OK, 1));
    assert!(w.inbox(&reader).await.1.is_empty());
}

trait CloneForTest {
    fn clone_for_test(&self) -> Identity;
}

impl CloneForTest for Identity {
    fn clone_for_test(&self) -> Identity {
        Identity::from_seeds(self.seeds().clone())
    }
}

#[tokio::test]
async fn a_reader_can_write_nothing_and_send_only_to_its_member() {
    let mut w = world(2).await;
    let owner = w.ids[0].clone_for_test();
    let reader = w.readers[0].clone_for_test();
    assert_eq!(w.grant(&owner, &reader).await.0, StatusCode::OK);

    let key = LogKey::generate(0, &mut w.rng);
    let entry = LogEntry::create(&reader, &key, VAULT, 1, [0; 32], b"x", &mut w.rng).unwrap();
    let append = LabelledAppend::new(VAULT, &entry, w.now()).unwrap();
    assert_eq!(
        w.signed("/v1/log/append-labelled", &reader, append).await.0,
        StatusCode::FORBIDDEN,
        "append"
    );
    let reseed = Reseed {
        mailbox: VAULT,
        members: vec![*reader.public(), *owner.public()],
        threshold: 1,
        from: 1,
        entries: vec![],
        finish: true,
        timestamp: w.now(),
    };
    assert_eq!(
        w.signed("/v1/mailbox/reseed", &reader, reseed).await.0,
        StatusCode::FORBIDDEN,
        "reseed"
    );
    let push = RegisterPush {
        mailbox: VAULT,
        platform: PushPlatform::Fcm,
        token: "computer".into(),
    };
    assert_eq!(
        w.signed("/v1/push/register", &reader, push).await.0,
        StatusCode::FORBIDDEN,
        "push register"
    );
    let new = Identity::generate(&mut w.rng);
    let approval = SeatMoveApproval {
        vault_id: VAULT,
        old: w.ids[1].public().sig_pk,
        new: *new.public(),
        round: 0,
    };
    let replace = LabelledReplace {
        mailbox: VAULT,
        approval,
        approvals: vec![
            (w.ids[0].public().sig_pk, approval.sign(&w.ids[0]).unwrap()),
            (w.ids[2].public().sig_pk, approval.sign(&w.ids[2]).unwrap()),
        ],
    };
    assert_eq!(
        w.signed("/v1/mailbox/replace-labelled", &reader, replace)
            .await
            .0,
        StatusCode::FORBIDDEN,
        "seat move"
    );
    let finish = SeatFinish {
        mailbox: VAULT,
        vault_id: VAULT,
        move_id: approval.move_id(),
        old: approval.old,
        new: new.public().sig_pk,
    };
    let post = SeatFinishPost {
        finish,
        by: *reader.public(),
        signature: finish.sign(&reader).unwrap(),
    };
    assert_eq!(
        w.call("/v1/seat/finish", encode_body(&post).unwrap())
            .await
            .0,
        StatusCode::FORBIDDEN,
        "seat finish"
    );
    let cancel = SeatCancel {
        mailbox: VAULT,
        vault_id: VAULT,
        move_id: approval.move_id(),
        old: reader.public().sig_pk,
        new: new.public().sig_pk,
        at: w.now(),
    };
    let post = SeatCancelPost {
        cancel,
        signature: cancel.sign(&reader).unwrap(),
    };
    assert_eq!(
        w.call("/v1/seat/cancel", encode_body(&post).unwrap())
            .await
            .0,
        StatusCode::FORBIDDEN,
        "seat cancel"
    );
    let second = w.readers[1].clone_for_test();
    assert_eq!(
        w.grant(&reader, &second).await.0,
        StatusCode::FORBIDDEN,
        "a reader can't grant"
    );

    let other = *w.ids[1].public();
    assert_eq!(
        w.send(&reader, Recipient::One(other.sig_pk), Some(&other))
            .await
            .0,
        StatusCode::FORBIDDEN,
        "to another member"
    );
    assert_eq!(
        w.send(&reader, Recipient::All, None).await.0,
        StatusCode::FORBIDDEN,
        "to everyone"
    );
    let owner_pub = *owner.public();
    assert_eq!(
        w.send(&reader, Recipient::One(owner_pub.sig_pk), Some(&owner_pub))
            .await
            .0,
        StatusCode::OK,
        "to its member"
    );
    assert_eq!(w.inbox(&owner).await.1.len(), 1);

    let second_pub = *second.public();
    assert_eq!(
        w.grant(&w.ids[1].clone_for_test(), &second).await.0,
        StatusCode::OK
    );
    assert_eq!(
        w.send(&owner, Recipient::One(second_pub.sig_pk), Some(&second_pub))
            .await
            .0,
        StatusCode::FORBIDDEN,
        "a member sends to its own reader only"
    );
    let reader_pub = *reader.public();
    assert_eq!(
        w.send(
            &reader,
            Recipient::One(reader_pub.sig_pk),
            Some(&reader_pub)
        )
        .await
        .0,
        StatusCode::FORBIDDEN
    );
    let before: Vec<usize> = {
        let mut out = Vec::new();
        for r in [&reader, &second] {
            out.push(w.inbox(r).await.1.len());
        }
        out
    };
    let three = w.ids[2].clone_for_test();
    assert_eq!(w.send(&three, Recipient::All, None).await.0, StatusCode::OK);
    for (r, n) in [&reader, &second].into_iter().zip(before) {
        assert_eq!(w.inbox(r).await.1.len(), n, "Recipient::All skips readers");
    }
}

#[tokio::test]
async fn only_a_sealed_vaults_member_grants_and_each_member_has_two() {
    let mut w = world(3).await;
    let owner = w.ids[0].clone_for_test();
    let stranger = Identity::generate(&mut w.rng);
    let r = |i: usize| w.readers[i].clone_for_test();
    assert_eq!(w.grant(&stranger, &r(0)).await.0, StatusCode::FORBIDDEN);
    let wrong_vault = ReaderGrant {
        mailbox: VAULT,
        vault_id: [9; 16],
        reader: *r(0).public(),
        timestamp: w.now(),
    };
    assert_eq!(
        w.signed("/v1/reader/grant", &owner, wrong_vault).await.0,
        StatusCode::BAD_REQUEST
    );
    let stale = ReaderGrant {
        mailbox: VAULT,
        vault_id: VAULT,
        reader: *r(0).public(),
        timestamp: w.now() - 3600,
    };
    assert_eq!(
        w.signed("/v1/reader/grant", &owner, stale).await.0,
        StatusCode::BAD_REQUEST
    );
    let member_as_reader = w.ids[1].clone_for_test();
    assert_eq!(
        w.grant(&owner, &member_as_reader).await.0,
        StatusCode::FORBIDDEN
    );

    assert_eq!(w.grant(&owner, &r(0)).await.0, StatusCode::OK);
    assert_eq!(w.grant(&owner, &r(1)).await.0, StatusCode::OK);
    let (status, body) = w.grant(&owner, &r(2)).await;
    assert_eq!(status, StatusCode::CONFLICT);
    assert_eq!(body, TOO_MANY_READERS.as_bytes());
    assert_eq!(
        w.grant(&w.ids[1].clone_for_test(), &r(0)).await.0,
        StatusCode::FORBIDDEN,
        "another member's reader isn't taken over"
    );
    assert_eq!(
        w.grant(&w.ids[1].clone_for_test(), &r(2)).await.0,
        StatusCode::OK,
        "the cap is per member"
    );
    assert_eq!(w.list(&owner).await.len(), 2);
    assert_eq!(
        w.list(&w.ids[1].clone_for_test()).await.len(),
        1,
        "a member sees only its own readers"
    );

    assert_eq!(w.revoke(&owner, &r(1)).await, StatusCode::OK);
    assert_eq!(
        w.grant(&owner, &r(3)).await.0,
        StatusCode::OK,
        "a revoked reader doesn't count"
    );
}

#[tokio::test]
async fn a_revoke_by_the_member_or_the_reader_leaves_a_tombstone() {
    let mut w = world(4).await;
    let owner = w.ids[0].clone_for_test();
    let (a, b) = (w.readers[0].clone_for_test(), w.readers[1].clone_for_test());
    assert_eq!(w.grant(&owner, &a).await.0, StatusCode::OK);
    assert_eq!(w.grant(&owner, &b).await.0, StatusCode::OK);
    let a_pub = *a.public();
    assert_eq!(
        w.send(&owner, Recipient::One(a_pub.sig_pk), Some(&a_pub))
            .await
            .0,
        StatusCode::OK
    );
    let before = w.relay.usage(&VAULT).unwrap();
    assert_eq!(before.deliveries, 1);

    assert_eq!(
        w.revoke(&w.ids[1].clone_for_test(), &a).await,
        StatusCode::FORBIDDEN,
        "another member can't unlink this computer"
    );
    assert_eq!(w.revoke(&owner, &a).await, StatusCode::OK);
    assert_eq!(w.revoke(&owner, &a).await, StatusCode::OK, "idempotent");
    let after = w.relay.usage(&VAULT).unwrap();
    assert_eq!(
        (after.deliveries, after.delivery_bytes),
        (0, 0),
        "the reader's inbox goes with it, counters too"
    );

    let (status, body) = w.read_log(&a).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    assert_eq!(body, READER_REVOKED.as_bytes());
    let (status, _) = w.inbox(&a).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    let owner_pub = *owner.public();
    let (status, body) = w
        .send(&a, Recipient::One(owner_pub.sig_pk), Some(&owner_pub))
        .await;
    assert_eq!(
        (status, body.as_slice()),
        (StatusCode::FORBIDDEN, READER_REVOKED.as_bytes())
    );
    let mine = MailboxesRead { timestamp: w.now() };
    let (_, body) = w.signed("/v1/mailboxes", &a, mine).await;
    assert!(decode_body::<MailboxesResponse>(&body)
        .unwrap()
        .mailboxes
        .is_empty());
    assert_eq!(
        w.grant(&owner, &a).await.0,
        StatusCode::FORBIDDEN,
        "a revoked key is never granted again"
    );
    let listed = w.list(&owner).await;
    assert!(listed
        .iter()
        .any(|r| r.reader.sig_pk == a_pub.sig_pk && r.revoked));

    assert_eq!(
        w.revoke(&b, &b).await,
        StatusCode::OK,
        "the reader unlinks itself"
    );
    let (status, body) = w.read_log(&b).await;
    assert_eq!(
        (status, body.as_slice()),
        (StatusCode::FORBIDDEN, READER_REVOKED.as_bytes())
    );

    let stranger = Identity::generate(&mut w.rng);
    let (status, body) = w.read_log(&stranger).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    assert_ne!(
        body,
        READER_REVOKED.as_bytes(),
        "a plain 403 isn't an unlink"
    );
}

#[tokio::test]
async fn tombstones_per_member_are_bounded() {
    let mut w = world(5).await;
    let owner = w.ids[0].clone_for_test();
    for _ in 0..20 {
        let r = Identity::generate(&mut w.rng);
        assert_eq!(w.grant(&owner, &r).await.0, StatusCode::OK);
        assert_eq!(w.revoke(&owner, &r).await, StatusCode::OK);
    }
    let rows: i64 = w.sql("SELECT COUNT(*) FROM readers");
    assert_eq!(rows, zafe_relay::MAX_READER_TOMBSTONES);
}

#[tokio::test]
async fn readers_go_when_their_members_seat_finishes_moving() {
    let mut w = world(6).await;
    let old = w.ids[1].clone_for_test();
    let reader = w.readers[0].clone_for_test();
    let gone = w.readers[1].clone_for_test();
    assert_eq!(w.grant(&old, &reader).await.0, StatusCode::OK);
    assert_eq!(w.grant(&old, &gone).await.0, StatusCode::OK);
    assert_eq!(w.revoke(&old, &gone).await, StatusCode::OK);
    let keep = w.readers[2].clone_for_test();
    assert_eq!(
        w.grant(&w.ids[0].clone_for_test(), &keep).await.0,
        StatusCode::OK
    );
    let reader_pub = *reader.public();
    assert_eq!(
        w.send(&old, Recipient::One(reader_pub.sig_pk), Some(&reader_pub))
            .await
            .0,
        StatusCode::OK
    );

    let new = Identity::generate(&mut w.rng);
    let approval = SeatMoveApproval {
        vault_id: VAULT,
        old: old.public().sig_pk,
        new: *new.public(),
        round: 0,
    };
    let replace = LabelledReplace {
        mailbox: VAULT,
        approval,
        approvals: vec![
            (w.ids[0].public().sig_pk, approval.sign(&w.ids[0]).unwrap()),
            (w.ids[2].public().sig_pk, approval.sign(&w.ids[2]).unwrap()),
        ],
    };
    assert_eq!(
        w.signed("/v1/mailbox/replace-labelled", &w.ids[0], replace)
            .await
            .0,
        StatusCode::OK
    );
    for i in [0, 2] {
        let finish = SeatFinish {
            mailbox: VAULT,
            vault_id: VAULT,
            move_id: approval.move_id(),
            old: approval.old,
            new: new.public().sig_pk,
        };
        let post = SeatFinishPost {
            finish,
            by: *w.ids[i].public(),
            signature: finish.sign(&w.ids[i]).unwrap(),
        };
        assert_eq!(
            w.call("/v1/seat/finish", encode_body(&post).unwrap())
                .await
                .0,
            StatusCode::OK
        );
    }
    let left: i64 = w.sql("SELECT COUNT(*) FROM readers");
    assert_eq!(left, 1, "only the other member's reader stays");
    assert_eq!(w.relay.usage(&VAULT).unwrap().deliveries, 0);
    let (status, body) = w.read_log(&reader).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    assert_ne!(body, READER_REVOKED.as_bytes());
    assert_eq!(w.read_log(&keep).await.0, StatusCode::OK);
}

#[tokio::test]
async fn readers_go_with_an_expired_mailbox_and_after_90_days_unseen() {
    let w = world_with(
        Quotas::none(),
        Expiry {
            idle_days: Some(365),
            unused_days: None,
        },
        7,
    )
    .await;
    let owner = w.ids[0].clone_for_test();
    let (seen, idle) = (w.readers[0].clone_for_test(), w.readers[1].clone_for_test());
    assert_eq!(w.grant(&owner, &seen).await.0, StatusCode::OK);
    assert_eq!(w.grant(&owner, &idle).await.0, StatusCode::OK);
    for _ in 0..3 {
        w.advance(30 * DAY);
        assert_eq!(w.read_log(&seen).await.0, StatusCode::OK);
    }
    w.advance(DAY);
    w.relay.prune().unwrap();
    let listed = w.list(&owner).await;
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].reader.sig_pk, seen.public().sig_pk);
    assert_eq!(w.read_log(&idle).await.0, StatusCode::FORBIDDEN);
    assert_eq!(w.read_log(&seen).await.0, StatusCode::OK);

    w.advance(400 * DAY);
    assert_eq!(w.relay.expire().unwrap(), 1);
    let left: i64 = w.sql("SELECT COUNT(*) FROM readers");
    assert_eq!(left, 0, "delete_mailbox takes the readers");
}

#[tokio::test]
async fn a_reader_never_extends_a_mailboxs_life_nor_changes_its_counters() {
    let mut w = world(8).await;
    let owner = w.ids[0].clone_for_test();
    let reader = w.readers[0].clone_for_test();
    assert_eq!(w.grant(&owner, &reader).await.0, StatusCode::OK);
    let reader_pub = *reader.public();
    assert_eq!(
        w.send(&owner, Recipient::One(reader_pub.sig_pk), Some(&reader_pub))
            .await
            .0,
        StatusCode::OK
    );
    let state = |w: &World| -> (i64, i64) {
        (
            w.sql("SELECT last_seen_day FROM mailboxes"),
            w.sql("SELECT shared FROM mailboxes"),
        )
    };
    let before = state(&w);
    let usage = w.relay.usage(&VAULT).unwrap();
    w.advance(10 * DAY);
    assert_eq!(w.read_log(&reader).await.0, StatusCode::OK);
    assert_eq!(w.inbox(&reader).await.0, StatusCode::OK);
    let members = MembersRead {
        mailbox: VAULT,
        timestamp: w.now(),
    };
    assert_eq!(
        w.signed("/v1/mailbox/info", &reader, members).await.0,
        StatusCode::OK
    );
    let wait = WaitRequest {
        mailbox: VAULT,
        log_len: 0,
        inbox_after: 0,
        max_wait_secs: 0,
        timestamp: w.now(),
    };
    assert_eq!(w.signed("/v1/wait", &reader, wait).await.0, StatusCode::OK);
    let owner_pub = *owner.public();
    assert_eq!(
        w.send(&reader, Recipient::One(owner_pub.sig_pk), Some(&owner_pub))
            .await
            .0,
        StatusCode::OK
    );
    assert_eq!(state(&w), before, "readers don't touch the mailbox");
    let after = w.relay.usage(&VAULT).unwrap();
    assert_eq!(after.log_bytes, usage.log_bytes);
    assert_eq!(after.deliveries, usage.deliveries + 1, "only its own send");
    let seen: i64 = w.sql("SELECT last_seen_day FROM readers");
    assert_eq!(seen, ((T0 + 10 * DAY) / DAY) as i64);
}

#[tokio::test]
async fn a_readers_drafts_fill_only_its_own_pair() {
    let mut w = world_with(Quotas::hosted(), Expiry::none(), 9).await;
    let owner = w.ids[0].clone_for_test();
    let reader = w.readers[0].clone_for_test();
    assert_eq!(w.grant(&owner, &reader).await.0, StatusCode::OK);
    let owner_pub = *owner.public();
    let to = Recipient::One(owner_pub.sig_pk);
    for _ in 0..256 {
        assert_eq!(
            w.send_kind(&reader, to, Some(&owner_pub), Kind::Draft)
                .await
                .0,
            StatusCode::OK
        );
    }
    let (status, body) = w
        .send_kind(&reader, to, Some(&owner_pub), Kind::Draft)
        .await;
    assert_eq!(status, StatusCode::INSUFFICIENT_STORAGE);
    assert_eq!(body, zafe_proto::relay::RECIPIENT_FULL.as_bytes());
    let other = w.ids[1].clone_for_test();
    assert_eq!(
        w.send(&other, Recipient::One(owner_pub.sig_pk), Some(&owner_pub))
            .await
            .0,
        StatusCode::OK,
        "other members still reach the owner"
    );
}

#[tokio::test]
async fn reader_signatures_are_checked_before_the_mailbox_is_looked_up() {
    let w = world(10).await;
    let owner = &w.ids[0];
    let grant = ReaderGrant {
        mailbox: [7; 16],
        vault_id: [7; 16],
        reader: *w.readers[0].public(),
        timestamp: w.now(),
    };
    let mut forged = Signed::new(owner, grant).unwrap();
    forged.signature[0] ^= 1;
    let (status, _) = w.call("/v1/reader/grant", forged.to_bytes().unwrap()).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    let revoke = ReaderRevoke {
        mailbox: [7; 16],
        reader: w.readers[0].public().sig_pk,
        timestamp: w.now(),
    };
    let mut forged = Signed::new(owner, revoke).unwrap();
    forged.signature[0] ^= 1;
    let (status, _) = w
        .call("/v1/reader/revoke", forged.to_bytes().unwrap())
        .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    let (status, _) = w.grant(owner, &w.readers[0]).await;
    assert_eq!(status, StatusCode::OK);
    let unknown = ReaderGrant {
        mailbox: [7; 16],
        vault_id: [7; 16],
        reader: *w.readers[1].public(),
        timestamp: w.now(),
    };
    let (status, body) = w.signed("/v1/reader/grant", owner, unknown).await;
    assert_eq!(
        (status, body.as_slice()),
        (
            StatusCode::NOT_FOUND,
            zafe_proto::relay::UNKNOWN_MAILBOX.as_bytes()
        )
    );
}

#[tokio::test]
async fn a_vault_only_its_readers_use_still_expires() {
    let w = world_with(
        Quotas::none(),
        Expiry {
            idle_days: Some(30),
            unused_days: None,
        },
        11,
    )
    .await;
    let owner = w.ids[0].clone_for_test();
    let reader = w.readers[0].clone_for_test();
    assert_eq!(w.grant(&owner, &reader).await.0, StatusCode::OK);
    for _ in 0..4 {
        w.advance(10 * DAY);
        assert_eq!(w.read_log(&reader).await.0, StatusCode::OK);
        let wait = WaitRequest {
            mailbox: VAULT,
            log_len: 0,
            inbox_after: 0,
            max_wait_secs: 0,
            timestamp: w.now(),
        };
        assert_eq!(w.signed("/v1/wait", &reader, wait).await.0, StatusCode::OK);
    }
    assert_eq!(w.relay.expire().unwrap(), 1, "readers keep nothing alive");
}

const BIG: usize = 900 * 1024;

async fn fill_pair(w: &mut World, from: &Identity, to: &IdentityPublic, kind: Kind) -> u64 {
    let mut sent = 0;
    loop {
        let (status, _) = w
            .send_sized(from, Recipient::One(to.sig_pk), Some(to), kind, BIG)
            .await;
        match status {
            StatusCode::OK => sent += 1,
            StatusCode::INSUFFICIENT_STORAGE => return sent,
            other => panic!("{other}"),
        }
    }
}

#[tokio::test]
async fn churned_readers_leave_nothing_behind_and_never_fill_the_vault() {
    let mut w = world_with(Quotas::hosted(), Expiry::none(), 11).await;
    let owner = w.ids[0].clone_for_test();
    let owner_pub = *owner.public();
    let cap = Quotas::hosted().delivery_bytes.unwrap();
    let rounds = cap / Quotas::hosted().pair_bytes.unwrap() + 2;
    for round in 0..rounds {
        let reader = Identity::generate(&mut w.rng);
        let reader_pub = *reader.public();
        assert_eq!(w.grant(&owner, &reader).await.0, StatusCode::OK);
        let kind = match round % 2 {
            0 => Kind::Draft,
            _ => Kind::LinkHello,
        };
        assert!(fill_pair(&mut w, &reader, &owner_pub, kind).await > 0);
        assert!(fill_pair(&mut w, &owner, &reader_pub, Kind::LinkMaterial).await > 0);
        let by = match round % 2 {
            0 => &owner,
            _ => &reader,
        };
        assert_eq!(w.revoke(by, &reader).await, StatusCode::OK);
        let usage = w.relay.usage(&VAULT).unwrap();
        assert_eq!(usage.deliveries, 0, "round {round}");
        assert_eq!(usage.delivery_bytes, 0, "round {round}");
    }
    let counts: i64 = w.sql("SELECT COUNT(*) FROM inbox_counts");
    assert_eq!(counts, 0);
    let seqs: i64 = w.sql("SELECT COUNT(*) FROM sender_seqs");
    assert_eq!(seqs, 1, "only the owner's own sends keep a seq");
    let other = w.ids[1].clone_for_test();
    assert_eq!(
        w.send_sized(
            &other,
            Recipient::One(owner_pub.sig_pk),
            Some(&owner_pub),
            Kind::Approval,
            BIG
        )
        .await
        .0,
        StatusCode::OK,
        "every member still writes"
    );
}

#[tokio::test]
async fn a_readers_sends_count_against_its_members_share() {
    let pair = 4 * (BIG as u64 + 4096);
    let quotas = Quotas {
        envelopes_per_pair: None,
        pair_bytes: Some(pair),
        delivery_bytes: Some(3 * pair),
        log_bytes: None,
        mailboxes_per_key: None,
        db_bytes: None,
    };
    let mut w = world_with(quotas, Expiry::none(), 12).await;
    let owner = w.ids[0].clone_for_test();
    let owner_pub = *owner.public();
    let (a, b) = (w.readers[0].clone_for_test(), w.readers[1].clone_for_test());
    for r in [&a, &b] {
        assert_eq!(w.grant(&owner, r).await.0, StatusCode::OK);
    }
    let from_a = fill_pair(&mut w, &a, &owner_pub, Kind::Draft).await;
    let from_b = fill_pair(&mut w, &b, &owner_pub, Kind::Draft).await;
    assert_eq!(from_a, 4);
    assert_eq!(from_b, 2, "the second reader meets its member's half");
    let other_pub = *w.ids[1].public();
    let (status, _) = w
        .send_sized(
            &owner,
            Recipient::One(other_pub.sig_pk),
            Some(&other_pub),
            Kind::Approval,
            BIG,
        )
        .await;
    assert_eq!(
        status,
        StatusCode::INSUFFICIENT_STORAGE,
        "nor can the member itself go past it"
    );
    let three = w.ids[2].clone_for_test();
    assert_eq!(
        w.send_sized(
            &three,
            Recipient::One(other_pub.sig_pk),
            Some(&other_pub),
            Kind::Approval,
            BIG
        )
        .await
        .0,
        StatusCode::OK,
        "another member keeps its own half"
    );
}

#[tokio::test]
async fn pruning_an_unseen_reader_takes_its_messages_and_counters() {
    let mut w = world(13).await;
    let owner = w.ids[0].clone_for_test();
    let owner_pub = *owner.public();
    let reader = w.readers[0].clone_for_test();
    let reader_pub = *reader.public();
    assert_eq!(w.grant(&owner, &reader).await.0, StatusCode::OK);
    assert_eq!(
        w.send(&reader, Recipient::One(owner_pub.sig_pk), Some(&owner_pub))
            .await
            .0,
        StatusCode::OK
    );
    assert_eq!(
        w.send(&owner, Recipient::One(reader_pub.sig_pk), Some(&reader_pub))
            .await
            .0,
        StatusCode::OK
    );
    w.advance(91 * DAY);
    w.relay.prune().unwrap();
    let usage = w.relay.usage(&VAULT).unwrap();
    assert_eq!((usage.deliveries, usage.delivery_bytes), (0, 0));
    let counts: i64 = w.sql("SELECT COUNT(*) FROM inbox_counts");
    assert_eq!(counts, 0);
    let seqs: i64 = w.sql("SELECT COUNT(*) FROM sender_seqs");
    assert_eq!(seqs, 1, "only the owner's seq is left");
    let readers: i64 = w.sql("SELECT COUNT(*) FROM readers");
    assert_eq!(readers, 0);
}

#[tokio::test]
async fn a_reader_neither_sets_the_threshold_nor_touches_a_members_push_token() {
    let w = world(14).await;
    let owner = w.ids[0].clone_for_test();
    let reader = w.readers[0].clone_for_test();
    assert_eq!(w.grant(&owner, &reader).await.0, StatusCode::OK);
    let threshold = SetThreshold {
        mailbox: VAULT,
        threshold: 1,
    };
    assert_eq!(
        w.signed("/v1/mailbox/threshold", &reader, threshold)
            .await
            .0,
        StatusCode::FORBIDDEN
    );
    let push = RegisterPush {
        mailbox: VAULT,
        platform: PushPlatform::Fcm,
        token: "phone".into(),
    };
    assert_eq!(
        w.signed("/v1/push/register", &owner, push).await.0,
        StatusCode::OK
    );
    let forget = zafe_proto::relay::ForgetPush {
        mailbox: VAULT,
        timestamp: w.now(),
    };
    w.signed("/v1/push/forget", &reader, forget).await;
    let tokens: i64 = w.sql("SELECT COUNT(*) FROM push_tokens");
    assert_eq!(tokens, 1, "forget removes only the signer's own token");
}

#[tokio::test]
async fn a_non_member_learns_nothing_about_the_vault_id_from_a_grant() {
    let w = world(15).await;
    let stranger = w.readers[2].clone_for_test();
    let reader = w.readers[0].clone_for_test();
    for vault_id in [VAULT, [9; 16]] {
        let grant = ReaderGrant {
            mailbox: VAULT,
            vault_id,
            reader: *reader.public(),
            timestamp: w.now(),
        };
        assert_eq!(
            w.signed("/v1/reader/grant", &stranger, grant).await.0,
            StatusCode::FORBIDDEN
        );
    }
}
