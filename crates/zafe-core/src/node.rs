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

use crate::{
    file_key::FileKey,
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
    LogCopy(#[from] crate::log_cache::LogCacheError),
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
    #[error("the new relay's history doesn't match the vault's: start the move again")]
    MoveConflict,
    #[error(transparent)]
    Link(#[from] crate::link::LinkError),
}

fn proto(e: impl core::fmt::Debug) -> NodeError {
    NodeError::Protocol(format!("{e:?}"))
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

impl VaultIds {
    pub const fn legacy(id: MailboxId) -> Self {
        Self {
            vault: id,
            label: id,
        }
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VaultRelay {
    pub url: Option<String>,
    pub label: MailboxId,
    pub create_token: Option<String>,
}

impl VaultRelay {
    pub fn legacy(vault_id: MailboxId) -> Self {
        Self {
            url: None,
            label: vault_id,
            create_token: None,
        }
    }

    pub fn url_or<'a>(&'a self, default: &'a str) -> &'a str {
        self.url.as_deref().unwrap_or(default)
    }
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
    pub relay_url: Option<String>,
    pub join_token: [u8; 32],
    pub creator: [u8; 32],
    pub threshold: u16,
    pub members: u16,
    pub name: String,
}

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
        postcard::from_bytes(&body).map_err(|_| NodeError::BadInvite)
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

static LAST_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

impl SeqCounter {
    pub fn next_seq(&mut self) -> u64 {
        use std::sync::atomic::Ordering;
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_micros() as u64)
            .unwrap_or(0);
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
            Err(RelayClientError::Status { status: 409, .. }) if attempt < 3 => attempt += 1,
            result => return Ok(result?),
        }
    }
}

#[derive(Clone, Serialize, Deserialize)]
pub struct VaultMaterial {
    pub descriptor: VaultDescriptor,
    pub log_key_epoch: u32,
    pub log_key: [u8; 32],
    pub relay: VaultRelay,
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
}

mod relay_move;
pub use relay_move::*;

pub const MIN_MEMBERS: u16 = 2;
pub const MAX_MEMBERS: u16 = 10;
pub const MIN_THRESHOLD: u16 = 2;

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
    rng: &mut R,
) -> Result<Invite, NodeError> {
    let mut vault_id = [0u8; 16];
    let mut label = [0u8; 16];
    let mut join_token = [0u8; 32];
    rng.fill_bytes(&mut vault_id);
    rng.fill_bytes(&mut label);
    rng.fill_bytes(&mut join_token);
    check_size(threshold, members)?;
    relay.info().await?;
    relay
        .create_mailbox(creator, label, &join_token, members)
        .await?;
    relay.set_threshold(creator, label, threshold).await?;
    Ok(Invite {
        vault_id,
        label,
        relay_url: Some(relay.base_url().to_owned()),
        join_token,
        creator: creator.public().sig_pk,
        threshold,
        members,
        name: name.to_owned(),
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
        let (words, waiting) =
            safety_check(relay, who, invite.ids(), &out.members, state_dir, key).await?;
        out.safety_words = words;
        out.waiting_for = waiting;
    }
    Ok(out)
}

type SafetySent = (String, MailboxId, [u8; 32], u8, [u8; 32]);

static SAFETY_SENT: std::sync::Mutex<BTreeSet<SafetySent>> = std::sync::Mutex::new(BTreeSet::new());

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

async fn safety_check(
    relay: &RelayClient,
    me: &Identity,
    ids: VaultIds,
    members: &[IdentityPublic],
    state_dir: &Path,
    key: &FileKey,
) -> Result<(Option<String>, Vec<[u8; 32]>), NodeError> {
    let (vault, label) = (ids.vault, ids.label);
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
    let mut reveals = BTreeMap::<[u8; 32], [u8; 32]>::new();
    for (_, sender, env) in read_inbox(relay, me, label, &by_pk, 0).await? {
        let Some(value) = env
            .open(me, &sender)
            .ok()
            .and_then(|p| <[u8; 32]>::try_from(p.as_slice()).ok())
        else {
            continue;
        };
        match env.header.kind {
            Kind::SafetyCommit => commits.entry(sender.sig_pk).or_default().push(value),
            Kind::SafetyReveal => {
                reveals.entry(sender.sig_pk).or_insert(value);
            }
            _ => {}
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

    let send = |kind: Kind, payload: [u8; 32]| async move {
        let key = (
            relay.base_url().to_owned(),
            label,
            my_pk,
            kind as u8,
            payload,
        );
        if SAFETY_SENT.lock().expect("not poisoned").contains(&key) {
            return Ok::<_, NodeError>(());
        }
        send_fresh(relay, me, &mut SeqCounter::default(), |seq| {
            Envelope::public(me, label, seq, kind, &payload).map_err(proto)
        })
        .await?;
        SAFETY_SENT.lock().expect("not poisoned").insert(key);
        Ok(())
    };
    send(
        Kind::SafetyCommit,
        crate::sas::commitment(&vault, &my_pk, &secret),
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
                return Ok((None, missing_commits));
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
    send(Kind::SafetyReveal, secret).await?;
    let missing_reveals: Vec<_> = others
        .iter()
        .filter(|pk| !reveals.contains_key(*pk))
        .copied()
        .collect();
    if !missing_reveals.is_empty() {
        return Ok((None, missing_reveals));
    }
    let mut values = vec![(*me.public(), secret)];
    for pk in &others {
        let value = reveals[pk];
        if crate::sas::commitment(&vault, pk, &value) != pin.commitments[pk] {
            return Err(NodeError::Verification(
                "a member's safety value doesn't match what it committed to: stop, and \
                 start a new setup"
                    .into(),
            ));
        }
        values.push((by_pk[pk], value));
    }
    Ok((Some(crate::sas::words(&vault, &values)), Vec::new()))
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

pub fn forget_setup(state_dir: &Path) -> std::io::Result<()> {
    for name in [state_dir::SAFETY_PIN, state_dir::SAFETY_SECRET] {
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
    let mut cursor = after;
    let mut guard = ReplayGuard::default();
    loop {
        let page = relay.inbox(me, mailbox, cursor).await?;
        let Some((last, _)) = page.last() else { break };
        cursor = *last;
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
        let batch = relay.read_log(me, label, chain.len()).await?;
        if batch.is_empty() {
            break;
        }
        for entry in batch {
            chain
                .append(entry.clone(), &state.descriptor.member_identities())
                .map_err(chain_err)?;
            state.apply_entry(&entry, key);
        }
    }
    Ok(())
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
    cache: &crate::log_cache::LogCache,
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
    cache: &crate::log_cache::LogCache,
    material: &VaultMaterial,
    entries: &[Vec<u8>],
) -> Result<u64, NodeError> {
    let parsed = entries
        .iter()
        .map(|b| LogEntry::from_bytes(b).map_err(proto))
        .collect::<Result<Vec<_>, _>>()?;
    let Some((first, rest)) = parsed.split_first() else {
        return Ok(cache.read(&material.descriptor.vault_id)?.len() as u64);
    };
    let key = material.log_key();
    let (mut chain, mut state) = start_chain(first, material.descriptor.vault_id, &key)?;
    extend_chain(&mut chain, &mut state, rest.iter().cloned(), &key)?;
    if state.descriptor != material.descriptor {
        return Err(NodeError::Protocol(
            "the log copy belongs to another vault".into(),
        ));
    }
    cache.write(&material.descriptor.vault_id, chain.entries())?;
    Ok(cache.read(&material.descriptor.vault_id)?.len() as u64)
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

fn record_reach<T>(relay: &RelayClient, vault: MailboxId, result: &Result<T, NodeError>) {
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
        Err(NodeError::LogCopyInvalid(_)) => cache.read(&ids.vault)?,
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
    match Box::pin(relay_move::write_target(relay, me, material, chain, state)).await? {
        Some((new, ids)) => {
            Box::pin(append_on(&new, me, material, ids, chain, state, event, rng)).await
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
    rng: &mut R,
) -> Result<u64, NodeError> {
    let bytes = event.to_bytes().map_err(proto)?;
    let key = material.log_key();
    for _ in 0..10 {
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
    if !crate::vault::valid_name(name) {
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
            relay_url: Some("https://testnet.relay.zafe.cash".into()),
            join_token: [9; 32],
            creator: [3; 32],
            threshold: 2,
            members: 3,
            name: name.into(),
        }
    }

    #[test]
    fn invite_text_is_url_safe_and_small() {
        let invite = invite("Grants committee — Ops fund 2026");
        let text = invite.encode();
        assert!(text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-:._~".contains(&b)));
        assert!(text.len() < 400, "{} chars", text.len());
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
