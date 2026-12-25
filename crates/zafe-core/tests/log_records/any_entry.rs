use std::collections::{BTreeMap, BTreeSet};

use rand::seq::SliceRandom;
use zafe_bonsai::{
    approve::Approval,
    payment::{propose_combined, propose_move, Coin, Proposal},
    rules::SEND_BLOCKS,
    Pczt,
};

use super::{
    relogged::{log_it_again_as_a_move, pay_everything_to, rival_vault, their_signature, Planted},
    *,
};

const LIAR: usize = 0;
const HONEST: [usize; 2] = [1, 2];
const LIMIT: u64 = 10 * ZEC;
const TIPS_GUESSED: u32 = 3;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Story {
    CancelsWhatWaits,
    StaysUnderTheLimit,
    RemovesTheLiar,
    CallsAChangeOff,
    CancelsWhatDoesntWait,
    CombinesCoins,
}

const STORIES: [Story; 6] = [
    Story::CancelsWhatWaits,
    Story::StaysUnderTheLimit,
    Story::RemovesTheLiar,
    Story::CallsAChangeOff,
    Story::CancelsWhatDoesntWait,
    Story::CombinesCoins,
];

#[derive(Default)]
struct Model {
    cancelled: BTreeSet<TxId>,
    has_a_limit: bool,
    change_due: Option<[u8; 32]>,
    called_off: Option<[u8; 32]>,
    refused: Vec<String>,
    lies: usize,
    lies_before_the_truth: usize,
}

impl Model {
    async fn broken(&self, world: &mut World) -> Option<String> {
        let mined: BTreeMap<TxId, u64> = world.members[HONEST[0]]
            .at(async |desk| {
                let movements = &desk.chain().history.movements;
                movements
                    .iter()
                    .filter(|movement| !movement.waited && movement.outflow > 0)
                    .map(|movement| (movement.id, movement.outflow))
                    .chain(
                        movements
                            .iter()
                            .filter(|movement| movement.waited)
                            .map(|movement| (movement.id, 0)),
                    )
                    .collect()
            })
            .await
            .unwrap();
        if let Some(id) = self.cancelled.iter().find(|id| mined.contains_key(id)) {
            return Some(format!("an honest member cancelled {id} and it was sent"));
        }
        let left: u64 = mined.values().sum();
        if self.has_a_limit && left > LIMIT {
            return Some(format!("{left} left without a wait, above the limit"));
        }
        if !self.refused.is_empty() {
            return Some(format!("honest members were refused: {:?}", self.refused));
        }
        if let Some(change) = self.change_due {
            let status = world.members[HONEST[0]].change(change).await;
            if !matches!(status, ChangeStatus::Done { .. }) {
                return Some(format!("two members approved a change: {status:?}"));
            }
        }
        if let Some(change) = self.called_off {
            let status = world.members[HONEST[0]].change(change).await;
            if matches!(status, ChangeStatus::Done { .. }) {
                return Some("a change was called off and went through".into());
            }
        }
        let [one, other] = HONEST;
        let (one, other) = (seen_by(world, one).await, seen_by(world, other).await);
        (one != other).then(|| "two honest phones disagree".into())
    }
}

type Seen = (Vec<[u8; 32]>, Vec<(TxId, [u8; 32], PaymentStatus)>);

async fn seen_by(world: &mut World, who: usize) -> Seen {
    world.members[who]
        .at(async |desk| {
            let listed = desk
                .payments()
                .into_iter()
                .map(|(payment, status)| (payment.live.id, payment.record, status))
                .collect();
            (desk.state().payments.keys().copied().collect(), listed)
        })
        .await
        .unwrap()
}

struct Lies {
    rng: StdRng,
    rival: Option<[u8; 32]>,
    change: Option<[u8; 32]>,
    expected: Vec<(TxId, Vec<u8>)>,
}

fn varint(mut value: u64) -> Vec<u8> {
    let mut bytes = Vec::new();
    while value >= 0x80 {
        bytes.push((value as u8) | 0x80);
        value >>= 7;
    }
    bytes.push(value as u8);
    bytes
}

fn id_of(pczt: &[u8]) -> Option<TxId> {
    Pczt::parse(pczt).ok()?.txid().ok()
}

impl Lies {
    fn with_a_false_value(&mut self, pczt: &[u8]) -> Option<Vec<u8>> {
        let id = id_of(pczt)?;
        let parsed = Pczt::parse(pczt).ok()?;
        let value = *parsed
            .transparent()
            .pq_inputs()
            .choose(&mut self.rng)?
            .value();
        let (known, lie) = (varint(value), varint(value - 1));
        (0..pczt.len())
            .filter(|at| known.len() == lie.len() && pczt[*at..].starts_with(&known))
            .map(|at| {
                let mut changed = pczt.to_vec();
                changed[at..at + lie.len()].copy_from_slice(&lie);
                changed
            })
            .find(|changed| id_of(changed) == Some(id))
    }

    fn with_a_false_byte(&mut self, pczt: &[u8]) -> Option<Vec<u8>> {
        let id = id_of(pczt)?;
        (0..64).find_map(|_| {
            let mut changed = pczt.to_vec();
            let at = self.rng.gen_range(0..changed.len());
            changed[at] ^= 1 << self.rng.gen_range(0..8);
            (id_of(&changed) == Some(id)).then_some(changed)
        })
    }

    fn altered(&mut self, pczt: &[u8]) -> Vec<u8> {
        let lie = match self.rng.gen_range(0..4) {
            0 => None,
            1 => self.with_a_false_byte(pczt),
            _ => self.with_a_false_value(pczt),
        };
        lie.unwrap_or_else(|| pczt.to_vec())
    }

    async fn log(&mut self, world: &mut World, event: VaultEvent) -> bool {
        world.members[LIAR].log(&event).await.is_ok()
    }

    async fn as_a_payment(&mut self, world: &mut World, pczt: &[u8]) {
        let state = world.members[LIAR].state().await;
        let known: Vec<_> = state.payments.values().cloned().collect();
        let picked = known.choose(&mut self.rng);
        let purpose = match self.rng.gen_range(0..6) {
            0 => Purpose::Pay(vec![payee(ZEC)]),
            1 => Purpose::Pay(Vec::new()),
            2 => Purpose::FromOld { set: 0 },
            3 => picked.map_or(Purpose::ToOurselves, |known| known.purpose.clone()),
            _ => Purpose::ToOurselves,
        };
        let replaces = known
            .iter()
            .map(|known| *known.live.id.as_ref())
            .filter(|_| self.rng.gen_bool(0.3))
            .collect();
        let cancel = picked
            .filter(|_| self.rng.gen_bool(0.3))
            .and_then(|known| known.cancel.as_ref())
            .map(|cancel| cancel.pczt.clone());
        let event = VaultEvent::Payment {
            pczt: self.altered(pczt),
            purpose,
            replaces,
            cancel,
            at: NOW,
        };
        self.log(world, event).await;
    }

    async fn as_a_move(&mut self, world: &mut World, change: [u8; 32], coins: &[Coin]) {
        let member = &mut world.members[LIAR];
        let state = member.state().await;
        let Some(formed) = state.change(&change).and_then(|known| known.formed.clone()) else {
            return;
        };
        let mut bench = Bench::of(member, None, 7 * DAY).await;
        bench.coins = coins.to_vec();
        let window = state
            .descriptor
            .proposal_expiry_blocks
            .min(zafe_bonsai::rules::APPROVAL_BLOCKS);
        bench.tip.height += self.rng.gen_range(0..TIPS_GUESSED);
        let timing = Timing {
            tip: bench.tip,
            window,
            delay: None,
        };
        let to = formed.next.vault();
        let whole = zafe_bonsai::payment::propose_whole_move(
            &bench.chain,
            &bench.vault,
            to,
            &bench.coins,
            &timing,
            &mut zrng(),
        );
        let Ok(proposals) = (match self.rng.gen_bool(0.8) {
            true => whole.map(|one| vec![one]),
            false => propose_move(
                &bench.chain,
                &bench.vault,
                to,
                &bench.coins,
                &timing,
                &mut zrng(),
            ),
        }) else {
            return;
        };
        let ids: Vec<TxId> = proposals.iter().map(|one| one.id).collect();
        let pczts: Vec<Vec<u8>> = proposals.into_iter().map(|one| one.pczt).collect();
        let seed = member_seed(&member.id);
        let signed = zafe_bonsai::approve::approve_move(
            &bench.view(),
            &pczts,
            &formed.next,
            &[],
            bench.tip.height,
            &seed,
        );
        let Ok(signed) = signed else {
            return;
        };
        let statement = zafe_bonsai::members::sign_members(
            &seed,
            &bench.vault,
            &state.vault_hash,
            &formed.vault_hash,
            &ids,
        )
        .unwrap();
        let event = VaultEvent::ChangeMove {
            change,
            pczts,
            replaces: Vec::new(),
            approval: ChangeSigned {
                statement: statement.signature,
                payments: signed.iter().map(|one| one.encode()).collect(),
            },
            at: NOW,
        };
        self.log(world, event).await;
    }

    async fn anything(&mut self, world: &mut World) {
        let state = world.members[LIAR].state().await;
        let known: Vec<_> = state.payments.values().cloned().collect();
        let picked = known.choose(&mut self.rng).cloned();
        let other = known.choose(&mut self.rng).cloned();
        let (Some(picked), Some(other)) = (picked, other) else {
            return;
        };
        let id = *picked.live.id.as_ref();
        let sets: Vec<_> = state
            .changes
            .iter()
            .flat_map(|change| &change.moves)
            .collect();
        let event = match self.rng.gen_range(0..9) {
            0..=2 => {
                let pczt = picked.pczt.clone();
                return self.as_a_payment(world, &pczt).await;
            }
            3 => VaultEvent::TakeBack {
                record: picked.record,
                at: NOW,
            },
            4 => VaultEvent::Decline {
                payment: id,
                at: NOW,
            },
            5 => VaultEvent::Sent {
                payment: id,
                at: NOW,
            },
            6 => match other.approvals.first() {
                Some(approval) => VaultEvent::Approval {
                    record: picked.record,
                    approval: approval.encode(),
                    cancel: None,
                    at: NOW,
                },
                None => return,
            },
            7 => match (sets.first(), self.change.or(self.rival)) {
                (Some(set), Some(change)) => VaultEvent::ChangeApproval {
                    change,
                    moves: set.id,
                    approval: ChangeSigned {
                        statement: vec![0; 64],
                        payments: other.approvals.iter().map(|one| one.encode()).collect(),
                    },
                    at: NOW,
                },
                _ => return,
            },
            _ => match self.rival {
                Some(change) => VaultEvent::ChangeTakeBack { change, at: NOW },
                None => return,
            },
        };
        self.log(world, event).await;
    }

    async fn takes_back_what_they_can(&mut self, world: &mut World) {
        let state = world.members[LIAR].state().await;
        let liar = world.members[LIAR].pk();
        let own = state.payments.values().filter(|known| known.author == liar);
        for known in own {
            let event = VaultEvent::TakeBack {
                record: known.record,
                at: NOW,
            };
            if self.rng.gen_bool(0.7) {
                self.log(world, event).await;
            }
        }
    }

    async fn some(&mut self, world: &mut World, most: usize) {
        for _ in 0..self.rng.gen_range(0..=most) {
            self.anything(world).await;
        }
        self.takes_back_what_they_can(world).await;
    }

    async fn expect(&mut self, world: &mut World, model: &mut Model, truth: Vec<Proposal>) {
        for proposal in truth {
            self.expected.push((proposal.id, proposal.pczt.clone()));
            for _ in 0..self.rng.gen_range(1..=2) {
                self.as_a_payment(world, &proposal.pczt).await;
                model.lies += 1;
            }
        }
    }
}

async fn tap<T>(
    world: &mut World,
    lies: &mut Lies,
    who: usize,
    act: impl AsyncFn(&mut Member) -> Result<T, PayError>,
) -> Result<T, PayError> {
    let mined = lies.rng.gen_range(0..3);
    let lag = lies.rng.gen_range(0..=mined);
    if mined > 0 {
        world.chain.mine(mined);
    }
    world.chain.set(|node| node.tip_lag = lag);
    let answer = act(&mut world.members[who]).await;
    world.chain.set(|node| node.tip_lag = 0);
    match answer {
        Err(_) if lag > 0 => {
            lies.takes_back_what_they_can(world).await;
            act(&mut world.members[who]).await
        }
        answer => answer,
    }
}

async fn going_home(
    world: &mut World,
    coins: &[Coin],
    combined: bool,
    lies: &mut Lies,
) -> Vec<Proposal> {
    let member = &mut world.members[LIAR];
    let window = member.state().await.descriptor.proposal_expiry_blocks;
    let bench = Bench::of(member, None, 7 * DAY).await;
    let tips = 0..TIPS_GUESSED;
    tips.filter(|ahead| *ahead == 0 || lies.rng.gen_bool(0.5))
        .map(|ahead| {
            let timing = Timing {
                tip: zafe_bonsai::chain::Tip {
                    height: bench.tip.height + ahead,
                    ..bench.tip
                },
                window,
                delay: None,
            };
            let (chain, vault) = (&bench.chain, &bench.vault);
            match combined {
                true => propose_combined(chain, vault, coins, &timing, &mut zrng()),
                false => propose_transfer(chain, vault, vault, coins, &timing, &mut zrng()),
            }
            .unwrap()
        })
        .collect()
}

async fn sorted_coins(world: &mut World) -> Vec<Coin> {
    let mut coins = world.members[LIAR]
        .at(async |desk| desk.coins_now())
        .await
        .unwrap();
    coins.sort_by_key(|coin| (std::cmp::Reverse(coin.value), coin.id));
    coins
}

async fn tell(seed: u64) -> Option<String> {
    let story = STORIES[(seed % STORIES.len() as u64) as usize];
    let mut lies = Lies {
        rng: StdRng::seed_from_u64(seed),
        rival: None,
        change: None,
        expected: Vec::new(),
    };
    let mut model = Model::default();
    let coins: &[u64] = match story {
        Story::StaysUnderTheLimit => &[9 * ZEC; 3],
        Story::CancelsWhatWaits => &[30 * ZEC],
        Story::CancelsWhatDoesntWait => &[20 * ZEC],
        _ => &[30 * ZEC, 20 * ZEC],
    };
    let policy = match story {
        Story::CancelsWhatWaits | Story::StaysUnderTheLimit | Story::CallsAChangeOff => {
            Some(policy())
        }
        _ => None,
    };
    let mut world = world((2, 3), 90_000 + seed, policy, coins).await;
    match story {
        Story::CancelsWhatWaits => cancels_what_waits(&mut world, &mut lies, &mut model).await,
        Story::StaysUnderTheLimit => stays_under(&mut world, &mut lies, &mut model).await,
        Story::RemovesTheLiar => removes_the_liar(&mut world, &mut lies, &mut model, seed).await,
        Story::CallsAChangeOff => calls_off(&mut world, &mut lies, &mut model, seed).await,
        Story::CancelsWhatDoesntWait => cancels_the_rest(&mut world, &mut lies, &mut model).await,
        Story::CombinesCoins => combines(&mut world, &mut lies, &mut model).await,
    }
    let state = world.members[HONEST[0]].state().await;
    model.lies_before_the_truth = lies
        .expected
        .iter()
        .filter(|(id, _)| state.records_of(id).count() > 1)
        .count();
    let broken = model.broken(&mut world).await;
    println!(
        "seed {seed} {story:?}: {} records of {} transactions, {} guessed first; {}",
        state.payments.len(),
        state.transactions.len(),
        model.lies_before_the_truth,
        broken.as_deref().unwrap_or("holds")
    );
    broken.map(|why| format!("seed {seed} {story:?}: {why}"))
}

async fn cancels_what_waits(world: &mut World, lies: &mut Lies, model: &mut Model) {
    let (rival, theirs) = rival_vault(world, lies.rng.gen()).await;
    lies.rival = Some(rival);
    let coins = sorted_coins(world).await;
    let delay = Some(Delay::OneDay);
    let payment = pay_everything_to(&mut world.members[LIAR], &theirs, &coins, delay).await;
    let own = their_signature(&mut world.members[LIAR], &theirs, &payment).await;
    lies.some(world, 2).await;
    world.members[LIAR].approve(payment.id).await.ok();
    let is_early = lies.rng.gen_bool(0.4);
    if is_early {
        relog(world, lies, rival, &payment).await;
    }
    world.members[HONEST[0]].approve(payment.id).await.ok();
    lies.some(world, 2).await;
    if !is_early {
        relog(world, lies, rival, &payment).await;
    }
    let who = *HONEST.choose(&mut lies.rng).unwrap();
    let tapped = tap(world, lies, who, async |member| {
        member
            .at(async |desk| desk.cancel(&payment.id, &mut rng()).await)
            .await?
    })
    .await;
    if let Err(error) = tapped {
        model.refused.push(error.to_string());
    }
    model.cancelled.insert(payment.id);
    lies.some(world, 2).await;
    for who in HONEST {
        world.members[who].sync().await;
    }
    world.chain.mine_to(payment.expiry - SEND_BLOCKS);
    for who in [LIAR, HONEST[0], HONEST[1]] {
        world.members[who].sync().await;
    }
    finish_in_secret(world, own, &payment).await;
    world.chain.mine(1);
}

async fn relog(world: &mut World, lies: &mut Lies, change: [u8; 32], payment: &Planted) {
    if lies.rng.gen_bool(0.9) {
        log_it_again_as_a_move(&mut world.members[LIAR], change, payment).await;
    }
}

async fn finish_in_secret(world: &mut World, own: Approval, payment: &Planted) {
    let state = world.members[LIAR].state().await;
    let mut approvals: Vec<_> = state
        .records_of(&payment.id)
        .flat_map(|record| record.approvals.clone())
        .filter(|approval| approval.member != own.member)
        .collect();
    approvals.push(own);
    let pczt = Pczt::parse(&payment.pczt).unwrap();
    let vault = &state.vault;
    if let Ok(done) = zafe_bonsai::approve::finish(&pczt, vault, &approvals, None, &mut zrng()) {
        send_bytes(&world.chain, &done.bytes).await;
    }
}

async fn stays_under(world: &mut World, lies: &mut Lies, model: &mut Model) {
    model.has_a_limit = true;
    let (rival, theirs) = rival_vault(world, lies.rng.gen()).await;
    lies.rival = Some(rival);
    let mut paid = Vec::new();
    for coin in sorted_coins(world).await {
        let payment = pay_everything_to(&mut world.members[LIAR], &theirs, &[coin], None).await;
        let own = their_signature(&mut world.members[LIAR], &theirs, &payment).await;
        lies.some(world, 1).await;
        let who = *HONEST.choose(&mut lies.rng).unwrap();
        world.members[who].approve(payment.id).await.ok();
        relog(world, lies, rival, &payment).await;
        paid.push((own, payment));
    }
    for (own, payment) in paid {
        finish_in_secret(world, own, &payment).await;
    }
    world.chain.mine(1);
}

async fn removes_the_liar(world: &mut World, lies: &mut Lies, model: &mut Model, seed: u64) {
    let leaving = [world.members[LIAR].pk(), world.members[HONEST[1]].pk()];
    let proposer = HONEST[0];
    let change = world.members[proposer]
        .propose(&leaving, 1, 2)
        .await
        .unwrap();
    let invite = world.members[proposer].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 95_000 + seed);
    world.compare(change, &HONEST, &joiner).await;
    world.admit(proposer, &joiner).await;
    world.members[proposer].ready(change).await.unwrap();
    lies.change = Some(change);
    for _ in 0..lies.rng.gen_range(1..=3) {
        let mut coins = sorted_coins(world).await;
        match lies.rng.gen_range(0..3) {
            0 => {}
            1 => coins[0].value -= 1,
            _ => {
                coins[0].value -= 1;
                coins[1].value += 1;
            }
        }
        lies.as_a_move(world, change, &coins).await;
        lies.some(world, 1).await;
    }
    for who in HONEST {
        let approve = async |member: &mut Member| member.approve_change(change).await;
        if let Err(error) = tap(world, lies, who, approve).await {
            model.refused.push(error.to_string());
        }
        lies.some(world, 1).await;
    }
    model.change_due = Some(change);
    world.members[proposer].sync().await;
    world.chain.mine(1);
}

async fn calls_off(world: &mut World, lies: &mut Lies, model: &mut Model, seed: u64) {
    let leaver = world.members[HONEST[1]].pk();
    let change = world.members[LIAR].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[LIAR].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 96_000 + seed);
    world.compare(change, &[LIAR, HONEST[0]], &joiner).await;
    world.admit(LIAR, &joiner).await;
    for who in [LIAR, HONEST[0]] {
        world.members[who].ready(change).await.unwrap();
        world.members[who].approve_change(change).await.unwrap();
    }
    lies.change = Some(change);
    let state = world.members[LIAR].state().await;
    let coins = sorted_coins(world).await;
    let moved: Vec<Coin> = state.changes[0].moves[0]
        .payments
        .iter()
        .filter_map(|id| {
            let live = &state.payment(id)?.live;
            coins.iter().find(|coin| live.coins.contains(&coin.id))
        })
        .copied()
        .collect();
    let truth = going_home(world, &moved, false, lies).await;
    lies.expect(world, model, truth).await;
    lies.some(world, 2).await;
    for who in HONEST {
        let answer = tap(world, lies, who, async |member| {
            member
                .at(async |desk| desk.call_off_change(&change, &mut rng()).await)
                .await?
        })
        .await;
        if let Err(error) = answer {
            model.refused.push(error.to_string());
        }
        lies.some(world, 1).await;
    }
    model.called_off = Some(change);
    world.chain.mine(1);
    world.chain.mine(2 * DAY);
    for who in [LIAR, HONEST[0], HONEST[1]] {
        world.members[who].sync().await;
    }
    world.chain.mine(1);
}

async fn cancels_the_rest(world: &mut World, lies: &mut Lies, model: &mut Model) {
    let id = world.members[LIAR].pay(ZEC).await.unwrap();
    if lies.rng.gen_bool(0.5) {
        world.chain.set(|node| node.swallows = true);
        world.members[HONEST[0]].approve(id).await.unwrap();
        world.chain.set(|node| node.swallows = false);
    }
    let coins = sorted_coins(world).await;
    let truth = going_home(world, &coins[..1], false, lies).await;
    lies.expect(world, model, truth).await;
    lies.some(world, 2).await;
    for who in HONEST {
        let answer = tap(world, lies, who, async |member| {
            member
                .at(async |desk| desk.cancel(&id, &mut rng()).await)
                .await?
        })
        .await;
        if let Err(error) = answer {
            model.refused.push(error.to_string());
        }
        lies.some(world, 1).await;
    }
    model.cancelled.insert(id);
    world.chain.mine(1);
    for who in [LIAR, HONEST[0], HONEST[1]] {
        world.members[who].sync().await;
    }
    world.chain.mine(1);
}

async fn combines(world: &mut World, lies: &mut Lies, model: &mut Model) {
    let coins = sorted_coins(world).await;
    let truth = going_home(world, &coins, true, lies).await;
    lies.expect(world, model, truth).await;
    lies.some(world, 2).await;
    let combined = tap(world, lies, HONEST[0], async |member| {
        member
            .at(async |desk| desk.combine_coins(&mut rng()).await)
            .await?
    })
    .await;
    let id = match combined {
        Ok(ids) => ids[0],
        Err(error) => return model.refused.push(error.to_string()),
    };
    lies.some(world, 2).await;
    let approve = async |member: &mut Member| member.approve(id).await;
    if let Err(error) = tap(world, lies, HONEST[1], approve).await {
        model.refused.push(error.to_string());
    }
    world.chain.mine(1);
    if sorted_coins(world).await.len() != 1 {
        model.refused.push("the coins weren't combined".into());
    }
}

#[tokio::test]
async fn one_dishonest_member_breaks_nothing_whatever_they_log() {
    let number = |name: &str| std::env::var(name).ok().and_then(|text| text.parse().ok());
    let first: u64 = number("ZAFE_LOG_FIRST_SEED").unwrap_or(0);
    let count: u64 = number("ZAFE_LOG_SEEDS").unwrap_or(36);
    let mut broken = Vec::new();
    for seed in first..first + count {
        broken.extend(tell(seed).await);
    }
    assert!(broken.is_empty(), "{broken:#?}");
}
