mod two_members;

use rust_lib_zafe::api::{
    error::{ZafeError, ZafeErrorKind},
    members,
    vault_ops::{VaultSource, VaultSourceKind},
};
use two_members::{serve, two_member_vault};
use zafe_core::{link::phone::view_of, relay_client::RelayClient};

const NOBODY: &str = "http://127.0.0.1:9";

fn kind<T>(result: Result<T, ZafeError>) -> ZafeErrorKind {
    match result {
        Ok(_) => panic!("expected an error"),
        Err(error) => error.kind,
    }
}

#[test]
fn member_change_calls_check_their_input_before_any_server() {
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
    let member = || VaultSource {
        kind: VaultSourceKind::Member,
        seeds: seeds.clone(),
        bytes: bytes.clone(),
    };
    let linked = || VaultSource {
        kind: VaultSourceKind::Linked,
        seeds: seeds.clone(),
        bytes: view.clone(),
    };
    let nobody = || NOBODY.to_owned();
    let bad = || "not hex".to_owned();
    let change = || hex::encode([7u8; 32]);

    assert_eq!(
        kind(members::member_changes(linked(), nobody())),
        ZafeErrorKind::Network
    );
    assert_eq!(
        kind(members::propose_member_change(
            member(),
            nobody(),
            vec![bad()],
            0,
            2
        )),
        ZafeErrorKind::InvalidInput
    );
    assert_eq!(
        kind(members::approve_member_change(member(), nobody(), bad())),
        ZafeErrorKind::InvalidInput
    );
    assert_eq!(
        kind(members::confirm_joiner_words(
            member(),
            nobody(),
            change(),
            bad(),
            "one two three four".into()
        )),
        ZafeErrorKind::InvalidInput
    );
    assert_eq!(
        kind(members::dismiss_from_room(
            member(),
            nobody(),
            change(),
            bad()
        )),
        ZafeErrorKind::InvalidInput
    );
    assert!(members::read_join_invite("zafe-join-v2:00".into()).is_err());
    assert!(members::read_join_invite("zafe-invite-v4:00".into()).is_err());
    assert!(members::approve_member_change(member(), nobody(), change()).is_err());
}

#[test]
fn what_moves_and_what_stays_reach_the_app_as_two_numbers() {
    use zafe_core::{
        changes::ChangeStatus,
        overview::{ChangeAction, ChangeView},
    };
    let view = ChangeView {
        id: [1; 32],
        proposer: [2; 32],
        at: 5,
        status: ChangeStatus::Approved {
            sends_at: Some(700),
        },
        leaving: vec![[3; 32]],
        staying: vec![[2; 32], [4; 32]],
        joiners: Vec::new(),
        crowd: zafe_core::pairs::Crowd::Unusual,
        old_size: (2, 3),
        new_size: (2, 2),
        everyone_must_approve: true,
        ready: vec![[2; 32], [4; 32]],
        ready_needed: 2,
        approvers: vec![[2; 32], [4; 32]],
        declined: vec![([3; 32], 6)],
        approve_by: None,
        sends_at: Some(700),
        moving: 4_237_480_000,
        left_behind: 10_000_000_000,
        late_coins_can_follow: false,
        stuck_if_approved: 10_000_000_000,
        in_the_way: zafe_core::changes::InTheWay {
            items: vec![zafe_core::changes::Blocker {
                kind: zafe_core::changes::BlockerKind::Payment,
                payment: Some(zafe_bonsai::TxId::from_bytes([9; 32])),
                address: None,
                amount: 7,
                state: zafe_core::changes::BlockerState::Settling,
                clear_at: Some(730),
            }],
        },
        stuck_at_earlier: Vec::new(),
        joining: 0,
        wait_blocks: 6912,
        can_follow: false,
        follows_at: None,
        was_called_off: false,
        backing: zafe_core::second_server::Backing::Settled,
        is_put_away: false,
        can_take_back: false,
        action: ChangeAction::Nothing,
    };
    let info = members::member_change_info(view);
    assert!(matches!(info.crowd, members::RoomCrowd::Unusual));
    assert_eq!(info.moving_zat, 4_237_480_000);
    assert_eq!(info.left_behind_zat, 10_000_000_000);
    assert!(!info.late_coins_can_follow);
    assert_eq!(info.stuck_if_approved_zat, 10_000_000_000);
    assert_eq!(info.blockers.len(), 1);
    assert_eq!(
        (
            info.blockers[0].amount_zat,
            info.blockers[0].clear_at_height
        ),
        (7, Some(730))
    );
    assert_eq!(info.wait_secs, 6912 * 25);
    assert_eq!(info.moves_at_height, Some(700));
    assert_eq!((info.new_threshold, info.new_members), (2, 2));
    assert!(info.everyone_must_approve);
    assert_eq!(info.declined.len(), 1);
    assert_eq!(info.declined[0].member, "03".repeat(32));
    assert_eq!(info.declined[0].at, 6);
}
