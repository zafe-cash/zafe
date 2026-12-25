use std::{
    collections::BTreeMap,
    fs,
    future::Future,
    path::{Path, PathBuf},
};

use serde::{Deserialize, Serialize};
use zafe_bonsai::{
    chain::{Chain, Line, Tip, PACE_BLOCKS, TIP_LEAD_BLOCKS},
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
const WHOLE_READ_SECS: u64 = 24 * 3600;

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
    #[error("two servers disagree about the block height: {here} and {there}")]
    ServersDisagree { here: u32, there: u32 },
    #[error("the second server is the first one")]
    SameServer,
    #[error("the server's time is too far from this phone's clock")]
    WrongTime,
}

#[derive(Debug, thiserror::Error)]
pub enum SendError {
    #[error(transparent)]
    Server(#[from] ServerError),
    #[error("the network refused the transaction: {0}")]
    Refused(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NotSentBecause {
    CoinsMayBeSpent,
    Refused,
    NoAnswer,
}

const COINS_MAY_BE_SPENT: [&str; 6] = [
    "transaction inputs were spent, or nullifiers were revealed",
    "transaction was committed to the best chain",
    "another transaction in the mempool has already spent some of its inputs",
    "could not find transparent input UTXO",
    "transparent double-spend",
    "possible double-spend",
];

impl SendError {
    pub fn cause(&self) -> NotSentBecause {
        match self {
            Self::Server(_) => NotSentBecause::NoAnswer,
            Self::Refused(said) if COINS_MAY_BE_SPENT.iter().any(|known| said.contains(known)) => {
                NotSentBecause::CoinsMayBeSpent
            }
            Self::Refused(_) => NotSentBecause::Refused,
        }
    }
}

pub trait ChainServer: Send {
    fn name(&self) -> String;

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
    client: Option<lightwalletd::Client>,
    endpoint: String,
    network: String,
}

impl Lightwalletd {
    pub async fn connect(endpoint: &str, network: &str) -> Result<Self, ServerError> {
        Ok(Self {
            client: Some(lightwalletd::connect(endpoint).await?),
            endpoint: endpoint.to_owned(),
            network: network.to_owned(),
        })
    }

    pub async fn connect_pooled(endpoint: &str, network: &str) -> Result<Self, ServerError> {
        Ok(Self {
            client: Some(lightwalletd::connect_pooled(endpoint).await?),
            endpoint: endpoint.to_owned(),
            network: network.to_owned(),
        })
    }

    pub async fn connect_if_it_answers(endpoint: &str, network: &str) -> Self {
        Self::connect_pooled(endpoint, network)
            .await
            .unwrap_or_else(|error| {
                tracing::warn!("going on without the Zcash server: {error}");
                Self {
                    client: None,
                    endpoint: endpoint.to_owned(),
                    network: network.to_owned(),
                }
            })
    }

    fn client(&mut self) -> Result<&mut lightwalletd::Client, ServerError> {
        self.client
            .as_mut()
            .ok_or_else(|| unreachable("the Zcash server doesn't answer"))
    }
}

impl ChainServer for Lightwalletd {
    fn name(&self) -> String {
        self.endpoint.clone()
    }

    async fn tip(&mut self) -> Result<ServerTip, ServerError> {
        let network = self.network.clone();
        let client = self.client()?;
        lightwalletd::check_server(client, &network, None).await?;
        lightwalletd::tip_with_time(client).await
    }

    async fn transactions(
        &mut self,
        address: &str,
        from: u32,
        to: u32,
    ) -> Result<Vec<(u64, Vec<u8>)>, ServerError> {
        lightwalletd::address_transactions(self.client()?, address, from, to).await
    }

    async fn block_time(&mut self, height: u32) -> Result<u64, ServerError> {
        lightwalletd::block_time(self.client()?, height).await
    }

    async fn send(&mut self, transaction: &[u8]) -> Result<(), SendError> {
        let request = service::RawTransaction {
            data: transaction.to_vec(),
            height: 0,
        };
        let answer = lightwalletd::send_transaction(self.client()?, request).await?;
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
    server: String,
    addresses: Vec<String>,
    height: u32,
    time_secs: u64,
    whole_at: u64,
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

    pub fn clock(&self) -> Result<Option<Line>, ChainError> {
        let kept: Option<(u32, u64)> = self.read(state_dir::CHAIN_CLOCK, Format::ChainClock)?;
        Ok(kept.map(|(height, at_secs)| Line { height, at_secs }))
    }

    fn keep_clock(&self, line: Line) -> Result<(), ChainError> {
        self.write(
            state_dir::CHAIN_CLOCK,
            Format::ChainClock,
            &(line.height, line.at_secs),
        )
    }

    pub fn take_clock_of(&self, earlier: &VaultFiles) -> Result<(), ChainError> {
        match (self.clock()?, earlier.clock()?) {
            (None, Some(line)) => self.keep_clock(line),
            _ => Ok(()),
        }
    }

    pub(crate) fn record<T: serde::de::DeserializeOwned>(
        &self,
        name: &str,
    ) -> Result<Option<T>, ChainError> {
        self.read(name, Format::ChangeFile)
    }

    pub(crate) fn has_record(&self, name: &str) -> bool {
        self.dir.join(name).exists()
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
    pub clock: Clock,
    pub wait_from: u32,
    pub server_height: u32,
    pub surely_reached: u32,
    pub is_a_copy: bool,
}

impl ChainView {
    pub fn is_sure(&self) -> bool {
        !self.is_a_copy && self.clock.is_sure()
    }

    pub fn is_surely_past(&self, height: u32) -> bool {
        self.is_sure() && self.surely_reached > height
    }

    pub fn is_empty(&self) -> bool {
        self.server_height == 0
    }

    pub fn nothing_known(network: ZafeNetwork) -> Self {
        Self {
            chain: Chain::new(network, None),
            tip: Tip {
                height: 0,
                time_secs: 0,
            },
            history: History::default(),
            times: BTreeMap::new(),
            clock: Clock::NotChecked,
            wait_from: 0,
            server_height: 0,
            surely_reached: 0,
            is_a_copy: true,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Clock {
    NotChecked,
    Fits,
    Behind,
    Ahead,
    WrongTime,
}

impl Clock {
    pub fn is_sure(self) -> bool {
        matches!(self, Clock::NotChecked | Clock::Fits | Clock::Behind)
    }
}

fn unreachable(message: &str) -> ServerError {
    ServerError::Remote {
        failure: crate::net::NetFailure::Unreachable,
        message: message.into(),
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
        clock: Clock::NotChecked,
        wait_from: copy.height,
        server_height: copy.height,
        surely_reached: copy.height,
        is_a_copy: true,
    }))
}

struct Reading {
    tip: Tip,
    clock: Clock,
    wait_from: u32,
    surely_reached: u32,
}

fn hold_against_the_clock(
    told: Tip,
    network: ZafeNetwork,
    files: &VaultFiles,
    now_secs: u64,
) -> Result<Reading, ChainError> {
    let plain = |clock| Reading {
        tip: told,
        clock,
        wait_from: told.height,
        surely_reached: told.height,
    };
    if matches!(network, ZafeNetwork::Regtest(_)) {
        return Ok(plain(Clock::NotChecked));
    }
    let kept = files.clock().unwrap_or_else(|error| {
        tracing::warn!("the chain clock starts again: {error}");
        None
    });
    if !told.is_fresh(now_secs) {
        return Ok(match kept {
            Some(line) => within(told, line, Clock::WrongTime, now_secs),
            None => Reading {
                surely_reached: 0,
                ..plain(Clock::WrongTime)
            },
        });
    }
    let line = kept.unwrap_or(Line {
        height: told.height,
        at_secs: now_secs,
    });
    let next = line.follow(told.height, now_secs);
    if kept != Some(next) {
        files.keep_clock(next)?;
    }
    let (lowest, highest) = (line.lowest(now_secs), line.highest(now_secs));
    let clock = match told.height {
        height if height > highest => Clock::Ahead,
        height if height < lowest => Clock::Behind,
        _ => Clock::Fits,
    };
    Ok(within(told, line, clock, now_secs))
}

fn within(told: Tip, line: Line, clock: Clock, now_secs: u64) -> Reading {
    let (lowest, highest) = (line.lowest(now_secs), line.highest(now_secs));
    let height = told.height.min(highest);
    Reading {
        tip: Tip { height, ..told },
        clock,
        wait_from: height.max(lowest),
        surely_reached: lowest.min(told.height),
    }
}

pub async fn confirm_height<A: ChainServer, B: ChainServer>(
    server: &mut A,
    second: &mut B,
    files: &VaultFiles,
    now_secs: u64,
) -> Result<u32, ChainError> {
    if server.name() == second.name() {
        return Err(ChainError::SameServer);
    }
    let (here, there) = (server.tip().await?.tip, second.tip().await?.tip);
    if !here.is_fresh(now_secs) || !there.is_fresh(now_secs) {
        return Err(ChainError::WrongTime);
    }
    if here.height.abs_diff(there.height) > TIP_LEAD_BLOCKS {
        return Err(ChainError::ServersDisagree {
            here: here.height,
            there: there.height,
        });
    }
    files.keep_clock(Line {
        height: here.height,
        at_secs: now_secs,
    })?;
    Ok(here.height)
}

async fn read_mined<S: ChainServer>(
    server: &mut S,
    addresses: &[String],
    kept: &[(u32, Vec<u8>)],
    from: u32,
    to: u32,
) -> Result<Vec<Mined>, ChainError> {
    let mut mined: Vec<Mined> = kept
        .iter()
        .filter(|(height, _)| *height < from)
        .map(|(height, bytes)| Mined {
            height: *height,
            bytes: bytes.clone(),
        })
        .collect();
    for address in addresses {
        for (height, bytes) in server.transactions(address, from, to).await? {
            let found = u32::try_from(height)
                .ok()
                .filter(|height| (from..=to).contains(height))
                .ok_or(ChainError::WrongHeight { height, from, to })?;
            let entry = Mined {
                height: found,
                bytes,
            };
            if !mined.contains(&entry) {
                mined.push(entry);
            }
        }
    }
    Ok(mined)
}

pub async fn read_chain<S: ChainServer>(
    server: &mut S,
    network: ZafeNetwork,
    vaults: &[&Vault],
    birthday: u32,
    files: &VaultFiles,
    now_secs: u64,
) -> Result<ChainView, ChainError> {
    let ServerTip {
        tip: told,
        announced_upgrade,
    } = server.tip().await?;
    let name = server.name();
    let addresses: Vec<String> = vaults.iter().map(|vault| vault.address()).collect();
    let mut copy = match files.read::<ChainCopy>(state_dir::CHAIN_COPY, Format::ChainCopy) {
        Ok(Some(copy)) if copy.addresses == addresses && copy.server == name => copy,
        Ok(_) => ChainCopy::default(),
        Err(error) => {
            tracing::warn!("reading the vault's transactions again: {error}");
            ChainCopy::default()
        }
    };
    let is_a_short_lag = copy.height.saturating_sub(told.height) <= PACE_BLOCKS;
    let was_told_too_much = told.height < copy.height && told.time_secs > copy.time_secs;
    if is_a_short_lag && !was_told_too_much {
        lightwalletd::check_server_tip(told.height, Some(copy.height))?;
    }
    if !is_a_short_lag || was_told_too_much || copy.whole_at.abs_diff(now_secs) >= WHOLE_READ_SECS {
        copy = ChainCopy::default();
    }
    let Reading {
        tip,
        clock,
        wait_from,
        surely_reached,
    } = hold_against_the_clock(told, network, files, now_secs)?;
    let first = birthday.min(told.height);
    let again = copy
        .height
        .saturating_sub(REREAD_BLOCKS)
        .clamp(first, told.height);
    let mut from = again;
    let (mined, history) = loop {
        let mined = read_mined(server, &addresses, &copy.mined, from, told.height).await?;
        match read_history(vaults, &mined) {
            Ok(history) => break (mined, history),
            Err(error) if from > first => {
                tracing::warn!("reading the vault's whole history again: {error}");
                from = first;
            }
            Err(error) => return Err(error.into()),
        }
    };
    let mut times = copy.times;
    times.retain(|height, _| *height < from);
    read_times(server, &history, &mut times).await;
    if clock.is_sure() {
        let whole_at = match from == first {
            true => now_secs,
            false => copy.whole_at,
        };
        files.write(
            state_dir::CHAIN_COPY,
            Format::ChainCopy,
            &ChainCopy {
                server: name,
                addresses,
                height: told.height,
                time_secs: told.time_secs,
                whole_at,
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
        clock,
        wait_from,
        server_height: told.height,
        surely_reached,
        is_a_copy: false,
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

    #[test]
    fn a_node_that_finds_the_coins_gone_is_told_apart_from_other_refusals() {
        let until_reset = "any transaction with the same effects will be rejected from the mempool until a chain reset: ";
        let until_block =
            "the transaction will be rejected from the mempool until the next chain tip block: ";
        let cause = |said: String| SendError::Refused(said).cause();
        for said in [
            format!("{until_reset}transaction inputs were spent, or nullifiers were revealed, in the best chain"),
            format!("{until_reset}transaction was committed to the best chain"),
            "any transaction with the same effects will be rejected from the mempool until the next chain tip block: transaction rejected because another transaction in the mempool has already spent some of its inputs".to_owned(),
            format!("{until_block}transaction did not pass consensus validation: could not find transparent input UTXO in the best chain or mempool"),
        ] {
            assert_eq!(cause(said.clone()), NotSentBecause::CoinsMayBeSpent, "{said}");
        }
        for said in [
            format!("{until_reset}best chain tip has reached transaction expiry height"),
            "transaction dropped because the queue is full".to_owned(),
            "mempool is disabled since synchronization is behind the chain tip".to_owned(),
            String::new(),
        ] {
            assert_eq!(cause(said.clone()), NotSentBecause::Refused, "{said}");
        }
        let gone = SendError::Server(unreachable("the Zcash server doesn't answer"));
        assert_eq!(gone.cause(), NotSentBecause::NoAnswer);
    }
}
