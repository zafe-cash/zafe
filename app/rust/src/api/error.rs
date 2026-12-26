use zafe_bonsai::payment::PaymentError;
use zafe_core::{
    chain_access::{ChainError, NotSentBecause},
    lightwalletd::ServerError,
    link::LinkError,
    net::NetFailure,
    node::NodeError,
    payments::{NotSent, PayError, PaymentStatus},
    price::PriceError,
    relay_client::RelayClientError,
};
use zafe_proto::{Format, UnsupportedVersion};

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
    RelayOtherAddress,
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
    MoveRecordUnreadable,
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
    LinkedVaultChanged,
    OnYourPhone,
    NotAvailableYet,
    BackupFirst,
    OffTheClock,
    PaymentRefused,
    AlreadyApproved,
    NotEnoughFunds,
    PaymentOver,
    BadChainData,
    MembersChanging,
    PaymentsInTheWay,
    TooManyProposals,
    MovedToNewMembers,
    MemberChangeNotReady,
    SaveNextVaultFirst,
    WordsNotConfirmed,
    PolicyChangePending,
    StuckAmountChanged,
    WordsDiffer,
    TooFewOldKeys,
    AskAMemberForVault,
    ProposeChangeAgain,
    QuoteChanged,
    ServersDisagree,
    OldBackup,
    OldInvite,
    ServerBusy,
    DiskFull,
    LinkedVaultPhoneFirst,
    CoinsMayBeSpent,
    SendRefused,
    StillReading,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ReadProgress {
    pub read_to_height: u32,
    pub server_height: u32,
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
    pub blocking_payment: Option<String>,
    pub reading: Option<ReadProgress>,
}

impl ZafeError {
    pub(crate) fn new(kind: ZafeErrorKind, message: impl Into<String>) -> Self {
        Self {
            kind,
            message: message.into(),
            endpoint: ZafeEndpoint::None,
            blocking_payment: None,
            reading: None,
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

impl From<&NotSent> for ZafeError {
    fn from(why: &NotSent) -> Self {
        let kind = match why.because {
            NotSentBecause::CoinsMayBeSpent => ZafeErrorKind::CoinsMayBeSpent,
            NotSentBecause::Refused => ZafeErrorKind::SendRefused,
            NotSentBecause::NoAnswer => ZafeErrorKind::Network,
        };
        Self::new(kind, why.to_string()).at(ZafeEndpoint::Lightwalletd)
    }
}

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
    } else if v.format == Format::Invite {
        ZafeErrorKind::OldInvite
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
            NodeError::Relay(r @ RelayClientError::Status { .. }) if r.is_unreachable() => {
                ZafeErrorKind::Network
            }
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
            NodeError::Relay(RelayClientError::Status { status: 421, .. }) => {
                ZafeErrorKind::RelayOtherAddress
            }
            NodeError::Relay(RelayClientError::RateLimited { .. }) => ZafeErrorKind::ServerBusy,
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
            NodeError::Verification(_) | NodeError::PolicyMismatch(_) | NodeError::WordsDiffer => {
                ZafeErrorKind::Verification
            }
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
            NodeError::MoveRecordUnreadable(_) => ZafeErrorKind::MoveRecordUnreadable,
            NodeError::Link(l) => match l {
                LinkError::BadCode => ZafeErrorKind::LinkBadCode,
                LinkError::Expired => ZafeErrorKind::LinkExpired,
                LinkError::OtherServer { .. } => ZafeErrorKind::LinkOtherServer,
                LinkError::Contested => ZafeErrorKind::LinkContested,
                LinkError::WrongKey | LinkError::BadMaterial(_) => ZafeErrorKind::LinkBadMaterial,
                LinkError::OwnerLeft => ZafeErrorKind::Unlinked,
                LinkError::BadDraft | LinkError::DraftTooLarge => ZafeErrorKind::InvalidInput,
                LinkError::Moved { .. } => ZafeErrorKind::LinkedVaultMoved,
                LinkError::NewMembers => ZafeErrorKind::LinkedVaultChanged,
                LinkError::PhoneFirst | LinkError::NothingToFollow => {
                    ZafeErrorKind::LinkedVaultPhoneFirst
                }
            },
            NodeError::Relay(RelayClientError::TooManyReaders) => ZafeErrorKind::TooManyReaders,
            NodeError::Relay(RelayClientError::ReaderRevoked) => ZafeErrorKind::Unlinked,
            _ => ZafeErrorKind::Other,
        };
        let message = match &e {
            NodeError::VaultMoved { url } | NodeError::MoveUnconfirmed { url } => url.clone(),
            NodeError::Link(LinkError::OtherServer { vault, .. }) => vault.clone(),
            NodeError::Link(LinkError::Moved { to }) => to.clone(),
            NodeError::Relay(RelayClientError::RateLimited { retry_after_secs }) => {
                format!("the server is busy. Try again in {retry_after_secs} s")
            }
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

impl From<ChainError> for ZafeError {
    fn from(e: ChainError) -> Self {
        match e {
            ChainError::Server(e) => e.into(),
            ChainError::History(_) | ChainError::WrongHeight { .. } => {
                Self::new(ZafeErrorKind::BadChainData, e.to_string()).at(ZafeEndpoint::Lightwalletd)
            }
            ChainError::ServersDisagree { .. } => {
                Self::new(ZafeErrorKind::ServersDisagree, e.to_string())
                    .at(ZafeEndpoint::Lightwalletd)
            }
            ChainError::SameServer => Self::new(ZafeErrorKind::InvalidInput, e.to_string()),
            ChainError::WrongTime => Self::new(ZafeErrorKind::OffTheClock, e.to_string()),
            ChainError::StillReading { read_to, height } => Self {
                reading: Some(ReadProgress {
                    read_to_height: read_to,
                    server_height: height,
                }),
                ..Self::new(ZafeErrorKind::StillReading, e.to_string())
                    .at(ZafeEndpoint::Lightwalletd)
            },
            ChainError::Files(_) => Self::new(ZafeErrorKind::Other, e.to_string()),
        }
    }
}

fn payment_kind(e: &PaymentError) -> (ZafeErrorKind, Option<&'static str>) {
    let invalid = |why| (ZafeErrorKind::InvalidInput, Some(why));
    match e {
        PaymentError::NoCoins
        | PaymentError::NotEnough { .. }
        | PaymentError::LeftoverTooSmall { .. } => (ZafeErrorKind::NotEnoughFunds, None),
        PaymentError::UnusableAddress(_) => invalid("a vault can't pay this address"),
        PaymentError::ExpiringAddress(_) => {
            invalid("this address expires too soon. Ask for a new one")
        }
        PaymentError::MemoNotPossible(_) => invalid("only shielded addresses can take a memo"),
        PaymentError::AmountTooSmall(_) => invalid("this amount is too small to send"),
        PaymentError::PaysTheVault(_) => invalid("this is the vault's own address"),
        PaymentError::TooLarge { .. } => {
            invalid("this payment is too large to sign. Send a smaller amount first")
        }
        _ => (ZafeErrorKind::Other, None),
    }
}

impl From<PayError> for ZafeError {
    fn from(e: PayError) -> Self {
        let (kind, message) = match e {
            PayError::Node(e) => return e.into(),
            PayError::Chain(e) => return e.into(),
            PayError::Payment(ref e) => payment_kind(e),
            PayError::Refused(_) => (ZafeErrorKind::PaymentRefused, None),
            PayError::QuoteChanged => (ZafeErrorKind::QuoteChanged, None),
            PayError::NoLog(_) => (ZafeErrorKind::Network, None),
            PayError::BackupFirst => (ZafeErrorKind::BackupFirst, None),
            PayError::CancelFirst(_) => (
                ZafeErrorKind::PaymentRefused,
                Some("a payment is still being cancelled. Try again when it's done"),
            ),
            PayError::MaySendTwice { .. } => (
                ZafeErrorKind::PaymentRefused,
                Some("an earlier payment to the same address may still go out"),
            ),
            PayError::OffTheClock | PayError::Time(_) => (ZafeErrorKind::OffTheClock, None),
            PayError::AlreadyApproved => (ZafeErrorKind::AlreadyApproved, None),
            PayError::Over(PaymentStatus::Declined) => (
                ZafeErrorKind::PaymentOver,
                Some("the signers declined this payment"),
            ),
            PayError::Over(PaymentStatus::NotApprovedInTime) => (
                ZafeErrorKind::PaymentOver,
                Some("this payment wasn't approved in time"),
            ),
            PayError::Over(PaymentStatus::Expired) => {
                (ZafeErrorKind::PaymentOver, Some("this payment expired"))
            }
            PayError::Over(PaymentStatus::CantTellYet) => (
                ZafeErrorKind::PaymentOver,
                Some("this payment's time is over. Its last blocks aren't read yet"),
            ),
            PayError::Over(PaymentStatus::Mined { .. }) => (
                ZafeErrorKind::PaymentOver,
                Some("this payment was already sent"),
            ),
            PayError::Over(_) | PayError::TakenBack => (
                ZafeErrorKind::PaymentOver,
                Some("this payment was cancelled"),
            ),
            PayError::MemoTooLong => (ZafeErrorKind::InvalidInput, None),
            PayError::MembersChanging => (ZafeErrorKind::MembersChanging, None),
            PayError::PaymentsInTheWay(_) => (ZafeErrorKind::PaymentsInTheWay, None),
            PayError::TooManyProposals => (ZafeErrorKind::TooManyProposals, None),
            PayError::Moved => (ZafeErrorKind::MovedToNewMembers, None),
            PayError::NotReady { .. } | PayError::NotFormed => {
                (ZafeErrorKind::MemberChangeNotReady, None)
            }
            PayError::SaveFirst => (ZafeErrorKind::SaveNextVaultFirst, None),
            PayError::WordsNotConfirmed(member) | PayError::NotThePersonCompared(member) => {
                return Self::new(ZafeErrorKind::WordsNotConfirmed, hex::encode(member));
            }
            PayError::PolicyChangePending => (ZafeErrorKind::PolicyChangePending, None),
            PayError::StuckAtOldAddresses { now } => {
                return Self::new(ZafeErrorKind::StuckAmountChanged, now.to_string());
            }
            PayError::WordsDiffer => (ZafeErrorKind::WordsDiffer, None),
            PayError::TooFewOldKeys => (ZafeErrorKind::TooFewOldKeys, None),
            PayError::AskAMember => (ZafeErrorKind::AskAMemberForVault, None),
            PayError::PolicyChanged
            | PayError::ChangeTakenBack
            | PayError::UnknownChange
            | PayError::Change(_) => (ZafeErrorKind::ProposeChangeAgain, None),
            _ => (ZafeErrorKind::Other, None),
        };
        if let PayError::PaymentsInTheWay(found) = &e {
            let ids: Vec<String> = found.payments().iter().map(ToString::to_string).collect();
            return Self::new(kind, ids.join(" "));
        }
        let error = Self::new(kind, message.map_or_else(|| e.to_string(), str::to_owned));
        match e {
            PayError::CancelFirst(id) | PayError::MaySendTwice { payment: id, .. } => Self {
                blocking_payment: Some(id.to_string()),
                ..error
            },
            _ => error,
        }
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
