use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use transparent::{address::TransparentAddress, bundle::pq::Scheme};
use zcash_address::{
    unified::{PqP2shReceiver, PqScheme},
    ToAddress, ZcashAddress,
};
use zcash_keys::address::UnifiedAddress;
use zcash_primitives::transaction::Transaction;
use zcash_protocol::{consensus::NetworkType, TxId};
use zcash_script::pq::SpendingInput;

use crate::{
    chain::TIP_LEAD_BLOCKS,
    payment::Coin,
    signed::{NotProven, ProvenSpend, Verdict},
    spending::{is_waiting, outflow, CoinId, Left},
    vault::Vault,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mined {
    pub height: u32,
    pub bytes: Vec<u8>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct PaidOut {
    pub public: Vec<(Option<String>, u64)>,
    pub is_partly_shielded: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MovedOut {
    pub from: usize,
    pub to: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Movement {
    pub id: TxId,
    pub height: u32,
    pub expiry: u32,
    pub youngest_coin: u32,
    pub received: u64,
    pub outflow: u64,
    pub paid_out: PaidOut,
    pub moved_out: Option<MovedOut>,
    pub waited: bool,
    pub spends: ProvenSpend,
    pub nullifiers: Vec<[u8; 32]>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Unproven {
    pub id: TxId,
    pub height: u32,
    pub why: NotProven,
    pub claims: u64,
}

impl Movement {
    fn at_least_at(&self, window: u32) -> u32 {
        let proposed_at = self
            .expiry
            .saturating_sub(window)
            .saturating_sub(TIP_LEAD_BLOCKS);
        self.height.max(self.youngest_coin).max(proposed_at)
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SetAside {
    pub height: u32,
    pub why: NotOurs,
}

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error, Serialize, Deserialize)]
pub enum NotOurs {
    #[error("this app can't read it: {0}")]
    Unreadable(String),
    #[error("{0} has nothing to do with the vault")]
    Unrelated(#[serde(with = "id_bytes")] TxId),
    #[error("{0} is shown before the network could have taken it")]
    TooEarly(#[serde(with = "id_bytes")] TxId),
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct History {
    pub movements: Vec<Movement>,
    pub coins: Vec<(usize, Coin)>,
    pub mining_rewards: Vec<(usize, Coin)>,
    pub received: Vec<Coin>,
    pub first_received: Vec<(usize, u32)>,
    pub set_aside: Vec<SetAside>,
    pub unproven: Vec<Unproven>,
    mined: BTreeMap<[u8; 32], u32>,
    spenders: BTreeMap<CoinId, ([u8; 32], u32)>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct OnlyWithout {
    pub transactions: Vec<TxId>,
    pub coins: Vec<CoinId>,
}

mod id_bytes {
    use serde::{Deserialize, Deserializer, Serialize, Serializer};
    use zcash_protocol::TxId;

    pub fn serialize<S: Serializer>(id: &TxId, serializer: S) -> Result<S::Ok, S::Error> {
        id.as_ref().serialize(serializer)
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(deserializer: D) -> Result<TxId, D::Error> {
        <[u8; 32]>::deserialize(deserializer).map(TxId::from_bytes)
    }
}

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum HistoryError {
    #[error("transaction {0} appears twice")]
    Repeated(TxId),
    #[error("two transactions spend the same coin")]
    SpentTwice,
    #[error("transaction {0} spends a coin of the vault that the server doesn't show")]
    HiddenCoin(TxId),
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct Read {
    #[serde(with = "id_bytes")]
    id: TxId,
    height: u32,
    expiry: u32,
    spends: Vec<CoinId>,
    spends_ours: Vec<CoinId>,
    outputs: Vec<(usize, Coin)>,
    pays_others: bool,
    paid_out: PaidOut,
    only_vault_paid: Option<String>,
    waited: bool,
    is_mining_reward: bool,
    nullifiers: Vec<[u8; 32]>,
    verdict: Verdict,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Entry(Result<Read, SetAside>);

impl Entry {
    pub fn height(&self) -> u32 {
        match &self.0 {
            Ok(read) => read.height,
            Err(set_aside) => set_aside.height,
        }
    }

    fn outputs(&self) -> impl Iterator<Item = (usize, Coin)> + '_ {
        self.0.iter().flat_map(|read| read.outputs.iter().copied())
    }
}

#[derive(Clone, Debug, Default)]
pub struct KnownCoins(BTreeMap<CoinId, (usize, u64)>);

impl KnownCoins {
    pub fn of<'a>(entries: impl IntoIterator<Item = &'a Entry>) -> Self {
        let mut known = Self::default();
        known.add(entries);
        known
    }

    pub fn add<'a>(&mut self, entries: impl IntoIterator<Item = &'a Entry>) {
        let coins = entries.into_iter().flat_map(Entry::outputs);
        self.0
            .extend(coins.map(|(owner, coin)| (coin.id, (owner, coin.value))));
    }
}

pub fn read_entries(vaults: &[&Vault], known: &mut KnownCoins, mined: &[Mined]) -> Vec<Entry> {
    let read: Vec<(Entry, Option<Transaction>)> = mined
        .iter()
        .map(|mined| match read_transaction(vaults, mined) {
            Ok((read, transaction)) => (Entry(Ok(read)), Some(transaction)),
            Err(why) => {
                let height = mined.height;
                (Entry(Err(SetAside { height, why })), None)
            }
        })
        .collect();
    known.add(read.iter().map(|(entry, _)| entry));
    read.into_iter()
        .map(|(mut entry, transaction)| {
            if let (Ok(read), Some(transaction)) = (&mut entry.0, transaction) {
                read.verdict = Verdict::on(&transaction, vaults, |id| known.0.get(id).copied());
            }
            entry
        })
        .collect()
}

pub fn read_history(vaults: &[&Vault], mined: &[Mined]) -> Result<History, HistoryError> {
    add_up(&read_entries(vaults, &mut KnownCoins::default(), mined))
}

struct Accepted<'a> {
    read: &'a Read,
    spends: ProvenSpend,
    owners: Vec<usize>,
}

struct Sorted<'a> {
    accepted: Vec<Accepted<'a>>,
    unproven: Vec<Unproven>,
}

fn sort_out(mut pending: Vec<&Read>) -> Result<Sorted<'_>, HistoryError> {
    let coins: BTreeMap<CoinId, (usize, Coin)> = pending
        .iter()
        .flat_map(|read| read.outputs.iter())
        .map(|(owner, coin)| (coin.id, (*owner, *coin)))
        .collect();
    let mut heights: BTreeMap<[u8; 32], u32> = BTreeMap::new();
    let mut accepted = Vec::new();
    pending.sort_by_key(|read| read.height);
    loop {
        let before = pending.len();
        let mut later = Vec::new();
        for read in pending {
            if read.spends_ours.iter().any(|id| !coins.contains_key(id)) {
                return Err(HistoryError::HiddenCoin(read.id));
            }
            let ours: Option<Vec<(usize, Coin)>> = read
                .spends
                .iter()
                .filter_map(|id| coins.get(id))
                .map(|(owner, coin)| {
                    let height = *heights.get(&coin.id.txid)?;
                    Some((*owner, Coin { height, ..*coin }))
                })
                .collect();
            let proven = ours.and_then(|ours| {
                let spends = read.verdict.proves(read.id, &ours).ok()?;
                Some((spends, ours.iter().map(|(owner, _)| *owner).collect()))
            });
            let Some((spends, owners)) = proven else {
                later.push(read);
                continue;
            };
            if heights.insert(*read.id.as_ref(), read.height).is_some() {
                return Err(HistoryError::Repeated(read.id));
            }
            accepted.push(Accepted {
                read,
                spends,
                owners,
            });
        }
        pending = later;
        if pending.len() == before || pending.is_empty() {
            break;
        }
    }
    let mut told = BTreeSet::new();
    let unproven = pending
        .into_iter()
        .filter(|read| !heights.contains_key(read.id.as_ref()) && told.insert(*read.id.as_ref()))
        .map(|read| Unproven {
            id: read.id,
            height: read.height,
            why: match read.verdict {
                Verdict::NotProven(why) => why,
                _ => NotProven::CantTell,
            },
            claims: read
                .spends
                .iter()
                .filter_map(|id| coins.get(id))
                .fold(0, |sum, (_, coin)| sum.saturating_add(coin.value)),
        })
        .collect();
    Ok(Sorted { accepted, unproven })
}

pub fn add_up(entries: &[Entry]) -> Result<History, HistoryError> {
    let mut transactions = Vec::new();
    let mut set_aside = Vec::new();
    for entry in entries {
        match &entry.0 {
            Ok(read) => transactions.push(read),
            Err(why) => set_aside.push(why.clone()),
        }
    }
    let Sorted { accepted, unproven } = sort_out(transactions)?;
    let received: Vec<(usize, Coin)> = accepted
        .iter()
        .flat_map(|accepted| accepted.read.outputs.iter().copied())
        .collect();
    let rewards: BTreeSet<[u8; 32]> = accepted
        .iter()
        .filter(|accepted| accepted.read.is_mining_reward)
        .map(|accepted| *accepted.read.id.as_ref())
        .collect();
    let mut spenders = BTreeMap::new();
    let mut movements = Vec::new();
    for Accepted {
        read,
        spends,
        owners: mut from,
    } in accepted
    {
        if spends.is_empty() && read.outputs.is_empty() {
            set_aside.push(SetAside {
                height: read.height,
                why: NotOurs::Unrelated(read.id),
            });
            continue;
        }
        for coin in spends.coins() {
            let spender = (*spends.by().as_ref(), read.height);
            if spenders.insert(coin.id, spender).is_some() {
                return Err(HistoryError::SpentTwice);
            }
        }
        let returned = read
            .outputs
            .iter()
            .fold(0u64, |sum, (_, coin)| sum.saturating_add(coin.value));
        from.dedup();
        let moved_out = match (&from[..], read.only_vault_paid.clone()) {
            ([from], Some(to)) if read.outputs.is_empty() => Some(MovedOut { from: *from, to }),
            _ => None,
        };
        let coins = spends.coins().iter();
        movements.push(Movement {
            id: read.id,
            height: read.height,
            expiry: read.expiry,
            youngest_coin: coins.map(|coin| coin.height).max().unwrap_or(0),
            received: returned,
            outflow: outflow(spends.total(), returned, read.pays_others),
            paid_out: read.paid_out.clone(),
            moved_out,
            waited: read.waited,
            spends,
            nullifiers: read.nullifiers.clone(),
        });
    }
    movements.sort_by_key(|movement| (movement.height, *movement.id.as_ref()));
    let all = received.iter().map(|(_, coin)| *coin).collect();
    let mut first_received: Vec<(usize, u32)> = Vec::new();
    for (owner, coin) in &received {
        match first_received.iter_mut().find(|(known, _)| known == owner) {
            Some((_, height)) => *height = (*height).min(coin.height),
            None => first_received.push((*owner, coin.height)),
        }
    }
    let mut unspent: Vec<(usize, Coin)> = received
        .into_iter()
        .filter(|(_, coin)| !spenders.contains_key(&coin.id))
        .collect();
    unspent.sort_by_key(|(_, coin)| (coin.height, coin.id));
    let (mining_rewards, coins) = unspent
        .into_iter()
        .partition(|(_, coin)| rewards.contains(&coin.id.txid));
    let mined = movements
        .iter()
        .filter(|movement| !movement.spends.is_empty())
        .map(|movement| (*movement.spends.by().as_ref(), movement.height))
        .collect();
    Ok(History {
        mined,
        spenders,
        movements,
        coins,
        mining_rewards,
        received: all,
        first_received,
        set_aside,
        unproven,
    })
}

fn old_style(network: NetworkType, address: TransparentAddress) -> String {
    match address {
        TransparentAddress::PublicKeyHash(hash) => {
            ZcashAddress::from_transparent_p2pkh(network, hash)
        }
        TransparentAddress::ScriptHash(hash) => ZcashAddress::from_transparent_p2sh(network, hash),
    }
    .encode()
}

fn new_style(network: NetworkType, commitment: [u8; 32]) -> String {
    let receiver = PqP2shReceiver::from_parts(PqScheme::BONSAI, commitment);
    UnifiedAddress::from_pq_p2sh_receiver(None, receiver, None, None)
        .to_zcash_address(network)
        .encode()
}

fn body_of(script: &[u8]) -> Option<Vec<u8>> {
    SpendingInput::scan(script)
        .ok()
        .map(|input| input.body().to_vec())
}

pub fn id_of(bytes: &[u8]) -> Option<TxId> {
    let transaction = Transaction::read_and_validate_v7(bytes).ok()?;
    Some(transaction.txid())
}

fn read_transaction(vaults: &[&Vault], entry: &Mined) -> Result<(Read, Transaction), NotOurs> {
    let mut unread = &entry.bytes[..];
    let transaction = Transaction::read_and_validate_v7(&mut unread)
        .map_err(|error| NotOurs::Unreadable(format!("{error:?}")))?;
    if !unread.is_empty() {
        return Err(NotOurs::Unreadable("trailing bytes".into()));
    }
    let id = transaction.txid();
    let bundle = transaction
        .transparent_bundle()
        .ok_or(NotOurs::Unrelated(id))?;
    let mut outputs = Vec::new();
    let is_partly_shielded = transaction.sapling_bundle().is_some()
        || transaction.orchard_bundle().is_some()
        || transaction.ironwood_bundle().is_some();
    let mut pays_others = !bundle.vout().is_empty() || is_partly_shielded;
    let network = vaults.first().map(|vault| vault.network());
    let mut public: Vec<(Option<String>, u64)> = bundle
        .vout()
        .iter()
        .map(|output| {
            let address = network
                .zip(output.recipient_address())
                .map(|(network, address)| old_style(network, address));
            (address, u64::from(output.value()))
        })
        .collect();
    let mut vaults_paid = Vec::new();
    for (index, output) in bundle.pq_outputs().iter().enumerate() {
        let owner = (output.scheme() == Scheme::BONSAI)
            .then(|| {
                vaults
                    .iter()
                    .position(|vault| vault.commitment() == *output.commitment())
            })
            .flatten();
        let Some(owner) = owner else {
            pays_others = true;
            let address = network
                .filter(|_| output.scheme() == Scheme::BONSAI)
                .map(|network| new_style(network, *output.commitment().as_bytes()));
            vaults_paid.extend(address.clone());
            public.push((address, u64::from(output.value())));
            continue;
        };
        let index = u32::try_from(bundle.vout().len() + index)
            .map_err(|_| NotOurs::Unreadable("too many outputs".into()))?;
        outputs.push((
            owner,
            Coin {
                id: CoinId {
                    txid: *id.as_ref(),
                    index,
                },
                value: u64::from(output.value()),
                height: entry.height,
            },
        ));
    }
    let only_vault_paid = vaults_paid
        .pop()
        .filter(|_| public.len() == 1 && !is_partly_shielded);
    let bodies: Vec<Vec<u8>> = vaults
        .iter()
        .map(|vault| vault.body().to_body().0)
        .collect();
    let mut spends = Vec::new();
    let mut spends_ours = Vec::new();
    for input in bundle.pq_inputs() {
        let coin = CoinId {
            txid: *input.prevout().hash(),
            index: input.prevout().n(),
        };
        if body_of(&input.script_sig().0 .0).is_some_and(|body| bodies.contains(&body)) {
            spends_ours.push(coin);
        }
        spends.push(coin);
    }
    let waited = is_waiting(
        transaction.lock_time(),
        u32::from(transaction.expiry_height()),
        bundle.pq_inputs().iter().map(|input| input.sequence()),
    );
    if waited && !spends_ours.is_empty() && entry.height <= transaction.lock_time() {
        return Err(NotOurs::TooEarly(id));
    }
    let read = Read {
        id,
        height: entry.height,
        expiry: u32::from(transaction.expiry_height()),
        spends,
        spends_ours,
        outputs,
        pays_others,
        only_vault_paid,
        paid_out: PaidOut {
            public,
            is_partly_shielded,
        },
        is_mining_reward: transaction.coinbase_bundle().is_some(),
        nullifiers: transaction
            .ironwood_bundle()
            .map(|bundle| {
                bundle
                    .actions()
                    .iter()
                    .map(|action| action.nullifier().to_bytes())
                    .collect()
            })
            .unwrap_or_default(),
        waited,
        verdict: Verdict::NotProven(NotProven::CantTell),
    };
    Ok((read, transaction))
}

impl History {
    pub fn left(&self, window: u32) -> Vec<Left> {
        self.movements
            .iter()
            .filter(|movement| movement.outflow > 0)
            .map(|movement| Left {
                id: movement.id,
                height: movement.at_least_at(window),
                amount: movement.outflow,
                waited: movement.waited,
            })
            .collect()
    }

    pub fn coins_of(&self, vault: usize) -> Vec<Coin> {
        self.coins
            .iter()
            .filter(|(owner, _)| *owner == vault)
            .map(|(_, coin)| *coin)
            .collect()
    }

    pub fn first_received_by(&self, vault: usize) -> Option<u32> {
        self.first_received
            .iter()
            .find(|(owner, _)| *owner == vault)
            .map(|(_, height)| *height)
    }

    pub fn nullifiers(&self) -> Vec<[u8; 32]> {
        self.movements
            .iter()
            .flat_map(|movement| movement.nullifiers.iter().copied())
            .collect()
    }

    pub fn mined_at(&self, id: &TxId) -> Option<u32> {
        self.mined.get(id.as_ref()).copied()
    }

    pub fn only_without(&self, id: &TxId, coins: &[CoinId]) -> OnlyWithout {
        let mut found = OnlyWithout::default();
        let mut unread = coins.to_vec();
        while let Some(coin) = unread.pop() {
            let Some((spender, _)) = self.spenders.get(&coin) else {
                continue;
            };
            let by = TxId::from_bytes(*spender);
            if by == *id || found.transactions.contains(&by) {
                continue;
            }
            found.transactions.push(by);
            let paid = self.received.iter().map(|coin| coin.id);
            unread.extend(paid.filter(|coin| coin.txid == *spender));
        }
        let from_them = |coin: &CoinId| {
            let by = TxId::from_bytes(coin.txid);
            found.transactions.contains(&by)
        };
        let received = self.received.iter().map(|coin| coin.id);
        found.coins = received.filter(from_them).collect();
        found
    }

    pub fn spent_elsewhere(&self, id: &TxId, coins: &[CoinId]) -> Option<u32> {
        self.spender_of(id, coins).map(|(_, height)| height)
    }

    pub fn spender_of(&self, id: &TxId, coins: &[CoinId]) -> Option<(TxId, u32)> {
        coins
            .iter()
            .filter_map(|coin| self.spenders.get(coin))
            .filter(|(spender, _)| spender != id.as_ref())
            .min_by_key(|(_, height)| *height)
            .map(|(spender, height)| (TxId::from_bytes(*spender), *height))
    }
}
