use serde::{de::DeserializeOwned, Deserialize, Serialize};

use crate::{
    envelope::{encode, Envelope, MailboxId},
    identity::{Identity, IdentityPublic},
    log::LogEntry,
    version::{self, Format},
    ProtoError,
};

const SIGNATURE_DOMAIN: &[u8] = b"Zafe relay request v1";

pub const UNSUPPORTED_VERSION_HEADER: &str = "zafe-supported-version";

pub const MAX_REQUEST_SKEW_SECS: u64 = 300;

pub trait RelayRequest: Serialize + DeserializeOwned {
    const ROUTE: &'static str;
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ServerName(String);

impl ServerName {
    pub fn of(address: &str) -> Self {
        let address = address.trim();
        let (scheme, rest) = address.split_once("://").unwrap_or(("https", address));
        let rest = rest.trim_end_matches('/');
        let (host, path) = match rest.split_once('/') {
            Some((host, path)) => (host, Some(path)),
            None => (rest, None),
        };
        let host = host.to_ascii_lowercase();
        let usual_port = match scheme.eq_ignore_ascii_case("http") {
            true => ":80",
            false => ":443",
        };
        let host = host.strip_suffix(usual_port).unwrap_or(&host);
        Self(match path {
            Some(path) => format!("{host}/{path}"),
            None => host.to_owned(),
        })
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }

    pub fn is_this_machine(&self) -> bool {
        let host = self.0.split('/').next().unwrap_or_default();
        let host = match host.strip_prefix('[') {
            Some(v6) => v6.split(']').next().unwrap_or_default(),
            None => host.split(':').next().unwrap_or_default(),
        };
        host == "localhost"
            || host == EMULATOR_HOST
            || host
                .parse::<std::net::IpAddr>()
                .is_ok_and(|ip| ip.is_loopback())
    }
}

pub const EMULATOR_HOST: &str = "10.0.2.2";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Signed<T> {
    pub payload: T,
    pub server: ServerName,
    pub signer: IdentityPublic,
    pub signature: Vec<u8>,
}

impl<T: RelayRequest> Signed<T> {
    pub fn new(identity: &Identity, server: &ServerName, payload: T) -> Result<Self, ProtoError> {
        let signature = identity.sign(&signed_bytes(server, &payload)?).to_vec();
        Ok(Self {
            payload,
            server: server.clone(),
            signer: *identity.public(),
            signature,
        })
    }

    pub fn verify(&self) -> Result<&T, ProtoError> {
        self.signer
            .verify(&signed_bytes(&self.server, &self.payload)?, &self.signature)?;
        Ok(&self.payload)
    }

    pub fn to_bytes(&self) -> Result<Vec<u8>, ProtoError> {
        encode_body(self)
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, ProtoError> {
        decode_body(bytes)
    }
}

fn signed_bytes<T: RelayRequest>(server: &ServerName, payload: &T) -> Result<Vec<u8>, ProtoError> {
    let mut out = SIGNATURE_DOMAIN.to_vec();
    out.extend_from_slice(&version::RELAY_API.to_le_bytes());
    out.extend_from_slice(&encode(&(T::ROUTE, server))?);
    out.extend_from_slice(&encode(payload)?);
    Ok(out)
}

macro_rules! routes {
    ($($request:ty => $route:literal,)*) => {
        $(impl RelayRequest for $request {
            const ROUTE: &'static str = $route;
        })*
    };
}

routes! {
    CreateMailbox => "/v1/mailbox/create",
    Join => "/v1/mailbox/join",
    Seal => "/v1/mailbox/seal",
    Remove => "/v1/mailbox/remove",
    CancelSetup => "/v1/mailbox/cancel",
    RenewInvite => "/v1/mailbox/renew",
    MembersRead => "/v1/mailbox/members",
    InfoRead => "/v1/mailbox/info",
    SetThreshold => "/v1/mailbox/threshold",
    Reseed => "/v1/mailbox/reseed",
    LeaveNote => "/v1/notes/leave",
    NotesRead => "/v1/notes/read",
    MailboxesRead => "/v1/mailboxes",
    RegisterPush => "/v1/push/register",
    ForgetPush => "/v1/push/forget",
    PostEnvelope => "/v1/envelope/send",
    InboxRead => "/v1/inbox",
    InboxAck => "/v1/inbox/ack",
    LabelledAppend => "/v1/log/append-labelled",
    LogRead => "/v1/log/read",
    WaitRequest => "/v1/wait",
    ReaderGrant => "/v1/reader/grant",
    ReaderRevoke => "/v1/reader/revoke",
    ReaderList => "/v1/reader/list",
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CreateMailbox {
    pub mailbox: MailboxId,
    pub join_token_hash: [u8; 32],
    pub max_members: u16,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Remove {
    pub mailbox: MailboxId,
    pub member: [u8; 32],
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CancelSetup {
    pub mailbox: MailboxId,
}

pub const INVITE_TTL_SECS: u64 = 72 * 3600;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RenewInvite {
    pub mailbox: MailboxId,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Join {
    pub mailbox: MailboxId,
    pub join_token: [u8; 32],
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Seal {
    pub mailbox: MailboxId,
    pub members: Vec<[u8; 32]>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct InboxRead {
    pub mailbox: MailboxId,
    pub after: u64,
    pub timestamp: u64,
}

pub const MAX_ACK_CURSORS: usize = 256;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct InboxAck {
    pub mailbox: MailboxId,
    pub cursors: Vec<u64>,
    pub timestamp: u64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct InboxAckResponse {
    pub deleted: u64,
}

pub const READ_PAGE: u64 = 500;

pub const MAX_BODY_BYTES: usize = 1024 * 1024;

pub const MAX_ENTRY_BYTES: usize = MAX_BODY_BYTES - 64 * 1024;

pub const RECIPIENT_FULL: &str = "this member's inbox is full for this sender";

pub const LOG_FULL: &str = "this vault's history is full on this relay";

pub const TOO_MANY_VAULTS: &str = "this key has created too many vaults on this relay";

pub const RELAY_FULL: &str = "this relay is full";

pub const READ_BUDGET_BYTES: usize = 16 * 1024 * 1024;

pub fn page_bytes<'a>(items: impl IntoIterator<Item = &'a [u8]>) -> usize {
    items.into_iter().map(<[u8]>::len).sum()
}

pub fn page_may_continue(len: usize, bytes: usize) -> bool {
    len as u64 >= READ_PAGE || bytes > READ_BUDGET_BYTES - MAX_BODY_BYTES
}

pub fn page_has_room(len: usize, bytes: usize, next: usize) -> bool {
    len == 0 || (len < READ_PAGE as usize && bytes + next <= READ_BUDGET_BYTES)
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LogRead {
    pub mailbox: MailboxId,
    pub from: u64,
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MembersRead {
    pub mailbox: MailboxId,
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct InfoRead {
    pub mailbox: MailboxId,
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct NotesRead {
    pub mailbox: MailboxId,
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LeaveNote {
    pub mailbox: MailboxId,
    pub vault_id: MailboxId,
    pub len: u64,
    pub head: [u8; 32],
    pub seen_at: u64,
    pub timestamp: u64,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct NotesResponse {
    pub notes: Vec<Vec<u8>>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SetThreshold {
    pub mailbox: MailboxId,
    pub threshold: u16,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Reseed {
    pub mailbox: MailboxId,
    pub members: Vec<IdentityPublic>,
    pub threshold: u16,
    pub from: u64,
    pub entries: Vec<Vec<u8>>,
    pub finish: bool,
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReseedResponse {
    pub len: u64,
    pub open: bool,
    pub restored: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MailboxesRead {
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MailboxesResponse {
    pub mailboxes: Vec<MailboxId>,
}

pub const MAX_WAIT_SECS: u32 = 25;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct WaitRequest {
    pub mailbox: MailboxId,
    pub log_len: u64,
    pub inbox_after: u64,
    pub max_wait_secs: u32,
    pub timestamp: u64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct WaitResponse {
    pub log_len: u64,
    pub inbox_cursor: u64,
}

impl WaitResponse {
    pub fn is_news(&self, log_len: u64, inbox_after: u64) -> bool {
        self.log_len > log_len || self.inbox_cursor > inbox_after
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MembersResponse {
    pub members: Vec<IdentityPublic>,
    pub sealed: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MailboxInfo {
    pub members: Vec<IdentityPublic>,
    pub sealed: bool,
    pub threshold: u16,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct InboxResponse {
    pub envelopes: Vec<(u64, Vec<u8>)>,
}

impl InboxResponse {
    pub fn decoded(&self) -> Vec<(u64, Envelope)> {
        self.envelopes
            .iter()
            .filter_map(|(cursor, bytes)| Some((*cursor, Envelope::from_bytes(bytes).ok()?)))
            .collect()
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LogResponse {
    pub entries: Vec<Vec<u8>>,
}

impl LogResponse {
    pub fn decoded(&self) -> Result<Vec<LogEntry>, ProtoError> {
        self.entries
            .iter()
            .map(|b| LogEntry::from_bytes(b))
            .collect()
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum AppendResult {
    Appended { index: u64 },
    Conflict { len: u64 },
}

pub fn join_token_hash(token: &[u8; 32]) -> [u8; 32] {
    blake2b_simd::Params::new()
        .hash_length(32)
        .personal(b"Zafe_JoinToken__")
        .hash(token)
        .as_bytes()
        .try_into()
        .expect("32 bytes")
}

pub fn encode_body<T: Serialize>(value: &T) -> Result<Vec<u8>, ProtoError> {
    Ok(version::encode(Format::RelayApi, value)?)
}

pub fn decode_body<T: DeserializeOwned>(bytes: &[u8]) -> Result<T, ProtoError> {
    Ok(version::decode(Format::RelayApi, bytes)?)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum PushPlatform {
    Apns,
    Fcm,
    FcmFid,
}

impl PushPlatform {
    pub fn as_str(&self) -> &'static str {
        match self {
            PushPlatform::Apns => "apns",
            PushPlatform::Fcm => "fcm",
            PushPlatform::FcmFid => "fcm-fid",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RegisterPush {
    pub mailbox: MailboxId,
    pub platform: PushPlatform,
    pub token: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ForgetPush {
    pub mailbox: MailboxId,
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LabelledAppend {
    pub mailbox: MailboxId,
    pub entry: Vec<u8>,
    pub timestamp: u64,
}

impl LabelledAppend {
    pub fn new(mailbox: MailboxId, entry: &LogEntry, timestamp: u64) -> Result<Self, ProtoError> {
        Ok(Self {
            mailbox,
            entry: entry.to_bytes()?,
            timestamp,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PostEnvelope {
    pub envelope: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReaderGrant {
    pub mailbox: MailboxId,
    pub vault_id: MailboxId,
    pub reader: IdentityPublic,
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReaderRevoke {
    pub mailbox: MailboxId,
    pub reader: [u8; 32],
    pub timestamp: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReaderList {
    pub mailbox: MailboxId,
    pub timestamp: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReaderInfo {
    pub reader: IdentityPublic,
    pub granted_day: u32,
    pub last_seen_day: u32,
    pub revoked: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReadersResponse {
    pub readers: Vec<ReaderInfo>,
}

pub const READER_REVOKED: &str = "this computer was unlinked from the vault";

pub const TOO_MANY_READERS: &str = "this member already has two linked computers";

pub const MAX_READERS_PER_MEMBER: usize = 2;

pub const READER_IDLE_DAYS: u32 = 90;

pub const CREATE_TOKEN_HEADER: &str = "zafe-create-token";

pub const UNKNOWN_MAILBOX: &str = "unknown mailbox";

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct RelayInfo {
    pub versions: RelayVersions,
    pub limits: RelayLimits,
    pub push: bool,
    pub create_token: bool,
    pub expiry: RelayExpiry,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct RelayVersions {
    pub relay_api: u16,
    pub envelope: u16,
    pub log_entry: u16,
}

impl RelayVersions {
    pub const fn current() -> Self {
        Self {
            relay_api: version::RELAY_API,
            envelope: version::ENVELOPE,
            log_entry: version::LOG_ENTRY,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct RelayLimits {
    pub max_body_bytes: u64,
    pub max_entry_bytes: u64,
    pub max_members: u16,
    pub log_bytes: Option<u64>,
    pub delivery_bytes: Option<u64>,
    pub envelopes_per_pair: Option<u64>,
    pub pair_bytes: Option<u64>,
    pub author_log_bytes: Option<u64>,
    pub mailboxes_per_key: Option<u64>,
    pub requests_per_minute: Option<u32>,
    pub delivery_retention_days: u32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct RelayExpiry {
    pub idle_days: Option<u32>,
    pub unused_days: Option<u32>,
}
