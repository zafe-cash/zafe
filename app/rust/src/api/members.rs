use std::path::PathBuf;

use rand::rngs::OsRng;
use zafe_core::{
    changes::{ChangeRequest, ChangeStatus, InTheWay, LateCoins},
    file_key::FileKey,
    join::{self, JoinInvite, JoinProgress},
    overview::{self, ChangeAction, ChangeView, JoinerStage},
    relay_client::RelayClient,
};

use super::{
    error::ZafeError,
    vault::{identity, material, runtime},
    vault_ops::VaultSource,
};
use crate::desk::Seat;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MemberChangeStage {
    WaitingForJoiners,
    Open,
    Approved,
    Waiting,
    Done,
    TakenBack,
    CalledOff,
    Lapsed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum JoinerState {
    Invited,
    Joined,
    WordsToCompare,
    WordsConfirmed,
    Named,
    Ready,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MemberChangeAction {
    Nothing,
    WaitForJoiners,
    CompareWords,
    SaveAndBackUp,
    WaitForOthers,
    Approve,
    Follow,
    Left,
}

pub struct JoinerInfo {
    pub member: Option<String>,
    pub state: JoinerState,
    pub words: Option<String>,
    pub confirmed_by_me: bool,
}

pub struct MemberChangeInfo {
    pub id: String,
    pub proposer: String,
    pub created_at: u64,
    pub stage: MemberChangeStage,
    pub leaving: Vec<String>,
    pub staying: Vec<String>,
    pub joiners: Vec<JoinerInfo>,
    pub old_threshold: u16,
    pub old_members: u16,
    pub new_threshold: u16,
    pub new_members: u16,
    pub everyone_must_approve: bool,
    pub ready: Vec<String>,
    pub ready_needed: u16,
    pub approvals: Vec<String>,
    pub approve_by_height: Option<u32>,
    pub moves_at_height: Option<u32>,
    pub done_at_height: Option<u32>,
    pub moving_zat: u64,
    pub left_behind_zat: u64,
    pub late_coins_can_follow: bool,
    pub stuck_if_approved_zat: u64,
    pub blockers: MemberChangeBlockers,
    pub can_take_back: bool,
    pub action: MemberChangeAction,
}

pub struct MemberChangeProposed {
    pub id: String,
    pub invite: Option<String>,
}

pub struct LateCoinsInfo {
    pub address: String,
    pub amount_zat: u64,
    pub holders: u16,
    pub required: u16,
    pub is_stuck: bool,
}

pub struct MemberChangeBlockers {
    pub payments: Vec<String>,
    pub earlier_money: Vec<LateCoinsInfo>,
    pub too_many_coins_zat: u64,
}

pub struct JoinInviteInfo {
    pub vault_id: String,
    pub name: String,
    pub threshold: u16,
    pub members: u16,
    pub proposer: String,
    pub relay_url: String,
    pub network: String,
}

pub struct JoinPeer {
    pub member: String,
    pub is_proposer: bool,
    pub words: Option<String>,
}

pub struct JoinStep {
    pub peers: Vec<JoinPeer>,
    pub words_confirmed: bool,
    pub material: Option<Vec<u8>>,
}

fn id32(text: &str) -> Result<[u8; 32], ZafeError> {
    hex::decode(text)
        .ok()
        .and_then(|bytes| bytes.try_into().ok())
        .ok_or_else(|| ZafeError::invalid("not an id"))
}

#[flutter_rust_bridge::frb(ignore)]
pub fn member_change_info(view: ChangeView) -> MemberChangeInfo {
    let names = |keys: &[[u8; 32]]| keys.iter().map(hex::encode).collect();
    let (stage, done_at_height) = match view.status {
        ChangeStatus::Gathering => (MemberChangeStage::WaitingForJoiners, None),
        ChangeStatus::Formed => (MemberChangeStage::Open, None),
        ChangeStatus::Approved { sends_at: None } => (MemberChangeStage::Approved, None),
        ChangeStatus::Approved { sends_at: Some(_) } => (MemberChangeStage::Waiting, None),
        ChangeStatus::Done { height } => (MemberChangeStage::Done, height),
        ChangeStatus::TakenBack => (MemberChangeStage::TakenBack, None),
        ChangeStatus::Lapsed => (MemberChangeStage::Lapsed, None),
    };
    MemberChangeInfo {
        id: hex::encode(view.id),
        proposer: hex::encode(view.proposer),
        created_at: view.at,
        stage,
        leaving: names(&view.leaving),
        staying: names(&view.staying),
        joiners: view
            .joiners
            .into_iter()
            .map(|joiner| JoinerInfo {
                member: joiner.identity.map(hex::encode),
                state: match joiner.stage {
                    JoinerStage::Invited => JoinerState::Invited,
                    JoinerStage::Joined => JoinerState::Joined,
                    JoinerStage::WordsToCompare => JoinerState::WordsToCompare,
                    JoinerStage::WordsConfirmed => JoinerState::WordsConfirmed,
                    JoinerStage::Named => JoinerState::Named,
                    JoinerStage::Ready => JoinerState::Ready,
                },
                words: joiner.words,
                confirmed_by_me: joiner.confirmed_by_me,
            })
            .collect(),
        old_threshold: view.old_size.0,
        old_members: view.old_size.1,
        new_threshold: view.new_size.0,
        new_members: view.new_size.1,
        everyone_must_approve: view.everyone_must_approve,
        ready: names(&view.ready),
        ready_needed: view.ready_needed,
        approvals: names(&view.approvers),
        approve_by_height: view.approve_by,
        moves_at_height: view.sends_at,
        done_at_height,
        moving_zat: view.moving,
        left_behind_zat: view.left_behind,
        late_coins_can_follow: view.late_coins_can_follow,
        stuck_if_approved_zat: view.stuck_if_approved,
        blockers: blockers(view.in_the_way),
        can_take_back: view.can_take_back,
        action: match view.action {
            ChangeAction::Nothing => MemberChangeAction::Nothing,
            ChangeAction::WaitForJoiners => MemberChangeAction::WaitForJoiners,
            ChangeAction::CompareWords => MemberChangeAction::CompareWords,
            ChangeAction::SaveAndBackUp => MemberChangeAction::SaveAndBackUp,
            ChangeAction::WaitForOthers => MemberChangeAction::WaitForOthers,
            ChangeAction::Approve => MemberChangeAction::Approve,
            ChangeAction::Follow => MemberChangeAction::Follow,
            ChangeAction::Left => MemberChangeAction::Left,
        },
    }
}

fn seat(source: &VaultSource) -> Result<Seat, ZafeError> {
    source.member_seat()
}

fn late_info(late: LateCoins) -> LateCoinsInfo {
    LateCoinsInfo {
        address: late.address,
        amount_zat: late.amount,
        holders: late.holders as u16,
        required: u16::from(late.required),
        is_stuck: late.holders < usize::from(late.required),
    }
}

fn blockers(found: InTheWay) -> MemberChangeBlockers {
    MemberChangeBlockers {
        payments: found.payments.iter().map(ToString::to_string).collect(),
        earlier_money: found.earlier.into_iter().map(late_info).collect(),
        too_many_coins_zat: found.too_many_coins,
    }
}

pub fn member_change_blockers(
    source: VaultSource,
    lightwalletd_url: String,
    leaving: Vec<String>,
) -> Result<MemberChangeBlockers, ZafeError> {
    let leaving: Vec<[u8; 32]> = leaving
        .iter()
        .map(|member| id32(member))
        .collect::<Result<_, _>>()?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(blockers(desk.in_the_way(&leaving)?))
    })
}

pub fn member_changes(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<MemberChangeInfo>, ZafeError> {
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        if let Err(error) = desk.sync(&mut OsRng).await {
            eprintln!("tending member changes: {error}");
        }
        let views = overview::changes_of(desk).await?;
        let mut infos: Vec<MemberChangeInfo> = views.into_iter().map(member_change_info).collect();
        let is_decided = infos.iter().any(|info| {
            matches!(
                info.stage,
                MemberChangeStage::Approved | MemberChangeStage::Waiting | MemberChangeStage::Done
            )
        });
        if is_decided {
            for info in &mut infos {
                let is_rival = matches!(
                    info.stage,
                    MemberChangeStage::WaitingForJoiners
                        | MemberChangeStage::Open
                        | MemberChangeStage::Lapsed
                );
                if is_rival {
                    info.action = MemberChangeAction::Nothing;
                }
            }
        }
        Ok(infos)
    })
}

pub fn propose_member_change(
    source: VaultSource,
    lightwalletd_url: String,
    leaving: Vec<String>,
    joining: u16,
    threshold: u16,
) -> Result<MemberChangeProposed, ZafeError> {
    let request = ChangeRequest {
        leaving: leaving
            .iter()
            .map(|member| id32(member))
            .collect::<Result<_, _>>()?,
        joining,
        threshold,
    };
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        let id = desk.propose_change(request, &mut OsRng).await?;
        Ok(MemberChangeProposed {
            id: hex::encode(id),
            invite: desk.invite(&id)?.map(|invite| invite.encode()),
        })
    })
}

pub fn member_change_invite(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<Option<String>, ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.invite(&id)?.map(|invite| invite.encode()))
    })
}

pub fn confirm_joiner_words(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
    joiner: String,
    words: String,
) -> Result<(), ZafeError> {
    let (id, joiner) = (id32(&change_id)?, id32(&joiner)?);
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        desk.confirm_words(&id, &joiner, &words).await?;
        if let Err(error) = desk.sync(&mut OsRng).await {
            eprintln!("after confirming words: {error}");
        }
        Ok(())
    })
}

pub fn dismiss_from_room(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
    stranger: String,
) -> Result<(), ZafeError> {
    let (id, stranger) = (id32(&change_id)?, id32(&stranger)?);
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.dismiss(&id, &stranger).await?)
    })
}

pub fn next_vault_material(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<Vec<u8>, ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.next_material(&id).await?.to_bytes()?)
    })
}

pub fn ready_for_member_change(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
    backed_up_at: u64,
) -> Result<(), ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.ready(&id, backed_up_at, &mut OsRng).await?)
    })
}

pub fn approve_member_change(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<(), ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        desk.approve_change(&id, &mut OsRng).await?;
        Ok(())
    })
}

pub fn take_back_member_change(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<(), ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.take_back_change(&id, &mut OsRng).await?)
    })
}

pub fn call_off_member_change(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<String, ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.call_off_change(&id, &mut OsRng).await?.to_string())
    })
}

pub fn follow_member_change(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Option<Vec<u8>>, ZafeError> {
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        match desk.follow().await? {
            Some(next) => Ok(Some(next.to_bytes()?)),
            None => Ok(None),
        }
    })
}

pub fn late_coins(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<LateCoinsInfo>, ZafeError> {
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.late_coins()?.into_iter().map(late_info).collect())
    })
}

pub fn move_late_coins(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<String>, ZafeError> {
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        let moved = desk.move_late_coins(&mut OsRng).await?;
        Ok(moved.iter().map(ToString::to_string).collect())
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn read_join_invite(invite: String) -> Result<JoinInviteInfo, ZafeError> {
    let invite = JoinInvite::decode(&invite)?;
    Ok(JoinInviteInfo {
        vault_id: hex::encode(invite.vault_id()),
        name: invite.name,
        threshold: invite.threshold,
        members: invite.members,
        proposer: hex::encode(invite.proposer),
        relay_url: invite.relay_url,
        network: invite.network,
    })
}

pub fn join_step(
    seeds: Vec<u8>,
    invite: String,
    state_dir: String,
    confirmed_words: String,
) -> Result<JoinStep, ZafeError> {
    let me = identity(&seeds)?;
    let invite = JoinInvite::decode(&invite)?;
    let relay = RelayClient::pooled(invite.relay_url.as_str());
    let key = FileKey::derive(&seeds, &invite.vault_id());
    let dir = join::join_dir(&PathBuf::from(state_dir), &invite);
    let progress = runtime().block_on(Box::pin(join::join_step(
        &relay,
        &me,
        &invite,
        &dir,
        &key,
        &confirmed_words,
        &mut OsRng,
    )))?;
    let (peers, words_confirmed, material) = match progress {
        JoinProgress::Waiting { words, confirmed } => (words, confirmed, None),
        JoinProgress::Formed { words, material } => (words, true, Some(material.to_bytes()?)),
    };
    Ok(JoinStep {
        peers: peers
            .into_iter()
            .map(|peer| JoinPeer {
                member: hex::encode(peer.peer),
                is_proposer: peer.is_proposer,
                words: peer.words,
            })
            .collect(),
        words_confirmed,
        material,
    })
}

pub fn join_ready(
    seeds: Vec<u8>,
    invite: String,
    state_dir: String,
    material_bytes: Vec<u8>,
    backed_up_at: u64,
) -> Result<(), ZafeError> {
    let me = identity(&seeds)?;
    let invite = JoinInvite::decode(&invite)?;
    let relay = RelayClient::pooled(invite.relay_url.as_str());
    let saved = material(&material_bytes)?;
    let dir = join::join_dir(&PathBuf::from(state_dir), &invite);
    Ok(runtime().block_on(Box::pin(join::join_ready(
        &relay,
        &me,
        &invite,
        &saved,
        &dir,
        backed_up_at,
        &mut OsRng,
    )))?)
}
