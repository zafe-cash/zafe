use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex},
    time::Duration,
};

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    link::{
        self,
        computer::{await_hello, PendingLink, MAX_MAILBOXES},
        LinkError,
    },
    node::{load_state, read_inbox, NodeError},
    relay_client::RelayClient,
};
use zafe_proto::{
    relay::{
        encode_body, InboxRead, InboxResponse, MailboxesRead, MailboxesResponse, RelayRequest,
        Signed, READ_PAGE,
    },
    Identity, LogEntry,
};

pub mod common;
use common::relay_vault::{start_counted_relay, vault_at};

type Cursors = fn(u64) -> std::ops::Range<u64>;

async fn relay_with_an_inbox(cursors: Cursors) -> (RelayClient, Arc<Mutex<usize>>) {
    let reads = Arc::new(Mutex::new(0));
    let seen = reads.clone();
    let inbox = move |body: axum::body::Bytes| {
        *seen.lock().unwrap() += 1;
        let after = Signed::<InboxRead>::from_bytes(&body)
            .unwrap()
            .payload
            .after;
        let envelopes = cursors(after).map(|cursor| (cursor, vec![0])).collect();
        async move { encode_body(&InboxResponse { envelopes }).unwrap() }
    };
    let router = axum::Router::new().route("/v1/inbox", axum::routing::post(inbox));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    (RelayClient::new(format!("http://{addr}")), reads)
}

async fn both_reads_end(relay: &RelayClient) -> [bool; 2] {
    let mut rng = StdRng::seed_from_u64(4);
    let me = Identity::generate(&mut rng);
    let other = *Identity::generate(&mut rng).public();
    let members = BTreeMap::from([(other.sig_pk, other)]);
    let limit = Duration::from_secs(20);
    let member = tokio::time::timeout(limit, read_inbox(relay, &me, [1; 16], &members, 0))
        .await
        .expect("a member's read ends");
    let linked = tokio::time::timeout(limit, link::read(relay, &me, [1; 16], &other))
        .await
        .expect("a link's read ends");
    [member.is_ok(), linked.is_ok()]
}

#[tokio::test]
async fn an_inbox_that_repeats_a_page_is_refused() {
    let (relay, reads) = relay_with_an_inbox(|_| 1..1 + READ_PAGE).await;
    assert_eq!(both_reads_end(&relay).await, [false, false]);
    assert_eq!(*reads.lock().unwrap(), 4);
}

#[tokio::test]
async fn an_inbox_without_an_end_is_refused() {
    let (relay, _) = relay_with_an_inbox(|after| after + 1..after + 1 + READ_PAGE).await;
    assert_eq!(both_reads_end(&relay).await, [false, false]);
}

#[tokio::test]
async fn a_linking_computer_reads_only_so_many_mailboxes() {
    const NOW: u64 = 1_790_000_000;
    for (listed, limit) in [(MAX_MAILBOXES, MAX_MAILBOXES), (5000, 0)] {
        let reads = Arc::new(Mutex::new(0));
        let seen = reads.clone();
        let mailboxes = (0..listed as u128).map(u128::to_le_bytes).collect();
        let list = encode_body(&MailboxesResponse { mailboxes }).unwrap();
        let empty = encode_body(&InboxResponse { envelopes: vec![] }).unwrap();
        let router = axum::Router::new()
            .route(
                MailboxesRead::ROUTE,
                axum::routing::post(move || async move { list }),
            )
            .route(
                InboxRead::ROUTE,
                axum::routing::post(move || {
                    *seen.lock().unwrap() += 1;
                    async move { empty }
                }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
        let link = PendingLink::new(&url, NOW, &mut StdRng::seed_from_u64(6)).unwrap();
        let answer = await_hello(&RelayClient::new(&url), &link, NOW).await;
        match limit {
            0 => assert!(
                matches!(answer, Err(NodeError::Link(LinkError::Contested))),
                "{answer:?}"
            ),
            _ => assert!(matches!(answer, Ok(None)), "{answer:?}"),
        }
        assert_eq!(*reads.lock().unwrap(), limit);
    }
}

#[tokio::test]
async fn the_fullest_inbox_a_hosted_relay_holds_is_read_whole() {
    const FULL: u64 = 64 * 256;
    let hosted = zafe_relay::quota::Quotas::hosted();
    assert_eq!(
        u64::from(zafe_relay::MAX_MEMBERS) * hosted.envelopes_per_pair.unwrap(),
        FULL
    );
    let (relay, _) =
        relay_with_an_inbox(|after| after + 1..(after + 1 + READ_PAGE).min(FULL + 1)).await;
    assert_eq!(both_reads_end(&relay).await, [true, true]);
}

#[tokio::test]
async fn a_member_reads_a_padded_log_whole_in_one_load() {
    let (relay, requests) = start_counted_relay(zafe_relay::Relay::new()).await;
    let (ids, ms) = vault_at(&relay, 2, 3, 73).await;
    let (chain, _) = load_state(&relay, &ids[1], &ms[1]).await.unwrap();
    let mut head = chain.entries().last().unwrap().hash().unwrap();
    let mut index = chain.len();
    let key = ms[1].log_key();
    let mut rng = StdRng::seed_from_u64(3);
    let junk = vec![0u8; 900_000];
    for _ in 0..24 {
        let e = LogEntry::create(
            &ids[1],
            &key,
            ms[1].descriptor.vault_id,
            index,
            head,
            &junk,
            &mut rng,
        )
        .unwrap();
        relay
            .append_log_to(&ids[1], ms[1].label(), &e)
            .await
            .unwrap();
        head = e.hash().unwrap();
        index += 1;
    }
    requests.lock().unwrap().clear();
    let (chain, state) = load_state(&relay, &ids[2], &ms[2]).await.unwrap();
    let reads = requests
        .lock()
        .unwrap()
        .iter()
        .filter(|path| *path == "/v1/log/read")
        .count();
    assert_eq!(reads, 2, "a short page is the last one");
    assert_eq!(
        chain.len(),
        index,
        "the load stopped at a page the budget cut"
    );
    assert_eq!(
        state.ignored.len(),
        24,
        "the padding is ignored, not trusted"
    );
}
