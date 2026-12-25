use std::{fs, path::PathBuf, time::Duration};

mod link;
mod members;
mod pay;

use anyhow::{anyhow, bail, Context, Result};
use clap::{Parser, Subcommand};
use rand::rngs::OsRng;
use zafe_core::{
    file_key::FileKey,
    node::{self, Invite, VaultMaterial},
    relay_client::RelayClient,
};
use zafe_proto::{Identity, IdentitySeeds};

const IDENTITY_FILE: &str = "identity.bin";
const INVITE_FILE: &str = "invite.txt";
const VAULT_FILE: &str = "vault.bin";
const JOIN_FILE: &str = "join.txt";
const VIEW_FILE: &str = "view.bin";
const LINK_CODE_FILE: &str = "link-code.txt";
const LINK_PINNED_FILE: &str = "link-pinned.bin";
const LOG_DIR: &str = "log";
const STATE_DIR: &str = "state";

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
    #[arg(long, env = "ZAFE_SERVER", default_value = "http://127.0.0.1:9067")]
    server: String,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    Init,
    #[command(subcommand)]
    Vault(VaultCmd),
    Backup {
        #[arg(long)]
        passphrase: String,
    },
    Restore {
        #[arg(long)]
        passphrase: String,
        backup: String,
    },
    RestoreRelay,
    Name {
        name: String,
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
    Link(link::LinkCmd),
    #[command(subcommand)]
    Members(members::MembersCmd),
    #[command(flatten)]
    Pay(pay::PayCmd),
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
        #[arg(long, default_value = "regtest")]
        network: String,
        #[command(flatten)]
        policy: pay::PolicyArgs,
    },
    Join {
        invite: String,
    },
    Members {
        #[arg(long)]
        wait: bool,
    },
    Seal,
    Finish {
        #[arg(long)]
        words: String,
        #[arg(long, default_value_t = 300)]
        wait: u64,
    },
    Cancel,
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

    fn invite(&self) -> Result<Invite> {
        let s = fs::read_to_string(self.path(INVITE_FILE))
            .context("no invite; create or join a vault")?;
        Ok(Invite::decode(&s)?)
    }

    fn material(&self) -> Result<VaultMaterial> {
        let bytes = fs::read(self.path(VAULT_FILE)).context("this home holds no vault")?;
        Ok(VaultMaterial::from_bytes(&bytes)?)
    }
}

#[tokio::main]
async fn main() -> Result<()> {
    let cli = Cli::parse();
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
        Command::Vault(cmd) => Box::pin(vault(cmd, &home, &relay, &cli.server, &mut rng)).await?,
        Command::Pay(cmd) => {
            Box::pin(pay::run(cmd, &home, &relay, &cli.server, &mut rng)).await?;
        }
        Command::Restore { passphrase, backup } => pay::restore(&home, &backup, &passphrase)?,
        Command::Link(cmd) => Box::pin(link::run(cmd, &home, &relay, &cli.server)).await?,
        Command::Members(cmd) => {
            Box::pin(members::run(cmd, &home, &relay, &cli.server, &mut rng)).await?;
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
        Command::Name { name } => {
            let material = home.material()?;
            node::set_name(&relay, &home.identity()?, &material, &name, &mut rng).await?;
            println!("name set");
        }
        Command::Backup { passphrase } => {
            let contents = zafe_core::backup::Contents {
                identity_seeds: home.identity()?.seeds().to_bytes(),
                material: fs::read(home.path(VAULT_FILE)).context("this home holds no vault")?,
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
    }
    Ok(())
}

async fn vault(
    cmd: VaultCmd,
    home: &Home,
    relay: &RelayClient,
    server: &str,
    rng: &mut OsRng,
) -> Result<()> {
    match cmd {
        VaultCmd::Create {
            name,
            threshold,
            members,
            network,
            policy,
        } => {
            let size = (name.as_str(), threshold, members);
            let invite = pay::create(home, relay, server, &network, policy, size, rng).await?;
            fs::write(home.path(INVITE_FILE), invite.encode())?;
            println!("{}", invite.encode());
        }
        VaultCmd::Join { invite } => {
            let parsed = Invite::decode(&invite)?;
            pay::check_invite(&parsed, server).await?;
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
            let key = FileKey::derive(&fs::read(home.path(IDENTITY_FILE))?, &invite.vault_id);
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
        VaultCmd::Finish { words, wait } => {
            pay::finish_setup(home, relay, &words, Duration::from_secs(wait), rng).await?;
        }
        VaultCmd::Cancel => {
            let ended = node::cancel_setup(relay, &home.identity()?, &home.invite()?).await?;
            println!(
                "{}",
                if ended {
                    "setup cancelled"
                } else {
                    "no open setup"
                }
            );
        }
        VaultCmd::Show => {
            let m = home.material()?;
            println!("name {}", m.descriptor.name);
            println!(
                "threshold {} of {}",
                m.descriptor.threshold,
                m.descriptor.members.len()
            );
            println!("birthday {}", m.descriptor.birthday_height);
            println!("vault id {}", hex::encode(m.descriptor.vault_id));
            println!("relay label {}", hex::encode(m.label()));
            println!("relay {}", m.relay.url);
        }
    }
    Ok(())
}

fn client_for(base: &RelayClient, material: &VaultMaterial) -> RelayClient {
    let url = &material.relay.url;
    if url.trim_end_matches('/') == base.base_url() {
        return base.clone();
    }
    base.at(url)
        .with_create_token(material.relay.create_token.as_deref())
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
                &home.0,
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
