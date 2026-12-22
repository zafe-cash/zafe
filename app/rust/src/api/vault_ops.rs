use zafe_core::{
    history::{self, HistoryRow},
    node::Invite,
    view::ViewMaterial,
};

use super::{
    error::{ZafeError, ZafeErrorKind},
    names::{to_map, SignerName},
    payments::{check_address, memo_bytes},
    vault::{identity, material},
};

type Result<T, E = ZafeError> = std::result::Result<T, E>;

fn not_available_yet<T>(what: &str) -> Result<T> {
    Err(ZafeError::new(
        ZafeErrorKind::NotAvailableYet,
        format!("{what} isn't available yet"),
    ))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum VaultSourceKind {
    Member,
    Linked,
}

pub struct VaultSource {
    pub kind: VaultSourceKind,
    pub bytes: Vec<u8>,
}

impl VaultSource {
    fn check(&self) -> Result<()> {
        match self.kind {
            VaultSourceKind::Member => material(&self.bytes).map(|_| ()),
            VaultSourceKind::Linked => Ok(ViewMaterial::from_bytes(&self.bytes).map(|_| ())?),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProposalStage {
    Open,
    Approved,
    Rejected,
    Cancelled,
    Sent,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MyVote {
    None,
    Approved,
    Rejected,
}

pub struct PaymentInput {
    pub address: String,
    pub amount_zat: u64,
    pub memo: String,
}

pub struct PaymentInfo {
    pub address: String,
    pub amount_zat: u64,
    pub memo: String,
}

pub struct ProposalInfo {
    pub id: String,
    pub author: String,
    pub is_mine: bool,
    pub payments: Vec<PaymentInfo>,
    pub total_zat: u64,
    pub stage: ProposalStage,
    pub approvals: Vec<String>,
    pub rejections: Vec<String>,
    pub my_vote: MyVote,
    pub threshold: u16,
    pub rejection_threshold: u16,
    pub created_at: u64,
    pub txid: Option<String>,
    pub expiry_height: u32,
    pub still_sendable: bool,
    pub sent_anyway: bool,
    pub replaced_by: Option<String>,
}

pub struct ReviewInfo {
    pub verified: bool,
    pub problem: String,
    pub fee_zat: u64,
    pub change_zat: u64,
}

pub struct ApproveResult {
    pub completed: bool,
}

pub struct Balance {
    pub height: u32,
    pub spendable_zat: u64,
    pub change_pending_zat: u64,
    pub incoming_pending_zat: u64,
    pub total_zat: u64,
}

pub struct ReceivedInfo {
    pub txid: String,
    pub amount_zat: u64,
    pub mined_height: u32,
    pub block_time_secs: u32,
    pub confirmations: u32,
    pub memo: String,
    pub is_coinbase: bool,
}

pub struct TxChainFacts {
    pub mined_height: u32,
    pub block_time_secs: u32,
    pub confirmations: u32,
}

pub struct UnapprovedSpendInfo {
    pub txid: String,
    pub mined_height: u32,
}

fn member(seeds: &[u8], material: &[u8]) -> Result<()> {
    identity(seeds)?;
    self::material(material)?;
    Ok(())
}

fn check_payments(network: &str, payments: &[PaymentInput]) -> Result<()> {
    if payments.is_empty() {
        return Err(ZafeError::invalid("Add at least one payment"));
    }
    for p in payments {
        let check = check_address(network.to_owned(), p.address.clone());
        if !check.valid {
            return Err(ZafeError::invalid(check.reason));
        }
        if p.amount_zat == 0 {
            return Err(ZafeError::invalid("Amount must be more than zero"));
        }
        memo_bytes(&p.memo)?;
    }
    Ok(())
}

fn check_proposal_id(id: &str) -> Result<()> {
    match hex::decode(id) {
        Ok(b) if b.len() == 16 => Ok(()),
        _ => Err(ZafeError::invalid("bad proposal id")),
    }
}

pub fn make_vault(seeds: Vec<u8>, invite: String) -> Result<Vec<u8>> {
    identity(&seeds)?;
    Invite::decode(&invite)?;
    not_available_yet("Making the vault's keys")
}

pub fn vault_address(source: VaultSource) -> Result<String> {
    source.check()?;
    not_available_yet("The vault's address")
}

pub fn vault_balance(source: VaultSource) -> Result<Balance> {
    source.check()?;
    not_available_yet("The vault's balance")
}

pub fn list_proposals(source: VaultSource) -> Result<Vec<ProposalInfo>> {
    source.check()?;
    not_available_yet("Payments")
}

pub fn received_payments(source: VaultSource) -> Result<Vec<ReceivedInfo>> {
    source.check()?;
    not_available_yet("Received payments")
}

pub fn unapproved_spends(source: VaultSource) -> Result<Vec<UnapprovedSpendInfo>> {
    source.check()?;
    not_available_yet("Checking the vault's spends")
}

pub fn tx_chain_facts(source: VaultSource, txid: String) -> Result<TxChainFacts> {
    source.check()?;
    match hex::decode(txid) {
        Ok(b) if b.len() == 32 => not_available_yet("Payment confirmations"),
        _ => Err(ZafeError::invalid("bad transaction id")),
    }
}

pub fn estimate_fee(material: Vec<u8>, payments: Vec<PaymentInput>) -> Result<u64> {
    let m = self::material(&material)?;
    check_payments(&m.descriptor.network, &payments)?;
    not_available_yet("The network fee")
}

pub fn propose_payment(
    seeds: Vec<u8>,
    material: Vec<u8>,
    payments: Vec<PaymentInput>,
) -> Result<String> {
    identity(&seeds)?;
    let m = self::material(&material)?;
    check_payments(&m.descriptor.network, &payments)?;
    not_available_yet("Proposing a payment")
}

pub fn review_proposal(material: Vec<u8>, proposal_id: String) -> Result<ReviewInfo> {
    self::material(&material)?;
    check_proposal_id(&proposal_id)?;
    not_available_yet("Checking a payment")
}

pub fn approve_proposal(
    seeds: Vec<u8>,
    material: Vec<u8>,
    proposal_id: String,
) -> Result<ApproveResult> {
    member(&seeds, &material)?;
    check_proposal_id(&proposal_id)?;
    not_available_yet("Approving a payment")
}

pub fn reject_proposal(seeds: Vec<u8>, material: Vec<u8>, proposal_id: String) -> Result<()> {
    member(&seeds, &material)?;
    check_proposal_id(&proposal_id)?;
    not_available_yet("Declining a payment")
}

pub fn cancel_proposal(seeds: Vec<u8>, material: Vec<u8>, proposal_id: String) -> Result<()> {
    member(&seeds, &material)?;
    check_proposal_id(&proposal_id)?;
    not_available_yet("Cancelling a payment")
}

pub fn replace_proposal(seeds: Vec<u8>, material: Vec<u8>, proposal_id: String) -> Result<String> {
    member(&seeds, &material)?;
    check_proposal_id(&proposal_id)?;
    not_available_yet("Replacing a payment")
}

pub fn send_proposal(material: Vec<u8>, proposal_id: String) -> Result<String> {
    self::material(&material)?;
    check_proposal_id(&proposal_id)?;
    not_available_yet("Sending a payment")
}

fn history_rows(material: &[u8]) -> Result<Vec<HistoryRow>> {
    self::material(material)?;
    not_available_yet("The payment history")
}

pub fn export_history_csv(material: Vec<u8>, names: Vec<SignerName>) -> Result<String> {
    Ok(history::to_csv(history_rows(&material)?, &to_map(names)))
}
