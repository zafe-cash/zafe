use std::{
    collections::BTreeMap,
    fs,
    future::Future,
    path::{Path, PathBuf},
};

use serde::{Deserialize, Serialize};
use zafe_bonsai::{
    chain::{Chain, Tip},
    history::{read_history, History, HistoryError, Mined},
    vault::Vault,
    TxId,
};
use zafe_proto::version::{self, DecodeError, Format};
use zcash_client_backend::proto::service;

use crate::{
    file_key::FileKey,
    lightwalletd::{self, ServerError},
    network::ZafeNetwork,
    state_dir,
};

const REREAD_BLOCKS: u32 = 100;
const TIMES_PER_READ: usize = 40;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ServerTip {
    pub tip: Tip,
    pub announced_upgrade: Option<u32>,
}

#[derive(Debug, thiserror::Error)]
pub enum ChainError {
    #[error(transparent)]
    Server(#[from] ServerError),
    #[error("the server's transactions don't add up: {0}")]
    History(#[from] HistoryError),
    #[error("the server put a transaction at block {height}, outside {from} to {to}")]
    WrongHeight { height: u64, from: u32, to: u32 },
    #[error("this device's files: {0}")]
    Files(String),
}

#[derive(Debug, thiserror::Error)]
pub enum SendError {
    #[error(transparent)]
    Server(#[from] ServerError),
    #[error("the network refused the transaction: {0}")]
    Refused(String),
}

pub trait ChainServer: Send {
    fn tip(&mut self) -> impl Future<Output = Result<ServerTip, ServerError>> + Send;

    fn transactions(
        &mut self,
        address: &str,
        from: u32,
        to: u32,
    ) -> impl Future<Output = Result<Vec<(u64, Vec<u8>)>, ServerError>> + Send;

    fn block_time(&mut self, height: u32) -> impl Future<Output = Result<u64, ServerError>> + Send;

    fn send(&mut self, transaction: &[u8]) -> impl Future<Output = Result<(), SendError>> + Send;
}

pub struct Lightwalletd {
    client: lightwalletd::Client,
    network: String,
}

impl Lightwalletd {
    pub async fn connect(endpoint: &str, network: &str) -> Result<Self, ServerError> {
        Ok(Self {
            client: lightwalletd::connect(endpoint).await?,
            network: network.to_owned(),
        })
    }

    pub async fn connect_pooled(endpoint: &str, network: &str) -> Result<Self, ServerError> {
        Ok(Self {
            client: lightwalletd::connect_pooled(endpoint).await?,
            network: network.to_owned(),
        })
    }
}

impl ChainServer for Lightwalletd {
    async fn tip(&mut self) -> Result<ServerTip, ServerError> {
        lightwalletd::check_server(&mut self.client, &self.network, None).await?;
        lightwalletd::tip_with_time(&mut self.client).await
    }

    async fn transactions(
        &mut self,
        address: &str,
        from: u32,
        to: u32,
    ) -> Result<Vec<(u64, Vec<u8>)>, ServerError> {
        lightwalletd::address_transactions(&mut self.client, address, from, to).await
    }

    async fn block_time(&mut self, height: u32) -> Result<u64, ServerError> {
        lightwalletd::block_time(&mut self.client, height).await
    }

    async fn send(&mut self, transaction: &[u8]) -> Result<(), SendError> {
        let request = service::RawTransaction {
            data: transaction.to_vec(),
            height: 0,
        };
        let answer = lightwalletd::send_transaction(&mut self.client, request).await?;
        read_answer(answer.error_code, answer.error_message)
    }
}

fn read_answer(code: i32, message: String) -> Result<(), SendError> {
    let is_already_there = message.contains("already") && message.contains("mempool");
    if code == 0 || is_already_there {
        Ok(())
    } else {
        Err(SendError::Refused(message))
    }
}

#[derive(Clone)]
pub struct VaultFiles {
    dir: PathBuf,
    key: FileKey,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReadyPayment {
    pub id: [u8; 32],
    pub bytes: Vec<u8>,
    pub lock_height: u32,
    pub expiry: u32,
    pub coins: Vec<([u8; 32], u32)>,
    pub replaces: Vec<[u8; 32]>,
}

#[derive(Default, Serialize, Deserialize)]
struct ChainCopy {
    addresses: Vec<String>,
    height: u32,
    time_secs: u64,
    pace: (u32, u64),
    mined: Vec<(u32, Vec<u8>)>,
    times: BTreeMap<u32, u64>,
}

impl VaultFiles {
    pub fn new(dir: impl Into<PathBuf>, key: FileKey) -> Self {
        Self {
            dir: dir.into(),
            key,
        }
    }

    fn read<T: serde::de::DeserializeOwned>(
        &self,
        name: &str,
        format: Format,
    ) -> Result<Option<T>, ChainError> {
        let bytes = match fs::read(self.dir.join(name)) {
            Ok(bytes) => bytes,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(error) => return Err(files(error)),
        };
        let plain = self
            .key
            .open(name, &bytes)
            .ok_or_else(|| files(format!("{name} can't be read")))?;
        version::decode(format, &plain)
            .map(Some)
            .map_err(|error: DecodeError| files(error))
    }

    fn write<T: Serialize>(&self, name: &str, format: Format, value: &T) -> Result<(), ChainError> {
        let path = self.dir.join(name);
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(files)?;
        }
        let plain = version::encode(format, value).map_err(files)?;
        crate::durable::write(&path, &self.key.seal(name, &plain)).map_err(files)
    }

    fn ready_name(id: &[u8; 32]) -> String {
        format!("{}/{}", state_dir::READY_PAYMENTS, hex::encode(id))
    }

    pub fn ready(&self, id: &TxId) -> Result<Option<ReadyPayment>, ChainError> {
        self.read(&Self::ready_name(id.as_ref()), Format::ReadyPayment)
    }

    pub fn keep_ready(&self, payment: &ReadyPayment) -> Result<(), ChainError> {
        self.write(
            &Self::ready_name(&payment.id),
            Format::ReadyPayment,
            payment,
        )
    }

    fn sent_path(&self, id: &[u8; 32]) -> PathBuf {
        self.dir.join(format!("{}.sent", Self::ready_name(id)))
    }

    pub fn note_sent(&self, id: &[u8; 32]) -> Result<(), ChainError> {
        let path = self.sent_path(id);
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(files)?;
        }
        crate::durable::write(&path, &[]).map_err(files)
    }

    pub fn was_sent(&self, id: &TxId) -> bool {
        self.sent_path(id.as_ref()).exists()
    }

    pub fn forget_ready(&self, id: &[u8; 32]) -> Result<(), ChainError> {
        let sent = self.sent_path(id);
        if sent.exists() {
            crate::durable::remove(&sent).map_err(files)?;
        }
        crate::durable::remove(&self.dir.join(Self::ready_name(id))).map_err(files)
    }

    pub fn all_ready(&self) -> Result<Vec<ReadyPayment>, ChainError> {
        let entries = match fs::read_dir(self.dir.join(state_dir::READY_PAYMENTS)) {
            Ok(entries) => entries,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
            Err(error) => return Err(files(error)),
        };
        let mut out = Vec::new();
        for entry in entries {
            let name = entry.map_err(files)?.file_name();
            let id = name
                .to_str()
                .and_then(|name| hex::decode(name).ok())
                .and_then(|bytes| <[u8; 32]>::try_from(bytes).ok());
            if let Some(id) = id {
                out.extend(self.read(&Self::ready_name(&id), Format::ReadyPayment)?);
            }
        }
        out.sort_by_key(|payment: &ReadyPayment| (payment.lock_height, payment.id));
        Ok(out)
    }

    pub fn changes_seen(&self) -> Result<BTreeMap<[u8; 32], u32>, ChainError> {
        Ok(self
            .read(state_dir::CHANGES_SEEN, Format::ChangesSeen)?
            .unwrap_or_default())
    }

    pub fn keep_changes_seen(&self, seen: &BTreeMap<[u8; 32], u32>) -> Result<(), ChainError> {
        self.write(state_dir::CHANGES_SEEN, Format::ChangesSeen, seen)
    }

    pub fn moves_seen(&self) -> Result<BTreeMap<[u8; 32], u32>, ChainError> {
        Ok(self
            .read(state_dir::MOVES_SEEN, Format::ChangesSeen)?
            .unwrap_or_default())
    }

    pub fn keep_moves_seen(&self, seen: &BTreeMap<[u8; 32], u32>) -> Result<(), ChainError> {
        self.write(state_dir::MOVES_SEEN, Format::ChangesSeen, seen)
    }

    pub(crate) fn record<T: serde::de::DeserializeOwned>(
        &self,
        name: &str,
    ) -> Result<Option<T>, ChainError> {
        self.read(name, Format::ChangeFile)
    }

    pub(crate) fn keep_record<T: Serialize>(
        &self,
        name: &str,
        value: &T,
    ) -> Result<(), ChainError> {
        self.write(name, Format::ChangeFile, value)
    }

    pub(crate) fn keep_record_once<T: Serialize>(
        &self,
        name: &str,
        value: &T,
    ) -> Result<(), ChainError> {
        let path = self.dir.join(name);
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(files)?;
        }
        let plain = version::encode(Format::ChangeFile, value).map_err(files)?;
        crate::durable::create_new(&path, &self.key.seal(name, &plain))
            .map(drop)
            .map_err(files)
    }

    pub fn last_read_at(&self) -> Option<u64> {
        fs::metadata(self.dir.join(state_dir::CHAIN_COPY))
            .and_then(|found| found.modified())
            .ok()?
            .duration_since(std::time::UNIX_EPOCH)
            .ok()
            .map(|since| since.as_secs())
    }

    pub(crate) fn key(&self) -> &FileKey {
        &self.key
    }

    pub fn path(&self) -> &Path {
        &self.dir
    }
}

fn files(error: impl core::fmt::Display) -> ChainError {
    ChainError::Files(error.to_string())
}

#[derive(Clone, Debug)]
pub struct ChainView {
    pub chain: Chain<ZafeNetwork>,
    pub tip: Tip,
    pub history: History,
    pub times: BTreeMap<u32, u64>,
    pub is_off_the_clock: bool,
    pub runs_ahead: bool,
}

pub struct NoServer;

fn no_server() -> ServerError {
    ServerError::Remote {
        failure: crate::net::NetFailure::Unreachable,
        message: "this is the phone's own copy".into(),
    }
}

impl ChainServer for NoServer {
    async fn tip(&mut self) -> Result<ServerTip, ServerError> {
        Err(no_server())
    }

    async fn transactions(
        &mut self,
        _: &str,
        _: u32,
        _: u32,
    ) -> Result<Vec<(u64, Vec<u8>)>, ServerError> {
        Err(no_server())
    }

    async fn block_time(&mut self, _: u32) -> Result<u64, ServerError> {
        Err(no_server())
    }

    async fn send(&mut self, _: &[u8]) -> Result<(), SendError> {
        Err(no_server().into())
    }
}

pub fn chain_from_copy(
    network: ZafeNetwork,
    vaults: &[&Vault],
    files: &VaultFiles,
) -> Result<Option<ChainView>, ChainError> {
    let addresses: Vec<String> = vaults.iter().map(|vault| vault.address()).collect();
    let copy = files
        .read::<ChainCopy>(state_dir::CHAIN_COPY, Format::ChainCopy)?
        .filter(|copy| copy.height > 0 && copy.addresses == addresses);
    let Some(copy) = copy else {
        return Ok(None);
    };
    let mined: Vec<Mined> = copy
        .mined
        .into_iter()
        .map(|(height, bytes)| Mined { height, bytes })
        .collect();
    Ok(Some(ChainView {
        chain: Chain::new(network, None),
        tip: Tip {
            height: copy.height,
            time_secs: copy.time_secs,
        },
        history: read_history(vaults, &mined)?,
        times: copy.times,
        is_off_the_clock: false,
        runs_ahead: false,
    }))
}

pub async fn read_chain<S: ChainServer>(
    server: &mut S,
    network: ZafeNetwork,
    vaults: &[&Vault],
    birthday: u32,
    files: &VaultFiles,
) -> Result<ChainView, ChainError> {
    let ServerTip {
        tip,
        announced_upgrade,
    } = server.tip().await?;
    let addresses: Vec<String> = vaults.iter().map(|vault| vault.address()).collect();
    let copy = match files.read::<ChainCopy>(state_dir::CHAIN_COPY, Format::ChainCopy) {
        Ok(Some(copy)) if copy.addresses == addresses => copy,
        Ok(_) => ChainCopy::default(),
        Err(error) => {
            tracing::warn!("reading the vault's transactions again: {error}");
            ChainCopy::default()
        }
    };
    if copy.height > 0 {
        lightwalletd::check_server_tip(tip.height, Some(copy.height))?;
    }
    let (height, time_secs) = copy.pace;
    let earlier = if height > 0 {
        Tip { height, time_secs }
    } else {
        tip
    };
    let is_off_the_clock =
        !matches!(network, ZafeNetwork::Regtest(_)) && !tip.keeps_pace_with(earlier);
    let runs_ahead = tip.runs_ahead_of(earlier);
    let pace = match runs_ahead {
        true => earlier,
        false => tip.furthest_ahead(earlier),
    };
    let from = copy
        .height
        .saturating_sub(REREAD_BLOCKS)
        .max(birthday)
        .min(tip.height);
    let mut times = copy.times;
    times.retain(|height, _| *height < from);
    let mut mined: Vec<Mined> = copy
        .mined
        .into_iter()
        .filter(|(height, _)| *height < from)
        .map(|(height, bytes)| Mined { height, bytes })
        .collect();
    for address in &addresses {
        for (height, bytes) in server.transactions(address, from, tip.height).await? {
            let found = u32::try_from(height)
                .ok()
                .filter(|height| (from..=tip.height).contains(height))
                .ok_or(ChainError::WrongHeight {
                    height,
                    from,
                    to: tip.height,
                })?;
            let entry = Mined {
                height: found,
                bytes,
            };
            if !mined.contains(&entry) {
                mined.push(entry);
            }
        }
    }
    let history = read_history(vaults, &mined)?;
    read_times(server, &history, &mut times).await;
    if !is_off_the_clock {
        files.write(
            state_dir::CHAIN_COPY,
            Format::ChainCopy,
            &ChainCopy {
                addresses,
                height: tip.height,
                time_secs: tip.time_secs,
                pace: (pace.height, pace.time_secs),
                mined: mined
                    .into_iter()
                    .map(|entry| (entry.height, entry.bytes))
                    .collect(),
                times: times.clone(),
            },
        )?;
    }
    Ok(ChainView {
        chain: Chain::new(network, announced_upgrade),
        tip,
        history,
        times,
        is_off_the_clock,
        runs_ahead,
    })
}

async fn read_times<S: ChainServer>(
    server: &mut S,
    history: &History,
    times: &mut BTreeMap<u32, u64>,
) {
    let mut missing: Vec<u32> = history
        .movements
        .iter()
        .map(|movement| movement.height)
        .filter(|height| !times.contains_key(height))
        .collect();
    missing.sort_unstable_by(|a, b| b.cmp(a));
    missing.dedup();
    for height in missing.into_iter().take(TIMES_PER_READ) {
        match server.block_time(height).await {
            Ok(time) => {
                times.insert(height, time);
            }
            Err(error) => {
                tracing::warn!("reading a block's time: {error}");
                return;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_payment_the_node_already_holds_counts_as_sent() {
        let read = |code, message: &str| read_answer(code, message.to_owned());
        assert!(read(0, "").is_ok());
        assert!(read(-1, "transaction already exists in mempool").is_ok());
        for message in ["transaction is locked until after block height 143", ""] {
            assert!(matches!(read(-1, message), Err(SendError::Refused(_))));
        }
    }
}
