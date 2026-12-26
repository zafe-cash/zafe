use std::sync::OnceLock;

use rand_chacha::{rand_core::SeedableRng, ChaCha20Rng};
use transparent::pczt::PqInput;
use zcash_address::unified::{PqP2shReceiver, PqScheme};
use zcash_keys::address::UnifiedAddress;
use zcash_primitives::transaction::builder::PcztParts;
use zcash_protocol::{
    consensus::{BlockHeight, NetworkType, NetworkUpgrade},
    local_consensus::LocalNetwork,
    memo::MemoBytes,
    TxId,
};

use crate::{
    approve::{approve, Approval, ProofKeys},
    chain::{Chain, Tip, Unread, BLOCKS_PER_DAY},
    check::{check, Checked, Intent, Refusal, View},
    keys::{MemberKey, MemberSeed},
    payment::{
        assemble, configure, hold_until, read_payees, seal, split_change, Coin, Draft, Payee,
        Shape, Timing, WAITING_SEQUENCE,
    },
    rules::{self, Delay, Period, RuleBook, Rules},
    spending::{CoinId, Ended, KnownTo, Left, Live},
    vault::Vault,
};

pub const TIP: u32 = 4_000_000;
pub const NOW: u64 = 1_800_000_000;
pub const WINDOW: u32 = 7 * BLOCKS_PER_DAY;
pub const ZEC: u64 = 100_000_000;
pub const COIN: u64 = 100 * ZEC;
pub const WEEKLY: u64 = 50 * ZEC;
pub const REGTEST: NetworkType = NetworkType::Regtest;

pub fn rng(seed: u64) -> ChaCha20Rng {
    ChaCha20Rng::seed_from_u64(seed)
}

pub fn network(nu8: u32) -> LocalNetwork {
    LocalNetwork::new(&[
        (NetworkUpgrade::Nu7, BlockHeight::from_u32(1)),
        (NetworkUpgrade::Nu8, BlockHeight::from_u32(nu8)),
    ])
    .unwrap()
}

pub fn chain() -> Chain<LocalNetwork> {
    Chain::new(network(2), None)
}

pub fn seed(number: u8) -> MemberSeed {
    MemberSeed::new([number; 64])
}

pub fn member(number: u8, set: u32) -> MemberKey {
    type Known = std::collections::HashMap<(u8, u32), MemberKey>;
    static KNOWN: OnceLock<std::sync::Mutex<Known>> = OnceLock::new();
    let known = KNOWN.get_or_init(Default::default);
    if let Some(key) = known.lock().unwrap().get(&(number, set)) {
        return *key;
    }
    let key = seed(number).member_key(REGTEST, set).unwrap();
    known.lock().unwrap().insert((number, set), key);
    key
}

pub fn vault(set: u32, required: u8, numbers: &[u8]) -> Vault {
    let members = numbers.iter().map(|number| member(*number, set)).collect();
    Vault::new(REGTEST, set, required, members).unwrap()
}

pub fn coin(number: u8, value: u64) -> Coin {
    Coin {
        id: CoinId {
            txid: [number; 32],
            index: 1,
        },
        value,
        height: TIP - 1000,
    }
}

pub fn tip() -> Tip {
    Tip {
        height: TIP,
        time_secs: NOW,
    }
}

pub fn timing(delay: Option<Delay>) -> Timing {
    Timing {
        tip: tip(),
        window: WINDOW,
        delay,
    }
}

pub fn rules() -> Rules {
    Rules {
        limit: WEEKLY,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    }
}

pub fn book(rules: Option<Rules>) -> RuleBook {
    RuleBook::new([8; 32], rules)
}

pub fn legacy_payee(amount: u64) -> Payee {
    legacy_payee_at(7, amount)
}

pub fn legacy_payee_at(number: u8, amount: u64) -> Payee {
    let address = transparent::address::TransparentAddress::PublicKeyHash([number; 20]);
    Payee {
        address: zcash_keys::encoding::AddressCodec::encode(&address, &network(2)),
        amount,
        memo: None,
    }
}

pub fn quantum_payee(amount: u64) -> Payee {
    let receiver = PqP2shReceiver::from_parts(PqScheme::BONSAI, [9; 32]);
    Payee {
        address: UnifiedAddress::from_pq_p2sh_receiver(None, receiver, None, None)
            .encode(&network(2)),
        amount,
        memo: None,
    }
}

pub fn shielded_address(number: u8) -> orchard::Address {
    let key = orchard::keys::SpendingKey::from_bytes([number; 32]).unwrap();
    orchard::keys::FullViewingKey::from(&key).address_at(0u32, orchard::keys::Scope::External)
}

pub fn shielded_payee(number: u8, amount: u64, memo: &str) -> Payee {
    let unified =
        UnifiedAddress::from_receivers(Some(shielded_address(number)), None, None, None, None)
            .unwrap();
    Payee {
        address: unified.encode(&network(2)),
        amount,
        memo: Some(MemoBytes::from_bytes(memo.as_bytes()).unwrap()),
    }
}

pub fn proof_keys() -> &'static ProofKeys {
    static KEYS: OnceLock<ProofKeys> = OnceLock::new();
    KEYS.get_or_init(ProofKeys::build)
}

pub struct World {
    pub chain: Chain<LocalNetwork>,
    pub vault: Vault,
    pub me: MemberKey,
    pub tip: Tip,
    pub wait_from: Option<u32>,
    pub unread: Option<Unread>,
    pub now_secs: u64,
    pub coins: Vec<Coin>,
    pub current: Option<Vault>,
    pub rules: RuleBook,
    pub left: Vec<Left>,
    pub live: Vec<Live>,
    pub ended: Vec<Ended>,
    pub past: Vec<Vault>,
    pub received: Vec<Coin>,
    pub nullifiers: Vec<[u8; 32]>,
}

impl World {
    pub fn new() -> Self {
        Self {
            chain: chain(),
            vault: vault(0, 2, &[1, 2, 3]),
            me: member(1, 0),
            tip: tip(),
            wait_from: None,
            unread: None,
            now_secs: NOW,
            coins: vec![coin(1, COIN), coin(2, COIN)],
            current: None,
            rules: book(None),
            past: Vec::new(),
            received: (1..=250).map(|number| coin(number, COIN)).collect(),
            nullifiers: Vec::new(),
            left: Vec::new(),
            live: Vec::new(),
            ended: Vec::new(),
        }
    }

    pub fn with_rules() -> Self {
        Self {
            rules: book(Some(rules())),
            ..Self::new()
        }
    }

    pub fn view(&self) -> View<'_, LocalNetwork> {
        View {
            chain: &self.chain,
            tip: self.tip,
            wait_from: self.wait_from.unwrap_or(self.tip.height),
            known_to: KnownTo(self.tip.height),
            unread: self.unread,
            now_secs: self.now_secs,
            vault: &self.vault,
            me: self.me,
            coins: &self.coins,
            past: &self.past,
            received: &self.received,
            nullifiers: &self.nullifiers,
            current: self.current.as_ref().unwrap_or(&self.vault),
            rules: &self.rules,
            left: &self.left,
            live: &self.live,
            ended: &self.ended,
            window: WINDOW,
        }
    }

    pub fn check(&self, pczt: &[u8], payees: &[Payee]) -> Result<Checked, Vec<Refusal>> {
        check(&self.view(), pczt, Intent::Pay(payees), &[])
    }

    pub fn refusals(&self, pczt: &[u8], payees: &[Payee]) -> Vec<Refusal> {
        self.check(pczt, payees).err().unwrap_or_default()
    }

    pub fn approve_as(&self, number: u8, pczt: &[u8], intent: Intent<'_>) -> Approval {
        let mut view = self.view();
        view.me = member(number, self.vault.set());
        approve(&view, pczt, intent, &[], &seed(number)).unwrap()
    }
}

pub fn honest_draft<'a>(
    world: &'a World,
    coins: &[Coin],
    payees: &[Payee],
    delay: Option<Delay>,
) -> Draft<'a> {
    let (lock_height, expiry) = match delay {
        None => (None, TIP + WINDOW),
        Some(delay) => {
            let waiting = rules::waiting(&world.chain, TIP, delay).unwrap();
            (Some(waiting.lock_height), waiting.expiry)
        }
    };
    let targets = read_payees(
        world.chain.params(),
        &[&world.vault],
        payees,
        world.tip,
        expiry,
    )
    .unwrap();
    let fee = Shape {
        vault: &world.vault,
        inputs: coins.len(),
        targets: &targets,
        home_coins: 4,
    }
    .fee(world.chain.params(), TIP + 1)
    .unwrap();
    let spent: u64 = coins.iter().map(|coin| coin.value).sum();
    let paid: u64 = payees.iter().map(|payee| payee.amount).sum();
    Draft {
        from: &world.vault,
        home: &world.vault,
        coins: coins.to_vec(),
        targets,
        home_values: split_change(spent - paid - fee, 4),
        fee,
        lock_height,
        expiry,
        height: TIP + 1,
    }
}

pub fn parts(world: &World, draft: &Draft<'_>) -> PcztParts<LocalNetwork> {
    let mut parts = assemble(
        configure(&world.chain, draft).unwrap(),
        draft.fee,
        &mut rng(1),
    )
    .unwrap();
    if let Some(lock_height) = draft.lock_height {
        hold_until(&mut parts, lock_height, WAITING_SEQUENCE).unwrap();
    }
    parts
}

pub fn sealed(parts: PcztParts<LocalNetwork>, from: &Vault) -> Vec<u8> {
    seal(parts, from, &mut rng(2)).unwrap().serialize().unwrap()
}

pub fn forge(world: &World, draft: &Draft<'_>) -> Vec<u8> {
    sealed(parts(world, draft), draft.from)
}

pub struct InputEdit {
    pub sequence: Option<u32>,
    pub required_height: Option<u32>,
    pub body: Option<Vec<u8>>,
}

pub fn edit_inputs(
    parts: &mut PcztParts<LocalNetwork>,
    edit: impl Fn(usize, InputEdit) -> InputEdit,
) {
    let bundle = parts.transparent.as_mut().unwrap();
    for (position, input) in bundle.pq_inputs_mut().iter_mut().enumerate() {
        let edited = edit(
            position,
            InputEdit {
                sequence: *input.sequence(),
                required_height: *input.required_height_lock_time(),
                body: input.body().clone(),
            },
        );
        *input = PqInput::parse(
            *input.prevout_txid(),
            *input.prevout_index(),
            edited.sequence,
            None,
            edited.required_height,
            None,
            u64::from(*input.value()),
            input.format().to_byte(),
            input.scheme().to_byte(),
            *input.commitment().as_bytes(),
            edited.body,
            Default::default(),
            Default::default(),
            Default::default(),
        )
        .unwrap();
    }
}

pub fn live(number: u8, coins: &[u8], outflow: u64, proposer: u8, approvers: &[u8]) -> Live {
    Live {
        order: u64::from(number),
        id: TxId::from_bytes([number; 32]),
        coins: coins.iter().map(|number| coin(*number, COIN).id).collect(),
        values: vec![COIN; coins.len()],
        nullifiers: Vec::new(),
        outflow,
        waits: false,
        expiry: TIP + WINDOW,
        proposer: person(proposer),
        approvers: approvers.iter().map(|number| person(*number)).collect(),
        stays_out_of_moves: false,
        stands: false,
    }
}

pub fn person(number: u8) -> [u8; 40] {
    if number < 10 {
        member(number, 0).public_key
    } else {
        [number; 40]
    }
}
