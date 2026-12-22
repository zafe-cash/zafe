use std::{fs, path::Path};

use serde::{Deserialize, Serialize};
use zafe_proto::{
    relay::ReaderInfo,
    version::{self, Format},
    Identity, IdentityPublic, MailboxId,
};

use super::{
    ack, hello_mac, material_context, read, send, words, LinkCode, LinkError, LinkMessage,
    MaterialBody, CODE_CLOCK_SKEW_SECS,
};
use crate::{
    file_key::FileKey,
    node::{load_state, LogAnchor, NodeError, VaultMaterial},
    pq::PqPublic,
    relay_client::{RelayClient, RelayClientError},
    state_dir,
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
        if record.label != material.label() || hex::encode(record.reader.sig_pk) != name {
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
    let pending = pending_grants(dir, me, material)?;
    if pending.is_empty() {
        return Ok(0);
    }
    let listed = relay.readers(me, material.label()).await?;
    for reader in &pending {
        if linked.contains(&reader.sig_pk) {
            forget_pending(dir, material, &reader.sig_pk)?;
            continue;
        }
        if listed
            .iter()
            .any(|r| r.reader.sig_pk == reader.sig_pk && !r.revoked)
        {
            relay
                .revoke_reader(me, material.label(), reader.sig_pk)
                .await?;
        }
        forget_pending(dir, material, &reader.sig_pk)?;
    }
    Ok(pending.len())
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
    unlink(relay, me, material, &code.reader.sig_pk).await?;
    forget_pending(dir, material, &code.reader.sig_pk)
}

pub async fn unlink(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    reader: &[u8; 32],
) -> Result<(), NodeError> {
    Ok(relay.revoke_reader(me, material.label(), *reader).await?)
}

pub async fn notify_readers_moved(
    old: &RelayClient,
    new: &RelayClient,
    me: &Identity,
    from: &VaultMaterial,
    to: &VaultMaterial,
) -> Result<usize, NodeError> {
    let same_url = crate::moves::normalize_relay_url(old.base_url())
        == crate::moves::normalize_relay_url(new.base_url());
    if from.label() == to.label() && same_url {
        return Ok(0);
    }
    let here = old.readers(me, from.label()).await?;
    let there = new.readers(me, to.label()).await?;
    let notice = LinkMessage::Moved {
        to: new.base_url().to_owned(),
        label: to.label(),
    };
    let mut moved = 0;
    for r in here.iter().filter(|r| !r.revoked) {
        if there.iter().any(|t| t.reader.sig_pk == r.reader.sig_pk) {
            continue;
        }
        send(old, me, &r.reader, from.label(), &notice).await?;
        new.grant_reader(me, to.label(), to.descriptor.vault_id, r.reader)
            .await?;
        moved += 1;
    }
    Ok(moved)
}

pub async fn linked(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<Vec<ReaderInfo>, NodeError> {
    Ok(relay.readers(me, material.label()).await?)
}
