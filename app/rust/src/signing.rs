use std::{
    collections::BTreeSet,
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex, MutexGuard, OnceLock,
    },
};

use zafe_core::{
    anchor::{OsSleepClock, SleepClock},
    anchored_store::AnchoredStore,
    nonce_store::{FileNonceStore, FilePoolStore, NonceKey},
    session_store::SessionStore,
    signing_store::{self, Nonces, Pool, Selection},
    state_dir,
};
use zafe_tpm::{
    elevate::{self, Elevated},
    machine::{self, Machine, Verdict},
};

pub const PHONE: bool = cfg!(any(target_os = "android", target_os = "ios"));

static ARMED: AtomicBool = AtomicBool::new(false);
static SHOWN: AtomicBool = AtomicBool::new(false);
static ASSUME_PHYSICAL: AtomicBool = AtomicBool::new(false);
static MACHINE: OnceLock<Machine> = OnceLock::new();
static MEMORY: OnceLock<Arc<SessionStore>> = OnceLock::new();

struct Config {
    root: PathBuf,
    app_id: String,
}

#[derive(Clone)]
enum Choice {
    Anchored(Arc<AnchoredStore>),
    Memory(String),
}

struct Signing {
    config: Option<Config>,
    choice: Option<Choice>,
    cleaned: BTreeSet<PathBuf>,
}

static SIGNING: Mutex<Signing> = Mutex::new(Signing {
    config: None,
    choice: None,
    cleaned: BTreeSet::new(),
});

fn signing() -> MutexGuard<'static, Signing> {
    SIGNING.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn memory_if_made() -> Option<&'static Arc<SessionStore>> {
    MEMORY.get()
}

fn memory() -> &'static Arc<SessionStore> {
    MEMORY.get_or_init(SessionStore::on_this_computer)
}

pub fn set_armed(armed: bool) {
    ARMED.store(armed, Ordering::SeqCst);
}

pub fn set_shown(shown: bool) {
    SHOWN.store(shown, Ordering::SeqCst);
}

fn memory_publishes() -> bool {
    ARMED.load(Ordering::SeqCst) && SHOWN.load(Ordering::SeqCst)
}

pub fn assume_physical_machine_in_debug_builds() {
    if cfg!(debug_assertions) {
        ASSUME_PHYSICAL.store(true, Ordering::SeqCst);
    }
}

pub fn machine() -> Machine {
    if cfg!(debug_assertions) && ASSUME_PHYSICAL.load(Ordering::SeqCst) {
        return Machine {
            verdict: Verdict::Physical,
            reasons: vec!["assumed physical by a debug test".into()],
            raw: Vec::new(),
        };
    }
    MACHINE.get_or_init(machine::detect).clone()
}

pub fn configure(root: PathBuf, app_id: String) {
    let mut s = signing();
    if s.config
        .as_ref()
        .is_some_and(|c| c.root == root && c.app_id == app_id)
    {
        return;
    }
    s.config = Some(Config { root, app_id });
    s.choice = None;
}

const NOT_SET_UP: &str = "signing is not set up on this computer (init_signing was not called)";
const GONE: &str = "the TPM counter or its key is gone";

fn chosen(s: &mut Signing) -> Result<Choice, String> {
    let config = s.config.as_ref().ok_or(NOT_SET_UP)?;
    if matches!(&s.choice, Some(Choice::Anchored(store)) if store.gone()) {
        s.choice = Some(Choice::Memory(GONE.into()));
    }
    if let Some(choice) = &s.choice {
        return Ok(choice.clone());
    }
    let record = match elevate::record_path(&config.root, &config.app_id) {
        Ok(record) => record,
        Err(reason) if matches!(machine().verdict, Verdict::Physical) => {
            let choice = Choice::Memory(format!("no trusted anchor folder: {reason}"));
            s.choice = Some(choice.clone());
            return Ok(choice);
        }
        Err(reason) => return Err(reason),
    };
    let choice = match signing_store::select(&machine(), || {
        signing_store::open_anchor(&record, &config.root, &config.app_id)
    }) {
        Selection::Anchored(store) => Choice::Anchored(store),
        Selection::Memory(reason) => Choice::Memory(reason),
        Selection::Retry(reason) => return Err(format!("{reason} (trying again)")),
        Selection::Refused(reason) => return Err(reason),
    };
    s.choice = Some(choice.clone());
    Ok(choice)
}

pub fn stores(state_dir: &str, seeds: &[u8], vault_id: [u8; 16]) -> Result<(Nonces, Pool), String> {
    let dir = PathBuf::from(state_dir);
    let key = || NonceKey::derive(seeds, &vault_id);
    let replies = FileNonceStore::new(dir.join(state_dir::NONCES), key());
    let votes = FilePoolStore::new(dir.join(state_dir::POOL), key());
    if PHONE {
        return Ok((Nonces::File(replies), Pool::File(votes)));
    }
    let choice = {
        let mut s = signing();
        let choice = chosen(&mut s)?;
        if !s.cleaned.contains(&dir) {
            signing_store::clear_stale_files(&dir)
                .map_err(|e| format!("old nonce files in {}: {e}", dir.display()))?;
            s.cleaned.insert(dir);
        }
        choice
    };
    Ok(match choice {
        Choice::Anchored(store) => {
            let (nonces, pool) = store.scope(vault_id, seeds, replies, votes);
            (Nonces::Anchored(nonces), Pool::Anchored(pool))
        }
        Choice::Memory(_) => {
            let (nonces, pool) = memory().scope(vault_id, seeds, replies, votes);
            (
                Nonces::Session(nonces),
                Pool::Session(pool, memory_publishes()),
            )
        }
    })
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Phone,
    Tpm,
    Memory,
    Unavailable,
}

pub struct State {
    pub kind: Kind,
    pub reasons: Vec<String>,
    pub one_tap: bool,
    pub fail_closed: bool,
    pub machine: Option<Machine>,
}

fn unavailable(reasons: Vec<String>, machine: Option<Machine>) -> State {
    State {
        kind: Kind::Unavailable,
        reasons,
        one_tap: false,
        fail_closed: true,
        machine,
    }
}

pub fn state() -> State {
    if PHONE {
        return State {
            kind: Kind::Phone,
            reasons: Vec::new(),
            one_tap: true,
            fail_closed: false,
            machine: None,
        };
    }
    let machine = Some(self::machine());
    let choice = match chosen(&mut signing()) {
        Ok(choice) => choice,
        Err(reason) => return unavailable(vec![reason], machine),
    };
    match choice {
        Choice::Anchored(store) => match store.status() {
            Ok(status) => State {
                kind: Kind::Tpm,
                reasons: status
                    .lost_vaults
                    .iter()
                    .map(|v| format!("vault {} lost its nonces", hex::encode(v)))
                    .collect(),
                one_tap: true,
                fail_closed: status.fail_closed,
                machine,
            },
            Err(_) if store.gone() => state(),
            Err(e) => State {
                kind: Kind::Tpm,
                reasons: vec![e.to_string()],
                one_tap: false,
                fail_closed: true,
                machine,
            },
        },
        Choice::Memory(reason) => {
            if OsSleepClock.slept_nanos().is_none() {
                return unavailable(vec![reason, "this OS gives no sleep clock".into()], machine);
            }
            let mut reasons = vec![reason];
            if !ARMED.load(Ordering::SeqCst) {
                reasons.push("the sleep hooks are not running: no one-tap pool".into());
            }
            State {
                kind: Kind::Memory,
                reasons,
                one_tap: memory_publishes(),
                fail_closed: true,
                machine,
            }
        }
    }
}

pub enum Secured {
    Done(State),
    Declined(State),
}

pub fn secure_this_computer() -> Result<Secured, String> {
    if PHONE {
        return Err("phones keep their nonces in app storage".into());
    }
    let (root, app_id) = {
        let s = signing();
        let c = s.config.as_ref().ok_or(NOT_SET_UP)?;
        (c.root.clone(), c.app_id.clone())
    };
    let machine = machine();
    if machine.verdict != Verdict::Physical {
        return Err(format!(
            "this computer is or may be a virtual machine: {}",
            machine.reasons.join("; ")
        ));
    }
    if elevate::record_path(&root, &app_id)?.exists() {
        reselect();
        return Ok(Secured::Done(state()));
    }
    let helper = elevate::trusted_helper(&app_id)?;
    std::fs::create_dir_all(&root).map_err(|e| format!("{}: {e}", root.display()))?;
    let args = elevate::define_args(&app_id, &root)?;
    let args: Vec<&std::ffi::OsStr> = args.iter().map(|a| a.as_os_str()).collect();
    match elevate::run(&helper, &args)? {
        Elevated::Declined => Ok(Secured::Declined(state())),
        Elevated::Exited(0) => {
            reselect();
            Ok(Secured::Done(state()))
        }
        Elevated::Exited(code) => Err(format!("the setup step failed (exit code {code})")),
    }
}

fn reselect() {
    signing().choice = None;
}

pub fn wipe() {
    SHOWN.store(false, Ordering::SeqCst);
    if let Some(store) = memory_if_made() {
        store.wipe();
    }
}

pub fn wake() {
    if let Some(store) = memory_if_made() {
        store.unseal_after_wake();
    }
}
