use std::fs;

use anyhow::{anyhow, bail, Context, Result};
use clap::Subcommand;
use rand::rngs::OsRng;
use zafe_core::{
    chain_access::Lightwalletd,
    changes::{ChangeRequest, ChangeStatus},
    join::{join_dir, join_ready, join_step, JoinInvite, JoinProgress},
    overview::changes_of,
    payments::Desk,
    relay_client::RelayClient,
};

use crate::{pay, Home, INVITE_FILE, JOIN_FILE, VAULT_FILE};

#[derive(Subcommand)]
pub enum MembersCmd {
    Propose {
        #[arg(long)]
        remove: Vec<String>,
        #[arg(long, default_value_t = 0)]
        add: u16,
        #[arg(long)]
        threshold: u16,
    },
    List,
    Confirm {
        change: String,
        joiner: String,
        #[arg(long)]
        words: String,
    },
    Dismiss {
        change: String,
        stranger: String,
    },
    Save {
        change: String,
    },
    Ready {
        change: String,
    },
    Approve {
        change: String,
    },
    Decline {
        change: String,
    },
    TakeBack {
        change: String,
    },
    CallOff {
        change: String,
    },
    Follow,
    Late,
    Join {
        invite: String,
    },
    Joining {
        #[arg(long, default_value = "")]
        words: String,
    },
    Joined,
}

fn id32(text: &str) -> Result<[u8; 32]> {
    hex::decode(text)?
        .try_into()
        .map_err(|_| anyhow!("{text} is not 32 bytes of hex"))
}

pub(crate) fn describe(status: ChangeStatus) -> String {
    match status {
        ChangeStatus::Gathering => "waiting for new members".into(),
        ChangeStatus::Formed => "open".into(),
        ChangeStatus::Approved {
            sends_at: Some(height),
        } => format!("moves at {height}"),
        ChangeStatus::Approved { sends_at: None } => "approved".into(),
        ChangeStatus::Done { .. } => "done".into(),
        ChangeStatus::TakenBack => "taken back".into(),
        ChangeStatus::Lapsed => "called off".into(),
    }
}

async fn joining(cmd: &MembersCmd, home: &Home, relay: &RelayClient) -> Result<()> {
    let me = home.identity()?;
    if let MembersCmd::Join { invite } = cmd {
        if home.path(VAULT_FILE).exists() {
            bail!("{} already holds a vault", home.0.display());
        }
        let parsed = JoinInvite::decode(invite)?;
        fs::write(home.path(JOIN_FILE), parsed.encode())?;
        println!(
            "joining {}: {} of {}",
            parsed.name, parsed.threshold, parsed.members
        );
    }
    let text = fs::read_to_string(home.path(JOIN_FILE)).context("no invite; run `members join`")?;
    let invite = JoinInvite::decode(&text)?;
    let key = home.file_key(&invite.vault_id())?;
    let dir = join_dir(&home.0, &invite);
    if matches!(cmd, MembersCmd::Joined) {
        let material = home.material()?;
        let at = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)?
            .as_secs();
        join_ready(relay, &me, &invite, &material, &dir, at, &mut OsRng).await?;
        println!("ready");
        return Ok(());
    }
    let confirmed = match cmd {
        MembersCmd::Joining { words } => words.as_str(),
        _ => "",
    };
    let progress = join_step(relay, &me, &invite, &dir, &key, confirmed, &mut OsRng).await?;
    let (words, material) = match progress {
        JoinProgress::Waiting { words, .. } => (words, None),
        JoinProgress::Formed { words, material } => (words, Some(material)),
    };
    for peer in words {
        let role = if peer.is_proposer {
            "proposer"
        } else {
            "member"
        };
        match peer.words {
            Some(words) => println!("{role} {} words: {words}", hex::encode(peer.peer)),
            None if peer.has_started => println!("{role} {} started", hex::encode(peer.peer)),
            None => println!("{role} {} waiting", hex::encode(peer.peer)),
        }
    }
    if let Some(material) = material {
        fs::write(home.path(VAULT_FILE), material.to_bytes()?)?;
        fs::write(home.path(INVITE_FILE), invite.encode())?;
        println!("vault {} saved", material.descriptor.name);
    }
    Ok(())
}

pub async fn run(
    cmd: MembersCmd,
    home: &Home,
    relay: &RelayClient,
    server: &str,
    rng: &mut OsRng,
) -> Result<()> {
    if matches!(
        cmd,
        MembersCmd::Join { .. } | MembersCmd::Joining { .. } | MembersCmd::Joined
    ) {
        return Box::pin(joining(&cmd, home, relay)).await;
    }
    let (me, material) = (home.identity()?, home.material()?);
    let files = pay::vault_files(home, &material)?;
    let mut lightwalletd = Lightwalletd::connect(server, &material.descriptor.network).await?;
    let now = pay::now(&mut lightwalletd, &material.descriptor.network).await?;
    let mut desk = Desk::open(relay, &me, &material, &mut lightwalletd, &files, now).await?;
    match cmd {
        MembersCmd::Join { .. } | MembersCmd::Joining { .. } | MembersCmd::Joined => {}
        MembersCmd::Propose {
            remove,
            add,
            threshold,
        } => {
            let request = ChangeRequest {
                leaving: remove.iter().map(|pk| id32(pk)).collect::<Result<_>>()?,
                joining: add,
                threshold,
            };
            let change = desk.propose_change(request, rng).await?;
            println!("change {}", hex::encode(change));
            if let Some(invite) = desk.invite(&change)? {
                println!("invite {}", invite.encode());
            }
        }
        MembersCmd::List => {
            desk.sync(rng).await?;
            for view in changes_of(&desk).await? {
                println!(
                    "{} {} of {} ready {} approvals {} {}",
                    hex::encode(view.id),
                    view.new_size.0,
                    view.new_size.1,
                    view.ready.len(),
                    view.approvers.len(),
                    describe(view.status)
                );
                pay::print_declined(&view.declined);
                for joiner in view.joiners {
                    let who = joiner.identity.map(hex::encode).unwrap_or_default();
                    let words = joiner.words.unwrap_or_default();
                    println!("joiner {who} {:?} words: {words}", joiner.stage);
                }
            }
        }
        MembersCmd::Confirm {
            change,
            joiner,
            words,
        } => {
            desk.confirm_words(&id32(&change)?, &id32(&joiner)?, &words)
                .await?;
            desk.sync(rng).await?;
            println!("words confirmed");
        }
        MembersCmd::Dismiss { change, stranger } => {
            desk.dismiss(&id32(&change)?, &id32(&stranger)?).await?;
            println!("removed from the room");
        }
        MembersCmd::Save { change } => {
            let next = desk.next_material(&id32(&change)?).await?;
            fs::write(home.path(VAULT_FILE), next.to_bytes()?)?;
            println!("new vault saved; back up, then run `members ready`");
        }
        MembersCmd::Ready { change } => {
            desk.ready(&id32(&change)?, now, rng).await?;
            println!("ready");
        }
        MembersCmd::Approve { change } => {
            let id = id32(&change)?;
            let tried = desk.approve_change(&id, rng).await?;
            let status = desk
                .state()
                .change(&id)
                .map(|change| desk.change_status(change));
            println!("approved; {}", status.map(describe).unwrap_or_default());
            pay::print_tried(&tried);
        }
        MembersCmd::Decline { change } => {
            println!(
                "{}",
                pay::describe_decline(desk.decline_change(&id32(&change)?, rng).await?)
            );
        }
        MembersCmd::TakeBack { change } => {
            desk.take_back_change(&id32(&change)?, rng).await?;
            println!("taken back");
        }
        MembersCmd::CallOff { change } => {
            let payment = desk.call_off_change(&id32(&change)?, rng).await?;
            println!("payment {payment}");
        }
        MembersCmd::Follow => match desk.follow().await? {
            Some(next) => {
                fs::write(home.path(VAULT_FILE), next.to_bytes()?)?;
                println!("moved to the new members");
                crate::link::tell_computers(home, relay, &material, &next).await;
            }
            None => println!("nothing to follow"),
        },
        MembersCmd::Late => {
            for late in desk.late_coins()? {
                println!("late {} at {}", late.amount, late.address);
            }
            for payment in desk.move_late_coins(rng).await? {
                println!("payment {payment}");
            }
        }
    }
    Ok(())
}
