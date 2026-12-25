use std::{
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    anchor::{ManualSleepClock, MemoryCounter, MemorySecret},
    anchored_store::AnchoredStore,
    log_cache::LogCache,
    moves::MoveLink,
    node::{
        self, append_event, followed_relay_in, install_log_copy, load_state, load_vault,
        request_signatures, reseed_relay, respond, set_name, top_up_pool, use_this_device,
        ChainView, NodeError, SilentSigners, VaultMaterial,
    },
    nonce_store::{FileNonceStore, FilePoolStore, NonceKey},
    relay_client::{RelayClient, RelayClientError},
    repair::{
        approve_replacement, help_repairs, new_phone_words, recovery_checks, try_recover,
        RecoveryRequest, RecoveryStatus,
    },
    seat_guard::Seat,
    session::{MemoryNonceStore, MemoryPoolStore, NonceStore, PoolStore},
    session_store::SessionStore,
    signing, state_dir,
    vault::VaultEvent,
};
use zafe_proto::Identity;

pub mod common;
use common::{
    nu6_3_network,
    relay_vault::{start_relay, vault, vault_keyed_through},
};

fn device(relay: &RelayClient, dir: &Path) -> RelayClient {
    relay
        .clone()
        .with_log_cache(Some(LogCache::in_dir(dir.to_path_buf())))
}

fn device_at(url: &str, dir: &Path) -> RelayClient {
    RelayClient::new(url).with_log_cache(Some(LogCache::in_dir(dir.to_path_buf())))
}

async fn seat_of(client: &RelayClient, me: &Identity, m: &VaultMaterial) -> Seat {
    let load: std::pin::Pin<Box<dyn std::future::Future<Output = _> + Send + '_>> =
        Box::pin(load_vault(client, me, m));
    load.await.unwrap().seat
}

async fn name(
    client: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    text: &str,
) -> Result<(), NodeError> {
    set_name(client, me, m, text, &mut StdRng::seed_from_u64(9)).await
}

async fn last_index(client: &RelayClient, me: &Identity, m: &VaultMaterial) -> u64 {
    load_state(client, me, m).await.unwrap().0.len() - 1
}

fn journal(dir: &Path, m: &VaultMaterial) -> PathBuf {
    dir.join(format!(
        "{}.{}",
        hex::encode(m.descriptor.vault_id),
        state_dir::SEAT_JOURNAL_EXT
    ))
}

fn parked_file(dir: &Path, m: &VaultMaterial) -> PathBuf {
    dir.join(format!(
        "{}.{}",
        hex::encode(m.descriptor.vault_id),
        state_dir::SEAT_PARKED_EXT
    ))
}

fn elsewhere_at(seat: &Seat) -> u64 {
    match seat {
        Seat::Elsewhere(e) => e.index,
        other => panic!("expected the seat to be elsewhere, got {other:?}"),
    }
}

#[tokio::test]
async fn a_second_device_with_the_same_identity_parks_the_first() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (a, b) = (
        device(&relay, &dir.path().join("a")),
        device(&relay, &dir.path().join("b")),
    );
    let (me, m) = (&ids[0], &ms[0]);

    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    name(&a, me, m, "Alice").await.unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    assert_eq!(
        seat_of(&b, me, m).await,
        Seat::Here,
        "a first load trusts what is already logged"
    );
    name(&b, me, m, "Alice B").await.unwrap();
    let theirs = last_index(&b, me, m).await;

    assert_eq!(elsewhere_at(&seat_of(&a, me, m).await), theirs);
    assert!(matches!(
        name(&a, me, m, "Alice A").await,
        Err(NodeError::SeatElsewhere { index, .. }) if index == theirs
    ));
    assert_eq!(
        last_index(&b, me, m).await,
        theirs,
        "the parked device wrote nothing"
    );
    assert_eq!(seat_of(&b, me, m).await, Seat::Here);
    assert_eq!(
        seat_of(&device(&relay, &dir.path().join("c")), &ids[1], &ms[1]).await,
        Seat::Here
    );

    let before = last_index(&b, me, m).await;
    let seat = use_this_device(
        &a,
        me,
        m,
        &mut MemoryNonceStore::default(),
        &mut MemoryPoolStore::default(),
    )
    .await
    .unwrap();
    assert_eq!(seat, Seat::Here);
    assert_eq!(
        last_index(&a, me, m).await,
        before,
        "taking the seat back logs nothing"
    );
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    assert_eq!(
        seat_of(&b, me, m).await,
        Seat::Here,
        "nothing new yet, so the other device keeps going"
    );

    name(&a, me, m, "Alice again").await.unwrap();
    let ours = last_index(&a, me, m).await;
    assert_eq!(elsewhere_at(&seat_of(&b, me, m).await), ours);
    assert!(matches!(
        name(&b, me, m, "Alice B again").await,
        Err(NodeError::SeatElsewhere { .. })
    ));
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
}

#[tokio::test]
async fn a_restore_seeds_the_journal_and_does_not_park() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let old = device(&relay, &dir.path().join("old"));
    let restored_dir = dir.path().join("restored");
    let restored = device(&relay, &restored_dir);

    assert_eq!(seat_of(&restored, me, m).await, Seat::Here);
    name(&old, me, m, "Alice").await.unwrap();
    let first_unknown = last_index(&old, me, m).await;
    let backup: Vec<Vec<u8>> = old
        .log_cache()
        .unwrap()
        .read(&m.descriptor.vault_id)
        .unwrap()
        .iter()
        .map(|e| e.to_bytes().unwrap())
        .collect();
    name(&old, me, m, "Alice later").await.unwrap();
    assert_eq!(
        elsewhere_at(&seat_of(&restored, me, m).await),
        first_unknown,
        "a stale journal left on this device would park"
    );

    install_log_copy(restored.log_cache().unwrap(), m, &backup).unwrap();
    assert_eq!(
        seat_of(&restored, me, m).await,
        Seat::Here,
        "own entries on the relay after the backup are trusted too"
    );
    name(&restored, me, m, "Alice restored").await.unwrap();
    assert_eq!(seat_of(&restored, me, m).await, Seat::Here);
    assert!(matches!(seat_of(&old, me, m).await, Seat::Elsewhere(_)));

    let empty_dir = dir.path().join("old-backup");
    let from_old_backup = device(&relay, &empty_dir);
    install_log_copy(from_old_backup.log_cache().unwrap(), m, &[]).unwrap();
    assert_eq!(seat_of(&from_old_backup, me, m).await, Seat::Here);
}

#[tokio::test]
async fn a_conflict_retry_never_parks() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let a = device(&relay, dir.path());
    let (mut chain, mut state) = load_state(&a, me, m).await.unwrap();
    for i in 0..3 {
        name(&relay, &ids[1], &ms[1], &format!("Bob {i}"))
            .await
            .unwrap();
    }
    let event = VaultEvent::Name {
        name: "Alice".into(),
    };
    append_event(
        &a,
        me,
        m,
        &mut chain,
        &mut state,
        &event,
        &mut StdRng::seed_from_u64(3),
    )
    .await
    .unwrap();
    let (chain, _) = load_state(&a, me, m).await.unwrap();
    let own = chain
        .entries()
        .iter()
        .filter(|e| e.header.author == me.public().sig_pk)
        .count();
    let journaled = std::fs::read_dir(journal(dir.path(), m)).unwrap().count();
    assert_eq!(
        journaled,
        own + 1,
        "the attempt that hit the conflict is journaled too"
    );
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    name(&a, me, m, "Alice 2").await.unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
}

#[tokio::test]
async fn a_relay_move_does_not_park() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let cache = |i: usize| dir.path().join(format!("m{i}"));
    let old = relay.base_url().to_owned();
    let material = |i: usize| {
        let mut m = ms[i].clone();
        if let Some(r) = followed_relay_in(&cache(i), &m) {
            m.relay = r;
        }
        m
    };
    let here = |i: usize| {
        let m = material(i);
        device_at(m.relay.url.as_deref().unwrap_or(&old), &cache(i))
    };
    for i in 0..3 {
        let client = device_at(&old, &cache(i));
        let (mut chain, mut state) = load_state(&client, &ids[i], &ms[i]).await.unwrap();
        node::announce_version(
            &client,
            &ids[i],
            &ms[i],
            &mut chain,
            &mut state,
            &mut StdRng::seed_from_u64(30 + i as u64),
        )
        .await
        .unwrap();
    }
    let new = start_relay().await.base_url().to_owned();
    let started = node::move_vault(
        &device_at(&old, &cache(0)),
        &ids[0],
        &ms[0],
        &new,
        None,
        &mut StdRng::seed_from_u64(40),
    )
    .await
    .unwrap();
    let link = MoveLink::decode(&started.link).unwrap();
    for i in 1..3 {
        let status = Box::pin(node::follow_move(
            &device_at(&old, &cache(i)),
            &ids[i],
            &ms[i],
            &link,
            &mut StdRng::seed_from_u64(50 + i as u64),
        ))
        .await
        .unwrap();
        assert!(status.switched, "{status:?}");
    }
    node::move_progress(
        &device_at(&old, &cache(0)),
        &ids[0],
        &ms[0],
        &mut StdRng::seed_from_u64(60),
    )
    .await
    .unwrap();
    for (i, id) in ids.iter().enumerate() {
        assert_eq!(here(i).base_url(), new, "member {i} switched");
        assert_eq!(seat_of(&here(i), id, &material(i)).await, Seat::Here);
        name(&here(i), id, &material(i), &format!("After {i}"))
            .await
            .unwrap();
    }
    for (i, id) in ids.iter().enumerate() {
        assert_eq!(
            seat_of(&here(i), id, &material(i)).await,
            Seat::Here,
            "member {i}"
        );
    }
}

#[tokio::test]
async fn a_reseed_does_not_park() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let a = device(&relay, dir.path());
    name(&a, me, m, "Alice").await.unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);

    let wiped_url = start_relay().await.base_url().to_owned();
    let wiped = device_at(&wiped_url, dir.path());
    assert!(matches!(
        load_state(&wiped, me, m).await,
        Err(NodeError::RelayLostVault { .. })
    ));
    reseed_relay(&wiped, me, m.ids(), &m.log_key())
        .await
        .unwrap();
    assert_eq!(seat_of(&wiped, me, m).await, Seat::Here);
    name(&wiped, me, m, "Alice again").await.unwrap();
    assert_eq!(seat_of(&wiped, me, m).await, Seat::Here);
}

#[tokio::test]
async fn the_background_engine_and_app_share_the_journal() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let app = device(&relay, dir.path());
    let engine = device(&relay, dir.path());
    assert_eq!(seat_of(&engine, me, m).await, Seat::Here);
    for round in 0..3 {
        let (app_name, engine_name) = (format!("App {round}"), format!("Engine {round}"));
        let (x, y) = tokio::join!(
            name(&app, me, m, &app_name),
            name(&engine, me, m, &engine_name),
        );
        x.unwrap();
        y.unwrap();
        let (x, y) = tokio::join!(seat_of(&app, me, m), seat_of(&engine, me, m));
        assert_eq!((x, y), (Seat::Here, Seat::Here), "round {round}");
    }
}

#[tokio::test]
async fn an_unreadable_journal_stops_signing_until_this_device_is_used() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let a = device(&relay, dir.path());
    name(&a, me, m, "Alice").await.unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);

    std::fs::remove_dir_all(journal(dir.path(), m)).unwrap();
    assert!(matches!(seat_of(&a, me, m).await, Seat::Unreadable(_)));
    assert!(
        !journal(dir.path(), m).exists(),
        "a load never makes a new one"
    );
    assert!(matches!(
        name(&a, me, m, "Alice 2").await,
        Err(NodeError::SeatUnchecked(_))
    ));
    let mut store = MemoryNonceStore::default();
    assert!(matches!(
        respond(
            &a,
            me,
            m,
            &nu6_3_network(),
            10,
            &mut store,
            &mut StdRng::seed_from_u64(1)
        )
        .await,
        Err(NodeError::SeatUnchecked(_))
    ));
    assert!(matches!(
        top_up_pool(
            &a,
            me,
            m,
            &mut MemoryPoolStore::default(),
            false,
            None,
            &mut StdRng::seed_from_u64(2)
        )
        .await,
        Err(NodeError::SeatUnchecked(_))
    ));
    assert!(!journal(dir.path(), m).exists());
    assert!(matches!(seat_of(&a, me, m).await, Seat::Unreadable(_)));
    assert_eq!(
        use_this_device(
            &a,
            me,
            m,
            &mut MemoryNonceStore::default(),
            &mut MemoryPoolStore::default()
        )
        .await
        .unwrap(),
        Seat::Here,
        "use this device is the way out"
    );
    assert!(journal(dir.path(), m).is_dir());
    name(&a, me, m, "Alice 2").await.unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);

    let b_dir = dir.path().join("b");
    let b = device(&relay, &b_dir);
    assert!(matches!(seat_of(&b, me, m).await, Seat::Here));
    std::fs::write(parked_file(&b_dir, m), b"\x09\x00junk").unwrap();
    assert!(matches!(seat_of(&b, me, m).await, Seat::Unreadable(_)));
    assert!(matches!(
        name(&b, me, m, "Alice 3").await,
        Err(NodeError::SeatUnchecked(_))
    ));
    assert_eq!(
        use_this_device(
            &b,
            me,
            m,
            &mut MemoryNonceStore::default(),
            &mut MemoryPoolStore::default()
        )
        .await
        .unwrap(),
        Seat::Here
    );
    name(&b, me, m, "Alice 3").await.unwrap();
}

async fn parks_and_keeps_claimed_exact<N: NonceStore, P: PoolStore>(
    stores: impl Fn() -> (N, P),
    increments: impl Fn() -> u64,
    seed: u64,
) {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let a = device(&relay, &dir.path().join("a"));
    let b = device(&relay, &dir.path().join("b"));
    let mut rng = StdRng::seed_from_u64(seed);
    let (mut nonces, mut pool) = stores();
    nonces.settle_destroyed(0);
    assert!(
        top_up_pool(&a, me, m, &mut pool, false, None, &mut rng)
            .await
            .unwrap()
            > 0
    );
    let (_, state) = load_state(&a, me, m).await.unwrap();
    let published = state.pools[&me.public().sig_pk].commitments.clone();
    assert!(published.iter().all(|c| pool.contains(c)));
    let key_package = m.key_package().unwrap();
    let (proposal, hash) = ([1; 16], [2; 32]);
    let (held, _) = signing::commit(&key_package, &mut rng);
    nonces.put(proposal, hash, vec![held], None).unwrap();
    assert!(nonces.contains(&proposal, &hash));

    assert_eq!(seat_of(&b, me, m).await, Seat::Here);
    name(&b, me, m, "Alice B").await.unwrap();
    assert!(!parked_file(&dir.path().join("a"), m).exists());

    let moved = increments();
    assert!(matches!(
        respond(&a, me, m, &nu6_3_network(), 10, &mut nonces, &mut rng).await,
        Err(NodeError::SeatElsewhere { .. })
    ));
    assert!(
        parked_file(&dir.path().join("a"), m).exists(),
        "respond's own load noticed"
    );
    assert!(
        !nonces.contains(&proposal, &hash),
        "parking discards nonces"
    );
    assert!(
        !nonces.claimed(&proposal, &hash, 0),
        "a discarded nonce was never released"
    );
    assert!(matches!(
        top_up_pool(&a, me, m, &mut pool, false, None, &mut rng).await,
        Err(NodeError::SeatElsewhere { .. })
    ));
    assert!(
        published.iter().all(|c| !pool.contains(c)),
        "parking forgets the pool"
    );
    assert_eq!(increments(), moved, "parking never moves the counter");
    let (_, after) = load_state(&a, me, m).await.unwrap();
    assert_eq!(
        after.pools[&me.public().sig_pk].commitments,
        published,
        "a parked device publishes nothing"
    );
    let (fresh_nonces, fresh_pool) = stores();
    assert!(!fresh_nonces.contains(&proposal, &hash));
    assert!(published.iter().all(|c| !fresh_pool.contains(c)));
}

#[tokio::test]
async fn parking_discards_nonces_and_keeps_claimed_exact() {
    let files = tempfile::tempdir().unwrap();
    let key = || NonceKey::derive(b"seeds", &[7; 16]);
    parks_and_keeps_claimed_exact(
        || {
            (
                FileNonceStore::new(files.path().join("nonces"), key()),
                FilePoolStore::new(files.path().join("pool"), key()),
            )
        },
        || 0,
        1,
    )
    .await;
    let leftovers = std::fs::read_dir(files.path().join("nonces"))
        .unwrap()
        .filter_map(Result::ok)
        .filter(|e| e.path().extension().is_some_and(|x| x == "taking"))
        .count();
    assert_eq!(leftovers, 0, "no claim file is left to count as released");

    let anchored = tempfile::tempdir().unwrap();
    let counter = MemoryCounter::new(40, [4; 32]);
    let secret = Arc::new(MemorySecret::new([6; 32]));
    parks_and_keeps_claimed_exact(
        || {
            AnchoredStore::new(anchored.path(), Arc::new(counter.clone()), secret.clone()).scope(
                [7; 16],
                b"seeds",
                FileNonceStore::new(anchored.path().join("nonces"), key()),
                FilePoolStore::new(anchored.path().join("pool"), key()),
            )
        },
        || counter.increments(),
        2,
    )
    .await;

    let session = tempfile::tempdir().unwrap();
    let memory = SessionStore::new(Arc::new(ManualSleepClock::default()));
    parks_and_keeps_claimed_exact(
        || {
            memory.scope(
                [7; 16],
                b"seeds",
                FileNonceStore::new(session.path().join("nonces"), key()),
                FilePoolStore::new(session.path().join("pool"), key()),
            )
        },
        || 0,
        3,
    )
    .await;
}

async fn compare_words(
    relay: &RelayClient,
    cosigner: &Identity,
    new: &Identity,
    pins: &Path,
) -> String {
    for _ in 0..6 {
        recovery_checks(relay, new, pins).await.unwrap();
        if let Some(w) = new_phone_words(relay, cosigner, new.public())
            .await
            .unwrap()
        {
            recovery_checks(relay, new, pins).await.unwrap();
            return w;
        }
    }
    panic!("the check finishes in a few polls")
}

#[tokio::test]
async fn a_seat_moved_to_a_new_key_is_not_this_guard() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let pins = dir.path().join("pins");
    let devices: Vec<RelayClient> = (0..3)
        .map(|i| device(&relay, &dir.path().join(format!("m{i}"))))
        .collect();
    for i in 0..3 {
        assert_eq!(seat_of(&devices[i], &ids[i], &ms[i]).await, Seat::Here);
    }
    name(&devices[0], &ids[0], &ms[0], "Alice").await.unwrap();

    let mut rng = StdRng::seed_from_u64(71);
    let fresh = Identity::generate(&mut rng);
    let request = RecoveryRequest {
        identity: *fresh.public(),
    };
    let old = ids[0].public().sig_pk;
    let confirmed = [ids[1].public().sig_pk, ids[2].public().sig_pk];
    let label = Some(ms[0].label());
    for i in 1..3 {
        let words = compare_words(&relay, &ids[i], &fresh, &pins).await;
        approve_replacement(
            &devices[i],
            &ids[i],
            &ms[i],
            old,
            &request,
            &words,
            &mut rng,
        )
        .await
        .unwrap();
    }
    name(&devices[0], &ids[0], &ms[0], "Alice, still here")
        .await
        .unwrap();
    for _ in 0..3 {
        for i in 1..3 {
            let (chain, state) = load_state(&devices[i], &ids[i], &ms[i]).await.unwrap();
            help_repairs(
                &devices[i],
                &ids[i],
                &ms[i],
                &chain,
                &state,
                &dir.path().join(format!("repair{i}")),
                Duration::ZERO,
                &mut rng,
            )
            .await
            .unwrap();
            assert_eq!(seat_of(&devices[i], &ids[i], &ms[i]).await, Seat::Here);
        }
    }
    let RecoveryStatus::Done { material, .. } = try_recover(&relay, &fresh, label, &confirmed)
        .await
        .unwrap()
    else {
        panic!("not recovered");
    };
    let new_phone = device(&relay, &dir.path().join("new"));
    assert_eq!(seat_of(&new_phone, &fresh, &material).await, Seat::Here);
    name(&new_phone, &fresh, &material, "Alice (new phone)")
        .await
        .unwrap();
    assert_eq!(seat_of(&new_phone, &fresh, &material).await, Seat::Here);
    let (chain, _) = load_state(&new_phone, &fresh, &material).await.unwrap();
    assert!(
        chain.entries().iter().any(|e| e.header.author == old),
        "the old key's entries are in the log"
    );
    let gone = load_state(&devices[0], &ids[0], &ms[0]).await;
    assert!(
        matches!(
            gone,
            Err(NodeError::Relay(RelayClientError::Status {
                status: 403,
                ..
            }))
        ),
        "the old device is out, not parked: {:?}",
        gone.map(|_| ())
    );
    assert!(!parked_file(&dir.path().join("m0"), &ms[0]).exists());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn first_loads_racing_on_one_device_both_seed() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let me = Arc::new(ids.into_iter().next().unwrap());
    let m = ms[0].clone();
    name(&relay, &me, &m, "Alice").await.unwrap();
    for round in 0..6 {
        let dir = tempfile::tempdir().unwrap();
        let loads = (0..2).map(|_| {
            let (client, me, m) = (device(&relay, dir.path()), me.clone(), m.clone());
            tokio::spawn(async move { seat_of(&client, &me, &m).await })
        });
        for seat in futures::future::join_all(loads).await {
            assert_eq!(seat.unwrap(), Seat::Here, "round {round}");
        }
        let (app, engine) = (device(&relay, dir.path()), device(&relay, dir.path()));
        name(&app, &me, &m, &format!("App {round}")).await.unwrap();
        name(&engine, &me, &m, &format!("Engine {round}"))
            .await
            .unwrap();
        assert_eq!(seat_of(&app, &me, &m).await, Seat::Here, "round {round}");
        assert_eq!(seat_of(&engine, &me, &m).await, Seat::Here, "round {round}");
    }
}

#[tokio::test]
async fn using_this_device_discards_and_resets_the_pool() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let a = device(&relay, &dir.path().join("a"));
    let b = device(&relay, &dir.path().join("b"));
    let mut rng = StdRng::seed_from_u64(81);
    let (mut nonces, mut pool) = (MemoryNonceStore::default(), MemoryPoolStore::default());
    assert!(
        top_up_pool(&a, me, m, &mut pool, false, None, &mut rng)
            .await
            .unwrap()
            > 0
    );
    let (proposal, hash) = ([3; 16], [4; 32]);
    let (held, _) = signing::commit(&m.key_package().unwrap(), &mut rng);
    nonces.put(proposal, hash, vec![held], None).unwrap();
    let (_, state) = load_state(&a, me, m).await.unwrap();
    let published = state.pools[&me.public().sig_pk].commitments.clone();

    assert_eq!(seat_of(&b, me, m).await, Seat::Here);
    name(&b, me, m, "Alice B").await.unwrap();
    assert!(matches!(seat_of(&a, me, m).await, Seat::Elsewhere(_)));
    assert_eq!(
        use_this_device(&a, me, m, &mut nonces, &mut pool)
            .await
            .unwrap(),
        Seat::Here
    );
    assert!(!nonces.contains(&proposal, &hash), "nonces are discarded");
    assert!(
        published.iter().all(|c| !pool.contains(c)),
        "the pool is discarded"
    );

    let resets = |chain: &zafe_proto::Chain| {
        chain
            .entries()
            .iter()
            .filter(|e| e.header.author == me.public().sig_pk)
            .filter_map(|e| e.decrypt(&m.log_key()).ok())
            .filter(|b| matches!(VaultEvent::from_bytes(b), Ok(VaultEvent::PoolReset)))
            .count()
    };
    top_up_pool(&a, me, m, &mut pool, false, None, &mut rng)
        .await
        .unwrap();
    let (chain, _) = load_state(&a, me, m).await.unwrap();
    assert_eq!(resets(&chain), 1, "the next top-up retires the old pool");
    top_up_pool(&a, me, m, &mut pool, false, None, &mut rng)
        .await
        .unwrap();
    let (chain, state) = load_state(&a, me, m).await.unwrap();
    assert_eq!(resets(&chain), 1, "once");
    assert!(state.pools[&me.public().sig_pk]
        .commitments
        .iter()
        .all(|c| pool.contains(c)));
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    assert!(matches!(seat_of(&b, me, m).await, Seat::Elsewhere(_)));
}

async fn lossy_proxy(target: String) -> (String, Arc<std::sync::atomic::AtomicBool>) {
    use axum::{body::Body, extract::Request, response::Response};
    let armed = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let trip = armed.clone();
    let client = reqwest::Client::new();
    let app = axum::Router::new().fallback(move |req: Request| {
        let (target, client, trip) = (target.clone(), client.clone(), trip.clone());
        async move {
            let (parts, body) = req.into_parts();
            let body = axum::body::to_bytes(body, usize::MAX).await.unwrap();
            let path = parts.uri.path_and_query().map_or("/", |p| p.as_str());
            let mut out = client
                .request(parts.method.clone(), format!("{target}{path}"))
                .body(body);
            for (k, v) in &parts.headers {
                if k != axum::http::header::HOST {
                    out = out.header(k, v);
                }
            }
            let answer = out.send().await.unwrap();
            let mut reply = Response::new(Body::empty());
            if parts.uri.path().starts_with("/v1/log/append")
                && trip.swap(false, std::sync::atomic::Ordering::SeqCst)
            {
                *reply.status_mut() = axum::http::StatusCode::INTERNAL_SERVER_ERROR;
                return reply;
            }
            *reply.status_mut() = answer.status();
            for (k, v) in answer.headers() {
                if k != axum::http::header::CONTENT_LENGTH
                    && k != axum::http::header::TRANSFER_ENCODING
                {
                    reply.headers_mut().insert(k, v.clone());
                }
            }
            *reply.body_mut() = Body::from(answer.bytes().await.unwrap());
            reply
        }
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    (format!("http://{addr}"), armed)
}

#[tokio::test]
async fn an_append_whose_answer_was_lost_never_parks() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let (url, armed) = lossy_proxy(relay.base_url().to_owned()).await;
    let a = device_at(&url, dir.path());
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    let own = |chain: &zafe_proto::Chain| {
        chain
            .entries()
            .iter()
            .filter(|e| e.header.author == me.public().sig_pk)
            .count()
    };
    let (chain, _) = load_state(&relay, me, m).await.unwrap();
    let before = own(&chain);

    armed.store(true, std::sync::atomic::Ordering::SeqCst);
    let lost = name(&a, me, m, "Alice").await;
    assert!(!armed.load(std::sync::atomic::Ordering::SeqCst));
    assert!(lost.is_err(), "the device never heard back");
    let (chain, _) = load_state(&relay, me, m).await.unwrap();
    assert!(
        own(&chain) > before,
        "the entry landed though its answer was lost ({lost:?})"
    );
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    name(&a, me, m, "Alice again").await.unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
}

#[tokio::test]
async fn a_restore_over_a_parked_vault_unparks_only_once_the_copy_is_in() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let (other_relay, other_ids, other_ms, _) = vault(2, 2, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let a = device(&relay, &dir.path().join("a"));
    let b = device(&relay, &dir.path().join("b"));
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    assert_eq!(seat_of(&b, me, m).await, Seat::Here);
    name(&b, me, m, "Alice B").await.unwrap();
    let index = elsewhere_at(&seat_of(&a, me, m).await);

    let bytes = |client: &RelayClient, vault: &[u8; 16]| -> Vec<Vec<u8>> {
        client
            .log_cache()
            .unwrap()
            .read(vault)
            .unwrap()
            .iter()
            .map(|e| e.to_bytes().unwrap())
            .collect()
    };
    let other = device(&other_relay, &dir.path().join("other"));
    load_state(&other, &other_ids[0], &other_ms[0])
        .await
        .unwrap();
    let foreign = bytes(&other, &other_ms[0].descriptor.vault_id);
    let cache = a.log_cache().unwrap();
    assert!(install_log_copy(cache, m, &foreign).is_err());
    assert_eq!(elsewhere_at(&seat_of(&a, me, m).await), index);
    assert!(install_log_copy(cache, m, &[vec![7; 40]]).is_err());
    assert_eq!(elsewhere_at(&seat_of(&a, me, m).await), index);

    let backup = bytes(&b, &m.descriptor.vault_id);
    install_log_copy(cache, m, &backup).unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    name(&a, me, m, "Alice restored").await.unwrap();
    assert!(matches!(seat_of(&b, me, m).await, Seat::Elsewhere(_)));
}

#[cfg(unix)]
#[tokio::test]
async fn a_journal_that_cannot_be_written_reads_but_never_writes() {
    use std::os::unix::fs::PermissionsExt;
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    name(&relay, me, m, "Alice").await.unwrap();
    let a = device(&relay, dir.path());
    let journal = journal(dir.path(), m);
    std::fs::create_dir_all(&journal).unwrap();
    std::fs::set_permissions(&journal, std::fs::Permissions::from_mode(0o500)).unwrap();

    let loaded = load_vault(&a, me, m).await.unwrap();
    assert_eq!(loaded.seat, Seat::Here, "a full disk still reads");
    let refused = name(&a, me, m, "Alice 2").await;
    assert!(
        matches!(refused, Err(NodeError::SeatJournalFull(_))),
        "{refused:?}"
    );
    assert!(refused
        .unwrap_err()
        .to_string()
        .starts_with("not enough space to record this device's entries"));

    std::fs::set_permissions(&journal, std::fs::Permissions::from_mode(0o700)).unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    name(&a, me, m, "Alice 2").await.unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    let b = device(&relay, &dir.path().join("b"));
    assert_eq!(seat_of(&b, me, m).await, Seat::Here);
    name(&b, me, m, "Alice B").await.unwrap();
    assert!(
        matches!(seat_of(&a, me, m).await, Seat::Elsewhere(_)),
        "seeded once there was room"
    );
}

#[tokio::test]
async fn the_creator_journals_created_as_it_appends_it() {
    let dir = tempfile::tempdir().unwrap();
    let caches = dir.path().to_path_buf();
    let (relay, ids, ms, _) =
        vault_keyed_through(zafe_relay::Relay::new(), 2, 3, false, |relay, i| {
            device(relay, &caches.join(format!("m{i}")))
        })
        .await;
    let (chain, _) = load_state(&relay, &ids[0], &ms[0]).await.unwrap();
    let created = chain.entries()[0].hash().unwrap();
    let creator = dir.path().join("m0");
    let journaled: Vec<String> = std::fs::read_dir(journal(&creator, &ms[0]))
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    assert_eq!(journaled, vec![hex::encode(created)]);
    assert!(
        !creator
            .join(format!(
                "{}.{}",
                hex::encode(ms[0].descriptor.vault_id),
                state_dir::SEAT_SEEDED_EXT
            ))
            .exists(),
        "journaled at the append, not by a first load"
    );
}

#[tokio::test]
async fn a_parked_device_refuses_even_when_it_cannot_discard() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let dir = tempfile::tempdir().unwrap();
    let (me, m) = (&ids[0], &ms[0]);
    let a = device(&relay, &dir.path().join("a"));
    let b = device(&relay, &dir.path().join("b"));
    let mut rng = StdRng::seed_from_u64(91);
    let files = dir.path().join("stores");
    let key = || NonceKey::derive(b"seeds", &m.descriptor.vault_id);
    let counter = MemoryCounter::new(40, [4; 32]);
    let (mut nonces, mut pool) = AnchoredStore::new(
        &files,
        Arc::new(counter),
        Arc::new(MemorySecret::new([6; 32])),
    )
    .scope(
        m.descriptor.vault_id,
        b"seeds",
        FileNonceStore::new(files.join("nonces"), key()),
        FilePoolStore::new(files.join("pool"), key()),
    );
    nonces.settle_destroyed(0);
    let (proposal, hash) = ([5; 16], [6; 32]);
    let (held, _) = signing::commit(&m.key_package().unwrap(), &mut rng);
    nonces.put(proposal, hash, vec![held], None).unwrap();
    assert_eq!(seat_of(&a, me, m).await, Seat::Here);
    assert_eq!(seat_of(&b, me, m).await, Seat::Here);
    name(&b, me, m, "Alice B").await.unwrap();

    let mut snapshot = nonces.snapshot(&pool).unwrap();
    let answered = respond(&a, me, m, &nu6_3_network(), 10, &mut snapshot, &mut rng).await;
    assert!(
        matches!(answered, Err(NodeError::SeatElsewhere { .. })),
        "a store that can't discard still refuses: {answered:?}"
    );
    assert!(nonces.contains(&proposal, &hash), "nothing discarded yet");

    let (chain, state) = load_state(&a, me, m).await.unwrap();
    let helped = help_repairs(
        &a,
        me,
        m,
        &chain,
        &state,
        &dir.path().join("repair"),
        Duration::ZERO,
        &mut rng,
    )
    .await;
    assert!(
        matches!(helped, Err(NodeError::SeatElsewhere { .. })),
        "{helped:?}"
    );
    let silent = SilentSigners::at(dir.path().join("silent.bin"));
    let view = ChainView {
        tip: 10,
        spends: Vec::new(),
        dropped: Vec::new(),
        settled: true,
    };
    let requested = request_signatures(
        &a,
        me,
        m,
        &nu6_3_network(),
        &view,
        proposal,
        &std::collections::BTreeSet::new(),
        &silent,
        &mut nonces,
        &mut pool,
        &mut rng,
    )
    .await;
    assert!(
        matches!(requested, Err(NodeError::SeatElsewhere { .. })),
        "{:?}",
        requested.map(|_| ())
    );
    assert!(
        !nonces.contains(&proposal, &hash),
        "the next writable store discards"
    );
}
