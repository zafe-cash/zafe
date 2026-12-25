use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    XChaCha20Poly1305, XNonce,
};
use rand_core::{CryptoRng, RngCore};
use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;
use zxcvbn::feedback::Warning;

use zafe_proto::{
    version::{self, Format, UnsupportedVersion},
    IdentitySeeds, ProtoError,
};

use crate::{
    member_keys::member_seed,
    node::{NodeError, VaultMaterial},
    payments::vaults_of,
};

const MAGIC: &[u8; 7] = b"ZAFEBAK";
const VERSION: u8 = version::BACKUP as u8;
const MAX_NAME_CHARS: usize = 64;
const MAX_NAMES: usize = 256;
const HEADER_LEN: usize = 7 + 1 + 4 * 3 + 16 + 24;
const TEXT_PREFIX: &str = "zafe-backup-v1:";
const PHRASE_WORDS: usize = 12;
const DISTINCT_WORDS: usize = 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KdfParams {
    pub m_cost_kib: u32,
    pub t_cost: u32,
    pub p_cost: u32,
}

impl KdfParams {
    pub const DEFAULT: Self = Self {
        m_cost_kib: 64 * 1024,
        t_cost: 3,
        p_cost: 1,
    };
    const MIN_M_COST_KIB: u32 = 64 * 1024;
    const MIN_T_COST: u32 = 3;
    const MAX_M_COST_KIB: u32 = 1024 * 1024;
    const MAX_T_COST: u32 = 16;
}

#[derive(Debug, thiserror::Error, PartialEq, Eq, Clone)]
pub enum BackupError {
    #[error("not a Zafe vault backup")]
    NotABackup,
    #[error(transparent)]
    UnsupportedVersion(#[from] UnsupportedVersion),
    #[error("wrong passphrase, or the backup is damaged")]
    WrongPassphraseOrDamaged,
    #[error("the backup's key-derivation settings are out of range")]
    BadParams,
    #[error("the backup's identity is not a member of its vault")]
    NotAMember,
    #[error("the vault in the backup: {0}")]
    BadVault(String),
    #[error("passphrase too weak: {0}")]
    WeakPassphrase(String),
    #[error("encoding: {0}")]
    Encoding(String),
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Contents {
    pub identity_seeds: Vec<u8>,
    pub material: Vec<u8>,
    pub invite: String,
    pub created_at: u64,
    pub names: BTreeMap<String, String>,
    pub log: Vec<Vec<u8>>,
}

impl core::fmt::Debug for Contents {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.debug_struct("Contents")
            .field("created_at", &self.created_at)
            .field("names", &self.names.len())
            .field("log", &self.log.len())
            .finish_non_exhaustive()
    }
}

impl Contents {
    pub fn validate(&self) -> Result<VaultMaterial, BackupError> {
        let material = VaultMaterial::from_bytes(&self.material).map_err(|e| match e {
            NodeError::UnsupportedVersion(v) => BackupError::UnsupportedVersion(v),
            _ => BackupError::Encoding("vault material".into()),
        })?;
        let seeds = IdentitySeeds::from_bytes(&self.identity_seeds).map_err(|e| match e {
            ProtoError::UnsupportedVersion(v) => BackupError::UnsupportedVersion(v),
            _ => BackupError::Encoding("identity".into()),
        })?;
        let me = zafe_proto::Identity::from_seeds(seeds);
        if material.descriptor.member(&me.public().sig_pk).is_none() {
            return Err(BackupError::NotAMember);
        }
        let (_, vaults, current) =
            vaults_of(&material).map_err(|error| BackupError::BadVault(error.to_string()))?;
        if vaults[current].own_key(&member_seed(&me)).is_err() {
            return Err(BackupError::NotAMember);
        }
        Ok(material)
    }
}

fn derive_key(
    passphrase: &str,
    salt: &[u8],
    p: KdfParams,
) -> Result<Zeroizing<[u8; 32]>, BackupError> {
    let params = Params::new(p.m_cost_kib, p.t_cost, p.p_cost, Some(32))
        .map_err(|_| BackupError::BadParams)?;
    let mut key = Zeroizing::new([0u8; 32]);
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(passphrase.as_bytes(), salt, key.as_mut())
        .map_err(|_| BackupError::BadParams)?;
    Ok(key)
}

pub fn encrypt<R: RngCore + CryptoRng>(
    contents: &Contents,
    passphrase: &str,
    params: KdfParams,
    rng: &mut R,
) -> Result<Vec<u8>, BackupError> {
    check_passphrase(passphrase)?;
    contents.validate()?;
    seal_contents(VERSION, contents, passphrase, params, rng)
}

pub(crate) fn seal_contents<R: RngCore + CryptoRng>(
    version: u8,
    contents: &Contents,
    passphrase: &str,
    params: KdfParams,
    rng: &mut R,
) -> Result<Vec<u8>, BackupError> {
    let plain = Zeroizing::new(
        postcard::to_allocvec(contents).map_err(|e| BackupError::Encoding(e.to_string()))?,
    );
    seal(version, &plain, passphrase, params, rng)
}

fn seal<R: RngCore + CryptoRng>(
    version: u8,
    plain: &[u8],
    passphrase: &str,
    params: KdfParams,
    rng: &mut R,
) -> Result<Vec<u8>, BackupError> {
    let mut salt = [0u8; 16];
    let mut nonce = [0u8; 24];
    rng.fill_bytes(&mut salt);
    rng.fill_bytes(&mut nonce);
    let mut header = Vec::with_capacity(HEADER_LEN);
    header.extend_from_slice(MAGIC);
    header.push(version);
    for v in [params.m_cost_kib, params.t_cost, params.p_cost] {
        header.extend_from_slice(&v.to_le_bytes());
    }
    header.extend_from_slice(&salt);
    header.extend_from_slice(&nonce);
    let key = derive_key(passphrase, &salt, params)?;
    let ciphertext = XChaCha20Poly1305::new(chacha20poly1305::Key::from_slice(key.as_ref()))
        .encrypt(
            XNonce::from_slice(&nonce),
            Payload {
                msg: plain,
                aad: &header,
            },
        )
        .map_err(|_| BackupError::Encoding("encryption".into()))?;
    let mut out = header;
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

pub fn is_backup(bytes: &[u8]) -> bool {
    bytes.len() > HEADER_LEN && bytes.starts_with(MAGIC)
}

pub fn version_of(bytes: &[u8]) -> Option<u8> {
    is_backup(bytes).then(|| bytes[MAGIC.len()])
}

pub fn decrypt(bytes: &[u8], passphrase: &str) -> Result<Contents, BackupError> {
    let found = version_of(bytes).ok_or(BackupError::NotABackup)?;
    version::check(Format::Backup, u16::from(found))?;
    let plain = open(bytes, passphrase)?;
    let mut contents: Contents = postcard::from_bytes(&plain)
        .map_err(|_| BackupError::Encoding("backup contents".into()))?;
    contents.validate()?;
    contents.names.retain(|k, v| {
        !k.is_empty() && !v.trim().is_empty() && v.chars().count() <= MAX_NAME_CHARS
    });
    if contents.names.len() > MAX_NAMES {
        contents.names = std::mem::take(&mut contents.names)
            .into_iter()
            .take(MAX_NAMES)
            .collect();
    }
    Ok(contents)
}

pub(crate) fn open(bytes: &[u8], passphrase: &str) -> Result<Zeroizing<Vec<u8>>, BackupError> {
    if !is_backup(bytes) {
        return Err(BackupError::NotABackup);
    }
    let u32_at = |i: usize| u32::from_le_bytes(bytes[i..i + 4].try_into().expect("4"));
    let params = KdfParams {
        m_cost_kib: u32_at(8),
        t_cost: u32_at(12),
        p_cost: u32_at(16),
    };
    if params.m_cost_kib < KdfParams::MIN_M_COST_KIB
        || params.m_cost_kib > KdfParams::MAX_M_COST_KIB
        || params.t_cost < KdfParams::MIN_T_COST
        || params.t_cost > KdfParams::MAX_T_COST
        || params.p_cost == 0
        || params.p_cost > 8
    {
        return Err(BackupError::BadParams);
    }
    let (header, ciphertext) = bytes.split_at(HEADER_LEN);
    let salt = &header[20..36];
    let nonce = &header[36..60];
    let key = derive_key(passphrase, salt, params)?;
    let plain = Zeroizing::new(
        XChaCha20Poly1305::new(chacha20poly1305::Key::from_slice(key.as_ref()))
            .decrypt(
                XNonce::from_slice(nonce),
                Payload {
                    msg: ciphertext,
                    aad: header,
                },
            )
            .map_err(|_| BackupError::WrongPassphraseOrDamaged)?,
    );
    Ok(plain)
}

pub fn to_text(bytes: &[u8]) -> String {
    use base64::Engine;
    format!(
        "{TEXT_PREFIX}{}",
        base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes)
    )
}

pub fn from_text(text: &str) -> Result<Vec<u8>, BackupError> {
    use base64::Engine;
    let compact: String = text.chars().filter(|c| !c.is_whitespace()).collect();
    let body = compact
        .strip_prefix(TEXT_PREFIX)
        .ok_or(BackupError::NotABackup)?;
    base64::engine::general_purpose::URL_SAFE_NO_PAD
        .decode(body)
        .map_err(|_| BackupError::NotABackup)
}

const EASY_PATTERN: &str = "Patterns are easy to guess.";

fn lowercase_words(passphrase: &str) -> Zeroizing<Vec<String>> {
    Zeroizing::new(
        passphrase
            .split_whitespace()
            .map(str::to_lowercase)
            .collect(),
    )
}

fn is_enough_words(words: &[String]) -> bool {
    use bip0039::language::Language;
    let is_a_word = |word: &String| bip0039::English::index_of(word).is_some();
    let distinct: BTreeSet<&String> = words.iter().collect();
    words.len() >= PHRASE_WORDS && distinct.len() >= DISTINCT_WORDS && words.iter().all(is_a_word)
}

fn is_in_order(words: &[String]) -> bool {
    words.is_sorted() || words.iter().rev().is_sorted()
}

fn what_is_weak(warning: Option<Warning>) -> &'static str {
    use Warning::*;
    match warning {
        Some(RepeatsLikeAaaAreEasyToGuess | RepeatsLikeAbcAbcAreOnlySlightlyHarderToGuess) => {
            "Too much repetition."
        }
        Some(
            StraightRowsOfKeysAreEasyToGuess
            | ShortKeyboardPatternsAreEasyToGuess
            | SequencesLikeAbcAreEasyToGuess,
        ) => EASY_PATTERN,
        Some(RecentYearsAreEasyToGuess | DatesAreOftenEasyToGuess) => "Dates are easy to guess.",
        Some(NamesAndSurnamesByThemselvesAreEasyToGuess | CommonNamesAndSurnamesAreEasyToGuess) => {
            "Names are easy to guess."
        }
        Some(
            ThisIsATop10Password
            | ThisIsATop100Password
            | ThisIsACommonPassword
            | ThisIsSimilarToACommonlyUsedPassword,
        ) => "Too close to a common password.",
        Some(AWordByItselfIsEasyToGuess) | None => "Add a few unrelated words.",
    }
}

pub fn check_passphrase(passphrase: &str) -> Result<(), BackupError> {
    let words = lowercase_words(passphrase);
    if is_enough_words(&words) {
        return match is_in_order(&words) {
            true => Err(BackupError::WeakPassphrase(EASY_PATTERN.into())),
            false => Ok(()),
        };
    }
    let without_spaces: Zeroizing<String> = Zeroizing::new(passphrase.split_whitespace().collect());
    let weakest = [passphrase, without_spaces.as_str()]
        .map(|form| zxcvbn::zxcvbn(form, &["zafe", "vault", "zcash"]))
        .into_iter()
        .min_by_key(zxcvbn::Entropy::guesses)
        .expect("two forms");
    if weakest.score() >= zxcvbn::Score::Four {
        return Ok(());
    }
    let warning = weakest.feedback().and_then(|feedback| feedback.warning());
    Err(BackupError::WeakPassphrase(what_is_weak(warning).into()))
}

pub fn suggest_passphrase<R: RngCore + CryptoRng>(rng: &mut R) -> String {
    loop {
        let mut entropy = Zeroizing::new([0u8; 16]);
        rng.fill_bytes(entropy.as_mut());
        let words = <bip0039::Mnemonic>::from_entropy(entropy.to_vec())
            .expect("16 bytes is a valid entropy size")
            .phrase()
            .to_owned();
        if check_passphrase(&words).is_ok() {
            return words;
        }
    }
}
