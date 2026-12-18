use orchard::keys::{FullViewingKey, Scope, SpendingKey};
use zafe_core::keys::{VaultKeys, VaultSecret};
use zcash_keys::address::UnifiedAddress;
use zcash_protocol::{consensus::BlockHeight, local_consensus::LocalNetwork};

fn main() {
    let ak: [u8; 32] = FullViewingKey::from(&SpendingKey::from_bytes([42; 32]).unwrap()).to_bytes()
        [..32]
        .try_into()
        .unwrap();
    let keys = VaultKeys::derive(&VaultSecret::from_bytes([1; 32]), &ak).unwrap();
    let address = keys.fvk().address_at(0u32, Scope::External);
    let ua = UnifiedAddress::from_receivers(Some(address), None, None, None, None).unwrap();
    let regtest = LocalNetwork::new(&[(
        zcash_protocol::consensus::NetworkUpgrade::Nu6_3,
        BlockHeight::from_u32(1),
    )])
    .unwrap();
    println!("ua={}", ua.encode(&regtest));
    println!("ufvk={}", keys.ufvk().unwrap().encode(&regtest).unwrap());
}
