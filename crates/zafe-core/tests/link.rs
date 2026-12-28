pub mod common;

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use common::relay_vault::{start_relay_with, vault, vault_at, vault_on};
use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    link::{
        self,
        computer::{self, PendingLink, Pinned},
        phone, LinkCode, LinkError, LinkMessage, MaterialBody,
    },
    log_cache::LogCache,
    node::{load_state, set_name, LogAnchor, NodeError, VaultMaterial},
    relay_client::{RelayClient, RelayClientError},
    view::{ViewMaterial, ViewRelay},
};
use zafe_proto::{Identity, IdentityPublic, MailboxId};

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs()
}

fn pd(dir: &std::path::Path, me: &Identity) -> std::path::PathBuf {
    dir.join(hex::encode(me.public().sig_pk))
}

async fn phone_words(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    code: &LinkCode,
) -> Option<String> {
    for _ in 0..50 {
        if let Some(w) = phone::await_words(relay, me, m, code).await.unwrap() {
            return Some(w);
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    None
}

fn computer_client(url: &str, dir: &std::path::Path) -> RelayClient {
    RelayClient::new(url).with_log_cache(Some(LogCache::in_dir(dir.join("computer-log"))))
}

async fn hello(relay: &RelayClient, pending: &PendingLink) -> Option<Pinned> {
    for _ in 0..50 {
        if let Some(p) = computer::await_hello(relay, pending, now()).await.unwrap() {
            return Some(p);
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    None
}

async fn material(relay: &RelayClient, pending: &PendingLink, pinned: &Pinned) -> ViewMaterial {
    let confirmed = pinned.clone().words_match();
    for _ in 0..50 {
        if let Some(v) = computer::await_material(relay, pending, &confirmed)
            .await
            .unwrap()
        {
            return v;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("no view material");
}

struct Linked {
    computer: RelayClient,
    pending: PendingLink,
    view: ViewMaterial,
}

async fn link_computer(
    phone_relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    dir: &std::path::Path,
) -> Linked {
    let computer = computer_client(phone_relay.base_url(), dir);
    let mut rng = StdRng::seed_from_u64(40);
    let pending = PendingLink::new(phone_relay.base_url(), now(), &mut rng).unwrap();
    let code = LinkCode::decode(&pending.code().encode()).unwrap();
    let state = pd(dir, me);
    phone::grant(phone_relay, me, m, &code, &state, now())
        .await
        .unwrap();
    assert_eq!(
        phone::pending_grants(&state, me, m).unwrap(),
        vec![code.reader],
        "the grant is on record before the person decides"
    );
    let pinned = hello(&computer, &pending).await.expect("hello");
    let words = phone_words(phone_relay, me, m, &code).await;
    assert_eq!(
        Some(&pinned.words),
        words.as_ref(),
        "both screens show the same words"
    );
    assert_eq!(pinned.member, *me.public());
    let mut sent = false;
    for _ in 0..50 {
        if phone::send_material(phone_relay, me, m, &code, &state)
            .await
            .unwrap()
        {
            sent = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(sent, "the computer's key arrived");
    assert!(phone::pending_grants(&state, me, m).unwrap().is_empty());
    let view = material(&computer, &pending, &pinned).await;
    Linked {
        computer,
        pending,
        view,
    }
}

#[tokio::test]
async fn a_computer_links_end_to_end_and_reads_the_vault() {
    let (relay, ids, materials) = vault(2, 3).await;
    let dir = tempfile::tempdir().unwrap();
    let linked = link_computer(&relay, &ids[0], &materials[0], dir.path()).await;
    let view = &linked.view;
    assert_eq!(view.descriptor, materials[0].descriptor);
    assert_eq!(view.ids(), materials[0].ids());
    assert_eq!(view.owner, *ids[0].public());
    assert_eq!(
        ViewMaterial::from_bytes(&view.to_bytes().unwrap()).unwrap(),
        *view
    );
    assert!(
        VaultMaterial::from_bytes(&view.to_bytes().unwrap()).is_err(),
        "view material never decodes as vault material"
    );

    let mut rng = StdRng::seed_from_u64(2);
    set_name(&relay, &ids[1], &materials[1], "Bob", &mut rng)
        .await
        .unwrap();
    let me = linked.pending.identity();
    let (chain, state) = computer::load_view(&linked.computer, me, view)
        .await
        .unwrap();
    let (member_chain, _) = load_state(&relay, &ids[0], &materials[0]).await.unwrap();
    assert_eq!(chain.head(), member_chain.head());
    assert_eq!(state.names[&ids[1].public().sig_pk], "Bob");

    let status = || {
        let copy = linked.computer.log_cache().unwrap();
        copy.relay_status(&view.descriptor.vault_id)
    };
    assert!(status().last_reached.is_some());
    assert_eq!(status().unreachable_since, None);
    let dead = linked.computer.at("http://127.0.0.1:1");
    assert!(computer::load_view(&dead, me, view).await.is_err());
    assert!(
        status().unreachable_since.is_some(),
        "the computer knows since when its server is down"
    );

    let listed = phone::linked(&relay, &ids[0], &materials[0]).await.unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].reader, *me.public());
    assert!(phone::linked(&relay, &ids[1], &materials[1])
        .await
        .unwrap()
        .is_empty());

    let bare = RelayClient::new(relay.base_url()).with_log_cache(None);
    assert!(
        computer::load_view(&bare, me, view).await.is_err(),
        "no copy, no rollback check: refused"
    );

    let state = pd(dir.path(), &ids[0]);
    phone::unlink(&relay, &ids[0], &materials[0], &me.public().sig_pk, &state)
        .await
        .unwrap();
    let err = computer::load_view(&linked.computer, me, view)
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Relay(RelayClientError::ReaderRevoked)),
        "{err:?}"
    );
}

#[tokio::test]
async fn a_substituted_hello_is_ignored() {
    let (relay, ids, materials) = vault(2, 3).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(41);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();

    let (other_ids, other_materials) = vault_at(&relay, 2, 2, 900).await;
    let guessed = LinkCode {
        secret: [0x11; 32],
        ..code.clone()
    };
    phone::grant(
        &relay,
        &other_ids[0],
        &other_materials[0],
        &guessed,
        &pd(dir.path(), &other_ids[0]),
        now(),
    )
    .await
    .unwrap();
    assert_eq!(
        computer::await_hello(&computer, &pending, now())
            .await
            .unwrap(),
        None,
        "a hello without the code's secret is dropped"
    );
    phone::grant(
        &relay,
        &ids[0],
        &materials[0],
        &code,
        &pd(dir.path(), &ids[0]),
        now(),
    )
    .await
    .unwrap();
    let pinned = hello(&computer, &pending).await.unwrap();
    assert_eq!(pinned.member, *ids[0].public());
    let words = phone_words(&relay, &ids[0], &materials[0], &code).await;
    assert_eq!(Some(pinned.words), words);
}

#[tokio::test]
async fn a_hello_from_someone_who_saw_the_code_gives_other_words() {
    let (relay, ids, materials) = vault(2, 3).await;
    let (other_ids, other_materials) = vault_at(&relay, 2, 2, 901).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(42);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (thief, thief_m) = (&other_ids[0], &other_materials[0]);

    let ground = link::words(&code, thief.public(), thief_m.ids(), &[0; 32]);
    phone::grant(&relay, thief, thief_m, &code, &pd(dir.path(), thief), now())
        .await
        .unwrap();
    let pinned = hello(&computer, &pending).await.unwrap();
    assert_eq!(pinned.member, *thief.public());
    assert_ne!(
        pinned.words, ground,
        "the computer's words take a value it picks only after pinning the hello"
    );
    assert_eq!(
        phone_words(&relay, thief, thief_m, &code).await,
        Some(pinned.words.clone())
    );

    let honest = pd(dir.path(), &ids[0]);
    phone::grant(&relay, &ids[0], &materials[0], &code, &honest, now())
        .await
        .unwrap();
    assert_eq!(
        phone::await_words(&relay, &ids[0], &materials[0], &code)
            .await
            .unwrap(),
        None,
        "a phone the computer didn't pin shows no words"
    );
    let regrind = zafe_core::node::VaultIds {
        vault: [0x5A; 16],
        ..thief_m.ids()
    };
    let again = LinkMessage::Hello {
        member: *thief.public(),
        vault_id: regrind.vault,
        label: thief_m.label(),
        mac: link::hello_mac(&code, thief.public(), regrind),
    };
    send_raw(&relay, thief, &code.reader, thief_m.label(), &again).await;
    let err = computer::await_material(&computer, &pending, &pinned.clone().words_match())
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Link(LinkError::Contested)),
        "a second hello once the words are shown stops the link: {err:?}"
    );
    computer::abandon(&computer, &pending, Some(&pinned))
        .await
        .unwrap();
    for (who, m) in [(thief, thief_m), (&ids[0], &materials[0])] {
        let listed = phone::linked(&relay, who, m).await.unwrap();
        assert!(
            listed.iter().all(|r| r.revoked),
            "the computer let go of both vaults"
        );
    }
    phone::refuse(&relay, &ids[0], &materials[0], &code, &honest)
        .await
        .unwrap();
    assert!(phone::pending_grants(&honest, &ids[0], &materials[0])
        .unwrap()
        .is_empty());

    let race = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let race_code = race.code().clone();
    phone::grant(
        &relay,
        &other_ids[1],
        &other_materials[1],
        &race_code,
        &pd(dir.path(), &other_ids[1]),
        now(),
    )
    .await
    .unwrap();
    phone::grant(
        &relay,
        &ids[1],
        &materials[1],
        &race_code,
        &pd(dir.path(), &ids[1]),
        now(),
    )
    .await
    .unwrap();
    let err = computer::await_hello(&computer, &race, now())
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Link(LinkError::Contested)),
        "{err:?}"
    );

    let other_server = RelayClient::new("http://127.0.0.1:9");
    let elsewhere = phone::grant(
        &other_server,
        &ids[1],
        &materials[1],
        &code,
        &pd(dir.path(), &ids[1]),
        now(),
    )
    .await
    .unwrap_err();
    assert!(
        matches!(elsewhere, NodeError::Link(LinkError::OtherServer { .. })),
        "a code for another server is refused before anything is sent: {elsewhere:?}"
    );
    let late = phone::grant(
        &relay,
        &ids[2],
        &materials[2],
        &code,
        &pd(dir.path(), &ids[2]),
        code.expires + link::CODE_CLOCK_SKEW_SECS,
    )
    .await
    .unwrap_err();
    assert!(
        matches!(late, NodeError::Link(LinkError::Expired)),
        "{late:?}"
    );
    let err = computer::await_hello(&computer, &pending, code.expires)
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Link(LinkError::Expired)),
        "{err:?}"
    );
}

#[tokio::test]
async fn view_material_has_no_member_seeds() {
    let (relay, ids, materials) = vault(2, 2).await;
    let m = &materials[0];
    let view = phone::view_of(m, relay.base_url(), ids[0].public());
    let ViewMaterial {
        descriptor,
        log_key_epoch,
        log_key,
        relay: ViewRelay { url, label },
        owner,
        before,
    } = view.clone();
    assert!(before.is_none());
    assert_eq!(descriptor, m.descriptor);
    assert_eq!((log_key_epoch, log_key), (m.log_key_epoch, m.log_key));
    assert_eq!((url.as_str(), label), (relay.base_url(), m.label()));
    assert_eq!(owner, *ids[0].public());
    let bytes = view.to_bytes().unwrap();
    let seeds = ids[0].seeds().to_bytes();
    assert!(!bytes.windows(seeds.len()).any(|w| w == seeds));
    assert!(!format!("{view:?}").contains(&hex::encode(m.log_key)));
    view_material_converts_to_no_vault_material();
}

fn view_material_converts_to_no_vault_material() {
    trait AmbiguousIfInto<A> {
        fn check() {}
    }
    impl<T> AmbiguousIfInto<()> for T {}
    struct ViaInto;
    impl<T: Into<VaultMaterial>> AmbiguousIfInto<ViaInto> for T {}
    trait AmbiguousIfRef<A> {
        fn check() {}
    }
    impl<T> AmbiguousIfRef<()> for T {}
    struct ViaRef;
    impl<T: AsRef<VaultMaterial>> AmbiguousIfRef<ViaRef> for T {}
    trait AmbiguousIfDeref<A> {
        fn check() {}
    }
    impl<T> AmbiguousIfDeref<()> for T {}
    struct ViaDeref;
    impl<T: core::ops::Deref<Target = VaultMaterial>> AmbiguousIfDeref<ViaDeref> for T {}
    trait AmbiguousIfBorrow<A> {
        fn check() {}
    }
    impl<T> AmbiguousIfBorrow<()> for T {}
    struct ViaBorrow;
    impl<T: core::borrow::Borrow<VaultMaterial>> AmbiguousIfBorrow<ViaBorrow> for T {}
    <ViewMaterial as AmbiguousIfInto<_>>::check();
    <ViewMaterial as AmbiguousIfRef<_>>::check();
    <ViewMaterial as AmbiguousIfDeref<_>>::check();
    <ViewMaterial as AmbiguousIfBorrow<_>>::check();
}

#[test]
fn the_computer_side_never_names_vault_material() {
    for (file, source) in [
        ("view.rs", include_str!("../src/view.rs")),
        ("link/computer.rs", include_str!("../src/link/computer.rs")),
        ("link.rs", include_str!("../src/link.rs")),
        ("link/watch.rs", include_str!("../src/link/watch.rs")),
    ] {
        for banned in [
            "VaultMaterial",
            "MemberSeed",
            "member_seed",
            "own_key",
            "Desk",
        ] {
            assert!(!source.contains(banned), "{file} names {banned}");
        }
    }
}

#[tokio::test]
async fn view_material_whose_anchor_the_log_misses_is_refused() {
    let (relay, ids, materials) = vault(2, 2).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(43);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    phone::grant(&relay, me, m, &code, &pd(dir.path(), me), now())
        .await
        .unwrap();
    let confirmed = hello(&computer, &pending).await.unwrap().words_match();
    let (chain, _) = load_state(&relay, me, m).await.unwrap();

    for (anchor, wanted) in [
        (
            LogAnchor {
                head: [0xAA; 32],
                ..LogAnchor::of(&chain)
            },
            "forked",
        ),
        (
            LogAnchor {
                len: chain.len() + 5,
                ..LogAnchor::of(&chain)
            },
            "rolled back",
        ),
        (
            LogAnchor {
                len: 0,
                ..LogAnchor::of(&chain)
            },
            "empty",
        ),
    ] {
        send_forged_material(&relay, me, m, &pending, anchor).await;
        let err = computer::await_material(&computer, &pending, &confirmed)
            .await
            .unwrap_err();
        let ok = match wanted {
            "forked" => matches!(err, NodeError::RelayForked { .. }),
            "rolled back" => matches!(err, NodeError::RelayRolledBack { .. }),
            _ => matches!(err, NodeError::Link(LinkError::BadMaterial(_))),
        };
        assert!(ok, "{wanted}: {err:?}");
        assert!(
            computer
                .log_cache()
                .unwrap()
                .read(&m.descriptor.vault_id)
                .unwrap()
                .is_empty(),
            "{wanted}: no copy is saved"
        );
        let inbox = link::read(&computer, pending.identity(), m.label(), me.public())
            .await
            .unwrap();
        let cursors: Vec<u64> = inbox.messages.iter().map(|r| r.cursor).collect();
        link::ack(&computer, pending.identity(), m.label(), &cursors)
            .await
            .unwrap();
    }
}

async fn send_forged_material(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    pending: &PendingLink,
    anchor: LogAnchor,
) {
    let view = phone::view_of(m, relay.base_url(), me.public());
    send_view(relay, me, m, pending, &view, anchor).await;
}

async fn send_view(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    pending: &PendingLink,
    view: &ViewMaterial,
    anchor: LogAnchor,
) {
    let code = pending.code();
    let body = MaterialBody {
        view: view.to_bytes().unwrap(),
        anchor,
    };
    let key = zafe_core::pq::PqKeys::derive(pending.identity().seeds())
        .public()
        .clone();
    let context = link::material_context(&code.reader, me.public(), m.ids());
    let sealed = key.seal(
        &context,
        &postcard::to_allocvec(&body).unwrap(),
        &mut rand::rngs::OsRng,
    );
    let message = LinkMessage::Material { sealed }.to_padded();
    let env = zafe_proto::Envelope::sealed(
        me,
        &code.reader,
        m.label(),
        next_seq(),
        zafe_proto::Kind::LinkMaterial,
        &message,
        &mut rand::rngs::OsRng,
    )
    .unwrap();
    relay.send(me, &env).await.unwrap();
}

fn next_seq() -> u64 {
    zafe_core::node::SeqCounter::default().next_seq()
}

#[tokio::test]
async fn a_readers_copy_refuses_a_rolled_back_relay() {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let (relay, ids, materials) = vault_on(zafe_relay::Relay::open(&db).unwrap(), 2, 3).await;
    let linked = link_computer(&relay, &ids[0], &materials[0], dir.path()).await;
    let me = linked.pending.identity();
    let snap = dir.path().join("old.db");
    rusqlite::Connection::open(&db)
        .unwrap()
        .execute("VACUUM INTO ?1", [snap.to_str().unwrap()])
        .unwrap();
    let mut rng = StdRng::seed_from_u64(3);
    for (i, name) in [(1, "Bob"), (2, "Carol")] {
        set_name(&relay, &ids[i], &materials[i], name, &mut rng)
            .await
            .unwrap();
    }
    let (chain, _) = computer::load_view(&linked.computer, me, &linked.view)
        .await
        .unwrap();
    let old = start_relay_with(zafe_relay::Relay::open(&snap).unwrap()).await;
    let rewound =
        RelayClient::new(old.base_url()).with_log_cache(linked.computer.log_cache().cloned());
    let err = computer::load_view(&rewound, me, &linked.view)
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::RelayRolledBack { local_len } if local_len == chain.len()),
        "{err:?}"
    );
}

async fn send_raw(
    relay: &RelayClient,
    me: &Identity,
    to: &IdentityPublic,
    label: MailboxId,
    message: &LinkMessage,
) {
    send_kind(relay, me, to, label, message.kind(), &message.to_padded()).await;
}

async fn send_kind(
    relay: &RelayClient,
    me: &Identity,
    to: &IdentityPublic,
    label: MailboxId,
    kind: zafe_proto::Kind,
    body: &[u8],
) {
    let env = zafe_proto::Envelope::sealed(
        me,
        to,
        label,
        next_seq(),
        kind,
        body,
        &mut rand::rngs::OsRng,
    )
    .unwrap();
    relay.send(me, &env).await.unwrap();
}

fn inject(
    db: &std::path::Path,
    label: MailboxId,
    to: &[u8; 32],
    from: &[u8; 32],
    env: &[u8],
) -> u64 {
    let c = rusqlite::Connection::open(db).unwrap();
    let cursor: i64 = c
        .query_row(
            "SELECT next_cursor FROM mailboxes WHERE id = ?1",
            [&label[..]],
            |r| r.get(0),
        )
        .unwrap();
    c.execute(
        "INSERT INTO deliveries (mailbox, cursor, recipient, envelope, created_at, sender)
         VALUES (?1, ?2, ?3, ?4, 0, ?5)",
        rusqlite::params![&label[..], cursor, &to[..], env, &from[..]],
    )
    .unwrap();
    c.execute(
        "UPDATE mailboxes SET next_cursor = next_cursor + 1 WHERE id = ?1",
        [&label[..]],
    )
    .unwrap();
    cursor as u64
}

fn last_delivery(db: &std::path::Path, to: &[u8; 32], from: &[u8; 32]) -> Vec<u8> {
    rusqlite::Connection::open(db)
        .unwrap()
        .query_row(
            "SELECT envelope FROM deliveries WHERE recipient = ?1 AND sender = ?2
             ORDER BY cursor DESC LIMIT 1",
            [&to[..], &from[..]],
            |r| r.get(0),
        )
        .unwrap()
}

#[tokio::test]
async fn only_the_pinned_phone_is_read() {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let (relay, ids, materials) = vault_on(zafe_relay::Relay::open(&db).unwrap(), 2, 3).await;
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(45);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    let state = pd(dir.path(), me);
    phone::grant(&relay, me, m, &code, &state, now())
        .await
        .unwrap();
    let pinned = hello(&computer, &pending).await.unwrap();
    let label: MailboxId = pinned.ids.label;
    assert_eq!(label, m.label());
    let reader = code.reader.sig_pk;

    let stranger = &ids[1];
    let forged = phone::view_of(&materials[1], relay.base_url(), stranger.public());
    let key = zafe_core::pq::PqKeys::derive(pending.identity().seeds())
        .public()
        .clone();
    let body = MaterialBody {
        view: forged.to_bytes().unwrap(),
        anchor: LogAnchor::of(&load_state(&relay, stranger, &materials[1]).await.unwrap().0),
    };
    let sealed = key.seal(
        &link::material_context(&code.reader, stranger.public(), m.ids()),
        &postcard::to_allocvec(&body).unwrap(),
        &mut rand::rngs::OsRng,
    );
    let foreign = zafe_proto::Envelope::sealed(
        stranger,
        &code.reader,
        label,
        next_seq(),
        zafe_proto::Kind::LinkMaterial,
        &LinkMessage::Material { sealed }.to_padded(),
        &mut rand::rngs::OsRng,
    )
    .unwrap()
    .to_bytes()
    .unwrap();
    let foreign_at = inject(&db, label, &reader, &stranger.public().sig_pk, &foreign);
    send_kind(
        &relay,
        me,
        &code.reader,
        label,
        zafe_proto::Kind::SafetyReveal,
        &LinkMessage::Sync { names: vec![] }.to_padded(),
    )
    .await;

    let inbox = link::read(&computer, pending.identity(), label, stranger.public())
        .await
        .unwrap();
    assert_eq!(inbox.messages.len(), 1, "the foreign envelope is there");
    assert!(
        computer::await_material(&computer, &pending, &pinned.clone().words_match())
            .await
            .unwrap()
            .is_none(),
        "a stranger's material is never taken"
    );

    assert!(phone::send_material(&relay, me, m, &code, &state)
        .await
        .unwrap());
    let replayed = last_delivery(&db, &reader, &me.public().sig_pk);
    let replayed_at = inject(&db, label, &reader, &me.public().sig_pk, &replayed);
    let view = material(&computer, &pending, &pinned).await;
    assert_eq!(view.owner, *me.public());
    assert_eq!(view.ids(), m.ids());
    let left: Vec<u64> = computer
        .inbox(pending.identity(), label, 0)
        .await
        .unwrap()
        .iter()
        .map(|(c, _)| *c)
        .collect();
    assert!(
        left.contains(&foreign_at),
        "another sender's envelope is left alone"
    );
    assert!(!left.contains(&replayed_at), "a repeated seq is dropped");
    assert_eq!(
        left.len(),
        2,
        "the non-link kind stays unread too: {left:?}"
    );
}

#[tokio::test]
async fn a_computer_lets_go_before_it_has_the_material() {
    let (relay, ids, materials) = vault(2, 2).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(47);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    let state = pd(dir.path(), me);
    phone::grant(&relay, me, m, &code, &state, now())
        .await
        .unwrap();
    let pinned = hello(&computer, &pending).await.unwrap();
    computer::abandon(&computer, &pending, Some(&pinned))
        .await
        .unwrap();
    computer::abandon(&computer, &pending, Some(&pinned))
        .await
        .unwrap();
    let err = phone::send_material(&relay, me, m, &code, &state)
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Relay(RelayClientError::ReaderRevoked)),
        "the phone learns the computer let go: {err:?}"
    );
    let err = computer::await_material(&computer, &pending, &pinned.words_match())
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Relay(RelayClientError::ReaderRevoked)),
        "{err:?}"
    );
    assert_eq!(phone::pending_grants(&state, me, m).unwrap().len(), 1);
    assert_eq!(
        phone::revoke_pending(&relay, me, m, &state).await.unwrap(),
        1
    );
    assert!(phone::pending_grants(&state, me, m).unwrap().is_empty());

    let late = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    phone::grant(&relay, me, m, late.code(), &state, now())
        .await
        .unwrap();
    assert_eq!(
        phone::revoke_pending(&relay, me, m, &state).await.unwrap(),
        1,
        "a grant left open at the last launch is revoked at the next"
    );
    let listed = phone::linked(&relay, me, m).await.unwrap();
    assert!(listed.iter().all(|r| r.revoked));
    std::fs::write(
        state
            .join(zafe_core::state_dir::LINK_PENDING)
            .join(hex::encode(m.descriptor.vault_id))
            .join(hex::encode([7u8; 32])),
        b"garbage",
    )
    .unwrap();
    assert!(
        phone::pending_grants(&state, me, m).is_err(),
        "an unreadable record is an error, never forgotten"
    );
}

#[tokio::test]
async fn material_for_another_owner_vault_or_server_is_refused() {
    let (relay, ids, materials) = vault(2, 3).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(48);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    phone::grant(&relay, me, m, &code, &pd(dir.path(), me), now())
        .await
        .unwrap();
    let confirmed = hello(&computer, &pending).await.unwrap().words_match();
    let (chain, _) = load_state(&relay, me, m).await.unwrap();
    let honest = phone::view_of(m, relay.base_url(), me.public());
    let other_owner = ViewMaterial {
        owner: *ids[1].public(),
        ..honest.clone()
    };
    let other_vault = ViewMaterial {
        relay: ViewRelay {
            label: [0x33; 16],
            ..honest.relay.clone()
        },
        ..honest.clone()
    };
    let other_server = ViewMaterial {
        relay: ViewRelay {
            url: "https://elsewhere.example".into(),
            ..honest.relay.clone()
        },
        ..honest.clone()
    };
    for (view, what, why) in [
        (other_owner, "owner", "another vault or another phone"),
        (other_vault, "vault", "another vault or another phone"),
        (other_server, "server", "another server"),
    ] {
        send_view(&relay, me, m, &pending, &view, LogAnchor::of(&chain)).await;
        let err = computer::await_material(&computer, &pending, &confirmed)
            .await
            .unwrap_err();
        assert!(
            matches!(&err, NodeError::Link(LinkError::BadMaterial(w)) if w == why),
            "{what}: {err:?}"
        );
        let inbox = link::read(&computer, pending.identity(), m.label(), me.public())
            .await
            .unwrap();
        let cursors: Vec<u64> = inbox.messages.iter().map(|r| r.cursor).collect();
        link::ack(&computer, pending.identity(), m.label(), &cursors)
            .await
            .unwrap();
    }
}

#[tokio::test]
async fn a_computer_refuses_a_vault_with_a_swapped_key() {
    let (relay, ids, materials) = vault(2, 3).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(49);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    phone::grant(&relay, me, m, &code, &pd(dir.path(), me), now())
        .await
        .unwrap();
    let confirmed = hello(&computer, &pending).await.unwrap().words_match();
    let (chain, _) = load_state(&relay, me, m).await.unwrap();
    let mut view = phone::view_of(m, relay.base_url(), me.public());
    view.descriptor.members[1].keys.key.0[39] ^= 1;
    send_view(&relay, me, m, &pending, &view, LogAnchor::of(&chain)).await;
    let refused = computer::await_material(&computer, &pending, &confirmed)
        .await
        .unwrap_err();
    assert!(
        matches!(&refused, NodeError::Protocol(why) if why.contains("another vault")),
        "{refused:?}"
    );
}

#[tokio::test]
async fn a_readers_copy_refuses_a_forked_relay() {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let (relay, ids, materials) = vault_on(zafe_relay::Relay::open(&db).unwrap(), 2, 3).await;
    let linked = link_computer(&relay, &ids[0], &materials[0], dir.path()).await;
    let me = linked.pending.identity();
    let snap = dir.path().join("old.db");
    rusqlite::Connection::open(&db)
        .unwrap()
        .execute("VACUUM INTO ?1", [snap.to_str().unwrap()])
        .unwrap();
    let mut rng = StdRng::seed_from_u64(4);
    set_name(&relay, &ids[1], &materials[1], "Bob", &mut rng)
        .await
        .unwrap();
    computer::load_view(&linked.computer, me, &linked.view)
        .await
        .unwrap();
    let old = start_relay_with(zafe_relay::Relay::open(&snap).unwrap()).await;
    set_name(&old, &ids[2], &materials[2], "Mallory", &mut rng)
        .await
        .unwrap();
    let forked =
        RelayClient::new(old.base_url()).with_log_cache(linked.computer.log_cache().cloned());
    let err = computer::load_view(&forked, me, &linked.view)
        .await
        .unwrap_err();
    assert!(matches!(err, NodeError::RelayForked { .. }), "{err:?}");
}

#[tokio::test]
async fn a_draft_reaches_the_phone_untouched_until_it_acts() {
    let (relay, ids, materials) = vault(2, 2).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &materials[0]);
    let linked = link_computer(&relay, me, m, dir.path()).await;
    let reader = *linked.pending.identity().public();
    let uri = "zcash:u1draftaddress?amount=12.5&memo=R3JhbnQ";
    link::draft::send_draft(
        &linked.computer,
        linked.pending.identity(),
        &linked.view,
        uri,
        now(),
    )
    .await
    .unwrap();
    assert!(matches!(
        link::draft::send_draft(
            &linked.computer,
            linked.pending.identity(),
            &linked.view,
            "zafe-link-v1:00",
            now(),
        )
        .await,
        Err(NodeError::Link(LinkError::BadDraft))
    ));
    let over = format!("zcash:?{}", "a".repeat(link::draft::DRAFT_MAX_URI_BYTES));
    assert!(matches!(
        link::draft::send_draft(
            &linked.computer,
            linked.pending.identity(),
            &linked.view,
            &over,
            now(),
        )
        .await,
        Err(NodeError::Link(LinkError::DraftTooLarge))
    ));

    let before = relay.inbox(me, m.label(), 0).await.unwrap();
    let under_x25519: Vec<u8> = before
        .iter()
        .filter(|(_, e)| e.header.kind == zafe_proto::Kind::Draft)
        .flat_map(|(_, e)| e.open(me, &reader).unwrap())
        .collect();
    assert!(!under_x25519.is_empty());
    assert!(
        !under_x25519.windows(12).any(|w| w == b"draftaddress"),
        "the payee is readable without the post-quantum key"
    );
    let (drafts, _) = link::draft::drafts(&relay, me, m.ids(), &reader, now())
        .await
        .unwrap();
    assert_eq!(drafts.live.len(), 1);
    assert_eq!(drafts.live[0].uri, uri);
    let after = relay.inbox(me, m.label(), 0).await.unwrap();
    let drafts_in = |inbox: &[(u64, zafe_proto::Envelope)]| {
        inbox
            .iter()
            .filter(|(_, e)| e.header.kind == zafe_proto::Kind::Draft)
            .map(|(c, _)| *c)
            .collect::<Vec<_>>()
    };
    assert_eq!(drafts_in(&before), vec![drafts.live[0].cursor]);
    assert_eq!(
        drafts_in(&before),
        drafts_in(&after),
        "reading drafts leaves the draft where it is"
    );

    let (late, _) = link::draft::drafts(
        &relay,
        me,
        m.ids(),
        &reader,
        now() + link::draft::DRAFT_LIFETIME_SECS,
    )
    .await
    .unwrap();
    assert!(late.live.is_empty());
    assert_eq!(late.stale, vec![drafts.live[0].cursor]);

    link::draft::clear(&relay, me, m.label(), &[drafts.live[0].cursor])
        .await
        .unwrap();
    let (gone, _) = link::draft::drafts(&relay, me, m.ids(), &reader, now())
        .await
        .unwrap();
    assert!(gone.live.is_empty() && gone.stale.is_empty());
    assert!(
        !phone::send_material(
            &relay,
            me,
            m,
            &linked.pending.code().clone(),
            &pd(dir.path(), me)
        )
        .await
        .unwrap(),
        "the link flow never takes a draft for the computer's key"
    );
}

#[tokio::test]
async fn an_unsigned_hello_with_a_high_seq_never_shadows_the_phones() {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let (relay, ids, materials) = vault_on(zafe_relay::Relay::open(&db).unwrap(), 2, 2).await;
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(49);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    let forger = Identity::generate(&mut rng);
    let mut forged = zafe_proto::Envelope::sealed(
        &forger,
        &code.reader,
        m.label(),
        u64::MAX / 2,
        zafe_proto::Kind::LinkHello,
        &[0; 64],
        &mut rand::rngs::OsRng,
    )
    .unwrap();
    forged.header.from = me.public().sig_pk;
    let forged = forged.to_bytes().unwrap();
    inject(
        &db,
        m.label(),
        &code.reader.sig_pk,
        &me.public().sig_pk,
        &forged,
    );
    phone::grant(&relay, me, m, &code, &pd(dir.path(), me), now())
        .await
        .unwrap();
    let pinned = hello(&computer, &pending)
        .await
        .expect("the phone's own hello still pins");
    assert_eq!(pinned.member, *me.public());
}

#[tokio::test]
async fn pending_grants_of_two_vaults_share_a_folder() {
    let (relay, ids, materials) = vault(2, 2).await;
    let (other_ids, other_materials) = vault_at(&relay, 2, 2, 902).await;
    let dir = tempfile::tempdir().unwrap();
    let shared = dir.path().join("shared");
    let mut rng = StdRng::seed_from_u64(50);
    let mut codes = Vec::new();
    for (me, m) in [
        (&ids[0], &materials[0]),
        (&other_ids[0], &other_materials[0]),
    ] {
        let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
        phone::grant(&relay, me, m, pending.code(), &shared, now())
            .await
            .unwrap();
        codes.push(pending.code().reader);
    }
    assert_eq!(
        phone::pending_grants(&shared, &ids[0], &materials[0]).unwrap(),
        vec![codes[0]]
    );
    assert_eq!(
        phone::revoke_pending(&relay, &ids[0], &materials[0], &shared)
            .await
            .unwrap(),
        1
    );
    assert_eq!(
        phone::pending_grants(&shared, &other_ids[0], &other_materials[0]).unwrap(),
        vec![codes[1]],
        "the other vault's record is untouched"
    );
}

#[tokio::test]
async fn a_grant_whose_hello_fails_is_revoked() {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let (relay, ids, materials) = vault_on(zafe_relay::Relay::open(&db).unwrap(), 2, 2).await;
    let full = start_relay_with(zafe_relay::Relay::open(&db).unwrap().with_quotas(
        zafe_relay::quota::Quotas {
            envelopes_per_pair: Some(0),
            ..zafe_relay::quota::Quotas::none()
        },
    ))
    .await;
    let full = RelayClient::new(full.base_url()).with_log_cache(relay.log_cache().cloned());
    let mut rng = StdRng::seed_from_u64(51);
    let pending = PendingLink::new(full.base_url(), now(), &mut rng).unwrap();
    let (me, m) = (&ids[0], &materials[0]);
    let state = pd(dir.path(), me);
    let err = phone::grant(&full, me, m, pending.code(), &state, now())
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Relay(RelayClientError::StorageFull { .. })),
        "{err:?}"
    );
    let listed = phone::linked(&relay, me, m).await.unwrap();
    assert_eq!(listed.len(), 1);
    assert!(listed[0].revoked, "the grant didn't outlive its hello");
    assert!(phone::pending_grants(&state, me, m).unwrap().is_empty());
}

#[tokio::test]
async fn only_the_pinned_phone_can_say_the_vault_moved() {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let (relay, ids, materials) = vault_on(zafe_relay::Relay::open(&db).unwrap(), 2, 3).await;
    let (me, m) = (&ids[0], &materials[0]);
    let linked = link_computer(&relay, me, m, dir.path()).await;
    let reader = *linked.pending.identity().public();
    let moved = LinkMessage::Moved {
        to: "http://127.0.0.1:9".into(),
        label: [0x44; 16],
    };
    let stranger = &ids[1];
    let forged = zafe_proto::Envelope::sealed(
        stranger,
        &reader,
        m.label(),
        next_seq(),
        moved.kind(),
        &moved.to_padded(),
        &mut rand::rngs::OsRng,
    )
    .unwrap()
    .to_bytes()
    .unwrap();
    inject(
        &db,
        m.label(),
        &reader.sig_pk,
        &stranger.public().sig_pk,
        &forged,
    );
    computer::load_view(&linked.computer, linked.pending.identity(), &linked.view)
        .await
        .expect("another member's notice is ignored");
    send_raw(&relay, me, &reader, m.label(), &moved).await;
    let err = computer::load_view(&linked.computer, linked.pending.identity(), &linked.view)
        .await
        .unwrap_err();
    assert!(
        matches!(&err, NodeError::Link(LinkError::Moved { to }) if to == "127.0.0.1:9"),
        "{err:?}"
    );
    assert!(
        computer::follow_moved(&linked.computer, linked.pending.identity(), &linked.view)
            .await
            .is_err(),
        "no log on the named server shows the move: the computer stays"
    );
}

#[tokio::test]
async fn a_sweep_forgets_a_grant_the_app_saw_linked_and_never_revokes_it() {
    let (relay, ids, materials) = vault(2, 2).await;
    let dir = tempfile::tempdir().unwrap();
    let mut rng = StdRng::seed_from_u64(48);
    let (me, m) = (&ids[0], &materials[0]);
    let state = pd(dir.path(), me);
    let done = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let open = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    for link in [&done, &open] {
        phone::grant(&relay, me, m, link.code(), &state, now())
            .await
            .unwrap();
    }
    let kept = done.identity().public().sig_pk;
    assert_eq!(
        phone::settle_pending(&relay, me, m, &state, &[kept])
            .await
            .unwrap(),
        2
    );
    assert!(phone::pending_grants(&state, me, m).unwrap().is_empty());
    let listed = phone::linked(&relay, me, m).await.unwrap();
    let revoked = |pk: [u8; 32]| listed.iter().any(|r| r.reader.sig_pk == pk && r.revoked);
    assert!(!revoked(kept), "a link the app recorded stays");
    assert!(revoked(open.identity().public().sig_pk));
}
