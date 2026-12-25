use serde::{Deserialize, Serialize};
use zafe_proto::{
    relay::{LeaveNote, Signed},
    Chain, Identity,
};

use crate::{
    chain_access::{ChainError, VaultFiles},
    link::computer::load_view,
    node::{self, LogAnchor, NodeError, VaultIds, VaultMaterial},
    relay_client::RelayClient,
    state_dir,
    vault::VaultState,
    view::ViewMaterial,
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

impl Heard {
    fn nothing_from(member: [u8; 32]) -> Self {
        Self {
            member,
            at: None,
            knows_other_entries: false,
        }
    }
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

    fn hear(&mut self, notes: &Notes, members: Vec<[u8; 32]>, log: &Chain, now_secs: u64) {
        self.others = members
            .into_iter()
            .map(|member| notes.heard_from(member, self, log, now_secs))
            .collect();
        self.read_at = now_secs;
    }

    fn last_heard(&self, member: &[u8; 32]) -> Option<u64> {
        self.others
            .iter()
            .find(|other| other.member == *member)
            .and_then(|other| other.at)
    }
}

struct Told {
    member: [u8; 32],
    at: u64,
    anchor: LogAnchor,
}

impl Told {
    fn read(note: Signed<LeaveNote>, ids: VaultIds, now_secs: u64) -> Option<Self> {
        note.verify().ok()?;
        let told = note.payload;
        let is_ours = told.mailbox == ids.label
            && told.seen_at <= now_secs.saturating_add(CLOCKS_DIFFER_SECS)
            && told.vault_id == ids.vault;
        is_ours.then_some(Self {
            member: note.signer.sig_pk,
            at: told.seen_at.min(now_secs),
            anchor: LogAnchor {
                vault_id: told.vault_id,
                len: told.len,
                head: told.head,
            },
        })
    }

    fn is_shown_in(&self, log: &Chain) -> bool {
        self.anchor.check(log).is_ok()
    }
}

struct Notes(Vec<Told>);

impl Notes {
    async fn read(
        relay: &RelayClient,
        who: &Identity,
        ids: VaultIds,
        state: &VaultState,
        now_secs: u64,
    ) -> Result<Self, NodeError> {
        let notes = relay.notes(who, ids.label).await?;
        Ok(Self(
            notes
                .iter()
                .filter_map(|note| Signed::<LeaveNote>::from_bytes(note).ok())
                .filter(|note| state.descriptor.member(&note.signer.sig_pk).is_some())
                .take(state.descriptor.members.len())
                .filter_map(|note| Told::read(note, ids, now_secs))
                .collect(),
        ))
    }

    fn all_shown_in(&self, log: &Chain) -> bool {
        self.0.iter().all(|note| note.is_shown_in(log))
    }

    fn heard_from(&self, member: [u8; 32], before: &Contact, log: &Chain, now_secs: u64) -> Heard {
        let note = self.0.iter().find(|note| note.member == member);
        Heard {
            member,
            at: note
                .map(|note| note.at)
                .max(before.last_heard(&member))
                .map(|at| at.min(now_secs)),
            knows_other_entries: note.is_some_and(|note| !note.is_shown_in(log)),
        }
    }
}

fn own(error: ChainError) -> NodeError {
    NodeError::Protocol(error.to_string())
}

fn is_due(last: u64, every: u64, now_secs: u64) -> bool {
    now_secs.abs_diff(last) >= every
}

fn begin(files: &VaultFiles, members: Vec<[u8; 32]>, now_secs: u64) -> Result<Contact, NodeError> {
    let mut contact = Contact::kept(files).map_err(own)?.unwrap_or_default();
    if contact.since == 0 || contact.since > now_secs {
        contact.since = now_secs;
        if contact.others.is_empty() {
            contact.others = members.into_iter().map(Heard::nothing_from).collect();
        }
        keep(files, &contact)?;
    }
    Ok(contact)
}

fn keep(files: &VaultFiles, contact: &Contact) -> Result<(), NodeError> {
    files.keep_record(state_dir::CONTACT, contact).map_err(own)
}

fn members_but(state: &VaultState, me: Option<[u8; 32]>) -> Vec<[u8; 32]> {
    state
        .descriptor
        .members
        .iter()
        .map(|member| member.identity.sig_pk)
        .filter(|member| Some(*member) != me)
        .collect()
}

pub(crate) async fn keep_in_touch(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    files: &VaultFiles,
    (log, state): (&Chain, &VaultState),
    now_secs: u64,
) -> Result<(), NodeError> {
    let others = members_but(state, Some(me.public().sig_pk));
    let mut contact = begin(files, others.clone(), now_secs)?;
    if is_due(contact.left_at, NOTE_EVERY_SECS, now_secs) {
        let anchor = LogAnchor::of(log);
        match relay
            .leave_note(me, material.label(), &anchor, now_secs)
            .await
        {
            Ok(()) => {
                contact.left_at = now_secs;
                keep(files, &contact)?;
            }
            Err(error) => tracing::warn!("leaving a note for the other members: {error}"),
        }
    }
    if !is_due(contact.read_at, READ_EVERY_SECS, now_secs) {
        return Ok(());
    }
    let notes = Notes::read(relay, me, material.ids(), state, now_secs).await?;
    let newer = match notes.all_shown_in(log) {
        true => None,
        false => Some(Box::pin(node::load_state(relay, me, material)).await?),
    };
    let log = newer.as_ref().map_or(log, |(log, _)| log);
    contact.hear(&notes, others, log, now_secs);
    keep(files, &contact)
}

pub(crate) async fn listen(
    relay: &RelayClient,
    reader: &Identity,
    view: &ViewMaterial,
    files: &VaultFiles,
    (log, state): (&Chain, &VaultState),
    now_secs: u64,
) -> Result<(), NodeError> {
    let others = members_but(state, None);
    let mut contact = begin(files, others.clone(), now_secs)?;
    if !is_due(contact.read_at, READ_EVERY_SECS, now_secs) {
        return Ok(());
    }
    let notes = Notes::read(relay, reader, view.ids(), state, now_secs).await?;
    let newer = match notes.all_shown_in(log) {
        true => None,
        false => Some(Box::pin(load_view(relay, reader, view)).await?),
    };
    let log = newer.as_ref().map_or(log, |(log, _)| log);
    contact.hear(&notes, others, log, now_secs);
    keep(files, &contact)
}
