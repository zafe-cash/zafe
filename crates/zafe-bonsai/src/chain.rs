use zcash_protocol::consensus::{
    BlockHeight, BranchId, NetworkType, NetworkUpgrade, Parameters, UPGRADES_IN_ORDER,
};

pub const BLOCKS_PER_HOUR: u32 = 144;
pub const BLOCKS_PER_DAY: u32 = 24 * BLOCKS_PER_HOUR;
pub const BLOCK_SECS: u64 = 3600 / BLOCKS_PER_HOUR as u64;
const PACE_PERCENT: u64 = 3;
const PACE_BLOCKS: u64 = 3 * BLOCKS_PER_HOUR as u64;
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

impl Tip {
    pub fn is_fresh(&self, now_secs: u64) -> bool {
        self.time_secs.abs_diff(now_secs) <= TIP_CLOCK_SECS
    }

    fn due_since(&self, earlier: Tip) -> u64 {
        self.time_secs.saturating_sub(earlier.time_secs) / (3600 / u64::from(BLOCKS_PER_HOUR))
    }

    pub fn runs_ahead_of(&self, earlier: Tip) -> bool {
        let due = self.due_since(earlier);
        let allowed = due * PACE_PERCENT / 100 + PACE_BLOCKS;
        u64::from(self.height) > u64::from(earlier.height) + due + allowed
    }

    pub fn keeps_pace_with(&self, earlier: Tip) -> bool {
        let due = self.due_since(earlier);
        let allowed = due * PACE_PERCENT / 100 + PACE_BLOCKS;
        u64::from(self.height).abs_diff(u64::from(earlier.height) + due) <= allowed
    }

    pub fn furthest_ahead(self, earlier: Tip) -> Tip {
        if u64::from(self.height) >= u64::from(earlier.height) + self.due_since(earlier) {
            self
        } else {
            earlier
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
