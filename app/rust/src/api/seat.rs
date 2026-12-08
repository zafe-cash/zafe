use zafe_core::{log_cache::LogCache, node, seat_guard::Seat};

use super::{
    error::{ZafeError, ZafeErrorKind},
    proposals::stores,
    vault::{identity, material, runtime, vault_relay},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SeatState {
    Here,
    Elsewhere,
    Unchecked,
}

pub struct SeatInfo {
    pub state: SeatState,
    pub entry_index: u64,
    pub at: u64,
    pub reason: String,
}

pub(crate) fn seat_info(seat: Seat) -> SeatInfo {
    match seat {
        Seat::Here => SeatInfo {
            state: SeatState::Here,
            entry_index: 0,
            at: 0,
            reason: String::new(),
        },
        Seat::Elsewhere(e) => SeatInfo {
            state: SeatState::Elsewhere,
            entry_index: e.index,
            at: e.at,
            reason: String::new(),
        },
        Seat::Unreadable(why) => SeatInfo {
            state: SeatState::Unchecked,
            entry_index: 0,
            at: 0,
            reason: why,
        },
    }
}

fn cache() -> Result<LogCache, ZafeError> {
    zafe_core::log_cache::configured().ok_or_else(|| {
        ZafeError::new(
            ZafeErrorKind::Other,
            "the log copy is not set up (init_log_cache was not called)",
        )
    })
}

pub(crate) fn vault_id(hex_id: &str) -> Result<[u8; 16], ZafeError> {
    hex::decode(hex_id)
        .ok()
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("bad vault id"))
}

pub(crate) fn seat_of(vault: &[u8; 16]) -> Result<Seat, ZafeError> {
    Ok(node::seat_in(&cache()?, vault))
}

pub(crate) fn here_or_refuse(vault: &[u8; 16]) -> Result<(), ZafeError> {
    match seat_of(vault)? {
        Seat::Here => Ok(()),
        Seat::Elsewhere(e) => Err(node::NodeError::SeatElsewhere {
            index: e.index,
            at: e.at,
        }
        .into()),
        Seat::Unreadable(why) => Err(node::NodeError::SeatUnchecked(why).into()),
    }
}

pub fn seat_status(vault_id: String) -> Result<SeatInfo, ZafeError> {
    Ok(seat_info(seat_of(&self::vault_id(&vault_id)?)?))
}

pub fn use_this_device(
    relay_url: String,
    state_dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
) -> Result<SeatInfo, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let (mut nonces, mut pool) = stores(&state_dir, &seeds, &m)?;
    let relay = vault_relay(&relay_url, &m);
    let seat = runtime().block_on(node::use_this_device(
        &relay,
        &me,
        &m,
        &mut nonces,
        &mut pool,
    ))?;
    Ok(seat_info(seat))
}

pub fn restart_seat_guard(vault_id: String) -> Result<(), ZafeError> {
    node::restart_seat_guard(&cache()?, &self::vault_id(&vault_id)?)?;
    Ok(())
}

pub fn forget_seat_guard(vault_id: String) -> Result<(), ZafeError> {
    node::forget_seat_guard(&cache()?, &self::vault_id(&vault_id)?)?;
    Ok(())
}
