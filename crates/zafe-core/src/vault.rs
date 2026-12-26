use std::{collections::BTreeMap, sync::Arc};

use serde::{Deserialize, Serialize};
use zafe_proto::{
    version::{self, DecodeError, Format, UnsupportedVersion},
    IdentityPublic, LogEntry, LogKey,
};

use zafe_bonsai::{
    approve::{read_live, Approval, Tally},
    keys::{MemberId, MemberKey, StatementSignature},
    members::{approves_members, is_ready, KeysAhead, NextSet},
    payment::MAX_PAYMENT_BYTES,
    rules::{PolicyChange, RuleBook, Starts},
    spending::{CoinId, Live},
    vault::Vault,
    Pczt, TxId,
};
use zcash_protocol::consensus::Parameters;

use crate::{
    member_keys::{KeyRecord, PolicyTerms, WireKey},
    message::hides_nothing,
    moves::{self, MoveTarget},
    network::ZafeNetwork,
    node::{Terms, FIRST_SET},
};

const PERSONAL_DESCRIPTOR: &[u8; 16] = b"Zafe_VaultDescr_";
const PERSONAL_CHANGE: &[u8; 16] = b"Zafe_ChangeId___";
const PERSONAL_MOVES: &[u8; 16] = b"Zafe_ChangeMoves";
const PERSONAL_RECORD: &[u8; 16] = b"Zafe_LogRecord__";
const PERSONAL_LOG_KEY: &[u8; 16] = b"Zafe_LogKeyHash_";
const PERSONAL_NEXT_LABEL: &[u8; 16] = b"Zafe_NextLabel__";
pub const MAX_MOVE_PAYMENTS: usize = 64;

fn hash32(personal: &[u8; 16], parts: &[&[u8]]) -> [u8; 32] {
    let mut state = blake2b_simd::Params::new()
        .hash_length(32)
        .personal(personal)
        .to_state();
    for part in parts {
        state.update(part);
    }
    state.finalize().as_bytes().try_into().expect("32 bytes")
}

pub fn log_key_hash(key: &LogKey) -> [u8; 32] {
    hash32(
        PERSONAL_LOG_KEY,
        &[&key.epoch.to_le_bytes(), key.as_bytes()],
    )
}

pub fn next_label(key: &LogKey) -> zafe_proto::MailboxId {
    let hash = hash32(
        PERSONAL_NEXT_LABEL,
        &[&key.epoch.to_le_bytes(), key.as_bytes()],
    );
    hash[..16].try_into().expect("16 bytes")
}

const FORMED_DOMAIN: &[u8] = b"Zafe change of members: formed v1";
pub const MOST_PROPOSALS_EACH: u32 = zafe_bonsai::keys::SETS_AHEAD;

pub fn formed_message(
    change: &[u8; 32],
    next_vault_hash: &[u8; 32],
    log_key_hash: &[u8; 32],
) -> Vec<u8> {
    [
        FORMED_DOMAIN,
        change.as_slice(),
        &next_vault_id(change),
        next_vault_hash,
        log_key_hash,
    ]
    .concat()
}

struct SealedKeys {
    log_key_hash: [u8; 32],
    keys: Vec<([u8; 32], Vec<u8>)>,
    vouch: Vec<u8>,
}

pub type RecordId = [u8; 32];

pub fn move_record(change: &[u8; 32], pczt: &[u8]) -> RecordId {
    hash32(PERSONAL_RECORD, &[b"move", change, pczt])
}

fn payment_record(index: u64, event: &Proposed) -> Result<RecordId, VaultError> {
    let said = (
        &event.author,
        &event.pczt,
        &event.purpose,
        &event.replaces,
        &event.cancel,
    );
    let bytes = postcard::to_allocvec(&said).map_err(|_| VaultError::Encoding)?;
    Ok(hash32(
        PERSONAL_RECORD,
        &[b"payment", &index.to_le_bytes(), &bytes],
    ))
}

pub fn moves_id(change: &[u8; 32], records: &[RecordId]) -> [u8; 32] {
    let mut parts: Vec<&[u8]> = vec![change];
    parts.extend(records.iter().map(|record| record.as_slice()));
    hash32(PERSONAL_MOVES, &parts)
}
const DESCRIPTOR_SIGNATURE_DOMAIN: &[u8] = b"Zafe descriptor signature v2";

#[derive(Clone, Debug, thiserror::Error, PartialEq, Eq)]
pub enum VaultError {
    #[error("encoding")]
    Encoding,
    #[error(transparent)]
    UnsupportedVersion(#[from] UnsupportedVersion),
    #[error("log entry {0} cannot be decrypted with the current log key")]
    Undecryptable(u64),
    #[error("the log must start with a VaultCreated event")]
    NotCreatedFirst,
    #[error("VaultCreated appears more than once")]
    DuplicateCreated,
    #[error("the vault's keys don't match its description: {0}")]
    BadKeys(String),
    #[error("descriptor is missing a valid signature from a member")]
    MissingDescriptorSignature,
    #[error("entry {0} is authored by a non-member")]
    NotAMember(u64),
    #[error("entry {0}: not a valid display name")]
    BadName(u64),
    #[error("entry {0}: backup attestation for another set of members")]
    BadBackup(u64),
    #[error("entry {0}: not a valid switch to another relay")]
    BadMove(u64),
    #[error("entry {0}: not a payment from this vault")]
    BadPayment(u64),
    #[error("entry {0}: this payment was already proposed")]
    RepeatedPayment(u64),
    #[error("entry {0}: no such payment")]
    UnknownPayment(u64),
    #[error("entry {0}: the approval isn't valid")]
    BadApproval(u64),
    #[error("entry {0}: this member already approved")]
    AlreadyApproved(u64),
    #[error("entry {0}: this member already declined")]
    AlreadyDeclined(u64),
    #[error("entry {0}: only its proposer can take a payment back, before anyone else approves")]
    CannotTakeBack(u64),
    #[error("entry {0}: one member alone can't cancel this payment")]
    CannotCancel(u64),
    #[error("entry {0}: the payment isn't approved")]
    NotApproved(u64),
    #[error("entry {0}: not a valid change of the spending policy")]
    BadPolicyChange(u64),
    #[error("entry {0}: not valid keys for later")]
    BadKeysAhead(u64),
    #[error("entry {0}: not a valid change of members: {1}")]
    BadChange(u64, String),
    #[error("entry {0}: no such change of members")]
    UnknownChange(u64),
    #[error("entry {0}: the payment belongs to a change of members")]
    PartOfAChange(u64),
    #[error("entry {0}: only its proposer can take a change back, before anyone else approves")]
    CannotTakeChangeBack(u64),
    #[error("entry {0}: the payment was taken back")]
    TakenBack(u64),
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MemberInfo {
    pub identity: IdentityPublic,
    pub name: String,
    pub keys: KeyRecord,
    pub pq_key: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct VaultDescriptor {
    pub vault_id: [u8; 16],
    pub version: u16,
    pub name: String,
    pub network: String,
    pub threshold: u16,
    pub members: Vec<MemberInfo>,
    pub proposal_expiry_blocks: u32,
    pub epoch: u32,
    pub set: u32,
    pub policy_id: [u8; 32],
    pub commitment: [u8; 32],
    pub policy: Option<PolicyTerms>,
    pub previous: Option<[u8; 32]>,
    pub earlier: Vec<Vec<u8>>,
    pub sets_used: u32,
    pub sets_limit: u32,
}

impl VaultDescriptor {
    pub fn new(
        vault_id: [u8; 16],
        name: &str,
        threshold: u16,
        terms: &Terms,
        members: Vec<MemberInfo>,
    ) -> Result<Self, VaultError> {
        let mut descriptor = Self {
            vault_id,
            version: version::DESCRIPTOR,
            name: name.to_owned(),
            network: terms.network.clone(),
            threshold,
            members,
            proposal_expiry_blocks: terms.proposal_expiry_blocks,
            epoch: 0,
            set: FIRST_SET,
            policy_id: [0; 32],
            commitment: [0; 32],
            policy: terms.policy,
            previous: None,
            earlier: Vec::new(),
            sets_used: FIRST_SET,
            sets_limit: FIRST_SET,
        };
        let vault = descriptor.build_vault()?;
        descriptor.policy_id = vault.policy_id();
        descriptor.commitment = vault.commitment_bytes();
        Ok(descriptor)
    }

    pub fn hash(&self) -> Result<[u8; 32], VaultError> {
        let bytes = postcard::to_allocvec(self).map_err(|_| VaultError::Encoding)?;
        Ok(blake2b_simd::Params::new()
            .hash_length(32)
            .personal(PERSONAL_DESCRIPTOR)
            .hash(&bytes)
            .as_bytes()
            .try_into()
            .expect("32 bytes"))
    }

    pub fn signing_message(&self) -> Result<Vec<u8>, VaultError> {
        let mut msg = DESCRIPTOR_SIGNATURE_DOMAIN.to_vec();
        msg.extend_from_slice(&self.hash()?);
        Ok(msg)
    }

    fn build_vault(&self) -> Result<Vault, VaultError> {
        let bad = |error: &dyn core::fmt::Display| VaultError::BadKeys(error.to_string());
        let network = ZafeNetwork::from_name(&self.network)
            .ok_or_else(|| bad(&"unknown network"))?
            .network_type();
        let required = u8::try_from(self.threshold).map_err(|error| bad(&error))?;
        let members = self
            .members
            .iter()
            .map(|member| member.keys.member_key())
            .collect();
        Vault::new(network, self.set, required, members).map_err(|error| bad(&error))
    }

    pub fn vault(&self) -> Result<Vault, VaultError> {
        let vault = self.build_vault()?;
        if vault.policy_id() != self.policy_id {
            return Err(VaultError::BadKeys("another policy identifier".into()));
        }
        if vault.commitment_bytes() != self.commitment {
            return Err(VaultError::BadKeys("another commitment".into()));
        }
        if self.policy.is_some_and(|policy| policy.rules().is_none()) {
            return Err(VaultError::BadKeys("unknown spending policy".into()));
        }
        Ok(vault)
    }

    pub fn earlier_vaults(&self) -> Result<Vec<Vault>, VaultError> {
        let bad = |error: &dyn core::fmt::Display| VaultError::BadKeys(error.to_string());
        let network = ZafeNetwork::from_name(&self.network)
            .ok_or_else(|| bad(&"unknown network"))?
            .network_type();
        let vaults = self
            .earlier
            .iter()
            .map(|policy| Vault::from_policy_bytes(network, policy).map_err(|error| bad(&error)))
            .collect::<Result<Vec<_>, _>>()?;
        let sets: Vec<u32> = vaults.iter().map(Vault::set).chain([self.set]).collect();
        if !sets.windows(2).all(|pair| pair[0] < pair[1])
            || self.sets_used < self.set
            || self.sets_limit < self.sets_used
        {
            return Err(bad(&"the earlier member sets are out of order"));
        }
        if self.previous.is_some() == vaults.is_empty() {
            return Err(bad(&"the earlier member sets are missing"));
        }
        Ok(vaults)
    }

    pub fn policies(&self) -> Result<Vec<Vec<u8>>, VaultError> {
        let mut policies = self.earlier.clone();
        policies.push(self.vault()?.policy_bytes());
        Ok(policies)
    }

    pub fn member(&self, sig_pk: &[u8; 32]) -> Option<&MemberInfo> {
        self.members.iter().find(|m| &m.identity.sig_pk == sig_pk)
    }

    pub fn member_identities(&self) -> Vec<IdentityPublic> {
        self.members.iter().map(|m| m.identity).collect()
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum VaultEvent {
    Created {
        descriptor: VaultDescriptor,
        signatures: Vec<([u8; 32], Vec<u8>)>,
    },
    Name {
        name: String,
    },
    BackupVerified {
        epoch: u32,
        at: u64,
    },
    VaultMoved {
        target: MoveTarget,
        arrivals: Vec<([u8; 32], Vec<u8>)>,
        at: u64,
    },
    Payment {
        pczt: Vec<u8>,
        purpose: Purpose,
        replaces: Vec<[u8; 32]>,
        cancel: Option<Vec<u8>>,
        at: u64,
    },
    Approval {
        record: RecordId,
        approval: Vec<u8>,
        cancel: Option<Vec<u8>>,
        at: u64,
    },
    Decline {
        payment: [u8; 32],
        at: u64,
    },
    TakeBack {
        record: RecordId,
        at: u64,
    },
    PolicyChange {
        change: PolicyChangeTerms,
        signature: Vec<u8>,
        at: u64,
    },
    PolicyApproval {
        change: [u8; 32],
        signature: Vec<u8>,
        at: u64,
    },
    KeysAhead {
        first_set: u32,
        keys: Vec<WireKey>,
        signature: Vec<u8>,
    },
    Sent {
        payment: [u8; 32],
        at: u64,
    },
    Cancel {
        record: RecordId,
        signature: Option<Vec<u8>>,
        at: u64,
    },
    ChangeProposed {
        terms: ChangeTerms,
        at: u64,
    },
    ChangeJoined {
        change: [u8; 32],
        joiners: Vec<Joiner>,
        log_key_hash: [u8; 32],
        keys: Vec<([u8; 32], Vec<u8>)>,
        vouch: Vec<u8>,
        at: u64,
    },
    ChangeReady {
        change: [u8; 32],
        member: WireKey,
        signature: Vec<u8>,
    },
    ChangeMove {
        change: [u8; 32],
        pczts: Vec<Vec<u8>>,
        replaces: Vec<[u8; 32]>,
        approval: ChangeSigned,
        at: u64,
    },
    ChangeApproval {
        change: [u8; 32],
        moves: [u8; 32],
        approval: ChangeSigned,
        at: u64,
    },
    ChangeTakeBack {
        change: [u8; 32],
        at: u64,
    },
    ChangeKey {
        change: [u8; 32],
        keys: Vec<([u8; 32], Vec<u8>)>,
    },
    SetsUsed {
        up_to: u32,
    },
    ChangeDecline {
        change: [u8; 32],
        at: u64,
    },
    PolicyDecline {
        change: [u8; 32],
        at: u64,
    },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Room {
    pub label: zafe_proto::MailboxId,
    pub join_token: [u8; 32],
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ChangeTerms {
    pub set: u32,
    pub threshold: u16,
    pub leaving: Vec<[u8; 32]>,
    pub joining: u16,
    pub relay_url: String,
    pub room: Option<Room>,
    pub policy: Option<PolicyTerms>,
}

impl ChangeTerms {
    pub fn id(&self, vault_hash: &[u8; 32]) -> Result<[u8; 32], VaultError> {
        let bytes = postcard::to_allocvec(self).map_err(|_| VaultError::Encoding)?;
        Ok(hash32(PERSONAL_CHANGE, &[vault_hash, &bytes]))
    }
}

pub fn next_vault_id(change: &[u8; 32]) -> zafe_proto::MailboxId {
    change[..16].try_into().expect("16 bytes")
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Joiner {
    pub identity: IdentityPublic,
    pub pq_key: Vec<u8>,
    pub keys: KeyRecord,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ChangeSigned {
    pub statement: Vec<u8>,
    pub payments: Vec<Vec<u8>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Formed {
    pub descriptor: VaultDescriptor,
    pub vault_hash: [u8; 32],
    pub next: NextSet,
    pub joiners: Vec<Joiner>,
    pub log_key_hash: [u8; 32],
    pub keys: Vec<([u8; 32], Vec<u8>)>,
    pub vouch: Vec<u8>,
    pub sent_again: Vec<KeySentAgain>,
    pub ready: Vec<MemberId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KeySentAgain {
    pub from: [u8; 32],
    pub to: [u8; 32],
    pub sealed: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MoveSet {
    pub id: [u8; 32],
    pub index: u64,
    pub author: [u8; 32],
    pub at: u64,
    pub records: Vec<RecordId>,
    pub payments: Vec<TxId>,
    pub replaces: Vec<TxId>,
    pub approvers: Vec<MemberId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoggedChange {
    pub id: [u8; 32],
    pub index: u64,
    pub author: [u8; 32],
    pub at: u64,
    pub terms: ChangeTerms,
    pub formed: Option<Formed>,
    pub moves: Vec<MoveSet>,
    pub declined: Vec<([u8; 32], u64)>,
    pub taken_back: bool,
}

impl LoggedChange {
    pub fn approved(&self, required: u8) -> Option<&MoveSet> {
        self.moves
            .iter()
            .find(|moves| moves.approvers.len() >= usize::from(required))
    }

    pub fn signed_by_another(&self, proposer: &MemberId) -> bool {
        self.moves
            .iter()
            .any(|moves| moves.approvers.iter().any(|member| member != proposer))
    }

    pub fn stays(&self, sig_pk: &[u8; 32]) -> bool {
        !self.terms.leaving.contains(sig_pk)
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PayeeTerms {
    pub address: String,
    pub amount: u64,
    pub memo: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Purpose {
    Pay(Vec<PayeeTerms>),
    ToOurselves,
    Move { change: [u8; 32] },
    FromOld { set: u32 },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PolicyChangeTerms {
    pub replaces: [u8; 32],
    pub policy: Option<PolicyTerms>,
    pub starts_at: Option<u32>,
}

impl PolicyChangeTerms {
    pub fn of(change: &PolicyChange) -> Self {
        Self {
            replaces: change.replaces,
            policy: change.rules.map(PolicyTerms::from),
            starts_at: match change.starts {
                Starts::AtOnce => None,
                Starts::AtHeight(height) => Some(height),
            },
        }
    }

    pub fn change(&self, vault_id: [u8; 32]) -> Option<PolicyChange> {
        Some(PolicyChange {
            vault_id,
            replaces: self.replaces,
            rules: match self.policy {
                Some(policy) => Some(policy.rules()?),
                None => None,
            },
            starts: self.starts_at.map_or(Starts::AtOnce, Starts::AtHeight),
        })
    }
}

struct ProposedMove {
    author: [u8; 32],
    change: [u8; 32],
    pczts: Vec<Vec<u8>>,
    replaces: Vec<[u8; 32]>,
    at: u64,
}

struct Proposed {
    author: [u8; 32],
    pczt: Vec<u8>,
    purpose: Purpose,
    replaces: Vec<[u8; 32]>,
    cancel: Option<Vec<u8>>,
    at: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReadyCancel {
    pub id: TxId,
    pub pczt: Vec<u8>,
    pub coins: Vec<CoinId>,
    pub signatures: Vec<Approval>,
    pub asked_by: Option<[u8; 32]>,
}

impl ReadyCancel {
    fn read(pczt: Vec<u8>, payment: &Live, vault: &Vault) -> Option<Self> {
        let live = read_live(&pczt, vault, &[vault], payment.proposer, &[], payment.order).ok()?;
        let undoes_it = !live.waits
            && live.outflow == 0
            && live.expiry == payment.expiry
            && live.coins.len() == 1
            && payment.holds(live.coins[0], live.values[0]);
        undoes_it.then_some(Self {
            id: live.id,
            pczt,
            coins: live.coins,
            signatures: Vec::new(),
            asked_by: None,
        })
    }

    pub fn is_signed_by(&self, member: &MemberId) -> bool {
        self.signatures
            .iter()
            .any(|signature| signature.member == *member)
    }

    fn accepts(&self, signature: &Approval, vault: &Vault) -> bool {
        Pczt::parse(&self.pczt)
            .ok()
            .and_then(|pczt| Tally::new(&pczt, vault).ok())
            .is_some_and(|tally| tally.is_valid(signature))
    }

    fn add(&mut self, signature: Approval) {
        if !self.is_signed_by(&signature.member) {
            self.signatures.push(signature);
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoggedPayment {
    pub record: RecordId,
    pub index: u64,
    pub author: [u8; 32],
    pub at: u64,
    pub pczt: Vec<u8>,
    pub purpose: Purpose,
    pub replaces: Vec<TxId>,
    pub approvals: Vec<Approval>,
    pub declined: Vec<[u8; 32]>,
    pub taken_back: bool,
    pub sent: Option<u64>,
    pub cancel: Option<ReadyCancel>,
    pub steps: Vec<Step>,
    pub live: Live,
    pub vault: Arc<Vault>,
    pub held_at: Option<u64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StepKind {
    Approved,
    Declined,
    CancelAsked,
    CancelSigned,
    TakenBack,
    Sent,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Step {
    pub kind: StepKind,
    pub author: [u8; 32],
    pub at: u64,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LoggedTransaction {
    pub records: Vec<RecordId>,
    pub cancel_asked_by: Option<[u8; 32]>,
    pub declined: Vec<[u8; 32]>,
    pub approved_by: Vec<([u8; 32], u64)>,
}

impl LoggedTransaction {
    fn is_approved_by(&self, member: &[u8; 32]) -> bool {
        self.approved_by.iter().any(|(known, _)| known == member)
    }
}

impl LoggedPayment {
    pub fn is_a_move(&self) -> bool {
        matches!(self.purpose, Purpose::Move { .. })
    }

    pub fn fee(&self) -> Option<u64> {
        let pczt = Pczt::parse(&self.pczt).ok()?;
        pczt.global().fee().map(u64::from)
    }

    fn note_hold(&mut self, index: u64) {
        let required = usize::from(self.vault.required());
        let signed_by_another = self.live.approved_by_another();
        let is_held = self.cancel.as_ref().is_some_and(|cancel| {
            cancel.signatures.len() >= required || (cancel.asked_by.is_some() && signed_by_another)
        });
        if is_held {
            self.held_at.get_or_insert(index);
        }
        self.live.stays_out_of_moves = self.held_at.is_some();
    }

    fn ask_to_cancel(&mut self, author: [u8; 32]) {
        if let Some(cancel) = &mut self.cancel {
            cancel.asked_by.get_or_insert(author);
        }
    }

    fn sign(&mut self, approval: Approval) {
        if !self.live.approvers.contains(&approval.member) {
            self.live.approvers.push(approval.member);
            self.approvals.push(approval);
        }
    }

    pub fn is_fully_approved(&self) -> bool {
        self.live.approvers.len() >= usize::from(self.vault.required())
    }

    pub fn held_before(&self, index: u64) -> bool {
        self.is_fully_approved() || self.held_at.is_some_and(|held| held < index)
    }

    fn note(&mut self, kind: StepKind, author: [u8; 32], at: u64) {
        self.steps.push(Step { kind, author, at });
    }

    pub fn is_taken_back(&self) -> bool {
        self.taken_back && !self.live.approved_by_another()
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancel
            .as_ref()
            .is_some_and(|cancel| cancel.asked_by.is_some())
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoggedPolicyChange {
    pub index: u64,
    pub author: [u8; 32],
    pub at: u64,
    pub change: PolicyChange,
    pub signatures: Vec<StatementSignature>,
    pub approved_at: Vec<([u8; 32], u64)>,
    pub declined: Vec<([u8; 32], u64)>,
    pub accepted: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Moved {
    pub index: u64,
    pub target: MoveTarget,
    pub author: [u8; 32],
    pub arrived: Vec<[u8; 32]>,
    pub at: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BackupRecord {
    pub epoch: u32,
    pub at: u64,
}

pub const MAX_NAME_CHARS: usize = 32;

pub fn unnamed(member: &[u8; 32]) -> String {
    hex::encode(&member[..4])
}

pub fn valid_name(name: &str) -> bool {
    name.trim() == name
        && name.chars().count() <= MAX_NAME_CHARS
        && !name.chars().any(char::is_control)
}

pub const MAX_VAULT_NAME_CHARS: usize = 64;

pub fn valid_vault_name(name: &str) -> bool {
    let reorders_or_breaks =
        |c: char| matches!(c, '\u{2028}'..='\u{202E}' | '\u{2066}'..='\u{2069}');
    name.trim() == name
        && !name.is_empty()
        && name.chars().count() <= MAX_VAULT_NAME_CHARS
        && !name
            .chars()
            .any(|c| c.is_control() || reorders_or_breaks(c))
        && hides_nothing(name)
}

impl From<DecodeError> for VaultError {
    fn from(e: DecodeError) -> Self {
        match e {
            DecodeError::Unsupported(v) => VaultError::UnsupportedVersion(v),
            DecodeError::Malformed(_) => VaultError::Encoding,
        }
    }
}

impl VaultEvent {
    pub fn to_bytes(&self) -> Result<Vec<u8>, VaultError> {
        Ok(version::encode(Format::VaultEvent, self)?)
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, VaultError> {
        Ok(version::decode(Format::VaultEvent, bytes)?)
    }
}

fn own_signature(index: u64, own_key: &MemberKey, bytes: &[u8]) -> Result<Approval, VaultError> {
    Approval::decode(bytes)
        .ok()
        .filter(|approval| approval.member == own_key.public_key)
        .ok_or(VaultError::BadApproval(index))
}

fn note_decline(
    index: u64,
    declined: &mut Vec<([u8; 32], u64)>,
    (author, at): ([u8; 32], u64),
) -> Result<(), VaultError> {
    if declined.iter().any(|(who, _)| *who == author) {
        return Err(VaultError::AlreadyDeclined(index));
    }
    declined.push((author, at));
    Ok(())
}

#[derive(Clone, Debug)]
pub struct VaultState {
    pub descriptor: VaultDescriptor,
    pub applied: u64,
    pub ignored: Vec<(u64, VaultError)>,
    pub names: BTreeMap<[u8; 32], String>,
    pub backups: BTreeMap<[u8; 32], BackupRecord>,
    pub moves: Vec<Moved>,
    pub entry_hashes: Vec<[u8; 32]>,
    pub vault: Arc<Vault>,
    pub vault_hash: [u8; 32],
    pub payments: BTreeMap<RecordId, Arc<LoggedPayment>>,
    pub transactions: BTreeMap<[u8; 32], LoggedTransaction>,
    pub policy: RuleBook,
    pub policy_changes: Vec<LoggedPolicyChange>,
    pub keys_ahead: KeysAhead,
    pub earlier: Vec<Arc<Vault>>,
    pub changes: Vec<LoggedChange>,
    pub sets_used: u32,
}

impl VaultState {
    pub fn replay(entries: &[LogEntry], key: &LogKey) -> Result<Self, VaultError> {
        let (first, rest) = entries.split_first().ok_or(VaultError::NotCreatedFirst)?;
        let event = VaultEvent::from_bytes(
            &first
                .decrypt(key)
                .map_err(|_| VaultError::Undecryptable(first.header.index))?,
        )?;
        let VaultEvent::Created {
            descriptor,
            signatures,
        } = event
        else {
            return Err(VaultError::NotCreatedFirst);
        };
        version::check(Format::Descriptor, descriptor.version)?;
        if descriptor.member(&first.header.author).is_none() {
            return Err(VaultError::NotAMember(first.header.index));
        }
        check_descriptor_signatures(&descriptor, &signatures, &first.header.author)?;
        let vault = descriptor.vault()?;
        let earlier = descriptor.earlier_vaults()?;
        let vault_hash = descriptor.hash()?;
        let mut keys_ahead = KeysAhead::default();
        for member in &descriptor.members {
            let keys = member.keys.keys_ahead().unwrap_or_default();
            keys_ahead
                .announce(&member.keys.member_key(), &keys)
                .map_err(|error| VaultError::BadKeys(error.to_string()))?;
        }
        let rules = descriptor.policy.and_then(|policy| policy.rules());
        let names = descriptor
            .members
            .iter()
            .filter(|member| member.name != unnamed(&member.identity.sig_pk))
            .map(|member| (member.identity.sig_pk, member.name.clone()))
            .collect();
        let mut state = VaultState {
            vault: Arc::new(vault),
            vault_hash,
            payments: BTreeMap::new(),
            transactions: BTreeMap::new(),
            policy: RuleBook::new(vault_hash, rules),
            policy_changes: Vec::new(),
            keys_ahead,
            earlier: earlier.into_iter().map(Arc::new).collect(),
            changes: Vec::new(),
            sets_used: descriptor.sets_used.max(descriptor.set),
            descriptor,
            applied: first.header.index + 1,
            ignored: Vec::new(),
            names,
            backups: BTreeMap::new(),
            moves: Vec::new(),
            entry_hashes: Vec::new(),
        };
        state.record_hash(first);
        for entry in rest {
            state.apply_entry(entry, key);
        }
        Ok(state)
    }

    pub fn apply_entry(&mut self, entry: &LogEntry, key: &LogKey) {
        let index = entry.header.index;
        self.record_hash(entry);
        let result = entry
            .decrypt(key)
            .map_err(|_| VaultError::Undecryptable(index))
            .and_then(|bytes| VaultEvent::from_bytes(&bytes))
            .and_then(|event| self.apply(index, entry.header.author, event));
        if let Err(e) = result {
            self.ignored.push((index, e));
        }
        self.applied = index + 1;
    }

    fn record_hash(&mut self, entry: &LogEntry) {
        if entry.header.index == self.entry_hashes.len() as u64 {
            if let Ok(hash) = entry.hash() {
                self.entry_hashes.push(hash);
            }
        }
    }

    pub fn moved(&self) -> Option<&Moved> {
        self.moves.last()
    }

    pub fn switch_threshold(&self) -> usize {
        moves::switch_threshold(
            self.descriptor.members.len(),
            usize::from(self.descriptor.threshold),
        )
    }

    pub fn newer_version_entries(&self) -> usize {
        self.ignored
            .iter()
            .filter(|(_, e)| matches!(e, VaultError::UnsupportedVersion(v) if v.is_newer()))
            .count()
    }

    pub fn check(&self, author: [u8; 32], event: &VaultEvent) -> Result<(), VaultError> {
        self.clone().apply(self.applied, author, event.clone())
    }

    pub fn apply(
        &mut self,
        index: u64,
        author: [u8; 32],
        event: VaultEvent,
    ) -> Result<(), VaultError> {
        let Some(member) = self.descriptor.member(&author) else {
            return Err(VaultError::NotAMember(index));
        };
        let own_key = member.keys.member_key();
        match event {
            VaultEvent::Created { .. } => return Err(VaultError::DuplicateCreated),
            VaultEvent::Name { name } => {
                if !valid_name(&name) {
                    return Err(VaultError::BadName(index));
                }
                if name.is_empty() {
                    self.names.remove(&author);
                } else {
                    self.names.insert(author, name);
                }
            }
            VaultEvent::BackupVerified { epoch, at } => {
                if epoch != self.descriptor.epoch {
                    return Err(VaultError::BadBackup(index));
                }
                self.backups.insert(author, BackupRecord { epoch, at });
            }
            VaultEvent::VaultMoved {
                target,
                arrivals,
                at,
            } => {
                let arrived = self.check_move(index, &target, &arrivals, at)?;
                self.moves.push(Moved {
                    index,
                    target,
                    author,
                    arrived,
                    at,
                });
            }
            VaultEvent::Payment {
                pczt,
                purpose,
                replaces,
                cancel,
                at,
            } => {
                let proposed = Proposed {
                    author,
                    pczt,
                    purpose,
                    replaces,
                    cancel,
                    at,
                };
                self.add_payment(index, &own_key, proposed)?;
            }
            VaultEvent::Approval {
                record,
                approval,
                cancel,
                at,
            } => {
                let approval =
                    Approval::decode(&approval).map_err(|_| VaultError::BadApproval(index))?;
                let signer = self.signer_of(index, &author, &record)?;
                if approval.member != signer.public_key {
                    return Err(VaultError::BadApproval(index));
                }
                let cancel = cancel
                    .map(|bytes| own_signature(index, &signer, &bytes))
                    .transpose()?;
                self.add_approval(index, (author, at), &record, approval, cancel)?;
            }
            VaultEvent::Cancel {
                record,
                signature,
                at,
            } => {
                let signature = signature
                    .map(|bytes| own_signature(index, &own_key, &bytes))
                    .transpose()?;
                self.ask_to_cancel(index, (author, at), &record, signature)?;
            }
            VaultEvent::Decline { payment, at } => {
                self.decline(index, (author, at), &payment)?;
            }
            VaultEvent::TakeBack { record, at } => {
                self.signer_of(index, &author, &record)?;
                let can_go = self
                    .payments
                    .get(&record)
                    .is_some_and(|payment| self.can_be_taken_back(payment, &author));
                if !can_go {
                    return Err(VaultError::CannotTakeBack(index));
                }
                let payment = self.record_mut(index, &record)?;
                payment.taken_back = true;
                payment.note(StepKind::TakenBack, author, at);
            }
            VaultEvent::PolicyChange {
                change,
                signature,
                at,
            } => {
                let bad = VaultError::BadPolicyChange(index);
                let change = change.change(self.vault_hash).ok_or(bad.clone())?;
                let hash = change.hash();
                let is_known = self
                    .policy_changes
                    .iter()
                    .any(|known| known.change.hash() == hash);
                if is_known || change.replaces != self.policy.head() {
                    return Err(bad);
                }
                self.policy_changes.push(LoggedPolicyChange {
                    index,
                    author,
                    at,
                    change,
                    signatures: Vec::new(),
                    approved_at: Vec::new(),
                    declined: Vec::new(),
                    accepted: false,
                });
                if let Err(error) =
                    self.sign_policy_change(index, (&author, at), &own_key, &hash, signature)
                {
                    self.policy_changes.pop();
                    return Err(error);
                }
            }
            VaultEvent::PolicyApproval {
                change,
                signature,
                at,
            } => self.sign_policy_change(index, (&author, at), &own_key, &change, signature)?,
            VaultEvent::KeysAhead {
                first_set,
                keys,
                signature,
            } => {
                let bad = || VaultError::BadKeysAhead(index);
                let keys = (first_set..)
                    .zip(&keys)
                    .map(|(set, key)| MemberKey {
                        seed_fingerprint: own_key.seed_fingerprint,
                        set,
                        public_key: key.0,
                    })
                    .collect::<Vec<_>>();
                let signature = StatementSignature {
                    member: own_key.public_key,
                    signature,
                };
                self.keys_ahead
                    .top_up(&self.vault_hash, &own_key, &keys, &signature)
                    .map_err(|_| bad())?;
            }
            VaultEvent::Sent { payment, at } => {
                let approved: Vec<RecordId> = self
                    .records_of(&TxId::from_bytes(payment))
                    .filter(|known| known.is_fully_approved())
                    .map(|known| known.record)
                    .collect();
                if approved.is_empty() {
                    return Err(match self.transactions.contains_key(&payment) {
                        true => VaultError::NotApproved(index),
                        false => VaultError::UnknownPayment(index),
                    });
                }
                for record in approved {
                    let payment = self.record_mut(index, &record)?;
                    if payment.sent.is_none() {
                        payment.sent = Some(at);
                        payment.note(StepKind::Sent, author, at);
                    }
                }
            }
            VaultEvent::ChangeProposed { terms, at } => {
                self.propose_change(index, author, terms, at)?;
            }
            VaultEvent::ChangeJoined {
                change,
                joiners,
                log_key_hash,
                keys,
                vouch,
                ..
            } => {
                let sealed = SealedKeys {
                    log_key_hash,
                    keys,
                    vouch,
                };
                self.form_change(index, &author, &change, joiners, sealed)?;
            }
            VaultEvent::ChangeReady {
                change,
                member,
                signature,
            } => {
                let formed = self.formed_mut(index, &change)?;
                let signature = StatementSignature {
                    member: member.0,
                    signature,
                };
                let vault_hash = formed.vault_hash;
                if !is_ready(
                    formed.next.vault(),
                    &vault_hash,
                    &formed.log_key_hash,
                    &signature,
                ) {
                    return Err(VaultError::BadChange(index, "not ready".into()));
                }
                if formed.ready.contains(&member.0) {
                    return Err(VaultError::AlreadyApproved(index));
                }
                formed.ready.push(member.0);
            }
            VaultEvent::ChangeMove {
                change,
                pczts,
                replaces,
                approval,
                at,
            } => {
                let proposed = ProposedMove {
                    author,
                    change,
                    pczts,
                    replaces,
                    at,
                };
                self.add_move(index, &own_key, proposed, &approval)?;
            }
            VaultEvent::ChangeApproval {
                change,
                moves,
                approval,
                ..
            } => self.approve_change(index, &own_key, &change, &moves, &approval)?,
            VaultEvent::SetsUsed { up_to } => {
                if up_to <= self.sets_used || up_to > self.descriptor.sets_limit {
                    return Err(VaultError::BadChange(index, "the set numbers used".into()));
                }
                self.sets_used = up_to;
            }
            VaultEvent::ChangeDecline { change, at } => {
                let position = self.change_position(index, &change)?;
                let logged = &mut self.changes[position];
                if logged.taken_back {
                    return Err(VaultError::BadChange(index, "taken back".into()));
                }
                note_decline(index, &mut logged.declined, (author, at))?;
            }
            VaultEvent::PolicyDecline { change, at } => {
                let head = self.policy.head();
                let logged = self
                    .policy_changes
                    .iter_mut()
                    .find(|logged| logged.change.hash() == change)
                    .ok_or(VaultError::BadPolicyChange(index))?;
                if logged.approved_at.iter().any(|(who, _)| *who == author) {
                    return Err(VaultError::AlreadyApproved(index));
                }
                if logged.change.replaces != head {
                    return Err(VaultError::BadPolicyChange(index));
                }
                note_decline(index, &mut logged.declined, (author, at))?;
            }
            VaultEvent::ChangeKey { change, keys } => {
                let position = self.change_position(index, &change)?;
                let stays = |pk: &[u8; 32]| {
                    self.descriptor.member(pk).is_some() && self.changes[position].stays(pk)
                };
                let fits = keys.len() <= usize::from(crate::node::MAX_MEMBERS)
                    && stays(&author)
                    && keys.iter().all(|(to, _)| stays(to) && *to != author);
                if !fits {
                    return Err(VaultError::BadChange(
                        index,
                        "the log key goes only from one staying member to another".into(),
                    ));
                }
                let formed = self.formed_mut(index, &change)?;
                let mut is_new = false;
                for (to, sealed) in keys {
                    let is_known = formed
                        .sent_again
                        .iter()
                        .any(|sent| sent.from == author && sent.to == to);
                    if !is_known {
                        is_new = true;
                        formed.sent_again.push(KeySentAgain {
                            from: author,
                            to,
                            sealed,
                        });
                    }
                }
                if !is_new {
                    return Err(VaultError::BadChange(
                        index,
                        "this member sent these members the log key before".into(),
                    ));
                }
            }
            VaultEvent::ChangeTakeBack { change, .. } => {
                let position = self.change_position(index, &change)?;
                let logged = &mut self.changes[position];
                if logged.author != author || logged.signed_by_another(&own_key.public_key) {
                    return Err(VaultError::CannotTakeChangeBack(index));
                }
                logged.taken_back = true;
                let records: Vec<RecordId> = logged
                    .moves
                    .iter()
                    .flat_map(|moves| moves.records.clone())
                    .collect();
                for record in records {
                    self.record_mut(index, &record)?.taken_back = true;
                }
            }
        }
        Ok(())
    }

    fn record_mut(
        &mut self,
        index: u64,
        record: &RecordId,
    ) -> Result<&mut LoggedPayment, VaultError> {
        self.payments
            .get_mut(record)
            .map(Arc::make_mut)
            .ok_or(VaultError::UnknownPayment(index))
    }

    fn transaction_mut(
        &mut self,
        index: u64,
        id: &[u8; 32],
    ) -> Result<&mut LoggedTransaction, VaultError> {
        self.transactions
            .get_mut(id)
            .ok_or(VaultError::UnknownPayment(index))
    }

    fn add_record(&mut self, mut payment: LoggedPayment) {
        let transaction = self
            .transactions
            .entry(*payment.live.id.as_ref())
            .or_default();
        transaction.records.push(payment.record);
        if !payment.is_a_move() {
            payment.declined = transaction.declined.clone();
            if let Some(asked_by) = transaction.cancel_asked_by {
                payment.ask_to_cancel(asked_by);
            }
        }
        self.payments.insert(payment.record, Arc::new(payment));
    }

    pub fn records_of(&self, id: &TxId) -> impl Iterator<Item = &Arc<LoggedPayment>> {
        self.transactions
            .get(id.as_ref())
            .into_iter()
            .flat_map(|transaction| &transaction.records)
            .filter_map(|record| self.payments.get(record))
    }

    pub(crate) fn moves_with_consent(&self, id: &TxId) -> bool {
        self.records_of(id)
            .any(|known| known.is_a_move() && known.is_fully_approved())
    }

    pub fn can_be_taken_back(&self, payment: &LoggedPayment, author: &[u8; 32]) -> bool {
        let is_only_theirs = |known: &Arc<LoggedPayment>| known.author == *author;
        payment.author == *author
            && matches!(payment.purpose, Purpose::Pay(_))
            && self.records_of(&payment.live.id).all(is_only_theirs)
            && self
                .transactions
                .get(payment.live.id.as_ref())
                .is_some_and(|known| known.approved_by.iter().all(|(who, _)| who == author))
    }

    pub fn agreed_to_stop(&self, stopper: &TxId, id: &TxId) -> bool {
        let Some(known) = self.transactions.get(stopper.as_ref()) else {
            return false;
        };
        self.records_of(stopper).any(|record| {
            let after = known.approved_by.iter();
            let after = after.filter(|(_, index)| *index > record.index).count();
            record.purpose == Purpose::ToOurselves
                && record.replaces.contains(id)
                && after >= usize::from(record.vault.required())
        })
    }

    pub fn moved_by<'a>(
        &'a self,
        moves: &'a MoveSet,
    ) -> impl Iterator<Item = &'a Arc<LoggedPayment>> {
        moves
            .records
            .iter()
            .filter_map(|record| self.payments.get(record))
    }

    fn all_share_a_coin(&self, ids: &[TxId], coins: &[CoinId]) -> bool {
        ids.iter().all(|id| {
            self.records_of(id)
                .next()
                .is_some_and(|known| known.live.shares_a_coin(coins))
        })
    }

    fn ask_to_cancel(
        &mut self,
        index: u64,
        (author, at): ([u8; 32], u64),
        record: &RecordId,
        signature: Option<Approval>,
    ) -> Result<(), VaultError> {
        let vault = self.vault.clone();
        let payment = self
            .payments
            .get(record)
            .ok_or(VaultError::UnknownPayment(index))?;
        let cancel = payment
            .cancel
            .as_ref()
            .ok_or(VaultError::CannotCancel(index))?;
        let is_valid = signature
            .as_ref()
            .is_none_or(|signature| cancel.accepts(signature, &vault));
        if !is_valid {
            return Err(VaultError::BadApproval(index));
        }
        let id = *payment.live.id.as_ref();
        let transaction = self.transaction_mut(index, &id)?;
        let is_first = transaction.cancel_asked_by.is_none();
        transaction.cancel_asked_by.get_or_insert(author);
        let records = match is_first {
            true => transaction.records.clone(),
            false => Vec::new(),
        };
        if let Some(signature) = signature {
            let payment = self.record_mut(index, record)?;
            if let Some(cancel) = &mut payment.cancel {
                cancel.add(signature);
            }
            if !is_first {
                payment.note(StepKind::CancelSigned, author, at);
                payment.note_hold(index);
            }
        }
        for record in records {
            let payment = self.record_mut(index, &record)?;
            if payment.cancel.is_some() {
                payment.ask_to_cancel(author);
                payment.note(StepKind::CancelAsked, author, at);
                payment.note_hold(index);
            }
        }
        Ok(())
    }

    pub(crate) fn note_kept_cancels(&mut self, me: [u8; 32], is_kept: impl Fn(&TxId) -> bool) {
        for payment in self.payments.values_mut() {
            let is_news = payment
                .cancel
                .as_ref()
                .is_some_and(|cancel| cancel.asked_by.is_none() && is_kept(&cancel.id));
            if is_news {
                Arc::make_mut(payment).ask_to_cancel(me);
            }
        }
    }

    fn decline(
        &mut self,
        index: u64,
        (author, at): ([u8; 32], u64),
        id: &[u8; 32],
    ) -> Result<(), VaultError> {
        let transaction = self
            .transactions
            .get(id)
            .ok_or(VaultError::UnknownPayment(index))?;
        if transaction.is_approved_by(&author) {
            return Err(VaultError::AlreadyApproved(index));
        }
        if transaction.declined.contains(&author) {
            return Ok(());
        }
        let records: Vec<RecordId> = self
            .records_of(&TxId::from_bytes(*id))
            .filter(|known| !known.is_a_move())
            .map(|known| known.record)
            .collect();
        let first = records.first().ok_or(VaultError::PartOfAChange(index))?;
        self.signer_of(index, &author, first)?;
        self.transaction_mut(index, id)?.declined.push(author);
        for record in records {
            let payment = self.record_mut(index, &record)?;
            payment.declined.push(author);
            payment.note(StepKind::Declined, author, at);
        }
        Ok(())
    }

    fn key_in(&self, author: &[u8; 32], vault: &Vault) -> Option<MemberKey> {
        let fingerprint = self.descriptor.member(author)?.keys.seed_fingerprint;
        vault
            .members()
            .iter()
            .find(|member| member.seed_fingerprint == fingerprint)
            .copied()
    }

    fn signer_of(
        &self,
        index: u64,
        author: &[u8; 32],
        record: &RecordId,
    ) -> Result<MemberKey, VaultError> {
        let payment = self
            .payments
            .get(record)
            .ok_or(VaultError::UnknownPayment(index))?;
        if payment.is_a_move() {
            return Err(VaultError::PartOfAChange(index));
        }
        self.key_in(author, &payment.vault)
            .ok_or(VaultError::BadApproval(index))
    }

    fn change_position(&self, index: u64, id: &[u8; 32]) -> Result<usize, VaultError> {
        self.changes
            .iter()
            .position(|change| change.id == *id)
            .ok_or(VaultError::UnknownChange(index))
    }

    fn formed_mut(&mut self, index: u64, id: &[u8; 32]) -> Result<&mut Formed, VaultError> {
        let position = self.change_position(index, id)?;
        let change = &mut self.changes[position];
        if change.taken_back {
            return Err(VaultError::BadChange(index, "taken back".into()));
        }
        change
            .formed
            .as_mut()
            .ok_or_else(|| VaultError::BadChange(index, "nobody has joined yet".into()))
    }

    pub fn change(&self, id: &[u8; 32]) -> Option<&LoggedChange> {
        self.changes.iter().find(|change| change.id == *id)
    }

    fn propose_change(
        &mut self,
        index: u64,
        author: [u8; 32],
        terms: ChangeTerms,
        at: u64,
    ) -> Result<(), VaultError> {
        let bad = |why: &str| VaultError::BadChange(index, why.into());
        let members = &self.descriptor.members;
        let mut leaving = terms.leaving.clone();
        leaving.sort();
        leaving.dedup();
        if leaving.len() != terms.leaving.len()
            || leaving.contains(&author)
            || leaving
                .iter()
                .any(|pk| self.descriptor.member(pk).is_none())
        {
            return Err(bad("who leaves"));
        }
        let staying = members.len() - leaving.len();
        let size = staying + usize::from(terms.joining);
        let fits = u16::try_from(size).is_ok_and(|size| {
            (crate::node::MIN_MEMBERS..=crate::node::MAX_MEMBERS).contains(&size)
                && (crate::node::MIN_THRESHOLD..=size).contains(&terms.threshold)
        });
        if !fits {
            return Err(bad("the new size"));
        }
        let changes = !leaving.is_empty()
            || terms.joining > 0
            || terms.threshold != self.descriptor.threshold;
        if !changes {
            return Err(bad("nothing changes"));
        }
        if self.sets_used.checked_add(1) != Some(terms.set) {
            return Err(bad("the set number"));
        }
        let proposed = self
            .changes
            .iter()
            .filter(|change| change.author == author)
            .count();
        if u32::try_from(proposed).map_or(true, |proposed| proposed >= MOST_PROPOSALS_EACH) {
            return Err(bad("this member proposed too many changes of this vault"));
        }
        if terms.room.is_some() != (terms.joining > 0) {
            return Err(bad("the room"));
        }
        if moves::normalize_relay_url(&terms.relay_url).as_deref() != Some(&terms.relay_url) {
            return Err(bad("the server"));
        }
        if terms.policy.is_some_and(|policy| policy.rules().is_none()) {
            return Err(bad("the spending policy"));
        }
        let id = terms.id(&self.vault_hash)?;
        if self.change(&id).is_some() {
            return Err(bad("proposed before"));
        }
        self.sets_used = terms.set;
        self.changes.push(LoggedChange {
            id,
            index,
            author,
            at,
            terms,
            formed: None,
            moves: Vec::new(),
            declined: Vec::new(),
            taken_back: false,
        });
        Ok(())
    }

    fn form_change(
        &mut self,
        index: u64,
        author: &[u8; 32],
        id: &[u8; 32],
        joiners: Vec<Joiner>,
        sealed: SealedKeys,
    ) -> Result<(), VaultError> {
        let bad = |why: &dyn core::fmt::Display| VaultError::BadChange(index, why.to_string());
        let SealedKeys {
            log_key_hash,
            keys,
            vouch,
        } = sealed;
        let position = self.change_position(index, id)?;
        let change = &self.changes[position];
        if change.author != *author {
            return Err(bad(&"not the proposer's to form"));
        }
        let (descriptor, vault_hash, next) = self.next_vault(index, id, &joiners)?;
        let mut sealed_to: Vec<[u8; 32]> = keys.iter().map(|(pk, _)| *pk).collect();
        sealed_to.sort();
        let mut staying: Vec<[u8; 32]> = self
            .descriptor
            .members
            .iter()
            .map(|member| member.identity.sig_pk)
            .filter(|pk| change.stays(pk))
            .collect();
        staying.sort();
        if sealed_to != staying {
            return Err(bad(
                &"the log key isn't sealed to exactly the staying members",
            ));
        }
        let message = formed_message(id, &vault_hash, &log_key_hash);
        let is_vouched = self
            .descriptor
            .member(author)
            .is_some_and(|proposer| proposer.identity.verify(&message, &vouch).is_ok());
        if !is_vouched {
            return Err(bad(&"the proposer didn't sign the new vault"));
        }
        self.changes[position].formed = Some(Formed {
            descriptor,
            vault_hash,
            next,
            joiners,
            log_key_hash,
            keys,
            vouch,
            sent_again: Vec::new(),
            ready: Vec::new(),
        });
        Ok(())
    }

    pub fn next_vault(
        &self,
        index: u64,
        id: &[u8; 32],
        joiners: &[Joiner],
    ) -> Result<(VaultDescriptor, [u8; 32], NextSet), VaultError> {
        let bad = |why: &dyn core::fmt::Display| VaultError::BadChange(index, why.to_string());
        let position = self.change_position(index, id)?;
        let change = &self.changes[position];
        if change.formed.is_some() || change.taken_back {
            return Err(bad(&"not open to form"));
        }
        let terms = &change.terms;
        if joiners.len() != usize::from(terms.joining) {
            return Err(bad(&"the number of new members"));
        }
        let mut members = Vec::new();
        for member in &self.descriptor.members {
            if terms.leaving.contains(&member.identity.sig_pk) {
                continue;
            }
            let fingerprint = member.keys.seed_fingerprint;
            let key = self
                .keys_ahead
                .key(&fingerprint, terms.set)
                .ok_or_else(|| bad(&"a staying member has no key for this set"))?;
            members.push(MemberInfo {
                identity: member.identity,
                name: self
                    .names
                    .get(&member.identity.sig_pk)
                    .cloned()
                    .unwrap_or_else(|| unnamed(&member.identity.sig_pk)),
                keys: KeyRecord {
                    seed_fingerprint: fingerprint,
                    set: terms.set,
                    key: WireKey(*key),
                    ahead: self
                        .keys_ahead
                        .following(&fingerprint, terms.set)
                        .into_iter()
                        .map(WireKey)
                        .collect(),
                },
                pq_key: member.pq_key.clone(),
            });
        }
        for joiner in joiners {
            let pk = joiner.identity.sig_pk;
            let known = members.iter().any(|m| m.identity.sig_pk == pk)
                || self.descriptor.member(&pk).is_some();
            let fingerprint = joiner.keys.seed_fingerprint;
            let was_a_member = self
                .earlier
                .iter()
                .chain([&self.vault])
                .flat_map(|vault| vault.members())
                .any(|member| member.seed_fingerprint == fingerprint);
            if known
                || was_a_member
                || joiner.keys.set != terms.set
                || crate::pq::PqPublic::from_bytes(&joiner.pq_key).is_err()
            {
                return Err(bad(&"a new member"));
            }
            members.push(MemberInfo {
                identity: joiner.identity,
                name: unnamed(&pk),
                keys: joiner.keys.clone(),
                pq_key: joiner.pq_key.clone(),
            });
        }
        let mut earlier = self.descriptor.earlier.clone();
        earlier.push(self.vault.policy_bytes());
        let mut descriptor = VaultDescriptor {
            vault_id: next_vault_id(id),
            version: version::DESCRIPTOR,
            name: self.descriptor.name.clone(),
            network: self.descriptor.network.clone(),
            threshold: terms.threshold,
            members,
            proposal_expiry_blocks: self.descriptor.proposal_expiry_blocks,
            epoch: self.descriptor.epoch.saturating_add(1),
            set: terms.set,
            policy_id: [0; 32],
            commitment: [0; 32],
            policy: terms.policy,
            previous: Some(self.vault_hash),
            earlier,
            sets_used: self.sets_used,
            sets_limit: self.sets_limit(),
        };
        let vault = descriptor.build_vault().map_err(|error| bad(&error))?;
        descriptor.policy_id = vault.policy_id();
        descriptor.commitment = vault.commitment_bytes();
        let next = NextSet::review(&self.vault, vault, &self.keys_ahead, self.descriptor.set)
            .map_err(|error| bad(&error))?;
        let vault_hash = descriptor.hash()?;
        Ok((descriptor, vault_hash, next))
    }

    pub fn sets_limit(&self) -> u32 {
        let members = u32::try_from(self.descriptor.members.len()).unwrap_or(u32::MAX);
        self.descriptor
            .sets_limit
            .saturating_add(members.saturating_mul(MOST_PROPOSALS_EACH))
    }

    fn read_signed(
        &self,
        index: u64,
        own_key: &MemberKey,
        next_hash: &[u8; 32],
        pczts: &[&[u8]],
        signed: &ChangeSigned,
    ) -> Result<Vec<Approval>, VaultError> {
        let bad = || VaultError::BadApproval(index);
        if signed.payments.len() != pczts.len() {
            return Err(bad());
        }
        let mut approvals = Vec::new();
        for (pczt, bytes) in pczts.iter().zip(&signed.payments) {
            let parsed = Pczt::parse(pczt).map_err(|_| bad())?;
            let tally = Tally::new(&parsed, &self.vault).map_err(|_| bad())?;
            let approval = own_signature(index, own_key, bytes)?;
            if !tally.is_valid(&approval) {
                return Err(bad());
            }
            approvals.push(approval);
        }
        let ids: Vec<TxId> = approvals.iter().map(|approval| approval.payment).collect();
        let statement = StatementSignature {
            member: own_key.public_key,
            signature: signed.statement.clone(),
        };
        if !approves_members(&self.vault, &self.vault_hash, next_hash, &ids, &statement) {
            return Err(bad());
        }
        Ok(approvals)
    }

    fn add_move(
        &mut self,
        index: u64,
        own_key: &MemberKey,
        proposed: ProposedMove,
        signed: &ChangeSigned,
    ) -> Result<(), VaultError> {
        let bad = |why: &str| VaultError::BadChange(index, why.into());
        let ProposedMove {
            author,
            change,
            pczts,
            replaces,
            at,
        } = proposed;
        let formed = self.formed_mut(index, &change)?.clone();
        if pczts.len() > MAX_MOVE_PAYMENTS
            || pczts.iter().any(|pczt| pczt.len() > MAX_PAYMENT_BYTES)
            || replaces
                .iter()
                .any(|id| !self.transactions.contains_key(id))
        {
            return Err(bad("the payments"));
        }
        let slices: Vec<&[u8]> = pczts.iter().map(Vec::as_slice).collect();
        let approvals = self.read_signed(index, own_key, &formed.vault_hash, &slices, signed)?;
        let ids: Vec<TxId> = approvals.iter().map(|approval| approval.payment).collect();
        let is_twice = |(position, id): (usize, &TxId)| ids[..position].contains(id);
        if ids.iter().enumerate().any(is_twice) {
            return Err(VaultError::RepeatedPayment(index));
        }
        let records: Vec<RecordId> = pczts
            .iter()
            .map(|pczt| move_record(&change, pczt))
            .collect();
        let mut moved = Vec::new();
        let mut new = Vec::new();
        for (record, pczt) in records.iter().zip(pczts) {
            if let Some(known) = self.payments.get(record) {
                moved.extend_from_slice(&known.live.coins);
                continue;
            }
            let live = self
                .read_move(&pczt, &formed, own_key.public_key, index)
                .ok_or_else(|| bad("a payment that isn't a move to the new members"))?;
            moved.extend_from_slice(&live.coins);
            new.push(LoggedPayment {
                record: *record,
                index,
                author,
                at,
                pczt,
                purpose: Purpose::Move { change },
                replaces: Vec::new(),
                approvals: Vec::new(),
                declined: Vec::new(),
                taken_back: false,
                sent: None,
                cancel: None,
                steps: Vec::new(),
                live,
                vault: self.vault.clone(),
                held_at: None,
            });
        }
        let replaces: Vec<TxId> = replaces.into_iter().map(TxId::from_bytes).collect();
        if !self.all_share_a_coin(&replaces, &moved) {
            return Err(bad("a payment it names as replaced shares no coin with it"));
        }
        for payment in new {
            self.add_record(payment);
        }
        let id = moves_id(&change, &records);
        let position = self.change_position(index, &change)?;
        let sets = &mut self.changes[position].moves;
        let set = match sets.iter().position(|moves| moves.id == id) {
            Some(known) => known,
            None => {
                sets.push(MoveSet {
                    id,
                    index,
                    author,
                    at,
                    records,
                    payments: ids,
                    replaces: Vec::new(),
                    approvers: Vec::new(),
                });
                sets.len() - 1
            }
        };
        for id in replaces {
            if !sets[set].replaces.contains(&id) {
                sets[set].replaces.push(id);
            }
        }
        self.sign_set(index, position, set, own_key.public_key, approvals)
    }

    fn sign_set(
        &mut self,
        index: u64,
        change: usize,
        set: usize,
        member: MemberId,
        approvals: Vec<Approval>,
    ) -> Result<(), VaultError> {
        let records = self.changes[change].moves[set].records.clone();
        for (record, approval) in records.iter().zip(approvals) {
            self.record_mut(index, record)?.sign(approval);
        }
        let author = self.author_of(&member);
        let change = &mut self.changes[change];
        change.declined.retain(|(who, _)| Some(*who) != author);
        let approvers = &mut change.moves[set].approvers;
        if !approvers.contains(&member) {
            approvers.push(member);
        }
        Ok(())
    }

    fn read_move(
        &self,
        pczt: &[u8],
        formed: &Formed,
        proposer: MemberId,
        order: u64,
    ) -> Option<Live> {
        let ours = [formed.next.vault()];
        let live = read_live(pczt, &self.vault, &ours, proposer, &[], order).ok()?;
        (!live.coins.is_empty() && live.outflow == 0).then_some(live)
    }

    fn approve_change(
        &mut self,
        index: u64,
        own_key: &MemberKey,
        change: &[u8; 32],
        moves: &[u8; 32],
        signed: &ChangeSigned,
    ) -> Result<(), VaultError> {
        let formed = self.formed_mut(index, change)?.clone();
        let position = self.change_position(index, change)?;
        let set = self.changes[position]
            .moves
            .iter()
            .position(|known| known.id == *moves)
            .ok_or(VaultError::UnknownChange(index))?;
        let known = self.changes[position].moves[set].clone();
        if known.approvers.contains(&own_key.public_key) {
            return Err(VaultError::AlreadyApproved(index));
        }
        let logged: Vec<Arc<LoggedPayment>> = self.moved_by(&known).cloned().collect();
        let slices: Vec<&[u8]> = logged
            .iter()
            .map(|payment| payment.pczt.as_slice())
            .collect();
        let approvals = self.read_signed(index, own_key, &formed.vault_hash, &slices, signed)?;
        self.sign_set(index, position, set, own_key.public_key, approvals)
    }

    fn add_payment(
        &mut self,
        index: u64,
        own_key: &MemberKey,
        proposed: Proposed,
    ) -> Result<(), VaultError> {
        let record = payment_record(index, &proposed)?;
        let Proposed {
            author,
            pczt,
            purpose,
            replaces,
            cancel,
            at,
        } = proposed;
        let bad = || VaultError::BadPayment(index);
        if pczt.len() > MAX_PAYMENT_BYTES
            || replaces
                .iter()
                .any(|id| !self.transactions.contains_key(id))
            || matches!(&purpose, Purpose::Pay(payees) if payees.is_empty())
        {
            return Err(bad());
        }
        let (vault, proposer, ours) = match &purpose {
            Purpose::Pay(_) | Purpose::ToOurselves => {
                (self.vault.clone(), *own_key, vec![self.vault.as_ref()])
            }
            Purpose::FromOld { set } => {
                let old = self.earlier.iter().find(|vault| vault.set() == *set);
                let old = old.cloned().ok_or_else(bad)?;
                let signer = self.key_in(&author, &old).ok_or_else(bad)?;
                (old, signer, vec![self.vault.as_ref()])
            }
            Purpose::Move { .. } => return Err(bad()),
        };
        let mut ours = ours;
        ours.push(vault.as_ref());
        let live =
            read_live(&pczt, &vault, &ours, proposer.public_key, &[], index).map_err(|_| bad())?;
        if live.coins.is_empty() {
            return Err(bad());
        }
        let forwards = matches!(purpose, Purpose::FromOld { .. });
        if forwards && (live.outflow != 0 || live.waits) {
            return Err(bad());
        }
        let cancel = match (live.waits, cancel) {
            (false, None) => None,
            (true, Some(cancel)) if cancel.len() <= MAX_PAYMENT_BYTES => {
                Some(ReadyCancel::read(cancel, &live, &self.vault).ok_or_else(bad)?)
            }
            _ => return Err(bad()),
        };

        self.add_record(LoggedPayment {
            record,
            index,
            author,
            at,
            pczt,
            purpose,
            replaces: replaces.into_iter().map(TxId::from_bytes).collect(),
            approvals: Vec::new(),
            declined: Vec::new(),
            taken_back: false,
            sent: None,
            cancel,
            steps: Vec::new(),
            live,
            vault,
            held_at: None,
        });
        Ok(())
    }

    fn add_approval(
        &mut self,
        index: u64,
        (author, at): ([u8; 32], u64),
        record: &RecordId,
        approval: Approval,
        cancel: Option<Approval>,
    ) -> Result<(), VaultError> {
        let payment = self.record_mut(index, record)?;
        if payment.taken_back {
            return Err(VaultError::TakenBack(index));
        }
        if payment.live.approvers.contains(&approval.member) {
            return Err(VaultError::AlreadyApproved(index));
        }
        let signs_the_cancel_too = match (&payment.cancel, &cancel) {
            (None, None) => true,
            (Some(known), Some(signature)) => known.accepts(signature, &payment.vault),
            _ => false,
        };
        let is_valid = Pczt::parse(&payment.pczt)
            .ok()
            .and_then(|pczt| Tally::new(&pczt, &payment.vault).ok())
            .is_some_and(|tally| tally.is_valid(&approval));
        if !signs_the_cancel_too || !is_valid {
            return Err(VaultError::BadApproval(index));
        }
        payment.sign(approval);
        if let (Some(known), Some(signature)) = (&mut payment.cancel, cancel) {
            known.add(signature);
        }
        payment.note_hold(index);
        payment.note(StepKind::Approved, author, at);
        let id = *payment.live.id.as_ref();
        let transaction = self.transaction_mut(index, &id)?;
        if !transaction.is_approved_by(&author) {
            transaction.approved_by.push((author, index));
        }
        if !transaction.declined.contains(&author) {
            return Ok(());
        }
        transaction.declined.retain(|declined| *declined != author);
        for record in transaction.records.clone() {
            let payment = self.record_mut(index, &record)?;
            payment.declined.retain(|declined| *declined != author);
            payment
                .steps
                .retain(|step| step.kind != StepKind::Declined || step.author != author);
        }
        Ok(())
    }

    fn sign_policy_change(
        &mut self,
        index: u64,
        (author, at): (&[u8; 32], u64),
        own_key: &MemberKey,
        hash: &[u8; 32],
        signature: Vec<u8>,
    ) -> Result<(), VaultError> {
        use zafe_bonsai::keys::Statement;
        let bad = || VaultError::BadPolicyChange(index);
        let head = self.policy.head();
        let logged = self
            .policy_changes
            .iter_mut()
            .find(|logged| logged.change.hash() == *hash)
            .ok_or_else(bad)?;
        let signature = StatementSignature {
            member: own_key.public_key,
            signature,
        };
        let is_new = logged
            .signatures
            .iter()
            .all(|known| known.member != signature.member);
        if !is_new {
            return Err(VaultError::AlreadyApproved(index));
        }
        if logged.change.replaces != head
            || !signature.verifies(Statement::PolicyChange, &logged.change.message())
        {
            return Err(bad());
        }
        logged.signatures.push(signature);
        logged.approved_at.push((*author, at));
        logged.declined.retain(|(who, _)| who != author);
        if let Ok(next) = self
            .policy
            .accept(&logged.change, &self.vault, &logged.signatures)
        {
            logged.accepted = true;
            self.policy = next;
        }
        Ok(())
    }

    pub fn payment(&self, id: &TxId) -> Option<&Arc<LoggedPayment>> {
        self.records_of(id).max_by_key(|payment| {
            (
                !payment.is_a_move(),
                payment.is_fully_approved(),
                !payment.is_taken_back(),
                payment.approvals.len(),
                std::cmp::Reverse(payment.index),
            )
        })
    }

    pub fn is_approved(&self, payment: &LoggedPayment) -> bool {
        payment.live.approvers.len() >= usize::from(payment.vault.required())
    }

    pub fn declines_needed(&self) -> usize {
        self.descriptor.members.len() + 1 - usize::from(self.vault.required())
    }

    pub fn is_declined(&self, payment: &LoggedPayment) -> bool {
        payment.declined.len() >= self.declines_needed()
    }

    pub fn still_wants(&self, payment: &LoggedPayment) -> bool {
        !payment.taken_back && !payment.is_cancelled() && !self.is_declined(payment)
    }

    pub fn can_send_cancel(&self, payment: &LoggedPayment) -> bool {
        payment.cancel.as_ref().is_some_and(|cancel| {
            cancel.asked_by.is_some()
                && cancel.signatures.len() >= usize::from(payment.vault.required())
        })
    }

    pub fn payment_cancelled_by(&self, id: &TxId) -> Option<&Arc<LoggedPayment>> {
        self.payments.values().find(|payment| {
            payment
                .cancel
                .as_ref()
                .is_some_and(|cancel| cancel.id == *id)
        })
    }

    pub fn author_of(&self, member: &MemberId) -> Option<[u8; 32]> {
        let fingerprint = self
            .earlier
            .iter()
            .chain([&self.vault])
            .flat_map(|vault| vault.members())
            .find(|known| known.public_key == *member)?
            .seed_fingerprint;
        self.descriptor
            .members
            .iter()
            .find(|known| known.keys.seed_fingerprint == fingerprint)
            .map(|known| known.identity.sig_pk)
    }

    pub fn check_move(
        &self,
        index: u64,
        target: &moves::MoveTarget,
        arrivals: &[([u8; 32], Vec<u8>)],
        at: u64,
    ) -> Result<Vec<[u8; 32]>, VaultError> {
        let bad = || VaultError::BadMove(index);
        if target.vault_id != self.descriptor.vault_id
            || target.base_index >= index
            || self.entry_hashes.get(target.base_index as usize) != Some(&target.base_hash)
            || at > target.expiry
            || at.saturating_add(moves::MOVE_LIFETIME_SECS) < target.expiry
            || moves::normalize_relay_url(&target.relay).as_deref() != Some(target.relay.as_str())
        {
            return Err(bad());
        }
        if self
            .moves
            .iter()
            .any(|m| m.target.move_id == target.move_id || target.base_index < m.index)
        {
            return Err(bad());
        }
        let mut seen = Vec::with_capacity(arrivals.len());
        for (pk, signature) in arrivals {
            let member = self.descriptor.member(pk).ok_or_else(bad)?;
            if seen.contains(pk) || !target.verify(&member.identity, signature) {
                return Err(bad());
            }
            seen.push(*pk);
        }
        if seen.len() < self.switch_threshold() {
            return Err(bad());
        }
        Ok(seen)
    }
}

fn check_descriptor_signatures(
    descriptor: &VaultDescriptor,
    signatures: &[([u8; 32], Vec<u8>)],
    author: &[u8; 32],
) -> Result<(), VaultError> {
    let message = descriptor.signing_message()?;
    let follows_another = descriptor.previous.is_some();
    for member in &descriptor.members {
        if follows_another && member.identity.sig_pk != *author {
            continue;
        }
        let ok = signatures.iter().any(|(pk, sig)| {
            pk == &member.identity.sig_pk && member.identity.verify(&message, sig).is_ok()
        });
        if !ok {
            return Err(VaultError::MissingDescriptorSignature);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeSet;

    use super::*;

    fn proposed() -> Proposed {
        Proposed {
            author: [1; 32],
            pczt: vec![1, 2, 3],
            purpose: Purpose::ToOurselves,
            replaces: Vec::new(),
            cancel: None,
            at: 0,
        }
    }

    #[test]
    fn a_payment_record_is_named_by_everything_in_it() {
        type Edit = fn(&mut Proposed);
        let edits: [Edit; 9] = [
            |_| (),
            |said| said.author[31] ^= 1,
            |said| said.pczt[2] ^= 1,
            |said| said.pczt.push(0),
            |said| said.purpose = Purpose::FromOld { set: 0 },
            |said| said.purpose = Purpose::FromOld { set: 1 },
            |said| said.replaces.push([0; 32]),
            |said| said.cancel = Some(Vec::new()),
            |said| said.cancel = Some(vec![0]),
        ];
        let mut names = BTreeSet::new();
        for edit in edits {
            let mut said = proposed();
            edit(&mut said);
            names.insert(payment_record(5, &said).unwrap());
            names.insert(payment_record(6, &said).unwrap());
        }
        assert_eq!(names.len(), 2 * edits.len());
    }

    #[test]
    fn a_move_record_is_named_by_its_change_and_its_bytes_and_a_set_by_its_records() {
        let (change, other) = ([1; 32], [2; 32]);
        let records = [
            move_record(&change, &[1, 2]),
            move_record(&change, &[1, 3]),
            move_record(&other, &[1, 2]),
        ];
        assert_eq!(BTreeSet::from(records).len(), 3);
        let sets = BTreeSet::from([
            moves_id(&change, &records[..1]),
            moves_id(&change, &records[..2]),
            moves_id(&change, &[records[1], records[0]]),
            moves_id(&other, &records[..1]),
        ]);
        assert_eq!(sets.len(), 4);
    }
}
