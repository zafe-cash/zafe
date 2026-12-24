use std::{fs, path::Path};

use serde::{Deserialize, Serialize};
use zafe_proto::{
    relay::ReaderInfo,
    version::{self, Format},
    Identity, IdentityPublic, MailboxId,
};

use super::{
    ack, hello_mac, material_context, next_context, read, send, words, LinkCode, LinkError,
    LinkMessage, MaterialBody, CODE_CLOCK_SKEW_SECS,
};
use crate::{
    file_key::FileKey,
    node::{load_state, LogAnchor, NodeError, VaultIds, VaultMaterial},
    pq::PqPublic,
    relay_client::{RelayClient, RelayClientError},
    state_dir,
    vault::next_label,
    view::{ViewMaterial, ViewRelay},
};

pub fn view_of(material: &VaultMaterial, relay_url: &str, owner: &IdentityPublic) -> ViewMaterial {
    ViewMaterial {
        descriptor: material.descriptor.clone(),
        log_key_epoch: material.log_key_epoch,
        log_key: material.log_key,
        relay: ViewRelay {
            url: relay_url.trim_end_matches('/').to_owned(),
            label: material.label(),
        },
        owner: *owner,
        before: None,
    }
}

pub fn check_code(code: &LinkCode, relay: &RelayClient, now: u64) -> Result<(), NodeError> {
    if code.expired(now.saturating_sub(CODE_CLOCK_SKEW_SECS)) {
        return Err(LinkError::Expired.into());
    }
    if !code.listens_on(relay.base_url()) {
        return Err(LinkError::OtherServer {
            vault: crate::moves::relay_host(relay.base_url()),
            code: crate::moves::relay_host(&code.server),
        }
        .into());
    }
    Ok(())
}

#[derive(Serialize, Deserialize)]
struct PendingGrant {
    label: MailboxId,
    reader: IdentityPublic,
}

fn pending_key(me: &Identity, material: &VaultMaterial) -> FileKey {
    FileKey::derive(&me.seeds().to_bytes(), &material.descriptor.vault_id)
}

fn io(e: std::io::Error) -> NodeError {
    NodeError::Io(e.to_string())
}

fn pending_dir(dir: &Path, material: &VaultMaterial) -> std::path::PathBuf {
    dir.join(state_dir::LINK_PENDING)
        .join(hex::encode(material.descriptor.vault_id))
}

fn pending_path(
    dir: &Path,
    material: &VaultMaterial,
    reader: &[u8; 32],
) -> (std::path::PathBuf, String) {
    let name = hex::encode(reader);
    (pending_dir(dir, material).join(&name), name)
}

fn keep_pending(
    dir: &Path,
    me: &Identity,
    material: &VaultMaterial,
    reader: &IdentityPublic,
) -> Result<(), NodeError> {
    let (path, name) = pending_path(dir, material, &reader.sig_pk);
    let record = PendingGrant {
        label: material.label(),
        reader: *reader,
    };
    let sealed =
        pending_key(me, material).seal(&name, &version::encode(Format::LinkPending, &record)?);
    fs::create_dir_all(pending_dir(dir, material)).map_err(io)?;
    crate::durable::write(&path, &sealed).map_err(io)
}

fn forget_pending(
    dir: &Path,
    material: &VaultMaterial,
    reader: &[u8; 32],
) -> Result<(), NodeError> {
    match crate::durable::remove(&pending_path(dir, material, reader).0) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        other => other.map_err(io),
    }
}

pub fn pending_grants(
    dir: &Path,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<Vec<IdentityPublic>, NodeError> {
    let folder = pending_dir(dir, material);
    let entries = match fs::read_dir(&folder) {
        Ok(e) => e,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(io(e)),
    };
    let key = pending_key(me, material);
    let unreadable = || NodeError::Protocol("a pending computer link can't be read".into());
    let mut out = Vec::new();
    for entry in entries {
        let entry = entry.map_err(io)?;
        let name = entry.file_name().into_string().map_err(|_| unreadable())?;
        if name.contains('.') {
            continue;
        }
        let bytes = fs::read(entry.path()).map_err(io)?;
        let plain = key.open(&name, &bytes).ok_or_else(unreadable)?;
        let record: PendingGrant = version::decode(Format::LinkPending, &plain)?;
        if hex::encode(record.reader.sig_pk) != name {
            return Err(unreadable());
        }
        out.push(record.reader);
    }
    out.sort();
    Ok(out)
}

pub async fn revoke_pending(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    dir: &Path,
) -> Result<usize, NodeError> {
    settle_pending(relay, me, material, dir, &[]).await
}

pub async fn settle_pending(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    dir: &Path,
    linked: &[[u8; 32]],
) -> Result<usize, NodeError> {
    let mut settled = 0;
    let mut first_error = None;
    for vault in [material].into_iter().chain(material.earlier()) {
        let pending = match pending_grants(dir, me, vault) {
            Ok(pending) => pending,
            Err(error) => {
                first_error.get_or_insert(error);
                continue;
            }
        };
        for reader in pending {
            let is_linked = linked.contains(&reader.sig_pk);
            let ended = match is_linked {
                true => Ok(()),
                false => end_pending(relay, me, material, &reader.sig_pk, dir).await,
            };
            match ended.and_then(|()| forget_pending(dir, vault, &reader.sig_pk)) {
                Ok(()) => settled += 1,
                Err(error) => {
                    first_error.get_or_insert(error);
                }
            }
        }
    }
    first_error.map_or(Ok(settled), Err)
}

async fn end_pending(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    reader: &[u8; 32],
    dir: &Path,
) -> Result<(), NodeError> {
    match unlink(relay, me, material, reader, dir).await {
        Err(NodeError::Relay(
            RelayClientError::ReaderRevoked | RelayClientError::Status { status: 403, .. },
        )) => Ok(()),
        other => other,
    }
}

pub async fn grant(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
    dir: &Path,
    now: u64,
) -> Result<(), NodeError> {
    check_code(code, relay, now)?;
    let ids = material.ids();
    let (_, state) = load_state(relay, me, material).await?;
    if state
        .descriptor
        .member_identities()
        .iter()
        .any(|m| m.sig_pk == code.reader.sig_pk)
    {
        return Err(LinkError::BadCode.into());
    }
    keep_pending(dir, me, material, &code.reader)?;
    relay
        .grant_reader(me, ids.label, ids.vault, code.reader)
        .await?;
    let hello = LinkMessage::Hello {
        member: *me.public(),
        vault_id: ids.vault,
        label: ids.label,
        mac: hello_mac(code, me.public(), ids),
    };
    if let Err(e) = send(relay, me, &code.reader, ids.label, &hello).await {
        if relay
            .revoke_reader(me, ids.label, code.reader.sig_pk)
            .await
            .is_ok()
        {
            forget_pending(dir, material, &code.reader.sig_pk)?;
        }
        return Err(e);
    }
    Ok(())
}

async fn computer_key(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
) -> Result<Option<(PqPublic, [u8; 32], Vec<u64>)>, NodeError> {
    let label = material.label();
    let inbox = read(relay, me, label, &code.reader).await?;
    ack(relay, me, label, &inbox.dropped).await?;
    let mut cursors = Vec::new();
    let mut found: Option<(PqPublic, [u8; 32])> = None;
    for r in &inbox.messages {
        if let LinkMessage::Key { pq_key, nonce } = &r.message {
            cursors.push(r.cursor);
            let key = match PqPublic::from_bytes(pq_key) {
                Ok(k) if k.hash() == code.pq_key_hash => k,
                _ => return Err(LinkError::WrongKey.into()),
            };
            if found.as_ref().is_some_and(|(_, n)| n != nonce) {
                return Err(LinkError::Contested.into());
            }
            found = Some((key, *nonce));
        }
    }
    match found {
        Some((key, nonce)) => Ok(Some((key, nonce, cursors))),
        None => {
            let listed = relay.readers(me, label).await?;
            match listed
                .iter()
                .any(|r| r.reader.sig_pk == code.reader.sig_pk && !r.revoked)
            {
                true => Ok(None),
                false => Err(RelayClientError::ReaderRevoked.into()),
            }
        }
    }
}

pub async fn await_words(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
) -> Result<Option<String>, NodeError> {
    Ok(computer_key(relay, me, material, code)
        .await?
        .map(|(_, nonce, _)| words(code, me.public(), material.ids(), &nonce)))
}

pub async fn send_material(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
    dir: &Path,
) -> Result<bool, NodeError> {
    let label = material.label();
    let Some((key, _, keys)) = computer_key(relay, me, material, code).await? else {
        return Ok(false);
    };
    let (chain, _) = load_state(relay, me, material).await?;
    let view = view_of(material, relay.base_url(), me.public());
    let body = MaterialBody {
        view: view.to_bytes()?,
        anchor: LogAnchor::of(&chain),
    };
    let body = zeroize::Zeroizing::new(postcard::to_allocvec(&body).expect("encodable"));
    let context = material_context(&code.reader, me.public(), material.ids());
    let sealed = key.seal(&context, &body, &mut rand::rngs::OsRng);
    keep_reader_key(dir, me, &code.reader, &key)?;
    send(
        relay,
        me,
        &code.reader,
        label,
        &LinkMessage::Material { sealed },
    )
    .await?;
    if let Err(e) = forget_pending(dir, material, &code.reader.sig_pk) {
        eprintln!("link: the pending grant stays until the next sweep: {e}");
    }
    if let Err(e) = ack(relay, me, label, &keys).await {
        eprintln!("link: the computer's key stays in the inbox: {e}");
    }
    Ok(true)
}

pub async fn refuse(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
    dir: &Path,
) -> Result<(), NodeError> {
    unlink(relay, me, material, &code.reader.sig_pk, dir).await?;
    forget_pending(dir, material, &code.reader.sig_pk)
}

pub async fn unlink(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    reader: &[u8; 32],
    dir: &Path,
) -> Result<(), NodeError> {
    let was_ours = forget_reader_key(dir, reader)?;
    let revoked = relay.revoke_reader(me, material.label(), *reader).await;
    let mut was_known_before = false;
    for before in material.earlier() {
        let there = relay.at(&before.relay.url);
        match there.revoke_reader(me, before.label(), *reader).await {
            Ok(()) | Err(RelayClientError::ReaderRevoked) => was_known_before = true,
            Err(e) => tracing::debug!("unlinking in an earlier mailbox: {e}"),
        }
    }
    match revoked {
        Err(RelayClientError::Status { status: 403, .. }) if was_ours || was_known_before => Ok(()),
        other => Ok(other?),
    }
}

fn reader_file(dir: &Path, reader: &[u8; 32]) -> (std::path::PathBuf, String) {
    let name = hex::encode(reader);
    (dir.join(state_dir::LINK_READERS).join(&name), name)
}

fn reader_file_key(me: &Identity) -> FileKey {
    FileKey::derive(&me.seeds().to_bytes(), state_dir::LINK_READERS.as_bytes())
}

fn keep_reader_key(
    dir: &Path,
    me: &Identity,
    reader: &IdentityPublic,
    key: &PqPublic,
) -> Result<(), NodeError> {
    let (path, name) = reader_file(dir, &reader.sig_pk);
    let plain = version::encode(Format::LinkReader, &(reader, key.to_bytes()))?;
    fs::create_dir_all(dir.join(state_dir::LINK_READERS)).map_err(io)?;
    crate::durable::write(&path, &reader_file_key(me).seal(&name, &plain)).map_err(io)
}

fn forget_reader_key(dir: &Path, reader: &[u8; 32]) -> Result<bool, NodeError> {
    match crate::durable::remove(&reader_file(dir, reader).0) {
        Ok(()) => Ok(true),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(e) => Err(io(e)),
    }
}

fn reader_key(dir: &Path, me: &Identity, reader: &IdentityPublic) -> Option<PqPublic> {
    let (path, name) = reader_file(dir, &reader.sig_pk);
    let plain = reader_file_key(me).open(&name, &fs::read(path).ok()?)?;
    let (kept, key): (IdentityPublic, Vec<u8>) =
        version::decode(Format::LinkReader, &plain).ok()?;
    (kept == *reader)
        .then(|| PqPublic::from_bytes(&key).ok())
        .flatten()
}

struct Step<'a> {
    me: &'a Identity,
    dir: &'a Path,
    old: &'a RelayClient,
    from: MailboxId,
    new: &'a RelayClient,
    to: VaultIds,
}

#[derive(Default)]
struct Telling {
    told: usize,
    first_error: Option<NodeError>,
}

impl Telling {
    fn note(&mut self, told: Result<bool, NodeError>) {
        match told {
            Ok(told) => self.told += usize::from(told),
            Err(error) => {
                tracing::warn!("telling a linked computer: {error}");
                self.first_error.get_or_insert(error);
            }
        }
    }
}

impl Step<'_> {
    async fn revoke(
        &self,
        relay: &RelayClient,
        label: MailboxId,
        reader: &IdentityPublic,
    ) -> Result<(), NodeError> {
        match relay.revoke_reader(self.me, label, reader.sig_pk).await {
            Ok(()) | Err(RelayClientError::ReaderRevoked) => Ok(()),
            Err(error) => Err(error.into()),
        }
    }

    async fn tell(
        &self,
        telling: &mut Telling,
        notice: impl Fn(&IdentityPublic, &PqPublic) -> LinkMessage,
    ) {
        let listed = tokio::try_join!(
            self.old.readers(self.me, self.from),
            self.new.readers(self.me, self.to.label)
        );
        let (here, there) = match listed {
            Ok(listed) => listed,
            Err(error) => return telling.note(Err(error.into())),
        };
        for known in here {
            let seen_there = there
                .iter()
                .find(|r| r.reader.sig_pk == known.reader.sig_pk);
            telling.note(self.tell_one(&known, seen_there, &notice).await);
        }
    }

    async fn tell_one(
        &self,
        known: &ReaderInfo,
        seen_there: Option<&ReaderInfo>,
        notice: impl Fn(&IdentityPublic, &PqPublic) -> LinkMessage,
    ) -> Result<bool, NodeError> {
        let reader = &known.reader;
        let key = reader_key(self.dir, self.me, reader);
        match (key, seen_there) {
            (None, Some(there)) if !there.revoked => {
                self.revoke(self.new, self.to.label, reader).await?;
                self.revoke(self.old, self.from, reader).await?;
                Ok(false)
            }
            _ if known.revoked || seen_there.is_some() => Ok(false),
            (None, _) => {
                tracing::warn!("unlinking a computer this phone has no key of");
                self.revoke(self.old, self.from, reader).await?;
                Ok(false)
            }
            (Some(key), _) => {
                let message = notice(reader, &key);
                send(self.old, self.me, reader, self.from, &message).await?;
                let is_admitted = self.admit(reader).await?;
                if !is_admitted {
                    self.revoke(self.old, self.from, reader).await?;
                }
                Ok(is_admitted)
            }
        }
    }

    async fn admit(&self, reader: &IdentityPublic) -> Result<bool, NodeError> {
        let (me, to) = (self.me, self.to);
        match self.new.grant_reader(me, to.label, to.vault, *reader).await {
            Err(RelayClientError::TooManyReaders) => return Ok(false),
            other => other?,
        }
        let is_still_linked = reader_key(self.dir, me, reader).is_some();
        if !is_still_linked {
            self.revoke(self.new, to.label, reader).await?;
        }
        Ok(is_still_linked)
    }
}

pub async fn notify_readers_moved(
    old: &RelayClient,
    new: &RelayClient,
    me: &Identity,
    from: &VaultMaterial,
    to: &VaultMaterial,
    dir: &Path,
) -> Result<usize, NodeError> {
    let mut steps = to.earlier();
    steps.reverse();
    steps.push(to);
    let known = steps
        .iter()
        .position(|material| material.descriptor.vault_id == from.descriptor.vault_id)
        .ok_or_else(|| NodeError::Protocol("the new vault doesn't come from the old one".into()))?;
    let mut here = old.clone();
    let mut url = from.relay.url.clone();
    let mut old = from.ids();
    let mut telling = Telling::default();
    for (position, material) in steps.iter().enumerate().skip(known) {
        let vault = material.descriptor.vault_id;
        if vault != old.vault {
            let mut view = view_of(material, &url, me.public());
            view.relay.label = next_label(&material.log_key());
            let plain = zeroize::Zeroizing::new(view.to_bytes()?);
            let step = Step {
                me,
                dir,
                old: &here,
                from: old.label,
                new: &here,
                to: view.ids(),
            };
            step.tell(&mut telling, |reader, key| {
                let context = next_context(reader, me.public(), old);
                let sealed = key.seal(&context, &plain, &mut rand::rngs::OsRng);
                LinkMessage::NextVault { sealed }
            })
            .await;
            old = view.ids();
        }
        let is_last = position + 1 == steps.len();
        let there = match is_last {
            true => new.clone(),
            false => here.at(&material.relay.url),
        };
        if old.label != material.label() || !super::same_relay(&url, &material.relay.url) {
            let step = Step {
                me,
                dir,
                old: &here,
                from: old.label,
                new: &there,
                to: material.ids(),
            };
            step.tell(&mut telling, |_, _| LinkMessage::Moved {
                to: there.base_url().to_owned(),
                label: material.label(),
            })
            .await;
        }
        here = there;
        url = material.relay.url.clone();
        old = material.ids();
    }
    telling.first_error.map_or(Ok(telling.told), Err)
}

pub async fn linked(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<Vec<ReaderInfo>, NodeError> {
    Ok(relay.readers(me, material.label()).await?)
}
