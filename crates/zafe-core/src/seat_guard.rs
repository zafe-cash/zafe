use std::{
    collections::BTreeSet,
    fs, io,
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

use serde::{Deserialize, Serialize};
use zafe_proto::{
    version::{self, DecodeError, Format},
    Chain, LogEntry, MailboxId,
};

use crate::{log_cache::LogCache, state_dir};

static TMP: AtomicU64 = AtomicU64::new(0);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SeatElsewhere {
    pub index: u64,
    pub at: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Seat {
    Here,
    Elsewhere(SeatElsewhere),
    Unreadable(String),
}

#[derive(Clone, Debug)]
pub struct SeatGuard {
    journal: PathBuf,
    seeded: PathBuf,
    parked: PathBuf,
}

fn hash_name(hash: &[u8; 32]) -> String {
    hex::encode(hash)
}

fn entry_hash(entry: &LogEntry) -> io::Result<[u8; 32]> {
    entry
        .hash()
        .map_err(|e| io::Error::other(format!("entry hash: {e}")))
}

fn create_empty(path: &Path) -> io::Result<()> {
    fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)?
        .sync_all()
}

#[cfg(unix)]
fn sync_dir(dir: &Path) -> io::Result<()> {
    fs::File::open(dir)?.sync_all()
}

#[cfg(not(unix))]
fn sync_dir(_dir: &Path) -> io::Result<()> {
    Ok(())
}

fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

impl SeatGuard {
    pub fn of(cache: &LogCache, vault: &MailboxId) -> Self {
        let name = hex::encode(vault);
        let at = |ext: &str| cache.dir().join(format!("{name}.{ext}"));
        Self {
            journal: at(state_dir::SEAT_JOURNAL_EXT),
            seeded: at(state_dir::SEAT_SEEDED_EXT),
            parked: at(state_dir::SEAT_PARKED_EXT),
        }
    }

    pub fn seeded(&self) -> bool {
        self.seeded.exists()
    }

    pub fn status(&self) -> Seat {
        match fs::read(&self.parked) {
            Ok(bytes) => {
                return match version::decode::<SeatElsewhere>(Format::SeatParked, &bytes) {
                    Ok(parked) => Seat::Elsewhere(parked),
                    Err(DecodeError::Unsupported(v)) => Seat::Unreadable(format!(
                        "the record that this vault's seat is in use elsewhere: {v}"
                    )),
                    Err(DecodeError::Malformed(_)) => Seat::Unreadable(
                        "the record that this vault's seat is in use elsewhere doesn't read".into(),
                    ),
                }
            }
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => {
                return Seat::Unreadable(format!(
                    "the record that this vault's seat is in use elsewhere: {e}"
                ))
            }
        }
        if !self.seeded() {
            return Seat::Here;
        }
        match self.journal_hashes() {
            Ok(_) => Seat::Here,
            Err(e) => Seat::Unreadable(e.to_string()),
        }
    }

    fn journal_hashes(&self) -> io::Result<BTreeSet<String>> {
        let dir = fs::read_dir(&self.journal).map_err(|e| {
            io::Error::new(
                e.kind(),
                format!("this device's journal of its own entries: {e}"),
            )
        })?;
        let mut hashes = BTreeSet::new();
        for item in dir {
            let item = item.map_err(|e| {
                io::Error::new(
                    e.kind(),
                    format!("this device's journal of its own entries: {e}"),
                )
            })?;
            if let Ok(name) = item.file_name().into_string() {
                hashes.insert(name);
            }
        }
        Ok(hashes)
    }

    pub fn journal(&self, entry: &LogEntry) -> io::Result<()> {
        let hash = entry_hash(entry)?;
        if self.seeded() {
            if !self.journal.is_dir() {
                return Err(io::Error::new(
                    io::ErrorKind::NotFound,
                    "this device's journal of its own entries is missing",
                ));
            }
        } else {
            fs::create_dir_all(&self.journal)?;
            crate::durable::sync_dir(&self.journal)?;
        }
        create_empty(&self.journal.join(hash_name(&hash)))?;
        sync_dir(&self.journal)
    }

    pub fn observe(&self, chain: &Chain, me: &[u8; 32]) -> io::Result<Seat> {
        let status = self.status();
        if status != Seat::Here {
            return Ok(status);
        }
        let own = chain.entries().iter().filter(|e| &e.header.author == me);
        if !self.seeded() {
            if let Err(e) = self.seed(own) {
                tracing::warn!("seat journal not seeded yet: {e}");
                return Ok(Seat::Here);
            }
            return Ok(self.status());
        }
        let known = match self.journal_hashes() {
            Ok(known) => known,
            Err(e) => return Ok(Seat::Unreadable(e.to_string())),
        };
        for entry in own {
            if !known.contains(&hash_name(&entry_hash(entry)?)) {
                let parked = SeatElsewhere {
                    index: entry.header.index,
                    at: unix_now(),
                };
                let bytes = version::encode(Format::SeatParked, &parked)
                    .map_err(|_| io::Error::other("encoding"))?;
                self.park(&bytes)?;
                return Ok(self.status());
            }
        }
        Ok(Seat::Here)
    }

    fn seed<'a>(&self, own: impl Iterator<Item = &'a LogEntry>) -> io::Result<()> {
        fs::create_dir_all(&self.journal)?;
        for entry in own {
            create_empty(&self.journal.join(hash_name(&entry_hash(entry)?)))?;
        }
        sync_dir(&self.journal)?;
        crate::durable::sync_dir(&self.journal)?;
        create_empty(&self.seeded)?;
        crate::durable::sync_dir(&self.seeded)
    }

    fn park(&self, bytes: &[u8]) -> io::Result<()> {
        if self.parked.exists() {
            return Ok(());
        }
        let tmp = self.parked.with_extension(format!(
            "{}.{}.{}.tmp",
            state_dir::SEAT_PARKED_EXT,
            std::process::id(),
            TMP.fetch_add(1, Ordering::Relaxed)
        ));
        {
            let mut file = fs::File::create(&tmp)?;
            io::Write::write_all(&mut file, bytes)?;
            file.sync_all()?;
        }
        if self.parked.exists() {
            return fs::remove_file(&tmp);
        }
        crate::durable::replace(&tmp, &self.parked)
    }

    pub fn restart(&self) -> io::Result<()> {
        for path in [&self.seeded, &self.parked] {
            match crate::durable::remove(path) {
                Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
                _ => {}
            }
        }
        Ok(())
    }

    pub fn forget(&self) -> io::Result<()> {
        self.restart()?;
        match fs::remove_dir_all(&self.journal) {
            Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
            _ => Ok(()),
        }
    }
}
