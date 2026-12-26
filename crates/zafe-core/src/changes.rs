use std::{collections::BTreeMap, sync::Arc};

use rand::{CryptoRng, RngCore};
use zafe_bonsai::{
    approve::{approve_move_on, Approval},
    chain::Tip,
    check::{check_move_on, may_stay_behind, plan_move, CheckedMove, MoveTerms, DEEP_BLOCKS},
    keys::SETS_AHEAD,
    members::{sign_keys_ahead, sign_members, sign_ready},
    payment::{self, Coin, PaymentError, Timing},
    rules::{APPROVAL_BLOCKS, SEND_BLOCKS},
    spending::{CoinId, Holds},
    vault::Vault,
    TxId,
};
use zafe_proto::{
    relay::MAX_ENTRY_BYTES,
    version::{self, Format},
    Envelope, IdentityPublic, Kind, LogKey,
};

use crate::{
    chain_access::{ChainServer, Clock, VaultFiles},
    join::{
        compare_with, has_started_with, open_from, seal_to, send_sealed, tell_the_room,
        unless_it_may_answer_later, ChangeMessage, Compared, JoinInvite, Pair, RoomMail,
        MOST_NAME_BYTES, MOST_PEERS, ROOM_PLACES,
    },
    member_keys::{KeyRecord, PolicyTerms, WireKey},
    moves::normalize_relay_url,
    node::{self, NodeError, VaultMaterial, VaultRelay},
    pairs::{self, Crowd},
    payments::{
        note_changes, own_key, refused, AsOf, Desk, Facts, PayError, PaymentStatus, StillFine,
        Tried,
    },
    pq::PqPublic,
    reading::{OwnKey, Reading},
    relay_client::{RelayClient, RelayClientError},
    sas, state_dir,
    vault::{
        formed_message, log_key_hash, move_record, next_label, ChangeSigned, ChangeTerms, Joiner,
        LoggedChange, LoggedPayment, MemberInfo, MoveSet, Purpose, Room, VaultEvent, VaultState,
    },
    zrng::zrng,
};

const NEXT_KEY_CONTEXT: &[u8] = b"Zafe next log key v1";
const NAMES: &str = "names";
const NAMES_ASKED: &str = "names-asked";
const PUT_AWAY: &str = "put-away";
pub const MOST_COMBINED_AT_ONCE: usize = 8;
pub const LEAST_SIGNING_BLOCKS: u32 = APPROVAL_BLOCKS / 4;
const TOLD_OVER: &str = "told-over";
const LOG_OPENED: &str = "log";
const KEYS_AGAIN: &str = "keys-again";
const ROOM_CLEARED: &str = "room-cleared";
const RENEWED: &str = "renewed";
const COMPARED: &str = "compared";
const RENEW_EVERY_SECS: u64 = 12 * 3600;

#[derive(serde::Serialize, serde::Deserialize)]
struct KeptComparison {
    identity: IdentityPublic,
    words: String,
    pq_key: Vec<u8>,
    key_record: [u8; 32],
}

#[cfg(feature = "test-faults")]
pub mod faults {
    use std::sync::Mutex;

    static SPOILED: Mutex<Vec<([u8; 32], [u8; 32])>> = Mutex::new(Vec::new());

    pub fn seal_a_wrong_key(from: [u8; 32], to: [u8; 32]) {
        SPOILED.lock().expect("not poisoned").push((from, to));
    }

    pub(crate) fn is_spoiled(from: &[u8; 32], to: &[u8; 32]) -> bool {
        SPOILED
            .lock()
            .expect("not poisoned")
            .contains(&(*from, *to))
    }
}

#[cfg(not(feature = "test-faults"))]
mod faults {
    pub(crate) fn is_spoiled(_: &[u8; 32], _: &[u8; 32]) -> bool {
        false
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChangeStatus {
    Gathering,
    Formed,
    Approved { sends_at: Option<u32> },
    Done { height: Option<u32> },
    TakenBack,
    Lapsed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeclineAnswer {
    Declined,
    ApprovalStands,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Moving {
    pub change: [u8; 32],
    pub pczts: Vec<Vec<u8>>,
    pub replaces: Vec<TxId>,
    pub seen_at: u32,
    pub logged_at: Option<u64>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tap {
    pub coins: Vec<CoinId>,
    pub is_signed_already: bool,
}

struct Picked {
    moving: Moving,
    set: Option<[u8; 32]>,
    tap: Tap,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChangeRequest {
    pub leaving: Vec<[u8; 32]>,
    pub joining: u16,
    pub threshold: u16,
}

fn names_file(id: &[u8; 32]) -> String {
    format!("{}/{}", change_dir(id), NAMES)
}

pub fn claimed_names(
    files: &VaultFiles,
    id: &[u8; 32],
) -> Result<BTreeMap<[u8; 32], String>, PayError> {
    Ok(files.record(&names_file(id))?.unwrap_or_default())
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Candidate {
    pub identity: IdentityPublic,
    pub compared: Option<Compared>,
    pub has_started: bool,
    pub confirmed: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Fate {
    Mined(u32),
    Alive,
    Gone(u32),
    Over,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Standing {
    Done(Option<u32>),
    Waiting(Option<u32>),
    Over,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BlockerKind {
    Payment,
    TooManyCoins,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BlockerState {
    CanGoOut,
    BeingCancelled,
    Settling,
    CombineCoins,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Blocker {
    pub kind: BlockerKind,
    pub payment: Option<TxId>,
    pub address: Option<String>,
    pub amount: u64,
    pub state: BlockerState,
    pub clear_at: Option<u32>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct InTheWay {
    pub items: Vec<Blocker>,
}

impl InTheWay {
    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    pub fn payments(&self) -> Vec<TxId> {
        self.items.iter().filter_map(|item| item.payment).collect()
    }

    pub fn too_many_coins(&self) -> u64 {
        self.items
            .iter()
            .filter(|item| item.kind == BlockerKind::TooManyCoins)
            .map(|item| item.amount)
            .sum()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChangePreview {
    pub everyone_must_approve: bool,
    pub late_coins_can_follow: bool,
    pub stuck_if_approved: u64,
    pub wait_blocks: u32,
    pub in_the_way: InTheWay,
    pub stuck_at_earlier: Vec<LateCoins>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LateCoins {
    pub set: u32,
    pub address: String,
    pub amount: u64,
    pub holders: usize,
    pub required: u8,
    pub can_sign: bool,
    pub move_payment: Option<TxId>,
}

#[derive(Clone, serde::Serialize, serde::Deserialize)]
struct NextKey {
    epoch: u32,
    key: [u8; 32],
    create_token: Option<String>,
}

fn is_the_one_compared(joiner: &Joiner, compared: &Compared) -> bool {
    compared.key_record == joiner.keys.hash() && compared.pq_key.to_bytes() == joiner.pq_key
}

fn change_dir(id: &[u8; 32]) -> String {
    format!("{}/{}", state_dir::CHANGES, hex::encode(id))
}

fn node_error(error: impl core::fmt::Display) -> PayError {
    PayError::Change(error.to_string())
}

impl Facts {
    fn approved_sets<'a>(&self, state: &VaultState, change: &'a LoggedChange) -> Vec<&'a MoveSet> {
        let required = usize::from(state.vault.required());
        change
            .moves
            .iter()
            .filter(|moves| moves.approvers.len() >= required)
            .collect()
    }

    fn fate(&self, state: &VaultState, payment: &LoggedPayment) -> Fate {
        let live = &payment.live;
        let history = &self.view.history;
        if let Some(height) = history.mined_at(&live.id) {
            return Fate::Mined(height);
        }
        if let Some((spender, at)) = history.spender_of(&live.id, &live.coins) {
            let called_off = self.is_called_off_by(state, &spender, payment);
            return match called_off || at > live.expiry {
                true => Fate::Over,
                false => Fate::Gone(at),
            };
        }
        match self.is_live(live) && !self.known_to().covers(live.expiry) {
            true => Fate::Alive,
            false => Fate::Over,
        }
    }

    fn is_called_off_by(
        &self,
        state: &VaultState,
        spender: &TxId,
        payment: &LoggedPayment,
    ) -> bool {
        let is_another_move = |other: &Arc<LoggedPayment>| {
            other.is_a_move() && other.is_fully_approved() && other.purpose != payment.purpose
        };
        state.records_of(spender).any(is_another_move)
            || self.goes_home_instead(state, spender, &payment.live.id)
    }

    fn goes_home_instead(&self, state: &VaultState, spender: &TxId, id: &TxId) -> bool {
        self.shown(state, spender)
            .is_some_and(|known| known.purpose == Purpose::ToOurselves)
            && state.agreed_to_stop(spender, id)
    }

    fn standing(&self, state: &VaultState, change: &LoggedChange, moves: &MoveSet) -> Standing {
        if moves.payments.is_empty() {
            return Standing::Done(None);
        }
        let payments: Vec<&LoggedPayment> = state.moved_by(moves).map(AsRef::as_ref).collect();
        let fates: Vec<Fate> = payments
            .iter()
            .map(|payment| self.fate(state, payment))
            .collect();
        let mined = fates.iter().filter_map(|fate| match fate {
            Fate::Mined(height) => Some(*height),
            _ => None,
        });
        if let Some(height) = mined.min() {
            return Standing::Done(Some(height));
        }
        let date = |payment: &LoggedPayment| {
            payment
                .live
                .waits
                .then(|| payment.live.expiry.saturating_sub(SEND_BLOCKS))
        };
        let alive = payments
            .iter()
            .zip(&fates)
            .find(|(_, fate)| **fate == Fate::Alive);
        if let Some((payment, _)) = alive {
            return Standing::Waiting(date(payment));
        }
        let taken: Vec<u32> = fates
            .iter()
            .filter_map(|fate| match fate {
                Fate::Gone(at) => Some(*at),
                _ => None,
            })
            .collect();
        let all_taken = taken.len() == fates.len() && payments.len() == moves.payments.len();
        if !all_taken || Self::is_risky(state, &change.terms.leaving) {
            return Standing::Over;
        }
        let sends_at = payments.first().and_then(|payment| date(payment));
        let is_settled = taken.iter().all(|at| self.is_deep(*at))
            && sends_at.is_none_or(|at| self.known_to().covers(at))
            && self.view.is_sure();
        match is_settled {
            true => Standing::Done(None),
            false => Standing::Waiting(sends_at),
        }
    }

    pub(crate) fn has_a_standing_approval(
        &self,
        state: &VaultState,
        change: &LoggedChange,
        who: &[u8; 32],
    ) -> bool {
        let required = usize::from(state.vault.required());
        change
            .moves
            .iter()
            .filter(|moves| {
                let mut approvers = moves.approvers.iter();
                approvers.any(|member| state.author_of(member).as_ref() == Some(who))
            })
            .any(|moves| {
                let is_open = moves.approvers.len() >= required || self.has_time(state, moves);
                is_open && self.standing(state, change, moves) != Standing::Over
            })
    }

    pub(crate) fn was_called_off(&self, state: &VaultState, change: &LoggedChange) -> bool {
        self.approved_sets(state, change).iter().any(|moves| {
            state.moved_by(moves).any(|payment| {
                let live = &payment.live;
                self.view
                    .history
                    .spender_of(&live.id, &live.coins)
                    .is_some_and(|(spender, _)| self.goes_home_instead(state, &spender, &live.id))
            })
        })
    }

    pub(crate) fn settled_set<'a>(
        &self,
        state: &VaultState,
        change: &'a LoggedChange,
    ) -> Option<&'a MoveSet> {
        let approved = self.approved_sets(state, change);
        let standing = |moves: &&&MoveSet| self.standing(state, change, moves);
        let mined = approved
            .iter()
            .find(|moves| matches!(standing(moves), Standing::Done(Some(_))));
        let done = approved
            .iter()
            .find(|moves| matches!(standing(moves), Standing::Done(None)));
        let live = approved
            .iter()
            .find(|moves| matches!(standing(moves), Standing::Waiting(_)));
        mined.or(done).or(live).or(approved.last()).copied()
    }

    pub(crate) fn change_status(&self, state: &VaultState, change: &LoggedChange) -> ChangeStatus {
        let approved = self.approved_sets(state, change);
        let standings: Vec<Standing> = approved
            .iter()
            .map(|moves| self.standing(state, change, moves))
            .collect();
        let mined = standings
            .iter()
            .filter_map(|standing| match standing {
                Standing::Done(Some(height)) => Some(*height),
                _ => None,
            })
            .min();
        if let Some(height) = mined {
            return ChangeStatus::Done {
                height: Some(height),
            };
        }
        if standings.contains(&Standing::Done(None)) {
            return ChangeStatus::Done { height: None };
        }
        let waiting = standings.iter().find_map(|standing| match standing {
            Standing::Waiting(sends_at) => Some(*sends_at),
            _ => None,
        });
        if let Some(sends_at) = waiting {
            return ChangeStatus::Approved { sends_at };
        }
        if !approved.is_empty() {
            ChangeStatus::Lapsed
        } else if change.taken_back {
            ChangeStatus::TakenBack
        } else if change.formed.is_some() {
            ChangeStatus::Formed
        } else {
            ChangeStatus::Gathering
        }
    }

    pub(crate) fn checked_moves(
        &self,
        state: &VaultState,
        who: &impl OwnKey,
        moving: &Moving,
    ) -> Result<CheckedMove, PayError> {
        let change = state
            .change(&moving.change)
            .ok_or(PayError::UnknownChange)?;
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        let replaces = self.still_replaced(state, &moving.replaces);
        let terms = self.move_terms(state, change, moving);
        let as_of = self.as_of(state, change, moving);
        self.view_as_of(state, who, self.current, Some(&change.id), as_of, |view| {
            check_move_on(view, &moving.pczts, &formed.next, &replaces, terms)
                .map_err(PayError::Refused)
        })
    }

    pub(crate) fn as_of(
        &self,
        state: &VaultState,
        change: &LoggedChange,
        moving: &Moving,
    ) -> Option<AsOf> {
        moving.logged_at.map(|index| AsOf {
            index,
            forgets_later_holds: !Self::is_risky(state, &change.terms.leaving),
        })
    }

    fn built_at(&self, state: &VaultState, moving: &Moving) -> u32 {
        let first = moving
            .pczts
            .first()
            .and_then(|pczt| state.payments.get(&move_record(&moving.change, pczt)))
            .map(|payment| &payment.live);
        let Some(live) = first else {
            return self.height();
        };
        let delay = self
            .policy(state)
            .in_force(self.height())
            .map_or(0, |rules| rules.delay.blocks());
        match live.waits {
            true => live
                .expiry
                .saturating_sub(SEND_BLOCKS)
                .saturating_sub(delay)
                .saturating_sub(APPROVAL_BLOCKS),
            false => live.expiry.saturating_sub(self.window.min(APPROVAL_BLOCKS)),
        }
    }

    pub(crate) fn move_terms(
        &self,
        state: &VaultState,
        change: &LoggedChange,
        moving: &Moving,
    ) -> MoveTerms {
        let seen_at = match moving.logged_at {
            Some(_) if !moving.pczts.is_empty() => moving.seen_at.min(self.built_at(state, moving)),
            _ => self.height(),
        };
        let is_whole = Self::is_risky(state, &change.terms.leaving);
        MoveTerms {
            seen_at,
            is_whole,
            one_coin_each: !is_whole,
        }
    }

    fn staying<'a>(state: &'a VaultState, leaving: &[[u8; 32]]) -> Vec<&'a MemberInfo> {
        state
            .descriptor
            .members
            .iter()
            .filter(|member| !leaving.contains(&member.identity.sig_pk))
            .collect()
    }

    pub(crate) fn is_risky(state: &VaultState, leaving: &[[u8; 32]]) -> bool {
        Self::staying(state, leaving).len() < usize::from(state.descriptor.threshold)
    }

    pub(crate) fn may_still_land(&self, payment: &LoggedPayment) -> bool {
        let live = &payment.live;
        let history = &self.view.history;
        let is_wanted = payment.is_fully_approved()
            || (payment.is_cancelled() && self.can_be_cancelled(payment));
        match history
            .mined_at(&live.id)
            .or_else(|| history.spent_elsewhere(&live.id, &live.coins))
        {
            Some(at) => !self.is_deep(at),
            None => is_wanted && self.still_counts(payment) && live.can_be_mined(self.known_to()),
        }
    }

    fn shallow_coins_of_ours(&self, vault: usize) -> Vec<Blocker> {
        let history = &self.view.history;
        history
            .coins_of(vault)
            .into_iter()
            .filter(|coin| !self.is_deep(coin.height))
            .filter(|coin| {
                history.movements.iter().any(|movement| {
                    movement.id.as_ref() == &coin.id.txid && !movement.spends.is_empty()
                })
            })
            .map(|coin| Blocker {
                kind: BlockerKind::Payment,
                payment: Some(TxId::from_bytes(coin.id.txid)),
                address: None,
                amount: coin.value,
                state: BlockerState::Settling,
                clear_at: Some(coin.height.saturating_add(DEEP_BLOCKS)),
            })
            .collect()
    }

    pub(crate) fn may_land(&self, state: &VaultState, vault: usize) -> Vec<Blocker> {
        let payments = self.every_payment(state);
        let mut found: Vec<Blocker> = payments
            .iter()
            .filter_map(|payment| payment.find(|record| self.may_still_land(record)))
            .map(|record| self.blocker_of(record))
            .collect();
        let history = &self.view.history;
        let known: Vec<TxId> = payments
            .iter()
            .filter_map(|payment| payment.find(|record| self.may_still_land(record)))
            .flat_map(|payment| {
                let live = &payment.live;
                let spender = history.spender_of(&live.id, &live.coins);
                [Some(live.id), spender.map(|(id, _)| id)]
            })
            .flatten()
            .collect();
        for coin in self.shallow_coins_of_ours(vault) {
            if !coin.payment.is_some_and(|id| known.contains(&id)) {
                found.push(coin);
            }
        }
        found
    }

    pub(crate) fn has_time(&self, state: &VaultState, moves: &MoveSet) -> bool {
        let Some(first) = state.moved_by(moves).next() else {
            return true;
        };
        let until = self
            .approve_by(state, &first.live)
            .unwrap_or(first.live.expiry);
        until.saturating_sub(self.wait_from()) >= LEAST_SIGNING_BLOCKS
    }

    pub(crate) fn live_set<'a>(
        &self,
        state: &VaultState,
        change: &'a LoggedChange,
    ) -> Option<&'a MoveSet> {
        self.approved_sets(state, change)
            .into_iter()
            .find(|moves| matches!(self.standing(state, change, moves), Standing::Waiting(_)))
    }

    pub(crate) fn blocker_of(&self, payment: &LoggedPayment) -> Blocker {
        let live = &payment.live;
        let history = &self.view.history;
        let settles = history
            .mined_at(&live.id)
            .or_else(|| history.spent_elsewhere(&live.id, &live.coins));
        let is_asked = payment
            .cancel
            .as_ref()
            .is_some_and(|cancel| cancel.asked_by.is_some());
        Blocker {
            kind: BlockerKind::Payment,
            payment: Some(live.id),
            address: None,
            amount: live.values.iter().sum(),
            state: match (settles, is_asked) {
                (Some(_), _) => BlockerState::Settling,
                (None, true) => BlockerState::BeingCancelled,
                (None, false) => BlockerState::CanGoOut,
            },
            clear_at: settles.map(|at| at.saturating_add(DEEP_BLOCKS)),
        }
    }

    pub(crate) fn wait_blocks(&self, state: &VaultState) -> u32 {
        self.policy(state)
            .in_force(self.height())
            .map_or(0, |rules| APPROVAL_BLOCKS + rules.delay.blocks())
    }

    fn deep_money(&self, vault: usize) -> Result<Vec<Coin>, PayError> {
        let height = self.height().saturating_add(1);
        let coins = self.view.history.coins_of(vault);
        let worth = payment::worth_moving(&self.view.chain, &self.vaults[vault], &coins, height)?;
        Ok(worth
            .into_iter()
            .filter(|coin| self.is_deep(coin.height))
            .collect())
    }

    pub(crate) fn in_the_way(
        &self,
        state: &VaultState,
        leaving: &[[u8; 32]],
    ) -> Result<InTheWay, PayError> {
        let mut found = InTheWay::default();
        let sum = |coins: &[Coin]| coins.iter().fold(0u64, |sum, coin| sum + coin.value);
        let here = self.deep_money(self.current)?;
        if Self::is_risky(state, leaving) {
            found.items.extend(self.may_land(state, self.current));
            let mut largest = here;
            largest.sort_by_key(|coin| (std::cmp::Reverse(coin.value), coin.id));
            let fits = payment::most_coins_at_once(self.vault())?.min(largest.len());
            let (moved, left) = largest.split_at(fits);
            if !may_stay_behind(sum(left), sum(moved)) {
                found.items.push(Blocker {
                    kind: BlockerKind::TooManyCoins,
                    payment: None,
                    address: None,
                    amount: sum(left),
                    state: BlockerState::CombineCoins,
                    clear_at: None,
                });
            }
        }
        Ok(found)
    }

    pub(crate) fn stuck_at_earlier(
        &self,
        state: &VaultState,
        leaving: &[[u8; 32]],
    ) -> Result<Vec<LateCoins>, PayError> {
        let staying = Self::staying(state, leaving);
        let holders = |vault: &Vault, members: &[&MemberInfo]| {
            members
                .iter()
                .filter(|member| {
                    vault
                        .members()
                        .iter()
                        .any(|known| known.seed_fingerprint == member.keys.seed_fingerprint)
                })
                .count()
        };
        let everyone: Vec<&MemberInfo> = state.descriptor.members.iter().collect();
        let height = self.height().saturating_add(1);
        let mut stuck = Vec::new();
        for (position, old) in self.vaults[..self.current].iter().enumerate() {
            let needed = usize::from(old.required());
            let after = holders(old, &staying);
            if after >= needed || holders(old, &everyone) < needed {
                continue;
            }
            let coins = self.view.history.coins_of(position);
            let worth = payment::worth_moving(&self.view.chain, old, &coins, height)?;
            let amount = worth.iter().fold(0u64, |sum, coin| sum + coin.value);
            if amount > 0 {
                stuck.push(LateCoins {
                    set: old.set(),
                    address: old.address(),
                    amount,
                    holders: after,
                    required: old.required(),
                    can_sign: false,
                    move_payment: None,
                });
            }
        }
        Ok(stuck)
    }

    pub(crate) fn nothing_in_the_way(
        &self,
        state: &VaultState,
        leaving: &[[u8; 32]],
    ) -> Result<(), PayError> {
        let found = self.in_the_way(state, leaving)?;
        match found.is_empty() {
            true => Ok(()),
            false => Err(PayError::PaymentsInTheWay(found)),
        }
    }

    pub(crate) fn busy<'a>(
        &self,
        state: &'a VaultState,
    ) -> Option<(&'a LoggedChange, ChangeStatus)> {
        let statuses = || {
            state
                .changes
                .iter()
                .map(|change| (change, self.change_status(state, change)))
        };
        statuses()
            .find(|(_, status)| matches!(status, ChangeStatus::Done { .. }))
            .or_else(|| {
                statuses().find(|(_, status)| matches!(status, ChangeStatus::Approved { .. }))
            })
    }

    pub(crate) fn may_act(&self, state: &VaultState, purpose: &Purpose) -> Result<(), PayError> {
        match self.busy(state) {
            None => Ok(()),
            Some((_, ChangeStatus::Done { .. })) => Err(PayError::Moved),
            Some(_) if *purpose == Purpose::ToOurselves => Ok(()),
            Some(_) => Err(PayError::MembersChanging),
        }
    }

    pub(crate) fn may_change_policy(&self, state: &VaultState) -> Result<(), PayError> {
        match self.busy(state) {
            None => Ok(()),
            Some((_, ChangeStatus::Done { .. })) => Err(PayError::Moved),
            Some(_) => Err(PayError::MembersChanging),
        }
    }

    pub(crate) fn may_change(
        &self,
        state: &VaultState,
        me: &[u8; 32],
        material: &VaultMaterial,
        id: &[u8; 32],
    ) -> Result<(), PayError> {
        if self.view.clock == Clock::Ahead {
            return Err(PayError::OffTheClock);
        }
        self.has_read_everything()?;
        let change = state.change(id).ok_or(PayError::UnknownChange)?;
        if change.taken_back {
            return Err(PayError::ChangeTakenBack);
        }
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        if normalize_relay_url(&material.relay.url).as_deref() != Some(&change.terms.relay_url) {
            return Err(node_error(
                "the vault moved to another server since: propose the change again",
            ));
        }
        match self.busy(state) {
            Some((_, ChangeStatus::Done { .. })) => return Err(PayError::Moved),
            Some((other, _)) if other.id != *id => return Err(PayError::MembersChanging),
            _ => {}
        }
        self.nothing_in_the_way(state, &change.terms.leaving)?;
        let (book, tip) = (self.policy(state), self.height());
        let in_force = book.in_force(tip).map(PolicyTerms::from);
        if book.next_start(tip).is_some() {
            return Err(PayError::PolicyChangePending);
        }
        if in_force != change.terms.policy {
            return Err(PayError::PolicyChanged);
        }
        let next = formed.next.vault();
        let needed = usize::from(next.required());
        let all_joined = formed
            .joiners
            .iter()
            .all(|joiner| formed.ready.contains(&joiner.keys.key.0));
        if !all_joined || formed.ready.len() < needed {
            return Err(PayError::NotReady {
                ready: formed.ready.len(),
                needed,
            });
        }
        if change.stays(me) {
            let saved = material
                .next
                .as_ref()
                .is_some_and(|next| next.descriptor == formed.descriptor);
            let mine = formed.descriptor.member(me).map(|member| member.keys.key.0);
            let is_ready = mine.is_some_and(|key| formed.ready.contains(&key));
            if !saved || !is_ready {
                return Err(PayError::SaveFirst);
            }
        }
        Ok(())
    }
}

impl Reading {
    pub(crate) fn my_pk(&self) -> [u8; 32] {
        self.viewer.id
    }

    fn found(&self, id: &[u8; 32]) -> Result<&LoggedChange, PayError> {
        self.state.change(id).ok_or(PayError::UnknownChange)
    }

    pub fn change_status(&self, change: &LoggedChange) -> ChangeStatus {
        self.facts.change_status(&self.state, change)
    }

    pub fn declined(&self, change: &LoggedChange) -> Vec<([u8; 32], u64)> {
        let has_approved =
            |who: &[u8; 32]| self.facts.has_a_standing_approval(&self.state, change, who);
        let mut declined = change.declined.clone();
        declined.retain(|(who, _)| !has_approved(who));
        declined
    }

    pub fn predates_this_phone(&self, height: u32) -> bool {
        if !self.lacks_earlier_logs() {
            return false;
        }
        self.facts
            .view
            .history
            .first_received_by(self.facts.current)
            .is_none_or(|first| height < first)
    }

    pub fn has_moved(&self) -> Option<&LoggedChange> {
        match self.facts.busy(&self.state) {
            Some((change, ChangeStatus::Done { .. })) => Some(change),
            _ => None,
        }
    }
}

impl<S: ChainServer> Desk<'_, S> {
    fn creating_relay(&self) -> RelayClient {
        let token = self
            .relay
            .create_token()
            .or(self.material.relay.create_token.as_deref())
            .map(str::to_owned);
        self.relay.clone().with_create_token(token.as_deref())
    }

    fn relay_of(&self, change: &LoggedChange) -> Result<RelayClient, PayError> {
        let here = normalize_relay_url(&self.material.relay.url);
        if here.as_deref() != Some(change.terms.relay_url.as_str()) {
            return Err(match self.change_status(change) {
                ChangeStatus::Done { .. } => PayError::AskAMember,
                _ => {
                    node_error("the vault moved to another server since: propose the change again")
                }
            });
        }
        Ok(self.creating_relay())
    }

    fn own_record(&self, change: &LoggedChange) -> Result<KeyRecord, PayError> {
        Ok(KeyRecord::of(
            self.me,
            self.facts.vault().network(),
            change.terms.set,
        )?)
    }

    fn confirmed_words(&self, id: &[u8; 32]) -> Result<BTreeMap<[u8; 32], String>, PayError> {
        let name = format!("{}/{}", change_dir(id), state_dir::WORDS_CONFIRMED);
        Ok(self.files.record(&name)?.unwrap_or_default())
    }

    async fn room(&self, id: &[u8; 32]) -> Result<Option<Arc<RoomMail>>, PayError> {
        let change = self.found(id)?;
        let Some(room) = &change.terms.room else {
            return Ok(None);
        };
        let kept = self.rooms.lock().expect("not poisoned").get(id).cloned();
        if let Some(kept) = kept {
            return Ok(Some(kept));
        }
        let relay = self.relay_of(change)?;
        let token = Some(room.join_token);
        let read = Arc::new(RoomMail::read(&relay, self.me, room.label, token).await?);
        self.rooms
            .lock()
            .expect("not poisoned")
            .insert(*id, read.clone());
        Ok(Some(read))
    }

    fn note_refusal(&self, error: PayError, during: &str) {
        tracing::warn!("{during}: {error}");
        if matches!(&error, PayError::Node(error) if node::relay_may_answer_later(error)) {
            *self.refused.lock().expect("not poisoned") = Some(error);
        }
    }

    pub(crate) fn take_refusal(&self) -> Option<PayError> {
        self.refused.lock().expect("not poisoned").take()
    }

    fn forget_room(&self, id: &[u8; 32]) {
        self.rooms.lock().expect("not poisoned").remove(id);
    }

    fn compared_file(id: &[u8; 32]) -> String {
        format!("{}/{COMPARED}", change_dir(id))
    }

    fn kept_candidates(&self, change: &LoggedChange) -> Result<Option<Vec<Candidate>>, PayError> {
        let Some(formed) = &change.formed else {
            return Ok(None);
        };
        let is_ready = |joiner: &Joiner| formed.ready.contains(&joiner.keys.key.0);
        if !formed.joiners.iter().all(is_ready) {
            return Ok(None);
        }
        let kept: Vec<KeptComparison> = self
            .files
            .record(&Self::compared_file(&change.id))?
            .unwrap_or_default();
        let confirmed = self.confirmed_words(&change.id)?;
        let candidate_of = |joiner: &Joiner| {
            let kept = kept.iter().find(|kept| kept.identity == joiner.identity)?;
            Some(Candidate {
                identity: kept.identity,
                has_started: true,
                confirmed: confirmed.get(&kept.identity.sig_pk) == Some(&kept.words),
                compared: Some(Compared {
                    identity: kept.identity,
                    words: kept.words.clone(),
                    pq_key: PqPublic::from_bytes(&kept.pq_key).ok()?,
                    key_record: kept.key_record,
                }),
            })
        };
        Ok(formed.joiners.iter().map(candidate_of).collect())
    }

    fn keep_comparisons(
        &self,
        change: &LoggedChange,
        candidates: &[Candidate],
    ) -> Result<(), PayError> {
        let Some(formed) = &change.formed else {
            return Ok(());
        };
        let name = Self::compared_file(&change.id);
        if self.files.has_record(&name) {
            return Ok(());
        }
        let kept: Option<Vec<KeptComparison>> = formed
            .joiners
            .iter()
            .map(|joiner| {
                candidates
                    .iter()
                    .find(|candidate| candidate.identity == joiner.identity)
                    .and_then(|candidate| candidate.compared.as_ref())
                    .map(|compared| KeptComparison {
                        identity: compared.identity,
                        words: compared.words.clone(),
                        pq_key: compared.pq_key.to_bytes(),
                        key_record: compared.key_record,
                    })
            })
            .collect();
        match kept {
            Some(kept) => Ok(self.files.keep_record(&name, &kept)?),
            None => Ok(()),
        }
    }

    fn named_joiners(change: &LoggedChange) -> Vec<IdentityPublic> {
        change
            .formed
            .iter()
            .flat_map(|formed| &formed.joiners)
            .map(|joiner| joiner.identity)
            .collect()
    }

    pub fn crowd(&self, id: &[u8; 32]) -> Result<Crowd, PayError> {
        Ok(pairs::crowd(&self.files.path().join(change_dir(id)))?)
    }

    pub async fn candidates(&self, id: &[u8; 32]) -> Result<Vec<Candidate>, PayError> {
        let change = self.found(id)?;
        if let Some(kept) = self.kept_candidates(change)? {
            if let Err(error) = self.ask_once_for_names(change, &kept).await {
                tracing::warn!("reading the new members' names: {error}");
            }
            return Ok(kept);
        }
        let (Some(room), Some(mail)) = (&change.terms.room, self.room(id).await?) else {
            return Ok(Vec::new());
        };
        let relay = self.relay_of(change)?;
        let record = self.own_record(change)?.hash();
        let confirmed = self.confirmed_words(id)?;
        let dir = self.files.path().join(change_dir(id));
        let named = Self::named_joiners(change);
        let mut out = Vec::new();
        let mut strangers: Vec<&IdentityPublic> = mail
            .members
            .iter()
            .filter(|member| self.state.descriptor.member(&member.sig_pk).is_none())
            .collect();
        strangers.sort_by_key(|stranger| !named.contains(stranger));
        strangers.truncate(MOST_PEERS);
        for identity in strangers {
            let compared = compare_with(
                &relay,
                self.me,
                (room.label, &mail),
                Pair {
                    change: id,
                    own_record: record,
                    peer: identity,
                    is_named: named.contains(identity),
                },
                &dir,
                self.files.key(),
            )
            .await
            .or_else(unless_it_may_answer_later)?;
            let is_confirmed = compared
                .as_ref()
                .is_some_and(|compared| confirmed.get(&identity.sig_pk) == Some(&compared.words));
            out.push(Candidate {
                identity: *identity,
                has_started: has_started_with(&dir, &identity.sig_pk),
                compared,
                confirmed: is_confirmed,
            });
        }
        if let Err(error) = self.hear_names(change, &mail, &out) {
            tracing::warn!("reading the new members' names: {error}");
        }
        self.keep_comparisons(change, &out)?;
        Ok(out)
    }

    pub fn claimed_names(&self, id: &[u8; 32]) -> Result<BTreeMap<[u8; 32], String>, PayError> {
        claimed_names(self.files, id)
    }

    async fn ask_once_for_names(
        &self,
        change: &LoggedChange,
        kept: &[Candidate],
    ) -> Result<(), PayError> {
        let asked = format!("{}/{NAMES_ASKED}", change_dir(&change.id));
        let names = self.claimed_names(&change.id)?;
        let is_nameless = |joiner: &Candidate| !names.contains_key(&joiner.identity.sig_pk);
        if !kept.iter().any(is_nameless) || self.files.record::<bool>(&asked)?.is_some() {
            return Ok(());
        }
        if let Some(mail) = self.room(&change.id).await? {
            self.hear_names(change, &mail, kept)?;
        }
        Ok(self.files.keep_record(&asked, &true)?)
    }

    fn hear_names(
        &self,
        change: &LoggedChange,
        mail: &RoomMail,
        candidates: &[Candidate],
    ) -> Result<(), PayError> {
        let id = &change.id;
        let named = Self::named_joiners(change);
        let mut known = self.claimed_names(id)?;
        let is_nameless = |candidate: &&Candidate| {
            let is_expected = candidate.confirmed || named.contains(&candidate.identity);
            is_expected
                && candidate.compared.is_some()
                && !known.contains_key(&candidate.identity.sig_pk)
        };
        let nameless: Vec<IdentityPublic> = candidates
            .iter()
            .filter(is_nameless)
            .map(|candidate| candidate.identity)
            .collect();
        if nameless.is_empty() {
            return Ok(());
        }
        let before = known.len();
        for (sender, message) in mail.messages(self.me, id) {
            let ChangeMessage::Name(name) = message else {
                continue;
            };
            if nameless.contains(&sender) && name.len() <= MOST_NAME_BYTES {
                known.entry(sender.sig_pk).or_insert(name);
            }
        }
        if known.len() > before {
            self.files.keep_record(&names_file(id), &known)?;
        }
        Ok(())
    }

    pub async fn dismiss(&self, id: &[u8; 32], stranger: &[u8; 32]) -> Result<(), PayError> {
        let change = self.found(id)?;
        let room = change.terms.room.as_ref().ok_or(PayError::NotFormed)?;
        let is_a_member = self.state.descriptor.member(stranger).is_some();
        let is_named = change.formed.as_ref().is_some_and(|formed| {
            formed
                .joiners
                .iter()
                .any(|joiner| joiner.identity.sig_pk == *stranger)
        });
        if change.author != self.my_pk() || is_a_member || is_named {
            return Err(node_error(
                "only the proposer removes someone from the room, and never a member",
            ));
        }
        self.relay_of(change)?
            .remove(self.me, room.label, *stranger)
            .await
            .map_err(NodeError::from)?;
        self.forget_room(id);
        Ok(())
    }

    async fn open_the_room(&self, room: &Room) -> Result<(), PayError> {
        let relay = self.creating_relay();
        let open = || relay.create_mailbox(self.me, room.label, &room.join_token, ROOM_PLACES);
        let opened = match open().await {
            Err(RelayClientError::StorageFull { detail })
                if detail == zafe_proto::relay::TOO_MANY_VAULTS =>
            {
                self.close_the_rooms_of_changes_that_are_over().await?;
                open().await
            }
            opened => opened,
        };
        Ok(opened.map_err(NodeError::from)?)
    }

    async fn close_the_rooms_of_changes_that_are_over(&self) -> Result<(), PayError> {
        let mine = |change: &&LoggedChange| change.author == self.my_pk() && change.taken_back;
        for change in self.state.changes.iter().filter(mine) {
            let is_over = self.change_status(change) == ChangeStatus::TakenBack;
            if let (Some(room), true) = (&change.terms.room, is_over) {
                self.relay_of(change)?
                    .cancel_setup(self.me, room.label)
                    .await
                    .map_err(NodeError::from)?;
            }
        }
        Ok(())
    }

    async fn keep_the_room(&self, id: &[u8; 32]) -> Result<(), PayError> {
        let change = self.found(id)?;
        let Some(room) = &change.terms.room else {
            return Ok(());
        };
        if change.author != self.my_pk() {
            return Ok(());
        }
        let relay = self.relay_of(change)?;
        let Some(formed) = &change.formed else {
            let name = format!("{}/{RENEWED}", change_dir(id));
            let now = self.facts.now_secs;
            let last: Option<u64> = self.files.record(&name)?;
            if last.is_some_and(|at| at.abs_diff(now) < RENEW_EVERY_SECS) {
                return Ok(());
            }
            relay
                .renew_invite(self.me, room.label)
                .await
                .map_err(NodeError::from)?;
            self.files.keep_record(&name, &now)?;
            return Ok(());
        };
        let everyone_is_ready = formed
            .joiners
            .iter()
            .all(|joiner| formed.ready.contains(&joiner.keys.key.0));
        let name = self.sent_marker(id, ROOM_CLEARED);
        if everyone_is_ready && self.files.record::<bool>(&name)?.is_some() {
            return Ok(());
        }
        let Some(mail) = self.room(id).await? else {
            return Ok(());
        };
        for member in &mail.members {
            let pk = member.sig_pk;
            let belongs = self.state.descriptor.member(&pk).is_some()
                || formed
                    .joiners
                    .iter()
                    .any(|joiner| joiner.identity == *member);
            if !belongs {
                relay
                    .remove(self.me, room.label, pk)
                    .await
                    .map_err(NodeError::from)?;
            }
        }
        if everyone_is_ready {
            self.files.keep_record(&name, &true)?;
        }
        Ok(())
    }

    pub async fn keep_rooms(&self) {
        let open: Vec<[u8; 32]> = self
            .state
            .changes
            .iter()
            .filter(|change| {
                matches!(
                    self.change_status(change),
                    ChangeStatus::Gathering | ChangeStatus::Formed
                )
            })
            .map(|change| change.id)
            .collect();
        for id in open {
            if let Err(error) = Box::pin(self.keep_the_room(&id)).await {
                self.note_refusal(error, "keeping the room of a change");
            }
        }
    }

    pub async fn confirm_words(
        &mut self,
        id: &[u8; 32],
        joiner: &[u8; 32],
        words: &str,
    ) -> Result<(), PayError> {
        let candidates = Box::pin(self.candidates(id)).await?;
        let compared = candidates
            .iter()
            .find(|candidate| candidate.identity.sig_pk == *joiner)
            .and_then(|candidate| candidate.compared.as_ref())
            .ok_or(PayError::WordsNotConfirmed(*joiner))?;
        if sas::normalize(words) != compared.words {
            return Err(PayError::WordsDiffer);
        }
        let mut confirmed = self.confirmed_words(id)?;
        confirmed.insert(*joiner, compared.words.clone());
        let name = format!("{}/{}", change_dir(id), state_dir::WORDS_CONFIRMED);
        Ok(self.files.keep_record(&name, &confirmed)?)
    }

    fn compared_with_all(
        &self,
        change: &LoggedChange,
        candidates: &[Candidate],
    ) -> Result<(), PayError> {
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        for joiner in &formed.joiners {
            let pk = joiner.identity.sig_pk;
            let candidate = candidates
                .iter()
                .find(|candidate| candidate.identity == joiner.identity)
                .filter(|candidate| candidate.confirmed)
                .ok_or(PayError::WordsNotConfirmed(pk))?;
            let is_the_same = candidate
                .compared
                .as_ref()
                .is_some_and(|compared| is_the_one_compared(joiner, compared));
            if !is_the_same {
                return Err(PayError::NotThePersonCompared(pk));
            }
        }
        Ok(())
    }

    pub async fn propose_change<R: RngCore + CryptoRng>(
        &mut self,
        request: ChangeRequest,
        rng: &mut R,
    ) -> Result<[u8; 32], PayError> {
        self.facts.may_change_policy(&self.state)?;
        self.facts.has_read_everything()?;
        self.nothing_in_the_way(&request.leaving)?;
        let proposed = self
            .state
            .changes
            .iter()
            .filter(|change| change.author == self.my_pk())
            .count();
        if proposed >= crate::vault::MOST_PROPOSALS_EACH as usize {
            return Err(PayError::TooManyProposals);
        }
        Box::pin(self.catch_up_sets(rng)).await?;
        let (book, tip) = (self.rule_book(), self.facts.height());
        if book.next_start(tip).is_some() {
            return Err(PayError::PolicyChangePending);
        }
        let relay_url = normalize_relay_url(&self.material.relay.url)
            .ok_or_else(|| node_error("the vault's server has no usable address"))?;
        let room = match request.joining {
            0 => None,
            _ => {
                let mut room = Room {
                    label: [0; 16],
                    join_token: [0; 32],
                };
                rng.fill_bytes(&mut room.label);
                rng.fill_bytes(&mut room.join_token);
                self.open_the_room(&room).await?;
                Some(room)
            }
        };
        let terms = ChangeTerms {
            set: self.state.sets_used.saturating_add(1),
            threshold: request.threshold,
            leaving: request.leaving,
            joining: request.joining,
            relay_url,
            room,
            policy: book.in_force(tip).map(PolicyTerms::from),
        };
        let id = terms.id(&self.state.vault_hash).map_err(node_error)?;
        let event = VaultEvent::ChangeProposed {
            terms,
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::Always, rng).await?;
        if request.joining == 0 {
            Box::pin(self.form(&id, rng)).await?;
        }
        Ok(id)
    }

    pub fn invite(&self, id: &[u8; 32]) -> Result<Option<JoinInvite>, PayError> {
        let change = self.found(id)?;
        let descriptor = &self.state.descriptor;
        let members = descriptor.members.len() - change.terms.leaving.len()
            + usize::from(change.terms.joining);
        Ok(change.terms.room.as_ref().map(|room| JoinInvite {
            relay_url: change.terms.relay_url.clone(),
            room: room.label,
            join_token: room.join_token,
            change: *id,
            proposer: change.author,
            network: descriptor.network.clone(),
            name: descriptor.name.clone(),
            threshold: change.terms.threshold,
            members: members as u16,
            set: change.terms.set,
            policy: change.terms.policy,
        }))
    }

    fn next_log_key<R: RngCore + CryptoRng>(
        &self,
        id: &[u8; 32],
        afresh: bool,
        rng: &mut R,
    ) -> Result<LogKey, PayError> {
        let name = format!("{}/{}", change_dir(id), state_dir::NEXT_LOG_KEY);
        let epoch = self.state.descriptor.epoch.saturating_add(1);
        let fresh = LogKey::generate(epoch, rng);
        match afresh {
            true => self.files.keep_record(&name, fresh.as_bytes())?,
            false => self.files.keep_record_once(&name, fresh.as_bytes())?,
        }
        let saved: [u8; 32] = self
            .files
            .record(&name)?
            .ok_or_else(|| node_error("the new log key can't be read back"))?;
        Ok(LogKey::from_bytes(epoch, saved))
    }

    fn joined<R: RngCore + CryptoRng>(
        &self,
        change: &LoggedChange,
        joiners: Vec<Joiner>,
        key: &LogKey,
        rng: &mut R,
    ) -> Result<VaultEvent, PayError> {
        let id = &change.id;
        let next_key = NextKey {
            epoch: key.epoch,
            key: *key.as_bytes(),
            create_token: self.material.relay.create_token.clone(),
        };
        let mut keys = Vec::new();
        for member in &self.state.descriptor.members {
            let pk = member.identity.sig_pk;
            if !change.terms.leaving.contains(&pk) {
                keys.push((pk, self.seal_key(id, member, &next_key, rng)?));
            }
        }
        let index = self.state.applied;
        let (_, next_hash, _) = self
            .state
            .next_vault(index, id, &joiners)
            .map_err(|error| PayError::Node(NodeError::Invalid(error)))?;
        let key_hash = log_key_hash(key);
        let vouch = self.me.sign(&formed_message(id, &next_hash, &key_hash));
        Ok(VaultEvent::ChangeJoined {
            change: *id,
            joiners,
            log_key_hash: key_hash,
            keys,
            vouch: vouch.to_vec(),
            at: self.facts.now_secs,
        })
    }

    async fn form<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        rng: &mut R,
    ) -> Result<(), PayError> {
        let change = self.found(id)?.clone();
        if change.formed.is_some() || change.taken_back || change.author != self.my_pk() {
            return Ok(());
        }
        let mut joiners = Vec::new();
        if change.terms.room.is_some() {
            let candidates = Box::pin(self.candidates(id)).await?;
            let confirmed: Vec<&Compared> = candidates
                .iter()
                .filter(|candidate| candidate.confirmed)
                .filter_map(|candidate| candidate.compared.as_ref())
                .collect();
            if confirmed.len() != usize::from(change.terms.joining) {
                return Ok(());
            }
            let Some(mail) = self.room(id).await? else {
                return Ok(());
            };
            let messages = mail.messages(self.me, id);
            for compared in confirmed {
                let record = messages.iter().find_map(|(sender, message)| match message {
                    ChangeMessage::Keys(record)
                        if *sender == compared.identity
                            && record.hash() == compared.key_record
                            && record.set == change.terms.set =>
                    {
                        Some(record.clone())
                    }
                    _ => None,
                });
                let Some(keys) = record else {
                    return Ok(());
                };
                joiners.push(Joiner {
                    identity: compared.identity,
                    pq_key: compared.pq_key.to_bytes(),
                    keys,
                });
            }
        }
        let relay = self.relay_of(&change)?.with_log_cache(None);
        for afresh in [false, true] {
            let key = self.next_log_key(id, afresh, rng)?;
            let event = self.joined(&change, joiners.clone(), &key, rng)?;
            let mut ahead = self.state.clone();
            ahead
                .apply(ahead.applied, self.my_pk(), event.clone())
                .map_err(|error| PayError::Node(NodeError::Invalid(error)))?;
            let formed = ahead
                .change(id)
                .and_then(|change| change.formed.clone())
                .ok_or(PayError::NotFormed)?;
            node::open_next_log(&relay, self.me, &formed.descriptor, &key, rng).await?;
            let opened = Box::pin(node::read_next_log(
                &relay,
                self.me,
                &formed.descriptor,
                &key,
            ))
            .await;
            match opened {
                Ok(_) => {
                    let still_fine = StillFine::Forming(&event, &formed.vault_hash);
                    return self.append(&event, still_fine, rng).await;
                }
                Err(error) if afresh => return Err(error.into()),
                Err(error) => tracing::warn!("opening the new members' log again: {error}"),
            }
        }
        Ok(())
    }

    fn open_key(&self, change: &LoggedChange, from: &[u8; 32], sealed: &[u8]) -> Option<NextKey> {
        let formed = change.formed.as_ref()?;
        let sender = self.state.descriptor.member(from)?.identity;
        let context = [NEXT_KEY_CONTEXT, change.id.as_slice()].concat();
        let next_key = Envelope::from_bytes(sealed)
            .ok()
            .and_then(|envelope| envelope.open(self.me, &sender).ok())
            .and_then(|inner| open_from(self.me, &sender, &context_id(&context), &inner))
            .and_then(|plain| version::decode::<NextKey>(Format::ChangeFile, &plain).ok())?;
        let key = LogKey::from_bytes(next_key.epoch, next_key.key);
        (log_key_hash(&key) == formed.log_key_hash).then_some(next_key)
    }

    fn next_key(&self, change: &LoggedChange) -> Result<NextKey, PayError> {
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        let me = self.my_pk();
        if !formed.keys.iter().any(|(pk, _)| *pk == me) {
            return Err(PayError::NotStaying);
        }
        let first = formed
            .keys
            .iter()
            .filter(|(pk, _)| *pk == me)
            .map(|(_, sealed)| (&change.author, sealed));
        let again = formed
            .sent_again
            .iter()
            .filter(|sent| sent.to == me)
            .map(|sent| (&sent.from, &sent.sealed));
        first
            .chain(again)
            .find_map(|(from, sealed)| self.open_key(change, from, sealed))
            .ok_or(PayError::WrongLogKey)
    }

    fn seal_key<R: RngCore + CryptoRng>(
        &self,
        id: &[u8; 32],
        member: &crate::vault::MemberInfo,
        next_key: &NextKey,
        rng: &mut R,
    ) -> Result<Vec<u8>, PayError> {
        let spoiled = NextKey {
            key: next_key.key.map(|byte| !byte),
            ..next_key.clone()
        };
        let is_spoiled = faults::is_spoiled(&self.my_pk(), &member.identity.sig_pk);
        let next_key = if is_spoiled { &spoiled } else { next_key };
        let plain = version::encode(Format::ChangeFile, next_key).map_err(NodeError::from)?;
        let pq_key = PqPublic::from_bytes(&member.pq_key).map_err(node_error)?;
        let context = [NEXT_KEY_CONTEXT, id.as_slice()].concat();
        let inner = seal_to(
            self.me,
            &member.identity,
            &pq_key,
            &context_id(&context),
            &plain,
            rng,
        );
        Envelope::sealed(
            self.me,
            &member.identity,
            self.material.label(),
            0,
            Kind::Change,
            &inner,
            rng,
        )
        .and_then(|envelope| envelope.to_bytes())
        .map_err(|error| node_error(format!("{error:?}")))
    }

    async fn send_keys_again<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        rng: &mut R,
    ) -> Result<(), PayError> {
        let change = self.found(id)?.clone();
        let me = self.my_pk();
        let Some(formed) = &change.formed else {
            return Ok(());
        };
        let key_of = |pk: &[u8; 32]| formed.descriptor.member(pk).map(|member| member.keys.key.0);
        let is_ready = |pk: &[u8; 32]| key_of(pk).is_some_and(|key| formed.ready.contains(&key));
        if change.author == me || !change.stays(&me) || !is_ready(&me) {
            return Ok(());
        }
        let Ok(next_key) = self.next_key(&change) else {
            return Ok(());
        };
        let marker = self.sent_marker(id, KEYS_AGAIN);
        if self.files.record::<bool>(&marker)?.is_none() {
            let mut keys = Vec::new();
            for member in &self.state.descriptor.members {
                let pk = member.identity.sig_pk;
                let already = formed
                    .sent_again
                    .iter()
                    .any(|sent| sent.to == pk && sent.from == me);
                if pk != me && change.stays(&pk) && !is_ready(&pk) && !already {
                    keys.push((pk, self.seal_key(id, member, &next_key, rng)?));
                }
            }
            if !keys.is_empty() {
                let event = VaultEvent::ChangeKey { change: *id, keys };
                self.append(&event, StillFine::Always, rng).await?;
            }
            self.files.keep_record(&marker, &true)?;
        }
        let Some(room) = &change.terms.room else {
            return Ok(());
        };
        let relay = self.relay_of(&change)?;
        for joiner in &formed.joiners {
            let name = format!("{KEYS_AGAIN}-{}", hex::encode(joiner.identity.sig_pk));
            let marker = self.sent_marker(id, &name);
            let waits = !formed.ready.contains(&joiner.keys.key.0);
            if !waits || self.files.record::<bool>(&marker)?.is_some() {
                continue;
            }
            let pq_key = PqPublic::from_bytes(&joiner.pq_key).map_err(node_error)?;
            let message = ChangeMessage::Formed {
                terms: change.terms.clone(),
                descriptor: Box::new(formed.descriptor.clone()),
                log_key_epoch: next_key.epoch,
                log_key: next_key.key,
                create_token: next_key.create_token.clone(),
                vouch: formed.vouch.clone(),
            };
            let to = (&joiner.identity, &pq_key);
            send_sealed(&relay, self.me, room.label, id, to, &message, rng).await?;
            self.files.keep_record(&marker, &true)?;
        }
        Ok(())
    }

    pub async fn next_material(&self, id: &[u8; 32]) -> Result<VaultMaterial, PayError> {
        let change = self.found(id)?;
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        let next_key = self.next_key(change)?;
        let key = LogKey::from_bytes(next_key.epoch, next_key.key);
        let descriptor = &formed.descriptor;
        own_key(formed.next.vault(), &self.seed)?;
        let relay = self.relay_of(change)?;
        Box::pin(node::read_next_log(&relay, self.me, descriptor, &key)).await?;
        let next = VaultMaterial {
            descriptor: descriptor.clone(),
            log_key_epoch: key.epoch,
            log_key: *key.as_bytes(),
            relay: VaultRelay {
                url: change.terms.relay_url.clone(),
                label: next_label(&key),
                create_token: next_key.create_token,
            },
            policies: descriptor.policies().map_err(node_error)?,
            next: None,
            before: None,
        };
        Ok(self.material.with_next(next))
    }

    pub async fn ready<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        backed_up_at: u64,
        rng: &mut R,
    ) -> Result<(), PayError> {
        let change = self.found(id)?.clone();
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        let next = self
            .material
            .next
            .as_deref()
            .filter(|next| next.descriptor == formed.descriptor)
            .filter(|next| log_key_hash(&next.log_key()) == formed.log_key_hash)
            .ok_or(PayError::SaveFirst)?;
        let signature = sign_ready(
            &self.seed,
            formed.next.vault(),
            &formed.vault_hash,
            &formed.log_key_hash,
        )?;
        let relay = self.relay_of(&change)?;
        Box::pin(node::attest_backup(
            &relay,
            self.me,
            next,
            backed_up_at,
            rng,
        ))
        .await?;
        if formed.ready.contains(&signature.member) {
            return Ok(());
        }
        let event = VaultEvent::ChangeReady {
            change: *id,
            member: WireKey(signature.member),
            signature: signature.signature,
        };
        self.append(&event, StillFine::Always, rng).await
    }

    fn sent_marker(&self, id: &[u8; 32], what: &str) -> String {
        format!("{}/{}/{what}", change_dir(id), state_dir::SENT)
    }

    async fn serve_joiners<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        rng: &mut R,
    ) -> Result<(), PayError> {
        let change = self.found(id)?.clone();
        let Some(formed) = &change.formed else {
            return Ok(());
        };
        let relay = self.relay_of(&change)?;
        if change.author == self.my_pk() {
            let next_key = self.next_key(&change)?;
            let key = LogKey::from_bytes(next_key.epoch, next_key.key);
            let opened = self.sent_marker(id, LOG_OPENED);
            if self.files.record::<bool>(&opened)?.is_none() {
                node::open_next_log(&relay, self.me, &formed.descriptor, &key, rng).await?;
                Box::pin(node::read_next_log(
                    &relay,
                    self.me,
                    &formed.descriptor,
                    &key,
                ))
                .await?;
                self.files.keep_record(&opened, &true)?;
            }
            if let Some(room) = &change.terms.room {
                for joiner in &formed.joiners {
                    let marker = self.sent_marker(id, &hex::encode(joiner.identity.sig_pk));
                    if self.files.record::<bool>(&marker)?.is_some() {
                        continue;
                    }
                    let pq_key = PqPublic::from_bytes(&joiner.pq_key).map_err(node_error)?;
                    let is_spoiled = faults::is_spoiled(&self.my_pk(), &joiner.identity.sig_pk);
                    let message = ChangeMessage::Formed {
                        terms: change.terms.clone(),
                        descriptor: Box::new(formed.descriptor.clone()),
                        log_key_epoch: next_key.epoch,
                        log_key: match is_spoiled {
                            true => next_key.key.map(|byte| !byte),
                            false => next_key.key,
                        },
                        create_token: next_key.create_token.clone(),
                        vouch: formed.vouch.clone(),
                    };
                    let to = (&joiner.identity, &pq_key);
                    send_sealed(&relay, self.me, room.label, id, to, &message, rng).await?;
                    self.files.keep_record(&marker, &true)?;
                }
            }
        }
        let waiting = formed
            .joiners
            .iter()
            .any(|joiner| !formed.ready.contains(&joiner.keys.key.0));
        if !waiting {
            return Ok(());
        }
        let Some(mail) = self.room(id).await? else {
            return Ok(());
        };
        for (sender, message) in mail.messages(self.me, id) {
            let ChangeMessage::Ready { signature } = message else {
                continue;
            };
            let joiner = formed
                .joiners
                .iter()
                .find(|joiner| joiner.identity == sender)
                .filter(|joiner| !formed.ready.contains(&joiner.keys.key.0));
            let Some(joiner) = joiner else {
                continue;
            };
            let event = VaultEvent::ChangeReady {
                change: *id,
                member: joiner.keys.key,
                signature,
            };
            if let Err(error) = self.append(&event, StillFine::Always, rng).await {
                self.note_refusal(error, "noting that a new member is ready");
            }
        }
        Ok(())
    }

    async fn top_up_keys<R: RngCore + CryptoRng>(&mut self, rng: &mut R) -> Result<(), PayError> {
        let vault = self.facts.vault().clone();
        let fingerprint = self.seed.fingerprint();
        let reaches = vault
            .set()
            .saturating_add(self.state.keys_ahead.reaches(&fingerprint, vault.set()));
        let wanted = self.state.sets_used.saturating_add(SETS_AHEAD);
        if reaches >= wanted || self.has_moved().is_some() {
            return Ok(());
        }
        let mut first_set = reaches.saturating_add(1);
        while first_set <= wanted {
            let last = wanted.min(first_set.saturating_add(SETS_AHEAD - 1));
            let keys = (first_set..=last)
                .map(|set| self.seed.member_key(vault.network(), set))
                .collect::<Result<Vec<_>, _>>()?;
            let signature = sign_keys_ahead(
                &self.seed,
                vault.network(),
                vault.set(),
                &self.state.vault_hash,
                &keys,
            )?;
            let event = VaultEvent::KeysAhead {
                first_set,
                keys: keys.iter().map(|key| WireKey(key.public_key)).collect(),
                signature: signature.signature,
            };
            self.append(&event, StillFine::Always, rng).await?;
            first_set = last.saturating_add(1);
        }
        Ok(())
    }

    pub(crate) async fn tend_changes<R: RngCore + CryptoRng>(
        &mut self,
        rng: &mut R,
    ) -> Result<(), PayError> {
        let open: Vec<([u8; 32], bool)> = self
            .state
            .changes
            .iter()
            .filter(|change| {
                matches!(
                    self.change_status(change),
                    ChangeStatus::Gathering | ChangeStatus::Formed
                )
            })
            .map(|change| (change.id, change.formed.is_some()))
            .collect();
        self.keep_rooms().await;
        if let Err(error) = Box::pin(self.tell_rooms_what_is_over()).await {
            self.note_refusal(error, "telling a new member that a change is over");
        }
        if let Err(error) = Box::pin(self.catch_up_sets(rng)).await {
            tracing::warn!("noting the set numbers an earlier vault used: {error}");
        }
        for (id, is_formed) in open {
            if is_formed {
                if let Err(error) = Box::pin(self.send_keys_again(&id, rng)).await {
                    self.note_refusal(error, "sending the new log key again");
                }
            }
            let tended = if is_formed {
                Box::pin(self.serve_joiners(&id, rng)).await
            } else if self.found(&id)?.author == self.my_pk() {
                Box::pin(self.form(&id, rng)).await
            } else {
                Box::pin(self.candidates(&id)).await.map(drop)
            };
            if let Err(error) = tended {
                self.note_refusal(error, "a change of members");
            }
        }
        self.top_up_keys(rng).await
    }

    fn seen_at(&self, moves: &[u8; 32]) -> u32 {
        self.facts
            .moves_seen
            .get(moves)
            .copied()
            .unwrap_or(self.facts.height())
    }

    fn sign_moves(&self, change: &LoggedChange, moving: &Moving) -> Result<ChangeSigned, PayError> {
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        let replaces = &self.facts.still_replaced(&self.state, &moving.replaces);
        let terms = self.facts.move_terms(&self.state, change, moving);
        let current = self.facts.current;
        let as_of = self.facts.as_of(&self.state, change, moving);
        let approvals: Vec<Approval> = self.facts.view_as_of(
            &self.state,
            &self.seed,
            current,
            Some(&change.id),
            as_of,
            |view| {
                approve_move_on(
                    view,
                    &moving.pczts,
                    &formed.next,
                    replaces,
                    terms,
                    &self.seed,
                )
                .map_err(refused)
            },
        )?;
        let ids: Vec<TxId> = approvals.iter().map(|approval| approval.payment).collect();
        let statement = sign_members(
            &self.seed,
            self.facts.vault(),
            &self.state.vault_hash,
            &formed.vault_hash,
            &ids,
        )?;
        Ok(ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(Approval::encode).collect(),
        })
    }

    fn is_being_cancelled(&self, coin: &CoinId) -> bool {
        self.facts
            .live(&self.state)
            .iter()
            .any(|live| live.stays_out_of_moves && live.coins.contains(coin))
    }

    fn pick(&self, change: &LoggedChange) -> Result<Picked, PayError> {
        let me = self.my_id()?;
        let coins_of = |checked: &CheckedMove| -> Vec<CoinId> {
            checked
                .payments
                .iter()
                .flat_map(|payment| payment.coins.clone())
                .collect()
        };
        let mut sets: Vec<&MoveSet> = change.moves.iter().collect();
        sets.sort_by_key(|moves| (std::cmp::Reverse(moves.approvers.len()), moves.index));
        let mut signed = None;
        for moves in sets {
            if !self.facts.has_time(&self.state, moves) {
                continue;
            }
            let moving = Moving {
                change: change.id,
                pczts: self.pczts_of(moves),
                replaces: moves.replaces.clone(),
                seen_at: self.seen_at(&moves.id),
                logged_at: Some(moves.index),
            };
            let Ok(checked) = self.facts.checked_moves(&self.state, &self.seed, &moving) else {
                continue;
            };
            let is_signed_already = moves.approvers.contains(&me);
            let mut coins = coins_of(&checked);
            coins.retain(|coin| !checked.gone.contains(coin) && !self.is_being_cancelled(coin));
            let picked = Picked {
                moving,
                set: Some(moves.id),
                tap: Tap {
                    coins,
                    is_signed_already,
                },
            };
            if !is_signed_already {
                return Ok(picked);
            }
            signed.get_or_insert(picked);
        }
        if let Some(picked) = signed {
            return Ok(picked);
        }
        let (pczts, replaces) = self.build_moves(change)?;
        let moving = Moving {
            change: change.id,
            pczts,
            replaces,
            seen_at: self.facts.height(),
            logged_at: None,
        };
        let checked = self.facts.checked_moves(&self.state, &self.seed, &moving)?;
        Ok(Picked {
            moving,
            set: None,
            tap: Tap {
                coins: coins_of(&checked),
                is_signed_already: false,
            },
        })
    }

    pub fn tap(&self, id: &[u8; 32]) -> Result<Tap, PayError> {
        Ok(self.pick(self.found(id)?)?.tap)
    }
}

impl Reading {
    pub fn settled_set(&self, change: &LoggedChange) -> Option<&MoveSet> {
        let settled = self.facts.settled_set(&self.state, change)?;
        self.state
            .change(&change.id)?
            .moves
            .iter()
            .find(|moves| moves.id == settled.id)
    }

    pub fn coins_now(&self) -> Vec<Coin> {
        self.facts.coins()
    }

    pub fn sent_from_here(&self, payment: &TxId) -> bool {
        let holds_it = self.files.ready(payment).is_ok_and(|kept| kept.is_some());
        let is_noted = self
            .state
            .payment(payment)
            .is_some_and(|logged| logged.sent.is_some());
        self.files.was_sent(payment) || (holds_it && is_noted)
    }

    pub fn lacks_earlier_logs(&self) -> bool {
        self.is_unread || self.earlier.len() < self.state.earlier.len()
    }

    pub fn seat_since(&self) -> Option<u32> {
        let facts = &self.facts;
        self.lacks_earlier_logs()
            .then(|| facts.view.history.first_received_by(facts.current))
            .flatten()
    }
}

impl<S: ChainServer> Desk<'_, S> {
    fn sets_used_before(&self) -> u32 {
        self.earlier
            .iter()
            .map(|earlier| earlier.sets_used)
            .max()
            .unwrap_or(0)
    }

    async fn catch_up_sets<R: RngCore + CryptoRng>(&mut self, rng: &mut R) -> Result<(), PayError> {
        let up_to = self
            .sets_used_before()
            .min(self.state.descriptor.sets_limit);
        if self.state.sets_used < up_to {
            let event = VaultEvent::SetsUsed { up_to };
            self.append(&event, StillFine::Always, rng).await?;
        }
        Ok(())
    }

    fn build_moves(&self, change: &LoggedChange) -> Result<(Vec<Vec<u8>>, Vec<TxId>), PayError> {
        let formed = change.formed.as_ref().ok_or(PayError::NotFormed)?;
        let current = self.facts.current;
        let (coins, replaced) = self.facts.view_without(
            &self.state,
            &self.seed,
            current,
            Some(&change.id),
            |view| Ok(plan_move(view)),
        )?;
        let delay = self.rules().map(|rules| rules.delay);
        let timing = Timing {
            tip: Tip {
                height: match delay {
                    Some(_) => self.facts.wait_from(),
                    None => self.facts.height(),
                },
                ..self.facts.view.tip
            },
            window: self.facts.window.min(APPROVAL_BLOCKS),
            delay,
        };
        let (chain, from, to) = (
            &self.facts.view.chain,
            self.facts.vault(),
            formed.next.vault(),
        );
        let built = match Facts::is_risky(&self.state, &change.terms.leaving) {
            true => payment::propose_whole_move(chain, from, to, &coins, &timing, &mut zrng())
                .map(|whole| vec![whole]),
            false => payment::propose_move(chain, from, to, &coins, &timing, &mut zrng()),
        };
        let proposals = match built {
            Ok(proposals) => proposals,
            Err(PaymentError::NoCoins) => Vec::new(),
            Err(error) => return Err(error.into()),
        };
        let moved: Vec<_> = proposals
            .iter()
            .flat_map(|proposal| proposal.coins.clone())
            .collect();
        let given_up = self.given_up();
        let mut replaces: Vec<TxId> = replaced
            .iter()
            .filter(|payment| payment.shares_a_coin(&moved))
            .map(|payment| payment.id)
            .collect();
        for payment in self.shown_payments() {
            let id = payment.live.id;
            let is_new = given_up.contains(&id) && !replaces.contains(&id);
            if is_new && payment.live.shares_a_coin(&moved) {
                replaces.push(id);
            }
        }
        replaces.retain(|id| proposals.iter().all(|proposal| proposal.id != *id));
        let pczts = proposals
            .into_iter()
            .map(|proposal| proposal.pczt)
            .collect();
        Ok((pczts, replaces))
    }
}

impl Reading {
    pub fn in_the_way(&self, leaving: &[[u8; 32]]) -> Result<InTheWay, PayError> {
        self.facts.in_the_way(&self.state, leaving)
    }

    pub fn stuck_at_earlier(&self, leaving: &[[u8; 32]]) -> Result<Vec<LateCoins>, PayError> {
        self.facts.stuck_at_earlier(&self.state, leaving)
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub fn preview_change(&self, request: &ChangeRequest) -> Result<ChangePreview, PayError> {
        self.facts.has_read_everything()?;
        let old = &self.state.descriptor;
        let staying = Facts::staying(&self.state, &request.leaving).len();
        let size = staying + usize::from(request.joining);
        let can_follow = !Facts::is_risky(&self.state, &request.leaving);
        let stuck = match can_follow {
            true => 0,
            false => {
                let all: u64 = self.coins_now().iter().map(|coin| coin.value).sum();
                let mut moved: Vec<u64> =
                    self.would_move()?.iter().map(|coin| coin.value).collect();
                moved.truncate(payment::most_coins_at_once(self.facts.vault())?);
                all.saturating_sub(moved.iter().sum())
            }
        };
        Ok(ChangePreview {
            everyone_must_approve: usize::from(request.threshold) == size
                && usize::from(old.threshold) != old.members.len(),
            late_coins_can_follow: can_follow,
            stuck_if_approved: stuck,
            wait_blocks: self.facts.wait_blocks(&self.state),
            in_the_way: self.in_the_way(&request.leaving)?,
            stuck_at_earlier: self.stuck_at_earlier(&request.leaving)?,
        })
    }

    async fn tell_rooms_what_is_over(&self) -> Result<(), PayError> {
        let ended: Vec<(LoggedChange, ChangeMessage)> = self
            .state
            .changes
            .iter()
            .filter(|change| change.terms.room.is_some())
            .filter_map(|change| {
                let is_done = matches!(self.change_status(change), ChangeStatus::Done { .. });
                let is_over = change.taken_back || self.has_moved().is_some();
                match (is_done, is_over) {
                    (true, _) => Some((change.clone(), ChangeMessage::Done)),
                    (false, true) => Some((change.clone(), ChangeMessage::Over)),
                    (false, false) => None,
                }
            })
            .collect();
        for (change, message) in ended {
            let marker = self.sent_marker(&change.id, TOLD_OVER);
            let Some(room) = &change.terms.room else {
                continue;
            };
            if self.files.record::<bool>(&marker)?.is_some() {
                continue;
            }
            let relay = self.relay_of(&change)?;
            relay
                .join(self.me, room.label, room.join_token)
                .await
                .map_err(NodeError::from)?;
            tell_the_room(&relay, self.me, room.label, &message).await?;
            self.files.keep_record(&marker, &true)?;
        }
        Ok(())
    }
}

impl Reading {
    pub fn is_in_effect(&self) -> bool {
        if self.state.descriptor.previous.is_none() || self.before.is_some() {
            return true;
        }
        let history = &self.facts.view.history;
        history
            .coins
            .iter()
            .filter(|(owner, _)| *owner == self.facts.current)
            .any(|(_, coin)| {
                let came_from_us = history.movements.iter().any(|movement| {
                    movement.id.as_ref() == &coin.id.txid && !movement.spends.is_empty()
                });
                came_from_us || self.facts.is_deep(coin.height)
            })
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub fn put_away(&self, id: &[u8; 32]) -> Result<(), PayError> {
        let change = self.found(id)?;
        let status = self.change_status(change);
        if !matches!(status, ChangeStatus::Lapsed | ChangeStatus::TakenBack) {
            return Err(node_error("only a change that is over is put away"));
        }
        let name = format!("{}/{}", change_dir(id), PUT_AWAY);
        Ok(self.files.keep_record(&name, &true)?)
    }
}

impl Reading {
    pub fn is_put_away(&self, id: &[u8; 32]) -> bool {
        let name = format!("{}/{}", change_dir(id), PUT_AWAY);
        matches!(self.files.record::<bool>(&name), Ok(Some(true)))
    }

    pub fn was_called_off(&self, change: &LoggedChange) -> bool {
        self.facts.was_called_off(&self.state, change)
    }

    pub fn follows_at(&self, change: &LoggedChange) -> Option<u32> {
        match self.change_status(change) {
            ChangeStatus::Done { height } => {
                Some(height.map_or(self.facts.known_to().0, |height| {
                    height.saturating_add(DEEP_BLOCKS)
                }))
            }
            _ => None,
        }
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub fn has_saved(&self, change: &LoggedChange) -> bool {
        let formed = change.formed.as_ref();
        let next = self.material.next.as_ref();
        formed.is_some_and(|formed| next.is_some_and(|next| next.descriptor == formed.descriptor))
    }
}

impl Reading {
    pub fn is_decided_elsewhere(&self, change: &LoggedChange) -> bool {
        self.facts
            .busy(&self.state)
            .is_some_and(|(other, _)| other.id != change.id)
    }

    pub fn wait_blocks(&self) -> u32 {
        self.facts.wait_blocks(&self.state)
    }

    fn nothing_in_the_way(&self, leaving: &[[u8; 32]]) -> Result<(), PayError> {
        let found = self.in_the_way(leaving)?;
        match found.is_empty() {
            true => Ok(()),
            false => Err(PayError::PaymentsInTheWay(found)),
        }
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub async fn combine_coins<R: RngCore + CryptoRng>(
        &mut self,
        rng: &mut R,
    ) -> Result<Vec<TxId>, PayError> {
        let live = self.facts.live(&self.state);
        let holds = Holds {
            live: &live,
            me: &self.my_id()?,
            known_to: self.facts.known_to(),
        };
        let height = self.facts.height().saturating_add(1);
        let (chain, vault) = (&self.facts.view.chain, self.facts.vault().clone());
        let free = holds.free(&self.facts.coins(), &[]);
        let mut worth = payment::worth_moving(chain, &vault, &free, height)?;
        worth.sort_by_key(|coin| (std::cmp::Reverse(coin.value), coin.id));
        let most = payment::most_coins_at_once(&vault)?;
        let timing = Timing {
            tip: self.facts.view.tip,
            window: self.facts.window,
            delay: None,
        };
        let mut combined = Vec::new();
        let parts = worth.chunks(most).take(MOST_COMBINED_AT_ONCE);
        for coins in parts.filter(|coins| coins.len() > 1) {
            let chain = &self.facts.view.chain;
            let proposal = payment::propose_combined(chain, &vault, coins, &timing, &mut zrng())?;
            let purpose = Purpose::ToOurselves;
            let (id, _) = Box::pin(self.propose(proposal.pczt, purpose, Vec::new(), rng)).await?;
            combined.push(id);
        }
        match combined.is_empty() {
            true => Err(node_error("there are no coins to combine")),
            false => Ok(combined),
        }
    }
}

impl Reading {
    pub fn would_move(&self) -> Result<Vec<Coin>, PayError> {
        let (coins, _) =
            self.facts
                .view_at(&self.state, &self.viewer, self.facts.current, |view| {
                    Ok(plan_move(view))
                })?;
        let height = self.facts.height().saturating_add(1);
        let chain = &self.facts.view.chain;
        let mut worth = payment::worth_moving(chain, self.facts.vault(), &coins, height)?;
        worth.sort_by_key(|coin| std::cmp::Reverse(coin.value));
        worth.truncate(payment::MOST_MOVED_COINS);
        Ok(worth)
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub async fn approve_change_seeing<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        stuck_at_earlier: u64,
        rng: &mut R,
    ) -> Result<Vec<Tried>, PayError> {
        self.facts.has_read_everything()?;
        let leaving = self.found(id)?.terms.leaving.clone();
        let now: u64 = self
            .stuck_at_earlier(&leaving)?
            .iter()
            .map(|late| late.amount)
            .sum();
        if now > stuck_at_earlier {
            return Err(PayError::StuckAtOldAddresses { now });
        }
        Box::pin(self.approve_change(id, rng)).await
    }

    pub async fn approve_change<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        rng: &mut R,
    ) -> Result<Vec<Tried>, PayError> {
        let me = self.my_pk();
        self.facts.may_change(&self.state, &me, self.material, id)?;
        let change = self.found(id)?.clone();
        self.nothing_in_the_way(&change.terms.leaving)?;
        if change.terms.joining > 0 {
            let candidates = Box::pin(self.candidates(id)).await?;
            self.compared_with_all(&change, &candidates)?;
        }
        if change.terms.set <= self.sets_used_before() {
            return Err(node_error(
                "its set number was used in an earlier vault: propose the change again",
            ));
        }
        let picked = self.pick(&change)?;
        if picked.tap.is_signed_already {
            return Err(PayError::AlreadyApproved);
        }
        let approval = self.sign_moves(&change, &picked.moving)?;
        let at = self.facts.now_secs;
        let event = match picked.set {
            Some(moves) => VaultEvent::ChangeApproval {
                change: change.id,
                moves,
                approval,
                at,
            },
            None => VaultEvent::ChangeMove {
                change: change.id,
                pczts: picked.moving.pczts.clone(),
                replaces: picked
                    .moving
                    .replaces
                    .iter()
                    .map(|id| *id.as_ref())
                    .collect(),
                approval,
                at,
            },
        };
        if event.to_bytes().map_err(node_error)?.len() > MAX_ENTRY_BYTES - 1024 {
            return Err(PayError::TooManyCoins);
        }
        let still_fine = StillFine::Moving(&picked.moving);
        Box::pin(self.append(&event, still_fine, rng)).await?;
        note_changes(&mut self.reading.facts, &self.reading.state, self.files)?;
        Box::pin(self.sync(rng)).await
    }

    fn pczts_of(&self, moves: &MoveSet) -> Vec<Vec<u8>> {
        self.state
            .moved_by(moves)
            .map(|payment| payment.pczt.clone())
            .collect()
    }

    pub async fn decline_change<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        rng: &mut R,
    ) -> Result<DeclineAnswer, PayError> {
        let me = self.my_pk();
        let change = self.found(id)?;
        match self.change_status(change) {
            ChangeStatus::TakenBack => return Err(PayError::ChangeTakenBack),
            ChangeStatus::Done { .. } => return Err(PayError::Moved),
            _ => {}
        }
        if self.facts.has_a_standing_approval(&self.state, change, &me) {
            return Ok(DeclineAnswer::ApprovalStands);
        }
        if change.declined.iter().any(|(who, _)| *who == me) {
            return Ok(DeclineAnswer::Declined);
        }
        let event = VaultEvent::ChangeDecline {
            change: *id,
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::Always, rng).await?;
        Ok(DeclineAnswer::Declined)
    }

    pub async fn take_back_change<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        rng: &mut R,
    ) -> Result<(), PayError> {
        self.found(id)?;
        let event = VaultEvent::ChangeTakeBack {
            change: *id,
            at: self.facts.now_secs,
        };
        self.append(&event, StillFine::Always, rng).await
    }

    pub async fn call_off_change<R: RngCore + CryptoRng>(
        &mut self,
        id: &[u8; 32],
        rng: &mut R,
    ) -> Result<TxId, PayError> {
        let change = self.found(id)?.clone();
        let moves = self.facts.live_set(&self.state, &change);
        let moves = moves.ok_or_else(|| node_error("only an approved change is called off"))?;
        let all = self.facts.coins();
        let alive: Vec<(TxId, Coin)> = self
            .state
            .moved_by(moves)
            .filter_map(|payment| {
                all.iter()
                    .filter(|coin| payment.live.coins.contains(&coin.id))
                    .max_by_key(|coin| coin.value)
                    .map(|coin| (payment.live.id, *coin))
            })
            .collect();
        let most = payment::most_coins_at_once(self.facts.vault())?;
        let mut first = None;
        for part in alive.chunks(most) {
            let replaces: Vec<TxId> = part.iter().map(|(id, _)| *id).collect();
            let coins: Vec<Coin> = part.iter().map(|(_, coin)| *coin).collect();
            let also = self.others_holding(&replaces, &coins)?;
            let called_off = match self.way_out_of(&replaces, &also) {
                Some((known, replaces)) => {
                    Box::pin(self.back_way_out(&known, &replaces, rng)).await?;
                    known
                }
                None => {
                    let timing = Timing {
                        tip: self.facts.view.tip,
                        window: self.facts.window,
                        delay: None,
                    };
                    let vault = self.facts.vault();
                    let proposal = payment::propose_transfer(
                        &self.facts.view.chain.without_announcements(),
                        vault,
                        vault,
                        &coins,
                        &timing,
                        &mut zrng(),
                    )?;
                    let purpose = Purpose::ToOurselves;
                    let replaces = [replaces, also].concat();
                    Box::pin(self.propose(proposal.pczt, purpose, replaces, rng))
                        .await?
                        .0
                }
            };
            first.get_or_insert(called_off);
        }
        first.ok_or_else(|| node_error("nothing of this change is left to call off"))
    }

    pub async fn follow(&self) -> Result<Option<VaultMaterial>, PayError> {
        if !self.facts.view.is_sure() {
            return Err(PayError::OffTheClock);
        }
        let Some((change, ChangeStatus::Done { height })) = self.facts.busy(&self.state) else {
            return Ok(None);
        };
        if height.is_some_and(|height| !self.facts.is_deep(height)) {
            return Ok(None);
        }
        if !change.stays(&self.my_pk()) {
            return Err(PayError::NotStaying);
        }
        let with_next = Box::pin(self.next_material(&change.id)).await?;
        Ok(with_next.switched())
    }
}

impl Reading {
    pub fn key_holders(&self, old: &Vault) -> usize {
        self.state
            .descriptor
            .members
            .iter()
            .filter(|member| {
                old.members()
                    .iter()
                    .any(|known| known.seed_fingerprint == member.keys.seed_fingerprint)
            })
            .count()
    }

    pub fn late_coins(&self) -> Result<Vec<LateCoins>, PayError> {
        let height = self.facts.height().saturating_add(1);
        let mut out = Vec::new();
        let history = &self.facts.view.history;
        if self.lacks_earlier_logs() && history.first_received_by(self.facts.current).is_none() {
            return Ok(out);
        }
        for (position, old) in self.facts.vaults[..self.facts.current].iter().enumerate() {
            let coins = self.facts.view.history.coins_of(position);
            let worth = payment::worth_moving(&self.facts.view.chain, old, &coins, height)?;
            if !worth.is_empty() {
                out.push(LateCoins {
                    set: old.set(),
                    address: old.address(),
                    amount: worth.iter().map(|coin| coin.value).sum(),
                    holders: self.key_holders(old),
                    required: old.required(),
                    can_sign: self.viewer.can_sign_for(old),
                    move_payment: self
                        .shown_payments()
                        .into_iter()
                        .filter(|payment| payment.purpose == Purpose::FromOld { set: old.set() })
                        .find(|payment| {
                            self.facts.is_live(&payment.live)
                                && !self.facts.known_to().covers(payment.live.expiry)
                        })
                        .map(|payment| payment.live.id),
                });
            }
        }
        Ok(out)
    }
}

impl<S: ChainServer> Desk<'_, S> {
    pub async fn move_late_coins<R: RngCore + CryptoRng>(
        &mut self,
        rng: &mut R,
    ) -> Result<Vec<TxId>, PayError> {
        let waiting: Vec<TxId> = self
            .shown_payments()
            .into_iter()
            .filter(|payment| matches!(payment.purpose, Purpose::FromOld { .. }))
            .filter(|payment| self.status(payment) == PaymentStatus::Open)
            .map(|payment| payment.live.id)
            .collect();
        let mut moved = Vec::new();
        for id in waiting {
            match Box::pin(self.approve(&id, rng)).await {
                Ok(_) | Err(PayError::AlreadyApproved) => moved.push(id),
                Err(error) => tracing::warn!("moving late coins: {error}"),
            }
        }
        let live = self.facts.live(&self.state);
        let me = self.my_id()?;
        let timing = Timing {
            tip: self.facts.view.tip,
            window: self.facts.window,
            delay: None,
        };
        let mut drafts = Vec::new();
        let mut is_short_of_keys = false;
        for (position, old) in self.facts.vaults[..self.facts.current].iter().enumerate() {
            let own = own_key(old, &self.seed).map(|key| key.public_key);
            let holds = Holds {
                live: &live,
                me: own.as_ref().unwrap_or(&me),
                known_to: self.facts.known_to(),
            };
            let coins = holds.free(&self.facts.view.history.coins_of(position), &[]);
            let proposals = match payment::propose_in_batches(
                &self.facts.view.chain,
                old,
                self.facts.vault(),
                &coins,
                &timing,
                &mut zrng(),
            ) {
                Ok(proposals) => proposals,
                Err(PaymentError::NoCoins) => continue,
                Err(error) => return Err(error.into()),
            };
            if own.is_err() || self.key_holders(old) < usize::from(old.required()) {
                is_short_of_keys = true;
                continue;
            }
            drafts.extend(
                proposals
                    .into_iter()
                    .map(|proposal| (old.set(), proposal.pczt)),
            );
        }
        for (set, pczt) in drafts {
            let purpose = Purpose::FromOld { set };
            let (id, _) = Box::pin(self.propose(pczt, purpose, Vec::new(), rng)).await?;
            moved.push(id);
        }
        match (moved.is_empty(), is_short_of_keys) {
            (true, true) => Err(PayError::TooFewOldKeys),
            (true, false) => Err(PayError::NoLateCoins),
            (false, _) => Ok(moved),
        }
    }
}

fn context_id(context: &[u8]) -> [u8; 32] {
    *blake3::hash(context).as_bytes()
}

#[cfg(test)]
mod tests {
    use rand::{rngs::StdRng, SeedableRng};
    use zafe_proto::Identity;
    use zcash_protocol::consensus::NetworkType;

    use super::*;
    use crate::pq::PqKeys;

    #[test]
    fn a_new_member_with_any_other_key_is_not_the_one_compared() {
        let dana = Identity::generate(&mut StdRng::seed_from_u64(1));
        let keys = KeyRecord::of(&dana, NetworkType::Regtest, 1).unwrap();
        let pq_key = PqKeys::derive(dana.seeds()).public().clone();
        let compared = Compared {
            identity: *dana.public(),
            words: String::new(),
            pq_key: pq_key.clone(),
            key_record: keys.hash(),
        };
        let honest = Joiner {
            identity: *dana.public(),
            pq_key: pq_key.to_bytes(),
            keys,
        };
        assert!(is_the_one_compared(&honest, &compared));
        let swaps: [fn(&mut Joiner); 3] = [
            |joiner| joiner.keys.key.0[39] ^= 1,
            |joiner| joiner.keys.ahead[0].0[39] ^= 1,
            |joiner| joiner.pq_key[0] ^= 1,
        ];
        for swap in swaps {
            let mut swapped = honest.clone();
            swap(&mut swapped);
            assert!(!is_the_one_compared(&swapped, &compared));
        }
    }
}
