use zafe_core::wallet::{VaultWallet, WalletError};

use super::{
    error::ZafeError,
    vault::{material, network, wallet_key, wallet_lock, wallet_path},
};

pub struct ReceivedInfo {
    pub txid: String,
    pub amount_zat: u64,
    pub mined_height: u32,
    pub block_time_secs: u32,
    pub confirmations: u32,
    pub memo: String,
    pub is_coinbase: bool,
}

pub fn list_received(
    db_dir: String,
    db_key: Vec<u8>,
    material: Vec<u8>,
) -> Result<Vec<ReceivedInfo>, ZafeError> {
    let m = self::material(&material)?;
    let net = network(&m.descriptor.network)?;
    let key = wallet_key(&db_key)?;
    let path = wallet_path(&db_dir, &m);
    let _guard = wallet_lock();
    received_at(&path, &key, net)
}

pub struct TxChainFacts {
    pub mined_height: u32,
    pub block_time_secs: u32,
    pub confirmations: u32,
}

pub fn tx_chain_facts(
    db_dir: String,
    db_key: Vec<u8>,
    material: Vec<u8>,
    txid: String,
) -> Result<TxChainFacts, ZafeError> {
    let m = self::material(&material)?;
    let net = network(&m.descriptor.network)?;
    let key = wallet_key(&db_key)?;
    let path = wallet_path(&db_dir, &m);
    let _guard = wallet_lock();
    chain_facts_at(&path, &key, net, &txid)
}

pub(crate) fn chain_facts_at(
    path: &std::path::Path,
    key: &zafe_core::wallet::WalletKey,
    net: zafe_core::wallet::ZafeNetwork,
    txid: &str,
) -> Result<TxChainFacts, ZafeError> {
    let unmined = TxChainFacts {
        mined_height: 0,
        block_time_secs: 0,
        confirmations: 0,
    };
    let mut id: [u8; 32] = hex::decode(txid)
        .ok()
        .and_then(|b| b.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("bad transaction id"))?;
    id.reverse();
    if !path.exists() {
        return Ok(unmined);
    }
    let wallet = match VaultWallet::open(path, key, net) {
        Ok(w) => w,
        Err(WalletError::WrongKey) => return Ok(unmined),
        Err(e) => return Err(e.into()),
    };
    let Some((mined, time)) = wallet.mined_at(&id)? else {
        return Ok(unmined);
    };
    let tip = wallet.chain_height()?.unwrap_or(0);
    Ok(TxChainFacts {
        mined_height: mined,
        block_time_secs: time.and_then(|t| u32::try_from(t).ok()).unwrap_or(0),
        confirmations: if tip < mined { 0 } else { tip - mined + 1 },
    })
}

pub(crate) fn received_at(
    path: &std::path::Path,
    key: &zafe_core::wallet::WalletKey,
    net: zafe_core::wallet::ZafeNetwork,
) -> Result<Vec<ReceivedInfo>, ZafeError> {
    if !path.exists() {
        return Ok(vec![]);
    }
    let wallet = match VaultWallet::open(path, key, net) {
        Ok(w) => w,
        Err(WalletError::WrongKey) => return Ok(vec![]),
        Err(e) => return Err(e.into()),
    };
    let tip = wallet.chain_height()?.unwrap_or(0);
    Ok(wallet
        .received_payments()?
        .into_iter()
        .map(|p| {
            let mined = p.mined_height.unwrap_or(0);
            ReceivedInfo {
                txid: p.txid,
                amount_zat: p.amount_zat,
                mined_height: mined,
                block_time_secs: p.block_time.unwrap_or(0),
                confirmations: if mined == 0 || tip < mined {
                    0
                } else {
                    tip - mined + 1
                },
                memo: super::proposals::visible_text(&p.memos.join("\n\n")),
                is_coinbase: p.coinbase,
            }
        })
        .collect())
}
