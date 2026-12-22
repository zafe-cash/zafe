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
    vault::{encode_policy, policy_hash, Vault, VaultError},
};

#[test]
fn the_policy_encoding_matches_the_zip_48_example() {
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
    let bytes = encode_policy(NetworkType::Test, &policy);
    assert_eq!(bytes.len(), 223);
    assert_eq!(
        hex::encode(policy_hash(&bytes)),
        "74d66bbbe5e0b6be0f006ffe58de8d5316327a04edc90503e18bbc23d1a15cbb"
    );
}

#[test]
fn members_in_any_order_make_the_same_vault() {
    let vaults = [[1, 2, 3], [3, 1, 2], [2, 3, 1]].map(|order| vault(0, 2, &order));
    assert_eq!(vaults[0], vaults[1]);
    assert_eq!(vaults[1], vaults[2]);
    assert_eq!(vaults[0].address(), vaults[2].address());
    assert_eq!(vaults[0].policy_hash(), vaults[2].policy_hash());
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
    let mut longer = bytes.clone();
    longer.push(0);
    let mut newer = bytes.clone();
    newer[4] = 2;
    for wrong in [&bytes[..bytes.len() - 1], &longer, &newer, &[]] {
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
