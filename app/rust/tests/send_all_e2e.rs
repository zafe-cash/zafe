mod common;

use std::{
    path::PathBuf,
    process::Command,
    sync::{Arc, Mutex},
    thread,
    time::Duration,
};

use common::Setup;
use http_body_util::{BodyExt, Either, Empty, Full};
use hyper::{
    body::{Bytes, Incoming},
    header::{HeaderValue, CONTENT_TYPE},
    Request, Response, Uri,
};
use hyper_util::rt::{TokioExecutor, TokioIo};
use rust_lib_zafe::api::{
    error::{ZafeError, ZafeErrorKind},
    proposals::{self, PaymentInput, ProposalStage},
    vault,
};

const NAME: &str = "zafe-sendall";
const PORT_OFFSET: u16 = 31800;
const LWD_PORT: u16 = 9067 + PORT_OFFSET;
const PROXY_PORT: u16 = 48898;
const RELAY_PORT: u16 = 48899;
const FUND_NOTES: u32 = 3;

struct Regtest;

impl Regtest {
    fn script(name: &str) -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../infra/regtest")
            .join(name)
    }

    fn start() -> Self {
        let status = Command::new(Self::script("up.sh"))
            .env("ZAFE_REGTEST_NAME", NAME)
            .env("ZAFE_REGTEST_PORT_OFFSET", PORT_OFFSET.to_string())
            .status()
            .expect("run up.sh");
        assert!(status.success(), "regtest failed to start");
        Self
    }

    fn fund(&self, address: &str) {
        let funded = (0..10).any(|_| {
            Command::new(Self::script("fund.sh"))
                .args([address, &FUND_NOTES.to_string()])
                .env("ZAFE_REGTEST_NAME", NAME)
                .status()
                .expect("run fund.sh")
                .success()
        });
        assert!(funded, "funding failed");
        thread::sleep(Duration::from_secs(3));
    }
}

fn mine(blocks: u32) {
    let ths = std::env::var("THS").unwrap_or_else(|_| "ths".into());
    let out = Command::new(ths)
        .args(["--name", NAME, "mine", &blocks.to_string()])
        .output()
        .expect("run ths mine");
    assert!(
        out.status.success(),
        "ths mine failed: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    thread::sleep(Duration::from_secs(3));
}

impl Drop for Regtest {
    fn drop(&mut self) {
        let _ = Command::new(Self::script("down.sh"))
            .env("ZAFE_REGTEST_NAME", NAME)
            .status();
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Trick {
    None,
    MineBeforeMempoolRead(u32),
    AnotherSenderFirst,
    LoseTheSend,
}

struct Proxy {
    trick: Mutex<Trick>,
    lost: Mutex<Option<(Uri, Bytes)>>,
}

type Reply = Response<Either<Incoming, Empty<Bytes>>>;

async fn upstream(path: Uri, body: Bytes) -> Response<Incoming> {
    let stream = tokio::net::TcpStream::connect(("127.0.0.1", LWD_PORT))
        .await
        .unwrap();
    let (mut send, conn) =
        hyper::client::conn::http2::handshake(TokioExecutor::new(), TokioIo::new(stream))
            .await
            .unwrap();
    tokio::spawn(conn);
    let request = Request::post(format!("http://127.0.0.1:{LWD_PORT}{}", path.path()))
        .header(CONTENT_TYPE, "application/grpc")
        .header("te", "trailers")
        .body(Full::new(body))
        .unwrap();
    send.send_request(request).await.unwrap()
}

async fn mine_from_proxy() {
    tokio::task::spawn_blocking(|| mine(1)).await.unwrap();
}

impl Proxy {
    fn start() -> Arc<Self> {
        let proxy = Arc::new(Self {
            trick: Mutex::new(Trick::None),
            lost: Mutex::new(None),
        });
        let serving = proxy.clone();
        thread::spawn(move || {
            tokio::runtime::Runtime::new().unwrap().block_on(async {
                let listener = tokio::net::TcpListener::bind(("127.0.0.1", PROXY_PORT))
                    .await
                    .unwrap();
                loop {
                    let (stream, _) = listener.accept().await.unwrap();
                    let proxy = serving.clone();
                    tokio::spawn(
                        hyper::server::conn::http2::Builder::new(TokioExecutor::new())
                            .serve_connection(
                                TokioIo::new(stream),
                                hyper::service::service_fn(move |r| {
                                    let proxy = proxy.clone();
                                    async move { Ok::<_, hyper::Error>(proxy.answer(r).await) }
                                }),
                            ),
                    );
                }
            })
        });
        proxy
    }

    fn play(&self, trick: Trick) {
        *self.trick.lock().unwrap() = trick;
    }

    fn assert_played(&self) {
        assert_eq!(*self.trick.lock().unwrap(), Trick::None);
    }

    async fn answer(&self, request: Request<Incoming>) -> Reply {
        let path = request.uri().clone();
        let body = request.into_body().collect().await.unwrap().to_bytes();
        let trick = *self.trick.lock().unwrap();
        match trick {
            Trick::MineBeforeMempoolRead(n) if path.path().ends_with("/GetMempoolTx") => {
                if n == 1 {
                    self.play(Trick::None);
                    mine_from_proxy().await;
                } else {
                    self.play(Trick::MineBeforeMempoolRead(n - 1));
                }
            }
            Trick::AnotherSenderFirst if path.path().ends_with("/SendTransaction") => {
                self.play(Trick::None);
                let mut first = upstream(path.clone(), body.clone()).await.into_body();
                while first.frame().await.is_some() {}
                mine_from_proxy().await;
            }
            Trick::LoseTheSend if path.path().ends_with("/SendTransaction") => {
                self.play(Trick::None);
                *self.lost.lock().unwrap() = Some((path, body));
                let mut gone = Response::new(Either::Right(Empty::new()));
                let headers = gone.headers_mut();
                headers.insert(CONTENT_TYPE, HeaderValue::from_static("application/grpc"));
                headers.insert("grpc-status", HeaderValue::from_static("14"));
                return gone;
            }
            _ => {}
        }
        upstream(path, body).await.map(Either::Left)
    }

    fn deliver_the_lost_send(&self) {
        let (path, body) = self.lost.lock().unwrap().take().expect("a send was lost");
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let mut answer = upstream(path, body).await.into_body();
            while answer.frame().await.is_some() {}
        });
        mine(1);
    }
}

fn outside_address() -> String {
    use orchard::keys::{FullViewingKey, Scope, SpendingKey};
    use zafe_core::keys::{VaultKeys, VaultSecret};
    let ak: [u8; 32] = FullViewingKey::from(&SpendingKey::from_bytes([42; 32]).unwrap()).to_bytes()
        [..32]
        .try_into()
        .unwrap();
    let keys = VaultKeys::derive(&VaultSecret::from_bytes([1; 32]), &ak).unwrap();
    let address = keys.fvk().address_at(0u32, Scope::External);
    zcash_keys::address::UnifiedAddress::from_receivers(Some(address), None, None, None, None)
        .unwrap()
        .encode(&zafe_core::wallet::regtest_network())
}

struct Member {
    relay: String,
    lwd: String,
    payee: String,
    seeds: Vec<u8>,
    material: Vec<u8>,
    db_dir: String,
    db_key: Vec<u8>,
    state_dir: String,
}

impl Member {
    fn sync(&self) -> vault::Balance {
        vault::sync_vault(
            self.db_dir.clone(),
            self.db_key.clone(),
            self.lwd.clone(),
            self.relay.clone(),
            self.seeds.clone(),
            self.material.clone(),
        )
        .unwrap()
    }

    fn list(&self) -> Vec<proposals::ProposalInfo> {
        proposals::list_proposals(
            self.relay.clone(),
            self.state_dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            None,
        )
        .unwrap()
        .items
    }

    fn stage(&self, id: &str) -> ProposalStage {
        self.list()
            .into_iter()
            .find(|p| p.id == id)
            .expect("the payment is listed")
            .stage
    }

    fn propose(&self, amount_zat: u64) -> Result<String, ZafeError> {
        let made = proposals::propose_and_approve(
            self.relay.clone(),
            self.lwd.clone(),
            self.db_dir.clone(),
            self.db_key.clone(),
            self.state_dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            vec![PaymentInput {
                address: self.payee.clone(),
                amount_zat,
                memo: String::new(),
            }],
            false,
        )?;
        assert!(made.approve_error.is_none(), "the proposer approves");
        Ok(made.id)
    }

    fn most(&self) -> Result<u64, ZafeError> {
        proposals::largest_payment(
            self.relay.clone(),
            self.lwd.clone(),
            self.db_dir.clone(),
            self.db_key.clone(),
            self.seeds.clone(),
            self.material.clone(),
            vec![],
            self.payee.clone(),
        )
    }

    fn approve(&self, id: &str) {
        proposals::approve_proposal(
            self.relay.clone(),
            self.lwd.clone(),
            self.db_dir.clone(),
            self.db_key.clone(),
            self.state_dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            id.to_owned(),
            false,
        )
        .unwrap();
    }

    fn send(&self, id: &str) -> Result<(), ZafeError> {
        proposals::send_with_progress(
            self.relay.clone(),
            self.lwd.clone(),
            self.db_dir.clone(),
            self.db_key.clone(),
            self.state_dir.clone(),
            self.seeds.clone(),
            self.material.clone(),
            id.to_owned(),
            Duration::from_secs(30),
            |_| {},
        )
    }

    fn cancel(&self, id: &str) -> Result<(), ZafeError> {
        proposals::cancel_proposal(
            self.relay.clone(),
            self.seeds.clone(),
            self.material.clone(),
            id.to_owned(),
        )
    }

    fn pay(&self, cosigner: &Member, amount_zat: u64) {
        let id = self.propose(amount_zat).unwrap();
        cosigner.approve(&id);
        self.send(&id).unwrap();
    }

    fn send_all(&self, cosigner: &Member) {
        let most = self.most().unwrap();
        self.pay(cosigner, most);
    }
}

fn start_relay() {
    thread::spawn(|| {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let listener = tokio::net::TcpListener::bind(("127.0.0.1", RELAY_PORT))
                .await
                .unwrap();
            axum::serve(listener, zafe_relay::Relay::new().router())
                .await
                .unwrap();
        })
    });
    thread::sleep(Duration::from_millis(300));
}

fn make_vault() -> Vec<Member> {
    let relay = format!("http://127.0.0.1:{RELAY_PORT}");
    let lwd = format!("http://127.0.0.1:{PROXY_PORT}");
    let tmp = std::env::temp_dir().join(format!("zafe-sendall-{}", std::process::id()));
    rust_lib_zafe::api::app::init_log_cache(tmp.join("log").to_string_lossy().into_owned());
    rust_lib_zafe::api::signing::init_signing(
        tmp.join("computer").to_string_lossy().into_owned(),
        "cash.zafe.Zafe.Test".into(),
    );
    rust_lib_zafe::power::zafe_signing_hooks(1);
    rust_lib_zafe::testing::assume_physical_machine();
    rust_lib_zafe::api::signing::set_window_shown(true);
    start_relay();

    let seeds: Vec<Vec<u8>> = (0..2).map(|_| vault::generate_identity().seeds).collect();
    let invite =
        vault::create_vault(relay.clone(), seeds[0].clone(), "Grants".into(), 2, 2, None).unwrap();
    vault::join_vault(relay.clone(), seeds[1].clone(), invite.clone()).unwrap();
    let dirs: Vec<PathBuf> = (0..2).map(|i| tmp.join(format!("m{i}"))).collect();
    let setups: Vec<Setup> = seeds
        .iter()
        .zip(&dirs)
        .enumerate()
        .map(|(i, (seeds, dir))| Setup {
            seeds: seeds.clone(),
            state_dir: dir.join("signing").to_string_lossy().into(),
            bridge: i == 0,
        })
        .collect();
    let safety = common::safety_words(&relay, &lwd, &setups, &invite);
    let materials = common::keygen(&relay, &lwd, &setups, &invite, &safety, Some(2));
    seeds
        .into_iter()
        .zip(materials)
        .zip(dirs)
        .map(|((seeds, material), dir)| {
            std::fs::create_dir_all(dir.join("signing")).unwrap();
            Member {
                relay: relay.clone(),
                lwd: lwd.clone(),
                payee: outside_address(),
                seeds,
                material,
                db_dir: dir.to_string_lossy().into(),
                db_key: rand::random::<[u8; 32]>().to_vec(),
                state_dir: dir.join("signing").to_string_lossy().into(),
            }
        })
        .collect()
}

const SMALL: u64 = 1_000_000;

#[test]
#[ignore = "needs the Ironwood regtest"]
fn money_goes_out_while_blocks_arrive() {
    let proxy = Proxy::start();
    let members = make_vault();
    let (a, b) = (&members[0], &members[1]);
    let address = vault::vault_summary(a.material.clone()).unwrap().address;
    let chain = Regtest::start();
    let sync_both = || {
        for m in &members {
            m.sync();
            m.list();
        }
    };
    let refill = || {
        chain.fund(&address);
        sync_both();
        sync_both();
    };
    let empty = || {
        for _ in 0..4 {
            mine(12);
            sync_both();
            if a.sync().total_zat == 0 {
                return;
            }
            a.send_all(b);
        }
        panic!("the vault never emptied");
    };

    for (who, sender, other) in [("the same member", a, b), ("the other member", b, a)] {
        for lag in 1..=3 {
            println!("STEP {who} pays {lag} blocks after the last payment");
            refill();
            a.pay(b, SMALL);
            mine(lag);
            sender.pay(other, 2 * SMALL);
            mine(lag);
            println!("STEP {who} sends all {lag} blocks after the last payment");
            sender.send_all(other);
            empty();
        }
    }

    for read in 1..=2 {
        println!("STEP a block arrives just before mempool read {read}");
        refill();
        a.pay(b, SMALL);
        proxy.play(Trick::MineBeforeMempoolRead(read));
        let id = b.propose(2 * SMALL).unwrap();
        proxy.assert_played();
        a.approve(&id);
        b.send(&id).unwrap();
        empty();
    }

    println!("STEP another member's send of the same payment is already mined");
    refill();
    let id = a.propose(SMALL).unwrap();
    b.approve(&id);
    proxy.play(Trick::AnotherSenderFirst);
    b.send(&id).unwrap();
    proxy.assert_played();
    assert_eq!(a.stage(&id), ProposalStage::Sent);
    empty();

    println!("STEP a cancelled payment goes out and takes the money");
    refill();
    let first = a.propose(SMALL).unwrap();
    b.approve(&first);
    proxy.play(Trick::LoseTheSend);
    assert!(a.send(&first).is_err());
    proxy.assert_played();
    a.cancel(&first).unwrap();
    sync_both();
    let second = b.propose(SMALL).unwrap();
    a.approve(&second);
    proxy.deliver_the_lost_send();
    let refused = b.send(&second).unwrap_err();
    assert_eq!(format!("{:?}", refused.kind), "MoneyUsed");
    assert!(a.cancel(&second).is_err(), "only the proposer can cancel");
    b.cancel(&second).unwrap();
    match b.propose(SMALL) {
        Err(e) => {
            assert_eq!(e.kind, ZafeErrorKind::NotReady);
            assert!(e.message.contains("still settling"), "{}", e.message);
        }
        Ok(id) => panic!("{id} can't spend money that isn't there"),
    }
    mine(30);
    sync_both();
    b.pay(a, SMALL);
    empty();
}
