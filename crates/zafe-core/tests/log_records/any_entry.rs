use std::{
    collections::{BTreeMap, BTreeSet},
    sync::Arc,
};

use rand::seq::SliceRandom;
use zafe_bonsai::{
    approve::Approval,
    payment::{propose_cancel, propose_combined, propose_move, Coin, Proposal},
    rules::SEND_BLOCKS,
    Pczt,
};

use super::{
    false_cancel::varint,
    false_move::log_the_moves_as_payments_and_cancel,
    relogged::{log_it_again_as_a_move, pay_everything_to, rival_vault, their_signature, Planted},
    *,
};

const LIAR: usize = 0;
const HONEST: [usize; 2] = [1, 2];
const LIMIT: u64 = 10 * ZEC;
const TIPS_GUESSED: u32 = 3;
const BLOCKS_UNTIL_DEEP: u32 = 30;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Story {
    CancelsWhatWaits,
    StaysUnderTheLimit,
    RemovesTheLiar,
    CallsAChangeOff,
    CancelsWhatDoesntWait,
    CombinesCoins,
}

#[derive(Default)]
struct Model {
    cancelled: BTreeSet<TxId>,
    has_a_limit: bool,
    change_due: Option<[u8; 32]>,
    approved: BTreeSet<[u8; 32]>,
    called_off: Option<[u8; 32]>,
    refused: Vec<String>,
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
        for (change, declined) in seen_by(world, HONEST[0]).await.2 {
            let is_wrong = self.change_due == Some(change)
                && declined.iter().any(|(who, _)| self.approved.contains(who));
            if is_wrong {
                return Some("an approval didn't replace its author's decline".into());
            }
        }
        let [one, other] = HONEST;
        let (one, other) = (seen_by(world, one).await, seen_by(world, other).await);
        (one != other).then(|| "two honest phones disagree".into())
    }
}

type Declines = Vec<([u8; 32], Vec<([u8; 32], u64)>)>;

type Seen = (
    Vec<[u8; 32]>,
    Vec<(TxId, [u8; 32], PaymentStatus)>,
    Declines,
);

async fn seen_by(world: &mut World, who: usize) -> Seen {
    world.members[who]
        .at(async |desk| {
            let listed = desk
                .payments()
                .into_iter()
                .map(|(payment, status)| (payment.live.id, payment.record, status))
                .collect();
            let changes = desk.state().changes.iter();
            let declines = changes
                .map(|change| (change.id, desk.declined(change)))
                .collect();
            (
                desk.state().payments.keys().copied().collect(),
                listed,
                declines,
            )
        })
        .await
        .unwrap()
}

struct Lies {
    rng: StdRng,
    rival: Option<[u8; 32]>,
    change: Option<[u8; 32]>,
    expected: Vec<TxId>,
    has_a_policy: bool,
    comes_first: bool,
}

fn in_log_order(state: &VaultState) -> Vec<Arc<zafe_core::vault::LoggedPayment>> {
    let mut known: Vec<_> = state.payments.values().cloned().collect();
    known.sort_by_key(|payment| payment.index);
    known
}

fn id_of(pczt: &[u8]) -> Option<TxId> {
    Pczt::parse(pczt).ok()?.txid().ok()
}

impl Lies {
    fn with_false_values(&mut self, pczt: &[u8]) -> Option<Vec<u8>> {
        let id = id_of(pczt)?;
        let parsed = Pczt::parse(pczt).ok()?;
        let values: Vec<u64> = parsed
            .transparent()
            .pq_inputs()
            .iter()
            .map(|input| *input.value())
            .collect();
        let picked: Vec<u64> = values.choose_multiple(&mut self.rng, 2).copied().collect();
        let [less, more] = picked[..] else {
            return None;
        };
        let with = |bytes: &[u8], known: u64, lie: u64| -> Vec<Vec<u8>> {
            let (known, lie) = (varint(known), varint(lie));
            (0..bytes.len())
                .filter(|at| known.len() == lie.len() && bytes[*at..].starts_with(&known))
                .map(|at| {
                    let mut changed = bytes.to_vec();
                    changed[at..at + lie.len()].copy_from_slice(&lie);
                    changed
                })
                .collect()
        };
        with(pczt, less, less - 1)
            .iter()
            .flat_map(|changed| with(changed, more, more + 1))
            .find(|changed| id_of(changed) == Some(id))
    }

    fn with_a_false_byte(&mut self, pczt: &[u8]) -> Option<Vec<u8>> {
        let mut rng = StdRng::seed_from_u64(self.rng.gen());
        let id = id_of(pczt)?;
        (0..64).find_map(|_| {
            let mut changed = pczt.to_vec();
            let at = rng.gen_range(0..changed.len());
            changed[at] ^= 1 << rng.gen_range(0..8);
            (id_of(&changed) == Some(id)).then_some(changed)
        })
    }

    fn altered(&mut self, pczt: &[u8]) -> Vec<u8> {
        let lie = match self.rng.gen_range(0..4) {
            0 => None,
            1 => self.with_a_false_byte(pczt),
            _ => self.with_false_values(pczt),
        };
        lie.unwrap_or_else(|| pczt.to_vec())
    }

    async fn log(&mut self, world: &mut World, event: VaultEvent) -> bool {
        world.members[LIAR].log(&event).await.is_ok()
    }

    async fn as_a_payment(&mut self, world: &mut World, pczt: &[u8]) {
        let state = world.members[LIAR].state().await;
        let known = in_log_order(&state);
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

    async fn as_a_move(&mut self, world: &mut World, change: [u8; 32], coins: &[Coin], ahead: u32) {
        let member = &mut world.members[LIAR];
        let state = member.state().await;
        let Some(formed) = state.change(&change).and_then(|known| known.formed.clone()) else {
            return;
        };
        let rules = self.has_a_policy.then(policy);
        let mut bench = Bench::of(member, rules, 7 * DAY).await;
        bench.coins = coins.to_vec();
        let window = state
            .descriptor
            .proposal_expiry_blocks
            .min(zafe_bonsai::rules::APPROVAL_BLOCKS);
        bench.tip.height += ahead;
        let timing = Timing {
            tip: bench.tip,
            window,
            delay: self.has_a_policy.then_some(Delay::OneDay),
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
        let Ok(proposals) = (match self.rng.gen_bool(0.9) || self.comes_first {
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
        self.expected.extend(&ids);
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
        let known = in_log_order(&state);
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
        let event = match self.rng.gen_range(0..12) {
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
            8 if picked.cancel.is_some() => VaultEvent::Cancel {
                record: picked.record,
                signature: None,
                at: NOW,
            },
            8 => return,
            9 => match state.changes.choose(&mut self.rng) {
                Some(change) => VaultEvent::ChangeDecline {
                    change: change.id,
                    at: NOW,
                },
                None => return,
            },
            10 => VaultEvent::PolicyDecline {
                change: state.changes.first().map_or(id, |change| change.id),
                at: NOW,
            },
            _ => match self.rival.filter(|_| self.rng.gen_bool(0.1)) {
                Some(change) => VaultEvent::ChangeTakeBack { change, at: NOW },
                None => return,
            },
        };
        self.log(world, event).await;
    }

    async fn takes_back_what_they_can(&mut self, world: &mut World) {
        let state = world.members[LIAR].state().await;
        let liar = world.members[LIAR].pk();
        let known = in_log_order(&state);
        for known in known.iter().filter(|known| known.author == liar) {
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
        if self.rng.gen_bool(0.2) {
            self.takes_back_what_they_can(world).await;
        }
    }

    async fn with_a_lie_for_sure(&mut self, world: &mut World, pczt: &[u8]) {
        let (pczt, purpose) = match self.with_false_values(pczt) {
            Some(changed) => (changed, Purpose::ToOurselves),
            None => (pczt.to_vec(), Purpose::Pay(vec![payee(ZEC)])),
        };
        let event = VaultEvent::Payment {
            pczt,
            purpose,
            replaces: Vec::new(),
            cancel: None,
            at: NOW,
        };
        assert!(self.log(world, event).await, "the lie is logged");
    }

    async fn expect(&mut self, world: &mut World, truth: Vec<Proposal>) {
        for proposal in truth {
            self.expected.push(proposal.id);
            if self.comes_first {
                self.with_a_lie_for_sure(world, &proposal.pczt).await;
            } else {
                self.as_a_payment(world, &proposal.pczt).await;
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
        Err(PayError::Chain(_) | PayError::Refused(_)) if lag > 0 => {
            lies.takes_back_what_they_can(world).await;
            act(&mut world.members[who]).await
        }
        answer => answer,
    }
}

#[derive(Clone, Copy)]
enum Guess {
    Transfer,
    Combined,
    Cancel,
}

async fn going_home(world: &mut World, coins: &[Coin], guess: Guess) -> Vec<Proposal> {
    let member = &mut world.members[LIAR];
    let window = member.state().await.descriptor.proposal_expiry_blocks;
    let bench = Bench::of(member, None, 7 * DAY).await;
    let tips = 0..TIPS_GUESSED;
    tips.map(|ahead| {
        let timing = Timing {
            tip: zafe_bonsai::chain::Tip {
                height: bench.tip.height + ahead,
                ..bench.tip
            },
            window,
            delay: None,
        };
        let (chain, vault) = (&bench.chain, &bench.vault);
        match guess {
            Guess::Combined => propose_combined(chain, vault, coins, &timing, &mut zrng()),
            Guess::Transfer => propose_transfer(chain, vault, vault, coins, &timing, &mut zrng()),
            Guess::Cancel => {
                let ids: Vec<_> = coins.iter().map(|coin| coin.id).collect();
                propose_cancel(chain, vault, &ids, coins, timing.tip, window, &mut zrng())
            }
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

async fn tell(story: Story, seed: u64, comes_first: bool) -> (usize, Option<String>) {
    let mut lies = Lies {
        rng: StdRng::seed_from_u64(seed),
        rival: None,
        change: None,
        expected: Vec::new(),
        has_a_policy: false,
        comes_first,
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
        Story::RemovesTheLiar if seed.is_multiple_of(2) => Some(policy()),
        _ => None,
    };
    lies.has_a_policy = policy.is_some();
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
        .filter(|id| state.records_of(id).count() > 1)
        .count();
    let broken = model.broken(&mut world).await;
    println!(
        "seed {seed} {story:?}{}: {} records of {} transactions, {} guessed first; {}",
        if comes_first { ", lies first" } else { "" },
        state.payments.len(),
        state.transactions.len(),
        model.lies_before_the_truth,
        broken.as_deref().unwrap_or("holds")
    );
    let broken = broken.map(|why| format!("seed {seed} {story:?}: {why}"));
    (model.lies_before_the_truth, broken)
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
    if let Err(error) = tapped.map(drop).or_else(is_over_already) {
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
    for ahead in 0..TIPS_GUESSED {
        let mut coins = sorted_coins(world).await;
        match lies.rng.gen_range(0..6) {
            0 if !lies.comes_first => {}
            1 if !lies.comes_first => coins[0].value -= 1,
            _ => {
                coins[0].value -= 1;
                coins[1].value += 1;
            }
        }
        lies.as_a_move(world, change, &coins, ahead).await;
        lies.some(world, 1).await;
    }
    if lies.rng.gen_bool(0.5) {
        log_the_moves_as_payments_and_cancel(&mut world.members[LIAR], change, false).await;
    }
    let declines = VaultEvent::ChangeDecline { change, at: NOW };
    for who in [LIAR, HONEST[0], HONEST[1]] {
        if lies.rng.gen_bool(0.5) {
            world.members[who].log(&declines).await.ok();
        }
    }
    for who in HONEST {
        let approve = async |member: &mut Member| member.approve_change(change).await;
        let answer = tap(world, lies, who, approve).await;
        println!(
            "{who} approves the change at {}: {answer:?}",
            world.chain.height()
        );
        if answer.is_ok() {
            model.approved.insert(world.members[who].pk());
        }
        if let Err(error) = answer.or_else(is_over_already) {
            model.refused.push(error.to_string());
        }
        lies.some(world, 1).await;
    }
    model.change_due = Some(change);
    let is_signable = lies.rng.gen_bool(0.3);
    log_the_moves_as_payments_and_cancel(&mut world.members[LIAR], change, is_signable).await;
    lies.some(world, 1).await;
    for who in HONEST {
        world.members[who].sync().await;
    }
    world.chain.mine(1);
    let is_lapsed = world.members[proposer].change(change).await == ChangeStatus::Lapsed;
    if is_signable && is_lapsed {
        world.chain.mine(BLOCKS_UNTIL_DEEP);
        for who in HONEST {
            if let Err(error) = world.members[who].approve_change(change).await {
                model.refused.push(error.to_string());
            }
        }
    }
    let status = world.members[proposer].change(change).await;
    if let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = status
    {
        world.chain.mine_to(sends_at);
    }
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
    let truth = going_home(world, &moved, Guess::Transfer).await;
    lies.expect(world, truth).await;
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
    world.chain.set(|node| node.swallows = true);
    if lies.rng.gen_bool(0.5) || lies.comes_first {
        world.members[HONEST[0]].approve(id).await.unwrap();
    }
    let coins = sorted_coins(world).await;
    let truth = going_home(world, &coins[..1], Guess::Cancel).await;
    lies.expect(world, truth).await;
    lies.some(world, 2).await;
    for who in HONEST {
        let answer = tap(world, lies, who, async |member| {
            member
                .at(async |desk| desk.cancel(&id, &mut rng()).await)
                .await?
        })
        .await;
        println!("{who} cancels {id} at {}: {answer:?}", world.chain.height());
        if let Err(error) = answer.map(drop).or_else(is_over_already) {
            model.refused.push(error.to_string());
        }
        lies.some(world, 1).await;
    }
    model.cancelled.insert(id);
    world.chain.set(|node| node.swallows = false);
    for who in HONEST {
        world.members[who].sync().await;
    }
    world.chain.mine(1);
}

fn is_over_already(error: PayError) -> Result<(), PayError> {
    match error {
        PayError::Moved | PayError::Over(PaymentStatus::TakenBack) => Ok(()),
        error => Err(error),
    }
}

async fn combines(world: &mut World, lies: &mut Lies, model: &mut Model) {
    let coins = sorted_coins(world).await;
    let truth = going_home(world, &coins, Guess::Combined).await;
    lies.expect(world, truth).await;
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

async fn holds(story: Story, start: u64) {
    let number = |name: &str| std::env::var(name).ok().and_then(|text| text.parse().ok());
    let first = start + number("ZAFE_LOG_FIRST_SEED").unwrap_or(0);
    let count = number("ZAFE_LOG_SEEDS").unwrap_or(3);
    for seed in first..first + count {
        let (_, broken) = tell(story, seed, false).await;
        assert_eq!(broken, None);
    }
    let has_guesses = !matches!(story, Story::CancelsWhatWaits | Story::StaysUnderTheLimit);
    for seed in (first..first + count.div_ceil(3)).filter(|_| has_guesses) {
        let (guessed, broken) = tell(story, seed, true).await;
        assert_eq!(broken, None);
        assert!(
            guessed > 0,
            "seed {seed} {story:?}: no lie came before the truth"
        );
    }
}

#[tokio::test]
async fn whatever_one_member_logs_a_cancel_stops_what_waits() {
    holds(Story::CancelsWhatWaits, 1_000).await;
}

#[tokio::test]
async fn whatever_one_member_logs_the_limit_holds() {
    holds(Story::StaysUnderTheLimit, 2_000).await;
}

#[tokio::test]
async fn whatever_one_member_logs_the_others_can_remove_them() {
    holds(Story::RemovesTheLiar, 3_000).await;
}

#[tokio::test]
async fn whatever_one_member_logs_a_change_can_be_called_off() {
    holds(Story::CallsAChangeOff, 4_000).await;
}

#[tokio::test]
async fn whatever_one_member_logs_a_payment_that_doesnt_wait_can_be_cancelled() {
    holds(Story::CancelsWhatDoesntWait, 5_000).await;
}

#[tokio::test]
async fn whatever_one_member_logs_coins_can_be_combined() {
    holds(Story::CombinesCoins, 6_000).await;
}
