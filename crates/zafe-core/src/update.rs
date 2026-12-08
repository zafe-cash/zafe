use std::{
    collections::BTreeMap,
    fmt,
    fs::File,
    io::{Read, Write},
    path::Path,
    str::FromStr,
    time::Duration,
};

use ed25519_dalek::{Signature, VerifyingKey};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use zafe_proto::version::{self, Format, UnsupportedVersion};

use crate::net::NetFailure;
use crate::tor::{self, Purpose, Route};

pub const FEED_KEYS: &[[u8; 32]] = &[];
pub const FEED_BASE: &str = "https://zafe.cash/desktop";
pub const FEED_FILE: &str = "latest.json";
pub const SIGNATURE_SUFFIX: &str = ".sig";
pub const MAX_FEED_BYTES: u64 = 64 * 1024;
pub const MAX_DOWNLOAD_BYTES: u64 = 512 * 1024 * 1024;
pub const CHUNK_BYTES: u64 = 2 * 1024 * 1024;
pub const MAX_REDIRECTS: usize = 5;
pub const DIRECT_TIMEOUT: Duration = Duration::from_secs(120);
pub const TOR_TIMEOUT: Duration = Duration::from_secs(150);

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Version(pub u32, pub u32, pub u32);

impl FromStr for Version {
    type Err = UpdateError;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        let bad = || UpdateError::Malformed(format!("version {s:?} is not like 1.2.3"));
        let mut parts = s.split('.');
        let mut next = || -> Result<u32, UpdateError> {
            let part = parts.next().ok_or_else(bad)?;
            if part.is_empty()
                || part.len() > 9
                || !part.bytes().all(|b| b.is_ascii_digit())
                || (part.len() > 1 && part.starts_with('0'))
            {
                return Err(bad());
            }
            part.parse().map_err(|_| bad())
        };
        let version = Version(next()?, next()?, next()?);
        if parts.next().is_some() {
            return Err(bad());
        }
        Ok(version)
    }
}

impl fmt::Display for Version {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}.{}.{}", self.0, self.1, self.2)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Platform {
    WindowsX64,
    LinuxAppImage,
    LinuxDeb,
    MacosArm64,
}

impl Platform {
    pub const fn key(self) -> &'static str {
        match self {
            Platform::WindowsX64 => "windows-x64",
            Platform::LinuxAppImage => "linux-x64-appimage",
            Platform::LinuxDeb => "linux-x64-deb",
            Platform::MacosArm64 => "macos-arm64",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedFile {
    pub url: String,
    pub sha256: [u8; 32],
    pub size: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Feed {
    pub network: String,
    pub sequence: u64,
    pub expires: u64,
    pub version: Version,
    pub minimum: Version,
    pub critical: bool,
    pub notes: String,
    pub files: BTreeMap<String, FeedFile>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Offer {
    pub version: Version,
    pub required: bool,
    pub notes: String,
    pub sequence: u64,
    pub file: Option<FeedFile>,
}

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum UpdateError {
    #[error("this build has no update key, so it can't check for updates")]
    NoKey,
    #[error("no update feed for the {0} network")]
    NoFeed(String),
    #[error("the update feed's signature doesn't verify")]
    BadSignature,
    #[error(transparent)]
    Unsupported(#[from] UnsupportedVersion),
    #[error("malformed update feed: {0}")]
    Malformed(String),
    #[error("the update feed is for {found}, this app is for {expected}")]
    WrongNetwork { expected: String, found: String },
    #[error("the update feed (sequence {found}) is older than one already seen ({seen})")]
    OlderFeed { found: u64, seen: u64 },
    #[error("network: {message}")]
    Network {
        failure: NetFailure,
        message: String,
    },
    #[error("download: {0}")]
    Download(String),
    #[error("the download doesn't match the update feed's sha256")]
    HashMismatch,
    #[error("{0}")]
    File(String),
}

fn file_error(what: &Path, e: std::io::Error) -> UpdateError {
    UpdateError::File(format!("{}: {e}", what.display()))
}

#[derive(Deserialize)]
struct FormatOnly {
    format: u16,
}

#[derive(Deserialize)]
struct RawFile {
    url: String,
    sha256: String,
    size: u64,
}

#[derive(Deserialize)]
struct RawFeed {
    network: String,
    sequence: u64,
    expires: u64,
    version: String,
    minimum: String,
    critical: bool,
    notes: String,
    files: BTreeMap<String, RawFile>,
}

fn https(url: &str) -> bool {
    url.starts_with("https://")
        && url.len() > "https://".len()
        && !url.contains(char::is_whitespace)
}

pub fn parse_feed(bytes: &[u8]) -> Result<Feed, UpdateError> {
    let malformed = |e: serde_json::Error| UpdateError::Malformed(e.to_string());
    let FormatOnly { format } = serde_json::from_slice(bytes).map_err(malformed)?;
    version::check(Format::UpdateFeed, format)?;
    let raw: RawFeed = serde_json::from_slice(bytes).map_err(malformed)?;
    if !https(&raw.notes) {
        return Err(UpdateError::Malformed(
            "notes must be an https:// link".into(),
        ));
    }
    if raw.expires <= raw.sequence {
        return Err(UpdateError::Malformed(
            "expires must come after the sequence".into(),
        ));
    }
    let mut files = BTreeMap::new();
    for (key, file) in raw.files {
        if !https(&file.url) {
            return Err(UpdateError::Malformed(format!(
                "{key}: url must be https://"
            )));
        }
        let sha256: [u8; 32] = hex::decode(&file.sha256)
            .ok()
            .and_then(|b| b.try_into().ok())
            .ok_or_else(|| UpdateError::Malformed(format!("{key}: sha256 is not 64 hex digits")))?;
        if file.size == 0 || file.size > MAX_DOWNLOAD_BYTES {
            return Err(UpdateError::Malformed(format!(
                "{key}: size {} is out of range",
                file.size
            )));
        }
        files.insert(
            key,
            FeedFile {
                url: file.url,
                sha256,
                size: file.size,
            },
        );
    }
    Ok(Feed {
        network: raw.network,
        sequence: raw.sequence,
        expires: raw.expires,
        version: raw.version.parse()?,
        minimum: raw.minimum.parse()?,
        critical: raw.critical,
        notes: raw.notes,
        files,
    })
}

pub fn verify_feed(bytes: &[u8], signature: &[u8], keys: &[[u8; 32]]) -> Result<Feed, UpdateError> {
    if keys.is_empty() {
        return Err(UpdateError::NoKey);
    }
    let signature = Signature::from_slice(signature).map_err(|_| UpdateError::BadSignature)?;
    let signed = keys.iter().any(|key| {
        VerifyingKey::from_bytes(key)
            .map(|key| key.verify_strict(bytes, &signature).is_ok())
            .unwrap_or(false)
    });
    if !signed {
        return Err(UpdateError::BadSignature);
    }
    parse_feed(bytes)
}

pub fn offer(
    feed: &Feed,
    network: &str,
    current: Version,
    seen_sequence: u64,
    platform: Option<Platform>,
) -> Result<Option<Offer>, UpdateError> {
    if feed.network != network {
        return Err(UpdateError::WrongNetwork {
            expected: network.into(),
            found: feed.network.clone(),
        });
    }
    if feed.sequence < seen_sequence {
        return Err(UpdateError::OlderFeed {
            found: feed.sequence,
            seen: seen_sequence,
        });
    }
    if feed.version <= current {
        return Ok(None);
    }
    Ok(Some(Offer {
        version: feed.version,
        required: feed.critical || current < feed.minimum,
        notes: feed.notes.clone(),
        sequence: feed.sequence,
        file: platform.and_then(|p| feed.files.get(p.key()).cloned()),
    }))
}

pub fn stale_since(feed: &Feed, now: u64) -> Option<u64> {
    (now >= feed.expires).then_some(feed.expires)
}

pub fn feed_url(network: &str) -> Option<String> {
    matches!(network, "main" | "test").then(|| format!("{FEED_BASE}/{network}/{FEED_FILE}"))
}

struct Reply {
    status: u16,
    location: Option<String>,
    body: Vec<u8>,
}

fn network(e: impl std::error::Error + 'static) -> UpdateError {
    UpdateError::Network {
        failure: NetFailure::of(&e),
        message: crate::net::error_chain(&e),
    }
}

const TOO_LARGE: &str = "the answer is larger than the update feed allows";

async fn direct(url: &str, range: Option<(u64, u64)>, cap: u64) -> Result<Reply, UpdateError> {
    let client = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .timeout(DIRECT_TIMEOUT)
        .redirect(reqwest::redirect::Policy::none())
        .user_agent("Zafe")
        .build()
        .map_err(network)?;
    let mut request = client.get(url);
    if let Some((start, end)) = range {
        request = request.header("range", format!("bytes={start}-{end}"));
    }
    let mut response = request.send().await.map_err(network)?;
    let status = response.status().as_u16();
    let location = response
        .headers()
        .get("location")
        .and_then(|v| v.to_str().ok())
        .map(str::to_owned);
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(network)? {
        if (body.len() + chunk.len()) as u64 > cap {
            return Err(UpdateError::Download(TOO_LARGE.into()));
        }
        body.extend_from_slice(&chunk);
    }
    Ok(Reply {
        status,
        location,
        body,
    })
}

async fn over_tor(
    client: &zcash_client_backend::tor::Client,
    url: &str,
    range: Option<(u64, u64)>,
    cap: u64,
) -> Result<Reply, UpdateError> {
    use http_body_util::BodyExt;
    use zcash_client_backend::tor::{self as ztor, http::HttpError};

    let uri: tonic::transport::Uri = url
        .parse()
        .map_err(|e: hyper::http::uri::InvalidUri| UpdateError::Download(e.to_string()))?;
    let read_body = |mut incoming: hyper::body::Incoming| async move {
        let mut out = Vec::new();
        while let Some(frame) = incoming.frame().await {
            if let Ok(data) = frame.map_err(HttpError::from)?.into_data() {
                if (out.len() + data.len()) as u64 > cap {
                    return Err(ztor::Error::Io(std::io::Error::other(TOO_LARGE)));
                }
                out.extend_from_slice(&data);
            }
        }
        Ok::<_, ztor::Error>(out)
    };
    let response = client
        .http_get(
            uri,
            |b| match range {
                Some((start, end)) => b.header("range", format!("bytes={start}-{end}")),
                None => b,
            },
            read_body,
            0,
            |_| None,
        )
        .await
        .map_err(|e| match &e {
            ztor::Error::Io(io) if io.to_string() == TOO_LARGE => {
                UpdateError::Download(TOO_LARGE.into())
            }
            _ => network(e),
        })?;
    let location = response
        .headers()
        .get("location")
        .and_then(|v| v.to_str().ok())
        .map(str::to_owned);
    Ok(Reply {
        status: response.status().as_u16(),
        location,
        body: response.into_body(),
    })
}

async fn request(url: &str, range: Option<(u64, u64)>, cap: u64) -> Result<Reply, UpdateError> {
    let route = tor::route(Purpose::Update, tor::ROUTE_WAIT)
        .await
        .map_err(|b| UpdateError::Network {
            failure: b.into(),
            message: b.to_string(),
        })?;
    match route {
        Route::Direct(lease) => {
            lease
                .guard(direct(url, range, cap), || UpdateError::Network {
                    failure: NetFailure::TorConnecting,
                    message: tor::revoked_error().to_string(),
                })
                .await
        }
        Route::Tor(client) => tokio::time::timeout(TOR_TIMEOUT, over_tor(&client, url, range, cap))
            .await
            .map_err(|_| UpdateError::Network {
                failure: NetFailure::Timeout,
                message: "no answer in time (through Tor)".into(),
            })?,
    }
}

pub fn redirect_target(from: &str, location: &str) -> Result<String, UpdateError> {
    let base = reqwest::Url::parse(from).map_err(|e| UpdateError::Download(e.to_string()))?;
    let next = base
        .join(location)
        .map_err(|e| UpdateError::Download(format!("redirect {location:?}: {e}")))?;
    if next.scheme() != "https" {
        return Err(UpdateError::Download(format!(
            "redirect to {next} is not https"
        )));
    }
    Ok(next.into())
}

async fn get(url: &str, range: Option<(u64, u64)>, cap: u64) -> Result<Reply, UpdateError> {
    let mut url = url.to_owned();
    for _ in 0..=MAX_REDIRECTS {
        let reply = request(&url, range, cap).await?;
        match (reply.status, &reply.location) {
            (301 | 302 | 303 | 307 | 308, Some(location)) => url = redirect_target(&url, location)?,
            _ => return Ok(reply),
        }
    }
    Err(UpdateError::Download("too many redirects".into()))
}

async fn get_ok(url: &str, cap: u64) -> Result<Vec<u8>, UpdateError> {
    let reply = get(url, None, cap).await?;
    if reply.status != 200 {
        return Err(UpdateError::Network {
            failure: NetFailure::Server,
            message: format!("{url} answered {}", reply.status),
        });
    }
    Ok(reply.body)
}

pub async fn fetch_feed(network: &str, keys: &[[u8; 32]]) -> Result<Feed, UpdateError> {
    if keys.is_empty() {
        return Err(UpdateError::NoKey);
    }
    let url = feed_url(network).ok_or_else(|| UpdateError::NoFeed(network.into()))?;
    let signature_url = format!("{url}{SIGNATURE_SUFFIX}");
    let (feed, signature) =
        tokio::join!(get_ok(&url, MAX_FEED_BYTES), get_ok(&signature_url, 1024));
    verify_feed(&feed?, &signature?, keys)
}

pub fn accept_chunk(
    status: u16,
    offset: u64,
    end: u64,
    size: u64,
    body: &[u8],
) -> Result<(), UpdateError> {
    let len = body.len() as u64;
    match status {
        206 if len == end - offset + 1 => Ok(()),
        200 if offset == 0 && len == size => Ok(()),
        _ => Err(UpdateError::Download(format!(
            "answer {status} with {len} bytes at byte {offset} of {size}"
        ))),
    }
}

pub async fn download(file: &FeedFile, dest: &Path) -> Result<(), UpdateError> {
    let mut out = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(dest)
        .map_err(|e| file_error(dest, e))?;
    let result = async {
        let mut hasher = Sha256::new();
        let mut offset = 0;
        while offset < file.size {
            let end = (offset + CHUNK_BYTES).min(file.size) - 1;
            let reply = get(&file.url, Some((offset, end)), file.size - offset).await?;
            accept_chunk(reply.status, offset, end, file.size, &reply.body)?;
            hasher.update(&reply.body);
            out.write_all(&reply.body)
                .map_err(|e| file_error(dest, e))?;
            offset += reply.body.len() as u64;
        }
        out.sync_all().map_err(|e| file_error(dest, e))?;
        if <[u8; 32]>::from(hasher.finalize()) != file.sha256 {
            return Err(UpdateError::HashMismatch);
        }
        Ok(())
    }
    .await;
    if result.is_err() {
        drop(out);
        let _ = std::fs::remove_file(dest);
    }
    result
}

pub fn open_verified(path: &Path, sha256: &[u8; 32]) -> Result<File, UpdateError> {
    let mut options = std::fs::OpenOptions::new();
    options.read(true);
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        const FILE_SHARE_READ: u32 = 1;
        options.share_mode(FILE_SHARE_READ);
    }
    let mut file = options.open(path).map_err(|e| file_error(path, e))?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let n = file.read(&mut buf).map_err(|e| file_error(path, e))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    if <[u8; 32]>::from(hasher.finalize()) != *sha256 {
        return Err(UpdateError::HashMismatch);
    }
    Ok(file)
}

pub fn fresh_dir(parent: &Path, prefix: &str) -> Result<std::path::PathBuf, UpdateError> {
    for _ in 0..8 {
        let dir = parent.join(format!("{prefix}{:016x}", rand::random::<u64>()));
        match std::fs::create_dir(&dir) {
            Ok(()) => return Ok(dir),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(file_error(&dir, e)),
        }
    }
    Err(UpdateError::File(format!(
        "no fresh folder under {}",
        parent.display()
    )))
}

pub async fn replace_file(target: &Path, file: &FeedFile) -> Result<(), UpdateError> {
    let dir = target
        .parent()
        .ok_or_else(|| UpdateError::File(format!("{} has no folder", target.display())))?;
    let name = target
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| UpdateError::File(format!("{} has no name", target.display())))?;
    let temp = dir.join(format!(".{name}.update-{:016x}", rand::random::<u64>()));
    download(file, &temp).await?;
    let finish = || -> Result<(), UpdateError> {
        drop(open_verified(&temp, &file.sha256)?);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&temp, std::fs::Permissions::from_mode(0o755))
                .map_err(|e| file_error(&temp, e))?;
        }
        std::fs::rename(&temp, target).map_err(|e| file_error(target, e))?;
        if let Ok(d) = File::open(dir) {
            let _ = d.sync_all();
        }
        Ok(())
    };
    let result = finish();
    if result.is_err() {
        let _ = std::fs::remove_file(&temp);
    }
    result
}
