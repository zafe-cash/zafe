use zcash_protocol::consensus::{
    BlockHeight, BranchId, NetworkType, NetworkUpgrade, Parameters, UPGRADES_IN_ORDER,
};

pub const BLOCKS_PER_HOUR: u32 = 144;
pub const BLOCKS_PER_DAY: u32 = 24 * BLOCKS_PER_HOUR;
pub const BLOCK_SECS: u64 = 3600 / BLOCKS_PER_HOUR as u64;
const PACE_PERCENT: u64 = 3;
pub const PACE_BLOCKS: u32 = 3 * BLOCKS_PER_HOUR;
pub const HALT_BLOCKS: u32 = 3 * BLOCKS_PER_DAY;
const LINE_STEP_SECS: u64 = 24 * 3600;
pub const TIP_LEAD_BLOCKS: u32 = BLOCKS_PER_HOUR / 2;
pub const TIP_CLOCK_SECS: u64 = 30 * 60;

#[derive(Clone, Debug)]
pub struct Chain<P> {
    params: P,
    announced_upgrade: Option<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Tip {
    pub height: u32,
    pub time_secs: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Unread {
    pub read_to: u32,
    pub server_height: u32,
}

impl Tip {
    pub fn is_fresh(&self, now_secs: u64) -> bool {
        self.time_secs.abs_diff(now_secs) <= TIP_CLOCK_SECS
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Line {
    pub height: u32,
    pub at_secs: u64,
}

impl Line {
    fn after(&self, now_secs: u64, percent: u64) -> u32 {
        let due = now_secs.saturating_sub(self.at_secs) / BLOCK_SECS * percent / 100;
        u32::try_from(u64::from(self.height).saturating_add(due)).unwrap_or(u32::MAX)
    }

    pub fn highest(&self, now_secs: u64) -> u32 {
        self.after(now_secs, 100 + PACE_PERCENT)
            .saturating_add(PACE_BLOCKS)
    }

    pub fn lowest(&self, now_secs: u64) -> u32 {
        self.after(now_secs, 100 - PACE_PERCENT)
            .saturating_sub(PACE_BLOCKS)
    }

    pub fn follow(self, height: u32, now_secs: u64) -> Self {
        if now_secs.saturating_sub(self.at_secs) < LINE_STEP_SECS {
            return self;
        }
        Self {
            height: height.clamp(
                self.after(now_secs, 100 - PACE_PERCENT),
                self.after(now_secs, 100 + PACE_PERCENT),
            ),
            at_secs: now_secs,
        }
    }
}

impl<P: Parameters + Clone> Chain<P> {
    pub fn new(params: P, announced_upgrade: Option<u32>) -> Self {
        Self {
            params,
            announced_upgrade,
        }
    }

    pub fn without_announcements(&self) -> Self {
        Self::new(self.params.clone(), None)
    }

    pub fn params(&self) -> &P {
        &self.params
    }

    pub fn network(&self) -> NetworkType {
        self.params.network_type()
    }

    pub fn branch_at(&self, height: u32) -> BranchId {
        BranchId::for_height(&self.params, BlockHeight::from_u32(height))
    }

    pub fn supports_vaults_at(&self, height: u32) -> bool {
        let is_test_build_on_mainnet =
            cfg!(feature = "test-delay") && self.network() == NetworkType::Main;
        !is_test_build_on_mainnet
            && self
                .params
                .is_nu_active(NetworkUpgrade::Nu8, BlockHeight::from_u32(height))
    }

    pub fn first_vault_height(&self) -> u32 {
        self.params
            .activation_height(NetworkUpgrade::Nu8)
            .map_or(1, u32::from)
    }

    pub fn upgrade_after(&self, height: u32) -> Option<u32> {
        UPGRADES_IN_ORDER
            .iter()
            .filter_map(|upgrade| self.params.activation_height(*upgrade))
            .map(u32::from)
            .chain(self.announced_upgrade)
            .filter(|activation| *activation > height)
            .min()
    }

    pub fn upgrade_within(&self, first: u32, last: u32) -> Option<u32> {
        self.upgrade_after(first)
            .filter(|activation| *activation <= last)
    }
}
