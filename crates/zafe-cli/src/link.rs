use std::{fs, time::Duration};

use anyhow::{anyhow, bail, Context, Result};
use clap::Subcommand;
use rand::rngs::OsRng;
use zafe_core::{
    link::{
        computer::{self, PendingLink, Pinned},
        phone, LinkCode,
    },
    node,
    relay_client::RelayClient,
    sas,
    view::ViewMaterial,
    wallet::{connect, payment_uri, PaymentRequest, VaultWallet, WalletKey},
};
use zafe_proto::IdentitySeeds;
use zcash_protocol::memo::Memo;

use super::{
    network, Home, IDENTITY_FILE, LINK_CODE_FILE, LINK_PINNED_FILE, VIEW_FILE, WALLET_DB_FILE,
    WALLET_KEY_FILE,
};

#[derive(Subcommand)]
pub enum LinkCmd {
    Show {
        #[arg(long, default_value_t = 120)]
        timeout_secs: u64,
    },
    Accept {
        #[arg(long)]
        words: String,
        #[arg(long, default_value_t = 300)]
        timeout_secs: u64,
    },
    Grant {
        code: String,
    },
    Confirm {
        code: String,
        #[arg(long)]
        words: String,
        #[arg(long, default_value_t = 120)]
        timeout_secs: u64,
    },
    List,
    Revoke {
        reader: String,
    },
    View,
    Sync,
    Unlink,
    Draft {
        #[arg(long)]
        to: String,
        #[arg(long)]
        amount: u64,
        #[arg(long)]
        memo: Option<String>,
    },
}

fn now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

impl Home {
    fn view(&self) -> Result<ViewMaterial> {
        let bytes = fs::read(self.path(VIEW_FILE)).context("not linked; run `zafe link show`")?;
        Ok(ViewMaterial::from_bytes(&bytes)?)
    }
}

fn view_relay(relay: &RelayClient, view: &ViewMaterial) -> RelayClient {
    match view.relay.url.trim_end_matches('/') == relay.base_url() {
        true => relay.clone(),
        false => relay.at(&view.relay.url),
    }
}

pub async fn run(cmd: LinkCmd, home: &Home, relay: &RelayClient, lightwalletd: &str) -> Result<()> {
    match cmd {
        LinkCmd::Show { timeout_secs } => Box::pin(show(home, relay, timeout_secs)).await?,
        LinkCmd::Accept {
            words,
            timeout_secs,
        } => Box::pin(accept(home, relay, &words, timeout_secs)).await?,
        LinkCmd::Grant { code } => {
            let code = LinkCode::decode(&code)?;
            let words =
                phone::grant(relay, &home.identity()?, &home.material()?, &code, now()).await?;
            println!("words: {words}");
        }
        LinkCmd::Confirm {
            code,
            words,
            timeout_secs,
        } => {
            let code = LinkCode::decode(&code)?;
            let (me, material) = (home.identity()?, home.material()?);
            if sas::normalize(&words) != phone::words_for(&me, &material, &code) {
                phone::refuse(relay, &me, &material, &code).await?;
                bail!("the words differ: the computer is not linked");
            }
            let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
            while !Box::pin(phone::send_material(relay, &me, &material, &code)).await? {
                if std::time::Instant::now() > deadline {
                    bail!("the computer hasn't answered (is `zafe link show` running?)");
                }
                tokio::time::sleep(Duration::from_secs(1)).await;
            }
            println!("sent the view material");
        }
        LinkCmd::List => {
            for r in phone::linked(relay, &home.identity()?, &home.material()?).await? {
                println!(
                    "{} granted day {} seen day {}{}",
                    hex::encode(r.reader.sig_pk),
                    r.granted_day,
                    r.last_seen_day,
                    if r.revoked { " (unlinked)" } else { "" }
                );
            }
        }
        LinkCmd::Revoke { reader } => {
            let reader: [u8; 32] = hex::decode(reader.trim())?
                .try_into()
                .map_err(|_| anyhow!("the reader is a 32-byte hex key"))?;
            phone::unlink(relay, &home.identity()?, &home.material()?, &reader).await?;
            println!("unlinked {}", hex::encode(reader));
        }
        LinkCmd::View => {
            let view = home.view()?;
            let relay = view_relay(relay, &view);
            let (chain, state) =
                Box::pin(computer::load_view(&relay, &home.identity()?, &view)).await?;
            println!("vault {}", view.descriptor.name);
            println!("address {}", node::ufvk_address(&view.descriptor)?);
            println!("log {}", chain.len());
            for p in state.proposals.values() {
                let total: u64 = p.payments.iter().map(|x| x.amount_zat).sum();
                println!(
                    "{} {:?} {} zat to {} payee(s), approvals {}/{}",
                    hex::encode(p.id),
                    p.status,
                    total,
                    p.payments.len(),
                    p.approvals.len(),
                    view.descriptor.threshold
                );
            }
        }
        LinkCmd::Sync => {
            let view = home.view()?;
            let wallet = Box::pin(open_view_wallet(home, &view, lightwalletd)).await?;
            let b = wallet.balance()?;
            println!(
                "height {} ironwood_spendable {} ironwood_total {} total {} view_only {}",
                wallet.chain_height()?.unwrap_or(0),
                b.ironwood_spendable,
                b.ironwood_total,
                b.total,
                wallet.view_only()?
            );
        }
        LinkCmd::Unlink => {
            let view = home.view()?;
            computer::unlink(&view_relay(relay, &view), &home.identity()?, &view).await?;
            println!("unlinked");
        }
        LinkCmd::Draft { to, amount, memo } => {
            let memo = memo
                .map(|m| Memo::from_bytes(m.as_bytes()).map(|m| m.encode()))
                .transpose()?;
            let payment = PaymentRequest {
                address: to,
                amount_zat: amount,
                memo,
            };
            println!("{}", payment_uri(&[payment])?);
        }
    }
    Ok(())
}

fn pending(home: &Home) -> Result<PendingLink> {
    let code = LinkCode::decode(
        &fs::read_to_string(home.path(LINK_CODE_FILE)).context("run `zafe link show` first")?,
    )?;
    let seeds = IdentitySeeds::from_bytes(&fs::read(home.path(IDENTITY_FILE))?)?;
    Ok(PendingLink::from_parts(
        seeds,
        code.secret,
        &code.server,
        code.expires,
    )?)
}

async fn show(home: &Home, relay: &RelayClient, timeout_secs: u64) -> Result<()> {
    if home.path(VIEW_FILE).exists() {
        bail!("this home is already linked to a vault");
    }
    let pending = PendingLink::new(relay.base_url(), now(), &mut OsRng)?;
    fs::write(
        home.path(IDENTITY_FILE),
        pending.identity().seeds().to_bytes(),
    )?;
    fs::write(home.path(LINK_CODE_FILE), pending.code().encode())?;
    println!("link code: {}", pending.code().encode());
    let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
    let pinned = loop {
        if let Some(p) = computer::await_hello(relay, &pending, now()).await? {
            break p;
        }
        if std::time::Instant::now() > deadline {
            bail!("no phone answered the code");
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    };
    fs::write(home.path(LINK_PINNED_FILE), postcard::to_allocvec(&pinned)?)?;
    println!("words: {}", pinned.words);
    Ok(())
}

async fn accept(home: &Home, relay: &RelayClient, words: &str, timeout_secs: u64) -> Result<()> {
    let pending = pending(home)?;
    let pinned: Pinned = postcard::from_bytes(
        &fs::read(home.path(LINK_PINNED_FILE)).context("no phone answered the code yet")?,
    )?;
    let forget = || {
        let _ = fs::remove_file(home.path(LINK_CODE_FILE));
        let _ = fs::remove_file(home.path(LINK_PINNED_FILE));
    };
    if sas::normalize(words) != pinned.words {
        forget();
        bail!("the words differ: show a new code");
    }
    let confirmed = pinned.words_match();
    let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
    let view = loop {
        match Box::pin(computer::await_material(relay, &pending, &confirmed)).await {
            Ok(Some(v)) => break v,
            Ok(None) => {}
            Err(e) => {
                forget();
                return Err(e.into());
            }
        }
        if std::time::Instant::now() > deadline {
            bail!("no view material from the phone");
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    };
    fs::write(home.path(VIEW_FILE), view.to_bytes()?)?;
    forget();
    println!("linked {}", view.descriptor.name);
    Ok(())
}

async fn open_view_wallet(
    home: &Home,
    view: &ViewMaterial,
    lwd: &str,
) -> Result<VaultWallet<zafe_core::wallet::ZafeNetwork>> {
    let mut client = connect(lwd).await?;
    let path = home.path(WALLET_DB_FILE);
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
        VaultWallet::create_view_only(
            &path,
            &key,
            network(),
            &view.descriptor.name,
            &view.ufvk()?,
            view.descriptor.birthday_height,
            &mut client,
        )
        .await?
    };
    wallet.sync(&mut client).await?;
    Ok(wallet)
}
