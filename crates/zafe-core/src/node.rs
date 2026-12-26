use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use rand_core::{CryptoRng, RngCore};
use serde::{Deserialize, Serialize};
use zafe_proto::{
    relay::AppendResult,
    version::{self, DecodeError, Format, UnsupportedVersion},
    Chain, Envelope, Identity, IdentityPublic, Kind, LogEntry, LogKey, MailboxId, ProtoError,
    ReplayGuard,
};

use zafe_bonsai::chain::BLOCKS_PER_DAY;
use zcash_protocol::consensus::Parameters;

use crate::{
    file_key::FileKey,
    log_cache::{LogCache, LogCacheError},
    member_keys::{KeyRecord, PolicyTerms},
    network::ZafeNetwork,
    pq::{PqKeys, PqPublic},
    relay_client::{RelayClient, RelayClientError},
    state_dir,
    vault::{VaultDescriptor, VaultError, VaultEvent, VaultState},
};

#[derive(Debug, thiserror::Error)]
pub enum NodeError {
    #[error(transparent)]
    Relay(#[from] RelayClientError),
    #[error("invalid invite")]
    BadInvite,
    #[error("membership is not ready: {0}")]
    NotReady(String),
    #[error("the vault's settings: {0}")]
    BadTerms(String),
    #[error("{0} built another vault from the members' keys: stop, and start a new setup")]
    PolicyMismatch(String),
    #[error("the safety words don't match: stop, and start a new setup")]
    WordsDiffer,
    #[error("the vault changed meanwhile: {0}")]
    NoLongerFine(String),
    #[error("timed out waiting for {0}")]
    Timeout(&'static str),
    #[error("verification failed: {0}")]
    Verification(String),
    #[error("protocol: {0}")]
    Protocol(String),
    #[error("this device's setup state: {0}")]
    Io(String),
    #[error(transparent)]
    Server(#[from] crate::lightwalletd::ServerError),
    #[error("event no longer valid: {0}")]
    Invalid(VaultError),
    #[error("the relay lost part of the vault log: this device has {local_len} entries")]
    RelayRolledBack { local_len: u64 },
    #[error("the relay's vault log differs from this device's copy at entry {index}")]
    RelayForked { index: u64 },
    #[error("this device's copy of the vault history doesn't verify: {0}")]
    LogCopyInvalid(String),
    #[error("the relay no longer has this vault: this device has {local_len} log entries")]
    RelayLostVault { local_len: u64 },
    #[error("the relay's member list doesn't match the vault: {0}")]
    RelayMembership(String),
    #[error(transparent)]
    LogCopy(LogCacheError),
    #[error(transparent)]
    UnsupportedVersion(#[from] UnsupportedVersion),
    #[error("the vault moved to {url}: move to continue")]
    VaultMoved { url: String },
    #[error("this device is already moving the vault to another relay")]
    MoveInProgress,
    #[error("no member has moved to that relay with this link")]
    MoveNotFound,
    #[error("this move expired")]
    MoveExpired,
    #[error("this move is older than the vault's last move")]
    MoveStale,
    #[error("two moves found for the same history: ask your group")]
    TwoMoves,
    #[error("you left this move: ask for a new one")]
    MoveCancelled,
    #[error("can't reach {url} to check the vault's move")]
    MoveUnconfirmed { url: String },
    #[error("this device's record of a move can't be read: {0}")]
    MoveRecordUnreadable(String),
    #[error("the new relay's history doesn't match the vault's: start the move again")]
    MoveConflict,
    #[error(transparent)]
    Link(#[from] crate::link::LinkError),
}

fn proto(e: impl core::fmt::Debug) -> NodeError {
    NodeError::Protocol(format!("{e:?}"))
}

impl From<LogCacheError> for NodeError {
    fn from(error: LogCacheError) -> Self {
        match error {
            LogCacheError::Damaged => NodeError::LogCopyInvalid(error.to_string()),
            error => NodeError::LogCopy(error),
        }
    }
}

impl From<DecodeError> for NodeError {
    fn from(e: DecodeError) -> Self {
        match e {
            DecodeError::Unsupported(v) => NodeError::UnsupportedVersion(v),
            DecodeError::Malformed(f) => NodeError::Protocol(format!("malformed {f}")),
        }
    }
}

fn vault_err(e: VaultError) -> NodeError {
    match e {
        VaultError::UnsupportedVersion(v) => NodeError::UnsupportedVersion(v),
        e => proto(e),
    }
}

fn chain_err(e: zafe_proto::ChainError) -> NodeError {
    match e {
        zafe_proto::ChainError::Fork(index) => NodeError::RelayForked { index },
        zafe_proto::ChainError::Invalid {
            source: ProtoError::UnsupportedVersion(v),
            ..
        } => NodeError::UnsupportedVersion(v),
        e => proto(e),
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct VaultIds {
    pub vault: MailboxId,
    pub label: MailboxId,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VaultRelay {
    pub url: String,
    pub label: MailboxId,
    pub create_token: Option<String>,
}

impl core::fmt::Debug for VaultRelay {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.debug_struct("VaultRelay")
            .field("url", &self.url)
            .field("label", &hex::encode(self.label))
            .field("create_token", &self.create_token.as_ref().map(|_| "…"))
            .finish()
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Invite {
    pub vault_id: MailboxId,
    pub label: MailboxId,
    pub relay_url: String,
    pub join_token: [u8; 32],
    pub creator: [u8; 32],
    pub threshold: u16,
    pub members: u16,
    pub name: String,
    pub terms: Terms,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Terms {
    pub network: String,
    pub proposal_expiry_blocks: u32,
    pub policy: Option<PolicyTerms>,
}

impl Terms {
    pub fn new(network: &ZafeNetwork) -> Self {
        Self {
            network: network.name().to_owned(),
            proposal_expiry_blocks: DEFAULT_EXPIRY_BLOCKS,
            policy: None,
        }
    }

    pub fn check(&self) -> Result<(), NodeError> {
        let refuse = |what: &str| Err(NodeError::BadTerms(what.to_owned()));
        if ZafeNetwork::from_name(&self.network).is_none() {
            return refuse("unknown network");
        }
        if !EXPIRY_BLOCKS.contains(&self.proposal_expiry_blocks) {
            return refuse("payments stay open for 1 to 30 days");
        }
        if self.policy.is_some_and(|policy| policy.rules().is_none()) {
            return refuse("unknown spending policy");
        }
        Ok(())
    }
}

pub const DEFAULT_EXPIRY_BLOCKS: u32 = 7 * BLOCKS_PER_DAY;
const EXPIRY_BLOCKS: core::ops::RangeInclusive<u32> = BLOCKS_PER_DAY..=30 * BLOCKS_PER_DAY;

impl Invite {
    const PREFIX: &'static str = "zafe-invite-v";

    pub fn encode(&self) -> String {
        format!(
            "{}{}:{}",
            Self::PREFIX,
            version::INVITE,
            hex::encode(postcard::to_allocvec(self).expect("encodable"))
        )
    }

    pub fn decode(s: &str) -> Result<Self, NodeError> {
        let rest = s
            .trim()
            .strip_prefix(Self::PREFIX)
            .ok_or(NodeError::BadInvite)?;
        let (found, body) = rest.split_once(':').ok_or(NodeError::BadInvite)?;
        let found: u16 = found.parse().map_err(|_| NodeError::BadInvite)?;
        let body = hex::decode(body).map_err(|_| NodeError::BadInvite)?;
        version::check(Format::Invite, found)?;
        let invite: Self = postcard::from_bytes(&body).map_err(|_| NodeError::BadInvite)?;
        check_size(invite.threshold, invite.members)?;
        invite.terms.check()?;
        check_vault_name(&invite.name)?;
        Ok(invite)
    }

    pub fn agreed_bytes(&self) -> Result<Vec<u8>, NodeError> {
        postcard::to_allocvec(&(
            self.vault_id,
            self.creator,
            &self.name,
            self.threshold,
            self.members,
            &self.terms,
        ))
        .map_err(proto)
    }

    pub fn ids(&self) -> VaultIds {
        VaultIds {
            vault: self.vault_id,
            label: self.label,
        }
    }
}

#[derive(Default)]
pub struct SeqCounter(u64);

const SEQ_STEP_MICROS: u64 = 110 * 1_000_000;
const SEQ_TRIES: u32 = 5;

static LAST_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

impl SeqCounter {
    fn now() -> u64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_micros() as u64)
            .unwrap_or(0)
    }

    fn step_ahead(&mut self) {
        let furthest = Self::now().saturating_add(3 * SEQ_STEP_MICROS);
        self.0 = self
            .0
            .max(self.0.saturating_add(SEQ_STEP_MICROS).min(furthest));
    }

    pub fn next_seq(&mut self) -> u64 {
        use std::sync::atomic::Ordering;
        let now = Self::now();
        let floor = self.0;
        let mut last = LAST_SEQ.load(Ordering::SeqCst);
        loop {
            let next = last.max(floor).saturating_add(1).max(now);
            match LAST_SEQ.compare_exchange_weak(last, next, Ordering::SeqCst, Ordering::SeqCst) {
                Ok(_) => {
                    self.0 = next;
                    return next;
                }
                Err(current) => last = current,
            }
        }
    }
}

pub async fn send_fresh(
    relay: &RelayClient,
    me: &Identity,
    seq: &mut SeqCounter,
    mut seal: impl FnMut(u64) -> Result<Envelope, NodeError>,
) -> Result<(), NodeError> {
    let mut attempt = 0;
    loop {
        match relay.send(me, &seal(seq.next_seq())?).await {
            Err(RelayClientError::Status { status: 409, .. }) if attempt < SEQ_TRIES => {
                attempt += 1;
                if attempt > 1 {
                    seq.step_ahead();
                }
            }
            result => return Ok(result?),
        }
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VaultMaterial {
    pub descriptor: VaultDescriptor,
    pub log_key_epoch: u32,
    pub log_key: [u8; 32],
    pub relay: VaultRelay,
    pub policies: Vec<Vec<u8>>,
    pub next: Option<Box<VaultMaterial>>,
    pub before: Option<Box<VaultMaterial>>,
}

impl core::fmt::Debug for VaultMaterial {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.debug_struct("VaultMaterial")
            .field("vault", &self.descriptor.name)
            .field("members", &self.descriptor.members.len())
            .finish_non_exhaustive()
    }
}

impl VaultMaterial {
    pub fn to_bytes(&self) -> Result<Vec<u8>, NodeError> {
        Ok(version::encode(Format::VaultMaterial, self)?)
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, NodeError> {
        let material: Self = version::decode(Format::VaultMaterial, bytes)?;
        version::check(Format::Descriptor, material.descriptor.version)?;
        Ok(material)
    }

    pub fn ids(&self) -> VaultIds {
        VaultIds {
            vault: self.descriptor.vault_id,
            label: self.relay.label,
        }
    }

    pub fn label(&self) -> MailboxId {
        self.relay.label
    }

    pub fn log_key(&self) -> LogKey {
        LogKey::from_bytes(self.log_key_epoch, self.log_key)
    }

    pub fn with_next(&self, next: VaultMaterial) -> Self {
        Self {
            next: Some(Box::new(next)),
            ..self.clone()
        }
    }

    pub fn switched(&self) -> Option<Self> {
        let next = self.next.as_deref()?;
        Some(Self {
            before: Some(Box::new(Self {
                next: None,
                ..self.clone()
            })),
            next: None,
            ..next.clone()
        })
    }

    pub fn earlier(&self) -> Vec<&VaultMaterial> {
        let mut out = Vec::new();
        let mut at = self.before.as_deref();
        while let Some(material) = at {
            out.push(material);
            at = material.before.as_deref();
        }
        out
    }
}

mod relay_move;
mod setup;
pub use relay_move::*;
pub use setup::*;

pub(crate) const FIRST_SET: u32 = 0;

pub const MIN_MEMBERS: u16 = zafe_bonsai::vault::MIN_MEMBERS as u16;
pub const MAX_MEMBERS: u16 = zafe_bonsai::vault::MAX_MEMBERS as u16;
pub const MIN_THRESHOLD: u16 = 2;

pub(crate) fn check_vault_name(name: &str) -> Result<(), NodeError> {
    match crate::vault::valid_vault_name(name) {
        true => Ok(()),
        false => Err(NodeError::BadTerms(
            "a vault's name is one short line".into(),
        )),
    }
}

pub fn check_size(threshold: u16, members: u16) -> Result<(), NodeError> {
    if !(MIN_MEMBERS..=MAX_MEMBERS).contains(&members)
        || !(MIN_THRESHOLD..=members).contains(&threshold)
    {
        return Err(NodeError::Protocol(format!(
            "a vault has {MIN_MEMBERS} to {MAX_MEMBERS} members and needs {MIN_THRESHOLD} or more \
             of them to approve, not {threshold} of {members}"
        )));
    }
    Ok(())
}

pub async fn create_vault<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    creator: &Identity,
    name: &str,
    threshold: u16,
    members: u16,
    terms: Terms,
    rng: &mut R,
) -> Result<Invite, NodeError> {
    let mut vault_id = [0u8; 16];
    let mut label = [0u8; 16];
    let mut join_token = [0u8; 32];
    rng.fill_bytes(&mut vault_id);
    rng.fill_bytes(&mut label);
    rng.fill_bytes(&mut join_token);
    check_size(threshold, members)?;
    terms.check()?;
    check_vault_name(name)?;
    relay.info().await?;
    relay
        .create_mailbox(creator, label, &join_token, members)
        .await?;
    relay.set_threshold(creator, label, threshold).await?;
    Ok(Invite {
        vault_id,
        label,
        relay_url: relay.base_url().to_owned(),
        join_token,
        creator: creator.public().sig_pk,
        threshold,
        members,
        name: name.to_owned(),
        terms,
    })
}

pub async fn join_vault(
    relay: &RelayClient,
    member: &Identity,
    invite: &Invite,
) -> Result<(), NodeError> {
    relay.join(member, invite.label, invite.join_token).await?;
    Ok(())
}

#[derive(Clone, Debug)]
pub struct Membership {
    pub members: Vec<IdentityPublic>,
    pub sealed: bool,
    pub safety_words: Option<String>,
    pub waiting_for: Vec<[u8; 32]>,
}

pub async fn membership(
    relay: &RelayClient,
    who: &Identity,
    invite: &Invite,
    state_dir: &Path,
    key: &FileKey,
) -> Result<Membership, NodeError> {
    let response = relay.members(who, invite.label).await?;
    let mut out = Membership {
        members: response.members,
        sealed: response.sealed,
        safety_words: None,
        waiting_for: Vec::new(),
    };
    if out.sealed {
        let safety = safety_check(relay, who, invite, &out.members, state_dir, key).await?;
        out.safety_words = safety.agreed.map(|agreed| agreed.words);
        out.waiting_for = safety.waiting_for;
    }
    Ok(out)
}

pub async fn wait_for_safety_words(
    relay: &RelayClient,
    me: &Identity,
    invite: &Invite,
    state_dir: &Path,
    key: &FileKey,
    timeout: Duration,
) -> Result<String, NodeError> {
    let deadline = Instant::now() + timeout;
    loop {
        if let Some(words) = membership(relay, me, invite, state_dir, key)
            .await?
            .safety_words
        {
            return Ok(words);
        }
        if Instant::now() > deadline {
            return Err(NodeError::Timeout("the other members' safety values"));
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

fn safety_secret(state_dir: &Path, key: &FileKey, pinned: bool) -> Result<[u8; 32], NodeError> {
    let path = state_dir.join(state_dir::SAFETY_SECRET);
    let load = || -> Result<Option<[u8; 32]>, NodeError> {
        let bytes = match fs::read(&path) {
            Ok(b) => b,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(NodeError::Io(e.to_string())),
        };
        let plain = key.open(state_dir::SAFETY_SECRET, &bytes).ok_or_else(|| {
            NodeError::Protocol("this device's safety value can't be read".into())
        })?;
        Ok(Some(version::decode(Format::SafetySecret, &plain)?))
    };
    match load()? {
        Some(secret) => Ok(secret),
        None if pinned => Err(NodeError::Protocol(
            "this device's safety value is gone after it was revealed".into(),
        )),
        None => {
            let mut secret = [0u8; 32];
            rand::rngs::OsRng.fill_bytes(&mut secret);
            let sealed = key.seal(
                state_dir::SAFETY_SECRET,
                &version::encode(Format::SafetySecret, &secret)?,
            );
            fs::create_dir_all(state_dir).map_err(|e| NodeError::Io(e.to_string()))?;
            crate::durable::create_new(&path, &sealed).map_err(|e| NodeError::Io(e.to_string()))?;
            load()?.ok_or_else(|| NodeError::Io("safety value".into()))
        }
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
struct SafetyPin {
    members: Vec<IdentityPublic>,
    commitments: BTreeMap<[u8; 32], [u8; 32]>,
}

impl SafetyPin {
    fn load(path: &Path, key: &FileKey) -> Result<Option<Self>, NodeError> {
        let bytes = match fs::read(path) {
            Ok(b) => b,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(NodeError::Io(e.to_string())),
        };
        let plain = key.open(state_dir::SAFETY_PIN, &bytes).ok_or_else(|| {
            NodeError::Protocol("this device's safety word record can't be read".into())
        })?;
        Ok(Some(version::decode(Format::SafetyPin, &plain)?))
    }

    fn create(&self, state_dir: &Path, key: &FileKey) -> Result<Self, NodeError> {
        let path = state_dir.join(state_dir::SAFETY_PIN);
        let sealed = key.seal(
            state_dir::SAFETY_PIN,
            &version::encode(Format::SafetyPin, self)?,
        );
        fs::create_dir_all(state_dir).map_err(|e| NodeError::Io(e.to_string()))?;
        crate::durable::create_new(&path, &sealed).map_err(|e| NodeError::Io(e.to_string()))?;
        Self::load(&path, key)?.ok_or_else(|| NodeError::Io("safety word record".into()))
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Reveal {
    secret: [u8; 32],
    pq_key: Vec<u8>,
    key_record: [u8; 32],
}

impl Reveal {
    fn read(bytes: &[u8]) -> Option<(Self, PqPublic)> {
        let reveal: Self = version::decode(Format::SafetyReveal, bytes).ok()?;
        let pq_key = PqPublic::from_bytes(&reveal.pq_key).ok()?;
        Some((reveal, pq_key))
    }

    fn bound(&self, terms: &[u8], pq_key: &PqPublic) -> [u8; 32] {
        crate::sas::bound(terms, &pq_key.hash(), &self.key_record)
    }
}

pub(crate) struct Agreed {
    pub words: String,
    pub members: BTreeMap<[u8; 32], AgreedMember>,
}

pub(crate) struct AgreedMember {
    pub identity: IdentityPublic,
    pub pq_key: PqPublic,
    pub key_record: [u8; 32],
}

pub(crate) struct Safety {
    pub agreed: Option<Agreed>,
    pub waiting_for: Vec<[u8; 32]>,
}

pub(crate) struct Circle<'a> {
    pub domain: MailboxId,
    pub label: MailboxId,
    pub terms: Vec<u8>,
    pub key_record: [u8; 32],
    pub members: &'a [IdentityPublic],
    pub only_with: Option<IdentityPublic>,
    pub words: usize,
}

pub(crate) async fn safety_check(
    relay: &RelayClient,
    me: &Identity,
    invite: &Invite,
    members: &[IdentityPublic],
    state_dir: &Path,
    key: &FileKey,
) -> Result<Safety, NodeError> {
    let network = ZafeNetwork::from_name(&invite.terms.network)
        .ok_or_else(|| NodeError::BadTerms("unknown network".into()))?
        .network_type();
    let circle = Circle {
        domain: invite.vault_id,
        label: invite.label,
        terms: invite.agreed_bytes()?,
        key_record: KeyRecord::of(me, network, FIRST_SET).map_err(proto)?.hash(),
        members,
        only_with: None,
        words: crate::sas::SETUP_WORDS,
    };
    let by_pk = members
        .iter()
        .map(|member| (member.sig_pk, *member))
        .collect();
    let mail = read_inbox(relay, me, invite.label, &by_pk, 0).await?;
    let mail = mail.iter().map(|(_, sender, envelope)| (sender, envelope));
    safety_circle(relay, me, &circle, mail, state_dir, key).await
}

pub(crate) async fn safety_circle<'m>(
    relay: &RelayClient,
    me: &Identity,
    circle: &Circle<'_>,
    mail: impl Iterator<Item = (&'m IdentityPublic, &'m Envelope)>,
    state_dir: &Path,
    key: &FileKey,
) -> Result<Safety, NodeError> {
    let (vault, label) = (circle.domain, circle.label);
    let (terms, members) = (&circle.terms, circle.members);
    let waiting = |waiting_for| {
        Ok(Safety {
            agreed: None,
            waiting_for,
        })
    };
    let my_pk = me.public().sig_pk;
    let changed = |what: &str| {
        NodeError::Verification(format!(
            "{what} changed after this device revealed its safety value: stop, and start \
             a new setup"
        ))
    };
    let pinned = SafetyPin::load(&state_dir.join(state_dir::SAFETY_PIN), key)?;
    let secret = safety_secret(state_dir, key, pinned.is_some())?;
    let mut sorted = members.to_vec();
    sorted.sort();
    sorted.dedup();
    if pinned.as_ref().is_some_and(|p| p.members != sorted) {
        return Err(changed("The member list"));
    }
    let by_pk: BTreeMap<[u8; 32], IdentityPublic> = sorted.iter().map(|m| (m.sig_pk, *m)).collect();
    if !by_pk.contains_key(&my_pk) {
        return Err(NodeError::NotReady(
            "this device isn't a member of the setup".into(),
        ));
    }
    let others: Vec<[u8; 32]> = by_pk.keys().filter(|pk| **pk != my_pk).copied().collect();

    let mut commits = BTreeMap::<[u8; 32], Vec<[u8; 32]>>::new();
    let mut reveals = BTreeMap::<[u8; 32], (Reveal, PqPublic)>::new();
    for (sender, env) in mail {
        if by_pk.get(&sender.sig_pk) != Some(sender) {
            continue;
        }
        let kind = env.header.kind;
        if !matches!(kind, Kind::SafetyCommit | Kind::SafetyReveal) {
            continue;
        }
        let is_for_us_two = env.header.to == zafe_proto::Recipient::One(my_pk);
        if circle.only_with.is_some() != is_for_us_two {
            continue;
        }
        let Ok(payload) = env.open(me, sender) else {
            continue;
        };
        if kind == Kind::SafetyCommit {
            if let Ok(commitment) = payload.as_slice().try_into() {
                commits.entry(sender.sig_pk).or_default().push(commitment);
            }
        } else if let Some(reveal) = Reveal::read(&payload) {
            reveals.entry(sender.sig_pk).or_insert(reveal);
        }
    }
    if let Some(pin) = &pinned {
        if commits
            .iter()
            .any(|(pk, seen)| seen.iter().any(|c| pin.commitments.get(pk) != Some(c)))
        {
            return Err(changed("A member's commitment"));
        }
    }

    let my_pq_key = PqKeys::derive(me.seeds()).public().clone();
    let my_reveal = Reveal {
        secret,
        pq_key: my_pq_key.to_bytes(),
        key_record: circle.key_record,
    };
    let my_bound = my_reveal.bound(terms, &my_pq_key);
    let only_with = circle.only_with;
    let send = |kind: Kind, payload: Vec<u8>| async move {
        let to = only_with.map_or([0; 32], |peer| peer.sig_pk);
        let content = [to.as_slice(), &payload].concat();
        send_once(relay, me, label, kind, &content, |seq| match &only_with {
            None => Envelope::public(me, label, seq, kind, &payload).map_err(proto),
            Some(peer) => {
                Envelope::sealed(me, peer, label, seq, kind, &payload, &mut rand::rngs::OsRng)
                    .map_err(proto)
            }
        })
        .await
    };
    send(
        Kind::SafetyCommit,
        crate::sas::commitment(&vault, &my_pk, &secret, &my_bound).to_vec(),
    )
    .await?;
    let pin = match pinned {
        Some(pin) => pin,
        None => {
            let missing_commits: Vec<_> = others
                .iter()
                .filter(|pk| !commits.contains_key(*pk))
                .copied()
                .collect();
            if !missing_commits.is_empty() {
                return waiting(missing_commits);
            }
            let pin = SafetyPin {
                members: sorted,
                commitments: others.iter().map(|pk| (*pk, commits[pk][0])).collect(),
            };
            if pin.create(state_dir, key)? != pin {
                return Err(changed("What the relay shows"));
            }
            pin
        }
    };
    send(
        Kind::SafetyReveal,
        version::encode(Format::SafetyReveal, &my_reveal)?,
    )
    .await?;
    let missing_reveals: Vec<_> = others
        .iter()
        .filter(|pk| !reveals.contains_key(*pk))
        .copied()
        .collect();
    if !missing_reveals.is_empty() {
        return waiting(missing_reveals);
    }
    reveals.insert(my_pk, (my_reveal, my_pq_key));
    let mut shown = Vec::new();
    let mut agreed = BTreeMap::new();
    for (pk, (reveal, pq_key)) in reveals {
        let bound = reveal.bound(terms, &pq_key);
        let commitment = crate::sas::commitment(&vault, &pk, &reveal.secret, &bound);
        if pk != my_pk && commitment != pin.commitments[&pk] {
            return Err(NodeError::Verification(
                "a member's safety value doesn't match what it committed to, or its invite \
                 has other settings: stop, and start a new setup"
                    .into(),
            ));
        }
        shown.push(crate::sas::Shown {
            identity: by_pk[&pk],
            secret: reveal.secret,
            bound,
        });
        agreed.insert(
            pk,
            AgreedMember {
                identity: by_pk[&pk],
                pq_key,
                key_record: reveal.key_record,
            },
        );
    }
    Ok(Safety {
        agreed: Some(Agreed {
            words: crate::sas::words(&vault, &shown, circle.words),
            members: agreed,
        }),
        waiting_for: Vec::new(),
    })
}

type Sent = (String, MailboxId, [u8; 32], [u8; 32]);

static SENT: std::sync::Mutex<BTreeSet<Sent>> = std::sync::Mutex::new(BTreeSet::new());

pub(crate) async fn send_once(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
    kind: Kind,
    content: &[u8],
    seal: impl FnMut(u64) -> Result<Envelope, NodeError>,
) -> Result<(), NodeError> {
    let mut hasher = blake3::Hasher::new();
    hasher.update(&[kind as u8]);
    hasher.update(content);
    let name = (
        relay.base_url().to_owned(),
        label,
        me.public().sig_pk,
        *hasher.finalize().as_bytes(),
    );
    if SENT.lock().expect("not poisoned").contains(&name) {
        return Ok(());
    }
    send_fresh(relay, me, &mut SeqCounter::default(), seal).await?;
    SENT.lock().expect("not poisoned").insert(name);
    Ok(())
}

pub async fn cancel_setup(
    relay: &RelayClient,
    creator: &Identity,
    invite: &Invite,
) -> Result<bool, NodeError> {
    if creator.public().sig_pk != invite.creator {
        return Err(NodeError::Verification(
            "only the creator can cancel a setup".to_owned(),
        ));
    }
    Ok(relay.cancel_setup(creator, invite.label).await?)
}

pub async fn renew_invite(
    relay: &RelayClient,
    creator: &Identity,
    invite: &Invite,
) -> Result<bool, NodeError> {
    if creator.public().sig_pk != invite.creator {
        return Err(NodeError::Verification(
            "only the creator can renew an invite".to_owned(),
        ));
    }
    Ok(relay.renew_invite(creator, invite.label).await?)
}

pub async fn seal(
    relay: &RelayClient,
    creator: &Identity,
    invite: &Invite,
) -> Result<(), NodeError> {
    let members = relay.members(creator, invite.label).await?.members;
    if members.len() != usize::from(invite.members) {
        return Err(NodeError::NotReady(format!(
            "{} of {} members joined",
            members.len(),
            invite.members
        )));
    }
    relay
        .seal(
            creator,
            invite.label,
            members.iter().map(|m| m.sig_pk).collect(),
        )
        .await?;
    Ok(())
}

pub(crate) async fn open_next_log<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    descriptor: &VaultDescriptor,
    key: &LogKey,
    rng: &mut R,
) -> Result<(), NodeError> {
    let created = VaultEvent::Created {
        descriptor: descriptor.clone(),
        signatures: vec![(
            me.public().sig_pk,
            me.sign(&descriptor.signing_message().map_err(vault_err)?)
                .to_vec(),
        )],
    };
    let entry = LogEntry::create(
        me,
        key,
        descriptor.vault_id,
        0,
        zafe_proto::log::GENESIS_PREV_HASH,
        &created.to_bytes().map_err(vault_err)?,
        rng,
    )
    .map_err(proto)?;
    let request = zafe_proto::relay::Reseed {
        mailbox: crate::vault::next_label(key),
        members: descriptor.member_identities(),
        threshold: descriptor.threshold,
        from: 0,
        entries: vec![entry.to_bytes().map_err(proto)?],
        finish: true,
        timestamp: 0,
    };
    relay.reseed(me, request).await?;
    Ok(())
}

pub(crate) async fn read_next_log(
    relay: &RelayClient,
    me: &Identity,
    descriptor: &VaultDescriptor,
    key: &LogKey,
) -> Result<VaultState, NodeError> {
    let ids = VaultIds {
        vault: descriptor.vault_id,
        label: crate::vault::next_label(key),
    };
    let (_, state) = Box::pin(load_log(relay, me, ids, key)).await?;
    if state.descriptor != *descriptor {
        return Err(NodeError::Verification(
            "the new members' log starts with another vault".into(),
        ));
    }
    Box::pin(check_relay_membership(relay, me, ids.label, &state)).await?;
    Ok(state)
}

pub fn forget_setup(state_dir: &Path) -> std::io::Result<()> {
    for name in [
        state_dir::SAFETY_PIN,
        state_dir::SAFETY_SECRET,
        state_dir::SETUP_LOG_KEY,
    ] {
        match crate::durable::remove(&state_dir.join(name)) {
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            other => other?,
        }
    }
    Ok(())
}
async fn append_entry(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    entry: &LogEntry,
) -> Result<AppendResult, RelayClientError> {
    relay.append_log_to(me, ids.label, entry).await
}

pub async fn seal_when_full(
    relay: &RelayClient,
    me: &Identity,
    invite: &Invite,
    membership: Membership,
    state_dir: &Path,
    key: &FileKey,
) -> Result<Membership, NodeError> {
    if membership.sealed
        || me.public().sig_pk != invite.creator
        || membership.members.len() != usize::from(invite.members)
    {
        return Ok(membership);
    }
    seal(relay, me, invite).await?;
    self::membership(relay, me, invite, state_dir, key).await
}
pub async fn read_inbox(
    relay: &RelayClient,
    me: &Identity,
    mailbox: MailboxId,
    members: &BTreeMap<[u8; 32], IdentityPublic>,
    after: u64,
) -> Result<Vec<(u64, IdentityPublic, Envelope)>, NodeError> {
    let mut out = Vec::new();
    let mut guard = ReplayGuard::default();
    let mut pages = relay.inbox_pages(me, mailbox, after);
    while let Some(page) = pages.next().await? {
        for (c, envelope) in page {
            if envelope.header.mailbox != mailbox {
                continue;
            }
            let Some(sender) = members.get(&envelope.header.from) else {
                continue;
            };
            if envelope.verify(sender).is_err() || guard.check_and_record(&envelope.header).is_err()
            {
                continue;
            }
            out.push((c, *sender, envelope));
        }
    }
    Ok(out)
}

async fn fetch_rest(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
    key: &LogKey,
    chain: &mut Chain,
    state: &mut VaultState,
) -> Result<(), NodeError> {
    loop {
        let (batch, bytes) = relay.read_log_page(me, label, chain.len()).await?;
        let is_last = !zafe_proto::relay::page_may_continue(batch.len(), bytes);
        for entry in batch {
            chain
                .append(entry.clone(), &state.descriptor.member_identities())
                .map_err(chain_err)?;
            state.apply_entry(&entry, key);
        }
        if is_last {
            return Ok(());
        }
    }
}

async fn catch_up(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
    key: &LogKey,
    chain: &mut Chain,
    state: &mut VaultState,
) -> Result<(), NodeError> {
    let before = chain.len();
    fetch_rest(relay, me, label, key, chain, state).await?;
    if chain.len() > before {
        keep_copy(relay, chain);
    }
    Ok(())
}

pub(crate) fn save_copy(relay: &RelayClient, chain: &Chain) -> Result<(), NodeError> {
    if let Some(cache) = relay.log_cache() {
        cache.write(&chain.mailbox(), chain.entries())?;
    }
    Ok(())
}

pub(crate) fn keep_copy(relay: &RelayClient, chain: &Chain) {
    if let Err(e) = save_copy(relay, chain) {
        eprintln!("log copy: {e}");
    }
}

fn readable_part(
    cache: &LogCache,
    vault_id: MailboxId,
    key: &LogKey,
) -> Result<Option<(Chain, VaultState)>, NodeError> {
    let left = cache.remains(&vault_id)?.entries;
    let Some((first, rest)) = left.split_first() else {
        return Ok(None);
    };
    let Ok((mut chain, mut state)) = start_chain(first, vault_id, key) else {
        return Ok(None);
    };
    for entry in rest {
        if extend_chain(&mut chain, &mut state, [entry.clone()], key).is_err() {
            break;
        }
    }
    Ok(Some((chain, state)))
}

fn start_chain(
    first: &LogEntry,
    vault_id: MailboxId,
    key: &LogKey,
) -> Result<(Chain, VaultState), NodeError> {
    let state = VaultState::replay(std::slice::from_ref(first), key).map_err(vault_err)?;
    if state.descriptor.vault_id != vault_id {
        return Err(NodeError::Protocol(
            "the vault log belongs to another vault".into(),
        ));
    }
    let mut chain = Chain::new(vault_id);
    chain
        .append(first.clone(), &state.descriptor.member_identities())
        .map_err(chain_err)?;
    Ok((chain, state))
}

fn extend_chain(
    chain: &mut Chain,
    state: &mut VaultState,
    entries: impl IntoIterator<Item = LogEntry>,
    key: &LogKey,
) -> Result<(), NodeError> {
    for entry in entries {
        chain
            .append(entry.clone(), &state.descriptor.member_identities())
            .map_err(chain_err)?;
        state.apply_entry(&entry, key);
    }
    Ok(())
}

fn load_copy(
    relay: &RelayClient,
    vault_id: MailboxId,
    key: &LogKey,
) -> Result<Option<(Chain, VaultState)>, NodeError> {
    match relay.log_cache() {
        Some(cache) => copy_in(cache, vault_id, key),
        None => Ok(None),
    }
}

fn copy_in(
    cache: &LogCache,
    vault_id: MailboxId,
    key: &LogKey,
) -> Result<Option<(Chain, VaultState)>, NodeError> {
    let saved = cache.read(&vault_id)?;
    let Some((first, rest)) = saved.split_first() else {
        return Ok(None);
    };
    start_chain(first, vault_id, key)
        .and_then(|(mut chain, mut state)| {
            extend_chain(&mut chain, &mut state, rest.iter().cloned(), key)?;
            Ok((chain, state))
        })
        .map(Some)
        .map_err(|e| NodeError::LogCopyInvalid(e.to_string()))
}

pub(crate) fn log_from_copy(
    relay: &RelayClient,
    material: &VaultMaterial,
) -> Result<Option<(Chain, VaultState)>, NodeError> {
    let Some(cache) = relay.log_cache() else {
        return Ok(None);
    };
    let (vault, key) = (material.descriptor.vault_id, material.log_key());
    match copy_in(cache, vault, &key) {
        Err(NodeError::LogCopyInvalid(_)) => readable_part(cache, vault, &key),
        copy => copy,
    }
}

pub(crate) fn state_in_copy(
    relay: &RelayClient,
    vault_id: MailboxId,
    key: &LogKey,
) -> Result<Option<VaultState>, NodeError> {
    Ok(load_copy(relay, vault_id, key)?.map(|(_, state)| state))
}

pub fn state_from_copy(
    relay: &RelayClient,
    material: &VaultMaterial,
) -> Result<Option<(VaultState, u64)>, NodeError> {
    let Some(cache) = relay.log_cache() else {
        return Ok(None);
    };
    let vault = material.descriptor.vault_id;
    let Some((_, state)) = copy_in(cache, vault, &material.log_key())? else {
        return Ok(None);
    };
    let as_of = cache
        .relay_status(&vault)
        .last_reached
        .or_else(|| cache.written_at(&vault))
        .unwrap_or(0);
    Ok(Some((state, as_of)))
}

pub fn install_log_copy(
    cache: &LogCache,
    material: &VaultMaterial,
    entries: &[Vec<u8>],
) -> Result<u64, NodeError> {
    relay_move::drop_unreadable_move(cache.dir(), material);
    let parsed = entries
        .iter()
        .map(|b| LogEntry::from_bytes(b).map_err(proto))
        .collect::<Result<Vec<_>, _>>()?;
    let Some((first, rest)) = parsed.split_first() else {
        return Ok(cache.remains(&material.descriptor.vault_id)?.entries.len() as u64);
    };
    let key = material.log_key();
    let (mut chain, mut state) = start_chain(first, material.descriptor.vault_id, &key)?;
    extend_chain(&mut chain, &mut state, rest.iter().cloned(), &key)?;
    if state.descriptor != material.descriptor {
        return Err(NodeError::Protocol(
            "the log copy belongs to another vault".into(),
        ));
    }
    match cache.write(&material.descriptor.vault_id, chain.entries()) {
        Err(LogCacheError::Damaged) => {
            cache.mend(&material.descriptor.vault_id, chain.entries())?
        }
        written => drop(written?),
    }
    Ok(cache.remains(&material.descriptor.vault_id)?.entries.len() as u64)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LogAnchor {
    pub vault_id: MailboxId,
    pub len: u64,
    pub head: [u8; 32],
}

impl LogAnchor {
    pub fn of(chain: &Chain) -> Self {
        Self {
            vault_id: chain.mailbox(),
            len: chain.len(),
            head: chain.head(),
        }
    }

    pub fn check(&self, chain: &Chain) -> Result<(), NodeError> {
        if chain.mailbox() != self.vault_id {
            return Err(NodeError::Protocol(
                "the vault log belongs to another vault".into(),
            ));
        }
        if self.len == 0 {
            return Ok(());
        }
        if chain.len() < self.len {
            return Err(NodeError::RelayRolledBack {
                local_len: self.len,
            });
        }
        let at = chain.entries()[(self.len - 1) as usize]
            .hash()
            .map_err(proto)?;
        if at != self.head {
            return Err(NodeError::RelayForked {
                index: self.len - 1,
            });
        }
        Ok(())
    }
}

const MEMBERSHIP_RECHECK: Duration = Duration::from_secs(60);

type MembershipChecks = std::sync::Mutex<std::collections::HashMap<(String, MailboxId), Instant>>;

fn membership_checks() -> &'static MembershipChecks {
    static CHECKS: std::sync::OnceLock<MembershipChecks> = std::sync::OnceLock::new();
    CHECKS.get_or_init(Default::default)
}

pub async fn check_relay_membership(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
    state: &VaultState,
) -> Result<(), NodeError> {
    check_relay_membership_with(relay, me, label, state, None).await
}

fn membership_checked_recently(relay: &RelayClient, label: MailboxId) -> bool {
    let cache_key = (relay.base_url().to_string(), label);
    membership_checks()
        .lock()
        .expect("lock")
        .get(&cache_key)
        .is_some_and(|at| at.elapsed() < MEMBERSHIP_RECHECK)
}

type RelayMembers = (Vec<IdentityPublic>, Option<u16>);

async fn relay_members(
    relay: &RelayClient,
    me: &Identity,
    mailbox: MailboxId,
) -> Result<RelayMembers, NodeError> {
    match relay.mailbox_info(me, mailbox).await {
        Ok(info) => Ok((info.members, Some(info.threshold))),
        Err(RelayClientError::Status { status: 404, .. }) => {
            Ok((relay.members(me, mailbox).await?.members, None))
        }
        Err(e) => Err(e.into()),
    }
}

async fn check_relay_membership_with(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
    state: &VaultState,
    fetched: Option<Result<RelayMembers, NodeError>>,
) -> Result<(), NodeError> {
    if membership_checked_recently(relay, label) {
        return Ok(());
    }
    let (members, threshold) = match fetched {
        Some(fetched) => fetched?,
        None => relay_members(relay, me, label).await?,
    };
    let mismatch = |why: String| Err(NodeError::RelayMembership(why));
    let mut held: Vec<IdentityPublic> = members;
    for want in state.descriptor.member_identities() {
        match held.iter().position(|h| *h == want) {
            Some(i) => {
                held.remove(i);
            }
            None => return mismatch("a member is missing or has another key".into()),
        }
    }
    if !held.is_empty() {
        return mismatch(format!("{} extra key(s) on the relay", held.len()));
    }
    if let Some(t) = threshold {
        if t != 0 && t != state.descriptor.threshold {
            return mismatch(format!(
                "the relay lists a threshold of {t}, the vault's is {}",
                state.descriptor.threshold
            ));
        }
    }
    membership_checks()
        .lock()
        .expect("lock")
        .insert((relay.base_url().to_string(), label), Instant::now());
    Ok(())
}

pub async fn load_state(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<(Chain, VaultState), NodeError> {
    let result = Box::pin(load_state_inner(relay, me, material)).await;
    record_reach(relay, material.descriptor.vault_id, &result);
    result
}

pub(crate) fn record_reach<T>(
    relay: &RelayClient,
    vault: MailboxId,
    result: &Result<T, NodeError>,
) {
    let Some(cache) = relay.log_cache() else {
        return;
    };
    let reached = match result {
        Ok(_) => true,
        Err(NodeError::Relay(e)) => !e.is_unreachable(),
        Err(
            NodeError::RelayRolledBack { .. }
            | NodeError::RelayForked { .. }
            | NodeError::RelayLostVault { .. }
            | NodeError::RelayMembership(_),
        ) => true,
        Err(_) => return,
    };
    cache.record_relay(&vault, reached);
}

pub fn relay_busy_for(e: &NodeError) -> Option<u64> {
    match e {
        NodeError::Relay(RelayClientError::RateLimited { retry_after_secs }) => {
            Some(*retry_after_secs)
        }
        _ => None,
    }
}

pub fn relay_may_answer_later(e: &NodeError) -> bool {
    relay_unreachable(e) || relay_busy_for(e).is_some()
}

pub fn relay_unreachable(e: &NodeError) -> bool {
    matches!(e, NodeError::Relay(r) if r.is_unreachable())
}

async fn load_state_inner(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<(Chain, VaultState), NodeError> {
    let ids = material.ids();
    let members = async {
        match membership_checked_recently(relay, ids.label) {
            true => None,
            false => Some(relay_members(relay, me, ids.label).await),
        }
    };
    let log_key = material.log_key();
    let (log, members) =
        Box::pin(async { tokio::join!(load_log(relay, me, ids, &log_key), members) }).await;
    let (chain, state) = log?;
    if state.descriptor != material.descriptor {
        return Err(NodeError::Protocol(
            "the vault log belongs to another vault".into(),
        ));
    }
    Box::pin(check_relay_membership_with(
        relay, me, ids.label, &state, members,
    ))
    .await?;
    Ok((chain, state))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Followed {
    pub dropped: u64,
    pub entries: u64,
}

pub async fn follow_relay(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    key: &LogKey,
) -> Result<Followed, NodeError> {
    let Some(cache) = relay.log_cache() else {
        return Err(NodeError::Protocol(
            "this device keeps no copy to discard".into(),
        ));
    };
    let ours: Vec<LogEntry> = match load_copy(relay, ids.vault, key) {
        Ok(Some((copy, _))) => {
            match Box::pin(load_log(relay, me, ids, key)).await {
                Err(NodeError::RelayForked { .. }) => {}
                Err(e) => return Err(e),
                Ok(_) => {
                    return Err(NodeError::Protocol(
                        "the relay's log agrees with this device's copy".into(),
                    ))
                }
            }
            copy.entries().to_vec()
        }
        Ok(None) => {
            return Err(NodeError::Protocol(
                "this device has no copy to discard".into(),
            ))
        }
        Err(NodeError::LogCopyInvalid(_)) => cache.remains(&ids.vault)?.entries,
        Err(e) => return Err(e),
    };
    let bare = relay.clone().with_log_cache(None);
    let (theirs, state) = Box::pin(load_log(&bare, me, ids, key)).await?;
    Box::pin(check_relay_membership(&bare, me, ids.label, &state)).await?;
    let common = ours
        .iter()
        .zip(theirs.entries())
        .take_while(|(a, b)| matches!((a.hash(), b.hash()), (Ok(x), Ok(y)) if x == y))
        .count() as u64;
    cache.replace(&ids.vault, theirs.entries())?;
    Ok(Followed {
        dropped: ours.len() as u64 - common,
        entries: theirs.len(),
    })
}

pub async fn reload_log(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    descriptor: &VaultDescriptor,
    key: &LogKey,
    now_secs: u64,
) -> Result<(), NodeError> {
    let Some(cache) = relay.log_cache() else {
        return Ok(());
    };
    match load_copy(relay, ids.vault, key) {
        Err(NodeError::LogCopyInvalid(_)) => {}
        copy => return copy.map(drop),
    }
    let bare = relay.clone().with_log_cache(None);
    let (mut log, mut state) = Box::pin(load_log(&bare, me, ids, key)).await?;
    if state.descriptor != *descriptor {
        return Err(NodeError::Protocol(
            "the vault log belongs to another vault".into(),
        ));
    }
    Box::pin(check_relay_membership(&bare, me, ids.label, &state)).await?;
    let vouched = crate::contact::vouched_for(&bare, me, ids, &state, now_secs).await?;
    if vouched.iter().any(|anchor| anchor.check(&log).is_err()) {
        (log, state) = Box::pin(load_log(&bare, me, ids, key)).await?;
        Box::pin(check_relay_membership(&bare, me, ids.label, &state)).await?;
    }
    let left = readable_part(cache, ids.vault, key)?.map(|(chain, _)| LogAnchor::of(&chain));
    let last_seen = cache.remains(&ids.vault)?.last_seen.map(|seen| LogAnchor {
        vault_id: ids.vault,
        len: seen.len,
        head: seen.head,
    });
    for anchor in left.iter().chain(&last_seen).chain(&vouched) {
        anchor.check(&log)?;
    }
    cache.replace(&ids.vault, log.entries())?;
    Ok(())
}

pub async fn load_log(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    key: &LogKey,
) -> Result<(Chain, VaultState), NodeError> {
    let (chain, state, saved_len) = read_log_verified(relay, me, ids, key).await?;
    if saved_len == 0 || chain.len() > saved_len {
        keep_copy(relay, &chain);
    }
    Ok((chain, state))
}

pub(crate) async fn read_log_verified(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    key: &LogKey,
) -> Result<(Chain, VaultState, u64), NodeError> {
    let label = ids.label;
    let (mut chain, mut state, saved_len, rest) = match load_copy(relay, ids.vault, key)? {
        Some((mut chain, mut state)) => {
            let saved_len = chain.len();
            let last = chain.entries().last().expect("a saved copy has entries");
            let last_hash = last.hash().map_err(proto)?;
            let from = saved_len - 1;
            let (page, bytes) = match relay.read_log_page(me, label, from).await {
                Err(RelayClientError::Status { status: 404, .. }) => {
                    return Err(NodeError::RelayLostVault {
                        local_len: saved_len,
                    })
                }
                other => other?,
            };
            let Some(first) = page.first() else {
                return Err(NodeError::RelayRolledBack {
                    local_len: saved_len,
                });
            };
            if first.header.index != from || first.hash().map_err(proto)? != last_hash {
                return Err(NodeError::RelayForked { index: from });
            }
            let rest = zafe_proto::relay::page_may_continue(page.len(), bytes);
            extend_chain(&mut chain, &mut state, page.into_iter().skip(1), key)?;
            (chain, state, saved_len, rest)
        }
        None => {
            let (first_page, bytes) = relay.read_log_page(me, label, 0).await?;
            let first = first_page
                .first()
                .ok_or(NodeError::Invalid(VaultError::NotCreatedFirst))?;
            let rest = zafe_proto::relay::page_may_continue(first_page.len(), bytes);
            let (mut chain, mut state) = start_chain(first, ids.vault, key)?;
            extend_chain(&mut chain, &mut state, first_page.into_iter().skip(1), key)?;
            (chain, state, 0, rest)
        }
    };
    if rest {
        fetch_rest(relay, me, label, key, &mut chain, &mut state).await?;
    }
    Ok((chain, state, saved_len))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reseeded {
    Restored { entries: u64 },
    CaughtUp { appended: u64 },
    Current,
}

const RESEED_BATCH_BYTES: usize = 512 * 1024;

pub async fn reseed_relay(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    key: &LogKey,
) -> Result<Reseeded, NodeError> {
    use zafe_proto::relay::Reseed;
    let (chain, state) = load_copy(relay, ids.vault, key)?.ok_or_else(|| {
        NodeError::Protocol("this device has no copy of the vault log to restore from".into())
    })?;
    let total = chain.len();
    let raw: Vec<Vec<u8>> = chain
        .entries()
        .iter()
        .map(|e| e.to_bytes().map_err(proto))
        .collect::<Result<_, _>>()?;
    let members = state.descriptor.member_identities();
    let threshold = state.descriptor.threshold;

    let mut from = 0usize;
    for _ in 0..(raw.len() + 8) {
        let mut bytes = 0;
        let mut end = from;
        while end < raw.len() && (end == from || bytes + raw[end].len() <= RESEED_BATCH_BYTES) {
            bytes += raw[end].len();
            end += 1;
        }
        let request = Reseed {
            mailbox: ids.label,
            members: members.clone(),
            threshold,
            from: from as u64,
            entries: raw[from..end].to_vec(),
            finish: end == raw.len(),
            timestamp: 0,
        };
        let answer = relay.reseed(me, request).await?;
        if !answer.restored {
            Box::pin(check_relay_membership(relay, me, ids.label, &state)).await?;
            return catch_relay_up(relay, me, ids, &chain, answer.len).await;
        }
        if answer.open {
            return Ok(Reseeded::Restored { entries: total });
        }
        from = usize::try_from(answer.len)
            .ok()
            .filter(|n| *n <= raw.len())
            .ok_or_else(|| NodeError::Protocol("the relay holds more than we sent".into()))?;
    }
    Err(NodeError::Protocol(
        "could not restore the log on the relay".into(),
    ))
}

async fn catch_relay_up(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    chain: &Chain,
    relay_len: u64,
) -> Result<Reseeded, NodeError> {
    let ours = chain.entries();
    let shared = relay_len.min(chain.len());
    if shared > 0 {
        let at = shared - 1;
        let page = relay.read_log(me, ids.label, at).await?;
        let theirs = page.first().ok_or(NodeError::RelayRolledBack {
            local_len: chain.len(),
        })?;
        let same = theirs.header.index == at
            && theirs.hash().map_err(proto)? == ours[at as usize].hash().map_err(proto)?;
        if !same {
            return Err(NodeError::RelayForked { index: at });
        }
    }
    if relay_len >= chain.len() {
        return Ok(Reseeded::Current);
    }
    let mut appended = 0;
    for entry in &ours[relay_len as usize..] {
        match append_entry(relay, me, ids, entry).await? {
            AppendResult::Appended { .. } => appended += 1,
            AppendResult::Conflict { .. } => {
                return Err(NodeError::Protocol(
                    "the relay's log changed while it was being restored".into(),
                ))
            }
        }
    }
    Ok(Reseeded::CaughtUp { appended })
}

pub async fn append_event<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    chain: &mut Chain,
    state: &mut VaultState,
    event: &VaultEvent,
    rng: &mut R,
) -> Result<u64, NodeError> {
    append_event_if(relay, me, material, chain, state, event, &|_| Ok(()), rng).await
}

type Guard<'a> = dyn Fn(&VaultState) -> Result<(), NodeError> + Sync + 'a;

pub(crate) async fn append_event_if<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    chain: &mut Chain,
    state: &mut VaultState,
    event: &VaultEvent,
    guard: &Guard<'_>,
    rng: &mut R,
) -> Result<u64, NodeError> {
    match Box::pin(relay_move::write_target(relay, me, material, chain, state)).await? {
        Some((new, ids)) => {
            Box::pin(append_on(
                &new, me, material, ids, chain, state, event, guard, rng,
            ))
            .await
        }
        None => {
            Box::pin(append_on(
                relay,
                me,
                material,
                material.ids(),
                chain,
                state,
                event,
                guard,
                rng,
            ))
            .await
        }
    }
}

async fn append_on<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    ids: VaultIds,
    chain: &mut Chain,
    state: &mut VaultState,
    event: &VaultEvent,
    guard: &Guard<'_>,
    rng: &mut R,
) -> Result<u64, NodeError> {
    let bytes = event.to_bytes().map_err(proto)?;
    let key = material.log_key();
    for _ in 0..10 {
        guard(state)?;
        state
            .check(me.public().sig_pk, event)
            .map_err(NodeError::Invalid)?;
        let entry = LogEntry::create(me, &key, ids.vault, chain.len(), chain.head(), &bytes, rng)
            .map_err(proto)?;
        match append_entry(relay, me, ids, &entry).await? {
            AppendResult::Appended { index } => {
                chain
                    .append(entry.clone(), &state.descriptor.member_identities())
                    .map_err(proto)?;
                state.apply_entry(&entry, &key);
                keep_copy(relay, chain);
                return Ok(index);
            }
            AppendResult::Conflict { .. } => {
                catch_up(relay, me, ids.label, &key, chain, state).await?
            }
        }
    }
    Err(NodeError::Protocol(
        "could not append after 10 conflicts".into(),
    ))
}
pub fn members_by_pk(state: &VaultState) -> BTreeMap<[u8; 32], IdentityPublic> {
    state
        .descriptor
        .member_identities()
        .into_iter()
        .map(|m| (m.sig_pk, m))
        .collect()
}
pub async fn set_name<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    name: &str,
    rng: &mut R,
) -> Result<(), NodeError> {
    let name = name.trim();
    if !crate::vault::valid_name(name) || !crate::message::hides_nothing(name) {
        return Err(NodeError::Protocol("not a valid display name".into()));
    }
    let (mut chain, mut state) = load_state(relay, me, material).await?;
    let current = state.names.get(&me.public().sig_pk).map(String::as_str);
    if current.unwrap_or("") == name {
        return Ok(());
    }
    let event = VaultEvent::Name {
        name: name.to_owned(),
    };
    append_event(relay, me, material, &mut chain, &mut state, &event, rng).await?;
    Ok(())
}

pub async fn attest_backup<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
    at: u64,
    rng: &mut R,
) -> Result<(), NodeError> {
    let (mut chain, mut state) = load_state(relay, me, material).await?;
    let epoch = state.descriptor.epoch;
    if state
        .backups
        .get(&me.public().sig_pk)
        .is_some_and(|b| b.epoch == epoch)
    {
        return Ok(());
    }
    let event = VaultEvent::BackupVerified { epoch, at };
    append_event(relay, me, material, &mut chain, &mut state, &event, rng).await?;
    Ok(())
}
#[cfg(test)]
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sequence_numbers_never_go_back_across_counters() {
        let mut last = 0;
        for _ in 0..1000 {
            let seq = SeqCounter::default().next_seq();
            assert!(seq > last);
            last = seq;
        }
    }

    fn invite(name: &str) -> Invite {
        Invite {
            vault_id: [7; 16],
            label: [8; 16],
            relay_url: "https://testnet.server.zafe.cash".into(),
            join_token: [9; 32],
            creator: [3; 32],
            threshold: 2,
            members: 3,
            name: name.into(),
            terms: Terms::new(&ZafeNetwork::Test),
        }
    }

    #[test]
    fn invite_text_is_url_safe_and_small() {
        let invite = invite("Grants committee — Ops fund 2026");
        let text = invite.encode();
        assert!(text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-:._~".contains(&b)));
        assert!(text.len() < 440, "{} chars", text.len());
        assert_eq!(Invite::decode(&text).unwrap(), invite);
    }

    #[test]
    fn invites_from_another_version_are_rejected_as_such() {
        let text = invite("Ops").encode();
        let tag = format!("zafe-invite-v{}:", version::INVITE);
        assert!(text.starts_with(&tag));
        let newer = text.replacen(&tag, &format!("zafe-invite-v{}:", version::INVITE + 1), 1);
        match Invite::decode(&newer) {
            Err(NodeError::UnsupportedVersion(v)) => {
                assert_eq!(
                    (v.format, v.found, v.supported),
                    (Format::Invite, version::INVITE + 1, version::INVITE)
                );
                assert!(v.is_newer());
            }
            other => panic!("{other:?}"),
        }
        let older = text.replacen(&tag, "zafe-invite-v1:", 1);
        match Invite::decode(&older) {
            Err(NodeError::UnsupportedVersion(v)) => assert!(!v.is_newer()),
            other => panic!("{other:?}"),
        }
        assert!(matches!(
            Invite::decode("zafe-invite-vx:00"),
            Err(NodeError::BadInvite)
        ));
    }
}
