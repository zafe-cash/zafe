use zafe_core::node::{self, Reseeded};

use super::{
    error::ZafeError,
    vault::{identity, material, runtime, vault_relay},
    vault_ops::VaultSource,
};

pub fn restore_relay(seeds: Vec<u8>, material: Vec<u8>) -> Result<u32, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let relay = vault_relay(&m);
    let out = runtime().block_on(node::reseed_relay(&relay, &me, m.ids(), &m.log_key()))?;
    Ok(match out {
        Reseeded::Restored { entries } => u32::try_from(entries).unwrap_or(u32::MAX),
        Reseeded::CaughtUp { appended } => u32::try_from(appended).unwrap_or(u32::MAX),
        Reseeded::Current => 0,
    })
}

pub fn reload_history(source: VaultSource) -> Result<(), ZafeError> {
    source.viewing()?.reload_history()
}

pub fn follow_relay(seeds: Vec<u8>, material: Vec<u8>) -> Result<u32, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let relay = vault_relay(&m);
    let out = runtime().block_on(node::follow_relay(&relay, &me, m.ids(), &m.log_key()))?;
    Ok(u32::try_from(out.dropped).unwrap_or(u32::MAX))
}
