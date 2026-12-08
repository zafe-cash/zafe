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
        #[arg(long, default_value_t = 120)]
        timeout_secs: u64,
    },
    Confirm {
        code: String,
        #[arg(long)]
        words: String,
        #[arg(long, default_value_t = 120)]
        timeout_secs: u64,
    },
    List,
    Pending {
        #[arg(long)]
        revoke: bool,
    },
    Abandon,
    Follow,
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
        LinkCmd::Grant { code, timeout_secs } => {
            let code = LinkCode::decode(&code)?;
            let (me, material) = (home.identity()?, home.material()?);
            phone::grant(relay, &me, &material, &code, &home.0, now()).await?;
            let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
            let words = loop {
                if let Some(w) = phone::await_words(relay, &me, &material, &code).await? {
                    break w;
                }
                if std::time::Instant::now() > deadline {
                    phone::refuse(relay, &me, &material, &code, &home.0).await?;
                    bail!("the computer hasn't answered (is `zafe link show` running?)");
                }
                tokio::time::sleep(Duration::from_secs(1)).await;
            };
            println!("words: {words}");
        }
        LinkCmd::Confirm {
            code,
            words,
            timeout_secs,
        } => {
            let code = LinkCode::decode(&code)?;
            let (me, material) = (home.identity()?, home.material()?);
            let shown = phone::await_words(relay, &me, &material, &code).await?;
            if shown.as_deref() != Some(sas::normalize(&words).as_str()) {
                phone::refuse(relay, &me, &material, &code, &home.0).await?;
                bail!("the words differ: the computer is not linked");
            }
            let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
            while !Box::pin(phone::send_material(relay, &me, &material, &code, &home.0)).await? {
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
        LinkCmd::Pending { revoke } => {
            let (me, material) = (home.identity()?, home.material()?);
            if revoke {
                let n = phone::revoke_pending(relay, &me, &material, &home.0).await?;
                println!("revoked {n} pending link(s)");
            } else {
                for r in phone::pending_grants(&home.0, &me, &material)? {
                    println!("{}", hex::encode(r.sig_pk));
                }
            }
        }
        LinkCmd::Follow => {
            let view = home.view()?;
            let next =
                computer::follow_moved(&view_relay(relay, &view), &home.identity()?, &view).await?;
            fs::write(home.path(VIEW_FILE), next.to_bytes()?)?;
            println!("following the vault to {}", next.relay.url);
        }
        LinkCmd::Abandon => {
            let pinned = read_pinned(home).ok();
            computer::abandon(relay, &pending(home)?, pinned.as_ref()).await?;
            forget_link(home);
            println!("abandoned the link");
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

fn read_pinned(home: &Home) -> Result<Pinned> {
    Ok(postcard::from_bytes(
        &fs::read(home.path(LINK_PINNED_FILE)).context("no phone answered the code yet")?,
    )?)
}

fn forget_link(home: &Home) {
    let _ = fs::remove_file(home.path(LINK_CODE_FILE));
    let _ = fs::remove_file(home.path(LINK_PINNED_FILE));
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
        match computer::await_hello(relay, &pending, now()).await {
            Ok(Some(p)) => break p,
            Ok(None) => {}
            Err(e) => {
                computer::abandon(relay, &pending, None).await?;
                return Err(e.into());
            }
        }
        if std::time::Instant::now() > deadline {
            computer::abandon(relay, &pending, None).await?;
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
    let pinned = read_pinned(home)?;
    if sas::normalize(words) != pinned.words {
        computer::abandon(relay, &pending, Some(&pinned)).await?;
        forget_link(home);
        bail!("the words differ: show a new code");
    }
    let confirmed = pinned.words_match();
    let deadline = std::time::Instant::now() + Duration::from_secs(timeout_secs);
    let view = loop {
        match Box::pin(computer::await_material(relay, &pending, &confirmed)).await {
            Ok(Some(v)) => break v,
            Ok(None) => {}
            Err(e) => {
                computer::abandon(relay, &pending, Some(confirmed.pinned())).await?;
                forget_link(home);
                return Err(e.into());
            }
        }
        if std::time::Instant::now() > deadline {
            computer::abandon(relay, &pending, Some(confirmed.pinned())).await?;
            forget_link(home);
            bail!("no view material from the phone");
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    };
    fs::write(home.path(VIEW_FILE), view.to_bytes()?)?;
    forget_link(home);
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
