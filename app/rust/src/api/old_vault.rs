use rand::rngs::OsRng;
use zafe_core::old_vault::{self, Facts, OldVaultError, Stored};

use super::{
    backup::{self, ExportedBackup},
    error::{ZafeError, ZafeErrorKind},
    names::{to_map, SignerName},
};

impl From<OldVaultError> for ZafeError {
    fn from(e: OldVaultError) -> Self {
        match e {
            OldVaultError::Backup(e) => e.into(),
            other => ZafeError::new(ZafeErrorKind::OldVaultUnreadable, other.to_string()),
        }
    }
}

pub struct OldVaultFacts {
    pub name: String,
    pub threshold: u16,
    pub members: u16,
}

impl From<Facts> for OldVaultFacts {
    fn from(facts: Facts) -> Self {
        Self {
            name: facts.name,
            threshold: facts.threshold,
            members: facts.members,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn old_vault_facts(material: Vec<u8>) -> Option<OldVaultFacts> {
    old_vault::facts(&material).map(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn old_invite_facts(invite: String) -> Option<OldVaultFacts> {
    old_vault::invite_facts(&invite).map(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn is_old_backup(data: Vec<u8>) -> bool {
    backup::backup_bytes(data)
        .ok()
        .and_then(|bytes| zafe_core::backup::version_of(&bytes))
        .is_some_and(|version| version <= old_vault::LAST_BACKUP)
}

pub fn export_old_vault_backup(
    seeds: Vec<u8>,
    material: Vec<u8>,
    invite: String,
    default_relay: String,
    names: Vec<SignerName>,
    passphrase: String,
) -> Result<ExportedBackup, ZafeError> {
    let cache = zafe_core::log_cache::configured().ok_or_else(|| {
        ZafeError::new(
            ZafeErrorKind::Other,
            "the log copy is not set up (init_storage was not called)",
        )
    })?;
    let bytes = old_vault::export(
        &Stored {
            identity_seeds: &seeds,
            material: &material,
            invite: &invite,
        },
        cache.dir(),
        &default_relay,
        to_map(names),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_secs()),
        &passphrase,
        &mut OsRng,
    )?;
    let text = zafe_core::backup::to_text(&bytes);
    Ok(ExportedBackup { bytes, text })
}
