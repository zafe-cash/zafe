use std::{
    ffi::OsStr,
    path::{Path, PathBuf},
};

pub const UPDATE_HELPER: &str = "zafe-install-update.exe";

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Elevated {
    Finished,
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
const HELPER_WAIT_MS: u32 = 5 * 60 * 1000;

#[cfg(windows)]
pub fn run(program: &Path, args: &[&OsStr]) -> Result<Elevated, String> {
    use std::os::windows::ffi::OsStrExt;

    use windows_sys::Win32::{
        Foundation::{CloseHandle, GetLastError, ERROR_CANCELLED, WAIT_OBJECT_0},
        System::Threading::{GetExitCodeProcess, WaitForSingleObject},
        UI::{
            Shell::{
                ShellExecuteExW, SEE_MASK_NOASYNC, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW,
            },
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
        fMask: SEE_MASK_NOASYNC | SEE_MASK_NOCLOSEPROCESS,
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
    if info.hProcess.is_null() {
        return Err("the elevated program gave no process to wait for".into());
    }
    let mut code = u32::MAX;
    let ended = unsafe { WaitForSingleObject(info.hProcess, HELPER_WAIT_MS) } == WAIT_OBJECT_0
        && unsafe { GetExitCodeProcess(info.hProcess, &mut code) } != 0;
    unsafe { CloseHandle(info.hProcess) };
    match (ended, code) {
        (true, 0) => Ok(Elevated::Finished),
        (true, code) => Err(format!("the elevated program stopped ({code})")),
        (false, _) => Err("the elevated program didn't finish in time".into()),
    }
}

#[cfg(not(windows))]
pub fn run(_program: &Path, _args: &[&OsStr]) -> Result<Elevated, String> {
    Err("no elevated start on this platform".into())
}

#[cfg(windows)]
pub fn trusted_helper() -> Result<PathBuf, String> {
    let dir = crate::trust::install_dir().map_err(|e| e.to_string())?;
    let helper = dir.join(UPDATE_HELPER);
    crate::trust::refuse_link(&helper).map_err(|e| e.to_string())?;
    if helper.is_file() {
        Ok(helper)
    } else {
        Err(format!("{} is not installed", helper.display()))
    }
}

#[cfg(not(windows))]
pub fn trusted_helper() -> Result<PathBuf, String> {
    Err("updates install through a helper only on Windows".into())
}

#[cfg(test)]
mod tests {
    use super::quote_windows_arg;

    #[test]
    fn windows_arguments_survive_command_line_parsing() {
        assert_eq!(quote_windows_arg("install-update"), "install-update");
        assert_eq!(
            quote_windows_arg(r"C:\Users\A B\AppData\Local\Zafe\cash.zafe.Zafe"),
            r#""C:\Users\A B\AppData\Local\Zafe\cash.zafe.Zafe""#
        );
        assert_eq!(quote_windows_arg(r"C:\a b\"), r#""C:\a b\\""#);
        assert_eq!(quote_windows_arg(r#"a"b"#), r#""a\"b""#);
        assert_eq!(quote_windows_arg(""), r#""""#);
    }
}
