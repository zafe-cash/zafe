use zafe_proto::{Identity, IdentityPublic};
use zeroize::Zeroizing;

use super::{
    computer::{check_view, load_view, needs_copy, next_views},
    draft, next_context, read, LinkError,
};
use crate::{
    chain_access::{ChainServer, VaultFiles},
    contact::listen,
    moves::normalize_relay_url,
    node::{load_log, read_next_log, state_in_copy, NodeError},
    payments::{address_for, PayError, VaultKeys},
    pq::PqKeys,
    reading::{Asked, Past, Reading, Viewer},
    relay_client::RelayClient,
    state_dir,
    vault::{log_key_hash, next_label, VaultState},
    view::ViewMaterial,
};

pub struct Computer<'a> {
    pub relay: &'a RelayClient,
    pub me: &'a Identity,
    pub view: &'a ViewMaterial,
    pub files: &'a VaultFiles,
    pub earlier_files: Option<&'a VaultFiles>,
}

fn seen_by(owner: &IdentityPublic, state: &VaultState) -> Result<Viewer, PayError> {
    let member = state.descriptor.member(&owner.sig_pk);
    Ok(Viewer::computer_of(
        member.ok_or(NodeError::Link(LinkError::OwnerLeft))?,
    ))
}

impl Computer<'_> {
    fn policies(&self) -> Result<Vec<Vec<u8>>, PayError> {
        self.view
            .descriptor
            .policies()
            .map_err(|error| PayError::BadVault(error.to_string()))
    }

    fn past(&self) -> Past {
        Past {
            states: self
                .view
                .earlier()
                .into_iter()
                .filter_map(|view| {
                    state_in_copy(self.relay, view.descriptor.vault_id, &view.log_key())
                        .ok()
                        .flatten()
                })
                .collect(),
            before: self
                .view
                .before
                .as_ref()
                .map(|view| view.descriptor.vault_id),
            is_unread: false,
        }
    }

    async fn read_with<S: ChainServer>(
        &self,
        state: VaultState,
        server: &mut S,
        now_secs: u64,
    ) -> Result<Reading, PayError> {
        if let Some(earlier) = self.earlier_files {
            self.files.take_clock_of(earlier)?;
        }
        let policies = self.policies()?;
        let keys = VaultKeys {
            descriptor: &self.view.descriptor,
            policies: &policies,
        };
        let viewer = seen_by(&self.view.owner, &state)?;
        let asked = Asked {
            now_secs,
            chain_copy_will_do: false,
        };
        Reading::open(server, keys, viewer, state, self.past(), self.files, asked).await
    }

    fn seen_in_copy(&self, state: VaultState) -> Result<Option<Reading>, PayError> {
        let policies = self.policies()?;
        let keys = VaultKeys {
            descriptor: &self.view.descriptor,
            policies: &policies,
        };
        let viewer = seen_by(&self.view.owner, &state)?;
        Reading::from_copy(keys, viewer, state, self.past(), self.files)
    }

    pub async fn read<S: ChainServer>(
        &self,
        server: &mut S,
        now_secs: u64,
    ) -> Result<Reading, PayError> {
        let (log, state) = Box::pin(load_view(self.relay, self.me, self.view)).await?;
        let seen = (&log, &state);
        let heard = Box::pin(listen(
            self.relay, self.me, self.view, self.files, seen, now_secs,
        ))
        .await;
        if let Err(error) = heard {
            tracing::warn!("reading the members' notes: {error}");
        }
        let mut reading = Box::pin(self.read_with(state, server, now_secs)).await?;
        self.still_ours(&reading)?;
        if let (Some(before), false) = (&self.view.before, reading.waiting_before().is_empty()) {
            let there = self.relay.at(&before.relay.url);
            match Box::pin(load_log(&there, self.me, before.ids(), &before.log_key())).await {
                Ok(_) => reading.earlier = self.past().states,
                Err(error) => tracing::warn!("reading the earlier vault's log: {error}"),
            }
        }
        Ok(reading)
    }

    fn still_ours(&self, reading: &Reading) -> Result<(), PayError> {
        let Some(change) = reading.has_moved() else {
            return Ok(());
        };
        let is_settled = reading
            .follows_at(change)
            .is_some_and(|at| reading.chain().known_to().covers(at));
        if !reading.chain().clock.is_sure() || !is_settled {
            return Ok(());
        }
        Err(
            NodeError::Link(match change.stays(&self.view.owner.sig_pk) {
                true => LinkError::PhoneFirst,
                false => LinkError::OwnerLeft,
            })
            .into(),
        )
    }

    pub fn last_seen(&self) -> Result<Option<Reading>, PayError> {
        let ids = self.view.ids();
        match state_in_copy(self.relay, ids.vault, &self.view.log_key())? {
            Some(state) => self.seen_in_copy(state),
            None => Ok(None),
        }
    }

    fn joined_with_this_vault(&self) -> Result<bool, PayError> {
        let descriptor = &self.view.descriptor;
        let earlier = descriptor
            .earlier_vaults()
            .map_err(|error| PayError::BadVault(error.to_string()))?;
        let owner = descriptor
            .member(&self.view.owner.sig_pk)
            .map(|member| member.keys.seed_fingerprint);
        Ok(earlier.last().is_some_and(|vault| {
            !vault
                .members()
                .iter()
                .any(|member| Some(member.seed_fingerprint) == owner)
        }))
    }

    pub async fn known_address(&self) -> Result<Option<String>, PayError> {
        let (_, state) = Box::pin(load_view(self.relay, self.me, self.view)).await?;
        self.still_current()?;
        let address = address_for(&state, &self.view.owner.sig_pk)?;
        let required = state.vault.required();
        let may_have_moved = state
            .changes
            .iter()
            .any(|change| change.approved(required).is_some());
        if may_have_moved {
            return Ok(None);
        }
        let has_changes = !state.changes.is_empty();
        let has_joined = self.joined_with_this_vault()?;
        if !has_changes && !has_joined {
            return Ok(Some(address));
        }
        let Some(reading) = self.seen_in_copy(state)? else {
            return Ok((!has_joined).then_some(address));
        };
        if reading.has_moved().is_some() {
            return Err(NodeError::Link(LinkError::PhoneFirst).into());
        }
        Ok((!has_joined || reading.is_in_effect()).then_some(address))
    }

    pub fn address_by(&self, reading: &Reading) -> Result<String, PayError> {
        self.still_current()?;
        if !reading.chain().clock.is_sure() {
            return Err(PayError::OffTheClock);
        }
        if reading.has_moved().is_some() {
            return Err(NodeError::Link(LinkError::PhoneFirst).into());
        }
        if self.joined_with_this_vault()? && !reading.is_in_effect() {
            return Err(NodeError::NotReady("the vault isn't in use yet".into()).into());
        }
        address_for(&reading.state, &self.view.owner.sig_pk)
    }

    fn still_current(&self) -> Result<(), PayError> {
        let moved: Option<Vec<[u8; 32]>> = self.files.record(state_dir::MOVED_TO)?;
        match moved.is_none_or(|changes| changes.is_empty()) {
            true => Ok(()),
            false => Err(NodeError::Link(LinkError::PhoneFirst).into()),
        }
    }

    pub async fn send_draft(&self, uri: &str, now_secs: u64) -> Result<(), PayError> {
        self.still_current()?;
        let (owner, label) = (&self.view.owner, self.view.label());
        Ok(draft::send_draft(self.relay, self.me, owner, label, uri, now_secs).await?)
    }

    pub async fn follow<S: ChainServer>(
        &self,
        server: &mut S,
        now_secs: u64,
    ) -> Result<ViewMaterial, PayError> {
        needs_copy(self.relay)?;
        let (me, view) = (self.me, self.view);
        let old = view.ids();
        let inbox = read(self.relay, me, old.label, &view.owner).await?;
        let context = next_context(me.public(), &view.owner, old);
        let keys = PqKeys::derive(me.seeds());
        let next = next_views(&inbox)
            .filter_map(|sealed| keys.open(&context, sealed).ok().map(Zeroizing::new))
            .find_map(|plain| ViewMaterial::from_bytes(&plain).ok())
            .ok_or(NodeError::Link(LinkError::NothingToFollow))?;
        let (_, state) = Box::pin(load_log(self.relay, me, old, &view.log_key())).await?;
        check_view(view, &state)?;
        let reading = Box::pin(self.read_with(state, server, now_secs)).await?;
        self.check_next(&reading, &next)?;
        let there = self.relay.at(&next.relay.url);
        Box::pin(read_next_log(&there, me, &next.descriptor, &next.log_key())).await?;
        Ok(ViewMaterial {
            before: Some(Box::new(view.clone())),
            ..next
        })
    }

    fn check_next(&self, reading: &Reading, next: &ViewMaterial) -> Result<(), PayError> {
        if !reading.chain().clock.is_sure() {
            return Err(PayError::OffTheClock);
        }
        let known_to = reading.chain().known_to();
        let change = reading
            .has_moved()
            .filter(|change| {
                reading
                    .follows_at(change)
                    .is_some_and(|at| known_to.covers(at))
            })
            .ok_or_else(|| {
                NodeError::NotReady("the vault's money hasn't settled with its new members".into())
            })?;
        let bad = |why: &str| NodeError::Link(LinkError::BadMaterial(why.into()));
        let formed = change
            .formed
            .as_ref()
            .ok_or_else(|| bad("the change names no vault"))?;
        let owner = self.view.owner;
        if !change.stays(&owner.sig_pk) {
            return Err(NodeError::Link(LinkError::OwnerLeft).into());
        }
        let key = next.log_key();
        let is_the_one = next.descriptor == formed.descriptor
            && next.descriptor.member_identities().contains(&owner)
            && next.owner == owner
            && next.before.is_none();
        let is_there = log_key_hash(&key) == formed.log_key_hash
            && next.label() == next_label(&key)
            && normalize_relay_url(&next.relay.url).as_deref() == Some(&change.terms.relay_url);
        match is_the_one && is_there {
            true => Ok(()),
            false => Err(bad("not the vault its members moved to").into()),
        }
    }
}
