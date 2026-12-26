use std::{
    collections::{BTreeMap, BTreeSet, HashSet},
    fs,
    future::Future,
    path::{Path, PathBuf},
};

use serde::{Deserialize, Serialize};
use zafe_bonsai::{
    chain::{Chain, Line, Tip, Unread, PACE_BLOCKS, TIP_LEAD_BLOCKS},
    history::{add_up, read_entries, Entry, History, HistoryError, KnownCoins, Mined},
    spending::KnownTo,
    vault::Vault,
    TxId,
};
use zafe_proto::version::{self, DecodeError, Format};
use zcash_client_backend::proto::service;

use crate::{
    file_key::FileKey,
    lightwalletd::{self, ServerError},
    net::NetFailure,
    network::ZafeNetwork,
    second_server::SecondWords,
    state_dir,
};

const MOST_ASKED_AGAIN: usize = 20;
const REREAD_BLOCKS: u32 = 100;
const TIMES_PER_READ: usize = 40;
const WHOLE_READ_SECS: u64 = 24 * 3600;
const CHECK_BYTES: usize = 16 * 1024 * 1024;
const SAVE_BYTES: usize = 32 * 1024 * 1024;
const FIRST_BYTES: usize = 256 * 1024 * 1024;
const CHECK_OVERDUE_SECS: u64 = 3 * WHOLE_READ_SECS;
const SMALL_RANGE_BYTES: usize = lightwalletd::MOST_RANGE_BYTES / 4;
const MOST_TIMEOUTS: usize = 3;
const TIMEOUT_CUT: u32 = 16;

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
    #[error("still reading the vault's history: up to block {read_to} of {height}")]
    StillReading { read_to: u32, height: u32 },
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

impl From<Unread> for ChainError {
    fn from(unread: Unread) -> Self {
        Self::StillReading {
            read_to: unread.read_to,
            height: unread.server_height,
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

    fn mined_at(
        &mut self,
        id: &TxId,
    ) -> impl Future<Output = Result<Option<u32>, ServerError>> + Send;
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

    async fn mined_at(&mut self, id: &TxId) -> Result<Option<u32>, ServerError> {
        lightwalletd::mined_at(self.client()?, id).await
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

#[derive(Clone, Serialize, Deserialize)]
struct ChainCopy {
    server: String,
    addresses: Vec<String>,
    height: u32,
    time_secs: u64,
    whole_at: u64,
    entries: Vec<Entry>,
    times: BTreeMap<u32, u64>,
}

#[derive(Serialize, Deserialize)]
struct ChainCheck {
    server: String,
    addresses: Vec<String>,
    next: u32,
    span: u32,
    entries: Vec<Entry>,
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

    pub fn has_ready(&self, id: &TxId) -> bool {
        self.dir.join(Self::ready_name(id.as_ref())).exists()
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
        for path in [self.sent_path(id), self.dir.join(Self::ready_name(id))] {
            if path.exists() {
                crate::durable::remove(&path).map_err(files)?;
            }
        }
        Ok(())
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
                match self.ready(&TxId::from_bytes(id)) {
                    Ok(ready) => out.extend(ready),
                    Err(error) => tracing::warn!("one kept transaction is skipped: {error}"),
                }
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

    pub fn second_words(&self) -> Result<SecondWords, ChainError> {
        Ok(self
            .read(state_dir::SECOND_WORDS, Format::SecondWords)
            .unwrap_or_else(|error| {
                tracing::warn!("asking the second server again: {error}");
                None
            })
            .unwrap_or_default())
    }

    pub(crate) fn keep_second_words(&self, words: &SecondWords) -> Result<(), ChainError> {
        self.write(state_dir::SECOND_WORDS, Format::SecondWords, words)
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

    fn forget_check(&self) -> Result<(), ChainError> {
        let path = self.dir.join(state_dir::CHAIN_CHECK);
        match path.exists() {
            true => crate::durable::remove(&path).map_err(files),
            false => Ok(()),
        }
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

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Unchecked {
    pub since_secs: u64,
    pub stopped_by: Option<String>,
}

#[derive(Clone, Debug)]
pub struct ChainView {
    pub server: String,
    pub chain: Chain<ZafeNetwork>,
    pub tip: Tip,
    pub history: History,
    pub times: BTreeMap<u32, u64>,
    pub clock: Clock,
    pub wait_from: u32,
    pub server_height: u32,
    pub surely_reached: u32,
    pub read_to: u32,
    pub unchecked: Option<Unchecked>,
    pub is_a_copy: bool,
}

impl ChainView {
    pub fn is_sure(&self) -> bool {
        !self.is_a_copy && self.clock.is_sure()
    }

    pub fn is_surely_past(&self, height: u32) -> bool {
        self.is_sure() && self.surely_reached > height
    }

    pub fn known_to(&self) -> KnownTo {
        KnownTo(self.read_to.min(self.tip.height))
    }

    pub fn unread(&self) -> Option<Unread> {
        (self.is_a_copy || self.read_to < self.server_height).then_some(Unread {
            read_to: self.read_to,
            server_height: self.server_height,
        })
    }

    pub fn is_empty(&self) -> bool {
        self.server_height == 0
    }

    pub fn nothing_known(network: ZafeNetwork) -> Self {
        Self {
            server: String::new(),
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
            read_to: 0,
            unchecked: None,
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

pub(crate) fn unreachable(message: &str) -> ServerError {
    ServerError::Remote {
        failure: NetFailure::Unreachable,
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
    Ok(Some(ChainView {
        server: copy.server,
        chain: Chain::new(network, None),
        tip: Tip {
            height: copy.height,
            time_secs: copy.time_secs,
        },
        history: add_up(&copy.entries)?,
        times: copy.times,
        clock: Clock::NotChecked,
        wait_from: copy.height,
        server_height: copy.height,
        surely_reached: copy.height,
        read_to: copy.height,
        unchecked: None,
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

fn is_worth_a_retry(error: &ChainError) -> bool {
    match error {
        ChainError::Server(ServerError::Remote { failure, .. }) => *failure != NetFailure::Timeout,
        _ => false,
    }
}

struct Part {
    entries: Vec<Entry>,
    next: u32,
    span: u32,
    size: usize,
    stopped_by: Option<ChainError>,
}

enum Checked {
    Whole(Vec<Entry>, Box<History>),
    UpTo(u32),
}

struct Scope<'a> {
    vaults: &'a [&'a Vault],
    addresses: &'a [String],
    first: u32,
    told: Tip,
}

impl Scope<'_> {
    async fn read_range<S: ChainServer>(
        &self,
        server: &mut S,
        (from, to): (u32, u32),
        known: &mut KnownCoins,
    ) -> Result<(Vec<Entry>, usize), ChainError> {
        let mut seen = HashSet::new();
        let mut found = Vec::new();
        let mut size = 0usize;
        for address in self.addresses {
            for (height, bytes) in server.transactions(address, from, to).await? {
                let height = u32::try_from(height)
                    .ok()
                    .filter(|height| (from..=to).contains(height))
                    .ok_or(ChainError::WrongHeight { height, from, to })?;
                size = size.saturating_add(bytes.len());
                if seen.insert((height, bytes.clone())) {
                    found.push(Mined { height, bytes });
                }
            }
        }
        Ok((read_entries(self.vaults, known, &found), size))
    }

    async fn read_blocks<S: ChainServer>(
        &self,
        server: &mut S,
        (from, to): (u32, u32),
        (span, most_bytes): (u32, usize),
        mut known: KnownCoins,
    ) -> Part {
        let mut part = Part {
            entries: Vec::new(),
            next: from,
            span: span.max(1),
            size: 0,
            stopped_by: None,
        };
        let mut timeouts = 0;
        while part.next <= to && part.size < most_bytes {
            let end = part.next.saturating_add(part.span - 1).min(to);
            let blocks = end - part.next + 1;
            match self.read_range(server, (part.next, end), &mut known).await {
                Ok((found, bytes)) => {
                    part.entries.extend(found);
                    part.size = part.size.saturating_add(bytes);
                    part.next = end + 1;
                    if bytes < SMALL_RANGE_BYTES {
                        part.span = part.span.saturating_mul(2);
                    }
                }
                Err(error) => {
                    let cut = match &error {
                        ChainError::Server(ServerError::Remote { failure, .. }) => match failure {
                            NetFailure::Server => 2,
                            NetFailure::Timeout => TIMEOUT_CUT,
                            _ => 1,
                        },
                        _ => 1,
                    };
                    timeouts += usize::from(cut == TIMEOUT_CUT);
                    if cut == 1 || blocks == 1 || timeouts > MOST_TIMEOUTS {
                        part.stopped_by = Some(error);
                        return part;
                    }
                    part.span = (blocks / cut).max(1);
                }
            }
        }
        part
    }

    async fn ask_again_what_isnt_proven<S: ChainServer>(
        &self,
        server: &mut S,
        entries: &mut Vec<Entry>,
    ) -> Result<(), ChainError> {
        let unproven = add_up(entries)?.unproven;
        let heights: BTreeSet<u32> = unproven.iter().map(|one| one.height).collect();
        for height in heights.into_iter().take(MOST_ASKED_AGAIN) {
            let others = entries.iter().filter(|entry| entry.height() != height);
            let mut known = KnownCoins::of(others);
            match self.read_range(server, (height, height), &mut known).await {
                Ok((found, _)) => {
                    entries.retain(|entry| entry.height() != height);
                    entries.extend(found);
                }
                Err(error) => {
                    tracing::warn!("asking again about block {height}: {error}");
                    break;
                }
            }
        }
        Ok(())
    }

    async fn follow<S: ChainServer>(
        &self,
        server: &mut S,
        copy: &ChainCopy,
    ) -> Result<(ChainCopy, History, Option<ChainError>), ChainError> {
        let to = self.told.height;
        let from = copy
            .height
            .saturating_sub(REREAD_BLOCKS)
            .clamp(self.first, to);
        let mut next = copy.clone();
        next.entries.retain(|entry| entry.height() < from);
        self.ask_again_what_isnt_proven(server, &mut next.entries)
            .await?;
        let whole = (to - from + 1, usize::MAX);
        let mut part = self
            .read_blocks(server, (from, to), whole, KnownCoins::of(&next.entries))
            .await;
        if part.stopped_by.as_ref().is_some_and(is_worth_a_retry) {
            let rest = (part.next, to);
            let known = KnownCoins::of(next.entries.iter().chain(&part.entries));
            let whole = (part.span, usize::MAX);
            let again = self.read_blocks(server, rest, whole, known).await;
            part.entries.extend(again.entries);
            (part.next, part.stopped_by) = (again.next, again.stopped_by);
        }
        let height = part.next.saturating_sub(1);
        if height < copy.height.min(to) {
            return Err(part
                .stopped_by
                .unwrap_or_else(|| files("the new blocks weren't read")));
        }
        next.entries.extend(part.entries);
        next.times.retain(|height, _| *height < from);
        next.height = height;
        if part.stopped_by.is_none() {
            next.time_secs = self.told.time_secs;
        }
        let history = add_up(&next.entries)?;
        Ok((next, history, part.stopped_by))
    }

    async fn check<S: ChainServer>(
        &self,
        server: &mut S,
        files: &VaultFiles,
        may_save: bool,
        followed: Option<&ChainCopy>,
        most_bytes: Option<usize>,
    ) -> Result<Checked, ChainError> {
        let to = self.told.height;
        let settled = to.saturating_sub(REREAD_BLOCKS);
        let name = server.name();
        let kept = files
            .read::<ChainCheck>(state_dir::CHAIN_CHECK, Format::ChainCopy)
            .unwrap_or_else(|error| {
                tracing::warn!("the check of the history starts again: {error}");
                None
            })
            .filter(|check| {
                check.server == name
                    && check.addresses == self.addresses
                    && check.next <= settled.saturating_add(1)
            });
        let mut check = kept.unwrap_or_else(|| ChainCheck {
            server: name,
            addresses: self.addresses.to_vec(),
            next: self.first,
            span: to - self.first + 1,
            entries: Vec::new(),
        });
        let mut size = 0usize;
        while check.next <= settled {
            let most = most_bytes.unwrap_or(SAVE_BYTES);
            let part = self
                .read_blocks(
                    server,
                    (check.next, settled),
                    (check.span, most),
                    KnownCoins::of(&check.entries),
                )
                .await;
            let is_further = part.next > check.next;
            check.entries.extend(part.entries);
            (check.next, check.span) = (part.next, part.span);
            let is_done = check.next > settled;
            if may_save && (is_further || part.stopped_by.is_some()) && !is_done {
                files.write(state_dir::CHAIN_CHECK, Format::ChainCopy, &check)?;
            }
            if let Some(error) = part.stopped_by {
                return Err(error);
            }
            size = size.saturating_add(part.size);
            let is_enough = most_bytes.is_some() || size >= FIRST_BYTES;
            if is_enough && !is_done {
                return Ok(Checked::UpTo(check.next.saturating_sub(1)));
            }
        }
        let next = check.next;
        let recent = followed.filter(|copy| copy.height == to);
        let mut entries = check.entries;
        match recent {
            Some(copy) => entries.extend(
                copy.entries
                    .iter()
                    .filter(|entry| entry.height() >= next)
                    .cloned(),
            ),
            None => {
                let part = self
                    .read_blocks(
                        server,
                        (next, to),
                        (to - next + 1, usize::MAX),
                        KnownCoins::of(&entries),
                    )
                    .await;
                if let Some(error) = part.stopped_by {
                    return Err(error);
                }
                entries.extend(part.entries);
            }
        }
        files.forget_check()?;
        let history = add_up(&entries)?;
        Ok(Checked::Whole(entries, Box::new(history)))
    }
}

pub async fn read_chain<S: ChainServer>(
    server: &mut S,
    network: ZafeNetwork,
    vaults: &[&Vault],
    files: &VaultFiles,
    now_secs: u64,
) -> Result<ChainView, ChainError> {
    let ServerTip {
        tip: told,
        announced_upgrade,
    } = server.tip().await?;
    let name = server.name();
    let addresses: Vec<String> = vaults.iter().map(|vault| vault.address()).collect();
    let copy = files
        .read::<ChainCopy>(state_dir::CHAIN_COPY, Format::ChainCopy)
        .unwrap_or_else(|error| {
            tracing::warn!("reading the vault's transactions again: {error}");
            None
        })
        .filter(|copy| copy.addresses == addresses);
    let is_same_server = copy.as_ref().is_some_and(|copy| copy.server == name);
    let is_in_step = copy.as_ref().is_some_and(|copy| {
        let was_told_too_much = told.height < copy.height && told.time_secs > copy.time_secs;
        copy.height.saturating_sub(told.height) <= PACE_BLOCKS && !was_told_too_much
    });
    if let Some(copy) = copy.as_ref().filter(|_| is_same_server && is_in_step) {
        lightwalletd::check_server_tip(told.height, Some(copy.height))?;
    }
    let Reading {
        tip,
        clock,
        wait_from,
        surely_reached,
    } = hold_against_the_clock(told, network, files, now_secs)?;
    let scope = Scope {
        vaults,
        addresses: &addresses,
        first: Chain::new(network, None)
            .first_vault_height()
            .min(told.height),
        told,
    };
    let may_save = clock.is_sure();
    let followed = match copy.as_ref().filter(|_| is_in_step) {
        Some(copy) => Some(scope.follow(server, copy).await),
        None => None,
    };
    let is_silent = matches!(
        &followed,
        Some(Err(ChainError::Server(_)) | Ok((_, _, Some(_))))
    );
    let doesnt_add_up = matches!(&followed, Some(Err(_))) && !is_silent;
    let mut current = match followed {
        Some(Ok((next, history, stopped_by))) => {
            if let Some(error) = stopped_by {
                tracing::warn!("the newest blocks weren't read: {error}");
            }
            Some((next, history, true))
        }
        Some(Err(error)) => {
            tracing::warn!("going on with the kept history: {error}");
            None
        }
        None => None,
    };
    let mut check_stopped_by = None;
    let is_due = copy
        .as_ref()
        .is_none_or(|copy| copy.whole_at.abs_diff(now_secs) >= WHOLE_READ_SECS);
    if (is_due || !is_same_server || !is_in_step || doesnt_add_up) && !is_silent {
        let next = current.as_ref().map(|(next, _, _)| next);
        let most_bytes = copy.is_some().then_some(CHECK_BYTES);
        let checked = scope.check(server, files, may_save, next, most_bytes).await;
        match checked {
            Ok(Checked::Whole(entries, history)) => {
                let times = match current.take() {
                    Some((next, _, _)) => next.times,
                    None => BTreeMap::new(),
                };
                let whole = ChainCopy {
                    server: name.clone(),
                    addresses: addresses.clone(),
                    height: told.height,
                    time_secs: told.time_secs,
                    whole_at: now_secs,
                    entries,
                    times,
                };
                current = Some((whole, *history, true));
            }
            Ok(Checked::UpTo(read_to)) if copy.is_none() => {
                let height = told.height;
                return Err(ChainError::StillReading { read_to, height });
            }
            Ok(Checked::UpTo(_)) => {}
            Err(error) if copy.is_some() => {
                tracing::warn!("the check of the history stopped: {error}");
                check_stopped_by = Some(error.to_string());
            }
            Err(error) => return Err(error),
        }
    }
    let (mut copy, history, is_new) = match (current, copy) {
        (Some(current), _) => current,
        (None, Some(copy)) => {
            let history = add_up(&copy.entries)?;
            (copy, history, false)
        }
        (None, None) => return Err(unreachable("the history wasn't read").into()),
    };
    read_times(server, &history, &mut copy.times).await;
    if may_save && is_new {
        files.write(state_dir::CHAIN_COPY, Format::ChainCopy, &copy)?;
    }
    let is_overdue = now_secs.abs_diff(copy.whole_at) >= CHECK_OVERDUE_SECS;
    let unchecked = (check_stopped_by.is_some() || is_overdue).then_some(Unchecked {
        since_secs: copy.whole_at,
        stopped_by: check_stopped_by,
    });
    let read_to = copy.height.min(told.height);
    let surely_reached = match read_to == told.height && is_new {
        true => surely_reached,
        false => surely_reached.min(read_to),
    };
    Ok(ChainView {
        server: name,
        chain: Chain::new(network, announced_upgrade),
        tip,
        history,
        times: copy.times,
        clock,
        wait_from,
        server_height: told.height,
        surely_reached,
        read_to,
        unchecked,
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

    struct Quiet {
        tip: Tip,
        asked: Vec<(u32, u32)>,
    }

    impl ChainServer for Quiet {
        fn name(&self) -> String {
            "quiet".into()
        }

        async fn mined_at(&mut self, _: &TxId) -> Result<Option<u32>, ServerError> {
            Ok(None)
        }

        async fn tip(&mut self) -> Result<ServerTip, ServerError> {
            Ok(ServerTip {
                tip: self.tip,
                announced_upgrade: None,
            })
        }

        async fn transactions(
            &mut self,
            _address: &str,
            from: u32,
            to: u32,
        ) -> Result<Vec<(u64, Vec<u8>)>, ServerError> {
            self.asked.push((from, to));
            Ok(Vec::new())
        }

        async fn block_time(&mut self, _height: u32) -> Result<u64, ServerError> {
            Ok(self.tip.time_secs)
        }

        async fn send(&mut self, _bytes: &[u8]) -> Result<(), SendError> {
            Ok(())
        }
    }

    const NOW: u64 = 1_800_000_000;
    const HEIGHT: u32 = 6_000_000;

    fn some_vault(network: ZafeNetwork) -> Vault {
        use crate::{
            member_keys::KeyRecord,
            node::{Terms, FIRST_SET},
            pq::PqKeys,
            vault::{MemberInfo, VaultDescriptor},
        };
        use rand::{rngs::StdRng, SeedableRng};
        use zcash_protocol::consensus::Parameters;
        let mut rng = StdRng::seed_from_u64(10);
        let members = (0..2)
            .map(|_| {
                let id = zafe_proto::Identity::generate(&mut rng);
                MemberInfo {
                    identity: *id.public(),
                    name: "member".into(),
                    keys: KeyRecord::of(&id, network.network_type(), FIRST_SET).unwrap(),
                    pq_key: PqKeys::derive(id.seeds()).public().to_bytes(),
                }
            })
            .collect();
        VaultDescriptor::new([1; 16], "Grants", 2, &Terms::new(&network), members)
            .unwrap()
            .vault()
            .unwrap()
    }

    async fn first_block_asked(network: ZafeNetwork, height: u32, files: &VaultFiles) -> u32 {
        let vault = some_vault(network);
        let mut server = Quiet {
            tip: Tip {
                height,
                time_secs: NOW,
            },
            asked: Vec::new(),
        };
        read_chain(&mut server, network, &[&vault], files, NOW)
            .await
            .unwrap();
        server.asked.iter().map(|(from, _)| *from).min().unwrap()
    }

    fn fresh_files(dir: &tempfile::TempDir) -> VaultFiles {
        VaultFiles::new(dir.path(), FileKey::derive(&[1; 32], &[1; 16]))
    }

    #[tokio::test]
    async fn the_first_read_starts_where_the_network_first_takes_vaults() {
        for (name, start) in [("main", 3_685_000), ("test", 4_726_000), ("regtest", 1)] {
            let network = ZafeNetwork::from_name(name).unwrap();
            let dir = tempfile::tempdir().unwrap();
            let asked = first_block_asked(network, HEIGHT, &fresh_files(&dir)).await;
            assert_eq!(asked, start, "{name}");
            let chain = Chain::new(network, None);
            assert!(chain.branch_at(start) == chain.branch_at(HEIGHT));
            assert!(start == 1 || !chain.supports_vaults_at(start - 1));
        }
    }

    fn written_by(files: &VaultFiles, version: u16, name: &str, value: &impl Serialize) {
        let mut plain = version::encode(Format::ChainCopy, value).unwrap();
        plain[..2].copy_from_slice(&version.to_le_bytes());
        fs::write(files.dir.join(name), files.key.seal(name, &plain)).unwrap();
    }

    #[tokio::test]
    async fn a_copy_or_a_check_that_may_have_started_too_late_is_read_again() {
        let network = ZafeNetwork::Test;
        let addresses = vec![some_vault(network).address()];
        let copy = ChainCopy {
            server: "quiet".into(),
            addresses: addresses.clone(),
            height: HEIGHT,
            time_secs: NOW,
            whole_at: NOW,
            entries: Vec::new(),
            times: BTreeMap::new(),
        };
        let check = ChainCheck {
            server: "quiet".into(),
            addresses,
            next: HEIGHT - 5_000,
            span: 1_000,
            entries: Vec::new(),
        };
        let start = Chain::new(network, None).first_vault_height();
        for (version, from_the_copy, from_the_check) in [
            (version::CHAIN_COPY, HEIGHT - REREAD_BLOCKS, check.next),
            (4, start, start),
        ] {
            let dir = tempfile::tempdir().unwrap();
            let files = fresh_files(&dir);
            written_by(&files, version, state_dir::CHAIN_COPY, &copy);
            let asked = first_block_asked(network, HEIGHT, &files).await;
            assert_eq!(asked, from_the_copy, "a copy of version {version}");
            let dir = tempfile::tempdir().unwrap();
            let files = fresh_files(&dir);
            written_by(&files, version, state_dir::CHAIN_CHECK, &check);
            let asked = first_block_asked(network, HEIGHT, &files).await;
            assert_eq!(asked, from_the_check, "a check of version {version}");
        }
    }
}
