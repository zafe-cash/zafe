use zafe_proto::{relay::ReaderInfo, Identity, IdentityPublic};

use super::{
    ack, hello_mac, material_context, read, send, words, LinkCode, LinkError, LinkMessage,
    MaterialBody, CODE_CLOCK_SKEW_SECS,
};
use crate::{
    node::{load_state, LogAnchor, NodeError, VaultMaterial},
    pq::PqPublic,
    relay_client::RelayClient,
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

pub async fn grant(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
    now: u64,
) -> Result<String, NodeError> {
    check_code(code, relay, now)?;
    let ids = material.ids();
    if material
        .descriptor
        .members
        .iter()
        .any(|m| m.identity.sig_pk == code.reader.sig_pk)
    {
        return Err(LinkError::BadCode.into());
    }
    relay
        .grant_reader(me, ids.label, ids.vault, code.reader)
        .await?;
    let hello = LinkMessage::Hello {
        member: *me.public(),
        vault_id: ids.vault,
        label: ids.label,
        mac: hello_mac(code, me.public(), ids),
    };
    send(relay, me, &code.reader, ids.label, &hello).await?;
    Ok(words(code, me.public(), ids))
}

pub fn words_for(me: &Identity, material: &VaultMaterial, code: &LinkCode) -> String {
    words(code, me.public(), material.ids())
}

pub async fn send_material(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
) -> Result<bool, NodeError> {
    let label = material.label();
    let inbox = read(relay, me, label, &code.reader).await?;
    ack(relay, me, label, &inbox.dropped).await?;
    let mut keys = Vec::new();
    let mut key = None;
    for r in &inbox.messages {
        if let LinkMessage::Key { pq_key } = &r.message {
            keys.push(r.cursor);
            match PqPublic::from_bytes(pq_key) {
                Ok(k) if k.hash() == code.pq_key_hash => key = Some(k),
                _ => return Err(LinkError::WrongKey.into()),
            }
        }
    }
    let Some(key) = key else {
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
    ack(relay, me, label, &keys).await?;
    Ok(true)
}

pub async fn refuse(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    code: &LinkCode,
) -> Result<(), NodeError> {
    unlink(relay, me, material, &code.reader.sig_pk).await
}

pub async fn unlink(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    reader: &[u8; 32],
) -> Result<(), NodeError> {
    Ok(relay.revoke_reader(me, material.label(), *reader).await?)
}

pub async fn linked(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<Vec<ReaderInfo>, NodeError> {
    Ok(relay.readers(me, material.label()).await?)
}
