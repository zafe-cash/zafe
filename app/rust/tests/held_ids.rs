mod two_members;

use rand::rngs::OsRng;
use rust_lib_zafe::api::{app::init_storage, backup::import_vault_backup, vault::held_vault_ids};
use two_members::{serve, two_member_vault};
use zafe_core::{
    backup::{self, Contents, KdfParams},
    node::VaultMaterial,
    relay_client::RelayClient,
};

const WORDS: &str =
    "correct horse battery staple orbit lantern violet echo marble quiet river north";

fn renamed(material: &VaultMaterial, id: u8) -> VaultMaterial {
    let mut other = material.clone();
    other.descriptor.vault_id = [id; 16];
    other
}

#[test]
fn a_backup_of_a_vault_that_is_here_under_an_earlier_or_later_id_is_not_added_again() {
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().to_string_lossy().into_owned();
    init_storage(folder.clone(), folder);
    let rt = tokio::runtime::Runtime::new().unwrap();
    let relay = RelayClient::new(serve(&rt, zafe_relay::Relay::new().router()));
    let (ids, plain) = rt.block_on(two_member_vault(&relay));
    let mut material = plain.clone();
    material.before = Some(Box::new(VaultMaterial {
        before: Some(Box::new(renamed(&plain, 1))),
        ..renamed(&plain, 2)
    }));
    material.next = Some(Box::new(renamed(&plain, 4)));
    let bytes = material.to_bytes().unwrap();

    let held = held_vault_ids(bytes.clone()).unwrap();
    let current = hex::encode(plain.descriptor.vault_id);
    assert_eq!(held.current, current);
    assert_eq!(held.earlier, [[2u8; 16], [1; 16]].map(hex::encode));
    assert_eq!(held.next, Some(hex::encode([4u8; 16])));

    let contents = Contents {
        identity_seeds: ids[0].seeds().to_bytes(),
        material: bytes,
        invite: String::new(),
        created_at: 1,
        names: Default::default(),
        log: Vec::new(),
    };
    let file = backup::encrypt(&contents, WORDS, KdfParams::DEFAULT, &mut OsRng).unwrap();
    let is_here = |present: String| {
        import_vault_backup(file.clone(), WORDS.into(), vec![present])
            .unwrap()
            .already_here
    };
    assert!(is_here(current));
    assert!(is_here(hex::encode([1u8; 16])));
    assert!(is_here(hex::encode([4u8; 16])));
}
