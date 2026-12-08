use std::{
    fs,
    path::{Path, PathBuf},
    process::ExitCode,
    time::Instant,
};

use zafe_tpm::{
    command::{self, PT_FAMILY_INDICATOR},
    durable,
    error::{RC_AUTH_FAIL, RC_BAD_AUTH, RC_HANDLE},
    nv::{self, OWNER_FIRST, OWNER_LAST},
    transport::{open_transport, Exchanges, Recording, Tpm},
    AnchorError, AnchorRecord, Class, Counter, TpmCounter, TpmError, TpmSecret, WrappedSecret,
    ANCHORED_KEY_FILE, ANCHOR_FILE,
};

const SMOKE_APP_ID: &str = "cash.zafe.Zafe.TpmSmoke";

#[derive(Default)]
struct Smoke {
    failures: usize,
    exchanges: Exchanges,
}

impl Smoke {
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

    fn tpm(&self) -> Result<Tpm, TpmError> {
        Ok(Tpm::with_transport(Box::new(Recording::new(
            open_transport()?,
            self.exchanges.clone(),
        ))))
    }

    fn counter(&self, record: AnchorRecord) -> TpmCounter {
        let exchanges = self.exchanges.clone();
        TpmCounter::with_opener(
            record,
            Box::new(move || {
                Ok(Tpm::with_transport(Box::new(Recording::new(
                    open_transport()?,
                    exchanges.clone(),
                ))))
            }),
        )
    }

    fn save_vectors(&self, dir: &Path, mode: &str) {
        let exchanges = self.exchanges.lock().unwrap_or_else(|e| e.into_inner());
        let text: String = exchanges
            .iter()
            .map(|(code, cmd, rsp)| format!("cc={code:#05x} cmd={} rsp={}\n", hex(cmd), hex(rsp)))
            .collect();
        let path = dir.join(format!("vectors-{mode}.txt"));
        match fs::create_dir_all(dir).and_then(|()| fs::write(&path, text)) {
            Ok(()) => self.note(format!(
                "saved {} TPM exchanges to {}",
                exchanges.len(),
                path.display()
            )),
            Err(e) => println!("     could not save vectors to {}: {e}", path.display()),
        }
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

fn free_index(tpm: &mut Tpm) -> Result<u32, TpmError> {
    let taken = tpm.handles(OWNER_FIRST, OWNER_LAST)?;
    Ok((OWNER_FIRST..=OWNER_LAST)
        .rev()
        .find(|h| !taken.contains(h) && !taken.contains(&(h - 1)))
        .expect("a free owner index"))
}

fn session(smoke: &mut Smoke) -> Result<(), TpmError> {
    let mut tpm = smoke.tpm()?;
    let started = Instant::now();
    let right = tpm.session_selftest(b"zafe", false);
    smoke.check(
        right.as_ref().is_ok_and(|d| d.len() == 32),
        format!(
            "HMAC session on a null-hierarchy key: {:?} ({:?})",
            right.as_ref().map(|d| hex(d)),
            started.elapsed()
        ),
    );
    let wrong = tpm.session_selftest(b"zafe", true);
    smoke.check(
        matches!(&wrong, Err(e) if (e.is_rc(RC_AUTH_FAIL) || e.is_rc(RC_BAD_AUTH)) && e.class == Class::Fatal),
        format!("the same session with a wrong Name is refused: {wrong:?}"),
    );
    Ok(())
}

fn probe(smoke: &mut Smoke) -> Result<(), TpmError> {
    let started = Instant::now();
    let mut tpm = smoke.tpm()?;
    smoke.check(true, format!("TPM context open ({:?})", started.elapsed()));
    for (property, value) in tpm.properties(PT_FAMILY_INDICATOR, 16)? {
        let shown = match property {
            0x100 | 0x105..=0x10A => format!("{value:#010x} {:?}", ascii(value)),
            _ => format!("{value:#010x}"),
        };
        smoke.note(format!("property {property:#05x} = {shown}"));
    }
    let owned = tpm.handles(OWNER_FIRST, OWNER_LAST)?;
    smoke.note(format!(
        "owner-range NV indices: {}",
        owned
            .iter()
            .map(|h| format!("{h:#010x}"))
            .collect::<Vec<_>>()
            .join(" ")
    ));
    for index in &owned {
        let public = nv::read_public(&mut tpm, *index);
        smoke.check(
            public.is_ok(),
            format!(
                "NV_ReadPublic({index:#010x}): our Name matches the TPM's: {:?}",
                public.map(|p| format!("attributes {:#010x}, size {}", p.attributes, p.data_size))
            ),
        );
    }
    let free = free_index(&mut tpm)?;
    let raw = tpm.raw(&command::nv_read_public(free))?;
    smoke.note(format!(
        "NV_ReadPublic({free:#010x}, missing) response {}",
        hex(&raw)
    ));
    session(smoke)
}

fn define(dir: &Path, smoke: &mut Smoke) -> Result<(), TpmError> {
    let started = Instant::now();
    let mut tpm = smoke.tpm()?;
    let record = nv::install_in(&mut tpm, dir, &mut |line| println!("     {line}"))?;
    smoke.check(
        record.is_bound(),
        format!(
            "defined counter {:#010x} and install id {:#010x} ({:?})",
            record.counter,
            record.install_id_index,
            started.elapsed()
        ),
    );
    smoke.note(format!(
        "counter value {}",
        nv::read_counter(&mut tpm, record.counter)?
    ));
    Ok(())
}

fn undefine(dir: &Path, smoke: &mut Smoke) -> Result<(), TpmError> {
    let mut tpm = smoke.tpm()?;
    match nv::uninstall_in(&mut tpm, dir) {
        Ok(None) => smoke.check(true, format!("no {} in {}", ANCHOR_FILE, dir.display())),
        Ok(Some((counter, install_id))) => {
            smoke.check(true, format!("install id: {install_id:?}"));
            smoke.check(true, format!("counter: {counter:?}"));
        }
        Err(e) => {
            smoke.note(
                "if anchor.bin is unreadable, use: undefine-handles <dir> <counter> <install id>",
            );
            return Err(e);
        }
    }
    Ok(())
}

fn parse_handle(text: &str) -> Option<u32> {
    u32::from_str_radix(text.trim_start_matches("0x"), 16).ok()
}

fn undefine_handles(counter: u32, install_id: u32, smoke: &mut Smoke) -> Result<(), TpmError> {
    let mut tpm = smoke.tpm()?;
    let (counter, install_id) = nv::uninstall_handles(&mut tpm, counter, install_id)?;
    smoke.check(true, format!("install id: {install_id:?}"));
    smoke.check(true, format!("counter: {counter:?}"));
    Ok(())
}

fn exercise_durable(dir: &Path, smoke: &mut Smoke) {
    let path = dir.join("durable-smoke.bin");
    let result = durable::write(&path, b"one")
        .and_then(|()| durable::write(&path, b"two"))
        .and_then(|()| fs::read(&path));
    smoke.check(
        matches!(&result, Ok(bytes) if bytes == b"two"),
        format!("durable write, rename and flush: {result:?}"),
    );
    smoke.check(
        !durable::temp_path(&path).exists(),
        "no temp file left behind",
    );
    let _ = durable::remove(&path);
}

fn exercise_counter(dir: &Path, smoke: &mut Smoke) -> Result<(), TpmError> {
    let Some(record) = AnchorRecord::load(&dir.join(ANCHOR_FILE))? else {
        smoke.note(format!(
            "no {} in {}: counter not defined yet, skipping the live counter",
            ANCHOR_FILE,
            dir.display()
        ));
        return Ok(());
    };
    smoke.check(
        record.is_bound(),
        "anchor.bin's counter is bound into its install id",
    );
    let counter = smoke.counter(record.clone());
    let id = counter.install_id();
    smoke.check(
        matches!(&id, Ok(id) if *id == record.install_id),
        format!("install id matches anchor.bin ({})", class_of(&id)),
    );
    let before = counter.read();
    smoke.check(before.is_ok(), format!("read counter: {before:?}"));
    let started = Instant::now();
    let incremented = counter.increment();
    let took = started.elapsed();
    let after = counter.read();
    smoke.check(
        incremented.is_ok() && matches!((&before, &after), (Ok(b), Ok(a)) if *a == b + 1),
        format!("increment then read back: {before:?} -> {after:?} (increment {took:?})"),
    );
    let mut edited = record;
    edited.counter = edited.counter.wrapping_add(1);
    let swapped = smoke.counter(edited).read();
    smoke.check(
        class_of(&swapped) == "gone",
        format!("anchor.bin pointing at another counter: {swapped:?}"),
    );
    Ok(())
}

fn exercise_missing(smoke: &mut Smoke) -> Result<(), TpmError> {
    let mut tpm = smoke.tpm()?;
    let free = free_index(&mut tpm)?;
    let record = AnchorRecord {
        counter: free,
        install_id_index: free - 1,
        install_id: nv::new_install_id(free, &mut rand::rngs::OsRng),
    };
    let counter = smoke.counter(record);
    let read = counter.read();
    smoke.check(
        class_of(&read) == "gone",
        format!("read with missing indices near {free:#010x}: {read:?}"),
    );
    let increment = counter.increment();
    smoke.check(
        class_of(&increment) == "gone",
        format!("increment with missing indices: {}", class_of(&increment)),
    );
    let raw = tpm.raw(&command::nv_read_public(free))?;
    smoke.check(
        command::response_code(&raw)
            .is_some_and(|rc| zafe_tpm::error::Rc::decode(rc).base() == RC_HANDLE),
        format!("raw NV_ReadPublic response {}", hex(&raw)),
    );
    Ok(())
}

fn exercise_secret(dir: &Path, smoke: &mut Smoke) -> Result<(), TpmError> {
    let path = dir.join("smoke").join(ANCHORED_KEY_FILE);
    TpmSecret::delete(&path)?;
    TpmSecret::delete_key(SMOKE_APP_ID)?;
    let started = Instant::now();
    let (_, created) = TpmSecret::create(&path, SMOKE_APP_ID)?;
    smoke.check(
        true,
        format!("created wrapped secret ({:?})", started.elapsed()),
    );
    #[cfg(windows)]
    if let Some(facts) = zafe_tpm::pcp::facts(&zafe_tpm::wrap::key_name(SMOKE_APP_ID))? {
        smoke.check(
            facts.export_policy == 0,
            format!("PCP export policy {}", facts.export_policy),
        );
        smoke.check(
            matches!(facts.no_da_protection, Ok(1)),
            format!("PCP no-DA protection: {:?}", facts.no_da_protection),
        );
    }
    let loaded = TpmSecret::load(&path)?;
    let started = Instant::now();
    let unwrapped = loaded.unwrap_secret();
    let took = started.elapsed();
    smoke.check(
        matches!(&unwrapped, Ok(s) if **s == *created),
        format!(
            "unwrap from file matches ({}, {took:?})",
            class_of(&unwrapped)
        ),
    );
    smoke.check(
        TpmSecret::create(&path, SMOKE_APP_ID).is_err(),
        "create refuses an existing key file",
    );
    let bytes = fs::read(&path).map_err(|e| TpmError::fatal(e.to_string()))?;
    fs::remove_file(&path).map_err(|e| TpmError::fatal(e.to_string()))?;
    let reuse = TpmSecret::create(&path, SMOKE_APP_ID);
    smoke.check(
        reuse.is_err() && !path.exists(),
        format!(
            "create refuses to reuse an existing key: {:?}",
            reuse.err().map(|e| e.to_string())
        ),
    );
    fs::write(&path, &bytes).map_err(|e| TpmError::fatal(e.to_string()))?;
    TpmSecret::delete(&path)?;
    smoke.check(!path.exists(), "deleted key and key file");
    fs::write(&path, &bytes).map_err(|e| TpmError::fatal(e.to_string()))?;
    let orphan = TpmSecret::load(&path)?.unwrap_secret();
    smoke.check(
        class_of(&orphan) == "gone",
        format!("unwrap after the key was deleted: {orphan:?}"),
    );
    fs::remove_file(&path).map_err(|e| TpmError::fatal(e.to_string()))?;
    let _ = fs::remove_dir(path.parent().expect("a parent"));
    Ok(())
}

type Step = fn(&Path, &mut Smoke) -> Result<(), TpmError>;

fn exercise(dir: &Path, smoke: &mut Smoke) {
    if let Err(e) = fs::create_dir_all(dir) {
        smoke.check(false, format!("create {}: {e}", dir.display()));
        return;
    }
    exercise_durable(dir, smoke);
    let steps: [(&str, Step); 4] = [
        ("HMAC session", |_, s| session(s)),
        ("counter", exercise_counter),
        ("missing index", |_, s| exercise_missing(s)),
        ("wrapped secret", exercise_secret),
    ];
    for (name, step) in steps {
        if let Err(e) = step(dir, smoke) {
            smoke.check(false, format!("{name}: {e}"));
        }
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut smoke = Smoke::default();
    let arg = |i: usize| args.get(i).map(String::as_str);
    let dir = arg(1).map(PathBuf::from);
    let outcome = match (arg(0), &dir) {
        (Some("probe"), _) => probe(&mut smoke),
        #[cfg(windows)]
        (Some("whoami"), _) => {
            let me = zafe_tpm::anchors::current_sid();
            let session = zafe_tpm::anchors::session_user_sid();
            smoke.check(me.is_ok(), format!("this process: {me:?}"));
            smoke.check(session.is_ok(), format!("this session's user: {session:?}"));
            let path = me.and_then(|sid| zafe_tpm::anchors::record_path(&sid, SMOKE_APP_ID));
            smoke.check(path.is_ok(), format!("anchor record: {path:?}"));
            Ok(())
        }
        #[cfg(windows)]
        (Some("trusted"), Some(dir)) => {
            let found = zafe_tpm::anchors::trusted_folder(dir);
            println!("trusted {}: {found:?}", dir.display());
            Ok(())
        }
        (Some("vm"), _) => {
            let machine = zafe_tpm::machine::detect();
            machine.raw.iter().for_each(|line| smoke.note(line));
            machine.reasons.iter().for_each(|line| smoke.note(line));
            println!("verdict: {}", machine.verdict);
            Ok(())
        }
        (Some("define"), Some(dir)) => define(dir, &mut smoke),
        (Some("undefine"), Some(dir)) => undefine(dir, &mut smoke),
        (Some("undefine-handles"), Some(_)) => {
            match (arg(2).and_then(parse_handle), arg(3).and_then(parse_handle)) {
                (Some(counter), Some(id)) => undefine_handles(counter, id, &mut smoke),
                _ => Err(TpmError::fatal("expected two hex handles")),
            }
        }
        (Some("exercise"), Some(dir)) => {
            exercise(dir, &mut smoke);
            Ok(())
        }
        _ => {
            eprintln!(
                "usage: tpm_smoke probe | vm | whoami | define <dir> | undefine <dir> | \
                 undefine-handles <dir> <counter> <install id> | exercise <dir>"
            );
            return ExitCode::from(2);
        }
    };
    if let Err(e) = outcome {
        smoke.check(false, e.to_string());
    }
    if let (Some(mode), Some(dir)) = (arg(0), &dir) {
        smoke.save_vectors(dir, mode);
    }
    println!(
        "{}",
        if smoke.failures == 0 {
            "PASS".to_string()
        } else {
            format!("{} FAILED", smoke.failures)
        }
    );
    if smoke.failures == 0 {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}
