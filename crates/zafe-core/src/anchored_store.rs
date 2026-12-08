use std::{
    collections::{BTreeMap, BTreeSet},
    fs, io,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex, MutexGuard,
    },
};

use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    XChaCha20Poly1305, XNonce,
};
use rand::RngCore;
use reddsa::frost::redpallas::round1::SigningNonces;
use serde::{Deserialize, Serialize};
use zafe_proto::version::{self, Format, UnsupportedVersion};
use zeroize::{Zeroize, Zeroizing};

use crate::{
    anchor::{AnchorError, Counter, WrappedSecret},
    nonce_store::{FileNonceStore, FilePoolStore},
    session::{Held, NonceStore, PoolStore, ProposalId, SessionError},
    state_dir,
};

const STORE_KEY: &str = "Zafe anchored nonce store key v1";
const SCOPE_KEY: &str = "Zafe anchored nonce scope key v1";
const STORE_AAD: &[u8] = b"Zafe anchored nonce store";
const SCOPE_AAD: &[u8] = b"Zafe anchored nonce scope";
const HEADER: usize = 8 + 32;
const SEAL_NONCE: usize = 24;
const TRIES: usize = 3;

type Header<'a> = (u64, [u8; 32], &'a [u8]);

static STEP: Mutex<()> = Mutex::new(());

#[derive(Serialize, Deserialize, Default)]
#[serde(transparent)]
struct Secret(Vec<u8>);

impl Drop for Secret {
    fn drop(&mut self) {
        self.0.zeroize();
    }
}

#[derive(Serialize, Deserialize)]
struct Interactive {
    nonces: Vec<Secret>,
    pin: Option<[u8; 32]>,
}

#[derive(Serialize, Deserialize, Default)]
struct Scope {
    interactive: BTreeMap<(ProposalId, [u8; 32]), Interactive>,
    pool: BTreeMap<Vec<u8>, Secret>,
    taken: BTreeSet<(ProposalId, [u8; 32])>,
    destroyed_at: Option<u64>,
}

#[derive(Serialize, Deserialize, Default)]
struct Contents {
    destroyed: bool,
    dropped: BTreeSet<[u8; 16]>,
    scopes: BTreeMap<[u8; 16], Vec<u8>>,
}

impl Contents {
    fn lost(&self, vault: &[u8; 16]) -> bool {
        self.destroyed || self.dropped.contains(vault)
    }
}

struct Opened {
    g: u64,
    install_id: [u8; 32],
    contents: Contents,
}

pub struct AnchoredStore {
    path: PathBuf,
    counter: Arc<dyn Counter>,
    secret: Arc<dyn WrappedSecret>,
    unwrapped: Mutex<Option<Zeroizing<[u8; 32]>>>,
    gone: AtomicBool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AnchoredStatus {
    pub generation: u64,
    pub fail_closed: bool,
    pub lost_vaults: Vec<[u8; 16]>,
}

#[derive(Clone)]
struct ScopeId {
    vault: [u8; 16],
    seeds: Arc<Zeroizing<Vec<u8>>>,
}

pub struct AnchoredNonces {
    store: Arc<AnchoredStore>,
    scope: ScopeId,
    replies: FileNonceStore,
}

pub struct AnchoredPool {
    store: Arc<AnchoredStore>,
    scope: ScopeId,
    votes: FilePoolStore,
}

fn storage(e: impl std::fmt::Display) -> SessionError {
    SessionError::Storage(e.to_string())
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn seal(key: &[u8; 32], aad: &[u8], plain: &[u8]) -> Vec<u8> {
    let mut nonce = [0u8; SEAL_NONCE];
    rand::rngs::OsRng.fill_bytes(&mut nonce);
    let sealed = XChaCha20Poly1305::new(key.into())
        .encrypt(XNonce::from_slice(&nonce), Payload { msg: plain, aad })
        .expect("encryption of a small buffer can't fail");
    [nonce.as_slice(), &sealed].concat()
}

fn unseal(key: &[u8; 32], aad: &[u8], sealed: &[u8]) -> Option<Zeroizing<Vec<u8>>> {
    let (nonce, body) = sealed.split_at_checked(SEAL_NONCE)?;
    XChaCha20Poly1305::new(key.into())
        .decrypt(XNonce::from_slice(nonce), Payload { msg: body, aad })
        .ok()
        .map(Zeroizing::new)
}

fn store_aad(g: u64, install_id: &[u8; 32], handles: [u32; 2]) -> Vec<u8> {
    [
        STORE_AAD,
        &Format::AnchoredStore.current().to_le_bytes(),
        &g.to_le_bytes(),
        install_id,
        &handles[0].to_be_bytes(),
        &handles[1].to_be_bytes(),
    ]
    .concat()
}

fn scope_aad(vault: &[u8; 16]) -> Vec<u8> {
    [
        SCOPE_AAD,
        &Format::AnchoredStore.current().to_le_bytes(),
        vault.as_slice(),
    ]
    .concat()
}

fn header(bytes: &[u8]) -> Result<Option<Header<'_>>, UnsupportedVersion> {
    let Ok((found, body)) = version::split(Format::AnchoredStore, bytes) else {
        return Ok(None);
    };
    if found > Format::AnchoredStore.current() {
        return Err(UnsupportedVersion {
            format: Format::AnchoredStore,
            found,
            supported: Format::AnchoredStore.current(),
        });
    }
    if found != Format::AnchoredStore.current() || body.len() < HEADER {
        return Ok(None);
    }
    let g = u64::from_le_bytes(body[..8].try_into().expect("8 bytes"));
    let install_id = body[8..HEADER].try_into().expect("32 bytes");
    Ok(Some((g, install_id, &body[HEADER..])))
}

#[cfg(feature = "test-util")]
pub fn image_generation(state_dir: &Path) -> Option<u64> {
    let bytes = fs::read(store_path(state_dir)).ok()?;
    header(&bytes).ok().flatten().map(|(g, _, _)| g)
}

fn store_path(state_dir: &Path) -> PathBuf {
    state_dir
        .join(state_dir::SIGNING)
        .join(state_dir::ANCHORED_STORE)
}

fn decode_nonces(stored: &[Secret]) -> Option<Vec<SigningNonces>> {
    stored
        .iter()
        .map(|n| SigningNonces::deserialize(&n.0).ok())
        .collect()
}

fn encode_nonce(nonces: &SigningNonces) -> Result<Secret, SessionError> {
    nonces
        .serialize()
        .map(Secret)
        .map_err(|e| storage(format!("{e:?}")))
}

impl AnchoredStore {
    pub fn new(
        state_dir: &Path,
        counter: Arc<dyn Counter>,
        secret: Arc<dyn WrappedSecret>,
    ) -> Arc<Self> {
        Arc::new(Self {
            path: store_path(state_dir),
            counter,
            secret,
            unwrapped: Mutex::new(None),
            gone: AtomicBool::new(false),
        })
    }

    pub fn gone(&self) -> bool {
        self.gone.load(Ordering::SeqCst)
    }

    pub fn status(&self) -> Result<AnchoredStatus, SessionError> {
        let _step = lock(&STEP);
        let opened = self.open()?;
        Ok(AnchoredStatus {
            generation: opened.g,
            fail_closed: opened.contents.destroyed,
            lost_vaults: opened.contents.dropped.iter().copied().collect(),
        })
    }

    pub fn scope(
        self: &Arc<Self>,
        vault_id: [u8; 16],
        identity_seeds: &[u8],
        replies: FileNonceStore,
        votes: FilePoolStore,
    ) -> (AnchoredNonces, AnchoredPool) {
        let scope = ScopeId {
            vault: vault_id,
            seeds: Arc::new(Zeroizing::new(identity_seeds.to_vec())),
        };
        (
            AnchoredNonces {
                store: self.clone(),
                scope: scope.clone(),
                replies,
            },
            AnchoredPool {
                store: self.clone(),
                scope,
                votes,
            },
        )
    }

    fn anchor<T>(&self, result: Result<T, AnchorError>) -> Result<T, SessionError> {
        match result {
            Ok(value) => Ok(value),
            Err(AnchorError::Transient(e)) => Err(storage(format!("anchor busy: {e}"))),
            Err(AnchorError::Fatal(e)) => Err(storage(format!("anchor failed: {e}"))),
            Err(AnchorError::Gone(e)) => {
                self.gone.store(true, Ordering::SeqCst);
                *lock(&self.unwrapped) = None;
                match crate::durable::remove(&self.path) {
                    Ok(()) => {}
                    Err(r) if r.kind() == io::ErrorKind::NotFound => {}
                    Err(r) => return Err(storage(format!("anchor gone ({e}); {r}"))),
                }
                Err(storage(format!("anchor gone: {e}")))
            }
        }
    }

    fn secret(&self) -> Result<Zeroizing<[u8; 32]>, SessionError> {
        let mut cached = lock(&self.unwrapped);
        if let Some(secret) = cached.as_ref() {
            return Ok(secret.clone());
        }
        drop(cached);
        let secret = self.anchor(self.secret.unwrap_secret())?;
        cached = lock(&self.unwrapped);
        *cached = Some(secret.clone());
        Ok(secret)
    }

    fn store_key(&self) -> Result<Zeroizing<[u8; 32]>, SessionError> {
        let secret = self.secret()?;
        Ok(Zeroizing::new(blake3::derive_key(STORE_KEY, &*secret)))
    }

    fn scope_key(&self, scope: &ScopeId) -> Result<Zeroizing<[u8; 32]>, SessionError> {
        let secret = self.secret()?;
        let mut hasher = blake3::Hasher::new_derive_key(SCOPE_KEY);
        hasher.update(&*secret);
        hasher.update(&(scope.seeds.len() as u64).to_le_bytes());
        hasher.update(&scope.seeds);
        hasher.update(&scope.vault);
        Ok(Zeroizing::new(*hasher.finalize().as_bytes()))
    }

    fn open(&self) -> Result<Opened, SessionError> {
        let key = self.store_key()?;
        let install_id = self.anchor(self.counter.install_id())?;
        let c = self.anchor(self.counter.read())?;
        let bytes = match fs::read(&self.path) {
            Ok(bytes) => Some(bytes),
            Err(e) if e.kind() == io::ErrorKind::NotFound => None,
            Err(e) => return Err(storage(format!("anchored store: {e}"))),
        };
        if let Some(bytes) = &bytes {
            if let Some((g, stored_id, sealed)) = header(bytes).map_err(storage)? {
                let valid = (g == c && stored_id == install_id)
                    .then(|| {
                        unseal(
                            &key,
                            &store_aad(g, &stored_id, self.counter.handles()),
                            sealed,
                        )
                    })
                    .flatten()
                    .and_then(|plain| postcard::from_bytes::<Contents>(&plain).ok());
                if let Some(contents) = valid {
                    return Ok(Opened {
                        g,
                        install_id,
                        contents,
                    });
                }
            }
        }
        self.destroy(c, install_id)
    }

    fn destroy(&self, c: u64, install_id: [u8; 32]) -> Result<Opened, SessionError> {
        let opened = Opened {
            g: c,
            install_id,
            contents: Contents {
                destroyed: true,
                ..Contents::default()
            },
        };
        self.write(&opened)?;
        Ok(opened)
    }

    fn write(&self, opened: &Opened) -> Result<(), SessionError> {
        let key = self.store_key()?;
        let plain = Zeroizing::new(postcard::to_allocvec(&opened.contents).map_err(storage)?);
        let aad = store_aad(opened.g, &opened.install_id, self.counter.handles());
        let sealed = seal(&key, &aad, &plain);
        let mut body = Vec::with_capacity(HEADER + sealed.len());
        body.extend_from_slice(&opened.g.to_le_bytes());
        body.extend_from_slice(&opened.install_id);
        body.extend_from_slice(&sealed);
        let framed = version::frame(Format::AnchoredStore, &body);
        let attempt = || {
            if let Some(dir) = self.path.parent() {
                fs::create_dir_all(dir)?;
            }
            crate::durable::write(&self.path, &framed)
        };
        let mut result = attempt();
        for _ in 1..TRIES {
            if result.is_ok() {
                break;
            }
            result = attempt();
        }
        result.map_err(storage)
    }

    fn read_back(&self) -> Result<u64, SessionError> {
        let mut result = self.counter.read();
        for _ in 1..TRIES {
            if !matches!(result, Err(AnchorError::Transient(_))) {
                break;
            }
            result = self.counter.read();
        }
        self.anchor(result)
    }

    fn advance(&self, opened: &mut Opened) -> Result<(), SessionError> {
        let applied = match self.counter.increment() {
            Ok(()) => true,
            Err(AnchorError::Transient(_)) => false,
            Err(gone) => return self.anchor(Err(gone)),
        };
        let c = self.read_back()?;
        if !applied && c == opened.g {
            return Err(storage("anchor busy: the counter did not move"));
        }
        if c != opened.g + 1 {
            *opened = self.destroy(c, opened.install_id)?;
            return Err(storage(
                "the anchored store was rolled back and is destroyed",
            ));
        }
        opened.g = c;
        Ok(())
    }

    fn read_scope(&self, opened: &mut Opened, id: &ScopeId) -> Result<Scope, SessionError> {
        let Some(sealed) = opened.contents.scopes.get(&id.vault) else {
            return Ok(Scope::default());
        };
        let key = self.scope_key(id)?;
        let scope = unseal(&key, &scope_aad(&id.vault), sealed)
            .and_then(|plain| postcard::from_bytes::<Scope>(&plain).ok());
        match scope {
            Some(scope) => Ok(scope),
            None => {
                opened.contents.scopes.remove(&id.vault);
                opened.contents.dropped.insert(id.vault);
                self.write(opened)?;
                Ok(Scope::default())
            }
        }
    }

    fn commit(&self, opened: &mut Opened, id: &ScopeId, scope: &Scope) -> Result<(), SessionError> {
        let key = self.scope_key(id)?;
        let plain = Zeroizing::new(postcard::to_allocvec(scope).map_err(storage)?);
        opened
            .contents
            .scopes
            .insert(id.vault, seal(&key, &scope_aad(&id.vault), &plain));
        self.write(opened)
    }

    fn step<R>(
        &self,
        id: &ScopeId,
        f: impl FnOnce(&Self, &mut Opened, &mut Scope) -> Result<R, SessionError>,
    ) -> Result<R, SessionError> {
        let _step = lock(&STEP);
        let mut opened = self.open()?;
        let mut scope = self.read_scope(&mut opened, id)?;
        f(self, &mut opened, &mut scope)
    }
}

impl NonceStore for AnchoredNonces {
    fn contains(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        self.store
            .step(&self.scope, |_, _, scope| {
                Ok(scope.interactive.contains_key(&(*proposal, *pczt_hash)))
            })
            .unwrap_or(true)
    }

    fn held(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Held> {
        self.store
            .step(&self.scope, |_, _, scope| {
                Ok(scope
                    .interactive
                    .get(&(*proposal, *pczt_hash))
                    .and_then(|stored| {
                        Some(Held {
                            commitments: decode_nonces(&stored.nonces)?
                                .iter()
                                .map(|n| *n.commitments())
                                .collect(),
                            pin: stored.pin,
                        })
                    }))
            })
            .ok()
            .flatten()
    }

    fn put(
        &mut self,
        proposal: ProposalId,
        pczt_hash: [u8; 32],
        nonces: Vec<SigningNonces>,
        pin: Option<[u8; 32]>,
    ) -> Result<(), SessionError> {
        let stored = Interactive {
            nonces: nonces.iter().map(encode_nonce).collect::<Result<_, _>>()?,
            pin,
        };
        self.replies.marks().made(&proposal, &pczt_hash, &nonces)?;
        self.store.step(&self.scope, |store, opened, scope| {
            store.advance(opened)?;
            scope.interactive.insert((proposal, pczt_hash), stored);
            store.commit(opened, &self.scope, scope)
        })
    }

    fn take(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<SigningNonces>> {
        let key = (*proposal, *pczt_hash);
        self.store
            .step(&self.scope, |store, opened, scope| {
                let Some(nonces) = scope
                    .interactive
                    .get(&key)
                    .map(|s| decode_nonces(&s.nonces))
                else {
                    return Ok(None);
                };
                if let Some(nonces) = &nonces {
                    self.replies.marks().released(proposal, pczt_hash, nonces)?;
                }
                store.advance(opened)?;
                scope.interactive.remove(&key);
                scope.taken.insert(key);
                store.commit(opened, &self.scope, scope)?;
                Ok(nonces)
            })
            .ok()
            .flatten()
    }

    fn discard(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        self.store
            .step(&self.scope, |store, opened, scope| {
                if scope.interactive.remove(&(*proposal, *pczt_hash)).is_none() {
                    return Ok(false);
                }
                store.commit(opened, &self.scope, scope)?;
                Ok(true)
            })
            .unwrap_or(false)
    }

    fn discard_all(&mut self, keys: &[(ProposalId, [u8; 32])]) -> usize {
        if keys.is_empty() {
            return 0;
        }
        self.store
            .step(&self.scope, |store, opened, scope| {
                let removed = keys
                    .iter()
                    .filter(|key| scope.interactive.remove(key).is_some())
                    .count();
                if removed > 0 {
                    store.commit(opened, &self.scope, scope)?;
                }
                Ok(removed)
            })
            .unwrap_or(0)
    }

    fn discard_every(&mut self) -> Result<usize, SessionError> {
        self.store.step(&self.scope, |store, opened, scope| {
            let held = scope.interactive.len();
            if held > 0 {
                scope.interactive.clear();
                store.commit(opened, &self.scope, scope)?;
            }
            Ok(held)
        })
    }

    fn claimed(&self, proposal: &ProposalId, pczt_hash: &[u8; 32], log_index: u64) -> bool {
        self.store
            .step(&self.scope, |_, opened, scope| {
                Ok(scope.taken.contains(&(*proposal, *pczt_hash))
                    || (opened.contents.lost(&self.scope.vault)
                        && scope.destroyed_at.is_none_or(|at| log_index < at)))
            })
            .unwrap_or(true)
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

    fn settle_destroyed(&mut self, log_len: u64) {
        let _ = self.store.step(&self.scope, |store, opened, scope| {
            if opened.contents.lost(&self.scope.vault) && scope.destroyed_at.is_none() {
                scope.destroyed_at = Some(log_len);
                store.commit(opened, &self.scope, scope)?;
            }
            Ok(())
        });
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

impl PoolStore for AnchoredPool {
    fn put_batch(&mut self, batch: Vec<(Vec<u8>, SigningNonces)>) -> Result<(), SessionError> {
        let encoded = batch
            .iter()
            .map(|(c, n)| Ok((c.clone(), encode_nonce(n)?)))
            .collect::<Result<Vec<_>, SessionError>>()?;
        self.store.step(&self.scope, |store, opened, scope| {
            store.advance(opened)?;
            scope.pool.extend(encoded);
            store.commit(opened, &self.scope, scope)
        })
    }

    fn contains(&self, commitment: &[u8]) -> bool {
        self.store
            .step(&self.scope, |_, _, scope| {
                Ok(scope.pool.contains_key(commitment))
            })
            .unwrap_or(true)
    }

    fn contains_all(&self, commitments: &[&[u8]]) -> bool {
        self.store
            .step(&self.scope, |_, _, scope| {
                Ok(commitments.iter().all(|c| scope.pool.contains_key(*c)))
            })
            .unwrap_or(true)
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
        self.store
            .step(&self.scope, |store, opened, scope| {
                if !commitments.iter().all(|c| scope.pool.contains_key(c)) {
                    return Ok(None);
                }
                store.advance(opened)?;
                let taken: Vec<Secret> = commitments
                    .iter()
                    .filter_map(|c| scope.pool.remove(c))
                    .collect();
                scope.taken.insert((*proposal, *pczt_hash));
                store.commit(opened, &self.scope, scope)?;
                Ok(decode_nonces(&taken))
            })
            .ok()
            .flatten()
    }

    fn forget(&mut self, commitment: &[u8]) {
        let _ = self.store.step(&self.scope, |store, opened, scope| {
            if scope.pool.remove(commitment).is_some() {
                store.commit(opened, &self.scope, scope)?;
            }
            Ok(())
        });
    }

    fn forget_every(&mut self) -> Result<usize, SessionError> {
        self.store.step(&self.scope, |store, opened, scope| {
            let held = scope.pool.len();
            if held > 0 {
                scope.pool.clear();
                store.commit(opened, &self.scope, scope)?;
            }
            Ok(held)
        })
    }

    fn forget_all(&mut self, commitments: &[Vec<u8>]) -> usize {
        if commitments.is_empty() {
            return 0;
        }
        self.store
            .step(&self.scope, |store, opened, scope| {
                let removed = commitments
                    .iter()
                    .filter(|c| scope.pool.remove(*c).is_some())
                    .count();
                if removed > 0 {
                    store.commit(opened, &self.scope, scope)?;
                }
                Ok(removed)
            })
            .unwrap_or(0)
    }

    fn reset_needed(&self, unassigned: &[Vec<u8>]) -> bool {
        self.store
            .step(&self.scope, |_, _, scope| {
                Ok(unassigned.iter().any(|c| !scope.pool.contains_key(c)))
            })
            .unwrap_or(false)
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

#[derive(Clone)]
pub struct AnchoredSnapshot {
    present: BTreeSet<(ProposalId, [u8; 32])>,
    interactive: BTreeMap<(ProposalId, [u8; 32]), Held>,
    pool: BTreeSet<Vec<u8>>,
    taken: BTreeSet<(ProposalId, [u8; 32])>,
    lost: bool,
    destroyed_at: Option<u64>,
    replies: FileNonceStore,
    votes: FilePoolStore,
}

fn read_only() -> SessionError {
    SessionError::Storage("a snapshot of the anchored store only answers queries".into())
}

impl AnchoredNonces {
    pub fn snapshot(&self, pool: &AnchoredPool) -> Result<AnchoredSnapshot, SessionError> {
        self.store.step(&self.scope, |_, opened, scope| {
            Ok(AnchoredSnapshot {
                present: scope.interactive.keys().copied().collect(),
                interactive: scope
                    .interactive
                    .iter()
                    .filter_map(|(key, stored)| {
                        let nonces = decode_nonces(&stored.nonces)?;
                        Some((
                            *key,
                            Held {
                                commitments: nonces.iter().map(|n| *n.commitments()).collect(),
                                pin: stored.pin,
                            },
                        ))
                    })
                    .collect(),
                pool: scope.pool.keys().cloned().collect(),
                taken: scope.taken.clone(),
                lost: opened.contents.lost(&self.scope.vault),
                destroyed_at: scope.destroyed_at,
                replies: self.replies.clone(),
                votes: pool.votes.clone(),
            })
        })
    }
}

impl NonceStore for AnchoredSnapshot {
    fn contains(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        self.present.contains(&(*proposal, *pczt_hash))
    }

    fn held(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Held> {
        self.interactive.get(&(*proposal, *pczt_hash)).cloned()
    }

    fn put(
        &mut self,
        _: ProposalId,
        _: [u8; 32],
        _: Vec<SigningNonces>,
        _: Option<[u8; 32]>,
    ) -> Result<(), SessionError> {
        Err(read_only())
    }

    fn take(&mut self, _: &ProposalId, _: &[u8; 32]) -> Option<Vec<SigningNonces>> {
        None
    }

    fn discard(&mut self, _: &ProposalId, _: &[u8; 32]) -> bool {
        false
    }

    fn discard_every(&mut self) -> Result<usize, SessionError> {
        Err(read_only())
    }

    fn claimed(&self, proposal: &ProposalId, pczt_hash: &[u8; 32], log_index: u64) -> bool {
        self.taken.contains(&(*proposal, *pczt_hash))
            || (self.lost && self.destroyed_at.is_none_or(|at| log_index < at))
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

    fn keep_reply(&mut self, _: &[u8; 32], _: &[u8]) -> Result<(), SessionError> {
        Err(read_only())
    }

    fn kept_reply(&self, request_hash: &[u8; 32]) -> Option<Vec<u8>> {
        self.replies.kept_reply(request_hash)
    }

    fn drop_reply(&mut self, _: &[u8; 32]) {}

    fn kept_replies(&self) -> Vec<Vec<u8>> {
        self.replies.kept_replies()
    }
}

impl PoolStore for AnchoredSnapshot {
    fn put_batch(&mut self, _: Vec<(Vec<u8>, SigningNonces)>) -> Result<(), SessionError> {
        Err(read_only())
    }

    fn contains(&self, commitment: &[u8]) -> bool {
        self.pool.contains(commitment)
    }

    fn take_batch(
        &mut self,
        _: &ProposalId,
        _: &[u8; 32],
        _: &[Vec<u8>],
    ) -> Option<Vec<SigningNonces>> {
        None
    }

    fn forget(&mut self, _: &[u8]) {}

    fn forget_every(&mut self) -> Result<usize, SessionError> {
        Err(read_only())
    }

    fn reset_needed(&self, unassigned: &[Vec<u8>]) -> bool {
        unassigned.iter().any(|c| !self.pool.contains(c))
    }

    fn keep_vote(&mut self, _: &ProposalId, _: &[u8; 32], _: &[u8]) -> Result<(), SessionError> {
        Err(read_only())
    }

    fn kept_vote(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<u8>> {
        self.votes.kept_vote(proposal, pczt_hash)
    }
}
