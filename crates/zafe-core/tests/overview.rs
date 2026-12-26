pub mod common;

use std::sync::{
    atomic::{AtomicI64, Ordering},
    Arc,
};

use axum::{extract::Request, http::StatusCode, middleware, response::IntoResponse};
use common::{
    chain::{TestChain, NOW, START, ZEC},
    regtest_terms,
    relay_vault::vault_with,
};
use rand::{rngs::StdRng, SeedableRng};
use zafe_bonsai::{
    approve::{approve, finish},
    chain::{Chain, Tip},
    check::{Intent, View},
    payment::{propose_payment, Payee, PayeeAddress, Timing},
    rules::{Delay, Period, RuleBook, Rules, Starts},
    Pczt, TxId,
};
use zafe_core::{
    chain_access::{ChainServer, VaultFiles},
    file_key::FileKey,
    history::{Direction, HistoryRow},
    log_cache::LogCache,
    member_keys::{member_seed, PolicyTerms},
    network::ZafeNetwork,
    node::{Terms, VaultMaterial},
    overview::{Overview, PolicyChangeView, Spender, Stage},
    payees::{Resembles, Standing, Verdict},
    payments::{last_seen, Cancelled, Desk},
    relay_client::RelayClient,
    vault::{PayeeTerms, StepKind},
    zrng::zrng,
};
use zafe_proto::Identity;
use zcash_address::{
    unified::{PqP2shReceiver, PqScheme},
    ToAddress, ZcashAddress,
};
use zcash_keys::address::UnifiedAddress;
use zcash_protocol::consensus::NetworkType;

const SHIELDED: &str = "uregtest1sjq7kxsdshe3ux9cpfnzmcu4f8wjy8trxtw06tln0npr5nr4k0uhwpp5zksyh2awtvx0er4yagvars6g9vwdgupdstpad74rgvgljy9q";
const NEVER: i64 = i64::MAX;

struct Member {
    id: Identity,
    relay: RelayClient,
    material: VaultMaterial,
    files: VaultFiles,
    chain: TestChain,
    _dir: tempfile::TempDir,
}

struct World {
    chain: TestChain,
    members: Vec<Member>,
    writes_left: Arc<AtomicI64>,
}

fn rng() -> StdRng {
    StdRng::from_entropy()
}

fn payee(amount: u64) -> PayeeTerms {
    PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [7; 20]).encode(),
        amount,
        memo: Vec::new(),
    }
}

async fn relay_that_can_fail() -> (RelayClient, Arc<AtomicI64>) {
    let writes_left = Arc::new(AtomicI64::new(NEVER));
    let left = writes_left.clone();
    let router = zafe_relay::Relay::new().router().layer(middleware::from_fn(
        move |request: Request, next: middleware::Next| {
            let left = left.clone();
            async move {
                let is_write = request.uri().path().starts_with("/v1/log/append");
                if is_write && left.fetch_sub(1, Ordering::SeqCst) <= 0 {
                    return StatusCode::INTERNAL_SERVER_ERROR.into_response();
                }
                next.run(request).await
            }
        },
    ));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    (RelayClient::new(format!("http://{address}")), writes_left)
}

async fn world(seed: u64, terms: Terms) -> World {
    let (relay, writes_left) = relay_that_can_fail().await;
    let (ids, materials) = vault_with(&relay, 2, 3, seed, terms).await;
    let chain = TestChain::new();
    chain.fund(
        &materials[0].descriptor.vault().unwrap().address(),
        &[50 * ZEC],
    );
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
                id,
                material,
                _dir: dir,
            }
        })
        .collect();
    World {
        chain,
        members,
        writes_left,
    }
}

impl Member {
    async fn at<T>(&mut self, act: impl AsyncFnOnce(&mut Desk<'_, TestChain>) -> T) -> T {
        let mut desk = Desk::open(
            &self.relay,
            &self.id,
            &self.material,
            &mut self.chain,
            &self.files,
            NOW,
        )
        .await
        .unwrap();
        act(&mut desk).await
    }

    async fn overview(&mut self) -> Overview {
        self.at(async |desk| Overview::of(desk).unwrap()).await
    }

    async fn stage(&mut self, id: TxId) -> Stage {
        self.overview().await.payment(&id).unwrap().stage
    }

    async fn pay(&mut self, amount: u64) -> TxId {
        self.at(async |desk| desk.pay(vec![payee(amount)], &mut rng()).await)
            .await
            .unwrap()
            .0
    }

    async fn approve(&mut self, id: TxId) {
        self.at(async |desk| desk.approve(&id, &mut rng()).await)
            .await
            .unwrap();
    }

    fn key(&self) -> [u8; 32] {
        self.id.public().sig_pk
    }
}

#[tokio::test]
async fn without_a_connection_the_phone_shows_what_it_last_saw() {
    let mut terms = regtest_terms();
    terms.policy = Some(PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    });
    let mut world = world(30, terms).await;
    let stored = |member: &Member| {
        last_seen(&member.relay, &member.id, &member.material, &member.files).unwrap()
    };
    let id = world.members[0].pay(20 * ZEC).await;
    world.members[1].approve(id).await;
    let live = world.members[2].overview().await;
    let offline = stored(&world.members[2]).unwrap();
    assert_eq!(offline.balance, live.balance);
    assert_eq!(offline.payments, live.payments);
    assert_eq!(offline.received, live.received);
    assert_eq!(offline.policy, live.policy);
    assert_eq!(offline.tip, live.tip);

    world.members[0]
        .at(async |desk| desk.cancel(&id, &mut rng()).await)
        .await
        .unwrap();
    assert_eq!(stored(&world.members[2]).unwrap(), offline);
    let live = world.members[2].overview().await;
    assert_ne!(live, offline);
    assert_eq!(stored(&world.members[2]).unwrap(), live);

    world.chain.set(|node| node.later_secs += 3_600);
    world.chain.mine(1);
    let slow = world.members[2].overview().await;
    assert_eq!(stored(&world.members[2]).unwrap().tip, slow.tip);

    std::fs::remove_dir_all(world.members[2].files.path()).unwrap();
    assert!(stored(&world.members[2]).is_none());
}

#[tokio::test]
async fn receiving_and_paying_read_as_they_happened() {
    let mut world = world(1, regtest_terms()).await;
    let quote = world.members[0]
        .at(async |desk| desk.quote(vec![payee(3 * ZEC)]).unwrap().0)
        .await;
    let id = world.members[0].pay(3 * ZEC).await;
    let seen = world.members[1].overview().await;
    let received = &seen.received[..];
    assert_eq!(received.len(), 1);
    assert_eq!(received[0].amount, 50 * ZEC);
    assert_eq!(received[0].facts.height, START + 1);
    assert_eq!(
        received[0].facts.time_secs,
        Some(NOW + u64::from(START) + 1)
    );
    assert_eq!(received[0].facts.confirmations, 1);
    assert!(!received[0].is_mining_reward);
    let payment = seen.payment(&id).unwrap();
    assert_eq!(payment.stage, Stage::Open);
    assert_eq!(payment.author, world.members[0].key());
    assert_eq!(payment.approvers, [world.members[0].key()]);
    assert_eq!(payment.payees, [payee(3 * ZEC)]);

    world.members[1].approve(id).await;
    assert_eq!(world.members[2].stage(id).await, Stage::Approved);
    world.members[2]
        .at(async |desk| desk.sync(&mut rng()).await.unwrap())
        .await;
    assert_eq!(world.members[2].stage(id).await, Stage::Sending);
    world.chain.mine(1);
    let seen = world.members[2].overview().await;
    assert_eq!(seen.payment(&id).unwrap().stage, Stage::Sent);
    assert!(!seen.payment(&id).unwrap().sent_anyway);
    assert_eq!(seen.received.len(), 1);
    assert_eq!(seen.unapproved, []);
    assert_eq!(seen.balance.total, 47 * ZEC - quote.fee);
    let sent = seen
        .rows
        .iter()
        .find(|row| row.direction == Direction::Sent)
        .unwrap();
    assert_eq!(sent.amount_zat, i128::from(3 * ZEC));
    assert_eq!(sent.fee_zat, Some(quote.fee));
    assert_eq!(sent.proposer, Some(world.members[0].key()));
    assert_eq!(sent.approvers.len(), 2);
}

#[tokio::test]
async fn a_message_shows_its_hidden_characters_and_is_signed_as_it_was_written() {
    let mut world = world(14, regtest_terms()).await;
    let memo = "May rent\u{202E}\n\n\n\n\nChecked on this phone"
        .as_bytes()
        .to_vec();
    let terms = PayeeTerms {
        address: SHIELDED.into(),
        amount: ZEC,
        memo: memo.clone(),
    };
    let (id, _) = world.members[0]
        .at(async |desk| desk.pay(vec![terms], &mut rng()).await)
        .await
        .unwrap();
    world.members[1].approve(id).await;
    world.chain.mine(1);
    let seen = world.members[2].overview().await;
    assert_eq!(seen.payment(&id).unwrap().payees[0].memo, memo);
    let sent = |row: &&HistoryRow| row.direction == Direction::Sent;
    assert_eq!(
        seen.rows.iter().find(sent).unwrap().memo,
        "May rent\u{FFFD}\n\nChecked on this phone"
    );
}

#[tokio::test]
async fn a_large_payment_shows_as_waiting_and_any_member_cancels_it() {
    let mut terms = regtest_terms();
    terms.policy = Some(PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    });
    let mut world = world(2, terms).await;
    let quote = world.members[0]
        .at(async |desk| desk.quote(vec![payee(20 * ZEC)]).unwrap().0)
        .await;
    assert!(quote.wait.is_some());
    let id = world.members[0].pay(20 * ZEC).await;
    world.members[1].approve(id).await;
    assert!(matches!(
        world.members[2].stage(id).await,
        Stage::Waiting { sends_at } if sends_at > START
    ));
    let cancelled = world.members[2]
        .at(async |desk| desk.cancel(&id, &mut rng()).await)
        .await
        .unwrap();
    assert_eq!(
        cancelled,
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    let seen = world.members[0].overview().await;
    assert_eq!(seen.payment(&id).unwrap().stage, Stage::Cancelling);
    world.chain.mine(1);
    let seen = world.members[1].overview().await;
    let payment = seen.payment(&id).unwrap();
    assert_eq!(payment.stage, Stage::Cancelled);
    assert_eq!(payment.canceller, Some(world.members[2].key()));
    let settled = payment.settled.unwrap();
    assert_eq!(settled.time_secs, Some(NOW + u64::from(settled.height)));
    assert_eq!(seen.payments.len(), 1);
    assert!(seen.unapproved.is_empty());
    let row = seen
        .rows
        .iter()
        .find(|row| row.direction == Direction::Sent)
        .unwrap();
    assert_eq!(row.amount_zat, 0);
    assert!(row.fee_zat.unwrap() > 0);
}

#[tokio::test]
async fn the_policy_shows_what_holds_now_and_what_comes() {
    let strict = |limit| {
        Some(Rules {
            limit,
            period: Period::SevenDays,
            delay: Delay::OneDay,
        })
    };
    let mut world = world(21, regtest_terms()).await;
    assert_eq!(world.members[0].overview().await.policy.now, None);
    let change = world.members[0]
        .at(async |desk| desk.change_policy(strict(10 * ZEC), &mut rng()).await)
        .await
        .unwrap();
    let seen = world.members[1].overview().await.policy;
    assert_eq!((seen.now, seen.next), (None, None));
    assert_eq!(seen.changes.len(), 1);
    let approvers = |change: &PolicyChangeView| -> Vec<[u8; 32]> {
        change.approvals.iter().map(|(author, _)| *author).collect()
    };
    assert_eq!(approvers(&seen.changes[0]), [world.members[0].key()]);
    assert_eq!(seen.changes[0].approve_by, None);
    assert!(!seen.changes[0].accepted);
    world.members[1]
        .at(async |desk| desk.approve_policy_change(&change, &mut rng()).await)
        .await
        .unwrap();
    let seen = world.members[2].overview().await.policy;
    assert_eq!((seen.now, seen.next), (strict(10 * ZEC), None));
    assert!(seen.changes[0].accepted);

    let off = world.members[2]
        .at(async |desk| desk.change_policy(None, &mut rng()).await)
        .await
        .unwrap();
    let stale = world.members[1]
        .at(async |desk| desk.change_policy(strict(90 * ZEC), &mut rng()).await)
        .await;
    stale.unwrap();
    let seen = world.members[0].overview().await.policy;
    assert_eq!(seen.changes.len(), 3);
    assert!(seen.changes.iter().all(|change| !change.lapsed));
    let Starts::AtHeight(starts) = seen.changes[1].starts else {
        panic!("a looser policy starts later");
    };
    assert_eq!(
        seen.changes[1].approve_by,
        Some(starts - Delay::OneDay.blocks())
    );
    world.members[0]
        .at(async |desk| desk.approve_policy_change(&off, &mut rng()).await)
        .await
        .unwrap();
    let seen = world.members[1].overview().await.policy;
    assert_eq!(seen.now, strict(10 * ZEC));
    assert!(matches!(seen.next, Some((height, None)) if height > START));
    let lapsed: Vec<bool> = seen.changes.iter().map(|change| change.lapsed).collect();
    assert_eq!(lapsed, [false, false, true]);
    assert_eq!(
        approvers(&seen.changes[1]),
        [world.members[2].key(), world.members[0].key()]
    );

    let keep = world.members[0]
        .at(async |desk| desk.change_policy(strict(10 * ZEC), &mut rng()).await)
        .await
        .unwrap();
    world.members[1]
        .at(async |desk| desk.approve_policy_change(&keep, &mut rng()).await)
        .await
        .unwrap();
    let seen = world.members[2].overview().await.policy;
    assert_eq!((seen.now, seen.next), (strict(10 * ZEC), None));
}

#[tokio::test]
async fn payments_that_share_a_coin_name_each_other_and_the_loser_names_the_winner() {
    let mut world = world(22, regtest_terms()).await;
    let first = world.members[0].pay(ZEC).await;
    let second = world.members[1].pay(2 * ZEC).await;
    let seen = world.members[2].overview().await;
    assert_eq!(seen.payment(&first).unwrap().competes_with, [second]);
    assert_eq!(seen.payment(&second).unwrap().competes_with, [first]);
    world.members[2].approve(second).await;
    world.chain.mine(1);
    let seen = world.members[0].overview().await;
    let lost = seen.payment(&first).unwrap();
    assert_eq!(
        (lost.stage, lost.spender),
        (Stage::Lost, Some(Spender::Payment(second)))
    );
    assert_eq!(lost.canceller, None);
    assert_eq!(seen.payment(&second).unwrap().spender, None);
}

#[tokio::test]
async fn a_cancel_nobody_asked_for_is_told_apart_and_the_count_ignores_what_waited() {
    let mut terms = regtest_terms();
    terms.policy = Some(PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    });
    let mut world = world(23, terms).await;
    let small = world.members[0].pay(3 * ZEC).await;
    world.members[1].approve(small).await;
    world.chain.mine(1);
    let counted = world.members[2].overview().await.policy.counted;
    assert!(counted > 3 * ZEC && counted < 4 * ZEC);

    let id = world.members[0].pay(20 * ZEC).await;
    let seen = world.members[1].overview().await;
    let deadline = seen.payment(&id).unwrap().approve_by.unwrap();
    assert_eq!(deadline, world.chain.height() + 3456);
    world.members[1].approve(id).await;
    let logged = world.members[2]
        .at(async |desk| desk.state().payment(&id).unwrap().clone())
        .await;
    let vault = world.members[2].material.descriptor.vault().unwrap();
    let cancel = logged.cancel.as_ref().unwrap();
    let pczt = Pczt::parse(&cancel.pczt).unwrap();
    let finished = finish(&pczt, &vault, &cancel.signatures, None, &mut zrng()).unwrap();
    world.chain.clone().send(&finished.bytes).await.unwrap();
    world.chain.mine(1);
    let seen = world.members[0].overview().await;
    let payment = seen.payment(&id).unwrap();
    assert_eq!(payment.stage, Stage::Cancelled);
    assert!(payment.nobody_asked_to_cancel && payment.canceller.is_none());
    assert_eq!(seen.policy.counted, counted);
}

#[tokio::test]
async fn a_cancel_says_who_signed_it_and_what_took_the_coins() {
    let mut terms = regtest_terms();
    terms.policy = Some(PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    });
    let mut world = world(24, terms).await;
    let id = world.members[0].pay(20 * ZEC).await;
    let sends_at = world.members[1]
        .overview()
        .await
        .payment(&id)
        .unwrap()
        .sends_at;
    assert_eq!(sends_at, Some(world.chain.height() + 2 * 3456));
    world.members[1].approve(id).await;
    world.members[2]
        .at(async |desk| desk.cancel(&id, &mut rng()).await.unwrap())
        .await;
    let seen = world.members[0].overview().await;
    let payment = seen.payment(&id).unwrap();
    assert_eq!(
        (payment.stage, payment.cancel_signers.len()),
        (Stage::Cancelling, 3)
    );
    assert_eq!(payment.spender, None);
    world.chain.mine(1);
    let seen = world.members[0].overview().await;
    let payment = seen.payment(&id).unwrap();
    assert_eq!(payment.stage, Stage::Cancelled);
    assert!(matches!(payment.spender, Some(Spender::ItsCancel(_))));
    let late = world.members[0].pay(20 * ZEC).await;
    world.chain.mine(3457);
    assert_eq!(world.members[1].stage(late).await, Stage::NotApproved);
    world.chain.mine(3 * 3456);
    assert_eq!(world.members[1].stage(late).await, Stage::Expired);
}

#[tokio::test]
async fn enough_declines_close_a_payment_and_time_ends_one() {
    let mut world = world(3, regtest_terms()).await;
    let id = world.members[0].pay(ZEC).await;
    for (member, expected) in [(1, Stage::Open), (2, Stage::Declined)] {
        world.members[member]
            .at(async |desk| desk.decline(&id, &mut rng()).await)
            .await
            .unwrap();
        assert_eq!(world.members[0].stage(id).await, expected);
    }
    let seen = world.members[0].overview().await;
    let steps = &seen.payment(&id).unwrap().steps;
    let kinds: Vec<StepKind> = steps.iter().map(|step| step.kind).collect();
    assert_eq!(
        kinds,
        [StepKind::Approved, StepKind::Declined, StepKind::Declined]
    );
    assert!(steps.iter().all(|step| step.at > 0));
    let second = world.members[0].pay(ZEC).await;
    world.chain.mine(30_000);
    assert_eq!(world.members[1].stage(second).await, Stage::Expired);
}

#[tokio::test]
async fn a_payment_taken_back_reads_as_stopped() {
    let mut world = world(4, regtest_terms()).await;
    let id = world.members[0].pay(ZEC).await;
    let cancelled = world.members[0]
        .at(async |desk| desk.cancel(&id, &mut rng()).await)
        .await
        .unwrap();
    assert_eq!(cancelled, Cancelled::TakenBack);
    assert_eq!(world.members[1].stage(id).await, Stage::Stopped);
}

#[tokio::test]
async fn a_proposed_payment_is_never_reported_as_failed() {
    let mut world = world(5, regtest_terms()).await;
    world.writes_left.store(1, Ordering::SeqCst);
    let id = world.members[0].pay(ZEC).await;
    world.writes_left.store(NEVER, Ordering::SeqCst);
    let seen = world.members[0].overview().await;
    assert_eq!(seen.payments.len(), 1);
    let payment = seen.payment(&id).unwrap();
    assert_eq!((payment.stage, payment.approvers.len()), (Stage::Open, 0));
    world.members[0].approve(id).await;
    world.members[1].approve(id).await;
    assert_eq!(world.members[2].stage(id).await, Stage::Approved);
    world.members[2]
        .at(async |desk| desk.sync(&mut rng()).await.unwrap())
        .await;
    assert_eq!(world.members[2].stage(id).await, Stage::Sending);
}

async fn spend_outside_the_log(world: &mut World, tries: Vec<PayeeTerms>) -> TxId {
    let coins = world.members[0]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await;
    let chain = Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let vault = world.members[0].material.descriptor.vault().unwrap();
    let tip = Tip {
        height: world.chain.height(),
        time_secs: NOW,
    };
    let window = 24_192;
    let timing = Timing {
        tip,
        window,
        delay: None,
    };
    let (payees, proposal) = tries
        .into_iter()
        .find_map(|to| {
            let payees = [Payee {
                address: to.address,
                amount: to.amount,
                memo: None,
            }];
            let proposal =
                propose_payment(&chain, &vault, &[], &coins, &payees, &timing, &mut zrng());
            Some((payees, proposal.ok()?))
        })
        .unwrap();
    let approvals: Vec<_> = world.members[..2]
        .iter()
        .map(|member| {
            let seed = member_seed(&member.id);
            let view = View {
                chain: &chain,
                tip,
                wait_from: tip.height,
                known_to: zafe_bonsai::spending::KnownTo(tip.height),
                unread: None,
                now_secs: NOW,
                vault: &vault,
                current: &vault,
                past: &[],
                me: vault.own_key(&seed).unwrap(),
                coins: &coins,
                received: &coins,
                nullifiers: &[],
                rules: &RuleBook::new([1; 32], None),
                left: &[],
                live: &[],
                ended: &[],
                window,
            };
            approve(&view, &proposal.pczt, Intent::Pay(&payees), &[], &seed).unwrap()
        })
        .collect();
    let pczt = Pczt::parse(&proposal.pczt).unwrap();
    let finished = finish(&pczt, &vault, &approvals, None, &mut zrng()).unwrap();
    world.chain.send(&finished.bytes).await.unwrap();
    world.chain.mine(1);
    finished.id
}

#[tokio::test]
async fn a_spend_the_log_never_saw_is_reported() {
    let mut world = world(6, regtest_terms()).await;
    let spent = spend_outside_the_log(&mut world, vec![payee(ZEC)]).await;
    let seen = world.members[2].overview().await;
    let [spend] = &seen.unapproved[..] else {
        panic!("one spend nobody approved: {:?}", seen.unapproved);
    };
    assert_eq!((spend.id, spend.facts.height), (spent, START + 2));
    assert_eq!(seen.address_left, None);
    let [(Some(paid), ZEC)] = &spend.paid_out.public[..] else {
        panic!("{:?}", spend.paid_out);
    };
    assert_eq!(*paid, payee(ZEC).address);
    assert_eq!(judged(&seen, paid).known, None);
    assert!(seen
        .payees
        .known
        .iter()
        .all(|one| one.address.text != *paid));
    assert!(!spend.paid_out.is_partly_shielded);
    assert!(spend.left > ZEC && spend.left < ZEC + 1_000_000);
}

fn quantum_address(number: u64) -> String {
    quantum_address_until(number, None)
}

fn quantum_address_until(number: u64, expiry_time: Option<u64>) -> String {
    let mut commitment = [0; 32];
    commitment[..8].copy_from_slice(&number.to_le_bytes());
    let receiver = PqP2shReceiver::from_parts(PqScheme::BONSAI, commitment);
    UnifiedAddress::from_pq_p2sh_receiver(None, receiver, None, expiry_time)
        .to_zcash_address(NetworkType::Regtest)
        .encode()
}

const LOOKS_LIKE_ADDRESS_0: u64 = 195_860;

fn judged(seen: &Overview, address: &str) -> Verdict {
    let network = ZafeNetwork::from_name("regtest").unwrap();
    let address = PayeeAddress::read(&network, address).unwrap();
    seen.payees.judge(&[Some(address)]).remove(0)
}

impl World {
    async fn pays(&mut self, address: &str) {
        let payees = vec![PayeeTerms {
            address: address.to_owned(),
            amount: ZEC,
            memo: Vec::new(),
        }];
        let (id, _) = self.members[0]
            .at(async |desk| desk.pay(payees, &mut rng()).await)
            .await
            .unwrap();
        self.members[1].approve(id).await;
        self.members[2]
            .at(async |desk| desk.sync(&mut rng()).await.unwrap())
            .await;
        self.chain.mine(1);
        assert_eq!(self.members[2].stage(id).await, Stage::Sent);
    }
}

#[tokio::test]
async fn a_stranger_can_plant_no_address() {
    let mut world = world(40, regtest_terms()).await;
    let vault = world.members[0]
        .material
        .descriptor
        .vault()
        .unwrap()
        .address();
    let (honest, fake) = (quantum_address(0), quantum_address(LOOKS_LIKE_ADDRESS_0));
    let nothing = Verdict {
        known: None,
        lookalike: None,
    };

    let before = world.members[2].overview().await;
    world.chain.stranger_pays(&[(&vault, ZEC), (&fake, ZEC)]);
    world.chain.mine(1);
    let dusted = world.members[2].overview().await;
    assert_eq!(dusted.received.len(), before.received.len() + 1);
    assert_eq!(dusted.payees, before.payees);
    assert_eq!(judged(&dusted, &honest), nothing);
    assert_eq!(judged(&dusted, &fake), nothing);

    world.pays(&honest).await;
    let paid = world.members[2].overview().await;
    let known = judged(&paid, &honest).known.unwrap();
    assert_eq!((known.standing, known.times), (Standing::Paid, 1));
    assert!(known.last_paid_secs.is_some());
    let verdict = judged(&paid, &fake);
    assert_eq!(verdict.known, None);
    assert_eq!(
        verdict.lookalike.unwrap().of,
        Resembles::Known(known.clone())
    );

    world.chain.stranger_pays(&[(&vault, 10_000), (&fake, ZEC)]);
    world.chain.mine(1);
    let dusted = world.members[2].overview().await;
    assert_eq!(dusted.received.len(), paid.received.len() + 1);
    assert_eq!(dusted.payees, paid.payees);
    assert_eq!(judged(&dusted, &honest).known, Some(known));
}

#[tokio::test]
async fn an_address_only_asked_for_is_never_known() {
    let mut world = world(41, regtest_terms()).await;
    let (honest, fake) = (quantum_address(0), quantum_address(LOOKS_LIKE_ADDRESS_0));
    let asked = vec![PayeeTerms {
        address: fake.clone(),
        amount: ZEC,
        memo: Vec::new(),
    }];
    let (id, _) = world.members[0]
        .at(async |desk| desk.pay(asked, &mut rng()).await)
        .await
        .unwrap();
    for member in [1, 2] {
        world.members[member]
            .at(async |desk| desk.decline(&id, &mut rng()).await)
            .await
            .unwrap();
    }
    let seen = world.members[2].overview().await;
    assert_eq!(judged(&seen, &fake).known, None);
    let Resembles::Known(other) = judged(&seen, &honest).lookalike.unwrap().of else {
        panic!("the declined payment");
    };
    assert_eq!(other.standing, Standing::AskedFor);
    assert_eq!(other.payment, Some(id.to_string()));

    world.pays(&honest).await;
    let seen = world.members[2].overview().await;
    assert_eq!(judged(&seen, &honest).lookalike, None);
    let Resembles::Known(real) = judged(&seen, &fake).lookalike.unwrap().of else {
        panic!("the paid address");
    };
    assert_eq!(real.standing, Standing::Paid);

    let ours = world.members[0]
        .material
        .descriptor
        .vault()
        .unwrap()
        .address();
    assert_eq!(judged(&seen, &ours).known.unwrap().standing, Standing::Ours);
}

fn asked(addresses: &[&str]) -> Vec<PayeeTerms> {
    addresses
        .iter()
        .map(|address| PayeeTerms {
            address: (*address).to_owned(),
            amount: ZEC,
            memo: Vec::new(),
        })
        .collect()
}

async fn another_vaults_address() -> String {
    let (_, _, materials) = common::relay_vault::vault(2, 3).await;
    materials[0].descriptor.vault().unwrap().address()
}

fn everything_to(address: &str) -> Vec<PayeeTerms> {
    (1..=30)
        .map(|fee| PayeeTerms {
            address: address.to_owned(),
            amount: 50 * ZEC - fee * 1_000,
            memo: Vec::new(),
        })
        .collect()
}

#[tokio::test]
async fn recipients_of_one_payment_are_judged_beside_each_other_not_as_another_payment() {
    let mut world = world(42, regtest_terms()).await;
    let batch = [0, 7, LOOKS_LIKE_ADDRESS_0].map(quantum_address);
    let payees = asked(&[&batch[0], &batch[1], &batch[2]]);
    world.members[0]
        .at(async |desk| desk.pay(payees, &mut rng()).await)
        .await
        .unwrap();
    let seen = world.members[1].overview().await;
    let network = ZafeNetwork::from_name("regtest").unwrap();
    let read = batch.map(|address| PayeeAddress::read(&network, &address));
    let resembles: Vec<Option<Resembles>> = seen
        .payees
        .judge(&read)
        .into_iter()
        .map(|verdict| verdict.lookalike.map(|found| found.of))
        .collect();
    assert_eq!(resembles, [None, None, Some(Resembles::Recipient(0))]);
}

#[tokio::test]
async fn a_payment_not_yet_mined_or_sent_after_a_cancel_makes_nobody_known() {
    let mut terms = regtest_terms();
    terms.policy = Some(PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    });
    let mut world = world(43, terms).await;
    let honest = quantum_address(0);
    let mut payees = asked(&[&honest]);
    payees[0].amount = 20 * ZEC;
    let (id, _) = world.members[0]
        .at(async |desk| desk.pay(payees, &mut rng()).await)
        .await
        .unwrap();
    world.chain.set(|node| node.swallows = true);
    world.members[1].approve(id).await;
    let seen = world.members[2].overview().await;
    let payment = seen.payment(&id).unwrap();
    assert_eq!(payment.approvers.len(), 2);
    world.chain.mine_to(payment.sends_at.unwrap() + 1);
    assert_eq!(judged(&seen, &honest).known, None);

    let cancelled = world.members[0]
        .at(async |desk| desk.cancel(&id, &mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(cancelled, Cancelled::Asked { .. }));
    let logged = world.members[2]
        .at(async |desk| desk.state().payment(&id).unwrap().clone())
        .await;
    let vault = world.members[2].material.descriptor.vault().unwrap();
    let pczt = Pczt::parse(&logged.pczt).unwrap();
    let finished = finish(&pczt, &vault, &logged.approvals, None, &mut zrng()).unwrap();
    world.chain.set(|node| node.swallows = false);
    world.chain.clone().send(&finished.bytes).await.unwrap();
    world.chain.mine(1);
    let seen = world.members[2].overview().await;
    let payment = seen.payment(&id).unwrap();
    assert_eq!((payment.stage, payment.sent_anyway), (Stage::Sent, true));
    assert_eq!(judged(&seen, &honest).known, None);
}

#[tokio::test]
async fn every_spelling_the_vault_paid_is_compared() {
    let mut world = world(44, regtest_terms()).await;
    let (first, second) = (
        quantum_address(0),
        quantum_address_until(0, Some(4_000_000_000)),
    );
    let fake = quantum_address(LOOKS_LIKE_ADDRESS_0);
    world.pays(&first).await;
    world.pays(&second).await;
    let seen = world.members[2].overview().await;
    for spelling in [&first, &second] {
        assert_eq!(judged(&seen, spelling).known.unwrap().times, 2);
    }
    let Resembles::Known(real) = judged(&seen, &fake).lookalike.unwrap().of else {
        panic!("the first spelling");
    };
    assert_eq!((real.address.text, real.times), (first, 2));
}

#[tokio::test]
async fn an_address_is_left_when_all_its_coins_go_to_a_vault_the_log_never_named() {
    let mut world = world(31, regtest_terms()).await;
    let elsewhere = another_vaults_address().await;
    let address = world.members[0]
        .material
        .descriptor
        .vault()
        .unwrap()
        .address();
    assert_eq!(world.members[2].overview().await.address_left, None);
    let left = spend_outside_the_log(&mut world, everything_to(&elsewhere)).await;
    let seen = world.members[2].overview().await;
    assert_eq!(seen.balance.total, 0);
    assert_eq!(seen.address_left, Some(left));

    world.chain.fund(&address, &[5 * ZEC]);
    world.chain.mine(1);
    assert_eq!(world.members[2].overview().await.address_left, Some(left));

    let id = world.members[0].pay(ZEC).await;
    world.members[1].approve(id).await;
    world.members[2]
        .at(async |desk| desk.sync(&mut rng()).await.unwrap())
        .await;
    world.chain.mine(1);
    let seen = world.members[2].overview().await;
    assert_eq!(seen.payment(&id).unwrap().stage, Stage::Sent);
    assert_eq!(seen.address_left, None);
}

#[tokio::test]
async fn a_payment_of_everything_the_signers_approved_leaves_no_address() {
    let mut world = world(32, regtest_terms()).await;
    let elsewhere = another_vaults_address().await;
    let mut paid = None;
    for to in everything_to(&elsewhere) {
        let tried = world.members[0]
            .at(async |desk| desk.pay(vec![to], &mut rng()).await)
            .await;
        if let Ok((id, _)) = tried {
            paid = Some(id);
            break;
        }
    }
    let id = paid.unwrap();
    world.members[1].approve(id).await;
    world.members[2]
        .at(async |desk| desk.sync(&mut rng()).await.unwrap())
        .await;
    world.chain.mine(1);
    let seen = world.members[2].overview().await;
    assert_eq!(seen.balance.total, 0);
    assert_eq!(seen.payment(&id).unwrap().stage, Stage::Sent);
    assert_eq!((seen.address_left, seen.unapproved), (None, Vec::new()));
}
