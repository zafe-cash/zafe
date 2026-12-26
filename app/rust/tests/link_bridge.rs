mod two_members;

use std::time::Duration;

use rust_lib_zafe::api::{
    error::{ZafeError, ZafeErrorKind},
    link, linked, members, vault,
    vault_ops::{self, PaymentInput, PaymentQuote, VaultSource, VaultSourceKind},
};
use two_members::{serve, two_member_vault};
use zafe_core::{relay_client::RelayClient, view::ViewMaterial};
use zafe_proto::Identity;
use zcash_address::{ToAddress, ZcashAddress};
use zcash_protocol::consensus::NetworkType;

fn kind<T>(r: Result<T, ZafeError>) -> ZafeErrorKind {
    match r {
        Ok(_) => panic!("expected an error"),
        Err(e) => e.kind,
    }
}

struct Phone {
    dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
}

impl Phone {
    fn of(id: &Identity, m: &zafe_core::node::VaultMaterial) -> Self {
        let dir = std::env::temp_dir().join(format!(
            "zafe-link-bridge-phone-{}-{}",
            std::process::id(),
            hex::encode(&id.public().sig_pk[..6])
        ));
        Self {
            dir: dir.to_string_lossy().into_owned(),
            seeds: id.seeds().to_bytes(),
            material: m.to_bytes().unwrap(),
        }
    }

    fn grant(&self, code: &str) -> Result<(), ZafeError> {
        link::link_grant(
            self.dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            code.into(),
        )
    }

    fn words(&self, code: &str) -> String {
        for _ in 0..100 {
            if let Some(w) =
                link::link_words(self.seeds.clone(), self.material.clone(), code.into()).unwrap()
            {
                return w;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        panic!("no words");
    }

    fn refuse(&self, code: &str) {
        link::link_refuse(
            self.dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            code.into(),
        )
        .unwrap();
    }

    fn listed(&self) -> Vec<String> {
        link::linked_computers(self.seeds.clone(), self.material.clone())
            .unwrap()
            .into_iter()
            .filter(|c| !c.revoked)
            .map(|c| c.reader_hex)
            .collect()
    }

    fn drafts(&self, readers: &[String], clean: bool) -> Vec<link::LinkDraft> {
        link::link_drafts(
            self.seeds.clone(),
            self.material.clone(),
            readers.to_vec(),
            clean,
        )
        .unwrap()
    }
}

fn hello(code: &linked::PendingLinkInfo) -> linked::LinkHello {
    for _ in 0..100 {
        if let Some(h) = linked::await_link_hello(code.seeds.clone(), code.code.clone()).unwrap() {
            return h;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    panic!("no hello");
}

fn reader_of(code: &linked::PendingLinkInfo) -> String {
    link::parse_link_code(code.code.clone()).unwrap().reader_hex
}

#[test]
fn a_computer_links_views_drafts_and_is_unlinked_through_the_bridge() {
    let log_dir = std::env::temp_dir().join(format!("zafe-link-bridge-{}", std::process::id()));
    rust_lib_zafe::api::app::init_storage(
        log_dir.to_string_lossy().into_owned(),
        log_dir.to_string_lossy().into_owned(),
    );
    let rt = tokio::runtime::Runtime::new().unwrap();
    let url = serve(&rt, zafe_relay::Relay::new().router());
    let relay = RelayClient::new(url.clone());
    let (ids, material) = rt.block_on(two_member_vault(&relay));
    let phone = Phone::of(&ids[0], &material);
    let other = Phone::of(&ids[1], &material);

    assert!(link::is_link_code(" ZAFE-LINK-V1:00".into()));
    assert!(!link::is_link_code("zcash:u1abc".into()));
    assert_eq!(
        kind(link::parse_link_code("zafe-link-v1:zz".into())),
        ZafeErrorKind::LinkBadCode
    );

    let refused = linked::new_link_code(url.clone()).unwrap();
    phone.grant(&refused.code).unwrap();
    let hello_refused = hello(&refused);
    assert!(
        phone.listed().contains(&reader_of(&refused)),
        "the grant is posted before the person taps They match"
    );
    assert_eq!(phone.words(&refused.code), hello_refused.words);
    phone.refuse(&refused.code);
    assert!(!phone.listed().contains(&reader_of(&refused)));
    assert_eq!(
        kind(linked::await_link_material(
            refused.seeds.clone(),
            refused.code.clone(),
            hello_refused.pinned.clone(),
        )),
        ZafeErrorKind::Unlinked,
        "a refused computer gets nothing and says so"
    );
    phone.refuse(&refused.code);

    let left = linked::new_link_code(url.clone()).unwrap();
    phone.grant(&left.code).unwrap();
    assert!(phone.listed().contains(&reader_of(&left)));
    assert_eq!(
        link::revoke_pending_links(
            phone.dir.clone(),
            phone.seeds.clone(),
            phone.material.clone(),
            vec![],
        )
        .unwrap(),
        1,
        "a grant left pending from an earlier run is revoked at launch"
    );
    assert!(!phone.listed().contains(&reader_of(&left)));

    let abandoned = linked::new_link_code(url.clone()).unwrap();
    phone.grant(&abandoned.code).unwrap();
    let h = hello(&abandoned);
    linked::abandon_link(
        abandoned.seeds.clone(),
        abandoned.code.clone(),
        Some(h.pinned),
    )
    .unwrap();
    assert!(
        !phone.listed().contains(&reader_of(&abandoned)),
        "a computer that backs out frees its slot"
    );

    let code = linked::new_link_code(url.clone()).unwrap();
    let info = link::parse_link_code(code.code.clone()).unwrap();
    if cfg!(target_os = "linux") {
        assert_eq!(info.device, link::LinkDevice::Linux);
    }
    assert_eq!(
        kind(
            other
                .grant(&code.code)
                .and_then(|_| phone.grant(&code.code))
        ),
        ZafeErrorKind::LinkTaken,
        "a computer another member granted first can't be taken"
    );
    let code = linked::new_link_code(url.clone()).unwrap();
    phone.grant(&code.code).unwrap();
    let h = hello(&code);
    assert_eq!(h.words, phone.words(&code.code));
    assert_eq!(h.member_hex, hex::encode(ids[0].public().sig_pk));
    let mut sent = false;
    for _ in 0..100 {
        if link::link_send_material(
            phone.dir.clone(),
            phone.seeds.clone(),
            phone.material.clone(),
            code.code.clone(),
        )
        .unwrap()
        {
            sent = true;
            break;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    assert!(sent);
    let view = loop {
        if let Some(v) =
            linked::await_link_material(code.seeds.clone(), code.code.clone(), h.pinned.clone())
                .unwrap()
        {
            break v;
        }
        std::thread::sleep(Duration::from_millis(50));
    };
    let summary = linked::linked_vault_summary(view.clone()).unwrap();
    let member_summary = vault::vault_summary(phone.material.clone()).unwrap();
    assert_eq!(summary.members, member_summary.members);
    assert_eq!(summary.vault_id, member_summary.vault_id);
    let log = linked::load_linked_vault_log(code.seeds.clone(), view.clone()).unwrap();
    assert!(log.moves.is_empty() && log.newer_version_entries == 0);

    let third = linked::new_link_code(url.clone()).unwrap();
    phone.grant(&third.code).unwrap();
    let fourth = linked::new_link_code(url.clone()).unwrap();
    assert_eq!(
        kind(phone.grant(&fourth.code)),
        ZafeErrorKind::TooManyReaders
    );
    phone.refuse(&third.code);

    let uri = "zcash:u1draft?amount=1.25";
    linked::send_draft(code.seeds.clone(), view.clone(), uri.into()).unwrap();
    assert_eq!(
        kind(linked::send_draft(
            code.seeds.clone(),
            view.clone(),
            "https://example.com".into()
        )),
        ZafeErrorKind::InvalidInput
    );
    let mine = vec![reader_of(&code)];
    assert!(
        phone.drafts(&[], false).is_empty(),
        "drafts come only from computers this phone linked"
    );
    let drafts = phone.drafts(&mine, false);
    assert_eq!(drafts.len(), 1);
    assert_eq!(drafts[0].uri, uri);
    assert_eq!(
        drafts[0].expires_at - drafts[0].created_at,
        link::link_draft_lifetime_secs()
    );
    assert_eq!(
        phone.drafts(&mine, false).len(),
        1,
        "a read in the background leaves the draft"
    );
    link::clear_link_draft(
        phone.seeds.clone(),
        phone.material.clone(),
        drafts[0].cursor,
    )
    .unwrap();
    assert!(phone.drafts(&mine, true).is_empty());

    assert_eq!(
        link::notify_readers_moved(
            phone.dir.clone(),
            phone.seeds.clone(),
            phone.material.clone(),
            phone.material.clone(),
        )
        .unwrap(),
        0,
        "no switch, nothing to tell the computer"
    );
    assert!(
        linked::follow_linked_move(code.seeds.clone(), view.clone(), NO_CHAIN.into()).is_err(),
        "a computer follows only a move its phone told it about"
    );

    a_linked_source_never_acts(&code.seeds, &view);
    assert_eq!(
        kind(vault_ops::vault_address(
            source(&code.seeds, &view),
            NO_CHAIN.into()
        )),
        ZafeErrorKind::BackupFirst,
        "the computer reads the address rules of its phone"
    );

    let mut moved = ViewMaterial::from_bytes(&view).unwrap();
    moved.relay.label = [9; 16];
    assert_eq!(
        kind(linked::load_linked_vault_log(
            code.seeds.clone(),
            moved.to_bytes().unwrap()
        )),
        ZafeErrorKind::NotLinkedHere,
        "an unknown mailbox is not an unlink"
    );
    let stranger = vault::generate_identity().seeds;
    assert_eq!(
        kind(linked::load_linked_vault_log(stranger, view.clone())),
        ZafeErrorKind::NotLinkedHere,
        "a plain 403 is not an unlink"
    );

    link::unlink_computer(
        phone.dir.clone(),
        phone.seeds.clone(),
        phone.material.clone(),
        reader_of(&code),
    )
    .unwrap();
    assert_eq!(
        kind(linked::load_linked_vault_log(
            code.seeds.clone(),
            view.clone()
        )),
        ZafeErrorKind::Unlinked
    );
    assert!(phone.listed().is_empty());
}

const NO_CHAIN: &str = "http://127.0.0.1:9";

fn source(seeds: &[u8], view: &[u8]) -> VaultSource {
    VaultSource {
        kind: VaultSourceKind::Linked,
        seeds: seeds.to_vec(),
        bytes: view.to_vec(),
    }
}

fn a_linked_source_never_acts(seeds: &[u8], view: &[u8]) {
    let from = || source(seeds, view);
    let url = || NO_CHAIN.to_owned();
    let id = || "00".repeat(32);
    let pay = || {
        vec![PaymentInput {
            address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [7; 20]).encode(),
            amount_zat: 1_000_000,
            memo: String::new(),
        }]
    };
    let policy = || {
        Some(vault::SpendingPolicy {
            limit_zat: 100_000_000,
            period_days: 7,
            delay_days: 1,
        })
    };
    let asked: Vec<(&str, ZafeErrorKind)> = vec![
        (
            "quote",
            kind(vault_ops::quote_payment(from(), url(), pay())),
        ),
        (
            "propose",
            kind(vault_ops::propose_payment(from(), url(), pay())),
        ),
        (
            "approve",
            kind(vault_ops::approve_proposal(from(), url(), id(), false)),
        ),
        (
            "reject",
            kind(vault_ops::reject_proposal(from(), url(), id())),
        ),
        (
            "cancel",
            kind(vault_ops::cancel_proposal(from(), url(), id())),
        ),
        ("send", kind(vault_ops::send_proposal(from(), url(), id()))),
        (
            "money out",
            kind(vault_ops::money_out_on_chain(from(), url())),
        ),
        (
            "quote policy",
            kind(vault_ops::quote_policy_change(from(), url(), policy())),
        ),
        (
            "propose policy",
            kind(vault_ops::propose_policy_change(from(), url(), policy())),
        ),
        (
            "approve policy",
            kind(vault_ops::approve_policy_change(from(), url(), id())),
        ),
        (
            "decline policy",
            kind(vault_ops::decline_policy_change(from(), url(), id())),
        ),
        (
            "decline change",
            kind(members::decline_member_change(from(), url(), id())),
        ),
        (
            "preview change",
            kind(members::preview_member_change(from(), url(), vec![], 1, 2)),
        ),
        (
            "put away",
            kind(members::put_member_change_away(from(), url(), id())),
        ),
        ("combine", kind(members::combine_coins(from(), url()))),
        (
            "propose change",
            kind(members::propose_member_change(from(), url(), vec![], 1, 2)),
        ),
        (
            "invite",
            kind(members::member_change_invite(from(), url(), id())),
        ),
        (
            "words",
            kind(members::confirm_joiner_words(
                from(),
                url(),
                id(),
                id(),
                String::new(),
            )),
        ),
        (
            "dismiss",
            kind(members::dismiss_from_room(from(), url(), id(), id())),
        ),
        (
            "next vault",
            kind(members::next_vault_material(from(), url(), id())),
        ),
        (
            "ready",
            kind(members::ready_for_member_change(from(), url(), id(), 0)),
        ),
        (
            "approve change",
            kind(members::approve_member_change(from(), url(), id())),
        ),
        (
            "approve change seeing",
            kind(members::approve_member_change_seeing(
                from(),
                url(),
                id(),
                0,
            )),
        ),
        (
            "pay as quoted",
            kind(vault_ops::propose_payment_as_quoted(
                from(),
                url(),
                vec![],
                PaymentQuote {
                    may_send_twice_until: None,
                    change_zat: None,
                    fee_zat: 0,
                    sends_at_height: None,
                    approve_by_height: None,
                    counted_zat: 0,
                    competes_with: vec![],
                    replaces: vec![],
                    cancel_first: None,
                },
            )),
        ),
        (
            "names of joiners",
            kind(members::joiner_names(from(), id())),
        ),
        (
            "take back",
            kind(members::take_back_member_change(from(), url(), id())),
        ),
        (
            "call off",
            kind(members::call_off_member_change(from(), url(), id())),
        ),
        ("follow", kind(members::follow_member_change(from(), url()))),
        ("move late", kind(members::move_late_coins(from(), url()))),
        ("seat", kind(members::seat_in_effect(from(), url()))),
    ];
    for (act, answer) in asked {
        assert_eq!(answer, ZafeErrorKind::OnYourPhone, "{act}");
    }
}

#[test]
fn every_call_that_takes_a_source_reads_or_refuses() {
    let reads = [
        "vault_address",
        "vault_balance",
        "last_seen",
        "list_proposals",
        "payee_book",
        "received_payments",
        "unapproved_spends",
        "spent_txids",
        "tx_chain_facts",
        "vault_policy",
        "review_proposal",
        "export_history_csv",
        "member_changes",
        "late_coins",
        "payments_at_the_old_address",
        "unapproved_spend_details",
        "seat_since_height",
        "payments_before_member_changes",
        "sent_before_member_changes",
        "chain_clock",
        "confirm_height",
        "ask_second_server",
        "vault_contact",
        "set_aside_transactions",
        "unproven_spends",
    ];
    let checked: String = include_str!("link_bridge.rs").split_whitespace().collect();
    let mut takes = 0;
    for file in [
        include_str!("../src/api/vault_ops.rs"),
        include_str!("../src/api/members.rs"),
    ] {
        for call in file.split("\npub fn ").skip(1) {
            let (name, rest) = call.split_once('(').unwrap();
            if !rest.split_once('{').unwrap().0.contains("VaultSource") {
                continue;
            }
            takes += 1;
            let is_tried = checked.contains(&format!("::{name}(from()"));
            assert_ne!(
                reads.contains(&name),
                is_tried,
                "{name}: list it as a read or try it with a linked source"
            );
        }
    }
    assert!(takes > 30, "found only {takes} calls");
}

#[test]
fn the_view_mode_surface_never_reaches_vault_material() {
    let source = concat!(
        include_str!("../src/api/linked.rs"),
        include_str!("../src/linked_seat.rs")
    );
    for banned in [
        "VaultMaterial",
        "vault_relay",
        "open_wallet",
        "self::material",
        "vault::material",
        " material,",
        "{material",
        "MemberSeed",
        "member_seed",
        "Desk",
        "at_desk",
    ] {
        assert!(!source.contains(banned), "the linked side names {banned}");
    }
}
