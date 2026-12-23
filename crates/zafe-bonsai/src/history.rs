use std::collections::BTreeSet;

use transparent::bundle::pq::Scheme;
use zcash_primitives::transaction::Transaction;
use zcash_protocol::TxId;

use crate::{
    payment::Coin,
    spending::{is_waiting, outflow, CoinId, Left},
    vault::Vault,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mined {
    pub height: u32,
    pub bytes: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Movement {
    pub id: TxId,
    pub height: u32,
    pub received: u64,
    pub spent: u64,
    pub outflow: u64,
    pub waited: bool,
    pub spends: Vec<CoinId>,
    pub nullifiers: Vec<[u8; 32]>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct History {
    pub movements: Vec<Movement>,
    pub coins: Vec<(usize, Coin)>,
    pub mining_rewards: Vec<(usize, Coin)>,
    pub received: Vec<Coin>,
    pub first_received: Vec<(usize, u32)>,
}

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum HistoryError {
    #[error("a transaction can't be read: {0}")]
    Unreadable(String),
    #[error("transaction {0} appears twice")]
    Repeated(TxId),
    #[error("transaction {0} has nothing to do with the vault")]
    Unrelated(TxId),
    #[error("two transactions spend the same coin")]
    SpentTwice,
    #[error("transaction {0} spends a coin of the vault that the server doesn't show")]
    HiddenCoin(TxId),
}

struct Read {
    id: TxId,
    height: u32,
    spends: Vec<CoinId>,
    spends_ours: Vec<CoinId>,
    outputs: Vec<(usize, Coin)>,
    pays_others: bool,
    waited: bool,
    is_mining_reward: bool,
    nullifiers: Vec<[u8; 32]>,
}

pub fn read_history(vaults: &[&Vault], mined: &[Mined]) -> Result<History, HistoryError> {
    let mut seen = BTreeSet::new();
    let mut transactions = Vec::new();
    for entry in mined {
        let read = read_transaction(vaults, entry)?;
        if !seen.insert(*read.id.as_ref()) {
            return Err(HistoryError::Repeated(read.id));
        }
        transactions.push(read);
    }
    let received: Vec<(usize, Coin)> = transactions
        .iter()
        .flat_map(|read| read.outputs.iter().copied())
        .collect();
    let rewards: BTreeSet<[u8; 32]> = transactions
        .iter()
        .filter(|read| read.is_mining_reward)
        .map(|read| *read.id.as_ref())
        .collect();
    let mut spent = BTreeSet::new();
    let mut movements = Vec::new();
    for read in transactions {
        let ours: Vec<Coin> = received
            .iter()
            .map(|(_, coin)| *coin)
            .filter(|coin| read.spends.contains(&coin.id))
            .collect();
        if read
            .spends_ours
            .iter()
            .any(|id| ours.iter().all(|coin| coin.id != *id))
        {
            return Err(HistoryError::HiddenCoin(read.id));
        }
        if ours.is_empty() && read.outputs.is_empty() {
            return Err(HistoryError::Unrelated(read.id));
        }
        for coin in &ours {
            if !spent.insert(coin.id) {
                return Err(HistoryError::SpentTwice);
            }
        }
        let total = |values: &mut dyn Iterator<Item = u64>| values.fold(0u64, u64::saturating_add);
        let spends = total(&mut ours.iter().map(|coin| coin.value));
        let returned = total(&mut read.outputs.iter().map(|(_, coin)| coin.value));
        movements.push(Movement {
            id: read.id,
            height: read.height,
            received: returned,
            spent: spends,
            outflow: outflow(spends, returned, read.pays_others),
            waited: read.waited,
            spends: ours.iter().map(|coin| coin.id).collect(),
            nullifiers: read.nullifiers,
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
        .filter(|(_, coin)| !spent.contains(&coin.id))
        .collect();
    unspent.sort_by_key(|(_, coin)| (coin.height, coin.id));
    let (mining_rewards, coins) = unspent
        .into_iter()
        .partition(|(_, coin)| rewards.contains(&coin.id.txid));
    Ok(History {
        movements,
        coins,
        mining_rewards,
        received: all,
        first_received,
    })
}

fn read_transaction(vaults: &[&Vault], entry: &Mined) -> Result<Read, HistoryError> {
    let mut unread = &entry.bytes[..];
    let transaction = Transaction::read_and_validate_v7(&mut unread)
        .map_err(|error| HistoryError::Unreadable(format!("{error:?}")))?;
    if !unread.is_empty() {
        return Err(HistoryError::Unreadable("trailing bytes".into()));
    }
    let id = transaction.txid();
    let bundle = transaction
        .transparent_bundle()
        .ok_or(HistoryError::Unrelated(id))?;
    let mut outputs = Vec::new();
    let mut pays_others = !bundle.vout().is_empty()
        || transaction.sapling_bundle().is_some()
        || transaction.orchard_bundle().is_some()
        || transaction.ironwood_bundle().is_some();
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
            continue;
        };
        let index = u32::try_from(bundle.vout().len() + index)
            .map_err(|_| HistoryError::Unreadable("too many outputs".into()))?;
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
        let script = &input.script_sig().0 .0;
        if bodies.iter().any(|body| script.ends_with(body)) {
            spends_ours.push(coin);
        }
        spends.push(coin);
    }
    Ok(Read {
        id,
        height: entry.height,
        spends,
        spends_ours,
        outputs,
        pays_others,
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
        waited: is_waiting(
            transaction.lock_time(),
            u32::from(transaction.expiry_height()),
            bundle.pq_inputs().iter().map(|input| input.sequence()),
        ),
    })
}

impl History {
    pub fn left(&self) -> Vec<Left> {
        self.movements
            .iter()
            .filter(|movement| movement.outflow > 0)
            .map(|movement| Left {
                height: movement.height,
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
        self.movements
            .iter()
            .find(|movement| movement.id == *id)
            .map(|movement| movement.height)
    }

    pub fn spent_elsewhere(&self, id: &TxId, coins: &[CoinId]) -> Option<u32> {
        self.spender_of(id, coins).map(|(_, height)| height)
    }

    pub fn spender_of(&self, id: &TxId, coins: &[CoinId]) -> Option<(TxId, u32)> {
        self.movements
            .iter()
            .filter(|movement| movement.id != *id)
            .filter(|movement| movement.spends.iter().any(|coin| coins.contains(coin)))
            .map(|movement| (movement.id, movement.height))
            .min_by_key(|(_, height)| *height)
    }
}
