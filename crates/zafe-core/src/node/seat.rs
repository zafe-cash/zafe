use super::*;
use crate::seat_guard::{Seat, SeatElsewhere, SeatGuard};

pub struct Loaded {
    pub chain: Chain,
    pub state: VaultState,
    pub seat: Seat,
}

fn guard(relay: &RelayClient, vault: &MailboxId) -> Option<SeatGuard> {
    relay.log_cache().map(|cache| SeatGuard::of(cache, vault))
}

fn journal_error(e: std::io::Error) -> NodeError {
    NodeError::SeatUnchecked(e.to_string())
}

fn journal_write_error(e: std::io::Error) -> NodeError {
    NodeError::SeatJournalFull(e.to_string())
}

pub fn seat(relay: &RelayClient, vault: &MailboxId) -> Seat {
    guard(relay, vault).map_or(Seat::Here, |g| g.status())
}

pub fn seat_in(cache: &crate::log_cache::LogCache, vault: &MailboxId) -> Seat {
    SeatGuard::of(cache, vault).status()
}

fn refuse(seat: Seat) -> Result<(), NodeError> {
    match seat {
        Seat::Here => Ok(()),
        Seat::Elsewhere(SeatElsewhere { index, at }) => Err(NodeError::SeatElsewhere { index, at }),
        Seat::Unreadable(why) => Err(NodeError::SeatUnchecked(why)),
    }
}

pub(crate) fn observe_seat(
    relay: &RelayClient,
    me: &Identity,
    chain: &Chain,
) -> Result<Seat, NodeError> {
    match guard(relay, &chain.mailbox()) {
        Some(g) => g.observe(chain, &me.public().sig_pk).map_err(journal_error),
        None => Ok(Seat::Here),
    }
}

pub(crate) fn journal_own(
    relay: &RelayClient,
    me: &Identity,
    chain: &Chain,
    entry: &LogEntry,
) -> Result<(), NodeError> {
    let Some(g) = guard(relay, &entry.header.mailbox) else {
        return Ok(());
    };
    if g.seeded() {
        refuse(
            g.observe(chain, &me.public().sig_pk)
                .map_err(journal_error)?,
        )?;
    }
    refuse(g.status())?;
    g.journal(entry).map_err(journal_write_error)
}

pub(crate) fn seat_here(relay: &RelayClient, vault: &MailboxId) -> Result<(), NodeError> {
    refuse(seat(relay, vault))
}

pub fn park_nonces(store: &mut impl NonceStore) -> Result<usize, NodeError> {
    store.discard_every().map_err(proto)
}

pub fn park_pool(pool: &mut impl PoolStore) -> Result<usize, NodeError> {
    pool.forget_every().map_err(proto)
}

pub(crate) fn seat_here_or_park_nonces(
    relay: &RelayClient,
    vault: &MailboxId,
    store: &mut impl NonceStore,
) -> Result<(), NodeError> {
    let seat = seat(relay, vault);
    if matches!(seat, Seat::Elsewhere(_)) {
        if let Err(e) = park_nonces(store) {
            tracing::warn!("seat elsewhere, nonces not discarded yet: {e}");
        }
    }
    refuse(seat)
}

pub(crate) fn seat_here_or_park_pool(
    relay: &RelayClient,
    vault: &MailboxId,
    pool: &mut impl PoolStore,
) -> Result<(), NodeError> {
    let seat = seat(relay, vault);
    if matches!(seat, Seat::Elsewhere(_)) {
        if let Err(e) = park_pool(pool) {
            tracing::warn!("seat elsewhere, pool not discarded yet: {e}");
        }
    }
    refuse(seat)
}

pub async fn load_vault(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<Loaded, NodeError> {
    let (chain, state) = load_state(relay, me, material).await?;
    let seat = seat(relay, &material.descriptor.vault_id);
    Ok(Loaded { chain, state, seat })
}

pub async fn use_this_device(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    store: &mut impl NonceStore,
    pool: &mut impl PoolStore,
) -> Result<Seat, NodeError> {
    let vault = material.descriptor.vault_id;
    let Some(g) = guard(relay, &vault) else {
        return Err(NodeError::Protocol(
            "this device keeps no copy of the vault log".into(),
        ));
    };
    let unreadable = match g.status() {
        Seat::Here => return Ok(Seat::Here),
        Seat::Unreadable(_) => true,
        Seat::Elsewhere(_) => false,
    };
    park_nonces(store)?;
    park_pool(pool)?;
    if let Some(cache) = relay.log_cache() {
        cache.update_retired(&vault, |r| r.pool_reset = true)?;
    }
    match unreadable {
        true => g.forget(),
        false => g.restart(),
    }
    .map_err(journal_error)?;
    Ok(load_vault(relay, me, material).await?.seat)
}

pub fn restart_seat_guard(
    cache: &crate::log_cache::LogCache,
    vault: &MailboxId,
) -> Result<(), NodeError> {
    SeatGuard::of(cache, vault).restart().map_err(journal_error)
}

pub fn forget_seat_guard(
    cache: &crate::log_cache::LogCache,
    vault: &MailboxId,
) -> Result<(), NodeError> {
    SeatGuard::of(cache, vault).forget().map_err(journal_error)
}
