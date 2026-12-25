use transparent::{
    bundle::pq::{
        bonsai::{KeyMode, PublicKey},
        threshold::ThresholdBody,
        Commitment, Format, Scheme,
    },
    pczt::PqKeyOrigin as WireOrigin,
};
use zcash_address::unified::{PqP2shReceiver, PqScheme};
use zcash_keys::{
    address::UnifiedAddress,
    keys::transparent::pq::{
        zip48::{CosignerId, KeyBatch, PqWalletPolicy},
        PqKeyIndex, PqKeyOrigin, PqKeyTree,
    },
};
use zcash_protocol::consensus::{NetworkConstants, NetworkType};
use zip32::fingerprint::SeedFingerprint;

use crate::keys::{self, KeyError, MemberId, MemberKey, MemberSeed, PUBLIC_KEY_BYTES};

pub const MIN_MEMBERS: usize = 2;
pub const MAX_MEMBERS: usize = 10;
pub const MIN_REQUIRED: u8 = 2;

const POLICY_HEADER: [u8; 8] = *b"Z48P\x01\x00\x00\x00";
const POLICY_ID_PERSONALIZATION: &[u8; 16] = b"ZcashZIP48PolID1";
const FIRST_CHILD: u8 = 0;
const ORIGIN_PRESENT: u8 = 1;

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum VaultError {
    #[error("a vault has 2 to 10 members, not {0}")]
    MemberCount(usize),
    #[error("{required} approvals don't fit {members} members")]
    Required { required: u8, members: usize },
    #[error("a member's key belongs to set {found}, not {expected}")]
    WrongSet { expected: u32, found: u32 },
    #[error("the same seed or key appears twice")]
    RepeatedMember,
    #[error("this phone's seed isn't in the vault")]
    NotAMember,
    #[error("the vault holds a key this phone's seed doesn't derive")]
    OwnKeyMismatch,
    #[error("the policy bytes can't be read")]
    UnreadablePolicy,
    #[error(transparent)]
    Key(#[from] KeyError),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Vault {
    network: NetworkType,
    set: u32,
    members: Vec<MemberKey>,
    policy: PqWalletPolicy,
    body: ThresholdBody,
}

impl Vault {
    pub fn new(
        network: NetworkType,
        set: u32,
        required: u8,
        mut members: Vec<MemberKey>,
    ) -> Result<Self, VaultError> {
        if !(MIN_MEMBERS..=MAX_MEMBERS).contains(&members.len()) {
            return Err(VaultError::MemberCount(members.len()));
        }
        if required < MIN_REQUIRED || usize::from(required) > members.len() {
            return Err(VaultError::Required {
                required,
                members: members.len(),
            });
        }
        if let Some(stray) = members.iter().find(|member| member.set != set) {
            return Err(VaultError::WrongSet {
                expected: set,
                found: stray.set,
            });
        }
        members.sort_by_key(|member| member.public_key);
        let repeated = members.iter().enumerate().any(|(position, member)| {
            members[..position].iter().any(|earlier| {
                earlier.public_key == member.public_key
                    || earlier.seed_fingerprint == member.seed_fingerprint
            })
        });
        if repeated {
            return Err(VaultError::RepeatedMember);
        }
        let batches = members
            .iter()
            .map(|member| {
                KeyBatch::new(
                    cosigner_id(member)?,
                    PqKeyIndex::ZERO,
                    nonempty::NonEmpty::new(keys::public_key(&member.public_key)),
                )
                .map_err(|_| VaultError::RepeatedMember)
            })
            .collect::<Result<Vec<_>, VaultError>>()?;
        let policy =
            PqWalletPolicy::new(required, &batches).map_err(|_| VaultError::RepeatedMember)?;
        let body = policy
            .threshold_body(PqKeyIndex::ZERO)
            .ok_or(VaultError::RepeatedMember)?;
        Ok(Self {
            network,
            set,
            members,
            policy,
            body,
        })
    }

    pub fn network(&self) -> NetworkType {
        self.network
    }

    pub fn set(&self) -> u32 {
        self.set
    }

    pub fn required(&self) -> u8 {
        self.policy.required()
    }

    pub fn members(&self) -> &[MemberKey] {
        &self.members
    }

    pub fn has_member(&self, member: &MemberId) -> bool {
        self.members.iter().any(|own| own.public_key == *member)
    }

    pub fn address(&self) -> String {
        UnifiedAddress::from_pq_p2sh_receiver(None, self.receiver(), None, None)
            .to_zcash_address(self.network)
            .encode()
    }

    pub fn own_key(&self, seed: &MemberSeed) -> Result<MemberKey, VaultError> {
        let fingerprint = seed.fingerprint();
        let own = self
            .members
            .iter()
            .find(|member| member.seed_fingerprint == fingerprint)
            .ok_or(VaultError::NotAMember)?;
        let signer = seed.signer()?;
        self.policy
            .check_own_keys(&signer.seed_fingerprint(), self.network, None, |origin| {
                signer.public_key(origin)
            })
            .map_err(|_| VaultError::OwnKeyMismatch)?;
        Ok(*own)
    }

    pub fn policy_bytes(&self) -> Vec<u8> {
        encode_policy(self.network, &self.policy)
    }

    pub fn policy_id(&self) -> [u8; 32] {
        policy_id(self.network, &self.policy)
    }

    pub fn commitment_bytes(&self) -> [u8; 32] {
        *self.commitment().as_bytes()
    }

    pub fn from_policy_bytes(network: NetworkType, bytes: &[u8]) -> Result<Self, VaultError> {
        let mut reader = Reader(bytes);
        let vault = reader
            .vault(network)
            .ok_or(VaultError::UnreadablePolicy)
            .and_then(|(set, required, members)| Self::new(network, set, required, members))?;
        if vault.policy_bytes() == bytes {
            Ok(vault)
        } else {
            Err(VaultError::UnreadablePolicy)
        }
    }

    pub(crate) fn receiver(&self) -> PqP2shReceiver {
        PqP2shReceiver::from_parts(PqScheme::BONSAI, self.commitment_bytes())
    }

    pub(crate) fn commitment(&self) -> Commitment {
        self.body.commitment()
    }

    pub(crate) fn body(&self) -> &ThresholdBody {
        &self.body
    }

    pub(crate) fn policy(&self) -> &PqWalletPolicy {
        &self.policy
    }

    pub(crate) fn wire_origins(&self) -> Result<Vec<(MemberId, WireOrigin)>, KeyError> {
        let origin = keys::origin(self.network, self.set)?;
        Ok(self
            .members
            .iter()
            .map(|member| {
                (
                    member.public_key,
                    WireOrigin::parse(
                        member.seed_fingerprint,
                        u32::from(origin.tree().zip_number()),
                        origin.registered_path(),
                        origin.scheme().to_byte(),
                        origin.mode().to_byte(),
                    ),
                )
            })
            .collect())
    }
}

pub(crate) fn cosigner_id(member: &MemberKey) -> Result<CosignerId, KeyError> {
    Ok(CosignerId::new(
        SeedFingerprint::from_bytes(member.seed_fingerprint),
        keys::account(member.set)?,
        KeyMode::Regular,
    ))
}

pub(crate) fn policy_id(network: NetworkType, policy: &PqWalletPolicy) -> [u8; 32] {
    let mut input = policy_parameters(network, policy).to_vec();
    push_varint(&mut input, policy.cosigners().len() as u64);
    for cosigner in policy.cosigners() {
        push_origin(&mut input, network, cosigner.id());
    }
    let mut id = [0u8; 32];
    id.copy_from_slice(
        blake2b_simd::Params::new()
            .hash_length(32)
            .personal(POLICY_ID_PERSONALIZATION)
            .hash(&input)
            .as_bytes(),
    );
    id
}

fn policy_parameters(network: NetworkType, policy: &PqWalletPolicy) -> [u8; 4] {
    [
        network_byte(network),
        Format::V0.to_byte(),
        Scheme::BONSAI.to_byte(),
        policy.required(),
    ]
}

fn push_origin(out: &mut Vec<u8>, network: NetworkType, id: &CosignerId) {
    let origin = PqKeyOrigin::zip48_threshold(
        network,
        id.account(),
        PqKeyIndex::ZERO,
        Scheme::BONSAI,
        id.mode(),
    );
    out.extend(id.seed_fingerprint().to_bytes());
    push_varint(out, u64::from(origin.tree().zip_number()));
    let path = origin.registered_path();
    push_varint(out, path.len() as u64);
    for element in path {
        push_varint(out, u64::from(element));
    }
    out.extend([Scheme::BONSAI.to_byte(), id.mode().to_byte()]);
}

fn network_byte(network: NetworkType) -> u8 {
    match network {
        NetworkType::Main => 0,
        NetworkType::Test | NetworkType::Regtest => 1,
    }
}

fn push_varint(out: &mut Vec<u8>, mut value: u64) {
    while value >= 0x80 {
        out.push((value as u8 & 0x7f) | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
}

pub(crate) fn encode_policy(network: NetworkType, policy: &PqWalletPolicy) -> Vec<u8> {
    let mut out = POLICY_HEADER.to_vec();
    out.extend(policy_parameters(network, policy));
    out.push(FIRST_CHILD);
    push_varint(&mut out, policy.cosigners().len() as u64);
    for cosigner in policy.cosigners() {
        out.push(ORIGIN_PRESENT);
        push_origin(&mut out, network, cosigner.id());
        push_varint(&mut out, cosigner.keys().len() as u64);
        for key in cosigner.keys() {
            out.extend(PublicKey::as_bytes(key));
        }
    }
    out
}

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, rest) = self.0.split_first_chunk::<N>()?;
        self.0 = rest;
        Some(*head)
    }

    fn expect(&mut self, bytes: &[u8]) -> Option<()> {
        self.0 = self.0.strip_prefix(bytes)?;
        Some(())
    }

    fn varint(&mut self) -> Option<u32> {
        let mut value = 0u64;
        for shift in (0..35).step_by(7) {
            let [byte] = self.take()?;
            value |= u64::from(byte & 0x7f) << shift;
            if byte & 0x80 == 0 {
                return u32::try_from(value).ok();
            }
        }
        None
    }

    fn vault(&mut self, network: NetworkType) -> Option<(u32, u8, Vec<MemberKey>)> {
        self.expect(&POLICY_HEADER)?;
        self.expect(&[
            network_byte(network),
            Format::V0.to_byte(),
            Scheme::BONSAI.to_byte(),
        ])?;
        let [required] = self.take()?;
        self.expect(&[FIRST_CHILD])?;
        let count = usize::try_from(self.varint()?).ok()?;
        if !(MIN_MEMBERS..=MAX_MEMBERS).contains(&count) {
            return None;
        }
        let members = (0..count)
            .map(|_| self.member(network))
            .collect::<Option<Vec<_>>>()?;
        self.0.is_empty().then_some(())?;
        Some((members.first()?.set, required, members))
    }

    fn member(&mut self, network: NetworkType) -> Option<MemberKey> {
        self.expect(&[ORIGIN_PRESENT])?;
        let seed_fingerprint = self.take()?;
        if self.varint()? != u32::from(PqKeyTree::Zip48Threshold.zip_number())
            || self.varint()? != 5
            || self.varint()? != network.coin_type()
        {
            return None;
        }
        let set = self.varint()?;
        for expected in &keys::origin(network, set).ok()?.registered_path()[2..] {
            if self.varint()? != *expected {
                return None;
            }
        }
        self.expect(&[Scheme::BONSAI.to_byte(), KeyMode::Regular.to_byte(), 1])?;
        Some(MemberKey {
            seed_fingerprint,
            set,
            public_key: self.take::<PUBLIC_KEY_BYTES>()?,
        })
    }
}
