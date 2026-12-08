use std::{collections::BTreeMap, fmt, str::FromStr};

use ed25519_dalek::{Signature, VerifyingKey};
use serde::Deserialize;
use zafe_proto::version::{self, Format, UnsupportedVersion};

pub const FEED_KEYS: &[[u8; 32]] = &[];
pub const MAX_DOWNLOAD_BYTES: u64 = 512 * 1024 * 1024;
pub const WINDOWS_X64: &str = "windows-x64";

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Version(pub u32, pub u32, pub u32);

impl FromStr for Version {
    type Err = FeedError;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        let bad = || FeedError::Malformed(format!("version {s:?} is not like 1.2.3"));
        let mut parts = s.split('.');
        let mut next = || -> Result<u32, FeedError> {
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
            Platform::WindowsX64 => WINDOWS_X64,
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
pub enum FeedError {
    #[error("this build has no update key, so it can't check for updates")]
    NoKey,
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

pub fn parse_feed(bytes: &[u8]) -> Result<Feed, FeedError> {
    let malformed = |e: serde_json::Error| FeedError::Malformed(e.to_string());
    let FormatOnly { format } = serde_json::from_slice(bytes).map_err(malformed)?;
    version::check(Format::UpdateFeed, format)?;
    let raw: RawFeed = serde_json::from_slice(bytes).map_err(malformed)?;
    if !https(&raw.notes) {
        return Err(FeedError::Malformed(
            "notes must be an https:// link".into(),
        ));
    }
    if raw.expires <= raw.sequence {
        return Err(FeedError::Malformed(
            "expires must come after the sequence".into(),
        ));
    }
    let mut files = BTreeMap::new();
    for (key, file) in raw.files {
        if !https(&file.url) {
            return Err(FeedError::Malformed(format!("{key}: url must be https://")));
        }
        let sha256: [u8; 32] = hex::decode(&file.sha256)
            .ok()
            .and_then(|b| b.try_into().ok())
            .ok_or_else(|| FeedError::Malformed(format!("{key}: sha256 is not 64 hex digits")))?;
        if file.size == 0 || file.size > MAX_DOWNLOAD_BYTES {
            return Err(FeedError::Malformed(format!(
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

pub fn verify_feed(bytes: &[u8], signature: &[u8], keys: &[[u8; 32]]) -> Result<Feed, FeedError> {
    if keys.is_empty() {
        return Err(FeedError::NoKey);
    }
    let signature = Signature::from_slice(signature).map_err(|_| FeedError::BadSignature)?;
    let signed = keys.iter().any(|key| {
        VerifyingKey::from_bytes(key)
            .map(|key| key.verify_strict(bytes, &signature).is_ok())
            .unwrap_or(false)
    });
    if !signed {
        return Err(FeedError::BadSignature);
    }
    parse_feed(bytes)
}

pub fn offer(
    feed: &Feed,
    network: &str,
    current: Version,
    seen_sequence: u64,
    platform: Option<Platform>,
) -> Result<Option<Offer>, FeedError> {
    if feed.network != network {
        return Err(FeedError::WrongNetwork {
            expected: network.into(),
            found: feed.network.clone(),
        });
    }
    if feed.sequence < seen_sequence {
        return Err(FeedError::OlderFeed {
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
