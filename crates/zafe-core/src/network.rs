use zcash_protocol::{
    consensus::{BlockHeight, NetworkType, NetworkUpgrade, Parameters},
    local_consensus::LocalNetwork,
};

pub fn regtest_network() -> LocalNetwork {
    LocalNetwork::new(&[
        (NetworkUpgrade::Nu7, BlockHeight::from_u32(1)),
        (NetworkUpgrade::Nu8, BlockHeight::from_u32(1)),
    ])
    .expect("regtest activates through NU8 at height 1")
}

#[derive(Clone, Copy, Debug)]
pub enum ZafeNetwork {
    Main,
    Test,
    Regtest(LocalNetwork),
}

impl ZafeNetwork {
    pub fn from_name(name: &str) -> Option<Self> {
        match name {
            "main" => Some(Self::Main),
            "test" => Some(Self::Test),
            "regtest" => Some(Self::Regtest(regtest_network())),
            _ => None,
        }
    }

    pub fn name(&self) -> &'static str {
        match self {
            Self::Main => "main",
            Self::Test => "test",
            Self::Regtest(_) => "regtest",
        }
    }
}

impl Parameters for ZafeNetwork {
    fn network_type(&self) -> NetworkType {
        match self {
            Self::Main => zcash_protocol::consensus::MainNetwork.network_type(),
            Self::Test => zcash_protocol::consensus::TestNetwork.network_type(),
            Self::Regtest(n) => n.network_type(),
        }
    }

    fn activation_height(&self, nu: NetworkUpgrade) -> Option<BlockHeight> {
        match self {
            Self::Main => zcash_protocol::consensus::MainNetwork.activation_height(nu),
            Self::Test => zcash_protocol::consensus::TestNetwork.activation_height(nu),
            Self::Regtest(n) => n.activation_height(nu),
        }
    }
}

#[cfg(test)]
mod tests {
    use zcash_protocol::consensus::BranchId;

    use super::*;

    #[test]
    fn mainnet_and_testnet_know_the_nu7_and_nu8_heights() {
        let main = |h| BranchId::for_height(&ZafeNetwork::Main, BlockHeight::from_u32(h));
        assert_eq!(main(3_543_404), BranchId::Nu6_3);
        assert_eq!(main(3_543_405), BranchId::Nu7);
        assert_eq!(main(3_684_999), BranchId::Nu7);
        assert_eq!(main(3_685_000), BranchId::Nu8);
        assert_eq!(u32::from(BranchId::Nu8), 0x42e1_3092);
        let test = |h| BranchId::for_height(&ZafeNetwork::Test, BlockHeight::from_u32(h));
        assert_eq!(test(4_725_999), BranchId::Nu7);
        assert_eq!(test(4_726_000), BranchId::Nu8);
    }
}
