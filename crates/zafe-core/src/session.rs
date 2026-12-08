use std::collections::{BTreeMap, BTreeSet};

use orchard::keys::FullViewingKey;
use pczt::Pczt;
use rand_core::{CryptoRng, RngCore};
use reddsa::frost::redpallas::{
    keys::{KeyPackage, PublicKeyPackage},
    round1::{SigningCommitments, SigningNonces},
    round2::SignatureShare,
    Identifier, SigningPackage,
};

use crate::{
    signing::{self, SigningError},
    tx::SpendToSign,
    verify::{verify_pczt, Expectations, VerifiedTx, VerifyError},
};

const PERSONAL_PCZT_HASH: &[u8; 16] = b"Zafe_PCZT_Hash__";
const PERSONAL_ROUND_PIN: &[u8; 16] = b"Zafe_Round_Pin__";

pub type ProposalId = [u8; 16];

#[derive(Debug, thiserror::Error)]
pub enum SessionError {
    #[error(transparent)]
    Verify(#[from] VerifyError),
    #[error(transparent)]
    Signing(#[from] SigningError),
    #[error("PCZT serialization: {0}")]
    Encoding(String),
    #[error("the request is for a different PCZT than the proposal")]
    PcztMismatch,
    #[error("this member already approved this proposal")]
    AlreadyApproved,
    #[error("no unused nonces for this proposal (already signed, or never approved)")]
    NoNonces,
    #[error("request has {got} signing packages, but the PCZT has {expected} spends to sign")]
    WrongPackageCount { expected: usize, got: usize },
    #[error("signing package {0} does not sign the locally computed sighash")]
    WrongMessage(usize),
    #[error("signing package {0} does not contain this member's commitments")]
    NotOurCommitments(usize),
    #[error("need {needed} signers, got {got}")]
    NotEnoughSigners { needed: usize, got: usize },
    #[error("member has no commitments for this proposal")]
    UnknownApprover,
    #[error("share set from member does not cover every spend")]
    IncompleteShares,
    #[error("nonce storage: {0}")]
    Storage(String),
    #[error("these nonces were made for another signing round")]
    PinnedElsewhere,
}

pub fn pczt_hash(pczt: &Pczt) -> Result<[u8; 32], SessionError> {
    let bytes = pczt
        .clone()
        .serialize()
        .map_err(|e| SessionError::Encoding(format!("{e:?}")))?;
    let hash = blake2b_simd::Params::new()
        .hash_length(32)
        .personal(PERSONAL_PCZT_HASH)
        .hash(&bytes);
    Ok(hash.as_bytes().try_into().expect("32 bytes"))
}

pub fn packages_hash(packages: &[SigningPackage]) -> Result<[u8; 32], SessionError> {
    let mut state = blake2b_simd::Params::new()
        .hash_length(32)
        .personal(PERSONAL_ROUND_PIN)
        .to_state();
    state.update(&(packages.len() as u64).to_le_bytes());
    for package in packages {
        let bytes = package
            .serialize()
            .map_err(|e| SessionError::Encoding(format!("{e:?}")))?;
        state.update(&(bytes.len() as u64).to_le_bytes());
        state.update(&bytes);
    }
    Ok(state.finalize().as_bytes().try_into().expect("32 bytes"))
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Held {
    pub commitments: Vec<SigningCommitments>,
    pub pin: Option<[u8; 32]>,
}

pub trait NonceStore {
    fn contains(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool;
    fn held(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Held>;
    fn commitments(
        &self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
    ) -> Option<Vec<SigningCommitments>> {
        self.held(proposal, pczt_hash).map(|h| h.commitments)
    }
    fn put(
        &mut self,
        proposal: ProposalId,
        pczt_hash: [u8; 32],
        nonces: Vec<SigningNonces>,
        pin: Option<[u8; 32]>,
    ) -> Result<(), SessionError>;
    fn take(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<SigningNonces>>;
    fn discard(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        self.take(proposal, pczt_hash).is_some()
    }
    fn discard_all(&mut self, keys: &[(ProposalId, [u8; 32])]) -> usize {
        keys.iter()
            .filter(|(proposal, pczt_hash)| self.discard(proposal, pczt_hash))
            .count()
    }
    fn claimed(&self, proposal: &ProposalId, pczt_hash: &[u8; 32], log_index: u64) -> bool;
    fn discard_every(&mut self) -> Result<usize, SessionError>;
    fn settle_destroyed(&mut self, _log_len: u64) {}
    fn lost_unreleased(
        &self,
        _proposal: &ProposalId,
        _pczt_hash: &[u8; 32],
        _commitments: &[Vec<u8>],
    ) -> bool {
        false
    }

    fn keep_reply(&mut self, request_hash: &[u8; 32], reply: &[u8]) -> Result<(), SessionError>;
    fn kept_reply(&self, request_hash: &[u8; 32]) -> Option<Vec<u8>>;
    fn drop_reply(&mut self, request_hash: &[u8; 32]);
    fn kept_replies(&self) -> Vec<Vec<u8>>;
}

pub trait PoolStore {
    fn put_batch(&mut self, batch: Vec<(Vec<u8>, SigningNonces)>) -> Result<(), SessionError>;
    fn contains(&self, commitment: &[u8]) -> bool;
    fn contains_all(&self, commitments: &[&[u8]]) -> bool {
        commitments.iter().all(|c| self.contains(c))
    }
    fn take_batch(
        &mut self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        commitments: &[Vec<u8>],
    ) -> Option<Vec<SigningNonces>>;
    fn forget(&mut self, commitment: &[u8]);
    fn forget_every(&mut self) -> Result<usize, SessionError>;
    fn forget_all(&mut self, commitments: &[Vec<u8>]) -> usize {
        commitments
            .iter()
            .filter(|c| {
                let held = self.contains(c);
                if held {
                    self.forget(c);
                }
                held
            })
            .count()
    }
    fn publishes(&self) -> bool {
        true
    }
    fn reset_needed(&self, _unassigned: &[Vec<u8>]) -> bool {
        false
    }

    fn keep_vote(
        &mut self,
        _proposal: &ProposalId,
        _pczt_hash: &[u8; 32],
        _event: &[u8],
    ) -> Result<(), SessionError> {
        Ok(())
    }
    fn kept_vote(&self, _proposal: &ProposalId, _pczt_hash: &[u8; 32]) -> Option<Vec<u8>> {
        None
    }
    fn drop_vote(&mut self, _proposal: &ProposalId, _pczt_hash: &[u8; 32]) {}
}

#[derive(Default)]
pub struct MemoryPoolStore(
    BTreeMap<Vec<u8>, SigningNonces>,
    BTreeMap<(ProposalId, [u8; 32]), Vec<u8>>,
);

impl PoolStore for MemoryPoolStore {
    fn keep_vote(
        &mut self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        event: &[u8],
    ) -> Result<(), SessionError> {
        self.1.insert((*proposal, *pczt_hash), event.to_vec());
        Ok(())
    }
    fn kept_vote(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<u8>> {
        self.1.get(&(*proposal, *pczt_hash)).cloned()
    }
    fn drop_vote(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) {
        self.1.remove(&(*proposal, *pczt_hash));
    }
    fn put_batch(&mut self, batch: Vec<(Vec<u8>, SigningNonces)>) -> Result<(), SessionError> {
        self.0.extend(batch);
        Ok(())
    }
    fn contains(&self, commitment: &[u8]) -> bool {
        self.0.contains_key(commitment)
    }
    fn take_batch(
        &mut self,
        _: &ProposalId,
        _: &[u8; 32],
        commitments: &[Vec<u8>],
    ) -> Option<Vec<SigningNonces>> {
        take_each(commitments, |c| self.0.remove(c))
    }
    fn forget(&mut self, commitment: &[u8]) {
        self.0.remove(commitment);
    }
    fn forget_every(&mut self) -> Result<usize, SessionError> {
        let held = self.0.len();
        self.0.clear();
        Ok(held)
    }
}

pub(crate) fn take_each(
    commitments: &[Vec<u8>],
    mut take: impl FnMut(&[u8]) -> Option<SigningNonces>,
) -> Option<Vec<SigningNonces>> {
    commitments.iter().map(|c| take(c)).collect()
}

pub fn new_pool_commitments<R: RngCore + CryptoRng>(
    key_package: &KeyPackage,
    count: usize,
    pool: &mut impl PoolStore,
    context: &[u8],
    rng: &mut R,
) -> Result<Vec<Vec<u8>>, SessionError> {
    let mut batch = Vec::with_capacity(count);
    for i in 0..count {
        let hedge = [context, &(i as u64).to_le_bytes()].concat();
        let (nonces, commitments) = signing::commit_hedged(key_package, &hedge, rng);
        let bytes = commitments
            .serialize()
            .map_err(|e| SessionError::Encoding(format!("{e:?}")))?;
        batch.push((bytes, nonces));
    }
    let out = batch.iter().map(|(c, _)| c.clone()).collect();
    pool.put_batch(batch)?;
    Ok(out)
}

pub fn group_package(
    commitments: &[Vec<u8>],
    group: &[Identifier],
    sighash: &[u8; 32],
) -> Result<SigningPackage, SessionError> {
    let map = group
        .iter()
        .zip(commitments)
        .map(|(id, c)| {
            SigningCommitments::deserialize(c)
                .map(|c| (*id, c))
                .map_err(|e| SessionError::Encoding(format!("{e:?}")))
        })
        .collect::<Result<BTreeMap<_, _>, _>>()?;
    if map.len() != group.len() {
        return Err(SessionError::Encoding("group/commitment mismatch".into()));
    }
    Ok(signing::signing_package(map, sighash))
}

type HeldNonces = (Vec<SigningNonces>, Option<[u8; 32]>);

#[derive(Default)]
pub struct MemoryNonceStore(
    BTreeMap<(ProposalId, [u8; 32]), HeldNonces>,
    BTreeMap<[u8; 32], Vec<u8>>,
    BTreeSet<(ProposalId, [u8; 32])>,
);

impl NonceStore for MemoryNonceStore {
    fn contains(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        self.0.contains_key(&(*proposal, *pczt_hash))
    }
    fn held(&self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Held> {
        self.0
            .get(&(*proposal, *pczt_hash))
            .map(|(nonces, pin)| Held {
                commitments: nonces.iter().map(|n| *n.commitments()).collect(),
                pin: *pin,
            })
    }
    fn put(
        &mut self,
        proposal: ProposalId,
        pczt_hash: [u8; 32],
        nonces: Vec<SigningNonces>,
        pin: Option<[u8; 32]>,
    ) -> Result<(), SessionError> {
        self.0.insert((proposal, pczt_hash), (nonces, pin));
        Ok(())
    }
    fn take(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> Option<Vec<SigningNonces>> {
        let taken = self.0.remove(&(*proposal, *pczt_hash)).map(|(n, _)| n)?;
        self.2.insert((*proposal, *pczt_hash));
        Some(taken)
    }
    fn discard(&mut self, proposal: &ProposalId, pczt_hash: &[u8; 32]) -> bool {
        self.0.remove(&(*proposal, *pczt_hash)).is_some()
    }
    fn claimed(&self, proposal: &ProposalId, pczt_hash: &[u8; 32], _: u64) -> bool {
        self.2.contains(&(*proposal, *pczt_hash))
    }
    fn discard_every(&mut self) -> Result<usize, SessionError> {
        let held = self.0.len();
        self.0.clear();
        Ok(held)
    }
    fn keep_reply(&mut self, request_hash: &[u8; 32], reply: &[u8]) -> Result<(), SessionError> {
        self.1.insert(*request_hash, reply.to_vec());
        Ok(())
    }
    fn kept_reply(&self, request_hash: &[u8; 32]) -> Option<Vec<u8>> {
        self.1.get(request_hash).cloned()
    }
    fn drop_reply(&mut self, request_hash: &[u8; 32]) {
        self.1.remove(request_hash);
    }
    fn kept_replies(&self) -> Vec<Vec<u8>> {
        self.1.values().cloned().collect()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Approval {
    pub member: Identifier,
    pub proposal: ProposalId,
    pub pczt_hash: [u8; 32],
    pub commitments: Vec<SigningCommitments>,
}

pub struct Member<'a> {
    pub identifier: Identifier,
    pub key_package: &'a KeyPackage,
    pub vault_fvk: &'a FullViewingKey,
}

pub type RoundCommitments = Vec<BTreeMap<Identifier, SigningCommitments>>;

impl Member<'_> {
    pub fn approve<R: RngCore + CryptoRng>(
        &self,
        proposal: ProposalId,
        pczt: &Pczt,
        expected: &Expectations,
        store: &mut impl NonceStore,
        rng: &mut R,
    ) -> Result<(Approval, VerifiedTx), SessionError> {
        self.approve_in_round(proposal, pczt, expected, store, None, &[], rng)
    }

    pub fn approve_in_round<R: RngCore + CryptoRng>(
        &self,
        proposal: ProposalId,
        pczt: &Pczt,
        expected: &Expectations,
        store: &mut impl NonceStore,
        sealing: Option<&RoundCommitments>,
        context: &[u8],
        rng: &mut R,
    ) -> Result<(Approval, VerifiedTx), SessionError> {
        let verified = verify_pczt(pczt, self.vault_fvk, expected)?;
        let hash = pczt_hash(pczt)?;
        if store.contains(&proposal, &hash) {
            return Err(SessionError::AlreadyApproved);
        }
        let (nonces, commitments): (Vec<_>, Vec<_>) = verified
            .spends_to_sign
            .iter()
            .enumerate()
            .map(|(i, _)| {
                let hedge = [
                    context,
                    proposal.as_slice(),
                    hash.as_slice(),
                    &(i as u64).to_le_bytes(),
                ]
                .concat();
                signing::commit_hedged(self.key_package, &hedge, rng)
            })
            .unzip();
        let pin = match sealing {
            Some(others) => {
                if others.len() != commitments.len() {
                    return Err(SessionError::WrongPackageCount {
                        expected: commitments.len(),
                        got: others.len(),
                    });
                }
                let packages: Vec<SigningPackage> = others
                    .iter()
                    .zip(&commitments)
                    .map(|(others, mine)| {
                        let mut all = others.clone();
                        all.insert(self.identifier, *mine);
                        signing::signing_package(all, &verified.sighash)
                    })
                    .collect();
                Some(packages_hash(&packages)?)
            }
            None => None,
        };
        store.put(proposal, hash, nonces, pin)?;
        Ok((
            Approval {
                member: self.identifier,
                proposal,
                pczt_hash: hash,
                commitments,
            },
            verified,
        ))
    }

    pub fn sign(
        &self,
        request: &SigningRequest,
        pczt: &Pczt,
        expected: &Expectations,
        store: &mut impl NonceStore,
    ) -> Result<Vec<SignatureShare>, SessionError> {
        let verified = verify_pczt(pczt, self.vault_fvk, expected)?;
        if pczt_hash(pczt)? != request.pczt_hash {
            return Err(SessionError::PcztMismatch);
        }
        let spends = &verified.spends_to_sign;
        if request.packages.len() != spends.len() {
            return Err(SessionError::WrongPackageCount {
                expected: spends.len(),
                got: request.packages.len(),
            });
        }
        for (i, package) in request.packages.iter().enumerate() {
            if package.message() != verified.sighash.as_slice() {
                return Err(SessionError::WrongMessage(i));
            }
        }

        let Held {
            commitments: ours,
            pin,
        } = store
            .held(&request.proposal, &request.pczt_hash)
            .ok_or(SessionError::NoNonces)?;
        if ours.len() != spends.len() {
            return Err(SessionError::NoNonces);
        }
        for (i, (package, commitment)) in request.packages.iter().zip(&ours).enumerate() {
            if package.signing_commitment(&self.identifier) != Some(*commitment) {
                return Err(SessionError::NotOurCommitments(i));
            }
        }
        if pin.is_some_and(|pin| packages_hash(&request.packages).ok() != Some(pin)) {
            return Err(SessionError::PinnedElsewhere);
        }
        let nonces = store
            .take(&request.proposal, &request.pczt_hash)
            .ok_or(SessionError::NoNonces)?;
        if nonces.iter().map(|n| *n.commitments()).collect::<Vec<_>>() != ours {
            return Err(SessionError::NoNonces);
        }

        let mut shares = Vec::with_capacity(spends.len());
        for ((package, nonce), spend) in request.packages.iter().zip(nonces).zip(spends) {
            shares.push(signing::sign(
                package,
                nonce,
                self.key_package,
                spend.alpha,
            )?);
        }
        Ok(shares)
    }
}

pub type GroupPlan = (usize, Vec<Identifier>, Vec<Vec<Vec<u8>>>);

pub type GroupSignatures = Vec<(usize, Vec<SignatureShare>)>;

impl Member<'_> {
    pub fn sign_groups(
        &self,
        proposal: &ProposalId,
        pczt: &Pczt,
        expected: &Expectations,
        my_groups: &[GroupPlan],
        pool: &mut impl PoolStore,
    ) -> Result<(VerifiedTx, GroupSignatures), SessionError> {
        let verified = verify_pczt(pczt, self.vault_fvk, expected)?;
        let spends = &verified.spends_to_sign;

        let mut planned = Vec::with_capacity(my_groups.len());
        let mut wanted = Vec::new();
        for (group, ids, commitments) in my_groups {
            if commitments.len() != spends.len() {
                return Err(SessionError::WrongPackageCount {
                    expected: spends.len(),
                    got: commitments.len(),
                });
            }
            let pos = ids
                .iter()
                .position(|id| *id == self.identifier)
                .ok_or(SessionError::UnknownApprover)?;
            let mut packages = Vec::with_capacity(spends.len());
            for (spend, per_member) in commitments.iter().enumerate() {
                let mine = per_member
                    .get(pos)
                    .ok_or(SessionError::NotOurCommitments(spend))?;
                packages.push(group_package(per_member, ids, &verified.sighash)?);
                wanted.push(mine.clone());
            }
            planned.push((*group, packages));
        }
        let all: Vec<&[u8]> = wanted.iter().map(Vec::as_slice).collect();
        if !pool.contains_all(&all) {
            return Err(SessionError::NoNonces);
        }

        let expected_commitments = wanted
            .iter()
            .map(|c| {
                SigningCommitments::deserialize(c)
                    .map_err(|e| SessionError::Encoding(format!("{e:?}")))
            })
            .collect::<Result<Vec<_>, _>>()?;
        let hash = pczt_hash(pczt)?;
        let nonces = pool
            .take_batch(proposal, &hash, &wanted)
            .ok_or(SessionError::NoNonces)?;
        if nonces.len() != wanted.len()
            || nonces
                .iter()
                .zip(&expected_commitments)
                .any(|(n, c)| n.commitments() != c)
        {
            return Err(SessionError::NotOurCommitments(0));
        }

        let mut nonces = nonces.into_iter();
        let mut out = Vec::with_capacity(planned.len());
        for (group, packages) in planned {
            let mut shares = Vec::with_capacity(packages.len());
            for (package, spend) in packages.into_iter().zip(spends) {
                let nonce = nonces.next().ok_or(SessionError::NoNonces)?;
                shares.push(signing::sign(
                    &package,
                    nonce,
                    self.key_package,
                    spend.alpha,
                )?);
            }
            out.push((group, shares));
        }
        Ok((verified, out))
    }
}

pub fn aggregate_group(
    ids: &[Identifier],
    commitments: &[Vec<Vec<u8>>],
    shares: &BTreeMap<Identifier, Vec<SignatureShare>>,
    verified: &VerifiedTx,
    public_key_package: &PublicKeyPackage,
) -> Result<Vec<(usize, [u8; 64])>, SessionError> {
    let spends = &verified.spends_to_sign;
    if commitments.len() != spends.len() {
        return Err(SessionError::WrongPackageCount {
            expected: spends.len(),
            got: commitments.len(),
        });
    }
    let mut signatures = Vec::with_capacity(spends.len());
    for (i, (spend, per_member)) in spends.iter().zip(commitments).enumerate() {
        let package = group_package(per_member, ids, &verified.sighash)?;
        let for_spend = ids
            .iter()
            .map(|id| {
                shares
                    .get(id)
                    .and_then(|s| s.get(i))
                    .map(|s| (*id, *s))
                    .ok_or(SessionError::IncompleteShares)
            })
            .collect::<Result<BTreeMap<_, _>, _>>()?;
        let sig = signing::aggregate(&package, &for_spend, public_key_package, spend.alpha)?;
        signatures.push((spend.action_index, sig));
    }
    Ok(signatures)
}

#[derive(Clone, Debug)]
pub struct SigningRequest {
    pub proposal: ProposalId,
    pub pczt_hash: [u8; 32],
    pub signers: BTreeSet<Identifier>,
    pub packages: Vec<SigningPackage>,
}

pub struct Leader {
    proposal: ProposalId,
    pczt_hash: [u8; 32],
    threshold: usize,
    sighash: [u8; 32],
    spends: Vec<SpendToSign>,
    approvals: BTreeMap<Identifier, Vec<SigningCommitments>>,
    used: BTreeSet<Identifier>,
}

impl Leader {
    pub fn new(
        proposal: ProposalId,
        pczt: &Pczt,
        verified: &VerifiedTx,
        threshold: u16,
    ) -> Result<Self, SessionError> {
        Ok(Self {
            proposal,
            pczt_hash: pczt_hash(pczt)?,
            threshold: usize::from(threshold),
            sighash: verified.sighash,
            spends: verified.spends_to_sign.clone(),
            approvals: BTreeMap::new(),
            used: BTreeSet::new(),
        })
    }

    pub fn add_approval(&mut self, approval: Approval) -> bool {
        let valid = approval.proposal == self.proposal
            && approval.pczt_hash == self.pczt_hash
            && approval.commitments.len() == self.spends.len();
        if valid && self.approvals.get(&approval.member) != Some(&approval.commitments) {
            self.used.remove(&approval.member);
            self.approvals.insert(approval.member, approval.commitments);
        }
        valid
    }

    pub fn available_signers(&self) -> Vec<Identifier> {
        self.approvals
            .keys()
            .filter(|id| !self.used.contains(id))
            .copied()
            .collect()
    }

    pub fn request(&mut self, signers: &[Identifier]) -> Result<SigningRequest, SessionError> {
        let signers: BTreeSet<Identifier> = signers.iter().copied().collect();
        if signers.len() != self.threshold {
            return Err(SessionError::NotEnoughSigners {
                needed: self.threshold,
                got: signers.len(),
            });
        }
        if signers
            .iter()
            .any(|id| !self.approvals.contains_key(id) || self.used.contains(id))
        {
            return Err(SessionError::UnknownApprover);
        }
        let packages = (0..self.spends.len())
            .map(|spend| {
                let commitments = signers
                    .iter()
                    .map(|id| (*id, self.approvals[id][spend]))
                    .collect();
                signing::signing_package(commitments, &self.sighash)
            })
            .collect();
        self.used.extend(signers.iter().copied());
        Ok(SigningRequest {
            proposal: self.proposal,
            pczt_hash: self.pczt_hash,
            signers,
            packages,
        })
    }

    pub fn release(&mut self, signers: &[Identifier]) {
        for id in signers {
            self.used.remove(id);
        }
    }

    pub fn aggregate(
        &self,
        request: &SigningRequest,
        shares: &BTreeMap<Identifier, Vec<SignatureShare>>,
        public_key_package: &PublicKeyPackage,
    ) -> Result<Vec<(usize, [u8; 64])>, SessionError> {
        aggregate_request(request, &self.spends, shares, public_key_package)
    }
}

pub fn aggregate_request(
    request: &SigningRequest,
    spends: &[SpendToSign],
    shares: &BTreeMap<Identifier, Vec<SignatureShare>>,
    public_key_package: &PublicKeyPackage,
) -> Result<Vec<(usize, [u8; 64])>, SessionError> {
    if shares.keys().copied().collect::<BTreeSet<_>>() != request.signers {
        return Err(SessionError::NotEnoughSigners {
            needed: request.signers.len(),
            got: shares.len(),
        });
    }
    if request.packages.len() != spends.len() {
        return Err(SessionError::WrongPackageCount {
            expected: spends.len(),
            got: request.packages.len(),
        });
    }
    let mut signatures = Vec::with_capacity(spends.len());
    for (i, (spend, package)) in spends.iter().zip(&request.packages).enumerate() {
        let per_spend = shares
            .iter()
            .map(|(id, s)| {
                s.get(i)
                    .map(|share| (*id, *share))
                    .ok_or(SessionError::IncompleteShares)
            })
            .collect::<Result<BTreeMap<_, _>, _>>()?;
        let sig = signing::aggregate(package, &per_spend, public_key_package, spend.alpha)?;
        signatures.push((spend.action_index, sig));
    }
    Ok(signatures)
}
