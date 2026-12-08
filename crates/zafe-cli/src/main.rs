use std::{fs, path::PathBuf, time::Duration};

mod interop;
mod link;

use anyhow::{anyhow, bail, Context, Result};
use clap::{Parser, Subcommand};
use rand::rngs::OsRng;
use zafe_core::{
    durable,
    node::{self, Invite, VaultMaterial},
    nonce_store::{FileNonceStore, FilePoolStore, NonceKey},
    relay_client::RelayClient,
    repair::{self, RecoveryRequest, RecoveryStatus},
    session::ProposalId,
    state_dir,
    wallet::{connect, latest_height, PaymentRequest, VaultWallet, WalletKey, ZafeNetwork},
};

const IDENTITY_FILE: &str = "identity.bin";
const INVITE_FILE: &str = "invite.txt";
const VAULT_FILE: &str = "vault.bin";
const VIEW_FILE: &str = "view.bin";
const LINK_CODE_FILE: &str = "link-code.txt";
const LINK_PINNED_FILE: &str = "link-pinned.bin";
const WALLET_DB_FILE: &str = "wallet.sqlite";
const WALLET_KEY_FILE: &str = "wallet.key";
const LOG_DIR: &str = "log";
const REQUESTS_DIR: &str = "requests";
const INTEROP_DIR: &str = "interop";
use zafe_proto::{Identity, IdentitySeeds};
use zcash_protocol::memo::Memo;

#[derive(Parser)]
#[command(
    name = "zafe",
    about = "Headless Zafe multisig member (development only)"
)]
struct Cli {
    #[arg(long, env = "ZAFE_HOME", default_value = "./zafe-home")]
    home: PathBuf,
    #[arg(long, env = "ZAFE_RELAY", default_value = "http://127.0.0.1:8787")]
    relay: String,
    #[arg(long, env = "ZAFE_RELAY_ALIAS")]
    relay_alias: Option<String>,
    #[arg(long, env = "ZAFE_CREATE_TOKEN")]
    create_token: Option<String>,
    #[arg(
        long,
        env = "ZAFE_LIGHTWALLETD",
        default_value = "http://127.0.0.1:9067"
    )]
    lightwalletd: String,
    #[arg(long, env = "ZAFE_NETWORK", default_value = "regtest")]
    network: String,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    Init,
    #[command(subcommand)]
    Vault(VaultCmd),
    Sync,
    Propose {
        #[arg(long, required_unless_present = "uri")]
        to: Option<String>,
        #[arg(long, required_unless_present = "uri")]
        amount: Option<u64>,
        #[arg(long, conflicts_with_all = ["to", "amount", "memo"])]
        uri: Option<String>,
        #[arg(long)]
        memo: Option<String>,
        #[arg(long)]
        auto_send: bool,
    },
    Pool {
        #[arg(long)]
        reset: bool,
    },
    Send {
        proposal: String,
    },
    Backup {
        #[arg(long)]
        passphrase: String,
    },
    RestoreRelay,
    Proposals,
    Name {
        name: String,
    },
    Approve {
        proposal: String,
        #[arg(long)]
        again: bool,
    },
    Reject {
        proposal: String,
    },
    Cancel {
        proposal: String,
    },
    Request {
        proposal: String,
    },
    Respond,
    Finalize {
        proposal: String,
    },
    Move {
        url: Option<String>,
        #[arg(long)]
        create_token: Option<String>,
        #[arg(long)]
        cancel: bool,
        #[arg(long)]
        status: bool,
    },
    Follow {
        link: String,
    },
    #[command(subcommand)]
    Seat(SeatCmd),
    Recover {
        #[arg(long)]
        wait: bool,
        #[arg(long)]
        link: Option<String>,
        #[arg(long)]
        confirm: Vec<String>,
        #[arg(long, default_value_t = 300)]
        timeout_secs: u64,
    },
    #[command(subcommand)]
    Interop(interop::InteropCmd),
    #[command(subcommand)]
    Link(link::LinkCmd),
}

#[derive(Subcommand)]
enum SeatCmd {
    Approve {
        old: String,
        code: String,
        #[arg(long)]
        words: String,
    },
    Words {
        code: String,
        #[arg(long, default_value_t = 60)]
        timeout_secs: u64,
    },
    List,
    Repair {
        #[arg(long, default_value_t = repair::SEAT_MOVE_WAIT.as_secs())]
        wait_secs: u64,
    },
    Keep,
    Stop {
        replacement: u64,
    },
    Retry {
        replacement: u64,
        stalled: String,
        #[arg(long)]
        taker: Option<String>,
    },
    Link,
    Status,
    UseThisDevice,
}

#[derive(Subcommand)]
enum VaultCmd {
    Create {
        #[arg(long)]
        name: String,
        #[arg(long)]
        threshold: u16,
        #[arg(long)]
        members: u16,
    },
    Join {
        invite: String,
    },
    Members {
        #[arg(long)]
        wait: bool,
    },
    Seal,
    Keygen {
        #[arg(long)]
        safety_number: String,
        #[arg(long, default_value_t = 300)]
        timeout_secs: u64,
        #[arg(long)]
        birthday: Option<u32>,
        #[arg(long)]
        expiry_days: Option<u32>,
    },
    Show,
}

struct Home(PathBuf);

impl Home {
    fn path(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }

    fn identity(&self) -> Result<Identity> {
        let bytes = fs::read(self.path(IDENTITY_FILE)).context("no identity; run `zafe init`")?;
        Ok(Identity::from_seeds(IdentitySeeds::from_bytes(&bytes)?))
    }

    fn nonce_key(&self, material: &VaultMaterial) -> Result<NonceKey> {
        let seeds = fs::read(self.path(IDENTITY_FILE)).context("no identity; run `zafe init`")?;
        Ok(NonceKey::derive(&seeds, &material.descriptor.vault_id))
    }

    fn invite(&self) -> Result<Invite> {
        let s = fs::read_to_string(self.path(INVITE_FILE))
            .context("no invite; create or join a vault")?;
        Ok(Invite::decode(&s)?)
    }

    fn material(&self) -> Result<VaultMaterial> {
        let bytes = fs::read(self.path(VAULT_FILE))
            .context("vault not created yet; run `zafe vault keygen`")?;
        Ok(VaultMaterial::from_bytes(&bytes)?)
    }
}

static NETWORK: std::sync::OnceLock<ZafeNetwork> = std::sync::OnceLock::new();

fn network() -> ZafeNetwork {
    NETWORK.get().cloned().expect("network is set at startup")
}

fn parse_proposal(s: &str) -> Result<ProposalId> {
    hex::decode(s)?
        .try_into()
        .map_err(|_| anyhow!("proposal id must be 16 bytes hex"))
}

async fn open_wallet(
    home: &Home,
    material: &VaultMaterial,
    lwd: &str,
) -> Result<VaultWallet<ZafeNetwork>> {
    let mut client = connect(lwd).await?;
    let path = home.path(WALLET_DB_FILE);
    let ufvk = material.vault_keys()?.ufvk()?;
    let key_path = home.path(WALLET_KEY_FILE);
    let key = match fs::read(&key_path) {
        Ok(bytes) => WalletKey::from_slice(&bytes)?,
        Err(_) => {
            let key = WalletKey::random();
            fs::write(&key_path, key.as_bytes())?;
            key
        }
    };
    let mut wallet = if VaultWallet::exists(&path, &key, network()) {
        VaultWallet::open(&path, &key, network())?
    } else {
        let _ = fs::remove_file(&path);
        VaultWallet::create(
            &path,
            &key,
            network(),
            &material.descriptor.name,
            &ufvk,
            material.descriptor.birthday_height,
            &mut client,
        )
        .await?
    };
    wallet.sync(&mut client).await?;
    Ok(wallet)
}

async fn tip(home: &Home, material: &VaultMaterial, lwd: &str) -> Result<u32> {
    open_wallet(home, material, lwd)
        .await?
        .chain_height()?
        .ok_or_else(|| anyhow!("wallet not synced"))
}

fn seat_line(seat: &zafe_core::seat_guard::Seat) -> String {
    match seat {
        zafe_core::seat_guard::Seat::Here => "here".into(),
        zafe_core::seat_guard::Seat::Elsewhere(e) => {
            format!("elsewhere: log entry {} (noticed at {})", e.index, e.at)
        }
        zafe_core::seat_guard::Seat::Unreadable(why) => format!("unchecked: {why}"),
    }
}

#[tokio::main]
async fn main() -> Result<()> {
    let cli = Cli::parse();
    let net = ZafeNetwork::from_name(&cli.network)
        .ok_or_else(|| anyhow::anyhow!("--network must be regtest, test or main"))?;
    let _ = NETWORK.set(net);
    let home = Home(cli.home.clone());
    fs::create_dir_all(&home.0)?;
    zafe_core::log_cache::configure(home.path(LOG_DIR));
    for pair in cli.relay_alias.iter().flat_map(|a| a.split(',')) {
        if let Some((from, to)) = pair.split_once('=') {
            zafe_core::relay_client::set_relay_alias(from, to);
        }
    }
    let relay = RelayClient::new(&cli.relay).with_create_token(cli.create_token.as_deref());
    let relay = match home.material() {
        Ok(m) => followed(&home, &relay, m).await?,
        Err(_) => relay,
    };
    let mut rng = OsRng;

    match cli.command {
        Command::Init => {
            if home.path(IDENTITY_FILE).exists() {
                bail!("identity already exists in {}", home.0.display());
            }
            let id = Identity::generate(&mut rng);
            fs::write(home.path(IDENTITY_FILE), id.seeds().to_bytes())?;
            println!("identity {}", hex::encode(id.public().sig_pk));
        }
        Command::Vault(cmd) => vault(cmd, &home, &relay, &cli.lightwalletd, &mut rng).await?,
        Command::Link(cmd) => Box::pin(link::run(cmd, &home, &relay, &cli.lightwalletd)).await?,
        Command::Interop(cmd) => {
            interop::run(
                cmd,
                &home.path(INTEROP_DIR),
                home.identity().map(|id| id.public().sig_pk),
                &network(),
                &cli.lightwalletd,
            )
            .await?
        }
        Command::Sync => {
            let material = home.material()?;
            let wallet = open_wallet(&home, &material, &cli.lightwalletd).await?;
            let b = wallet.balance()?;
            println!(
                "height {} ironwood_spendable {} ironwood_total {} total {}",
                wallet.chain_height()?.unwrap_or(0),
                b.ironwood_spendable,
                b.ironwood_total,
                b.total
            );
        }
        Command::Propose {
            to,
            amount,
            uri,
            memo,
            auto_send,
        } => {
            let material = home.material()?;
            let mut wallet = open_wallet(&home, &material, &cli.lightwalletd).await?;
            let memo = memo
                .map(|m| Memo::from_bytes(m.as_bytes()).map(|m| m.encode()))
                .transpose()?;
            let payments = match (uri, to, amount) {
                (Some(uri), _, _) => zafe_core::wallet::payments_from_uri(&uri)?,
                (None, Some(address), Some(amount_zat)) => vec![PaymentRequest {
                    address,
                    amount_zat,
                    memo,
                }],
                _ => bail!("give --to and --amount, or --uri"),
            };
            let id = node::propose(
                &relay,
                &home.identity()?,
                &material,
                &mut wallet,
                &mut connect(&cli.lightwalletd).await?,
                &node::SentTxs::in_dir(home.path(state_dir::SENT)),
                &payments,
                auto_send,
                &mut rng,
            )
            .await?;
            println!("proposal {}", hex::encode(id));
        }
        Command::RestoreRelay => {
            let material = home.material()?;
            let token = cli
                .create_token
                .as_deref()
                .or(material.relay.create_token.as_deref());
            let out = node::reseed_relay(
                &relay.clone().with_create_token(token),
                &home.identity()?,
                material.ids(),
                &material.log_key(),
            )
            .await?;
            println!("{out:?}");
        }
        Command::Proposals => {
            let material = home.material()?;
            let me = home.identity()?;
            let (mut chain, mut state) = node::load_state(&relay, &me, &material).await?;
            node::announce_version(&relay, &me, &material, &mut chain, &mut state, &mut rng)
                .await?;
            if let Some(s) = node::move_progress(&relay, &me, &material, &mut rng).await? {
                print_move(&s);
            }
            for p in state.proposals.values() {
                let total: u64 = p.payments.iter().map(|x| x.amount_zat).sum();
                println!(
                    "{} {:?} {} zat to {} payee(s), approvals {}/{}, rejections {}{}",
                    hex::encode(p.id),
                    p.status,
                    total,
                    p.payments.len(),
                    p.approvals.len(),
                    material.descriptor.threshold,
                    p.rejections.len(),
                    p.txid
                        .map(|t| format!(", txid {}", hex_txid(&t)))
                        .unwrap_or_default()
                );
            }
        }
        Command::Approve { proposal, again } => {
            let material = home.material()?;
            let (_, state) = node::load_state(&relay, &home.identity()?, &material).await?;
            let view =
                node::ChainView::of(&open_wallet(&home, &material, &cli.lightwalletd).await?)?
                    .with_mempool(&state, &mut connect(&cli.lightwalletd).await?)
                    .await?;
            let mut store =
                FileNonceStore::new(home.path(state_dir::NONCES), home.nonce_key(&material)?);
            let mut pool =
                FilePoolStore::new(home.path(state_dir::POOL), home.nonce_key(&material)?);
            let (me, id) = (home.identity()?, parse_proposal(&proposal)?);
            let approved = if again {
                node::approve_again(
                    &relay,
                    &me,
                    &material,
                    &network(),
                    &view,
                    id,
                    &mut store,
                    &mut pool,
                    &mut rng,
                )
                .await?
            } else {
                node::approve(
                    &relay,
                    &me,
                    &material,
                    &network(),
                    &view,
                    id,
                    &mut store,
                    &mut pool,
                    &mut rng,
                )
                .await?
            };
            let verified = &approved.verified;
            println!(
                "verified and approved{}: {} payment(s), fee {} zat, change {} zat, {} spend(s) to sign",
                if approved.signed { " and signed" } else { "" },
                verified.payments.len(),
                verified.fee_zat,
                verified.change_total_zat,
                verified.spends_to_sign.len()
            );
            if approved.completed {
                println!("signatures complete: run `zafe send {proposal}` to broadcast");
            }
        }
        Command::Backup { passphrase } => {
            let contents = zafe_core::backup::Contents {
                identity_seeds: home.identity()?.seeds().to_bytes(),
                material: fs::read(home.path(VAULT_FILE))
                    .context("vault not created yet; run `zafe vault keygen`")?,
                invite: fs::read_to_string(home.path(INVITE_FILE))?,
                created_at: std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)?
                    .as_secs(),
                names: Default::default(),
                log: match zafe_core::log_cache::configured() {
                    Some(cache) => cache
                        .read(&home.material()?.descriptor.vault_id)?
                        .iter()
                        .map(|e| e.to_bytes())
                        .collect::<Result<_, _>>()
                        .map_err(|e| anyhow!("log copy: {e:?}"))?,
                    None => Vec::new(),
                },
            };
            let bytes = zafe_core::backup::encrypt(
                &contents,
                &passphrase,
                zafe_core::backup::KdfParams::DEFAULT,
                &mut rng,
            )?;
            zafe_core::backup::decrypt(&bytes, &passphrase)?.validate()?;
            println!("{}", zafe_core::backup::to_text(&bytes));
            let at = contents.created_at;
            node::attest_backup(&relay, &home.identity()?, &home.material()?, at, &mut rng).await?;
            eprintln!("backup attested in the vault log");
        }
        Command::Name { name } => {
            let material = home.material()?;
            node::set_name(&relay, &home.identity()?, &material, &name, &mut rng).await?;
            println!("name set");
        }
        Command::Pool { reset } => {
            let material = home.material()?;
            let mut pool =
                FilePoolStore::new(home.path(state_dir::POOL), home.nonce_key(&material)?);
            let n = node::top_up_pool(
                &relay,
                &home.identity()?,
                &material,
                &mut pool,
                reset,
                None,
                &mut rng,
            )
            .await?;
            let me = home.identity()?;
            let (mut chain, mut state) = node::load_state(&relay, &me, &material).await?;
            node::announce_version(&relay, &me, &material, &mut chain, &mut state, &mut rng)
                .await?;
            println!("published {n} commitment(s)");
        }
        Command::Move {
            url,
            create_token,
            cancel,
            status,
        } => {
            let material = home.material()?;
            let me = home.identity()?;
            if cancel {
                node::cancel_move(&relay, &me, &material, &mut rng).await?;
                println!("move cancelled");
            } else if status {
                match node::move_progress(&relay, &me, &material, &mut rng).await? {
                    Some(s) => print_move(&s),
                    None => match node::move_notice(&relay, &me, &material).await? {
                        Some(n) => println!(
                            "move notice: {} is moving the vault to {}{}\nlink {}",
                            hex::encode(n.mover),
                            n.target.relay,
                            if n.moved { " (switched)" } else { "" },
                            zafe_core::moves::MoveLink::of(&n.target).encode()
                        ),
                        None => println!("no move"),
                    },
                }
            } else {
                let url = url.ok_or_else(|| anyhow!("give the new relay's URL"))?;
                let started = node::move_vault(
                    &relay,
                    &me,
                    &material,
                    &url,
                    create_token.as_deref(),
                    &mut rng,
                )
                .await?;
                println!("{}", started.link);
                eprintln!(
                    "moving to {}; notices left for {} member(s)",
                    started.target.relay,
                    started.notified.len()
                );
            }
        }
        Command::Follow { link } => {
            let material = home.material()?;
            let me = home.identity()?;
            let link = zafe_core::moves::MoveLink::decode(&link)?;
            let s = node::follow_move(&relay, &me, &material, &link, &mut rng).await?;
            print_move(&s);
            followed(&home, &relay, home.material()?).await?;
        }
        Command::Send { proposal } => {
            let material = home.material()?;
            let tip = tip(&home, &material, &cli.lightwalletd).await?;
            let mut client = connect(&cli.lightwalletd).await?;
            let sent = node::send_ready(
                &relay,
                &home.identity()?,
                &material,
                &network(),
                tip,
                parse_proposal(&proposal)?,
                &mut client,
                &mut rng,
            )
            .await?;
            node::SentTxs::in_dir(home.path(state_dir::SENT)).put(&sent);
            println!("broadcast txid {}", hex_txid(&sent.txid));
        }
        Command::Cancel { proposal } => {
            node::cancel(
                &relay,
                &home.identity()?,
                &home.material()?,
                parse_proposal(&proposal)?,
                &mut rng,
            )
            .await?;
            println!("cancelled");
        }
        Command::Reject { proposal } => {
            let material = home.material()?;
            node::reject(
                &relay,
                &home.identity()?,
                &material,
                parse_proposal(&proposal)?,
                &mut FileNonceStore::new(home.path(state_dir::NONCES), home.nonce_key(&material)?),
                &FilePoolStore::new(home.path(state_dir::POOL), home.nonce_key(&material)?),
                &mut rng,
            )
            .await?;
            println!("rejected");
        }
        Command::Request { proposal } => {
            let material = home.material()?;
            let id = parse_proposal(&proposal)?;
            let used_path = home.path(REQUESTS_DIR).join(state_dir::USED_COMMITMENTS);
            let mut used = match fs::read(&used_path) {
                Ok(bytes) => node::decode_used_commitments(&bytes)?,
                Err(_) => Default::default(),
            };
            let me = home.identity()?;
            let (_, state) = node::load_state(&relay, &me, &material).await?;
            let view =
                node::ChainView::of(&open_wallet(&home, &material, &cli.lightwalletd).await?)?
                    .with_mempool(&state, &mut connect(&cli.lightwalletd).await?)
                    .await?;
            let tip = view.tip;
            let mut store =
                FileNonceStore::new(home.path(state_dir::NONCES), home.nonce_key(&material)?);
            let sent = node::request_signatures(
                &relay,
                &me,
                &material,
                &network(),
                &view,
                id,
                &used,
                &node::SilentSigners::at(home.path(REQUESTS_DIR).join(state_dir::SILENT_SIGNERS)),
                &mut store,
                &mut FilePoolStore::new(home.path(state_dir::POOL), home.nonce_key(&material)?),
                &mut rng,
            )
            .await?;
            used.extend(sent.used_commitments);
            fs::create_dir_all(home.path(REQUESTS_DIR))?;
            durable::write(&used_path, &node::encode_used_commitments(&used)?)?;
            durable::write(
                &home.path(&format!("requests/{proposal}.bin")),
                &node::encode_request(&sent.request)?,
            )?;
            if let Some(own) = node::sign_own_shares(
                &relay,
                &home.identity()?,
                &material,
                &network(),
                tip,
                &sent.request,
                &mut store,
            )
            .await?
            {
                durable::write(
                    &home.path(&format!("requests/{proposal}.own")),
                    &node::encode_own_shares(&own)?,
                )?;
            }
            println!(
                "signing requests sent to {} member(s)",
                sent.request.signers.len()
            );
        }
        Command::Seat(cmd) => {
            let me = home.identity()?;
            let material = home.material()?;
            match cmd {
                SeatCmd::Approve { old, code, words } => {
                    let old: [u8; 32] = hex::decode(old.trim())?
                        .try_into()
                        .map_err(|_| anyhow!("old must be a 32-byte hex key"))?;
                    let request = RecoveryRequest::decode(&code)?;
                    let moved = repair::approve_replacement(
                        &relay, &me, &material, old, &request, &words, &mut rng,
                    )
                    .await?;
                    println!(
                        "approved{}",
                        if moved {
                            "; the move is pending (the helpers wait, the owner can keep the seat)"
                        } else {
                            ""
                        }
                    );
                }
                SeatCmd::Words { code, timeout_secs } => {
                    let request = RecoveryRequest::decode(&code)?;
                    let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
                    loop {
                        if let Some(words) =
                            repair::new_phone_words(&relay, &me, &request.identity).await?
                        {
                            println!("safety words: {words}");
                            break;
                        }
                        if std::time::Instant::now() > deadline {
                            bail!("the new device hasn't taken part (is its recovery running?)");
                        }
                        tokio::time::sleep(Duration::from_secs(1)).await;
                    }
                }
                SeatCmd::List => {
                    let (_, state) = node::load_state(&relay, &me, &material).await?;
                    for p in state.pending_replacements.values() {
                        println!(
                            "{} -> {}  code {}  approvals {}/{}",
                            hex::encode(p.old),
                            hex::encode(p.new.sig_pk),
                            RecoveryRequest { identity: p.new }.encode(),
                            p.approvals.len(),
                            state.descriptor.threshold
                        );
                    }
                    for (old, keeps) in &state.seat_keeps {
                        for k in keeps {
                            println!(
                                "{} kept its seat at {} (move {})",
                                hex::encode(old),
                                k.at,
                                k.replacement
                            );
                        }
                    }
                    for r in state.replacements.iter().filter(|r| !r.done) {
                        let helpers: Vec<String> = r.helpers.iter().map(hex::encode).collect();
                        let helped: Vec<String> = r.helped.iter().map(hex::encode).collect();
                        for s in &r.stopped {
                            println!("  {} stopped helping move {}", hex::encode(s), r.index);
                        }
                        println!(
                            "{} {} -> {} (move {}, round {}, attempt {}): helpers {}; helped {}",
                            if r.is_pending() {
                                "pending"
                            } else {
                                "repairing"
                            },
                            hex::encode(r.old),
                            hex::encode(r.new.sig_pk),
                            r.index,
                            r.round.map_or("-".into(), |n| n.to_string()),
                            r.attempt,
                            helpers.join(", "),
                            helped.join(", ")
                        );
                        for (list, asked) in &r.retries {
                            let list: Vec<String> = list.iter().map(hex::encode).collect();
                            println!(
                                "  restart with {} asked by {}/{}",
                                list.join(", "),
                                asked.len(),
                                state.descriptor.threshold
                            );
                        }
                    }
                }
                SeatCmd::Retry {
                    replacement,
                    stalled,
                    taker,
                } => {
                    let key = |hex_key: &str| -> anyhow::Result<[u8; 32]> {
                        hex::decode(hex_key.trim())?
                            .try_into()
                            .map_err(|_| anyhow!("keys are 32 bytes of hex"))
                    };
                    let taker = match taker {
                        Some(t) => key(&t)?,
                        None => me.public().sig_pk,
                    };
                    repair::retry_repair(
                        &relay,
                        &me,
                        &material,
                        replacement,
                        key(&stalled)?,
                        taker,
                        &mut rng,
                    )
                    .await?;
                    println!("asked to restart; it starts once every new helper asked");
                }
                SeatCmd::Status => {
                    let loaded = node::load_vault(&relay, &me, &material).await?;
                    println!("{}", seat_line(&loaded.seat));
                }
                SeatCmd::UseThisDevice => {
                    let key = home.nonce_key(&material)?;
                    let seat = node::use_this_device(
                        &relay,
                        &me,
                        &material,
                        &mut FileNonceStore::new(home.path(state_dir::NONCES), key.clone()),
                        &mut FilePoolStore::new(home.path(state_dir::POOL), key),
                    )
                    .await?;
                    println!("{}", seat_line(&seat));
                }
                SeatCmd::Link => {
                    println!(
                        "{}",
                        repair::SeatLink::for_vault(&material, &cli.relay).encode()
                    );
                }
                SeatCmd::Stop { replacement } => {
                    repair::stop_helping(&relay, &me, &material, replacement, &mut rng).await?;
                    println!("stopped helping move {replacement}");
                }
                SeatCmd::Keep => {
                    let voided = repair::keep_seat(&relay, &me, &material, &mut rng).await?;
                    println!(
                        "{}",
                        if voided {
                            "kept: the pending move of this seat is void"
                        } else {
                            "no pending move of this seat"
                        }
                    );
                }
                SeatCmd::Repair { wait_secs } => {
                    let (chain, state) = node::load_state(&relay, &me, &material).await?;
                    let report = repair::help_repairs(
                        &relay,
                        &me,
                        &material,
                        &chain,
                        &state,
                        &home.path(state_dir::REPAIR),
                        Duration::from_secs(wait_secs),
                        &mut rng,
                    )
                    .await?;
                    if let Some(updated) = repair::current_material(&material, &state) {
                        fs::write(home.path(VAULT_FILE), updated.to_bytes()?)?;
                    }
                    println!("{report:?}");
                }
            }
        }
        Command::Recover {
            wait,
            link,
            confirm,
            timeout_secs,
        } => {
            let link = link.as_deref().map(repair::SeatLink::decode).transpose()?;
            let confirmed = confirm
                .iter()
                .map(|k| {
                    hex::decode(k.trim())?
                        .try_into()
                        .map_err(|_| anyhow!("--confirm takes a 32-byte hex key"))
                })
                .collect::<anyhow::Result<Vec<[u8; 32]>>>()?;
            let relay = match &link {
                Some(l) => RelayClient::new(&l.relay_url),
                None => relay.clone(),
            };
            let label = link.as_ref().map(|l| l.label);
            if home.path(VAULT_FILE).exists() {
                bail!("this home already holds a vault");
            }
            if !home.path(IDENTITY_FILE).exists() {
                let id = Identity::generate(&mut rng);
                fs::write(home.path(IDENTITY_FILE), id.seeds().to_bytes())?;
            }
            let me = home.identity()?;
            let request = RecoveryRequest {
                identity: *me.public(),
            };
            println!("{}", request.encode());
            let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
            let mut shown = std::collections::BTreeSet::new();
            let mut warned = std::collections::BTreeSet::new();
            loop {
                if let Ok(checks) =
                    repair::recovery_checks(&relay, &me, &home.path(state_dir::RECOVERY)).await
                {
                    for c in checks {
                        if c.update_needed {
                            if !warned.insert(c.cosigner) {
                                continue;
                            }
                            eprintln!(
                                "co-signer {} must update Zafe before it can check words",
                                hex::encode(c.cosigner)
                            );
                        } else if shown.insert(c.cosigner) {
                            eprintln!("safety words with {}: {}", hex::encode(c.cosigner), c.words);
                        }
                    }
                }
                match repair::try_recover(&relay, &me, label, &confirmed).await? {
                    RecoveryStatus::Done { material, invite } => {
                        fs::write(home.path(VAULT_FILE), material.to_bytes()?)?;
                        fs::write(home.path(INVITE_FILE), invite.encode())?;
                        repair::mark_repair_done(&relay, &me, &material, &mut rng).await?;
                        println!("recovered {}", material.descriptor.name);
                        break;
                    }
                    status if !wait || std::time::Instant::now() > deadline => {
                        eprintln!("{status:?}");
                        if wait {
                            bail!("timed out");
                        }
                        break;
                    }
                    _ => tokio::time::sleep(Duration::from_secs(2)).await,
                }
            }
        }
        Command::Respond => {
            let material = home.material()?;
            let me = home.identity()?;
            let view =
                node::ChainView::of(&open_wallet(&home, &material, &cli.lightwalletd).await?)?;
            let mut store =
                FileNonceStore::new(home.path(state_dir::NONCES), home.nonce_key(&material)?);
            let report = node::respond(
                &relay,
                &me,
                &material,
                &network(),
                view.tip,
                &mut store,
                &mut rng,
            )
            .await?;
            for (proposal, reason) in &report.skipped {
                eprintln!("skipped request for {}: {reason}", hex::encode(proposal));
            }
            println!("answered {} signing request(s)", report.answered.len());
            let refreshed = node::refresh_dead_rounds(
                &relay,
                &me,
                &material,
                &network(),
                &view,
                &mut store,
                &mut FilePoolStore::new(home.path(state_dir::POOL), home.nonce_key(&material)?),
                &mut rng,
            )
            .await?;
            if !refreshed.is_empty() {
                println!("approved {} payment(s) again", refreshed.len());
            }
        }
        Command::Finalize { proposal } => {
            let material = home.material()?;
            let request = node::decode_request(
                &fs::read(home.path(&format!("requests/{proposal}.bin")))
                    .context("run `zafe request` first")?,
            )?;
            let own: Option<Vec<Vec<u8>>> =
                fs::read(home.path(&format!("requests/{proposal}.own")))
                    .ok()
                    .map(|b| node::decode_own_shares(&b))
                    .transpose()?;
            let mut client = connect(&cli.lightwalletd).await?;
            let me = home.identity()?;
            let silent =
                node::SilentSigners::at(home.path(REQUESTS_DIR).join(state_dir::SILENT_SIGNERS));
            let signers: Vec<_> = request.signers.iter().copied().collect();
            let sent = match node::finalize(
                &relay,
                &me,
                &material,
                &request,
                own.as_deref(),
                &mut client,
                Duration::from_secs(120),
                |p| eprintln!("shares {}/{}", p.received, p.needed),
                &mut rng,
            )
            .await
            {
                Ok(sent) => {
                    silent.update(&[], &signers);
                    sent
                }
                Err(e) => {
                    if let node::NodeError::InvalidShares(culprits) = &e {
                        silent.update(culprits, &[]);
                        let _ = fs::remove_file(home.path(&format!("requests/{proposal}.bin")));
                        let _ = fs::remove_file(home.path(&format!("requests/{proposal}.own")));
                    }
                    if matches!(e, node::NodeError::Timeout(_)) {
                        if let Ok(quiet) =
                            node::unanswered_signers(&relay, &me, &material, &request).await
                        {
                            let answered: Vec<_> = signers
                                .iter()
                                .filter(|s| !quiet.contains(s))
                                .copied()
                                .collect();
                            silent.update(&quiet, &answered);
                        }
                    }
                    return Err(e.into());
                }
            };
            node::SentTxs::in_dir(home.path(state_dir::SENT)).put(&sent);
            println!("broadcast txid {}", hex_txid(&sent.txid));
        }
    }
    Ok(())
}

async fn vault(
    cmd: VaultCmd,
    home: &Home,
    relay: &RelayClient,
    lwd: &str,
    rng: &mut OsRng,
) -> Result<()> {
    match cmd {
        VaultCmd::Create {
            name,
            threshold,
            members,
        } => {
            let invite =
                node::create_vault(relay, &home.identity()?, &name, threshold, members, rng)
                    .await?;
            fs::write(home.path(INVITE_FILE), invite.encode())?;
            println!("{}", invite.encode());
        }
        VaultCmd::Join { invite } => {
            let parsed = Invite::decode(&invite)?;
            node::join_vault(relay, &home.identity()?, &parsed).await?;
            fs::write(home.path(INVITE_FILE), parsed.encode())?;
            println!("joined vault {}", parsed.name);
        }
        VaultCmd::Members { .. } if home.path(VAULT_FILE).exists() => {
            let material = home.material()?;
            let (_, state) = node::load_state(relay, &home.identity()?, &material).await?;
            for member in &state.descriptor.members {
                println!("member {}", hex::encode(member.identity.sig_pk));
            }
        }
        VaultCmd::Members { wait } => {
            let (me, invite) = (home.identity()?, home.invite()?);
            let key = NonceKey::derive(&fs::read(home.path(IDENTITY_FILE))?, &invite.vault_id);
            let m = node::membership(relay, &me, &invite, &home.0, &key).await?;
            for member in &m.members {
                println!("member {}", hex::encode(member.sig_pk));
            }
            println!("sealed {}", m.sealed);
            let words = match (m.safety_words, wait) {
                (Some(words), _) => Some(words),
                (None, true) => Some(
                    node::wait_for_safety_words(
                        relay,
                        &me,
                        &invite,
                        &home.0,
                        &key,
                        Duration::from_secs(300),
                    )
                    .await?,
                ),
                (None, false) => {
                    for pk in &m.waiting_for {
                        println!("waiting for {}", hex::encode(pk));
                    }
                    None
                }
            };
            if let Some(words) = words {
                println!("safety words: {words}");
            }
        }
        VaultCmd::Seal => {
            node::seal(relay, &home.identity()?, &home.invite()?).await?;
            println!("membership sealed");
        }
        VaultCmd::Keygen {
            safety_number,
            timeout_secs,
            birthday,
            expiry_days,
        } => {
            let invite = home.invite()?;
            let me = home.identity()?;
            let birthday = match (me.public().sig_pk == invite.creator, birthday) {
                (true, Some(height)) => Some(height.max(2)),
                (true, None) => Some((latest_height(&mut connect(lwd).await?).await? + 1).max(2)),
                (false, _) => None,
            };
            let material = node::run_keygen(
                relay,
                &me,
                &invite,
                &safety_number,
                &network(),
                network().name(),
                node::KeygenOptions {
                    creator_birthday_height: birthday,
                    creator_expiry_blocks: expiry_days.map(|d| d * 1152),
                    max_birthday: None,
                },
                home.0.clone(),
                NonceKey::derive(
                    &fs::read(home.path(IDENTITY_FILE)).context("no identity; run `zafe init`")?,
                    &invite.vault_id,
                ),
                rng,
                Duration::from_secs(timeout_secs),
            )
            .await?;
            fs::write(home.path(VAULT_FILE), material.to_bytes()?)?;
            println!("vault created: {}", material.descriptor.address);
            let mut pool =
                FilePoolStore::new(home.path(state_dir::POOL), home.nonce_key(&material)?);
            let n = node::top_up_pool(relay, &me, &material, &mut pool, false, None, rng).await?;
            let (mut chain, mut state) = node::load_state(relay, &me, &material).await?;
            node::announce_version(relay, &me, &material, &mut chain, &mut state, rng).await?;
            println!("published {n} commitment(s)");
        }
        VaultCmd::Show => {
            let m = home.material()?;
            println!("name {}", m.descriptor.name);
            println!(
                "threshold {} of {}",
                m.descriptor.threshold,
                m.descriptor.members.len()
            );
            println!("address {}", m.descriptor.address);
            println!("ufvk {}", m.descriptor.ufvk);
            println!("birthday {}", m.descriptor.birthday_height);
            println!("vault id {}", hex::encode(m.descriptor.vault_id));
            println!("relay label {}", hex::encode(m.label()));
            println!("relay {}", m.relay.url.as_deref().unwrap_or("(default)"));
        }
    }
    Ok(())
}

fn client_for(base: &RelayClient, material: &VaultMaterial) -> RelayClient {
    match &material.relay.url {
        Some(url) if url.trim_end_matches('/') != base.base_url() => base
            .at(url)
            .with_create_token(material.relay.create_token.as_deref()),
        _ => base.clone(),
    }
}

async fn followed(home: &Home, base: &RelayClient, material: VaultMaterial) -> Result<RelayClient> {
    let Some(relay) = node::followed_relay(&material) else {
        return Ok(client_for(base, &material));
    };
    let old = client_for(base, &material);
    let mut next = material.clone();
    next.relay = relay;
    let new = client_for(base, &next);
    let switched = node::move_state(&old, &material).is_some_and(|ms| ms.switched);
    let told = match switched {
        true => {
            zafe_core::link::phone::notify_readers_moved(
                &old,
                &new,
                &home.identity()?,
                &material,
                &next,
            )
            .await
        }
        false => Ok(0),
    };
    match told {
        Ok(0) => {}
        Ok(n) => eprintln!("told {n} linked computer(s) about the new server"),
        Err(e) => eprintln!("linked computers weren't told about the new server: {e}"),
    }
    fs::write(home.path(VAULT_FILE), next.to_bytes()?)?;
    Ok(new)
}

fn print_move(s: &node::MoveStatus) {
    let state = if s.switched {
        "switched"
    } else if s.moved_elsewhere {
        "moved (follow to continue)"
    } else if s.cancelled {
        "cancelled"
    } else if s.expired {
        "expired"
    } else {
        "moving"
    };
    println!(
        "move to {}: {state}, {} of {} moved, switches at {}",
        s.target.relay,
        s.arrived.len(),
        s.members,
        s.needed
    );
}

fn hex_txid(txid: &[u8; 32]) -> String {
    let mut display = *txid;
    display.reverse();
    hex::encode(display)
}
