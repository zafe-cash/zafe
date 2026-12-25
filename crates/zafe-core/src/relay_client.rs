use std::time::{SystemTime, UNIX_EPOCH};

use serde::{de::DeserializeOwned, Serialize};
use zafe_proto::{
    relay::{
        decode_body, join_token_hash, AppendResult, CancelSetup, CreateMailbox, ForgetPush,
        InboxAck, InboxAckResponse, InboxRead, InboxResponse, Join, LabelledAppend, LeaveNote,
        LogRead, LogResponse, MailboxInfo, MailboxesRead, MailboxesResponse, MembersRead,
        MembersResponse, NotesResponse, PostEnvelope, PushPlatform, RegisterPush, RelayInfo,
        Remove, RenewInvite, Reseed, ReseedResponse, Seal, SetThreshold, Signed, WaitRequest,
        WaitResponse, CREATE_TOKEN_HEADER, MAX_ACK_CURSORS, MAX_WAIT_SECS, UNKNOWN_MAILBOX,
        UNSUPPORTED_VERSION_HEADER,
    },
    relay::{
        ReaderGrant, ReaderInfo, ReaderList, ReaderRevoke, ReadersResponse, READER_REVOKED,
        TOO_MANY_READERS,
    },
    version::{Format, UnsupportedVersion},
    Envelope, Identity, IdentityPublic, LogEntry, MailboxId, ProtoError,
};

use crate::node::LogAnchor;

#[derive(Debug, thiserror::Error)]
pub enum RelayClientError {
    #[error("relay returned {status}: {body}")]
    Status { status: u16, body: String },
    #[error("transport: {message}")]
    Transport {
        failure: crate::net::NetFailure,
        message: String,
    },
    #[error("the relay is busy; try again in {retry_after_secs} s")]
    RateLimited { retry_after_secs: u64 },
    #[error("the relay's storage for this vault is full: {detail}")]
    StorageFull { detail: String },
    #[error("encoding")]
    Encoding,
    #[error("the relay speaks {format} version {relay_supports}, this app {ours}")]
    VersionRejected {
        format: Format,
        ours: u16,
        relay_supports: u16,
    },
    #[error(transparent)]
    UnsupportedVersion(#[from] UnsupportedVersion),
    #[error("the relay's response is over {MAX_RESPONSE_BYTES} bytes")]
    ResponseTooLarge,
    #[error("the relay's inbox doesn't end")]
    EndlessInbox,
    #[error("the relay's address has to start with https://")]
    Unencrypted,
    #[error("the relay is too old for {route}")]
    RelayTooOld { route: &'static str },
    #[error("this relay needs a create token")]
    CreateTokenRefused,
    #[error("this computer was unlinked from the vault")]
    ReaderRevoked,
    #[error("this member already has two linked computers on the server")]
    TooManyReaders,
}

pub fn set_relay_alias(from: &str, to: &str) {
    let mut map = ALIASES.lock().expect("lock");
    map.insert(
        from.trim().trim_end_matches('/').to_ascii_lowercase(),
        to.trim().to_owned(),
    );
}

static ALIASES: std::sync::Mutex<std::collections::BTreeMap<String, String>> =
    std::sync::Mutex::new(std::collections::BTreeMap::new());

fn relay_alias(url: &str) -> String {
    let key = url.trim().trim_end_matches('/').to_ascii_lowercase();
    ALIASES
        .lock()
        .expect("lock")
        .get(&key)
        .cloned()
        .unwrap_or_else(|| url.to_owned())
}

pub const MAX_RESPONSE_BYTES: usize = 64 * 1024 * 1024;

pub const MAX_INBOX_PAGES: usize = 40;

const EMULATOR_HOST: &str = "10.0.2.2";

fn goes_in_the_clear(url: &str) -> bool {
    let Ok(url) = reqwest::Url::parse(url) else {
        return false;
    };
    let host = url.host_str().unwrap_or_default();
    let is_here = host == "localhost"
        || host == EMULATOR_HOST
        || host
            .trim_matches(['[', ']'])
            .parse::<std::net::IpAddr>()
            .is_ok_and(|ip| ip.is_loopback());
    url.scheme() == "http" && !is_here
}

const MAX_REASON_CHARS: usize = 200;

fn reason(body: &[u8]) -> String {
    let most = body.len().min(MAX_REASON_CHARS * 4);
    String::from_utf8_lossy(&body[..most])
        .chars()
        .take(MAX_REASON_CHARS)
        .collect()
}

impl RelayClientError {
    pub fn is_unreachable(&self) -> bool {
        match self {
            RelayClientError::Transport { .. } => true,
            RelayClientError::Status { status, .. } => (502..=504).contains(status),
            _ => false,
        }
    }

    pub fn is_busy(&self) -> bool {
        matches!(self, RelayClientError::RateLimited { .. })
    }

    pub fn app_outdated(&self) -> bool {
        match self {
            RelayClientError::VersionRejected {
                ours,
                relay_supports,
                ..
            } => ours < relay_supports,
            RelayClientError::UnsupportedVersion(v) => v.is_newer(),
            _ => false,
        }
    }
}

fn route_missing(route: &'static str) -> impl FnOnce(RelayClientError) -> RelayClientError {
    move |e| match e {
        RelayClientError::Status { status: 404, body } if body != UNKNOWN_MAILBOX => {
            RelayClientError::RelayTooOld { route }
        }
        e => e,
    }
}

fn decoding(e: ProtoError) -> RelayClientError {
    match e {
        ProtoError::UnsupportedVersion(v) => RelayClientError::UnsupportedVersion(v),
        _ => RelayClientError::Encoding,
    }
}

fn body_format(_path: &str) -> Format {
    Format::RelayApi
}

pub struct InboxPages<'a> {
    relay: &'a RelayClient,
    who: &'a Identity,
    mailbox: MailboxId,
    after: Option<u64>,
    left: usize,
}

impl InboxPages<'_> {
    pub async fn next(&mut self) -> Result<Option<Vec<(u64, Envelope)>>, RelayClientError> {
        let Some(after) = self.after else {
            return Ok(None);
        };
        self.left = self
            .left
            .checked_sub(1)
            .ok_or(RelayClientError::EndlessInbox)?;
        let (page, next) = self.relay.inbox_page(self.who, self.mailbox, after).await?;
        if next.is_some_and(|next| next <= after) {
            return Err(RelayClientError::EndlessInbox);
        }
        self.after = next;
        Ok(Some(page))
    }
}

#[derive(Clone)]
pub struct RelayClient {
    base: String,
    http: reqwest::Client,
    log_cache: Option<crate::log_cache::LogCache>,
    create_token: Option<String>,
}

fn transport(e: impl std::error::Error + 'static) -> RelayClientError {
    RelayClientError::Transport {
        failure: crate::net::NetFailure::of(&e),
        message: crate::net::error_chain(&e),
    }
}

pub const CONNECT_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(10);
pub const REQUEST_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(60);
pub const WAIT_GRACE: std::time::Duration = std::time::Duration::from_secs(15);

pub const TOR_EXTRA_TIME: std::time::Duration = std::time::Duration::from_secs(30);

const TOO_LARGE: &str = "relay response too large";

struct RawResponse {
    status: u16,
    retry_after: Option<String>,
    supported_version: Option<String>,
    www_authenticate: Option<String>,
    body: Vec<u8>,
}

type ExtraHeader = Option<(&'static str, String)>;

async fn over_tor(
    client: &zcash_client_backend::tor::Client,
    url: String,
    body: Option<Vec<u8>>,
    header: ExtraHeader,
) -> Result<RawResponse, RelayClientError> {
    use http_body_util::BodyExt;
    use zcash_client_backend::tor::{self, http::HttpError};

    let uri: tonic::transport::Uri = url.parse().map_err(transport)?;
    let read_body = |mut incoming: hyper::body::Incoming| async move {
        let mut out = Vec::new();
        while let Some(frame) = incoming.frame().await {
            if let Ok(data) = frame.map_err(HttpError::from)?.into_data() {
                if out.len() + data.len() > MAX_RESPONSE_BYTES {
                    return Err(tor::Error::Io(std::io::Error::other(TOO_LARGE)));
                }
                out.extend_from_slice(&data);
            }
        }
        Ok::<_, tor::Error>(bytes::Bytes::from(out))
    };
    let response = match body {
        None => client.http_get(uri, |b| b, read_body, 0, |_| None).await,
        Some(body) => {
            client
                .http_post(
                    uri,
                    |b| {
                        let b = b.header("content-type", "application/octet-stream");
                        match &header {
                            Some((name, value)) => b.header(*name, value.as_str()),
                            None => b,
                        }
                    },
                    http_body_util::Full::new(bytes::Bytes::from(body)),
                    read_body,
                    0,
                    |_| None,
                )
                .await
        }
    }
    .map_err(|e| match &e {
        tor::Error::Io(io) if io.to_string() == TOO_LARGE => RelayClientError::ResponseTooLarge,
        _ => transport(e),
    })?;
    let header = |name: &str| {
        response
            .headers()
            .get(name)
            .and_then(|v| v.to_str().ok())
            .map(str::to_owned)
    };
    Ok(RawResponse {
        status: response.status().as_u16(),
        retry_after: header("retry-after"),
        supported_version: header(UNSUPPORTED_VERSION_HEADER),
        www_authenticate: header("www-authenticate"),
        body: response.body().to_vec(),
    })
}

fn http_builder() -> reqwest::ClientBuilder {
    reqwest::Client::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(REQUEST_TIMEOUT)
        .redirect(reqwest::redirect::Policy::none())
}

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

impl RelayClient {
    pub fn new(base: impl Into<String>) -> Self {
        Self {
            base: base.into().trim_end_matches('/').to_owned(),
            http: http_builder().build().unwrap_or_default(),
            log_cache: crate::log_cache::configured(),
            create_token: None,
        }
    }

    pub fn pooled(base: impl Into<String>) -> Self {
        static HTTP: std::sync::OnceLock<reqwest::Client> = std::sync::OnceLock::new();
        Self {
            base: base.into().trim_end_matches('/').to_owned(),
            http: HTTP
                .get_or_init(|| http_builder().build().unwrap_or_default())
                .clone(),
            log_cache: crate::log_cache::configured(),
            create_token: None,
        }
    }

    pub fn with_log_cache(mut self, cache: Option<crate::log_cache::LogCache>) -> Self {
        self.log_cache = cache;
        self
    }

    pub fn base_url(&self) -> &str {
        &self.base
    }

    pub fn at(&self, url: &str) -> Self {
        Self {
            base: relay_alias(url).trim_end_matches('/').to_owned(),
            http: self.http.clone(),
            log_cache: self.log_cache.clone(),
            create_token: None,
        }
    }

    pub fn log_cache(&self) -> Option<&crate::log_cache::LogCache> {
        self.log_cache.as_ref()
    }

    pub fn with_extra_root(
        base: impl Into<String>,
        root_der: &[u8],
    ) -> Result<Self, RelayClientError> {
        let root = reqwest::Certificate::from_der(root_der).map_err(transport)?;
        let http = http_builder()
            .add_root_certificate(root)
            .build()
            .map_err(transport)?;
        Ok(Self {
            base: base.into().trim_end_matches('/').to_owned(),
            http,
            log_cache: crate::log_cache::configured(),
            create_token: None,
        })
    }

    pub fn with_create_token(mut self, token: Option<&str>) -> Self {
        self.create_token = token
            .map(str::trim)
            .filter(|t| !t.is_empty())
            .map(str::to_owned);
        self
    }

    pub fn create_token(&self) -> Option<&str> {
        self.create_token.as_deref()
    }

    pub async fn health(&self) -> Result<(), RelayClientError> {
        let response = self.exchange("/health", None, None, None).await?;
        if (200..300).contains(&response.status) && response.body == b"ok" {
            Ok(())
        } else {
            Err(RelayClientError::Status {
                status: response.status,
                body: reason(&response.body),
            })
        }
    }

    async fn exchange(
        &self,
        path: &str,
        body: Option<Vec<u8>>,
        timeout: Option<std::time::Duration>,
        header: ExtraHeader,
    ) -> Result<RawResponse, RelayClientError> {
        use crate::tor::{self, Purpose, Route};
        let url = format!("{}{path}", self.base);
        if goes_in_the_clear(&url) {
            return Err(RelayClientError::Unencrypted);
        }
        match tor::route(Purpose::Relay, tor::ROUTE_WAIT)
            .await
            .map_err(|b| RelayClientError::Transport {
                failure: b.into(),
                message: b.to_string(),
            })? {
            Route::Direct(lease) => {
                lease
                    .guard(self.direct(url, body, timeout, header), || {
                        RelayClientError::Transport {
                            failure: crate::net::NetFailure::TorConnecting,
                            message: tor::revoked_error().to_string(),
                        }
                    })
                    .await
            }
            Route::Tor(client) => {
                let limit = timeout.unwrap_or(REQUEST_TIMEOUT) + TOR_EXTRA_TIME;
                tokio::time::timeout(limit, over_tor(&client, url, body, header))
                    .await
                    .map_err(|_| RelayClientError::Transport {
                        failure: crate::net::NetFailure::Timeout,
                        message: "the relay didn't answer in time (through Tor)".into(),
                    })?
            }
        }
    }

    async fn direct(
        &self,
        url: String,
        body: Option<Vec<u8>>,
        timeout: Option<std::time::Duration>,
        header: ExtraHeader,
    ) -> Result<RawResponse, RelayClientError> {
        let mut request = match body {
            Some(body) => self
                .http
                .post(url)
                .header("content-type", "application/octet-stream")
                .body(body),
            None => self.http.get(url),
        };
        if let Some((name, value)) = header {
            request = request.header(name, value);
        }
        if let Some(timeout) = timeout {
            request = request.timeout(timeout);
        }
        let mut response = request.send().await.map_err(transport)?;
        let status = response.status().as_u16();
        let header = |name: &str| {
            response
                .headers()
                .get(name)
                .and_then(|v| v.to_str().ok())
                .map(str::to_owned)
        };
        let (retry_after, supported_version, www_authenticate) = (
            header("retry-after"),
            header(UNSUPPORTED_VERSION_HEADER),
            header("www-authenticate"),
        );
        if response
            .content_length()
            .is_some_and(|n| n > MAX_RESPONSE_BYTES as u64)
        {
            return Err(RelayClientError::ResponseTooLarge);
        }
        let mut body = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(transport)? {
            if body.len() + chunk.len() > MAX_RESPONSE_BYTES {
                return Err(RelayClientError::ResponseTooLarge);
            }
            body.extend_from_slice(&chunk);
        }
        Ok(RawResponse {
            status,
            retry_after,
            supported_version,
            www_authenticate,
            body,
        })
    }

    async fn post(&self, path: &str, body: Vec<u8>) -> Result<Vec<u8>, RelayClientError> {
        self.post_with_timeout(path, body, None).await
    }

    async fn post_with_timeout(
        &self,
        path: &str,
        body: Vec<u8>,
        timeout: Option<std::time::Duration>,
    ) -> Result<Vec<u8>, RelayClientError> {
        let header = self
            .create_token
            .clone()
            .filter(|_| matches!(path, "/v1/mailbox/create" | "/v1/mailbox/reseed"))
            .map(|t| (CREATE_TOKEN_HEADER, t));
        let response = self.exchange(path, Some(body), timeout, header).await?;
        let status = response.status;
        if status == 401 && response.www_authenticate.as_deref() == Some(CREATE_TOKEN_HEADER) {
            return Err(RelayClientError::CreateTokenRefused);
        }
        if status == 426 {
            let format = body_format(path);
            let relay_supports = response
                .supported_version
                .and_then(|v| v.parse().ok())
                .unwrap_or(0);
            return Err(RelayClientError::VersionRejected {
                format,
                ours: format.current(),
                relay_supports,
            });
        }
        if status == 429 {
            let retry_after_secs = response
                .retry_after
                .and_then(|v| v.parse().ok())
                .unwrap_or(60);
            return Err(RelayClientError::RateLimited { retry_after_secs });
        }
        let bytes = response.body;
        if status == 507 {
            return Err(RelayClientError::StorageFull {
                detail: reason(&bytes),
            });
        }
        if status == 409 && bytes == TOO_MANY_READERS.as_bytes() {
            return Err(RelayClientError::TooManyReaders);
        }
        if status == 403 && bytes == READER_REVOKED.as_bytes() {
            return Err(RelayClientError::ReaderRevoked);
        }
        if !(200..300).contains(&status) {
            return Err(RelayClientError::Status {
                status,
                body: reason(&bytes),
            });
        }
        Ok(bytes)
    }

    async fn signed<T, R>(
        &self,
        path: &str,
        who: &Identity,
        payload: T,
    ) -> Result<R, RelayClientError>
    where
        T: Serialize + DeserializeOwned,
        R: DeserializeOwned,
    {
        let body = Signed::new(who, payload)
            .and_then(|s| s.to_bytes())
            .map_err(|_| RelayClientError::Encoding)?;
        decode_body(&self.post(path, body).await?).map_err(decoding)
    }

    pub async fn create_mailbox(
        &self,
        creator: &Identity,
        mailbox: MailboxId,
        join_token: &[u8; 32],
        max_members: u16,
    ) -> Result<(), RelayClientError> {
        let payload = CreateMailbox {
            max_members,
            mailbox,
            join_token_hash: join_token_hash(join_token),
        };
        self.signed("/v1/mailbox/create", creator, payload).await
    }

    pub async fn join(
        &self,
        member: &Identity,
        mailbox: MailboxId,
        join_token: [u8; 32],
    ) -> Result<(), RelayClientError> {
        self.signed(
            "/v1/mailbox/join",
            member,
            Join {
                mailbox,
                join_token,
            },
        )
        .await
    }

    pub async fn seal(
        &self,
        creator: &Identity,
        mailbox: MailboxId,
        members: Vec<[u8; 32]>,
    ) -> Result<(), RelayClientError> {
        self.signed("/v1/mailbox/seal", creator, Seal { mailbox, members })
            .await
    }

    pub async fn set_threshold(
        &self,
        creator: &Identity,
        mailbox: MailboxId,
        threshold: u16,
    ) -> Result<bool, RelayClientError> {
        match self
            .signed::<_, ()>(
                "/v1/mailbox/threshold",
                creator,
                SetThreshold { mailbox, threshold },
            )
            .await
        {
            Ok(()) => Ok(true),
            Err(RelayClientError::Status { status: 404, .. }) => Ok(false),
            Err(e) => Err(e),
        }
    }

    pub async fn cancel_setup(
        &self,
        creator: &Identity,
        mailbox: MailboxId,
    ) -> Result<bool, RelayClientError> {
        match self
            .signed::<_, ()>("/v1/mailbox/cancel", creator, CancelSetup { mailbox })
            .await
        {
            Ok(()) => Ok(true),
            Err(RelayClientError::Status { status: 404, .. }) => Ok(false),
            Err(e) => Err(e),
        }
    }

    pub async fn renew_invite(
        &self,
        creator: &Identity,
        mailbox: MailboxId,
    ) -> Result<bool, RelayClientError> {
        match self
            .signed::<_, ()>("/v1/mailbox/renew", creator, RenewInvite { mailbox })
            .await
        {
            Ok(()) => Ok(true),
            Err(RelayClientError::Status { status: 404, .. }) => Ok(false),
            Err(e) => Err(e),
        }
    }

    pub async fn mailboxes(&self, who: &Identity) -> Result<Vec<MailboxId>, RelayClientError> {
        match self
            .signed::<_, MailboxesResponse>(
                "/v1/mailboxes",
                who,
                MailboxesRead { timestamp: now() },
            )
            .await
        {
            Ok(r) => Ok(r.mailboxes),
            Err(RelayClientError::Status { status: 404, .. }) => Ok(Vec::new()),
            Err(e) => Err(e),
        }
    }

    pub async fn remove(
        &self,
        creator: &Identity,
        mailbox: MailboxId,
        member: [u8; 32],
    ) -> Result<(), RelayClientError> {
        self.signed("/v1/mailbox/remove", creator, Remove { mailbox, member })
            .await
    }

    pub async fn register_push(
        &self,
        member: &Identity,
        mailbox: MailboxId,
        platform: PushPlatform,
        token: String,
    ) -> Result<(), RelayClientError> {
        self.signed(
            "/v1/push/register",
            member,
            RegisterPush {
                mailbox,
                platform,
                token,
            },
        )
        .await
    }

    pub async fn members(
        &self,
        who: &Identity,
        mailbox: MailboxId,
    ) -> Result<MembersResponse, RelayClientError> {
        self.signed(
            "/v1/mailbox/members",
            who,
            MembersRead {
                mailbox,
                timestamp: now(),
            },
        )
        .await
    }

    pub async fn mailbox_info(
        &self,
        who: &Identity,
        mailbox: MailboxId,
    ) -> Result<MailboxInfo, RelayClientError> {
        self.signed(
            "/v1/mailbox/info",
            who,
            MembersRead {
                mailbox,
                timestamp: now(),
            },
        )
        .await
    }

    pub async fn leave_note(
        &self,
        who: &Identity,
        label: MailboxId,
        seen: &LogAnchor,
        seen_at: u64,
    ) -> Result<(), RelayClientError> {
        const ROUTE: &str = "/v1/notes/leave";
        let note = LeaveNote {
            mailbox: label,
            vault_id: seen.vault_id,
            len: seen.len,
            head: seen.head,
            seen_at,
            timestamp: now(),
        };
        self.signed(ROUTE, who, note)
            .await
            .map_err(route_missing(ROUTE))
    }

    pub async fn notes(
        &self,
        who: &Identity,
        label: MailboxId,
    ) -> Result<Vec<Vec<u8>>, RelayClientError> {
        const ROUTE: &str = "/v1/notes/read";
        let read = MembersRead {
            mailbox: label,
            timestamp: now(),
        };
        let answer: NotesResponse = self
            .signed(ROUTE, who, read)
            .await
            .map_err(route_missing(ROUTE))?;
        Ok(answer.notes)
    }

    pub async fn send(&self, who: &Identity, envelope: &Envelope) -> Result<(), RelayClientError> {
        let envelope = envelope
            .to_bytes()
            .map_err(|_| RelayClientError::Encoding)?;
        self.signed("/v1/envelope/send", who, PostEnvelope { envelope })
            .await
    }

    pub async fn inbox(
        &self,
        who: &Identity,
        mailbox: MailboxId,
        after: u64,
    ) -> Result<Vec<(u64, Envelope)>, RelayClientError> {
        Ok(self.inbox_page(who, mailbox, after).await?.0)
    }

    pub async fn inbox_page(
        &self,
        who: &Identity,
        mailbox: MailboxId,
        after: u64,
    ) -> Result<(Vec<(u64, Envelope)>, Option<u64>), RelayClientError> {
        let response: InboxResponse = self
            .signed(
                "/v1/inbox",
                who,
                InboxRead {
                    mailbox,
                    after,
                    timestamp: now(),
                },
            )
            .await?;
        let held = &response.envelopes;
        let bytes = zafe_proto::relay::page_bytes(held.iter().map(|(_, bytes)| bytes.as_slice()));
        let next = held
            .last()
            .filter(|_| zafe_proto::relay::page_may_continue(held.len(), bytes))
            .map(|(cursor, _)| *cursor);
        Ok((response.decoded(), next))
    }

    pub fn inbox_pages<'a>(
        &'a self,
        who: &'a Identity,
        mailbox: MailboxId,
        after: u64,
    ) -> InboxPages<'a> {
        InboxPages {
            relay: self,
            who,
            mailbox,
            after: Some(after),
            left: MAX_INBOX_PAGES,
        }
    }

    pub async fn ack_inbox(
        &self,
        who: &Identity,
        mailbox: MailboxId,
        cursors: &[u64],
    ) -> Result<u64, RelayClientError> {
        let mut deleted = 0;
        for chunk in cursors.chunks(MAX_ACK_CURSORS) {
            let body = Signed::new(
                who,
                InboxAck {
                    mailbox,
                    cursors: chunk.to_vec(),
                    timestamp: now(),
                },
            )
            .and_then(|s| s.to_bytes())
            .map_err(|_| RelayClientError::Encoding)?;
            match self.post("/v1/inbox/ack", body).await {
                Ok(bytes) => {
                    deleted += decode_body::<InboxAckResponse>(&bytes)
                        .map_err(decoding)?
                        .deleted;
                }
                Err(RelayClientError::Status { status: 404, .. }) => return Ok(deleted),
                Err(e) => return Err(e),
            }
        }
        Ok(deleted)
    }

    pub async fn append_log_to(
        &self,
        who: &Identity,
        mailbox: MailboxId,
        entry: &LogEntry,
    ) -> Result<AppendResult, RelayClientError> {
        const ROUTE: &str = "/v1/log/append-labelled";
        let request =
            LabelledAppend::new(mailbox, entry, now()).map_err(|_| RelayClientError::Encoding)?;
        self.signed(ROUTE, who, request)
            .await
            .map_err(route_missing(ROUTE))
    }

    pub async fn forget_push(
        &self,
        who: &Identity,
        mailbox: MailboxId,
    ) -> Result<(), RelayClientError> {
        const ROUTE: &str = "/v1/push/forget";
        let request = ForgetPush {
            mailbox,
            timestamp: now(),
        };
        self.signed(ROUTE, who, request)
            .await
            .map_err(route_missing(ROUTE))
    }

    pub async fn info(&self) -> Result<RelayInfo, RelayClientError> {
        const ROUTE: &str = "/v1/info";
        let response = self.exchange(ROUTE, None, None, None).await?;
        match response.status {
            200..=299 => {
                serde_json::from_slice(&response.body).map_err(|_| RelayClientError::Encoding)
            }
            429 => Err(RelayClientError::RateLimited {
                retry_after_secs: response
                    .retry_after
                    .and_then(|v| v.parse().ok())
                    .unwrap_or(60),
            }),
            404 => Err(RelayClientError::RelayTooOld { route: ROUTE }),
            status => Err(RelayClientError::Status {
                status,
                body: reason(&response.body),
            }),
        }
    }

    pub async fn reseed(
        &self,
        who: &Identity,
        mut request: Reseed,
    ) -> Result<ReseedResponse, RelayClientError> {
        request.timestamp = now();
        self.signed("/v1/mailbox/reseed", who, request).await
    }

    pub async fn grant_reader(
        &self,
        member: &Identity,
        label: MailboxId,
        vault_id: MailboxId,
        reader: IdentityPublic,
    ) -> Result<(), RelayClientError> {
        const ROUTE: &str = "/v1/reader/grant";
        let grant = ReaderGrant {
            mailbox: label,
            vault_id,
            reader,
            timestamp: now(),
        };
        self.signed(ROUTE, member, grant)
            .await
            .map_err(route_missing(ROUTE))
    }

    pub async fn revoke_reader(
        &self,
        who: &Identity,
        label: MailboxId,
        reader: [u8; 32],
    ) -> Result<(), RelayClientError> {
        const ROUTE: &str = "/v1/reader/revoke";
        let revoke = ReaderRevoke {
            mailbox: label,
            reader,
            timestamp: now(),
        };
        self.signed(ROUTE, who, revoke)
            .await
            .map_err(route_missing(ROUTE))
    }

    pub async fn readers(
        &self,
        member: &Identity,
        label: MailboxId,
    ) -> Result<Vec<ReaderInfo>, RelayClientError> {
        const ROUTE: &str = "/v1/reader/list";
        let list = ReaderList {
            mailbox: label,
            timestamp: now(),
        };
        let response: ReadersResponse = self
            .signed(ROUTE, member, list)
            .await
            .map_err(route_missing(ROUTE))?;
        Ok(response.readers)
    }

    pub async fn read_log(
        &self,
        who: &Identity,
        mailbox: MailboxId,
        from: u64,
    ) -> Result<Vec<LogEntry>, RelayClientError> {
        Ok(self.read_log_page(who, mailbox, from).await?.0)
    }

    pub async fn read_log_page(
        &self,
        who: &Identity,
        mailbox: MailboxId,
        from: u64,
    ) -> Result<(Vec<LogEntry>, usize), RelayClientError> {
        let response: LogResponse = self
            .signed(
                "/v1/log/read",
                who,
                LogRead {
                    mailbox,
                    from,
                    timestamp: now(),
                },
            )
            .await?;
        let bytes = zafe_proto::relay::page_bytes(response.entries.iter().map(Vec::as_slice));
        Ok((response.decoded().map_err(decoding)?, bytes))
    }

    pub async fn wait_for_activity(
        &self,
        who: &Identity,
        mailbox: MailboxId,
        log_len: u64,
        inbox_after: u64,
        max_wait: std::time::Duration,
    ) -> Result<Option<WaitResponse>, RelayClientError> {
        let max_wait_secs = u32::try_from(max_wait.as_secs())
            .unwrap_or(u32::MAX)
            .min(MAX_WAIT_SECS);
        let payload = WaitRequest {
            mailbox,
            log_len,
            inbox_after,
            max_wait_secs,
            timestamp: now(),
        };
        let body = Signed::new(who, payload)
            .and_then(|s| s.to_bytes())
            .map_err(|_| RelayClientError::Encoding)?;
        let timeout = std::time::Duration::from_secs(max_wait_secs.into()) + WAIT_GRACE;
        match self
            .post_with_timeout("/v1/wait", body, Some(timeout))
            .await
        {
            Ok(bytes) => decode_body(&bytes).map(Some).map_err(decoding),
            Err(RelayClientError::Status { status: 404, .. }) => Ok(None),
            Err(e) => Err(e),
        }
    }
}
