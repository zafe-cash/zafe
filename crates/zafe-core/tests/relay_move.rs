pub mod common;
pub mod linking;

use std::{
    path::PathBuf,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
};

use common::relay_vault::{start_relay_holding, vault_at, HeldGrants};
use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    link::{computer, phone},
    log_cache::LogCache,
    moves::{MoveLink, MoveMessage, MoveTarget, MOVE_LINK_BASE},
    node::{
        self, followed_relay_in, install_log_copy, load_state, set_name, MoveStatus, NodeError,
        VaultMaterial,
    },
    pq::PqKeys,
    relay_client::RelayClient,
};
use zafe_proto::{Envelope, Identity, Kind};
use zafe_relay::Relay;

async fn serve(relay: Relay) -> String {
    serve_counting(relay).await.0
}

async fn serve_counting(relay: Relay) -> (String, Arc<AtomicUsize>) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let hits = Arc::new(AtomicUsize::new(0));
    let counter = hits.clone();
    let app = relay.router().layer(axum::middleware::from_fn(
        move |req: axum::extract::Request, next: axum::middleware::Next| {
            let counter = counter.clone();
            async move {
                counter.fetch_add(1, Ordering::SeqCst);
                next.run(req).await
            }
        },
    ));
    tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    (format!("http://{addr}"), hits)
}

struct World {
    dir: tempfile::TempDir,
    old: String,
    ids: Vec<Identity>,
    material: Vec<VaultMaterial>,
}

impl World {
    fn cache_dir(&self, i: usize) -> PathBuf {
        self.dir.path().join(format!("copy-{i}"))
    }

    fn client(&self, i: usize, url: &str) -> RelayClient {
        RelayClient::new(url).with_log_cache(Some(LogCache::in_dir(self.cache_dir(i))))
    }

    fn old(&self, i: usize) -> RelayClient {
        self.client(i, &self.old)
    }

    fn material(&self, i: usize) -> VaultMaterial {
        let mut m = self.material[i].clone();
        if let Some(relay) = followed_relay_in(&self.cache_dir(i), &m).unwrap() {
            m.relay = relay;
        }
        m
    }

    fn here(&self, i: usize) -> RelayClient {
        let m = self.material(i);
        self.client(i, &m.relay.url)
    }

    async fn len(&self, i: usize, client: &RelayClient) -> u64 {
        load_state(client, &self.ids[i], &self.material(i))
            .await
            .unwrap()
            .0
            .len()
    }

    async fn old_len(&self) -> u64 {
        let bare = RelayClient::new(&self.old).with_log_cache(None);
        load_state(&bare, &self.ids[1], &self.material[1])
            .await
            .unwrap()
            .0
            .len()
    }

    async fn name(&self, i: usize, text: &str) -> Result<(), NodeError> {
        let mut rng = StdRng::seed_from_u64(200 + i as u64);
        set_name(
            &self.here(i),
            &self.ids[i],
            &self.material(i),
            text,
            &mut rng,
        )
        .await
    }

    async fn move_to(&self, i: usize, url: &str) -> Result<node::MoveStarted, NodeError> {
        node::move_vault(
            &self.old(i),
            &self.ids[i],
            &self.material(i),
            url,
            None,
            &mut StdRng::seed_from_u64(400 + i as u64),
        )
        .await
    }

    async fn follow(&self, i: usize, link: &str) -> Result<MoveStatus, NodeError> {
        Box::pin(node::follow_move(
            &self.old(i),
            &self.ids[i],
            &self.material(i),
            &MoveLink::decode(link).unwrap(),
            &mut StdRng::seed_from_u64(500 + i as u64),
        ))
        .await
    }

    async fn progress(&self, i: usize) -> Option<MoveStatus> {
        node::move_progress(
            &self.old(i),
            &self.ids[i],
            &self.material(i),
            &mut StdRng::seed_from_u64(600 + i as u64),
        )
        .await
        .unwrap()
    }

    async fn notice(&self, i: usize) -> Result<Option<node::MoveNotice>, NodeError> {
        node::move_notice(&self.old(i), &self.ids[i], &self.material[i]).await
    }
}

async fn world(t: u16, n: u16, seed: u64) -> World {
    let dir = tempfile::tempdir().unwrap();
    let old = serve(Relay::new()).await;
    let relay = RelayClient::new(&old).with_log_cache(None);
    let (ids, material) = vault_at(&relay, t, n, seed).await;
    let w = World {
        dir,
        old,
        ids,
        material,
    };
    for i in 0..n as usize {
        w.len(i, &w.old(i)).await;
    }
    w
}

#[tokio::test]
async fn a_move_with_the_old_relay_alive() {
    let w = world(2, 3, 2).await;
    let (pc, pc_link, pc_view) = linking::link_a_computer(
        &w.old(1),
        &w.ids[1],
        &w.material(1),
        &w.dir.path().join("pc-before"),
    )
    .await;
    let (new, new_hits) = serve_counting(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    assert_eq!(started.notified.len(), 2, "notices for both other members");
    assert!(started.link.starts_with(MOVE_LINK_BASE));

    w.name(2, "Carol").await.unwrap();
    let old_len = w.len(2, &w.old(2)).await;

    let before = new_hits.load(Ordering::SeqCst);
    let notice = w.notice(1).await.unwrap().expect("a move notice");
    assert_eq!(notice.target, started.target);
    assert!(!notice.moved);
    MoveLink::decode(&started.link).unwrap();
    assert_eq!(
        new_hits.load(Ordering::SeqCst),
        before,
        "no request before the tap"
    );

    let status = w.follow(1, &started.link).await.unwrap();
    assert_eq!(status.needed, 2);
    assert!(status.switched, "{status:?}");
    assert!(new_hits.load(Ordering::SeqCst) > before);

    let bob = w.here(1);
    assert_eq!(bob.base_url(), new);
    let pc_me = pc_link.identity();
    let told = zafe_core::link::phone::notify_readers_moved(
        &w.old(1),
        &bob,
        &w.ids[1],
        &w.material[1],
        &w.material(1),
        &w.dir.path().join("pc-before").join("phone"),
    )
    .await
    .unwrap();
    assert_eq!(told, 1);
    let again = zafe_core::link::phone::notify_readers_moved(
        &w.old(1),
        &bob,
        &w.ids[1],
        &w.material[1],
        &w.material(1),
        &w.dir.path().join("pc-before").join("phone"),
    )
    .await
    .unwrap();
    assert_eq!(again, 0, "a reader already granted there isn't told twice");
    let err = zafe_core::link::computer::load_view(&pc, pc_me, &pc_view)
        .await
        .unwrap_err();
    assert!(
        matches!(
            &err,
            NodeError::Link(zafe_core::link::LinkError::Moved { to })
                if *to == zafe_core::moves::relay_host(&new)
        ),
        "the computer linked before the move is told: {err:?}"
    );
    let followed = zafe_core::link::computer::follow_moved(&pc, pc_me, &pc_view)
        .await
        .unwrap();
    assert_eq!(followed.relay.url, new);
    let again = zafe_core::link::computer::follow_moved(&pc, pc_me, &pc_view)
        .await
        .expect("the notice waits until the app saved the new view");
    assert_eq!(again.relay, followed.relay);
    assert_eq!(followed.relay.label, started.target.label);
    let (_, read) =
        zafe_core::link::computer::load_view(&pc.at(&followed.relay.url), pc_me, &followed)
            .await
            .expect("after its tap the computer reads the new relay");
    assert_eq!(read.moved().unwrap().target, started.target);
    let (chain, state) = load_state(&bob, &w.ids[1], &w.material(1)).await.unwrap();
    assert_eq!(chain.len(), old_len + 1);
    let moved = state.moved().expect("switched");
    assert_eq!(moved.index, old_len);
    assert_eq!(moved.target, started.target);
    assert_eq!(state.names[&w.ids[2].public().sig_pk], "Carol");

    let notice = w.notice(2).await.unwrap().unwrap();
    assert!(
        notice.moved,
        "the switching phone left VaultMoved in the notices"
    );
    let err = w.name(2, "Carol B").await.unwrap_err();
    assert!(
        matches!(&err, NodeError::VaultMoved { url } if *url == started.target.relay),
        "{err:?}"
    );
    let (computer, linked, view) =
        linking::link_a_computer(&bob, &w.ids[1], &w.material(1), &w.dir.path().join("pc")).await;
    assert_eq!(view.relay.url, new);
    let (_, seen) = zafe_core::link::computer::load_view(&computer, linked.identity(), &view)
        .await
        .expect("a computer linked after the move reads the new relay");
    assert_eq!(seen.moved().unwrap().target, started.target);
    let status = w.follow(2, &started.link).await.unwrap();
    assert!(status.switched);
    w.name(2, "Carol B").await.unwrap();
    assert_eq!(w.len(2, &w.here(2)).await, old_len + 2);
    assert!(w.progress(0).await.unwrap().switched);
    assert_eq!(w.here(0).base_url(), new);
    assert_eq!(w.len(0, &w.here(0)).await, old_len + 2);
    assert_eq!(w.old_len().await, old_len);
}

#[tokio::test]
async fn a_move_with_the_old_relay_dead() {
    let w = world(2, 3, 3).await;
    for i in 0..3 {
        w.len(i, &w.old(i)).await;
    }
    let dead = "http://127.0.0.1:9";
    let new = serve(Relay::new()).await;
    let client = |i: usize| w.client(i, dead);
    let mut rng = StdRng::seed_from_u64(9);
    let started = node::move_vault(&client(0), &w.ids[0], &w.material(0), &new, None, &mut rng)
        .await
        .unwrap();
    assert!(started.notified.is_empty(), "the old relay took no notices");
    let status = node::follow_move(
        &client(1),
        &w.ids[1],
        &w.material(1),
        &MoveLink::decode(&started.link).unwrap(),
        &mut rng,
    )
    .await
    .unwrap();
    assert!(status.switched);
    w.name(0, "Alice").await.unwrap();
    w.name(1, "Bob").await.unwrap();
    let (_, state) = load_state(&w.here(1), &w.ids[1], &w.material(1))
        .await
        .unwrap();
    assert_eq!(state.names.len(), 2);
}

#[tokio::test]
async fn two_of_five_switches_at_four_not_at_two_or_three() {
    let w = world(2, 5, 4).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    for (i, expect) in [(1, 2), (2, 3)] {
        let s = w.follow(i, &started.link).await.unwrap();
        assert_eq!((s.arrived.len(), s.needed, s.switched), (expect, 4, false));
    }
    w.name(1, "Bob").await.unwrap();
    assert_eq!(w.here(1).base_url(), w.old);
    let s = w.follow(3, &started.link).await.unwrap();
    assert!(s.switched, "4 of 5: {s:?}");
    let (_, state) = load_state(&w.here(3), &w.ids[3], &w.material(3))
        .await
        .unwrap();
    assert_eq!(state.moved().unwrap().arrived.len(), 4);
    assert_eq!(state.names[&w.ids[1].public().sig_pk], "Bob");
}

#[tokio::test]
async fn a_new_entry_on_the_new_relay_before_the_switch_is_refused() {
    let w = world(2, 3, 5).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    let mut m = w.material(0);
    m.relay.url = started.target.relay.clone();
    m.relay.label = started.target.label;
    let mut rng = StdRng::seed_from_u64(1);
    let err = set_name(&w.client(0, &new), &w.ids[0], &m, "Alice", &mut rng)
        .await
        .unwrap_err();
    assert!(
        matches!(err, NodeError::Protocol(ref e) if e.contains("before the vault switches")),
        "{err:?}"
    );
}

#[tokio::test]
async fn an_arrived_phones_write_after_the_switch_goes_to_the_new_relay() {
    let w = world(2, 3, 6).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    assert!(w.follow(1, &started.link).await.unwrap().switched);
    let old_len = w.old_len().await;
    let mut rng = StdRng::seed_from_u64(2);
    set_name(&w.old(0), &w.ids[0], &w.material[0], "Alice", &mut rng)
        .await
        .unwrap();
    assert_eq!(w.old_len().await, old_len, "nothing new on the old relay");
    let (_, state) = load_state(&w.here(1), &w.ids[1], &w.material(1))
        .await
        .unwrap();
    assert_eq!(state.names[&w.ids[0].public().sig_pk], "Alice");
    assert_eq!(w.here(0).base_url(), new);
}

#[tokio::test]
async fn a_restore_from_a_pre_move_backup_follows() {
    let w = world(2, 3, 7).await;
    let backup: Vec<Vec<u8>> = LogCache::in_dir(w.cache_dir(2))
        .read(&w.material[2].descriptor.vault_id)
        .unwrap()
        .iter()
        .map(|e| e.to_bytes().unwrap())
        .collect();
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    assert!(w.follow(1, &started.link).await.unwrap().switched);
    w.name(1, "Bob").await.unwrap();

    let restored = w.dir.path().join("restored");
    let cache = LogCache::in_dir(&restored);
    install_log_copy(&cache, &w.material[2], &backup).unwrap();
    let old = RelayClient::new(&w.old).with_log_cache(Some(cache.clone()));
    let notice = node::move_notice(&old, &w.ids[2], &w.material[2])
        .await
        .unwrap()
        .unwrap();
    assert!(notice.moved);
    let mut rng = StdRng::seed_from_u64(3);
    let status = node::follow_move(
        &old,
        &w.ids[2],
        &w.material[2],
        &MoveLink::decode(&started.link).unwrap(),
        &mut rng,
    )
    .await
    .unwrap();
    assert!(status.switched);
    let relay = followed_relay_in(&restored, &w.material[2])
        .unwrap()
        .unwrap();
    let mut m = w.material[2].clone();
    m.relay = relay;
    let client = RelayClient::new(&new).with_log_cache(Some(cache));
    let (_, state) = load_state(&client, &w.ids[2], &m).await.unwrap();
    assert_eq!(state.names[&w.ids[1].public().sig_pk], "Bob");
}

#[tokio::test]
async fn a_move_that_could_not_start_keeps_the_one_before_it() {
    let w = world(2, 3, 41).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    assert!(w.follow(1, &started.link).await.unwrap().switched);
    assert_eq!(w.here(1).base_url(), new);
    let gone = "http://127.0.0.1:1";
    node::move_vault(
        &w.here(1),
        &w.ids[1],
        &w.material(1),
        gone,
        None,
        &mut StdRng::seed_from_u64(9),
    )
    .await
    .unwrap_err();
    assert_eq!(w.here(1).base_url(), new, "still where the vault moved to");
    w.name(1, "Bob").await.unwrap();
}

#[tokio::test]
async fn a_cancelled_move_is_not_followed() {
    let w = world(2, 3, 8).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    node::cancel_move(
        &w.old(0),
        &w.ids[0],
        &w.material(0),
        &mut StdRng::seed_from_u64(4),
    )
    .await
    .unwrap();
    assert_eq!(w.notice(1).await.unwrap(), None);
    let err = w.follow(1, &started.link).await.unwrap_err();
    assert!(matches!(err, NodeError::MoveNotFound), "{err:?}");
    let again = serve(Relay::new()).await;
    w.move_to(0, &again).await.unwrap();
}

#[tokio::test]
async fn a_cancel_withheld_on_both_relays_still_leaves_one_history() {
    let w = world(2, 3, 9).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    node::cancel_move(
        &w.old(0),
        &w.ids[0],
        &w.material(0),
        &mut StdRng::seed_from_u64(4),
    )
    .await
    .unwrap();
    for (url, label) in [
        (new.clone(), started.target.label),
        (w.old.clone(), w.material[2].label()),
    ] {
        let client = RelayClient::new(&url).with_log_cache(None);
        let inbox = client.inbox(&w.ids[2], label, 0).await.unwrap();
        let cursors: Vec<u64> = inbox
            .iter()
            .filter(|(_, e)| e.header.kind == Kind::MoveCancelled)
            .map(|(c, _)| *c)
            .collect();
        assert_eq!(cursors.len(), 1);
        client.ack_inbox(&w.ids[2], label, &cursors).await.unwrap();
    }
    assert!(w.follow(2, &started.link).await.unwrap().switched);
    let old_len = w.old_len().await;
    for i in [1, 0] {
        assert!(w.notice(i).await.unwrap().unwrap().moved);
        let err = w.name(i, "x").await.unwrap_err();
        assert!(matches!(err, NodeError::VaultMoved { .. }), "{err:?}");
    }
    assert_eq!(w.old_len().await, old_len);
    for (i, name) in [(0, "Alice"), (1, "Bob")] {
        assert!(w.follow(i, &started.link).await.unwrap().switched);
        w.name(i, name).await.unwrap();
        assert_eq!(w.here(i).base_url(), new);
    }
    let (_, state) = load_state(&w.here(1), &w.ids[1], &w.material(1))
        .await
        .unwrap();
    assert_eq!(state.names.len(), 2);
}

#[tokio::test]
async fn two_moves_honest_phones_reach_m_only_once() {
    let w = world(2, 3, 10).await;
    let (r1, r2) = (serve(Relay::new()).await, serve(Relay::new()).await);
    let one = w.move_to(0, &r1).await.unwrap();
    let two = w.move_to(1, &r2).await.unwrap();
    assert!(w.follow(2, &one.link).await.unwrap().switched);
    let err = w.follow(1, &one.link).await.unwrap_err();
    assert!(matches!(err, NodeError::MoveInProgress), "{err:?}");
    let err = w.follow(2, &two.link).await.unwrap_err();
    assert!(
        matches!(err, NodeError::MoveStale | NodeError::MoveInProgress),
        "{err:?}"
    );
    let s = w.progress(1).await.unwrap();
    assert!(!s.switched && s.arrived.len() == 1, "{s:?}");
    node::cancel_move(
        &w.old(1),
        &w.ids[1],
        &w.material(1),
        &mut StdRng::seed_from_u64(1),
    )
    .await
    .unwrap();
    assert!(w.follow(1, &one.link).await.unwrap().switched);
}

#[tokio::test]
async fn two_switches_from_the_same_point_are_both_refused() {
    let w = world(2, 3, 11).await;
    let (r1, r2) = (serve(Relay::new()).await, serve(Relay::new()).await);
    let one = w.move_to(0, &r1).await.unwrap();
    let two = w.move_to(1, &r2).await.unwrap();
    assert!(w.follow(2, &one.link).await.unwrap().switched);
    let status = node::follow_move(
        &w.old(2),
        &w.ids[2],
        &w.material[2],
        &MoveLink::decode(&two.link).unwrap(),
        &mut StdRng::seed_from_u64(5),
    )
    .await;
    assert!(matches!(status, Err(NodeError::MoveStale)), "{status:?}");
    let mut rng = StdRng::seed_from_u64(6);
    let carol_sig = two.target.sign(&w.ids[2]);
    let msg = MoveMessage::Arrival {
        target: two.target.clone(),
        signature: carol_sig,
        create_token: None,
    };
    let env = Envelope::sealed(
        &w.ids[2],
        w.ids[1].public(),
        two.target.label,
        1,
        Kind::Arrival,
        &msg.seal(
            &w.ids[2],
            w.ids[1].public(),
            PqKeys::derive(w.ids[1].seeds()).public(),
            &two.target.label,
            &mut StdRng::seed_from_u64(60),
        ),
        &mut rng,
    )
    .unwrap();
    RelayClient::new(&r2).send(&w.ids[2], &env).await.unwrap();
    let s = w.progress(1).await.unwrap();
    assert!(s.switched, "{s:?}");
    let err = node::move_notice(&w.old(0), &w.ids[0], &w.material[0])
        .await
        .unwrap_err();
    assert!(matches!(err, NodeError::TwoMoves), "{err:?}");
}

#[tokio::test]
async fn a_link_without_a_members_arrival_is_refused() {
    let w = world(2, 3, 12).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    let mut forged = MoveLink::decode(&started.link).unwrap();
    forged.label = [9; 16];
    let err = w.follow(1, &forged.encode()).await.unwrap_err();
    assert!(matches!(err, NodeError::MoveNotFound), "{err:?}");
    let mut forged = MoveLink::decode(&started.link).unwrap();
    forged.move_id = [9; 16];
    let err = w.follow(1, &forged.encode()).await.unwrap_err();
    assert!(matches!(err, NodeError::MoveNotFound), "{err:?}");
}

#[tokio::test]
async fn an_expired_or_replayed_move_is_refused() {
    let w = world(2, 3, 13).await;
    let new = serve(Relay::new()).await;
    let (chain, _) = load_state(&w.old(0), &w.ids[0], &w.material(0))
        .await
        .unwrap();
    let target = MoveTarget {
        vault_id: w.material[0].descriptor.vault_id,
        move_id: zafe_core::moves::move_id_for(&w.ids[0].public().sig_pk, &[8; 16]),
        relay: zafe_core::moves::normalize_relay_url(&new).unwrap(),
        label: [8; 16],
        base_index: chain.len() - 1,
        base_hash: chain.head(),
        expiry: 1,
    };
    let ids = node::VaultIds {
        vault: target.vault_id,
        label: target.label,
    };
    node::reseed_relay(&w.client(0, &new), &w.ids[0], ids, &w.material[0].log_key())
        .await
        .unwrap();
    let msg = MoveMessage::Arrival {
        target: target.clone(),
        signature: target.sign(&w.ids[0]),
        create_token: None,
    };
    let env = Envelope::sealed(
        &w.ids[0],
        w.ids[1].public(),
        target.label,
        1,
        Kind::Arrival,
        &msg.seal(
            &w.ids[0],
            w.ids[1].public(),
            PqKeys::derive(w.ids[1].seeds()).public(),
            &target.label,
            &mut StdRng::seed_from_u64(61),
        ),
        &mut StdRng::seed_from_u64(1),
    )
    .unwrap();
    RelayClient::new(&new).send(&w.ids[0], &env).await.unwrap();
    let err = w
        .follow(1, &MoveLink::of(&target).encode())
        .await
        .unwrap_err();
    assert!(matches!(err, NodeError::MoveExpired), "{err:?}");

    let r1 = serve(Relay::new()).await;
    let one = w.move_to(0, &r1).await.unwrap();
    assert!(w.follow(1, &one.link).await.unwrap().switched);
    assert!(w.progress(0).await.unwrap().switched);
    let r2 = serve(Relay::new()).await;
    let two = node::move_vault(
        &w.here(0),
        &w.ids[0],
        &w.material(0),
        &r2,
        None,
        &mut StdRng::seed_from_u64(2),
    )
    .await
    .unwrap();
    let s = node::follow_move(
        &w.here(1),
        &w.ids[1],
        &w.material(1),
        &MoveLink::decode(&two.link).unwrap(),
        &mut StdRng::seed_from_u64(3),
    )
    .await
    .unwrap();
    assert!(s.switched);
    let err = node::follow_move(
        &w.here(1),
        &w.ids[1],
        &w.material(1),
        &MoveLink::decode(&one.link).unwrap(),
        &mut StdRng::seed_from_u64(4),
    )
    .await
    .unwrap_err();
    assert!(matches!(err, NodeError::MoveStale), "{err:?}");
}

#[tokio::test]
async fn an_envelope_from_the_old_relay_is_dropped_by_the_new_one() {
    let w = world(2, 3, 14).await;
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    let env = Envelope::sealed(
        &w.ids[0],
        w.ids[1].public(),
        w.material[0].label(),
        zafe_core::node::SeqCounter::default().next_seq(),
        Kind::Arrival,
        b"replayed",
        &mut StdRng::seed_from_u64(1),
    )
    .unwrap();
    assert!(RelayClient::new(&new).send(&w.ids[0], &env).await.is_err());
    assert_ne!(w.material[0].label(), started.target.label);
}

#[tokio::test]
async fn a_second_move_starts_from_where_the_first_one_went() {
    let w = world(2, 3, 15).await;
    let second = serve(Relay::new()).await;
    let started = w.move_to(0, &second).await.unwrap();
    assert!(w.follow(1, &started.link).await.unwrap().switched);
    assert!(w.progress(0).await.unwrap().switched);
    assert_eq!(w.here(0).base_url(), second);

    let third = serve(Relay::new()).await;
    let again = node::move_vault(
        &w.here(0),
        &w.ids[0],
        &w.material(0),
        &third,
        None,
        &mut StdRng::seed_from_u64(700),
    )
    .await
    .unwrap();
    assert_eq!(
        w.here(0).base_url(),
        second,
        "until the second move switches"
    );
    w.name(0, "Alice").await.unwrap();

    let status = Box::pin(node::follow_move(
        &w.here(1),
        &w.ids[1],
        &w.material(1),
        &MoveLink::decode(&again.link).unwrap(),
        &mut StdRng::seed_from_u64(701),
    ))
    .await
    .unwrap();
    assert!(status.switched, "{status:?}");
    let (_, state) = load_state(&w.here(1), &w.ids[1], &w.material(1))
        .await
        .unwrap();
    assert_eq!(state.names[&w.ids[0].public().sig_pk], "Alice");
    assert_eq!(state.moves.len(), 2);
    let progress = node::move_progress(
        &w.here(0),
        &w.ids[0],
        &w.material(0),
        &mut StdRng::seed_from_u64(702),
    )
    .await
    .unwrap()
    .unwrap();
    assert!(progress.switched);
    assert_eq!(w.here(0).base_url(), third);
}

#[tokio::test]
async fn a_straggler_that_never_read_the_notice_cannot_fork_the_old_relay() {
    let w = world(2, 3, 16).await;
    let second = serve(Relay::new()).await;
    let started = w.move_to(0, &second).await.unwrap();
    assert!(w.follow(1, &started.link).await.unwrap().switched);
    let old_len = w.old_len().await;

    let err = w.name(2, "Carol").await.unwrap_err();
    assert!(
        matches!(&err, NodeError::VaultMoved { url } if *url == started.target.relay),
        "{err:?}"
    );
    assert_eq!(w.old_len().await, old_len);
    assert!(w.follow(2, &started.link).await.unwrap().switched);
    w.name(2, "Carol").await.unwrap();

    assert!(w.progress(0).await.unwrap().switched);
    let third = serve(Relay::new()).await;
    let again = node::move_vault(
        &w.here(0),
        &w.ids[0],
        &w.material(0),
        &third,
        None,
        &mut StdRng::seed_from_u64(800),
    )
    .await
    .unwrap();
    let status = Box::pin(node::follow_move(
        &w.here(1),
        &w.ids[1],
        &w.material(1),
        &MoveLink::decode(&again.link).unwrap(),
        &mut StdRng::seed_from_u64(801),
    ))
    .await
    .unwrap();
    assert!(status.switched, "{status:?}");
    let err = w.name(2, "Carol B").await.unwrap_err();
    assert!(
        matches!(&err, NodeError::VaultMoved { url } if *url == again.target.relay),
        "{err:?}"
    );
    let status = Box::pin(node::follow_move(
        &w.here(2),
        &w.ids[2],
        &w.material(2),
        &MoveLink::decode(&again.link).unwrap(),
        &mut StdRng::seed_from_u64(802),
    ))
    .await
    .unwrap();
    assert!(status.switched, "{status:?}");
    w.name(2, "Carol B").await.unwrap();
    assert_eq!(w.here(2).base_url(), third);
}

#[test]
fn a_cancel_outlives_its_move_on_the_relay() {
    const _: () =
        assert!(zafe_relay::DELIVERY_RETENTION_SECS > zafe_core::moves::MOVE_LIFETIME_SECS);
}

#[tokio::test]
async fn an_unlink_while_the_phone_tells_of_a_server_move_holds() {
    let w = world(2, 3, 31).await;
    let state = w.dir.path().join("pc").join("phone");
    let (pc, link, view) = linking::link_a_computer(
        &w.old(1),
        &w.ids[1],
        &w.material(1),
        &w.dir.path().join("pc"),
    )
    .await;
    let held = Arc::new(HeldGrants::default());
    let new = start_relay_holding(Relay::new(), held.clone()).await;
    let started = w.move_to(0, new.base_url()).await.unwrap();
    assert!(w.follow(1, &started.link).await.unwrap().switched);
    held.is_on.store(true, Ordering::SeqCst);
    let (me, here, material, before) = (&w.ids[1], w.here(1), w.material(1), w.old(1));
    let reader = link.identity().public().sig_pk;
    let unlink = async {
        held.asked.notified().await;
        let unlinked = phone::unlink(&here, me, &material, &reader, &state).await;
        held.let_go.notify_one();
        unlinked
    };
    let tell = phone::notify_readers_moved(&before, &here, me, &w.material[1], &material, &state);
    let (_, unlinked) = tokio::join!(tell, unlink);
    let listed = phone::linked(&here, me, &material).await.unwrap();
    assert!(
        listed.iter().all(|reader| reader.revoked),
        "unlinked, and let in on the new server"
    );
    unlinked.unwrap();
    assert!(computer::follow_moved(&pc, link.identity(), &view)
        .await
        .is_err());
}

#[tokio::test]
async fn a_link_left_open_before_a_server_move_ends_with_the_move() {
    let w = world(2, 3, 32).await;
    let state = w.dir.path().join("phone");
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let left = computer::PendingLink::new(&w.old, now, &mut StdRng::seed_from_u64(33)).unwrap();
    let before = w.material(1);
    phone::grant(&w.old(1), &w.ids[1], &before, left.code(), &state, now)
        .await
        .unwrap();
    let new = serve(Relay::new()).await;
    let started = w.move_to(0, &new).await.unwrap();
    assert!(w.follow(1, &started.link).await.unwrap().switched);
    phone::notify_readers_moved(
        &w.old(1),
        &w.here(1),
        &w.ids[1],
        &before,
        &w.material(1),
        &state,
    )
    .await
    .unwrap();
    let there = phone::linked(&w.old(1), &w.ids[1], &before).await.unwrap();
    assert!(there.iter().all(|reader| reader.revoked));
    let settled = phone::settle_pending(&w.here(1), &w.ids[1], &w.material(1), &state, &[])
        .await
        .unwrap();
    assert_eq!(settled, 1);
    assert!(phone::pending_grants(&state, &w.ids[1], &w.material(1))
        .unwrap()
        .is_empty());
}
