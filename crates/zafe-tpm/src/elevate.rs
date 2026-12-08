use std::{
    ffi::{OsStr, OsString},
    path::{Path, PathBuf},
};

pub const SETUP_HELPER: &str = if cfg!(windows) {
    "zafe-tpm-setup.exe"
} else {
    "zafe-tpm-setup"
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Elevated {
    Exited(i32),
    Declined,
}

pub fn quote_windows_arg(arg: &str) -> String {
    if !arg.is_empty() && !arg.contains([' ', '\t', '"']) {
        return arg.to_string();
    }
    let mut out = String::from('"');
    let mut slashes = 0;
    for c in arg.chars() {
        match c {
            '\\' => slashes += 1,
            '"' => {
                out.extend(std::iter::repeat_n('\\', slashes * 2 + 1));
                out.push('"');
                slashes = 0;
            }
            _ => {
                out.extend(std::iter::repeat_n('\\', slashes));
                out.push(c);
                slashes = 0;
            }
        }
    }
    out.extend(std::iter::repeat_n('\\', slashes * 2));
    out.push('"');
    out
}

#[cfg(windows)]
pub fn run(program: &Path, args: &[&OsStr]) -> Result<Elevated, String> {
    use std::os::windows::ffi::OsStrExt;

    use windows_sys::Win32::{
        Foundation::{CloseHandle, GetLastError, ERROR_CANCELLED},
        System::Threading::{GetExitCodeProcess, WaitForSingleObject, INFINITE},
        UI::{
            Shell::{
                ShellExecuteExW, SEE_MASK_NOASYNC, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW,
            },
            WindowsAndMessaging::SW_HIDE,
        },
    };

    fn wide(s: &OsStr) -> Vec<u16> {
        s.encode_wide().chain(std::iter::once(0)).collect()
    }

    let params = args
        .iter()
        .map(|a| quote_windows_arg(&a.to_string_lossy()))
        .collect::<Vec<_>>()
        .join(" ");
    let verb = wide(OsStr::new("runas"));
    let file = wide(program.as_os_str());
    let params = wide(OsStr::new(&params));
    let mut info = SHELLEXECUTEINFOW {
        cbSize: std::mem::size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC,
        lpVerb: verb.as_ptr(),
        lpFile: file.as_ptr(),
        lpParameters: params.as_ptr(),
        nShow: SW_HIDE,
        ..Default::default()
    };
    if unsafe { ShellExecuteExW(&mut info) } == 0 {
        let error = unsafe { GetLastError() };
        return if error == ERROR_CANCELLED {
            Ok(Elevated::Declined)
        } else {
            Err(format!("ShellExecuteEx failed ({error})"))
        };
    }
    if info.hProcess.is_null() {
        return Err("the elevated step did not start a process".into());
    }
    unsafe { WaitForSingleObject(info.hProcess, INFINITE) };
    let mut code = 0u32;
    let ok = unsafe { GetExitCodeProcess(info.hProcess, &mut code) };
    unsafe { CloseHandle(info.hProcess) };
    if ok == 0 {
        return Err("could not read the elevated step's exit code".into());
    }
    Ok(Elevated::Exited(code as i32))
}

#[cfg(windows)]
pub fn start(program: &Path, args: &[&OsStr]) -> Result<Elevated, String> {
    use std::os::windows::ffi::OsStrExt;

    use windows_sys::Win32::{
        Foundation::{GetLastError, ERROR_CANCELLED},
        UI::{
            Shell::{ShellExecuteExW, SEE_MASK_NOASYNC, SHELLEXECUTEINFOW},
            WindowsAndMessaging::SW_SHOWNORMAL,
        },
    };

    fn wide(s: &OsStr) -> Vec<u16> {
        s.encode_wide().chain(std::iter::once(0)).collect()
    }

    let params = args
        .iter()
        .map(|a| quote_windows_arg(&a.to_string_lossy()))
        .collect::<Vec<_>>()
        .join(" ");
    let verb = wide(OsStr::new("runas"));
    let file = wide(program.as_os_str());
    let params = wide(OsStr::new(&params));
    let info = &mut SHELLEXECUTEINFOW {
        cbSize: std::mem::size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_NOASYNC,
        lpVerb: verb.as_ptr(),
        lpFile: file.as_ptr(),
        lpParameters: params.as_ptr(),
        nShow: SW_SHOWNORMAL,
        ..Default::default()
    };
    if unsafe { ShellExecuteExW(info) } == 0 {
        let error = unsafe { GetLastError() };
        return if error == ERROR_CANCELLED {
            Ok(Elevated::Declined)
        } else {
            Err(format!("ShellExecuteEx failed ({error})"))
        };
    }
    Ok(Elevated::Exited(0))
}

#[cfg(not(windows))]
pub fn start(_program: &Path, _args: &[&OsStr]) -> Result<Elevated, String> {
    Err("no elevated start on this platform".into())
}

#[cfg(target_os = "linux")]
pub fn run(program: &Path, args: &[&OsStr]) -> Result<Elevated, String> {
    const PKEXEC_DISMISSED: i32 = 126;
    const PKEXEC_NOT_AUTHORIZED: i32 = 127;
    let status = std::process::Command::new("/usr/bin/pkexec")
        .arg(program)
        .args(args)
        .status()
        .map_err(|e| format!("pkexec: {e}"))?;
    match status.code() {
        Some(PKEXEC_DISMISSED) => Ok(Elevated::Declined),
        Some(PKEXEC_NOT_AUTHORIZED) => {
            Err("pkexec refused: not authorized, or no authentication agent".into())
        }
        Some(code) => Ok(Elevated::Exited(code)),
        None => Err("pkexec was stopped by a signal".into()),
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
pub fn run(_program: &Path, _args: &[&OsStr]) -> Result<Elevated, String> {
    Err("no elevated step on this platform".into())
}

pub fn not_user_writable(dir: &Path) -> Result<(), String> {
    let probe = dir.join(format!(".zafe-write-probe-{}", std::process::id()));
    match std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&probe)
    {
        Ok(_) => {
            let _ = std::fs::remove_file(&probe);
            Err(format!(
                "{} is writable by this user, so its helper can't be trusted elevated",
                dir.display()
            ))
        }
        Err(_) => Ok(()),
    }
}

#[cfg(windows)]
pub fn record_path(_root: &Path, app_id: &str) -> Result<PathBuf, String> {
    let sid = crate::anchors::current_sid().map_err(|e| e.to_string())?;
    crate::anchors::record_path(&sid, app_id).map_err(|e| e.to_string())
}

#[cfg(not(windows))]
pub fn record_path(root: &Path, _app_id: &str) -> Result<PathBuf, String> {
    Ok(root.join(crate::ANCHOR_FILE))
}

#[cfg(windows)]
pub fn define_args(app_id: &str, _root: &Path) -> Result<Vec<OsString>, String> {
    let sid = crate::anchors::current_sid().map_err(|e| e.to_string())?;
    Ok(vec![
        "define".into(),
        "--app-id".into(),
        app_id.into(),
        "--sid".into(),
        sid.into(),
    ])
}

#[cfg(not(windows))]
pub fn define_args(_app_id: &str, root: &Path) -> Result<Vec<OsString>, String> {
    Ok(vec![
        "define".into(),
        "--dir".into(),
        root.as_os_str().into(),
    ])
}

#[cfg(windows)]
pub fn trusted_helper(_app_id: &str) -> Result<PathBuf, String> {
    let dir = crate::anchors::install_dir().map_err(|e| e.to_string())?;
    let helper = dir.join(SETUP_HELPER);
    crate::anchors::refuse_link(&helper).map_err(|e| e.to_string())?;
    if helper.is_file() {
        Ok(helper)
    } else {
        Err(format!("{} is not installed", helper.display()))
    }
}

pub fn linux_package(app_id: &str) -> Option<&'static str> {
    match app_id {
        "cash.zafe.Zafe" => Some("zafe"),
        "cash.zafe.Zafe.Testnet" => Some("zafe-testnet"),
        "cash.zafe.Zafe.Regtest" => Some("zafe-regtest"),
        _ => None,
    }
}

#[cfg(target_os = "linux")]
fn root_owned(path: &Path) -> Result<(), String> {
    use std::os::unix::fs::MetadataExt;
    let meta = std::fs::symlink_metadata(path).map_err(|e| format!("{}: {e}", path.display()))?;
    if meta.file_type().is_symlink() || meta.uid() != 0 || meta.mode() & 0o022 != 0 {
        return Err(format!(
            "{} is not owned by root or is writable by others",
            path.display()
        ));
    }
    Ok(())
}

#[cfg(target_os = "linux")]
pub fn trusted_helper(app_id: &str) -> Result<PathBuf, String> {
    if std::env::var_os("APPIMAGE").is_some() {
        return Err("an AppImage has no elevated step: it keeps signing nonces in memory".into());
    }
    let package = linux_package(app_id).ok_or("no package for this app id")?;
    let dir = Path::new("/usr/lib").join(package);
    let helper = dir.join(SETUP_HELPER);
    root_owned(&dir)?;
    root_owned(&helper)?;
    not_user_writable(&dir)?;
    Ok(helper)
}

#[cfg(not(any(windows, target_os = "linux")))]
pub fn trusted_helper(_app_id: &str) -> Result<PathBuf, String> {
    Err("this computer has no TPM step".into())
}

#[cfg(test)]
mod tests {
    use super::quote_windows_arg;

    #[test]
    fn a_folder_this_user_can_write_is_never_trusted() {
        let dir = std::env::temp_dir();
        assert!(super::not_user_writable(&dir).is_err());
        assert!(super::trusted_helper("cash.zafe.Zafe.Unknown").is_err());
        assert_eq!(
            super::linux_package("cash.zafe.Zafe.Testnet"),
            Some("zafe-testnet")
        );
    }

    #[test]
    fn windows_arguments_survive_command_line_parsing() {
        assert_eq!(quote_windows_arg("define"), "define");
        assert_eq!(
            quote_windows_arg(r"C:\Users\A B\AppData\Local\Zafe\cash.zafe.Zafe"),
            r#""C:\Users\A B\AppData\Local\Zafe\cash.zafe.Zafe""#
        );
        assert_eq!(quote_windows_arg(r"C:\a b\"), r#""C:\a b\\""#);
        assert_eq!(quote_windows_arg(r#"a"b"#), r#""a\"b""#);
        assert_eq!(quote_windows_arg(""), r#""""#);
    }
}
