use std::{
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};

use zafe_core::{
    link::{self, draft, phone, Device, LinkCode, CODE_PREFIX},
    node::NodeError,
    relay_client::RelayClientError,
};

use super::{
    error::{ZafeError, ZafeErrorKind},
    vault::{identity, material, runtime, vault_relay},
};

pub(crate) fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinkDevice {
    Other,
    Windows,
    Mac,
    Linux,
}

impl From<Device> for LinkDevice {
    fn from(d: Device) -> Self {
        match d {
            Device::Other => LinkDevice::Other,
            Device::Windows => LinkDevice::Windows,
            Device::Mac => LinkDevice::Mac,
            Device::Linux => LinkDevice::Linux,
        }
    }
}

pub struct LinkCodeInfo {
    pub reader_hex: String,
    pub server: String,
    pub expires_at: u64,
    pub device: LinkDevice,
}

#[flutter_rust_bridge::frb(sync)]
pub fn is_link_code(text: String) -> bool {
    text.trim()
        .get(..CODE_PREFIX.len())
        .is_some_and(|p| p.eq_ignore_ascii_case(CODE_PREFIX))
}

#[flutter_rust_bridge::frb(sync)]
pub fn parse_link_code(text: String) -> Result<LinkCodeInfo, ZafeError> {
    let code = LinkCode::decode(&text)?;
    Ok(LinkCodeInfo {
        reader_hex: hex::encode(code.reader.sig_pk),
        server: code.server.clone(),
        expires_at: code.expires,
        device: code.device.into(),
    })
}

fn grant_error(e: NodeError) -> ZafeError {
    match e {
        NodeError::Relay(RelayClientError::Status { status: 403, .. }) => ZafeError::new(
            ZafeErrorKind::LinkTaken,
            "another member's phone already linked this computer",
        ),
        e => e.into(),
    }
}

pub fn link_grant(
    state_dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
    code: String,
) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let code = LinkCode::decode(&code)?;
    let relay = vault_relay(&m);
    runtime()
        .block_on(phone::grant(
            &relay,
            &me,
            &m,
            &code,
            Path::new(&state_dir),
            now(),
        ))
        .map_err(grant_error)
}

pub fn link_words(
    seeds: Vec<u8>,
    material: Vec<u8>,
    code: String,
) -> Result<Option<String>, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let code = LinkCode::decode(&code)?;
    let relay = vault_relay(&m);
    Ok(runtime().block_on(phone::await_words(&relay, &me, &m, &code))?)
}

pub fn link_send_material(
    state_dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
    code: String,
) -> Result<bool, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let code = LinkCode::decode(&code)?;
    let relay = vault_relay(&m);
    Ok(runtime().block_on(phone::send_material(
        &relay,
        &me,
        &m,
        &code,
        Path::new(&state_dir),
    ))?)
}

pub fn link_refuse(
    state_dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
    code: String,
) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let code = LinkCode::decode(&code)?;
    let relay = vault_relay(&m);
    match runtime().block_on(phone::refuse(&relay, &me, &m, &code, Path::new(&state_dir))) {
        Ok(()) => Ok(()),
        Err(NodeError::Relay(
            RelayClientError::ReaderRevoked | RelayClientError::Status { status: 403, .. },
        )) => runtime()
            .block_on(phone::revoke_pending(
                &relay,
                &me,
                &m,
                Path::new(&state_dir),
            ))
            .map(|_| ())
            .map_err(Into::into),
        Err(e) => Err(e.into()),
    }
}

pub fn revoke_pending_links(
    state_dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
    linked: Vec<String>,
) -> Result<u32, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let relay = vault_relay(&m);
    let linked: Vec<[u8; 32]> = linked.iter().filter_map(|r| reader_key(r).ok()).collect();
    Ok(runtime().block_on(phone::settle_pending(
        &relay,
        &me,
        &m,
        Path::new(&state_dir),
        &linked,
    ))? as u32)
}

fn reader_key(hex_key: &str) -> Result<[u8; 32], ZafeError> {
    hex::decode(hex_key.trim())
        .ok()
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("not a computer key"))
}

pub fn unlink_computer(
    state_dir: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
    reader_hex: String,
) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let reader = reader_key(&reader_hex)?;
    let relay = vault_relay(&m);
    let dir = Path::new(&state_dir);
    match runtime().block_on(phone::unlink(&relay, &me, &m, &reader, dir)) {
        Ok(()) | Err(NodeError::Relay(RelayClientError::ReaderRevoked)) => Ok(()),
        Err(e) => Err(e.into()),
    }
}

pub struct LinkedComputer {
    pub reader_hex: String,
    pub granted_day: u32,
    pub last_seen_day: u32,
    pub revoked: bool,
}

pub fn linked_computers(
    seeds: Vec<u8>,
    material: Vec<u8>,
) -> Result<Vec<LinkedComputer>, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let relay = vault_relay(&m);
    let readers = runtime().block_on(phone::linked(&relay, &me, &m))?;
    Ok(readers
        .into_iter()
        .map(|r| LinkedComputer {
            reader_hex: hex::encode(r.reader.sig_pk),
            granted_day: r.granted_day,
            last_seen_day: r.last_seen_day,
            revoked: r.revoked,
        })
        .collect())
}

pub struct LinkDraft {
    pub id: String,
    pub reader_hex: String,
    pub cursor: u64,
    pub uri: String,
    pub created_at: u64,
    pub expires_at: u64,
}

pub fn link_drafts(
    seeds: Vec<u8>,
    material: Vec<u8>,
    readers: Vec<String>,
    clean: bool,
) -> Result<Vec<LinkDraft>, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let relay = vault_relay(&m);
    let mine: Vec<[u8; 32]> = readers.iter().filter_map(|r| reader_key(r).ok()).collect();
    if mine.is_empty() {
        return Ok(Vec::new());
    }
    runtime().block_on(async {
        let listed = phone::linked(&relay, &me, &m).await?;
        let mut out = Vec::new();
        for r in listed
            .iter()
            .filter(|r| !r.revoked && mine.contains(&r.reader.sig_pk))
        {
            let (drafts, dropped) = draft::drafts(&relay, &me, m.label(), &r.reader, now()).await?;
            if clean {
                let mut gone = drafts.stale.clone();
                gone.extend(dropped);
                draft::clear(&relay, &me, m.label(), &gone).await?;
            }
            out.extend(drafts.live.into_iter().map(|d| LinkDraft {
                id: hex::encode(d.id),
                reader_hex: hex::encode(r.reader.sig_pk),
                cursor: d.cursor,
                expires_at: d.expires_at(),
                uri: d.uri,
                created_at: d.created_at,
            }));
        }
        out.sort_by_key(|d| std::cmp::Reverse(d.created_at));
        Ok::<_, ZafeError>(out)
    })
}

pub fn clear_link_draft(seeds: Vec<u8>, material: Vec<u8>, cursor: u64) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let relay = vault_relay(&m);
    Ok(runtime().block_on(link::ack(&relay, &me, m.label(), &[cursor]))?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn link_draft_lifetime_secs() -> u64 {
    draft::DRAFT_LIFETIME_SECS
}

pub fn notify_readers_moved(
    state_dir: String,
    seeds: Vec<u8>,
    old_material: Vec<u8>,
    new_material: Vec<u8>,
) -> Result<u32, ZafeError> {
    let me = identity(&seeds)?;
    let from = self::material(&old_material)?;
    let to = self::material(&new_material)?;
    let old = vault_relay(&from);
    let new = vault_relay(&to);
    let told = runtime().block_on(phone::notify_readers_moved(
        &old,
        &new,
        &me,
        &from,
        &to,
        Path::new(&state_dir),
    ))?;
    Ok(told as u32)
}
