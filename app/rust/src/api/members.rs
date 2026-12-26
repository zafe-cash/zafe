use std::path::PathBuf;

use flutter_rust_bridge::frb;
use rand::rngs::OsRng;
use zafe_bonsai::chain::BLOCK_SECS;
use zafe_core::{
    changes::{BlockerKind, BlockerState, ChangeRequest, ChangeStatus, InTheWay, LateCoins},
    file_key::FileKey,
    join::{self, JoinInvite, JoinProgress},
    node,
    overview::{self, ChangeAction, ChangeView, JoinerStage},
    pairs::{self, Crowd},
    reading::Reading,
    relay_client::RelayClient,
};

use super::{
    error::ZafeError,
    names::SignerName,
    vault::{identity, material, runtime, vault_relay, SpendingPolicy},
    vault_log::claims_worth_showing,
    vault_ops::{
        declines, doubt_of, ChangeDeclineInfo, ChangeDeclineResult, ServerDoubt, VaultSource,
        Viewing,
    },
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RoomCrowd {
    Usual,
    Unusual,
    Full,
}

impl From<Crowd> for RoomCrowd {
    fn from(crowd: Crowd) -> Self {
        match crowd {
            Crowd::Usual => Self::Usual,
            Crowd::Unusual => Self::Unusual,
            Crowd::Full => Self::Full,
        }
    }
}

#[frb]
pub struct JoinerInfo {
    pub member: Option<String>,
    pub state: JoinerState,
    pub words: Option<String>,
    #[frb(default = false)]
    pub has_started: bool,
    pub confirmed_by_me: bool,
}

#[frb]
pub struct MemberChangeInfo {
    pub id: String,
    pub proposer: String,
    pub created_at: u64,
    pub stage: MemberChangeStage,
    pub leaving: Vec<String>,
    pub staying: Vec<String>,
    pub joiners: Vec<JoinerInfo>,
    #[frb(default = "RoomCrowd.usual")]
    pub crowd: RoomCrowd,
    pub old_threshold: u16,
    pub old_members: u16,
    pub new_threshold: u16,
    pub new_members: u16,
    pub everyone_must_approve: bool,
    pub ready: Vec<String>,
    pub ready_needed: u16,
    pub approvals: Vec<String>,
    #[frb(default = "const []")]
    pub declined: Vec<ChangeDeclineInfo>,
    pub approve_by_height: Option<u32>,
    pub moves_at_height: Option<u32>,
    pub done_at_height: Option<u32>,
    pub moving_zat: u64,
    pub left_behind_zat: u64,
    pub late_coins_can_follow: bool,
    pub stuck_if_approved_zat: u64,
    pub blockers: Vec<MemberChangeBlocker>,
    pub stuck_at_old_addresses: Vec<LateCoinsInfo>,
    pub stuck_at_old_zat: u64,
    pub joining: u16,
    pub wait_blocks: u32,
    pub wait_secs: u64,
    pub can_follow: bool,
    pub follows_at_height: Option<u32>,
    pub is_put_away: bool,
    pub can_take_back: bool,
    pub action: MemberChangeAction,
    pub server_doubt: Option<ServerDoubt>,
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
    pub can_sign: bool,
    pub move_payment: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MemberChangeBlockerKind {
    Payment,
    TooManyCoins,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MemberChangeBlockerState {
    CanGoOut,
    BeingCancelled,
    Settling,
    CombineCoins,
}

pub struct MemberChangeBlocker {
    pub kind: MemberChangeBlockerKind,
    pub id: String,
    pub amount_zat: u64,
    pub state: MemberChangeBlockerState,
    pub clear_at_height: Option<u32>,
}

pub struct MemberChangePreview {
    pub everyone_must_approve: bool,
    pub late_coins_can_follow: bool,
    pub stuck_if_approved_zat: u64,
    pub wait_blocks: u32,
    pub wait_secs: u64,
    pub blockers: Vec<MemberChangeBlocker>,
    pub stuck_at_old_addresses: Vec<LateCoinsInfo>,
    pub stuck_at_old_zat: u64,
}

pub struct JoinInviteInfo {
    pub vault_id: String,
    pub name: String,
    pub threshold: u16,
    pub members: u16,
    pub proposer: String,
    pub relay_url: String,
    pub network: String,
    pub policy: Option<SpendingPolicy>,
}

#[frb]
pub struct JoinPeer {
    pub member: String,
    pub is_proposer: bool,
    pub words: Option<String>,
    #[frb(default = false)]
    pub has_started: bool,
}

#[frb]
pub struct JoinStep {
    pub peers: Vec<JoinPeer>,
    #[frb(default = "RoomCrowd.usual")]
    pub crowd: RoomCrowd,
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
        ChangeStatus::Lapsed if view.was_called_off => (MemberChangeStage::CalledOff, None),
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
                has_started: joiner.has_started,
                confirmed_by_me: joiner.confirmed_by_me,
            })
            .collect(),
        crowd: view.crowd.into(),
        old_threshold: view.old_size.0,
        old_members: view.old_size.1,
        new_threshold: view.new_size.0,
        new_members: view.new_size.1,
        everyone_must_approve: view.everyone_must_approve,
        ready: names(&view.ready),
        ready_needed: view.ready_needed,
        approvals: names(&view.approvers),
        declined: declines(&view.declined),
        approve_by_height: view.approve_by,
        moves_at_height: view.sends_at,
        done_at_height,
        moving_zat: view.moving,
        left_behind_zat: view.left_behind,
        late_coins_can_follow: view.late_coins_can_follow,
        stuck_if_approved_zat: view.stuck_if_approved,
        blockers: blockers(view.in_the_way),
        stuck_at_old_zat: view.stuck_at_earlier.iter().map(|late| late.amount).sum(),
        stuck_at_old_addresses: view.stuck_at_earlier.into_iter().map(late_info).collect(),
        joining: view.joining,
        wait_blocks: view.wait_blocks,
        wait_secs: u64::from(view.wait_blocks) * BLOCK_SECS,
        can_follow: view.can_follow,
        follows_at_height: view.follows_at,
        is_put_away: view.is_put_away,
        server_doubt: match view.was_called_off {
            true => doubt_of(view.backing),
            false => None,
        },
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
    source.acting_seat()
}

fn late_info(late: LateCoins) -> LateCoinsInfo {
    LateCoinsInfo {
        address: late.address,
        amount_zat: late.amount,
        holders: late.holders as u16,
        required: u16::from(late.required),
        is_stuck: late.holders < usize::from(late.required),
        can_sign: late.can_sign,
        move_payment: late.move_payment.map(|id| id.to_string()),
    }
}

fn blockers(found: InTheWay) -> Vec<MemberChangeBlocker> {
    found
        .items
        .into_iter()
        .map(|item| MemberChangeBlocker {
            kind: match item.kind {
                BlockerKind::Payment => MemberChangeBlockerKind::Payment,
                BlockerKind::TooManyCoins => MemberChangeBlockerKind::TooManyCoins,
            },
            id: match (item.payment, item.address) {
                (Some(payment), _) => payment.to_string(),
                (None, Some(address)) => address,
                (None, None) => String::new(),
            },
            amount_zat: item.amount,
            state: match item.state {
                BlockerState::CanGoOut => MemberChangeBlockerState::CanGoOut,
                BlockerState::BeingCancelled => MemberChangeBlockerState::BeingCancelled,
                BlockerState::Settling => MemberChangeBlockerState::Settling,
                BlockerState::CombineCoins => MemberChangeBlockerState::CombineCoins,
            },
            clear_at_height: item.clear_at,
        })
        .collect()
}

pub fn preview_member_change(
    source: VaultSource,
    lightwalletd_url: String,
    leaving: Vec<String>,
    joining: u16,
    threshold: u16,
) -> Result<MemberChangePreview, ZafeError> {
    let request = ChangeRequest {
        leaving: leaving
            .iter()
            .map(|member| id32(member))
            .collect::<Result<_, _>>()?,
        joining,
        threshold,
    };
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        let preview = desk.preview_change(&request)?;
        Ok(MemberChangePreview {
            everyone_must_approve: preview.everyone_must_approve,
            late_coins_can_follow: preview.late_coins_can_follow,
            stuck_if_approved_zat: preview.stuck_if_approved,
            wait_blocks: preview.wait_blocks,
            wait_secs: u64::from(preview.wait_blocks) * BLOCK_SECS,
            blockers: blockers(preview.in_the_way),
            stuck_at_old_zat: preview
                .stuck_at_earlier
                .iter()
                .map(|late| late.amount)
                .sum(),
            stuck_at_old_addresses: preview
                .stuck_at_earlier
                .into_iter()
                .map(late_info)
                .collect(),
        })
    })
}

pub fn put_member_change_away(
    source: VaultSource,
    lightwalletd_url: String,
    id: String,
) -> Result<(), ZafeError> {
    let id = id32(&id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| Ok(desk.put_away(&id)?))
}

pub fn combine_coins(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<String>, ZafeError> {
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        let combined = desk.combine_coins(&mut OsRng).await?;
        Ok(combined.iter().map(ToString::to_string).collect())
    })
}

pub fn member_changes(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<MemberChangeInfo>, ZafeError> {
    if let Viewing::Linked(seat) = source.viewing()? {
        return seat.read(&lightwalletd_url, |seen| {
            let views = overview::changes_watched(seen)?;
            Ok(views.into_iter().map(member_change_info).collect())
        });
    }
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        if let Err(error) = desk.sync(&mut OsRng).await {
            eprintln!("tending member changes: {error}");
        }
        let views = overview::changes_of(desk).await?;
        Ok(views.into_iter().map(member_change_info).collect())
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
        desk.approve_change_seeing(&id, 0, &mut OsRng).await?;
        Ok(())
    })
}

pub fn approve_member_change_seeing(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
    stuck_at_old_zat: u64,
) -> Result<(), ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        desk.approve_change_seeing(&id, stuck_at_old_zat, &mut OsRng)
            .await?;
        Ok(())
    })
}

pub fn payments_at_the_old_address(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Vec<String>, ZafeError> {
    let ids = |seen: &Reading| -> Vec<String> {
        seen.waiting_before()
            .iter()
            .map(|(payment, _)| payment.live.id.to_string())
            .collect()
    };
    if let Viewing::Linked(seat) = source.viewing()? {
        return seat.read(&lightwalletd_url, |seen| Ok(ids(seen)));
    }
    let seat = seat(&source)?;
    if seat.material.before.is_none() {
        return Ok(Vec::new());
    }
    seat.at_desk(&lightwalletd_url, async |desk| Ok(ids(desk)))
}

pub fn decline_member_change(
    source: VaultSource,
    lightwalletd_url: String,
    change_id: String,
) -> Result<ChangeDeclineResult, ZafeError> {
    let id = id32(&change_id)?;
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| {
        Ok(desk.decline_change(&id, &mut OsRng).await?.into())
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
    if let Viewing::Linked(seat) = source.viewing()? {
        return seat.read(&lightwalletd_url, |seen| {
            Ok(seen.late_coins()?.into_iter().map(late_info).collect())
        });
    }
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

pub fn seat_in_effect(source: VaultSource, lightwalletd_url: String) -> Result<bool, ZafeError> {
    seat(&source)?.at_desk(&lightwalletd_url, async |desk| Ok(desk.is_in_effect()))
}

pub struct JoinRoomSays {
    pub over: Vec<String>,
    pub done: Vec<String>,
    pub is_done: bool,
}

pub fn join_room_says(seeds: Vec<u8>, invite: String) -> Result<JoinRoomSays, ZafeError> {
    let me = identity(&seeds)?;
    let invite = JoinInvite::decode(&invite)?;
    let relay = RelayClient::pooled(invite.relay_url.as_str());
    let says = runtime().block_on(Box::pin(join::what_the_room_says(&relay, &me, &invite)))?;
    Ok(JoinRoomSays {
        over: says.over.iter().map(hex::encode).collect(),
        done: says.done.iter().map(hex::encode).collect(),
        is_done: says.is_done,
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
        policy: invite.policy.map(|policy| SpendingPolicy {
            limit_zat: policy.limit,
            period_days: policy.period_days,
            delay_days: policy.delay_days,
        }),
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
                has_started: peer.has_started,
            })
            .collect(),
        crowd: pairs::crowd(&dir)?.into(),
        words_confirmed,
        material,
    })
}

pub fn say_my_name(
    seeds: Vec<u8>,
    invite: String,
    state_dir: String,
    name: String,
) -> Result<u32, ZafeError> {
    let me = identity(&seeds)?;
    let invite = JoinInvite::decode(&invite)?;
    let relay = RelayClient::pooled(invite.relay_url.as_str());
    let key = FileKey::derive(&seeds, &invite.vault_id());
    let dir = join::join_dir(&PathBuf::from(state_dir), &invite);
    let told = runtime().block_on(Box::pin(join::say_my_name(
        &relay, &me, &invite, &dir, &key, &name, &mut OsRng,
    )))?;
    Ok(told as u32)
}

pub fn joiner_names(source: VaultSource, change_id: String) -> Result<Vec<SignerName>, ZafeError> {
    let seat = seat(&source)?;
    let claims = seat.joiner_names(&id32(&change_id)?)?;
    let copy = node::state_from_copy(&vault_relay(&seat.material), &seat.material)?;
    Ok(copy.map_or_else(Vec::new, |(state, _)| claims_worth_showing(&state, claims)))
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
