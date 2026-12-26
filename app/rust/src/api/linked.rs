use rand::rngs::OsRng;
use zafe_core::{
    link::{
        computer::{self, PendingLink, Pinned},
        Device, LinkCode, LinkError,
    },
    node::NodeError,
    relay_client::{RelayClient, RelayClientError},
    view::ViewMaterial,
};
use zafe_proto::{Identity, IdentitySeeds};

use super::{
    error::{ZafeEndpoint, ZafeError, ZafeErrorKind},
    link::now,
    vault::{identity, runtime, summary_of, HeldIds, VaultSummary},
    vault_log::{log_of, VaultLog},
    watch::VaultActivity,
};
use crate::{frb_generated::StreamSink, linked_seat::LinkedSeat};

fn this_device() -> Device {
    if cfg!(target_os = "windows") {
        Device::Windows
    } else if cfg!(target_os = "macos") {
        Device::Mac
    } else if cfg!(target_os = "linux") {
        Device::Linux
    } else {
        Device::Other
    }
}

pub(crate) fn view(bytes: &[u8]) -> Result<ViewMaterial, ZafeError> {
    match ViewMaterial::from_bytes(bytes) {
        Ok(v) => Ok(v),
        Err(e @ NodeError::UnsupportedVersion(_)) => Err(e.into()),
        Err(_) => Err(ZafeError::invalid("invalid linked vault data")),
    }
}

pub(crate) fn view_relay(v: &ViewMaterial) -> RelayClient {
    RelayClient::pooled(v.relay.url.clone())
}

pub(crate) fn reading(e: NodeError) -> ZafeError {
    let not_here = |e: &NodeError| {
        ZafeError::new(ZafeErrorKind::NotLinkedHere, e.to_string()).at(ZafeEndpoint::Relay)
    };
    match &e {
        NodeError::Relay(RelayClientError::Status { status: 403, .. })
        | NodeError::RelayLostVault { .. } => not_here(&e),
        NodeError::Relay(RelayClientError::Status { status: 404, body })
            if body.contains("unknown mailbox") =>
        {
            not_here(&e)
        }
        _ => e.into(),
    }
}

fn pending(seeds: &[u8], code: &str) -> Result<PendingLink, ZafeError> {
    let code = LinkCode::decode(code)?;
    let seeds = IdentitySeeds::from_bytes(seeds).map_err(|_| ZafeError::invalid("invalid key"))?;
    Ok(
        PendingLink::from_parts(seeds, code.secret, &code.server, code.expires)?
            .with_device(code.device),
    )
}

fn pinned(bytes: &[u8]) -> Result<Pinned, ZafeError> {
    postcard::from_bytes(bytes).map_err(|_| ZafeError::invalid("invalid link state"))
}

pub struct PendingLinkInfo {
    pub seeds: Vec<u8>,
    pub code: String,
    pub expires_at: u64,
    pub server: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn new_link_code(server: String) -> Result<PendingLinkInfo, ZafeError> {
    let link = PendingLink::new(&server, now(), &mut OsRng)?.with_device(this_device());
    Ok(PendingLinkInfo {
        seeds: link.identity().seeds().to_bytes(),
        code: link.code().encode(),
        expires_at: link.code().expires,
        server: link.code().server.clone(),
    })
}

pub struct LinkHello {
    pub member_hex: String,
    pub words: String,
    pub pinned: Vec<u8>,
}

pub fn await_link_hello(seeds: Vec<u8>, code: String) -> Result<Option<LinkHello>, ZafeError> {
    identity(&seeds)?;
    let link = pending(&seeds, &code)?;
    let relay = RelayClient::pooled(link.code().server.clone());
    let found = runtime().block_on(computer::await_hello(&relay, &link, now()))?;
    found
        .map(|p| {
            Ok(LinkHello {
                member_hex: hex::encode(p.member.sig_pk),
                words: p.words.clone(),
                pinned: postcard::to_allocvec(&p).map_err(|_| ZafeError::invalid("link state"))?,
            })
        })
        .transpose()
}

pub fn await_link_material(
    seeds: Vec<u8>,
    code: String,
    pinned: Vec<u8>,
) -> Result<Option<Vec<u8>>, ZafeError> {
    identity(&seeds)?;
    let link = pending(&seeds, &code)?;
    let confirmed = self::pinned(&pinned)?.words_match();
    let relay = RelayClient::pooled(link.code().server.clone());
    let view = runtime().block_on(computer::await_material(&relay, &link, &confirmed))?;
    view.map(|v| v.to_bytes().map_err(ZafeError::from))
        .transpose()
}

pub fn abandon_link(
    seeds: Vec<u8>,
    code: String,
    pinned: Option<Vec<u8>>,
) -> Result<(), ZafeError> {
    identity(&seeds)?;
    let link = pending(&seeds, &code)?;
    let pinned = pinned.as_deref().map(self::pinned).transpose()?;
    let relay = RelayClient::pooled(link.code().server.clone());
    Ok(runtime().block_on(computer::abandon(&relay, &link, pinned.as_ref()))?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn linked_vault_summary(view: Vec<u8>) -> Result<VaultSummary, ZafeError> {
    Ok(summary_of(&self::view(&view)?.descriptor))
}

#[flutter_rust_bridge::frb(sync)]
pub fn linked_vault_ids(view: Vec<u8>) -> Result<HeldIds, ZafeError> {
    let v = self::view(&view)?;
    let id = |v: &ViewMaterial| hex::encode(v.descriptor.vault_id);
    Ok(HeldIds {
        current: id(&v),
        earlier: v.earlier().into_iter().map(id).collect(),
        next: None,
    })
}

pub struct LinkedVaultInfo {
    pub owner_hex: String,
    pub relay_url: String,
    pub label_hex: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn linked_vault_info(view: Vec<u8>) -> Result<LinkedVaultInfo, ZafeError> {
    let v = self::view(&view)?;
    Ok(LinkedVaultInfo {
        owner_hex: hex::encode(v.owner.sig_pk),
        relay_url: v.relay.url.clone(),
        label_hex: hex::encode(v.label()),
    })
}

pub fn load_linked_vault_log(seeds: Vec<u8>, view: Vec<u8>) -> Result<VaultLog, ZafeError> {
    let me = identity(&seeds)?;
    let v = self::view(&view)?;
    let relay = view_relay(&v);
    let (_, state) = runtime()
        .block_on(computer::load_view(&relay, &me, &v))
        .map_err(reading)?;
    Ok(log_of(&state))
}

pub fn follow_linked_move(
    seeds: Vec<u8>,
    view: Vec<u8>,
    lightwalletd_url: String,
) -> Result<Vec<u8>, ZafeError> {
    let me = identity(&seeds)?;
    let v = self::view(&view)?;
    let relay = view_relay(&v);
    let next = match runtime().block_on(computer::follow_moved(&relay, &me, &v)) {
        Err(NodeError::Link(LinkError::NothingToFollow)) => {
            LinkedSeat::open(&seeds, &view)?.follow(&lightwalletd_url)?
        }
        moved => moved.map_err(reading)?,
    };
    Ok(next.to_bytes()?)
}

pub fn send_draft(seeds: Vec<u8>, view: Vec<u8>, uri: String) -> Result<(), ZafeError> {
    LinkedSeat::open(&seeds, &view)?.send_draft(&uri)
}

pub fn unlink_this_computer(seeds: Vec<u8>, view: Vec<u8>) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let v = self::view(&view)?;
    let relay = view_relay(&v);
    match runtime().block_on(computer::unlink(&relay, &me, &v)) {
        Ok(())
        | Err(NodeError::Relay(
            RelayClientError::ReaderRevoked | RelayClientError::Status { status: 403, .. },
        )) => Ok(()),
        Err(e) => Err(e.into()),
    }
}

pub fn forget_linked_vault(view: Vec<u8>) -> Result<(), ZafeError> {
    let v = self::view(&view)?;
    if let Some(cache) = zafe_core::log_cache::configured() {
        for seen in v.earlier().into_iter().chain([&v]) {
            cache.remove(&seen.descriptor.vault_id);
        }
    }
    Ok(())
}

pub fn watch_linked_vault(
    seeds: Vec<u8>,
    view: Vec<u8>,
    watch_id: i64,
    sink: StreamSink<VaultActivity>,
) -> Result<(), ZafeError> {
    let me: Identity = identity(&seeds)?;
    let v = self::view(&view)?;
    super::watch::start_watch(
        view_relay(&v),
        me,
        v.label(),
        v.descriptor.vault_id,
        watch_id,
        move |event| sink.add(event).is_ok(),
    );
    Ok(())
}
