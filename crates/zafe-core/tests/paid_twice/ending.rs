use std::collections::{BTreeMap, BTreeSet};

use zafe_bonsai::{spending::CoinId, TxId};

#[derive(Clone, Debug, Default)]
pub struct Possible {
    pub coins: Vec<CoinId>,
    pub outflow: u64,
    pub counts_for_the_limit: bool,
}

pub struct Ending {
    pub possible: BTreeMap<TxId, Possible>,
    pub ours: BTreeSet<TxId>,
}

impl Ending {
    pub fn with_what_it_needs(&self, id: TxId) -> Option<BTreeSet<TxId>> {
        let mut all = BTreeSet::new();
        let mut next = vec![id];
        while let Some(id) = next.pop() {
            if !all.insert(id) {
                continue;
            }
            for coin in &self.possible.get(&id)?.coins {
                let maker = TxId::from_bytes(coin.txid);
                if self.ours.contains(&maker) {
                    next.push(maker);
                }
            }
        }
        self.fits(&all).then_some(all)
    }

    fn fits(&self, all: &BTreeSet<TxId>) -> bool {
        let mut spent = BTreeSet::new();
        all.iter()
            .flat_map(|id| &self.possible[id].coins)
            .all(|coin| spent.insert(*coin))
    }

    pub fn together(&self, one: TxId, other: TxId) -> Option<BTreeSet<TxId>> {
        let mut all = self.with_what_it_needs(one)?;
        all.extend(self.with_what_it_needs(other)?);
        self.fits(&all).then_some(all)
    }

    pub fn most_outflow(&self) -> (u64, BTreeSet<TxId>) {
        let counted = |id: &TxId| {
            let one = &self.possible[id];
            one.counts_for_the_limit && one.outflow > 0
        };
        let whole: Vec<BTreeSet<TxId>> = self
            .possible
            .keys()
            .copied()
            .filter(counted)
            .filter_map(|id| self.with_what_it_needs(id))
            .collect();
        assert!(whole.len() <= 24, "{} payments to try", whole.len());
        self.search(&whole, BTreeSet::new())
    }

    fn search(&self, rest: &[BTreeSet<TxId>], taken: BTreeSet<TxId>) -> (u64, BTreeSet<TxId>) {
        let Some((first, rest)) = rest.split_first() else {
            let outflow = |id: &TxId| match &self.possible[id] {
                one if one.counts_for_the_limit => one.outflow,
                _ => 0,
            };
            return (taken.iter().map(outflow).sum(), taken);
        };
        let without = self.search(rest, taken.clone());
        let with: BTreeSet<TxId> = taken.union(first).copied().collect();
        if !self.fits(&with) {
            return without;
        }
        let with = self.search(rest, with);
        match with.0 > without.0 {
            true => with,
            false => without,
        }
    }
}

fn id(name: u8) -> TxId {
    TxId::from_bytes([name; 32])
}

fn coin(maker: u8, index: u32) -> CoinId {
    CoinId {
        txid: [maker; 32],
        index,
    }
}

fn ending(payments: &[(u8, &[CoinId], u64)]) -> Ending {
    let possible = payments.iter().map(|(name, coins, outflow)| {
        let one = Possible {
            coins: coins.to_vec(),
            outflow: *outflow,
            counts_for_the_limit: true,
        };
        (id(*name), one)
    });
    Ending {
        possible: possible.collect(),
        ours: (1..100).map(id).collect(),
    }
}

#[test]
fn a_shared_coin_keeps_two_payments_apart() {
    let ending = ending(&[
        (1, &[coin(200, 0)], 5),
        (2, &[coin(200, 0), coin(201, 0)], 6),
        (3, &[coin(202, 0)], 7),
    ]);
    assert!(ending.together(id(1), id(2)).is_none());
    assert!(ending.together(id(1), id(3)).is_some());
    assert_eq!(ending.most_outflow().0, 13);
}

#[test]
fn change_of_a_cancel_exists_only_without_what_it_cancelled() {
    let ending = ending(&[
        (1, &[coin(200, 0)], 5),
        (2, &[coin(200, 0)], 0),
        (3, &[coin(2, 0)], 5),
        (4, &[coin(9, 0)], 5),
    ]);
    assert!(ending.together(id(1), id(3)).is_none());
    assert!(ending.with_what_it_needs(id(3)).unwrap().contains(&id(2)));
    assert!(ending.with_what_it_needs(id(4)).is_none());
    assert_eq!(ending.most_outflow().0, 5);
}
