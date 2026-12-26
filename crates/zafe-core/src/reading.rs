use zafe_bonsai::{
    keys::{MemberKey, MemberSeed},
    spending::REORG_MARGIN_BLOCKS,
    vault::Vault,
};
use zafe_proto::{Identity, MailboxId};

use crate::{
    chain_access::{ChainServer, VaultFiles},
    changes::ChangeStatus,
    member_keys::member_seed,
    payments::{
        facts_from_copy, facts_to_cancel, next_vaults, note_changes, own_key, read_facts, Facts,
        PayError, VaultKeys,
    },
    state_dir,
    vault::{LoggedPayment, MemberInfo, VaultState},
};

pub(crate) trait OwnKey {
    fn key_in(&self, vault: &Vault) -> Result<MemberKey, PayError>;
}

impl OwnKey for MemberSeed {
    fn key_in(&self, vault: &Vault) -> Result<MemberKey, PayError> {
        own_key(vault, self)
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Viewer {
    pub(crate) id: [u8; 32],
    seed_fingerprint: [u8; 32],
    signs: bool,
}

impl Viewer {
    pub(crate) fn member(me: &Identity) -> Self {
        Self {
            id: me.public().sig_pk,
            seed_fingerprint: member_seed(me).fingerprint(),
            signs: true,
        }
    }

    pub(crate) fn computer_of(owner: &MemberInfo) -> Self {
        Self {
            id: owner.identity.sig_pk,
            seed_fingerprint: owner.keys.seed_fingerprint,
            signs: false,
        }
    }

    pub(crate) fn can_sign_for(&self, vault: &Vault) -> bool {
        self.signs && self.key_in(vault).is_ok()
    }
}

impl OwnKey for Viewer {
    fn key_in(&self, vault: &Vault) -> Result<MemberKey, PayError> {
        vault
            .members()
            .iter()
            .find(|member| member.seed_fingerprint == self.seed_fingerprint)
            .copied()
            .ok_or_else(|| PayError::BadVault("this member has no key in it".into()))
    }
}

#[derive(Default)]
pub(crate) struct Past {
    pub(crate) states: Vec<VaultState>,
    pub(crate) before: Option<MailboxId>,
    pub(crate) is_unread: bool,
}

#[derive(Clone, Copy)]
pub(crate) struct Asked {
    pub(crate) now_secs: u64,
    pub(crate) chain_copy_will_do: bool,
}

pub struct Reading {
    pub(crate) viewer: Viewer,
    pub(crate) files: VaultFiles,
    pub(crate) state: VaultState,
    pub(crate) facts: Facts,
    pub(crate) earlier: Vec<VaultState>,
    pub(crate) before: Option<MailboxId>,
    pub(crate) is_unread: bool,
}

impl Reading {
    pub fn may_go_out_until(&self, payment: &LoggedPayment) -> Option<u32> {
        self.facts
            .may_have_run_out(payment)
            .then(|| self.height_past(payment.live.expiry))
    }

    pub(crate) fn height_past(&self, expiry: u32) -> u32 {
        let after_the_line = expiry
            .saturating_add(REORG_MARGIN_BLOCKS + 1)
            .saturating_sub(self.facts.view.surely_reached);
        self.facts.height().saturating_add(after_the_line)
    }

    pub(crate) async fn open<S: ChainServer>(
        server: &mut S,
        keys: VaultKeys<'_>,
        viewer: Viewer,
        state: VaultState,
        past: Past,
        files: &VaultFiles,
        asked: Asked,
    ) -> Result<Self, PayError> {
        let now_secs = asked.now_secs;
        let known: Vec<[u8; 32]> = files.record(state_dir::MOVED_TO)?.unwrap_or_default();
        let next = next_vaults(&state, &known);
        let mut facts = match asked.chain_copy_will_do {
            true => facts_to_cancel(server, keys, next, files, now_secs).await?,
            false => read_facts(server, keys, next, files, now_secs).await?,
        };
        facts = facts.seen_by(viewer);
        let done: Vec<[u8; 32]> = state
            .changes
            .iter()
            .filter(|change| {
                matches!(
                    facts.change_status(&state, change),
                    ChangeStatus::Done { .. }
                )
            })
            .map(|change| change.id)
            .collect();
        if done != known && !facts.view.is_a_copy {
            files.keep_record(state_dir::MOVED_TO, &done)?;
            let next = next_vaults(&state, &done);
            facts = match asked.chain_copy_will_do {
                true => facts_to_cancel(server, keys, next, files, now_secs).await?,
                false => read_facts(server, keys, next, files, now_secs).await?,
            };
            facts = facts.seen_by(viewer);
        }
        note_changes(&mut facts, &state, files)?;
        facts.count_what_was_approved_before(&past.states);
        Ok(Self {
            viewer,
            files: files.clone(),
            state,
            facts,
            earlier: past.states,
            before: past.before,
            is_unread: past.is_unread,
        })
    }

    pub(crate) fn from_copy(
        keys: VaultKeys<'_>,
        viewer: Viewer,
        state: VaultState,
        past: Past,
        files: &VaultFiles,
    ) -> Result<Option<Self>, PayError> {
        let known: Vec<[u8; 32]> = files.record(state_dir::MOVED_TO)?.unwrap_or_default();
        let next = next_vaults(&state, &known);
        Ok(facts_from_copy(keys, next, files, None)?.map(|facts| Self {
            viewer,
            files: files.clone(),
            state,
            facts: facts.seen_by(viewer),
            earlier: past.states,
            before: past.before,
            is_unread: past.is_unread,
        }))
    }
}
