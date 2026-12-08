use std::time::Duration;

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    node::{create_vault, join_vault, run_keygen, seal, KeygenOptions, VaultMaterial},
    relay_client::RelayClient,
    wallet::regtest_network,
};
use zafe_proto::Identity;

pub fn serve(rt: &tokio::runtime::Runtime, router: axum::Router) -> String {
    let listener = rt
        .block_on(tokio::net::TcpListener::bind("127.0.0.1:0"))
        .unwrap();
    let addr = listener.local_addr().unwrap();
    rt.spawn(async move { axum::serve(listener, router).await.unwrap() });
    format!("http://{addr}")
}

pub async fn two_member_vault(relay: &RelayClient) -> (Vec<Identity>, Vec<VaultMaterial>) {
    let mut rng = StdRng::seed_from_u64(31);
    let ids: Vec<Identity> = (0..2).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(relay, &ids[0], "Watch", 2, 2, &mut rng)
        .await
        .unwrap();
    join_vault(relay, &ids[1], &invite).await.unwrap();
    seal(relay, &ids[0], &invite).await.unwrap();
    let number = futures::future::join_all(ids.iter().map(|id| safety_words(relay, id, &invite)))
        .await
        .into_iter()
        .map(Result::unwrap)
        .reduce(|a, b| {
            assert_eq!(a, b, "every member sees the same safety words");
            a
        })
        .unwrap();
    let net = regtest_network();
    let timeout = Duration::from_secs(60);
    let (mut r0, mut r1) = (StdRng::seed_from_u64(1), StdRng::seed_from_u64(2));
    let (a, b) = tokio::join!(
        run_keygen(
            relay,
            &ids[0],
            &invite,
            &number,
            &net,
            "regtest",
            KeygenOptions {
                creator_birthday_height: Some(2),
                creator_expiry_blocks: None,
                max_birthday: None
            },
            member_dir(relay, &ids[0]),
            setup_key(&ids[0]),
            &mut r0,
            timeout
        ),
        run_keygen(
            relay,
            &ids[1],
            &invite,
            &number,
            &net,
            "regtest",
            KeygenOptions {
                creator_birthday_height: None,
                creator_expiry_blocks: None,
                max_birthday: None
            },
            member_dir(relay, &ids[1]),
            setup_key(&ids[1]),
            &mut r1,
            timeout
        ),
    );
    (ids, vec![a.unwrap(), b.unwrap()])
}

fn member_dir(
    relay: &zafe_core::relay_client::RelayClient,
    id: &zafe_proto::Identity,
) -> std::path::PathBuf {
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

fn setup_key(id: &zafe_proto::Identity) -> zafe_core::nonce_store::NonceKey {
    zafe_core::nonce_store::NonceKey::derive(&id.public().sig_pk, b"setup")
}

async fn safety_words(
    relay: &zafe_core::relay_client::RelayClient,
    id: &zafe_proto::Identity,
    invite: &zafe_core::node::Invite,
) -> Result<String, zafe_core::node::NodeError> {
    zafe_core::node::wait_for_safety_words(
        relay,
        id,
        invite,
        &member_dir(relay, id),
        &setup_key(id),
        std::time::Duration::from_secs(30),
    )
    .await
}
