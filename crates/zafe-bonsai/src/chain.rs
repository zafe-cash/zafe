use zcash_protocol::consensus::{
    BlockHeight, BranchId, NetworkType, NetworkUpgrade, Parameters, UPGRADES_IN_ORDER,
};

pub const BLOCKS_PER_HOUR: u32 = 144;
pub const BLOCKS_PER_DAY: u32 = 24 * BLOCKS_PER_HOUR;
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

    pub fn keeps_pace_with(&self, earlier: Tip) -> bool {
        let seconds = self.time_secs.saturating_sub(earlier.time_secs);
        let expected = seconds / (3600 / u64::from(BLOCKS_PER_HOUR));
        let allowed = expected / 10 + 3 * u64::from(BLOCKS_PER_HOUR);
        u64::from(self.height) + allowed >= u64::from(earlier.height) + expected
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
