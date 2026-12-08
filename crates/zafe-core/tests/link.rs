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
    node::{load_state, respond, set_name, LogAnchor, NodeError, VaultMaterial},
    relay_client::{RelayClient, RelayClientError},
    session::MemoryNonceStore,
    view::{ViewMaterial, ViewRelay},
};
use zafe_proto::{Identity, IdentityPublic, MailboxId};

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs()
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
    let phone_words = phone::grant(phone_relay, me, m, &code, now())
        .await
        .unwrap();
    let pinned = hello(&computer, &pending).await.expect("hello");
    assert_eq!(
        pinned.words, phone_words,
        "both screens show the same words"
    );
    assert_eq!(pinned.member, *me.public());
    let mut sent = false;
    for _ in 0..50 {
        if phone::send_material(phone_relay, me, m, &code)
            .await
            .unwrap()
        {
            sent = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(sent, "the computer's key arrived");
    let view = material(&computer, &pending, &pinned).await;
    Linked {
        computer,
        pending,
        view,
    }
}

#[tokio::test]
async fn a_computer_links_end_to_end_and_reads_the_vault() {
    let (relay, ids, materials, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let linked = link_computer(&relay, &ids[0], &materials[0], dir.path()).await;
    let view = &linked.view;
    assert_eq!(view.descriptor, materials[0].descriptor);
    assert_eq!(view.ids(), materials[0].ids());
    assert_eq!(view.owner, *ids[0].public());
    assert_eq!(
        view.fvk().unwrap().to_bytes(),
        materials[0].vault_keys().unwrap().fvk().to_bytes(),
        "the descriptor's viewing key is the vault's"
    );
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

    phone::unlink(&relay, &ids[0], &materials[0], &me.public().sig_pk)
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
    let (relay, ids, materials, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(41);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();

    let (_, other_ids, other_materials, _) =
        vault_at(relay.clone(), 2, 2, false, 900, |r, _| r.clone()).await;
    let guessed = LinkCode {
        secret: [0x11; 32],
        ..code.clone()
    };
    phone::grant(&relay, &other_ids[0], &other_materials[0], &guessed, now())
        .await
        .unwrap();
    assert_eq!(
        computer::await_hello(&computer, &pending, now())
            .await
            .unwrap(),
        None,
        "a hello without the code's secret is dropped"
    );
    let words = phone::grant(&relay, &ids[0], &materials[0], &code, now())
        .await
        .unwrap();
    let pinned = hello(&computer, &pending).await.unwrap();
    assert_eq!(pinned.member, *ids[0].public());
    assert_eq!(pinned.words, words);
}

#[tokio::test]
async fn a_hello_from_someone_who_saw_the_code_gives_other_words() {
    let (relay, ids, materials, _) = vault(2, 3, false).await;
    let (_, other_ids, other_materials, _) =
        vault_at(relay.clone(), 2, 2, false, 901, |r, _| r.clone()).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(42);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let honest = phone::words_for(&ids[0], &materials[0], &code);

    let thief = phone::grant(&relay, &other_ids[0], &other_materials[0], &code, now())
        .await
        .unwrap();
    assert_ne!(thief, honest);
    let pinned = hello(&computer, &pending).await.unwrap();
    assert_eq!(pinned.words, thief, "the computer shows the thief's words");
    assert_ne!(pinned.words, honest, "so the person sees them differ");

    phone::grant(&relay, &ids[0], &materials[0], &code, now())
        .await
        .unwrap();
    let err = computer::await_material(&computer, &pending, &pinned.words_match())
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Link(LinkError::Contested)),
        "a second phone answering before the material arrives stops the link: {err:?}"
    );
    phone::refuse(&relay, &ids[0], &materials[0], &code)
        .await
        .unwrap();

    let race = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let race_code = race.code().clone();
    phone::grant(
        &relay,
        &other_ids[1],
        &other_materials[1],
        &race_code,
        now(),
    )
    .await
    .unwrap();
    phone::grant(&relay, &ids[1], &materials[1], &race_code, now())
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
    let elsewhere = phone::grant(&other_server, &ids[1], &materials[1], &code, now())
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
async fn view_material_has_no_share_and_no_vault_secret() {
    let (relay, ids, materials, _) = vault(2, 2, false).await;
    let m = &materials[0];
    let view = phone::view_of(m, relay.base_url(), ids[0].public());
    let ViewMaterial {
        descriptor,
        log_key_epoch,
        log_key,
        relay: ViewRelay { url, label },
        owner,
    } = view.clone();
    assert_eq!(descriptor, m.descriptor);
    assert_eq!((log_key_epoch, log_key), (m.log_key_epoch, m.log_key));
    assert_eq!((url.as_str(), label), (relay.base_url(), m.label()));
    assert_eq!(owner, *ids[0].public());
    let bytes = view.to_bytes().unwrap();
    for secret in [&m.vault_secret[..], &m.key_package[..]] {
        assert!(!bytes.windows(secret.len()).any(|w| w == secret));
    }
    assert!(!format!("{view:?}").contains(&m.descriptor.ufvk));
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
    ] {
        assert!(
            !source.contains("VaultMaterial"),
            "{file} names VaultMaterial"
        );
        assert!(
            !source.contains("vault_secret"),
            "{file} names vault_secret"
        );
        assert!(!source.contains("key_package"), "{file} names key_package");
    }
}

#[tokio::test]
async fn view_material_whose_anchor_the_log_misses_is_refused() {
    let (relay, ids, materials, _) = vault(2, 2, false).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(43);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    phone::grant(&relay, me, m, &code, now()).await.unwrap();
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
    let code = pending.code();
    let view = phone::view_of(m, relay.base_url(), me.public());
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
    let (relay, ids, materials, _) =
        vault_on(zafe_relay::Relay::open(&db).unwrap(), 2, 3, false).await;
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

#[tokio::test]
async fn respond_neither_acts_on_nor_acks_link_messages() {
    let (relay, ids, materials, _) = vault(2, 2, false).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(44);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    let (me, m) = (&ids[0], &materials[0]);
    phone::grant(&relay, me, m, &code, now()).await.unwrap();
    hello(&computer, &pending).await.unwrap();
    let waiting = relay.inbox(me, m.label(), 0).await.unwrap();
    assert!(waiting
        .iter()
        .any(|(_, e)| e.header.kind == zafe_proto::Kind::LinkHello));

    let mut store = MemoryNonceStore::default();
    let report = respond(
        &relay,
        me,
        m,
        &common::nu6_3_network(),
        100,
        &mut store,
        &mut rng,
    )
    .await
    .unwrap();
    assert!(report.answered.is_empty() && report.skipped.is_empty());
    let after = relay.inbox(me, m.label(), 0).await.unwrap();
    assert!(
        after
            .iter()
            .any(|(_, e)| e.header.kind == zafe_proto::Kind::LinkHello),
        "the computer's key is still there for the link flow"
    );
    assert!(phone::send_material(&relay, me, m, &code).await.unwrap());
}

#[tokio::test]
async fn only_the_pinned_phone_is_read() {
    let (relay, ids, materials, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let computer = computer_client(relay.base_url(), dir.path());
    let mut rng = StdRng::seed_from_u64(45);
    let pending = PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    phone::grant(&relay, &ids[0], &materials[0], &code, now())
        .await
        .unwrap();
    let pinned = hello(&computer, &pending).await.unwrap();
    let stranger: IdentityPublic = *ids[1].public();
    let inbox = link::read(
        &computer,
        pending.identity(),
        materials[0].label(),
        &stranger,
    )
    .await
    .unwrap();
    assert!(inbox.messages.is_empty() && inbox.dropped.is_empty());
    let label: MailboxId = pinned.ids.label;
    assert_eq!(label, materials[0].label());
}

#[tokio::test]
async fn a_draft_reaches_the_phone_untouched_until_it_acts() {
    let (relay, ids, materials, _) = vault(2, 2, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &materials[0]);
    let linked = link_computer(&relay, me, m, dir.path()).await;
    let reader = *linked.pending.identity().public();
    let uri = "zcash:u1draftaddress?amount=12.5&memo=R3JhbnQ";
    link::draft::send_draft(
        &linked.computer,
        linked.pending.identity(),
        &linked.view.owner,
        linked.view.label(),
        uri,
        now(),
    )
    .await
    .unwrap();
    assert!(matches!(
        link::draft::send_draft(
            &linked.computer,
            linked.pending.identity(),
            &linked.view.owner,
            linked.view.label(),
            "zafe-link-v1:00",
            now(),
        )
        .await,
        Err(NodeError::Link(LinkError::BadDraft))
    ));

    let before = relay.inbox(me, m.label(), 0).await.unwrap();
    let (drafts, _) = link::draft::drafts(&relay, me, m.label(), &reader, now())
        .await
        .unwrap();
    assert_eq!(drafts.live.len(), 1);
    assert_eq!(drafts.live[0].uri, uri);
    let mut store = MemoryNonceStore::default();
    let mut rng = StdRng::seed_from_u64(46);
    respond(
        &relay,
        me,
        m,
        &common::nu6_3_network(),
        100,
        &mut store,
        &mut rng,
    )
    .await
    .unwrap();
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
        "reading drafts and respond leave the draft where it is"
    );

    let (late, _) = link::draft::drafts(
        &relay,
        me,
        m.label(),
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
    let (gone, _) = link::draft::drafts(&relay, me, m.label(), &reader, now())
        .await
        .unwrap();
    assert!(gone.live.is_empty() && gone.stale.is_empty());
    assert!(
        !phone::send_material(&relay, me, m, &linked.pending.code().clone())
            .await
            .unwrap(),
        "the link flow never takes a draft for the computer's key"
    );
}
