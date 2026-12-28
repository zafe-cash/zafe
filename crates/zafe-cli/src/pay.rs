use std::{
    fs,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use anyhow::{anyhow, bail, Context, Result};
use clap::{Args, Subcommand};
use rand::rngs::OsRng;
use zafe_bonsai::{payment::PaidAs, rules::Rules, TxId};
use zafe_core::{
    backup::{self, Contents},
    chain_access::{ChainServer, Lightwalletd, VaultFiles},
    changes::DeclineAnswer,
    file_key::FileKey,
    log_cache,
    member_keys::PolicyTerms,
    network::ZafeNetwork,
    node::{self, Invite, Terms, VaultMaterial},
    payments::{send_ready, vault_address, Cancelled, Desk, PaymentStatus, SendResult, Tried},
    reading::Reading,
    relay_client::RelayClient,
    vault::{PayeeTerms, Purpose},
};

use crate::{Home, IDENTITY_FILE, INVITE_FILE, VAULT_FILE};

const ZATOSHI_DIGITS: usize = 8;

#[derive(Args, Clone, Copy)]
pub struct PolicyArgs {
    #[arg(long, value_parser = zatoshi)]
    limit: Option<u64>,
    #[arg(long, default_value_t = 7)]
    period: u8,
    #[arg(long, default_value_t = 1)]
    delay: u8,
}

impl PolicyArgs {
    fn terms(self) -> Option<PolicyTerms> {
        self.limit.map(|limit| PolicyTerms {
            limit,
            period_days: self.period,
            delay_days: self.delay,
        })
    }
}

#[derive(Subcommand)]
pub enum PayCmd {
    Address,
    Balance,
    History,
    Pay {
        address: String,
        #[arg(value_parser = zatoshi)]
        amount: u64,
        #[arg(long, default_value = "")]
        memo: String,
        #[arg(long)]
        anyway: bool,
    },
    Payments,
    Review {
        payment: String,
    },
    Approve {
        payment: String,
        #[arg(long)]
        anyway: bool,
    },
    Decline {
        payment: String,
    },
    Cancel {
        payment: String,
    },
    Sync,
    SendKept,
    #[cfg(feature = "test-delay")]
    SendTooEarly {
        payment: String,
    },
    #[command(subcommand)]
    Policy(PolicyCmd),
}

#[derive(Subcommand)]
pub enum PolicyCmd {
    Show,
    Set {
        #[command(flatten)]
        policy: PolicyArgs,
    },
    Off,
    Approve {
        change: String,
    },
    Decline {
        change: String,
    },
}

pub(crate) fn zatoshi(text: &str) -> Result<u64, String> {
    let bad = || format!("{text} is not an amount of ZEC");
    let (whole, part) = text.split_once('.').unwrap_or((text, "0"));
    let is_digits = |text: &str| !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit());
    if !is_digits(whole) || !is_digits(part) || part.len() > ZATOSHI_DIGITS {
        return Err(bad());
    }
    format!("{whole}{part:0<ZATOSHI_DIGITS$}")
        .parse()
        .map_err(|_| bad())
}

pub(crate) fn zec(amount: u64) -> String {
    let digits = format!("{amount:0width$}", width = ZATOSHI_DIGITS + 1);
    let (whole, part) = digits.split_at(digits.len() - ZATOSHI_DIGITS);
    format!("{whole}.{part}")
}

pub(crate) async fn now(server: &mut Lightwalletd, network: &str) -> Result<u64> {
    if network == "regtest" {
        return Ok(server.tip().await?.tip.time_secs);
    }
    Ok(SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs())
}

fn payment_id(text: &str) -> Result<TxId> {
    let mut bytes: [u8; 32] = hex::decode(text)?
        .try_into()
        .map_err(|_| anyhow!("{text} is not a payment ID"))?;
    bytes.reverse();
    Ok(TxId::from_bytes(bytes))
}

impl Home {
    pub(crate) fn file_key(&self, vault_id: &[u8; 16]) -> Result<FileKey> {
        Ok(FileKey::derive(
            &fs::read(self.path(IDENTITY_FILE))?,
            vault_id,
        ))
    }
}

pub async fn create(
    home: &Home,
    relay: &RelayClient,
    network: &str,
    policy: PolicyArgs,
    size: (&str, u16, u16),
    rng: &mut OsRng,
) -> Result<Invite> {
    let known = ZafeNetwork::from_name(network).ok_or_else(|| anyhow!("unknown network"))?;
    let mut terms = Terms::new(&known);
    terms.policy = policy.terms();
    let (name, threshold, members) = size;
    Ok(node::create_vault(
        relay,
        &home.identity()?,
        name,
        threshold,
        members,
        terms,
        rng,
    )
    .await?)
}

pub async fn finish_setup(
    home: &Home,
    relay: &RelayClient,
    words: &str,
    wait: Duration,
    rng: &mut OsRng,
) -> Result<()> {
    let (me, invite) = (home.identity()?, home.invite()?);
    let key = home.file_key(&invite.vault_id)?;
    let material =
        node::wait_for_setup(relay, &me, &invite, &home.0, &key, words, wait, rng).await?;
    fs::write(home.path(VAULT_FILE), material.to_bytes()?)?;
    node::forget_setup(&home.0)?;
    println!("vault {} is ready", material.descriptor.name);
    Ok(())
}

pub fn restore(home: &Home, text: &str, passphrase: &str) -> Result<()> {
    if home.path(IDENTITY_FILE).exists() || home.path(VAULT_FILE).exists() {
        bail!("{} already holds a member", home.0.display());
    }
    let contents: Contents = backup::decrypt(&backup::from_text(text)?, passphrase)?;
    let material = contents.validate()?;
    let cache = log_cache::configured().context("no place for the log copy")?;
    node::install_log_copy(&cache, &material, &contents.log)?;
    fs::write(home.path(IDENTITY_FILE), &contents.identity_seeds)?;
    fs::write(home.path(INVITE_FILE), &contents.invite)?;
    fs::write(home.path(VAULT_FILE), &contents.material)?;
    println!("restored vault {}", material.descriptor.name);
    Ok(())
}

pub async fn run(
    cmd: PayCmd,
    home: &Home,
    relay: &RelayClient,
    server: &str,
    rng: &mut OsRng,
) -> Result<()> {
    let (me, material) = (home.identity()?, home.material()?);
    if matches!(cmd, PayCmd::Address) {
        let (_, state) = node::load_state(relay, &me, &material).await?;
        println!("{}", vault_address(&state, &me, false)?);
        return Ok(());
    }
    let files = vault_files(home, &material)?;
    let mut lightwalletd = Lightwalletd::connect(server, &material.descriptor.network).await?;
    let now = now(&mut lightwalletd, &material.descriptor.network).await?;
    if matches!(cmd, PayCmd::SendKept) {
        print_tried(&send_ready(&mut lightwalletd, &material, &files, now).await?);
        return Ok(());
    }
    #[cfg(feature = "test-delay")]
    if let PayCmd::SendTooEarly { payment } = &cmd {
        let kept = files
            .ready(&payment_id(payment)?)?
            .context("this member doesn't keep that payment")?;
        match lightwalletd.send(&kept.bytes).await {
            Ok(()) => println!("the node took it"),
            Err(error) => println!("{error}"),
        }
        return Ok(());
    }
    let mut desk = Desk::open(relay, &me, &material, &mut lightwalletd, &files, now).await?;
    match cmd {
        PayCmd::Address | PayCmd::SendKept => {}
        #[cfg(feature = "test-delay")]
        PayCmd::SendTooEarly { .. } => {}
        PayCmd::Balance => print_balance(&desk)?,
        PayCmd::History => {
            println!("tip {}", desk.chain().tip.height);
            for movement in &desk.chain().history.movements {
                let amount = if movement.outflow > 0 {
                    format!("out {}", zec(movement.outflow))
                } else {
                    format!(
                        "in {}",
                        zec(movement.received.saturating_sub(movement.spends.total()))
                    )
                };
                println!("{} {} {amount}", movement.height, movement.id);
            }
            for spend in &desk.chain().history.unproven {
                let claims = zec(spend.claims);
                println!("{} {} not proven {claims}", spend.height, spend.id);
            }
        }
        PayCmd::Pay {
            address,
            amount,
            memo,
            anyway,
        } => {
            let payee = PayeeTerms {
                address,
                amount,
                memo: memo.into_bytes(),
            };
            let (id, tried) = match anyway {
                true => desk.pay_anyway(vec![payee], rng).await?,
                false => desk.pay(vec![payee], rng).await?,
            };
            println!("payment {id}");
            print_review(&desk, &id)?;
            print_tried(&tried);
        }
        PayCmd::Payments => print_payments(&desk),
        PayCmd::Review { payment } => print_review(&desk, &payment_id(&payment)?)?,
        PayCmd::Approve { payment, anyway } => {
            let id = payment_id(&payment)?;
            let tried = match anyway {
                true => desk.approve_anyway(&id, rng).await?,
                false => desk.approve(&id, rng).await?,
            };
            println!("approved {id}");
            print_status(&desk, &id);
            print_tried(&tried);
        }
        PayCmd::Decline { payment } => {
            let id = payment_id(&payment)?;
            desk.decline(&id, rng).await?;
            println!("declined {id}");
        }
        PayCmd::Cancel { payment } => match desk.cancel(&payment_id(&payment)?, rng).await? {
            Cancelled::TakenBack => println!("taken back"),
            Cancelled::Asked { .. } => println!("cancelled {payment}"),
            Cancelled::Replaced(id) => {
                println!("cancel payment {id}");
                print_status(&desk, &id);
            }
        },
        PayCmd::Sync => {
            print_tried(&desk.sync(rng).await?);
            if let Some(before) = material.before.as_deref() {
                print_tried(&desk.resend_earlier(&vault_files(home, before)?).await?);
            }
        }
        PayCmd::Policy(cmd) => policy(cmd, &mut desk, rng).await?,
    }
    Ok(())
}

pub(crate) fn vault_files(home: &Home, material: &VaultMaterial) -> Result<VaultFiles> {
    files_of(home, &material.descriptor.vault_id)
}

pub(crate) fn files_of(home: &Home, vault_id: &[u8; 16]) -> Result<VaultFiles> {
    let key = home.file_key(vault_id)?;
    let dir = home.0.join(crate::STATE_DIR).join(hex::encode(vault_id));
    Ok(VaultFiles::new(dir, key))
}

pub(crate) fn print_balance(reading: &Reading) -> Result<()> {
    let balance = reading.balance()?;
    println!("total {}", zec(balance.total));
    println!("held {}", zec(balance.held));
    println!("available {}", zec(balance.available));
    Ok(())
}

pub(crate) fn print_payments(reading: &Reading) {
    for (payment, status) in reading.payments() {
        let what = match &payment.purpose {
            Purpose::Pay(payees) => zec(payees.iter().map(|payee| payee.amount).sum::<u64>()),
            Purpose::ToOurselves => "cancel".into(),
            Purpose::Move { .. } => "move".into(),
            Purpose::FromOld { .. } => "late".into(),
        };
        println!(
            "{} {what} approvals {} {}",
            payment.live.id,
            payment.approvals.len(),
            describe(status)
        );
    }
}

async fn policy<S: ChainServer>(
    cmd: PolicyCmd,
    desk: &mut Desk<'_, S>,
    rng: &mut OsRng,
) -> Result<()> {
    match cmd {
        PolicyCmd::Show => {
            println!("policy {}", describe_rules(desk.rules()));
            for logged in &desk.state().policy_changes {
                println!("change {}", hex::encode(logged.change.hash()));
                print_declined(&logged.declined);
            }
        }
        PolicyCmd::Set { policy } => {
            let terms = policy.terms().context("give a --limit")?;
            let rules = terms.rules().context("unknown period or delay")?;
            let change = desk.change_policy(Some(rules), rng).await?;
            println!("change {}", hex::encode(change));
        }
        PolicyCmd::Off => {
            let change = desk.change_policy(None, rng).await?;
            println!("change {}", hex::encode(change));
        }
        PolicyCmd::Approve { change } => {
            let hash = policy_change_id(&change)?;
            desk.approve_policy_change(&hash, rng).await?;
            println!("approved; policy now {}", describe_rules(desk.rules()));
        }
        PolicyCmd::Decline { change } => {
            let answer = desk
                .decline_policy_change(&policy_change_id(&change)?, rng)
                .await?;
            println!("{}", describe_decline(answer));
        }
    }
    Ok(())
}

fn policy_change_id(change: &str) -> Result<[u8; 32]> {
    hex::decode(change)?
        .try_into()
        .map_err(|_| anyhow!("{change} is not a policy change"))
}

pub(crate) fn print_declined(declined: &[([u8; 32], u64)]) {
    for (who, at) in declined {
        println!("declined by {} at {at}", hex::encode(who));
    }
}

pub(crate) fn describe_decline(answer: DeclineAnswer) -> &'static str {
    match answer {
        DeclineAnswer::Declined => "declined; the others see it, and it stops nothing",
        DeclineAnswer::ApprovalStands => "not declined: your approval was logged before and stands",
    }
}

fn describe_rules(rules: Option<Rules>) -> String {
    rules.map_or("off".into(), |rules| {
        format!(
            "{} in {} days, else wait {} days",
            zec(rules.limit),
            rules.period.days(),
            rules.delay.days()
        )
    })
}

fn describe(status: PaymentStatus) -> String {
    match status {
        PaymentStatus::Open => "open".into(),
        PaymentStatus::TakenBack => "taken back".into(),
        PaymentStatus::Cancelled => "cancelled".into(),
        PaymentStatus::Waiting { sends_at } => format!("waits until {sends_at}"),
        PaymentStatus::Approved => "approved".into(),
        PaymentStatus::Mined { height } => format!("mined at {height}"),
        PaymentStatus::CoinsSpentElsewhere { height } => format!("cancelled at {height}"),
        PaymentStatus::Declined => "declined".into(),
        PaymentStatus::NotApprovedInTime => "not approved in time".into(),
        PaymentStatus::Expired => "expired".into(),
        PaymentStatus::CantTellYet => "can't tell yet: its last blocks aren't read".into(),
    }
}

fn print_status<S: ChainServer>(desk: &Desk<'_, S>, id: &TxId) {
    if let Some(payment) = desk.shown_in(desk.state(), id) {
        println!("status {}", describe(desk.status(payment)));
    }
}

fn print_review<S: ChainServer>(desk: &Desk<'_, S>, id: &TxId) -> Result<()> {
    let checked = desk.review(id)?;
    for (payee, paid_as) in checked.payees.iter().zip(&checked.paid_as) {
        println!("pays {} to {}", zec(payee.amount), payee.address);
        match paid_as {
            PaidAs::Shielded => {}
            PaidAs::Public => println!("anyone can see this payment"),
            PaidAs::PublicThoughShielded => {
                println!("warning: this shielded address can only be paid in public");
            }
        }
    }
    println!("fee {}", zec(checked.fee));
    println!("expires at {}", checked.expiry);
    print_status(desk, id);
    Ok(())
}

pub(crate) fn print_tried(tried: &[Tried]) {
    for one in tried {
        match &one.result {
            SendResult::Accepted => println!("sent {}", one.payment),
            SendResult::Refused(why) => println!("not sent {}: {why}", one.payment),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn amounts_read_and_print_exactly() {
        for (text, amount) in [
            ("1", 100_000_000),
            ("0.0001", 10_000),
            ("12.5", 1_250_000_000),
        ] {
            assert_eq!(zatoshi(text), Ok(amount));
            assert_eq!(zatoshi(&zec(amount)), Ok(amount));
        }
        for text in [
            "",
            ".",
            "1.",
            ".5",
            "-1",
            "1.123456789",
            "1e3",
            "999999999999999",
        ] {
            assert!(zatoshi(text).is_err(), "{text}");
        }
    }
}
