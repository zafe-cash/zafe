use std::time::Duration;

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    file_key::FileKey,
    node::{
        create_vault, join_vault, seal, wait_for_safety_words, Invite, NodeError, VaultMaterial,
        VaultRelay,
    },
    relay_client::RelayClient,
    vault::{MemberInfo, VaultDescriptor, VaultEvent},
};
use zafe_proto::{log::GENESIS_PREV_HASH, version, Identity, LogEntry, LogKey};

pub async fn start_relay_with(relay: zafe_relay::Relay) -> RelayClient {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, relay.router()).await.unwrap() });
    RelayClient::new(format!("http://{addr}"))
}

pub async fn vault(t: u16, n: u16) -> (RelayClient, Vec<Identity>, Vec<VaultMaterial>) {
    vault_on(zafe_relay::Relay::new(), t, n).await
}

pub async fn vault_on(
    relay: zafe_relay::Relay,
    t: u16,
    n: u16,
) -> (RelayClient, Vec<Identity>, Vec<VaultMaterial>) {
    let relay = start_relay_with(relay).await;
    let (ids, materials) = vault_at(&relay, t, n, 70 + u64::from(n)).await;
    (relay, ids, materials)
}

pub async fn vault_at(
    relay: &RelayClient,
    t: u16,
    n: u16,
    seed: u64,
) -> (Vec<Identity>, Vec<VaultMaterial>) {
    let mut rng = StdRng::seed_from_u64(seed);
    let ids: Vec<Identity> = (0..n).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(relay, &ids[0], "Grants", t, n, &mut rng)
        .await
        .unwrap();
    let invite = Invite::decode(&invite.encode()).unwrap();
    for id in &ids[1..] {
        join_vault(relay, id, &invite).await.unwrap();
    }
    seal(relay, &ids[0], &invite).await.unwrap();
    let words =
        futures::future::join_all(ids.iter().map(|id| safety_words(relay, id, &invite))).await;
    let words: Vec<String> = words.into_iter().map(Result::unwrap).collect();
    assert!(
        words.iter().all(|w| *w == words[0]),
        "every member sees the same safety words"
    );
    let material = write_first_entry(relay, &ids, &invite, &mut rng).await;
    let materials = vec![material; ids.len()];
    (ids, materials)
}

async fn write_first_entry(
    relay: &RelayClient,
    ids: &[Identity],
    invite: &Invite,
    rng: &mut StdRng,
) -> VaultMaterial {
    let descriptor = VaultDescriptor {
        vault_id: invite.vault_id,
        version: version::DESCRIPTOR,
        name: invite.name.clone(),
        network: "regtest".into(),
        threshold: invite.threshold,
        members: ids
            .iter()
            .map(|id| MemberInfo {
                identity: *id.public(),
                name: hex::encode(&id.public().sig_pk[..4]),
            })
            .collect(),
        birthday_height: 2,
        proposal_expiry_blocks: 8064,
        epoch: 0,
    };
    let message = descriptor.signing_message().unwrap();
    let created = VaultEvent::Created {
        descriptor: descriptor.clone(),
        signatures: ids
            .iter()
            .map(|id| (id.public().sig_pk, id.sign(&message).to_vec()))
            .collect(),
    };
    let log_key = LogKey::generate(0, rng);
    let entry = LogEntry::create(
        &ids[0],
        &log_key,
        invite.vault_id,
        0,
        GENESIS_PREV_HASH,
        &created.to_bytes().unwrap(),
        rng,
    )
    .unwrap();
    relay
        .append_log_to(&ids[0], invite.label, &entry)
        .await
        .unwrap();
    VaultMaterial {
        descriptor,
        log_key_epoch: log_key.epoch,
        log_key: *log_key.as_bytes(),
        relay: VaultRelay {
            url: invite.relay_url.clone(),
            label: invite.label,
            create_token: None,
        },
    }
}

async fn safety_words(
    relay: &RelayClient,
    id: &Identity,
    invite: &Invite,
) -> Result<String, NodeError> {
    let dir = tempfile::tempdir().unwrap();
    let key = FileKey::derive(&id.public().sig_pk, &invite.vault_id);
    wait_for_safety_words(relay, id, invite, dir.path(), &key, Duration::from_secs(30)).await
}
