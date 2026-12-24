use serde::{Deserialize, Serialize};
use zafe_proto::{
    relay::{LeaveNote, Signed},
    Chain, Identity,
};

use crate::{
    chain_access::{ChainError, VaultFiles},
    node::{self, LogAnchor, NodeError, VaultMaterial},
    relay_client::RelayClient,
    state_dir,
    vault::VaultState,
};

pub const NOTE_EVERY_SECS: u64 = 24 * 3600;
pub const READ_EVERY_SECS: u64 = 3600;
const CLOCKS_DIFFER_SECS: u64 = 3600;
pub const QUIET_AFTER_SECS: u64 = 3 * 24 * 3600;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Heard {
    pub member: [u8; 32],
    pub at: Option<u64>,
    pub knows_other_entries: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Contact {
    pub since: u64,
    pub read_at: u64,
    pub left_at: u64,
    pub others: Vec<Heard>,
}

impl Contact {
    pub fn kept(files: &VaultFiles) -> Result<Option<Self>, ChainError> {
        files.record(state_dir::CONTACT)
    }

    pub fn quiet_since(&self, now_secs: u64) -> Option<u64> {
        if self.others.is_empty() {
            return None;
        }
        let heard = self.others.iter().filter_map(|other| other.at).max();
        let last = heard.unwrap_or(0).max(self.since);
        (now_secs.saturating_sub(last) >= QUIET_AFTER_SECS).then_some(last)
    }

    fn last_heard(&self, member: &[u8; 32]) -> Option<u64> {
        self.others
            .iter()
            .find(|other| other.member == *member)
            .and_then(|other| other.at)
    }
}

fn read_notes(
    notes: &[Vec<u8>],
    material: &VaultMaterial,
    state: &VaultState,
    now_secs: u64,
) -> Vec<Told> {
    notes
        .iter()
        .filter_map(|bytes| {
            let note = Signed::<LeaveNote>::from_bytes(bytes).ok()?;
            note.verify().ok()?;
            let told = note.payload;
            let is_ours = told.mailbox == material.label()
                && told.seen_at <= now_secs.saturating_add(CLOCKS_DIFFER_SECS)
                && told.vault_id == material.descriptor.vault_id
                && state.descriptor.member(&note.signer.sig_pk).is_some();
            is_ours.then_some(Told {
                member: note.signer.sig_pk,
                at: told.seen_at.min(now_secs),
                anchor: LogAnchor {
                    vault_id: told.vault_id,
                    len: told.len,
                    head: told.head,
                },
            })
        })
        .collect()
}

struct Told {
    member: [u8; 32],
    at: u64,
    anchor: LogAnchor,
}

pub(crate) async fn keep_in_touch(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    files: &VaultFiles,
    (log, state): (&Chain, &VaultState),
    now_secs: u64,
) -> Result<(), NodeError> {
    let own = |error: ChainError| NodeError::Protocol(error.to_string());
    let mut contact = Contact::kept(files).map_err(own)?.unwrap_or_default();
    if contact.since == 0 || contact.since > now_secs {
        contact.since = now_secs;
    }
    let is_read = now_secs.abs_diff(contact.read_at) < READ_EVERY_SECS;
    let is_left = now_secs.abs_diff(contact.left_at) < NOTE_EVERY_SECS;
    if is_read && is_left {
        return Ok(());
    }
    if !is_left {
        let anchor = LogAnchor::of(log);
        relay
            .leave_note(me, material.label(), &anchor, now_secs)
            .await?;
        contact.left_at = now_secs;
    }
    let notes = relay.notes(me, material.label()).await?;
    let told = read_notes(&notes, material, state, now_secs);
    let contradicts = |log: &Chain| told.iter().any(|note| note.anchor.check(log).is_err());
    let newer = match contradicts(log) {
        true => Some(Box::pin(node::load_state(relay, me, material)).await?),
        false => None,
    };
    let log = newer.as_ref().map_or(log, |(log, _)| log);
    let my_pk = me.public().sig_pk;
    contact.others = state
        .descriptor
        .members
        .iter()
        .map(|member| member.identity.sig_pk)
        .filter(|member| *member != my_pk)
        .map(|member| {
            let note = told.iter().find(|note| note.member == member);
            Heard {
                member,
                at: note
                    .map(|note| note.at)
                    .max(contact.last_heard(&member))
                    .map(|at| at.min(now_secs)),
                knows_other_entries: note.is_some_and(|note| note.anchor.check(log).is_err()),
            }
        })
        .collect();
    contact.read_at = now_secs;
    files.keep_record(state_dir::CONTACT, &contact).map_err(own)
}
