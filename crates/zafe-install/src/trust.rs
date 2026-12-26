use std::{fs, io, path::Path};

use crate::error::InstallError;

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

pub fn refuse_link(path: &Path) -> Result<(), InstallError> {
    match fs::symlink_metadata(path) {
        Ok(meta) if is_link(&meta) => Err(InstallError::new(format!(
            "{} is a link or reparse point",
            path.display()
        ))),
        Ok(_) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(InstallError::new(format!("{}: {e}", path.display()))),
    }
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
    current_sid, elevated, install_dir, program_files, session_user_sid, trusted_folder,
    windows_folders,
};

#[cfg(windows)]
mod windows {
    use std::path::{Path, PathBuf};

    use windows_sys::{
        core::{GUID, PWSTR},
        Win32::{
            Foundation::{CloseHandle, LocalFree, HANDLE},
            Security::{
                Authorization::{ConvertSidToStringSidW, GetNamedSecurityInfoW, SE_FILE_OBJECT},
                GetAce, GetTokenInformation, LookupAccountNameW, TokenElevation, TokenUser,
                ACCESS_ALLOWED_ACE, ACE_HEADER, ACL, DACL_SECURITY_INFORMATION, INHERIT_ONLY_ACE,
                OWNER_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR, PSID, TOKEN_ELEVATION,
                TOKEN_QUERY, TOKEN_USER,
            },
            System::SystemInformation::GetSystemWindowsDirectoryW,
            System::{
                Com::CoTaskMemFree,
                RemoteDesktop::{
                    ProcessIdToSessionId, WTSDomainName, WTSFreeMemory,
                    WTSQuerySessionInformationW, WTSUserName, WTS_CURRENT_SERVER_HANDLE,
                },
                Threading::{GetCurrentProcess, GetCurrentProcessId, OpenProcessToken},
            },
            UI::Shell::{
                FOLDERID_ProgramData, FOLDERID_ProgramFiles, FOLDERID_ProgramFilesCommon,
                FOLDERID_ProgramFilesCommonX86, FOLDERID_ProgramFilesX86, FOLDERID_Public,
                SHGetKnownFolderPath,
            },
        },
    };

    use super::refuse_link;
    use crate::{
        error::InstallError,
        update::{drive_of, WindowsFolders},
    };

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

    fn known_folder(id: &GUID) -> Result<PathBuf, InstallError> {
        let mut path: PWSTR = std::ptr::null_mut();
        let hr = unsafe { SHGetKnownFolderPath(id, 0, std::ptr::null_mut(), &mut path) };
        let found = (hr == 0).then(|| wide_string(path));
        unsafe { CoTaskMemFree(path.cast()) };
        found
            .filter(|p| !p.is_empty())
            .map(PathBuf::from)
            .ok_or_else(|| InstallError::new(format!("Windows names no such folder ({hr:#x})")))
    }

    pub fn program_files() -> Result<PathBuf, InstallError> {
        known_folder(&FOLDERID_ProgramFiles)
    }

    fn windows_folder() -> Result<PathBuf, InstallError> {
        let mut path = [0u16; 261];
        let len = unsafe { GetSystemWindowsDirectoryW(path.as_mut_ptr(), 260) };
        match len {
            1..=260 => Ok(PathBuf::from(wide_string(path.as_ptr()))),
            _ => Err(InstallError::new("no Windows folder")),
        }
    }

    pub fn windows_folders() -> Result<WindowsFolders, InstallError> {
        let windows = windows_folder()?;
        std::env::set_var("SystemRoot", &windows);
        std::env::set_var("SystemDrive", drive_of(&windows));
        Ok(WindowsFolders {
            program_files: program_files()?,
            program_files_x86: known_folder(&FOLDERID_ProgramFilesX86)?,
            common_files: known_folder(&FOLDERID_ProgramFilesCommon)?,
            common_files_x86: known_folder(&FOLDERID_ProgramFilesCommonX86)?,
            program_data: known_folder(&FOLDERID_ProgramData)?,
            public: known_folder(&FOLDERID_Public)?,
            windows,
        })
    }

    fn under(dir: &Path, root: &Path) -> bool {
        let lower = |p: &Path| p.to_string_lossy().to_lowercase();
        let root = lower(root);
        let root = root.trim_end_matches('\\');
        lower(dir).starts_with(&format!("{root}\\"))
    }

    fn sid_string(sid: PSID) -> Result<String, InstallError> {
        let mut text: PWSTR = std::ptr::null_mut();
        if unsafe { ConvertSidToStringSidW(sid, &mut text) } == 0 {
            return Err(InstallError::new("ConvertSidToStringSid failed"));
        }
        let out = wide_string(text);
        unsafe { LocalFree(text.cast()) };
        Ok(out)
    }

    pub fn trusted_folder(dir: &Path) -> Result<(), InstallError> {
        let refuse = |why: String| Err(InstallError::new(format!("{}: {why}", dir.display())));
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

    pub fn install_dir() -> Result<PathBuf, InstallError> {
        let exe = std::env::current_exe()
            .map_err(|e| InstallError::new(format!("this program's path: {e}")))?;
        let dir = exe
            .parent()
            .ok_or_else(|| InstallError::new("this program has no folder"))?
            .to_path_buf();
        if !under(&dir, &program_files()?) {
            return Err(InstallError::new(format!(
                "{} is not under Program Files: install Zafe for all users",
                dir.display()
            )));
        }
        trusted_folder(&dir)?;
        Ok(dir)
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

    pub fn current_sid() -> Result<String, InstallError> {
        let mut token: HANDLE = std::ptr::null_mut();
        if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
            return Err(InstallError::new("OpenProcessToken failed"));
        }
        let mut len = 0u32;
        unsafe { GetTokenInformation(token, TokenUser, std::ptr::null_mut(), 0, &mut len) };
        let mut buf = vec![0u64; (len as usize).div_ceil(8).max(1)];
        let ok = unsafe {
            GetTokenInformation(token, TokenUser, buf.as_mut_ptr().cast(), len, &mut len)
        };
        unsafe { CloseHandle(token) };
        if ok == 0 {
            return Err(InstallError::new("GetTokenInformation(TokenUser) failed"));
        }
        let user = buf.as_ptr().cast::<TOKEN_USER>();
        sid_string(unsafe { (*user).User.Sid })
    }

    fn session_text(session: u32, class: i32) -> Result<String, InstallError> {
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
            return Err(InstallError::new("WTSQuerySessionInformation failed"));
        }
        let out = wide_string(buf);
        unsafe { WTSFreeMemory(buf.cast()) };
        Ok(out)
    }

    pub fn session_user_sid() -> Result<String, InstallError> {
        let mut session = 0u32;
        if unsafe { ProcessIdToSessionId(GetCurrentProcessId(), &mut session) } == 0 {
            return Err(InstallError::new("ProcessIdToSessionId failed"));
        }
        let user = session_text(session, WTSUserName)?;
        let domain = session_text(session, WTSDomainName)?;
        if user.is_empty() {
            return Err(InstallError::new("no user is logged on to this session"));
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
            return Err(InstallError::new(format!(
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
}
