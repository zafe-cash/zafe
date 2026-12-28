pub mod common;

use std::sync::{
    atomic::{AtomicU64, Ordering},
    Arc,
};

use common::{
    chain::{chain_like, TestChain, NOW, START, ZEC},
    regtest_terms,
    relay_vault::{
        spend_the_budget, start_relay_refusing, start_relay_stalling, start_relay_with, vault_with,
    },
};
use rand::{rngs::StdRng, SeedableRng};
use zafe_bonsai::{
    approve::{approve, Approval},
    chain::{Chain, Tip},
    check::{Intent, Refusal, RefusalKind, View},
    keys::MemberSeed,
    payment::{propose_payment, Payee, PaymentError, Timing},
    rules::{Delay, Period, RuleBook, Rules},
    vault::Vault,
    TxId,
};
use zafe_core::{
    backup::{self, BackupError, Contents, KdfParams},
    chain_access::{confirm_height, ChainError, NotSentBecause, VaultFiles},
    contact::Contact,
    file_key::FileKey,
    log_cache::LogCache,
    member_keys::{member_seed, PolicyTerms},
    network::ZafeNetwork,
    node::{
        append_event, attest_backup, install_log_copy, load_state, LogAnchor, NodeError, Terms,
        VaultMaterial,
    },
    payments::{
        send_ready, vault_address, Cancelled, Desk, IfPaidTwice, PayError, PaymentStatus,
        SendResult, Shown,
    },
    relay_client::{set_relay_alias, RelayClient},
    vault::{PayeeTerms, Purpose, VaultEvent, VaultState},
    zrng::zrng,
};
use zafe_proto::{relay::ServerName, Identity, IdentitySeeds};
use zcash_address::{ToAddress, ZcashAddress};
use zcash_protocol::consensus::NetworkType;

#[path = "log_records/false_cancel.rs"]
mod false_cancel;
#[path = "log_records/invented.rs"]
mod invented;

const LIMIT: u64 = 10 * ZEC;

struct Member {
    id: Identity,
    relay: RelayClient,
    material: VaultMaterial,
    files: VaultFiles,
    chain: TestChain,
    dir: tempfile::TempDir,
    now: u64,
}

struct World {
    chain: TestChain,
    members: Vec<Member>,
    address: String,
}

fn rng() -> StdRng {
    StdRng::from_entropy()
}

impl Member {
    fn new(relay: &RelayClient, id: Identity, material: VaultMaterial, chain: &TestChain) -> Self {
        let dir = tempfile::tempdir().unwrap();
        let key = FileKey::derive(&id.public().sig_pk, &material.descriptor.vault_id);
        Self {
            relay: relay
                .clone()
                .with_log_cache(Some(LogCache::in_dir(dir.path().join("log")))),
            files: VaultFiles::new(dir.path().join("vault"), key),
            chain: chain.clone(),
            id,
            material,
            dir,
            now: NOW,
        }
    }

    async fn at<T>(
        &mut self,
        act: impl AsyncFnOnce(&mut Desk<'_, TestChain>) -> T,
    ) -> Result<T, PayError> {
        let mut desk = Desk::open(
            &self.relay,
            &self.id,
            &self.material,
            &mut self.chain,
            &self.files,
            self.now,
        )
        .await?;
        Ok(act(&mut desk).await)
    }

    async fn without_the_relay<T>(
        &mut self,
        act: impl AsyncFnOnce(&mut Desk<'_, TestChain>) -> T,
    ) -> Result<T, PayError> {
        let mut desk = Desk::open_with_or_without_the_relay(
            &self.relay,
            &self.id,
            &self.material,
            &mut self.chain,
            &self.files,
            self.now,
        )
        .await?;
        Ok(act(&mut desk).await)
    }

    fn files_key(&self) -> FileKey {
        FileKey::derive(&self.id.public().sig_pk, &self.material.descriptor.vault_id)
    }

    async fn pay(&mut self, amount: u64) -> Result<TxId, PayError> {
        self.at(async |desk| desk.pay(vec![payee(amount)], &mut rng()).await)
            .await?
            .map(|(id, _)| id)
    }

    async fn pay_anyway(&mut self, amount: u64) -> Result<TxId, PayError> {
        self.at(async |desk| desk.pay_anyway(vec![payee(amount)], &mut rng()).await)
            .await?
            .map(|(id, _)| id)
    }

    async fn approve(&mut self, id: TxId) -> Result<(), PayError> {
        self.at(async |desk| desk.approve(&id, &mut rng()).await)
            .await?
            .map(drop)
    }

    async fn cancel(&mut self, id: TxId) -> Result<Cancelled, PayError> {
        let mut desk = Desk::open_to_cancel(
            &self.relay,
            &self.id,
            &self.material,
            &mut self.chain,
            &self.files,
            self.now,
        )
        .await?;
        desk.cancel(&id, &mut rng()).await
    }

    async fn status(&mut self, id: TxId) -> PaymentStatus {
        self.at(async |desk| desk.status(desk.state().payment(&id).unwrap()))
            .await
            .unwrap()
    }

    async fn is_waiting(&mut self, id: TxId) -> bool {
        self.state().await.payment(&id).unwrap().live.waits
    }

    async fn state(&mut self) -> VaultState {
        self.at(async |desk| desk.state().clone()).await.unwrap()
    }

    async fn balance(&mut self) -> (u64, u64, u64) {
        let balance = self.at(async |desk| desk.balance()).await.unwrap().unwrap();
        (balance.total, balance.held, balance.available)
    }

    async fn sync(&mut self) -> Vec<SendResult> {
        self.at(async |desk| desk.sync(&mut rng()).await)
            .await
            .unwrap()
            .unwrap()
            .into_iter()
            .map(|tried| tried.result)
            .collect()
    }

    async fn log(&self, event: &VaultEvent) -> Result<u64, NodeError> {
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
    }
}

fn payee(amount: u64) -> PayeeTerms {
    PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [7; 20]).encode(),
        amount,
        memo: Vec::new(),
    }
}

fn policy() -> PolicyTerms {
    PolicyTerms {
        limit: LIMIT,
        period_days: 7,
        delay_days: 1,
    }
}

async fn world(seed: u64, policy: Option<PolicyTerms>, coins: &[u64]) -> World {
    let mut terms = regtest_terms();
    terms.policy = policy;
    world_on(seed, terms, coins).await
}

async fn world_on(seed: u64, terms: Terms, coins: &[u64]) -> World {
    world_of((2, 3), seed, terms, coins).await
}

async fn world_of(size: (u16, u16), seed: u64, terms: Terms, coins: &[u64]) -> World {
    let relay = start_relay_with(zafe_relay::Relay::new()).await;
    world_at(relay, size, seed, terms, coins).await
}

async fn world_at(
    relay: RelayClient,
    size: (u16, u16),
    seed: u64,
    terms: Terms,
    coins: &[u64],
) -> World {
    let (ids, materials) = vault_with(&relay, size.0, size.1, seed, terms).await;
    let chain = TestChain::new();
    let address = materials[0].descriptor.vault().unwrap().address();
    chain.fund(&address, coins);
    let members = ids
        .into_iter()
        .zip(materials)
        .map(|(id, material)| Member::new(&relay, id, material, &chain))
        .collect();
    World {
        chain,
        members,
        address,
    }
}

#[tokio::test]
async fn three_members_receive_and_pay() {
    let mut world = world(1, None, &[50 * ZEC]).await;
    assert_eq!(world.members[2].balance().await, (50 * ZEC, 0, 50 * ZEC));
    let id = world.members[0].pay(3 * ZEC).await.unwrap();
    assert_eq!(world.members[1].status(id).await, PaymentStatus::Open);
    assert_eq!(world.chain.offered(), 0);
    world.members[1].approve(id).await.unwrap();
    assert_eq!(world.members[2].status(id).await, PaymentStatus::Approved);
    world.chain.mine(1);
    for member in &mut world.members {
        assert_eq!(
            member.status(id).await,
            PaymentStatus::Mined { height: START + 2 }
        );
        let (total, held, _) = member.balance().await;
        assert!(total < 47 * ZEC && total > 46 * ZEC);
        assert_eq!(held, 0);
    }
    assert!(world.members[0]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .sent
        .is_some());
}

#[tokio::test]
async fn a_payment_over_the_limit_waits_and_any_member_sends_it() {
    let mut world = world(2, Some(policy()), &[50 * ZEC]).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    let PaymentStatus::Waiting { sends_at } = world.members[2].status(id).await else {
        panic!("it should wait");
    };
    assert_eq!(sends_at, START + 1 + 2 * 3456);
    assert_eq!(world.members[2].sync().await, []);
    let kept = world.members[2].files.ready(&id).unwrap().unwrap();
    let early = {
        use zafe_core::chain_access::ChainServer;
        world.chain.clone().send(&kept.bytes).await
    };
    assert!(early.is_err());
    assert_eq!(world.members[0].balance().await.1, 50 * ZEC);

    world.chain.mine_to(sends_at - 1);
    let offered = world.chain.offered();
    assert_eq!(world.members[2].sync().await, []);
    assert_eq!(world.chain.offered(), offered);
    world.chain.mine(1);
    let third = &mut world.members[2];
    let sent = send_ready(&mut third.chain, &third.material, &third.files, NOW)
        .await
        .unwrap();
    assert_eq!(sent[0].result, SendResult::Accepted);
    world.chain.mine(1);
    assert_eq!(
        world.members[0].status(id).await,
        PaymentStatus::Mined {
            height: sends_at + 1
        }
    );
    let second = world.members[0].pay(9 * ZEC).await.unwrap();
    world.members[1].approve(second).await.unwrap();
    assert_eq!(
        world.members[2].status(second).await,
        PaymentStatus::Approved
    );
}

#[tokio::test]
async fn a_refused_payment_is_offered_again_and_a_swallowed_one_too() {
    let mut world = world(3, None, &[50 * ZEC]).await;
    world.chain.set(|node| node.swallows = true);
    let id = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    world.chain.mine(1);
    assert_eq!(world.members[1].status(id).await, PaymentStatus::Approved);
    assert_eq!(world.members[1].sync().await, [SendResult::Accepted]);
    world.chain.set(|node| node.swallows = false);
    assert_eq!(world.members[2].sync().await, [SendResult::Accepted]);
    assert!(matches!(
        world.members[0].sync().await[..],
        [SendResult::Refused(_)]
    ));
    world.chain.mine(1);
    assert_eq!(world.members[0].sync().await, []);
    assert!(world.members[0].files.ready(&id).unwrap().is_some());
    world.chain.mine(40);
    assert_eq!(world.members[0].sync().await, []);
    assert!(world.members[0].files.ready(&id).unwrap().is_some());
    world.chain.mine(3456);
    assert_eq!(world.members[0].sync().await, []);
    assert!(world.members[0].files.ready(&id).unwrap().is_none());
}

fn waiting_terms() -> Terms {
    Terms {
        policy: Some(policy()),
        ..regtest_terms()
    }
}

async fn waiting(world: &mut World, approvers: &[usize]) -> (TxId, u32) {
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    for approver in approvers {
        world.members[*approver].approve(id).await.unwrap();
    }
    let PaymentStatus::Waiting { sends_at } = world.members[0].status(id).await else {
        panic!("it should wait");
    };
    (id, sends_at)
}

#[tokio::test]
async fn any_member_cancels_a_waiting_payment_alone() {
    for who in 0..3 {
        let mut world = world(40 + who as u64, Some(policy()), &[50 * ZEC]).await;
        let (id, sends_at) = waiting(&mut world, &[1]).await;
        assert_eq!(
            world.members[who].cancel(id).await.unwrap(),
            Cancelled::Asked {
                missing: 0,
                refused: None
            }
        );
        world.chain.mine(1);
        assert_eq!(
            world.members[1].status(id).await,
            PaymentStatus::CoinsSpentElsewhere { height: START + 2 }
        );
        world.chain.mine_to(sends_at);
        assert_eq!(world.members[1].sync().await, []);
        let (total, held, available) = world.members[1].balance().await;
        assert!(total > 49 * ZEC);
        assert_eq!((held, available), (0, total));
    }
}

#[tokio::test]
async fn nobody_sends_the_cancel_before_someone_asks() {
    let mut world = world(43, Some(policy()), &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1, 2]).await;
    for member in &mut world.members {
        assert_eq!(member.sync().await, []);
        assert_eq!(member.files.all_ready().unwrap().len(), 1);
    }
    world.chain.mine_to(sends_at);
    assert_eq!(world.members[2].sync().await, [SendResult::Accepted]);
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn a_cancel_outlives_a_short_window_as_long_as_the_payment() {
    let terms = Terms {
        proposal_expiry_blocks: 3456,
        policy: Some(PolicyTerms {
            delay_days: 7,
            ..policy()
        }),
        ..regtest_terms()
    };
    let mut world = world_on(44, terms, &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1]).await;
    world.chain.mine_to(sends_at - 2);
    assert_eq!(
        world.members[2].cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn the_armed_cancel_never_blocks_later_approvers() {
    let mut world = world_of((3, 5), 45, waiting_terms(), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1, 2]).await;
    world.members[3].approve(id).await.unwrap();
    assert_eq!(world.members[4].balance().await.1, 50 * ZEC);
    assert_eq!(
        world.members[4].cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_payment_cancelled_before_enough_approvals_is_refused_by_everyone() {
    let mut world = world_of((3, 5), 46, waiting_terms(), &[50 * ZEC]).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    assert_eq!(
        world.members[4].cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 1,
            refused: None
        }
    );
    assert_eq!(world.members[1].status(id).await, PaymentStatus::Cancelled);
    assert!(matches!(
        world.members[1].approve(id).await,
        Err(PayError::Over(PaymentStatus::Cancelled))
    ));
    world.members[1].sync().await;
    world.chain.mine(1);
    let next = world.members[2].pay(5 * ZEC).await.unwrap();
    world.members[1].approve(next).await.unwrap();
    world.members[3].approve(next).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(next).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn nobody_can_cancel_in_someone_elses_name() {
    let mut world = world(47, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    let state = world.members[0].state().await;
    let payment = state.payment(&id).unwrap();
    let refused = |result: Result<u64, NodeError>| {
        matches!(
            result,
            Err(NodeError::Invalid(
                zafe_core::vault::VaultError::BadApproval(_)
            ))
        )
    };
    let cancel = payment.cancel.as_ref().unwrap();
    assert_eq!(cancel.signatures.len(), 2);
    let stolen = VaultEvent::Cancel {
        record: payment.record,
        signature: Some(cancel.signatures[0].encode()),
        at: 1,
    };
    assert!(refused(world.members[2].log(&stolen).await));
    assert!(!world.members[1]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .is_cancelled());
}

#[tokio::test]
async fn an_approval_without_the_cancel_signature_is_ignored() {
    let mut world = world(48, Some(policy()), &[50 * ZEC]).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    let logged = world.members[0].state().await.payment(&id).unwrap().clone();
    let network = ZafeNetwork::from_name("regtest").unwrap();
    let chain = Chain::new(network, None);
    let coins = world.members[1]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let member = &world.members[1];
    let vault = member.material.descriptor.vault().unwrap();
    let seed = member_seed(&member.id);
    let rules = Rules {
        limit: LIMIT,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    };
    let view = View {
        chain: &chain,
        tip: Tip {
            height: world.chain.height(),
            time_secs: NOW,
        },
        wait_from: world.chain.height(),
        known_to: zafe_bonsai::spending::KnownTo(world.chain.height()),
        unread: None,
        now_secs: NOW,
        vault: &vault,
        current: &vault,
        past: &[],
        me: vault.own_key(&seed).unwrap(),
        coins: &coins,
        received: &coins,
        nullifiers: &[],
        rules: &RuleBook::new([1; 32], Some(rules)),
        left: &[],
        live: &[],
        ended: &[],
        window: 7 * 3456,
    };
    let payees = [Payee {
        address: payee(ZEC).address,
        amount: 20 * ZEC,
        memo: None,
    }];
    let approval = approve(&view, &logged.pczt, Intent::Pay(&payees), &[], &seed).unwrap();
    let bare = VaultEvent::Approval {
        record: logged.record,
        approval: approval.encode(),
        cancel: None,
        at: NOW,
    };
    assert!(matches!(
        member.log(&bare).await,
        Err(NodeError::Invalid(
            zafe_core::vault::VaultError::BadApproval(_)
        ))
    ));
    assert_eq!(world.members[2].status(id).await, PaymentStatus::Open);
    world.members[2].cancel(id).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn the_next_phone_adds_a_missing_cancel_signature_by_itself() {
    let mut world = world_of((3, 3), 49, waiting_terms(), &[50 * ZEC]).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    world.members[0].cancel(id).await.unwrap();
    world.chain.mine(1);
    assert_eq!(world.members[0].status(id).await, PaymentStatus::Cancelled);
    assert_eq!(world.members[2].sync().await, [SendResult::Accepted]);
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn an_approved_cancel_stops_the_payment_before_it_is_mined() {
    let mut world = world(5, None, &[50 * ZEC]).await;
    world.chain.set(|node| node.swallows = true);
    let id = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    world.members[2].cancel(id).await.unwrap();
    world.members[0].cancel(id).await.unwrap();
    assert_eq!(world.members[1].sync().await.len(), 1);
}

#[tokio::test]
async fn a_proposer_takes_back_what_nobody_else_approved() {
    let mut world = world(6, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(3 * ZEC).await.unwrap();
    assert_eq!(world.members[0].balance().await.2, 0);
    assert!(matches!(
        world.members[0].pay(ZEC).await,
        Err(PayError::Payment(PaymentError::NoCoins))
    ));
    assert_eq!(
        world.members[0].cancel(id).await.unwrap(),
        Cancelled::TakenBack
    );
    assert_eq!(world.members[0].balance().await.2, 50 * ZEC);
    assert!(matches!(
        world.members[1].approve(id).await,
        Err(PayError::TakenBack)
    ));
    let next = world.members[0].pay(2 * ZEC).await.unwrap();
    let state = world.members[0].state().await;
    assert_eq!(state.payment(&next).unwrap().replaces, [id]);
    world.members[1].approve(next).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[2].status(next).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn the_same_payment_is_proposed_again_at_once_or_once_its_cancel_is_mined() {
    for (seed, policy) in [(22, None), (23, Some(policy()))] {
        let waits = policy.is_some();
        let mut world = world(seed, policy, &[50 * ZEC]).await;
        let first = world.members[0].pay(20 * ZEC).await.unwrap();
        world.members[0].cancel(first).await.unwrap();
        if waits {
            assert!(matches!(
                world.members[0].pay(20 * ZEC).await,
                Err(PayError::Payment(PaymentError::NoCoins))
            ));
            world.members[2].sync().await;
            world.chain.mine(1);
        }
        let second = world.members[0].pay(20 * ZEC).await.unwrap();
        let third = world.members[2].pay(20 * ZEC).await.unwrap();
        assert!(first != second && second != third && first != third);
        world.members[1].approve(second).await.unwrap();
    }
}

#[tokio::test]
async fn a_new_payment_never_uses_a_held_coin() {
    let mut world = world(7, Some(policy()), &[50 * ZEC, 50 * ZEC, 50 * ZEC, 50 * ZEC]).await;
    let id = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    let (total, held, available) = world.members[2].balance().await;
    assert_eq!((total, held, available), (200 * ZEC, 100 * ZEC, 100 * ZEC));
    let second = world.members[2].pay(60 * ZEC).await.unwrap();
    let state = world.members[2].state().await;
    let first = &state.payment(&id).unwrap().live;
    assert!(!first.shares_a_coin(&state.payment(&second).unwrap().live.coins));
    assert!(matches!(
        world.members[2].pay(60 * ZEC).await,
        Err(PayError::Payment(PaymentError::NoCoins))
    ));
}

#[tokio::test]
async fn an_expired_payment_is_over() {
    let mut world = world(8, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    world.chain.mine(24_192);
    assert_eq!(world.members[1].status(id).await, PaymentStatus::Expired);
    assert!(matches!(
        world.members[1].approve(id).await,
        Err(PayError::Over(PaymentStatus::Expired))
    ));
}

#[tokio::test]
async fn a_member_who_declined_may_still_approve() {
    let mut world = world(9, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    world.members[1]
        .at(async |desk| desk.decline(&id, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        world.members[0]
            .state()
            .await
            .payment(&id)
            .unwrap()
            .declined
            .len(),
        1
    );
    world.members[1].approve(id).await.unwrap();
    assert!(world.members[0]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .declined
        .is_empty());
    assert!(matches!(
        world.members[1].approve(id).await,
        Err(PayError::AlreadyApproved)
    ));
}

#[tokio::test]
async fn sent_in_the_log_proves_nothing() {
    let mut world = world(10, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    let sent = VaultEvent::Sent {
        payment: *id.as_ref(),
        at: 1,
    };
    assert!(matches!(
        world.members[2].log(&sent).await,
        Err(NodeError::Invalid(
            zafe_core::vault::VaultError::NotApproved(_)
        ))
    ));
    world.chain.set(|node| node.swallows = true);
    world.members[1].approve(id).await.unwrap();
    let state = world.members[2].state().await;
    assert!(state.payment(&id).unwrap().sent.is_some());
    assert_eq!(world.members[2].status(id).await, PaymentStatus::Approved);
    world.chain.set(|node| node.swallows = false);
    assert_eq!(world.members[2].sync().await, [SendResult::Accepted]);
}

#[tokio::test]
async fn a_member_who_says_one_thing_and_pays_another_is_refused() {
    let mut world = world(11, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(3 * ZEC).await.unwrap();
    let honest = world.members[0].state().await.payment(&id).unwrap().clone();
    world.members[0].cancel(id).await.unwrap();
    let second = world.members[2].pay(4 * ZEC).await.unwrap();
    let large = world.members[2]
        .state()
        .await
        .payment(&second)
        .unwrap()
        .pczt
        .clone();
    world.members[2]
        .log(&VaultEvent::Payment {
            pczt: large.clone(),
            purpose: Purpose::Pay(vec![payee(ZEC)]),
            replaces: vec![],
            cancel: None,
            at: 1,
        })
        .await
        .unwrap();
    let state = world.members[1].state().await;
    assert_eq!(state.records_of(&second).count(), 2);
    let known = world.members[1]
        .at(async |desk| {
            desk.shown_in(desk.state(), &second)
                .unwrap()
                .purpose
                .clone()
        })
        .await
        .unwrap();
    assert_eq!(known, Purpose::Pay(vec![payee(4 * ZEC)]));
    drop(honest);

    let mut other = common_world_with_lie(&large).await;
    let lied = other.1;
    assert!(matches!(
        other.0.members[1].approve(lied).await,
        Err(PayError::Refused(_))
    ));
}

fn kinds(result: Result<impl std::fmt::Debug, PayError>) -> Vec<RefusalKind> {
    match result {
        Err(PayError::Refused(why)) => why.iter().map(Refusal::kind).collect(),
        other => panic!("it should be refused: {other:?}"),
    }
}

#[tokio::test]
async fn a_refusal_says_whether_to_wait_to_worry_or_that_its_over() {
    let (mut lied, id) = common_world_with_lie(&[]).await;
    let worry = kinds(lied.members[1].approve(id).await);
    assert_eq!(worry.iter().max(), Some(&RefusalKind::DontApprove));

    let mut unseen = world(83, None, &[50 * ZEC]).await;
    let id = unseen.members[0].pay(ZEC).await.unwrap();
    unseen.chain.set(|node| node.hides = vec![0]);
    let wait = kinds(unseen.members[1].approve(id).await);
    assert_eq!(wait.iter().max(), Some(&RefusalKind::CantJudge));

    let coins = [20 * ZEC, 20 * ZEC, 20 * ZEC];
    let mut rivals = world(84, Some(policy()), &coins).await;
    rivals.members[2].pay(ZEC).await.unwrap();
    let second = rivals.members[2].pay(8 * ZEC).await.unwrap();
    let first = rivals.members[0].pay(6 * ZEC).await.unwrap();
    rivals.members[1].approve(first).await.unwrap();
    let over = kinds(rivals.members[1].approve(second).await);
    assert_eq!(over, [RefusalKind::Over]);
}

async fn common_world_with_lie(_: &[u8]) -> (World, TxId) {
    let mut world = world(12, None, &[50 * ZEC]).await;
    let scratch = VaultFiles::new(
        world.members[2].dir.path().join("scratch"),
        FileKey::derive(&[1; 32], &[1; 16]),
    );
    let member = &mut world.members[2];
    let pczt = {
        let desk = Desk::open(
            &member.relay,
            &member.id,
            &member.material,
            &mut member.chain,
            &scratch,
            NOW,
        )
        .await
        .unwrap();
        desk.draft_payment(vec![payee(9 * ZEC)]).unwrap()
    };
    member
        .log(&VaultEvent::Payment {
            pczt,
            purpose: Purpose::Pay(vec![payee(ZEC)]),
            replaces: vec![],
            cancel: None,
            at: 1,
        })
        .await
        .unwrap();
    let state = member.state().await;
    let id = state.payments.values().next().unwrap().live.id;
    (world, id)
}

#[tokio::test]
async fn approvals_that_dont_verify_or_belong_to_someone_else_are_ignored() {
    let mut world = world(13, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    let state = world.members[0].state().await;
    let theirs = state.payment(&id).unwrap().approvals[0].clone();
    let refused = |result: Result<u64, NodeError>| {
        matches!(
            result,
            Err(NodeError::Invalid(
                zafe_core::vault::VaultError::BadApproval(_)
            ))
        )
    };
    let copy = VaultEvent::Approval {
        record: state.payment(&id).unwrap().record,
        approval: theirs.encode(),
        cancel: None,
        at: 1,
    };
    assert!(refused(world.members[2].log(&copy).await));
    let mine = state
        .descriptor
        .members
        .iter()
        .find(|member| member.identity.sig_pk == world.members[2].id.public().sig_pk);
    let forged = Approval {
        member: mine.unwrap().keys.key.0,
        ..theirs
    };
    let forged = VaultEvent::Approval {
        record: state.payment(&id).unwrap().record,
        approval: forged.encode(),
        cancel: None,
        at: 1,
    };
    assert!(refused(world.members[2].log(&forged).await));
}

#[tokio::test]
async fn two_payments_approved_at_the_same_moment_dont_both_pass_the_limit() {
    let mut world = world(14, Some(policy()), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
    world.members[2].pay(ZEC).await.unwrap();
    let two = world.members[2].pay(8 * ZEC).await.unwrap();
    let one = world.members[0].pay(6 * ZEC).await.unwrap();
    assert_eq!(world.members[1].status(two).await, PaymentStatus::Open);
    world.members[1].approve(one).await.unwrap();
    let refused = world.members[1].approve(two).await.unwrap_err();
    assert!(
        matches!(&refused, PayError::Refused(why) if why == &[Refusal::CoinHeld(one)]),
        "{refused:?}"
    );
}

async fn sign_without_the_limit(world: &mut World, who: usize, id: TxId, amount: u64) -> Approval {
    let logged = world.members[who]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .clone();
    let rules = match logged.live.waits {
        true => world.members[who]
            .at(async |desk| desk.rule_book())
            .await
            .unwrap(),
        false => RuleBook::new([1; 32], None),
    };
    let coins = world.members[who]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let chain = world.members[who]
        .at(async |desk| desk.chain().chain.clone())
        .await
        .unwrap();
    let member = &world.members[who];
    let vault = member.material.descriptor.vault().unwrap();
    let seed = member_seed(&member.id);
    let view = View {
        chain: &chain,
        tip: Tip {
            height: world.chain.height(),
            time_secs: world.members[who].now,
        },
        wait_from: world.chain.height(),
        known_to: zafe_bonsai::spending::KnownTo(world.chain.height()),
        unread: None,
        now_secs: world.members[who].now,
        vault: &vault,
        current: &vault,
        past: &[],
        me: vault.own_key(&seed).unwrap(),
        coins: &coins,
        received: &coins,
        nullifiers: &[],
        rules: &rules,
        left: &[],
        live: &[],
        ended: &[],
        window: 7 * 3456,
    };
    let payees = [Payee {
        address: payee(ZEC).address,
        amount,
        memo: None,
    }];
    let approval = approve(
        &view,
        &logged.pczt,
        Intent::Pay(&payees),
        &logged.replaces,
        &seed,
    );
    approval.unwrap()
}

async fn finish_dishonestly(world: &mut World, who: usize, id: TxId, amount: u64) -> bool {
    let theirs = sign_without_the_limit(world, who, id, amount).await;
    finish_with(world, id, &[theirs]).await
}

async fn finish_with(world: &mut World, id: TxId, theirs: &[Approval]) -> bool {
    use zafe_core::chain_access::ChainServer;
    let logged = world.members[0].state().await.payment(&id).unwrap().clone();
    let vault = world.members[0].material.descriptor.vault().unwrap();
    let mut approvals = logged.approvals.clone();
    approvals.extend_from_slice(theirs);
    let pczt = zafe_bonsai::Pczt::parse(&logged.pczt).unwrap();
    let finished = zafe_bonsai::approve::finish(&pczt, &vault, &approvals, None, &mut zrng());
    let sent = world.chain.clone().send(&finished.unwrap().bytes).await;
    sent.is_ok()
}

#[tokio::test]
async fn one_dishonest_member_cant_finish_two_open_payments_past_the_limit() {
    let mut world = world(60, Some(policy()), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
    world.members[2].pay(ZEC).await.unwrap();
    let first = world.members[2].pay(8 * ZEC).await.unwrap();
    let second = world.members[0].pay(6 * ZEC).await.unwrap();
    let sent = [
        finish_dishonestly(&mut world, 1, first, 8 * ZEC).await,
        finish_dishonestly(&mut world, 1, second, 6 * ZEC).await,
    ];
    assert_eq!(sent, [true, false]);
}

#[tokio::test]
async fn a_waiting_payment_nobody_approved_in_time_can_be_replaced() {
    let mut world = world_of((3, 3), 64, waiting_terms(), &[50 * ZEC]).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    assert_eq!(world.members[2].balance().await.1, 50 * ZEC);
    world.chain.mine(3456);
    assert_eq!(world.members[2].status(id).await, PaymentStatus::Open);
    world.chain.mine(1);
    for member in &mut world.members {
        assert_eq!(member.status(id).await, PaymentStatus::NotApprovedInTime);
        assert_eq!(member.balance().await.1, 0);
    }
    assert!(matches!(
        world.members[2].approve(id).await,
        Err(PayError::Over(PaymentStatus::NotApprovedInTime))
    ));
    let again = world.members[2].pay(20 * ZEC).await.unwrap();
    world.members[0].approve(again).await.unwrap();
    world.members[1].approve(again).await.unwrap();
    assert!(matches!(
        world.members[0].status(again).await,
        PaymentStatus::Waiting { .. }
    ));
}

#[tokio::test]
async fn paying_again_after_the_deadline_never_pays_twice() {
    let mut world = world(65, Some(policy()), &[30 * ZEC, 30 * ZEC, 30 * ZEC]).await;
    let old = world.members[0].pay(20 * ZEC).await.unwrap();
    let kept = sign_without_the_limit(&mut world, 1, old, 20 * ZEC).await;
    world.chain.mine(3457);
    let again = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[2].approve(again).await.unwrap();
    world.chain.mine(3456);
    assert!(finish_with(&mut world, old, &[kept]).await);
    world.chain.mine(3457);
    world.members[2].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(old).await,
        PaymentStatus::Mined { .. }
    ));
    assert!(matches!(
        world.members[0].status(again).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn paying_again_after_taking_back_never_pays_twice() {
    let mut world = world(66, None, &[30 * ZEC, 30 * ZEC, 30 * ZEC]).await;
    for who in [0, 2] {
        let old = world.members[0].pay(5 * ZEC).await.unwrap();
        let kept = sign_without_the_limit(&mut world, 1, old, 5 * ZEC).await;
        world.members[0].cancel(old).await.unwrap();
        let again = world.members[who].pay(5 * ZEC).await.unwrap();
        world.members[2 - who].approve(again).await.unwrap();
        world.chain.mine(1);
        assert!(!finish_with(&mut world, old, &[kept]).await);
        assert!(matches!(
            world.members[0].status(again).await,
            PaymentStatus::Mined { .. }
        ));
    }
}

#[tokio::test]
async fn paying_again_after_a_cancel_without_enough_signatures_never_pays_twice() {
    let coins = [30 * ZEC, 30 * ZEC, 30 * ZEC];
    let mut world = world_of((3, 5), 67, waiting_terms(), &coins).await;
    let old = world.members[0].pay(20 * ZEC).await.unwrap();
    let kept = [
        sign_without_the_limit(&mut world, 1, old, 20 * ZEC).await,
        sign_without_the_limit(&mut world, 3, old, 20 * ZEC).await,
    ];
    world.members[4].cancel(old).await.unwrap();
    assert_eq!(world.members[0].status(old).await, PaymentStatus::Cancelled);
    let state = world.members[4].state().await;
    let held = state.payment(&old).unwrap().live.coins.clone();
    let (quoted, _) = world.members[4]
        .at(async |desk| desk.quote(vec![payee(5 * ZEC)]))
        .await
        .unwrap()
        .unwrap();
    assert!(quoted.coins.iter().any(|coin| held.contains(coin)));
    world.members[2].sync().await;
    world.chain.mine(1);
    let again = world.members[2].pay(5 * ZEC).await.unwrap();
    world.members[0].approve(again).await.unwrap();
    world.members[4].approve(again).await.unwrap();
    world.chain.mine(6912);
    assert!(!finish_with(&mut world, old, &kept).await);
}

#[tokio::test]
async fn two_payments_to_the_payee_of_a_cancelled_one_dont_need_the_same_coin() {
    let coins = [30 * ZEC, 30 * ZEC, 30 * ZEC];
    let mut world = world_of((3, 5), 168, waiting_terms(), &coins).await;
    let old = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[4].cancel(old).await.unwrap();
    world.members[2].sync().await;
    world.chain.mine(1);
    let one = world.members[2].pay(4 * ZEC).await.unwrap();
    let warned = world.members[4].pay(3 * ZEC).await;
    assert!(matches!(warned, Err(PayError::MayPayTwice(found)) if found.payment == old));
    let other = world.members[4].pay_anyway(3 * ZEC).await.unwrap();
    world.members[0].approve(one).await.unwrap();
    let state = world.members[4].state().await;
    let spent_by = |id: &TxId| state.payment(id).unwrap().live.coins.clone();
    let (first, second) = (spent_by(&one), spent_by(&other));
    assert!(first.iter().all(|coin| !second.contains(coin)));
}

#[tokio::test]
async fn a_payment_and_a_cancel_after_the_same_coin_both_end_the_first_payment() {
    let mut world = world_of((3, 5), 77, waiting_terms(), &[50 * ZEC]).await;
    let old = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[4].cancel(old).await.unwrap();
    let other = || vec![someone_else(5 * ZEC)];
    let (next, _) = world.members[4]
        .at(async |desk| desk.pay(other(), &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let state = world.members[4].state().await;
    let coins = |id: &TxId| state.payment(id).unwrap().live.coins.clone();
    assert_eq!(coins(&old), coins(&next));
    world.members[2].sync().await;
    world.chain.mine(1);
    for beaten in [old, next] {
        assert!(matches!(
            world.members[4].status(beaten).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
    world.members[4]
        .at(async |desk| desk.pay(other(), &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
}

#[tokio::test]
async fn paying_again_waits_for_the_cancel_of_the_mistake_and_works_once_it_is_mined() {
    let mut world = world(78, Some(policy()), &[50 * ZEC]).await;
    let mistake = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[0].cancel(mistake).await.unwrap();
    assert!(matches!(
        world.members[0].pay(5 * ZEC).await,
        Err(PayError::Payment(PaymentError::NoCoins))
    ));
    assert_eq!(world.members[2].sync().await, [SendResult::Accepted]);
    assert!(matches!(
        world.members[0].pay(5 * ZEC).await,
        Err(PayError::Payment(PaymentError::NoCoins))
    ));
    world.chain.mine(1);
    let right = world.members[0].pay(5 * ZEC).await.unwrap();
    world.members[1].approve(right).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[2].status(right).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn a_phone_completes_a_cancel_whatever_its_proposer_tried_after_it() {
    let mut world = world(80, Some(policy()), &[50 * ZEC]).await;
    let mistake = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[0].cancel(mistake).await.unwrap();
    let [first, _, third] = &mut world.members[..] else {
        panic!("three members");
    };
    let (again, tried) = third
        .at(async |desk| {
            let again = first.pay(5 * ZEC).await;
            (again, desk.sync(&mut rng()).await.unwrap())
        })
        .await
        .unwrap();
    let is_held = matches!(again, Err(PayError::Payment(PaymentError::NoCoins)));
    assert!(is_held, "{again:?}");
    assert_eq!(tried.len(), 1);
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].status(mistake).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_correction_drafted_before_the_cancel_was_ready_waits_for_it() {
    let mut world = world(81, Some(policy()), &[50 * ZEC]).await;
    let mistake = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[0].cancel(mistake).await.unwrap();
    let [first, _, third] = &mut world.members[..] else {
        panic!("three members");
    };
    let refused = first
        .at(async |desk| {
            assert_eq!(third.sync().await, [SendResult::Accepted]);
            desk.pay(vec![payee(5 * ZEC)], &mut rng()).await
        })
        .await
        .unwrap();
    assert!(matches!(
        refused,
        Err(PayError::Payment(PaymentError::NoCoins))
    ));
}

#[tokio::test]
async fn a_payment_sent_in_the_background_is_logged_by_the_next_visit() {
    let mut world = world(82, Some(policy()), &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1]).await;
    let member = &mut world.members[1];
    member.sync().await;
    world.chain.mine_to(sends_at);
    let member = &mut world.members[1];
    let sent = send_ready(&mut member.chain, &member.material, &member.files, NOW)
        .await
        .unwrap();
    assert_eq!(sent[0].result, SendResult::Accepted);
    world.chain.mine(1);
    assert_eq!(world.members[1].sync().await, []);
    let state = world.members[0].state().await;
    assert!(state.payment(&id).unwrap().sent.is_some());
}

#[tokio::test]
async fn a_new_payment_never_holds_back_the_cancel_of_one_that_others_approved() {
    let mut world = world_of((3, 5), 79, waiting_terms(), &[50 * ZEC, 50 * ZEC]).await;
    let old = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[1].approve(old).await.unwrap();
    world.members[0].cancel(old).await.unwrap();
    assert!(matches!(
        world.members[0].pay(5 * ZEC).await,
        Err(PayError::MayPayTwice(_))
    ));
    assert_eq!(world.members[2].sync().await, [SendResult::Accepted]);
}

fn someone_else(amount: u64) -> PayeeTerms {
    PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [9; 20]).encode(),
        ..payee(amount)
    }
}

#[tokio::test]
async fn a_waiting_payment_only_its_proposer_approved_is_really_cancelled() {
    let mut world = world(75, Some(policy()), &[50 * ZEC]).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    assert_eq!(
        world.members[0].cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 1,
            refused: None
        }
    );
    assert_eq!(world.members[1].sync().await, [SendResult::Accepted]);
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_payment_enough_members_declined_is_closed_for_every_app() {
    let mut world = world(76, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(5 * ZEC).await.unwrap();
    for who in [1, 2] {
        world.members[who]
            .at(async |desk| desk.decline(&id, &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    assert!(matches!(
        world.members[1].approve(id).await,
        Err(PayError::Over(PaymentStatus::Declined))
    ));
}

#[tokio::test]
async fn paying_again_after_enough_declines_never_pays_twice() {
    let mut world = world(69, None, &[30 * ZEC, 30 * ZEC, 30 * ZEC]).await;
    let old = world.members[0].pay(5 * ZEC).await.unwrap();
    let kept = sign_without_the_limit(&mut world, 1, old, 5 * ZEC).await;
    for who in [1, 2] {
        world.members[who]
            .at(async |desk| desk.decline(&old, &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    let again = world.members[0].pay(5 * ZEC).await.unwrap();
    world.members[2].approve(again).await.unwrap();
    world.chain.mine(1);
    assert!(!finish_with(&mut world, old, &[kept]).await);
}

#[tokio::test]
async fn two_members_proposing_at_once_use_different_coins() {
    let mut world = world(74, None, &[30 * ZEC, 30 * ZEC]).await;
    let first = world.members[0].pay(3 * ZEC).await.unwrap();
    let second = world.members[1].pay(4 * ZEC).await.unwrap();
    world.members[2].approve(first).await.unwrap();
    world.members[2].approve(second).await.unwrap();
}

#[tokio::test]
async fn payments_to_others_dont_collide_after_one_was_taken_back() {
    let mut world = world(70, None, &[30 * ZEC, 30 * ZEC, 30 * ZEC]).await;
    let old = world.members[0].pay(5 * ZEC).await.unwrap();
    world.members[0].cancel(old).await.unwrap();
    let mut ids = Vec::new();
    for (who, amount) in [(1, 3 * ZEC), (2, 4 * ZEC)] {
        let paid = world.members[who]
            .at(async |desk| desk.pay(vec![someone_else(amount)], &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
        ids.push(paid.0);
    }
    world.members[2].approve(ids[0]).await.unwrap();
    world.members[1].approve(ids[1]).await.unwrap();
}

#[tokio::test]
async fn my_own_payment_taken_back_never_makes_my_next_one_wait() {
    let mut world = world(71, Some(policy()), &[30 * ZEC, 30 * ZEC, 30 * ZEC]).await;
    let old = world.members[0].pay(8 * ZEC).await.unwrap();
    world.members[0].cancel(old).await.unwrap();
    let next = world.members[0]
        .at(async |desk| desk.pay(vec![someone_else(7 * ZEC)], &mut rng()).await)
        .await
        .unwrap()
        .unwrap()
        .0;
    assert!(!world.members[0].is_waiting(next).await);
}

#[tokio::test]
async fn many_payments_taken_back_never_stop_the_next_in_the_largest_vault() {
    let mut world = world_of((10, 10), 72, regtest_terms(), &[3 * ZEC; 12]).await;
    for _ in 0..10 {
        let id = world.members[1].pay(2 * ZEC).await.unwrap();
        world.members[1].cancel(id).await.unwrap();
    }
    world.members[0].pay(2 * ZEC).await.unwrap();
    world.members[0].pay_anyway(5 * ZEC).await.unwrap();
}

#[tokio::test]
async fn a_waiting_payment_is_over_once_the_policy_is_switched_off() {
    let mut world = world(73, Some(policy()), &[30 * ZEC, 30 * ZEC]).await;
    let change = world.members[0]
        .at(async |desk| desk.change_policy(None, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[1]
        .at(async |desk| desk.approve_policy_change(&change, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.chain.mine(3456 + 1728);
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    assert!(world.members[1].is_waiting(id).await);
    world.chain.mine(1728 + 10);
    assert_eq!(
        world.members[1].status(id).await,
        PaymentStatus::NotApprovedInTime
    );
}

#[tokio::test]
async fn a_payment_can_still_be_approved_after_the_one_it_replaced_expired() {
    let mut world = world(68, None, &[30 * ZEC, 30 * ZEC]).await;
    let old = world.members[0].pay(5 * ZEC).await.unwrap();
    world.members[0].cancel(old).await.unwrap();
    world.chain.mine(5 * 3456);
    let again = world.members[0].pay(5 * ZEC).await.unwrap();
    world.chain.mine(3 * 3456);
    assert_eq!(world.members[1].status(old).await, PaymentStatus::Expired);
    world.members[1].approve(again).await.unwrap();
    assert_eq!(
        world.members[0].status(again).await,
        PaymentStatus::Approved
    );
}

#[tokio::test]
async fn someone_elses_open_payment_never_makes_mine_wait() {
    let mut world = world(61, Some(policy()), &[20 * ZEC; 6]).await;
    for amount in [9 * ZEC, 8 * ZEC, 7 * ZEC] {
        world.members[1].pay(amount).await.unwrap();
    }
    let mine = world.members[0].pay(6 * ZEC).await.unwrap();
    assert!(!world.members[0].is_waiting(mine).await);
    world.members[2].approve(mine).await.unwrap();
    assert_eq!(world.members[0].status(mine).await, PaymentStatus::Approved);
}

#[tokio::test]
async fn open_payments_that_fit_the_limit_together_both_go_out() {
    let mut world = world(62, Some(policy()), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
    world.members[2].pay(ZEC / 2).await.unwrap();
    let first = world.members[2].pay(4 * ZEC).await.unwrap();
    let second = world.members[0].pay(3 * ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    world.members[1].approve(second).await.unwrap();
    world.chain.mine(1);
    for id in [first, second] {
        assert!(matches!(
            world.members[0].status(id).await,
            PaymentStatus::Mined { .. }
        ));
    }
}

#[tokio::test]
async fn a_payment_drafted_before_another_was_logged_is_planned_again() {
    let mut world = world(63, Some(policy()), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
    world.members[2].pay(ZEC).await.unwrap();
    let [first, _, third] = &mut world.members[..] else {
        panic!("three members");
    };
    let mine = first
        .at(async |desk| {
            third.pay(8 * ZEC).await.unwrap();
            desk.pay(vec![payee(6 * ZEC)], &mut rng()).await
        })
        .await
        .unwrap()
        .unwrap()
        .0;
    assert!(!world.members[0].is_waiting(mine).await);
    world.members[1].approve(mine).await.unwrap();
}

#[tokio::test]
async fn an_approval_is_checked_again_when_the_log_moved_on() {
    let mut world = world(15, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    let (first, rest) = world.members.split_at_mut(1);
    let late = &mut rest[0];
    let mut early = Desk::open(
        &late.relay,
        &late.id,
        &late.material,
        &mut late.chain,
        &late.files,
        NOW,
    )
    .await
    .unwrap();
    first[0].cancel(id).await.unwrap();
    assert!(matches!(
        early.approve(&id, &mut rng()).await,
        Err(PayError::Node(NodeError::NoLongerFine(_)))
    ));
}

#[tokio::test]
async fn every_member_replays_the_same_vault() {
    let mut world = world(16, Some(policy()), &[50 * ZEC, 20 * ZEC]).await;
    let one = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(one).await.unwrap();
    let two = world.members[2].pay(15 * ZEC).await.unwrap();
    world.members[1].approve(two).await.unwrap();
    world.members[0].cancel(two).await.unwrap();
    let first = world.members[0].state().await;
    assert!(first.ignored.is_empty());
    for member in &mut world.members {
        let state = member.state().await;
        assert_eq!(state.payments, first.payments);
        assert_eq!(state.policy, first.policy);
        assert_eq!(state.keys_ahead, first.keys_ahead);
        assert_eq!(state.entry_hashes, first.entry_hashes);
    }
    assert_eq!(first.payments.len(), 2);
    assert_eq!(Arc::strong_count(&first.vault), 1 + first.payments.len());
}

#[tokio::test]
async fn a_lying_server_is_caught() {
    let mut world = world(17, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    world.chain.mine(1);

    world.chain.set(|node| node.hides = vec![0]);
    let hidden = world.members[2].at(async |_| ()).await;
    assert!(matches!(
        hidden,
        Err(PayError::Chain(ChainError::History(_)))
    ));
    world.chain.set(|node| node.hides.clear());
    world.chain.set(|node| node.shift = 1_000_000);
    assert!(matches!(
        world.members[2].at(async |_| ()).await,
        Err(PayError::Chain(ChainError::WrongHeight { .. }))
    ));
    world.chain.set(|node| node.shift = 0);
    world.chain.mine(500);
    world.members[2].at(async |_| ()).await.unwrap();
    world.chain.set(|node| node.tip_lag = 200);
    assert!(matches!(
        world.members[2].at(async |_| ()).await,
        Err(PayError::Chain(ChainError::Server(_)))
    ));
    world.chain.set(|node| node.tip_lag = 0);
    world.chain.set(|node| node.hides = vec![0, 1]);
    assert_eq!(
        world.members[2].status(id).await,
        PaymentStatus::Mined { height: START + 2 }
    );
}

#[tokio::test]
async fn a_stale_server_stops_every_signature() {
    let mut world = world(18, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].now = NOW + 2 * 3600;
    assert!(matches!(
        world.members[1].approve(id).await,
        Err(PayError::Refused(why)) if why == [Refusal::StaleTip]
    ));
}

#[tokio::test]
async fn stricter_rules_start_at_once_and_looser_ones_after_the_delay() {
    let mut world = world(19, Some(policy()), &[50 * ZEC, 50 * ZEC]).await;
    let rules = |limit| Rules {
        limit,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    };
    let change = |limit| {
        async move |desk: &mut Desk<'_, TestChain>| {
            desk.change_policy(Some(rules(limit)), &mut rng()).await
        }
    };
    let stricter = world.members[0].at(change(ZEC)).await.unwrap().unwrap();
    assert_eq!(rules_of(&mut world.members[2]).await, Some(rules(LIMIT)));
    approve_change(&mut world.members[1], stricter)
        .await
        .unwrap();
    assert_eq!(rules_of(&mut world.members[2]).await, Some(rules(ZEC)));

    let looser = world.members[0]
        .at(change(30 * ZEC))
        .await
        .unwrap()
        .unwrap();
    approve_change(&mut world.members[1], looser).await.unwrap();
    assert_eq!(rules_of(&mut world.members[2]).await, Some(rules(ZEC)));
    world.chain.mine(2 * 3456 - 1);
    assert_eq!(rules_of(&mut world.members[2]).await, Some(rules(ZEC)));
    world.chain.mine(1);
    assert_eq!(rules_of(&mut world.members[2]).await, Some(rules(30 * ZEC)));
}

#[tokio::test]
async fn a_phone_that_sees_a_loosening_late_keeps_the_old_rules_a_full_delay() {
    let mut world = world(20, Some(policy()), &[50 * ZEC]).await;
    let off = world.members[0]
        .at(async |desk| desk.change_policy(None, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    approve_change(&mut world.members[1], off).await.unwrap();
    world.chain.mine(3 * 3456);
    assert_eq!(rules_of(&mut world.members[1]).await, None);
    let old = policy().rules();
    assert_eq!(rules_of(&mut world.members[2]).await, old);
    world.chain.mine(3455);
    assert_eq!(rules_of(&mut world.members[2]).await, old);
    world.chain.mine(1);
    assert_eq!(rules_of(&mut world.members[2]).await, None);
}

async fn rules_of(member: &mut Member) -> Option<Rules> {
    member.at(async |desk| desk.rules()).await.unwrap()
}

async fn approve_change(member: &mut Member, change: [u8; 32]) -> Result<(), PayError> {
    member
        .at(async |desk| desk.approve_policy_change(&change, &mut rng()).await)
        .await?
}

#[tokio::test]
async fn the_address_is_shown_only_after_this_members_backup() {
    let mut world = world(21, None, &[]).await;
    let member = &mut world.members[0];
    let state = member.state().await;
    assert!(matches!(
        vault_address(&state, &member.id, false),
        Err(PayError::BackupFirst)
    ));
    assert_eq!(
        vault_address(&state, &member.id, true).unwrap(),
        world.address
    );
    attest_backup(&member.relay, &member.id, &member.material, 1, &mut rng())
        .await
        .unwrap();
    let state = member.state().await;
    assert_eq!(
        vault_address(&state, &member.id, false).unwrap(),
        world.address
    );
    let other = &world.members[1].id;
    assert!(matches!(
        vault_address(&state, other, false),
        Err(PayError::BackupFirst)
    ));
}

const PASSPHRASE: &str =
    "correct horse battery staple orbit lantern violet echo marble quiet river north";

async fn backed_up(member: &mut Member) -> Contents {
    let vault_id = member.material.descriptor.vault_id;
    member.state().await;
    let copy = LogCache::in_dir(member.dir.path().join("log"))
        .read(&vault_id)
        .unwrap();
    let contents = Contents {
        identity_seeds: member.id.seeds().to_bytes(),
        material: member.material.to_bytes().unwrap(),
        invite: String::new(),
        created_at: NOW,
        names: Default::default(),
        log: copy.iter().map(|entry| entry.to_bytes().unwrap()).collect(),
    };
    let sealed = backup::encrypt(&contents, PASSPHRASE, KdfParams::DEFAULT, &mut rng()).unwrap();
    backup::decrypt(
        &backup::from_text(&backup::to_text(&sealed)).unwrap(),
        PASSPHRASE,
    )
    .unwrap()
}

fn restored(relay: &RelayClient, contents: &Contents, chain: &TestChain) -> Member {
    let material = contents.validate().unwrap();
    let seeds = IdentitySeeds::from_bytes(&contents.identity_seeds).unwrap();
    let member = Member::new(relay, Identity::from_seeds(seeds), material, chain);
    let cache = LogCache::in_dir(member.dir.path().join("log"));
    install_log_copy(&cache, &member.material, &contents.log).unwrap();
    member
}

#[tokio::test]
async fn a_restored_member_approves_and_keeps_a_waiting_payment() {
    let mut world = world(24, Some(policy()), &[50 * ZEC, 50 * ZEC]).await;
    let waiting = world.members[0].pay(20 * ZEC).await.unwrap();
    let contents = backed_up(&mut world.members[1]).await;
    let relay = world.members[1].relay.clone();
    let mut phone = restored(&relay, &contents, &world.chain);
    phone.approve(waiting).await.unwrap();
    let PaymentStatus::Waiting { sends_at } = world.members[2].status(waiting).await else {
        panic!("it should wait");
    };
    let contents = backed_up(&mut phone).await;
    let mut again = restored(&relay, &contents, &world.chain);
    again.sync().await;
    world.chain.mine_to(sends_at);
    let sent = send_ready(&mut again.chain, &again.material, &again.files, NOW)
        .await
        .unwrap();
    assert_eq!(sent[0].result, SendResult::Accepted);
}

#[tokio::test]
async fn a_backup_keeps_every_earlier_address() {
    let mut world = world(25, None, &[50 * ZEC]).await;
    let old = {
        let seeds = [31, 32].map(|number| MemberSeed::new([number; 64]));
        let keys = seeds
            .iter()
            .map(|seed| seed.member_key(NetworkType::Regtest, 0).unwrap())
            .collect();
        Vault::new(NetworkType::Regtest, 0, 2, keys).unwrap()
    };
    world.members[0]
        .material
        .policies
        .insert(0, old.policy_bytes());
    world.chain.fund(&old.address(), &[7 * ZEC]);
    let contents = backed_up(&mut world.members[0]).await;
    let relay = world.members[0].relay.clone();
    let mut phone = restored(&relay, &contents, &world.chain);
    let received: Vec<u64> = phone
        .at(async |desk| {
            let history = &desk.chain().history;
            history.movements.iter().map(|one| one.received).collect()
        })
        .await
        .unwrap();
    assert_eq!(received, [50 * ZEC, 7 * ZEC]);
    assert_eq!(phone.balance().await.0, 50 * ZEC);
    let to_old = PayeeTerms {
        address: old.address(),
        ..payee(ZEC)
    };
    assert!(matches!(
        phone
            .at(async |desk| desk.pay(vec![to_old], &mut rng()).await)
            .await
            .unwrap(),
        Err(PayError::Payment(PaymentError::PaysTheVault(0)))
    ));
}

#[tokio::test]
async fn a_backup_with_a_broken_vault_is_refused() {
    let mut world = world(26, None, &[]).await;
    let good = backed_up(&mut world.members[0]).await;
    let with = |change: fn(&mut VaultMaterial)| {
        let mut material = good.validate().unwrap();
        change(&mut material);
        let mut contents = good.clone();
        contents.material = material.to_bytes().unwrap();
        contents.validate().unwrap_err()
    };
    assert!(matches!(
        with(|material| material.policies.clear()),
        BackupError::BadVault(_)
    ));
    assert!(matches!(
        with(|material| material.policies.insert(0, vec![1, 2, 3])),
        BackupError::BadVault(_)
    ));
    fn with_a_swapped_key(material: &VaultMaterial) -> Vault {
        let honest = material.descriptor.vault().unwrap();
        let me = material.descriptor.members[0].keys.member_key();
        let mut members = honest.members().to_vec();
        let other = members.iter_mut().find(|member| **member != me).unwrap();
        other.public_key[39] ^= 1;
        let swapped = Vault::new(NetworkType::Regtest, 0, honest.required(), members).unwrap();
        assert_eq!(swapped.policy_id(), honest.policy_id());
        swapped
    }
    assert!(matches!(
        with(|material| material.policies = vec![with_a_swapped_key(material).policy_bytes()]),
        BackupError::BadVault(why) if why.contains("the current keys are missing")
    ));
    assert!(matches!(
        with(|material| {
            material.policies = vec![with_a_swapped_key(material).policy_bytes()];
            material.descriptor.members[1].keys.key.0[39] ^= 1;
        }),
        BackupError::BadVault(why) if why.contains("another commitment")
    ));
    let mut both = good.validate().unwrap();
    let swapped = with_a_swapped_key(&both);
    both.policies.insert(0, swapped.policy_bytes());
    let (_, vaults, current) = zafe_core::payments::vaults_of(&both).unwrap();
    assert_eq!(vaults[current], both.descriptor.vault().unwrap());
    assert_eq!(current, 1);
}

const DAY_SECS: u64 = 24 * 3600;

fn testnet_terms() -> Terms {
    Terms {
        proposal_expiry_blocks: 7 * 3456,
        policy: Some(policy()),
        ..Terms::new(&ZafeNetwork::Test)
    }
}

async fn off_the_clock(world: &mut World, open: TxId) {
    let member = &mut world.members[1];
    let paid = member.pay(ZEC).await;
    assert!(matches!(paid, Err(PayError::OffTheClock)), "{paid:?}");
    let approved = member.approve(open).await;
    assert!(
        matches!(approved, Err(PayError::OffTheClock)),
        "{approved:?}"
    );
    let changed = member
        .at(async |desk| desk.change_policy(None, &mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(changed, Err(PayError::OffTheClock)), "{changed:?}");
    assert_eq!(member.balance().await.0, 50 * ZEC);
}

#[tokio::test]
async fn a_low_height_with_a_fresh_time_makes_waits_longer_and_stops_nothing() {
    let mut world = world_on(27, testnet_terms(), &[50 * ZEC, 50 * ZEC]).await;
    let someone_else = PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [8; 20]).encode(),
        ..payee(ZEC)
    };
    let (open, _) = world.members[0]
        .at(async |desk| desk.pay(vec![someone_else], &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[1].state().await;
    for days in [1, 2, 3u32] {
        let secs = u64::from(days) * DAY_SECS;
        world.chain.set(|node| node.later_secs = secs);
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        let id = world.members[1].pay(20 * ZEC).await.unwrap();
        world.members[2].approve(id).await.unwrap();
        let PaymentStatus::Waiting { sends_at: lock } = world.members[1].status(id).await else {
            panic!("it should wait");
        };
        let due = START + days * 3456;
        assert!(
            lock >= due + 2 * 3456 - days * 104 - 432,
            "day {days}: {lock}"
        );
        world.members[1].cancel(id).await.unwrap();
        world.chain.mine(1);
    }
    world.members[1].approve(open).await.unwrap();
}

#[tokio::test]
async fn a_height_far_ahead_stops_signatures_and_is_forgotten() {
    let mut world = world_on(28, testnet_terms(), &[50 * ZEC]).await;
    let open = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].state().await;
    world.chain.set(|node| node.tip_lead = 20_000);
    off_the_clock(&mut world, open).await;
    world.chain.set(|node| node.tip_lead = 0);
    world.members[1].approve(open).await.unwrap();
}

#[tokio::test]
async fn an_old_height_never_counts_as_the_first_sight_of_a_loosening() {
    for is_time_fresh in [true, false] {
        let mut world = world_on(29, testnet_terms(), &[]).await;
        world.members[2].state().await;
        let off = world.members[0]
            .at(async |desk| desk.change_policy(None, &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
        approve_change(&mut world.members[1], off).await.unwrap();
        world.members[2].now = NOW + 3 * DAY_SECS;
        if is_time_fresh {
            world.chain.set(|node| node.later_secs = 3 * DAY_SECS);
        }
        world.members[2].state().await;
        world.chain.set(|node| node.later_secs = 3 * DAY_SECS);
        world.chain.mine(3 * 3456);
        assert_eq!(rules_of(&mut world.members[2]).await, policy().rules());
    }
}

#[tokio::test]
async fn a_payment_open_longer_than_agreed_holds_nothing() {
    let mut world = world_of((3, 4), 30, regtest_terms(), &[50 * ZEC]).await;
    let coins = world.members[0]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let chain = Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let vault = world.members[0].material.descriptor.vault().unwrap();
    let tip = Tip {
        height: world.chain.height(),
        time_secs: NOW,
    };
    let window = 30 * 3456;
    let payees = [Payee {
        address: payee(ZEC).address,
        amount: ZEC,
        memo: None,
    }];
    let timing = Timing {
        tip,
        window,
        delay: None,
    };
    let proposal =
        propose_payment(&chain, &vault, &[], &coins, &payees, &timing, &mut zrng()).unwrap();
    let payment = VaultEvent::Payment {
        pczt: proposal.pczt.clone(),
        purpose: Purpose::Pay(vec![payee(ZEC)]),
        replaces: vec![],
        cancel: None,
        at: NOW,
    };
    world.members[0].log(&payment).await.unwrap();
    let state = world.members[0].state().await;
    for member in &world.members[..2] {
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
        let approval = approve(&view, &proposal.pczt, Intent::Pay(&payees), &[], &seed).unwrap();
        let approval = VaultEvent::Approval {
            record: state.payment(&proposal.id).unwrap().record,
            approval: approval.encode(),
            cancel: None,
            at: NOW,
        };
        member.log(&approval).await.unwrap();
    }
    assert_eq!(world.members[2].balance().await, (50 * ZEC, 0, 50 * ZEC));
    world.members[2].pay(2 * ZEC).await.unwrap();
}

async fn push_ahead(member: &mut Member, liar: &TestChain, reads: u32) {
    for _ in 0..reads {
        liar.mine(432);
        member.state().await;
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Cancel {
    Signable,
    YearsAhead,
    OfOtherCoins,
    WithAnotherFee,
}

const FALSE_CANCELS: [Cancel; 3] = [
    Cancel::YearsAhead,
    Cancel::OfOtherCoins,
    Cancel::WithAnotherFee,
];

async fn hold_with(world: &mut World, kind: Cancel) -> TxId {
    let mut coins = world.members[0]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    if kind == Cancel::OfOtherCoins {
        coins.iter_mut().for_each(|coin| coin.value -= 1);
    }
    let total: u64 = coins.iter().map(|coin| coin.value).sum();
    let network = &world.members[0].material.descriptor.network;
    let chain = Chain::new(ZafeNetwork::from_name(network).unwrap(), None);
    let vault = world.members[0].material.descriptor.vault().unwrap();
    let years = match kind {
        Cancel::YearsAhead => 10 * 365 * 3456,
        _ => 0,
    };
    let tip = Tip {
        height: world.chain.height() + years,
        time_secs: NOW,
    };
    let window = 30 * 3456;
    let terms = payee(total - ZEC);
    let payees = [Payee {
        address: terms.address.clone(),
        amount: terms.amount,
        memo: None,
    }];
    let timing = Timing {
        tip,
        window,
        delay: Some(Delay::OneDay),
    };
    let payment =
        propose_payment(&chain, &vault, &[], &coins, &payees, &timing, &mut zrng()).unwrap();
    let ids: Vec<_> = coins.iter().map(|coin| coin.id).collect();
    let expiry = tip.height + 3456 + 3456 + 2 * 3456;
    let cancel = zafe_bonsai::payment::propose_cancel(
        &chain,
        &vault,
        &ids,
        &coins,
        tip,
        expiry - tip.height,
        &mut zrng(),
    )
    .unwrap();
    let id = payment.id;
    world.members[0]
        .log(&VaultEvent::Payment {
            pczt: payment.pczt,
            purpose: Purpose::Pay(vec![terms]),
            replaces: vec![],
            cancel: Some(match kind {
                Cancel::WithAnotherFee => false_cancel::with_another_fee(&cancel.pczt),
                _ => cancel.pczt,
            }),
            at: NOW,
        })
        .await
        .unwrap_or_else(|error| panic!("{kind:?}: {error}"));
    let record = world.members[0].state().await.payment(&id).unwrap().record;
    world.members[0]
        .log(&VaultEvent::Cancel {
            record,
            signature: None,
            at: NOW,
        })
        .await
        .unwrap();
    id
}

#[tokio::test]
async fn one_member_cant_stop_every_payment_with_a_cancel_nobody_can_sign() {
    let mut world = world(70, Some(policy()), &[50 * ZEC]).await;
    let first = world.members[1].pay(ZEC).await.unwrap();
    world.members[2].approve(first).await.unwrap();
    world.chain.mine(1);

    for kind in FALSE_CANCELS {
        hold_with(&mut world, kind).await;
        let paid = world.members[1].pay(2 * ZEC).await;
        assert!(paid.is_ok(), "{kind:?}: {paid:?}");
        world.members[1].cancel(paid.unwrap()).await.unwrap();
    }
    for _ in 0..10 {
        world.chain.mine(3 * 3456);
        world.members[1].sync().await;
        world.members[2].sync().await;
    }
    let paid = world.members[1].pay(2 * ZEC).await;
    assert!(paid.is_ok(), "{paid:?}");
}

#[tokio::test]
async fn a_members_first_false_cancel_of_the_day_holds_nothing_either() {
    for (seed, kind) in (90..).zip(FALSE_CANCELS) {
        let mut world = world(seed, Some(policy()), &[50 * ZEC]).await;
        hold_with(&mut world, kind).await;
        let paid = world.members[1].pay(2 * ZEC).await;
        assert!(paid.is_ok(), "{kind:?}: {paid:?}");
    }
}

fn elsewhere(amount: u64) -> PayeeTerms {
    PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [8; 20]).encode(),
        ..payee(amount)
    }
}

async fn pay_elsewhere(member: &mut Member) -> Result<TxId, PayError> {
    member
        .at(async |desk| desk.pay(vec![elsewhere(ZEC)], &mut rng()).await)
        .await?
        .map(|(id, _)| id)
}

#[tokio::test]
async fn a_false_cancel_doesnt_stop_payments_to_other_people() {
    let mut world = world(77, None, &[50 * ZEC]).await;
    let first = pay_elsewhere(&mut world.members[1]).await.unwrap();
    world.members[2].approve(first).await.unwrap();
    world.chain.mine(1);
    hold_with(&mut world, Cancel::YearsAhead).await;
    world.chain.mine(10 * 3456);
    let blocked = pay_elsewhere(&mut world.members[1]).await;
    assert!(blocked.is_ok(), "{blocked:?}");
}

#[tokio::test]
async fn a_lying_chain_server_cant_empty_the_spending_window() {
    let mut world = world_on(71, testnet_terms(), &[20 * ZEC, 20 * ZEC]).await;
    let first = world.members[0].pay(9 * ZEC).await.unwrap();
    assert!(!world.members[0].is_waiting(first).await);
    world.members[1].approve(first).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].status(first).await,
        PaymentStatus::Mined { .. }
    ));
    let liar = chain_like(&world.chain);
    for member in &mut world.members[..2] {
        member.state().await;
        member.chain = liar.clone();
    }
    for _ in 0..58 {
        liar.mine(432);
        world.members[0].state().await;
        world.members[1].state().await;
    }
    let second = world.members[0].pay(9 * ZEC).await;
    assert!(matches!(second, Err(PayError::OffTheClock)), "{second:?}");
    let offered = liar.0.lock().unwrap().mempool.clone();
    let mut sent = 0;
    for bytes in offered {
        use zafe_core::chain_access::ChainServer;
        let result = world.chain.clone().send(&bytes).await;
        sent += usize::from(result.is_ok());
    }
    assert_eq!(sent, 0, "18 ZEC left within minutes with a limit of 10");
}

#[tokio::test]
async fn a_phone_recovers_once_it_leaves_a_lying_chain_server() {
    let mut world = world_on(72, testnet_terms(), &[50 * ZEC]).await;
    world.members[1].state().await;
    let liar = chain_like(&world.chain);
    let honest = world.chain.clone();
    world.members[1].chain = liar.clone();
    push_ahead(&mut world.members[1], &liar, 30).await;
    world.members[1].chain = honest;
    let mut recovered = None;
    for day in 1..=200u64 {
        world.chain.mine(3456);
        world.chain.set(|node| node.later_secs = day * DAY_SECS);
        world.members[1].now = NOW + day * DAY_SECS;
        let quoted = world.members[1]
            .at(async |desk| {
                desk.quote(vec![payee(ZEC)])
                    .map(drop)
                    .map_err(|e| e.to_string())
            })
            .await
            .map_err(|e| e.to_string());
        if matches!(quoted, Ok(Ok(()))) {
            recovered = Some(day);
            break;
        }
    }
    assert_eq!(recovered, Some(1));
}

#[tokio::test]
async fn an_invented_deposit_goes_away_with_the_lying_server() {
    let mut world = world(73, None, &[50 * ZEC]).await;
    assert_eq!(world.members[1].balance().await.0, 50 * ZEC);
    let honest = world.chain.clone();
    let liar = chain_like(&honest);
    liar.fund(&world.address, &[1000 * ZEC]);
    liar.mine(500);
    world.members[1].chain = liar;
    assert_eq!(world.members[1].balance().await.0, 1050 * ZEC);
    honest.mine(600);
    world.members[1].chain = honest.clone();
    let after = world.members[1].balance().await.0;
    let too_much = world.members[1].pay(60 * ZEC).await;
    assert!(too_much.is_err(), "{too_much:?}");
    let small = world.members[1].pay(ZEC).await.unwrap();
    world.members[2].approve(small).await.unwrap();
    assert_eq!(after, 50 * ZEC);
}

#[tokio::test]
async fn a_deposit_hidden_by_one_server_is_found_by_the_next() {
    let mut world = world(74, None, &[5 * ZEC]).await;
    world.members[1].balance().await;
    let honest = world.chain.clone();
    honest.fund(&world.address, &[50 * ZEC]);
    let liar = chain_like(&honest);
    liar.set(|node| node.hides = vec![1]);
    liar.mine(500);
    world.members[1].chain = liar;
    assert_eq!(world.members[1].balance().await.0, 5 * ZEC);
    honest.mine(600);
    world.members[1].chain = honest.clone();
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[2].approve(id).await.unwrap();
    honest.mine(1);
    assert!(matches!(
        world.members[2].status(id).await,
        PaymentStatus::Mined { .. }
    ));
    honest.mine(1000);
    let opened = world.members[1].at(async |_| ()).await;
    assert!(opened.is_ok(), "{opened:?}");
}

#[tokio::test]
async fn a_deposit_a_server_hid_at_first_is_found_once_its_coin_is_spent() {
    let mut world = world(93, None, &[5 * ZEC]).await;
    let chain = world.chain.clone();
    chain.fund(&world.address, &[50 * ZEC]);
    chain.set(|node| node.hides = vec![1]);
    assert_eq!(world.members[1].balance().await.0, 5 * ZEC);
    chain.mine(500);
    assert_eq!(world.members[1].balance().await.0, 5 * ZEC);
    chain.set(|node| node.hides = Vec::new());
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[2].approve(id).await.unwrap();
    chain.mine(1);
    let opened = world.members[1].at(async |desk| desk.balance()).await;
    assert!(opened.is_ok(), "{opened:?}");
    assert!(matches!(
        world.members[1].status(id).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn a_waiting_payment_is_cancelled_with_the_relay_gone() {
    let mut world = world(75, Some(policy()), &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1]).await;
    let member = &mut world.members[2];
    member.sync().await;
    member.relay = RelayClient::new("http://127.0.0.1:1".to_owned())
        .with_log_cache(Some(LogCache::in_dir(member.dir.path().join("log"))));
    assert_eq!(
        member.cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.mine_to(sends_at);
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

async fn frozen_relay_for(member: &Member) -> RelayClient {
    copy_onto(start_relay_with(zafe_relay::Relay::new()).await, member).await
}

async fn copy_onto(relay: RelayClient, member: &Member) -> RelayClient {
    let cache = LogCache::in_dir(member.dir.path().join("log"));
    let frozen = relay.with_log_cache(Some(cache));
    zafe_core::node::reseed_relay(
        &frozen,
        &member.id,
        member.material.ids(),
        &member.material.log_key(),
    )
    .await
    .unwrap();
    frozen
}

fn gone(member: &Member) -> RelayClient {
    RelayClient::new("http://127.0.0.1:1".to_owned())
        .with_log_cache(Some(LogCache::in_dir(member.dir.path().join("log"))))
}

fn contact(member: &Member) -> Contact {
    Contact::kept(&member.files).unwrap().unwrap()
}

#[tokio::test]
async fn a_phone_notices_a_relay_that_stopped_showing_new_entries() {
    let mut world = world(76, Some(policy()), &[50 * ZEC]).await;
    for who in [0, 1, 2] {
        world.members[who].sync().await;
    }
    assert_eq!(contact(&world.members[2]).quiet_since(NOW), None);
    let frozen = frozen_relay_for(&world.members[2]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    let real = std::mem::replace(&mut world.members[2].relay, frozen.clone());

    for day in [1, 2] {
        world.members[2].now = NOW + day * DAY_SECS;
        world.members[2].sync().await;
    }
    assert!(world.members[2].state().await.payment(&id).is_none());
    assert_eq!(
        contact(&world.members[2]).quiet_since(NOW + 2 * DAY_SECS),
        None
    );
    world.members[2].now = NOW + 3 * DAY_SECS;
    world.members[2].sync().await;
    assert_eq!(
        contact(&world.members[2]).quiet_since(NOW + 3 * DAY_SECS),
        Some(NOW)
    );

    let (log, _) = load_state(
        &world.members[0].relay,
        &world.members[0].id,
        &world.members[0].material,
    )
    .await
    .unwrap();
    frozen
        .leave_note(
            &world.members[0].id,
            world.members[0].material.label(),
            &LogAnchor::of(&log),
            NOW + 4 * DAY_SECS,
        )
        .await
        .unwrap();
    world.members[2].now = NOW + 4 * DAY_SECS;
    world.members[2].sync().await;
    let told = contact(&world.members[2]);
    assert_eq!(told.quiet_since(NOW + 4 * DAY_SECS), None);
    let author = world.members[0].id.public().sig_pk;
    for other in &told.others {
        assert_eq!(other.knows_other_entries, other.member == author);
    }

    world.members[2].relay = real;
    world.members[2].now = NOW + 5 * DAY_SECS;
    world.members[2].sync().await;
    assert!(contact(&world.members[2])
        .others
        .iter()
        .all(|other| !other.knows_other_entries));
}

#[tokio::test]
async fn a_relay_that_never_shows_notes_counts_as_silence() {
    let mut world = world(82, None, &[50 * ZEC]).await;
    let member = &mut world.members[2];
    member.state().await;
    let refusing = start_relay_refusing(
        zafe_relay::Relay::new(),
        &["/v1/notes/leave", "/v1/notes/read"],
    )
    .await;
    member.relay = copy_onto(refusing, member).await;
    for day in [0, 1, 2, 3] {
        member.now = NOW + day * DAY_SECS;
        member.sync().await;
        let silence = contact(member).quiet_since(member.now);
        assert_eq!(silence, (day == 3).then_some(NOW), "day {day}");
    }
    assert_eq!(contact(member).read_at, 0);
}

#[tokio::test]
async fn days_this_phone_did_not_sync_are_not_silence() {
    let mut world = world(87, None, &[50 * ZEC]).await;
    for who in [0, 2] {
        world.members[who].sync().await;
    }
    let member = &mut world.members[2];
    let silence = |member: &Member| contact(member).quiet_since(member.now);
    for (day, quiet) in [(30, false), (31, false), (32, true)] {
        member.now = NOW + day * DAY_SECS;
        for hour in [0, 2, 4] {
            member.now += hour * 3600;
            member.sync().await;
        }
        assert_eq!(silence(member), quiet.then_some(NOW), "day {day}");
    }
    let back = NOW + 33 * DAY_SECS;
    world.members[0].now = back;
    world.members[0].sync().await;
    world.members[2].now = back;
    world.members[2].sync().await;
    assert_eq!(silence(&world.members[2]), None);
}

#[tokio::test]
async fn a_member_who_cannot_leave_a_note_still_reads_the_others() {
    let mut world = world(83, None, &[50 * ZEC]).await;
    let refusing = start_relay_refusing(zafe_relay::Relay::new(), &["/v1/notes/leave"]).await;
    let member = &mut world.members[2];
    member.state().await;
    member.relay = copy_onto(refusing, member).await;
    member.sync().await;
    let told = contact(member);
    assert_eq!((told.read_at, told.left_at), (NOW, 0));
    assert_eq!(told.others.len(), 2);
}

#[tokio::test]
async fn a_note_left_on_another_server_says_nothing() {
    let mut world = world(86, None, &[50 * ZEC]).await;
    let (ours, theirs) = ("https://ours.example", "https://theirs.example");
    let server = zafe_relay::Relay::new().with_names([ours, theirs].map(ServerName::of));
    let there = start_relay_with(server).await;
    for name in [ours, theirs] {
        set_relay_alias(name, there.base_url());
    }
    let member = &mut world.members[2];
    member.state().await;
    member.relay = copy_onto(there.at(ours), member).await;
    for (who, name) in [(0, ours), (1, theirs)] {
        let member = &world.members[who];
        let (log, _) = load_state(&member.relay, &member.id, &member.material)
            .await
            .unwrap();
        there
            .at(name)
            .leave_note(
                &member.id,
                member.material.label(),
                &LogAnchor::of(&log),
                NOW,
            )
            .await
            .unwrap();
    }
    world.members[2].sync().await;
    let told = contact(&world.members[2]);
    for (who, heard) in [(0, Some(NOW)), (1, None)] {
        let member = world.members[who].id.public().sig_pk;
        let other = told.others.iter().find(|o| o.member == member).unwrap();
        assert_eq!(other.at, heard, "member {who}");
    }
}

#[tokio::test]
async fn a_note_from_the_future_or_from_a_stranger_says_nothing() {
    let mut world = world(78, None, &[50 * ZEC]).await;
    let member = &world.members[1];
    let (log, _) = load_state(&member.relay, &member.id, &member.material)
        .await
        .unwrap();
    let log = LogAnchor::of(&log);
    let label = world.members[1].material.label();
    let ahead = LogAnchor {
        len: log.len + 1,
        ..log
    };
    world.members[1]
        .relay
        .leave_note(&world.members[1].id, label, &ahead, NOW + 30 * DAY_SECS)
        .await
        .unwrap();
    let stranger = Identity::generate(&mut rng());
    assert!(world.members[1]
        .relay
        .leave_note(&stranger, label, &ahead, NOW)
        .await
        .is_err());
    assert!(world.members[1]
        .relay
        .notes(&stranger, label)
        .await
        .is_err());
    world.members[2].sync().await;
    assert!(contact(&world.members[2])
        .others
        .iter()
        .all(|other| other.at.is_none() && !other.knows_other_entries));
}

#[tokio::test]
async fn a_cancel_sent_without_the_relay_reaches_the_log_later() {
    let mut world = world(79, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    world.members[2].sync().await;
    let real = world.members[2].relay.clone();
    world.members[2].relay = gone(&world.members[2]);
    world.members[2].cancel(id).await.unwrap();
    assert!(!world.members[0]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .is_cancelled());
    world.chain.mine(1);
    world.members[2].relay = real;
    world.members[2].sync().await;
    assert!(world.members[0]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .is_cancelled());
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

const A_CANCEL_TAKES_AT_MOST: std::time::Duration = std::time::Duration::from_secs(55);

async fn cancels_in_time(world: &mut World, id: TxId) {
    let cancelled = tokio::time::timeout(A_CANCEL_TAKES_AT_MOST, world.members[2].cancel(id))
        .await
        .expect("the copy is used in time")
        .unwrap();
    assert_eq!(
        cancelled,
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.set(|node| node.never_ends_a_read = false);
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_cancel_doesnt_wait_for_a_relay_that_never_finishes_answering() {
    let mut world = world(88, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    let member = &mut world.members[2];
    member.sync().await;
    member.relay = start_relay_stalling(zafe_relay::Relay::new(), &["/v1/log/read"])
        .await
        .with_log_cache(member.relay.log_cache().cloned());
    cancels_in_time(&mut world, id).await;
}

#[tokio::test]
async fn a_cancel_doesnt_wait_for_a_zcash_server_that_never_finishes_answering() {
    let mut world = world(89, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    world.members[2].sync().await;
    world.chain.set(|node| node.never_ends_a_read = true);
    cancels_in_time(&mut world, id).await;
}

#[tokio::test]
async fn a_cancel_from_the_copy_finds_the_true_record_among_false_ones() {
    let mut world = world(94, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    let logged = world.members[0].state().await.payment(&id).unwrap().clone();
    let lie = VaultEvent::Payment {
        pczt: logged.pczt.clone(),
        purpose: Purpose::Pay(vec![payee(ZEC)]),
        replaces: Vec::new(),
        cancel: logged.cancel.as_ref().map(|cancel| cancel.pczt.clone()),
        at: NOW,
    };
    world.members[0].log(&lie).await.unwrap();
    world.members[2].sync().await;
    let state = world.members[2].state().await;
    assert_eq!(state.records_of(&id).count(), 2);
    world.chain.set(|node| node.never_ends_a_read = true);
    cancels_in_time(&mut world, id).await;
}

#[tokio::test]
async fn a_cancel_goes_out_with_a_damaged_log_copy() {
    let mut world = world(89, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    let name = VaultEvent::Name { name: "Bo".into() };
    world.members[0].log(&name).await.unwrap();
    let member = &mut world.members[2];
    member.sync().await;
    let vault = hex::encode(member.material.descriptor.vault_id);
    let copy = member.dir.path().join(format!("log/{vault}.log"));
    let mut bytes = std::fs::read(&copy).unwrap();
    bytes.truncate(bytes.len() - 10);
    std::fs::write(&copy, bytes).unwrap();
    assert!(matches!(
        member.at(async |_| ()).await,
        Err(PayError::Node(NodeError::LogCopyInvalid(_)))
    ));
    assert_eq!(
        member.cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_due_payment_goes_out_without_the_relay() {
    let mut world = world(80, Some(policy()), &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1]).await;
    let member = &mut world.members[2];
    member.state().await;
    assert!(member.files.ready(&id).unwrap().is_none());
    member.relay = gone(member);
    world.chain.mine_to(sends_at);
    let sent = world.members[2]
        .without_the_relay(async |desk| desk.sync(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].result, SendResult::Accepted);
    let paid = world.members[2]
        .without_the_relay(async |desk| desk.pay(vec![payee(ZEC)], &mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(
        paid,
        Err(PayError::NoLog(_) | PayError::PaymentsInTheWay(_) | PayError::Payment(_))
    ));
}

#[tokio::test]
async fn a_payment_that_doesnt_wait_isnt_cancelled_behind_the_relays_back() {
    let mut world = world(81, None, &[50 * ZEC]).await;
    let id = world.members[0].pay(ZEC).await.unwrap();
    world.members[0].relay = gone(&world.members[0]);
    assert!(matches!(
        world.members[0].cancel(id).await,
        Err(PayError::NoLog(_))
    ));
}

#[tokio::test]
async fn a_cancel_goes_out_whatever_the_chain_server_says_about_the_height() {
    for (seed, lead, lag) in [(82, 40 * 3456, 0), (83, 0, 3 * 3456), (84, 5000, 0)] {
        let mut world = world_on(seed, testnet_terms(), &[50 * ZEC]).await;
        let (id, _) = waiting(&mut world, &[1]).await;
        world.members[2].sync().await;
        world.chain.set(|node| {
            node.tip_lead = lead;
            node.tip_lag = lag;
        });
        assert_eq!(
            world.members[2].cancel(id).await.unwrap(),
            Cancelled::Asked {
                missing: 0,
                refused: None
            },
            "{lead} {lag}"
        );
        world.chain.mine(1);
        world.chain.set(|node| {
            node.tip_lead = 0;
            node.tip_lag = 0;
        });
        assert!(matches!(
            world.members[1].status(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

#[tokio::test]
async fn a_cancel_goes_out_past_a_chain_server_whose_history_doesnt_add_up() {
    let mut world = world(85, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    let small = world.members[0].at(async |_| ()).await;
    assert!(small.is_ok());
    world.members[2].sync().await;
    world.chain.set(|node| node.shift = 1 << 40);
    world.chain.mine(1);
    let unchecked = world.members[2]
        .at(async |desk| desk.chain().unchecked.clone())
        .await
        .unwrap();
    assert!(unchecked.is_some_and(|check| check.stopped_by.is_some()));
    world.members[2].cancel(id).await.unwrap();
    world.chain.mine(1);
    world.chain.set(|node| node.shift = 0);
    assert!(matches!(
        world.members[1].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_chain_halt_stops_nothing_and_shortens_no_wait() {
    for (seed, hours) in [(86, 3u64), (87, 12), (88, 72)] {
        let mut world = world_on(seed, testnet_terms(), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
        for member in &mut world.members {
            member.state().await;
        }
        let secs = hours * 3600;
        world.chain.set(|node| node.later_secs = secs);
        world.chain.mine(1);
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        let small = world.members[0].pay(ZEC).await.unwrap();
        world.members[1].approve(small).await.unwrap();
        world.chain.mine(1);
        assert!(matches!(
            world.members[2].status(small).await,
            PaymentStatus::Mined { .. }
        ));
        let (large, sends_at) = waiting(&mut world, &[1]).await;
        let asked = world.chain.height();
        assert!(sends_at >= asked + 2 * 3456, "{hours} h");
        assert!(
            sends_at <= asked + 2 * 3456 + (hours as u32) * 144 + 1,
            "{hours} h"
        );
        world.members[2].cancel(large).await.unwrap();
        world.chain.mine(1);
        assert!(matches!(
            world.members[2].status(large).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

#[tokio::test]
async fn two_servers_that_agree_end_the_doubt_about_the_height() {
    let mut world = world_on(89, testnet_terms(), &[50 * ZEC]).await;
    let member = &mut world.members[1];
    member.state().await;
    let honest = world.chain.clone();
    honest.mine(2000);
    assert!(matches!(member.pay(ZEC).await, Err(PayError::OffTheClock)));
    let mut second = chain_like(&honest);
    let same = confirm_height(&mut member.chain, &mut honest.clone(), &member.files, NOW).await;
    assert!(matches!(same, Err(ChainError::SameServer)));
    second.mine(500);
    let apart = confirm_height(&mut member.chain, &mut second, &member.files, NOW).await;
    assert!(matches!(apart, Err(ChainError::ServersDisagree { .. })));
    honest.mine(500);
    confirm_height(&mut member.chain, &mut second, &member.files, NOW)
        .await
        .unwrap();
    member.pay(ZEC).await.unwrap();
}

#[tokio::test]
async fn a_stream_of_false_cancels_holds_nobody_for_long() {
    let mut world = world(90, None, &[50 * ZEC]).await;
    let first = pay_elsewhere(&mut world.members[1]).await.unwrap();
    world.members[2].approve(first).await.unwrap();
    world.chain.mine(1);
    for (round, kind) in FALSE_CANCELS.into_iter().enumerate() {
        hold_with(&mut world, kind).await;
        let paid = pay_elsewhere(&mut world.members[1]).await;
        assert!(paid.is_ok(), "round {round}: {paid:?}");
        world.members[1].cancel(paid.unwrap()).await.unwrap();
        world.chain.mine(1);
    }
}

#[tokio::test]
async fn real_cancels_nobody_wanted_never_hold_the_others() {
    let mut world = world(91, Some(policy()), &[50 * ZEC]).await;
    for round in 0..3 {
        world.chain.mine(1);
        hold_with(&mut world, Cancel::Signable).await;
        let paid = world.members[1].pay(ZEC).await;
        assert!(paid.is_ok(), "round {round}: {paid:?}");
        world.members[1].sync().await;
        world.members[2].sync().await;
        world.chain.mine(1);
    }
}

#[tokio::test]
async fn a_payment_goes_out_only_as_shown() {
    let mut world = world(92, Some(policy()), &[50 * ZEC]).await;
    let quoted = world.members[1]
        .at(async |desk| desk.quote(vec![payee(20 * ZEC)]).unwrap().0)
        .await
        .unwrap();
    let shown = Shown {
        fee: quoted.fee,
        sends_at: quoted.wait.map(|wait| wait.lock_height),
        replaces: vec![],
        if_paid_twice: IfPaidTwice::Ask,
    };
    assert!(shown.sends_at.is_some());
    let others = [
        Shown {
            fee: shown.fee - 1,
            ..shown.clone()
        },
        Shown {
            sends_at: None,
            ..shown.clone()
        },
        Shown {
            replaces: vec![TxId::from_bytes([1; 32])],
            ..shown.clone()
        },
    ];
    for other in &others {
        let paid = world.members[1]
            .at(async |desk| {
                desk.pay_as_quoted(vec![payee(20 * ZEC)], other, &mut rng())
                    .await
            })
            .await
            .unwrap();
        assert!(matches!(paid, Err(PayError::QuoteChanged)), "{paid:?}");
    }
    world.chain.mine(10);
    world.members[1]
        .at(async |desk| {
            desk.pay_as_quoted(vec![payee(20 * ZEC)], &shown, &mut rng())
                .await
        })
        .await
        .unwrap()
        .unwrap();
}

async fn a_vault_among_liars(seed: u64) {
    use rand::Rng;
    let mut dice = StdRng::seed_from_u64(seed);
    let mut world = world_on(seed, testnet_terms(), &[30 * ZEC, 30 * ZEC, 30 * ZEC]).await;
    let honest = world.chain.clone();
    let cache = |member: &Member| LogCache::in_dir(member.dir.path().join("log"));
    let relay = world.members[1].relay.clone();
    for member in &mut world.members {
        member.sync().await;
    }
    let (mut secs, mut waits) = (0u64, Vec::<(TxId, u32)>::new());
    for step in 0..14 {
        let halted = dice.gen_bool(0.2);
        let hours = dice.gen_range(1..30u64);
        secs += hours * 3600;
        honest.set(|node| node.later_secs = secs);
        honest.mine(if halted { 1 } else { hours as u32 * 144 });
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        let who = dice.gen_range(1..3usize);
        let liar = chain_like(&honest);
        liar.set(|node| node.later_secs = secs);
        match dice.gen_range(0..4) {
            0 => liar.mine(dice.gen_range(1..20) * 432),
            1 => liar.set(|node| node.tip_lag = 3000),
            2 => liar.fund(&world.address, &[100 * ZEC]),
            _ => {}
        }
        world.members[who].chain = liar;
        let _ = world.members[who].at(async |_| ()).await;
        world.members[who].chain = honest.clone();
        if dice.gen_bool(0.3) {
            hold_with(&mut world, FALSE_CANCELS[step % 3]).await;
        }
        if dice.gen_bool(0.5) {
            let amount = if dice.gen_bool(0.5) { 12 * ZEC } else { ZEC };
            if let Ok(id) = world.members[who].pay(amount).await {
                let start = honest.height();
                let approved = world.members[3 - who].approve(id).await;
                assert!(approved.is_ok(), "seed {seed} step {step}: {approved:?}");
                if let PaymentStatus::Waiting { sends_at } = world.members[who].status(id).await {
                    assert!(sends_at >= start + 3456, "seed {seed} step {step}");
                    waits.push((id, sends_at));
                }
            }
        }
        if let Some((id, sends_at)) = waits.pop() {
            world.members[who].state().await;
            if dice.gen_bool(0.5) {
                world.members[who].relay = gone(&world.members[who]);
            }
            let is_due = honest.height() >= sends_at;
            let cancelled = world.members[who].cancel(id).await;
            if !is_due {
                let Ok(Cancelled::Asked {
                    missing: 0,
                    refused,
                }) = &cancelled
                else {
                    panic!("seed {seed} step {step}: {cancelled:?}");
                };
                let is_stopped_already = refused
                    .as_ref()
                    .is_none_or(|why| why.because == NotSentBecause::CoinsMayBeSpent);
                assert!(is_stopped_already, "seed {seed} step {step}: {refused:?}");
                honest.mine(1);
                let member = &world.members[who];
                world.members[who].relay = relay.clone().with_log_cache(Some(cache(member)));
                let status = world.members[who].status(id).await;
                assert!(
                    matches!(status, PaymentStatus::CoinsSpentElsewhere { .. }),
                    "seed {seed} step {step}: {status:?}"
                );
            }
            let member = &world.members[who];
            world.members[who].relay = relay.clone().with_log_cache(Some(cache(member)));
        }
        let totals = [
            world.members[1].balance().await.0,
            world.members[2].balance().await.0,
        ];
        assert_eq!(totals[0], totals[1], "seed {seed} step {step}");
        assert!(totals[0] <= 90 * ZEC, "seed {seed} step {step}");
    }
    secs += 4 * DAY_SECS;
    honest.mine(4 * 3456);
    honest.set(|node| node.later_secs = secs);
    for member in &mut world.members {
        member.now = NOW + secs;
    }
    let id = world.members[1].pay(ZEC).await;
    assert!(id.is_ok(), "seed {seed}: {id:?}");
    world.members[2].approve(id.unwrap()).await.unwrap();
}

#[tokio::test]
async fn seeded_runs_among_liars_keep_paying_and_cancelling() {
    let seeds = std::env::var("ZAFE_PAY_SEEDS")
        .ok()
        .and_then(|text| text.parse().ok())
        .unwrap_or(4);
    let first = std::env::var("ZAFE_PAY_FIRST_SEED")
        .ok()
        .and_then(|text| text.parse().ok())
        .unwrap_or(0);
    for seed in first..first + seeds {
        a_vault_among_liars(9_000 + seed).await;
    }
}

type StoppedAt = Arc<AtomicU64>;

fn seconds_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs()
}

async fn world_at_the_hosted_limit(seed: u64) -> (World, StoppedAt) {
    let stopped = StoppedAt::default();
    let clock = {
        let stopped = stopped.clone();
        Arc::new(move || match stopped.load(Ordering::SeqCst) {
            0 => seconds_now(),
            at => at,
        })
    };
    let relay = zafe_relay::Relay::with_clock(clock).with_limits(zafe_relay::limits::Limits {
        per_key: zafe_relay::limits::Limits::hosted().per_key,
        ..zafe_relay::limits::Limits::none()
    });
    let relay = start_relay_with(relay).await;
    let mut terms = regtest_terms();
    terms.policy = Some(policy());
    let world = world_at(relay, (2, 3), seed, terms, &[50 * ZEC]).await;
    (world, stopped)
}

#[tokio::test]
async fn a_cancel_goes_out_when_the_relay_wants_no_more_requests() {
    let (mut world, _) = world_at_the_hosted_limit(340).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    let member = &mut world.members[2];
    member.sync().await;
    let (relay, who) = (
        member.relay.clone(),
        Identity::from_seeds(member.id.seeds().clone()),
    );
    let label = member.material.label();
    spend_the_budget(&relay, &who, label).await;
    let polling = tokio::spawn(async move {
        loop {
            for _ in 0..4 {
                let _ = relay.members(&who, label).await;
            }
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }
    });
    let asked = member.cancel(id).await;
    polling.abort();
    assert_eq!(
        asked.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_cancel_that_needs_the_others_waits_for_the_relay_to_take_it() {
    let (mut world, stopped) = world_at_the_hosted_limit(341).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    let member = &mut world.members[0];
    let at = seconds_now() + 1;
    stopped.store(at, Ordering::SeqCst);
    spend_the_budget(&member.relay, &member.id, member.material.label()).await;
    tokio::spawn(async move {
        tokio::time::sleep(std::time::Duration::from_millis(1500)).await;
        stopped.store(at + 5, Ordering::SeqCst);
    });
    assert_eq!(
        member.cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 1,
            refused: None
        }
    );
    assert!(world.members[2]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .is_cancelled());
}

fn push(bytes: &[u8]) -> Vec<u8> {
    let head = match bytes.len() {
        len @ 76..=255 => vec![0x4c, len as u8],
        len @ 256..=65535 => vec![0x4d, len as u8, (len >> 8) as u8],
        _ => panic!("not needed"),
    };
    [head, bytes.to_vec()].concat()
}

fn input_script(bytes: &[u8]) -> Vec<u8> {
    let bundle = common::chain::read(bytes);
    let script = bundle.transparent_bundle().unwrap().pq_inputs()[0].script_sig();
    script.0 .0.clone()
}

fn last_push(script: &[u8]) -> Vec<u8> {
    let (mut at, mut last) = (0, Vec::new());
    while at < script.len() {
        let (skip, len) = match script[at] {
            0x4c => (2, script[at + 1] as usize),
            0x4d => (3, script[at + 1] as usize | (script[at + 2] as usize) << 8),
            len => (1, len as usize),
        };
        last = script[at + skip..at + skip + len].to_vec();
        at += skip + len;
    }
    last
}

fn dust_from_a_stranger(world: &World, body: &[u8]) {
    world.chain.fund(&world.address, &[1000]);
    world.chain.set(|node| {
        let bytes = &mut node.mined.last_mut().unwrap().1;
        let old = input_script(bytes);
        let last = push(&[vec![0x75, 0x75], push(body)].concat());
        let filler = old.len() - last.len();
        let first = push(&vec![1; filler / 2 - 3]);
        let second = push(&vec![1; filler - first.len() - 3]);
        let new = [first, second, last].concat();
        let at = bytes
            .windows(old.len())
            .position(|part| part == old)
            .unwrap();
        bytes[at..at + new.len()].copy_from_slice(&new);
    });
}

#[tokio::test]
async fn a_stranger_cant_lock_the_vault_with_one_small_deposit() {
    let mut world = world(701, Some(policy()), &[50 * ZEC, 50 * ZEC]).await;
    let first = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    world.chain.mine(1);
    let public = world
        .chain
        .0
        .lock()
        .unwrap()
        .mined
        .last()
        .unwrap()
        .1
        .clone();
    let body = last_push(&input_script(&public));
    for member in &mut world.members {
        member.sync().await;
    }
    dust_from_a_stranger(&world, &body);
    let mut results = Vec::new();
    for days in [0, 1, 40] {
        world.chain.mine(days * 3456);
        let secs = u64::from(days) * DAY_SECS;
        world.chain.set(|node| node.later_secs = secs);
        for member in &mut world.members {
            member.now = NOW + secs;
            let paid = member.pay(ZEC).await;
            println!("{days} days later: {paid:?}");
            results.push(paid.is_ok());
        }
    }
    assert!(results.iter().all(|worked| *worked), "{results:?}");
}

fn told_wrongly(world: &mut World, who: usize, lead: u32) {
    world.chain.set(|node| {
        node.tip_lead = lead;
        node.later_secs = 0;
    });
    world.members[who].now = NOW + 3600;
}

fn told_honestly(world: &mut World) {
    world.chain.set(|node| {
        node.tip_lead = 0;
        node.shift = 0;
        node.later_secs = 3600;
    });
    for member in &mut world.members {
        member.now = NOW + 3600;
    }
}

async fn let_it_fall_due(world: &mut World, id: TxId, sends_at: u32) -> PaymentStatus {
    let secs = u64::from(sends_at - world.chain.height()) * 25 + 3600;
    world.chain.mine_to(sends_at);
    world.chain.set(|node| node.later_secs = secs);
    for member in &mut world.members {
        member.now = NOW + secs;
        member.sync().await;
    }
    world.chain.mine(1);
    world.members[1].status(id).await
}

#[tokio::test]
async fn what_still_works_once_a_stranger_locked_the_vault() {
    let mut world = world(708, Some(policy()), &[50 * ZEC, 50 * ZEC]).await;
    let first = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    world.chain.mine(1);
    let public = world
        .chain
        .0
        .lock()
        .unwrap()
        .mined
        .last()
        .unwrap()
        .1
        .clone();
    let body = last_push(&input_script(&public));
    let (large, sends_at) = waiting(&mut world, &[1]).await;
    for member in &mut world.members {
        member.sync().await;
    }
    dust_from_a_stranger(&world, &body);
    let offered = world.chain.offered();
    let cancelled = world.members[2].cancel(large).await;
    println!(
        "cancel with a copy: {cancelled:?}, sent {}",
        world.chain.offered() - offered
    );
    world.members[1].files = VaultFiles::new(
        world.members[1].dir.path().join("restored"),
        world.members[1].files_key(),
    );
    let restored = world.members[1].cancel(large).await;
    println!("cancel on a restored phone: {restored:?}");
    world.chain.set(|node| node.mempool.clear());
    world.chain.mine_to(sends_at);
    for member in &mut world.members {
        let sent = member
            .without_the_relay(async |desk| desk.sync(&mut rng()).await)
            .await;
        println!("sending when due: {:?}", sent.map(|sent| sent.is_ok()));
    }
    assert!(cancelled.is_ok() && restored.is_ok());
}

#[tokio::test]
async fn a_cancel_that_was_answered_as_sent_is_never_thrown_away() {
    let mut world = world_on(702, testnet_terms(), &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1]).await;
    world.members[2].sync().await;
    let real = world.members[2].relay.clone();
    world.members[2].relay = gone(&world.members[2]);
    told_wrongly(&mut world, 2, 100 * 3456);
    let offered = world.chain.offered();
    let answer = world.members[2].cancel(id).await;
    println!(
        "answer {answer:?}; sent {}; kept {}",
        world.chain.offered() - offered,
        world.members[2].files.all_ready().unwrap().len()
    );
    told_honestly(&mut world);
    world.members[2].relay = real;
    let end = let_it_fall_due(&mut world, id, sends_at).await;
    if let Ok(Cancelled::Asked {
        missing: 0,
        refused: None,
    }) = answer
    {
        assert!(
            !matches!(end, PaymentStatus::Mined { .. }),
            "cancelled for the person, {end:?} on the chain"
        );
    }
}

#[tokio::test]
async fn a_wrong_height_kept_from_a_wrong_clock_never_blocks_a_cancel() {
    let mut world = world_on(703, testnet_terms(), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    world.members[2].sync().await;
    told_wrongly(&mut world, 2, 100 * 3456);
    world.members[2].sync().await;
    assert!(matches!(
        world.members[2].status(id).await,
        PaymentStatus::Waiting { .. }
    ));
    told_honestly(&mut world);
    world.chain.set(|node| node.shift = 1 << 40);
    let answer = world.members[2].cancel(id).await;
    assert!(answer.is_ok(), "{answer:?}");
}

#[tokio::test]
async fn a_payment_shown_as_older_than_its_own_coins_still_counts_toward_the_limit() {
    let mut world = world_on(704, testnet_terms(), &[20 * ZEC, 20 * ZEC]).await;
    let first = world.members[0].pay(9 * ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    world.chain.mine(1);
    let liar = chain_like(&world.chain);
    liar.set(|node| node.mined.last_mut().unwrap().0 = START - 30_000);
    for member in &mut world.members[..2] {
        member.state().await;
        member.chain = liar.clone();
    }
    let second = world.members[0].pay(9 * ZEC).await.unwrap();
    let waits = world.members[0].is_waiting(second).await;
    let approved = world.members[1].approve(second).await;
    let offered = liar.0.lock().unwrap().mempool.clone();
    let mut sent = 0;
    for bytes in offered {
        use zafe_core::chain_access::ChainServer;
        sent += usize::from(world.chain.clone().send(&bytes).await.is_ok());
    }
    println!("waits {waits}, approved {approved:?}, sent {sent}");
    assert_eq!(sent, 0, "18 ZEC left within minutes with a limit of 10");
}

#[tokio::test]
async fn paying_again_after_it_ran_out_never_pays_twice() {
    for coins in [[20 * ZEC, 30 * ZEC], [30 * ZEC, 20 * ZEC]] {
        let mut world = world_on(705, testnet_terms(), &coins).await;
        world.chain.set(|node| node.swallows = true);
        let first = world.members[0].pay(3 * ZEC).await.unwrap();
        world.members[1].approve(first).await.unwrap();
        let kept = world.members[1].files.ready(&first).unwrap().unwrap();
        world.chain.fund(&world.address, &[50 * ZEC]);
        world.chain.mine_to(kept.expiry - 200);
        let secs = u64::from(world.chain.height() - START) * 25;
        world.chain.set(|node| {
            node.later_secs = secs;
            node.tip_lead = 300;
        });
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        let shown = world.members[0].status(first).await;
        let again = world.members[0].pay(3 * ZEC).await;
        println!("shown {shown:?}, again {again:?}");
        let Ok(again) = again else { continue };
        let approved = world.members[1].approve(again).await;
        println!("approved {approved:?}");
        let honest = chain_like(&world.chain);
        honest.set(|node| node.later_secs = secs);
        use zafe_core::chain_access::ChainServer;
        let late = honest.clone().send(&kept.bytes).await;
        for member in &mut world.members {
            member.chain = honest.clone();
            member.sync().await;
        }
        honest.mine(1);
        let ends = [
            world.members[2].status(first).await,
            world.members[2].status(again).await,
        ];
        println!("late {late:?}, ends {ends:?}");
        assert!(
            !ends
                .iter()
                .all(|end| matches!(end, PaymentStatus::Mined { .. })),
            "paid twice"
        );
    }
}

async fn plant_a_false_way_out(world: &mut World, who: usize, id: TxId) {
    let mut coins = world.members[who]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let spent = world.members[who]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .live
        .coins
        .clone();
    coins.retain(|coin| spent.contains(&coin.id));
    coins.iter_mut().for_each(|coin| coin.value -= 1);
    let chain = Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let vault = world.members[who].material.descriptor.vault().unwrap();
    let timing = Timing {
        tip: Tip {
            height: world.chain.height(),
            time_secs: NOW,
        },
        window: 24_192,
        delay: None,
    };
    let planted = zafe_bonsai::payment::propose_transfer(
        &chain,
        &vault,
        &vault,
        &coins,
        &timing,
        &mut zrng(),
    )
    .unwrap();
    world.members[who]
        .log(&VaultEvent::Payment {
            pczt: planted.pczt,
            purpose: Purpose::ToOurselves,
            replaces: vec![*id.as_ref()],
            cancel: None,
            at: NOW,
        })
        .await
        .unwrap();
}

async fn three_of_five_cancel(seed: u64, is_planted: bool) -> (Vec<String>, PaymentStatus) {
    let mut world = world_of((3, 5), seed, regtest_terms(), &[50 * ZEC]).await;
    let id = world.members[0].pay(3 * ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    if is_planted {
        plant_a_false_way_out(&mut world, 4, id).await;
    }
    let mut answers = Vec::new();
    for who in [2, 1, 0] {
        answers.push(match world.members[who].cancel(id).await {
            Ok(_) => "ok".to_owned(),
            Err(error) => error.to_string(),
        });
    }
    let late = world.members[3].approve(id).await;
    println!("an honest member who hasn't heard approves it later: {late:?}");
    world.chain.mine(1);
    (answers, world.members[3].status(id).await)
}

#[tokio::test]
async fn three_members_cancel_whatever_a_fourth_logged_first() {
    let (answers, end) = three_of_five_cancel(706, false).await;
    println!("without the plant: {answers:?}, {end:?}");
    assert!(matches!(end, PaymentStatus::CoinsSpentElsewhere { .. }));
    let (answers, end) = three_of_five_cancel(707, true).await;
    println!("with the plant: {answers:?}, {end:?}");
    assert!(
        !matches!(end, PaymentStatus::Mined { .. }),
        "three of three needed members cancelled it and it went out"
    );
}

fn mined_at(chain: &TestChain, id: &TxId) -> Option<u32> {
    let node = chain.0.lock().unwrap();
    node.mined
        .iter()
        .find(|(_, bytes)| {
            zcash_primitives::transaction::Transaction::read_and_validate_v7(&bytes[..])
                .is_ok_and(|transaction| transaction.txid() == *id)
        })
        .map(|(height, _)| *height)
}

fn a_liar(real: &TestChain, address: &str, dice: &mut StdRng) -> (TestChain, &'static str) {
    use rand::Rng;
    let liar = chain_like(real);
    let secs = real.0.lock().unwrap().later_secs;
    liar.set(|node| node.later_secs = secs);
    let lead = dice.gen_range(1..40) * 432;
    let name = match dice.gen_range(0..7) {
        0 => {
            liar.set(|node| node.tip_lead = lead);
            "too high"
        }
        1 => {
            liar.set(|node| node.tip_lag = lead.min(real.height() - START));
            "too low"
        }
        2 => {
            liar.set(|node| {
                node.tip_lead = 5 * 3456 + lead;
                node.later_secs += 7200;
            });
            "too high at a wrong time"
        }
        3 => {
            liar.fund(address, &[100 * ZEC]);
            "an invented deposit"
        }
        4 => {
            liar.set(|node| node.shift = 1 << 40);
            "no history"
        }
        5 => {
            liar.set(|node| node.tip_lead = 400);
            "a little too high"
        }
        _ => "swallows",
    };
    (liar, name)
}

struct Asked {
    id: TxId,
    sends_at: u32,
    step: usize,
    under: &'static str,
}

async fn a_vault_that_acts_under_lies(seed: u64) {
    use rand::Rng;
    let mut dice = StdRng::seed_from_u64(seed);
    let mut world = world_on(seed, testnet_terms(), &[20 * ZEC; 6]).await;
    let honest = world.chain.clone();
    let relay = world.members[0].relay.clone();
    let mut secs = 0u64;
    let mut paid: Vec<(TxId, u64, bool)> = Vec::new();
    let mut asked: Vec<Asked> = Vec::new();
    for member in &mut world.members {
        member.sync().await;
    }
    for step in 0..30 {
        let hours = dice.gen_range(1..14u64);
        secs += hours * 3600;
        honest.set(|node| node.later_secs = secs);
        honest.mine(if dice.gen_bool(0.1) {
            1
        } else {
            hours as u32 * 144
        });
        for member in &mut world.members {
            member.now = NOW + secs;
            member.chain = honest.clone();
            let cache = LogCache::in_dir(member.dir.path().join("log"));
            member.relay = relay.clone().with_log_cache(Some(cache));
            if dice.gen_bool(0.6) {
                member.sync().await;
            }
        }
        honest.mine(1);
        let who = dice.gen_range(0..3usize);
        let mut under = "nothing";
        if dice.gen_bool(0.6) {
            let (liar, name) = a_liar(&honest, &world.address, &mut dice);
            world.members[who].chain = liar;
            under = name;
        }
        if step > 0 && dice.gen_bool(0.15) {
            honest.reorganise_from(honest.height() - dice.gen_range(0..20));
        }
        let is_offline = dice.gen_bool(if under == "nothing" { 0.25 } else { 0.5 });
        if is_offline {
            world.members[who].relay = gone(&world.members[who]);
        }
        let act = dice.gen_range(0..10);
        if (6..=8).contains(&act) && dice.gen_bool(0.4) {
            let liar = chain_like(&honest);
            liar.set(|node| {
                node.tip_lead = 6 * 3456;
                node.later_secs = secs + 7200;
            });
            world.members[who].chain = liar;
            world.members[who].relay = gone(&world.members[who]);
            under = "too high at a wrong time, our server gone";
        }
        match act {
            0..=2 => {
                let amount = [ZEC, 4 * ZEC, 12 * ZEC][dice.gen_range(0..3)];
                if let Ok(id) = world.members[who].pay(amount).await {
                    let state = world.members[who].state().await;
                    paid.push((id, amount, state.payment(&id).unwrap().live.waits));
                }
            }
            3..=5 => {
                for (id, _, _) in paid.iter().rev().take(3) {
                    let _ = world.members[who].approve(*id).await;
                }
            }
            6..=8 => {
                if let Some((id, _, true)) = paid.iter().rev().find(|(_, _, waits)| *waits) {
                    let height = honest.height();
                    let answer = world.members[who].cancel(*id).await;
                    if let Ok(Cancelled::Asked {
                        missing: 0,
                        refused,
                    }) = &answer
                    {
                        world.members[who].chain = honest.clone();
                        let cache = LogCache::in_dir(world.members[who].dir.path().join("log"));
                        world.members[who].relay = relay.clone().with_log_cache(Some(cache));
                        let state = world.members[who].state().await;
                        let expiry = state.payment(id).unwrap().live.expiry;
                        let sends_at = expiry - 2 * 3456;
                        if refused.is_none() && height + 200 < sends_at {
                            asked.push(Asked {
                                id: *id,
                                sends_at,
                                step,
                                under,
                            });
                        }
                    }
                }
            }
            _ if seed.is_multiple_of(2) => {}
            _ => {
                let rules = match dice.gen_bool(0.5) {
                    true => None,
                    false => policy().rules(),
                };
                let changed = world.members[who]
                    .at(async |desk| desk.change_policy(rules, &mut rng()).await)
                    .await;
                if let Ok(Ok(change)) = changed {
                    let _ = world.members[(who + 1) % 3]
                        .at(async |desk| desk.approve_policy_change(&change, &mut rng()).await)
                        .await;
                }
            }
        }
        let liar = world.members[who].chain.clone();
        let offered = liar.0.lock().unwrap().mempool.clone();
        if under != "nothing" && under != "swallows" {
            for bytes in offered {
                use zafe_core::chain_access::ChainServer;
                let _ = honest.clone().send(&bytes).await;
            }
        }
    }
    for _ in 0..8 {
        secs += DAY_SECS;
        honest.mine(3456);
        honest.set(|node| node.later_secs = secs);
        for member in &mut world.members {
            member.now = NOW + secs;
            member.chain = honest.clone();
            let cache = LogCache::in_dir(member.dir.path().join("log"));
            member.relay = relay.clone().with_log_cache(Some(cache));
            member.sync().await;
        }
    }
    honest.mine(1);
    for one in &asked {
        let end = mined_at(&honest, &one.id);
        assert!(
            end.is_none(),
            "seed {seed}: cancelled in step {} under \"{}\", due {}, mined {end:?}",
            one.step,
            one.under,
            one.sends_at
        );
    }
    if seed.is_multiple_of(2) {
        let free: Vec<(u32, u64)> = paid
            .iter()
            .filter(|(_, _, waits)| !waits)
            .filter_map(|(id, amount, _)| Some((mined_at(&honest, id)?, *amount)))
            .collect();
        for (from, _) in &free {
            let within = free
                .iter()
                .filter(|(height, _)| (*from..from + 24_192 - 500).contains(height))
                .map(|(_, amount)| amount)
                .sum::<u64>();
            assert!(within <= LIMIT, "seed {seed}: {within} left without a wait");
        }
    }
    let last = world.members[0].pay(ZEC).await;
    assert!(last.is_ok(), "seed {seed}: {last:?}");
    let last = last.unwrap();
    let approved = world.members[1].approve(last).await;
    assert!(approved.is_ok(), "seed {seed}: {approved:?}");
    let went = paid
        .iter()
        .filter(|(id, _, _)| mined_at(&honest, id).is_some())
        .count();
    println!(
        "seed {seed}: {} proposed, {went} mined, {} cancelled",
        paid.len(),
        asked.len()
    );
}

#[tokio::test]
async fn seeded_runs_under_lies_keep_every_cancel_that_was_answered() {
    let from_env = |name: &str, or: u64| {
        std::env::var(name)
            .ok()
            .and_then(|text| text.parse().ok())
            .unwrap_or(or)
    };
    let first = from_env("ZAFE_PAY_FIRST_SEED", 0);
    let mut broken = Vec::new();
    for seed in first..first + from_env("ZAFE_PAY_SEEDS", 4) {
        let run = tokio::spawn(a_vault_that_acts_under_lies(17_000 + seed)).await;
        if run.is_err() {
            broken.push(17_000 + seed);
        }
    }
    assert!(broken.is_empty(), "{broken:?}");
}

async fn vault_with_a_public_body(seed: u64) -> (World, Vec<u8>) {
    let mut world = world(seed, Some(policy()), &[50 * ZEC, 50 * ZEC]).await;
    let first = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    world.chain.mine(1);
    let body = public_body(&world.chain, first);
    for member in &mut world.members {
        member.sync().await;
    }
    (world, body)
}

fn public_body(chain: &TestChain, spent_by: TxId) -> Vec<u8> {
    let node = chain.0.lock().unwrap();
    let mut mined = node.mined.iter().map(|(_, bytes)| bytes);
    let public = mined
        .find(|bytes| {
            zcash_primitives::transaction::Transaction::read_and_validate_v7(&bytes[..])
                .is_ok_and(|transaction| transaction.txid() == spent_by)
        })
        .unwrap();
    last_push(&input_script(public))
}

#[tokio::test]
async fn what_the_app_cant_read_is_set_aside_and_shown() {
    use zafe_core::overview::Overview;
    let (mut world, _) = vault_with_a_public_body(720).await;
    let (large, _) = waiting(&mut world, &[1]).await;
    world.chain.mine(1);
    let height = world.chain.height();
    world
        .chain
        .set(|node| node.mined.push((height, vec![9; 300])));
    let small = world.members[2].pay(ZEC).await.unwrap();
    world.members[1].approve(small).await.unwrap();
    assert_eq!(
        world.members[2].cancel(large).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    let seen = world.members[2]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let heights: Vec<u32> = seen.set_aside.iter().map(|aside| aside.height).collect();
    assert_eq!(heights, [height]);
}

#[tokio::test]
async fn a_server_cant_show_a_waiting_payment_as_sent_before_its_date() {
    let mut world = world_on(721, testnet_terms(), &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1]).await;
    world.members[2].sync().await;
    let kept = world.members[2].files.ready(&id).unwrap().unwrap();
    let height = world.chain.height();
    let liar = chain_like(&world.chain);
    liar.set(|node| node.mined.push((height, kept.bytes)));
    world.members[2].chain = liar.clone();
    assert_eq!(
        world.members[2].status(id).await,
        PaymentStatus::Waiting { sends_at }
    );
    liar.set(|node| {
        node.mined.pop();
        node.tip_lead = 5 * 3456;
    });
    let kept = world.members[2].files.ready(&id).unwrap().unwrap();
    liar.set(|node| node.mined.push((sends_at + 1, kept.bytes)));
    let answer = world.members[2].cancel(id).await;
    assert!(
        matches!(
            &answer,
            Ok(Cancelled::Asked {
                missing: 0,
                refused: Some(why)
            }) if why.because == NotSentBecause::CoinsMayBeSpent
        ),
        "{answer:?}"
    );
    world.members[2].chain = world.chain.clone();
    world.members[2].sync().await;
    world.chain.mine_to(sends_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].status(id).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn a_cancel_is_logged_and_kept_without_any_zcash_server() {
    for (seed, has_a_copy) in [(722, true), (723, false)] {
        let mut world = world_on(seed, testnet_terms(), &[50 * ZEC]).await;
        let (id, sends_at) = waiting(&mut world, &[1]).await;
        if has_a_copy {
            world.members[2].sync().await;
        }
        world.chain.set(|node| node.is_down = true);
        let answer = world.members[2].cancel(id).await;
        let Ok(Cancelled::Asked {
            missing: 0,
            refused: Some(why),
        }) = answer
        else {
            panic!("{answer:?}");
        };
        assert_eq!(why.because, NotSentBecause::NoAnswer);
        assert_eq!(why.said, None);
        world.chain.set(|node| node.is_down = false);
        assert_eq!(world.members[1].status(id).await, PaymentStatus::Cancelled);
        assert_eq!(world.members[1].sync().await, [SendResult::Accepted]);
        world.chain.mine(1);
        world.chain.mine_to(sends_at);
        assert!(matches!(
            world.members[0].status(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

#[tokio::test]
async fn a_cancel_too_late_says_the_coins_may_be_spent() {
    let mut world = world(724, Some(policy()), &[50 * ZEC]).await;
    let (id, sends_at) = waiting(&mut world, &[1, 2]).await;
    for member in &mut world.members {
        assert_eq!(member.sync().await, []);
    }
    world.chain.mine_to(sends_at);
    assert_eq!(world.members[1].sync().await, [SendResult::Accepted]);
    let answer = world.members[2].cancel(id).await;
    assert!(
        matches!(
            &answer,
            Ok(Cancelled::Asked {
                missing: 0,
                refused: Some(why)
            }) if why.because == NotSentBecause::CoinsMayBeSpent
        ),
        "{answer:?}"
    );
    world.chain.mine(1);
    assert!(matches!(
        world.members[2].status(id).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn an_unfinished_way_out_never_blocks_the_next_one() {
    let mut world = world(732, None, &[20 * ZEC]).await;
    let first = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].cancel(first).await.unwrap();
    let taken_back = world.members[0].cancel(first).await.unwrap();
    assert_eq!(taken_back, Cancelled::TakenBack);
    let second = world.members[0].pay(ZEC).await.unwrap();
    for who in [1, 2, 1] {
        let answer = world.members[who].cancel(second).await;
        assert!(answer.is_ok(), "{answer:?}");
    }
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(second).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[derive(Clone, Copy, Debug)]
enum Planted {
    WithoutAName,
    TakenBack,
    AsAPayment,
}

#[tokio::test]
async fn a_way_out_logged_first_under_a_false_name_blocks_nobody() {
    for (seed, planted) in [
        (733, Planted::WithoutAName),
        (734, Planted::TakenBack),
        (735, Planted::AsAPayment),
    ] {
        let mut world = world(seed, None, &[20 * ZEC]).await;
        world.chain.set(|node| node.swallows = true);
        let id = world.members[0].pay(ZEC).await.unwrap();
        world.members[1].approve(id).await.unwrap();
        let coins = world.members[2]
            .at(async |desk| desk.chain().history.coins_of(0))
            .await
            .unwrap();
        let chain = Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
        let descriptor = &world.members[2].material.descriptor;
        let guessed = zafe_bonsai::payment::propose_cancel(
            &chain,
            &descriptor.vault().unwrap(),
            &[coins[0].id],
            &coins,
            Tip {
                height: world.chain.height(),
                time_secs: NOW,
            },
            descriptor.proposal_expiry_blocks,
            &mut zrng(),
        )
        .unwrap();
        let entry = VaultEvent::Payment {
            pczt: guessed.pczt,
            purpose: match planted {
                Planted::AsAPayment => Purpose::Pay(vec![payee(ZEC)]),
                Planted::WithoutAName | Planted::TakenBack => Purpose::ToOurselves,
            },
            replaces: Vec::new(),
            cancel: None,
            at: NOW,
        };
        world.members[2].log(&entry).await.unwrap();
        if matches!(planted, Planted::TakenBack) {
            let state = world.members[2].state().await;
            let event = VaultEvent::TakeBack {
                record: state.payment(&guessed.id).unwrap().record,
                at: NOW,
            };
            assert!(matches!(
                world.members[2].log(&event).await,
                Err(NodeError::Invalid(
                    zafe_core::vault::VaultError::CannotTakeBack(_)
                ))
            ));
        }
        for who in [1, 0] {
            let answer = world.members[who].cancel(id).await;
            assert_eq!(
                answer.unwrap(),
                Cancelled::Replaced(guessed.id),
                "{planted:?}"
            );
        }
        world.chain.set(|node| node.swallows = false);
        for who in [0, 1] {
            world.members[who].sync().await;
        }
        world.chain.mine(1);
        assert!(matches!(
            world.members[0].status(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
        assert!(matches!(
            world.members[0].status(guessed.id).await,
            PaymentStatus::Mined { .. }
        ));
    }
}

#[tokio::test]
async fn a_payment_a_server_calls_over_still_counts_for_every_payee() {
    let mut world = world_on(736, testnet_terms(), &[30 * ZEC]).await;
    let most = LIMIT - ZEC;
    world.chain.set(|node| node.swallows = true);
    let first = world.members[0].pay(most).await.unwrap();
    world.members[1].approve(first).await.unwrap();
    let kept = world.members[1].files.ready(&first).unwrap().unwrap();
    world.chain.fund(&world.address, &[50 * ZEC]);
    world.chain.mine_to(kept.expiry - 200);
    let secs = u64::from(world.chain.height() - START) * 25;
    world.chain.set(|node| {
        node.later_secs = secs;
        node.tip_lead = 350;
    });
    for member in &mut world.members {
        member.now = NOW + secs;
    }
    let mut other = payee(most);
    other.address = ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [8; 20]).encode();
    let (checked, _) = world.members[0]
        .at(async |desk| desk.quote(vec![other.clone()]))
        .await
        .unwrap()
        .unwrap();
    assert!(
        checked.wait.is_some()
            || checked
                .coins
                .iter()
                .any(|coin| { kept.coins.contains(&(coin.txid, coin.index)) }),
        "both could go out at once"
    );
}

#[tokio::test]
async fn a_cancel_goes_out_even_when_a_server_calls_the_payment_over() {
    for (seed, approvers) in [(738, vec![1, 3]), (739, vec![])] {
        let mut world = world_of((3, 5), seed, testnet_terms(), &[50 * ZEC]).await;
        let id = world.members[0].pay(20 * ZEC).await.unwrap();
        for approver in &approvers {
            world.members[*approver].approve(id).await.unwrap();
        }
        let expiry = world.members[0]
            .state()
            .await
            .payment(&id)
            .unwrap()
            .live
            .expiry;
        world.chain.set(|node| node.swallows = true);
        world.chain.mine_to(expiry - 200);
        let secs = u64::from(world.chain.height() - START) * 25;
        world.chain.set(|node| {
            node.later_secs = secs;
            node.tip_lead = 350;
            node.swallows = false;
        });
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        let answer = world.members[2].cancel(id).await;
        assert_eq!(
            answer.unwrap(),
            Cancelled::Asked {
                missing: 1 - approvers.len() / 2,
                refused: None
            }
        );
        for who in [1, 0] {
            world.members[who].sync().await;
        }
        world.chain.set(|node| {
            node.tip_lead = 0;
            node.later_secs += 60;
        });
        world.chain.mine(1);
        assert!(matches!(
            world.members[0].status(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

#[tokio::test]
async fn an_approved_payment_that_ran_out_counts_for_a_while_and_locks_no_money() {
    let mut world = world(738, Some(policy()), &[30 * ZEC, 30 * ZEC]).await;
    let free = |desk: &Desk<'_, TestChain>| desk.balance().unwrap().available;
    let before = world.members[0].at(async |desk| free(desk)).await.unwrap();
    world.chain.set(|node| node.swallows = true);
    let id = world.members[0].pay(5 * ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    let expiry = world.members[1].files.ready(&id).unwrap().unwrap().expiry;
    let mut seen_at = async |height: u32| {
        world.chain.mine_to(height);
        world.members[0]
            .at(async |desk| {
                let payment = desk.state().payment(&id).unwrap();
                (
                    desk.may_go_out_until(payment),
                    free(desk),
                    desk.counted().unwrap() >= 5 * ZEC,
                )
            })
            .await
            .unwrap()
    };
    let ends = expiry + 31;
    assert_eq!(seen_at(expiry).await, (Some(ends), before, true));
    assert_eq!(seen_at(ends - 1).await, (Some(ends), before, true));
    assert_eq!(seen_at(ends).await, (None, before, false));
}

#[tokio::test]
async fn a_member_doesnt_approve_a_payee_whose_cancel_is_running() {
    let mut world = world(737, Some(policy()), &[30 * ZEC, 30 * ZEC]).await;
    let mistake = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[1].approve(mistake).await.unwrap();
    let right = world.members[0].pay(5 * ZEC).await.unwrap();
    world.chain.set(|node| node.swallows = true);
    world.members[2].cancel(mistake).await.unwrap();
    let refused = world.members[1].approve(right).await;
    assert!(
        matches!(refused, Err(PayError::MayPayTwice(found)) if found.payment == mistake),
        "{refused:?}"
    );
    world.chain.set(|node| node.swallows = false);
    world.members[2].sync().await;
    world.chain.mine(1);
    let refused = world.members[1].approve(right).await;
    assert!(
        matches!(refused, Err(PayError::MayPayTwice(found)) if found.payment == mistake),
        "{refused:?}"
    );
    let again = world.members[0].pay(5 * ZEC).await.unwrap();
    world.members[1].approve(again).await.unwrap();
}

#[tokio::test]
async fn an_upgrade_a_server_announces_never_stops_a_cancel() {
    let mut world = world(724, Some(policy()), &[50 * ZEC]).await;
    let small = world.members[0].pay(ZEC).await.unwrap();
    let soon = world.chain.height() + 100;
    world.chain.set(|node| node.announces = Some(soon));
    for who in [1, 2] {
        world.members[who].cancel(small).await.unwrap();
    }
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(small).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    world.chain.set(|node| node.announces = None);
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    let state = world.members[0].state().await;
    let expiry = state.payment(&id).unwrap().live.expiry;
    world.chain.set(|node| node.announces = Some(expiry));
    world.members[0].cancel(id).await.unwrap();
    assert_eq!(
        world.members[2].cancel(id).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
}

#[tokio::test]
async fn a_cancel_the_log_hasnt_got_yet_shows_as_a_cancel() {
    let mut world = world(725, Some(policy()), &[50 * ZEC]).await;
    let (id, _) = waiting(&mut world, &[1]).await;
    world.members[2].sync().await;
    let real = world.members[2].relay.clone();
    world.members[2].relay = gone(&world.members[2]);
    world.chain.set(|node| node.swallows = true);
    world.members[2].cancel(id).await.unwrap();
    world.members[2].relay = real;
    assert!(!world.members[2]
        .state()
        .await
        .payment(&id)
        .unwrap()
        .is_cancelled());
    assert_eq!(world.members[2].status(id).await, PaymentStatus::Cancelled);
}

#[tokio::test]
async fn a_server_that_was_too_high_is_read_again_once_it_is_honest() {
    let mut world = world_on(726, testnet_terms(), &[50 * ZEC]).await;
    world.members[1].state().await;
    world.chain.set(|node| node.tip_lead = 300);
    world.members[1].state().await;
    world.chain.set(|node| {
        node.tip_lead = 0;
        node.later_secs = 75;
    });
    world.chain.mine(3);
    world.members[1].now = NOW + 75;
    world.members[1].pay(ZEC).await.unwrap();
}

#[tokio::test]
async fn a_reorganisation_right_at_the_end_of_a_wait_still_leaves_time_to_cancel() {
    for (seed, back) in [(727, 1u32), (728, 4), (729, 12)] {
        let mut world = world(seed, Some(policy()), &[50 * ZEC]).await;
        let (id, sends_at) = waiting(&mut world, &[1]).await;
        world.members[2].sync().await;
        world.chain.mine_to(sends_at);
        assert_eq!(world.members[1].sync().await, [SendResult::Accepted]);
        world.chain.mine(1);
        assert!(matches!(
            world.members[2].status(id).await,
            PaymentStatus::Mined { .. }
        ));
        world.chain.reorganise_from(sends_at + 1 - back);
        world.chain.set(|node| {
            node.height = sends_at + 1 - back;
            node.later_secs = 60;
            node.mempool.clear();
        });
        assert_eq!(
            world.members[2].cancel(id).await.unwrap(),
            Cancelled::Asked {
                missing: 0,
                refused: None
            },
            "{back} blocks back"
        );
        for member in &mut world.members {
            member.sync().await;
        }
        world.chain.mine(20);
        assert!(matches!(
            world.members[0].status(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

#[tokio::test]
async fn a_phone_restored_from_an_old_backup_undoes_nothing() {
    let mut world = world(730, Some(policy()), &[50 * ZEC, 50 * ZEC]).await;
    let old = backed_up(&mut world.members[1]).await;
    let relay = world.members[1].relay.clone();
    let (first, sends_at) = waiting(&mut world, &[1]).await;
    world.members[0].cancel(first).await.unwrap();
    world.chain.mine(1);
    let (second, _) = waiting(&mut world, &[1]).await;
    let mut phone = restored(&relay, &old, &world.chain);
    assert!(matches!(
        phone.status(first).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    assert!(phone.approve(first).await.is_err());
    assert_eq!(
        phone.cancel(second).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.mine(1);
    world.chain.mine_to(sends_at + 3456);
    phone.sync().await;
    for member in &mut world.members {
        member.sync().await;
    }
    world.chain.mine(1);
    for id in [first, second] {
        assert!(matches!(
            phone.status(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

fn second_phone_of(member: &Member, relay: &RelayClient) -> Member {
    let seeds = IdentitySeeds::from_bytes(&member.id.seeds().to_bytes()).unwrap();
    let material = member.material.clone();
    let mut phone = Member::new(relay, Identity::from_seeds(seeds), material, &member.chain);
    phone.now = member.now;
    phone
}

#[tokio::test]
async fn two_phones_of_one_member_agree_on_cancels_and_payments() {
    let mut world = world(731, Some(policy()), &[50 * ZEC, 50 * ZEC]).await;
    let relay = world.members[1].relay.clone();
    let mut other = second_phone_of(&world.members[1], &relay);
    other.sync().await;
    let (first, sends_at) = waiting(&mut world, &[1]).await;
    assert!(matches!(
        other.approve(first).await,
        Err(PayError::AlreadyApproved)
    ));
    other.sync().await;
    other.relay = gone(&other);
    assert_eq!(
        other.cancel(first).await.unwrap(),
        Cancelled::Asked {
            missing: 0,
            refused: None
        }
    );
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].status(first).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    let open = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(open).await.unwrap();
    other.relay = relay.with_log_cache(Some(LogCache::in_dir(other.dir.path().join("log"))));
    other.sync().await;
    assert!(other.approve(open).await.is_err());
    world.chain.mine_to(sends_at);
    other.sync().await;
    world.members[1].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        other.status(first).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    assert!(matches!(
        other.status(open).await,
        PaymentStatus::Mined { .. }
    ));
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Corner {
    AStrangersCoins,
    AFalseEntry,
    AWrongTimeAndAFarHeight,
    OldHeights,
    OurServerGoneAfterATap,
}

struct Aimed {
    world: World,
    relay: RelayClient,
    secs: u64,
    answered: Vec<(TxId, &'static str)>,
    without_a_wait: Vec<(TxId, u64)>,
    said: String,
}

impl Aimed {
    fn pass(&mut self, hours: u64) {
        self.secs += hours * 3600;
        let secs = self.secs;
        self.world.chain.set(|node| node.later_secs = secs);
        self.world.chain.mine(hours as u32 * 144);
    }

    fn back_to_honest(&mut self) {
        for member in &mut self.world.members {
            member.now = NOW + self.secs;
            member.chain = self.world.chain.clone();
            let cache = LogCache::in_dir(member.dir.path().join("log"));
            member.relay = self.relay.clone().with_log_cache(Some(cache));
        }
    }

    fn liar(&self, lead: u32, later: u64) -> TestChain {
        let liar = chain_like(&self.world.chain);
        let secs = self.secs + later;
        liar.set(|node| {
            node.tip_lead = lead;
            node.later_secs = secs;
        });
        liar
    }

    async fn hand_over(&self, liar: &TestChain) {
        use zafe_core::chain_access::ChainServer;
        let offered = liar.0.lock().unwrap().mempool.clone();
        for bytes in offered {
            let _ = self.world.chain.clone().send(&bytes).await;
        }
    }

    async fn pay(&mut self, by: usize, amount: u64) -> Option<TxId> {
        let id = self.world.members[by].pay(amount).await;
        let id = id
            .inspect_err(|error| self.said.push_str(&format!("pay: {error}; ")))
            .ok()?;
        let approved = self.world.members[(by + 1) % 3].approve(id).await;
        let is_approved = approved
            .inspect_err(|error| self.said.push_str(&format!("approve: {error}; ")))
            .is_ok();
        if !self.world.members[by].is_waiting(id).await {
            self.without_a_wait.push((id, amount));
        }
        is_approved.then_some(id)
    }

    async fn cancel(&mut self, by: usize, id: TxId, under: &'static str) {
        let answer = self.world.members[by].cancel(id).await;
        let is_stopped = matches!(
            answer,
            Ok(_) | Err(PayError::Over(PaymentStatus::TakenBack))
        );
        assert!(is_stopped, "cancel under {under}: {answer:?}");
        if let Ok(Cancelled::Asked { missing: 0, .. }) = answer {
            self.answered.push((id, under));
        }
    }
}

async fn a_run_aimed_at(corner: Corner, seed: u64) {
    use rand::Rng;
    let mut dice = StdRng::seed_from_u64(seed);
    let world = world_on(seed, testnet_terms(), &[20 * ZEC; 8]).await;
    let relay = world.members[0].relay.clone();
    let mut run = Aimed {
        world,
        relay,
        secs: 0,
        answered: Vec::new(),
        without_a_wait: Vec::new(),
        said: String::new(),
    };
    let first = run.pay(0, ZEC).await.unwrap();
    run.world.chain.mine(1);
    let body = public_body(&run.world.chain, first);
    for step in 0..5 {
        run.pass(dice.gen_range(1..14));
        run.back_to_honest();
        for member in &mut run.world.members {
            if dice.gen_bool(0.7) {
                member.sync().await;
            }
        }
        run.world.chain.mine(1);
        let by = dice.gen_range(0..3usize);
        match corner {
            Corner::AStrangersCoins => {
                if dice.gen_bool(0.6) {
                    dust_from_a_stranger(&run.world, &body);
                } else {
                    let height = run.world.chain.height();
                    let len = dice.gen_range(0..400);
                    run.world
                        .chain
                        .set(|node| node.mined.push((height, vec![dice.gen(); len])));
                }
                let paid = run.pay(by, ZEC / 10).await;
                assert!(paid.is_some(), "step {step}: {}", run.said);
                if let Some(id) = run.pay(by, 12 * ZEC).await {
                    run.cancel(dice.gen_range(0..3), id, "a stranger's coin")
                        .await;
                }
            }
            Corner::AFalseEntry => {
                let id = run.world.members[0].pay(ZEC / 10).await;
                let Ok(id) = id else { continue };
                if dice.gen_bool(0.7) {
                    plant_a_false_way_out(&mut run.world, 2, id).await;
                } else {
                    hold_with(&mut run.world, FALSE_CANCELS[step % 3]).await;
                }
                let mut tappers = [0, 1];
                if dice.gen_bool(0.5) {
                    tappers.reverse();
                }
                for who in tappers {
                    run.cancel(who, id, "a false entry").await;
                }
                run.answered.push((id, "a false entry"));
                let _ = run.world.members[2].approve(id).await;
            }
            Corner::AWrongTimeAndAFarHeight => {
                let Some(id) = run.pay(by, 12 * ZEC).await else {
                    continue;
                };
                run.world.members[by].sync().await;
                let liar = run.liar(
                    dice.gen_range(5..200) * 3456,
                    [7200, 0][usize::from(dice.gen_bool(0.3))],
                );
                run.world.members[by].chain = liar.clone();
                if dice.gen_bool(0.5) {
                    run.world.members[by].sync().await;
                    let secs = run.secs;
                    liar.set(|node| {
                        node.shift = 1 << 40;
                        node.tip_lead = 0;
                        node.later_secs = secs;
                    });
                }
                if dice.gen_bool(0.6) {
                    run.world.members[by].relay = gone(&run.world.members[by]);
                }
                run.cancel(by, id, "a wrong time and a far height").await;
                if dice.gen_bool(0.5) {
                    run.hand_over(&liar).await;
                }
            }
            Corner::OldHeights => {
                let liar = run.liar(0, 0);
                let back = dice.gen_range(25_000..40_000);
                let from = START + 1;
                liar.set(|node| {
                    for (height, _) in node.mined.iter_mut().filter(|(height, _)| *height > from) {
                        *height -= back;
                    }
                });
                for member in &mut run.world.members {
                    member.chain = liar.clone();
                }
                run.pay(by, [3, 6, 9][dice.gen_range(0..3)] * ZEC).await;
                run.hand_over(&liar).await;
            }
            Corner::OurServerGoneAfterATap => {
                let Some(id) = run.pay(by, 12 * ZEC).await else {
                    continue;
                };
                let who = dice.gen_range(0..3usize);
                run.world.members[who].sync().await;
                run.world.members[who].relay = gone(&run.world.members[who]);
                let is_down = dice.gen_bool(0.5);
                run.world.chain.set(|node| match is_down {
                    true => node.is_down = true,
                    false => node.swallows = true,
                });
                run.cancel(who, id, "our server gone").await;
                run.world.chain.set(|node| {
                    node.is_down = false;
                    node.swallows = false;
                });
            }
        }
        run.world.chain.mine(1);
    }
    for _ in 0..8 {
        run.pass(24);
        run.back_to_honest();
        for member in &mut run.world.members {
            member.sync().await;
        }
    }
    run.world.chain.mine(1);
    for (id, under) in &run.answered {
        let end = mined_at(&run.world.chain, id);
        assert!(end.is_none(), "cancelled under {under}, mined at {end:?}");
    }
    let left: u64 = run
        .without_a_wait
        .iter()
        .filter(|(id, _)| mined_at(&run.world.chain, id).is_some())
        .map(|(_, amount)| amount)
        .sum();
    assert!(left <= LIMIT, "{left} left without a wait");
    run.said.clear();
    let last = run.pay(0, ZEC / 10).await;
    assert!(last.is_some(), "{}", run.said);
}

async fn runs_aimed_at(corner: Corner) {
    let from_env = |name: &str, or: u64| {
        std::env::var(name)
            .ok()
            .and_then(|text| text.parse().ok())
            .unwrap_or(or)
    };
    let first = 21_000 + from_env("ZAFE_PAY_FIRST_SEED", 0);
    let mut broken = Vec::new();
    for seed in first..first + from_env("ZAFE_PAY_SEEDS", 2) {
        if tokio::spawn(a_run_aimed_at(corner, seed)).await.is_err() {
            broken.push(seed);
        }
    }
    assert!(broken.is_empty(), "{corner:?}: {broken:?}");
}

#[tokio::test]
async fn seeded_runs_aimed_at_a_strangers_coins() {
    runs_aimed_at(Corner::AStrangersCoins).await;
}

#[tokio::test]
async fn seeded_runs_aimed_at_a_false_entry() {
    runs_aimed_at(Corner::AFalseEntry).await;
}

#[tokio::test]
async fn seeded_runs_aimed_at_a_wrong_time_and_a_far_height() {
    runs_aimed_at(Corner::AWrongTimeAndAFarHeight).await;
}

#[tokio::test]
async fn seeded_runs_aimed_at_old_heights() {
    runs_aimed_at(Corner::OldHeights).await;
}

#[tokio::test]
async fn seeded_runs_aimed_at_our_server_gone_after_a_tap() {
    runs_aimed_at(Corner::OurServerGoneAfterATap).await;
}

#[tokio::test]
async fn paying_again_after_unread_blocks_cant_pay_twice() {
    for coins in [
        vec![20 * ZEC, 30 * ZEC],
        vec![30 * ZEC, 20 * ZEC],
        vec![5 * ZEC, 6 * ZEC, 7 * ZEC],
    ] {
        let mut world = world(911, None, &coins).await;
        let first = world.members[0].pay(3 * ZEC).await.unwrap();
        world.chain.fund(&world.address, &[50 * ZEC]);
        world.chain.mine(40);
        for member in &mut world.members {
            member.sync().await;
        }
        let live = world.members[0]
            .state()
            .await
            .payment(&first)
            .unwrap()
            .live
            .clone();
        assert!(finish_dishonestly(&mut world, 2, first, 3 * ZEC).await);
        let read_to = world.chain.height();
        world.chain.mine_to(live.expiry + 40);
        let secs = u64::from(world.chain.height() - START) * 25;
        world.chain.set(|node| {
            node.later_secs = secs;
            node.fails_reads = true;
        });
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        assert_eq!(
            world.members[0].status(first).await,
            PaymentStatus::CantTellYet
        );
        let seen = world.members[0]
            .at(async |desk| zafe_core::overview::Overview::of(desk).unwrap())
            .await
            .unwrap();
        assert_eq!(
            (seen.read_to, seen.server_height),
            (read_to, world.chain.height())
        );
        assert!(seen.unchecked.is_some());
        let again = world.members[0].pay(3 * ZEC).await.unwrap();
        let state = world.members[0].state().await;
        assert!(state
            .payment(&again)
            .unwrap()
            .live
            .shares_a_coin(&live.coins));
        world.members[1].approve(again).await.unwrap();
        world.chain.set(|node| node.fails_reads = false);
        world.members[1].sync().await;
        world.chain.mine(1);
        assert!(matches!(
            world.members[1].status(first).await,
            PaymentStatus::Mined { .. }
        ));
        assert!(matches!(
            world.members[1].status(again).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

async fn proposed_dishonestly(world: &mut World, who: usize, amounts: &[u64]) -> Vec<TxId> {
    let mut drafts = Vec::new();
    for amount in amounts {
        let draft = world.members[who]
            .at(async |desk| desk.draft_payment(vec![payee(*amount)]))
            .await
            .unwrap();
        drafts.push((*amount, draft.unwrap()));
    }
    let mut ids = Vec::new();
    for (amount, pczt) in drafts {
        let id = zafe_bonsai::Pczt::parse(&pczt).unwrap().txid().unwrap();
        let proposed = VaultEvent::Payment {
            pczt,
            purpose: Purpose::Pay(vec![payee(amount)]),
            replaces: vec![],
            cancel: None,
            at: NOW,
        };
        world.members[who].log(&proposed).await.unwrap();
        let approval = sign_without_the_limit(world, who, id, amount).await;
        let state = world.members[who].state().await;
        let approved = VaultEvent::Approval {
            record: state.payment(&id).unwrap().record,
            approval: approval.encode(),
            cancel: None,
            at: NOW,
        };
        world.members[who].log(&approved).await.unwrap();
        ids.push(id);
    }
    ids
}

#[tokio::test]
async fn paying_again_soon_after_the_expiry_spends_a_coin_of_the_first_payment() {
    for crowd in [0, 12] {
        let mut world = world_on(913, testnet_terms(), &[50 * ZEC, 30 * ZEC]).await;
        let first = world.members[0].pay(3 * ZEC).await.unwrap();
        let amounts: Vec<u64> = (0..crowd).map(|more| 4 * ZEC + more).collect();
        proposed_dishonestly(&mut world, 2, &amounts).await;
        world.chain.fund(&world.address, &[90 * ZEC]);
        let state = world.members[0].state().await;
        let live = state.payment(&first).unwrap().live.clone();
        world.chain.mine_to(live.expiry + 200);
        let secs = u64::from(world.chain.height() - START) * 25;
        world.chain.set(|node| node.later_secs = secs);
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        for payer in [0, 1] {
            let status = world.members[payer].status(first).await;
            assert_eq!(status, PaymentStatus::Expired);
            let (checked, replaces) = world.members[payer]
                .at(async |desk| desk.quote(vec![payee(3 * ZEC)]))
                .await
                .unwrap()
                .unwrap();
            assert!(replaces.contains(&first), "{crowd} {payer}");
            let shares = checked.coins.iter().any(|coin| live.coins.contains(coin));
            assert!(shares, "{crowd} {payer}");
        }
    }
}

#[tokio::test]
async fn unread_blocks_stop_no_cancel_decline_or_take_back() {
    let mut world = world(914, Some(policy()), &[30 * ZEC, 30 * ZEC, 30 * ZEC]).await;
    let waiting = world.members[0].pay(20 * ZEC).await.unwrap();
    world.members[1].approve(waiting).await.unwrap();
    let declined = world.members[0].pay(ZEC).await.unwrap();
    let mine = world.members[1].pay(2 * ZEC).await.unwrap();
    for member in &mut world.members {
        member.state().await;
    }
    world.chain.mine(40);
    world.chain.set(|node| node.fails_reads = true);
    world.members[2]
        .at(async |desk| desk.decline(&declined, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[1].cancel(mine).await.unwrap();
    world.members[2].cancel(waiting).await.unwrap();
    world.chain.set(|node| node.fails_reads = false);
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].status(waiting).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    assert_eq!(
        world.members[0].status(mine).await,
        PaymentStatus::TakenBack
    );
}

#[tokio::test]
async fn one_members_payments_that_ran_out_hold_up_nobody() {
    let mut world = world_on(912, testnet_terms(), &[20 * ZEC, 20 * ZEC, 20 * ZEC]).await;
    let amounts: Vec<u64> = (1..=12).map(|part| part * ZEC / 4).collect();
    let theirs = proposed_dishonestly(&mut world, 2, &amounts).await;
    let state = world.members[0].state().await;
    let expiry = |id: &TxId| state.payment(id).unwrap().live.expiry;
    let last = theirs.iter().map(expiry).max().unwrap();
    let free = world.members[0].balance().await.2;
    for blocks in [0, 1, 31, 300, 432, 700, 1000, 1500] {
        world.chain.mine_to(last + blocks);
        let secs = u64::from(world.chain.height() - START) * 25;
        world.chain.set(|node| node.later_secs = secs);
        for member in &mut world.members {
            member.now = NOW + secs;
        }
        for id in &theirs {
            assert_eq!(world.members[0].status(*id).await, PaymentStatus::Expired);
        }
        let (still_counts, quoted) = world.members[0]
            .at(async |desk| {
                let counted = desk.counted().unwrap();
                (counted, desk.quote(vec![payee(5 * ZEC)]))
            })
            .await
            .unwrap();
        let (checked, replaces) = quoted.unwrap();
        println!(
            "{blocks} after: counted {still_counts}, waits {}, {} coins, fee {}, replaces {}",
            checked.wait.is_some(),
            checked.coins.len(),
            checked.fee,
            replaces.len()
        );
        assert_eq!(world.members[0].balance().await.2, free);
        assert!(checked.wait.is_none());
    }
    let id = world.members[0].pay(5 * ZEC).await.unwrap();
    world.members[1].approve(id).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].status(id).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn a_deposit_from_the_first_days_is_found_by_every_phone_and_stays() {
    let mut world = world_on(900, testnet_terms(), &[]).await;
    let start = Chain::new(ZafeNetwork::Test, None).first_vault_height();
    world.chain.set(|node| node.height = start - 1);
    world.chain.fund(&world.address, &[50 * ZEC]);
    world.chain.set(|node| node.height = START);
    for member in &mut world.members {
        assert_eq!(member.balance().await.0, 50 * ZEC);
        member.now += 2 * DAY_SECS;
    }
    world.chain.set(|node| node.later_secs = 2 * DAY_SECS);
    world.chain.mine(2 * 24 * 144);
    for member in &mut world.members {
        assert_eq!(member.balance().await.0, 50 * ZEC);
        std::fs::remove_dir_all(member.files.path()).unwrap();
        assert_eq!(member.balance().await.0, 50 * ZEC);
    }
}
