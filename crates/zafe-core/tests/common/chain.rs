use std::sync::{Arc, Mutex};

use zafe_bonsai::{
    approve::{approve, finish},
    chain::{Chain, Tip},
    check::{Intent, View},
    history::{id_of, read_history, Mined, NotOurs, SetAside},
    keys::MemberSeed,
    payment::{propose_payment, Coin, Payee, Timing},
    rules::RuleBook,
    signed::check_every_input,
    spending::CoinId,
    vault::Vault,
    Pczt, TxId,
};
use zafe_core::{
    chain_access::{ChainServer, SendError, ServerTip},
    lightwalletd::ServerError,
    network::ZafeNetwork,
    zrng::zrng,
};
use zcash_primitives::transaction::Transaction;
use zcash_protocol::consensus::Parameters;

pub const START: u32 = 5_000_000;
pub const NOW: u64 = 1_800_000_000;
pub const ZEC: u64 = 100_000_000;
const WINDOW: u32 = 24_192;

#[derive(Default)]
pub struct Node {
    pub height: u32,
    pub mined: Vec<(u32, Vec<u8>)>,
    pub mempool: Vec<Vec<u8>>,
    pub offered: usize,
    pub asked: usize,
    pub swallows: bool,
    pub hides: Vec<usize>,
    pub shift: u64,
    pub tip_lag: u32,
    pub later_secs: u64,
    pub tip_lead: u32,
    pub told_apart: Vec<Vault>,
    pub is_down: bool,
    pub never_ends_a_read: bool,
    pub fails_reads: bool,
    pub reads_to_fail: usize,
    pub mines_while_read: bool,
    pub announces: Option<u32>,
}

impl Node {
    fn concerns(&self, address: &str) -> Vec<bool> {
        let Some(vault) = self.told_apart.iter().find(|v| v.address() == address) else {
            return vec![true; self.mined.len()];
        };
        let mut related: Vec<Mined> = Vec::new();
        self.mined
            .iter()
            .map(|(height, bytes)| {
                related.push(Mined {
                    height: *height,
                    bytes: bytes.clone(),
                });
                let Ok(history) = read_history(&[vault], &related) else {
                    return false;
                };
                let is_unrelated = |aside: &SetAside| matches!(aside.why, NotOurs::Unrelated(_));
                if history.set_aside.iter().any(is_unrelated) {
                    related.pop();
                    return false;
                }
                true
            })
            .collect()
    }
}

#[derive(Clone, Default)]
pub struct TestChain(pub Arc<Mutex<Node>>);

pub fn read(bytes: &[u8]) -> Transaction {
    Transaction::read_and_validate_v7(bytes).unwrap()
}

fn spends(bytes: &[u8]) -> Vec<([u8; 32], u32)> {
    let Ok(transaction) = Transaction::read_and_validate_v7(bytes) else {
        return Vec::new();
    };
    transaction
        .transparent_bundle()
        .unwrap()
        .pq_inputs()
        .iter()
        .map(|input| (*input.prevout().hash(), input.prevout().n()))
        .collect()
}

fn has_false_signatures(spending: &Transaction, known: &[Vec<u8>]) -> bool {
    let paid = |txid: &[u8; 32], index: u32| {
        let by = known
            .iter()
            .filter_map(|bytes| Transaction::read_and_validate_v7(&bytes[..]).ok())
            .find(|transaction| transaction.txid().as_ref() == txid)?;
        let outputs = by.transparent_bundle()?.pq_outputs();
        let before = by.transparent_bundle()?.vout().len();
        outputs.get((index as usize).checked_sub(before)?).cloned()
    };
    let inputs = spending.transparent_bundle().unwrap().pq_inputs();
    let coins: Option<Vec<_>> = inputs
        .iter()
        .map(|input| input.prevout())
        .map(|coin| Some((coin.clone(), paid(coin.hash(), coin.n())?)))
        .collect();
    coins.is_some_and(|coins| check_every_input(spending, coins).is_err())
}

impl TestChain {
    pub fn new() -> Self {
        let chain = Self::default();
        chain.set(|node| node.height = START);
        chain
    }

    pub fn set(&self, change: impl FnOnce(&mut Node)) {
        change(&mut self.0.lock().unwrap());
    }

    pub fn height(&self) -> u32 {
        self.0.lock().unwrap().height
    }

    pub fn offered(&self) -> usize {
        self.0.lock().unwrap().offered
    }

    pub fn mine(&self, blocks: u32) {
        self.set(|node| {
            let height = node.height + 1;
            let waiting = std::mem::take(&mut node.mempool);
            node.mined
                .extend(waiting.into_iter().map(|bytes| (height, bytes)));
            node.height += blocks;
        });
    }

    pub fn reorganise_from(&self, height: u32) {
        self.set(|node| node.mined.retain(|(mined, _)| *mined < height));
    }

    pub fn mine_to(&self, height: u32) {
        self.mine(height - self.height());
    }

    pub fn fund(&self, address: &str, amounts: &[u64]) {
        for amount in amounts {
            self.stranger_pays(&[(address, *amount)]);
        }
        self.mine(1);
    }

    pub fn stranger_pays(&self, payees: &[(&str, u64)]) {
        let bytes = payment_from_outside(payees);
        self.set(|node| node.mempool.push(bytes));
    }
}

pub fn chain_like(real: &TestChain) -> TestChain {
    let twin = TestChain::new();
    let (height, mined) = {
        let node = real.0.lock().unwrap();
        (node.height, node.mined.clone())
    };
    twin.set(|node| {
        node.height = height;
        node.mined = mined;
    });
    twin
}

fn down() -> ServerError {
    ServerError::Remote {
        failure: zafe_core::net::NetFailure::Unreachable,
        message: "down".into(),
    }
}

fn payment_from_outside(payees: &[(&str, u64)]) -> Vec<u8> {
    use std::sync::atomic::{AtomicU64, Ordering};
    static NEXT: AtomicU64 = AtomicU64::new(1);
    let mut txid = [0; 32];
    txid[..8].copy_from_slice(&NEXT.fetch_add(1, Ordering::Relaxed).to_le_bytes());
    spend_signed_by_strangers(CoinId { txid, index: 0 }, payees)
}

pub fn spend_signed_by_strangers(coin: CoinId, payees: &[(&str, u64)]) -> Vec<u8> {
    let seeds = [91, 92].map(|number| MemberSeed::new([number; 64]));
    let name = if payees[0].0.starts_with("turegtest") {
        "regtest"
    } else {
        "test"
    };
    let known = ZafeNetwork::from_name(name).unwrap();
    let network = known.network_type();
    let keys = seeds
        .iter()
        .map(|seed| seed.member_key(network, 0).unwrap())
        .collect();
    let payer = Vault::new(network, 0, 2, keys).unwrap();
    let chain = Chain::new(known, None);
    let coins = [Coin {
        id: coin,
        value: payees.iter().map(|(_, amount)| amount).sum::<u64>() + 10 * ZEC,
        height: 1,
    }];
    let payees: Vec<Payee> = payees
        .iter()
        .map(|(address, amount)| Payee {
            address: (*address).to_owned(),
            amount: *amount,
            memo: None,
        })
        .collect();
    let tip = Tip {
        height: START,
        time_secs: NOW,
    };
    let timing = Timing {
        tip,
        window: WINDOW,
        delay: None,
    };
    let proposal =
        propose_payment(&chain, &payer, &[], &coins, &payees, &timing, &mut zrng()).unwrap();
    let approvals = seeds.each_ref().map(|seed| {
        let view = View {
            chain: &chain,
            tip,
            wait_from: tip.height,
            known_to: zafe_bonsai::spending::KnownTo(tip.height),
            unread: None,
            now_secs: NOW,
            vault: &payer,
            current: &payer,
            past: &[],
            me: payer.own_key(seed).unwrap(),
            coins: &coins,
            received: &coins,
            nullifiers: &[],
            rules: &RuleBook::new([1; 32], None),
            left: &[],
            live: &[],
            ended: &[],
            window: WINDOW,
        };
        approve(&view, &proposal.pczt, Intent::Pay(&payees), &[], seed).unwrap()
    });
    let pczt = Pczt::parse(&proposal.pczt).unwrap();
    finish(&pczt, &payer, &approvals, None, &mut zrng())
        .unwrap()
        .bytes
}

impl ChainServer for TestChain {
    fn name(&self) -> String {
        format!("{:p}", Arc::as_ptr(&self.0))
    }

    async fn tip(&mut self) -> Result<ServerTip, ServerError> {
        let mut node = self.0.lock().unwrap();
        if node.is_down {
            return Err(down());
        }
        let told = ServerTip {
            tip: Tip {
                height: node.height - node.tip_lag + node.tip_lead,
                time_secs: NOW + node.later_secs,
            },
            announced_upgrade: node.announces,
        };
        node.height += u32::from(node.mines_while_read);
        Ok(told)
    }

    async fn transactions(
        &mut self,
        address: &str,
        from: u32,
        to: u32,
    ) -> Result<Vec<(u64, Vec<u8>)>, ServerError> {
        if self.0.lock().unwrap().never_ends_a_read {
            std::future::pending::<()>().await;
        }
        let mut node = self.0.lock().unwrap();
        if node.fails_reads {
            return Err(down());
        }
        if node.reads_to_fail > 0 {
            node.reads_to_fail -= 1;
            return Err(down());
        }
        let concerns = node.concerns(address);
        Ok(node
            .mined
            .iter()
            .enumerate()
            .filter(|(position, (height, _))| {
                concerns[*position]
                    && !node.hides.contains(position)
                    && (from..=to).contains(height)
            })
            .map(|(_, (height, bytes))| (u64::from(*height) + node.shift, bytes.clone()))
            .collect())
    }

    async fn block_time(&mut self, height: u32) -> Result<u64, ServerError> {
        Ok(NOW + u64::from(height))
    }

    async fn mined_at(&mut self, id: &TxId) -> Result<Option<u32>, ServerError> {
        let mut node = self.0.lock().unwrap();
        node.asked += 1;
        if node.is_down {
            return Err(down());
        }
        let mined = node.mined.iter();
        Ok(mined
            .filter(|(_, bytes)| Transaction::read_and_validate_v7(&bytes[..]).is_ok())
            .find(|(_, bytes)| read(bytes).txid() == *id)
            .map(|(height, _)| *height))
    }

    async fn send(&mut self, bytes: &[u8]) -> Result<(), SendError> {
        let mut node = self.0.lock().unwrap();
        if node.is_down {
            return Err(down().into());
        }
        node.offered += 1;
        if node.swallows {
            return Ok(());
        }
        let transaction = read(bytes);
        let refuse = |why: &str| Err(SendError::Refused(why.to_owned()));
        if transaction.lock_time() > node.height {
            return refuse("non-final");
        }
        if u32::from(transaction.expiry_height()) <= node.height {
            return refuse("expired");
        }
        let wanted = spends(bytes);
        let is_spent = node
            .mined
            .iter()
            .map(|(_, bytes)| bytes)
            .chain(&node.mempool)
            .any(|other| spends(other).iter().any(|coin| wanted.contains(coin)));
        if is_spent {
            return refuse(
                "transaction rejected because another transaction in the mempool has already spent some of its inputs",
            );
        }
        let mined = node.mined.iter().map(|(_, bytes)| bytes.clone());
        let known: Vec<Vec<u8>> = mined.chain(node.mempool.iter().cloned()).collect();
        let ids: Vec<TxId> = known.iter().filter_map(|bytes| id_of(bytes)).collect();
        let exists = |(txid, _): &([u8; 32], u32)| ids.iter().any(|id| id.as_ref() == txid);
        if !wanted.iter().all(exists) {
            return refuse("missing inputs");
        }
        if has_false_signatures(&transaction, &known) {
            return refuse("invalid script signature");
        }
        node.mempool.push(bytes.to_vec());
        Ok(())
    }
}
