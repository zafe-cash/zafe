use std::{
    path::{Path, PathBuf},
    process::ExitCode,
};

use zafe_tpm::{nv, transport::Tpm, TpmError, ANCHOR_FILE};

const USAGE: &str = "usage: zafe-tpm-setup define|undefine --dir <state dir>";

fn parse(args: &[String]) -> Option<(&str, PathBuf)> {
    match args {
        [mode, flag, dir] if flag == "--dir" && !dir.is_empty() => {
            Some((mode.as_str(), PathBuf::from(dir)))
        }
        _ => None,
    }
}

fn checked_dir(dir: &Path) -> Result<(), TpmError> {
    match std::fs::symlink_metadata(dir) {
        Ok(meta) if meta.is_dir() => Ok(()),
        Ok(_) => Err(TpmError::fatal(format!(
            "{} is not a plain directory",
            dir.display()
        ))),
        Err(e) => Err(TpmError::fatal(format!("{}: {e}", dir.display()))),
    }
}

#[cfg(target_os = "linux")]
fn drop_to_caller() -> Result<(), TpmError> {
    let caller = |name: &str| {
        std::env::var(name)
            .ok()
            .and_then(|v| v.parse::<libc::uid_t>().ok())
    };
    if unsafe { libc::geteuid() } != 0 {
        return Ok(());
    }
    let Some(uid) = caller("PKEXEC_UID").or_else(|| caller("SUDO_UID")) else {
        return Ok(());
    };
    let pw = unsafe { libc::getpwuid(uid) };
    if pw.is_null() {
        return Err(TpmError::fatal(format!("no user with id {uid}")));
    }
    let gid = unsafe { (*pw).pw_gid };
    let dropped = unsafe {
        libc::setgroups(0, std::ptr::null()) == 0
            && libc::setresgid(gid, gid, gid) == 0
            && libc::setresuid(uid, uid, uid) == 0
    };
    if dropped && unsafe { libc::geteuid() } == uid {
        Ok(())
    } else {
        Err(TpmError::fatal("could not drop to the calling user"))
    }
}

#[cfg(not(target_os = "linux"))]
fn drop_to_caller() -> Result<(), TpmError> {
    Ok(())
}

fn run(mode: &str, dir: &Path) -> Result<(), TpmError> {
    let mut tpm = Tpm::open()?;
    drop_to_caller()?;
    match mode {
        "define" => {
            std::fs::create_dir_all(dir)
                .map_err(|e| TpmError::fatal(format!("{}: {e}", dir.display())))?;
            checked_dir(dir)?;
            let record = nv::install_in(&mut tpm, dir, &mut |line| println!("{line}"))?;
            println!(
                "defined counter {:#010x} and install id {:#010x}",
                record.counter, record.install_id_index
            );
            Ok(())
        }
        "undefine" => {
            checked_dir(dir)?;
            match nv::uninstall_in(&mut tpm, dir)? {
                None => println!("no {ANCHOR_FILE} in {}", dir.display()),
                Some((counter, install_id)) => {
                    println!("counter: {counter:?}");
                    println!("install id: {install_id:?}");
                }
            }
            Ok(())
        }
        _ => unreachable!("checked by parse"),
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some((mode, dir)) = parse(&args).filter(|(m, _)| matches!(*m, "define" | "undefine"))
    else {
        eprintln!("{USAGE}");
        return ExitCode::from(2);
    };
    match run(mode, &dir) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{mode} failed: {e}");
            ExitCode::FAILURE
        }
    }
}
