use std::{
    collections::BTreeMap,
    fs::File,
    io::{Read, Write},
    path::{Path, PathBuf},
};

use sha2::{Digest, Sha256};
use zafe_update::{Version, WINDOWS_X64};

use crate::InstallError;

pub const INSTALL_UPDATE: &str = "install-update";
pub const RUN_UPDATE: &str = "run-update";
pub const UPDATE_DIR: &str = "update";
pub const SETUP_NAME: &str = "zafe-setup.exe";
pub const FEED_NAME: &str = "latest.json";
pub const SIGNATURE_NAME: &str = "latest.json.sig";
pub const RUNNER_NAME: &str = "zafe-update-runner.exe";
pub const RELEASE_FILE: &str = "zafe-release.txt";
pub const TMP_DIR: &str = "tmp";
pub const MAX_FEED_BYTES: u64 = 64 * 1024;
pub const SETUP_ARGS: [&str; 5] = [
    "/SILENT",
    "/SP-",
    "/SUPPRESSMSGBOXES",
    "/NORESTART",
    "/CLOSEAPPLICATIONS",
];
#[derive(Clone, Debug)]
pub struct WindowsFolders {
    pub windows: PathBuf,
    pub program_files: PathBuf,
    pub program_files_x86: PathBuf,
    pub common_files: PathBuf,
    pub common_files_x86: PathBuf,
    pub program_data: PathBuf,
    pub public: PathBuf,
}

pub fn drive_of(folder: &Path) -> String {
    folder.to_string_lossy().chars().take(2).collect()
}

pub fn setup_environment(folders: &WindowsFolders, tmp: &Path) -> Vec<(&'static str, String)> {
    let text = |folder: &Path| folder.to_string_lossy().into_owned();
    let windows = text(&folders.windows);
    let system = format!("{windows}\\System32");
    let processors = std::thread::available_parallelism().map_or(1, |n| n.get());
    let architecture = match std::env::consts::ARCH {
        "aarch64" => "ARM64",
        _ => "AMD64",
    };
    vec![
        ("SystemRoot", windows.clone()),
        ("windir", windows.clone()),
        ("SystemDrive", drive_of(&folders.windows)),
        ("ProgramFiles", text(&folders.program_files)),
        ("ProgramFiles(x86)", text(&folders.program_files_x86)),
        ("ProgramW6432", text(&folders.program_files)),
        ("CommonProgramFiles", text(&folders.common_files)),
        ("CommonProgramFiles(x86)", text(&folders.common_files_x86)),
        ("CommonProgramW6432", text(&folders.common_files)),
        ("ProgramData", text(&folders.program_data)),
        ("ALLUSERSPROFILE", text(&folders.program_data)),
        ("PUBLIC", text(&folders.public)),
        ("NUMBER_OF_PROCESSORS", processors.to_string()),
        ("PROCESSOR_ARCHITECTURE", architecture.to_owned()),
        ("OS", "Windows_NT".to_owned()),
        ("ComSpec", format!("{system}\\cmd.exe")),
        ("PATHEXT", ".COM;.EXE;.BAT;.CMD".to_owned()),
        ("Path", format!("{system};{windows};{system}\\Wbem")),
        ("TMP", text(tmp)),
        ("TEMP", text(tmp)),
    ]
}

fn fail(what: impl std::fmt::Display) -> InstallError {
    InstallError::new(what.to_string())
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn flags_exactly<'a>(
    flags: &BTreeMap<&'a str, &'a str>,
    wanted: &[&str],
) -> Result<Vec<&'a str>, InstallError> {
    if flags.len() != wanted.len() {
        return Err(fail(format!("expected exactly {}", wanted.join(" "))));
    }
    wanted
        .iter()
        .map(|w| {
            flags
                .get(w)
                .copied()
                .ok_or_else(|| fail(format!("missing {w}")))
        })
        .collect()
}

pub fn plain_drive_path(path: &str) -> bool {
    let bytes = path.as_bytes();
    bytes.len() > 3
        && bytes[0].is_ascii_alphabetic()
        && bytes[1] == b':'
        && bytes[2] == b'\\'
        && !path[2..].contains(':')
        && !path.contains('/')
        && !path.contains("\\\\")
        && !path.split('\\').any(|part| part == "..")
}

pub fn parse_release(text: &str) -> Result<(String, Version), InstallError> {
    let mut network = None;
    let mut version = None;
    for line in text.lines().map(str::trim).filter(|l| !l.is_empty()) {
        match line.split_once('=') {
            Some(("network", n)) if network.is_none() && matches!(n, "main" | "test") => {
                network = Some(n.to_string())
            }
            Some(("version", v)) if version.is_none() => {
                version = Some(v.parse::<Version>().map_err(fail)?)
            }
            _ => return Err(fail(format!("{RELEASE_FILE}: unexpected line {line:?}"))),
        }
    }
    match (network, version) {
        (Some(n), Some(v)) => Ok((n, v)),
        _ => Err(fail(format!("{RELEASE_FILE} names no network and version"))),
    }
}

fn read_capped(path: &Path, cap: u64) -> Result<Vec<u8>, InstallError> {
    let mut out = Vec::new();
    File::open(path)
        .map_err(|e| fail(format!("{}: {e}", path.display())))?
        .take(cap + 1)
        .read_to_end(&mut out)
        .map_err(|e| fail(format!("{}: {e}", path.display())))?;
    if out.len() as u64 > cap {
        return Err(fail(format!("{} is too large", path.display())));
    }
    Ok(out)
}

pub fn sha256_file(path: &Path) -> Result<[u8; 32], InstallError> {
    let mut file = File::open(path).map_err(|e| fail(format!("{}: {e}", path.display())))?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let n = file
            .read(&mut buf)
            .map_err(|e| fail(format!("{}: {e}", path.display())))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hasher.finalize().into())
}

pub fn check_staged(
    dir: &Path,
    keys: &[[u8; 32]],
    installed: (&str, Version),
    now: u64,
) -> Result<(), InstallError> {
    let feed_bytes = read_capped(&dir.join(FEED_NAME), MAX_FEED_BYTES)?;
    let signature = read_capped(&dir.join(SIGNATURE_NAME), 64)?;
    let feed = zafe_update::verify_feed(&feed_bytes, &signature, keys).map_err(fail)?;
    let (network, version) = installed;
    if feed.network != network {
        return Err(fail(format!(
            "the update is for {}, this computer has {network}",
            feed.network
        )));
    }
    if feed.version <= version {
        return Err(fail(format!(
            "the update ({}) is not newer than the installed {version}",
            feed.version
        )));
    }
    if zafe_update::stale_since(&feed, now).is_some() {
        return Err(fail("the update feed has expired"));
    }
    let file = feed
        .files
        .get(WINDOWS_X64)
        .ok_or_else(|| fail("the update feed has no Windows installer"))?;
    if sha256_file(&dir.join(SETUP_NAME))? != file.sha256 {
        return Err(fail(
            "the installer doesn't match the update feed's Windows entry",
        ));
    }
    Ok(())
}

pub fn copy_exclusive(mut source: impl Read, dest: &Path, cap: u64) -> Result<(), InstallError> {
    let io = |e: std::io::Error| fail(format!("{}: {e}", dest.display()));
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        options.share_mode(0);
    }
    let mut out = options.open(dest).map_err(io)?;
    let mut buf = vec![0u8; 1 << 16];
    let mut total = 0u64;
    loop {
        let n = source.read(&mut buf).map_err(io)?;
        if n == 0 {
            break;
        }
        total += n as u64;
        if total > cap {
            drop(out);
            let _ = std::fs::remove_file(dest);
            return Err(fail(format!("{} is too large", dest.display())));
        }
        out.write_all(&buf[..n]).map_err(io)?;
    }
    out.sync_all().map_err(io)
}

pub fn is_update_child(name: &str) -> bool {
    name.len() == 16 && name.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

pub fn runner_app_dir(exe: &Path, program_files: &Path) -> Result<PathBuf, InstallError> {
    let refuse = || fail(format!("{} is not an update runner", exe.display()));
    if exe.file_name().and_then(|n| n.to_str()) != Some(RUNNER_NAME) {
        return Err(refuse());
    }
    let child = exe.parent().ok_or_else(refuse)?;
    if !child
        .file_name()
        .and_then(|n| n.to_str())
        .is_some_and(is_update_child)
    {
        return Err(refuse());
    }
    let updates = child.parent().ok_or_else(refuse)?;
    if updates.file_name().and_then(|n| n.to_str()) != Some(UPDATE_DIR) {
        return Err(refuse());
    }
    let app = updates.parent().ok_or_else(refuse)?;
    let lower = |p: &Path| {
        p.to_string_lossy()
            .to_lowercase()
            .trim_end_matches(['\\', '/'])
            .to_string()
    };
    match app.parent() {
        Some(parent) if lower(parent) == lower(program_files) => Ok(app.to_path_buf()),
        _ => Err(refuse()),
    }
}

pub fn remove_with_retries(path: &Path) -> Result<(), InstallError> {
    let mut last = None;
    for attempt in 0..10 {
        match std::fs::remove_file(path) {
            Ok(()) => return Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(e) => last = Some(e),
        }
        std::thread::sleep(std::time::Duration::from_millis(200 * (attempt + 1)));
    }
    Err(fail(format!(
        "{} could not be deleted: {}",
        path.display(),
        last.map(|e| e.to_string()).unwrap_or_default()
    )))
}

pub fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

#[cfg(windows)]
mod windows {
    use std::{
        ffi::OsStr,
        os::windows::{ffi::OsStrExt, fs::MetadataExt, fs::OpenOptionsExt},
        path::Path,
        process::Command,
    };

    use windows_sys::Win32::{
        Foundation::{CloseHandle, LocalFree, HANDLE},
        Security::{
            Authorization::{
                ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW,
                SDDL_REVISION_1,
            },
            DuplicateTokenEx, GetTokenInformation, SecurityImpersonation, TokenElevation,
            TokenPrimary, TokenUser, PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES,
            TOKEN_ADJUST_DEFAULT, TOKEN_ADJUST_SESSIONID, TOKEN_ASSIGN_PRIMARY, TOKEN_DUPLICATE,
            TOKEN_ELEVATION, TOKEN_QUERY, TOKEN_USER,
        },
        Storage::FileSystem::CreateDirectoryW,
        System::Threading::{
            CreateProcessWithTokenW, OpenProcess, OpenProcessToken, PROCESS_INFORMATION,
            PROCESS_QUERY_LIMITED_INFORMATION, STARTUPINFOW,
        },
        UI::WindowsAndMessaging::{
            GetShellWindow, GetWindowThreadProcessId, MessageBoxW, MB_ICONINFORMATION, MB_OK,
        },
    };

    use super::*;
    use crate::trust;

    const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x0000_0400;
    const FILE_SHARE_READ: u32 = 1;
    const ADMIN_ONLY: &str = "O:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)";

    fn wide(s: &OsStr) -> Vec<u16> {
        s.encode_wide().chain(std::iter::once(0)).collect()
    }

    struct Handle(HANDLE);

    impl Drop for Handle {
        fn drop(&mut self) {
            if !self.0.is_null() {
                unsafe { CloseHandle(self.0) };
            }
        }
    }

    fn open_plain(path: &str) -> Result<File, InstallError> {
        if !plain_drive_path(path) {
            return Err(fail(format!("{path} is not a plain local path")));
        }
        let path = Path::new(path);
        if !matches!(
            path.components().next(),
            Some(std::path::Component::Prefix(p)) if matches!(p.kind(), std::path::Prefix::Disk(_))
        ) {
            return Err(fail(format!("{} is not on a local drive", path.display())));
        }
        let file = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
            .open(path)
            .map_err(|e| fail(format!("{}: {e}", path.display())))?;
        let meta = file
            .metadata()
            .map_err(|e| fail(format!("{}: {e}", path.display())))?;
        if meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 || !meta.is_file() {
            return Err(fail(format!("{} is a link or not a file", path.display())));
        }
        Ok(file)
    }

    fn create_admin_only(dir: &Path) -> Result<(), InstallError> {
        let sddl = wide(OsStr::new(ADMIN_ONLY));
        let mut sd: PSECURITY_DESCRIPTOR = std::ptr::null_mut();
        if unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                sddl.as_ptr(),
                SDDL_REVISION_1,
                &mut sd,
                std::ptr::null_mut(),
            )
        } == 0
        {
            return Err(fail("the update folder's access list could not be built"));
        }
        let attributes = SECURITY_ATTRIBUTES {
            nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
            lpSecurityDescriptor: sd,
            bInheritHandle: 0,
        };
        let name = wide(dir.as_os_str());
        let ok = unsafe { CreateDirectoryW(name.as_ptr(), &attributes) };
        unsafe { LocalFree(sd.cast()) };
        if ok == 0 {
            return Err(fail(format!(
                "{}: {}",
                dir.display(),
                std::io::Error::last_os_error()
            )));
        }
        trust::trusted_folder(dir)
    }

    fn installed(app: &Path) -> Result<(String, Version), InstallError> {
        let path = app.join(RELEASE_FILE);
        trust::refuse_link(&path)?;
        let text = String::from_utf8(read_capped(&path, 1024)?)
            .map_err(|_| fail(format!("{RELEASE_FILE} is not text")))?;
        parse_release(&text)
    }

    fn update_root(app: &Path) -> Result<std::path::PathBuf, InstallError> {
        let root = app.join(UPDATE_DIR);
        trust::refuse_link(&root)?;
        if !root.exists() {
            create_admin_only(&root)?;
        }
        trust::trusted_folder(&root)?;
        for entry in std::fs::read_dir(&root)
            .map_err(|e| fail(format!("{}: {e}", root.display())))?
            .flatten()
        {
            if let Err(e) = std::fs::remove_dir_all(entry.path()) {
                eprintln!("{}: not removed: {e}", entry.path().display());
            }
        }
        Ok(root)
    }

    pub fn install_update(source: &str, feed: &str, signature: &str) -> Result<(), InstallError> {
        if !trust::elevated() {
            return Err(fail("run elevated (as administrator)"));
        }
        let (setup_file, feed_file, signature_file) = (
            open_plain(source)?,
            open_plain(feed)?,
            open_plain(signature)?,
        );
        let app = trust::install_dir()?;
        let release = installed(&app)?;
        let root = update_root(&app)?;
        let dir = root.join(hex(&rand::random::<[u8; 8]>()));
        create_admin_only(&dir)?;
        copy_exclusive(
            setup_file,
            &dir.join(SETUP_NAME),
            zafe_update::MAX_DOWNLOAD_BYTES,
        )?;
        copy_exclusive(feed_file, &dir.join(FEED_NAME), MAX_FEED_BYTES)?;
        copy_exclusive(signature_file, &dir.join(SIGNATURE_NAME), 64)?;
        check_staged(
            &dir,
            zafe_update::FEED_KEYS,
            (&release.0, release.1),
            unix_now(),
        )?;
        let me = std::env::current_exe().map_err(|e| fail(format!("this program: {e}")))?;
        let runner = dir.join(RUNNER_NAME);
        copy_exclusive(
            open_plain(&me.to_string_lossy())?,
            &runner,
            zafe_update::MAX_DOWNLOAD_BYTES,
        )?;
        Command::new(&runner)
            .arg(RUN_UPDATE)
            .current_dir(&dir)
            .spawn()
            .map_err(|e| fail(format!("{}: {e}", runner.display())))?;
        Ok(())
    }

    pub fn run_update() -> Result<(), InstallError> {
        if !trust::elevated() {
            return Err(fail("run elevated (as administrator)"));
        }
        let me = std::env::current_exe().map_err(|e| fail(format!("this program: {e}")))?;
        let app = runner_app_dir(&me, &trust::program_files()?)?;
        let dir = me
            .parent()
            .ok_or_else(|| fail("the runner has no folder"))?
            .to_path_buf();
        trust::trusted_folder(&app)?;
        let zafe = app.join("zafe.exe");
        let setup = dir.join(SETUP_NAME);
        wait_until_closed(&zafe);
        let ran = checked(&app, &dir, &setup).and_then(|()| run_setup(&dir, &setup));
        let removed = remove_with_retries(&setup);
        if open_as_desktop_user(&zafe).is_err() {
            tell(if ran.is_ok() {
                "Zafe is updated. Open Zafe again."
            } else {
                "Zafe wasn't updated. Open Zafe again."
            });
        }
        ran.and(removed)
    }

    fn checked(app: &Path, dir: &Path, setup: &Path) -> Result<(), InstallError> {
        trust::trusted_folder(&app.join(UPDATE_DIR))?;
        trust::trusted_folder(dir)?;
        let release = installed(app)?;
        trust::refuse_link(setup)?;
        check_staged(
            dir,
            zafe_update::FEED_KEYS,
            (&release.0, release.1),
            unix_now(),
        )
    }

    fn wait_until_closed(program: &Path) {
        for _ in 0..100 {
            let closed = std::fs::OpenOptions::new()
                .write(true)
                .share_mode(FILE_SHARE_READ)
                .open(program)
                .is_ok();
            if closed {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(200));
        }
    }

    fn run_setup(dir: &Path, setup: &Path) -> Result<(), InstallError> {
        let tmp = dir.join(TMP_DIR);
        std::fs::create_dir(&tmp).map_err(|e| fail(format!("{}: {e}", tmp.display())))?;
        trust::trusted_folder(&tmp)?;
        let mut command = Command::new(setup);
        command.args(SETUP_ARGS).current_dir(dir).env_clear();
        command.envs(setup_environment(&trust::windows_folders()?, &tmp));
        let status = command
            .status()
            .map_err(|e| fail(format!("{}: {e}", setup.display())))?;
        let _ = std::fs::remove_dir_all(&tmp);
        if !status.success() {
            return Err(fail(format!("the installer stopped ({status})")));
        }
        Ok(())
    }

    fn tell(text: &str) {
        let text = wide(OsStr::new(text));
        let title = wide(OsStr::new("Zafe"));
        unsafe {
            MessageBoxW(
                std::ptr::null_mut(),
                text.as_ptr(),
                title.as_ptr(),
                MB_OK | MB_ICONINFORMATION,
            )
        };
    }

    fn token_user(token: HANDLE) -> Result<String, InstallError> {
        let mut len = 0u32;
        unsafe { GetTokenInformation(token, TokenUser, std::ptr::null_mut(), 0, &mut len) };
        let mut buf = vec![0u64; (len as usize).div_ceil(8).max(1)];
        if unsafe { GetTokenInformation(token, TokenUser, buf.as_mut_ptr().cast(), len, &mut len) }
            == 0
        {
            return Err(fail("the shell's user could not be read"));
        }
        let user = unsafe { &*(buf.as_ptr() as *const TOKEN_USER) };
        let mut text: *mut u16 = std::ptr::null_mut();
        if unsafe { ConvertSidToStringSidW(user.User.Sid, &mut text) } == 0 {
            return Err(fail("the shell's user could not be named"));
        }
        let mut n = 0;
        while unsafe { *text.add(n) } != 0 {
            n += 1;
        }
        let sid = String::from_utf16_lossy(unsafe { std::slice::from_raw_parts(text, n) });
        unsafe { LocalFree(text.cast()) };
        Ok(sid)
    }

    fn token_elevated(token: HANDLE) -> Result<bool, InstallError> {
        let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
        let mut len = 0u32;
        if unsafe {
            GetTokenInformation(
                token,
                TokenElevation,
                (&mut elevation as *mut TOKEN_ELEVATION).cast(),
                std::mem::size_of::<TOKEN_ELEVATION>() as u32,
                &mut len,
            )
        } == 0
        {
            return Err(fail("the shell's elevation could not be read"));
        }
        Ok(elevation.TokenIsElevated != 0)
    }

    pub fn open_as_desktop_user(program: &Path) -> Result<(), InstallError> {
        let shell = unsafe { GetShellWindow() };
        if shell.is_null() {
            return Err(fail("no desktop shell"));
        }
        let mut pid = 0u32;
        unsafe { GetWindowThreadProcessId(shell, &mut pid) };
        if pid == 0 {
            return Err(fail("no shell process"));
        }
        let process = Handle(unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) });
        if process.0.is_null() {
            return Err(fail("the shell process can't be opened"));
        }
        let mut token: HANDLE = std::ptr::null_mut();
        if unsafe { OpenProcessToken(process.0, TOKEN_DUPLICATE | TOKEN_QUERY, &mut token) } == 0 {
            return Err(fail("the shell's token can't be opened"));
        }
        let token = Handle(token);
        if token_elevated(token.0)? {
            return Err(fail("the shell runs elevated"));
        }
        if token_user(token.0)? != trust::session_user_sid()? {
            return Err(fail("the shell runs as another user"));
        }
        let mut primary: HANDLE = std::ptr::null_mut();
        let access = TOKEN_QUERY
            | TOKEN_ASSIGN_PRIMARY
            | TOKEN_DUPLICATE
            | TOKEN_ADJUST_DEFAULT
            | TOKEN_ADJUST_SESSIONID;
        if unsafe {
            DuplicateTokenEx(
                token.0,
                access,
                std::ptr::null(),
                SecurityImpersonation,
                TokenPrimary,
                &mut primary,
            )
        } == 0
        {
            return Err(fail("the shell's token can't be copied"));
        }
        let primary = Handle(primary);
        let app = wide(program.as_os_str());
        let dir = program
            .parent()
            .map(|d| wide(d.as_os_str()))
            .unwrap_or_else(|| vec![0]);
        let startup = STARTUPINFOW {
            cb: std::mem::size_of::<STARTUPINFOW>() as u32,
            ..Default::default()
        };
        let mut info = PROCESS_INFORMATION::default();
        if unsafe {
            CreateProcessWithTokenW(
                primary.0,
                0,
                app.as_ptr(),
                std::ptr::null_mut(),
                0,
                std::ptr::null(),
                dir.as_ptr(),
                &startup,
                &mut info,
            )
        } == 0
        {
            return Err(fail("Zafe could not be opened as the desktop user"));
        }
        drop(Handle(info.hThread));
        drop(Handle(info.hProcess));
        Ok(())
    }
}

#[cfg(windows)]
pub use windows::{install_update, open_as_desktop_user, run_update};

#[cfg(test)]
mod tests {
    #[test]
    fn the_installers_environment_comes_from_windows_and_not_from_the_person() {
        let folder = |name: &str| PathBuf::from(format!("D:\\{name}"));
        let folders = WindowsFolders {
            windows: folder("Windows"),
            program_files: folder("Program Files"),
            program_files_x86: folder("Program Files (x86)"),
            common_files: folder("Program Files\\Common Files"),
            common_files_x86: folder("Program Files (x86)\\Common Files"),
            program_data: folder("ProgramData"),
            public: folder("Users\\Public"),
        };
        std::env::set_var("ProgramData", "C:\\Users\\someone\\planted");
        let set: std::collections::HashMap<_, _> = setup_environment(&folders, &folder("tmp"))
            .into_iter()
            .collect();
        assert_eq!(
            set["Path"],
            "D:\\Windows\\System32;D:\\Windows;D:\\Windows\\System32\\Wbem"
        );
        assert_eq!(set["SystemDrive"], "D:");
        assert_eq!(set["ComSpec"], "D:\\Windows\\System32\\cmd.exe");
        assert!(set.values().all(|value| !value.contains("planted")));
    }

    use super::*;
    use ed25519_dalek::{Signer, SigningKey};

    fn key() -> SigningKey {
        SigningKey::from_bytes(&[9u8; 32])
    }

    fn stage(setup: &[u8], feed_sha: [u8; 32], network: &str, version: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "zafe-install-stage-{}-{}",
            std::process::id(),
            hex(&rand::random::<[u8; 4]>())
        ));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join(SETUP_NAME), setup).unwrap();
        let feed = format!(
            r#"{{"format":1,"network":"{network}","sequence":100,"expires":2000000000,"version":"{version}","minimum":"0.0.0","critical":false,"notes":"https://github.com/zafe-cash/zafe/releases","files":{{"windows-x64":{{"url":"https://github.com/zafe-cash/zafe/releases/download/x/setup.exe","sha256":"{}","size":10}}}}}}"#,
            hex(&feed_sha)
        );
        std::fs::write(dir.join(FEED_NAME), &feed).unwrap();
        std::fs::write(
            dir.join(SIGNATURE_NAME),
            key().sign(feed.as_bytes()).to_bytes(),
        )
        .unwrap();
        dir
    }

    fn keys() -> Vec<[u8; 32]> {
        vec![key().verifying_key().to_bytes()]
    }

    fn v(s: &str) -> Version {
        s.parse().unwrap()
    }

    #[test]
    fn only_a_setup_named_by_a_signed_newer_feed_runs() {
        let setup = b"installer bytes";
        let sha: [u8; 32] = Sha256::digest(setup).into();
        let now = 1_000_000_000;
        let good = stage(setup, sha, "test", "0.3.0");
        check_staged(&good, &keys(), ("test", v("0.2.0")), now).unwrap();
        assert!(check_staged(&good, &keys(), ("main", v("0.2.0")), now).is_err());
        assert!(check_staged(&good, &keys(), ("test", v("0.3.0")), now).is_err());
        assert!(check_staged(&good, &keys(), ("test", v("0.2.0")), 2_000_000_000).is_err());
        assert!(check_staged(&good, &[[1; 32]], ("test", v("0.2.0")), now).is_err());

        let foreign = stage(b"evil.exe", sha, "test", "0.3.0");
        assert!(check_staged(&foreign, &keys(), ("test", v("0.2.0")), now).is_err());

        let feedless = stage(setup, sha, "test", "0.3.0");
        std::fs::remove_file(feedless.join(FEED_NAME)).unwrap();
        assert!(check_staged(&feedless, &keys(), ("test", v("0.2.0")), now).is_err());
        let unsigned = stage(setup, sha, "test", "0.3.0");
        std::fs::write(unsigned.join(SIGNATURE_NAME), [0u8; 64]).unwrap();
        assert!(check_staged(&unsigned, &keys(), ("test", v("0.2.0")), now).is_err());
        for d in [good, foreign, feedless, unsigned] {
            let _ = std::fs::remove_dir_all(d);
        }
    }

    #[test]
    fn copies_are_capped_and_never_overwrite() {
        let dir = std::env::temp_dir().join(format!("zafe-install-copy-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let dest = dir.join("a");
        let _ = std::fs::remove_file(&dest);
        copy_exclusive(&b"12345"[..], &dest, 5).unwrap();
        assert!(copy_exclusive(&b"1"[..], &dest, 5).is_err());
        let big = dir.join("b");
        let _ = std::fs::remove_file(&big);
        assert!(copy_exclusive(&b"123456"[..], &big, 5).is_err());
        assert!(!big.exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn only_plain_drive_paths_are_sources() {
        assert!(plain_drive_path(
            r"C:\Users\A B\AppData\Local\Temp\zafe-update-0123\zafe-setup.exe"
        ));
        for bad in [
            r"\\server\share\zafe-setup.exe",
            r"\\?\C:\x\zafe-setup.exe",
            r"\\.\pipe\x",
            r"C:\x\zafe-setup.exe:stream",
            r"C:x\zafe-setup.exe",
            r"C:/x/zafe-setup.exe",
            r"C:\x\..\y\zafe-setup.exe",
            "relative.exe",
            "",
        ] {
            assert!(!plain_drive_path(bad), "{bad}");
        }
    }

    #[test]
    fn a_runner_runs_only_from_program_files_app_update_child() {
        let runner = |p: &str| PathBuf::from(p.replace('\\', std::path::MAIN_SEPARATOR_STR));
        let pf_native = runner(r"C:\Program Files");
        let ok =
            runner(r"C:\Program Files\Zafe Testnet\update\0123456789abcdef\zafe-update-runner.exe");
        assert_eq!(
            runner_app_dir(&ok, &pf_native).unwrap(),
            runner(r"C:\Program Files\Zafe Testnet")
        );
        for bad in [
            r"C:\Users\x\update\0123456789abcdef\zafe-update-runner.exe",
            r"C:\Program Files\Zafe\other\0123456789abcdef\zafe-update-runner.exe",
            r"C:\Program Files\Zafe\update\not-hex-child-xx\zafe-update-runner.exe",
            r"C:\Program Files\Zafe\zafe-install-update.exe",
            r"C:\Program Files\Vendor\Zafe\update\0123456789abcdef\zafe-update-runner.exe",
        ] {
            assert!(runner_app_dir(&runner(bad), &pf_native).is_err(), "{bad}");
        }
    }

    #[test]
    fn the_installed_release_file_is_strict() {
        assert_eq!(
            parse_release("network=test\r\nversion=0.2.0\r\n").unwrap(),
            ("test".to_string(), v("0.2.0"))
        );
        for bad in [
            "network=test",
            "version=0.2.0",
            "network=regtest\nversion=0.2.0",
            "network=test\nversion=0.2.0\nextra=1",
            "network=test\nnetwork=main\nversion=0.2.0",
        ] {
            assert!(parse_release(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn arguments_are_strict() {
        let mut flags = BTreeMap::new();
        flags.insert("--source", "a");
        flags.insert("--feed", "b");
        flags.insert("--signature", "c");
        assert_eq!(
            flags_exactly(&flags, &["--source", "--feed", "--signature"]).unwrap(),
            vec!["a", "b", "c"]
        );
        assert!(flags_exactly(&flags, &["--source", "--feed"]).is_err());
        flags.insert("--sha256", "d");
        assert!(flags_exactly(&flags, &["--source", "--feed", "--signature"]).is_err());
        assert!(is_update_child("0123456789abcdef"));
        assert!(!is_update_child("0123456789ABCDEF"));
        assert!(!is_update_child("../x"));
    }
}
