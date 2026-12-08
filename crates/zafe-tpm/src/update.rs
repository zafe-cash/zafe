use std::{
    collections::BTreeMap,
    fs::File,
    io::{Read, Write},
    path::{Path, PathBuf},
};

use sha2::{Digest, Sha256};

use crate::TpmError;

pub const INSTALL_UPDATE: &str = "install-update";
pub const RUN_UPDATE: &str = "run-update";
pub const UPDATE_DIR: &str = "update";
pub const SETUP_NAME: &str = "zafe-setup.exe";
pub const RUNNER_NAME: &str = "zafe-update-runner.exe";
pub const SETUP_ARGS: [&str; 5] = [
    "/SILENT",
    "/SP-",
    "/SUPPRESSMSGBOXES",
    "/NORESTART",
    "/CLOSEAPPLICATIONS",
];

fn fail(what: impl std::fmt::Display) -> TpmError {
    TpmError::fatal(what.to_string())
}

pub fn parse_sha256(hex_digest: &str) -> Result<[u8; 32], TpmError> {
    if hex_digest.len() != 64 || !hex_digest.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(fail("--sha256 must be 64 hex digits"));
    }
    let mut out = [0u8; 32];
    for (i, byte) in out.iter_mut().enumerate() {
        *byte = u8::from_str_radix(&hex_digest[2 * i..2 * i + 2], 16)
            .map_err(|_| fail("--sha256 must be 64 hex digits"))?;
    }
    Ok(out)
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn flags_exactly<'a>(
    flags: &BTreeMap<&'a str, &'a str>,
    wanted: &[&str],
) -> Result<Vec<&'a str>, TpmError> {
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

pub fn copy_verified(
    mut source: impl Read,
    dest: &Path,
    sha256: &[u8; 32],
) -> Result<(), TpmError> {
    let io = |e: std::io::Error| fail(format!("{}: {e}", dest.display()));
    let mut out = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(dest)
        .map_err(io)?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let n = source.read(&mut buf).map_err(io)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        out.write_all(&buf[..n]).map_err(io)?;
    }
    out.sync_all().map_err(io)?;
    drop(out);
    if <[u8; 32]>::from(hasher.finalize()) != *sha256 {
        let _ = std::fs::remove_file(dest);
        return Err(fail("the installer doesn't match the update feed's sha256"));
    }
    check_file(dest, sha256)
}

pub fn check_file(path: &Path, sha256: &[u8; 32]) -> Result<(), TpmError> {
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
    if <[u8; 32]>::from(hasher.finalize()) != *sha256 {
        return Err(fail(format!(
            "{} doesn't match the update feed's sha256",
            path.display()
        )));
    }
    Ok(())
}

pub fn fresh_child(parent: &Path) -> Result<PathBuf, TpmError> {
    for _ in 0..8 {
        let dir = parent.join(hex(&rand::random::<[u8; 8]>()));
        match std::fs::create_dir(&dir) {
            Ok(()) => return Ok(dir),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(fail(format!("{}: {e}", dir.display()))),
        }
    }
    Err(fail(format!("no fresh folder under {}", parent.display())))
}

pub fn install_dir_of_runner(dir: &Path) -> Result<PathBuf, TpmError> {
    let updates = dir
        .parent()
        .filter(|p| p.file_name().and_then(|n| n.to_str()) == Some(UPDATE_DIR))
        .ok_or_else(|| fail(format!("{} is not in an update folder", dir.display())))?;
    updates
        .parent()
        .map(Path::to_path_buf)
        .ok_or_else(|| fail("the update folder has no parent"))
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
        Foundation::{CloseHandle, HANDLE},
        Security::{
            DuplicateTokenEx, SecurityImpersonation, TokenPrimary, TOKEN_ADJUST_DEFAULT,
            TOKEN_ADJUST_SESSIONID, TOKEN_ASSIGN_PRIMARY, TOKEN_DUPLICATE, TOKEN_QUERY,
        },
        System::Threading::{
            CreateProcessWithTokenW, OpenProcess, OpenProcessToken, PROCESS_INFORMATION,
            PROCESS_QUERY_LIMITED_INFORMATION, STARTUPINFOW,
        },
        UI::WindowsAndMessaging::{
            GetShellWindow, GetWindowThreadProcessId, MessageBoxW, MB_ICONINFORMATION, MB_OK,
        },
    };

    use super::*;
    use crate::anchors;

    const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x0000_0400;
    const FILE_SHARE_READ: u32 = 1;

    fn wide(s: &OsStr) -> Vec<u16> {
        s.encode_wide().chain(std::iter::once(0)).collect()
    }

    fn open_source(path: &Path) -> Result<File, TpmError> {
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

    fn update_root() -> Result<std::path::PathBuf, TpmError> {
        let app = anchors::install_dir()?;
        let root = app.join(UPDATE_DIR);
        anchors::refuse_link(&root)?;
        if !root.exists() {
            std::fs::create_dir(&root).map_err(|e| fail(format!("{}: {e}", root.display())))?;
        }
        anchors::trusted_folder(&root)?;
        if let Ok(entries) = std::fs::read_dir(&root) {
            for entry in entries.flatten() {
                let _ = std::fs::remove_dir_all(entry.path());
            }
        }
        Ok(root)
    }

    pub fn install_update(source: &Path, sha256: &[u8; 32]) -> Result<(), TpmError> {
        if !anchors::elevated() {
            return Err(fail("run elevated (as administrator)"));
        }
        let root = update_root()?;
        let dir = fresh_child(&root)?;
        anchors::trusted_folder(&dir)?;
        copy_verified(open_source(source)?, &dir.join(SETUP_NAME), sha256)?;
        let me = std::env::current_exe().map_err(|e| fail(format!("this program: {e}")))?;
        let runner = dir.join(RUNNER_NAME);
        std::fs::copy(&me, &runner).map_err(|e| fail(format!("{}: {e}", runner.display())))?;
        Command::new(&runner)
            .args([RUN_UPDATE, "--dir"])
            .arg(&dir)
            .args(["--sha256", &hex(sha256)])
            .current_dir(&dir)
            .spawn()
            .map_err(|e| fail(format!("{}: {e}", runner.display())))?;
        Ok(())
    }

    pub fn run_update(dir: &Path, sha256: &[u8; 32]) -> Result<(), TpmError> {
        if !anchors::elevated() {
            return Err(fail("run elevated (as administrator)"));
        }
        let me = std::env::current_exe().map_err(|e| fail(format!("this program: {e}")))?;
        if me.parent() != Some(dir) {
            return Err(fail("run-update runs only from its own update folder"));
        }
        let app = install_dir_of_runner(dir)?;
        anchors::trusted_folder(&app)?;
        anchors::trusted_folder(&app.join(UPDATE_DIR))?;
        anchors::trusted_folder(dir)?;
        let setup = dir.join(SETUP_NAME);
        anchors::refuse_link(&setup)?;
        check_file(&setup, sha256)?;
        let status = Command::new(&setup)
            .args(SETUP_ARGS)
            .current_dir(dir)
            .status()
            .map_err(|e| fail(format!("{}: {e}", setup.display())))?;
        let _ = std::fs::remove_file(&setup);
        if !status.success() {
            return Err(fail(format!("the installer stopped ({status})")));
        }
        if open_as_desktop_user(&app.join("zafe.exe")).is_err() {
            tell("Zafe is updated. Open Zafe again.");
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

    struct Handle(HANDLE);

    impl Drop for Handle {
        fn drop(&mut self) {
            if !self.0.is_null() {
                unsafe { CloseHandle(self.0) };
            }
        }
    }

    pub fn open_as_desktop_user(program: &Path) -> Result<(), TpmError> {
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
        if unsafe { OpenProcessToken(process.0, TOKEN_DUPLICATE, &mut token) } == 0 {
            return Err(fail("the shell's token can't be opened"));
        }
        let token = Handle(token);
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
    use super::*;

    #[test]
    fn only_a_matching_copy_survives() {
        let dir = std::env::temp_dir().join(format!("zafe-tpm-update-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let body = b"installer bytes".to_vec();
        let sha: [u8; 32] = Sha256::digest(&body).into();
        let good = dir.join("good.exe");
        copy_verified(&body[..], &good, &sha).unwrap();
        assert_eq!(std::fs::read(&good).unwrap(), body);
        assert!(copy_verified(&body[..], &good, &sha).is_err());
        let bad = dir.join("bad.exe");
        assert!(copy_verified(&b"other"[..], &bad, &sha).is_err());
        assert!(!bad.exists());
        std::fs::write(&good, b"swapped").unwrap();
        assert!(check_file(&good, &sha).is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn arguments_are_strict() {
        assert!(parse_sha256(&"ab".repeat(32)).is_ok());
        for bad in ["", "ab", &"zz".repeat(32), &"ab".repeat(33)] {
            assert!(parse_sha256(bad).is_err(), "{bad}");
        }
        assert_eq!(
            hex(&parse_sha256(&"0f".repeat(32)).unwrap()),
            "0f".repeat(32)
        );
        let mut flags = BTreeMap::new();
        flags.insert("--source", "a");
        flags.insert("--sha256", "b");
        assert_eq!(
            flags_exactly(&flags, &["--source", "--sha256"]).unwrap(),
            vec!["a", "b"]
        );
        assert!(flags_exactly(&flags, &["--dir", "--sha256"]).is_err());
        flags.insert("--app-id", "c");
        assert!(flags_exactly(&flags, &["--source", "--sha256"]).is_err());
    }

    #[test]
    fn a_runner_belongs_to_an_update_folder() {
        let app = Path::new("/p/Zafe");
        assert_eq!(
            install_dir_of_runner(&app.join(UPDATE_DIR).join("abc")).unwrap(),
            app
        );
        assert!(install_dir_of_runner(&app.join("other").join("abc")).is_err());
    }
}
