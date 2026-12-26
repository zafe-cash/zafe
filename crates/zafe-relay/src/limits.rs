use std::{
    collections::HashMap,
    hash::Hash,
    net::{IpAddr, Ipv6Addr},
    sync::Mutex,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rate {
    pub per_minute: u32,
    pub burst: u32,
}

impl Rate {
    pub const fn new(per_minute: u32, burst: u32) -> Self {
        Self { per_minute, burst }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DailyRate {
    pub per_day: u32,
    pub burst: u32,
}

impl DailyRate {
    pub const fn new(per_day: u32, burst: u32) -> Self {
        Self { per_day, burst }
    }

    pub const fn whole(per_day: u32) -> Self {
        Self::new(per_day, per_day)
    }

    pub(crate) const fn times(self, n: u32) -> Self {
        Self::new(self.per_day.saturating_mul(n), self.burst.saturating_mul(n))
    }
}

pub const MIB: u32 = 1024 * 1024;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Limits {
    pub per_key: Option<Rate>,
    pub per_ip: Option<Rate>,
    pub creates_per_ip: Option<DailyRate>,
    pub young_bytes_per_ip: Option<DailyRate>,
    pub young_reserve_per_vault: Option<DailyRate>,
    pub client_ip_header: Option<String>,
}

impl Limits {
    pub fn none() -> Self {
        Self {
            per_key: None,
            per_ip: None,
            creates_per_ip: None,
            young_bytes_per_ip: None,
            young_reserve_per_vault: None,
            client_ip_header: None,
        }
    }

    pub fn hosted() -> Self {
        Self {
            per_key: Some(Rate::new(300, 150)),
            per_ip: Some(Rate::new(1200, 600)),
            creates_per_ip: Some(DailyRate::new(20, 10)),
            young_bytes_per_ip: Some(DailyRate::whole(32 * MIB)),
            young_reserve_per_vault: Some(DailyRate::new(MIB / 128, MIB / 8)),
            client_ip_header: None,
        }
    }
}

pub(crate) struct Buckets<K> {
    per_sec: f64,
    burst: f64,
    state: Mutex<HashMap<K, (f64, u64)>>,
}

impl<K: Eq + Hash> Buckets<K> {
    pub(crate) fn new(rate: Rate) -> Self {
        Self::with(f64::from(rate.per_minute) / 60.0, rate.burst)
    }

    pub(crate) fn daily(rate: DailyRate) -> Self {
        Self::with(f64::from(rate.per_day) / 86_400.0, rate.burst)
    }

    fn with(per_sec: f64, burst: u32) -> Self {
        Self {
            per_sec,
            burst: f64::from(burst.max(1)),
            state: Mutex::new(HashMap::new()),
        }
    }

    pub(crate) fn take(&self, key: K, now: u64) -> Result<(), u64> {
        self.take_many(key, 1, now)
    }

    pub(crate) fn take_many(&self, key: K, amount: u64, now: u64) -> Result<(), u64> {
        let amount = amount as f64;
        let (per_sec, burst) = (self.per_sec, self.burst);
        let mut state = self.state.lock().expect("lock");
        let (tokens, last) = state.entry(key).or_insert((burst, now));
        *tokens = (*tokens + now.saturating_sub(*last) as f64 * per_sec).min(burst);
        *last = now;
        if *tokens >= amount {
            *tokens -= amount;
            Ok(())
        } else if per_sec > 0.0 {
            Err(((amount - *tokens) / per_sec).ceil().max(1.0) as u64)
        } else {
            Err(60)
        }
    }

    pub(crate) fn prune(&self, now: u64) {
        let (per_sec, burst) = (self.per_sec, self.burst);
        self.state
            .lock()
            .expect("lock")
            .retain(|_, (tokens, last)| {
                *tokens + now.saturating_sub(*last) as f64 * per_sec < burst
            });
    }

    #[cfg(test)]
    fn len(&self) -> usize {
        self.state.lock().expect("lock").len()
    }
}

const IPV6_NETWORK: u128 = !0 << 64;
const IPV6_SITE: u128 = !0 << 80;
pub(crate) const CLIENTS_PER_SITE: u32 = 4;

pub(crate) fn site_of(ip: IpAddr) -> Option<IpAddr> {
    match ip {
        IpAddr::V6(ip) => Some(Ipv6Addr::from_bits(ip.to_bits() & IPV6_SITE).into()),
        IpAddr::V4(_) => None,
    }
}

fn one_client(ip: IpAddr) -> IpAddr {
    match ip.to_canonical() {
        IpAddr::V6(ip) => Ipv6Addr::from_bits(ip.to_bits() & IPV6_NETWORK).into(),
        ip => ip,
    }
}

pub(crate) fn client_ip(
    headers: &axum::http::HeaderMap,
    header: Option<&str>,
    peer: Option<IpAddr>,
) -> Option<IpAddr> {
    let ip: Option<IpAddr> = match header {
        Some(name) => headers
            .get(name)?
            .to_str()
            .ok()?
            .rsplit(',')
            .next()?
            .trim()
            .parse()
            .ok(),
        None => peer,
    };
    ip.map(one_client)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bucket_allows_a_burst_then_refills() {
        let b = Buckets::new(Rate::new(60, 3));
        assert!(b.take("k", 100).is_ok());
        assert!(b.take("k", 100).is_ok());
        assert!(b.take("k", 100).is_ok());
        assert_eq!(b.take("k", 100), Err(1));
        assert!(b.take("k", 101).is_ok());
        assert!(b.take("k", 101).is_err());
        assert!(b.take("other", 101).is_ok());
        for _ in 0..3 {
            assert!(b.take("k", 10_000).is_ok());
        }
        assert!(b.take("k", 10_000).is_err());
    }

    #[test]
    fn daily_bucket_refills_slowly() {
        let b = Buckets::daily(DailyRate::new(24, 2));
        assert!(b.take("ip", 0).is_ok());
        assert!(b.take("ip", 0).is_ok());
        assert!(matches!(b.take("ip", 0), Err(3600..=3601)));
        assert!(matches!(b.take("ip", 1800), Err(1800..=1801)));
        assert!(b.take("ip", 3600).is_ok());
        assert!(b.take("ip", 3600).is_err());
    }

    #[test]
    fn idle_buckets_are_pruned() {
        let b = Buckets::new(Rate::new(60, 3));
        b.take("busy", 100).unwrap();
        b.take("idle", 0).unwrap();
        b.prune(100);
        assert_eq!(b.len(), 1);
    }

    #[test]
    fn one_ipv6_network_is_one_client() {
        let from = |ip: &str| client_ip(&axum::http::HeaderMap::new(), None, ip.parse().ok());
        assert_eq!(from("2001:db8:1:2::1"), from("2001:db8:1:2:ffff::9"));
        assert_ne!(from("2001:db8:1:2::1"), from("2001:db8:1:3::1"));
        let site = |ip: &str| site_of(ip.parse().unwrap());
        assert_eq!(site("2001:db8:1:2::"), site("2001:db8:1:ffff::"));
        assert_ne!(site("2001:db8:1::"), site("2001:db8:2::"));
        assert_eq!(site("203.0.113.9"), None);
        assert_eq!(from("::ffff:203.0.113.9"), from("203.0.113.9"));
        assert_ne!(from("203.0.113.9"), from("203.0.113.10"));
    }

    #[test]
    fn client_ip_comes_from_the_configured_header_only() {
        let mut headers = axum::http::HeaderMap::new();
        headers.insert("x-forwarded-for", "6.6.6.6, 203.0.113.9".parse().unwrap());
        let peer = Some("10.0.0.1".parse().unwrap());
        assert_eq!(
            client_ip(&headers, Some("x-forwarded-for"), peer),
            Some("203.0.113.9".parse().unwrap()),
            "the rightmost entry is the one the proxy added"
        );
        assert_eq!(client_ip(&headers, None, peer), peer, "headers ignored");
        assert_eq!(client_ip(&headers, Some("fly-client-ip"), peer), None);
    }
}
