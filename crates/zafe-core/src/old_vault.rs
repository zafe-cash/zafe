use std::{collections::BTreeMap, path::Path};

use rand_core::{CryptoRng, RngCore};
use serde::{Deserialize, Serialize};
use zafe_proto::{
    version::{self, Format},
    Identity, IdentityPublic, IdentitySeeds, LogEntry, LogKey, MailboxId,
};

use crate::{
    backup::{self, BackupError, Contents, KdfParams},
    file_key::FileKey,
    moves::MoveTarget,
};

pub const LAST_VERSION: &str = "0.1.31";
pub const LAST_MATERIAL: u16 = 2;
pub const LAST_INVITE: u16 = 3;
pub const LAST_BACKUP: u8 = 3;

const FIRST_MATERIAL: u16 = 1;
const LAST_LOG_COPY: u16 = 1;
const LAST_MOVE_STATE: u16 = 1;
const MOVE_STATE_KEY_DOMAIN: &str = "Zafe relay move state key v1";
const INVITE_PREFIX: &str = "zafe-invite-v";

#[derive(Debug, thiserror::Error, PartialEq, Eq, Clone)]
pub enum OldVaultError {
    #[error("the vault data on this phone doesn't read")]
    Unreadable,
    #[error("this phone isn't a signer of that vault")]
    NotAMember,
    #[error("the backup doesn't read back")]
    DoesNotReadBack,
    #[error(transparent)]
    Backup(#[from] BackupError),
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Member {
    identity: IdentityPublic,
    signing_id: Vec<u8>,
    name: String,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Descriptor {
    vault_id: MailboxId,
    version: u16,
    name: String,
    network: String,
    threshold: u16,
    members: Vec<Member>,
    group_public_key: [u8; 32],
    ufvk: String,
    address: String,
    use_qsk: bool,
    birthday_height: u32,
    proposal_expiry_blocks: u32,
    epoch: u32,
    transcript_hash: [u8; 32],
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Keys {
    descriptor: Descriptor,
    key_package: Vec<u8>,
    public_key_package: Vec<u8>,
    vault_secret: [u8; 32],
    log_key_epoch: u32,
    log_key: [u8; 32],
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Relay {
    url: Option<String>,
    label: MailboxId,
    create_token: Option<String>,
}

#[derive(Deserialize)]
struct MoveState {
    target: MoveTarget,
    _mover: [u8; 32],
    _arrived: bool,
    create_token: Option<String>,
    _notified: Vec<[u8; 32]>,
    _cancelled: bool,
    _moved_seen: bool,
    switched: bool,
    _moved_notice_sent: bool,
    _arrival_delivered: bool,
    from: Relay,
}

#[derive(Deserialize)]
struct Invite {
    _vault_id: MailboxId,
    _label: MailboxId,
    _relay_url: Option<String>,
    _join_token: [u8; 32],
    _creator: [u8; 32],
    threshold: u16,
    members: u16,
    name: String,
}

#[derive(Deserialize)]
struct FirstInvite {
    _mailbox: MailboxId,
    _join_token: [u8; 32],
    _creator: [u8; 32],
    threshold: u16,
    members: u16,
    name: String,
}

struct Material {
    keys: Keys,
    relay: Relay,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Facts {
    pub name: String,
    pub threshold: u16,
    pub members: u16,
}

pub fn facts(material: &[u8]) -> Option<Facts> {
    let descriptor = Material::read(material)?.keys.descriptor;
    Some(Facts {
        name: descriptor.name,
        threshold: descriptor.threshold,
        members: u16::try_from(descriptor.members.len()).ok()?,
    })
}

pub fn invite_facts(invite: &str) -> Option<Facts> {
    let (found, body) = invite.trim().strip_prefix(INVITE_PREFIX)?.split_once(':')?;
    let body = hex::decode(body).ok()?;
    let (name, threshold, members) = match found.parse().ok()? {
        2u16 => {
            let invite: FirstInvite = whole(&body)?;
            (invite.name, invite.threshold, invite.members)
        }
        LAST_INVITE => {
            let invite: Invite = whole(&body)?;
            (invite.name, invite.threshold, invite.members)
        }
        _ => return None,
    };
    Some(Facts {
        name,
        threshold,
        members,
    })
}

pub struct Stored<'a> {
    pub identity_seeds: &'a [u8],
    pub material: &'a [u8],
    pub invite: &'a str,
}

pub fn export<R: RngCore + CryptoRng>(
    stored: &Stored<'_>,
    log_dir: &Path,
    default_relay: &str,
    names: BTreeMap<String, String>,
    created_at: u64,
    passphrase: &str,
    rng: &mut R,
) -> Result<Vec<u8>, OldVaultError> {
    backup::check_passphrase(passphrase)?;
    let mut material = Material::read(stored.material).ok_or(OldVaultError::Unreadable)?;
    let seeds =
        IdentitySeeds::from_bytes(stored.identity_seeds).map_err(|_| OldVaultError::Unreadable)?;
    let me = Identity::from_seeds(seeds).public().sig_pk;
    let descriptor = &material.keys.descriptor;
    if !descriptor.members.iter().any(|m| m.identity.sig_pk == me) {
        return Err(OldVaultError::NotAMember);
    }
    let kept = if material.settle_relay(log_dir, default_relay) {
        material.to_bytes()?
    } else {
        stored.material.to_vec()
    };
    let contents = Contents {
        identity_seeds: stored.identity_seeds.to_vec(),
        log: material.log_copy(log_dir),
        material: kept,
        invite: stored.invite.to_owned(),
        created_at,
        names,
    };
    let bytes = backup::seal_contents(LAST_BACKUP, &contents, passphrase, KdfParams::DEFAULT, rng)?;
    let back: Contents =
        whole(&backup::open(&bytes, passphrase)?).ok_or(OldVaultError::DoesNotReadBack)?;
    let same = back.identity_seeds == contents.identity_seeds
        && back.material == contents.material
        && back.invite == contents.invite
        && back.log == contents.log
        && Material::read(&back.material).is_some_and(|read| read.keys == material.keys);
    if !same {
        return Err(OldVaultError::DoesNotReadBack);
    }
    Ok(bytes)
}

fn whole<T: for<'de> Deserialize<'de>>(bytes: &[u8]) -> Option<T> {
    match postcard::take_from_bytes(bytes) {
        Ok((value, [])) => Some(value),
        _ => None,
    }
}

fn framed(expected: u16, format: Format, bytes: &[u8]) -> Option<&[u8]> {
    match version::split(format, bytes) {
        Ok((found, body)) if found == expected => Some(body),
        _ => None,
    }
}

impl Material {
    fn read(bytes: &[u8]) -> Option<Self> {
        let (found, body) = version::split(Format::VaultMaterial, bytes).ok()?;
        match found {
            FIRST_MATERIAL => {
                let keys: Keys = whole(body)?;
                let relay = Relay {
                    url: None,
                    label: keys.descriptor.vault_id,
                    create_token: None,
                };
                Some(Self { keys, relay })
            }
            LAST_MATERIAL => {
                let (keys, relay) = whole(body)?;
                Some(Self { keys, relay })
            }
            _ => None,
        }
    }

    fn to_bytes(&self) -> Result<Vec<u8>, OldVaultError> {
        let body = postcard::to_allocvec(&(&self.keys, &self.relay))
            .map_err(|_| OldVaultError::Unreadable)?;
        Ok([LAST_MATERIAL.to_le_bytes().as_slice(), &body].concat())
    }

    fn settle_relay(&mut self, log_dir: &Path, default_relay: &str) -> bool {
        let before = self.relay.clone();
        if let Some(moved) = self.relay_after_move(log_dir) {
            self.relay = moved;
        }
        let default_relay = default_relay.trim_end_matches('/');
        if self.relay.url.is_none() && !default_relay.is_empty() {
            self.relay.url = Some(default_relay.to_owned());
        }
        self.relay != before
    }

    fn relay_after_move(&self, log_dir: &Path) -> Option<Relay> {
        let name = format!("{}.move", hex::encode(self.keys.descriptor.vault_id));
        let bytes = std::fs::read(log_dir.join(&name)).ok()?;
        let body = framed(LAST_MOVE_STATE, Format::MoveState, &bytes)?;
        let key = FileKey::from_raw(blake3::derive_key(
            MOVE_STATE_KEY_DOMAIN,
            &self.keys.vault_secret,
        ));
        let state: MoveState = whole(&key.open(&name, body)?)?;
        let relay = if state.switched {
            Relay {
                url: Some(state.target.relay),
                label: state.target.label,
                create_token: state.create_token,
            }
        } else {
            state.from
        };
        (relay.label != self.relay.label).then_some(relay)
    }

    fn log_copy(&self, log_dir: &Path) -> Vec<Vec<u8>> {
        let vault = self.keys.descriptor.vault_id;
        let file = log_dir.join(format!("{}.log", hex::encode(vault)));
        let raw: Vec<Vec<u8>> = std::fs::read(file)
            .ok()
            .and_then(|bytes| whole(framed(LAST_LOG_COPY, Format::LogCache, &bytes)?))
            .unwrap_or_default();
        let key = LogKey::from_bytes(self.keys.log_key_epoch, self.keys.log_key);
        let mut head = [0; 32];
        let mut kept = Vec::with_capacity(raw.len());
        for bytes in raw {
            let Ok(entry) = LogEntry::from_bytes(&bytes) else {
                break;
            };
            let author = IdentityPublic {
                sig_pk: entry.header.author,
                enc_pk: [0; 32],
            };
            let follows = entry.header.mailbox == vault
                && entry.header.index == kept.len() as u64
                && entry.header.prev_hash == head
                && entry.verify_signature(&author).is_ok()
                && entry.decrypt(&key).is_ok();
            let (true, Ok(hash)) = (follows, entry.hash()) else {
                break;
            };
            head = hash;
            kept.push(bytes);
        }
        kept
    }
}

#[cfg(test)]
mod tests {
    use base64::{engine::general_purpose::STANDARD, Engine};
    use rand::rngs::OsRng;
    use zafe_proto::UnsupportedVersion;

    use super::*;

    const WORDS: &str =
        "orbit velvet canyon lantern meadow flame harbor quiet sketch tunnel amber violin";
    const APP_RELAY: &str = "https://relay.example/";

    struct OldPhone {
        fixture: serde_json::Value,
        support: tempfile::TempDir,
    }

    impl OldPhone {
        fn new() -> Self {
            let fixture: serde_json::Value =
                serde_json::from_str(include_str!("../tests/data/old_phone_0131.json")).unwrap();
            let support = tempfile::tempdir().unwrap();
            for (path, body) in fixture["files"].as_object().unwrap() {
                let file = support.path().join(path);
                std::fs::create_dir_all(file.parent().unwrap()).unwrap();
                std::fs::write(file, STANDARD.decode(body.as_str().unwrap()).unwrap()).unwrap();
            }
            Self { fixture, support }
        }

        fn log_dir(&self) -> std::path::PathBuf {
            self.support.path().join("log")
        }

        fn id(&self, vault: &str) -> String {
            self.fixture["vaults"][vault].as_str().unwrap().to_owned()
        }

        fn field(&self, vault: &str, field: &str) -> String {
            self.fixture["secure"][format!("zafe_vault_{}_{field}", self.id(vault))]
                .as_str()
                .unwrap()
                .to_owned()
        }

        fn bytes(&self, vault: &str, field: &str) -> Vec<u8> {
            STANDARD.decode(self.field(vault, field)).unwrap()
        }

        fn export(&self, vault: &str) -> Result<Vec<u8>, OldVaultError> {
            self.export_material(vault, vault, &self.bytes(vault, "material"))
        }

        fn export_material(
            &self,
            identity_of: &str,
            vault: &str,
            material: &[u8],
        ) -> Result<Vec<u8>, OldVaultError> {
            export(
                &Stored {
                    identity_seeds: &self.bytes(identity_of, "identity"),
                    material,
                    invite: &self.field(vault, "invite"),
                },
                &self.log_dir(),
                APP_RELAY,
                BTreeMap::new(),
                1_766_000_000,
                WORDS,
                &mut OsRng,
            )
        }

        fn log_len(&self, vault: &str) -> usize {
            opened(&self.export(vault).unwrap()).log.len()
        }
    }

    fn opened(file: &[u8]) -> Contents {
        whole(&backup::open(file, WORDS).unwrap()).unwrap()
    }

    #[test]
    fn a_stored_vault_goes_into_the_file_unchanged() {
        let phone = OldPhone::new();
        let file = phone.export("grants").unwrap();
        assert_eq!(backup::version_of(&file), Some(LAST_BACKUP));
        let contents = opened(&file);
        assert!(contents.material == phone.bytes("grants", "material"));
        assert!(contents.identity_seeds == phone.bytes("grants", "identity"));
        assert!(contents.invite == phone.field("grants", "invite"));
        assert!(contents.log.len() > 1);
    }

    #[test]
    fn the_first_format_gets_the_relay_the_app_used() {
        let phone = OldPhone::new();
        let stored = phone.bytes("garden", "material");
        assert_eq!(stored[..2], FIRST_MATERIAL.to_le_bytes());
        let contents = opened(&phone.export("garden").unwrap());
        let material = Material::read(&contents.material).unwrap();
        assert_eq!(material.relay.url.as_deref(), Some("https://relay.example"));
        assert!(material.relay.label == material.keys.descriptor.vault_id);
        assert!(contents.material[2..].starts_with(&stored[2..]));
    }

    #[test]
    fn a_move_the_old_app_had_not_saved_is_followed() {
        let phone = OldPhone::new();
        let contents = opened(&phone.export("moved").unwrap());
        let material = Material::read(&contents.material).unwrap();
        assert_eq!(material.relay.url.as_deref(), Some("https://new.example"));
        assert!(material.relay.label == [9; 16]);
        assert!(
            material.keys
                == Material::read(&phone.bytes("moved", "material"))
                    .unwrap()
                    .keys
        );
    }

    #[test]
    fn reading_and_writing_the_old_material_loses_nothing() {
        let phone = OldPhone::new();
        for vault in ["grants", "moved"] {
            let stored = phone.bytes(vault, "material");
            assert!(Material::read(&stored).unwrap().to_bytes().unwrap() == stored);
        }
    }

    #[test]
    fn a_missing_or_damaged_log_copy_still_leaves_a_backup() {
        let phone = OldPhone::new();
        let whole_log = phone.log_len("grants");
        let file = phone.log_dir().join(format!("{}.log", phone.id("grants")));
        let raw = std::fs::read(&file).unwrap();
        let mut entries: Vec<Vec<u8>> = whole(&raw[2..]).unwrap();
        *entries.last_mut().unwrap().last_mut().unwrap() ^= 1;
        let damaged = [
            &LAST_LOG_COPY.to_le_bytes()[..],
            &postcard::to_allocvec(&entries).unwrap(),
        ]
        .concat();
        std::fs::write(&file, damaged).unwrap();
        assert_eq!(phone.log_len("grants"), whole_log - 1);
        std::fs::write(&file, b"no log").unwrap();
        assert_eq!(phone.log_len("grants"), 0);
        std::fs::remove_file(&file).unwrap();
        assert_eq!(phone.log_len("grants"), 0);
    }

    #[test]
    fn what_does_not_read_is_never_called_a_backup() {
        let phone = OldPhone::new();
        let stored = phone.bytes("grants", "material");
        assert_eq!(
            phone.export_material("grants", "grants", &stored[..stored.len() - 1]),
            Err(OldVaultError::Unreadable)
        );
        assert_eq!(
            phone.export_material("grants", "grants", &[&stored[..], &[0]].concat()),
            Err(OldVaultError::Unreadable)
        );
        assert_eq!(
            phone.export_material("garden", "grants", &stored),
            Err(OldVaultError::NotAMember)
        );
    }

    #[test]
    fn this_version_refuses_the_file_as_an_old_one() {
        let file = OldPhone::new().export("grants").unwrap();
        for words in [WORDS, "not these words at all"] {
            assert!(matches!(
                backup::decrypt(&file, words),
                Err(BackupError::UnsupportedVersion(UnsupportedVersion {
                    format: Format::Backup,
                    ..
                }))
            ));
        }
    }

    #[test]
    fn old_vaults_and_invites_show_their_names() {
        let phone = OldPhone::new();
        let grants = facts(&phone.bytes("grants", "material")).unwrap();
        assert_eq!(
            (grants.name.as_str(), grants.threshold, grants.members),
            ("Grants", 2, 3)
        );
        assert_eq!(
            facts(&phone.bytes("garden", "material")).unwrap().name,
            "Garden fund"
        );
        for (vault, name) in [("setup", "Treasury"), ("garden", "Garden fund")] {
            let invite = phone.field(vault, "invite");
            assert_eq!(invite_facts(&invite).unwrap().name, name);
        }
        assert_eq!(facts(&[4, 0, 1, 2]), None);
        assert_eq!(invite_facts("zafe-invite-v4:00"), None);
    }

    #[test]
    #[ignore = "writes the files 0.1.31 restores in its own test"]
    fn write_backups_for_the_old_app() {
        let out = std::path::PathBuf::from(std::env::var("ZAFE_OLD_BACKUPS").unwrap());
        let phone = OldPhone::new();
        for vault in ["grants", "garden", "moved"] {
            let file = phone.export(vault).unwrap();
            std::fs::write(out.join(format!("{vault}.zafebackup")), file).unwrap();
            std::fs::write(out.join(format!("{vault}.words")), WORDS).unwrap();
        }
    }
}
