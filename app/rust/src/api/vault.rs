use std::{path::PathBuf, sync::OnceLock};

use rand::rngs::OsRng;
use zafe_bonsai::chain::BLOCKS_PER_DAY;
use zafe_core::{
    file_key::FileKey,
    join::JoinInvite,
    lightwalletd::{connect_pooled as connect, latest_height},
    member_keys::PolicyTerms,
    network::ZafeNetwork,
    node::{self, Invite, VaultMaterial},
    relay_client::RelayClient,
    vault::VaultDescriptor,
};
use zafe_proto::{Identity, IdentitySeeds, ProtoError};

use super::error::{ZafeError, ZafeErrorKind};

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
            "the log copy is not set up (init_storage was not called)",
        ));
    }
    match IdentitySeeds::from_bytes(seeds) {
        Ok(seeds) => Ok(Identity::from_seeds(seeds)),
        Err(ProtoError::UnsupportedVersion(v)) => Err(v.into()),
        Err(_) => Err(ZafeError::invalid("invalid identity")),
    }
}

pub(crate) fn vault_relay(m: &VaultMaterial) -> RelayClient {
    RelayClient::pooled(m.relay.url.as_str()).with_create_token(m.relay.create_token.as_deref())
}

fn invite_relay(invite: &Invite) -> RelayClient {
    RelayClient::pooled(invite.relay_url.as_str())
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
    pub relay_url: String,
    pub policy: Option<SpendingPolicy>,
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
        policy: i.terms.policy.map(|policy| SpendingPolicy {
            limit_zat: policy.limit,
            period_days: policy.period_days,
            delay_days: policy.delay_days,
        }),
    })
}

pub struct VaultSizes {
    pub fewest_members: u16,
    pub most_members: u16,
}

#[flutter_rust_bridge::frb(sync)]
pub fn vault_sizes() -> VaultSizes {
    VaultSizes {
        fewest_members: node::MIN_MEMBERS,
        most_members: node::MAX_MEMBERS,
    }
}

pub struct SpendingPolicy {
    pub limit_zat: u64,
    pub period_days: u8,
    pub delay_days: u8,
}

pub struct VaultTerms {
    pub network_name: String,
    pub threshold: u16,
    pub members: u16,
    pub expiry_days: u32,
    pub policy: Option<SpendingPolicy>,
}

impl SpendingPolicy {
    pub(crate) fn terms(&self) -> PolicyTerms {
        PolicyTerms {
            limit: self.limit_zat,
            period_days: self.period_days,
            delay_days: self.delay_days,
        }
    }
}

pub fn create_vault(
    relay_url: String,
    seeds: Vec<u8>,
    name: String,
    terms: VaultTerms,
    create_token: Option<String>,
) -> Result<String, ZafeError> {
    let me = identity(&seeds)?;
    let network = network(&terms.network_name)?;
    let expiry = terms
        .expiry_days
        .checked_mul(BLOCKS_PER_DAY)
        .ok_or_else(|| ZafeError::invalid("payments stay open for 1 to 30 days"))?;
    let (threshold, members) = (terms.threshold, terms.members);
    let policy = terms.policy.map(|policy| policy.terms());
    let relay = RelayClient::pooled(relay_url).with_create_token(create_token.as_deref());
    let mut watch = crate::diag::Stopwatch::new("create");
    let invite = runtime().block_on(async {
        let terms = node::Terms {
            proposal_expiry_blocks: expiry,
            policy,
            ..node::Terms::new(&network)
        };
        terms.check()?;
        Ok::<_, ZafeError>(
            node::create_vault(&relay, &me, &name, threshold, members, terms, &mut OsRng).await?,
        )
    });
    watch.lap("relay");
    watch.finish();
    Ok(invite?.encode())
}

pub fn join_vault(network_name: String, seeds: Vec<u8>, invite: String) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    if invite.terms.network != network_name {
        return Err(ZafeError::invalid(
            "this vault is on another Zcash network than this app",
        ));
    }
    let mut watch = crate::diag::Stopwatch::new("join");
    let joined = runtime().block_on(async {
        node::join_vault(&invite_relay(&invite), &me, &invite).await?;
        Ok::<_, ZafeError>(())
    });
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
    seeds: Vec<u8>,
    invite: String,
    state_dir: String,
) -> Result<SetupProgress, ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    let relay = invite_relay(&invite);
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

pub struct KeysProgress {
    pub material: Option<Vec<u8>>,
    pub waiting_for: Vec<String>,
    pub wrong: Vec<String>,
    pub stage: KeysStage,
    pub vault_may_exist: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeysStage {
    Words,
    Keys,
    Signatures,
    LogKey,
    Done,
}

pub fn vault_may_exist(state_dir: String) -> bool {
    node::vault_may_exist(std::path::Path::new(&state_dir))
}

pub fn make_keys_step(
    seeds: Vec<u8>,
    invite: String,
    state_dir: String,
    confirmed_words: String,
    create_token: Option<String>,
) -> Result<KeysProgress, ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    let relay = invite_relay(&invite).with_create_token(create_token.as_deref());
    let key = FileKey::derive(&seeds, &invite.vault_id);
    let progress = runtime().block_on(Box::pin(node::setup_step(
        &relay,
        &me,
        &invite,
        std::path::Path::new(&state_dir),
        &key,
        &confirmed_words,
        &mut OsRng,
    )))?;
    Ok(match progress {
        node::SetupProgress::Waiting {
            stage,
            missing,
            wrong,
        } => KeysProgress {
            material: None,
            waiting_for: missing.iter().map(hex::encode).collect(),
            wrong: wrong.iter().map(hex::encode).collect(),
            stage: match stage {
                node::SetupStage::Words => KeysStage::Words,
                node::SetupStage::Keys => KeysStage::Keys,
                node::SetupStage::Signatures => KeysStage::Signatures,
                node::SetupStage::LogKey => KeysStage::LogKey,
            },
            vault_may_exist: vault_may_exist(state_dir),
        },
        node::SetupProgress::Done(material) => KeysProgress {
            material: Some(material.to_bytes()?),
            waiting_for: Vec::new(),
            wrong: Vec::new(),
            stage: KeysStage::Done,
            vault_may_exist: true,
        },
    })
}

pub fn signers_without_vault(seeds: Vec<u8>, material: Vec<u8>) -> Result<Vec<String>, ZafeError> {
    let me = identity(&seeds)?;
    let m = self::material(&material)?;
    let missing = runtime().block_on(Box::pin(node::signers_without_vault(
        &vault_relay(&m),
        &me,
        &m,
    )))?;
    Ok(missing.iter().map(hex::encode).collect())
}

pub fn forget_setup(state_dir: String) -> Result<(), ZafeError> {
    node::forget_setup(std::path::Path::new(&state_dir))
        .map_err(|e| ZafeError::invalid(format!("setup state: {e}")))
}

pub fn renew_invite(seeds: Vec<u8>, invite: String) -> Result<bool, ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    Ok(runtime().block_on(node::renew_invite(&invite_relay(&invite), &me, &invite))?)
}

pub fn cancel_setup(seeds: Vec<u8>, invite: String) -> Result<bool, ZafeError> {
    let me = identity(&seeds)?;
    let invite = Invite::decode(&invite)?;
    Ok(runtime().block_on(node::cancel_setup(&invite_relay(&invite), &me, &invite))?)
}

pub struct VaultSummary {
    pub vault_id: String,
    pub name: String,
    pub network: String,
    pub threshold: u16,
    pub members: Vec<String>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn vault_summary(material: Vec<u8>) -> Result<VaultSummary, ZafeError> {
    Ok(summary_of(&self::material(&material)?.descriptor))
}

pub struct HeldIds {
    pub current: String,
    pub earlier: Vec<String>,
    pub next: Option<String>,
}

impl HeldIds {
    pub(crate) fn of(material: &VaultMaterial) -> Self {
        let id = |m: &VaultMaterial| hex::encode(m.descriptor.vault_id);
        Self {
            current: id(material),
            earlier: material.earlier().into_iter().map(id).collect(),
            next: material.next.as_deref().map(id),
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn held_vault_ids(material: Vec<u8>) -> Result<HeldIds, ZafeError> {
    Ok(HeldIds::of(&self::material(&material)?))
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
    seeds: Vec<u8>,
    material: Option<Vec<u8>>,
    invite: Option<String>,
    platform: String,
    token: String,
) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let (relay, mailbox) = match (material, invite) {
        (Some(bytes), _) => {
            let m = self::material(&bytes)?;
            (vault_relay(&m), m.label())
        }
        (None, Some(text)) => match JoinInvite::decode(&text) {
            Ok(i) => (RelayClient::pooled(i.relay_url.as_str()), i.room),
            Err(_) => {
                let i = Invite::decode(&text)?;
                (invite_relay(&i), i.label)
            }
        },
        (None, None) => return Err(ZafeError::invalid("a vault or an invite is needed")),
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
    pub label: String,
    pub has_create_token: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn vault_relay_settings(material: Vec<u8>) -> Result<VaultRelaySettings, ZafeError> {
    let m = self::material(&material)?;
    Ok(VaultRelaySettings {
        url: m.relay.url.clone(),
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
