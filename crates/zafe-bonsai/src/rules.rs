use crate::{
    chain::{Chain, BLOCKS_PER_DAY, HALT_BLOCKS, TIP_LEAD_BLOCKS},
    keys::{KeyError, MemberSeed, Statement, StatementSignature},
    vault::Vault,
};
use zcash_protocol::consensus::Parameters;

pub const DELAY_DAY_BLOCKS: u32 = if cfg!(feature = "test-delay") {
    12
} else {
    BLOCKS_PER_DAY
};
pub const APPROVAL_BLOCKS: u32 = DELAY_DAY_BLOCKS;
pub const SEND_BLOCKS: u32 = 2 * BLOCKS_PER_DAY;
pub const POLICY_CHANGE_VERSION: u16 = 1;

const POLICY_CHANGE_PERSONALIZATION: &[u8; 16] = b"ZafePolicyChange";

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Delay {
    OneDay,
    ThreeDays,
    SevenDays,
}

impl Delay {
    pub const fn days(self) -> u8 {
        match self {
            Delay::OneDay => 1,
            Delay::ThreeDays => 3,
            Delay::SevenDays => 7,
        }
    }

    pub const fn blocks(self) -> u32 {
        self.days() as u32 * DELAY_DAY_BLOCKS
    }

    pub fn from_days(days: u8) -> Option<Self> {
        [Delay::OneDay, Delay::ThreeDays, Delay::SevenDays]
            .into_iter()
            .find(|delay| delay.days() == days)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
pub enum Period {
    OneDay,
    #[default]
    SevenDays,
    ThirtyDays,
}

impl Period {
    pub fn days(self) -> u8 {
        match self {
            Period::OneDay => 1,
            Period::SevenDays => 7,
            Period::ThirtyDays => 30,
        }
    }

    pub fn blocks(self) -> u32 {
        self.days() as u32 * BLOCKS_PER_DAY
    }

    pub fn from_days(days: u8) -> Option<Self> {
        [Period::OneDay, Period::SevenDays, Period::ThirtyDays]
            .into_iter()
            .find(|period| period.days() == days)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rules {
    pub limit: u64,
    pub period: Period,
    pub delay: Delay,
}

pub fn is_as_strict(new: Option<Rules>, old: Option<Rules>) -> bool {
    match (new, old) {
        (_, None) => true,
        (None, Some(_)) => false,
        (Some(new), Some(old)) => {
            new.limit <= old.limit && new.delay >= old.delay && new.period >= old.period
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Waiting {
    pub lock_height: u32,
    pub expiry: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum TimeError {
    #[error("signatures stop working at block {upgrade}; propose it from there")]
    CrossesUpgrade { upgrade: u32 },
    #[error("a block height is out of range")]
    OutOfRange,
}

fn add(height: u32, blocks: u32) -> Result<u32, TimeError> {
    height.checked_add(blocks).ok_or(TimeError::OutOfRange)
}

pub fn expiry_without_wait<P: Parameters + Clone>(
    chain: &Chain<P>,
    tip: u32,
    window: u32,
) -> Result<u32, TimeError> {
    let first = add(tip, 1)?;
    let expiry = add(tip, window)?;
    match chain.upgrade_within(first, expiry) {
        None => Ok(expiry),
        Some(upgrade) if upgrade - first >= APPROVAL_BLOCKS => Ok(upgrade - 1),
        Some(upgrade) => Err(TimeError::CrossesUpgrade { upgrade }),
    }
}

pub fn waiting<P: Parameters + Clone>(
    chain: &Chain<P>,
    tip: u32,
    delay: Delay,
) -> Result<Waiting, TimeError> {
    let lock_height = add(add(tip, APPROVAL_BLOCKS)?, delay.blocks())?;
    let expiry = add(lock_height, SEND_BLOCKS)?;
    match chain.upgrade_within(add(tip, 1)?, expiry) {
        None => Ok(Waiting {
            lock_height,
            expiry,
        }),
        Some(upgrade) => Err(TimeError::CrossesUpgrade { upgrade }),
    }
}

pub fn leaves_full_delay(height: u32, tip: u32, delay: Delay) -> bool {
    u64::from(height) >= u64::from(tip) + u64::from(delay.blocks())
}

pub fn last_approval_height(starts: Starts, delay: Delay) -> Option<u32> {
    match starts {
        Starts::AtOnce => None,
        Starts::AtHeight(height) => Some(height.saturating_sub(delay.blocks())),
    }
}

pub fn is_not_too_far(height: u32, tip: u32, delay: Delay) -> bool {
    u64::from(height)
        <= u64::from(tip)
            + u64::from(TIP_LEAD_BLOCKS)
            + u64::from(HALT_BLOCKS)
            + u64::from(APPROVAL_BLOCKS)
            + u64::from(delay.blocks())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Starts {
    AtOnce,
    AtHeight(u32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PolicyChange {
    pub vault_id: [u8; 32],
    pub replaces: [u8; 32],
    pub rules: Option<Rules>,
    pub starts: Starts,
}

impl PolicyChange {
    pub fn message(&self) -> Vec<u8> {
        let mut out = POLICY_CHANGE_VERSION.to_le_bytes().to_vec();
        out.extend(self.vault_id);
        out.extend(self.replaces);
        match self.rules {
            None => out.push(0),
            Some(rules) => {
                out.push(1);
                out.extend(rules.limit.to_le_bytes());
                out.push(rules.period.days());
                out.push(rules.delay.days());
            }
        }
        match self.starts {
            Starts::AtOnce => out.push(0),
            Starts::AtHeight(height) => {
                out.push(1);
                out.extend(height.to_le_bytes());
            }
        }
        out
    }

    pub fn hash(&self) -> [u8; 32] {
        let mut hash = [0u8; 32];
        hash.copy_from_slice(
            blake2b_simd::Params::new()
                .hash_length(32)
                .personal(POLICY_CHANGE_PERSONALIZATION)
                .hash(&self.message())
                .as_bytes(),
        );
        hash
    }

    pub fn sign(&self, vault: &Vault, seed: &MemberSeed) -> Result<StatementSignature, KeyError> {
        seed.sign_statement(
            vault.network(),
            vault.set(),
            Statement::PolicyChange,
            &self.message(),
        )
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum PolicyRefusal {
    #[error("the change belongs to another vault")]
    OtherVault,
    #[error("the change replaces a policy that isn't the current one")]
    NotCurrent,
    #[error("a looser policy can't start at once")]
    LoosensAtOnce,
    #[error("a stricter policy starts at once")]
    StricterMustNotWait,
    #[error("the current delay doesn't fit before the change starts")]
    StartsTooSoon,
    #[error("the change starts too far ahead")]
    StartsTooLate,
    #[error("the tip is too far from this phone's clock")]
    StaleTip,
    #[error("{found} of {required} approvals")]
    NotEnoughApprovals { found: usize, required: u8 },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RuleBook {
    vault_id: [u8; 32],
    head: [u8; 32],
    created: Option<Rules>,
    accepted: Vec<PolicyChange>,
    first: Option<Rules>,
    scheduled: Vec<(u32, Option<Rules>)>,
}

impl RuleBook {
    pub fn new(vault_id: [u8; 32], rules: Option<Rules>) -> Self {
        let created = PolicyChange {
            vault_id,
            replaces: [0; 32],
            rules,
            starts: Starts::AtOnce,
        };
        Self {
            vault_id,
            head: created.hash(),
            created: rules,
            accepted: Vec::new(),
            first: rules,
            scheduled: Vec::new(),
        }
    }

    pub fn head(&self) -> [u8; 32] {
        self.head
    }

    pub fn in_force(&self, height: u32) -> Option<Rules> {
        self.scheduled
            .iter()
            .rev()
            .find(|(start, _)| *start <= height)
            .map_or(self.first, |(_, rules)| *rules)
    }

    pub fn next_start(&self, height: u32) -> Option<(u32, Option<Rules>)> {
        self.scheduled
            .iter()
            .find(|(start, _)| *start > height)
            .copied()
    }

    pub fn propose(
        &self,
        rules: Option<Rules>,
        tip: u32,
        wait_from: u32,
    ) -> Result<PolicyChange, TimeError> {
        let starts = match self.in_force(tip) {
            Some(old) if !is_as_strict(rules, Some(old)) => {
                Starts::AtHeight(add(add(wait_from, APPROVAL_BLOCKS)?, old.delay.blocks())?)
            }
            _ => Starts::AtOnce,
        };
        Ok(PolicyChange {
            vault_id: self.vault_id,
            replaces: self.head,
            rules,
            starts,
        })
    }

    pub fn may_sign(
        &self,
        change: &PolicyChange,
        tip: crate::chain::Tip,
        wait_from: u32,
        now_secs: u64,
    ) -> Result<(), PolicyRefusal> {
        self.follows(change)?;
        if !tip.is_fresh(now_secs) {
            return Err(PolicyRefusal::StaleTip);
        }
        let old = self.in_force(tip.height);
        match (change.starts, old) {
            (Starts::AtOnce, _) if is_as_strict(change.rules, old) => Ok(()),
            (Starts::AtOnce, _) => Err(PolicyRefusal::LoosensAtOnce),
            (Starts::AtHeight(_), _) if is_as_strict(change.rules, old) => {
                Err(PolicyRefusal::StricterMustNotWait)
            }
            (Starts::AtHeight(_), None) => Err(PolicyRefusal::StricterMustNotWait),
            (Starts::AtHeight(start), Some(old)) => {
                if !leaves_full_delay(start, wait_from, old.delay) {
                    Err(PolicyRefusal::StartsTooSoon)
                } else if !is_not_too_far(start, wait_from, old.delay) {
                    Err(PolicyRefusal::StartsTooLate)
                } else {
                    Ok(())
                }
            }
        }
    }

    pub fn accept(
        &self,
        change: &PolicyChange,
        vault: &Vault,
        signatures: &[StatementSignature],
    ) -> Result<Self, PolicyRefusal> {
        self.follows(change)?;
        let message = change.message();
        let mut approved = Vec::new();
        for signature in signatures {
            if vault.has_member(&signature.member)
                && !approved.contains(&signature.member)
                && signature.verifies(Statement::PolicyChange, &message)
            {
                approved.push(signature.member);
            }
        }
        if approved.len() < usize::from(vault.required()) {
            return Err(PolicyRefusal::NotEnoughApprovals {
                found: approved.len(),
                required: vault.required(),
            });
        }
        let mut next = self.clone();
        next.head = change.hash();
        next.accepted.push(*change);
        next.apply(change.starts, change.rules);
        Ok(next)
    }

    fn apply(&mut self, starts: Starts, rules: Option<Rules>) {
        match starts {
            Starts::AtOnce => {
                self.first = rules;
                self.scheduled.clear();
            }
            Starts::AtHeight(start) => {
                self.scheduled.retain(|(earlier, _)| *earlier < start);
                self.scheduled.push((start, rules));
            }
        }
    }

    pub fn accepted(&self) -> &[PolicyChange] {
        &self.accepted
    }

    pub fn as_seen(&self, seen_at: impl Fn(&[u8; 32]) -> u32) -> Self {
        let mut book = Self {
            first: self.created,
            scheduled: Vec::new(),
            ..self.clone()
        };
        for change in &self.accepted {
            let seen = seen_at(&change.hash());
            let starts = match book.in_force(seen) {
                Some(old) if !is_as_strict(change.rules, Some(old)) => {
                    let full_delay = seen.saturating_add(old.delay.blocks());
                    Starts::AtHeight(match change.starts {
                        Starts::AtOnce => full_delay,
                        Starts::AtHeight(height) => height.max(full_delay),
                    })
                }
                _ => change.starts,
            };
            book.apply(starts, change.rules);
        }
        book
    }

    fn follows(&self, change: &PolicyChange) -> Result<(), PolicyRefusal> {
        if change.vault_id != self.vault_id {
            Err(PolicyRefusal::OtherVault)
        } else if change.replaces != self.head {
            Err(PolicyRefusal::NotCurrent)
        } else {
            Ok(())
        }
    }
}
