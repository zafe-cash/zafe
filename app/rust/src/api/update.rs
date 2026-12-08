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
    pub offer: Option<UpdateOffer>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UpdateStarted {
    InstallerRunning,
    Replaced,
    Declined,
}

const INSTALLER_ARGS: [&str; 6] = [
    "/SILENT",
    "/SP-",
    "/SUPPRESSMSGBOXES",
    "/NORESTART",
    "/CLOSEAPPLICATIONS",
    "/relaunch=1",
];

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

type Offered = (u64, Option<(update::Offer, UpdateMethod)>);

async fn offered(
    network: &str,
    current_version: &str,
    seen_sequence: u64,
) -> Result<Offered, ZafeError> {
    let current = current(current_version)?;
    let (platform, method) = platform(network);
    let feed = update::fetch_feed(network, update::FEED_KEYS)
        .await
        .map_err(update_error)?;
    let offer =
        update::offer(&feed, network, current, seen_sequence, platform).map_err(update_error)?;
    Ok((
        feed.sequence,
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
    let (sequence, offered) =
        runtime().block_on(offered(&network, &current_version, seen_sequence))?;
    Ok(UpdateCheck {
        sequence,
        offer: offered.map(|(o, method)| UpdateOffer {
            version: o.version.to_string(),
            mandatory: o.required,
            notes: o.notes,
            sequence: o.sequence,
            method,
        }),
    })
}

pub fn install_update(
    network: String,
    current_version: String,
    seen_sequence: u64,
) -> Result<UpdateStarted, ZafeError> {
    runtime().block_on(async {
        let (_, Some((offer, method))) = offered(&network, &current_version, seen_sequence).await?
        else {
            return Err(ZafeError::invalid("no newer version to install"));
        };
        let file = offer
            .file
            .ok_or_else(|| ZafeError::invalid("no file for this computer in the update"))?;
        match method {
            UpdateMethod::Installer => {
                let dir = update::fresh_dir(&std::env::temp_dir(), "zafe-update-")
                    .map_err(update_error)?;
                let setup = dir.join("zafe-setup.exe");
                update::download(&file, &setup)
                    .await
                    .map_err(update_error)?;
                let held = update::open_verified(&setup, &file.sha256).map_err(update_error)?;
                let args: Vec<&OsStr> = INSTALLER_ARGS.iter().map(OsStr::new).collect();
                let started = zafe_tpm::elevate::start(&setup, &args)
                    .map_err(|e| ZafeError::new(ZafeErrorKind::Other, e));
                drop(held);
                match started? {
                    zafe_tpm::elevate::Elevated::Declined => Ok(UpdateStarted::Declined),
                    zafe_tpm::elevate::Elevated::Exited(_) => Ok(UpdateStarted::InstallerRunning),
                }
            }
            UpdateMethod::AppImage => {
                let target =
                    appimage().ok_or_else(|| ZafeError::invalid("not running from an AppImage"))?;
                update::replace_file(&target, &file)
                    .await
                    .map_err(update_error)?;
                Ok(UpdateStarted::Replaced)
            }
            UpdateMethod::SystemUpdater | UpdateMethod::Download => Err(ZafeError::invalid(
                "this computer updates through its system updater or the download page",
            )),
        }
    })
}
