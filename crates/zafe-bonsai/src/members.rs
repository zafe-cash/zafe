use std::collections::BTreeMap;

use zcash_protocol::consensus::NetworkType;

use crate::{
    keys::{KeyError, MemberId, MemberKey, MemberSeed, Statement, StatementSignature},
    vault::{Vault, VaultError},
};

pub const KEYS_AHEAD_VERSION: u16 = 1;
pub const READY_VERSION: u16 = 1;
pub const MEMBERS_VERSION: u16 = 1;

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum SetRefusal {
    #[error("set {proposed} is used up; the next one is after {used}")]
    SetUsed { proposed: u32, used: u32 },
    #[error("the new set belongs to another network")]
    OtherNetwork,
    #[error("a staying member hasn't announced a key for set {0}")]
    NotAnnounced(u32),
    #[error("a staying member's key isn't the one announced")]
    NotTheAnnouncedKey,
    #[error("a new person uses a key that a member announced")]
    BorrowedKey,
    #[error("nothing changes")]
    NothingChanges,
    #[error("a member announced two keys for set {0}")]
    AnnouncedTwice(u32),
    #[error("the announced keys belong to another member")]
    OtherMember,
    #[error("the announcement isn't signed by the member")]
    BadSignature,
    #[error(transparent)]
    Vault(#[from] VaultError),
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct KeysAhead(BTreeMap<([u8; 32], u32), MemberId>);

pub fn keys_ahead_message(vault_id: &[u8; 32], keys: &[MemberKey]) -> Vec<u8> {
    let mut out = KEYS_AHEAD_VERSION.to_le_bytes().to_vec();
    out.extend(vault_id);
    for key in keys {
        out.extend(key.seed_fingerprint);
        out.extend(key.set.to_le_bytes());
        out.extend(key.public_key);
    }
    out
}

pub fn sign_keys_ahead(
    seed: &MemberSeed,
    network: NetworkType,
    current_set: u32,
    vault_id: &[u8; 32],
    keys: &[MemberKey],
) -> Result<StatementSignature, KeyError> {
    seed.sign_statement(
        network,
        current_set,
        Statement::KeysAhead,
        &keys_ahead_message(vault_id, keys),
    )
}

pub fn ready_message(next_vault_id: &[u8; 32], log_key_hash: &[u8; 32]) -> Vec<u8> {
    let mut out = READY_VERSION.to_le_bytes().to_vec();
    out.extend(next_vault_id);
    out.extend(log_key_hash);
    out
}

pub fn sign_ready(
    seed: &MemberSeed,
    next: &Vault,
    next_vault_id: &[u8; 32],
    log_key_hash: &[u8; 32],
) -> Result<StatementSignature, KeyError> {
    seed.sign_statement(
        next.network(),
        next.set(),
        Statement::Ready,
        &ready_message(next_vault_id, log_key_hash),
    )
}

pub fn is_ready(
    next: &Vault,
    next_vault_id: &[u8; 32],
    log_key_hash: &[u8; 32],
    signature: &StatementSignature,
) -> bool {
    next.has_member(&signature.member)
        && signature.verifies(
            Statement::Ready,
            &ready_message(next_vault_id, log_key_hash),
        )
}

pub fn members_message(
    vault_id: &[u8; 32],
    next_vault_id: &[u8; 32],
    payments: &[zcash_protocol::TxId],
) -> Vec<u8> {
    let mut out = MEMBERS_VERSION.to_le_bytes().to_vec();
    out.extend(vault_id);
    out.extend(next_vault_id);
    out.extend((payments.len() as u32).to_le_bytes());
    for payment in payments {
        out.extend(payment.as_ref());
    }
    out
}

pub fn sign_members(
    seed: &MemberSeed,
    current: &Vault,
    vault_id: &[u8; 32],
    next_vault_id: &[u8; 32],
    payments: &[zcash_protocol::TxId],
) -> Result<StatementSignature, KeyError> {
    seed.sign_statement(
        current.network(),
        current.set(),
        Statement::Members,
        &members_message(vault_id, next_vault_id, payments),
    )
}

pub fn approves_members(
    current: &Vault,
    vault_id: &[u8; 32],
    next_vault_id: &[u8; 32],
    payments: &[zcash_protocol::TxId],
    signature: &StatementSignature,
) -> bool {
    current.has_member(&signature.member)
        && signature.verifies(
            Statement::Members,
            &members_message(vault_id, next_vault_id, payments),
        )
}

impl KeysAhead {
    pub fn announce(&mut self, member: &MemberKey, keys: &[MemberKey]) -> Result<(), SetRefusal> {
        for key in keys {
            if key.seed_fingerprint != member.seed_fingerprint {
                return Err(SetRefusal::OtherMember);
            }
            let known = self.0.get(&(key.seed_fingerprint, key.set));
            if known.is_some_and(|known| *known != key.public_key) {
                return Err(SetRefusal::AnnouncedTwice(key.set));
            }
        }
        for key in keys {
            self.0
                .insert((key.seed_fingerprint, key.set), key.public_key);
        }
        Ok(())
    }

    pub fn top_up(
        &mut self,
        vault_id: &[u8; 32],
        member: &MemberKey,
        keys: &[MemberKey],
        signature: &StatementSignature,
    ) -> Result<(), SetRefusal> {
        let signed = signature.member == member.public_key
            && signature.verifies(Statement::KeysAhead, &keys_ahead_message(vault_id, keys));
        if !signed {
            return Err(SetRefusal::BadSignature);
        }
        self.announce(member, keys)
    }

    pub fn key(&self, seed_fingerprint: &[u8; 32], set: u32) -> Option<&MemberId> {
        self.0.get(&(*seed_fingerprint, set))
    }

    pub fn following(&self, seed_fingerprint: &[u8; 32], set: u32) -> Vec<MemberId> {
        (1u32..)
            .map_while(|step| set.checked_add(step))
            .map_while(|later| self.key(seed_fingerprint, later).copied())
            .collect()
    }

    pub fn reaches(&self, seed_fingerprint: &[u8; 32], after_set: u32) -> u32 {
        self.following(seed_fingerprint, after_set).len() as u32
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NextSet {
    vault: Vault,
    staying: Vec<MemberKey>,
    joining: Vec<MemberKey>,
    leaving: Vec<MemberKey>,
}

impl NextSet {
    pub fn review(
        current: &Vault,
        next: Vault,
        ahead: &KeysAhead,
        used_set: u32,
    ) -> Result<Self, SetRefusal> {
        let used = used_set.max(current.set());
        if next.network() != current.network() {
            return Err(SetRefusal::OtherNetwork);
        }
        if next.set() <= used {
            return Err(SetRefusal::SetUsed {
                proposed: next.set(),
                used,
            });
        }
        let is_in = |vault: &Vault, member: &MemberKey| {
            vault
                .members()
                .iter()
                .any(|other| other.seed_fingerprint == member.seed_fingerprint)
        };
        let (staying, joining): (Vec<_>, Vec<_>) = next
            .members()
            .iter()
            .copied()
            .partition(|member| is_in(current, member));
        for member in &staying {
            match ahead.key(&member.seed_fingerprint, next.set()) {
                None => return Err(SetRefusal::NotAnnounced(next.set())),
                Some(announced) if *announced != member.public_key => {
                    return Err(SetRefusal::NotTheAnnouncedKey)
                }
                Some(_) => {}
            }
        }
        let borrowed = joining.iter().any(|member| {
            ahead.0.iter().any(|((owner, _), known)| {
                *known == member.public_key
                    && staying.iter().any(|stays| stays.seed_fingerprint == *owner)
            }) || current.has_member(&member.public_key)
        });
        if borrowed {
            return Err(SetRefusal::BorrowedKey);
        }
        let leaving: Vec<_> = current
            .members()
            .iter()
            .copied()
            .filter(|member| !is_in(&next, member))
            .collect();
        if joining.is_empty() && leaving.is_empty() && next.required() == current.required() {
            return Err(SetRefusal::NothingChanges);
        }
        Ok(Self {
            vault: next,
            staying,
            joining,
            leaving,
        })
    }

    pub fn vault(&self) -> &Vault {
        &self.vault
    }

    pub fn staying(&self) -> &[MemberKey] {
        &self.staying
    }

    pub fn joining(&self) -> &[MemberKey] {
        &self.joining
    }

    pub fn leaving(&self) -> &[MemberKey] {
        &self.leaving
    }
}
