use std::{ffi::OsStr, path::PathBuf};

use zafe_core::{
    net::NetFailure,
    update::{self, Platform, UpdateError, Version},
};

use super::{
    error::{ZafeError, ZafeErrorKind},
    vault::runtime,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UpdateMethod {
    Installer,
    AppImage,
    SystemUpdater,
    Download,
}

#[derive(Clone, Debug)]
pub struct UpdateOffer {
    pub version: String,
    pub mandatory: bool,
    pub notes: String,
    pub sequence: u64,
    pub method: UpdateMethod,
}

#[derive(Clone, Debug)]
pub struct UpdateCheck {
    pub sequence: u64,
    pub stale_since: Option<u64>,
    pub offer: Option<UpdateOffer>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DownloadedInstaller {
    pub path: String,
    pub sha256: String,
}

const INSTALLER_NAME: &str = zafe_install::update::SETUP_NAME;

fn update_error(e: UpdateError) -> ZafeError {
    let kind = match &e {
        UpdateError::Network { failure, .. } => match failure {
            NetFailure::Tls => ZafeErrorKind::Tls,
            NetFailure::Timeout => ZafeErrorKind::NetworkTimeout,
            NetFailure::TorConnecting => ZafeErrorKind::TorConnecting,
            NetFailure::TorFailed => ZafeErrorKind::TorFailed,
            NetFailure::Unreachable | NetFailure::Server => ZafeErrorKind::Network,
        },
        UpdateError::BadSignature | UpdateError::HashMismatch => ZafeErrorKind::Verification,
        UpdateError::NoKey | UpdateError::NoFeed(_) => ZafeErrorKind::NotReady,
        _ => ZafeErrorKind::Other,
    };
    ZafeError::new(kind, e.to_string())
}

fn linux_package(network: &str) -> &'static str {
    if network == "main" {
        "zafe"
    } else {
        "zafe-testnet"
    }
}

fn appimage() -> Option<PathBuf> {
    std::env::var_os("APPIMAGE").map(PathBuf::from)
}

fn platform(network: &str) -> (Option<Platform>, UpdateMethod) {
    if cfg!(windows) {
        (Some(Platform::WindowsX64), UpdateMethod::Installer)
    } else if cfg!(target_os = "macos") {
        (Some(Platform::MacosArm64), UpdateMethod::Download)
    } else if cfg!(target_os = "linux") {
        if appimage().is_some() {
            return (Some(Platform::LinuxAppImage), UpdateMethod::AppImage);
        }
        let source = PathBuf::from("/etc/apt/sources.list.d")
            .join(format!("{}.sources", linux_package(network)));
        let method = if source.is_file() {
            UpdateMethod::SystemUpdater
        } else {
            UpdateMethod::Download
        };
        (Some(Platform::LinuxDeb), method)
    } else {
        (None, UpdateMethod::Download)
    }
}

fn current(version: &str) -> Result<Version, ZafeError> {
    version.parse().map_err(|_| {
        ZafeError::invalid(format!("this app's version {version:?} is not like 1.2.3"))
    })
}

type Offered = (
    update::SignedFeed,
    Option<u64>,
    Option<(update::Offer, UpdateMethod)>,
);

async fn offered(
    network: &str,
    current_version: &str,
    seen_sequence: u64,
) -> Result<Offered, ZafeError> {
    let current = current(current_version)?;
    let (platform, method) = platform(network);
    let signed = update::fetch_signed_feed(network, update::FEED_KEYS)
        .await
        .map_err(update_error)?;
    let feed = &signed.feed;
    let offer =
        update::offer(feed, network, current, seen_sequence, platform).map_err(update_error)?;
    let stale = update::stale_since(
        feed,
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0),
    );
    Ok((
        signed,
        stale,
        offer.map(|o| {
            let method = match (method, &o.file) {
                (UpdateMethod::Installer | UpdateMethod::AppImage, None) => UpdateMethod::Download,
                (m, _) => m,
            };
            (o, method)
        }),
    ))
}

pub fn update_checks_enabled() -> bool {
    !update::FEED_KEYS.is_empty()
}

pub fn check_update(
    network: String,
    current_version: String,
    seen_sequence: u64,
) -> Result<UpdateCheck, ZafeError> {
    let (signed, stale_since, offered) =
        runtime().block_on(offered(&network, &current_version, seen_sequence))?;
    Ok(UpdateCheck {
        sequence: signed.feed.sequence,
        stale_since,
        offer: offered.map(|(o, method)| UpdateOffer {
            version: o.version.to_string(),
            mandatory: o.required,
            notes: o.notes,
            sequence: o.sequence,
            method,
        }),
    })
}

async fn update_file(
    network: &str,
    current_version: &str,
    seen_sequence: u64,
    wanted: UpdateMethod,
) -> Result<(update::FeedFile, update::SignedFeed), ZafeError> {
    let (signed, _, Some((offer, method))) =
        offered(network, current_version, seen_sequence).await?
    else {
        return Err(ZafeError::invalid("no newer version to install"));
    };
    if method != wanted {
        return Err(ZafeError::invalid("this computer updates another way"));
    }
    let file = offer
        .file
        .ok_or_else(|| ZafeError::invalid("no file for this computer in the update"))?;
    Ok((file, signed))
}

pub fn download_installer(
    network: String,
    current_version: String,
    seen_sequence: u64,
) -> Result<DownloadedInstaller, ZafeError> {
    runtime().block_on(async {
        let (file, signed) = update_file(
            &network,
            &current_version,
            seen_sequence,
            UpdateMethod::Installer,
        )
        .await?;
        let dir = update::fresh_dir(&std::env::temp_dir(), "zafe-update-").map_err(update_error)?;
        let write = |name: &str, bytes: &[u8]| {
            std::fs::write(dir.join(name), bytes)
                .map_err(|e| ZafeError::new(ZafeErrorKind::Other, format!("{name}: {e}")))
        };
        write(zafe_install::update::FEED_NAME, &signed.bytes)?;
        write(zafe_install::update::SIGNATURE_NAME, &signed.signature)?;
        let setup = dir.join(INSTALLER_NAME);
        update::download(&file, &setup)
            .await
            .map_err(update_error)?;
        Ok(DownloadedInstaller {
            path: setup.to_string_lossy().into_owned(),
            sha256: hex::encode(file.sha256),
        })
    })
}

pub fn replace_app_image(
    network: String,
    current_version: String,
    seen_sequence: u64,
) -> Result<(), ZafeError> {
    runtime().block_on(async {
        let (file, _) = update_file(
            &network,
            &current_version,
            seen_sequence,
            UpdateMethod::AppImage,
        )
        .await?;
        let target =
            appimage().ok_or_else(|| ZafeError::invalid("not running from an AppImage"))?;
        update::replace_file(&target, &file)
            .await
            .map_err(update_error)
    })
}

pub fn start_installer(path: String, sha256: String) -> Result<bool, ZafeError> {
    let setup = PathBuf::from(&path);
    if setup.file_name().and_then(|n| n.to_str()) != Some(INSTALLER_NAME) {
        return Err(ZafeError::invalid("not a downloaded Zafe installer"));
    }
    let digest: [u8; 32] = hex::decode(&sha256)
        .ok()
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("sha256 is not 64 hex digits"))?;
    drop(update::open_verified(&setup, &digest).map_err(update_error)?);
    let helper = zafe_install::elevate::trusted_helper()
        .map_err(|e| ZafeError::new(ZafeErrorKind::Other, e))?;
    let dir = setup
        .parent()
        .ok_or_else(|| ZafeError::invalid("the installer has no folder"))?;
    let (feed, signature) = (
        dir.join(zafe_install::update::FEED_NAME),
        dir.join(zafe_install::update::SIGNATURE_NAME),
    );
    let args: Vec<&OsStr> = vec![
        OsStr::new(zafe_install::update::INSTALL_UPDATE),
        OsStr::new("--source"),
        setup.as_os_str(),
        OsStr::new("--feed"),
        feed.as_os_str(),
        OsStr::new("--signature"),
        signature.as_os_str(),
    ];
    let started = zafe_install::elevate::start(&helper, &args)
        .map_err(|e| ZafeError::new(ZafeErrorKind::Other, e))?;
    Ok(started == zafe_install::elevate::Elevated::Started)
}
