use serde::{de::DeserializeOwned, Serialize};

pub const ENVELOPE: u16 = 2;
pub const LOG_ENTRY: u16 = 1;
pub const VAULT_EVENT: u16 = 18;
pub const DESCRIPTOR: u16 = 5;
pub const RELAY_API: u16 = 3;
pub const INVITE: u16 = 5;
pub const IDENTITY_SEEDS: u16 = 1;
pub const VAULT_MATERIAL: u16 = 6;
pub const SAFETY_PIN: u16 = 1;
pub const SAFETY_SECRET: u16 = 1;
pub const LOG_CACHE: u16 = 1;
pub const BACKUP: u16 = 4;
pub const RELAY_DB: u16 = 12;
pub const RELAY_STATUS: u16 = 1;
pub const MOVE_MESSAGE: u16 = 2;
pub const MOVE_STATE: u16 = 2;
pub const MOVE_LINK: u16 = 1;
pub const DESKTOP_SECRETS: u16 = 1;
pub const LINK_CODE: u16 = 1;
pub const LINK_MESSAGE: u16 = 1;
pub const VIEW_MATERIAL: u16 = 5;
pub const UPDATE_FEED: u16 = 1;
pub const LINK_PENDING: u16 = 1;
pub const LINK_READER: u16 = 1;
pub const SAFETY_REVEAL: u16 = 1;
pub const SETUP_MESSAGE: u16 = 2;
pub const SETUP_LOG_KEY: u16 = 1;
pub const CHAIN_COPY: u16 = 6;
pub const CHAIN_CLOCK: u16 = 1;
pub const READY_PAYMENT: u16 = 1;
pub const CHANGES_SEEN: u16 = 1;
pub const SECOND_WORDS: u16 = 1;
pub const CHANGE_MESSAGE: u16 = 3;
pub const CHANGE_FILE: u16 = 1;
pub const JOIN_INVITE: u16 = 2;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Format {
    Envelope,
    LogEntry,
    VaultEvent,
    Descriptor,
    RelayApi,
    Invite,
    IdentitySeeds,
    VaultMaterial,
    SafetyPin,
    SafetySecret,
    LogCache,
    Backup,
    RelayDb,
    RelayStatus,
    MoveMessage,
    MoveState,
    MoveLink,
    DesktopSecrets,
    LinkCode,
    LinkMessage,
    ViewMaterial,
    UpdateFeed,
    LinkPending,
    LinkReader,
    SafetyReveal,
    SetupMessage,
    SetupLogKey,
    ChainCopy,
    ChainClock,
    ReadyPayment,
    ChangesSeen,
    SecondWords,
    ChangeMessage,
    ChangeFile,
    JoinInvite,
}

impl Format {
    pub const fn current(self) -> u16 {
        match self {
            Format::Envelope => ENVELOPE,
            Format::LogEntry => LOG_ENTRY,
            Format::VaultEvent => VAULT_EVENT,
            Format::Descriptor => DESCRIPTOR,
            Format::RelayApi => RELAY_API,
            Format::Invite => INVITE,
            Format::IdentitySeeds => IDENTITY_SEEDS,
            Format::VaultMaterial => VAULT_MATERIAL,
            Format::SafetyPin => SAFETY_PIN,
            Format::SafetySecret => SAFETY_SECRET,
            Format::LogCache => LOG_CACHE,
            Format::Backup => BACKUP,
            Format::RelayDb => RELAY_DB,
            Format::RelayStatus => RELAY_STATUS,
            Format::MoveMessage => MOVE_MESSAGE,
            Format::MoveState => MOVE_STATE,
            Format::MoveLink => MOVE_LINK,
            Format::DesktopSecrets => DESKTOP_SECRETS,
            Format::LinkCode => LINK_CODE,
            Format::LinkMessage => LINK_MESSAGE,
            Format::ViewMaterial => VIEW_MATERIAL,
            Format::UpdateFeed => UPDATE_FEED,
            Format::LinkPending => LINK_PENDING,
            Format::LinkReader => LINK_READER,
            Format::SafetyReveal => SAFETY_REVEAL,
            Format::SetupMessage => SETUP_MESSAGE,
            Format::SetupLogKey => SETUP_LOG_KEY,
            Format::ChainCopy => CHAIN_COPY,
            Format::ChainClock => CHAIN_CLOCK,
            Format::ReadyPayment => READY_PAYMENT,
            Format::ChangesSeen => CHANGES_SEEN,
            Format::SecondWords => SECOND_WORDS,
            Format::ChangeMessage => CHANGE_MESSAGE,
            Format::ChangeFile => CHANGE_FILE,
            Format::JoinInvite => JOIN_INVITE,
        }
    }

    pub const fn name(self) -> &'static str {
        match self {
            Format::Envelope => "envelope",
            Format::LogEntry => "log entry",
            Format::VaultEvent => "vault event",
            Format::Descriptor => "vault descriptor",
            Format::RelayApi => "relay API",
            Format::Invite => "invite",
            Format::IdentitySeeds => "identity",
            Format::VaultMaterial => "vault material",
            Format::SafetyPin => "safety word pin",
            Format::SafetySecret => "safety value",
            Format::LogCache => "log copy",
            Format::Backup => "backup",
            Format::RelayDb => "relay database",
            Format::RelayStatus => "relay status",
            Format::MoveMessage => "relay move message",
            Format::MoveState => "relay move state",
            Format::MoveLink => "move link",
            Format::DesktopSecrets => "desktop secrets",
            Format::LinkCode => "link code",
            Format::LinkMessage => "link message",
            Format::ViewMaterial => "view material",
            Format::UpdateFeed => "update feed",
            Format::LinkPending => "pending computer link",
            Format::LinkReader => "linked computer key",
            Format::SafetyReveal => "safety reveal",
            Format::SetupMessage => "setup message",
            Format::SetupLogKey => "setup log key",
            Format::ChainCopy => "chain copy",
            Format::ChainClock => "chain clock",
            Format::ReadyPayment => "finished payment",
            Format::ChangesSeen => "list of policy changes",
            Format::SecondWords => "second server's answers",
            Format::ChangeMessage => "member change message",
            Format::ChangeFile => "member change record",
            Format::JoinInvite => "invite to join a vault",
        }
    }
}

impl core::fmt::Display for Format {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.write_str(self.name())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
#[error(
    "{format} version {found} is not supported (this version of Zafe reads version {supported})"
)]
pub struct UnsupportedVersion {
    pub format: Format,
    pub found: u16,
    pub supported: u16,
}

impl UnsupportedVersion {
    pub fn is_newer(&self) -> bool {
        self.found > self.supported
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum DecodeError {
    #[error(transparent)]
    Unsupported(#[from] UnsupportedVersion),
    #[error("malformed {0}")]
    Malformed(Format),
}

pub fn check(format: Format, found: u16) -> Result<(), UnsupportedVersion> {
    let supported = format.current();
    if found == supported {
        Ok(())
    } else {
        Err(UnsupportedVersion {
            format,
            found,
            supported,
        })
    }
}

pub fn split(format: Format, bytes: &[u8]) -> Result<(u16, &[u8]), DecodeError> {
    match bytes {
        [lo, hi, rest @ ..] => Ok((u16::from_le_bytes([*lo, *hi]), rest)),
        _ => Err(DecodeError::Malformed(format)),
    }
}

pub fn frame(format: Format, body: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(2 + body.len());
    out.extend_from_slice(&format.current().to_le_bytes());
    out.extend_from_slice(body);
    out
}

pub fn unframe(format: Format, bytes: &[u8]) -> Result<&[u8], DecodeError> {
    let (version, body) = split(format, bytes)?;
    check(format, version)?;
    Ok(body)
}

pub fn encode<T: Serialize + ?Sized>(format: Format, value: &T) -> Result<Vec<u8>, DecodeError> {
    let body = postcard::to_allocvec(value).map_err(|_| DecodeError::Malformed(format))?;
    Ok(frame(format, &body))
}

pub fn decode<T: DeserializeOwned>(format: Format, bytes: &[u8]) -> Result<T, DecodeError> {
    postcard::from_bytes(unframe(format, bytes)?).map_err(|_| DecodeError::Malformed(format))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trip_and_rejection() {
        let bytes = encode(Format::MoveMessage, &vec![vec![1u8, 2], vec![3]]).unwrap();
        assert_eq!(&bytes[..2], &MOVE_MESSAGE.to_le_bytes());
        let back: Vec<Vec<u8>> = decode(Format::MoveMessage, &bytes).unwrap();
        assert_eq!(back, vec![vec![1, 2], vec![3]]);

        let mut newer = bytes.clone();
        newer[..2].copy_from_slice(&(MOVE_MESSAGE + 1).to_le_bytes());
        let err = decode::<Vec<Vec<u8>>>(Format::MoveMessage, &newer).unwrap_err();
        let DecodeError::Unsupported(v) = err else {
            panic!("{err:?}")
        };
        assert_eq!(
            v,
            UnsupportedVersion {
                format: Format::MoveMessage,
                found: MOVE_MESSAGE + 1,
                supported: MOVE_MESSAGE
            }
        );
        assert!(v.is_newer());
        assert_eq!(
            decode::<Vec<Vec<u8>>>(Format::MoveMessage, &[1]),
            Err(DecodeError::Malformed(Format::MoveMessage))
        );
    }
}
