use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    node::{create_vault, join_vault, seal, VaultMaterial, VaultRelay},
    relay_client::RelayClient,
    vault::{MemberInfo, VaultDescriptor, VaultEvent},
};
use zafe_proto::{log::GENESIS_PREV_HASH, version, Identity, LogEntry, LogKey};

pub fn serve(rt: &tokio::runtime::Runtime, router: axum::Router) -> String {
    let listener = rt
        .block_on(tokio::net::TcpListener::bind("127.0.0.1:0"))
        .unwrap();
    let addr = listener.local_addr().unwrap();
    rt.spawn(async move { axum::serve(listener, router).await.unwrap() });
    format!("http://{addr}")
}

pub async fn two_member_vault(relay: &RelayClient) -> (Vec<Identity>, VaultMaterial) {
    let mut rng = StdRng::seed_from_u64(31);
    let ids: Vec<Identity> = (0..2).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(relay, &ids[0], "Watch", 2, 2, &mut rng)
        .await
        .unwrap();
    join_vault(relay, &ids[1], &invite).await.unwrap();
    seal(relay, &ids[0], &invite).await.unwrap();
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
    let log_key = LogKey::generate(0, &mut rng);
    let entry = LogEntry::create(
        &ids[0],
        &log_key,
        invite.vault_id,
        0,
        GENESIS_PREV_HASH,
        &created.to_bytes().unwrap(),
        &mut rng,
    )
    .unwrap();
    relay
        .append_log_to(&ids[0], invite.label, &entry)
        .await
        .unwrap();
    let material = VaultMaterial {
        descriptor,
        log_key_epoch: log_key.epoch,
        log_key: *log_key.as_bytes(),
        relay: VaultRelay {
            url: invite.relay_url,
            label: invite.label,
            create_token: None,
        },
    };
    (ids, material)
}
