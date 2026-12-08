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
    signing_store::{self, AnchorOpen, Nonces, Pool},
    state_dir,
};
use zafe_tpm::elevate::{self, Elevated};

pub const PHONE: bool = cfg!(any(target_os = "android", target_os = "ios"));
pub const SETUP_HELPER: &str = if cfg!(windows) {
    "zafe-tpm-setup.exe"
} else {
    "zafe-tpm-setup"
};

static ARMED: AtomicBool = AtomicBool::new(false);
static SHOWN: AtomicBool = AtomicBool::new(true);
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
const NOT_SECURED: &str = "this computer is not secured with its TPM";

fn chosen(s: &mut Signing) -> Result<Choice, String> {
    let config = s.config.as_ref().ok_or(NOT_SET_UP)?;
    if matches!(&s.choice, Some(Choice::Anchored(store)) if store.gone()) {
        s.choice = Some(Choice::Memory(GONE.into()));
    }
    let choice = match s.choice.take() {
        Some(choice) => choice,
        None => match signing_store::open_anchor(&config.root, &config.app_id) {
            AnchorOpen::Ready(store) => Choice::Anchored(store),
            AnchorOpen::NotSecured => Choice::Memory(NOT_SECURED.into()),
            AnchorOpen::Unusable(reason) => Choice::Memory(reason),
        },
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
}

pub fn state() -> State {
    if PHONE {
        return State {
            kind: Kind::Phone,
            reasons: Vec::new(),
            one_tap: true,
            fail_closed: false,
        };
    }
    let choice = match chosen(&mut signing()) {
        Ok(choice) => choice,
        Err(reason) => {
            return State {
                kind: Kind::Unavailable,
                reasons: vec![reason],
                one_tap: false,
                fail_closed: true,
            }
        }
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
            },
            Err(_) if store.gone() => state(),
            Err(e) => State {
                kind: Kind::Tpm,
                reasons: vec![e.to_string()],
                one_tap: false,
                fail_closed: true,
            },
        },
        Choice::Memory(reason) => {
            if OsSleepClock.slept_nanos().is_none() {
                return State {
                    kind: Kind::Unavailable,
                    reasons: vec![reason, "this OS gives no sleep clock".into()],
                    one_tap: false,
                    fail_closed: true,
                };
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
            }
        }
    }
}

pub fn helper_path() -> Result<PathBuf, String> {
    let exe = std::env::current_exe().map_err(|e| format!("this app's path: {e}"))?;
    let helper = exe
        .parent()
        .map(|dir| dir.join(SETUP_HELPER))
        .ok_or("this app has no folder")?;
    if helper.is_file() {
        Ok(helper)
    } else {
        Err(format!("{} is not installed", helper.display()))
    }
}

fn root() -> Result<PathBuf, String> {
    signing()
        .config
        .as_ref()
        .map(|c| c.root.clone())
        .ok_or_else(|| NOT_SET_UP.into())
}

pub fn secure_this_computer() -> Result<State, String> {
    if PHONE {
        return Err("phones keep their nonces in app storage".into());
    }
    let root = root()?;
    if root.join(state_dir::ANCHOR).exists() {
        reselect();
        return Ok(state());
    }
    let helper = helper_path()?;
    std::fs::create_dir_all(&root).map_err(|e| format!("{}: {e}", root.display()))?;
    let dir = root.as_os_str();
    match elevate::run(&helper, &["define".as_ref(), "--dir".as_ref(), dir])? {
        Elevated::Declined => Err("the administrator prompt was declined".into()),
        Elevated::Exited(0) => {
            reselect();
            Ok(state())
        }
        Elevated::Exited(code) => Err(format!("the setup step failed (exit code {code})")),
    }
}

fn reselect() {
    signing().choice = None;
}

pub fn wipe() {
    if let Some(store) = memory_if_made() {
        store.wipe();
    }
}

pub fn wake() {
    if let Some(store) = memory_if_made() {
        store.unseal_after_wake();
    }
}
