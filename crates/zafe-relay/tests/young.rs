use std::{
    path::PathBuf,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    },
};

use axum::{
    body::Body,
    http::{Request, StatusCode},
    Router,
};
use rand::{rngs::StdRng, SeedableRng};
use tower::ServiceExt;
use zafe_proto::{
    log::GENESIS_PREV_HASH,
    relay::{
        join_token_hash, CreateMailbox, Join, LabelledAppend, PostEnvelope, RelayRequest, Reseed,
        Seal, ServerName, SetThreshold, Signed, CREATE_TOKEN_HEADER,
    },
    Envelope, Identity, Kind, LogEntry, LogKey, MailboxId,
};
use zafe_relay::{
    limits::{DailyRate, Limits},
    quota::Quotas,
    Relay, FILLING_UP_PERCENT, UNFINISHED_RESTORE_SECS, YOUNG_MAILBOX_DAYS,
};

const START: u64 = 1_790_000_000;
const DAY: u64 = 24 * 3600;
const SCALE: u64 = 64;
const MIB: u64 = 1024 * 1024;
const HOSTED_DATABASE: u64 = 1536 * MIB;
const HOME: &str = "198.51.100.1";
const STRANGER: &str = "203.0.113.9";
const TOKEN: &str = "for-friends";

struct Server {
    relay: Relay,
    app: Router,
    now: Arc<AtomicU64>,
    dir: PathBuf,
}

impl Drop for Server {
    fn drop(&mut self) {
        std::fs::remove_dir_all(&self.dir).ok();
    }
}

struct Vault {
    label: MailboxId,
    members: Vec<Identity>,
    key: LogKey,
    len: u64,
    head: [u8; 32],
    seq: u64,
}

fn scaled(cap: Option<u64>) -> Option<u64> {
    cap.map(|bytes| bytes / SCALE)
}

fn server(name: &str, change: impl FnOnce(Relay) -> Relay) -> Server {
    let dir = std::env::temp_dir().join(format!("zafe-young-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let now = Arc::new(AtomicU64::new(START));
    let clock = now.clone();
    let (quotas, limits) = (Quotas::hosted(), Limits::hosted());
    let a_day = limits.young_bytes_per_ip.unwrap().per_day / SCALE as u32;
    let reserve = limits.young_reserve_per_vault.unwrap();
    let relay = Relay::open_with_clock(
        &dir.join("relay.sqlite"),
        Arc::new(move || clock.load(Ordering::Relaxed)),
    )
    .unwrap()
    .with_quotas(Quotas {
        log_bytes: scaled(quotas.log_bytes),
        delivery_bytes: scaled(quotas.delivery_bytes),
        pair_bytes: scaled(quotas.pair_bytes),
        young_bytes: scaled(quotas.young_bytes),
        db_bytes: Some(HOSTED_DATABASE / SCALE),
        ..quotas
    })
    .with_limits(Limits {
        per_key: None,
        per_ip: None,
        young_bytes_per_ip: Some(DailyRate::whole(a_day)),
        young_reserve_per_vault: Some(DailyRate::new(
            reserve.per_day / SCALE as u32,
            reserve.burst / SCALE as u32,
        )),
        client_ip_header: Some("x-forwarded-for".into()),
        ..limits
    });
    let relay = change(relay);
    Server {
        app: relay.clone().router(),
        relay,
        now,
        dir,
    }
}

impl Server {
    fn later(&self, secs: u64) {
        self.now.fetch_add(secs, Ordering::Relaxed);
    }

    async fn ask<T: RelayRequest>(&self, from: &str, who: &Identity, payload: T) -> StatusCode {
        let body = Signed::new(who, &ServerName::of("localhost"), payload)
            .unwrap()
            .to_bytes()
            .unwrap();
        let request = Request::post(T::ROUTE)
            .header("x-forwarded-for", from)
            .header(CREATE_TOKEN_HEADER, TOKEN)
            .body(Body::from(body))
            .unwrap();
        self.app.clone().oneshot(request).await.unwrap().status()
    }

    async fn open(&self, from: &str, seed: u64) -> Option<Vault> {
        let mut rng = StdRng::seed_from_u64(seed);
        let members: Vec<Identity> = (0..2).map(|_| Identity::generate(&mut rng)).collect();
        let mut mailbox = [0; 16];
        mailbox[..8].copy_from_slice(&seed.to_le_bytes());
        let create = CreateMailbox {
            mailbox,
            join_token_hash: join_token_hash(&[4; 32]),
            max_members: 2,
        };
        if self.ask(from, &members[0], create).await != StatusCode::OK {
            return None;
        }
        let threshold = SetThreshold {
            mailbox,
            threshold: 2,
        };
        let join = Join {
            mailbox,
            join_token: [4; 32],
        };
        let seal = Seal {
            mailbox,
            members: members.iter().map(|id| id.public().sig_pk).collect(),
        };
        assert_eq!(self.ask(from, &members[0], threshold).await, StatusCode::OK);
        assert_eq!(self.ask(from, &members[1], join).await, StatusCode::OK);
        assert_eq!(self.ask(from, &members[0], seal).await, StatusCode::OK);
        Some(Vault {
            label: mailbox,
            members,
            key: LogKey::generate(0, &mut rng),
            len: 0,
            head: GENESIS_PREV_HASH,
            seq: 0,
        })
    }

    async fn log(&self, from: &str, vault: &mut Vault, author: usize, size: usize) -> StatusCode {
        let entry = vault.entry(author, size);
        let now = self.now.load(Ordering::Relaxed);
        let request = LabelledAppend::new(vault.label, &entry, now).unwrap();
        let status = self.ask(from, &vault.members[author], request).await;
        if status == StatusCode::OK {
            vault.take(&entry);
        }
        status
    }

    async fn send(&self, from: &str, vault: &mut Vault, size: usize) -> StatusCode {
        vault.seq += 1;
        let envelope = Envelope::sealed(
            &vault.members[0],
            vault.members[1].public(),
            vault.label,
            vault.seq,
            Kind::SafetyCommit,
            &vec![0; size],
            &mut StdRng::seed_from_u64(vault.seq),
        )
        .unwrap();
        let request = PostEnvelope {
            envelope: envelope.to_bytes().unwrap(),
        };
        self.ask(from, &vault.members[0], request).await
    }

    async fn fill(&self, from: &str, vault: &mut Vault) -> u64 {
        let mut stored = 0;
        for author in [0, 1] {
            while self.log(from, vault, author, 16 * 1024).await == StatusCode::OK {
                stored += 1;
            }
        }
        while self.send(from, vault, 8 * 1024).await == StatusCode::OK {
            stored += 1;
        }
        stored
    }

    async fn restore(
        &self,
        who: &Identity,
        vault: &Vault,
        entries: &[LogEntry],
        from: u64,
        finish: bool,
    ) -> StatusCode {
        let request = Reseed {
            mailbox: vault.label,
            members: vault.members.iter().map(|id| *id.public()).collect(),
            threshold: 2,
            from,
            entries: entries.iter().map(|e| e.to_bytes().unwrap()).collect(),
            finish,
            timestamp: self.now.load(Ordering::Relaxed),
        };
        self.ask(HOME, who, request).await
    }
}

impl Vault {
    fn entry(&self, author: usize, size: usize) -> LogEntry {
        let mut rng = StdRng::seed_from_u64(self.len);
        LogEntry::create(
            &self.members[author],
            &self.key,
            self.label,
            self.len,
            self.head,
            &vec![7; size],
            &mut rng,
        )
        .unwrap()
    }

    fn take(&mut self, entry: &LogEntry) {
        self.head = entry.hash().unwrap();
        self.len += 1;
    }

    fn history(&mut self, entries: usize, size: usize) -> Vec<LogEntry> {
        (0..entries)
            .map(|_| {
                let entry = self.entry(1, size);
                self.take(&entry);
                entry
            })
            .collect()
    }
}

#[tokio::test]
async fn a_stranger_who_fills_vaults_for_a_month_leaves_new_vaults_their_room() {
    let server = server("month", |relay| relay);
    let mut honest = server.open(HOME, 1).await.unwrap();
    let (mut seed, mut stored) = (1_000, 0);
    let mut unfilled: Vec<Vault> = Vec::new();
    for day in 0..YOUNG_MAILBOX_DAYS - 1 {
        for _ in 0..20 {
            seed += 1;
            unfilled.extend(server.open(STRANGER, seed).await);
        }
        for vault in unfilled.iter_mut().rev().take(3) {
            stored += server.fill(STRANGER, vault).await;
        }
        assert_eq!(
            server.log(HOME, &mut honest, 0, 2048).await,
            StatusCode::OK,
            "day {day}, after {stored} of the stranger's messages"
        );
        assert_eq!(
            server.send(HOME, &mut honest, 512).await,
            StatusCode::OK,
            "day {day}"
        );
        server.later(DAY);
    }
    assert!(stored > 500, "{stored}");
    assert!(server.open(HOME, 2).await.is_some());
}

#[tokio::test]
async fn one_new_vault_cannot_take_more_than_its_allowance() {
    let server = server("allowance", |relay| {
        let limits = Limits {
            client_ip_header: Some("x-forwarded-for".into()),
            ..Limits::none()
        };
        relay.with_limits(limits)
    });
    let allowance = Quotas::hosted().young_bytes.unwrap() / SCALE;
    let mut vault = server.open(STRANGER, 1).await.unwrap();
    server.fill(STRANGER, &mut vault).await;
    let first = server.relay.usage(&vault.label).unwrap();
    assert!(first.log_bytes <= allowance && first.log_bytes > allowance / 2);
    assert!(first.delivery_bytes <= allowance);
    server.later(YOUNG_MAILBOX_DAYS as u64 * DAY);
    server.fill(STRANGER, &mut vault).await;
    let second = server.relay.usage(&vault.label).unwrap();
    assert!(second.log_bytes <= 2 * allowance && second.log_bytes > allowance);
}

#[tokio::test]
async fn one_address_has_a_daily_share_and_an_ipv6_site_has_four() {
    let server = server("share", |relay| relay);
    let share = u64::from(Limits::hosted().young_bytes_per_ip.unwrap().per_day) / SCALE;
    let reserve = u64::from(Limits::hosted().young_reserve_per_vault.unwrap().burst) / SCALE;
    let used = |vaults: &[Vault]| -> u64 {
        vaults
            .iter()
            .map(|vault| server.relay.usage(&vault.label).unwrap())
            .map(|usage| usage.log_bytes + usage.delivery_bytes)
            .sum()
    };
    let mut from_one = Vec::new();
    for seed in 0..5 {
        let mut vault = server.open(STRANGER, seed).await.unwrap();
        server.fill(STRANGER, &mut vault).await;
        from_one.push(vault);
    }
    assert!(used(&from_one) <= share + 5 * reserve && used(&from_one) > share * 3 / 4);
    let mut from_a_site = Vec::new();
    for net in 0..12 {
        let address = format!("2001:db8:1:{net}::1");
        for n in 0..2 {
            let mut vault = server.open(&address, 100 + 2 * net + n).await.unwrap();
            server.fill(&address, &mut vault).await;
            from_a_site.push(vault);
        }
    }
    assert!(used(&from_a_site) <= 4 * share + 24 * reserve && used(&from_a_site) > 3 * share);
    let crowd = "2001:db8:2:1::1";
    let mut own = server.open(crowd, 200).await.unwrap();
    server.fill(crowd, &mut own).await;
    let mut more = server.open(crowd, 201).await.unwrap();
    server.fill(crowd, &mut more).await;
    let mut third = server.open(crowd, 202).await.unwrap();
    for _ in 0..200 {
        server.log(crowd, &mut third, 0, 16 * 1024).await;
    }
    let neighbour = "2001:db8:2:2::1";
    let mut theirs = server.open(neighbour, 203).await.unwrap();
    assert_eq!(
        server.log(neighbour, &mut theirs, 0, 16 * 1024).await,
        StatusCode::OK
    );
    let last = from_one.last_mut().unwrap();
    assert_eq!(
        server.log(STRANGER, last, 0, 16 * 1024).await,
        StatusCode::TOO_MANY_REQUESTS
    );
    server.later(DAY);
    assert_eq!(
        server.log(STRANGER, last, 0, 16 * 1024).await,
        StatusCode::OK
    );
}

#[tokio::test]
async fn a_neighbour_who_uses_up_a_shared_address_leaves_every_vault_a_few_messages() {
    let server = server("neighbour", |relay| relay);
    let mut honest = server.open(STRANGER, 1).await.unwrap();
    for seed in 2..7 {
        let mut vault = server.open(STRANGER, seed).await.unwrap();
        server.fill(STRANGER, &mut vault).await;
        while server.log(STRANGER, &mut vault, 0, 16).await == StatusCode::OK {}
    }
    let approval = server.log(STRANGER, &mut honest, 0, 512).await;
    assert_eq!(approval, StatusCode::OK);
    while server.log(STRANGER, &mut honest, 0, 16).await == StatusCode::OK {}
    server.later(600);
    let much = server.log(STRANGER, &mut honest, 0, 16 * 1024).await;
    assert_eq!(much, StatusCode::TOO_MANY_REQUESTS);
}

#[tokio::test]
async fn a_server_with_a_create_token_gives_every_vault_its_full_room() {
    let server = server("token", |relay| relay.with_create_token(Some(TOKEN)));
    let allowance = Quotas::hosted().young_bytes.unwrap() / SCALE;
    let mut vault = server.open(HOME, 1).await.unwrap();
    for _ in 0..40 {
        assert_eq!(
            server.log(HOME, &mut vault, 0, 16 * 1024).await,
            StatusCode::OK
        );
    }
    assert!(server.relay.usage(&vault.label).unwrap().log_bytes > 2 * allowance);
}

#[tokio::test]
async fn a_restored_history_does_not_use_up_the_allowance() {
    let server = server("restored", |relay| relay);
    let allowance = Quotas::hosted().young_bytes.unwrap() / SCALE;
    let mut vault = server.open(HOME, 1).await.unwrap();
    vault.label = [9; 16];
    let history = vault.history(24, 16 * 1024);
    let who = &vault.members[0];
    for (n, batch) in history.chunks(12).enumerate() {
        let from = n as u64 * 12;
        assert_eq!(
            server.restore(who, &vault, batch, from, n == 1).await,
            StatusCode::OK
        );
    }
    let restored = server.relay.usage(&vault.label).unwrap().log_bytes;
    assert!(restored > allowance);
    server.later(DAY);
    for author in [0, 1] {
        assert_eq!(
            server.log(HOME, &mut vault, author, 16 * 1024).await,
            StatusCode::OK
        );
    }
    server.fill(HOME, &mut vault).await;
    let after = server.relay.usage(&vault.label).unwrap().log_bytes;
    assert!(after <= restored + allowance);
}

#[tokio::test]
async fn another_member_takes_over_a_restore_left_for_an_hour() {
    let server = server("takeover", |relay| relay);
    let mut vault = server.open(HOME, 1).await.unwrap();
    vault.label = [9; 16];
    let history = vault.history(4, 1024);
    let (first, second) = (&vault.members[0], &vault.members[1]);
    let stranger = Identity::generate(&mut StdRng::seed_from_u64(77));
    let start = server.restore(first, &vault, &history[..1], 0, false);
    assert_eq!(start.await, StatusCode::OK);
    server.later(UNFINISHED_RESTORE_SECS - 1);
    let more = server.restore(first, &vault, &history[1..2], 1, false);
    assert_eq!(more.await, StatusCode::OK);
    server.later(UNFINISHED_RESTORE_SECS - 1);
    let whole = |who| server.restore(who, &vault, &history, 0, true);
    assert_eq!(whole(second).await, StatusCode::FORBIDDEN);
    server.later(1);
    assert_eq!(whole(&stranger).await, StatusCode::BAD_REQUEST);
    assert_eq!(whole(second).await, StatusCode::OK);
    assert!(server.relay.usage(&vault.label).unwrap().log_bytes > 4 * 1024);
    assert_eq!(server.log(HOME, &mut vault, 0, 16).await, StatusCode::OK);
}

#[tokio::test]
async fn a_restore_that_changes_hands_goes_on_from_the_entries_that_match() {
    let server = server("goes-on", |relay| relay);
    let mut vault = server.open(HOME, 1).await.unwrap();
    vault.label = [9; 16];
    let history = vault.history(6, 1024);
    let (first, second) = (&vault.members[0], &vault.members[1]);
    let stored = || server.relay.usage(&vault.label).unwrap().log_bytes;
    let start = server.restore(first, &vault, &history[..4], 0, false);
    assert_eq!(start.await, StatusCode::OK);
    let done = stored();
    server.later(UNFINISHED_RESTORE_SECS);
    let taken = server.restore(second, &vault, &history[..2], 0, false);
    assert_eq!(taken.await, StatusCode::OK);
    assert_eq!(stored(), done);
    let rest = server.restore(second, &vault, &history[4..], 4, true);
    assert_eq!(rest.await, StatusCode::OK);
    assert!(stored() > done);
    assert_eq!(server.log(HOME, &mut vault, 0, 16).await, StatusCode::OK);
}

#[tokio::test]
async fn a_restore_that_changes_hands_drops_the_entries_that_differ() {
    let server = server("differs", |relay| relay);
    let mut vault = server.open(HOME, 1).await.unwrap();
    vault.label = [9; 16];
    let shared = vault.history(2, 1024);
    let (len, head) = (vault.len, vault.head);
    let theirs = vault.history(3, 2048);
    (vault.len, vault.head) = (len, head);
    let ours = vault.history(1, 512);
    let (first, second) = (&vault.members[0], &vault.members[1]);
    for (from, part) in [(0, &shared), (2, &theirs)] {
        let sent = server.restore(first, &vault, part, from, false);
        assert_eq!(sent.await, StatusCode::OK);
    }
    server.later(UNFINISHED_RESTORE_SECS);
    let whole = [shared, ours].concat();
    let taken = server.restore(second, &vault, &whole, 0, true);
    assert_eq!(taken.await, StatusCode::OK);
    let bytes: usize = whole.iter().map(|e| e.to_bytes().unwrap().len()).sum();
    let usage = server.relay.usage(&vault.label).unwrap();
    assert_eq!(usage.log_bytes, bytes as u64);
    assert_eq!(server.log(HOME, &mut vault, 0, 16).await, StatusCode::OK);
}

#[tokio::test]
async fn a_database_that_fills_up_says_so() {
    let server = server("warning", |relay| relay.with_create_token(Some(TOKEN)));
    let mut vaults = Vec::new();
    for seed in 0..4 {
        vaults.push(server.open(HOME, seed).await.unwrap());
    }
    assert_eq!(server.relay.filling_up().unwrap(), None);
    for vault in &mut vaults {
        server.fill(HOME, vault).await;
    }
    let percent = server.relay.filling_up().unwrap().unwrap();
    assert!((FILLING_UP_PERCENT..=100).contains(&percent), "{percent}");
}
