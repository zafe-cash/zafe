use rand_core::{CryptoRng, RngCore};
use serde::{Deserialize, Serialize};
use zafe_proto::{
    envelope::ReplayGuard, Chain, Identity, IdentityPublic, IdentitySeeds, Kind, MailboxId,
};

use super::{
    ack, hello_mac_ok, key_nonce, material_context, read, send, words, Inbox, LinkCode, LinkError,
    LinkMessage, MaterialBody, CODE_LIFETIME_SECS,
};
use crate::{
    node::{load_log, read_log_verified, record_reach, save_copy, NodeError, VaultIds},
    pq::PqKeys,
    relay_client::{RelayClient, RelayClientError},
    vault::VaultState,
    view::ViewMaterial,
};

pub struct PendingLink {
    identity: Identity,
    code: LinkCode,
}

impl PendingLink {
    pub fn new<R: RngCore + CryptoRng>(
        server: &str,
        now: u64,
        rng: &mut R,
    ) -> Result<Self, NodeError> {
        let identity = Identity::generate(rng);
        let mut secret = [0u8; 32];
        rng.fill_bytes(&mut secret);
        Self::from_parts(
            identity.seeds().clone(),
            secret,
            server,
            now + CODE_LIFETIME_SECS,
        )
    }

    pub fn from_parts(
        seeds: IdentitySeeds,
        secret: [u8; 32],
        server: &str,
        expires: u64,
    ) -> Result<Self, NodeError> {
        let server = crate::moves::normalize_relay_url(server).ok_or(LinkError::BadCode)?;
        let pq = PqKeys::derive(&seeds);
        let identity = Identity::from_seeds(seeds);
        let code = LinkCode {
            reader: *identity.public(),
            pq_key_hash: pq.public().hash(),
            secret,
            server,
            expires,
            device: super::Device::Other,
        };
        Ok(Self { identity, code })
    }

    pub fn with_device(mut self, device: super::Device) -> Self {
        self.code.device = device;
        self
    }

    pub fn identity(&self) -> &Identity {
        &self.identity
    }

    pub fn code(&self) -> &LinkCode {
        &self.code
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Pinned {
    pub member: IdentityPublic,
    pub ids: VaultIds,
    pub words: String,
}

impl Pinned {
    pub fn words_match(self) -> Confirmed {
        Confirmed(self)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Confirmed(Pinned);

impl Confirmed {
    pub fn pinned(&self) -> &Pinned {
        &self.0
    }
}

pub const MAX_MAILBOXES: usize = 16;

struct Hello {
    cursor: u64,
    member: IdentityPublic,
    ids: VaultIds,
}

async fn scan_hellos(relay: &RelayClient, link: &PendingLink) -> Result<Vec<Hello>, NodeError> {
    let (me, code) = (&link.identity, &link.code);
    let mut found = Vec::new();
    let labels = relay.mailboxes(me).await?;
    if labels.len() > MAX_MAILBOXES {
        return Err(LinkError::Contested.into());
    }
    for label in labels {
        let mut dropped = Vec::new();
        let mut guard = ReplayGuard::default();
        let mut pages = relay.inbox_pages(me, label, 0);
        while let Some(page) = pages.next().await? {
            for (c, envelope) in page {
                let h = &envelope.header;
                if h.mailbox != label || h.kind != Kind::LinkHello {
                    continue;
                }
                let claimed = IdentityPublic {
                    sig_pk: h.from,
                    enc_pk: [0; 32],
                };
                if envelope.verify(&claimed).is_err() || guard.check_and_record(h).is_err() {
                    dropped.push(c);
                    continue;
                }
                let hello = envelope
                    .open(me, &claimed)
                    .ok()
                    .and_then(|b| LinkMessage::from_padded(&b).ok());
                match hello {
                    Some(LinkMessage::Hello {
                        member,
                        vault_id,
                        label: said,
                        mac,
                    }) if member.sig_pk == h.from && said == label => {
                        let ids = VaultIds {
                            vault: vault_id,
                            label,
                        };
                        if hello_mac_ok(code, &member, ids, &mac) {
                            found.push(Hello {
                                cursor: c,
                                member,
                                ids,
                            });
                        } else {
                            dropped.push(c);
                        }
                    }
                    _ => dropped.push(c),
                }
            }
        }
        ack(relay, me, label, &dropped).await?;
    }
    Ok(found)
}

fn check_server(relay: &RelayClient, code: &LinkCode) -> Result<(), NodeError> {
    if code.listens_on(relay.base_url()) {
        return Ok(());
    }
    Err(LinkError::OtherServer {
        vault: crate::moves::relay_host(relay.base_url()),
        code: crate::moves::relay_host(&code.server),
    }
    .into())
}

pub async fn await_hello(
    relay: &RelayClient,
    link: &PendingLink,
    now: u64,
) -> Result<Option<Pinned>, NodeError> {
    let (me, code) = (&link.identity, &link.code);
    if code.expired(now) {
        return Err(LinkError::Expired.into());
    }
    check_server(relay, code)?;
    let found = scan_hellos(relay, link).await?;
    let mut senders: Vec<(IdentityPublic, VaultIds)> =
        found.iter().map(|h| (h.member, h.ids)).collect();
    senders.sort();
    senders.dedup();
    let [(member, ids)] = senders.as_slice() else {
        return match senders.len() {
            0 => Ok(None),
            _ => Err(LinkError::Contested.into()),
        };
    };
    let members = relay.members(me, ids.label).await?;
    if !members.members.contains(member) {
        return Err(LinkError::BadMaterial("the phone isn't a member of its vault".into()).into());
    }
    let pq = PqKeys::derive(me.seeds());
    let nonce = key_nonce(me, member, *ids);
    let key = LinkMessage::Key {
        pq_key: pq.public().to_bytes(),
        nonce,
    };
    send(relay, me, member, ids.label, &key).await?;
    let cursors: Vec<u64> = found.iter().map(|h| h.cursor).collect();
    ack(relay, me, ids.label, &cursors).await?;
    Ok(Some(Pinned {
        member: *member,
        ids: *ids,
        words: words(code, member, *ids, &nonce),
    }))
}

pub async fn await_material(
    relay: &RelayClient,
    link: &PendingLink,
    confirmed: &Confirmed,
) -> Result<Option<ViewMaterial>, NodeError> {
    let pinned = confirmed.pinned();
    check_server(relay, &link.code)?;
    needs_copy(relay)?;
    let again = scan_hellos(relay, link).await?;
    if again
        .iter()
        .any(|h| h.member != pinned.member || h.ids != pinned.ids)
    {
        return Err(LinkError::Contested.into());
    }
    let repeats: Vec<u64> = again.iter().map(|h| h.cursor).collect();
    ack(relay, &link.identity, pinned.ids.label, &repeats).await?;
    let me = &link.identity;
    let label = pinned.ids.label;
    let inbox = read(relay, me, label, &pinned.member).await?;
    ack(relay, me, label, &inbox.dropped).await?;
    let Some(received) = inbox
        .messages
        .iter()
        .find(|r| matches!(r.message, LinkMessage::Material { .. }))
    else {
        return Ok(None);
    };
    let LinkMessage::Material { sealed } = &received.message else {
        return Ok(None);
    };
    let bad = |why: &str| NodeError::from(LinkError::BadMaterial(why.into()));
    let context = material_context(&link.code.reader, &pinned.member, pinned.ids);
    let body = PqKeys::derive(me.seeds())
        .open(&context, sealed)
        .map_err(|_| bad("not sealed to this computer"))?;
    let body: MaterialBody =
        postcard::from_bytes(&zeroize::Zeroizing::new(body)).map_err(|_| bad("malformed"))?;
    let view = ViewMaterial::from_bytes(&body.view)?;
    if view.ids() != pinned.ids || view.owner != pinned.member || view.before.is_some() {
        return Err(bad("another vault or another phone"));
    }
    if !link.code.listens_on(&view.relay.url) {
        return Err(bad("another server"));
    }
    if body.anchor.vault_id != pinned.ids.vault || body.anchor.len == 0 {
        return Err(bad("no history to check against"));
    }
    let (chain, state, _) = read_log_verified(relay, me, view.ids(), &view.log_key()).await?;
    body.anchor.check(&chain)?;
    check_view(&view, &state)?;
    save_copy(relay, &chain)?;
    ack(relay, me, label, &[received.cursor]).await?;
    Ok(Some(view))
}

pub async fn abandon(
    relay: &RelayClient,
    link: &PendingLink,
    pinned: Option<&Pinned>,
) -> Result<(), NodeError> {
    let me = &link.identity;
    let listed = relay.mailboxes(me).await?;
    let mut labels: Vec<_> = pinned.map(|p| p.ids.label).into_iter().collect();
    labels.extend(listed.into_iter().take(MAX_MAILBOXES));
    for label in labels {
        match relay.revoke_reader(me, label, me.public().sig_pk).await {
            Ok(()) | Err(RelayClientError::Status { status: 403, .. }) => {}
            Err(e) => return Err(e.into()),
        }
    }
    Ok(())
}

pub(super) fn needs_copy(relay: &RelayClient) -> Result<(), NodeError> {
    match relay.log_cache() {
        Some(_) => Ok(()),
        None => Err(NodeError::Protocol(
            "a linked computer keeps its own copy of the vault log".into(),
        )),
    }
}

pub(super) fn check_view(view: &ViewMaterial, state: &VaultState) -> Result<(), NodeError> {
    if state.descriptor != view.descriptor {
        return Err(NodeError::Protocol(
            "the vault log belongs to another vault".into(),
        ));
    }
    if !state.descriptor.member_identities().contains(&view.owner) {
        return Err(LinkError::OwnerLeft.into());
    }
    if let Some(moved) = state.moved() {
        let t = &moved.target;
        if !(view.relay.label == t.label && crate::link::same_relay(&view.relay.url, &t.relay)) {
            return Err(LinkError::Moved {
                to: crate::moves::relay_host(&t.relay),
            }
            .into());
        }
    }
    Ok(())
}

pub(super) struct MovedNotice {
    url: String,
    label: MailboxId,
}

fn moved_notice(inbox: &Inbox, view: &ViewMaterial) -> Option<MovedNotice> {
    inbox.messages.iter().rev().find_map(|r| match &r.message {
        LinkMessage::Moved { to, label } => {
            let url = crate::moves::normalize_relay_url(to)?;
            let here = crate::moves::normalize_relay_url(&view.relay.url);
            (here.as_deref() != Some(url.as_str()) || *label != view.label()).then(|| MovedNotice {
                url: url.trim_end_matches('/').to_owned(),
                label: *label,
            })
        }
        _ => None,
    })
}

pub(super) fn next_views(inbox: &Inbox) -> impl Iterator<Item = &[u8]> {
    inbox
        .messages
        .iter()
        .rev()
        .filter_map(|r| match &r.message {
            LinkMessage::NextVault { sealed } => Some(sealed.as_slice()),
            _ => None,
        })
}

pub async fn follow_moved(
    relay: &RelayClient,
    me: &Identity,
    view: &ViewMaterial,
) -> Result<ViewMaterial, NodeError> {
    needs_copy(relay)?;
    let inbox = read(relay, me, view.label(), &view.owner).await?;
    let notice = moved_notice(&inbox, view).ok_or(LinkError::NothingToFollow)?;
    let next = ViewMaterial {
        relay: crate::view::ViewRelay {
            url: notice.url.clone(),
            label: notice.label,
        },
        ..view.clone()
    };
    let new = relay.at(&notice.url);
    let (_, state) = load_log(&new, me, next.ids(), &next.log_key()).await?;
    let switched = state.moved().is_some_and(|m| {
        m.target.label == notice.label
            && crate::moves::normalize_relay_url(&m.target.relay)
                == crate::moves::normalize_relay_url(&notice.url)
    });
    if !switched {
        return Err(NodeError::Protocol(
            "the new server's log doesn't show the vault moving there".into(),
        ));
    }
    check_view(&next, &state)?;
    Ok(next)
}

pub async fn load_view(
    relay: &RelayClient,
    me: &Identity,
    view: &ViewMaterial,
) -> Result<(Chain, VaultState), NodeError> {
    let result = Box::pin(load_view_inner(relay, me, view)).await;
    record_reach(relay, view.descriptor.vault_id, &result);
    result
}

async fn load_view_inner(
    relay: &RelayClient,
    me: &Identity,
    view: &ViewMaterial,
) -> Result<(Chain, VaultState), NodeError> {
    needs_copy(relay)?;
    let inbox = read(relay, me, view.label(), &view.owner).await?;
    if let Some(notice) = moved_notice(&inbox, view) {
        return Err(LinkError::Moved {
            to: crate::moves::relay_host(&notice.url),
        }
        .into());
    }
    if next_views(&inbox).next().is_some() {
        return Err(LinkError::NewMembers.into());
    }
    let (chain, state) = load_log(relay, me, view.ids(), &view.log_key()).await?;
    check_view(view, &state)?;
    Ok((chain, state))
}

pub async fn unlink(
    relay: &RelayClient,
    me: &Identity,
    view: &ViewMaterial,
) -> Result<(), NodeError> {
    let mut first_error = let_go(relay, me, view.label()).await.err();
    match relay.mailboxes(me).await {
        Ok(labels) => {
            for label in labels.into_iter().take(MAX_MAILBOXES) {
                if let Err(error) = let_go(relay, me, label).await {
                    first_error.get_or_insert(error);
                }
            }
        }
        Err(error) => {
            first_error.get_or_insert(error);
        }
    }
    let is_elsewhere =
        |before: &&ViewMaterial| !super::same_relay(&before.relay.url, relay.base_url());
    for before in view.earlier().into_iter().filter(is_elsewhere) {
        let there = relay.at(&before.relay.url);
        if let Err(error) = let_go(&there, me, before.label()).await {
            tracing::debug!("unlinking in an earlier mailbox: {error}");
        }
    }
    first_error.map_or(Ok(()), |error| Err(error.into()))
}

async fn let_go(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
) -> Result<(), RelayClientError> {
    match relay.revoke_reader(me, label, me.public().sig_pk).await {
        Err(RelayClientError::ReaderRevoked | RelayClientError::Status { status: 403, .. }) => {
            Ok(())
        }
        other => other,
    }
}
