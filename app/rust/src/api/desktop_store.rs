use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    XChaCha20Poly1305, XNonce,
};
use rand::RngCore;
use serde::{Deserialize, Serialize};
use subtle::ConstantTimeEq;
use zafe_core::{
    backup::{self, BackupError, KdfParams},
    durable,
};
use zafe_proto::version::{self, Format};
use zeroize::Zeroizing;

use super::error::{ZafeError, ZafeErrorKind};

const SALT_LEN: usize = 16;
const NONCE_LEN: usize = 24;
const HEADER_LEN: usize = 2 + 12 + SALT_LEN + NONCE_LEN;

#[flutter_rust_bridge::frb(ignore)]
#[derive(Serialize, Deserialize, Default)]
struct Entries(BTreeMap<String, String>);

#[flutter_rust_bridge::frb(ignore)]
struct Open {
    path: PathBuf,
    salt: [u8; SALT_LEN],
    params: KdfParams,
    key: Zeroizing<[u8; 32]>,
    entries: Vec<(String, String)>,
}

static STORE: Mutex<Option<Open>> = Mutex::new(None);

fn other(e: impl std::fmt::Display) -> ZafeError {
    ZafeError::new(ZafeErrorKind::Other, e.to_string())
}

fn wrong_password() -> ZafeError {
    ZafeError::new(ZafeErrorKind::WrongPassword, "wrong password")
}

fn locked() -> ZafeError {
    ZafeError::new(ZafeErrorKind::NotReady, "Zafe is locked")
}

fn derive(password: &str, salt: &[u8], p: KdfParams) -> Result<Zeroizing<[u8; 32]>, ZafeError> {
    let params = Params::new(p.m_cost_kib, p.t_cost, p.p_cost, Some(32)).map_err(other)?;
    let mut key = Zeroizing::new([0u8; 32]);
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(password.as_bytes(), salt, key.as_mut())
        .map_err(other)?;
    Ok(key)
}

fn header(salt: &[u8; SALT_LEN], params: KdfParams, nonce: &[u8; NONCE_LEN]) -> Vec<u8> {
    let mut h = Vec::with_capacity(HEADER_LEN);
    h.extend_from_slice(&Format::DesktopSecrets.current().to_le_bytes());
    for v in [params.m_cost_kib, params.t_cost, params.p_cost] {
        h.extend_from_slice(&v.to_le_bytes());
    }
    h.extend_from_slice(salt);
    h.extend_from_slice(nonce);
    h
}

fn seal(open: &Open) -> Result<Vec<u8>, ZafeError> {
    let map: BTreeMap<String, String> = open.entries.iter().cloned().collect();
    let plain = Zeroizing::new(postcard::to_allocvec(&Entries(map)).map_err(other)?);
    let mut nonce = [0u8; NONCE_LEN];
    rand::rngs::OsRng.fill_bytes(&mut nonce);
    let head = header(&open.salt, open.params, &nonce);
    let ciphertext = XChaCha20Poly1305::new(chacha20poly1305::Key::from_slice(open.key.as_ref()))
        .encrypt(
            XNonce::from_slice(&nonce),
            Payload {
                msg: &plain,
                aad: &head,
            },
        )
        .map_err(other)?;
    let mut out = head;
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

fn save(open: &Open) -> Result<(), ZafeError> {
    let bytes = seal(open)?;
    if let Some(dir) = open.path.parent() {
        std::fs::create_dir_all(dir).map_err(other)?;
    }
    durable::write(&open.path, &bytes).map_err(other)
}

#[flutter_rust_bridge::frb(ignore)]
struct Parsed<'a> {
    params: KdfParams,
    salt: [u8; SALT_LEN],
    header: &'a [u8],
    nonce: &'a [u8],
    ciphertext: &'a [u8],
}

fn parse(bytes: &[u8]) -> Result<Parsed<'_>, ZafeError> {
    let (found, _) = version::split(Format::DesktopSecrets, bytes).map_err(other)?;
    version::check(Format::DesktopSecrets, found).map_err(other)?;
    if bytes.len() < HEADER_LEN + 16 {
        return Err(other("the secrets file is damaged"));
    }
    let u32_at = |i: usize| u32::from_le_bytes(bytes[i..i + 4].try_into().expect("4 bytes"));
    let params = KdfParams {
        m_cost_kib: u32_at(2),
        t_cost: u32_at(6),
        p_cost: u32_at(10),
    };
    if params.m_cost_kib < KdfParams::DEFAULT.m_cost_kib
        || params.m_cost_kib > 1024 * 1024
        || params.t_cost < KdfParams::DEFAULT.t_cost
        || params.t_cost > 16
        || params.p_cost == 0
        || params.p_cost > 8
    {
        return Err(other("the secrets file is damaged"));
    }
    let mut salt = [0u8; SALT_LEN];
    salt.copy_from_slice(&bytes[14..14 + SALT_LEN]);
    let (header, ciphertext) = bytes.split_at(HEADER_LEN);
    Ok(Parsed {
        params,
        salt,
        header,
        nonce: &header[14 + SALT_LEN..],
        ciphertext,
    })
}

fn open_with(path: &Path, password: &str) -> Result<Open, ZafeError> {
    let bytes = std::fs::read(path).map_err(other)?;
    let p = parse(&bytes)?;
    let key = derive(password, &p.salt, p.params)?;
    let plain = Zeroizing::new(
        XChaCha20Poly1305::new(chacha20poly1305::Key::from_slice(key.as_ref()))
            .decrypt(
                XNonce::from_slice(p.nonce),
                Payload {
                    msg: p.ciphertext,
                    aad: p.header,
                },
            )
            .map_err(|_| wrong_password())?,
    );
    let entries: Entries = postcard::from_bytes(&plain).map_err(other)?;
    Ok(Open {
        path: path.to_path_buf(),
        salt: p.salt,
        params: p.params,
        key,
        entries: entries.0.into_iter().collect(),
    })
}

fn check_new_password(password: &str) -> Result<(), ZafeError> {
    match desktop_store_password_problem(password.to_owned()) {
        Some(problem) => Err(ZafeError::new(ZafeErrorKind::InvalidInput, problem)),
        None => Ok(()),
    }
}

fn with_open<T>(f: impl FnOnce(&mut Open) -> Result<T, ZafeError>) -> Result<T, ZafeError> {
    let mut guard = STORE.lock().map_err(other)?;
    let open = guard.as_mut().ok_or_else(locked)?;
    f(open)
}

#[flutter_rust_bridge::frb(sync)]
pub fn desktop_store_exists(path: String) -> bool {
    Path::new(&path).is_file()
}

#[flutter_rust_bridge::frb(sync)]
pub fn desktop_store_is_open() -> bool {
    STORE.lock().map(|s| s.is_some()).unwrap_or(false)
}

#[flutter_rust_bridge::frb(sync)]
pub fn desktop_store_password_problem(password: String) -> Option<String> {
    match backup::check_passphrase(&password) {
        Ok(()) => None,
        Err(BackupError::WeakPassphrase(problem)) => Some(problem),
        Err(error) => Some(error.to_string()),
    }
}

pub fn desktop_store_create(path: String, password: String) -> Result<(), ZafeError> {
    check_new_password(&password)?;
    let path = PathBuf::from(path);
    if path.exists() {
        return Err(other("a secrets file already exists"));
    }
    let params = KdfParams::DEFAULT;
    let mut salt = [0u8; SALT_LEN];
    rand::rngs::OsRng.fill_bytes(&mut salt);
    let key = derive(&password, &salt, params)?;
    let open = Open {
        path,
        salt,
        params,
        key,
        entries: Vec::new(),
    };
    save(&open)?;
    *STORE.lock().map_err(other)? = Some(open);
    Ok(())
}

pub fn desktop_store_unlock(path: String, password: String) -> Result<(), ZafeError> {
    let open = open_with(Path::new(&path), &password)?;
    *STORE.lock().map_err(other)? = Some(open);
    Ok(())
}

pub fn desktop_store_check_password(password: String) -> Result<bool, ZafeError> {
    let (salt, params, key) = with_open(|o| Ok((o.salt, o.params, o.key.clone())))?;
    let derived = derive(&password, &salt, params)?;
    Ok(bool::from(derived.as_ref().ct_eq(key.as_ref())))
}

pub fn desktop_store_change_password(
    old_password: String,
    new_password: String,
) -> Result<(), ZafeError> {
    check_new_password(&new_password)?;
    if !desktop_store_check_password(old_password)? {
        return Err(wrong_password());
    }
    with_open(|o| {
        let mut salt = [0u8; SALT_LEN];
        rand::rngs::OsRng.fill_bytes(&mut salt);
        let key = derive(&new_password, &salt, KdfParams::DEFAULT)?;
        let previous = (o.salt, o.params, o.key.clone());
        o.salt = salt;
        o.params = KdfParams::DEFAULT;
        o.key = key;
        save(o).inspect_err(|_| {
            o.salt = previous.0;
            o.params = previous.1;
            o.key = previous.2;
        })
    })
}

pub fn desktop_store_read(key: String) -> Result<Option<String>, ZafeError> {
    with_open(|o| {
        Ok(o.entries
            .iter()
            .find(|(k, _)| *k == key)
            .map(|(_, v)| v.clone()))
    })
}

pub fn desktop_store_read_all() -> Result<Vec<DesktopStoreEntry>, ZafeError> {
    with_open(|o| {
        Ok(o.entries
            .iter()
            .map(|(key, value)| DesktopStoreEntry {
                key: key.clone(),
                value: value.clone(),
            })
            .collect())
    })
}

pub struct DesktopStoreEntry {
    pub key: String,
    pub value: String,
}

pub fn desktop_store_write(key: String, value: String) -> Result<(), ZafeError> {
    with_open(|o| {
        let before = o.entries.clone();
        match o.entries.iter_mut().find(|(k, _)| *k == key) {
            Some(entry) => entry.1 = value,
            None => o.entries.push((key, value)),
        }
        save(o).inspect_err(|_| o.entries = before)
    })
}

pub fn desktop_store_delete(key: String) -> Result<(), ZafeError> {
    with_open(|o| {
        let before = o.entries.clone();
        o.entries.retain(|(k, _)| *k != key);
        if o.entries.len() == before.len() {
            return Ok(());
        }
        save(o).inspect_err(|_| o.entries = before)
    })
}

pub fn desktop_store_delete_all() -> Result<(), ZafeError> {
    with_open(|o| {
        let before = o.entries.clone();
        o.entries.clear();
        save(o).inspect_err(|_| o.entries = before)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIRST: &str = "velvet-Harbor-quarry-91x";
    const SECOND: &str = "lantern orbit pickle granite";
    const CHOSEN_BEFORE_THE_CHECK: &str = "aaaaaaaaaa";

    fn reset() {
        *STORE.lock().unwrap() = None;
    }

    #[test]
    fn create_write_unlock_change() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        let dir = tempfile::tempdir().unwrap();
        let path = dir
            .path()
            .join("secrets.bin")
            .to_string_lossy()
            .into_owned();
        assert!(desktop_store_create(path.clone(), "aaaaaaaaaa".into()).is_err());
        desktop_store_create(path.clone(), FIRST.into()).unwrap();
        desktop_store_write("a".into(), "1".into()).unwrap();
        desktop_store_write("b".into(), "2".into()).unwrap();
        desktop_store_write("a".into(), "3".into()).unwrap();
        desktop_store_delete("b".into()).unwrap();
        reset();
        assert!(desktop_store_read("a".into()).is_err());
        let wrong = desktop_store_unlock(path.clone(), "wrong horse".into()).unwrap_err();
        assert_eq!(wrong.kind, ZafeErrorKind::WrongPassword);
        desktop_store_unlock(path.clone(), FIRST.into()).unwrap();
        assert_eq!(
            desktop_store_read("a".into()).unwrap().as_deref(),
            Some("3")
        );
        assert_eq!(desktop_store_read("b".into()).unwrap(), None);
        assert!(desktop_store_check_password(FIRST.into()).unwrap());
        assert!(!desktop_store_check_password("velvet-Harbor-quarry-91X".into()).unwrap());
        desktop_store_change_password(FIRST.into(), SECOND.into()).unwrap();
        reset();
        assert!(desktop_store_unlock(path.clone(), FIRST.into()).is_err());
        desktop_store_unlock(path.clone(), SECOND.into()).unwrap();
        assert_eq!(desktop_store_read_all().unwrap().len(), 1);
        reset();
    }

    #[test]
    fn a_new_password_is_as_strong_as_a_backups() {
        for weak in [
            "",
            "aaaaaaaaaa",
            "password12",
            "Zafe vault 2026",
            "1234567890",
        ] {
            assert!(
                desktop_store_password_problem(weak.into()).is_some(),
                "{weak}"
            );
        }
        for strong in [FIRST, SECOND] {
            assert_eq!(desktop_store_password_problem(strong.into()), None);
        }
    }

    #[test]
    fn a_weak_password_chosen_before_still_opens_its_store() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("secrets.bin");
        let salt = [7; SALT_LEN];
        let params = KdfParams::DEFAULT;
        save(&Open {
            path: path.clone(),
            salt,
            params,
            key: derive(CHOSEN_BEFORE_THE_CHECK, &salt, params).unwrap(),
            entries: vec![("a".into(), "1".into())],
        })
        .unwrap();
        let path = path.to_string_lossy().into_owned();
        desktop_store_unlock(path.clone(), CHOSEN_BEFORE_THE_CHECK.into()).unwrap();
        assert!(desktop_store_check_password(CHOSEN_BEFORE_THE_CHECK.into()).unwrap());
        assert_eq!(
            desktop_store_read("a".into()).unwrap().as_deref(),
            Some("1")
        );
        let change =
            |to: &str| desktop_store_change_password(CHOSEN_BEFORE_THE_CHECK.into(), to.into());
        assert!(change("bbbbbbbbbb").is_err());
        change(FIRST).unwrap();
        reset();
        desktop_store_unlock(path, FIRST.into()).unwrap();
        reset();
    }

    #[test]
    fn tampered_file_is_refused() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("secrets.bin");
        let p = path.to_string_lossy().into_owned();
        desktop_store_create(p.clone(), FIRST.into()).unwrap();
        desktop_store_write("a".into(), "1".into()).unwrap();
        reset();
        let mut bytes = std::fs::read(&path).unwrap();
        let last = bytes.len() - 1;
        bytes[last] ^= 1;
        std::fs::write(&path, &bytes).unwrap();
        assert!(desktop_store_unlock(p.clone(), FIRST.into()).is_err());
        let mut newer = std::fs::read(&path).unwrap();
        newer[0] = 9;
        std::fs::write(&path, &newer).unwrap();
        assert!(desktop_store_unlock(p, FIRST.into()).is_err());
        reset();
    }

    static SERIAL: Mutex<()> = Mutex::new(());
}
