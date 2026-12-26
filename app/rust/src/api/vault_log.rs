use rand::rngs::OsRng;
use zafe_core::{
    message::is_hidden,
    node::{self, VaultMaterial},
    vault::VaultState,
};

use super::{
    error::ZafeError,
    names::SignerName,
    vault::{identity, material, runtime, vault_relay},
};

pub struct RelayMoveRecord {
    pub relay_url: String,
    pub host: String,
    pub at: u64,
    pub log_index: u64,
}

pub struct VaultLog {
    pub newer_version_entries: u32,
    pub shared_names: Vec<SignerName>,
    pub backed_up: Vec<String>,
    pub moves: Vec<RelayMoveRecord>,
    pub updated_material: Option<Vec<u8>>,
}

pub fn load_vault_log(seeds: Vec<u8>, material: Vec<u8>) -> Result<VaultLog, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let relay = vault_relay(&m);
    let mut watch = crate::diag::Stopwatch::new("log");
    let state = runtime().block_on(async {
        let (_, state) = node::load_state(&relay, &me, &m).await?;
        watch.lap("log");
        if node::move_state(&relay, &m)
            .ok()
            .flatten()
            .is_some_and(|ms| ms.arrived && !ms.switched)
        {
            if let Err(e) = Box::pin(node::move_progress(&relay, &me, &m, &mut OsRng)).await {
                eprintln!("relay move: {e}");
            }
        }
        Ok::<_, ZafeError>(state)
    });
    watch.finish();
    let state = state?;
    let stored = VaultMaterial::from_bytes(&material)?;
    let updated_material = match stored.relay != m.relay {
        true => Some(m.to_bytes()?),
        false => None,
    };
    Ok(VaultLog {
        updated_material,
        ..log_of(&state)
    })
}

pub(crate) fn log_of(state: &VaultState) -> VaultLog {
    VaultLog {
        newer_version_entries: state.newer_version_entries() as u32,
        shared_names: shared_names(state),
        backed_up: backed_up(state),
        moves: state
            .moves
            .iter()
            .map(|mv| RelayMoveRecord {
                relay_url: mv.target.relay.clone(),
                host: mv.target.host(),
                at: mv.at,
                log_index: mv.index,
            })
            .collect(),
        updated_material: None,
    }
}

fn backed_up(state: &VaultState) -> Vec<String> {
    state
        .backups
        .iter()
        .filter(|(_, b)| b.epoch == state.descriptor.epoch)
        .map(|(pk, _)| hex::encode(pk))
        .collect()
}

fn shared_names(state: &VaultState) -> Vec<SignerName> {
    let folded = |name: &str| name.trim().to_lowercase();
    let mut seen = std::collections::BTreeMap::<String, usize>::new();
    for name in state.names.values() {
        *seen.entry(folded(name)).or_default() += 1;
    }
    state
        .names
        .iter()
        .filter(|(_, name)| plain_name(name) && seen[&folded(name)] == 1)
        .map(|(pk, name)| SignerName {
            key_hex: hex::encode(pk),
            name: name.clone(),
        })
        .collect()
}

pub(super) fn claims_worth_showing(
    state: &VaultState,
    claims: Vec<([u8; 32], String)>,
) -> Vec<SignerName> {
    let folded = |name: &str| name.trim().to_lowercase();
    let is_taken = |pk: &[u8; 32], name: &str| {
        let others = state
            .names
            .iter()
            .chain(claims.iter().map(|(pk, name)| (pk, name)));
        others
            .filter(|(other, _)| *other != pk)
            .any(|(_, other)| folded(other) == folded(name))
    };
    claims
        .iter()
        .filter(|(pk, name)| plain_name(name) && !is_taken(pk, name))
        .map(|(pk, name)| SignerName {
            key_hex: hex::encode(pk),
            name: name.clone(),
        })
        .collect()
}

fn plain_name(name: &str) -> bool {
    let lower = name.trim().to_lowercase();
    let you = lower == "you" || lower.starts_with("you ") || lower.starts_with("you(");
    !you && !name.contains("  ")
        && !name.chars().any(is_hidden)
        && name.chars().all(|c| {
            c.is_alphabetic() || c.is_numeric() || matches!(c, ' ' | '-' | '\'' | '\u{2019}' | '&')
        })
}

pub fn set_my_name(seeds: Vec<u8>, material: Vec<u8>, name: String) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    runtime().block_on(node::set_name(&vault_relay(&m), &me, &m, &name, &mut OsRng))?;
    Ok(())
}

pub fn attest_backup(seeds: Vec<u8>, material: Vec<u8>) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let at = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs());
    runtime().block_on(node::attest_backup(
        &vault_relay(&m),
        &me,
        &m,
        at,
        &mut OsRng,
    ))?;
    Ok(())
}

#[cfg(test)]
mod name_tests {
    use super::plain_name;

    #[test]
    fn names_that_could_pass_for_someone_else_are_not_plain() {
        assert!(plain_name("Alice"));
        assert!(plain_name("Younes"));
        assert!(!plain_name("You"));
        assert!(!plain_name(" you (CFO)"));
        assert!(!plain_name("Al\u{202E}ecila"));
        assert!(!plain_name("Ali\u{200B}ce"));
        for hidden in ['\u{3164}', '\u{115F}', '\u{1160}', '\u{FFA0}'] {
            assert!(hidden.is_alphabetic() && !plain_name(&format!("Alice{hidden}")));
        }
        assert!(!plain_name("Alice (a1a1a1...a1a1)"));
        assert!(!plain_name("Alice a1a1a1\u{2026}a1a1"));
        assert!(!plain_name("Alice\u{00A0}\u{00A0}\u{00A0}"));
        assert!(!plain_name("Alice    x"));
        assert!(plain_name("Anne-Marie O\u{2019}Neil & Co 2"));
        assert!(plain_name("\u{0905}\u{0928}\u{092E}\u{094B}\u{0932}"));
        assert!(plain_name("José"));
    }
}
