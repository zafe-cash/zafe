use std::time::Duration;

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    node::{create_vault, join_vault, run_keygen, seal, top_up_pool, KeygenOptions, VaultMaterial},
    relay_client::RelayClient,
    session::MemoryPoolStore,
};
use zafe_proto::Identity;

use super::nu6_3_network;

pub async fn start_relay() -> RelayClient {
    start_relay_with(zafe_relay::Relay::new()).await
}

pub async fn start_relay_with(relay: zafe_relay::Relay) -> RelayClient {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, relay.router()).await.unwrap() });
    RelayClient::new(format!("http://{addr}"))
}

pub async fn vault(
    t: u16,
    n: u16,
    pools: bool,
) -> (
    RelayClient,
    Vec<Identity>,
    Vec<VaultMaterial>,
    Vec<MemoryPoolStore>,
) {
    vault_on(zafe_relay::Relay::new(), t, n, pools).await
}

pub async fn vault_on(
    relay: zafe_relay::Relay,
    t: u16,
    n: u16,
    pools: bool,
) -> (
    RelayClient,
    Vec<Identity>,
    Vec<VaultMaterial>,
    Vec<MemoryPoolStore>,
) {
    vault_keyed_through(relay, t, n, pools, |relay, _| relay.clone()).await
}

pub async fn vault_keyed_through(
    relay: zafe_relay::Relay,
    t: u16,
    n: u16,
    pools: bool,
    keygen_client: impl Fn(&RelayClient, usize) -> RelayClient,
) -> (
    RelayClient,
    Vec<Identity>,
    Vec<VaultMaterial>,
    Vec<MemoryPoolStore>,
) {
    let relay = start_relay_with(relay).await;
    vault_at(relay, t, n, pools, 70 + u64::from(n), keygen_client).await
}

pub async fn vault_at(
    relay: RelayClient,
    t: u16,
    n: u16,
    pools: bool,
    seed: u64,
    keygen_client: impl Fn(&RelayClient, usize) -> RelayClient,
) -> (
    RelayClient,
    Vec<Identity>,
    Vec<VaultMaterial>,
    Vec<MemoryPoolStore>,
) {
    let mut rng = StdRng::seed_from_u64(seed);
    let ids: Vec<Identity> = (0..n).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(&relay, &ids[0], "Retry", t, n, &mut rng)
        .await
        .unwrap();
    for id in &ids[1..] {
        join_vault(&relay, id, &invite).await.unwrap();
    }
    seal(&relay, &ids[0], &invite).await.unwrap();
    let number = futures::future::join_all(ids.iter().map(|id| safety_words(&relay, id, &invite)))
        .await
        .into_iter()
        .map(Result::unwrap)
        .reduce(|a, b| {
            assert_eq!(a, b, "every member sees the same safety words");
            a
        })
        .unwrap();
    let net = nu6_3_network();
    let clients: Vec<RelayClient> = (0..ids.len()).map(|i| keygen_client(&relay, i)).collect();
    let runs = ids.iter().enumerate().map(|(i, id)| {
        let (relay, invite, number, net) = (&clients[i], &invite, &number, &net);
        async move {
            let mut rng = StdRng::seed_from_u64(100 + i as u64);
            let birthday = (i == 0).then_some(2);
            run_keygen(
                relay,
                id,
                invite,
                number,
                net,
                "regtest",
                KeygenOptions {
                    creator_birthday_height: birthday,
                    creator_expiry_blocks: None,
                    max_birthday: None,
                },
                member_dir(relay, id),
                setup_key(id),
                &mut rng,
                Duration::from_secs(60),
            )
            .await
            .unwrap()
        }
    });
    let materials = futures::future::join_all(runs).await;
    let mut stores = Vec::new();
    for (i, (id, m)) in ids.iter().zip(&materials).enumerate() {
        let mut pool = MemoryPoolStore::default();
        if pools {
            let mut rng = StdRng::seed_from_u64(200 + i as u64);
            assert!(
                top_up_pool(&relay, id, m, &mut pool, false, None, &mut rng)
                    .await
                    .unwrap()
                    > 0
            );
        }
        stores.push(pool);
    }
    (relay, ids, materials, stores)
}

pub fn member_dir(relay: &RelayClient, id: &Identity) -> std::path::PathBuf {
    let port = relay
        .base_url()
        .rsplit(':')
        .next()
        .unwrap_or_default()
        .to_owned();
    std::env::temp_dir().join(format!(
        "zafe-setup-{}-{port}-{}",
        std::process::id(),
        hex::encode(&id.public().sig_pk[..8])
    ))
}

pub fn setup_key(id: &Identity) -> zafe_core::nonce_store::NonceKey {
    zafe_core::nonce_store::NonceKey::derive(&id.public().sig_pk, b"setup")
}

pub async fn safety_words(
    relay: &RelayClient,
    id: &Identity,
    invite: &zafe_core::node::Invite,
) -> Result<String, zafe_core::node::NodeError> {
    zafe_core::node::wait_for_safety_words(
        relay,
        id,
        invite,
        &member_dir(relay, id),
        &setup_key(id),
        Duration::from_secs(30),
    )
    .await
}
