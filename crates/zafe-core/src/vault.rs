use std::{collections::BTreeMap, sync::Arc};

use serde::{Deserialize, Serialize};
use zafe_proto::{
    version::{self, DecodeError, Format, UnsupportedVersion},
    IdentityPublic, LogEntry, LogKey,
};

use zafe_bonsai::{
    approve::{read_live, Approval, Tally},
    keys::{MemberId, MemberKey, StatementSignature},
    members::KeysAhead,
    payment::MAX_PAYMENT_BYTES,
    rules::{PolicyChange, RuleBook, Starts},
    spending::{CoinId, Live},
    vault::Vault,
    Pczt, TxId,
};
use zcash_protocol::consensus::Parameters;

use crate::{
    member_keys::{KeyRecord, PolicyTerms, WireKey},
    moves::{self, MoveTarget},
    network::ZafeNetwork,
    node::{Terms, FIRST_SET},
};

const PERSONAL_DESCRIPTOR: &[u8; 16] = b"Zafe_VaultDescr_";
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
    pub birthday_height: u32,
    pub proposal_expiry_blocks: u32,
    pub epoch: u32,
    pub set: u32,
    pub policy_hash: [u8; 32],
    pub policy: Option<PolicyTerms>,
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
            birthday_height: terms.birthday_height,
            proposal_expiry_blocks: terms.proposal_expiry_blocks,
            epoch: 0,
            set: FIRST_SET,
            policy_hash: [0; 32],
            policy: terms.policy,
        };
        descriptor.policy_hash = descriptor.build_vault()?.policy_hash();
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
        if vault.policy_hash() != self.policy_hash {
            return Err(VaultError::BadKeys("another policy hash".into()));
        }
        if self.policy.is_some_and(|policy| policy.rules().is_none()) {
            return Err(VaultError::BadKeys("unknown spending policy".into()));
        }
        Ok(vault)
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
        approval: Vec<u8>,
        cancel: Option<Vec<u8>>,
        at: u64,
    },
    Decline {
        payment: [u8; 32],
        at: u64,
    },
    TakeBack {
        payment: [u8; 32],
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
        payment: [u8; 32],
        signature: Option<Vec<u8>>,
        at: u64,
    },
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
            && payment.shares_a_coin(&live.coins);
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

impl LoggedPayment {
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

pub fn valid_name(name: &str) -> bool {
    name.trim() == name
        && name.chars().count() <= MAX_NAME_CHARS
        && !name.chars().any(char::is_control)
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
    pub payments: BTreeMap<[u8; 32], Arc<LoggedPayment>>,
    pub policy: RuleBook,
    pub policy_changes: Vec<LoggedPolicyChange>,
    pub keys_ahead: KeysAhead,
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
        check_descriptor_signatures(&descriptor, &signatures)?;
        let vault = descriptor.vault()?;
        let vault_hash = descriptor.hash()?;
        let mut keys_ahead = KeysAhead::default();
        for member in &descriptor.members {
            let keys = member.keys.keys_ahead().unwrap_or_default();
            keys_ahead
                .announce(&member.keys.member_key(), &keys)
                .map_err(|error| VaultError::BadKeys(error.to_string()))?;
        }
        let rules = descriptor.policy.and_then(|policy| policy.rules());
        let mut state = VaultState {
            vault: Arc::new(vault),
            vault_hash,
            payments: BTreeMap::new(),
            policy: RuleBook::new(vault_hash, rules),
            policy_changes: Vec::new(),
            keys_ahead,
            descriptor,
            applied: first.header.index + 1,
            ignored: Vec::new(),
            names: BTreeMap::new(),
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
                approval,
                cancel,
                at,
            } => {
                let approval = own_signature(index, &own_key, &approval)?;
                let cancel = cancel
                    .map(|bytes| own_signature(index, &own_key, &bytes))
                    .transpose()?;
                let payment = approval.payment;
                self.add_approval(index, &author, approval, cancel)?;
                self.payment_mut(index, payment.as_ref())?
                    .note(StepKind::Approved, author, at);
            }
            VaultEvent::Cancel {
                payment,
                signature,
                at,
            } => {
                let signature = signature
                    .map(|bytes| own_signature(index, &own_key, &bytes))
                    .transpose()?;
                let vault = self.vault.clone();
                let payment = self.payment_mut(index, &payment)?;
                let cancel = payment
                    .cancel
                    .as_mut()
                    .ok_or(VaultError::CannotCancel(index))?;
                if let Some(signature) = signature {
                    if !cancel.accepts(&signature, &vault) {
                        return Err(VaultError::BadApproval(index));
                    }
                    cancel.add(signature);
                }
                let kind = match cancel.asked_by {
                    None => StepKind::CancelAsked,
                    Some(_) => StepKind::CancelSigned,
                };
                cancel.asked_by.get_or_insert(author);
                payment.note(kind, author, at);
            }
            VaultEvent::Decline { payment, at } => {
                let payment = self.payment_mut(index, &payment)?;
                if payment.live.approvers.contains(&own_key.public_key) {
                    return Err(VaultError::AlreadyApproved(index));
                }
                if !payment.declined.contains(&author) {
                    payment.declined.push(author);
                    payment.note(StepKind::Declined, author, at);
                }
            }
            VaultEvent::TakeBack { payment, at } => {
                let payment = self.payment_mut(index, &payment)?;
                if payment.author != author || payment.live.approved_by_another() {
                    return Err(VaultError::CannotTakeBack(index));
                }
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
                let required = usize::from(self.vault.required());
                let payment = self.payment_mut(index, &payment)?;
                if payment.live.approvers.len() < required {
                    return Err(VaultError::NotApproved(index));
                }
                if payment.sent.is_none() {
                    payment.sent = Some(at);
                    payment.note(StepKind::Sent, author, at);
                }
            }
        }
        Ok(())
    }

    fn payment_mut(&mut self, index: u64, id: &[u8; 32]) -> Result<&mut LoggedPayment, VaultError> {
        self.payments
            .get_mut(id)
            .map(Arc::make_mut)
            .ok_or(VaultError::UnknownPayment(index))
    }

    fn add_payment(
        &mut self,
        index: u64,
        own_key: &MemberKey,
        proposed: Proposed,
    ) -> Result<(), VaultError> {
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
            || replaces.iter().any(|id| !self.payments.contains_key(id))
        {
            return Err(bad());
        }
        let live = read_live(
            &pczt,
            &self.vault,
            &[&self.vault],
            own_key.public_key,
            &[],
            index,
        )
        .map_err(|_| bad())?;
        if live.coins.is_empty() {
            return Err(bad());
        }
        let cancel = match (live.waits, cancel) {
            (false, None) => None,
            (true, Some(cancel)) if cancel.len() <= MAX_PAYMENT_BYTES => {
                Some(ReadyCancel::read(cancel, &live, &self.vault).ok_or_else(bad)?)
            }
            _ => return Err(bad()),
        };
        let id = *live.id.as_ref();
        if self.payments.contains_key(&id) {
            return Err(VaultError::RepeatedPayment(index));
        }
        self.payments.insert(
            id,
            Arc::new(LoggedPayment {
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
            }),
        );
        Ok(())
    }

    fn add_approval(
        &mut self,
        index: u64,
        author: &[u8; 32],
        approval: Approval,
        cancel: Option<Approval>,
    ) -> Result<(), VaultError> {
        let vault = self.vault.clone();
        let payment = self.payment_mut(index, approval.payment.as_ref())?;
        if payment.live.approvers.contains(&approval.member) {
            return Err(VaultError::AlreadyApproved(index));
        }
        let signs_the_cancel_too = match (&payment.cancel, &cancel) {
            (None, None) => true,
            (Some(known), Some(signature)) => known.accepts(signature, &vault),
            _ => false,
        };
        if !signs_the_cancel_too {
            return Err(VaultError::BadApproval(index));
        }
        let member = approval.member;
        let mut approvals = payment.approvals.clone();
        approvals.push(approval);
        let live = read_live(
            &payment.pczt,
            &vault,
            &[&vault],
            payment.live.proposer,
            &approvals,
            payment.index,
        )
        .map_err(|_| VaultError::BadApproval(index))?;
        if !live.approvers.contains(&member) {
            return Err(VaultError::BadApproval(index));
        }
        payment.live = live;
        payment.approvals = approvals;
        if let (Some(known), Some(signature)) = (&mut payment.cancel, cancel) {
            known.add(signature);
        }
        payment.declined.retain(|declined| declined != author);
        payment
            .steps
            .retain(|step| step.kind != StepKind::Declined || step.author != *author);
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
        self.payments.get(id.as_ref())
    }

    pub fn is_approved(&self, payment: &LoggedPayment) -> bool {
        payment.live.approvers.len() >= usize::from(self.vault.required())
    }

    pub fn declines_needed(&self) -> usize {
        self.descriptor.members.len() + 1 - usize::from(self.vault.required())
    }

    pub fn is_declined(&self, payment: &LoggedPayment) -> bool {
        payment.declined.len() >= self.declines_needed()
    }

    pub fn can_send_cancel(&self, payment: &LoggedPayment) -> bool {
        payment.cancel.as_ref().is_some_and(|cancel| {
            cancel.asked_by.is_some()
                && cancel.signatures.len() >= usize::from(self.vault.required())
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
        self.descriptor
            .members
            .iter()
            .find(|known| known.keys.key.0 == *member)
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
) -> Result<(), VaultError> {
    let message = descriptor.signing_message()?;
    for member in &descriptor.members {
        let ok = signatures.iter().any(|(pk, sig)| {
            pk == &member.identity.sig_pk && member.identity.verify(&message, sig).is_ok()
        });
        if !ok {
            return Err(VaultError::MissingDescriptorSignature);
        }
    }
    Ok(())
}
