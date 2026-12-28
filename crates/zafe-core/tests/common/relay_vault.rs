use std::{
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc,
    },
    time::Duration,
};

use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    file_key::FileKey,
    node::{
        create_vault, join_vault, seal, setup_step, wait_for_safety_words, wait_for_setup, Invite,
        NodeError, SetupProgress, Terms, VaultMaterial,
    },
    relay_client::RelayClient,
};
use zafe_proto::Identity;

use super::regtest_terms;

pub async fn start_relay_with(relay: zafe_relay::Relay) -> RelayClient {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, relay.router()).await.unwrap() });
    RelayClient::new(format!("http://{addr}"))
}

#[derive(Default)]
pub struct HeldGrants {
    pub is_on: AtomicBool,
    pub asked: tokio::sync::Notify,
    pub let_go: tokio::sync::Notify,
}

pub async fn start_relay_holding(relay: zafe_relay::Relay, held: Arc<HeldGrants>) -> RelayClient {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let router = relay.router().layer(axum::middleware::from_fn(
        move |request: axum::extract::Request, next: axum::middleware::Next| {
            let held = held.clone();
            async move {
                if request.uri().path() == "/v1/reader/grant" && held.is_on.load(Ordering::SeqCst) {
                    held.asked.notify_one();
                    held.let_go.notified().await;
                }
                next.run(request).await
            }
        },
    ));
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    RelayClient::new(format!("http://{addr}"))
}

pub async fn start_relay_refusing(
    relay: zafe_relay::Relay,
    refused: &'static [&'static str],
) -> RelayClient {
    use axum::{extract::Request, middleware::Next, response::IntoResponse};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let router = relay.router().layer(axum::middleware::from_fn(
        move |request: Request, next: Next| async move {
            match refused.contains(&request.uri().path()) {
                true => axum::http::StatusCode::INTERNAL_SERVER_ERROR.into_response(),
                false => next.run(request).await,
            }
        },
    ));
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    RelayClient::new(format!("http://{addr}"))
}

pub async fn start_relay_stalling(
    relay: zafe_relay::Relay,
    stalled: &'static [&'static str],
) -> RelayClient {
    use axum::{extract::Request, middleware::Next};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let router = relay.router().layer(axum::middleware::from_fn(
        move |request: Request, next: Next| async move {
            if stalled.contains(&request.uri().path()) {
                std::future::pending::<()>().await;
            }
            next.run(request).await
        },
    ));
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    RelayClient::new(format!("http://{addr}"))
}

pub type Requests = std::sync::Arc<std::sync::Mutex<Vec<String>>>;

pub async fn start_counted_relay(relay: zafe_relay::Relay) -> (RelayClient, Requests) {
    use axum::{extract::Request, middleware::Next};
    let requests = Requests::default();
    let seen = requests.clone();
    let count = move |request: Request, next: Next| {
        seen.lock().unwrap().push(request.uri().path().to_owned());
        next.run(request)
    };
    let router = relay.router().layer(axum::middleware::from_fn(count));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    (RelayClient::new(format!("http://{addr}")), requests)
}

pub async fn spend_the_budget(relay: &RelayClient, who: &Identity, label: zafe_proto::MailboxId) {
    for _ in 0..1000 {
        match relay.members(who, label).await {
            Ok(_) => {}
            Err(error) if error.is_busy() => return,
            Err(error) => panic!("{error}"),
        }
    }
    panic!("the relay never ran out of patience");
}

pub async fn vault(t: u16, n: u16) -> (RelayClient, Vec<Identity>, Vec<VaultMaterial>) {
    vault_on(zafe_relay::Relay::new(), t, n).await
}

pub async fn vault_on(
    relay: zafe_relay::Relay,
    t: u16,
    n: u16,
) -> (RelayClient, Vec<Identity>, Vec<VaultMaterial>) {
    let relay = start_relay_with(relay).await;
    let (ids, materials) = vault_at(&relay, t, n, 70 + u64::from(n)).await;
    (relay, ids, materials)
}

pub async fn vault_with(
    relay: &RelayClient,
    t: u16,
    n: u16,
    seed: u64,
    terms: Terms,
) -> (Vec<Identity>, Vec<VaultMaterial>) {
    let setup = setup_at(relay, t, n, seed, terms).await;
    let materials = futures::future::join_all(
        setup
            .ids
            .iter()
            .enumerate()
            .map(|(i, id)| setup.finish(relay, i, id)),
    )
    .await
    .into_iter()
    .map(Result::unwrap)
    .collect();
    (setup.ids, materials)
}

pub struct Setup {
    pub ids: Vec<Identity>,
    pub invite: Invite,
    pub dirs: Vec<tempfile::TempDir>,
    pub words: String,
}

impl Setup {
    pub fn key(&self, i: usize) -> FileKey {
        FileKey::derive(&self.ids[i].public().sig_pk, &self.invite.vault_id)
    }

    pub async fn step(&self, relay: &RelayClient, i: usize) -> Result<SetupProgress, NodeError> {
        setup_step(
            &relay.clone().with_log_cache(None),
            &self.ids[i],
            &self.invite,
            self.dirs[i].path(),
            &self.key(i),
            &self.words,
            &mut StdRng::seed_from_u64(900 + i as u64),
        )
        .await
    }

    async fn finish(
        &self,
        relay: &RelayClient,
        i: usize,
        id: &Identity,
    ) -> Result<VaultMaterial, NodeError> {
        wait_for_setup(
            &relay.clone().with_log_cache(None),
            id,
            &self.invite,
            self.dirs[i].path(),
            &self.key(i),
            &self.words,
            Duration::from_secs(60),
            &mut StdRng::seed_from_u64(i as u64),
        )
        .await
    }
}

pub async fn vault_at(
    relay: &RelayClient,
    t: u16,
    n: u16,
    seed: u64,
) -> (Vec<Identity>, Vec<VaultMaterial>) {
    vault_with(relay, t, n, seed, regtest_terms()).await
}

static SETUPS: AtomicU64 = AtomicU64::new(0);

pub async fn setup_at(relay: &RelayClient, t: u16, n: u16, seed: u64, terms: Terms) -> Setup {
    let mut rng = StdRng::seed_from_u64(seed + 1_000 * SETUPS.fetch_add(1, Ordering::Relaxed));
    let ids: Vec<Identity> = (0..n).map(|_| Identity::generate(&mut rng)).collect();
    let invite = create_vault(relay, &ids[0], "Grants", t, n, terms, &mut rng)
        .await
        .unwrap();
    let invite = Invite::decode(&invite.encode()).unwrap();
    for id in &ids[1..] {
        join_vault(relay, id, &invite).await.unwrap();
    }
    seal(relay, &ids[0], &invite).await.unwrap();
    let dirs: Vec<_> = ids.iter().map(|_| tempfile::tempdir().unwrap()).collect();
    let words = futures::future::join_all(
        ids.iter()
            .zip(&dirs)
            .map(|(id, dir)| safety_words(relay, id, &invite, dir.path())),
    )
    .await;
    let words: Vec<String> = words.into_iter().map(Result::unwrap).collect();
    assert!(
        words.iter().all(|w| *w == words[0]),
        "every member sees the same safety words"
    );
    let words = words[0].clone();
    Setup {
        ids,
        invite,
        dirs,
        words,
    }
}

async fn safety_words(
    relay: &RelayClient,
    id: &Identity,
    invite: &Invite,
    dir: &std::path::Path,
) -> Result<String, NodeError> {
    let key = FileKey::derive(&id.public().sig_pk, &invite.vault_id);
    wait_for_safety_words(relay, id, invite, dir, &key, Duration::from_secs(30)).await
}
