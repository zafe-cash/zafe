use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    member_keys::KeyRecord,
    network::ZafeNetwork,
    node::{create_vault, join_vault, seal, Terms, VaultMaterial, VaultRelay},
    pq::PqKeys,
    relay_client::RelayClient,
    vault::{MemberInfo, VaultDescriptor, VaultEvent},
};
use zafe_proto::{log::GENESIS_PREV_HASH, Identity, LogEntry, LogKey};
use zcash_protocol::consensus::NetworkType;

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
    let terms = Terms::new(&ZafeNetwork::from_name("regtest").unwrap(), 2);
    let invite = create_vault(relay, &ids[0], "Watch", 2, 2, terms, &mut rng)
        .await
        .unwrap();
    join_vault(relay, &ids[1], &invite).await.unwrap();
    seal(relay, &ids[0], &invite).await.unwrap();
    let members = ids
        .iter()
        .map(|id| MemberInfo {
            identity: *id.public(),
            name: hex::encode(&id.public().sig_pk[..4]),
            keys: KeyRecord::of(id, NetworkType::Regtest, 0).unwrap(),
            pq_key: PqKeys::derive(id.seeds()).public().to_bytes(),
        })
        .collect();
    let descriptor = VaultDescriptor::new(
        invite.vault_id,
        &invite.name,
        invite.threshold,
        &invite.terms,
        members,
    )
    .unwrap();
    let policies = vec![descriptor.vault().unwrap().policy_bytes()];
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
        policies,
        next: None,
        before: None,
    };
    (ids, material)
}
