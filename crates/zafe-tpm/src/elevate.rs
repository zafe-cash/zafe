use std::{ffi::OsStr, path::Path};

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

#[cfg(target_os = "linux")]
pub fn run(program: &Path, args: &[&OsStr]) -> Result<Elevated, String> {
    const PKEXEC_DISMISSED: i32 = 126;
    const PKEXEC_NOT_AUTHORIZED: i32 = 127;
    let status = std::process::Command::new("pkexec")
        .arg(program)
        .args(args)
        .status()
        .map_err(|e| format!("pkexec: {e}"))?;
    match status.code() {
        Some(PKEXEC_DISMISSED | PKEXEC_NOT_AUTHORIZED) => Ok(Elevated::Declined),
        Some(code) => Ok(Elevated::Exited(code)),
        None => Err("pkexec was stopped by a signal".into()),
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
pub fn run(_program: &Path, _args: &[&OsStr]) -> Result<Elevated, String> {
    Err("no elevated step on this platform".into())
}

#[cfg(test)]
mod tests {
    use super::quote_windows_arg;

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
