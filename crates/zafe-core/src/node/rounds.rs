use super::*;
use crate::{
    log_cache::Retired,
    session::{Held, RoundCommitments},
    vault::Round,
};

pub(crate) fn hedge_context(vault: &MailboxId, head: &[u8; 32]) -> Vec<u8> {
    [vault.as_slice(), head.as_slice()].concat()
}

pub(crate) fn round_commitments(
    state: &VaultState,
    members: &[crate::vault::RoundMember],
    spends: usize,
) -> Result<(BTreeSet<Identifier>, RoundCommitments), NodeError> {
    let mut signers = BTreeSet::new();
    let mut per_spend: RoundCommitments = vec![BTreeMap::new(); spends];
    for (pk, commitments) in members {
        let id = frost_id_of(&state.descriptor, pk)?;
        if commitments.len() != spends {
            return Err(NodeError::Protocol(
                "an approval in the round doesn't cover every spend".into(),
            ));
        }
        for (j, c) in commitments.iter().enumerate() {
            per_spend[j].insert(id, SigningCommitments::deserialize(c).map_err(proto)?);
        }
        signers.insert(id);
    }
    Ok((signers, per_spend))
}

pub(crate) fn round_request(
    state: &VaultState,
    p: &ProposalState,
    round: &Round,
    sighash: &[u8; 32],
) -> Result<SigningRequest, NodeError> {
    let (signers, per_spend) =
        round_commitments(state, &round.members, usize::from(p.signing_spends))?;
    Ok(SigningRequest {
        proposal: p.id,
        pczt_hash: p.pczt_hash,
        signers,
        packages: per_spend
            .into_iter()
            .map(|c| crate::signing::signing_package(c, sighash))
            .collect(),
    })
}

fn request_round<'a>(
    state: &VaultState,
    p: &'a ProposalState,
    request: &SigningRequest,
) -> Option<&'a Round> {
    p.rounds.iter().find(|r| {
        r.members.len() == request.signers.len()
            && round_commitments(state, &r.members, request.packages.len()).is_ok_and(
                |(signers, per_spend)| {
                    signers == request.signers
                        && request
                            .packages
                            .iter()
                            .zip(&per_spend)
                            .all(|(package, want)| package.signing_commitments() == want)
                },
            )
    })
}

fn still_approves(state: &VaultState, p: &ProposalState, round: &Round) -> bool {
    !round.seat_moved
        && round
            .members
            .iter()
            .all(|(pk, _)| state.descriptor.member(pk).is_some() && p.approvals.contains_key(pk))
}

pub(crate) fn check_request_canonical(
    state: &VaultState,
    request: &SigningRequest,
    me: &[u8; 32],
) -> Result<(), NodeError> {
    let refuse = || {
        NodeError::NotReady("the signing request isn't a signing round from the vault log".into())
    };
    let p = state
        .proposals
        .get(&request.proposal)
        .filter(|p| p.pczt_hash == request.pczt_hash)
        .ok_or_else(refuse)?;
    if p.status != ProposalStatus::Approved {
        return Err(NodeError::NotReady(format!("proposal is {:?}", p.status)));
    }
    let round = request_round(state, p, request).ok_or_else(refuse)?;
    if !round.holds(me) || !round.sealed(state.descriptor.threshold) {
        return Err(refuse());
    }
    if !still_approves(state, p, round) {
        return Err(NodeError::NotReady(
            "a signer of this round no longer approves".into(),
        ));
    }
    Ok(())
}

pub fn request_is_live(state: &VaultState, request: &SigningRequest) -> bool {
    state
        .proposals
        .get(&request.proposal)
        .filter(|p| p.pczt_hash == request.pczt_hash && p.status == ProposalStatus::Approved)
        .and_then(|p| {
            request_round(state, p, request)
                .filter(|r| r.sealed(state.descriptor.threshold) && still_approves(state, p, r))
        })
        .is_some()
}

fn holds_round_nonce(
    p: &ProposalState,
    round: &Round,
    me: &[u8; 32],
    store: &impl NonceStore,
) -> Option<Held> {
    let held = store.held(&p.id, &p.pczt_hash)?;
    let logged = round.commitments_of(me)?;
    let same = held.commitments.len() == logged.len()
        && held
            .commitments
            .iter()
            .zip(logged)
            .all(|(h, l)| h.serialize().is_ok_and(|h| h == *l));
    same.then_some(held)
}

fn round_pin(state: &VaultState, p: &ProposalState, round: &Round) -> Option<[u8; 32]> {
    let request = round_request(state, p, round, &p.expected_txid?).ok()?;
    crate::session::packages_hash(&request.packages).ok()
}

pub fn approval_stale(
    state: &VaultState,
    p: &ProposalState,
    me: &[u8; 32],
    store: &impl NonceStore,
) -> bool {
    let Some(round) = p.current_round(me) else {
        return false;
    };
    let Some(held) = holds_round_nonce(p, round, me, store) else {
        return false;
    };
    round.dead
        || held.pin.is_some_and(|pin| {
            !round.sealed(state.descriptor.threshold) || round_pin(state, p, round) != Some(pin)
        })
}

pub fn auto_approval_allowed(state: &VaultState, p: &ProposalState, me: &[u8; 32]) -> bool {
    p.next_approval_counts(me, state.descriptor.threshold)
}

pub fn approval_unlogged(p: &ProposalState, me: &[u8; 32], store: &impl NonceStore) -> bool {
    let Some(logged) = p.approvals.get(me).filter(|c| !c.is_empty()) else {
        return false;
    };
    store.held(&p.id, &p.pczt_hash).is_some_and(|held| {
        held.commitments.len() != logged.len()
            || held
                .commitments
                .iter()
                .zip(logged)
                .any(|(h, l)| h.serialize().ok().as_ref() != Some(l))
    })
}

pub fn approval_lost(
    state: &VaultState,
    p: &ProposalState,
    me: &[u8; 32],
    store: &impl NonceStore,
) -> bool {
    let Some(round) = p.current_round(me) else {
        return false;
    };
    let Some(logged) = round.commitments_of(me) else {
        return false;
    };
    (round.dead || round.sealed(state.descriptor.threshold))
        && !store.contains(&p.id, &p.pczt_hash)
        && store.lost_unreleased(&p.id, &p.pczt_hash, logged)
}

pub fn commitments_wanted(
    state: &VaultState,
    p: &ProposalState,
    me: &[u8; 32],
    store: &impl NonceStore,
) -> bool {
    let one_tap_only = p.shares.contains_key(me)
        && p.approvals.get(me).is_some_and(Vec::is_empty)
        && p.ready_group.is_none();
    if !one_tap_only || !p.next_approval_counts(me, state.descriptor.threshold) {
        return false;
    }
    let held_for_a_round = store.held(&p.id, &p.pczt_hash).is_some_and(|held| {
        held.commitments
            .iter()
            .map(|c| c.serialize().ok())
            .collect::<Option<Vec<_>>>()
            .is_none_or(|c| p.round_of(me, &c).is_some())
    });
    let t = usize::from(state.descriptor.threshold);
    !held_for_a_round
        && p.rounds
            .iter()
            .find(|r| r.members.len() < t && !r.holds(me))
            .is_some_and(|r| !r.dead && !r.members.is_empty() && still_approves(state, p, r))
}

pub fn can_approve_again(
    state: &VaultState,
    p: &ProposalState,
    me: &[u8; 32],
    store: &impl NonceStore,
) -> bool {
    let threshold = state.descriptor.threshold;
    p.status == ProposalStatus::Approved
        && p.current_round(me)
            .is_some_and(|r| r.sealed(threshold) && holds_round_nonce(p, r, me, store).is_some())
        && p.round_to_seal(me, threshold).is_some()
}

pub(crate) fn holds_current_round_nonce(
    p: &ProposalState,
    me: &[u8; 32],
    store: &impl NonceStore,
) -> bool {
    p.current_round(me)
        .is_some_and(|round| holds_round_nonce(p, round, me, store).is_some())
}

pub async fn refresh_dead_rounds<P: Parameters, R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    network: &P,
    view: &ChainView,
    store: &mut impl NonceStore,
    pool: &mut impl PoolStore,
    rng: &mut R,
) -> Result<Vec<ProposalId>, NodeError> {
    retire_nonces(relay, &material.descriptor.vault_id, store)?;
    let my_pk = me.public().sig_pk;
    if !refresh_due(relay, material, &my_pk, view.tip, store)? {
        return Ok(Vec::new());
    }
    let (mut chain, mut state) = load_state(relay, me, material).await?;
    let due = to_refresh(&state, &my_pk, view.tip, store);
    let mut refreshed = Vec::new();
    for id in due {
        let again = approval_stale(&state, &state.proposals[&id], &my_pk, store);
        match Box::pin(approve_loaded(
            relay,
            me,
            material,
            network,
            view,
            id,
            store,
            pool,
            rng,
            &mut chain,
            &mut state,
            Laps::new(),
            if again { Intent::Again } else { Intent::Auto },
        ))
        .await
        {
            Ok(_) => refreshed.push(id),
            Err(e) => tracing::warn!("approving {} again: {e}", hex::encode(id)),
        }
    }
    Ok(refreshed)
}

fn to_refresh(
    state: &VaultState,
    me: &[u8; 32],
    tip: u32,
    store: &impl NonceStore,
) -> Vec<ProposalId> {
    state
        .proposals
        .values()
        .filter(|p| {
            matches!(p.status, ProposalStatus::Open | ProposalStatus::Approved)
                && !(p.expiry_height > 0 && tip >= p.expiry_height)
                && auto_approval_allowed(state, p, me)
                && (approval_stale(state, p, me, store)
                    || approval_unlogged(p, me, store)
                    || approval_lost(state, p, me, store)
                    || commitments_wanted(state, p, me, store))
        })
        .map(|p| p.id)
        .collect()
}

pub fn refresh_due(
    relay: &RelayClient,
    material: &VaultMaterial,
    me: &[u8; 32],
    tip: u32,
    store: &impl NonceStore,
) -> Result<bool, NodeError> {
    Ok(match state_from_copy(relay, material)? {
        Some((copy, _)) => !to_refresh(&copy, me, tip, store).is_empty(),
        None => true,
    })
}

pub(crate) fn save_copy(relay: &RelayClient, chain: &Chain) -> Result<(), NodeError> {
    if let Some(cache) = relay.log_cache() {
        cache.write(&chain.mailbox(), chain.entries())?;
    }
    Ok(())
}

pub(crate) fn keep_copy(relay: &RelayClient, chain: &Chain) {
    if let Err(e) = save_copy(relay, chain) {
        eprintln!("log copy: {e}");
    }
}

pub(crate) fn retire_nonces(
    relay: &RelayClient,
    vault: &MailboxId,
    store: &mut impl NonceStore,
) -> Result<(), NodeError> {
    let Some(cache) = relay.log_cache() else {
        return Ok(());
    };
    let retired = cache.retired(vault)?;
    if retired.nonces.is_empty() {
        return Ok(());
    }
    let mut gone = BTreeSet::new();
    for (proposal, pczt_hash) in &retired.nonces {
        store.discard(proposal, pczt_hash);
        if !store.contains(proposal, pczt_hash) {
            gone.insert((*proposal, *pczt_hash));
        }
    }
    cache.update_retired(vault, |r| r.nonces.retain(|n| !gone.contains(n)))?;
    Ok(())
}

pub(crate) fn retire_pool(
    relay: &RelayClient,
    vault: &MailboxId,
    pool: &mut impl PoolStore,
) -> Result<bool, NodeError> {
    let Some(cache) = relay.log_cache() else {
        return Ok(false);
    };
    let retired = cache.retired(vault)?;
    if !retired.pool_commitments.is_empty() {
        for c in &retired.pool_commitments {
            pool.forget(c);
        }
        cache.update_retired(vault, |r| {
            r.pool_commitments
                .retain(|c| !retired.pool_commitments.contains(c));
        })?;
    }
    Ok(retired.pool_reset)
}

pub(crate) fn pool_reset_logged(relay: &RelayClient, vault: &MailboxId) -> Result<(), NodeError> {
    if let Some(cache) = relay.log_cache() {
        cache.update_retired(vault, |r| r.pool_reset = false)?;
    }
    Ok(())
}

fn round_kept(
    id: &ProposalId,
    me: &[u8; 32],
    ours: Option<&VaultState>,
    theirs: &VaultState,
) -> bool {
    let threshold = theirs.descriptor.threshold;
    ours.and_then(|s| s.proposals.get(id))
        .and_then(|p| p.current_round(me))
        .is_some_and(|mine| {
            mine.sealed(threshold)
                && theirs.proposals.get(id).is_some_and(|q| {
                    q.current_round(me)
                        .is_some_and(|r| r.members == mine.members && r.sealed(threshold))
                })
        })
}

pub(crate) fn dropped_record(
    dropped: &[LogEntry],
    key: &LogKey,
    me: &[u8; 32],
    ours: Option<&VaultState>,
    theirs: &VaultState,
) -> Retired {
    let mut retired = Retired::default();
    let mut unreadable = false;
    for entry in dropped {
        let event = entry
            .decrypt(key)
            .ok()
            .and_then(|bytes| VaultEvent::from_bytes_versioned(&bytes).ok());
        match event {
            Some((
                VaultEvent::Vote {
                    proposal,
                    pczt_hash,
                    ..
                },
                _,
            )) => {
                if !round_kept(&proposal, me, ours, theirs) {
                    retired.nonces.insert((proposal, pczt_hash));
                }
            }
            Some((VaultEvent::Proposal { id, pczt_hash, .. }, _)) => {
                retired.nonces.insert((id, pczt_hash));
                retired.pool_reset = true;
                let assigned = ours
                    .and_then(|s| s.proposals.get(&id))
                    .and_then(|p| p.preprocessed.as_ref());
                for group in assigned.map(|pre| &pre.commitments).into_iter().flatten() {
                    for per_member in group {
                        retired.pool_commitments.extend(per_member.iter().cloned());
                    }
                }
            }
            Some((VaultEvent::Commitments { .. }, _)) => retired.pool_reset = true,
            Some(_) => {}
            None => unreadable = true,
        }
    }
    if unreadable {
        retired.pool_reset = true;
        let known = ours.map(|s| s.proposals.values()).into_iter().flatten();
        for p in known.chain(theirs.proposals.values()) {
            retired.nonces.insert((p.id, p.pczt_hash));
        }
    }
    retired
}

pub(crate) fn replace_copy(
    cache: &crate::log_cache::LogCache,
    vault: &MailboxId,
    retired: &Retired,
    entries: &[LogEntry],
) -> Result<(), NodeError> {
    cache.update_retired(vault, |r| r.merge(retired))?;
    cache.replace(vault, entries)?;
    Ok(())
}
