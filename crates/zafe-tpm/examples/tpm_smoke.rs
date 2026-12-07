use std::{
    fs,
    path::{Path, PathBuf},
    process::ExitCode,
    time::Instant,
};

use zafe_tpm::{
    command::{self, PT_FAMILY_INDICATOR},
    durable,
    nv::{self, OWNER_FIRST, OWNER_LAST},
    transport::Tpm,
    AnchorError, AnchorRecord, Counter, TpmCounter, TpmError, TpmSecret, WrappedSecret,
    ANCHORED_KEY_FILE, ANCHOR_FILE,
};

const SMOKE_APP_ID: &str = "cash.zafe.Zafe.TpmSmoke";

struct Report {
    failures: usize,
}

impl Report {
    fn check(&mut self, ok: bool, what: impl AsRef<str>) {
        if ok {
            println!("ok   {}", what.as_ref());
        } else {
            self.failures += 1;
            println!("FAIL {}", what.as_ref());
        }
    }

    fn note(&self, what: impl AsRef<str>) {
        println!("     {}", what.as_ref());
    }
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn ascii(value: u32) -> String {
    value
        .to_be_bytes()
        .iter()
        .map(|b| {
            if b.is_ascii_graphic() {
                *b as char
            } else {
                '.'
            }
        })
        .collect()
}

fn class_of<T>(result: &Result<T, AnchorError>) -> &'static str {
    match result {
        Ok(_) => "ok",
        Err(AnchorError::Transient(_)) => "transient",
        Err(AnchorError::Gone(_)) => "gone",
        Err(AnchorError::Fatal(_)) => "fatal",
    }
}

fn probe(report: &mut Report) -> Result<(), TpmError> {
    let started = Instant::now();
    let mut tpm = Tpm::open()?;
    report.check(true, format!("TPM context open ({:?})", started.elapsed()));
    let raw = tpm.raw(&command::get_capability(
        command::CAP_TPM_PROPERTIES,
        command::PT_MANUFACTURER,
        1,
    ))?;
    report.note(format!("manufacturer response {}", hex(&raw)));
    for (property, value) in tpm.properties(PT_FAMILY_INDICATOR, 16)? {
        let shown = match property {
            0x100 | 0x105..=0x10A => format!("{value:#010x} {:?}", ascii(value)),
            _ => format!("{value:#010x}"),
        };
        report.note(format!("property {property:#05x} = {shown}"));
    }
    let owned = tpm.handles(OWNER_FIRST, OWNER_LAST)?;
    report.note(format!(
        "owner-range NV indices: {}",
        owned
            .iter()
            .map(|h| format!("{h:#010x}"))
            .collect::<Vec<_>>()
            .join(" ")
    ));
    let free = free_index(&mut tpm)?;
    let raw = tpm.raw(&command::nv_read_public(free))?;
    report.note(format!(
        "NV_ReadPublic({free:#010x}, missing) response {}",
        hex(&raw)
    ));
    let raw = tpm.raw(&command::nv_increment(free))?;
    report.note(format!(
        "NV_Increment({free:#010x}, missing) response {}",
        hex(&raw)
    ));
    Ok(())
}

fn free_index(tpm: &mut Tpm) -> Result<u32, TpmError> {
    let taken = tpm.handles(OWNER_FIRST, OWNER_LAST)?;
    Ok((OWNER_FIRST..=OWNER_LAST)
        .rev()
        .find(|h| !taken.contains(h))
        .expect("a free owner index"))
}

fn define(dir: &Path, report: &mut Report) -> Result<(), TpmError> {
    let started = Instant::now();
    let record = nv::install_in(dir)?;
    report.check(
        true,
        format!(
            "defined counter {:#010x} and install id {:#010x} ({:?})",
            record.counter,
            record.install_id_index,
            started.elapsed()
        ),
    );
    report.note(format!("wrote {}", dir.join(ANCHOR_FILE).display()));
    let mut tpm = Tpm::open()?;
    report.note(format!(
        "counter value {}",
        nv::read_counter(&mut tpm, record.counter)?
    ));
    Ok(())
}

fn undefine(dir: &Path, report: &mut Report) -> Result<(), TpmError> {
    match nv::uninstall_in(dir)? {
        None => report.check(true, format!("no {} in {}", ANCHOR_FILE, dir.display())),
        Some((counter, install_id)) => {
            report.check(true, format!("counter: {counter:?}"));
            report.check(true, format!("install id: {install_id:?}"));
        }
    }
    Ok(())
}

fn exercise_durable(dir: &Path, report: &mut Report) {
    let path = dir.join("durable-smoke.bin");
    let result = durable::write(&path, b"one")
        .and_then(|()| durable::write(&path, b"two"))
        .and_then(|()| fs::read(&path));
    report.check(
        matches!(&result, Ok(bytes) if bytes == b"two"),
        format!("durable write with write-through rename: {result:?}"),
    );
    report.check(
        !path.with_extension("tmp").exists(),
        "no temp file left behind",
    );
    let _ = durable::remove(&path);
}

fn exercise_counter(dir: &Path, report: &mut Report) -> Result<(), TpmError> {
    let Some(record) = AnchorRecord::load(&dir.join(ANCHOR_FILE))? else {
        report.note(format!(
            "no {} in {}: counter not defined yet, skipping the live counter",
            ANCHOR_FILE,
            dir.display()
        ));
        return Ok(());
    };
    let counter = TpmCounter::new(record.clone());
    let id = counter.install_id();
    report.check(
        matches!(&id, Ok(id) if *id == record.install_id),
        format!("install id matches anchor.bin ({})", class_of(&id)),
    );
    let before = counter.read();
    report.check(before.is_ok(), format!("read counter: {before:?}"));
    let started = Instant::now();
    let incremented = counter.increment();
    let took = started.elapsed();
    let after = counter.read();
    report.check(
        incremented.is_ok() && matches!((&before, &after), (Ok(b), Ok(a)) if *a == b + 1),
        format!("increment then read back: {before:?} -> {after:?} (increment {took:?})"),
    );
    Ok(())
}

fn exercise_missing(report: &mut Report) -> Result<(), TpmError> {
    let mut tpm = Tpm::open()?;
    let free = free_index(&mut tpm)?;
    let record = AnchorRecord {
        counter: free,
        install_id_index: free - 1,
        install_id: [0; 32],
    };
    let counter = TpmCounter::new(record);
    let read = counter.read();
    report.check(
        class_of(&read) == "gone",
        format!("read of missing index {free:#010x}: {read:?}"),
    );
    let increment = counter.increment();
    report.check(
        class_of(&increment) == "gone",
        format!("increment of missing index: {}", class_of(&increment)),
    );
    let id = counter.install_id();
    report.check(
        class_of(&id) == "gone",
        format!("install id of missing index: {}", class_of(&id)),
    );
    let raw = tpm.raw(&command::nv_increment(free))?;
    report.note(format!("raw NV_Increment response {}", hex(&raw)));
    Ok(())
}

fn exercise_secret(dir: &Path, report: &mut Report) -> Result<(), TpmError> {
    let path = dir.join("smoke").join(ANCHORED_KEY_FILE);
    TpmSecret::delete(&path)?;
    let started = Instant::now();
    let (_, created) = TpmSecret::create(&path, SMOKE_APP_ID)?;
    report.check(
        true,
        format!("created wrapped secret ({:?})", started.elapsed()),
    );
    #[cfg(windows)]
    report.note(format!(
        "PCP export policy: {:?}",
        zafe_tpm::pcp::export_policy(&zafe_tpm::wrap::key_name(SMOKE_APP_ID))?
    ));
    let loaded = TpmSecret::load(&path)?;
    let started = Instant::now();
    let unwrapped = loaded.unwrap_secret();
    let took = started.elapsed();
    report.check(
        matches!(&unwrapped, Ok(s) if **s == *created),
        format!(
            "unwrap from file matches ({}, {took:?})",
            class_of(&unwrapped)
        ),
    );
    let again = TpmSecret::create(&path, SMOKE_APP_ID);
    report.check(again.is_err(), "create refuses an existing key file");
    let bytes = fs::read(&path).map_err(|e| TpmError::fatal(e.to_string()))?;
    TpmSecret::delete(&path)?;
    report.check(!path.exists(), "deleted key and key file");
    fs::write(&path, &bytes).map_err(|e| TpmError::fatal(e.to_string()))?;
    let orphan = TpmSecret::load(&path)?.unwrap_secret();
    report.check(
        class_of(&orphan) == "gone",
        format!("unwrap after the key was deleted: {orphan:?}"),
    );
    fs::remove_file(&path).map_err(|e| TpmError::fatal(e.to_string()))?;
    let _ = fs::remove_dir(path.parent().expect("a parent"));
    Ok(())
}

fn exercise(dir: &Path, report: &mut Report) {
    if let Err(e) = fs::create_dir_all(dir) {
        report.check(false, format!("create {}: {e}", dir.display()));
        return;
    }
    exercise_durable(dir, report);
    for (name, result) in [
        ("counter", exercise_counter(dir, report)),
        ("missing index", exercise_missing(report)),
        ("wrapped secret", exercise_secret(dir, report)),
    ] {
        if let Err(e) = result {
            report.check(false, format!("{name}: {e}"));
        }
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut report = Report { failures: 0 };
    let dir = |i: usize| args.get(i).map(PathBuf::from);
    let outcome = match (args.first().map(String::as_str), dir(1)) {
        (Some("probe"), _) => probe(&mut report),
        (Some("define"), Some(dir)) => define(&dir, &mut report),
        (Some("undefine"), Some(dir)) => undefine(&dir, &mut report),
        (Some("exercise"), Some(dir)) => {
            exercise(&dir, &mut report);
            Ok(())
        }
        _ => {
            eprintln!("usage: tpm_smoke probe | define <dir> | undefine <dir> | exercise <dir>");
            return ExitCode::from(2);
        }
    };
    if let Err(e) = outcome {
        report.check(false, e.to_string());
    }
    println!(
        "{}",
        if report.failures == 0 {
            "PASS".to_string()
        } else {
            format!("{} FAILED", report.failures)
        }
    );
    if report.failures == 0 {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}
