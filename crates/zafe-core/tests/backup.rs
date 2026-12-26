pub mod common;

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    backup::{self, BackupError, Contents, KdfParams},
    node::VaultMaterial,
};
use zafe_proto::{
    version::{self, Format, UnsupportedVersion},
    Identity,
};

const PASS: &str =
    "correct horse battery staple orbit lantern violet echo marble quiet river north";

fn material_for(ids: &[&Identity]) -> Vec<u8> {
    material_of(ids).to_bytes().unwrap()
}

fn material_of(ids: &[&Identity]) -> VaultMaterial {
    let descriptor = common::descriptor([7; 16], 2, ids, &common::regtest_terms());
    let policies = vec![descriptor.vault().unwrap().policy_bytes()];
    VaultMaterial {
        descriptor,
        log_key_epoch: 0,
        log_key: [6; 32],
        relay: zafe_core::node::VaultRelay {
            url: "https://relay.example.org".into(),
            label: [7; 16],
            create_token: None,
        },
        policies,
        next: None,
        before: None,
    }
}

fn seeds(id: &Identity) -> Vec<u8> {
    id.seeds().to_bytes()
}

fn contents(rng: &mut StdRng) -> (Contents, Identity) {
    let me = Identity::generate(rng);
    let other = Identity::generate(rng);
    (
        Contents {
            identity_seeds: seeds(&me),
            material: material_for(&[&me, &other]),
            invite: "zafe-invite-v4:abc".into(),
            created_at: 1_700_000_000,
            names: [(hex::encode([1u8; 32]), "Alice".to_string())].into(),
            log: vec![vec![1, 2, 3]],
        },
        me,
    )
}

#[test]
fn round_trip_as_bytes_and_text() {
    let mut rng = StdRng::seed_from_u64(1);
    let (c, _) = contents(&mut rng);
    let bytes = backup::encrypt(&c, PASS, KdfParams::DEFAULT, &mut rng).unwrap();
    assert!(backup::is_backup(&bytes));
    let back = backup::decrypt(&bytes, PASS).unwrap();
    assert_eq!(back.identity_seeds, c.identity_seeds);
    assert_eq!(back.material, c.material);
    assert_eq!(back.invite, c.invite);
    assert_eq!(back.names, c.names);

    let text = backup::to_text(&bytes);
    assert!(text.starts_with("zafe-backup-v1:"));
    let wrapped: String = text
        .as_bytes()
        .chunks(40)
        .map(|c| std::str::from_utf8(c).unwrap())
        .collect::<Vec<_>>()
        .join("\n  ");
    assert_eq!(backup::from_text(&wrapped).unwrap(), bytes);
}

#[test]
fn wrong_passphrase_and_tampering_fail() {
    let mut rng = StdRng::seed_from_u64(2);
    let (c, _) = contents(&mut rng);
    let bytes = backup::encrypt(&c, PASS, KdfParams::DEFAULT, &mut rng).unwrap();
    assert_eq!(
        backup::decrypt(
            &bytes,
            "correct horse battery staple orbit lantern violet echo marble quiet river south"
        )
        .unwrap_err(),
        BackupError::WrongPassphraseOrDamaged
    );
    for i in [22, 40, bytes.len() - 1] {
        let mut t = bytes.clone();
        t[i] ^= 1;
        assert_eq!(
            backup::decrypt(&t, PASS).unwrap_err(),
            BackupError::WrongPassphraseOrDamaged
        );
    }
    let mut weak = bytes.clone();
    weak[8..12].copy_from_slice(&1024u32.to_le_bytes());
    assert_eq!(
        backup::decrypt(&weak, PASS).unwrap_err(),
        BackupError::BadParams
    );
    let mut huge = bytes.clone();
    huge[12..16].copy_from_slice(&1000u32.to_le_bytes());
    assert_eq!(
        backup::decrypt(&huge, PASS).unwrap_err(),
        BackupError::BadParams
    );
    assert_eq!(
        backup::decrypt(b"hello", PASS).unwrap_err(),
        BackupError::NotABackup
    );
    for found in [version::BACKUP - 1, version::BACKUP + 1] {
        let mut other = bytes.clone();
        other[7] = found as u8;
        assert_eq!(
            backup::decrypt(&other, PASS).unwrap_err(),
            BackupError::UnsupportedVersion(UnsupportedVersion {
                format: Format::Backup,
                found,
                supported: version::BACKUP
            })
        );
    }
}

#[test]
fn only_versions_the_old_app_wrote_are_its_backups() {
    let mut rng = StdRng::seed_from_u64(5);
    let (c, _) = contents(&mut rng);
    let mut bytes = backup::encrypt(&c, PASS, KdfParams::DEFAULT, &mut rng).unwrap();
    assert!(!backup::is_from_the_old_app(&bytes));
    for (found, is_old) in [(1, true), (2, true), (3, true), (4, false)] {
        bytes[7] = found;
        assert_eq!(backup::is_from_the_old_app(&bytes), is_old);
    }
    assert!(!backup::is_from_the_old_app(b"hello"));
}

#[test]
fn material_and_identity_inside_are_versioned() {
    let mut rng = StdRng::seed_from_u64(4);
    let (c, _) = contents(&mut rng);
    assert!(c.validate().is_ok());
    let mut newer = c.clone();
    newer.material[0] = 9;
    assert!(matches!(
        newer.validate(),
        Err(BackupError::UnsupportedVersion(v)) if v.format == Format::VaultMaterial && v.is_newer()
    ));
    let mut newer = c.clone();
    newer.identity_seeds[0] = 9;
    assert!(matches!(
        newer.validate(),
        Err(BackupError::UnsupportedVersion(v)) if v.format == Format::IdentitySeeds
    ));
}

#[test]
fn identity_must_be_a_member() {
    let mut rng = StdRng::seed_from_u64(3);
    let (mut c, _) = contents(&mut rng);
    c.identity_seeds = seeds(&Identity::generate(&mut rng));
    assert_eq!(
        backup::encrypt(&c, PASS, KdfParams::DEFAULT, &mut rng).unwrap_err(),
        BackupError::NotAMember
    );
}

#[test]
fn passphrase_rules() {
    assert!(matches!(
        backup::check_passphrase("hunter2"),
        Err(BackupError::WeakPassphrase(_))
    ));
    assert!(matches!(
        backup::check_passphrase("Password2026!"),
        Err(BackupError::WeakPassphrase(_))
    ));
    assert!(backup::check_passphrase("Tr0ub4dor&3-quantum-Walrus-Kettle!").is_ok());
    assert!(backup::check_passphrase(PASS).is_ok());

    for weak in [
        "a a a a a a a a a a a a",
        "aaaaaaaaaaaa",
        "a b c d e f g h i j k l",
        "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong",
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about",
        "abandon ability able about above absent absorb abstract absurd abuse access accident",
        "hunter2 hunter2 hunter2 hunter2",
        "1 2 3 4 5 6 7 8 9 10 11 12",
        "",
    ] {
        assert!(backup::check_passphrase(weak).is_err(), "{weak}");
    }
    let hint = |weak: &str| match backup::check_passphrase(weak) {
        Err(BackupError::WeakPassphrase(hint)) => hint,
        other => panic!("{other:?}"),
    };
    assert_eq!(hint("aaaaaaaaaaaa"), "Too much repetition.");
    assert_eq!(hint("a a a a a a a a a a a a"), "Too much repetition.");
    assert_eq!(
        hint(
            "abandon ability able about above absent absorb abstract absurd abuse access accident"
        ),
        "Patterns are easy to guess."
    );
    assert_eq!(hint("horse"), "Too close to a common password.");
    assert_eq!(hint("xq7fw"), "Add a few unrelated words.");

    let mut rng = StdRng::seed_from_u64(4);
    let suggested = backup::suggest_passphrase(&mut rng);
    assert_eq!(suggested.split_whitespace().count(), 12);
    assert!(backup::check_passphrase(&suggested).is_ok());
    assert_ne!(suggested, backup::suggest_passphrase(&mut rng));
}
