use zafe_core::{
    lightwalletd::ServerError, link::LinkError, net::NetFailure, node::NodeError,
    price::PriceError, relay_client::RelayClientError,
};
use zafe_proto::UnsupportedVersion;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ZafeErrorKind {
    Network,
    NotReady,
    Timeout,
    Verification,
    InvalidInput,
    UpdateRequired,
    RelayOutdated,
    RelayStorageFull,
    RelayLogFull,
    RelayFull,
    RelayRolledBack,
    RelayForked,
    LogCopyInvalid,
    RelayMembership,
    RelayLostVault,
    Tls,
    NetworkTimeout,
    ServerBehind,
    WrongNetwork,
    TorConnecting,
    TorFailed,
    VaultNotOnRelay,
    Other,
    InviteExpired,
    CreateTokenRefused,
    VaultMoved,
    MoveInProgress,
    MoveNotFound,
    MoveExpired,
    MoveStale,
    TwoMoves,
    MoveCancelled,
    MoveUnconfirmed,
    MoveConflict,
    WrongPassword,
    LinkBadCode,
    LinkExpired,
    LinkOtherServer,
    LinkContested,
    LinkTaken,
    LinkBadMaterial,
    TooManyReaders,
    Unlinked,
    NotLinkedHere,
    LinkedVaultMoved,
    NotAvailableYet,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ZafeEndpoint {
    None,
    Relay,
    Lightwalletd,
}

#[derive(Clone, Debug)]
pub struct ZafeError {
    pub kind: ZafeErrorKind,
    pub message: String,
    pub endpoint: ZafeEndpoint,
}

impl ZafeError {
    pub(crate) fn new(kind: ZafeErrorKind, message: impl Into<String>) -> Self {
        Self {
            kind,
            message: message.into(),
            endpoint: ZafeEndpoint::None,
        }
    }

    pub(crate) fn at(mut self, endpoint: ZafeEndpoint) -> Self {
        self.endpoint = endpoint;
        self
    }

    pub(crate) fn invalid(message: impl Into<String>) -> Self {
        Self::new(ZafeErrorKind::InvalidInput, message)
    }
}

impl std::fmt::Display for ZafeError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{:?}: {}", self.kind, self.message)
    }
}

impl std::error::Error for ZafeError {}

fn net_kind(failure: NetFailure) -> ZafeErrorKind {
    match failure {
        NetFailure::Unreachable => ZafeErrorKind::Network,
        NetFailure::Tls => ZafeErrorKind::Tls,
        NetFailure::Timeout => ZafeErrorKind::NetworkTimeout,
        NetFailure::Server => ZafeErrorKind::Other,
        NetFailure::TorConnecting => ZafeErrorKind::TorConnecting,
        NetFailure::TorFailed => ZafeErrorKind::TorFailed,
    }
}

fn version_kind(v: &UnsupportedVersion) -> ZafeErrorKind {
    if v.is_newer() {
        ZafeErrorKind::UpdateRequired
    } else {
        ZafeErrorKind::Other
    }
}

impl From<UnsupportedVersion> for ZafeError {
    fn from(v: UnsupportedVersion) -> Self {
        Self::new(version_kind(&v), v.to_string())
    }
}

impl From<NodeError> for ZafeError {
    fn from(e: NodeError) -> Self {
        if let NodeError::Server(s) = e {
            return s.into();
        }
        let endpoint = match &e {
            NodeError::Relay(_)
            | NodeError::RelayRolledBack { .. }
            | NodeError::RelayForked { .. }
            | NodeError::RelayMembership(_)
            | NodeError::RelayLostVault { .. } => ZafeEndpoint::Relay,
            _ => ZafeEndpoint::None,
        };
        let kind = match &e {
            NodeError::UnsupportedVersion(v)
            | NodeError::Relay(RelayClientError::UnsupportedVersion(v)) => version_kind(v),
            NodeError::Relay(r @ RelayClientError::VersionRejected { .. }) => {
                if r.app_outdated() {
                    ZafeErrorKind::UpdateRequired
                } else {
                    ZafeErrorKind::RelayOutdated
                }
            }
            NodeError::Relay(RelayClientError::Transport { failure, .. }) => net_kind(*failure),
            NodeError::Relay(RelayClientError::RelayTooOld { .. }) => ZafeErrorKind::RelayOutdated,
            NodeError::Relay(RelayClientError::CreateTokenRefused) => {
                ZafeErrorKind::CreateTokenRefused
            }
            NodeError::Relay(RelayClientError::Status { status: 404, body })
                if body.contains("unknown mailbox") =>
            {
                ZafeErrorKind::VaultNotOnRelay
            }
            NodeError::Relay(RelayClientError::Status { status: 410, .. }) => {
                ZafeErrorKind::InviteExpired
            }
            NodeError::Relay(RelayClientError::RateLimited { .. }) => ZafeErrorKind::NotReady,
            NodeError::Relay(RelayClientError::StorageFull { detail })
                if detail == zafe_proto::relay::LOG_FULL =>
            {
                ZafeErrorKind::RelayLogFull
            }
            NodeError::Relay(RelayClientError::StorageFull { detail })
                if detail == zafe_proto::relay::RELAY_FULL =>
            {
                ZafeErrorKind::RelayFull
            }
            NodeError::Relay(RelayClientError::StorageFull { .. }) => {
                ZafeErrorKind::RelayStorageFull
            }
            NodeError::RelayRolledBack { .. } => ZafeErrorKind::RelayRolledBack,
            NodeError::RelayForked { .. } => ZafeErrorKind::RelayForked,
            NodeError::LogCopyInvalid(_) => ZafeErrorKind::LogCopyInvalid,
            NodeError::RelayMembership(_) => ZafeErrorKind::RelayMembership,
            NodeError::RelayLostVault { .. } => ZafeErrorKind::RelayLostVault,
            NodeError::NotReady(_) => ZafeErrorKind::NotReady,
            NodeError::Timeout(_) => ZafeErrorKind::Timeout,
            NodeError::Verification(_) => ZafeErrorKind::Verification,
            NodeError::BadInvite => ZafeErrorKind::InvalidInput,
            NodeError::VaultMoved { .. } => ZafeErrorKind::VaultMoved,
            NodeError::MoveInProgress => ZafeErrorKind::MoveInProgress,
            NodeError::MoveNotFound => ZafeErrorKind::MoveNotFound,
            NodeError::MoveExpired => ZafeErrorKind::MoveExpired,
            NodeError::MoveStale => ZafeErrorKind::MoveStale,
            NodeError::TwoMoves => ZafeErrorKind::TwoMoves,
            NodeError::MoveCancelled => ZafeErrorKind::MoveCancelled,
            NodeError::MoveUnconfirmed { .. } => ZafeErrorKind::MoveUnconfirmed,
            NodeError::MoveConflict => ZafeErrorKind::MoveConflict,
            NodeError::Link(l) => match l {
                LinkError::BadCode => ZafeErrorKind::LinkBadCode,
                LinkError::Expired => ZafeErrorKind::LinkExpired,
                LinkError::OtherServer { .. } => ZafeErrorKind::LinkOtherServer,
                LinkError::Contested => ZafeErrorKind::LinkContested,
                LinkError::WrongKey | LinkError::BadMaterial(_) => ZafeErrorKind::LinkBadMaterial,
                LinkError::OwnerLeft => ZafeErrorKind::Unlinked,
                LinkError::BadDraft => ZafeErrorKind::InvalidInput,
                LinkError::Moved { .. } => ZafeErrorKind::LinkedVaultMoved,
            },
            NodeError::Relay(RelayClientError::TooManyReaders) => ZafeErrorKind::TooManyReaders,
            NodeError::Relay(RelayClientError::ReaderRevoked) => ZafeErrorKind::Unlinked,
            _ => ZafeErrorKind::Other,
        };
        let message = match &e {
            NodeError::VaultMoved { url } | NodeError::MoveUnconfirmed { url } => url.clone(),
            NodeError::Link(LinkError::OtherServer { vault, .. }) => vault.clone(),
            NodeError::Link(LinkError::Moved { to }) => to.clone(),
            e => e.to_string(),
        };
        Self::new(kind, message).at(endpoint)
    }
}

impl From<RelayClientError> for ZafeError {
    fn from(e: RelayClientError) -> Self {
        NodeError::Relay(e).into()
    }
}

impl From<PriceError> for ZafeError {
    fn from(e: PriceError) -> Self {
        let kind = match &e {
            PriceError::Network { failure, .. } => net_kind(*failure),
            PriceError::BadResponse(_) => ZafeErrorKind::Other,
        };
        Self::new(kind, e.to_string())
    }
}

impl From<ServerError> for ZafeError {
    fn from(e: ServerError) -> Self {
        let kind = match &e {
            ServerError::Remote { failure, .. } => net_kind(*failure),
            ServerError::WrongNetwork { .. } => ZafeErrorKind::WrongNetwork,
            ServerError::ServerBehind { .. } | ServerError::ServerOnOldChain { .. } => {
                ZafeErrorKind::ServerBehind
            }
        };
        Self::new(kind, e.to_string()).at(ZafeEndpoint::Lightwalletd)
    }
}
