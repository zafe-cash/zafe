use std::{
    fs, io,
    path::{Path, PathBuf},
};

use crate::error::TpmError;

pub const ANCHORS_VENDOR_DIR: &str = "Zafe";
pub const ANCHORS_DIR: &str = "anchors";

pub fn valid_app_id(app_id: &str) -> bool {
    !app_id.is_empty()
        && app_id.len() <= 64
        && app_id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '.')
        && !app_id.starts_with('.')
        && !app_id.contains("..")
}

pub fn valid_sid(sid: &str) -> bool {
    sid.len() <= 184
        && sid.starts_with("S-1-")
        && sid[4..]
            .split('-')
            .all(|part| !part.is_empty() && part.chars().all(|c| c.is_ascii_digit()))
}

pub fn record_name(sid: &str, app_id: &str) -> Result<String, TpmError> {
    if !valid_sid(sid) {
        return Err(TpmError::fatal(format!("{sid:?} is not a user SID")));
    }
    if !valid_app_id(app_id) {
        return Err(TpmError::fatal(format!("{app_id:?} is not an app id")));
    }
    Ok(format!("{sid}-{app_id}.bin"))
}

pub fn records_for(dir: &Path, app_id: &str) -> io::Result<Vec<(String, PathBuf)>> {
    let suffix = format!("-{app_id}.bin");
    let mut out = Vec::new();
    let entries = match fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(out),
        Err(e) => return Err(e),
    };
    for entry in entries {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if let Some(sid) = name.strip_suffix(&suffix) {
            if valid_sid(sid) {
                out.push((sid.to_string(), entry.path()));
            }
        }
    }
    Ok(out)
}

pub fn is_link(meta: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        if meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return true;
        }
    }
    meta.file_type().is_symlink()
}

pub fn refuse_link(path: &Path) -> Result<(), TpmError> {
    match fs::symlink_metadata(path) {
        Ok(meta) if is_link(&meta) => Err(TpmError::fatal(format!(
            "{} is a link or reparse point",
            path.display()
        ))),
        Ok(_) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(TpmError::fatal(format!("{}: {e}", path.display()))),
    }
}

pub fn write_record(path: &Path, bytes: &[u8]) -> Result<(), TpmError> {
    let fail = |e: io::Error| TpmError::fatal(format!("{}: {e}", path.display()));
    if let Some(dir) = path.parent() {
        refuse_link(dir)?;
    }
    refuse_link(path)?;
    match fs::remove_file(path) {
        Ok(()) => {}
        Err(e) if e.kind() == io::ErrorKind::NotFound => {}
        Err(e) => return Err(fail(e)),
    }
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(path)
        .map_err(fail)?;
    io::Write::write_all(&mut file, bytes).map_err(fail)?;
    file.sync_all().map_err(fail)?;
    crate::durable::sync_dir(path).map_err(fail)
}

#[cfg(windows)]
pub use windows::{
    anchors_dir, current_sid, elevated, prepare_anchors_dir, record_path, session_user_sid,
};

#[cfg(windows)]
mod windows {
    use std::{
        ffi::OsString,
        os::windows::ffi::OsStringExt,
        path::{Path, PathBuf},
        process::Command,
    };

    use windows_sys::{
        core::PWSTR,
        Win32::{
            Foundation::{CloseHandle, LocalFree, HANDLE},
            Security::{
                Authorization::ConvertSidToStringSidW, GetTokenInformation, LookupAccountNameW,
                TokenElevation, TokenUser, TOKEN_ELEVATION, TOKEN_QUERY, TOKEN_USER,
            },
            System::{
                Com::CoTaskMemFree,
                RemoteDesktop::{
                    ProcessIdToSessionId, WTSDomainName, WTSFreeMemory,
                    WTSQuerySessionInformationW, WTSUserName, WTS_CURRENT_SERVER_HANDLE,
                },
                SystemInformation::GetSystemDirectoryW,
                Threading::{GetCurrentProcess, GetCurrentProcessId, OpenProcessToken},
            },
            UI::Shell::{FOLDERID_ProgramData, SHGetKnownFolderPath},
        },
    };

    use super::{record_name, refuse_link, ANCHORS_DIR, ANCHORS_VENDOR_DIR};
    use crate::error::TpmError;

    const ADMINISTRATORS: &str = "*S-1-5-32-544";
    const SYSTEM: &str = "*S-1-5-18";
    const USERS: &str = "*S-1-5-32-545";

    fn wide_string(ptr: *const u16) -> String {
        if ptr.is_null() {
            return String::new();
        }
        let mut len = 0;
        while unsafe { *ptr.add(len) } != 0 {
            len += 1;
        }
        String::from_utf16_lossy(unsafe { std::slice::from_raw_parts(ptr, len) })
    }

    fn program_data() -> Result<PathBuf, TpmError> {
        let mut path: PWSTR = std::ptr::null_mut();
        let hr = unsafe {
            SHGetKnownFolderPath(&FOLDERID_ProgramData, 0, std::ptr::null_mut(), &mut path)
        };
        let found = (hr == 0).then(|| wide_string(path));
        unsafe { CoTaskMemFree(path.cast()) };
        found
            .filter(|p| !p.is_empty())
            .map(PathBuf::from)
            .ok_or_else(|| TpmError::fatal(format!("no ProgramData folder ({hr:#x})")))
    }

    pub fn anchors_dir() -> Result<PathBuf, TpmError> {
        Ok(program_data()?.join(ANCHORS_VENDOR_DIR).join(ANCHORS_DIR))
    }

    pub fn record_path(sid: &str, app_id: &str) -> Result<PathBuf, TpmError> {
        Ok(anchors_dir()?.join(record_name(sid, app_id)?))
    }

    fn sid_string(sid: *mut core::ffi::c_void) -> Result<String, TpmError> {
        let mut text: PWSTR = std::ptr::null_mut();
        if unsafe { ConvertSidToStringSidW(sid, &mut text) } == 0 {
            return Err(TpmError::fatal("ConvertSidToStringSid failed"));
        }
        let out = wide_string(text);
        unsafe { LocalFree(text.cast()) };
        Ok(out)
    }

    pub fn elevated() -> bool {
        let mut token: HANDLE = std::ptr::null_mut();
        if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
            return false;
        }
        let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
        let mut len = 0u32;
        let ok = unsafe {
            GetTokenInformation(
                token,
                TokenElevation,
                (&mut elevation as *mut TOKEN_ELEVATION).cast(),
                std::mem::size_of::<TOKEN_ELEVATION>() as u32,
                &mut len,
            )
        };
        unsafe { CloseHandle(token) };
        ok != 0 && elevation.TokenIsElevated != 0
    }

    pub fn current_sid() -> Result<String, TpmError> {
        let mut token: HANDLE = std::ptr::null_mut();
        if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
            return Err(TpmError::fatal("OpenProcessToken failed"));
        }
        let mut len = 0u32;
        unsafe { GetTokenInformation(token, TokenUser, std::ptr::null_mut(), 0, &mut len) };
        let mut buf = vec![0u64; (len as usize).div_ceil(8).max(1)];
        let ok = unsafe {
            GetTokenInformation(token, TokenUser, buf.as_mut_ptr().cast(), len, &mut len)
        };
        unsafe { CloseHandle(token) };
        if ok == 0 {
            return Err(TpmError::fatal("GetTokenInformation(TokenUser) failed"));
        }
        let user = buf.as_ptr().cast::<TOKEN_USER>();
        sid_string(unsafe { (*user).User.Sid })
    }

    fn session_text(session: u32, class: i32) -> Result<String, TpmError> {
        let mut buf: PWSTR = std::ptr::null_mut();
        let mut bytes = 0u32;
        let ok = unsafe {
            WTSQuerySessionInformationW(
                WTS_CURRENT_SERVER_HANDLE,
                session,
                class,
                &mut buf,
                &mut bytes,
            )
        };
        if ok == 0 {
            return Err(TpmError::fatal("WTSQuerySessionInformation failed"));
        }
        let out = wide_string(buf);
        unsafe { WTSFreeMemory(buf.cast()) };
        Ok(out)
    }

    pub fn session_user_sid() -> Result<String, TpmError> {
        let mut session = 0u32;
        if unsafe { ProcessIdToSessionId(GetCurrentProcessId(), &mut session) } == 0 {
            return Err(TpmError::fatal("ProcessIdToSessionId failed"));
        }
        let user = session_text(session, WTSUserName)?;
        let domain = session_text(session, WTSDomainName)?;
        if user.is_empty() {
            return Err(TpmError::fatal("no user is logged on to this session"));
        }
        let account: Vec<u16> = format!("{domain}\\{user}")
            .encode_utf16()
            .chain(std::iter::once(0))
            .collect();
        let mut sid_len = 0u32;
        let mut domain_len = 0u32;
        let mut kind = 0i32;
        unsafe {
            LookupAccountNameW(
                std::ptr::null(),
                account.as_ptr(),
                std::ptr::null_mut(),
                &mut sid_len,
                std::ptr::null_mut(),
                &mut domain_len,
                &mut kind,
            )
        };
        let mut sid = vec![0u64; (sid_len as usize).div_ceil(8).max(1)];
        let mut found_domain = vec![0u16; domain_len.max(1) as usize];
        let ok = unsafe {
            LookupAccountNameW(
                std::ptr::null(),
                account.as_ptr(),
                sid.as_mut_ptr().cast(),
                &mut sid_len,
                found_domain.as_mut_ptr(),
                &mut domain_len,
                &mut kind,
            )
        };
        if ok == 0 {
            return Err(TpmError::fatal(format!(
                "no account {domain}\\{user} for this session"
            )));
        }
        sid_string(sid.as_mut_ptr().cast())
    }

    fn icacls(path: &Path, args: &[&str]) -> Result<(), TpmError> {
        let mut dir = vec![0u16; 260];
        let len = unsafe { GetSystemDirectoryW(dir.as_mut_ptr(), dir.len() as u32) } as usize;
        if len == 0 || len >= dir.len() {
            return Err(TpmError::fatal("no system folder"));
        }
        let exe = PathBuf::from(OsString::from_wide(&dir[..len])).join("icacls.exe");
        let status = Command::new(exe)
            .arg(path)
            .args(args)
            .arg("/Q")
            .status()
            .map_err(|e| TpmError::fatal(format!("icacls: {e}")))?;
        if status.success() {
            Ok(())
        } else {
            Err(TpmError::fatal(format!(
                "icacls {} {args:?} failed ({status})",
                path.display()
            )))
        }
    }

    fn lock_down(path: &Path, recursive: bool) -> Result<(), TpmError> {
        refuse_link(path)?;
        std::fs::create_dir_all(path)
            .map_err(|e| TpmError::fatal(format!("{}: {e}", path.display())))?;
        refuse_link(path)?;
        let tree: &[&str] = if recursive { &["/T"] } else { &[] };
        icacls(path, &[&["/setowner", ADMINISTRATORS], tree].concat())?;
        icacls(path, &[&["/reset"], tree].concat())?;
        let administrators = format!("{ADMINISTRATORS}:(OI)(CI)F");
        let system = format!("{SYSTEM}:(OI)(CI)F");
        let users = format!("{USERS}:(OI)(CI)RX");
        icacls(
            path,
            &[
                "/inheritance:r",
                "/grant:r",
                &administrators,
                &system,
                &users,
            ],
        )?;
        refuse_link(path)
    }

    pub fn prepare_anchors_dir() -> Result<PathBuf, TpmError> {
        if !elevated() {
            return Err(TpmError::fatal(
                "the anchor folder needs an elevated process",
            ));
        }
        let vendor = program_data()?.join(ANCHORS_VENDOR_DIR);
        lock_down(&vendor, false)?;
        let anchors = vendor.join(ANCHORS_DIR);
        lock_down(&anchors, true)?;
        refuse_link(&vendor)?;
        Ok(anchors)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn record_names_take_only_a_sid_and_an_app_id() {
        assert_eq!(
            record_name("S-1-5-21-1-2-3-1001", "cash.zafe.Zafe.Testnet").unwrap(),
            "S-1-5-21-1-2-3-1001-cash.zafe.Zafe.Testnet.bin"
        );
        for sid in ["S-1-5-..\\x", "", "S-1-", "S-1-5-21-a", "S-1-5--1"] {
            assert!(record_name(sid, "cash.zafe.Zafe").is_err(), "{sid}");
        }
        for id in ["", "..", "a/b", "a\\b", ".hidden", "a..b", "a b"] {
            assert!(record_name("S-1-5-18", id).is_err(), "{id}");
        }
    }

    #[test]
    fn records_for_an_app_are_listed_by_sid() {
        let dir = std::env::temp_dir().join(format!("zafe-anchors-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        for name in [
            "S-1-5-21-1-1001-cash.zafe.Zafe.bin",
            "S-1-5-21-1-1002-cash.zafe.Zafe.Testnet.bin",
            "junk-cash.zafe.Zafe.bin",
        ] {
            fs::write(dir.join(name), b"x").unwrap();
        }
        let found = records_for(&dir, "cash.zafe.Zafe").unwrap();
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].0, "S-1-5-21-1-1001");
        assert!(records_for(&dir.join("missing"), "cash.zafe.Zafe")
            .unwrap()
            .is_empty());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_record_is_written_fresh_and_never_through_a_link() {
        let dir = std::env::temp_dir().join(format!("zafe-record-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("r.bin");
        write_record(&path, b"one").unwrap();
        write_record(&path, b"two").unwrap();
        assert_eq!(fs::read(&path).unwrap(), b"two");
        #[cfg(unix)]
        {
            let target = dir.join("victim");
            fs::write(&target, b"keep").unwrap();
            let link = dir.join("link.bin");
            std::os::unix::fs::symlink(&target, &link).unwrap();
            assert!(write_record(&link, b"evil").is_err());
            assert_eq!(fs::read(&target).unwrap(), b"keep");
        }
        fs::remove_dir_all(dir).unwrap();
    }
}
