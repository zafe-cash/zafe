use std::{
    fs::{File, OpenOptions, TryLockError},
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
};

use sha2::{Digest, Sha256};
use zafe_update::FeedFile;

use super::{accept_chunk, file_error, get, open_verified, SignedFeed, UpdateError, CHUNK_BYTES};
use crate::net::NetFailure;

use super::{FEED_FILE, SIGNATURE_SUFFIX};

pub const ROOM_TO_LEAVE: u64 = 256 * 1024 * 1024;
pub const STAGE_DIR: &str = "updates";
pub const PART_SUFFIX: &str = ".part";
const APP_IMAGE_MAGIC: [u8; 3] = [b'A', b'I', 2];

pub type FreeSpace<'a> = &'a (dyn Fn(&Path) -> Option<u64> + Send + Sync);

fn refuse(what: &Path, why: &str) -> UpdateError {
    UpdateError::File(format!("{} {why}", what.display()))
}

fn write_error(what: &Path, e: std::io::Error) -> UpdateError {
    match e.kind() {
        std::io::ErrorKind::StorageFull | std::io::ErrorKind::QuotaExceeded => UpdateError::NoSpace,
        _ => file_error(what, e),
    }
}

fn short(sha256: &[u8; 32]) -> String {
    hex::encode(&sha256[..16])
}

fn open_part(path: &Path) -> Result<File, UpdateError> {
    let mut options = OpenOptions::new();
    options.read(true).write(true).create(true).truncate(false);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options
            .mode(0o600)
            .custom_flags(rustix::fs::OFlags::NOFOLLOW.bits() as i32);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x0020_0000;
        const FILE_SHARE_READ_AND_DELETE: u32 = 1 | 4;
        options
            .share_mode(FILE_SHARE_READ_AND_DELETE)
            .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT);
    }
    let file = options.open(path).map_err(|e| write_error(path, e))?;
    match file.try_lock() {
        Ok(()) => {}
        Err(TryLockError::WouldBlock) => return Err(UpdateError::Busy),
        Err(TryLockError::Error(e)) => return Err(file_error(path, e)),
    }
    if !is_ours(&file).map_err(|e| file_error(path, e))? {
        return Err(refuse(path, "is not a plain file of this user"));
    }
    Ok(file)
}

#[cfg(unix)]
fn is_ours(file: &File) -> std::io::Result<bool> {
    use std::os::unix::fs::MetadataExt;
    let meta = file.metadata()?;
    Ok(meta.is_file() && meta.nlink() == 1 && meta.uid() == rustix::process::geteuid().as_raw())
}

#[cfg(windows)]
fn is_ours(file: &File) -> std::io::Result<bool> {
    use std::os::windows::fs::MetadataExt;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x0000_0400;
    let meta = file.metadata()?;
    Ok(meta.is_file() && meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT == 0)
}

#[cfg(unix)]
fn still_names(path: &Path, file: &File) -> bool {
    use std::os::unix::fs::MetadataExt;
    match (std::fs::symlink_metadata(path), file.metadata()) {
        (Ok(a), Ok(b)) => (a.dev(), a.ino()) == (b.dev(), b.ino()),
        _ => false,
    }
}

#[cfg(windows)]
fn still_names(path: &Path, _file: &File) -> bool {
    std::fs::symlink_metadata(path).is_ok_and(|m| m.is_file())
}

fn hash_from_start(path: &Path, file: &mut File) -> Result<[u8; 32], UpdateError> {
    file.seek(SeekFrom::Start(0))
        .map_err(|e| file_error(path, e))?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let n = file.read(&mut buf).map_err(|e| file_error(path, e))?;
        if n == 0 {
            return Ok(hasher.finalize().into());
        }
        hasher.update(&buf[..n]);
    }
}

fn has_room(dir: &Path, wanted: u64, free: FreeSpace<'_>) -> bool {
    free(dir).is_none_or(|left| left >= wanted.saturating_add(ROOM_TO_LEAVE))
}

async fn fill(
    file: &FeedFile,
    part: &Path,
    out: &mut File,
    free: FreeSpace<'_>,
) -> Result<(), UpdateError> {
    let have = out.metadata().map_err(|e| file_error(part, e))?.len();
    let mut offset = if have >= file.size {
        have
    } else {
        have - have % CHUNK_BYTES
    };
    if offset > file.size {
        offset = 0;
    }
    out.set_len(offset).map_err(|e| file_error(part, e))?;
    out.seek(SeekFrom::Start(offset))
        .map_err(|e| file_error(part, e))?;
    let dir = part.parent().unwrap_or(Path::new("."));
    while offset < file.size {
        if !has_room(dir, file.size - offset, free) {
            return Err(UpdateError::NoSpace);
        }
        let end = (offset + CHUNK_BYTES).min(file.size) - 1;
        let reply = get(&file.url, Some((offset, end)), file.size - offset).await?;
        if reply.status >= 400 {
            return Err(UpdateError::Network {
                failure: NetFailure::Server,
                message: format!("the download answered {}", reply.status),
            });
        }
        accept_chunk(reply.status, offset, end, file.size, &reply.body)?;
        out.write_all(&reply.body)
            .map_err(|e| write_error(part, e))?;
        offset += reply.body.len() as u64;
    }
    out.sync_all().map_err(|e| write_error(part, e))?;
    if hash_from_start(part, out)? != file.sha256 {
        return Err(UpdateError::HashMismatch);
    }
    Ok(())
}

pub async fn fetch_to_part(
    file: &FeedFile,
    part: &Path,
    free: FreeSpace<'_>,
) -> Result<File, UpdateError> {
    let mut out = open_part(part)?;
    let result = fill(file, part, &mut out, free).await;
    if matches!(
        result,
        Err(UpdateError::HashMismatch | UpdateError::NoSpace | UpdateError::Download(_))
    ) {
        let _ = std::fs::remove_file(part);
    }
    result.map(|()| out)
}

fn put_in_place(part: &Path, held: &File, target: &Path) -> Result<(), UpdateError> {
    if !still_names(part, held) {
        return Err(refuse(part, "was replaced by something else"));
    }
    std::fs::rename(part, target).map_err(|e| file_error(target, e))?;
    if let Some(dir) = target.parent().and_then(|d| File::open(d).ok()) {
        let _ = dir.sync_all();
    }
    Ok(())
}

pub fn looks_like_an_app_image(path: &Path) -> bool {
    let mut head = [0u8; 11];
    std::fs::symlink_metadata(path).is_ok_and(|m| m.is_file())
        && File::open(path).is_ok_and(|mut f| f.read_exact(&mut head).is_ok())
        && head[..4] == *b"\x7fELF"
        && head[8..] == APP_IMAGE_MAGIC
}

pub fn running_app_image(
    exe: &Path,
    app_image: Option<&Path>,
    app_dir: Option<&Path>,
) -> Option<PathBuf> {
    let mounted = app_dir?.canonicalize().ok()?;
    if mounted.parent().is_none() || !exe.starts_with(&mounted) {
        return None;
    }
    let target = app_image?.canonicalize().ok()?;
    looks_like_an_app_image(&target).then_some(target)
}

#[cfg(unix)]
pub fn can_replace(target: &Path) -> bool {
    use std::os::unix::fs::MetadataExt;
    let owned = std::fs::symlink_metadata(target)
        .is_ok_and(|m| m.is_file() && m.uid() == rustix::process::geteuid().as_raw());
    owned
        && target.parent().is_some_and(|dir| {
            rustix::fs::access(
                dir,
                rustix::fs::Access::WRITE_OK | rustix::fs::Access::EXEC_OK,
            )
            .is_ok()
        })
}

#[cfg(not(unix))]
pub fn can_replace(_target: &Path) -> bool {
    false
}

fn app_image_prefix(target: &Path) -> Result<(PathBuf, String), UpdateError> {
    let dir = target
        .parent()
        .ok_or_else(|| refuse(target, "has no folder"))?;
    let name = target
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| refuse(target, "has no plain name"))?;
    Ok((dir.to_path_buf(), format!(".{name}.update-")))
}

fn remove_unless_in_use(path: &Path) {
    let in_use = std::fs::symlink_metadata(path).is_ok_and(|m| m.is_file())
        && File::open(path)
            .is_ok_and(|f| matches!(f.try_lock_shared(), Err(TryLockError::WouldBlock)));
    if !in_use {
        let _ = std::fs::remove_file(path);
    }
}

pub fn tidy_app_image(target: &Path, keep: Option<&[u8; 32]>) {
    let Ok((dir, prefix)) = app_image_prefix(target) else {
        return;
    };
    let kept = keep.map(|sha| format!("{prefix}{}{PART_SUFFIX}", short(sha)));
    for entry in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        let ours = name.strip_prefix(&prefix).is_some_and(|rest| {
            let id = rest.strip_suffix(PART_SUFFIX).unwrap_or(rest);
            matches!(id.len(), 16 | 32) && id.bytes().all(|b| b.is_ascii_hexdigit())
        });
        if ours && kept.as_deref() != Some(name) {
            remove_unless_in_use(&entry.path());
        }
    }
}

pub async fn stage_app_image(
    target: &Path,
    file: &FeedFile,
    free: FreeSpace<'_>,
) -> Result<(), UpdateError> {
    if !can_replace(target) {
        return Err(refuse(target, "can't be replaced by this user"));
    }
    tidy_app_image(target, Some(&file.sha256));
    let (dir, prefix) = app_image_prefix(target)?;
    let part = dir.join(format!("{prefix}{}{PART_SUFFIX}", short(&file.sha256)));
    if open_verified(target, &file.sha256).is_ok() {
        remove_unless_in_use(&part);
        return Ok(());
    }
    let held = fetch_to_part(file, &part, free).await?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(target)
            .map_err(|e| file_error(target, e))?
            .permissions()
            .mode();
        held.set_permissions(std::fs::Permissions::from_mode((mode & 0o777) | 0o500))
            .map_err(|e| file_error(&part, e))?;
        held.sync_all().map_err(|e| write_error(&part, e))?;
    }
    put_in_place(&part, &held, target)?;
    drop(held);
    drop(open_verified(target, &file.sha256)?);
    Ok(())
}

fn plain_dir(dir: &Path) -> Result<(), UpdateError> {
    match std::fs::create_dir(dir) {
        Ok(()) => return Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
        Err(e) => return Err(write_error(dir, e)),
    }
    let meta = std::fs::symlink_metadata(dir).map_err(|e| file_error(dir, e))?;
    if meta.is_dir() {
        Ok(())
    } else {
        Err(refuse(dir, "is not a plain folder"))
    }
}

pub fn tidy_installers(data_dir: &Path, keep: Option<&[u8; 32]>) {
    let root = data_dir.join(STAGE_DIR);
    if !std::fs::symlink_metadata(&root).is_ok_and(|m| m.is_dir()) {
        return;
    }
    let kept = keep.map(short);
    for entry in std::fs::read_dir(&root).into_iter().flatten().flatten() {
        if entry.file_name().to_str() == kept.as_deref() && kept.is_some() {
            continue;
        }
        let path = entry.path();
        if entry.file_type().is_ok_and(|t| t.is_dir()) {
            let _ = std::fs::remove_dir_all(&path);
        } else {
            let _ = std::fs::remove_file(&path);
        }
    }
}

fn write_whole(path: &Path, bytes: &[u8]) -> Result<(), UpdateError> {
    let temp = path.with_extension("new");
    let _ = std::fs::remove_file(&temp);
    let mut out = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&temp)
        .map_err(|e| write_error(&temp, e))?;
    out.write_all(bytes)
        .and_then(|()| out.sync_all())
        .map_err(|e| write_error(&temp, e))?;
    drop(out);
    std::fs::rename(&temp, path).map_err(|e| file_error(path, e))
}

fn installer_slot(data_dir: &Path, file: &FeedFile) -> PathBuf {
    data_dir.join(STAGE_DIR).join(short(&file.sha256))
}

pub fn ready_installer(
    data_dir: &Path,
    name: &str,
    signed: &SignedFeed,
    file: &FeedFile,
) -> Result<Option<PathBuf>, UpdateError> {
    let slot = installer_slot(data_dir, file);
    let plain = |p: &Path| std::fs::symlink_metadata(p).is_ok_and(|m| m.is_dir());
    if !plain(&data_dir.join(STAGE_DIR)) || !plain(&slot) {
        return Ok(None);
    }
    let setup = slot.join(name);
    if !std::fs::symlink_metadata(&setup).is_ok_and(|m| m.is_file())
        || open_verified(&setup, &file.sha256).is_err()
    {
        return Ok(None);
    }
    write_whole(&slot.join(FEED_FILE), &signed.bytes)?;
    write_whole(
        &slot.join(format!("{FEED_FILE}{SIGNATURE_SUFFIX}")),
        &signed.signature,
    )?;
    Ok(Some(setup))
}

pub async fn stage_installer(
    data_dir: &Path,
    name: &str,
    signed: &SignedFeed,
    file: &FeedFile,
    free: FreeSpace<'_>,
) -> Result<PathBuf, UpdateError> {
    plain_dir(&data_dir.join(STAGE_DIR))?;
    tidy_installers(data_dir, Some(&file.sha256));
    if let Some(ready) = ready_installer(data_dir, name, signed, file)? {
        return Ok(ready);
    }
    let slot = installer_slot(data_dir, file);
    plain_dir(&slot)?;
    let setup = slot.join(name);
    let _ = std::fs::remove_file(&setup);
    let part = slot.join(format!("{name}{PART_SUFFIX}"));
    let held = fetch_to_part(file, &part, free).await?;
    put_in_place(&part, &held, &setup)?;
    drop(held);
    ready_installer(data_dir, name, signed, file)?.ok_or(UpdateError::HashMismatch)
}
