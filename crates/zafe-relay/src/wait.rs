use std::{
    collections::HashMap,
    hash::Hash,
    net::IpAddr,
    sync::{Arc, Mutex},
};

use tokio::sync::watch;
use zafe_proto::MailboxId;

use crate::limits::{site_of, CLIENTS_PER_SITE};

pub const DEFAULT_WAITS_PER_KEY: usize = 2;
pub const DEFAULT_WAITS_PER_ADDRESS: usize = 64;
pub const DEFAULT_WAITS_TOTAL: usize = 4096;
pub const WAIT_RETRY_SECS: u64 = 5;

#[derive(Default)]
struct Slots {
    per_key: HashMap<[u8; 32], usize>,
    per_address: HashMap<IpAddr, usize>,
    per_site: HashMap<IpAddr, usize>,
    total: usize,
}

pub(crate) struct Waiters {
    mailboxes: Mutex<HashMap<MailboxId, watch::Sender<u64>>>,
    slots: Mutex<Slots>,
    per_key: usize,
    per_address: usize,
    total: usize,
}

impl Waiters {
    pub(crate) fn new(per_key: usize, per_address: usize, total: usize) -> Self {
        Self {
            mailboxes: Mutex::new(HashMap::new()),
            slots: Mutex::new(Slots::default()),
            per_key,
            per_address,
            total,
        }
    }

    pub(crate) fn signal(&self, mailbox: &MailboxId) {
        let mut map = self.mailboxes.lock().expect("lock");
        if let Some(tx) = map.get(mailbox) {
            if tx.receiver_count() == 0 {
                map.remove(mailbox);
            } else {
                tx.send_modify(|n| *n = n.wrapping_add(1));
            }
        }
    }

    pub(crate) fn subscribe(self: &Arc<Self>, mailbox: MailboxId) -> Subscription {
        let rx = self
            .mailboxes
            .lock()
            .expect("lock")
            .entry(mailbox)
            .or_insert_with(|| watch::channel(0).0)
            .subscribe();
        Subscription {
            rx: Some(rx),
            waiters: self.clone(),
            mailbox,
        }
    }

    pub(crate) fn acquire(self: &Arc<Self>, key: [u8; 32], ip: Option<IpAddr>) -> Option<Slot> {
        let mut slots = self.slots.lock().expect("lock");
        let mine = slots.per_key.get(&key).copied().unwrap_or(0);
        let site = ip.and_then(site_of);
        let held = |by: &HashMap<IpAddr, usize>, ip: Option<IpAddr>| {
            ip.and_then(|ip| by.get(&ip).copied()).unwrap_or(0)
        };
        if held(&slots.per_address, ip) >= self.per_address
            || held(&slots.per_site, site) >= self.per_address * CLIENTS_PER_SITE as usize
        {
            return None;
        }
        if mine >= self.per_key || slots.total >= self.total {
            return None;
        }
        slots.per_key.insert(key, mine + 1);
        if let Some(ip) = ip {
            *slots.per_address.entry(ip).or_default() += 1;
        }
        if let Some(site) = site {
            *slots.per_site.entry(site).or_default() += 1;
        }
        slots.total += 1;
        Some(Slot {
            waiters: self.clone(),
            key,
            ip,
        })
    }

    #[cfg(test)]
    fn watched(&self) -> usize {
        self.mailboxes.lock().expect("lock").len()
    }
}

pub(crate) struct Subscription {
    rx: Option<watch::Receiver<u64>>,
    waiters: Arc<Waiters>,
    mailbox: MailboxId,
}

impl Subscription {
    pub(crate) async fn changed(&mut self) {
        if let Some(rx) = &mut self.rx {
            if rx.changed().await.is_err() {
                std::future::pending::<()>().await;
            }
        }
    }
}

impl Drop for Subscription {
    fn drop(&mut self) {
        drop(self.rx.take());
        let mut map = self.waiters.mailboxes.lock().expect("lock");
        if map
            .get(&self.mailbox)
            .is_some_and(|tx| tx.receiver_count() == 0)
        {
            map.remove(&self.mailbox);
        }
    }
}

pub(crate) struct Slot {
    waiters: Arc<Waiters>,
    key: [u8; 32],
    ip: Option<IpAddr>,
}

impl Drop for Slot {
    fn drop(&mut self) {
        let mut slots = self.waiters.slots.lock().expect("lock");
        slots.total = slots.total.saturating_sub(1);
        give_back(&mut slots.per_key, &self.key);
        if let Some(ip) = &self.ip {
            give_back(&mut slots.per_address, ip);
        }
        if let Some(site) = self.ip.and_then(site_of) {
            give_back(&mut slots.per_site, &site);
        }
    }
}

fn give_back<K: Eq + Hash>(held: &mut HashMap<K, usize>, by: &K) {
    if let Some(n) = held.get_mut(by) {
        *n -= 1;
        if *n == 0 {
            held.remove(by);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn a_signal_after_subscribing_wakes_the_waiter() {
        let w = Arc::new(Waiters::new(2, 5, 10));
        let mut sub = w.subscribe([1; 16]);
        w.signal(&[2; 16]);
        w.signal(&[1; 16]);
        tokio::time::timeout(std::time::Duration::from_secs(1), sub.changed())
            .await
            .expect("woken");
        drop(sub);
        assert_eq!(w.watched(), 0, "mailbox forgotten with its last waiter");
    }

    #[test]
    fn slots_are_capped_per_key_and_in_total() {
        let w = Arc::new(Waiters::new(2, 5, 3));
        let a1 = w.acquire([1; 32], None).unwrap();
        let _a2 = w.acquire([1; 32], None).unwrap();
        assert!(w.acquire([1; 32], None).is_none(), "per key");
        let _b = w.acquire([2; 32], None).unwrap();
        assert!(w.acquire([3; 32], None).is_none(), "total");
        drop(a1);
        assert!(w.acquire([1; 32], None).is_some(), "given back on drop");
    }

    #[test]
    fn one_address_cannot_hold_every_slot() {
        let w = Arc::new(Waiters::new(2, 3, 10));
        let from = |last: u8| Some(IpAddr::from([203, 0, 113, last]));
        let held: Vec<Slot> = (0..3)
            .map(|k| w.acquire([k; 32], from(1)).unwrap())
            .collect();
        assert!(w.acquire([9; 32], from(1)).is_none());
        assert!(w.acquire([9; 32], from(2)).is_some());
        drop(held);
        assert!(w.acquire([9; 32], from(1)).is_some());
        assert!(w.slots.lock().unwrap().per_address.is_empty());
    }

    #[test]
    fn one_ipv6_site_cannot_hold_every_slot() {
        let w = Arc::new(Waiters::new(2, 1, 10));
        let from = |net: u16| Some(IpAddr::from([0x2001, 0xdb8, 1, net, 0, 0, 0, 0]));
        let held: Vec<Slot> = (0..4)
            .map(|k| w.acquire([k as u8; 32], from(k)).unwrap())
            .collect();
        assert!(w.acquire([9; 32], from(9)).is_none());
        drop(held);
        assert!(w.acquire([9; 32], from(9)).is_some());
        assert!(w.slots.lock().unwrap().per_site.is_empty());
    }
}
