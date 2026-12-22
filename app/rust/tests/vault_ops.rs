mod two_members;

use rust_lib_zafe::api::{
    error::{ZafeError, ZafeErrorKind},
    vault, vault_log,
    vault_ops::{self, PaymentInput, VaultSource, VaultSourceKind},
};
use two_members::{serve, two_member_vault};
use zafe_core::{link::phone::view_of, relay_client::RelayClient};

fn kind<T>(r: Result<T, ZafeError>) -> ZafeErrorKind {
    match r {
        Ok(_) => panic!("expected an error"),
        Err(e) => e.kind,
    }
}

#[test]
fn the_log_loads_and_every_vault_operation_says_it_is_not_available_yet() {
    let dir = tempfile::tempdir().unwrap();
    rust_lib_zafe::api::app::init_log_cache(dir.path().to_string_lossy().into_owned());
    let rt = tokio::runtime::Runtime::new().unwrap();
    let url = serve(&rt, zafe_relay::Relay::new().router());
    let relay = RelayClient::new(url.clone());
    let (ids, material) = rt.block_on(two_member_vault(&relay));
    let seeds = ids[0].seeds().to_bytes();
    let bytes = material.to_bytes().unwrap();
    let view = view_of(&material, &url, ids[0].public())
        .to_bytes()
        .unwrap();

    vault_log::set_my_name(url.clone(), seeds.clone(), bytes.clone(), "Alice".into()).unwrap();
    vault_log::attest_backup(url.clone(), seeds.clone(), bytes.clone()).unwrap();
    let log = vault_log::load_vault_log(url.clone(), seeds.clone(), bytes.clone()).unwrap();
    assert_eq!(log.shared_names.len(), 1);
    assert_eq!(log.shared_names[0].name, "Alice");
    assert_eq!(log.backed_up, vec![hex::encode(ids[0].public().sig_pk)]);
    assert!(log.updated_material.is_none());

    let member = || VaultSource {
        kind: VaultSourceKind::Member,
        bytes: bytes.clone(),
    };
    let linked = || VaultSource {
        kind: VaultSourceKind::Linked,
        bytes: view.clone(),
    };
    let id = "00".repeat(16);
    let txid = "00".repeat(32);
    let proposal = || (seeds.clone(), bytes.clone(), id.clone());
    let not_yet = ZafeErrorKind::NotAvailableYet;
    for source in [&member as &dyn Fn() -> VaultSource, &linked] {
        assert_eq!(kind(vault_ops::vault_address(source())), not_yet);
    }
    assert_eq!(kind(vault_ops::vault_balance(member())), not_yet);
    assert_eq!(kind(vault_ops::list_proposals(linked())), not_yet);
    assert_eq!(kind(vault_ops::received_payments(member())), not_yet);
    assert_eq!(kind(vault_ops::unapproved_spends(member())), not_yet);
    assert_eq!(kind(vault_ops::tx_chain_facts(member(), txid)), not_yet);
    assert_eq!(
        kind(vault_ops::export_history_csv(bytes.clone(), vec![])),
        not_yet
    );
    let (s, m, p) = proposal();
    assert_eq!(kind(vault_ops::approve_proposal(s, m, p)), not_yet);
    let (s, m, p) = proposal();
    assert_eq!(kind(vault_ops::reject_proposal(s, m, p)), not_yet);
    let (s, m, p) = proposal();
    assert_eq!(kind(vault_ops::cancel_proposal(s, m, p)), not_yet);
    let (s, m, p) = proposal();
    assert_eq!(kind(vault_ops::replace_proposal(s, m, p)), not_yet);
    let (_, m, p) = proposal();
    assert_eq!(kind(vault_ops::review_proposal(m, p)), not_yet);
    let (_, m, p) = proposal();
    assert_eq!(kind(vault_ops::send_proposal(m, p)), not_yet);

    let pay = |address: &str, amount_zat| {
        vec![PaymentInput {
            address: address.into(),
            amount_zat,
            memo: String::new(),
        }]
    };
    assert_eq!(
        kind(vault_ops::propose_payment(
            seeds.clone(),
            bytes.clone(),
            pay("nonsense", 1)
        )),
        ZafeErrorKind::InvalidInput
    );
    assert_eq!(
        kind(vault_ops::estimate_fee(bytes.clone(), vec![])),
        ZafeErrorKind::InvalidInput
    );
    for (bytes, expected) in [
        (vec![1], ZafeErrorKind::InvalidInput),
        (vec![1, 2], ZafeErrorKind::UpdateRequired),
    ] {
        let source = VaultSource {
            kind: VaultSourceKind::Member,
            bytes,
        };
        assert_eq!(kind(vault_ops::vault_balance(source)), expected);
    }
}

#[test]
fn a_setup_reaches_the_four_words_and_stops_before_the_keys() {
    let dir = tempfile::tempdir().unwrap();
    rust_lib_zafe::api::app::init_log_cache(dir.path().to_string_lossy().into_owned());
    let rt = tokio::runtime::Runtime::new().unwrap();
    let url = serve(&rt, zafe_relay::Relay::new().router());
    let (a, b) = (
        vault::generate_identity().seeds,
        vault::generate_identity().seeds,
    );
    let invite = vault::create_vault(url.clone(), a.clone(), "Grants".into(), 2, 2, None).unwrap();
    vault::join_vault(url.clone(), b.clone(), invite.clone()).unwrap();
    let step = |seeds: &Vec<u8>, name: &str| {
        vault::setup_step(
            url.clone(),
            seeds.clone(),
            invite.clone(),
            dir.path().join(name).to_string_lossy().into_owned(),
        )
        .unwrap()
    };
    let (mut first, mut second) = (None, None);
    for _ in 0..10 {
        first = step(&a, "a").safety_number;
        second = step(&b, "b").safety_number;
        if first.is_some() && second.is_some() {
            break;
        }
    }
    assert_eq!(first.as_ref().expect("four words").split(' ').count(), 4);
    assert_eq!(first, second);
    assert_eq!(
        kind(vault_ops::make_vault(a, invite)),
        ZafeErrorKind::NotAvailableYet
    );
}
