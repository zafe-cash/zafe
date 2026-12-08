use std::{fs, io, path::Path, sync::Arc};

use reddsa::frost::redpallas::round1::SigningNonces;
use zafe_tpm::{
    machine::{Machine, Verdict},
    nv::AnchorRecord,
    AnchorError, Class, Counter, TpmCounter, TpmError, TpmSecret,
};

use crate::{
    anchored_store::{AnchoredNonces, AnchoredPool, AnchoredSnapshot, AnchoredStore},
    nonce_store::{FileNonceStore, FilePoolStore},
    session::{Held, NonceStore, PoolStore, ProposalId, SessionError},
    session_store::{SessionNonces, SessionPool},
    state_dir,
};

pub enum Nonces {
    File(FileNonceStore),
    Session(SessionNonces),
    Anchored(AnchoredNonces),
    Snapshot(AnchoredSnapshot),
}

pub enum Pool {
    File(FilePoolStore),
    Session(SessionPool, bool),
    Anchored(AnchoredPool),
    Snapshot(AnchoredSnapshot),
}

macro_rules! nonces {
    ($self:expr, $s:ident => $e:expr) => {
        match $self {
            Nonces::File($s) => $e,
            Nonces::Session($s) => $e,
            Nonces::Anchored($s) => $e,
            Nonces::Snapshot($s) => $e,
        }
    };
}

macro_rules! pool {
    ($self:expr, $s:ident => $e:expr) => {
        match $self {
            Pool::File($s) => $e,
            Pool::Session($s, _) => $e,
            Pool::Anchored($s) => $e,
            Pool::Snapshot($s) => $e,
        }
    };
}

impl NonceStore for Nonces {
    fn contains(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        nonces!(self, s => NonceStore::contains(s, proposal, pczt_hash))
    }

    fn held(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Held> {
        nonces!(self, s => NonceStore::held(s, proposal, pczt_hash))
    }

    fn put(
        &mut self,
        proposal: ProposalId,
        pczt_hash: [u8; 32],
        nonces: Vec<SigningNonces>,
        pin: Option<[u8; 32]>,
    ) -> Result<(), SessionError> {
        nonces!(self, s => NonceStore::put(s, proposal, pczt_hash, nonces, pin))
    }

    fn take(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<SigningNonces>> {
        nonces!(self, s => NonceStore::take(s, proposal, pczt_hash))
    }

    fn discard(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        nonces!(self, s => NonceStore::discard(s, proposal, pczt_hash))
    }

    fn discard_all(&mut self, keys: &[(ProposalId, [u8; 32])]) -> usize {
        nonces!(self, s => NonceStore::discard_all(s, keys))
    }

    fn claimed(&self, proposal: &ProposalId, pczt_hash: &[u8; 32], log_index: u64) -> bool {
        nonces!(self, s => NonceStore::claimed(s, proposal, pczt_hash, log_index))
    }

    fn discard_every(&mut self) -> Result<usize, SessionError> {
        nonces!(self, s => NonceStore::discard_every(s))
    }

    fn settle_destroyed(&mut self, log_len: u64) {
        nonces!(self, s => NonceStore::settle_destroyed(s, log_len))
    }

    fn lost_unreleased(
        &self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        commitments: &[Vec<u8>],
    ) -> bool {
        nonces!(self, s => NonceStore::lost_unreleased(s, proposal, pczt_hash, commitments))
    }

    fn keep_reply(&mut self, request_hash: &[u8; 32], reply: &[u8]) -> Result<(), SessionError> {
        nonces!(self, s => NonceStore::keep_reply(s, request_hash, reply))
    }

    fn kept_reply(&self, request_hash: &[u8; 32]) -> Option<Vec<u8>> {
        nonces!(self, s => NonceStore::kept_reply(s, request_hash))
    }

    fn drop_reply(&mut self, request_hash: &[u8; 32]) {
        nonces!(self, s => NonceStore::drop_reply(s, request_hash))
    }

    fn kept_replies(&self) -> Vec<Vec<u8>> {
        nonces!(self, s => NonceStore::kept_replies(s))
    }
}

impl PoolStore for Pool {
    fn put_batch(&mut self, batch: Vec<(Vec<u8>, SigningNonces)>) -> Result<(), SessionError> {
        pool!(self, s => PoolStore::put_batch(s, batch))
    }

    fn contains(&self, commitment: &[u8]) -> bool {
        pool!(self, s => PoolStore::contains(s, commitment))
    }

    fn contains_all(&self, commitments: &[&[u8]]) -> bool {
        pool!(self, s => PoolStore::contains_all(s, commitments))
    }

    fn take_batch(
        &mut self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        commitments: &[Vec<u8>],
    ) -> Option<Vec<SigningNonces>> {
        pool!(self, s => PoolStore::take_batch(s, proposal, pczt_hash, commitments))
    }

    fn forget(&mut self, commitment: &[u8]) {
        pool!(self, s => PoolStore::forget(s, commitment))
    }

    fn forget_all(&mut self, commitments: &[Vec<u8>]) -> usize {
        pool!(self, s => PoolStore::forget_all(s, commitments))
    }

    fn forget_every(&mut self) -> Result<usize, SessionError> {
        pool!(self, s => PoolStore::forget_every(s))
    }

    fn publishes(&self) -> bool {
        match self {
            Pool::File(s) => PoolStore::publishes(s),
            Pool::Session(s, publishes) => *publishes && PoolStore::publishes(s),
            Pool::Anchored(s) => PoolStore::publishes(s),
            Pool::Snapshot(_) => false,
        }
    }

    fn reset_needed(&self, unassigned: &[Vec<u8>]) -> bool {
        pool!(self, s => PoolStore::reset_needed(s, unassigned))
    }

    fn keep_vote(
        &mut self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        event: &[u8],
    ) -> Result<(), SessionError> {
        pool!(self, s => PoolStore::keep_vote(s, proposal, pczt_hash, event))
    }

    fn kept_vote(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<u8>> {
        pool!(self, s => PoolStore::kept_vote(s, proposal, pczt_hash))
    }

    fn drop_vote(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) {
        pool!(self, s => PoolStore::drop_vote(s, proposal, pczt_hash))
    }
}

pub fn snapshot(nonces: Nonces, pool: Pool) -> (Nonces, Pool) {
    match (nonces, pool) {
        (Nonces::Anchored(n), Pool::Anchored(p)) => match n.snapshot(&p) {
            Ok(snap) => (Nonces::Snapshot(snap.clone()), Pool::Snapshot(snap)),
            Err(_) => (Nonces::Anchored(n), Pool::Anchored(p)),
        },
        other => other,
    }
}

pub fn clear_stale_files(state_dir: &Path) -> io::Result<usize> {
    let mut removed = 0;
    for dir in [state_dir::NONCES, state_dir::POOL] {
        let entries = match fs::read_dir(state_dir.join(dir)) {
            Ok(entries) => entries,
            Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
            Err(e) => return Err(e),
        };
        for entry in entries {
            let path = entry?.path();
            if path
                .extension()
                .is_some_and(|x| x == "bin" || x == "taking")
            {
                crate::durable::remove(&path)?;
                removed += 1;
            }
        }
    }
    Ok(removed)
}

pub enum AnchorOpen {
    NotSecured,
    Gone(String),
    Busy(String),
    Failed(String),
    Ready(Arc<AnchoredStore>),
}

impl AnchorOpen {
    fn from_error(what: &str, class: Class, e: impl std::fmt::Display) -> Self {
        let reason = format!("{what}: {e}");
        match class {
            Class::Gone => AnchorOpen::Gone(reason),
            Class::Transient => AnchorOpen::Busy(reason),
            Class::Fatal => AnchorOpen::Failed(reason),
        }
    }
}

fn anchor_class(e: &AnchorError) -> Class {
    match e {
        AnchorError::Transient(_) => Class::Transient,
        AnchorError::Gone(_) => Class::Gone,
        AnchorError::Fatal(_) => Class::Fatal,
    }
}

fn wrapped_secret(path: &Path, app_id: &str) -> Result<TpmSecret, TpmError> {
    match TpmSecret::load(path) {
        Err(e) if e.class == Class::Gone && !path.exists() => {
            TpmSecret::delete_key(app_id)?;
            TpmSecret::create(path, app_id).map(|(secret, _)| secret)
        }
        loaded => loaded,
    }
}

pub fn open_anchor(record: &Path, root: &Path, app_id: &str) -> AnchorOpen {
    let record = match AnchorRecord::load(record) {
        Ok(None) => return AnchorOpen::NotSecured,
        Ok(Some(record)) => record,
        Err(e) => return AnchorOpen::from_error("the anchor record", e.class, &e),
    };
    let counter = TpmCounter::new(record);
    if let Err(e) = counter.install_id() {
        return AnchorOpen::from_error("the TPM counter", anchor_class(&e), &e);
    }
    let key = root.join(state_dir::SIGNING).join(state_dir::ANCHORED_KEY);
    let secret = match wrapped_secret(&key, app_id) {
        Ok(secret) => secret,
        Err(e) => return AnchorOpen::from_error("the wrapped store key", e.class, &e),
    };
    let store = AnchoredStore::new(root, Arc::new(counter), Arc::new(secret));
    match store.status() {
        Ok(_) => AnchorOpen::Ready(store),
        Err(e) if store.gone() => AnchorOpen::Gone(e.to_string()),
        Err(e) => AnchorOpen::Busy(e.to_string()),
    }
}

pub enum Selection {
    Anchored(Arc<AnchoredStore>),
    Memory(String),
    Retry(String),
    Refused(String),
}

pub fn select(machine: &Machine, open: impl FnOnce() -> AnchorOpen) -> Selection {
    match machine.verdict {
        Verdict::Physical => {}
        Verdict::Vm => {
            return Selection::Refused(format!(
                "this computer is a virtual machine: {}",
                machine.reasons.join("; ")
            ))
        }
        Verdict::Uncertain => {
            return Selection::Refused(format!(
                "this computer may be a virtual machine: {}",
                machine.reasons.join("; ")
            ))
        }
    }
    match open() {
        AnchorOpen::Ready(store) => Selection::Anchored(store),
        AnchorOpen::NotSecured => {
            Selection::Memory("this computer is not secured with its TPM".into())
        }
        AnchorOpen::Gone(reason) => Selection::Memory(reason),
        AnchorOpen::Busy(reason) => Selection::Retry(reason),
        AnchorOpen::Failed(reason) => Selection::Refused(reason),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stale_cleanup_keeps_replies_votes_and_marks() {
        let dir = tempfile::tempdir().unwrap();
        let nonces = dir.path().join(state_dir::NONCES);
        let pool = dir.path().join(state_dir::POOL);
        fs::create_dir_all(&nonces).unwrap();
        fs::create_dir_all(&pool).unwrap();
        let removed = ["a-b.bin", "a-b.bin.0011.taking"];
        let kept = ["r.reply", "a-b.marks"];
        for name in removed.iter().chain(&kept) {
            fs::write(nonces.join(name), b"x").unwrap();
        }
        fs::write(pool.join("c.bin"), b"x").unwrap();
        fs::write(pool.join("a-b.vote"), b"x").unwrap();
        assert_eq!(clear_stale_files(dir.path()).unwrap(), 3);
        for name in kept {
            assert!(nonces.join(name).exists(), "{name}");
        }
        assert!(pool.join("a-b.vote").exists());
        assert!(!pool.join("c.bin").exists());
        assert_eq!(clear_stale_files(&dir.path().join("missing")).unwrap(), 0);
    }

    #[test]
    fn a_computer_without_anchor_bin_is_not_secured() {
        let dir = tempfile::tempdir().unwrap();
        let record = dir.path().join(state_dir::ANCHOR);
        assert!(matches!(
            open_anchor(&record, dir.path(), "cash.zafe.Zafe.Test"),
            AnchorOpen::NotSecured
        ));
        fs::write(&record, b"\x09\x00junk").unwrap();
        assert!(matches!(
            open_anchor(&record, dir.path(), "cash.zafe.Zafe.Test"),
            AnchorOpen::Failed(_)
        ));
        assert!(!dir.path().join(state_dir::SIGNING).exists());
    }

    fn machine(verdict: Verdict) -> Machine {
        Machine {
            verdict,
            reasons: vec!["fake".into()],
            raw: Vec::new(),
        }
    }

    #[test]
    fn a_vm_or_an_uncertain_machine_gets_no_computer_store_even_with_a_tpm() {
        for verdict in [Verdict::Vm, Verdict::Uncertain] {
            let mut opened = false;
            let selected = select(&machine(verdict), || {
                opened = true;
                AnchorOpen::NotSecured
            });
            assert!(matches!(selected, Selection::Refused(_)), "{verdict}");
            assert!(!opened, "the anchor is never opened for {verdict}");
        }
    }

    #[test]
    fn only_an_absent_or_gone_anchor_picks_memory_and_busy_retries() {
        let physical = machine(Verdict::Physical);
        assert!(matches!(
            select(&physical, || AnchorOpen::NotSecured),
            Selection::Memory(_)
        ));
        assert!(matches!(
            select(&physical, || AnchorOpen::Gone("counter".into())),
            Selection::Memory(_)
        ));
        assert!(matches!(
            select(&physical, || AnchorOpen::Busy("TBS busy".into())),
            Selection::Retry(_)
        ));
        assert!(matches!(
            select(&physical, || AnchorOpen::Failed("newer record".into())),
            Selection::Refused(_)
        ));
    }
}
