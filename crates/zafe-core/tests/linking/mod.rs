use std::time::Duration;

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    link::{computer, phone},
    node::VaultMaterial,
    relay_client::RelayClient,
    view::ViewMaterial,
};
use zafe_proto::Identity;

pub async fn link_a_computer(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    dir: &std::path::Path,
) -> (RelayClient, computer::PendingLink, ViewMaterial) {
    let now = || {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_secs()
    };
    let computer_relay = RelayClient::new(relay.base_url()).with_log_cache(Some(
        zafe_core::log_cache::LogCache::in_dir(dir.join("computer-log")),
    ));
    let mut rng = StdRng::seed_from_u64(72);
    let pending = computer::PendingLink::new(relay.base_url(), now(), &mut rng).unwrap();
    let code = pending.code().clone();
    phone::grant(relay, me, m, &code, &dir.join("phone"), now())
        .await
        .unwrap();
    let mut pinned = None;
    for _ in 0..100 {
        pinned = computer::await_hello(&computer_relay, &pending, now())
            .await
            .unwrap();
        if pinned.is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    let confirmed = pinned.expect("hello").words_match();
    while !phone::send_material(relay, me, m, &code, &dir.join("phone"))
        .await
        .unwrap()
    {
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    loop {
        if let Some(view) = computer::await_material(&computer_relay, &pending, &confirmed)
            .await
            .unwrap()
        {
            return (computer_relay, pending, view);
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}
