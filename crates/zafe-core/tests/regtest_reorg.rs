use std::{path::PathBuf, process::Command};

use orchard::keys::Scope;
use rand::{rngs::StdRng, SeedableRng};
use zafe_core::wallet::{
    connect, regtest_network, Client, SyncProgress, VaultWallet, WalletError, WalletKey,
};
use zcash_client_backend::proto::service::ChainSpec;
use zcash_keys::address::UnifiedAddress;

pub mod common;
use common::{params, run_keygen};

const NAME: &str = "zafe-reorg";
const PORT_OFFSET: u16 = 30500;
const LWD_PORT: u16 = 9067 + PORT_OFFSET;
const NOTE_ZAT: u64 = 500_000_000;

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

    fn fund(&self, address: &str, notes: u32) {
        let status = Command::new(Self::script("fund.sh"))
            .args([address, &notes.to_string()])
            .env("ZAFE_REGTEST_NAME", NAME)
            .status()
            .expect("run fund.sh");
        assert!(status.success(), "funding failed");
    }

    fn mine(&self, blocks: u32) {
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
    }
}

impl Drop for Regtest {
    fn drop(&mut self) {
        let _ = Command::new(Self::script("down.sh"))
            .env("ZAFE_REGTEST_NAME", NAME)
            .status();
    }
}

async fn tip(client: &mut Client) -> u32 {
    client
        .get_latest_block(ChainSpec::default())
        .await
        .expect("chain tip")
        .into_inner()
        .height as u32
}

async fn lightwalletd_at(height: u32) -> Client {
    let mut client = connect(&format!("http://127.0.0.1:{LWD_PORT}"))
        .await
        .expect("lightwalletd");
    for _ in 0..240 {
        if tip(&mut client).await >= height {
            return client;
        }
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    }
    panic!("lightwalletd did not reach height {height}");
}

#[tokio::test]
#[ignore = "needs ths; see AGENTS.md Regtest"]
async fn a_wallet_follows_a_chain_that_changed_below_its_checkpoints() {
    let _ = tracing_subscriber::fmt()
        .with_max_level(tracing::Level::INFO)
        .with_test_writer()
        .try_init();
    let network = regtest_network();
    let mut rng = StdRng::seed_from_u64(7);
    let members = run_keygen(params(2, 2), &mut rng);
    let keys = &members[0].1.vault_keys;
    let ufvk = keys.ufvk().unwrap();
    let address = UnifiedAddress::from_receivers(
        Some(keys.fvk().address_at(0u32, Scope::External)),
        None,
        None,
        None,
        None,
    )
    .unwrap()
    .encode(&network);

    let first = Regtest::start();
    first.fund(&address, 1);
    first.mine(130);
    let mut client = lightwalletd_at(140).await;
    let first_tip = tip(&mut client).await;
    let dir = std::env::temp_dir().join(format!("zafe-reorg-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("vault.sqlite");
    let key = WalletKey::random();
    let mut wallet = VaultWallet::create(&path, &key, network, "vault", &ufvk, 2, &mut client)
        .await
        .unwrap();
    wallet.sync(&mut client).await.unwrap();
    assert_eq!(wallet.balance().unwrap().total, NOTE_ZAT);
    drop(client);
    drop(first);

    let second = Regtest::start();
    second.mine(first_tip + 10);
    second.fund(&address, 2);
    let mut client = lightwalletd_at(first_tip + 20).await;
    let second_tip = tip(&mut client).await;

    let progress = SyncProgress::default();
    let synced = wallet
        .sync_reporting(&mut client, Some(second_tip), &progress)
        .await;
    assert!(
        matches!(synced, Err(WalletError::ReorgTooDeep { .. })),
        "a chain that changed below the birthday asks for a rebuild, got {synced:?}"
    );

    let mut wallet = wallet.rebuilt(&mut client).await.unwrap();
    wallet
        .sync_reporting(&mut client, Some(second_tip), &progress)
        .await
        .unwrap();
    assert_eq!(wallet.chain_height().unwrap(), Some(second_tip));
    assert_eq!(wallet.balance().unwrap().total, 2 * NOTE_ZAT);
    let _ = std::fs::remove_dir_all(&dir);
}
