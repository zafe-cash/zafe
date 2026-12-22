use std::{collections::BTreeMap, process::ExitCode};

use zafe_install::InstallError;

const USAGE: &str = "usage: zafe-install-update install-update --source <setup.exe> --feed <latest.json> --signature <latest.json.sig>";

const ALLOWED: [&str; 3] = ["--source", "--feed", "--signature"];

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

#[cfg(windows)]
fn run(mode: &str, flags: &BTreeMap<&str, &str>) -> Result<(), InstallError> {
    use zafe_install::update::{self, flags_exactly};

    match mode {
        update::INSTALL_UPDATE => {
            let values = flags_exactly(flags, &ALLOWED)?;
            update::install_update(values[0], values[1], values[2])
        }
        update::RUN_UPDATE => {
            flags_exactly(flags, &[])?;
            update::run_update()
        }
        _ => Err(InstallError::new(USAGE)),
    }
}

#[cfg(not(windows))]
fn run(_mode: &str, _flags: &BTreeMap<&str, &str>) -> Result<(), InstallError> {
    Err(InstallError::new(
        "updates install through this helper only on Windows",
    ))
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some((mode, flags)) = parse(&args) else {
        eprintln!("{USAGE}");
        return ExitCode::from(2);
    };
    match run(mode, &flags) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{mode} failed: {e}");
            ExitCode::FAILURE
        }
    }
}
