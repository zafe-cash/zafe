mod two_members;

use std::time::Duration;

use rust_lib_zafe::api::{
    error::{ZafeError, ZafeErrorKind},
    link, linked, vault,
};
use two_members::{serve, two_member_vault};
use zafe_core::{relay_client::RelayClient, view::ViewMaterial};
use zafe_proto::Identity;

fn kind<T>(r: Result<T, ZafeError>) -> ZafeErrorKind {
    match r {
        Ok(_) => panic!("expected an error"),
        Err(e) => e.kind,
    }
}

struct Phone {
    url: String,
    dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
}

impl Phone {
    fn of(url: &str, id: &Identity, m: &zafe_core::node::VaultMaterial) -> Self {
        let dir = std::env::temp_dir().join(format!(
            "zafe-link-bridge-phone-{}-{}",
            std::process::id(),
            hex::encode(&id.public().sig_pk[..6])
        ));
        Self {
            url: url.to_owned(),
            dir: dir.to_string_lossy().into_owned(),
            seeds: id.seeds().to_bytes(),
            material: m.to_bytes().unwrap(),
        }
    }

    fn grant(&self, code: &str) -> Result<(), ZafeError> {
        link::link_grant(
            self.url.clone(),
            self.dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            code.into(),
        )
    }

    fn words(&self, code: &str) -> String {
        for _ in 0..100 {
            if let Some(w) = link::link_words(
                self.url.clone(),
                self.seeds.clone(),
                self.material.clone(),
                code.into(),
            )
            .unwrap()
            {
                return w;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        panic!("no words");
    }

    fn refuse(&self, code: &str) {
        link::link_refuse(
            self.url.clone(),
            self.dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            code.into(),
        )
        .unwrap();
    }

    fn listed(&self) -> Vec<String> {
        link::linked_computers(self.url.clone(), self.seeds.clone(), self.material.clone())
            .unwrap()
            .into_iter()
            .filter(|c| !c.revoked)
            .map(|c| c.reader_hex)
            .collect()
    }

    fn drafts(&self, readers: &[String], clean: bool) -> Vec<link::LinkDraft> {
        link::link_drafts(
            self.url.clone(),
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
    rust_lib_zafe::api::app::init_log_cache(log_dir.to_string_lossy().into_owned());
    let rt = tokio::runtime::Runtime::new().unwrap();
    let url = serve(&rt, zafe_relay::Relay::new().router());
    let relay = RelayClient::new(url.clone());
    let (ids, materials) = rt.block_on(two_member_vault(&relay));
    let phone = Phone::of(&url, &ids[0], &materials[0]);
    let other = Phone::of(&url, &ids[1], &materials[1]);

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
            url.clone(),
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
            url.clone(),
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
    assert_eq!(summary.address, member_summary.address);
    assert_eq!(summary.vault_id, member_summary.vault_id);
    let list = linked::linked_proposals(code.seeds.clone(), view.clone()).unwrap();
    assert!(list.items.is_empty());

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
        url.clone(),
        phone.seeds.clone(),
        phone.material.clone(),
        drafts[0].cursor,
    )
    .unwrap();
    assert!(phone.drafts(&mine, true).is_empty());

    assert_eq!(
        link::notify_readers_moved(
            url.clone(),
            phone.seeds.clone(),
            phone.material.clone(),
            phone.material.clone(),
        )
        .unwrap(),
        0,
        "no switch, nothing to tell the computer"
    );
    assert!(
        linked::follow_linked_move(code.seeds.clone(), view.clone()).is_err(),
        "a computer follows only a move its phone told it about"
    );

    let mut moved = ViewMaterial::from_bytes(&view).unwrap();
    moved.relay.label = [9; 16];
    assert_eq!(
        kind(linked::linked_proposals(
            code.seeds.clone(),
            moved.to_bytes().unwrap()
        )),
        ZafeErrorKind::NotLinkedHere,
        "an unknown mailbox is not an unlink"
    );
    let stranger = vault::generate_identity().seeds;
    assert_eq!(
        kind(linked::linked_proposals(stranger, view.clone())),
        ZafeErrorKind::NotLinkedHere,
        "a plain 403 is not an unlink"
    );

    link::unlink_computer(
        url.clone(),
        phone.seeds.clone(),
        phone.material.clone(),
        reader_of(&code),
    )
    .unwrap();
    assert_eq!(
        kind(linked::linked_proposals(code.seeds.clone(), view.clone())),
        ZafeErrorKind::Unlinked
    );
    assert!(phone.listed().is_empty());
}

#[test]
fn the_view_mode_surface_never_reaches_vault_material() {
    let source = include_str!("../src/api/linked.rs");
    for banned in [
        "VaultMaterial",
        "vault_relay",
        "open_wallet",
        "self::material",
        "vault::material",
        " material,",
        "{material",
        "signing::",
        "stores(",
        "proposals::info",
        "vault_keys",
    ] {
        assert!(!source.contains(banned), "linked.rs names {banned}");
    }
}
