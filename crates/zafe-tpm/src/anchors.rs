use std::{
    fs, io,
    path::{Path, PathBuf},
};

use crate::error::TpmError;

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

pub const TRUSTED_OWNERS: [&str; 3] = [
    "S-1-5-32-544",
    "S-1-5-18",
    "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464",
];
pub const BROAD: [&str; 4] = ["S-1-5-32-545", "S-1-5-11", "S-1-1-0", "S-1-5-4"];
pub const OWNER_RIGHTS: &str = "S-1-3-4";
pub const WRITE_RIGHTS: u32 =
    0x2 | 0x4 | 0x10 | 0x40 | 0x100 | 0x1_0000 | 0x4_0000 | 0x8_0000 | 0x1000_0000 | 0x4000_0000;

pub fn untrusted_writer(who: &str, mask: u32, current_user: &str, owner: &str) -> bool {
    let personal = (who == current_user || who == owner) && !TRUSTED_OWNERS.contains(&who);
    mask & WRITE_RIGHTS != 0 && (BROAD.contains(&who) || who == OWNER_RIGHTS || personal)
}

#[cfg(windows)]
pub use windows::{
    current_sid, elevated, install_dir, program_files, record_path, records_dir, session_user_sid,
    trusted_folder,
};

#[cfg(windows)]
mod windows {
    use std::path::{Path, PathBuf};

    use windows_sys::{
        core::PWSTR,
        Win32::{
            Foundation::{CloseHandle, LocalFree, HANDLE},
            Security::{
                Authorization::{ConvertSidToStringSidW, GetNamedSecurityInfoW, SE_FILE_OBJECT},
                GetAce, GetTokenInformation, LookupAccountNameW, TokenElevation, TokenUser,
                ACCESS_ALLOWED_ACE, ACE_HEADER, ACL, DACL_SECURITY_INFORMATION, INHERIT_ONLY_ACE,
                OWNER_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR, PSID, TOKEN_ELEVATION,
                TOKEN_QUERY, TOKEN_USER,
            },
            System::{
                Com::CoTaskMemFree,
                RemoteDesktop::{
                    ProcessIdToSessionId, WTSDomainName, WTSFreeMemory,
                    WTSQuerySessionInformationW, WTSUserName, WTS_CURRENT_SERVER_HANDLE,
                },
                Threading::{GetCurrentProcess, GetCurrentProcessId, OpenProcessToken},
            },
            UI::Shell::{FOLDERID_ProgramFiles, SHGetKnownFolderPath},
        },
    };

    use super::{record_name, refuse_link, ANCHORS_DIR};
    use crate::error::TpmError;

    use super::{untrusted_writer, TRUSTED_OWNERS};
    const ACCESS_ALLOWED: u8 = 0;
    const ACCESS_ALLOWED_OTHER: [u8; 3] = [5, 9, 11];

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

    fn wide(path: &Path) -> Vec<u16> {
        use std::os::windows::ffi::OsStrExt;
        path.as_os_str()
            .encode_wide()
            .chain(std::iter::once(0))
            .collect()
    }

    pub fn program_files() -> Result<PathBuf, TpmError> {
        let mut path: PWSTR = std::ptr::null_mut();
        let hr = unsafe {
            SHGetKnownFolderPath(&FOLDERID_ProgramFiles, 0, std::ptr::null_mut(), &mut path)
        };
        let found = (hr == 0).then(|| wide_string(path));
        unsafe { CoTaskMemFree(path.cast()) };
        found
            .filter(|p| !p.is_empty())
            .map(PathBuf::from)
            .ok_or_else(|| TpmError::fatal(format!("no Program Files folder ({hr:#x})")))
    }

    fn under(dir: &Path, root: &Path) -> bool {
        let lower = |p: &Path| p.to_string_lossy().to_lowercase();
        let root = lower(root);
        let root = root.trim_end_matches('\\');
        lower(dir).starts_with(&format!("{root}\\"))
    }

    fn sid_string(sid: PSID) -> Result<String, TpmError> {
        let mut text: PWSTR = std::ptr::null_mut();
        if unsafe { ConvertSidToStringSidW(sid, &mut text) } == 0 {
            return Err(TpmError::fatal("ConvertSidToStringSid failed"));
        }
        let out = wide_string(text);
        unsafe { LocalFree(text.cast()) };
        Ok(out)
    }

    pub fn trusted_folder(dir: &Path) -> Result<(), TpmError> {
        let refuse = |why: String| Err(TpmError::fatal(format!("{}: {why}", dir.display())));
        refuse_link(dir)?;
        if !std::fs::symlink_metadata(dir).is_ok_and(|m| m.is_dir()) {
            return refuse("not a folder".into());
        }
        let name = wide(dir);
        let mut owner: PSID = std::ptr::null_mut();
        let mut dacl: *mut ACL = std::ptr::null_mut();
        let mut sd: PSECURITY_DESCRIPTOR = std::ptr::null_mut();
        let rc = unsafe {
            GetNamedSecurityInfoW(
                name.as_ptr(),
                SE_FILE_OBJECT,
                OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                &mut owner,
                std::ptr::null_mut(),
                &mut dacl,
                std::ptr::null_mut(),
                &mut sd,
            )
        };
        if rc != 0 {
            return refuse(format!("its security could not be read ({rc})"));
        }
        let verdict = (|| -> Result<(), String> {
            let owner = sid_string(owner).map_err(|e| e.to_string())?;
            let current = current_sid().map_err(|e| e.to_string())?;
            if !TRUSTED_OWNERS.contains(&owner.as_str()) {
                return Err(format!("owned by {owner}, not an administrator"));
            }
            if dacl.is_null() {
                return Err("it has no access list".into());
            }
            let count = unsafe { (*dacl).AceCount };
            for index in 0..u32::from(count) {
                let mut ace: *mut core::ffi::c_void = std::ptr::null_mut();
                if unsafe { GetAce(dacl, index, &mut ace) } == 0 {
                    return Err("an access entry could not be read".into());
                }
                let header = unsafe { *(ace as *const ACE_HEADER) };
                if u32::from(header.AceFlags) & INHERIT_ONLY_ACE != 0 {
                    continue;
                }
                if ACCESS_ALLOWED_OTHER.contains(&header.AceType) {
                    return Err("it has conditional or object access entries".into());
                }
                if header.AceType != ACCESS_ALLOWED {
                    continue;
                }
                let allowed = ace as *const ACCESS_ALLOWED_ACE;
                let mask = unsafe { (*allowed).Mask };
                let sid = unsafe { std::ptr::addr_of!((*allowed).SidStart) } as PSID;
                let who = sid_string(sid).map_err(|e| e.to_string())?;
                if untrusted_writer(&who, mask, &current, &owner) {
                    return Err(format!("{who} may write to it (mask {mask:#x})"));
                }
            }
            Ok(())
        })();
        unsafe { LocalFree(sd.cast()) };
        verdict.or_else(refuse)
    }

    pub fn install_dir() -> Result<PathBuf, TpmError> {
        let exe = std::env::current_exe()
            .map_err(|e| TpmError::fatal(format!("this program's path: {e}")))?;
        let dir = exe
            .parent()
            .ok_or_else(|| TpmError::fatal("this program has no folder"))?
            .to_path_buf();
        if !under(&dir, &program_files()?) {
            return Err(TpmError::fatal(format!(
                "{} is not under Program Files: install Zafe for all users",
                dir.display()
            )));
        }
        trusted_folder(&dir)?;
        Ok(dir)
    }

    pub fn records_dir() -> Result<PathBuf, TpmError> {
        Ok(install_dir()?.join(ANCHORS_DIR))
    }

    pub fn record_path(sid: &str, app_id: &str) -> Result<PathBuf, TpmError> {
        let dir = records_dir()?;
        if dir.exists() {
            trusted_folder(&dir)?;
        }
        Ok(dir.join(record_name(sid, app_id)?))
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
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_folder_its_owner_or_this_user_can_write_is_untrusted() {
        let me = "S-1-5-21-1-2-3-1001";
        let admins = "S-1-5-32-544";
        let full = 0x1F_01FF;
        assert!(untrusted_writer(me, full, me, admins));
        assert!(untrusted_writer(me, 0x4_0000, me, admins));
        assert!(untrusted_writer(me, 0x40, me, admins));
        assert!(untrusted_writer(me, 0x4, me, admins));
        assert!(untrusted_writer(
            "S-1-5-21-9-9-9-500",
            full,
            me,
            "S-1-5-21-9-9-9-500"
        ));
        assert!(untrusted_writer(OWNER_RIGHTS, 0x8_0000, me, admins));
        assert!(untrusted_writer("S-1-5-11", 0x2, me, admins));
        assert!(!untrusted_writer(admins, full, me, admins));
        assert!(!untrusted_writer("S-1-5-18", full, "S-1-5-18", "S-1-5-18"));
        assert!(!untrusted_writer(me, 0x12_00A9, me, admins));
        assert!(!untrusted_writer("S-1-5-21-7-7-7-1002", full, me, admins));
    }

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
