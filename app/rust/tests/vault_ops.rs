mod two_members;

use rust_lib_zafe::api::{
    error::{ZafeEndpoint, ZafeError, ZafeErrorKind},
    payments, vault, vault_log,
    vault_ops::{self, PaymentInput, VaultSource, VaultSourceKind},
};
use two_members::{serve, two_member_vault};
use zafe_core::{link::phone::view_of, relay_client::RelayClient};

const NOBODY: &str = "http://127.0.0.1:9";
const PAYEE: &str = "tmEZhbWHTpdKMw5it8YDspUXSMGQyFwovpU";

fn kind<T>(r: Result<T, ZafeError>) -> ZafeErrorKind {
    match r {
        Ok(_) => panic!("expected an error"),
        Err(e) => e.kind,
    }
}

fn pay(address: &str, amount_zat: u64, memo: &str) -> Vec<PaymentInput> {
    vec![PaymentInput {
        address: address.into(),
        amount_zat,
        memo: memo.into(),
    }]
}

#[test]
fn the_vault_answers_from_its_log_and_checks_input_before_any_server() {
    let dir = tempfile::tempdir().unwrap();
    let path = |name: &str| dir.path().join(name).to_string_lossy().into_owned();
    rust_lib_zafe::api::app::init_storage(path("log"), path("vaults"));
    let rt = tokio::runtime::Runtime::new().unwrap();
    let url = serve(&rt, zafe_relay::Relay::new().router());
    let relay = RelayClient::new(url.clone());
    let (ids, material) = rt.block_on(two_member_vault(&relay));
    let seeds = ids[0].seeds().to_bytes();
    let bytes = material.to_bytes().unwrap();
    let view = view_of(&material, &url, ids[0].public())
        .to_bytes()
        .unwrap();
    let source = |kind, bytes: &[u8]| VaultSource {
        kind,
        seeds: seeds.clone(),
        bytes: bytes.to_vec(),
    };
    let member = || source(VaultSourceKind::Member, &bytes);
    let linked = || source(VaultSourceKind::Linked, &view);
    let nobody = || NOBODY.to_owned();

    vault_log::set_my_name(seeds.clone(), bytes.clone(), "Alice".into()).unwrap();
    assert_eq!(
        kind(vault_ops::vault_address(member(), false, nobody())),
        ZafeErrorKind::BackupFirst
    );
    let shown = vault_ops::vault_address(member(), true, nobody()).unwrap();
    assert_eq!(shown, material.descriptor.vault().unwrap().address());
    vault_log::attest_backup(seeds.clone(), bytes.clone()).unwrap();
    let log = vault_log::load_vault_log(seeds.clone(), bytes.clone()).unwrap();
    assert_eq!(log.shared_names.len(), 1);
    assert_eq!(log.shared_names[0].name, "Alice");
    assert_eq!(log.backed_up, vec![hex::encode(ids[0].public().sig_pk)]);
    assert!(log.updated_material.is_none());
    let address = vault_ops::vault_address(member(), false, nobody()).unwrap();
    assert_eq!(address, material.descriptor.vault().unwrap().address());
    assert!(payments::check_address("regtest".into(), address.clone()).is_public);

    assert_eq!(
        vault_ops::vault_address(linked(), false, nobody()).unwrap(),
        address
    );
    assert_eq!(
        kind(vault_ops::list_proposals(linked(), nobody())),
        ZafeErrorKind::Network
    );
    assert_eq!(
        kind(vault_ops::vault_balance(member(), nobody())),
        ZafeErrorKind::Network
    );
    assert_eq!(
        kind(vault_ops::money_out_on_chain(member(), nobody())),
        ZafeErrorKind::Network
    );
    assert_eq!(
        kind(vault_ops::approve_proposal(
            member(),
            nobody(),
            "00".repeat(16),
            false
        )),
        ZafeErrorKind::InvalidInput
    );
    for payments in [
        vec![],
        pay("nonsense", 1, ""),
        pay(PAYEE, 0, ""),
        pay(PAYEE, 1, &"x".repeat(513)),
    ] {
        assert_eq!(
            kind(vault_ops::propose_payment(member(), nobody(), payments)),
            ZafeErrorKind::InvalidInput
        );
    }
    for (bytes, expected) in [
        (vec![1], ZafeErrorKind::InvalidInput),
        (vec![1, 2], ZafeErrorKind::UpdateRequired),
    ] {
        let source = source(VaultSourceKind::Member, &bytes);
        assert_eq!(kind(vault_ops::vault_balance(source, nobody())), expected);
    }
}

#[test]
fn a_server_that_goes_by_another_name_is_its_own_error() {
    let rt = tokio::runtime::Runtime::new().unwrap();
    let other = zafe_proto::relay::ServerName::of("relay.example.org");
    let url = serve(&rt, zafe_relay::Relay::new().with_names([other]).router());
    let terms = zafe_core::node::Terms::new(
        &zafe_core::network::ZafeNetwork::from_name("regtest").unwrap(),
    );
    let refused = rt
        .block_on(zafe_core::node::create_vault(
            &RelayClient::new(url),
            &zafe_proto::Identity::generate(&mut rand::rngs::OsRng),
            "Grants",
            2,
            2,
            terms,
            &mut rand::rngs::OsRng,
        ))
        .unwrap_err();
    let refused = ZafeError::from(refused);
    assert_eq!(refused.kind, ZafeErrorKind::RelayOtherAddress);
    assert_eq!(refused.endpoint, ZafeEndpoint::Relay);
}

#[test]
fn a_vault_from_another_network_is_refused_before_joining() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().to_string_lossy().into_owned();
    rust_lib_zafe::api::app::init_storage(path.clone(), path);
    let rt = tokio::runtime::Runtime::new().unwrap();
    let url = serve(&rt, zafe_relay::Relay::new().router());
    let me = zafe_proto::Identity::generate(&mut rand::rngs::OsRng);
    let terms = zafe_core::node::Terms::new(
        &zafe_core::network::ZafeNetwork::from_name("regtest").unwrap(),
    );
    let invite = rt
        .block_on(zafe_core::node::create_vault(
            &RelayClient::new(url),
            &me,
            "Grants",
            2,
            2,
            terms,
            &mut rand::rngs::OsRng,
        ))
        .unwrap()
        .encode();
    let joiner = vault::generate_identity().seeds;
    assert_eq!(
        kind(vault::join_vault("test".into(), joiner, invite)),
        ZafeErrorKind::InvalidInput
    );
}
