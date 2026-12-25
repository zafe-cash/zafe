use std::{
    ffi::OsStr,
    path::{Path, PathBuf},
};

use zafe_core::{
    net::NetFailure,
    update::{self, stage, Platform, UpdateError, Version},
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
    ReadOnly,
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
pub struct StagedUpdate {
    pub version: String,
    pub sequence: u64,
    pub sha256: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ApplyOutcome {
    Relaunch,
    Installing,
    Declined,
    StageAgain,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AppliedUpdate {
    pub outcome: ApplyOutcome,
    pub program: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InstalledRelease {
    pub version: String,
    pub program: String,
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
        UpdateError::NoKey | UpdateError::NoFeed(_) | UpdateError::Busy => ZafeErrorKind::NotReady,
        UpdateError::NoSpace => ZafeErrorKind::DiskFull,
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

fn running_program() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let text = exe.to_str()?;
    Some(PathBuf::from(
        text.strip_suffix(" (deleted)").unwrap_or(text),
    ))
}

fn appimage() -> Option<PathBuf> {
    let from_env = |name| std::env::var_os(name).map(PathBuf::from);
    stage::running_app_image(
        &running_program()?,
        from_env("APPIMAGE").as_deref(),
        from_env("APPDIR").as_deref(),
    )
}

fn deb_folder(network: &str) -> PathBuf {
    Path::new("/opt").join(linux_package(network))
}

fn runs_from_deb(network: &str) -> bool {
    cfg!(target_os = "linux") && running_program() == Some(deb_folder(network).join("zafe"))
}

fn platform(network: &str) -> (Option<Platform>, UpdateMethod) {
    if cfg!(windows) {
        return (Some(Platform::WindowsX64), UpdateMethod::Installer);
    }
    if cfg!(target_os = "macos") {
        return (Some(Platform::MacosArm64), UpdateMethod::Download);
    }
    if !cfg!(target_os = "linux") {
        return (None, UpdateMethod::Download);
    }
    if let Some(target) = appimage() {
        let method = if stage::can_replace(&target) {
            UpdateMethod::AppImage
        } else {
            UpdateMethod::ReadOnly
        };
        return (Some(Platform::LinuxAppImage), method);
    }
    let source = PathBuf::from("/etc/apt/sources.list.d")
        .join(format!("{}.sources", linux_package(network)));
    let method = if runs_from_deb(network) && source.is_file() {
        UpdateMethod::SystemUpdater
    } else {
        UpdateMethod::Download
    };
    (Some(Platform::LinuxDeb), method)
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
    let (signed, stale, offer) = offered(network, current_version, seen_sequence).await?;
    if stale.is_some() {
        return Err(update_error(UpdateError::Expired));
    }
    let Some((offer, method)) = offer else {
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

fn staged(file: &update::FeedFile, signed: &update::SignedFeed) -> StagedUpdate {
    StagedUpdate {
        version: signed.feed.version.to_string(),
        sequence: signed.feed.sequence,
        sha256: hex::encode(file.sha256),
    }
}

pub fn stage_update(
    network: String,
    current_version: String,
    seen_sequence: u64,
    data_dir: String,
) -> Result<StagedUpdate, ZafeError> {
    let wanted = platform(&network).1;
    let free = &zafe_install::computer::free_space;
    runtime().block_on(async {
        let (file, signed) = update_file(&network, &current_version, seen_sequence, wanted).await?;
        match wanted {
            UpdateMethod::Installer => {
                stage::stage_installer(Path::new(&data_dir), INSTALLER_NAME, &signed, &file, free)
                    .await
                    .map_err(update_error)?;
            }
            UpdateMethod::AppImage => {
                let target =
                    appimage().ok_or_else(|| ZafeError::invalid("not running from an AppImage"))?;
                stage::stage_app_image(&target, &file, free)
                    .await
                    .map_err(update_error)?;
            }
            _ => return Err(ZafeError::invalid("this computer updates another way")),
        }
        Ok(staged(&file, &signed))
    })
}

pub fn tidy_updates(data_dir: String) {
    if cfg!(windows) {
        stage::tidy_installers(Path::new(&data_dir), None);
    } else if let Some(target) = appimage() {
        stage::tidy_app_image(&target, None);
    }
}

pub fn installed_release(network: String, current_version: String) -> Option<InstalledRelease> {
    if !runs_from_deb(&network) {
        return None;
    }
    let folder = deb_folder(&network);
    let text = std::fs::read_to_string(folder.join(zafe_install::update::RELEASE_FILE)).ok()?;
    let (installed_network, version) = zafe_install::update::parse_release(&text).ok()?;
    let program = folder.join("zafe");
    let differs = installed_network == network
        && current(&current_version).is_ok_and(|running| running != version);
    (differs && program.is_file()).then(|| InstalledRelease {
        version: version.to_string(),
        program: program.to_string_lossy().into_owned(),
    })
}

pub fn connection_is_metered() -> Option<bool> {
    zafe_install::computer::is_metered()
}

pub fn apply_update(
    network: String,
    current_version: String,
    seen_sequence: u64,
    data_dir: String,
    sha256: String,
) -> Result<AppliedUpdate, ZafeError> {
    let digest: [u8; 32] = hex::decode(&sha256)
        .ok()
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("sha256 is not 64 hex digits"))?;
    let only = |outcome| AppliedUpdate {
        outcome,
        program: None,
    };
    if let Some(target) = appimage() {
        return Ok(match update::open_verified(&target, &digest) {
            Ok(_) => AppliedUpdate {
                outcome: ApplyOutcome::Relaunch,
                program: Some(target.to_string_lossy().into_owned()),
            },
            Err(_) => only(ApplyOutcome::StageAgain),
        });
    }
    let (file, signed) = runtime().block_on(update_file(
        &network,
        &current_version,
        seen_sequence,
        UpdateMethod::Installer,
    ))?;
    let ready = stage::ready_installer(Path::new(&data_dir), INSTALLER_NAME, &signed, &file)
        .map_err(update_error)?;
    match ready {
        Some(setup) if file.sha256 == digest => start_installer(&setup).map(only),
        _ => Ok(only(ApplyOutcome::StageAgain)),
    }
}

fn start_installer(setup: &Path) -> Result<ApplyOutcome, ZafeError> {
    let other = |e| ZafeError::new(ZafeErrorKind::Other, e);
    let helper = zafe_install::elevate::trusted_helper().map_err(other)?;
    let feed = setup.with_file_name(zafe_install::update::FEED_NAME);
    let signature = setup.with_file_name(zafe_install::update::SIGNATURE_NAME);
    let args: Vec<&OsStr> = vec![
        OsStr::new(zafe_install::update::INSTALL_UPDATE),
        OsStr::new("--source"),
        setup.as_os_str(),
        OsStr::new("--feed"),
        feed.as_os_str(),
        OsStr::new("--signature"),
        signature.as_os_str(),
    ];
    Ok(
        match zafe_install::elevate::run(&helper, &args).map_err(other)? {
            zafe_install::elevate::Elevated::Finished => ApplyOutcome::Installing,
            zafe_install::elevate::Elevated::Declined => ApplyOutcome::Declined,
        },
    )
}
