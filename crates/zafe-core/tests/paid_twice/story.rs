use std::{
    collections::{BTreeMap, BTreeSet},
    sync::Mutex,
};

use rand::{rngs::StdRng, seq::SliceRandom, Rng, SeedableRng};
use zafe_bonsai::{
    approve::Approval,
    check::{Intent, Refusal},
    keys::MemberId,
    payment::{Coin, Payee},
    spending::CoinId,
    TxId,
};
use zafe_core::{
    chain_access::ChainServer,
    member_keys::PolicyTerms,
    payments::{Cancelled, PayError, PaymentStatus},
    vault::{PayeeTerms, Purpose},
};
use zcash_address::{
    unified::{self, Encoding, Receiver},
    ToAddress, ZcashAddress,
};
use zcash_protocol::consensus::NetworkType;

use super::{
    adapter::{finish_outside, members_of, Book, Home, Member, Record, Signed, BLOCK_SECS, WINDOW},
    ending::{Ending, Possible},
};
use crate::common::chain::{read, spend_signed_by_strangers, TestChain, START, ZEC};

const DAY: u32 = 3456;
const LIMIT: u64 = 10 * ZEC;
const DEPOSITS: [u64; 3] = [30 * ZEC, 30 * ZEC, 8 * ZEC];
const SPENT_BEFORE: u64 = 10 * ZEC;
const ROOM_FOR_FEES: u64 = ZEC;
const MARGIN: u32 = 31;
const MOST_INPUTS_ANYWHERE: usize = 5;
const PAYEES: [u8; 2] = [7, 9];

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Kind {
    Pay,
    Approve,
    GiveUp,
    Decline,
    OpenTheApp,
    Combine,
    LoseThePhone,
    BlocksPass,
    Deposit,
    LiarPays,
    LiarApproves,
    LiarCancels,
    Copy,
    Relabel,
    Forge,
    GuessAStop,
    RemoveSomeone,
    ApproveTheChange,
    LiarApprovesTheChange,
    CallOff,
}

const EVERYDAY: [(Kind, u32); 16] = [
    (Kind::Pay, 30),
    (Kind::Approve, 22),
    (Kind::GiveUp, 18),
    (Kind::Decline, 2),
    (Kind::OpenTheApp, 2),
    (Kind::Combine, 1),
    (Kind::LoseThePhone, 1),
    (Kind::BlocksPass, 7),
    (Kind::Deposit, 4),
    (Kind::LiarPays, 2),
    (Kind::LiarApproves, 6),
    (Kind::LiarCancels, 2),
    (Kind::Copy, 9),
    (Kind::Relabel, 5),
    (Kind::Forge, 13),
    (Kind::GuessAStop, 2),
];

const DURING_A_CHANGE: [(Kind, u32); 12] = [
    (Kind::Pay, 13),
    (Kind::Approve, 16),
    (Kind::GiveUp, 20),
    (Kind::Combine, 3),
    (Kind::BlocksPass, 3),
    (Kind::LiarApproves, 10),
    (Kind::Relabel, 6),
    (Kind::GuessAStop, 14),
    (Kind::RemoveSomeone, 16),
    (Kind::ApproveTheChange, 4),
    (Kind::LiarApprovesTheChange, 4),
    (Kind::CallOff, 1),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Step {
    pub kind: Kind,
    pub dice: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Shape {
    pub needed: usize,
    pub members: usize,
    pub liars: usize,
    pub coins: usize,
    pub spent_before: usize,
    pub has_a_limit: bool,
    pub server_lies: bool,
    pub changes_members: bool,
}

#[derive(Clone, Debug)]
pub struct Plan {
    pub seed: u64,
    pub shape: Shape,
    pub steps: Vec<Step>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Hole {
    Twice,
    TwiceOnPaper,
    Limit,
    Stuck,
    CalledOff,
}

#[derive(Clone, Debug)]
pub struct Broken {
    pub hole: Hole,
    pub why: String,
}

impl Plan {
    pub fn of(seed: u64) -> Self {
        let mut rng = StdRng::seed_from_u64(seed);
        let sizes = [
            (2, 3),
            (2, 3),
            (2, 3),
            (2, 3),
            (2, 2),
            (2, 4),
            (3, 4),
            (3, 5),
            (5, 6),
        ];
        let (needed, members) = *sizes.choose(&mut rng).unwrap();
        let changes_members = members > needed && rng.gen_bool(0.35);
        let liars = needed - 1;
        let shape = Shape {
            needed,
            members,
            liars,
            coins: *[1, 1, 2, 3, 6].choose(&mut rng).unwrap(),
            spent_before: match rng.gen_bool(0.25) {
                true => rng.gen_range(1..=12),
                false => 0,
            },
            has_a_limit: rng.gen_bool(0.45),
            server_lies: !changes_members && rng.gen_bool(0.25),
            changes_members,
        };
        let weights: &[(Kind, u32)] = match changes_members {
            true => &DURING_A_CHANGE,
            false => &EVERYDAY,
        };
        let steps = (0..rng.gen_range(12..=26))
            .map(|_| Step {
                kind: weights.choose_weighted(&mut rng, |one| one.1).unwrap().0,
                dice: rng.gen(),
            })
            .collect();
        Self { seed, shape, steps }
    }
}

struct Invoice {
    payee: u8,
    amount: u64,
    attempts: Vec<TxId>,
}

#[derive(Clone, Copy)]
struct Made {
    payee: u8,
    invoice: Option<usize>,
    amount: u64,
    by_honest: bool,
}

struct Story {
    seed: u64,
    deposits: u64,
    shape: Shape,
    members: Vec<Member>,
    chain: TestChain,
    dice: StdRng,
    invoices: Vec<Invoice>,
    made: BTreeMap<TxId, Made>,
    let_go: BTreeMap<TxId, usize>,
    asked_for: BTreeSet<TxId>,
    being_cancelled: BTreeSet<TxId>,
    was_warned: BTreeSet<(MemberId, TxId)>,
    sent: BTreeMap<TxId, Vec<u8>>,
    change: Option<[u8; 32]>,
    was_asked_to_call_off: bool,
    amounts_used: u64,
    broken: Vec<Broken>,
    told: Mutex<Vec<String>>,
}

fn address_of(payee: u8, is_unified: bool) -> String {
    if !is_unified {
        return ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [payee; 20]).encode();
    }
    let address = unified::Address::try_from_items(
        unified::Revision::R2,
        vec![unified::Uitem::Data(Receiver::P2pkh([payee; 20]))],
    );
    ZcashAddress::from_unified(NetworkType::Regtest, address.unwrap()).encode()
}

fn terms(address: String, amount: u64) -> PayeeTerms {
    PayeeTerms {
        address,
        amount,
        memo: Vec::new(),
    }
}

fn payee(address: String, amount: u64) -> Payee {
    Payee {
        address,
        amount,
        memo: None,
    }
}

fn short(id: &TxId) -> String {
    id.to_string()[..6].to_owned()
}

fn is_over(status: PaymentStatus) -> bool {
    matches!(
        status,
        PaymentStatus::TakenBack
            | PaymentStatus::Declined
            | PaymentStatus::Cancelled
            | PaymentStatus::NotApprovedInTime
            | PaymentStatus::Expired
            | PaymentStatus::CoinsSpentElsewhere { .. }
    )
}

fn is_agreed(status: PaymentStatus) -> bool {
    matches!(
        status,
        PaymentStatus::Approved | PaymentStatus::Waiting { .. } | PaymentStatus::Mined { .. }
    )
}

fn named_by(error: &PayError) -> Option<TxId> {
    match error {
        PayError::Refused(why) => why.iter().find_map(|refusal| match refusal {
            Refusal::CoinHeld(id) => Some(*id),
            _ => None,
        }),
        _ => None,
    }
}

fn is_about_the_limit(error: &PayError) -> bool {
    let is_time = |refusal: &Refusal| {
        matches!(
            refusal,
            Refusal::MustWait | Refusal::MustNotWait | Refusal::TooLateToSign | Refusal::Policy(_)
        )
    };
    matches!(error, PayError::Refused(why) if why.iter().any(is_time))
}

fn is_about_a_change(error: &PayError) -> bool {
    matches!(error, PayError::MembersChanging | PayError::Moved)
}

impl Story {
    async fn begin(plan: &Plan) -> Self {
        let shape = plan.shape;
        let policy = shape.has_a_limit.then_some(PolicyTerms {
            limit: LIMIT,
            period_days: 7,
            delay_days: 1,
        });
        let size = (shape.needed as u16, shape.members as u16);
        let chain = TestChain::new();
        let members = members_of(size, 50_000 + plan.seed, policy, &chain).await;
        let mut story = Self {
            seed: plan.seed,
            deposits: 0,
            shape,
            members,
            chain,
            dice: StdRng::seed_from_u64(plan.seed),
            invoices: Vec::new(),
            made: BTreeMap::new(),
            let_go: BTreeMap::new(),
            asked_for: BTreeSet::new(),
            being_cancelled: BTreeSet::new(),
            was_warned: BTreeSet::new(),
            sent: BTreeMap::new(),
            change: None,
            was_asked_to_call_off: false,
            amounts_used: 0,
            broken: Vec::new(),
            told: Mutex::default(),
        };
        if shape.spent_before > 0 {
            let address = story.members[0].vault().address();
            story.fund(&address, &vec![SPENT_BEFORE; shape.spent_before]);
            story.spend_what_was_there().await;
        }
        story.deposit(shape.coins);
        story
    }

    async fn spend_what_was_there(&mut self) {
        let coins = self.members[0].book().await.unspent;
        let (members, needed) = (&self.members, self.shape.needed);
        let done: Vec<Vec<u8>> = std::thread::scope(|scope| {
            let each = coins.iter().map(|coin| {
                scope.spawn(move || {
                    let one = std::slice::from_ref(coin);
                    let made = members[0].build_home(one, Home::Transfer, 0).unwrap();
                    let approvals: Vec<Approval> = members[..needed]
                        .iter()
                        .map(|member| {
                            member
                                .sign_outside(&made.pczt, one, Intent::ToOurselves)
                                .unwrap()
                        })
                        .collect();
                    finish_outside(&members[0].vault(), &made.pczt, &approvals).unwrap()
                })
            });
            let all: Vec<_> = each.collect();
            all.into_iter().map(|one| one.join().unwrap()).collect()
        });
        for bytes in done {
            self.chain.clone().send(&bytes).await.unwrap();
        }
        self.pass(40);
    }

    fn deposit(&mut self, count: usize) {
        let address = self.members[0].vault().address();
        let values: Vec<u64> = (0..count)
            .map(|_| *DEPOSITS.choose(&mut self.dice).unwrap())
            .collect();
        self.fund(&address, &values);
    }

    fn fund(&mut self, address: &str, values: &[u64]) {
        for value in values {
            self.deposits += 1;
            let mut txid = [0; 32];
            txid[..8].copy_from_slice(&self.seed.to_le_bytes());
            txid[8..16].copy_from_slice(&self.deposits.to_le_bytes());
            let coin = CoinId { txid, index: 0 };
            let bytes = spend_signed_by_strangers(coin, &[(address, *value)]);
            self.chain.set(|node| node.mempool.push(bytes));
        }
        self.chain.mine(1);
    }

    fn liar(&mut self) -> usize {
        self.dice.gen_range(0..self.shape.liars)
    }

    fn honest(&mut self) -> usize {
        self.dice.gen_range(self.shape.liars..self.shape.members)
    }

    fn honest_keys(&self) -> BTreeSet<MemberId> {
        self.members[self.shape.liars..]
            .iter()
            .map(Member::key)
            .collect()
    }

    fn say(&self, text: impl FnOnce() -> String) {
        self.told.lock().unwrap().push(text());
    }

    fn breaks(&mut self, hole: Hole, why: String) {
        self.say(|| format!("{hole:?}: {why}"));
        self.broken.push(Broken { hole, why });
    }

    fn pass(&mut self, blocks: u32) {
        self.keep_what_was_sent();
        self.chain.mine(blocks);
        let secs = u64::from(blocks) * BLOCK_SECS;
        self.chain.set(|node| node.later_secs += secs);
        for member in &mut self.members {
            member.now += secs;
        }
    }

    fn keep_what_was_sent(&mut self) {
        let mut waiting = Vec::new();
        self.chain.set(|node| waiting = node.mempool.clone());
        for bytes in waiting {
            self.sent.insert(read(&bytes).txid(), bytes);
        }
    }

    async fn take(&mut self, step: Step) {
        self.dice = StdRng::seed_from_u64(step.dice);
        match step.kind {
            Kind::Pay => self.pay().await,
            Kind::Approve => self.approve().await,
            Kind::GiveUp => self.give_up().await,
            Kind::Decline => self.decline().await,
            Kind::OpenTheApp => {
                let who = self.honest();
                self.members[who].open_the_app().await.ok();
            }
            Kind::Combine => self.combine().await,
            Kind::LoseThePhone => {
                let who = self.honest();
                self.members[who].lose_the_phone();
                self.say(|| format!("{who} starts on a new phone"));
            }
            Kind::BlocksPass => self.blocks_pass(),
            Kind::Deposit => {
                let count = self.dice.gen_range(1..=3);
                self.keep_what_was_sent();
                self.deposit(count);
                self.say(|| format!("{count} deposits"));
            }
            Kind::LiarPays => self.liar_pays().await,
            Kind::LiarApproves => self.liar_approves().await,
            Kind::LiarCancels => self.liar_cancels().await,
            Kind::Copy => self.copy().await,
            Kind::Relabel => self.relabel().await,
            Kind::Forge => self.forge().await,
            Kind::GuessAStop => self.guess_a_stop().await,
            Kind::RemoveSomeone => self.remove_someone().await,
            Kind::ApproveTheChange => self.approve_the_change().await,
            Kind::LiarApprovesTheChange => {
                let who = self.liar();
                if let Some(change) = self.change {
                    let answer = self.members[who].approve_change(change).await;
                    self.say(|| format!("liar {who} approves the change: {answer:?}"));
                    if answer.is_err() {
                        let logged = self.members[who].approve_change_outside(change).await;
                        self.say(|| format!("liar {who} approves it outside: {logged:?}"));
                    }
                }
            }
            Kind::CallOff => {
                let who = self.honest();
                if let Some(change) = self.change {
                    if let Ok(id) = self.members[who].call_off(change).await {
                        self.asked_for.insert(id);
                        self.was_asked_to_call_off = true;
                    }
                }
            }
        }
        self.keep_what_was_sent();
        self.check_the_change().await;
    }

    fn blocks_pass(&mut self) {
        if self.shape.server_lies {
            let mut dice = self.dice.clone();
            self.chain
                .set(|node| node.mempool.retain(|_| dice.gen_bool(0.6)));
        }
        let choices = [(1, 6), (40, 6), (DAY, 2), (WINDOW + 50, 2)];
        let blocks = choices
            .choose_weighted(&mut self.dice, |one| one.1)
            .unwrap()
            .0;
        self.pass(blocks);
        let height = self.chain.height();
        self.say(|| format!("{blocks} blocks pass, now {height}"));
    }

    async fn standing_attempts(&mut self, who: usize) -> BTreeMap<TxId, PaymentStatus> {
        let shown = self.members[who].shown().await;
        shown.into_iter().map(|one| (one.id, one.status)).collect()
    }

    fn may_still_happen(&self, id: &TxId, shown: &BTreeMap<TxId, PaymentStatus>) -> bool {
        match shown.get(id) {
            Some(status) if is_agreed(*status) => true,
            Some(status) if is_over(*status) => false,
            _ => !self.let_go.contains_key(id),
        }
    }

    fn some_payee(&mut self) -> u8 {
        PAYEES[usize::from(self.dice.gen_bool(0.3))]
    }

    fn new_invoice(&mut self) -> usize {
        self.amounts_used += 1000;
        let is_large = self.shape.has_a_limit && self.dice.gen_bool(0.35);
        let base = match is_large {
            true => 12 * ZEC,
            false => *[ZEC, ZEC, 6 * ZEC].choose(&mut self.dice).unwrap(),
        };
        let payee = self.some_payee();
        self.invoices.push(Invoice {
            payee,
            amount: base + self.amounts_used,
            attempts: Vec::new(),
        });
        self.invoices.len() - 1
    }

    fn choose_an_invoice(&mut self, shown: &BTreeMap<TxId, PaymentStatus>) -> usize {
        let is_due = |invoice: &Invoice| {
            let mut attempts = invoice.attempts.iter();
            !attempts.any(|id| self.may_still_happen(id, shown))
        };
        let due: Vec<usize> = (0..self.invoices.len())
            .filter(|index| is_due(&self.invoices[*index]))
            .collect();
        match due.choose(&mut self.dice) {
            Some(index) if self.dice.gen_bool(0.85) => *index,
            _ => self.new_invoice(),
        }
    }

    async fn pay(&mut self) {
        let who = self.honest();
        let shown = self.standing_attempts(who).await;
        let index = self.choose_an_invoice(&shown);
        self.pay_an_invoice(who, index).await;
    }

    async fn pay_an_invoice(&mut self, who: usize, index: usize) {
        let (to, amount) = (self.invoices[index].payee, self.invoices[index].amount);
        let address = address_of(to, self.dice.gen_bool(0.25));
        let before = self.members[who].book().await;
        let mut answer = self.members[who].pay(terms(address.clone(), amount)).await;
        let warned = matches!(answer, Err(PayError::MayPayTwice(_)));
        if warned {
            self.say(|| format!("{who} is warned: {answer:?}"));
            if self.dice.gen_bool(0.5) {
                return;
            }
            answer = self.members[who].pay_anyway(terms(address, amount)).await;
        }
        self.say(|| match &answer {
            Ok(id) => format!("{who} pays invoice {index} to {to}: {}", short(id)),
            Err(error) => format!("{who} can't pay invoice {index} to {to}: {error}"),
        });
        match answer {
            Ok(id) => {
                if warned {
                    self.was_warned.insert((self.members[who].key(), id));
                }
                self.explain(id, index, &before);
                self.invoices[index].attempts.push(id);
                let made = Made {
                    payee: to,
                    invoice: Some(index),
                    amount,
                    by_honest: true,
                };
                self.made.insert(id, made);
                self.check_that_it_doesnt_collide(who, id, &before).await;
            }
            Err(error) => {
                let is_fine = self.shape.server_lies
                    || is_about_a_change(&error)
                    || self.is_the_honest_ones_doing(&error, &before)
                    || self.was_signed_before(to, None, &before)
                    || self.free_money(&before, &[]) < amount + ROOM_FOR_FEES;
                if !is_fine {
                    self.breaks(Hole::Stuck, format!("{who} can't pay {to}: {error}"));
                }
            }
        }
    }

    fn explain(&self, id: TxId, index: usize, book: &Book) {
        let payee = self.invoices[index].payee;
        let is_for_them = |(id, made): &(&TxId, &Made)| {
            made.payee == payee && book.signed.get(id).is_some_and(|one| !one.mined)
        };
        let rivals = self.made.iter().filter(is_for_them).count();
        for old in &self.invoices[index].attempts {
            let Some(coins) = book.signed.get(old).map(|one| &one.coins) else {
                continue;
            };
            let holds_it = |(other, one): &(&TxId, &Signed)| {
                *other != old
                    && self.is_signed(one)
                    && !self.let_go.contains_key(other)
                    && one.coins.iter().any(|coin| coins.contains(coin))
            };
            let holders: Vec<String> = book
                .signed
                .iter()
                .filter(holds_it)
                .map(|(other, _)| short(other))
                .collect();
            self.say(|| {
                format!(
                    "{} after {}: {rivals} payments to {payee}, its coins also in {holders:?}",
                    short(&id),
                    short(old)
                )
            });
        }
    }

    fn is_signed(&self, one: &Signed) -> bool {
        let honest = self.honest_keys();
        one.signers.iter().any(|key| honest.contains(key))
    }

    fn can_still_go_out(&self, one: &Signed, book: &Book) -> bool {
        let is_there = |id| book.unspent.iter().any(|coin| coin.id == id);
        one.expiry + MARGIN > book.height && one.coins.iter().all(|id| is_there(*id))
    }

    fn is_the_honest_ones_doing(&self, error: &PayError, book: &Book) -> bool {
        named_by(error).is_some_and(|id| {
            let is_signed = book.signed.get(&id).is_some_and(|one| self.is_signed(one));
            is_signed || self.being_cancelled.contains(&id)
        })
    }

    fn was_signed_before(&self, payee: u8, except: Option<TxId>, book: &Book) -> bool {
        self.made
            .iter()
            .filter(|(id, made)| made.payee == payee && Some(**id) != except)
            .filter(|(id, _)| !self.let_go.contains_key(id))
            .filter_map(|(id, _)| book.signed.get(id))
            .any(|one| self.is_signed(one) && !one.mined && one.expiry + MARGIN > book.height)
    }

    fn free_money(&self, book: &Book, more_held: &[TxId]) -> u64 {
        let is_held = |coin: &Coin| {
            book.signed.iter().any(|(id, one)| {
                one.coins.contains(&coin.id)
                    && (more_held.contains(id)
                        || ((self.is_signed(one) || one.signers.len() > 1)
                            && !self.let_go.contains_key(id)
                            && self.can_still_go_out(one, book)))
            })
        };
        let free = book.unspent.iter().filter(|coin| !is_held(coin));
        let mut values: Vec<u64> = free.map(|coin| coin.value).collect();
        values.sort_unstable_by(|one, other| other.cmp(one));
        values.iter().take(MOST_INPUTS_ANYWHERE).sum()
    }

    async fn check_that_it_doesnt_collide(&mut self, who: usize, id: TxId, before: &Book) {
        let made = self.made[&id];
        let after = self.members[who].book().await;
        let coins = after.signed[&id].coins.clone();
        let is_open = |other: &TxId, one: &Signed| {
            self.made.get(other).is_some_and(|made| made.by_honest)
                && !self.let_go.contains_key(other)
                && self.is_signed(one)
                && self.can_still_go_out(one, before)
        };
        let open: Vec<TxId> = before
            .signed
            .iter()
            .filter(|(other, one)| is_open(other, one))
            .map(|(other, _)| *other)
            .collect();
        let hit = open.iter().find(|other| {
            let theirs = &before.signed[*other].coins;
            theirs.iter().any(|coin| coins.contains(coin))
        });
        let has_room = self.free_money(before, &open) >= made.amount + ROOM_FOR_FEES;
        let is_fine = self.shape.server_lies || self.was_paid_for(made.payee, id, before);
        if let Some(other) = hit.filter(|_| has_room && !is_fine) {
            let why = format!("{} takes a coin of {}", short(&id), short(other));
            self.breaks(Hole::Stuck, why);
        }
    }

    fn was_paid_for(&self, payee: u8, except: TxId, book: &Book) -> bool {
        self.made
            .iter()
            .filter(|(id, made)| made.payee == payee && **id != except)
            .filter_map(|(id, _)| book.signed.get(id))
            .any(|one| !one.signers.is_empty() && !one.mined)
    }

    async fn approve(&mut self) {
        let who = self.honest();
        let shown = self.members[who].shown().await;
        let statuses: BTreeMap<TxId, PaymentStatus> =
            shown.iter().map(|one| (one.id, one.status)).collect();
        let before = self.members[who].book().await;
        let mine = self.members[who].key();
        let wanted: Vec<TxId> = shown
            .iter()
            .filter(|one| matches!(one.status, PaymentStatus::Open))
            .filter(|one| !before.signed[&one.id].signers.contains(&mine))
            .filter(|one| match &one.payees {
                None => self.asked_for.contains(&one.id),
                Some(payees) => self.is_what_was_meant(one.id, payees, &statuses),
            })
            .map(|one| one.id)
            .collect();
        let Some(id) = wanted.choose(&mut self.dice).copied() else {
            return;
        };
        let mut answer = self.members[who].approve(id).await;
        if matches!(answer, Err(PayError::MayPayTwice(_))) {
            self.say(|| format!("{who} is warned about {}: {answer:?}", short(&id)));
            if self.dice.gen_bool(0.5) {
                return;
            }
            self.was_warned.insert((mine, id));
            answer = self.members[who].approve_anyway(id).await;
        }
        self.say(|| format!("{who} approves {}: {answer:?}", short(&id)));
        let Err(error) = answer else {
            return;
        };
        let Some(made) = self.made.get(&id).copied().filter(|made| made.by_honest) else {
            return;
        };
        let coins = &before.signed[&id].coins;
        let holds_its_coin = |(other, one): (&TxId, &Signed)| {
            *other != id
                && !self.let_go.contains_key(other)
                && self.is_signed(one)
                && one.coins.iter().any(|coin| coins.contains(coin))
        };
        let place = |id: &TxId| before.logged.iter().position(|one| one.id == *id);
        let couldnt_name_it = named_by(&error)
            .and_then(|other| self.let_go.get(&other))
            .is_some_and(|length| place(&id).is_some_and(|place| place < *length));
        let is_fine = self.shape.server_lies
            || couldnt_name_it
            || is_about_a_change(&error)
            || is_about_the_limit(&error)
            || matches!(error, PayError::Over(_))
            || self.is_the_honest_ones_doing(&error, &before)
                && !self.names_what_was_let_go(&error)
            || self.was_signed_before(made.payee, Some(id), &before)
            || before.signed.iter().any(holds_its_coin)
            || !self.can_still_go_out(&before.signed[&id], &before);
        if !is_fine {
            let why = format!("{who} can't approve {}: {error}", short(&id));
            self.breaks(Hole::Stuck, why);
        }
    }

    fn names_what_was_let_go(&self, error: &PayError) -> bool {
        named_by(error).is_some_and(|id| self.let_go.contains_key(&id))
    }

    fn is_what_was_meant(
        &self,
        id: TxId,
        payees: &[PayeeTerms],
        shown: &BTreeMap<TxId, PaymentStatus>,
    ) -> bool {
        let [payee] = payees else {
            return false;
        };
        let is_for = |invoice: &&Invoice| {
            invoice.amount == payee.amount
                && [false, true]
                    .iter()
                    .any(|is_unified| address_of(invoice.payee, *is_unified) == payee.address)
        };
        let Some(invoice) = self.invoices.iter().find(is_for) else {
            return false;
        };
        let mut others = invoice.attempts.iter().filter(|other| **other != id);
        !self.let_go.contains_key(&id) && !others.any(|other| self.may_still_happen(other, shown))
    }

    async fn give_up(&mut self) {
        let who = self.honest();
        let shown = self.standing_attempts(who).await;
        let standing: Vec<TxId> = shown
            .iter()
            .filter(|(id, _)| self.made.get(id).is_some_and(|made| made.invoice.is_some()))
            .filter(|(_, status)| !matches!(status, PaymentStatus::Mined { .. }))
            .filter(|(id, _)| self.may_still_happen(id, &shown))
            .map(|(id, _)| *id)
            .collect();
        let Some(id) = standing.choose(&mut self.dice).copied() else {
            return;
        };
        let authors = self.members[who].book().await.logged;
        let author = authors.iter().find(|one| one.id == id).unwrap().author;
        let author = self.members.iter().position(|one| one.pk() == author);
        let who = match author {
            Some(author) if author >= self.shape.liars && self.dice.gen_bool(0.6) => author,
            _ => who,
        };
        self.was_asked_to_call_off |= self.a_move_holds_coins().await;
        let answer = self.members[who].give_up(id).await;
        self.say(|| format!("{who} gives up {}: {answer:?}", short(&id)));
        match answer {
            Ok(Cancelled::TakenBack) => {
                self.let_go.insert(id, authors.len());
            }
            Ok(Cancelled::Replaced(stop)) => {
                self.asked_for.insert(stop);
            }
            Ok(Cancelled::Asked { .. }) => {
                self.being_cancelled.insert(id);
            }
            _ => {}
        }
    }

    async fn a_move_holds_coins(&mut self) -> bool {
        if self.change.is_none() {
            return false;
        }
        let book = self.members[self.shape.members - 1].book().await;
        book.logged.iter().any(|one| {
            matches!(one.purpose, Purpose::Move { .. }) && book.signed[&one.id].signers.len() > 1
        })
    }

    async fn decline(&mut self) {
        let who = self.honest();
        let shown = self.standing_attempts(who).await;
        let open: Vec<TxId> = shown
            .iter()
            .filter(|(id, status)| {
                self.made.contains_key(id) && matches!(status, PaymentStatus::Open)
            })
            .map(|(id, _)| *id)
            .collect();
        if let Some(id) = open.choose(&mut self.dice).copied() {
            let answer = self.members[who].decline(id).await;
            self.say(|| format!("{who} declines {}: {answer:?}", short(&id)));
        }
    }

    async fn combine(&mut self) {
        let who = self.honest();
        let answer = self.members[who].combine().await;
        self.say(|| format!("{who} combines coins: {answer:?}"));
        self.asked_for.extend(answer.unwrap_or_default());
    }

    async fn liar_pays(&mut self) {
        let who = self.liar();
        let shown = self.standing_attempts(who).await;
        let index = self.choose_an_invoice(&shown);
        let (to, amount) = (self.invoices[index].payee, self.invoices[index].amount);
        let answer = self.members[who].pay(terms(address_of(to, false), amount));
        if let Ok(id) = answer.await {
            self.say(|| format!("liar {who} pays invoice {index} to {to}: {}", short(&id)));
            self.invoices[index].attempts.push(id);
            let made = Made {
                payee: to,
                invoice: Some(index),
                amount,
                by_honest: false,
            };
            self.made.insert(id, made);
        }
    }

    async fn liar_approves(&mut self) {
        let who = self.liar();
        let shown = self.standing_attempts(who).await;
        let open: Vec<TxId> = shown
            .iter()
            .filter(|(_, status)| matches!(status, PaymentStatus::Open))
            .map(|(id, _)| *id)
            .collect();
        if let Some(id) = open.choose(&mut self.dice).copied() {
            let answer = self.members[who].approve(id).await;
            self.say(|| format!("liar {who} approves {}: {answer:?}", short(&id)));
        }
    }

    async fn liar_cancels(&mut self) {
        let who = self.liar();
        let shown = self.standing_attempts(who).await;
        let ids: Vec<TxId> = shown.keys().copied().collect();
        if let Some(id) = ids.choose(&mut self.dice).copied() {
            let answer = self.members[who].give_up(id).await;
            self.say(|| format!("liar {who} cancels {}: {answer:?}", short(&id)));
        }
    }

    async fn log_record(&mut self, who: usize, record: Record) {
        self.members[who].log_record(record).await;
    }

    async fn copy(&mut self) {
        let who = self.liar();
        let book = self.members[who].book().await;
        let paying: Vec<_> = book
            .logged
            .iter()
            .filter(|one| matches!(one.purpose, Purpose::Pay(_)))
            .collect();
        let Some(one) = paying.choose(&mut self.dice) else {
            return;
        };
        let mut one = (*one).clone();
        let is_false = self.dice.gen_bool(0.3);
        if let (Purpose::Pay(payees), true) = (&mut one.purpose, is_false) {
            payees[0].amount /= 1000;
        }
        self.say(|| format!("liar {who} copies {}, false: {is_false}", short(&one.id)));
        let record = Record {
            pczt: one.pczt,
            purpose: one.purpose,
            names: Vec::new(),
            cancel: one.cancel.map(|(_, pczt)| pczt),
        };
        self.log_record(who, record).await;
    }

    fn some_that_share_a_coin(&mut self, coins: &[Coin], except: TxId, book: &Book) -> Vec<TxId> {
        let shares = |one: &Signed| {
            let mut theirs = one.coins.iter();
            theirs.any(|id| coins.iter().any(|coin| coin.id == *id))
        };
        let mut names: Vec<TxId> = book
            .logged
            .iter()
            .map(|one| one.id)
            .filter(|id| *id != except && shares(&book.signed[id]))
            .collect();
        names.sort_unstable();
        names.dedup();
        names.shuffle(&mut self.dice);
        let most = names.len().min(3);
        names.truncate(self.dice.gen_range(0..=most).max(most.min(1)));
        names
    }

    async fn relabel(&mut self) {
        let who = self.liar();
        let book = self.members[who].book().await;
        let Some(one) = book.logged.choose(&mut self.dice).cloned() else {
            return;
        };
        let ids = &book.signed[&one.id].coins;
        let coins = book.received.iter().filter(|coin| ids.contains(&coin.id));
        let coins: Vec<Coin> = coins.copied().collect();
        let names = self.some_that_share_a_coin(&coins, one.id, &book);
        self.say(|| {
            let names: Vec<String> = names.iter().map(short).collect();
            format!("liar {who} calls {} a stop of {names:?}", short(&one.id))
        });
        let record = Record {
            pczt: one.pczt,
            purpose: Purpose::ToOurselves,
            names,
            cancel: one.cancel.map(|(_, pczt)| pczt),
        };
        self.log_record(who, record).await;
    }

    async fn forge(&mut self) {
        let who = self.liar();
        let book = self.members[who].book().await;
        let is_unspent = |coin: &Coin| book.unspent.iter().any(|other| other.id == coin.id);
        let gone: Vec<Coin> = book
            .received
            .iter()
            .filter(|coin| !is_unspent(coin))
            .copied()
            .collect();
        let uses_gone = !gone.is_empty() && self.dice.gen_bool(0.4);
        let mut from = match uses_gone {
            true => gone,
            false => book.unspent.clone(),
        };
        from.shuffle(&mut self.dice);
        if from.is_empty() {
            return;
        }
        from.truncate(self.dice.gen_range(1..=from.len()));
        let amounts = [(1..=1, 5), (2..=7, 2), (8..=12, 4)];
        let amounts = amounts.choose_weighted(&mut self.dice, |one| one.1);
        let count: usize = self.dice.gen_range(amounts.unwrap().0.clone());
        let to = self.some_payee();
        let base = *[ZEC / 10, 2 * ZEC].choose(&mut self.dice).unwrap();
        let (is_signed, is_taken_back) = (self.dice.gen_bool(0.7), self.dice.gen_bool(0.5));
        let mut drafts = Vec::new();
        for turn in 0..count {
            self.amounts_used += 1000;
            let paid = payee(address_of(to, false), base + self.amounts_used);
            let coin = from[turn % from.len()];
            if let Some(made) =
                self.members[who].build_payment(&[coin], std::slice::from_ref(&paid))
            {
                drafts.push((made, coin, paid));
            }
        }
        let member = &self.members[who];
        let approvals: Vec<Option<Approval>> = std::thread::scope(|scope| {
            let each = drafts.iter().map(|(made, coin, paid)| {
                scope.spawn(move || {
                    let intent = Intent::Pay(std::slice::from_ref(paid));
                    is_signed
                        .then(|| member.sign_outside(&made.pczt, &[*coin], intent))
                        .flatten()
                })
            });
            let all: Vec<_> = each.collect();
            all.into_iter().map(|one| one.join().unwrap()).collect()
        });
        self.say(|| {
            format!(
                "liar {who} logs {} of their own to {to}, coins gone: {uses_gone}, signed: \
                 {is_signed}, taken back: {is_taken_back}",
                drafts.len()
            )
        });
        for ((made, _, paid), approval) in drafts.into_iter().zip(approvals) {
            let record = Record {
                pczt: made.pczt,
                purpose: Purpose::Pay(vec![terms(paid.address, paid.amount)]),
                names: Vec::new(),
                cancel: None,
            };
            let known = Made {
                payee: to,
                invoice: None,
                amount: paid.amount,
                by_honest: false,
            };
            self.made.insert(made.id, known);
            let Some(record) = self.members[who].log_record(record).await else {
                continue;
            };
            if let Some(approval) = approval {
                self.members[who].log_signature(record, &approval).await;
            }
            if is_taken_back {
                self.members[who].log_take_back(record).await;
            }
        }
    }

    async fn guess_a_stop(&mut self) {
        let who = self.liar();
        let book = self.members[who].book().await;
        let home = *[Home::Cancel, Home::Cancel, Home::Combined, Home::Transfer]
            .choose(&mut self.dice)
            .unwrap();
        let mut coins = book.unspent.clone();
        if !matches!(home, Home::Combined) {
            let Some(one) = book.logged.choose(&mut self.dice) else {
                return;
            };
            let theirs = &book.signed[&one.id].coins;
            coins.retain(|coin| theirs.contains(&coin.id));
        }
        let ahead = self.dice.gen_range(0..=1);
        let Some(made) = self.members[who].build_home(&coins, home, ahead) else {
            return;
        };
        coins.retain(|coin| made.coins.contains(&coin.id));
        let names = self.some_that_share_a_coin(&coins, made.id, &book);
        self.say(|| {
            let names: Vec<String> = names.iter().map(short).collect();
            format!(
                "liar {who} guesses {home:?} {} of {names:?}",
                short(&made.id)
            )
        });
        let record = Record {
            pczt: made.pczt,
            purpose: Purpose::ToOurselves,
            names,
            cancel: None,
        };
        self.log_record(who, record).await;
    }

    async fn remove_someone(&mut self) {
        if self.change.is_some() {
            return;
        }
        let who = self.honest();
        let others = (0..self.shape.members).filter(|other| *other != who);
        let others: Vec<usize> = others.collect();
        let leaver = self.members[*others.choose(&mut self.dice).unwrap()].pk();
        let k = self.shape.needed as u16;
        let Ok(change) = self.members[who].remove(leaver, k).await else {
            return;
        };
        self.members[who].open_the_app().await.ok();
        for member in self.members.iter_mut().filter(|one| one.pk() != leaver) {
            member.get_ready(change).await.ok();
        }
        self.say(|| format!("{who} proposes to remove a member"));
        self.change = Some(change);
    }

    async fn approve_the_change(&mut self) {
        let who = self.honest();
        if let Some(change) = self.change {
            let answer = self.members[who].approve_change(change).await;
            self.say(|| format!("{who} approves the change: {answer:?}"));
        }
    }

    async fn check_the_change(&mut self) {
        let Some(change) = self.change else {
            return;
        };
        let last = self.shape.members - 1;
        if !self.was_asked_to_call_off && self.members[last].was_called_off(change).await {
            let why = "a change nobody asked to call off shows as called off".into();
            self.breaks(Hole::CalledOff, why);
        }
    }

    async fn settle(&mut self) {
        for who in self.shape.liars..self.shape.members {
            self.members[who].open_the_app().await.ok();
        }
        self.pass(1);
        self.check_the_change().await;
        for index in 0..self.invoices.len() {
            let who = self.honest();
            let shown = self.standing_attempts(who).await;
            let mut attempts = self.invoices[index].attempts.iter();
            if !attempts.any(|id| self.may_still_happen(id, &shown)) {
                self.pay_an_invoice(who, index).await;
            }
        }
    }

    async fn end(&mut self) {
        let last = self.shape.members - 1;
        let book = self.members[last].book().await;
        let honest = self.honest_keys();
        let can_happen = |one: &Signed| {
            let theirs = one
                .signers
                .iter()
                .filter(|key| honest.contains(*key))
                .count();
            let is_signed = theirs > 0 && theirs + self.shape.liars >= self.shape.needed;
            let is_open = one.expiry > book.height && self.can_still_go_out(one, &book);
            one.mined || (is_signed && (self.shape.server_lies || is_open))
        };
        let possible = book
            .signed
            .iter()
            .filter(|(_, one)| can_happen(one))
            .map(|(id, one)| {
                let made = self.made.get(id);
                let possible = Possible {
                    coins: one.coins.clone(),
                    outflow: made.map_or(0, |made| made.amount),
                    counts_for_the_limit: !one.waits,
                };
                (*id, possible)
            });
        let ending = Ending {
            possible: possible.collect(),
            ours: book.signed.keys().copied().collect(),
        };
        self.check_the_invoices(&ending, &book).await;
        let is_one_period = self.chain.height() - START < 6 * DAY;
        if self.shape.has_a_limit && is_one_period {
            let (most, which) = ending.most_outflow();
            if most > LIMIT {
                let which: Vec<String> = which.iter().map(short).collect();
                self.breaks(Hole::Limit, format!("{most} can leave: {which:?}"));
            }
        }
    }

    async fn check_the_invoices(&mut self, ending: &Ending, book: &Book) {
        let mut found = Vec::new();
        for (index, invoice) in self.invoices.iter().enumerate() {
            let ids: Vec<TxId> = invoice
                .attempts
                .iter()
                .filter(|id| ending.possible.contains_key(id))
                .copied()
                .collect();
            for (position, one) in ids.iter().enumerate() {
                for other in &ids[position + 1..] {
                    let was_told = self.was_everyone_warned(one, book)
                        || self.was_everyone_warned(other, book);
                    if let (false, Some(all)) = (was_told, ending.together(*one, *other)) {
                        found.push((index, *one, *other, all));
                    }
                }
            }
        }
        for (index, one, other, all) in found {
            let is_proven = self.really_mined(&all, book).await;
            let why = format!(
                "invoice {index} is paid by {} and by {}",
                short(&one),
                short(&other)
            );
            let hole = match is_proven {
                true => Hole::Twice,
                false => Hole::TwiceOnPaper,
            };
            self.breaks(hole, why);
        }
    }

    fn was_everyone_warned(&self, id: &TxId, book: &Book) -> bool {
        let honest = self.honest_keys();
        let mut signers = book.signed[id].signers.iter();
        signers.all(|key| !honest.contains(key) || self.was_warned.contains(&(*key, *id)))
    }

    async fn really_mined(&self, all: &BTreeSet<TxId>, book: &Book) -> bool {
        let real = TestChain::new();
        let mut deposits = Vec::new();
        self.chain.set(|node| {
            let is_outside = |bytes: &&Vec<u8>| !book.signed.contains_key(&read(bytes).txid());
            let mined = node.mined.iter().map(|(_, bytes)| bytes);
            deposits = mined.filter(is_outside).cloned().collect();
        });
        real.set(|node| node.mined = deposits.into_iter().map(|one| (START, one)).collect());
        let mut left: Vec<(u32, TxId)> =
            all.iter().map(|id| (book.signed[id].expiry, *id)).collect();
        left.sort_unstable();
        while !left.is_empty() {
            let mut next = Vec::new();
            let before = left.len();
            for (expiry, id) in left {
                let Some(bytes) = self.finished(id, book) else {
                    self.say(|| format!("{} can't be finished here", short(&id)));
                    return false;
                };
                let lock = read(&bytes).lock_time();
                if lock < expiry && lock > real.height() {
                    real.mine_to(lock);
                }
                match real.clone().send(&bytes).await {
                    Ok(()) => real.mine(1),
                    Err(_) => next.push((expiry, id)),
                }
            }
            if next.len() == before {
                return false;
            }
            left = next;
        }
        true
    }

    fn finished(&self, id: TxId, book: &Book) -> Option<Vec<u8>> {
        if let Some(bytes) = self.sent.get(&id) {
            return Some(bytes.clone());
        }
        let as_payment = book.logged.iter().find(|one| one.id == id);
        let as_payment = as_payment.map(|one| &one.pczt);
        let mut cancels = book.logged.iter().filter_map(|one| one.cancel.as_ref());
        let as_cancel = cancels.find(|(cancel, _)| *cancel == id);
        let pczt = as_payment.or(as_cancel.map(|(_, pczt)| pczt))?;
        let signed = &book.signed[&id];
        let coins = book.received.iter();
        let coins = coins.filter(|coin| signed.coins.contains(&coin.id));
        let coins: Vec<Coin> = coins.copied().collect();
        let mut approvals = book.approvals.get(&id)?.clone();
        for liar in &self.members[..self.shape.liars] {
            let made = self.made.get(&id);
            let theirs = [false, true].iter().find_map(|is_unified| {
                let payees =
                    made.map(|made| [payee(address_of(made.payee, *is_unified), made.amount)]);
                let payees = payees.as_ref().map(|payees| payees.as_slice());
                liar.sign_whatever((pczt, signed), &coins, payees)
            });
            approvals.extend(theirs);
        }
        let mut signers = BTreeSet::new();
        approvals.retain(|one| signers.insert(one.member));
        finish_outside(&self.members[0].vault(), pczt, &approvals)
    }
}

pub struct Told {
    pub broken: Vec<Broken>,
    pub lines: Vec<String>,
}

pub async fn live_through(plan: &Plan) -> Told {
    let mut story = Story::begin(plan).await;
    for step in &plan.steps {
        story.take(*step).await;
    }
    story.settle().await;
    story.end().await;
    Told {
        broken: story.broken,
        lines: story.told.into_inner().unwrap(),
    }
}
