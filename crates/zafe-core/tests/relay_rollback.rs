pub mod common;

use std::path::Path;

use common::regtest_terms;
use common::relay_vault::vault_at;
use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    log_cache::LogCache,
    node::{
        create_vault, follow_relay, install_log_copy, load_state, reload_log, reseed_relay,
        set_name, LogAnchor, NodeError, Reseeded, VaultMaterial,
    },
    relay_client::RelayClient,
};
use zafe_proto::Identity;
use zafe_relay::Relay;

async fn serve(relay: Relay) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        axum::serve(listener, relay.router()).await.unwrap();
    });
    format!("http://{addr}")
}

fn snapshot(db: &Path, to: &Path) {
    let conn = rusqlite::Connection::open(db).unwrap();
    conn.execute("VACUUM INTO ?1", [to.to_str().unwrap()])
        .unwrap();
}

struct Vault {
    ids: Vec<Identity>,
    material: Vec<VaultMaterial>,
}

async fn make_vault(relay: &RelayClient) -> Vault {
    let (ids, material) = vault_at(relay, 2, 3, 70).await;
    Vault { ids, material }
}

struct World {
    dir: tempfile::TempDir,
    url: String,
    vault: Vault,
}

impl World {
    fn db(&self) -> std::path::PathBuf {
        self.dir.path().join("relay.db")
    }

    fn client(&self, i: usize, url: &str) -> RelayClient {
        let cache = LogCache::in_dir(self.dir.path().join(format!("copy-{i}")));
        RelayClient::new(url).with_log_cache(Some(cache))
    }
}

async fn world() -> World {
    let dir = tempfile::tempdir().unwrap();
    let relay = Relay::open(&dir.path().join("relay.db")).unwrap();
    let url = serve(relay).await;
    let vault = make_vault(&RelayClient::new(&url).with_log_cache(None)).await;
    World { dir, url, vault }
}

async fn name(w: &World, i: usize, url: &str, text: &str) {
    let mut rng = StdRng::seed_from_u64(100 + i as u64);
    set_name(
        &w.client(i, url),
        &w.vault.ids[i],
        &w.vault.material[i],
        text,
        &mut rng,
    )
    .await
    .unwrap();
}

async fn len(w: &World, i: usize, url: &str) -> Result<u64, NodeError> {
    load_state(&w.client(i, url), &w.vault.ids[i], &w.vault.material[i])
        .await
        .map(|(chain, _)| chain.len())
}

async fn rewound(w: &World, tag: &str) -> String {
    let snap = w.dir.path().join(format!("{tag}.db"));
    snapshot(&w.db(), &snap);
    serve(Relay::open(&snap).unwrap()).await
}

#[tokio::test]
async fn a_name_with_a_hidden_letter_is_refused_at_entry_and_read_in_replay() {
    let w = world().await;
    let hidden = "Bob\u{3164}";
    let before = len(&w, 1, &w.url).await.unwrap();
    let mut rng = StdRng::seed_from_u64(6);
    let (client, id, material) = (w.client(1, &w.url), &w.vault.ids[1], &w.vault.material[1]);
    let set = set_name(&client, id, material, hidden, &mut rng).await;
    assert!(set.is_err());
    assert_eq!(len(&w, 1, &w.url).await.unwrap(), before);
    assert!(zafe_core::vault::valid_name(hidden));
    assert!(!zafe_core::vault::valid_vault_name(hidden));
}

#[tokio::test]
async fn a_relay_serving_an_older_log_is_refused() {
    let w = world().await;
    let before = len(&w, 0, &w.url).await.unwrap();
    let old = rewound(&w, "old").await;
    name(&w, 1, &w.url, "Bob").await;
    name(&w, 2, &w.url, "Carol").await;
    assert_eq!(len(&w, 0, &w.url).await.unwrap(), before + 2);

    let err = len(&w, 0, &old).await.unwrap_err();
    assert!(
        matches!(err, NodeError::RelayRolledBack { local_len } if local_len == before + 2),
        "{err:?}"
    );
    let fresh = RelayClient::new(&old).with_log_cache(None);
    let (chain, _) = load_state(&fresh, &w.vault.ids[2], &w.vault.material[2])
        .await
        .unwrap();
    assert_eq!(chain.len(), before);
}

#[tokio::test]
async fn a_relay_serving_another_history_is_refused() {
    let w = world().await;
    let old = rewound(&w, "fork").await;
    name(&w, 1, &w.url, "Bob").await;
    name(&w, 2, &w.url, "Carol").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    let bare = RelayClient::new(&old).with_log_cache(None);
    let mut rng = StdRng::seed_from_u64(5);
    for (i, text) in [(0, "Zed"), (1, "Yan")] {
        set_name(&bare, &w.vault.ids[i], &w.vault.material[i], text, &mut rng)
            .await
            .unwrap();
    }
    let err = len(&w, 0, &old).await.unwrap_err();
    assert!(
        matches!(err, NodeError::RelayForked { index } if index == total - 1),
        "{err:?}"
    );
}

#[tokio::test]
async fn a_wiped_relay_is_reported_and_restored_from_a_members_copy() {
    let w = world().await;
    name(&w, 1, &w.url, "Bob").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    assert_eq!(len(&w, 1, &w.url).await.unwrap(), total);

    let wiped = serve(Relay::new()).await;
    let err = len(&w, 0, &wiped).await.unwrap_err();
    assert!(
        matches!(err, NodeError::RelayLostVault { local_len } if local_len == total),
        "{err:?}"
    );
    assert!(len(&w, 2, &wiped).await.is_err());

    let relay = w.client(0, &wiped);
    let out = reseed_relay(
        &relay,
        &w.vault.ids[0],
        w.vault.material[0].ids(),
        &w.vault.material[0].log_key(),
    )
    .await
    .unwrap();
    assert_eq!(out, Reseeded::Restored { entries: total });

    for i in 0..3 {
        assert_eq!(len(&w, i, &wiped).await.unwrap(), total, "member {i}");
    }
    name(&w, 2, &wiped, "Carol").await;
    assert_eq!(len(&w, 0, &wiped).await.unwrap(), total + 1);
    let again = reseed_relay(
        &w.client(1, &wiped),
        &w.vault.ids[1],
        w.vault.material[1].ids(),
        &w.vault.material[1].log_key(),
    )
    .await
    .unwrap();
    assert_eq!(again, Reseeded::Current);
}

#[tokio::test]
async fn a_rewound_relay_is_caught_up_from_a_members_copy() {
    let w = world().await;
    let old = rewound(&w, "behind").await;
    name(&w, 1, &w.url, "Bob").await;
    name(&w, 2, &w.url, "Carol").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    assert!(matches!(
        len(&w, 0, &old).await,
        Err(NodeError::RelayRolledBack { .. })
    ));

    let out = reseed_relay(
        &w.client(0, &old),
        &w.vault.ids[0],
        w.vault.material[0].ids(),
        &w.vault.material[0].log_key(),
    )
    .await
    .unwrap();
    assert_eq!(out, Reseeded::CaughtUp { appended: 2 });
    assert_eq!(len(&w, 0, &old).await.unwrap(), total);
    assert_eq!(len(&w, 2, &old).await.unwrap(), total);
}

#[tokio::test]
async fn restoring_never_overwrites_another_history() {
    let w = world().await;
    let other = rewound(&w, "other").await;
    name(&w, 1, &w.url, "Bob").await;
    assert!(len(&w, 0, &w.url).await.is_ok());
    let bare = RelayClient::new(&other).with_log_cache(None);
    let mut rng = StdRng::seed_from_u64(6);
    set_name(
        &bare,
        &w.vault.ids[2],
        &w.vault.material[2],
        "Carol",
        &mut rng,
    )
    .await
    .unwrap();
    let err = reseed_relay(
        &w.client(0, &other),
        &w.vault.ids[0],
        w.vault.material[0].ids(),
        &w.vault.material[0].log_key(),
    )
    .await;
    assert!(matches!(err, Err(NodeError::RelayForked { .. })), "{err:?}");
}

#[tokio::test]
async fn a_restore_in_progress_cannot_be_joined_or_continued_by_others() {
    use zafe_proto::relay::Reseed;
    let w = world().await;
    name(&w, 1, &w.url, "Bob").await;
    name(&w, 2, &w.url, "Carol").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    assert!(total >= 3);
    let wiped = serve(Relay::new()).await;
    let relay = w.client(0, &wiped);
    let entries = w.client(0, &w.url);
    let (chain, state) = load_state(&entries, &w.vault.ids[0], &w.vault.material[0])
        .await
        .unwrap();
    assert_eq!(chain.len(), total);
    let raw: Vec<Vec<u8>> = chain
        .entries()
        .iter()
        .map(|e| e.to_bytes().unwrap())
        .collect();
    let request = |from: usize, finish: bool| Reseed {
        mailbox: w.vault.material[0].label(),
        members: state.descriptor.member_identities(),
        threshold: 2,
        from: from as u64,
        entries: raw[from..from + 1].to_vec(),
        finish,
        timestamp: 0,
    };
    let a = relay
        .reseed(&w.vault.ids[0], request(0, false))
        .await
        .unwrap();
    assert_eq!((a.len, a.open, a.restored), (1, false, true));
    assert!(w
        .client(1, &wiped)
        .reseed(&w.vault.ids[1], request(1, false))
        .await
        .is_err());
    assert!(w
        .client(1, &wiped)
        .read_log(&w.vault.ids[1], request(0, false).mailbox, 0)
        .await
        .is_ok());
    let b = relay
        .reseed(&w.vault.ids[0], request(0, false))
        .await
        .unwrap();
    assert_eq!(b.len, 1);
    assert!(relay
        .reseed(
            &w.vault.ids[0],
            Reseed {
                entries: raw[2..3].to_vec(),
                ..request(1, false)
            }
        )
        .await
        .is_err());
    let mut rng = StdRng::seed_from_u64(9);
    assert!(set_name(
        &w.client(0, &wiped),
        &w.vault.ids[0],
        &w.vault.material[0],
        "X",
        &mut rng
    )
    .await
    .is_err());
}

#[tokio::test]
async fn a_mailbox_still_being_set_up_is_not_reseeded() {
    use zafe_proto::relay::Reseed;
    let url = serve(Relay::new()).await;
    let relay = RelayClient::new(&url).with_log_cache(None);
    let mut rng = StdRng::seed_from_u64(31);
    let ids: Vec<Identity> = (0..2).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(&relay, &ids[0], "Setup", 2, 2, regtest_terms(), &mut rng)
        .await
        .unwrap();
    let request = Reseed {
        mailbox: invite.label,
        members: ids.iter().map(|i| *i.public()).collect(),
        threshold: 2,
        from: 0,
        entries: vec![],
        finish: true,
        timestamp: 0,
    };
    assert!(relay.reseed(&ids[0], request).await.is_err());
}

#[tokio::test]
async fn a_relay_restored_with_other_members_or_threshold_is_refused() {
    use zafe_proto::relay::Reseed;

    let w = world().await;
    let total = len(&w, 2, &w.url).await.unwrap();
    let entries: Vec<Vec<u8>> = w
        .client(2, &w.url)
        .log_cache()
        .unwrap()
        .read(&w.vault.material[2].descriptor.vault_id)
        .unwrap()
        .iter()
        .map(|e| e.to_bytes().unwrap())
        .collect();
    assert_eq!(entries.len() as u64, total);
    let honest: Vec<_> = w.vault.material[2]
        .descriptor
        .members
        .iter()
        .map(|m| m.identity)
        .collect();
    let mut rng = StdRng::seed_from_u64(900);
    let intruder_id = Identity::generate(&mut rng);
    let intruder = intruder_id.public();

    let bob = *w.vault.ids[1].public();
    let without_bob = honest.iter().filter(|m| **m != bob).copied().collect();
    let attacks: Vec<(&str, Vec<_>, u16)> = vec![
        ("threshold 1", honest.clone(), 1),
        ("extra key", [honest.clone(), vec![*intruder]].concat(), 2),
        ("member left out", without_bob, 2),
    ];
    let mut checked = 0;
    for (name, members, threshold) in attacks {
        let url = serve(Relay::new()).await;
        let bare = RelayClient::new(&url).with_log_cache(None);
        let answer = bare
            .reseed(
                &w.vault.ids[2],
                Reseed {
                    mailbox: w.vault.material[2].label(),
                    members,
                    threshold,
                    from: 0,
                    entries: entries.clone(),
                    finish: true,
                    timestamp: 0,
                },
            )
            .await;
        if answer.is_err() {
            continue;
        }
        let err = len(&w, 0, &url).await.unwrap_err();
        assert!(
            matches!(err, NodeError::RelayMembership(_)),
            "{name}: {err:?}"
        );
        checked += 1;
    }
    assert!(checked >= 2, "the relay accepted too few of the attacks");

    let url = serve(Relay::new()).await;
    reseed_relay(
        &w.client(2, &url),
        &w.vault.ids[2],
        w.vault.material[2].ids(),
        &w.vault.material[2].log_key(),
    )
    .await
    .unwrap();
    assert_eq!(len(&w, 0, &url).await.unwrap(), total);
}

#[tokio::test]
async fn a_forked_device_can_discard_its_copy_and_follow_the_relay() {
    let w = world().await;
    let old = rewound(&w, "fork-follow").await;
    name(&w, 1, &w.url, "Bob").await;
    name(&w, 2, &w.url, "Carol").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    let bare = RelayClient::new(&old).with_log_cache(None);
    let mut rng = StdRng::seed_from_u64(5);
    for (i, text) in [(0, "Zed"), (1, "Yan")] {
        set_name(&bare, &w.vault.ids[i], &w.vault.material[i], text, &mut rng)
            .await
            .unwrap();
    }
    let ids = w.vault.material[0].ids();
    let key = w.vault.material[0].log_key();
    assert!(matches!(
        len(&w, 0, &old).await,
        Err(NodeError::RelayForked { .. })
    ));

    let refused = follow_relay(&w.client(0, &w.url), &w.vault.ids[0], ids, &key).await;
    assert!(
        matches!(refused, Err(NodeError::Protocol(_))),
        "{refused:?}"
    );
    assert_eq!(len(&w, 0, &w.url).await.unwrap(), total);

    let out = follow_relay(&w.client(0, &old), &w.vault.ids[0], ids, &key)
        .await
        .unwrap();
    assert_eq!(
        out.dropped, 2,
        "Bob and Carol exist only in this device's copy"
    );
    assert_eq!(out.entries, total);
    assert_eq!(len(&w, 0, &old).await.unwrap(), total);
    assert!(matches!(
        len(&w, 0, &w.url).await,
        Err(NodeError::RelayForked { .. })
    ));
}

#[tokio::test]
async fn a_copy_that_does_not_verify_is_an_error_until_the_member_follows_the_relay() {
    let w = world().await;
    name(&w, 1, &w.url, "Bob").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    let mailbox = w.vault.material[0].descriptor.vault_id;
    let ids = w.vault.material[0].ids();
    let key = w.vault.material[0].log_key();

    let cache = LogCache::in_dir(w.dir.path().join("copy-0"));
    let mut saved = cache.read(&mailbox).unwrap();
    saved.last_mut().unwrap().ciphertext[30] ^= 1;
    cache.replace(&mailbox, &saved).unwrap();

    let err = len(&w, 0, &w.url).await.unwrap_err();
    assert!(matches!(err, NodeError::LogCopyInvalid(_)), "{err:?}");

    let out = follow_relay(&w.client(0, &w.url), &w.vault.ids[0], ids, &key)
        .await
        .unwrap();
    assert_eq!(out.entries, total);
    assert_eq!(out.dropped, 1, "only the damaged entry differs");
    assert_eq!(len(&w, 0, &w.url).await.unwrap(), total);
}

async fn reload(w: &World, i: usize, url: &str) -> Result<(), NodeError> {
    let m = &w.vault.material[i];
    reload_log(
        &w.client(i, url),
        &w.vault.ids[i],
        m.ids(),
        &m.descriptor,
        &m.log_key(),
        NOW,
    )
    .await
}

fn damage(w: &World, i: usize, how: impl FnOnce(&mut Vec<u8>)) {
    let vault = hex::encode(w.vault.material[i].descriptor.vault_id);
    let copy = w.dir.path().join(format!("copy-{i}/{vault}.log"));
    let mut bytes = std::fs::read(&copy).unwrap();
    how(&mut bytes);
    std::fs::write(&copy, bytes).unwrap();
}

async fn leave_note(w: &World, i: usize, url: &str, seen: &LogAnchor) {
    let m = &w.vault.material[i];
    w.client(i, url)
        .leave_note(&w.vault.ids[i], m.label(), seen, NOW)
        .await
        .unwrap();
}

const NOW: u64 = 1_790_000_000;

#[tokio::test]
async fn a_damaged_copy_is_said_and_one_step_gets_it_back() {
    let w = world().await;
    name(&w, 1, &w.url, "Bob").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    damage(&w, 0, |bytes| bytes.truncate(40));
    for _ in 0..2 {
        let err = len(&w, 0, &w.url).await.unwrap_err();
        assert!(matches!(err, NodeError::LogCopyInvalid(_)), "{err:?}");
    }
    name(&w, 2, &w.url, "Carol").await;
    reload(&w, 0, &w.url).await.unwrap();
    assert_eq!(len(&w, 0, &w.url).await.unwrap(), total + 1);
    reload(&w, 0, &w.url).await.unwrap();
}

#[tokio::test]
async fn a_damaged_copy_is_not_replaced_by_less_than_this_phone_saw() {
    let w = world().await;
    let old = rewound(&w, "damaged-old").await;
    name(&w, 1, &w.url, "Bob").await;
    let total = len(&w, 0, &w.url).await.unwrap();
    damage(&w, 0, Vec::clear);
    let err = reload(&w, 0, &old).await.unwrap_err();
    assert!(
        matches!(err, NodeError::RelayRolledBack { local_len } if local_len == total),
        "{err:?}"
    );
    let bare = RelayClient::new(&old).with_log_cache(None);
    let mut rng = StdRng::seed_from_u64(5);
    set_name(
        &bare,
        &w.vault.ids[1],
        &w.vault.material[1],
        "Zed",
        &mut rng,
    )
    .await
    .unwrap();
    let err = reload(&w, 0, &old).await.unwrap_err();
    assert!(matches!(err, NodeError::RelayForked { .. }), "{err:?}");
    let err = len(&w, 0, &old).await.unwrap_err();
    assert!(matches!(err, NodeError::LogCopyInvalid(_)), "{err:?}");

    let m = &w.vault.material[0];
    follow_relay(&w.client(0, &old), &w.vault.ids[0], m.ids(), &m.log_key())
        .await
        .unwrap();
    assert_eq!(len(&w, 0, &old).await.unwrap(), total);
}

#[tokio::test]
async fn a_damaged_copy_is_not_replaced_by_less_than_the_others_saw() {
    let w = world().await;
    len(&w, 0, &w.url).await.unwrap();
    let old = rewound(&w, "damaged-vouched").await;
    name(&w, 1, &w.url, "Bob").await;
    let m = &w.vault.material[1];
    let (seen, _) = load_state(&w.client(1, &w.url), &w.vault.ids[1], m)
        .await
        .unwrap();
    leave_note(&w, 1, &old, &LogAnchor::of(&seen)).await;
    damage(&w, 0, |bytes| bytes.truncate(40));
    let err = reload(&w, 0, &old).await.unwrap_err();
    assert!(matches!(err, NodeError::RelayRolledBack { .. }), "{err:?}");
    leave_note(&w, 1, &w.url, &LogAnchor::of(&seen)).await;
    reload(&w, 0, &w.url).await.unwrap();
    assert_eq!(len(&w, 0, &w.url).await.unwrap(), seen.len());
}

#[tokio::test]
async fn a_new_vault_lives_under_a_label() {
    let w = world().await;
    let m = &w.vault.material[0];
    assert_ne!(m.label(), m.descriptor.vault_id);
    assert_eq!(m.relay.url, w.url);
    let relay = w.client(0, &w.url);
    let (chain, _) = load_state(&relay, &w.vault.ids[0], m).await.unwrap();
    assert!(chain
        .entries()
        .iter()
        .all(|e| e.header.mailbox == m.descriptor.vault_id));
    let by_id = relay
        .read_log(&w.vault.ids[0], m.descriptor.vault_id, 0)
        .await;
    assert!(
        matches!(
            by_id,
            Err(zafe_core::relay_client::RelayClientError::Status { status: 404, .. })
        ),
        "{by_id:?}"
    );
    for other in &w.vault.material[1..] {
        assert_eq!(other.ids(), m.ids());
    }
}

#[tokio::test]
async fn a_restored_backup_refuses_a_relay_with_a_shorter_history() {
    use zafe_core::backup::{self, Contents, KdfParams};
    let w = world().await;
    let old = rewound(&w, "pre-backup").await;
    name(&w, 1, &w.url, "Bob").await;
    let total = len(&w, 2, &w.url).await.unwrap();

    let log: Vec<Vec<u8>> = w
        .client(2, &w.url)
        .log_cache()
        .unwrap()
        .read(&w.vault.material[2].descriptor.vault_id)
        .unwrap()
        .iter()
        .map(|e| e.to_bytes().unwrap())
        .collect();
    assert_eq!(log.len() as u64, total);
    let pass = "correct horse battery staple orbit lantern violet harbor cactus";
    let mut rng = StdRng::seed_from_u64(44);
    let bytes = backup::encrypt(
        &Contents {
            identity_seeds: w.vault.ids[2].seeds().to_bytes(),
            material: w.vault.material[2].to_bytes().unwrap(),
            invite: String::new(),
            created_at: 1,
            names: Default::default(),
            log,
        },
        pass,
        KdfParams::DEFAULT,
        &mut rng,
    )
    .unwrap();

    let contents = backup::decrypt(&bytes, pass).unwrap();
    let material = contents.validate().unwrap();
    assert_eq!(material.ids(), w.vault.material[2].ids());
    let fresh = LogCache::in_dir(w.dir.path().join("restored"));
    assert_eq!(
        install_log_copy(&fresh, &material, &contents.log).unwrap(),
        total
    );
    let restored = |url: &str| RelayClient::new(url).with_log_cache(Some(fresh.clone()));
    let err = load_state(&restored(&old), &w.vault.ids[2], &material)
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::RelayRolledBack { local_len } if local_len == total),
        "{err:?}"
    );
    let (chain, _) = load_state(&restored(&w.url), &w.vault.ids[2], &material)
        .await
        .unwrap();
    assert_eq!(chain.len(), total);

    let other = LogCache::in_dir(w.dir.path().join("restored-bad"));
    let mut bad = contents.log.clone();
    let last = bad.last_mut().unwrap();
    let n = last.len();
    last[n - 1] ^= 1;
    assert!(install_log_copy(&other, &material, &bad).is_err());
    assert!(other
        .read(&material.descriptor.vault_id)
        .unwrap()
        .is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_new_relay_on_a_used_address_gets_every_setup_message() {
    let mut address = "127.0.0.1:0".parse().unwrap();
    for _ in 0..2 {
        let listener = tokio::net::TcpListener::bind::<std::net::SocketAddr>(address)
            .await
            .unwrap();
        address = listener.local_addr().unwrap();
        let (stop, stopped) = tokio::sync::oneshot::channel::<()>();
        let served = tokio::spawn(async move {
            tokio::select! {
                served = axum::serve(listener, Relay::new().router()) => served.unwrap(),
                _ = stopped => {}
            }
        });
        make_vault(&RelayClient::new(format!("http://{address}")).with_log_cache(None)).await;
        stop.send(()).unwrap();
        served.await.unwrap();
    }
}
