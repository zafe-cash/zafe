use std::{net::SocketAddr, sync::Arc};

use rand::{rngs::StdRng, SeedableRng};
use tokio::{
    net::{TcpListener, TcpStream},
    sync::mpsc,
};
use tokio_rustls::{
    rustls::{
        self,
        pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer},
    },
    server::TlsStream,
    TlsAcceptor,
};
use zafe_core::{lightwalletd, relay_client::RelayClient};
use zafe_proto::Identity;

struct TlsListener {
    tcp: TcpListener,
    acceptor: TlsAcceptor,
    handshakes: mpsc::UnboundedSender<Result<(), String>>,
}

impl axum::serve::Listener for TlsListener {
    type Io = TlsStream<TcpStream>;
    type Addr = SocketAddr;

    async fn accept(&mut self) -> (Self::Io, Self::Addr) {
        loop {
            let Ok((tcp, addr)) = self.tcp.accept().await else {
                continue;
            };
            match self.acceptor.accept(tcp).await {
                Ok(stream) => {
                    let _ = self.handshakes.send(Ok(()));
                    return (stream, addr);
                }
                Err(e) => {
                    let _ = self.handshakes.send(Err(e.to_string()));
                }
            }
        }
    }

    fn local_addr(&self) -> std::io::Result<Self::Addr> {
        self.tcp.local_addr()
    }
}

struct Server {
    port: u16,
    cert: CertificateDer<'static>,
    handshakes: mpsc::UnboundedReceiver<Result<(), String>>,
}

async fn start_tls_relay() -> Server {
    let certified = rcgen::generate_simple_self_signed(vec!["localhost".to_owned()]).unwrap();
    let cert = certified.cert.der().clone();
    let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(certified.key_pair.serialize_der()));
    let config = rustls::ServerConfig::builder_with_provider(Arc::new(
        rustls::crypto::ring::default_provider(),
    ))
    .with_safe_default_protocol_versions()
    .unwrap()
    .with_no_client_auth()
    .with_single_cert(vec![cert.clone()], key)
    .unwrap();

    let tcp = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = tcp.local_addr().unwrap().port();
    let (tx, handshakes) = mpsc::unbounded_channel();
    let listener = TlsListener {
        tcp,
        acceptor: TlsAcceptor::from(Arc::new(config)),
        handshakes: tx,
    };
    tokio::spawn(async move {
        axum::serve(listener, zafe_relay::Relay::new().router())
            .await
            .unwrap();
    });
    Server {
        port,
        cert,
        handshakes,
    }
}

async fn create(relay: &RelayClient) -> Result<(), zafe_core::relay_client::RelayClientError> {
    let mut rng = StdRng::seed_from_u64(7);
    let who = Identity::generate(&mut rng);
    relay.create_mailbox(&who, [1; 16], &[2; 32], 3).await
}

#[tokio::test]
async fn relay_client_speaks_https_to_a_trusted_certificate() {
    let mut server = start_tls_relay().await;
    let relay =
        RelayClient::with_extra_root(format!("https://localhost:{}", server.port), &server.cert)
            .unwrap();
    create(&relay).await.expect("request over TLS");
    assert_eq!(server.handshakes.recv().await, Some(Ok(())));
}

#[tokio::test]
async fn relay_client_rejects_an_untrusted_certificate() {
    let mut server = start_tls_relay().await;
    let relay = RelayClient::new(format!("https://localhost:{}", server.port));
    let err = create(&relay)
        .await
        .expect_err("self-signed must be refused");
    assert!(
        err.to_string().to_lowercase().contains("certificate"),
        "{err}"
    );
    assert!(
        matches!(
            err,
            zafe_core::relay_client::RelayClientError::Transport {
                failure: zafe_core::net::NetFailure::Tls,
                ..
            }
        ),
        "{err:?}"
    );
    assert!(matches!(server.handshakes.recv().await, Some(Err(_))));
}

#[tokio::test]
async fn relay_client_checks_the_hostname() {
    let mut server = start_tls_relay().await;
    let relay =
        RelayClient::with_extra_root(format!("https://127.0.0.1:{}", server.port), &server.cert)
            .unwrap();
    let err = create(&relay)
        .await
        .expect_err("wrong name must be refused");
    assert!(
        err.to_string().to_lowercase().contains("certificate"),
        "{err}"
    );
    assert!(
        matches!(
            err,
            zafe_core::relay_client::RelayClientError::Transport {
                failure: zafe_core::net::NetFailure::Tls,
                ..
            }
        ),
        "{err:?}"
    );
    assert!(matches!(server.handshakes.recv().await, Some(Err(_))));
}

#[tokio::test]
async fn lightwalletd_client_uses_tls_for_https() {
    let mut server = start_tls_relay().await;
    let err = lightwalletd::connect(&format!("https://localhost:{}", server.port))
        .await
        .expect_err("self-signed must be refused");
    assert!(
        err.to_string().to_lowercase().contains("certificate"),
        "{err}"
    );
    assert!(
        matches!(
            err,
            lightwalletd::ServerError::Remote {
                failure: zafe_core::net::NetFailure::Tls,
                ..
            }
        ),
        "{err:?}"
    );
    assert!(matches!(server.handshakes.recv().await, Some(Err(_))));
}

#[tokio::test]
#[ignore = "needs internet"]
async fn public_testnet_lightwalletd_over_tls() {
    let endpoint = std::env::var("ZAFE_TESTNET_LIGHTWALLETD")
        .unwrap_or_else(|_| "https://testnet.zec.rocks:443".into());
    let mut client = lightwalletd::connect(&endpoint).await.expect("connect");
    let height = lightwalletd::latest_height(&mut client).await.expect("tip");
    assert!(height > 3_000_000, "testnet tip {height}");
}

#[tokio::test]
#[ignore = "needs internet"]
async fn two_operators_agree_on_a_mined_transaction() {
    use zafe_bonsai::TxId;
    use zcash_client_backend::proto::service::BlockId;

    let mut first = lightwalletd::connect("https://zec.rocks:443")
        .await
        .unwrap();
    let mut second = lightwalletd::connect("https://rpc.fastz.cash:443")
        .await
        .unwrap();
    let tip = lightwalletd::latest_height(&mut first).await.unwrap();
    let mut found = None;
    for height in (tip - 60..tip - 40).rev() {
        let block = first
            .get_block(BlockId {
                height: u64::from(height),
                hash: Vec::new(),
            })
            .await
            .unwrap()
            .into_inner();
        if let Some(transaction) = block.vtx.first() {
            let id: [u8; 32] = transaction.txid.clone().try_into().unwrap();
            found = Some((TxId::from_bytes(id), height));
            break;
        }
    }
    let (id, height) = found.expect("a transaction in twenty blocks");
    let unknown = TxId::from_bytes([7; 32]);
    for server in [&mut first, &mut second] {
        assert_eq!(
            lightwalletd::mined_at(server, &id).await.unwrap(),
            Some(height)
        );
        assert_eq!(
            lightwalletd::mined_at(server, &unknown).await.unwrap(),
            None
        );
    }
}

#[tokio::test]
#[ignore = "needs internet"]
async fn two_operators_list_the_coins_of_an_address_like_ours() {
    use zafe_bonsai::{keys::MemberSeed, vault::Vault};
    use zcash_client_backend::proto::service::GetAddressUtxosArg;
    use zcash_protocol::consensus::NetworkType;

    let keys = [201, 202].map(|number| {
        MemberSeed::new([number; 64])
            .member_key(NetworkType::Main, 0)
            .unwrap()
    });
    let address = Vault::new(NetworkType::Main, 0, 2, keys.to_vec())
        .unwrap()
        .address();
    for server in ["https://zec.rocks:443", "https://rpc.fastz.cash:443"] {
        let mut client = lightwalletd::connect(server).await.unwrap();
        let asked = GetAddressUtxosArg {
            addresses: vec![address.clone()],
            start_height: 0,
            max_entries: 0,
        };
        let coins = client.get_address_utxos(asked).await;
        let coins = coins.unwrap_or_else(|status| panic!("{server}: {status}"));
        assert_eq!(coins.into_inner().address_utxos, [], "{server}");
    }
}
