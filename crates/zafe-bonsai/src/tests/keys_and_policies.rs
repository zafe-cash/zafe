use nonempty::NonEmpty;
use transparent::bundle::pq::bonsai::{KeyMode, PublicKey};
use zcash_keys::keys::transparent::pq::{
    zip48::{CosignerId, KeyBatch, PqWalletPolicy},
    PqKeyIndex,
};
use zcash_protocol::consensus::NetworkType;
use zip32::{fingerprint::SeedFingerprint, AccountId};

use super::support::*;
use crate::{
    keys::{MemberKey, SETS_AHEAD},
    vault::{encode_policy, policy_id, Vault, VaultError},
};

const ZIP_48_POLICY: &str =
    "5a343850010000000100010100020107070707070707070707070707070707070707070707070707 \
    07070707070707300501039991080000010002030303030303030303030303030303030303030303 \
    03030303030303030303030303030303030303020202020202020202020202020202020202020202 \
    02020202020202020202020202020202020202010606060606060606060606060606060606060606 \
    06060606060606060606060630050103999108000001010101010101010101010101010101010101 \
    010101010101010101010101010101010101010101010101";
const ZIP_48_POLICY_ID: &str = "7ce6fa5db1c6b54ef9df056002ffdd33cc351947905100da1e05af74e7dbec38";

#[test]
fn the_policy_encoding_and_identifier_match_the_zip_48_example() {
    let batch = |fingerprint: u8, mode, keys: &[u8]| {
        let keys = keys
            .iter()
            .map(|key| PublicKey::from_array([*key; 40]))
            .collect();
        KeyBatch::new(
            CosignerId::new(
                SeedFingerprint::from_bytes([fingerprint; 32]),
                AccountId::const_from_u32(3),
                mode,
            ),
            PqKeyIndex::ZERO,
            NonEmpty::from_vec(keys).unwrap(),
        )
        .unwrap()
    };
    let policy = PqWalletPolicy::new(
        1,
        &[
            batch(7, KeyMode::Regular, &[3, 2]),
            batch(6, KeyMode::HighVolume, &[1]),
        ],
    )
    .unwrap();
    assert_eq!(
        hex::encode(encode_policy(NetworkType::Test, &policy)),
        ZIP_48_POLICY.replace(' ', "")
    );
    assert_eq!(
        hex::encode(policy_id(NetworkType::Test, &policy)),
        ZIP_48_POLICY_ID
    );
}

#[test]
fn the_policy_identifier_covers_no_key_and_the_commitment_does() {
    let honest = vault(0, 2, &[1, 2, 3]);
    let with = |change: fn(&mut Vec<MemberKey>)| {
        let mut members = honest.members().to_vec();
        change(&mut members);
        Vault::new(REGTEST, 0, 2, members).unwrap()
    };
    let swapped = with(|members| members[1].public_key[39] ^= 1);
    assert_eq!(swapped.policy_id(), honest.policy_id());
    assert_ne!(swapped.commitment_bytes(), honest.commitment_bytes());
    assert_ne!(swapped.policy_bytes(), honest.policy_bytes());
    assert_ne!(swapped.address(), honest.address());
    let other_seed = with(|members| members[1].seed_fingerprint[0] ^= 1);
    assert_ne!(other_seed.policy_id(), honest.policy_id());
    assert_eq!(other_seed.commitment_bytes(), honest.commitment_bytes());
    let ids: std::collections::HashSet<_> = [
        honest,
        vault(0, 3, &[1, 2, 3]),
        vault(1, 2, &[1, 2, 3]),
        vault(0, 2, &[1, 2]),
    ]
    .iter()
    .map(Vault::policy_id)
    .collect();
    assert_eq!(ids.len(), 4);
}

#[test]
fn members_in_any_order_make_the_same_vault() {
    let vaults = [[1, 2, 3], [3, 1, 2], [2, 3, 1]].map(|order| vault(0, 2, &order));
    assert_eq!(vaults[0], vaults[1]);
    assert_eq!(vaults[1], vaults[2]);
    assert_eq!(vaults[0].address(), vaults[2].address());
    assert_eq!(vaults[0].policy_id(), vaults[2].policy_id());
}

#[test]
fn members_threshold_and_set_each_change_the_address() {
    let addresses: std::collections::HashSet<_> = [
        vault(0, 2, &[1, 2, 3]),
        vault(0, 3, &[1, 2, 3]),
        vault(0, 2, &[1, 2, 4]),
        vault(1, 2, &[1, 2, 3]),
    ]
    .iter()
    .map(Vault::address)
    .collect();
    assert_eq!(addresses.len(), 4);
}

#[test]
fn a_vault_survives_its_policy_bytes() {
    let vault = vault(3, 2, &[1, 2, 3]);
    let bytes = vault.policy_bytes();
    assert_eq!(Vault::from_policy_bytes(REGTEST, &bytes), Ok(vault));
    assert_eq!(
        Vault::from_policy_bytes(NetworkType::Main, &bytes),
        Err(VaultError::UnreadablePolicy)
    );
    assert_eq!(bytes[12..14], [0, 3], "the first child, then the members");
    let mut from_the_second_child = bytes.clone();
    from_the_second_child[12] = 1;
    let before_the_first_child_was_named = [&bytes[..12], &bytes[13..]].concat();
    let mut without_an_origin = bytes.clone();
    without_an_origin.splice(14..58, [0]);
    let mut longer = bytes.clone();
    longer.push(0);
    let mut newer = bytes.clone();
    newer[4] = 2;
    for wrong in [
        &bytes[..bytes.len() - 1],
        &longer,
        &newer,
        &from_the_second_child,
        &before_the_first_child_was_named,
        &without_an_origin,
        &[],
    ] {
        assert_eq!(
            Vault::from_policy_bytes(REGTEST, wrong),
            Err(VaultError::UnreadablePolicy)
        );
    }
}

#[test]
fn vaults_that_cannot_exist() {
    let members = |numbers: &[u8]| numbers.iter().map(|n| member(*n, 0)).collect::<Vec<_>>();
    let made_up = |count: u8| {
        (0..count)
            .map(|number| MemberKey {
                seed_fingerprint: [number; 32],
                set: 0,
                public_key: [number; 40],
            })
            .collect::<Vec<_>>()
    };
    let refused = |required, members| Vault::new(REGTEST, 0, required, members).unwrap_err();
    assert_eq!(refused(2, members(&[1])), VaultError::MemberCount(1));
    assert_eq!(refused(2, made_up(11)), VaultError::MemberCount(11));
    assert!(Vault::new(REGTEST, 0, 10, made_up(10)).is_ok());
    for required in [0, 1, 4] {
        assert_eq!(
            refused(required, members(&[1, 2, 3])),
            VaultError::Required {
                required,
                members: 3
            }
        );
    }
    assert_eq!(refused(2, members(&[1, 1])), VaultError::RepeatedMember);
    let mut same_seed = made_up(2);
    same_seed[1].seed_fingerprint = same_seed[0].seed_fingerprint;
    assert_eq!(refused(2, same_seed), VaultError::RepeatedMember);
    let mut same_key = made_up(2);
    same_key[1].public_key = same_key[0].public_key;
    assert_eq!(refused(2, same_key), VaultError::RepeatedMember);
    let mut other_set = made_up(2);
    other_set[1].set = 1;
    assert_eq!(
        refused(2, other_set),
        VaultError::WrongSet {
            expected: 0,
            found: 1
        }
    );
}

#[test]
fn a_phone_finds_its_own_key_or_refuses() {
    let good = vault(0, 2, &[1, 2, 3]);
    assert_eq!(good.own_key(&seed(2)), Ok(member(2, 0)));
    assert_eq!(good.own_key(&seed(4)), Err(VaultError::NotAMember));
    let mut swapped = vec![member(1, 0), member(2, 0)];
    swapped[0].public_key = [5; 40];
    let bad = Vault::new(REGTEST, 0, 2, swapped).unwrap();
    assert_eq!(bad.own_key(&seed(1)), Err(VaultError::OwnKeyMismatch));
}

#[test]
fn keys_differ_by_set_seed_and_network() {
    let main = seed(1).member_key(NetworkType::Main, 0).unwrap();
    let keys: std::collections::HashSet<_> = [main, member(1, 0), member(1, 1), member(2, 0)]
        .iter()
        .map(|key| key.public_key)
        .collect();
    assert_eq!(keys.len(), 4);
    assert!(seed(1).member_key(REGTEST, 1 << 31).is_err());
}

#[test]
fn twenty_keys_are_ready_ahead() {
    let keys = seed(1).keys_ahead(REGTEST, 0).unwrap();
    assert_eq!(keys.len(), SETS_AHEAD as usize);
    assert_eq!(keys[0], member(1, 1));
    assert_eq!(keys[19].set, 20);
}
