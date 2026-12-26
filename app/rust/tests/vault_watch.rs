mod two_members;

use std::{
    sync::mpsc::{self, Receiver, RecvTimeoutError},
    time::Duration,
};

use rand::{rngs::StdRng, SeedableRng};
use rust_lib_zafe::api::watch::{
    stop_vault_watch, watch_vault_with, VaultActivity, VaultActivityKind,
};
use two_members::{serve, two_member_vault};
use zafe_core::{
    node::{set_name, VaultMaterial},
    relay_client::RelayClient,
};
use zafe_proto::{Envelope, Identity, Kind};

fn start(id: &Identity, material: &VaultMaterial, watch_id: i64) -> Receiver<VaultActivity> {
    let (tx, rx) = mpsc::channel();
    watch_vault_with(
        id.seeds().to_bytes(),
        material.to_bytes().unwrap(),
        watch_id,
        move |event| tx.send(event).is_ok(),
    )
    .unwrap();
    rx
}

fn next(rx: &Receiver<VaultActivity>) -> VaultActivityKind {
    rx.recv_timeout(Duration::from_secs(10))
        .expect("an event in time")
        .kind
}

fn assert_ended(rx: &Receiver<VaultActivity>) {
    loop {
        match rx.recv_timeout(Duration::from_secs(5)) {
            Err(RecvTimeoutError::Disconnected) => return,
            Err(RecvTimeoutError::Timeout) => panic!("the watch is still running"),
            Ok(event) => assert_ne!(event.kind, VaultActivityKind::Activity, "{event:?}"),
        }
    }
}

#[test]
fn vault_watch_reports_activity_and_stops() {
    let log_dir = std::env::temp_dir().join(format!("zafe-vault-watch-{}", std::process::id()));
    rust_lib_zafe::api::app::init_storage(
        log_dir.to_string_lossy().into_owned(),
        log_dir.to_string_lossy().into_owned(),
    );
    let rt = tokio::runtime::Runtime::new().unwrap();
    let url = serve(
        &rt,
        zafe_relay::Relay::new()
            .with_limits(zafe_relay::limits::Limits::hosted())
            .router(),
    );
    let relay = RelayClient::new(url.clone());
    let (ids, material) = rt.block_on(two_member_vault(&relay));

    let events = start(&ids[0], &material, 1);
    assert_eq!(next(&events), VaultActivityKind::Connected);

    let mut rng = StdRng::seed_from_u64(7);
    rt.block_on(set_name(&relay, &ids[1], &material, "Bob", &mut rng))
        .unwrap();
    assert_eq!(next(&events), VaultActivityKind::Activity);

    let vault = material.label();
    let envelope = Envelope::sealed(
        &ids[1],
        ids[0].public(),
        vault,
        zafe_core::node::SeqCounter::default().next_seq(),
        Kind::LinkSync,
        b"hello",
        &mut rng,
    )
    .unwrap();
    rt.block_on(relay.send(&ids[1], &envelope)).unwrap();
    assert_eq!(next(&events), VaultActivityKind::Activity);

    stop_vault_watch(1);
    assert_ended(&events);

    let first = start(&ids[0], &material, 2);
    assert_eq!(next(&first), VaultActivityKind::Connected);
    let second = start(&ids[0], &material, 3);
    assert_eq!(next(&second), VaultActivityKind::Connected);
    assert_ended(&first);
    stop_vault_watch(2);
    let envelope = Envelope::sealed(
        &ids[1],
        ids[0].public(),
        vault,
        zafe_core::node::SeqCounter::default().next_seq(),
        Kind::LinkSync,
        b"hello",
        &mut rng,
    )
    .unwrap();
    rt.block_on(relay.send(&ids[1], &envelope)).unwrap();
    assert_eq!(next(&second), VaultActivityKind::Activity);
    stop_vault_watch(3);
    assert_ended(&second);

    stop_vault_watch(4);
    let overtaken = start(&ids[0], &material, 4);
    assert_ended(&overtaken);

    let old = serve(
        &rt,
        axum::Router::new().route("/health", axum::routing::get(|| async { "ok" })),
    );
    let mut moved = material.clone();
    moved.relay.url = old.clone();
    let events = start(&ids[0], &moved, 5);
    assert_eq!(next(&events), VaultActivityKind::Unsupported);
    assert_ended(&events);
}
