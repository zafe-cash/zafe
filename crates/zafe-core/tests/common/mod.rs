use zafe_core::{
    member_keys::KeyRecord,
    network::ZafeNetwork,
    node::Terms,
    pq::PqKeys,
    vault::{MemberInfo, VaultDescriptor},
};
use zafe_proto::Identity;
use zcash_protocol::consensus::NetworkType;

pub mod chain;
pub mod relay_vault;

pub fn regtest_terms() -> Terms {
    Terms {
        proposal_expiry_blocks: 7 * 3456,
        ..Terms::new(&ZafeNetwork::from_name("regtest").unwrap())
    }
}

pub fn descriptor(
    vault_id: [u8; 16],
    threshold: u16,
    ids: &[&Identity],
    terms: &Terms,
) -> VaultDescriptor {
    let members = ids
        .iter()
        .map(|id| MemberInfo {
            identity: *id.public(),
            name: zafe_core::vault::unnamed(&id.public().sig_pk),
            keys: KeyRecord::of(id, NetworkType::Regtest, 0).unwrap(),
            pq_key: PqKeys::derive(id.seeds()).public().to_bytes(),
        })
        .collect();
    VaultDescriptor::new(vault_id, "Grants", threshold, terms, members).unwrap()
}
