use std::{collections::BTreeMap, process::ExitCode};

use zafe_tpm::TpmError;

#[cfg(windows)]
const USAGE: &str = "usage: zafe-tpm-setup define|undefine --app-id <app id> [--sid <user SID>]\n       zafe-tpm-setup undefine-all --app-id <app id>\n       zafe-tpm-setup install-update --source <setup.exe> --sha256 <hex>";
#[cfg(not(windows))]
const USAGE: &str = "usage: zafe-tpm-setup define|undefine --dir <state dir>";

const ALLOWED: [&str; 5] = ["--dir", "--app-id", "--sid", "--source", "--sha256"];

fn parse(args: &[String]) -> Option<(&str, BTreeMap<&str, &str>)> {
    let (mode, rest) = args.split_first()?;
    if rest.len() % 2 != 0 {
        return None;
    }
    let mut flags = BTreeMap::new();
    for pair in rest.chunks(2) {
        let (flag, value) = (pair[0].as_str(), pair[1].as_str());
        if !ALLOWED.contains(&flag) || value.is_empty() || flags.insert(flag, value).is_some() {
            return None;
        }
    }
    Some((mode.as_str(), flags))
}

fn print_removed(removed: Option<impl std::fmt::Debug>, what: &str) {
    match removed {
        None => println!("no {what}"),
        Some(removed) => println!("removed: {removed:?}"),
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
        return Err(TpmError::fatal(
            "run through pkexec or sudo: root without a calling user writes nothing",
        ));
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

#[cfg(not(windows))]
fn run(mode: &str, flags: &BTreeMap<&str, &str>) -> Result<(), TpmError> {
    use std::path::PathBuf;

    use zafe_tpm::{nv, transport::Tpm, ANCHOR_FILE};

    let dir = PathBuf::from(flags.get("--dir").ok_or_else(|| TpmError::fatal(USAGE))?);
    let mut tpm = Tpm::open()?;
    #[cfg(target_os = "linux")]
    drop_to_caller()?;
    zafe_tpm::anchors::refuse_link(&dir)?;
    match mode {
        "define" => {
            let record = nv::install_in(&mut tpm, &dir, &mut |line| println!("{line}"))?;
            println!(
                "defined counter {:#010x} and install id {:#010x}",
                record.counter, record.install_id_index
            );
            Ok(())
        }
        "undefine" => {
            print_removed(nv::uninstall_in(&mut tpm, &dir)?, ANCHOR_FILE);
            Ok(())
        }
        _ => Err(TpmError::fatal(USAGE)),
    }
}

#[cfg(windows)]
fn run(mode: &str, flags: &BTreeMap<&str, &str>) -> Result<(), TpmError> {
    use zafe_tpm::{anchors, nv, transport::Tpm, TpmSecret};

    if flags.contains_key("--dir") {
        return Err(TpmError::fatal(USAGE));
    }
    let app_id = *flags
        .get("--app-id")
        .ok_or_else(|| TpmError::fatal(USAGE))?;
    if !anchors::elevated() {
        return Err(TpmError::fatal("run elevated (as administrator)"));
    }
    let sid = match flags.get("--sid") {
        Some(sid) => sid.to_string(),
        None => anchors::session_user_sid()?,
    };
    let me = anchors::current_sid()?;
    let forget_key = |sid: &str| {
        if sid == me {
            match TpmSecret::delete_key(app_id) {
                Ok(()) => println!("deleted this user's wrapping key"),
                Err(e) => println!("could not delete this user's wrapping key: {e}"),
            }
        }
    };
    let mut tpm = Tpm::open()?;
    match mode {
        "define" => {
            let dir = anchors::records_dir()?;
            if !dir.exists() {
                std::fs::create_dir(&dir)
                    .map_err(|e| TpmError::fatal(format!("{}: {e}", dir.display())))?;
            }
            anchors::trusted_folder(&dir)?;
            let path = dir.join(anchors::record_name(&sid, app_id)?);
            let record = nv::install_record(&mut tpm, &path, &mut |line| println!("{line}"))?;
            println!(
                "defined counter {:#010x} and install id {:#010x} for {sid}",
                record.counter, record.install_id_index
            );
            Ok(())
        }
        "undefine" => {
            let path = anchors::record_path(&sid, app_id)?;
            print_removed(nv::uninstall_record(&mut tpm, &path)?, "anchor record");
            forget_key(&sid);
            Ok(())
        }
        "undefine-all" => {
            let dir = anchors::records_dir()?;
            if dir.exists() {
                anchors::trusted_folder(&dir)?;
            }
            let records = anchors::records_for(&dir, app_id)
                .map_err(|e| TpmError::fatal(format!("{}: {e}", dir.display())))?;
            for (sid, path) in records {
                println!("{sid}:");
                print_removed(nv::uninstall_record(&mut tpm, &path)?, "anchor record");
                forget_key(&sid);
            }
            Ok(())
        }
        _ => Err(TpmError::fatal(USAGE)),
    }
}

#[cfg(windows)]
fn update(mode: &str, flags: &BTreeMap<&str, &str>) -> Result<(), TpmError> {
    use std::path::Path;

    use zafe_tpm::update::{self, flags_exactly, parse_sha256};

    if mode == update::INSTALL_UPDATE {
        let values = flags_exactly(flags, &["--source", "--sha256"])?;
        update::install_update(Path::new(values[0]), &parse_sha256(values[1])?)
    } else {
        let values = flags_exactly(flags, &["--dir", "--sha256"])?;
        update::run_update(Path::new(values[0]), &parse_sha256(values[1])?)
    }
}

#[cfg(not(windows))]
fn update(_mode: &str, _flags: &BTreeMap<&str, &str>) -> Result<(), TpmError> {
    Err(TpmError::fatal(
        "updates through this helper are for Windows",
    ))
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some((mode, flags)) = parse(&args) else {
        eprintln!("{USAGE}");
        return ExitCode::from(2);
    };
    let result = match mode {
        zafe_tpm::update::INSTALL_UPDATE | zafe_tpm::update::RUN_UPDATE => update(mode, &flags),
        _ if flags.contains_key("--source") || flags.contains_key("--sha256") => {
            Err(TpmError::fatal(USAGE))
        }
        _ => run(mode, &flags),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{mode} failed: {e}");
            ExitCode::FAILURE
        }
    }
}
