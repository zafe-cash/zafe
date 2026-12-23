use secrecy::{ExposeSecret, SecretVec};
use transparent::bundle::pq::{
    bonsai::{KeyMode, PublicKey},
    Scheme,
};
use zcash_keys::keys::transparent::pq::{PqKeyIndex, PqKeyOrigin, SeedPqSigner};
use zcash_protocol::consensus::NetworkType;
use zeroize::Zeroize;
use zip32::{
    fingerprint::SeedFingerprint,
    registered::{cryptovalue_from_subpath, PathElement},
    AccountId, ChildIndex,
};

pub const SEED_BYTES: usize = 64;
pub const PUBLIC_KEY_BYTES: usize = 40;
pub const SIGNATURE_BYTES: usize = 7812;
pub const SETS_AHEAD: u32 = 20;

const KEY_CONTEXT: &[u8] = b"Zcash PQ transparent keys";
const POLICY_CONTEXT: &[u8] = b"ZafePolicy1";
const KEYS_AHEAD_CONTEXT: &[u8] = b"ZafeKeysAhead1";
const READY_CONTEXT: &[u8] = b"ZafeReady1";
const MEMBERS_CONTEXT: &[u8] = b"ZafeMembers1";

pub type MemberId = [u8; PUBLIC_KEY_BYTES];

#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum KeyError {
    #[error("member set {0} is out of range")]
    SetOutOfRange(u32),
    #[error("the key cannot be derived")]
    Derivation,
    #[error("two derivations of the same key disagree")]
    DerivationMismatch,
    #[error("the message cannot be signed")]
    Signing,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Statement {
    PolicyChange,
    KeysAhead,
    Ready,
    Members,
}

impl Statement {
    fn context(self) -> &'static [u8] {
        match self {
            Statement::PolicyChange => POLICY_CONTEXT,
            Statement::KeysAhead => KEYS_AHEAD_CONTEXT,
            Statement::Ready => READY_CONTEXT,
            Statement::Members => MEMBERS_CONTEXT,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MemberKey {
    pub seed_fingerprint: [u8; 32],
    pub set: u32,
    pub public_key: MemberId,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatementSignature {
    pub member: MemberId,
    pub signature: Vec<u8>,
}

impl StatementSignature {
    pub fn verifies(&self, statement: Statement, message: &[u8]) -> bool {
        zpq_blake2_160::verify(&self.member, message, statement.context(), &self.signature)
    }
}

pub struct MemberSeed(SecretVec<u8>);

pub(crate) fn account(set: u32) -> Result<AccountId, KeyError> {
    AccountId::try_from(set).map_err(|_| KeyError::SetOutOfRange(set))
}

pub(crate) fn origin(network: NetworkType, set: u32) -> Result<PqKeyOrigin, KeyError> {
    Ok(PqKeyOrigin::zip48_threshold(
        network,
        account(set)?,
        PqKeyIndex::ZERO,
        Scheme::BONSAI,
        KeyMode::Regular,
    ))
}

impl MemberSeed {
    pub fn new(mut seed: [u8; SEED_BYTES]) -> Self {
        let secret = SecretVec::new(seed.to_vec());
        seed.zeroize();
        Self(secret)
    }

    pub fn fingerprint(&self) -> [u8; 32] {
        SeedFingerprint::from_seed(self.0.expose_secret())
            .expect("a 64-byte seed has a fingerprint")
            .to_bytes()
    }

    pub(crate) fn signer(&self) -> Result<SeedPqSigner, KeyError> {
        SeedPqSigner::new(SecretVec::new(self.0.expose_secret().clone()))
            .map_err(|_| KeyError::Derivation)
    }

    pub fn member_key(&self, network: NetworkType, set: u32) -> Result<MemberKey, KeyError> {
        let public_key = self
            .signer()?
            .public_key(&origin(network, set)?)
            .map_err(|_| KeyError::Derivation)?;
        Ok(MemberKey {
            seed_fingerprint: self.fingerprint(),
            set,
            public_key: *public_key.as_bytes(),
        })
    }

    pub fn keys_ahead(
        &self,
        network: NetworkType,
        after_set: u32,
    ) -> Result<Vec<MemberKey>, KeyError> {
        (1..=SETS_AHEAD)
            .map(|step| {
                let set = after_set
                    .checked_add(step)
                    .ok_or(KeyError::SetOutOfRange(after_set))?;
                self.member_key(network, set)
            })
            .collect()
    }

    pub fn sign_statement(
        &self,
        network: NetworkType,
        set: u32,
        statement: Statement,
        message: &[u8],
    ) -> Result<StatementSignature, KeyError> {
        let origin = origin(network, set)?;
        let path = origin.registered_path();
        let tag = [Scheme::BONSAI.to_byte(), KeyMode::Regular.to_byte()];
        let elements: Vec<_> = path
            .iter()
            .enumerate()
            .map(|(position, child)| {
                let is_last = position + 1 == path.len();
                PathElement::new(
                    ChildIndex::hardened(*child),
                    if is_last { &tag[..] } else { &[] },
                )
            })
            .collect();
        let mut material = cryptovalue_from_subpath(
            KEY_CONTEXT,
            self.0.expose_secret(),
            origin.tree().zip_number(),
            &elements,
        )
        .map_err(|_| KeyError::Derivation)?;
        let mut secret = [0u8; 40];
        secret.copy_from_slice(&material[..40]);
        let mut public_seed = [0u8; 20];
        public_seed.copy_from_slice(&material[40..60]);
        material.zeroize();
        let key = zpq_blake2_160::SigningKey::from_seed(
            zpq_blake2_160::KeyMode::Regular,
            &mut secret,
            public_seed,
        );
        secret.zeroize();
        let member = key.public_key();
        if member != self.member_key(network, set)?.public_key {
            return Err(KeyError::DerivationMismatch);
        }
        let signature = key
            .sign(message, statement.context())
            .map_err(|_| KeyError::Signing)?;
        Ok(StatementSignature {
            member,
            signature: signature.to_vec(),
        })
    }
}

pub(crate) fn public_key(member: &MemberId) -> PublicKey {
    PublicKey::from_array(*member)
}
