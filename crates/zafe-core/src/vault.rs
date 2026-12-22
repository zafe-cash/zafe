use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use zafe_proto::{
    version::{self, DecodeError, Format, UnsupportedVersion},
    IdentityPublic, LogEntry, LogKey,
};

use crate::moves::{self, MoveTarget};

const PERSONAL_DESCRIPTOR: &[u8; 16] = b"Zafe_VaultDescr_";
const DESCRIPTOR_SIGNATURE_DOMAIN: &[u8] = b"Zafe descriptor signature v2";

#[derive(Clone, Debug, thiserror::Error, PartialEq, Eq)]
pub enum VaultError {
    #[error("encoding")]
    Encoding,
    #[error(transparent)]
    UnsupportedVersion(#[from] UnsupportedVersion),
    #[error("log entry {0} cannot be decrypted with the current log key")]
    Undecryptable(u64),
    #[error("the log must start with a VaultCreated event")]
    NotCreatedFirst,
    #[error("VaultCreated appears more than once")]
    DuplicateCreated,
    #[error("descriptor is missing a valid signature from a member")]
    MissingDescriptorSignature,
    #[error("entry {0} is authored by a non-member")]
    NotAMember(u64),
    #[error("entry {0}: not a valid display name")]
    BadName(u64),
    #[error("entry {0}: backup attestation for another set of members")]
    BadBackup(u64),
    #[error("entry {0}: not a valid switch to another relay")]
    BadMove(u64),
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MemberInfo {
    pub identity: IdentityPublic,
    pub name: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct VaultDescriptor {
    pub vault_id: [u8; 16],
    pub version: u16,
    pub name: String,
    pub network: String,
    pub threshold: u16,
    pub members: Vec<MemberInfo>,
    pub birthday_height: u32,
    pub proposal_expiry_blocks: u32,
    pub epoch: u32,
}

impl VaultDescriptor {
    pub fn hash(&self) -> Result<[u8; 32], VaultError> {
        let bytes = postcard::to_allocvec(self).map_err(|_| VaultError::Encoding)?;
        Ok(blake2b_simd::Params::new()
            .hash_length(32)
            .personal(PERSONAL_DESCRIPTOR)
            .hash(&bytes)
            .as_bytes()
            .try_into()
            .expect("32 bytes"))
    }

    pub fn signing_message(&self) -> Result<Vec<u8>, VaultError> {
        let mut msg = DESCRIPTOR_SIGNATURE_DOMAIN.to_vec();
        msg.extend_from_slice(&self.hash()?);
        Ok(msg)
    }

    pub fn member(&self, sig_pk: &[u8; 32]) -> Option<&MemberInfo> {
        self.members.iter().find(|m| &m.identity.sig_pk == sig_pk)
    }

    pub fn member_identities(&self) -> Vec<IdentityPublic> {
        self.members.iter().map(|m| m.identity).collect()
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum VaultEvent {
    Created {
        descriptor: VaultDescriptor,
        signatures: Vec<([u8; 32], Vec<u8>)>,
    },
    Name {
        name: String,
    },
    BackupVerified {
        epoch: u32,
        at: u64,
    },
    VaultMoved {
        target: MoveTarget,
        arrivals: Vec<([u8; 32], Vec<u8>)>,
        at: u64,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Moved {
    pub index: u64,
    pub target: MoveTarget,
    pub author: [u8; 32],
    pub arrived: Vec<[u8; 32]>,
    pub at: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BackupRecord {
    pub epoch: u32,
    pub at: u64,
}

pub const MAX_NAME_CHARS: usize = 32;

pub fn valid_name(name: &str) -> bool {
    name.trim() == name
        && name.chars().count() <= MAX_NAME_CHARS
        && !name.chars().any(char::is_control)
}

impl From<DecodeError> for VaultError {
    fn from(e: DecodeError) -> Self {
        match e {
            DecodeError::Unsupported(v) => VaultError::UnsupportedVersion(v),
            DecodeError::Malformed(_) => VaultError::Encoding,
        }
    }
}

impl VaultEvent {
    pub fn to_bytes(&self) -> Result<Vec<u8>, VaultError> {
        Ok(version::encode(Format::VaultEvent, self)?)
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, VaultError> {
        Ok(version::decode(Format::VaultEvent, bytes)?)
    }
}

#[derive(Clone, Debug)]
pub struct VaultState {
    pub descriptor: VaultDescriptor,
    pub applied: u64,
    pub ignored: Vec<(u64, VaultError)>,
    pub names: BTreeMap<[u8; 32], String>,
    pub backups: BTreeMap<[u8; 32], BackupRecord>,
    pub moves: Vec<Moved>,
    pub entry_hashes: Vec<[u8; 32]>,
}

impl VaultState {
    pub fn replay(entries: &[LogEntry], key: &LogKey) -> Result<Self, VaultError> {
        let (first, rest) = entries.split_first().ok_or(VaultError::NotCreatedFirst)?;
        let event = VaultEvent::from_bytes(
            &first
                .decrypt(key)
                .map_err(|_| VaultError::Undecryptable(first.header.index))?,
        )?;
        let VaultEvent::Created {
            descriptor,
            signatures,
        } = event
        else {
            return Err(VaultError::NotCreatedFirst);
        };
        version::check(Format::Descriptor, descriptor.version)?;
        if descriptor.member(&first.header.author).is_none() {
            return Err(VaultError::NotAMember(first.header.index));
        }
        check_descriptor_signatures(&descriptor, &signatures)?;
        let mut state = VaultState {
            descriptor,
            applied: first.header.index + 1,
            ignored: Vec::new(),
            names: BTreeMap::new(),
            backups: BTreeMap::new(),
            moves: Vec::new(),
            entry_hashes: Vec::new(),
        };
        state.record_hash(first);
        for entry in rest {
            state.apply_entry(entry, key);
        }
        Ok(state)
    }

    pub fn apply_entry(&mut self, entry: &LogEntry, key: &LogKey) {
        let index = entry.header.index;
        self.record_hash(entry);
        let result = entry
            .decrypt(key)
            .map_err(|_| VaultError::Undecryptable(index))
            .and_then(|bytes| VaultEvent::from_bytes(&bytes))
            .and_then(|event| self.apply(index, entry.header.author, event));
        if let Err(e) = result {
            self.ignored.push((index, e));
        }
        self.applied = index + 1;
    }

    fn record_hash(&mut self, entry: &LogEntry) {
        if entry.header.index == self.entry_hashes.len() as u64 {
            if let Ok(hash) = entry.hash() {
                self.entry_hashes.push(hash);
            }
        }
    }

    pub fn moved(&self) -> Option<&Moved> {
        self.moves.last()
    }

    pub fn switch_threshold(&self) -> usize {
        moves::switch_threshold(
            self.descriptor.members.len(),
            usize::from(self.descriptor.threshold),
        )
    }

    pub fn newer_version_entries(&self) -> usize {
        self.ignored
            .iter()
            .filter(|(_, e)| matches!(e, VaultError::UnsupportedVersion(v) if v.is_newer()))
            .count()
    }

    pub fn check(&self, author: [u8; 32], event: &VaultEvent) -> Result<(), VaultError> {
        self.clone().apply(self.applied, author, event.clone())
    }

    pub fn apply(
        &mut self,
        index: u64,
        author: [u8; 32],
        event: VaultEvent,
    ) -> Result<(), VaultError> {
        if self.descriptor.member(&author).is_none() {
            return Err(VaultError::NotAMember(index));
        }
        match event {
            VaultEvent::Created { .. } => return Err(VaultError::DuplicateCreated),
            VaultEvent::Name { name } => {
                if !valid_name(&name) {
                    return Err(VaultError::BadName(index));
                }
                if name.is_empty() {
                    self.names.remove(&author);
                } else {
                    self.names.insert(author, name);
                }
            }
            VaultEvent::BackupVerified { epoch, at } => {
                if epoch != self.descriptor.epoch {
                    return Err(VaultError::BadBackup(index));
                }
                self.backups.insert(author, BackupRecord { epoch, at });
            }
            VaultEvent::VaultMoved {
                target,
                arrivals,
                at,
            } => {
                let arrived = self.check_move(index, &target, &arrivals, at)?;
                self.moves.push(Moved {
                    index,
                    target,
                    author,
                    arrived,
                    at,
                });
            }
        }
        Ok(())
    }

    pub fn check_move(
        &self,
        index: u64,
        target: &moves::MoveTarget,
        arrivals: &[([u8; 32], Vec<u8>)],
        at: u64,
    ) -> Result<Vec<[u8; 32]>, VaultError> {
        let bad = || VaultError::BadMove(index);
        if target.vault_id != self.descriptor.vault_id
            || target.base_index >= index
            || self.entry_hashes.get(target.base_index as usize) != Some(&target.base_hash)
            || at > target.expiry
            || at.saturating_add(moves::MOVE_LIFETIME_SECS) < target.expiry
            || moves::normalize_relay_url(&target.relay).as_deref() != Some(target.relay.as_str())
        {
            return Err(bad());
        }
        if self
            .moves
            .iter()
            .any(|m| m.target.move_id == target.move_id || target.base_index < m.index)
        {
            return Err(bad());
        }
        let mut seen = Vec::with_capacity(arrivals.len());
        for (pk, signature) in arrivals {
            let member = self.descriptor.member(pk).ok_or_else(bad)?;
            if seen.contains(pk) || !target.verify(&member.identity, signature) {
                return Err(bad());
            }
            seen.push(*pk);
        }
        if seen.len() < self.switch_threshold() {
            return Err(bad());
        }
        Ok(seen)
    }
}

fn check_descriptor_signatures(
    descriptor: &VaultDescriptor,
    signatures: &[([u8; 32], Vec<u8>)],
) -> Result<(), VaultError> {
    let message = descriptor.signing_message()?;
    for member in &descriptor.members {
        let ok = signatures.iter().any(|(pk, sig)| {
            pk == &member.identity.sig_pk && member.identity.verify(&message, sig).is_ok()
        });
        if !ok {
            return Err(VaultError::MissingDescriptorSignature);
        }
    }
    Ok(())
}
