use std::collections::BTreeMap;

use orchard::{
    bundle::BundleVersion,
    circuit::{ProvingKey, VerifyingKey},
};
use pczt::{
    roles::{
        prover::Prover, signer::Signer, spend_finalizer::SpendFinalizer,
        tx_extractor::TransactionExtractor,
    },
    Pczt,
};
use rand_core::CryptoRng;
use transparent::{
    bundle::{
        pq::{self, bonsai::Signature, verification::BonsaiSignatureChecker},
        OutPoint,
    },
    sighash::TransparentSigningContext,
};
use zcash_primitives::transaction::{
    sighash::{V7SighashData, V7SignatureContext},
    Transaction,
};
use zcash_protocol::{consensus::Parameters, TxId};

use crate::{
    check::{
        check, check_cancel, check_move_on, Cancels, Checked, Intent, MoveTerms, Refusal, View,
    },
    keys::{self, MemberId, MemberSeed, PUBLIC_KEY_BYTES, SIGNATURE_BYTES},
    members::NextSet,
    payment::{zatoshis, FINAL_SEQUENCE, MAX_PAYMENT_BYTES, WAITING_SEQUENCE},
    spending::{is_waiting, outflow, CoinId, Live},
    vault::Vault,
};

pub const APPROVAL_VERSION: u16 = 1;

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum ApprovalError {
    #[error("the payment is refused: {0:?}")]
    Refused(Vec<Refusal>),
    #[error("this seed belongs to another member")]
    OtherSeed,
    #[error("the payment can't be signed: {0}")]
    Signing(String),
    #[error("the approval can't be read")]
    Unreadable,
    #[error("{found} of {required} valid approvals")]
    NotEnough { found: usize, required: u8 },
    #[error("the shielded part needs its proving keys")]
    ProofKeysNeeded,
    #[error("the transaction can't be finished: {0}")]
    Finishing(String),
    #[error("the finished transaction lost its wait")]
    WaitLost,
    #[error("the finished transaction isn't the approved payment")]
    AnotherPayment,
    #[error("input {0} isn't authorized")]
    InputNotAuthorized(usize),
    #[error("the shielded part doesn't verify")]
    BadProof,
    #[error("the transaction is larger than 300,000 bytes")]
    TooLarge,
}

fn finishing(error: impl std::fmt::Debug) -> ApprovalError {
    ApprovalError::Finishing(format!("{error:?}"))
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Approval {
    pub payment: TxId,
    pub member: MemberId,
    pub signatures: Vec<Vec<u8>>,
}

impl Approval {
    pub fn encode(&self) -> Vec<u8> {
        let mut out = APPROVAL_VERSION.to_le_bytes().to_vec();
        out.extend(self.payment.as_ref());
        out.extend(self.member);
        for signature in &self.signatures {
            out.extend(signature);
        }
        out
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, ApprovalError> {
        let unreadable = ApprovalError::Unreadable;
        let (version, rest) = bytes.split_first_chunk::<2>().ok_or(unreadable.clone())?;
        if u16::from_le_bytes(*version) != APPROVAL_VERSION {
            return Err(unreadable);
        }
        let (payment, rest) = rest.split_first_chunk::<32>().ok_or(unreadable.clone())?;
        let (member, rest) = rest
            .split_first_chunk::<PUBLIC_KEY_BYTES>()
            .ok_or(unreadable.clone())?;
        if rest.is_empty() || rest.len() % SIGNATURE_BYTES != 0 {
            return Err(unreadable);
        }
        Ok(Self {
            payment: TxId::from_bytes(*payment),
            member: *member,
            signatures: rest.chunks(SIGNATURE_BYTES).map(<[u8]>::to_vec).collect(),
        })
    }
}

pub fn approve<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczt: &[u8],
    intent: Intent<'_>,
    replaces: &[TxId],
    seed: &MemberSeed,
) -> Result<Approval, ApprovalError> {
    let checked = check(view, pczt, intent, replaces).map_err(ApprovalError::Refused)?;
    sign(&checked, seed)
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WithCancel {
    pub payment: Approval,
    pub cancel: Approval,
}

pub fn approve_with_cancel<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczt: &[u8],
    intent: Intent<'_>,
    replaces: &[TxId],
    cancel: &[u8],
    seed: &MemberSeed,
) -> Result<WithCancel, ApprovalError> {
    let payment = check(view, pczt, intent, replaces).map_err(ApprovalError::Refused)?;
    let values: Vec<u64> = payment
        .coins
        .iter()
        .filter_map(|id| view.coins.iter().find(|coin| coin.id == *id))
        .map(|coin| coin.value)
        .collect();
    let cancels = Cancels {
        coins: &payment.coins,
        values: &values,
        expiry: payment.expiry,
    };
    let cancel = check_cancel(view, cancel, cancels).map_err(ApprovalError::Refused)?;
    Ok(WithCancel {
        payment: sign(&payment, seed)?,
        cancel: sign(&cancel, seed)?,
    })
}

pub fn approve_cancel<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczt: &[u8],
    cancels: Cancels<'_>,
    seed: &MemberSeed,
) -> Result<Approval, ApprovalError> {
    let checked = check_cancel(view, pczt, cancels).map_err(ApprovalError::Refused)?;
    sign(&checked, seed)
}

pub fn approve_move<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczts: &[Vec<u8>],
    next: &NextSet,
    replaces: &[TxId],
    seen_at: u32,
    seed: &MemberSeed,
) -> Result<Vec<Approval>, ApprovalError> {
    let terms = MoveTerms {
        seen_at,
        is_whole: false,
        one_coin_each: false,
    };
    approve_move_on(view, pczts, next, replaces, terms, seed)
}

pub fn approve_move_on<P: Parameters + Clone>(
    view: &View<'_, P>,
    pczts: &[Vec<u8>],
    next: &NextSet,
    replaces: &[TxId],
    terms: MoveTerms,
    seed: &MemberSeed,
) -> Result<Vec<Approval>, ApprovalError> {
    check_move_on(view, pczts, next, replaces, terms)
        .map_err(ApprovalError::Refused)?
        .payments
        .iter()
        .map(|checked| sign(checked, seed))
        .collect()
}

fn sign(checked: &Checked, seed: &MemberSeed) -> Result<Approval, ApprovalError> {
    let signing = |error: String| ApprovalError::Signing(error);
    if seed.fingerprint() != checked.me().seed_fingerprint {
        return Err(ApprovalError::OtherSeed);
    }
    let vault = checked.vault();
    let member = checked.me().public_key;
    let mut keyring = seed.signer().map_err(|error| signing(error.to_string()))?;
    keyring.register(
        keys::origin(vault.network(), vault.set()).map_err(|error| signing(error.to_string()))?,
        keys::public_key(&member),
    );
    let mut signer = Signer::new(checked.pczt().clone(), vault.network())
        .map_err(|error| signing(format!("{error:?}")))?;
    signer
        .sign_pq_keys(checked.selections(), &keyring)
        .map_err(|error| signing(format!("{error:?}")))?;
    let signatures = signer
        .finish()
        .transparent()
        .pq_inputs()
        .iter()
        .map(|input| {
            input
                .partial_signatures()
                .get(&member)
                .map(|signature| signature.to_vec())
        })
        .collect::<Option<Vec<_>>>()
        .ok_or_else(|| signing("an input stayed unsigned".into()))?;
    Ok(Approval {
        payment: checked.id(),
        member,
        signatures,
    })
}

pub struct Tally {
    digests: Vec<[u8; 32]>,
    payment: TxId,
    vault: Vault,
}

impl Tally {
    pub fn new(pczt: &Pczt, vault: &Vault) -> Result<Self, ApprovalError> {
        let signer = Signer::new(pczt.clone(), vault.network()).map_err(finishing)?;
        let digests = (0..pczt.transparent().pq_inputs().len())
            .map(|index| signer.pq_sighash(index).map_err(finishing))
            .collect::<Result<_, _>>()?;
        Ok(Self {
            digests,
            payment: pczt.txid().map_err(finishing)?,
            vault: vault.clone(),
        })
    }

    pub fn is_valid(&self, approval: &Approval) -> bool {
        approval.payment == self.payment
            && self.vault.has_member(&approval.member)
            && !self.digests.is_empty()
            && approval.signatures.len() == self.digests.len()
            && approval
                .signatures
                .iter()
                .zip(&self.digests)
                .all(|(signature, digest)| {
                    Signature::from_bytes(signature).is_ok_and(|signature| {
                        keys::public_key(&approval.member).verify(digest, &signature)
                    })
                })
    }

    pub fn valid<'a>(&self, approvals: &'a [Approval]) -> Vec<&'a Approval> {
        let mut counted: Vec<&Approval> = Vec::new();
        for approval in approvals {
            let is_new = counted.iter().all(|known| known.member != approval.member);
            if is_new && self.is_valid(approval) {
                counted.push(approval);
            }
        }
        counted
    }
}

pub fn read_live(
    pczt: &[u8],
    vault: &Vault,
    ours: &[&Vault],
    proposer: MemberId,
    approvals: &[Approval],
    order: u64,
) -> Result<Live, ApprovalError> {
    let pczt = Pczt::parse(pczt).map_err(finishing)?;
    let tally = Tally::new(&pczt, vault)?;
    let bundle = pczt.transparent();
    let total = |values: &mut dyn Iterator<Item = u64>| {
        values.fold(0u64, |sum, value| sum.saturating_add(value))
    };
    let spent = total(&mut bundle.pq_inputs().iter().map(|input| *input.value()));
    let is_ours = |commitment: &[u8; 32]| {
        ours.iter()
            .any(|own| own.commitment().as_bytes() == commitment)
    };
    let returned = total(
        &mut bundle
            .pq_outputs()
            .iter()
            .filter(|output| is_ours(output.commitment()))
            .map(|output| *output.value()),
    );
    let pays_others = !bundle.outputs().is_empty()
        || !pczt.ironwood().actions().is_empty()
        || bundle
            .pq_outputs()
            .iter()
            .any(|output| !is_ours(output.commitment()));
    let effects = pczt.clone().into_effects().map_err(finishing)?;
    let waits = is_waiting(
        effects.lock_time(),
        u32::from(effects.expiry_height()),
        bundle
            .pq_inputs()
            .iter()
            .map(|input| input.sequence().unwrap_or(FINAL_SEQUENCE)),
    );
    Ok(Live {
        order,
        waits,
        id: tally.payment,
        coins: bundle
            .pq_inputs()
            .iter()
            .map(|input| CoinId {
                txid: *input.prevout_txid(),
                index: *input.prevout_index(),
            })
            .collect(),
        values: bundle
            .pq_inputs()
            .iter()
            .map(|input| *input.value())
            .collect(),
        nullifiers: pczt
            .ironwood()
            .actions()
            .iter()
            .map(|action| *action.spend().nullifier())
            .collect(),
        outflow: outflow(spent, returned, pays_others),
        expiry: *pczt.global().expiry_height(),
        proposer,
        approvers: tally
            .valid(approvals)
            .into_iter()
            .map(|approval| approval.member)
            .collect(),
        stays_out_of_moves: false,
    })
}

pub struct ProofKeys {
    proving: ProvingKey,
    verifying: VerifyingKey,
}

impl ProofKeys {
    pub fn build() -> Self {
        let version = BundleVersion::ironwood_v3().circuit_version();
        Self {
            proving: ProvingKey::build(version),
            verifying: VerifyingKey::build(version),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Finished {
    pub id: TxId,
    pub bytes: Vec<u8>,
    pub lock_height: u32,
    pub expiry: u32,
    pub signers: Vec<MemberId>,
}

impl Finished {
    pub fn can_be_sent(&self, tip: u32) -> bool {
        tip >= self.lock_height && tip < self.expiry
    }
}

pub fn finish(
    pczt: &Pczt,
    vault: &Vault,
    approvals_in_log_order: &[Approval],
    proof_keys: Option<&ProofKeys>,
    rng: &mut impl CryptoRng,
) -> Result<Finished, ApprovalError> {
    let tally = Tally::new(pczt, vault)?;
    let required = usize::from(vault.required());
    let mut chosen = tally.valid(approvals_in_log_order);
    if chosen.len() < required {
        return Err(ApprovalError::NotEnough {
            found: chosen.len(),
            required: vault.required(),
        });
    }
    chosen.truncate(required);
    let mut signer = Signer::new(pczt.clone(), vault.network()).map_err(finishing)?;
    for approval in &chosen {
        for (index, signature) in approval.signatures.iter().enumerate() {
            signer
                .append_pq_signature_by(
                    index,
                    &keys::public_key(&approval.member),
                    Signature::from_bytes(signature).map_err(finishing)?,
                )
                .map_err(finishing)?;
        }
    }
    let mut signed = signer.finish();
    let has_shielded_part = !signed.ironwood().actions().is_empty();
    if has_shielded_part {
        let keys = proof_keys.ok_or(ApprovalError::ProofKeysNeeded)?;
        signed = Prover::new(signed)
            .map_err(finishing)?
            .create_ironwood_proof(&mut *rng, &keys.proving)
            .map_err(finishing)?
            .finish();
    }
    let finalized = SpendFinalizer::new(signed)
        .finalize_spends()
        .map_err(finishing)?;
    let mut extractor = TransactionExtractor::new(finalized);
    if let (true, Some(keys)) = (has_shielded_part, proof_keys) {
        extractor = extractor.with_orchard(&keys.verifying);
    }
    let transaction = extractor.extract(&mut *rng).map_err(finishing)?;
    let mut bytes = Vec::new();
    transaction.write(&mut bytes).map_err(finishing)?;
    check_finished(&bytes, pczt, vault, proof_keys, rng)?;
    Ok(Finished {
        id: transaction.txid(),
        bytes,
        lock_height: transaction.lock_time(),
        expiry: u32::from(transaction.expiry_height()),
        signers: chosen.iter().map(|approval| approval.member).collect(),
    })
}

pub fn check_finished(
    bytes: &[u8],
    pczt: &Pczt,
    vault: &Vault,
    proof_keys: Option<&ProofKeys>,
    rng: &mut impl CryptoRng,
) -> Result<(), ApprovalError> {
    if bytes.len() > MAX_PAYMENT_BYTES {
        return Err(ApprovalError::TooLarge);
    }
    let transaction = Transaction::read_and_validate_v7(bytes).map_err(finishing)?;
    let mut again = Vec::new();
    transaction.write(&mut again).map_err(finishing)?;
    if again != bytes || transaction.txid() != pczt.txid().map_err(finishing)? {
        return Err(ApprovalError::AnotherPayment);
    }
    keeps_its_wait(&transaction, pczt)?;
    let values: BTreeMap<_, _> = pczt
        .transparent()
        .pq_inputs()
        .iter()
        .map(|input| {
            (
                (*input.prevout_txid(), *input.prevout_index()),
                *input.value(),
            )
        })
        .collect();
    let bundle = transaction
        .transparent_bundle()
        .ok_or(ApprovalError::AnotherPayment)?;
    let coins = bundle
        .pq_inputs()
        .iter()
        .map(|input| {
            let prevout = input.prevout();
            let value = values
                .get(&(*prevout.hash(), prevout.n()))
                .ok_or(ApprovalError::AnotherPayment)?;
            let coin = pq::Output::new(
                zatoshis(*value).map_err(finishing)?,
                pq::Scheme::BONSAI,
                vault.commitment(),
            );
            Ok((OutPoint::new(*prevout.hash(), prevout.n()), coin))
        })
        .collect::<Result<Vec<_>, ApprovalError>>()?;
    let digests = V7SighashData::from_transaction(
        &transaction,
        &(),
        &TransparentSigningContext::new(Vec::new(), coins.clone()),
    )
    .map_err(finishing)?;
    let digest = |context: V7SignatureContext| {
        digests
            .signature_hash(&context)
            .map(|digest| *digest.as_ref())
            .map_err(finishing)
    };
    for (index, (input, (_, coin))) in bundle.pq_inputs().iter().zip(&coins).enumerate() {
        let checker = BonsaiSignatureChecker::new(
            digest(V7SignatureContext::Pq { index })?,
            transaction.lock_time(),
            input.sequence(),
        );
        coin.verify_spend(input.script_sig(), &checker)
            .map_err(|_| ApprovalError::InputNotAuthorized(index))?;
    }
    if let Some(shielded) = transaction.ironwood_bundle() {
        let keys = proof_keys.ok_or(ApprovalError::ProofKeysNeeded)?;
        let actions = (0..shielded.actions().len())
            .map(|index| digest(V7SignatureContext::IronwoodAction { index }))
            .collect::<Result<Vec<_>, _>>()?;
        let mut validator = orchard::bundle::BatchValidator::new(&keys.verifying);
        validator
            .add_bundle_with_sighashes(
                shielded,
                &actions,
                digest(V7SignatureContext::IronwoodBinding)?,
            )
            .map_err(|_| ApprovalError::BadProof)?;
        if !validator.validate(rng) {
            return Err(ApprovalError::BadProof);
        }
    }
    Ok(())
}

fn keeps_its_wait(transaction: &Transaction, pczt: &Pczt) -> Result<(), ApprovalError> {
    let effects = pczt.clone().into_effects().map_err(finishing)?;
    let lock_height = transaction.lock_time();
    let expected_sequence = if lock_height == 0 {
        FINAL_SEQUENCE
    } else {
        WAITING_SEQUENCE
    };
    let is_kept = lock_height == effects.lock_time()
        && transaction.expiry_height() == effects.expiry_height()
        && transaction.transparent_bundle().is_some_and(|bundle| {
            bundle
                .pq_inputs()
                .iter()
                .all(|input| input.sequence() == expected_sequence)
        });
    if is_kept {
        Ok(())
    } else {
        Err(ApprovalError::WaitLost)
    }
}
