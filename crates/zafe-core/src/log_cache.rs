use std::{
    fs,
    io::{self, Write},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        Mutex, RwLock,
    },
};

use zafe_proto::{
    version::{self, DecodeError, Format, UnsupportedVersion},
    LogEntry, MailboxId,
};

#[derive(Debug, thiserror::Error)]
pub enum LogCacheError {
    #[error("log copy on this device: {0}")]
    Io(#[from] io::Error),
    #[error(transparent)]
    UnsupportedVersion(#[from] UnsupportedVersion),
    #[error("log copy on this device: damaged")]
    Damaged,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct LastSeen {
    pub len: u64,
    pub head: [u8; 32],
}

impl LastSeen {
    fn of(entries: &[LogEntry]) -> Option<Self> {
        Some(Self {
            len: entries.len() as u64,
            head: entries.last()?.hash().ok()?,
        })
    }

    fn is_in(&self, entries: &[LogEntry]) -> bool {
        usize::try_from(self.len)
            .ok()
            .and_then(|len| Self::of(entries.get(..len)?))
            .is_some_and(|there| there == *self)
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Remains {
    pub entries: Vec<LogEntry>,
    pub last_seen: Option<LastSeen>,
    is_whole: bool,
}

#[derive(Clone, Debug)]
pub struct LogCache {
    dir: PathBuf,
}

static DEFAULT: RwLock<Option<LogCache>> = RwLock::new(None);
static TMP: AtomicU64 = AtomicU64::new(0);
static WRITE: Mutex<()> = Mutex::new(());

pub fn configure(dir: impl Into<PathBuf>) {
    *DEFAULT.write().expect("lock") = Some(LogCache::in_dir(dir));
}

pub fn configured() -> Option<LogCache> {
    DEFAULT.read().expect("lock").clone()
}

enum Found<T> {
    Nothing,
    Damaged(Vec<u8>),
    Readable(T),
}

impl<T> Found<T> {
    fn readable(self) -> Option<T> {
        match self {
            Found::Readable(value) => Some(value),
            Found::Nothing | Found::Damaged(_) => None,
        }
    }
}

fn decoded<T: serde::de::DeserializeOwned>(path: &Path) -> Result<Found<T>, LogCacheError> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Found::Nothing),
        Err(e) => return Err(e.into()),
    };
    match version::decode(Format::LogCache, &bytes) {
        Ok(value) => Ok(Found::Readable(value)),
        Err(DecodeError::Unsupported(v)) if v.is_newer() => Err(v.into()),
        Err(DecodeError::Unsupported(_) | DecodeError::Malformed(_)) => Ok(Found::Damaged(bytes)),
    }
}

fn first_entries(damaged: &[u8]) -> Vec<Vec<u8>> {
    let mut found = Vec::new();
    let Some((_, mut rest)) = damaged
        .get(2..)
        .and_then(|bytes| postcard::take_from_bytes::<u64>(bytes).ok())
    else {
        return found;
    };
    while let Ok((entry, after)) = postcard::take_from_bytes(rest) {
        found.push(entry);
        rest = after;
    }
    found
}

fn forget(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

impl LogCache {
    pub fn in_dir(dir: impl Into<PathBuf>) -> Self {
        Self { dir: dir.into() }
    }

    fn file(&self, mailbox: &MailboxId) -> PathBuf {
        self.dir.join(format!("{}.log", hex::encode(mailbox)))
    }

    fn last_seen_file(&self, mailbox: &MailboxId) -> PathBuf {
        self.dir.join(format!("{}.head", hex::encode(mailbox)))
    }

    pub fn read(&self, mailbox: &MailboxId) -> Result<Vec<LogEntry>, LogCacheError> {
        let _guard = WRITE.lock().unwrap_or_else(|e| e.into_inner());
        self.read_locked(mailbox)
    }

    fn read_locked(&self, mailbox: &MailboxId) -> Result<Vec<LogEntry>, LogCacheError> {
        let found = self.remains_locked(mailbox)?;
        match found.is_whole {
            true => Ok(found.entries),
            false => Err(LogCacheError::Damaged),
        }
    }

    pub fn remains(&self, mailbox: &MailboxId) -> Result<Remains, LogCacheError> {
        let _guard = WRITE.lock().unwrap_or_else(|e| e.into_inner());
        self.remains_locked(mailbox)
    }

    fn remains_locked(&self, mailbox: &MailboxId) -> Result<Remains, LogCacheError> {
        let raw = decoded::<Vec<Vec<u8>>>(&self.file(mailbox))?;
        let last_seen = decoded::<LastSeen>(&self.last_seen_file(mailbox))?;
        let mut is_whole =
            !matches!(raw, Found::Damaged(_)) && !matches!(last_seen, Found::Damaged(_));
        let raw = match raw {
            Found::Readable(raw) => raw,
            Found::Damaged(bytes) => first_entries(&bytes),
            Found::Nothing => Vec::new(),
        };
        let last_seen = last_seen.readable();
        let entries: Vec<LogEntry> = raw
            .iter()
            .map_while(|bytes| LogEntry::from_bytes(bytes).ok())
            .collect();
        is_whole &= entries.len() == raw.len();
        is_whole &= last_seen.is_none_or(|seen| seen.is_in(&entries));
        Ok(Remains {
            entries,
            last_seen,
            is_whole,
        })
    }

    pub fn write(&self, mailbox: &MailboxId, entries: &[LogEntry]) -> Result<bool, LogCacheError> {
        let _guard = WRITE.lock().unwrap_or_else(|e| e.into_inner());
        if self.read_locked(mailbox)?.len() >= entries.len() {
            return Ok(false);
        }
        self.write_locked(mailbox, entries)?;
        Ok(true)
    }

    pub fn replace(&self, mailbox: &MailboxId, entries: &[LogEntry]) -> Result<(), LogCacheError> {
        let _guard = WRITE.lock().unwrap_or_else(|e| e.into_inner());
        self.write_locked(mailbox, entries)
    }

    pub fn mend(&self, mailbox: &MailboxId, entries: &[LogEntry]) -> Result<(), LogCacheError> {
        let _guard = WRITE.lock().unwrap_or_else(|e| e.into_inner());
        let left = self.remains_locked(mailbox)?;
        if left.entries.len() < entries.len() {
            self.write_entries(mailbox, entries)?;
        }
        Ok(())
    }

    fn write_locked(&self, mailbox: &MailboxId, entries: &[LogEntry]) -> Result<(), LogCacheError> {
        self.write_entries(mailbox, entries)?;
        let path = self.last_seen_file(mailbox);
        match LastSeen::of(entries) {
            Some(seen) => {
                let bytes = version::encode(Format::LogCache, &seen)
                    .map_err(|_| io::Error::other("encoding"))?;
                crate::durable::write(&path, &bytes)?;
            }
            None => forget(&path)?,
        }
        Ok(())
    }

    fn write_entries(
        &self,
        mailbox: &MailboxId,
        entries: &[LogEntry],
    ) -> Result<(), LogCacheError> {
        let raw = entries
            .iter()
            .map(|e| e.to_bytes().map_err(|_| io::Error::other("encoding")))
            .collect::<Result<Vec<_>, _>>()?;
        let bytes =
            version::encode(Format::LogCache, &raw).map_err(|_| io::Error::other("encoding"))?;
        fs::create_dir_all(&self.dir)?;
        let path = self.file(mailbox);
        let tmp = self.dir.join(format!(
            ".{}.{}.{}.tmp",
            hex::encode(mailbox),
            std::process::id(),
            TMP.fetch_add(1, Ordering::Relaxed)
        ));
        let mut file = fs::File::create(&tmp)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
        drop(file);
        crate::durable::replace(&tmp, &path)?;
        Ok(())
    }

    pub fn remove(&self, mailbox: &MailboxId) {
        let _guard = WRITE.lock().unwrap_or_else(|e| e.into_inner());
        let _ = fs::remove_file(self.last_seen_file(mailbox));
        let _ = fs::remove_file(self.file(mailbox));
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn written_at(&self, mailbox: &MailboxId) -> Option<u64> {
        let modified = fs::metadata(self.file(mailbox)).ok()?.modified().ok()?;
        modified
            .duration_since(std::time::UNIX_EPOCH)
            .ok()
            .map(|d| d.as_secs())
    }

    fn status_file(&self, vault: &MailboxId) -> PathBuf {
        self.dir.join(format!("{}.status", hex::encode(vault)))
    }

    pub fn relay_status(&self, vault: &MailboxId) -> RelayStatus {
        if let Some(s) = STATUS
            .lock()
            .ok()
            .and_then(|m| m.get(&self.status_file(vault)).copied())
        {
            return s;
        }
        fs::read(self.status_file(vault))
            .ok()
            .and_then(|b| version::decode(Format::RelayStatus, &b).ok())
            .unwrap_or_default()
    }

    pub fn record_relay(&self, vault: &MailboxId, reached: bool) {
        let now = unix_now();
        let old = self.relay_status(vault);
        let new = if reached {
            RelayStatus {
                last_reached: Some(now),
                unreachable_since: None,
            }
        } else {
            RelayStatus {
                last_reached: old.last_reached,
                unreachable_since: old.unreachable_since.or(Some(now)),
            }
        };
        let stale = |at: Option<u64>| at.is_none_or(|t| now.saturating_sub(t) >= 60);
        let changed = if reached {
            old.unreachable_since.is_some() || stale(old.last_reached)
        } else {
            old.unreachable_since.is_none()
        };
        if !changed {
            return;
        }
        let path = self.status_file(vault);
        if let Ok(mut m) = STATUS.lock() {
            m.insert(path.clone(), new);
        }
        if let Ok(bytes) = version::encode(Format::RelayStatus, &new) {
            let _ = fs::create_dir_all(&self.dir);
            let _ = crate::durable::write(&path, &bytes);
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct RelayStatus {
    pub last_reached: Option<u64>,
    pub unreachable_since: Option<u64>,
}

static STATUS: Mutex<std::collections::BTreeMap<PathBuf, RelayStatus>> =
    Mutex::new(std::collections::BTreeMap::new());

fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}
