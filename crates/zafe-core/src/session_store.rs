use std::{
    collections::{BTreeMap, BTreeSet},
    sync::{Arc, Mutex, MutexGuard},
};

use reddsa::frost::redpallas::round1::SigningNonces;

use crate::{
    anchor::{OsSleepClock, SleepClock},
    nonce_store::{FileNonceStore, FilePoolStore},
    session::{Held, NonceStore, PoolStore, ProposalId, SessionError},
};

const SCOPE_KEY: &str = "Zafe session nonce scope v1";

pub const SLEEP_TOLERANCE_NANOS: u64 = 1_000_000_000;

type ScopeKey = ([u8; 16], [u8; 32]);

type Key = (ProposalId, [u8; 32]);

struct Interactive {
    nonces: Vec<SigningNonces>,
    pin: Option<[u8; 32]>,
}

#[derive(Default)]
struct Scope {
    interactive: BTreeMap<Key, Interactive>,
    pool: BTreeMap<Vec<u8>, SigningNonces>,
    taken: BTreeSet<Key>,
    destroyed_at: Option<u64>,
}

impl Scope {
    fn lose_nonces(&mut self) {
        self.interactive.clear();
        self.pool.clear();
        self.destroyed_at = None;
    }
}

struct Inner {
    sealed: bool,
    epoch: u64,
    slept: Option<u64>,
    scopes: BTreeMap<ScopeKey, Scope>,
}

impl Inner {
    fn lose_nonces(&mut self) {
        self.scopes.values_mut().for_each(Scope::lose_nonces);
    }

    fn scope(&mut self, key: &ScopeKey) -> &mut Scope {
        self.scopes.entry(*key).or_default()
    }
}

pub struct SessionStore {
    inner: Mutex<Inner>,
    clock: Arc<dyn SleepClock>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct Began {
    epoch: u64,
    slept: Option<u64>,
}

pub struct SessionNonces {
    store: Arc<SessionStore>,
    scope: ScopeKey,
    began: Began,
    replies: FileNonceStore,
}

pub struct SessionPool {
    store: Arc<SessionStore>,
    scope: ScopeKey,
    began: Began,
    votes: FilePoolStore,
}

fn moved(then: Option<u64>, now: Option<u64>) -> bool {
    match (then, now) {
        (Some(then), Some(now)) => then.abs_diff(now) > SLEEP_TOLERANCE_NANOS,
        _ => true,
    }
}

fn wiped() -> SessionError {
    SessionError::Storage("the signing nonces were wiped for sleep: try again".into())
}

impl SessionStore {
    pub fn new(clock: Arc<dyn SleepClock>) -> Arc<Self> {
        let slept = clock.slept_nanos();
        Arc::new(Self {
            inner: Mutex::new(Inner {
                sealed: false,
                epoch: 0,
                slept,
                scopes: BTreeMap::new(),
            }),
            clock,
        })
    }

    pub fn on_this_computer() -> Arc<Self> {
        Self::new(Arc::new(OsSleepClock))
    }

    fn settled(&self) -> MutexGuard<'_, Inner> {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let now = self.clock.slept_nanos();
        if moved(inner.slept, now) {
            inner.lose_nonces();
            inner.slept = now;
        }
        inner
    }

    pub fn wipe(&self) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.sealed = true;
        inner.epoch += 1;
        inner.lose_nonces();
    }

    pub fn unseal_after_wake(&self) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.lose_nonces();
        inner.epoch += 1;
        inner.slept = self.clock.slept_nanos();
        inner.sealed = false;
    }

    pub fn scope(
        self: &Arc<Self>,
        vault_id: [u8; 16],
        identity_seeds: &[u8],
        replies: FileNonceStore,
        votes: FilePoolStore,
    ) -> (SessionNonces, SessionPool) {
        let mut hasher = blake3::Hasher::new_derive_key(SCOPE_KEY);
        hasher.update(&(identity_seeds.len() as u64).to_le_bytes());
        hasher.update(identity_seeds);
        hasher.update(&vault_id);
        let scope = (vault_id, *hasher.finalize().as_bytes());
        let began = {
            let mut inner = self.settled();
            inner.scope(&scope);
            Began {
                epoch: inner.epoch,
                slept: inner.slept,
            }
        };
        (
            SessionNonces {
                store: self.clone(),
                scope,
                began,
                replies,
            },
            SessionPool {
                store: self.clone(),
                scope,
                began,
                votes,
            },
        )
    }

    fn current(&self, began: Began) -> Result<MutexGuard<'_, Inner>, SessionError> {
        let inner = self.settled();
        let fresh = !inner.sealed
            && inner.slept.is_some()
            && Began {
                epoch: inner.epoch,
                slept: inner.slept,
            } == began;
        if fresh {
            Ok(inner)
        } else {
            Err(wiped())
        }
    }

    fn read<R>(&self, scope: &ScopeKey, f: impl FnOnce(&Scope) -> R) -> R {
        let mut inner = self.settled();
        f(inner.scope(scope))
    }
}

impl NonceStore for SessionNonces {
    fn contains(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        self.store.read(&self.scope, |scope| {
            scope.interactive.contains_key(&(*proposal, *pczt_hash))
        })
    }

    fn held(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Held> {
        self.store.read(&self.scope, |scope| {
            scope
                .interactive
                .get(&(*proposal, *pczt_hash))
                .map(|stored| Held {
                    commitments: stored.nonces.iter().map(|n| *n.commitments()).collect(),
                    pin: stored.pin,
                })
        })
    }

    fn put(
        &mut self,
        proposal: ProposalId,
        pczt_hash: [u8; 32],
        nonces: Vec<SigningNonces>,
        pin: Option<[u8; 32]>,
    ) -> Result<(), SessionError> {
        drop(self.store.current(self.began)?);
        self.replies.marks().made(&proposal, &pczt_hash, &nonces)?;
        let mut inner = self.store.current(self.began)?;
        inner
            .scope(&self.scope)
            .interactive
            .insert((proposal, pczt_hash), Interactive { nonces, pin });
        Ok(())
    }

    fn take(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<SigningNonces>> {
        let key = (*proposal, *pczt_hash);
        let nonces = {
            let mut inner = self.store.current(self.began).ok()?;
            let scope = inner.scope(&self.scope);
            let stored = scope.interactive.remove(&key)?;
            scope.taken.insert(key);
            stored.nonces
        };
        self.replies
            .marks()
            .released(proposal, pczt_hash, &nonces)
            .ok()?;
        drop(self.store.current(self.began).ok()?);
        Some(nonces)
    }

    fn discard(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        let mut inner = self.store.settled();
        inner
            .scope(&self.scope)
            .interactive
            .remove(&(*proposal, *pczt_hash))
            .is_some()
    }

    fn claimed(&self, proposal: &ProposalId, pczt_hash: &[u8; 32], log_index: u64) -> bool {
        let mut inner = self.store.settled();
        let sealed = inner.sealed;
        let scope = inner.scope(&self.scope);
        sealed
            || scope.taken.contains(&(*proposal, *pczt_hash))
            || scope.destroyed_at.is_none_or(|at| log_index < at)
    }

    fn discard_every(&mut self) -> Result<usize, SessionError> {
        let mut inner = self.store.settled();
        let scope = inner.scope(&self.scope);
        let held = scope.interactive.len();
        scope.interactive.clear();
        Ok(held)
    }

    fn settle_destroyed(&mut self, log_len: u64) {
        let mut inner = self.store.settled();
        if inner.sealed {
            return;
        }
        let scope = inner.scope(&self.scope);
        if scope.destroyed_at.is_none() {
            scope.destroyed_at = Some(log_len);
        }
    }

    fn lost_unreleased(
        &self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        commitments: &[Vec<u8>],
    ) -> bool {
        self.replies
            .marks()
            .lost_unreleased(proposal, pczt_hash, commitments)
    }

    fn keep_reply(&mut self, request_hash: &[u8; 32], reply: &[u8]) -> Result<(), SessionError> {
        self.replies.keep_reply(request_hash, reply)
    }

    fn kept_reply(&self, request_hash: &[u8; 32]) -> Option<Vec<u8>> {
        self.replies.kept_reply(request_hash)
    }

    fn drop_reply(&mut self, request_hash: &[u8; 32]) {
        self.replies.drop_reply(request_hash);
    }

    fn kept_replies(&self) -> Vec<Vec<u8>> {
        self.replies.kept_replies()
    }
}

impl PoolStore for SessionPool {
    fn put_batch(&mut self, batch: Vec<(Vec<u8>, SigningNonces)>) -> Result<(), SessionError> {
        let mut inner = self.store.current(self.began)?;
        inner.scope(&self.scope).pool.extend(batch);
        Ok(())
    }

    fn contains(&self, commitment: &[u8]) -> bool {
        self.store
            .read(&self.scope, |scope| scope.pool.contains_key(commitment))
    }

    fn contains_all(&self, commitments: &[&[u8]]) -> bool {
        self.store.read(&self.scope, |scope| {
            commitments.iter().all(|c| scope.pool.contains_key(*c))
        })
    }

    fn take_batch(
        &mut self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        commitments: &[Vec<u8>],
    ) -> Option<Vec<SigningNonces>> {
        let distinct: BTreeSet<&Vec<u8>> = commitments.iter().collect();
        if distinct.len() != commitments.len() {
            return None;
        }
        let mut inner = self.store.current(self.began).ok()?;
        let scope = inner.scope(&self.scope);
        if !commitments.iter().all(|c| scope.pool.contains_key(c)) {
            return None;
        }
        scope.taken.insert((*proposal, *pczt_hash));
        commitments.iter().map(|c| scope.pool.remove(c)).collect()
    }

    fn forget(&mut self, commitment: &[u8]) {
        let mut inner = self.store.settled();
        inner.scope(&self.scope).pool.remove(commitment);
    }

    fn forget_every(&mut self) -> Result<usize, SessionError> {
        let mut inner = self.store.settled();
        let scope = inner.scope(&self.scope);
        let held = scope.pool.len();
        scope.pool.clear();
        Ok(held)
    }

    fn reset_needed(&self, unassigned: &[Vec<u8>]) -> bool {
        self.store.read(&self.scope, |scope| {
            unassigned.iter().any(|c| !scope.pool.contains_key(c))
        })
    }

    fn keep_vote(
        &mut self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        event: &[u8],
    ) -> Result<(), SessionError> {
        self.votes.keep_vote(proposal, pczt_hash, event)
    }

    fn kept_vote(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<u8>> {
        self.votes.kept_vote(proposal, pczt_hash)
    }

    fn drop_vote(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) {
        self.votes.drop_vote(proposal, pczt_hash);
    }
}
