pub mod common;

use common::{
    chain::{read, TestChain, NOW, ZEC},
    regtest_terms,
    relay_vault::{start_relay_with, vault_with},
};
use rand::{rngs::StdRng, SeedableRng};
use zafe_bonsai::{
    approve::approve,
    chain::Tip,
    check::{Intent, View},
    payment::{Coin, Payee},
    rules::RuleBook,
    spending::KnownTo,
    TxId,
};
use zafe_core::{
    chain_access::{ChainServer, VaultFiles},
    file_key::FileKey,
    log_cache::LogCache,
    member_keys::{member_seed, PolicyTerms},
    node::{append_event, load_state, VaultMaterial},
    payments::{Cancelled, Desk, PayError, PaymentStatus},
    relay_client::RelayClient,
    vault::{PayeeTerms, Purpose, RecordId, VaultEvent},
    zrng::zrng,
};
use zafe_proto::Identity;
use zcash_address::{ToAddress, ZcashAddress};
use zcash_protocol::consensus::NetworkType;

const SHOP: u8 = 7;
const SOMEONE_ELSE: u8 = 8;
const WEEK: u32 = 7 * 3456;

struct Member {
    id: Identity,
    relay: RelayClient,
    material: VaultMaterial,
    files: VaultFiles,
    chain: TestChain,
    now: u64,
    _dir: tempfile::TempDir,
}

fn rng() -> StdRng {
    StdRng::from_entropy()
}

fn address_of(payee: u8) -> String {
    ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [payee; 20]).encode()
}

fn terms_for(address: String, amount: u64) -> Vec<PayeeTerms> {
    vec![PayeeTerms {
        address,
        amount,
        memo: Vec::new(),
    }]
}

impl Member {
    async fn at<T>(&mut self, act: impl AsyncFnOnce(&mut Desk<'_, TestChain>) -> T) -> T {
        let mut desk = Desk::open(
            &self.relay,
            &self.id,
            &self.material,
            &mut self.chain,
            &self.files,
            self.now,
        )
        .await
        .unwrap();
        act(&mut desk).await
    }

    async fn pay(&mut self, address: String, amount: u64) -> Result<TxId, PayError> {
        self.at(async |desk| desk.pay(terms_for(address, amount), &mut rng()).await)
            .await
            .map(|(id, _)| id)
    }

    async fn quote(&mut self, address: String, amount: u64) -> Result<usize, PayError> {
        self.at(async |desk| desk.quote(terms_for(address, amount)))
            .await
            .map(|(checked, _)| checked.coins.len())
    }

    async fn approve(&mut self, id: TxId) {
        self.at(async |desk| desk.approve(&id, &mut rng()).await)
            .await
            .unwrap();
    }

    async fn status(&mut self, id: TxId) -> PaymentStatus {
        self.at(async |desk| desk.status(desk.state().payment(&id).unwrap()))
            .await
    }

    async fn log(&self, event: &VaultEvent) {
        let (mut chain, mut state) = load_state(&self.relay, &self.id, &self.material)
            .await
            .unwrap();
        append_event(
            &self.relay,
            &self.id,
            &self.material,
            &mut chain,
            &mut state,
            event,
            &mut rng(),
        )
        .await
        .unwrap();
    }
}

async fn members_of(
    (k, n): (u16, u16),
    seed: u64,
    policy: Option<PolicyTerms>,
    coins: &[u64],
) -> (Vec<Member>, TestChain) {
    let mut terms = regtest_terms();
    terms.policy = policy;
    let relay = start_relay_with(zafe_relay::Relay::new()).await;
    let (ids, materials) = vault_with(&relay, k, n, seed, terms).await;
    let chain = TestChain::new();
    chain.fund(&materials[0].descriptor.vault().unwrap().address(), coins);
    let members = ids
        .into_iter()
        .zip(materials)
        .map(|(id, material)| {
            let dir = tempfile::tempdir().unwrap();
            let key = FileKey::derive(&id.public().sig_pk, &material.descriptor.vault_id);
            Member {
                relay: relay
                    .clone()
                    .with_log_cache(Some(LogCache::in_dir(dir.path().join("log")))),
                files: VaultFiles::new(dir.path().join("vault"), key),
                chain: chain.clone(),
                now: NOW,
                id,
                material,
                _dir: dir,
            }
        })
        .collect();
    (members, chain)
}

fn let_blocks_pass(shown: &TestChain, members: &mut [Member], blocks: u32) {
    shown.mine(blocks);
    let secs = u64::from(blocks) * 25;
    shown.set(|node| node.later_secs += secs);
    for member in members {
        member.now += secs;
    }
}

const THIRD: u8 = 9;

async fn coins_of(member: &mut Member, id: TxId) -> Vec<zafe_bonsai::spending::CoinId> {
    member
        .at(async |desk| desk.state().payment(&id).unwrap().live.coins.clone())
        .await
}

async fn try_approve(member: &mut Member, id: TxId) -> Result<(), PayError> {
    member
        .at(async |desk| desk.approve(&id, &mut rng()).await)
        .await
        .map(drop)
}

async fn cancel_one(members: &mut [Member], chain: &TestChain) {
    let first = members[0].pay(address_of(SHOP), 4 * ZEC).await.unwrap();
    members[1].approve(first).await;
    chain.set(|node| node.mempool.clear());
    let answer = members[0]
        .at(async |desk| desk.cancel(&first, &mut rng()).await)
        .await
        .unwrap();
    let Cancelled::Replaced(way_out) = answer else {
        panic!("{answer:?}")
    };
    members[1].approve(way_out).await;
    let sent = members[1].files.ready(&way_out).unwrap().unwrap().bytes;
    chain.set(|node| node.mempool = vec![sent]);
    chain.mine(1);
    let_blocks_pass(chain, members, 40);
    let status = members[0].status(first).await;
    assert!(
        matches!(status, PaymentStatus::CoinsSpentElsewhere { .. }),
        "{status:?}"
    );
}

async fn two_open_at_once(after_a_cancel: bool, first_payee: u8, seed: u64) -> (bool, bool) {
    let (mut members, chain) = members_of((2, 3), seed, None, &[30 * ZEC; 6]).await;
    if after_a_cancel {
        cancel_one(&mut members, &chain).await;
    }
    let one = members[0].pay(address_of(first_payee), ZEC).await.unwrap();
    let other = members[1].pay(address_of(THIRD), ZEC).await.unwrap();
    let (a, b) = (
        coins_of(&mut members[2], one).await,
        coins_of(&mut members[2], other).await,
    );
    let share = a.iter().any(|coin| b.contains(coin));
    members[2].approve(other).await;
    let answer = try_approve(&mut members[2], one).await;
    (share, answer.is_ok())
}

#[tokio::test]
async fn control_two_open_payments_dont_collide_without_a_cancel() {
    assert_eq!(
        two_open_at_once(false, SOMEONE_ELSE, 1401).await,
        (false, true)
    );
}

#[tokio::test]
async fn two_open_payments_dont_collide_after_a_cancel() {
    assert_eq!(
        two_open_at_once(true, SOMEONE_ELSE, 1402).await,
        (false, true)
    );
}

#[tokio::test]
async fn an_unrelated_payment_leaves_the_coin_the_repeat_needs() {
    assert_eq!(two_open_at_once(true, SHOP, 1403).await, (false, true));
}

async fn one_signer_cancels_their_own(after_a_cancel: bool, seed: u64) -> Result<usize, PayError> {
    let policy = PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    };
    let (mut members, chain) = members_of((2, 3), seed, Some(policy), &[30 * ZEC; 6]).await;
    if after_a_cancel {
        cancel_one(&mut members, &chain).await;
    }
    let waits = members[2].pay(address_of(THIRD), 12 * ZEC).await.unwrap();
    members[2]
        .at(async |desk| desk.cancel(&waits, &mut rng()).await)
        .await
        .unwrap();
    members[0].quote(address_of(SOMEONE_ELSE), ZEC).await
}

#[tokio::test]
async fn control_one_signers_cancel_stops_nobody_elses_payment() {
    let quote = one_signer_cancels_their_own(false, 1404).await;
    assert!(quote.is_ok(), "{quote:?}");
}

#[tokio::test]
async fn one_signers_cancel_stops_nobody_elses_payment_after_an_earlier_cancel() {
    let quote = one_signer_cancels_their_own(true, 1405).await;
    assert!(quote.is_ok(), "{quote:?}");
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Copied {
    Never,
    BeforeTakingBack,
    ApprovedBefore,
    AfterTakingBack,
    AfterTheNextOne,
}

#[derive(Clone, Copy, Debug)]
struct Case {
    vault: (u16, u16),
    limit: Option<u64>,
    copied: Copied,
    said: u64,
    is_asked_to_cancel: bool,
}

const TRUE_COPY: Case = Case {
    vault: (2, 3),
    limit: None,
    copied: Copied::AfterTakingBack,
    said: ZEC,
    is_asked_to_cancel: false,
};

async fn copy_it(member: &mut Member, pczt: &[u8], said: u64) -> RecordId {
    let event = VaultEvent::Payment {
        pczt: pczt.to_vec(),
        purpose: Purpose::Pay(terms_for(address_of(SHOP), said)),
        replaces: Vec::new(),
        cancel: None,
        at: member.now,
    };
    member.log(&event).await;
    let pk = member.id.public().sig_pk;
    member
        .at(async |desk| {
            let mut records = desk.state().payments.values();
            records.find(|one| one.author == pk).unwrap().record
        })
        .await
}

async fn paid_again(case: Case, seed: u64) -> [bool; 2] {
    let policy = case.limit.map(|limit| PolicyTerms {
        limit,
        period_days: 7,
        delay_days: 1,
    });
    let (k, n) = case.vault;
    let (mut members, chain) = members_of((k, n), seed, policy, &[30 * ZEC; 6]).await;
    let coins = members[1]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await;
    let first = members[0].pay(address_of(SHOP), ZEC).await.unwrap();
    let pczt = members[0]
        .at(async |desk| desk.state().payment(&first).unwrap().pczt.clone())
        .await;
    if case.copied == Copied::BeforeTakingBack {
        copy_it(&mut members[1], &pczt, case.said).await;
    }
    if case.copied == Copied::ApprovedBefore {
        members[1].approve(first).await;
    }
    let answer = members[0]
        .at(async |desk| desk.cancel(&first, &mut rng()).await)
        .await
        .unwrap();
    let is_too_late = matches!(
        case.copied,
        Copied::BeforeTakingBack | Copied::ApprovedBefore
    );
    assert_eq!(answer == Cancelled::TakenBack, !is_too_late, "{answer:?}");
    if case.copied == Copied::AfterTakingBack {
        copy_it(&mut members[1], &pczt, case.said).await;
    }
    if case.is_asked_to_cancel {
        let asked = members[0]
            .at(async |desk| desk.cancel(&first, &mut rng()).await)
            .await;
        assert!(asked.is_ok(), "{asked:?}");
    }
    let honest = usize::from(k);
    let mined = |again: Option<TxId>| {
        let node = chain.0.lock().unwrap();
        [Some(first), again].map(|id| {
            node.mined
                .iter()
                .any(|(_, bytes)| Some(read(bytes).txid()) == id)
        })
    };
    let again = match members[honest].pay(address_of(SHOP), ZEC).await {
        Ok(again) => again,
        Err(PayError::MayPayTwice(found)) => {
            assert_eq!(found.payment, first);
            return mined(None);
        }
        Err(error) => panic!("{case:?}: {error:?}"),
    };
    if case.copied == Copied::AfterTheNextOne {
        copy_it(&mut members[1], &pczt, case.said).await;
    }
    let approvers = (0..usize::from(n)).filter(|one| *one != honest && *one != 1);
    let approvers: Vec<usize> = approvers.take(usize::from(k) - 1).collect();
    for approver in approvers {
        members[approver].approve(again).await;
    }
    chain.mine(1);
    let finished = finish_outside(&mut members, first, &coins, usize::from(k) - 1).await;
    let _ = chain.clone().send(&finished).await;
    chain.mine(1);
    mined(Some(again))
}

async fn finish_outside(
    members: &mut [Member],
    id: TxId,
    coins: &[Coin],
    dishonest: usize,
) -> Vec<u8> {
    let (pczt, theirs) = members[1]
        .at(async |desk| {
            let mut all = desk.state().payments.values();
            let record = all
                .find(|one| one.live.id == id && !one.approvals.is_empty())
                .unwrap();
            (record.pczt.clone(), record.approvals.clone())
        })
        .await;
    let mut approvals: Vec<_> = theirs;
    for signer in &mut members[1..=dishonest] {
        let chain = signer.at(async |desk| desk.chain().chain.clone()).await;
        let vault = signer.material.descriptor.vault().unwrap();
        let tip = Tip {
            height: signer.chain.height(),
            time_secs: signer.now,
        };
        let seed = member_seed(&signer.id);
        let view = View {
            chain: &chain,
            tip,
            wait_from: tip.height,
            known_to: KnownTo(tip.height),
            unread: None,
            now_secs: signer.now,
            vault: &vault,
            current: &vault,
            past: &[],
            me: vault.own_key(&seed).unwrap(),
            coins,
            received: coins,
            nullifiers: &[],
            rules: &RuleBook::new([1; 32], None),
            left: &[],
            live: &[],
            ended: &[],
            window: WEEK,
        };
        let payees = [Payee {
            address: address_of(SHOP),
            amount: ZEC,
            memo: None,
        }];
        let own = approve(&view, &pczt, Intent::Pay(&payees), &[], &seed).unwrap();
        approvals.push(own);
    }
    let vault = members[1].material.descriptor.vault().unwrap();
    let pczt = zafe_bonsai::Pczt::parse(&pczt).unwrap();
    zafe_bonsai::approve::finish(&pczt, &vault, &approvals, None, &mut zrng())
        .unwrap()
        .bytes
}

async fn never_paid_twice(vault: (u16, u16), limit: Option<u64>, seed: u64) {
    let mut seed = seed;
    for copied in [
        Copied::Never,
        Copied::BeforeTakingBack,
        Copied::AfterTakingBack,
        Copied::AfterTheNextOne,
    ] {
        for said in [ZEC, ZEC / 1000] {
            seed += 1;
            let case = Case {
                vault,
                limit,
                copied,
                said,
                ..TRUE_COPY
            };
            assert_ne!(paid_again(case, seed).await, [true, true], "{case:?}");
        }
    }
}

#[tokio::test]
async fn a_payment_taken_back_and_made_again_is_paid_once_whatever_was_copied() {
    never_paid_twice((2, 3), None, 1410).await;
}

#[tokio::test]
async fn a_payment_taken_back_and_made_again_is_paid_once_with_a_limit() {
    never_paid_twice((2, 3), Some(10 * ZEC), 1420).await;
}

#[tokio::test]
async fn a_payment_taken_back_and_made_again_is_paid_once_in_a_3_of_5() {
    never_paid_twice((3, 5), None, 1430).await;
}

#[tokio::test]
async fn a_payment_taken_back_and_made_again_is_paid_once_in_a_3_of_5_with_a_limit() {
    never_paid_twice((3, 5), Some(10 * ZEC), 1470).await;
}

#[tokio::test]
async fn a_payment_short_of_approvals_with_a_cancel_waiting_is_replaced_by_the_next_one() {
    for (limit, seed) in [(None, 1440), (Some(10 * ZEC), 1441)] {
        let case = Case {
            vault: (3, 5),
            copied: Copied::ApprovedBefore,
            limit,
            ..TRUE_COPY
        };
        assert_ne!(paid_again(case, seed).await, [true, true], "{case:?}");
    }
}

#[tokio::test]
async fn asking_to_cancel_the_copy_doesnt_get_the_payee_paid_twice() {
    for (vault, seed) in [((2, 3), 1450), ((3, 5), 1451)] {
        let case = Case {
            vault,
            is_asked_to_cancel: true,
            ..TRUE_COPY
        };
        assert_ne!(paid_again(case, seed).await, [true, true], "{case:?}");
    }
}

#[tokio::test]
async fn a_copy_leaves_the_first_signer_a_way_to_cancel() {
    let (mut members, chain) = members_of((2, 3), 1460, None, &[30 * ZEC; 6]).await;
    let first = members[0].pay(address_of(SHOP), ZEC).await.unwrap();
    let pczt = members[0]
        .at(async |desk| desk.state().payment(&first).unwrap().pczt.clone())
        .await;
    let taken_back = members[0]
        .at(async |desk| desk.cancel(&first, &mut rng()).await)
        .await;
    assert_eq!(taken_back.unwrap(), Cancelled::TakenBack);
    copy_it(&mut members[1], &pczt, ZEC).await;
    let answer = members[0]
        .at(async |desk| desk.cancel(&first, &mut rng()).await)
        .await;
    chain.mine(1);
    assert!(answer.is_ok(), "{answer:?}");
}

#[tokio::test]
async fn a_repeat_waits_for_a_cancel_that_was_agreed() {
    let (mut members, chain) = members_of((2, 3), 1461, None, &[30 * ZEC; 6]).await;
    let first = members[0].pay(address_of(SHOP), ZEC).await.unwrap();
    members[1].approve(first).await;
    chain.set(|node| node.mempool.clear());
    let answer = members[0]
        .at(async |desk| desk.cancel(&first, &mut rng()).await)
        .await;
    let Ok(Cancelled::Replaced(way_out)) = answer else {
        panic!("{answer:?}")
    };
    members[1].approve(way_out).await;
    let warned = members[2].pay(address_of(SHOP), ZEC).await;
    assert!(
        matches!(warned, Err(PayError::MayPayTwice(found)) if found.payment == first),
        "{warned:?}"
    );
    let other = members[2].quote(address_of(SOMEONE_ELSE), ZEC).await;
    assert!(other.is_ok(), "{other:?}");
    let sent = members[1].files.ready(&way_out).unwrap().unwrap().bytes;
    chain.set(|node| node.mempool = vec![sent]);
    chain.mine(1);
    let repeat = members[2].quote(address_of(SHOP), ZEC).await;
    assert!(repeat.is_ok(), "{repeat:?}");
}

#[tokio::test]
async fn a_payment_to_somebody_else_isnt_shown_as_the_same_one_proposed_again() {
    let (mut members, _) = members_of((2, 3), 1409, None, &[30 * ZEC]).await;
    let honest = members[0].pay(address_of(SHOP), ZEC).await.unwrap();
    let theirs = members[1]
        .at(async |desk| desk.draft_payment(terms_for(address_of(THIRD), 20 * ZEC)))
        .await
        .unwrap();
    let event = VaultEvent::Payment {
        pczt: theirs,
        purpose: Purpose::Pay(terms_for(address_of(SHOP), ZEC)),
        replaces: vec![*honest.as_ref()],
        cancel: None,
        at: members[1].now,
    };
    members[1].log(&event).await;
    let shown = members[2]
        .at(async |desk| {
            let payment = desk.state().payment(&honest).unwrap();
            desk.proposed_again(desk.state(), payment)
        })
        .await;
    assert_eq!(shown, None);
}

fn over(limit: u64) -> PolicyTerms {
    PolicyTerms {
        limit,
        period_days: 7,
        delay_days: 1,
    }
}

async fn pczt_of(member: &mut Member, id: TxId) -> (Vec<u8>, Option<Vec<u8>>) {
    member
        .at(async |desk| {
            let payment = desk.state().payment(&id).unwrap();
            let cancel = payment.cancel.as_ref().map(|cancel| cancel.pczt.clone());
            (payment.pczt.clone(), cancel)
        })
        .await
}

async fn log_payment(
    member: &mut Member,
    pczt: &[u8],
    purpose: Purpose,
    replaces: Vec<TxId>,
    cancel: Option<Vec<u8>>,
) -> RecordId {
    let event = VaultEvent::Payment {
        pczt: pczt.to_vec(),
        purpose,
        replaces: replaces.iter().map(|id| *id.as_ref()).collect(),
        cancel,
        at: member.now,
    };
    member.log(&event).await;
    let pk = member.id.public().sig_pk;
    member
        .at(async |desk| {
            let records = desk.state().payments.values();
            let mine = records.filter(|one| one.author == pk);
            mine.max_by_key(|one| one.index).unwrap().record
        })
        .await
}

async fn take_back(member: &mut Member, id: TxId) {
    let answer = member
        .at(async |desk| desk.cancel(&id, &mut rng()).await)
        .await;
    assert_eq!(answer.unwrap(), Cancelled::TakenBack);
}

async fn a_stop_nobody_asked_for(is_relabelled: bool, seed: u64) -> Result<usize, PayError> {
    let (mut members, chain) = members_of((2, 3), seed, Some(over(10 * ZEC)), &[30 * ZEC]).await;
    let theirs = members[1]
        .at(async |desk| desk.draft_payment(terms_for(address_of(THIRD), ZEC)))
        .await
        .unwrap();
    let waiting = members[0].pay(address_of(SHOP), 12 * ZEC).await.unwrap();
    members[2].approve(waiting).await;
    let status = members[0].status(waiting).await;
    assert!(
        matches!(status, PaymentStatus::Waiting { .. }),
        "{status:?}"
    );
    let address = members[0].material.descriptor.vault().unwrap().address();
    chain.fund(&address, &[30 * ZEC; 3]);
    chain.mine(1);
    let to_third = Purpose::Pay(terms_for(address_of(THIRD), ZEC));
    let record = log_payment(&mut members[1], &theirs, to_third, Vec::new(), None).await;
    let bait = members[1]
        .at(async |desk| desk.state().payments[&record].live.id)
        .await;
    if is_relabelled {
        let (pczt, cancel) = pczt_of(&mut members[1], waiting).await;
        let false_purpose = Purpose::ToOurselves;
        log_payment(&mut members[1], &pczt, false_purpose, vec![bait], cancel).await;
    }
    members[2].quote(address_of(THIRD), ZEC).await
}

#[tokio::test]
async fn control_a_bait_alone_blocks_nobody() {
    let quote = a_stop_nobody_asked_for(false, 1504).await;
    assert!(quote.is_ok(), "{quote:?}");
}

#[tokio::test]
async fn a_waiting_payment_called_a_cancel_blocks_nobody() {
    let quote = a_stop_nobody_asked_for(true, 1505).await;
    assert!(quote.is_ok(), "{quote:?}");
}

async fn approved_after_a_take_back(
    limit: Option<u64>,
    is_taken_back: bool,
    (proposer, approver): (usize, usize),
    seed: u64,
) -> Result<(), PayError> {
    let (mut members, _chain) = members_of((2, 3), seed, limit.map(over), &[30 * ZEC]).await;
    if is_taken_back {
        let first = members[0].pay(address_of(SHOP), ZEC).await.unwrap();
        take_back(&mut members[0], first).await;
    }
    let other = members[proposer]
        .pay(address_of(THIRD), 12 * ZEC)
        .await
        .unwrap();
    members[approver]
        .at(async |desk| desk.approve(&other, &mut rng()).await)
        .await
        .map(drop)
}

#[tokio::test]
async fn the_signer_of_a_taken_back_payment_approves_one_sent_at_once() {
    let approved = approved_after_a_take_back(None, true, (2, 0), 1509).await;
    assert!(approved.is_ok(), "{approved:?}");
}

#[tokio::test]
async fn the_signer_of_a_taken_back_payment_approves_a_waiting_one() {
    let approved = approved_after_a_take_back(Some(10 * ZEC), true, (2, 0), 1510).await;
    assert!(approved.is_ok(), "{approved:?}");
}

#[tokio::test]
async fn control_a_large_payment_is_approved_when_nothing_was_taken_back() {
    let approved = approved_after_a_take_back(Some(10 * ZEC), false, (2, 0), 1508).await;
    assert!(approved.is_ok(), "{approved:?}");
}

#[tokio::test]
async fn control_a_payment_sent_at_once_is_approved_when_nothing_was_taken_back() {
    let approved = approved_after_a_take_back(None, false, (2, 0), 1511).await;
    assert!(approved.is_ok(), "{approved:?}");
}

#[tokio::test]
async fn control_another_member_approves_after_a_take_back() {
    let approved = approved_after_a_take_back(None, true, (2, 1), 1512).await;
    assert!(approved.is_ok(), "{approved:?}");
}

#[tokio::test]
async fn control_the_signer_of_a_taken_back_payment_proposes_instead() {
    let approved = approved_after_a_take_back(None, true, (0, 2), 1513).await;
    assert!(approved.is_ok(), "{approved:?}");
}

#[tokio::test]
async fn a_2_of_2_goes_on_after_a_payment_is_taken_back() {
    for (seed, limit) in [(1514, None), (1515, Some(10 * ZEC))] {
        let coins = [30 * ZEC];
        let (mut members, chain) = members_of((2, 2), seed, limit.map(over), &coins).await;
        for amount in [ZEC, 2 * ZEC] {
            let first = members[0].pay(address_of(SHOP), amount).await.unwrap();
            take_back(&mut members[0], first).await;
        }
        let other = members[1].pay(address_of(THIRD), 3 * ZEC).await.unwrap();
        let named = members[1]
            .at(async |desk| desk.state().payment(&other).unwrap().replaces.len())
            .await;
        assert_eq!(named, 2);
        members[0].approve(other).await;
        chain.mine(1);
        let status = members[1].status(other).await;
        assert!(matches!(status, PaymentStatus::Mined { .. }), "{status:?}");
    }
}
