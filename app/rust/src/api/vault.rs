use std::{path::PathBuf, sync::OnceLock};

use rand::rngs::OsRng;
use zafe_core::{
    file_key::FileKey,
    lightwalletd::{connect_pooled as connect, latest_height},
    network::ZafeNetwork,
    node::{self, Invite, VaultMaterial},
    relay_client::RelayClient,
    vault::VaultDescriptor,
};
use zafe_proto::{Identity, IdentitySeeds, ProtoError};

use super::error::{ZafeError, ZafeErrorKind};

type Result<T, E = ZafeError> = std::result::Result<T, E>;

pub(crate) fn runtime() -> &'static tokio::runtime::Runtime {
    static RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .worker_threads(2)
            .build()
            .expect("tokio runtime")
    })
}

pub(crate) fn network(name: &str) -> Result<ZafeNetwork, ZafeError> {
    ZafeNetwork::from_name(name)
        .ok_or_else(|| ZafeError::invalid(format!("unknown network {name}")))
}

pub(crate) fn identity(seeds: &[u8]) -> Result<Identity, ZafeError> {
    if zafe_core::log_cache::configured().is_none() {
        return Err(ZafeError::new(
            ZafeErrorKind::Other,
            "the log copy is not set up (init_log_cache was not called)",
        ));
    }
    match IdentitySeeds::from_bytes(seeds) {
        Ok(seeds) => Ok(Identity::from_seeds(seeds)),
        Err(ProtoError::UnsupportedVersion(v)) => Err(v.into()),
        Err(_) => Err(ZafeError::invalid("invalid identity")),
    }
}

pub(crate) fn vault_relay(default_url: &str, m: &VaultMaterial) -> RelayClient {
    RelayClient::pooled(m.relay.url_or(default_url))
        .with_create_token(m.relay.create_token.as_deref())
}

pub(crate) fn invite_relay(
    default_url: &str,
    invite: &Invite,
    create_token: Option<&str>,
) -> RelayClient {
    RelayClient::pooled(invite.relay_url.as_deref().unwrap_or(default_url))
        .with_create_token(create_token)
}

pub(crate) fn material(bytes: &[u8]) -> Result<VaultMaterial, ZafeError> {
    match VaultMaterial::from_bytes(bytes) {
        Ok(m) => Ok(node::with_followed_relay(&m)),
        Err(e @ node::NodeError::UnsupportedVersion(_)) => Err(e.into()),
        Err(_) => Err(ZafeError::invalid("invalid vault material")),
    }
}

pub struct IdentityInfo {
    pub seeds: Vec<u8>,
    pub public_key_hex: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn generate_identity() -> IdentityInfo {
    let id = Identity::generate(&mut OsRng);
    IdentityInfo {
        seeds: id.seeds().to_bytes(),
        public_key_hex: hex::encode(id.public().sig_pk),
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn identity_public_key(seeds: Vec<u8>) -> Result<String, ZafeError> {
    Ok(hex::encode(identity(&seeds)?.public().sig_pk))
}

pub struct InviteInfo {
    pub vault_id: String,
    pub name: String,
    pub threshold: u16,
    pub members: u16,
    pub creator_hex: String,
    pub relay_url: Option<String>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn parse_invite(invite: String) -> Result<InviteInfo, ZafeError> {
    let i = Invite::decode(&invite)?;
    Ok(InviteInfo {
        vault_id: hex::encode(i.vault_id),
        name: i.name,
        threshold: i.threshold,
        members: i.members,
        creator_hex: hex::encode(i.creator),
        relay_url: i.relay_url,
    })
}

pub fn create_vault(
    relay_url: String,
    seeds: Vec<u8>,
    name: String,
    threshold: u16,
    members: u16,
    create_token: Option<String>,
) -> Result<String, ZafeError> {
    let me = identity(&seeds)?;
    let relay = RelayClient::pooled(relay_url).with_create_token(create_token.as_deref());
    let mut watch = crate::diag::Stopwatch::new("create");
    let invite = runtime().block_on(node::create_vault(
        &relay, &me, &name, threshold, members, &mut OsRng,
    ));
    watch.lap("relay");
    watch.finish();
    Ok(invite?.encode())
}

pub fn join_vault(relay_url: String, seeds: Vec<u8>, invite: String) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    let mut watch = crate::diag::Stopwatch::new("join");
    let joined = runtime().block_on(node::join_vault(
        &invite_relay(&relay_url, &invite, None),
        &me,
        &invite,
    ));
    watch.lap("relay");
    watch.finish();
    joined?;
    Ok(())
}

pub struct SetupProgress {
    pub members: Vec<String>,
    pub sealed: bool,
    pub is_creator: bool,
    pub safety_number: Option<String>,
    pub waiting_for: Vec<String>,
}

pub fn setup_step(
    relay_url: String,
    seeds: Vec<u8>,
    invite: String,
    state_dir: String,
) -> Result<SetupProgress, ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    let relay = invite_relay(&relay_url, &invite, None);
    let dir = PathBuf::from(state_dir);
    let key = FileKey::derive(&seeds, &invite.vault_id);
    let mut watch = crate::diag::Stopwatch::new("setup");
    let m = runtime().block_on(async {
        let m = node::membership(&relay, &me, &invite, &dir, &key).await?;
        node::seal_when_full(&relay, &me, &invite, m, &dir, &key).await
    });
    watch.lap("members");
    watch.finish();
    let m = m?;
    Ok(SetupProgress {
        members: m.members.iter().map(|m| hex::encode(m.sig_pk)).collect(),
        sealed: m.sealed,
        is_creator: me.public().sig_pk == invite.creator,
        safety_number: m.safety_words,
        waiting_for: m.waiting_for.iter().map(hex::encode).collect(),
    })
}

pub fn forget_setup(state_dir: String) -> Result<(), ZafeError> {
    node::forget_setup(std::path::Path::new(&state_dir))
        .map_err(|e| ZafeError::invalid(format!("setup state: {e}")))
}

pub fn renew_invite(relay_url: String, seeds: Vec<u8>, invite: String) -> Result<bool, ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    Ok(runtime().block_on(node::renew_invite(
        &invite_relay(&relay_url, &invite, None),
        &me,
        &invite,
    ))?)
}

pub fn cancel_setup(relay_url: String, seeds: Vec<u8>, invite: String) -> Result<bool, ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    Ok(runtime().block_on(node::cancel_setup(
        &invite_relay(&relay_url, &invite, None),
        &me,
        &invite,
    ))?)
}

pub struct VaultSummary {
    pub vault_id: String,
    pub name: String,
    pub network: String,
    pub threshold: u16,
    pub members: Vec<String>,
    pub birthday_height: u32,
}

#[flutter_rust_bridge::frb(sync)]
pub fn vault_summary(material: Vec<u8>) -> Result<VaultSummary, ZafeError> {
    Ok(summary_of(&self::material(&material)?.descriptor))
}

pub(crate) fn summary_of(d: &VaultDescriptor) -> VaultSummary {
    VaultSummary {
        vault_id: hex::encode(d.vault_id),
        name: d.name.clone(),
        network: d.network.clone(),
        threshold: d.threshold,
        members: d
            .members
            .iter()
            .map(|x| hex::encode(x.identity.sig_pk))
            .collect(),
        birthday_height: d.birthday_height,
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn nu7_activation_height(network: String) -> Option<u32> {
    use zcash_protocol::consensus::{NetworkUpgrade, Parameters};
    let net = self::network(&network).ok()?;
    net.activation_height(NetworkUpgrade::Nu7).map(u32::from)
}

pub fn chain_tip(lightwalletd_url: String) -> Result<u32, ZafeError> {
    runtime().block_on(async { Ok(latest_height(&mut connect(&lightwalletd_url).await?).await?) })
}

pub fn register_push(
    relay_url: String,
    seeds: Vec<u8>,
    vault_id: String,
    material: Option<Vec<u8>>,
    invite: Option<String>,
    platform: String,
    token: String,
) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let vault_id: [u8; 16] = hex::decode(&vault_id)
        .ok()
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("bad vault id"))?;
    let (relay, mailbox) = match (material, invite) {
        (Some(bytes), _) => {
            let m = self::material(&bytes)?;
            (vault_relay(&relay_url, &m), m.label())
        }
        (None, Some(text)) => {
            let i = Invite::decode(&text)?;
            (invite_relay(&relay_url, &i, None), i.label)
        }
        (None, None) => (RelayClient::pooled(relay_url), vault_id),
    };
    let platform = match platform.as_str() {
        "fcm" => zafe_proto::relay::PushPlatform::Fcm,
        "fcm-fid" => zafe_proto::relay::PushPlatform::FcmFid,
        "apns" => zafe_proto::relay::PushPlatform::Apns,
        other => return Err(ZafeError::invalid(format!("unknown push platform {other}"))),
    };
    runtime().block_on(relay.register_push(&me, mailbox, platform, token))?;
    Ok(())
}

pub struct VaultRelaySettings {
    pub url: String,
    pub uses_default: bool,
    pub label: String,
    pub has_create_token: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn vault_relay_settings(
    material: Vec<u8>,
    default_relay_url: String,
) -> Result<VaultRelaySettings, ZafeError> {
    let m = self::material(&material)?;
    Ok(VaultRelaySettings {
        url: m.relay.url_or(&default_relay_url).to_owned(),
        uses_default: m.relay.url.is_none(),
        label: hex::encode(m.label()),
        has_create_token: m.relay.create_token.is_some(),
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_vault_create_token(
    material: Vec<u8>,
    token: Option<String>,
) -> Result<Vec<u8>, ZafeError> {
    let mut m = self::material(&material)?;
    m.relay.create_token = token.map(|t| t.trim().to_owned()).filter(|t| !t.is_empty());
    Ok(m.to_bytes()?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn pin_vault_relay(material: Vec<u8>, relay_url: String) -> Result<Option<Vec<u8>>, ZafeError> {
    let mut m = self::material(&material)?;
    if m.relay.url.is_some() {
        return Ok(None);
    }
    let url = zafe_core::moves::normalize_relay_url(&relay_url)
        .ok_or_else(|| ZafeError::invalid("not a relay address"))?;
    m.relay.url = Some(url);
    Ok(Some(m.to_bytes()?))
}

pub struct RelayStatusInfo {
    pub last_reached: Option<u64>,
    pub unreachable_since: Option<u64>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn vault_relay_status(vault_id: String) -> Result<RelayStatusInfo, ZafeError> {
    let vault: [u8; 16] = hex::decode(&vault_id)
        .ok()
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("bad vault id"))?;
    let status = zafe_core::log_cache::configured()
        .map(|c| c.relay_status(&vault))
        .unwrap_or_default();
    Ok(RelayStatusInfo {
        last_reached: status.last_reached,
        unreachable_since: status.unreachable_since,
    })
}
