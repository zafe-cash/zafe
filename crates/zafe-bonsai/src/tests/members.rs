use super::support::*;
use crate::{
    keys::Statement,
    members::{
        approves_members, is_ready, members_message, ready_message, sign_keys_ahead, sign_members,
        sign_ready, KeysAhead, NextSet, SetRefusal,
    },
    vault::Vault,
    TxId,
};

fn announced(set: u32) -> KeysAhead {
    let mut ahead = KeysAhead::default();
    for number in [1, 2, 3] {
        ahead
            .announce(&member(number, 0), &[member(number, set)])
            .unwrap();
    }
    ahead
}

fn review(next: Vault, used: u32) -> Result<NextSet, SetRefusal> {
    NextSet::review(&vault(0, 2, &[1, 2, 3]), next, &announced(1), used)
}

#[test]
fn a_change_names_who_stays_joins_and_leaves() {
    let next = review(vault(1, 2, &[1, 2, 4]), 0).unwrap();
    let mut staying = next.staying().to_vec();
    staying.sort_by_key(|key| key.seed_fingerprint);
    let mut expected = vec![member(1, 1), member(2, 1)];
    expected.sort_by_key(|key| key.seed_fingerprint);
    assert_eq!(staying, expected);
    assert_eq!(next.joining(), [member(4, 1)]);
    assert_eq!(next.leaving(), [member(3, 0)]);
}

#[test]
fn a_new_threshold_alone_is_a_change() {
    assert!(review(vault(1, 3, &[1, 2, 3]), 0).is_ok());
    assert_eq!(
        review(vault(1, 2, &[1, 2, 3]), 0),
        Err(SetRefusal::NothingChanges)
    );
}

#[test]
fn a_used_set_is_never_used_again() {
    assert_eq!(
        review(vault(1, 2, &[1, 2, 4]), 1),
        Err(SetRefusal::SetUsed {
            proposed: 1,
            used: 1
        })
    );
    assert_eq!(
        review(vault(0, 2, &[1, 2, 4]), 0),
        Err(SetRefusal::SetUsed {
            proposed: 0,
            used: 0
        })
    );
}

#[test]
fn a_staying_member_keeps_the_announced_key() {
    let mut forged = member(1, 1);
    forged.public_key[39] ^= 1;
    let next = Vault::new(REGTEST, 1, 2, vec![forged, member(2, 1), member(4, 1)]).unwrap();
    assert_eq!(next.policy_id(), vault(1, 2, &[1, 2, 4]).policy_id());
    assert_eq!(review(next, 0), Err(SetRefusal::NotTheAnnouncedKey));
    assert_eq!(
        review(vault(2, 2, &[1, 2, 4]), 0),
        Err(SetRefusal::NotAnnounced(2))
    );
}

#[test]
fn a_new_person_may_not_use_a_members_key() {
    let mut disguised = member(1, 2);
    disguised.set = 1;
    disguised.seed_fingerprint = [6; 32];
    let next = Vault::new(REGTEST, 1, 2, vec![member(1, 1), member(2, 1), disguised]).unwrap();
    let mut ahead = announced(1);
    ahead.announce(&member(1, 0), &[member(1, 2)]).unwrap();
    assert_eq!(
        NextSet::review(&vault(0, 2, &[1, 2, 3]), next, &ahead, 0),
        Err(SetRefusal::BorrowedKey)
    );
}

#[test]
fn another_network_is_refused() {
    let current = vault(0, 2, &[1, 2, 3]);
    let members = vec![member(1, 1), member(2, 1)];
    let next = Vault::new(zcash_protocol::consensus::NetworkType::Main, 1, 2, members).unwrap();
    assert_eq!(
        NextSet::review(&current, next, &announced(1), 0),
        Err(SetRefusal::OtherNetwork)
    );
}

#[test]
fn announced_keys_never_change() {
    let mut ahead = announced(1);
    let mut other = member(1, 1);
    other.public_key = [6; 40];
    assert_eq!(
        ahead.announce(&member(1, 0), &[other]),
        Err(SetRefusal::AnnouncedTwice(1))
    );
    assert_eq!(
        ahead.announce(&member(1, 0), &[member(2, 2)]),
        Err(SetRefusal::OtherMember)
    );
    assert_eq!(ahead, announced(1));
}

#[test]
fn a_top_up_needs_the_members_signature() {
    let id = [8; 32];
    let keys = [member(1, 2), member(1, 3)];
    let good = sign_keys_ahead(&seed(1), REGTEST, 0, &id, &keys).unwrap();
    let by_another = sign_keys_ahead(&seed(2), REGTEST, 0, &id, &keys).unwrap();
    let elsewhere = sign_keys_ahead(&seed(1), REGTEST, 0, &[9; 32], &keys).unwrap();
    let mut ahead = announced(1);
    for bad in [&by_another, &elsewhere] {
        assert_eq!(
            ahead.top_up(&id, &member(1, 0), &keys, bad),
            Err(SetRefusal::BadSignature)
        );
    }
    assert_eq!(ahead.top_up(&id, &member(1, 0), &keys, &good), Ok(()));
    assert_eq!(
        ahead.key(&member(1, 0).seed_fingerprint, 3),
        Some(&member(1, 3).public_key)
    );
}

#[test]
fn keys_ahead_are_read_in_order_up_to_the_first_gap() {
    let mut ahead = KeysAhead::default();
    let own = member(1, 0);
    ahead
        .announce(&own, &[member(1, 1), member(1, 2), member(1, 4)])
        .unwrap();
    let fingerprint = own.seed_fingerprint;
    assert_eq!(
        ahead.following(&fingerprint, 0),
        [member(1, 1).public_key, member(1, 2).public_key]
    );
    assert_eq!(ahead.reaches(&fingerprint, 2), 0);
    assert_eq!(ahead.reaches(&fingerprint, 3), 1);
    assert_eq!(ahead.reaches(&member(2, 0).seed_fingerprint, 0), 0);
}

#[test]
fn ready_is_signed_by_the_next_key_for_one_vault_and_log_key() {
    let next = vault(1, 2, &[1, 2, 4]);
    let (id, key) = ([7; 32], [8; 32]);
    let ready = sign_ready(&seed(4), &next, &id, &key).unwrap();
    assert_eq!(ready.member, member(4, 1).public_key);
    assert!(is_ready(&next, &id, &key, &ready));
    assert!(!is_ready(&next, &[6; 32], &key, &ready));
    assert!(!is_ready(&next, &id, &[6; 32], &ready));
    assert!(!is_ready(&vault(1, 2, &[1, 2, 3]), &id, &key, &ready));
    let with_the_old_key = seed(1)
        .sign_statement(REGTEST, 0, Statement::Ready, &ready_message(&id, &key))
        .unwrap();
    assert!(!is_ready(&next, &id, &key, &with_the_old_key));
    let as_a_policy_change = seed(4)
        .sign_statement(
            REGTEST,
            1,
            Statement::PolicyChange,
            &ready_message(&id, &key),
        )
        .unwrap();
    assert!(!is_ready(&next, &id, &key, &as_a_policy_change));
}

#[test]
fn an_approval_of_new_members_names_the_vault_and_every_payment() {
    let current = vault(0, 2, &[1, 2, 3]);
    let (id, next) = ([7; 32], [8; 32]);
    let payments = [TxId::from_bytes([1; 32]), TxId::from_bytes([2; 32])];
    let signed = sign_members(&seed(2), &current, &id, &next, &payments).unwrap();
    assert!(approves_members(&current, &id, &next, &payments, &signed));
    assert!(!approves_members(
        &current,
        &id,
        &next,
        &payments[..1],
        &signed
    ));
    assert!(!approves_members(&current, &id, &next, &[], &signed));
    assert!(!approves_members(
        &current, &id, &[6; 32], &payments, &signed
    ));
    assert!(!approves_members(
        &current, &[6; 32], &next, &payments, &signed
    ));
    let by_a_stranger = sign_members(&seed(4), &current, &id, &next, &payments).unwrap();
    assert!(!approves_members(
        &current,
        &id,
        &next,
        &payments,
        &by_a_stranger
    ));
    let as_ready = seed(2)
        .sign_statement(
            REGTEST,
            0,
            Statement::Ready,
            &members_message(&id, &next, &payments),
        )
        .unwrap();
    assert!(!approves_members(
        &current, &id, &next, &payments, &as_ready
    ));
}
