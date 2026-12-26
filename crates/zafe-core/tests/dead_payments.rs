pub mod common;

use common::{
    chain::{chain_like, read, TestChain, NOW, ZEC},
    regtest_terms,
    relay_vault::{start_relay_with, vault_with},
};
use rand::{rngs::StdRng, SeedableRng};
use zafe_bonsai::{
    approve::approve,
    chain::Tip,
    check::{Intent, View},
    payment::{propose_payment, Coin, Payee, Timing},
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
    vault::{PayeeTerms, Purpose, VaultEvent},
    zrng::zrng,
};
use zafe_proto::Identity;
use zcash_address::{
    unified::{self, Encoding, Receiver},
    ToAddress, ZcashAddress,
};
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

fn same_payee_written_as_a_unified_address(payee: u8) -> String {
    let address = unified::Address::try_from_items(
        unified::Revision::R2,
        vec![unified::Uitem::Data(Receiver::P2pkh([payee; 20]))],
    );
    ZcashAddress::from_unified(NetworkType::Regtest, address.unwrap()).encode()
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

    async fn log_a_payment_with_a_coin_that_is_gone(&mut self, coin: Coin, amount: u64) -> TxId {
        let chain = self.at(async |desk| desk.chain().chain.clone()).await;
        let vault = self.material.descriptor.vault().unwrap();
        let tip = Tip {
            height: self.chain.height(),
            time_secs: self.now,
        };
        let payees = [Payee {
            address: address_of(SHOP),
            amount,
            memo: None,
        }];
        let timing = Timing {
            tip,
            window: WEEK,
            delay: None,
        };
        let made =
            propose_payment(&chain, &vault, &[], &[coin], &payees, &timing, &mut zrng()).unwrap();
        self.log(&VaultEvent::Payment {
            pczt: made.pczt.clone(),
            purpose: Purpose::Pay(terms_for(address_of(SHOP), amount)),
            replaces: Vec::new(),
            cancel: None,
            at: self.now,
        })
        .await;
        self.approve_with_a_coin_that_is_gone(made.id, &made.pczt, coin, &payees)
            .await;
        made.id
    }

    async fn approve_with_a_coin_that_is_gone(
        &mut self,
        id: TxId,
        pczt: &[u8],
        coin: Coin,
        payees: &[Payee],
    ) {
        let chain = self.at(async |desk| desk.chain().chain.clone()).await;
        let vault = self.material.descriptor.vault().unwrap();
        let tip = Tip {
            height: self.chain.height(),
            time_secs: self.now,
        };
        let seed = member_seed(&self.id);
        let coins = [coin];
        let view = View {
            chain: &chain,
            tip,
            wait_from: tip.height,
            known_to: KnownTo(tip.height),
            unread: None,
            now_secs: self.now,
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
            window: WEEK,
        };
        let approval = approve(&view, pczt, Intent::Pay(payees), &[], &seed).unwrap();
        let record = self
            .at(async |desk| desk.state().payment(&id).unwrap().record)
            .await;
        self.log(&VaultEvent::Approval {
            record,
            approval: approval.encode(),
            cancel: None,
            at: self.now,
        })
        .await;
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

async fn one_signers_dead_payments((k, n): (u16, u16), seed: u64) {
    let (needed, dishonest) = (usize::from(k), usize::from(n) - 1);
    let deposits = [30 * ZEC; 10];
    let (mut members, chain) = members_of((k, n), seed, None, &deposits).await;
    let at_first = members[dishonest]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await;
    assert_eq!(at_first.len(), deposits.len());
    for _ in &deposits {
        let id = members[0].pay(address_of(SOMEONE_ELSE), ZEC).await.unwrap();
        for member in &mut members[1..needed] {
            member.approve(id).await;
        }
        chain.mine(1);
        let status = members[0].status(id).await;
        assert!(matches!(status, PaymentStatus::Mined { .. }), "{status:?}");
    }
    let_blocks_pass(&chain, &mut members, 40);
    let before = members[0].quote(address_of(SHOP), ZEC).await.unwrap();
    for coin in at_first {
        let id = members[dishonest]
            .log_a_payment_with_a_coin_that_is_gone(coin, ZEC / 10)
            .await;
        let status = members[0].status(id).await;
        assert!(
            matches!(status, PaymentStatus::CoinsSpentElsewhere { .. }),
            "{status:?}"
        );
    }
    let to_someone_else = members[0].quote(address_of(SOMEONE_ELSE), ZEC).await;
    assert_eq!(to_someone_else.unwrap(), before);
    let (id, _) = members[0]
        .at(async |desk| {
            desk.pay_anyway(terms_for(address_of(SHOP), ZEC), &mut rng())
                .await
        })
        .await
        .unwrap();
    for member in &mut members[1..needed] {
        member
            .at(async |desk| desk.approve_anyway(&id, &mut rng()).await)
            .await
            .unwrap();
    }
    chain.mine(1);
    let paid = members[0].status(id).await;
    assert!(matches!(paid, PaymentStatus::Mined { .. }), "{paid:?}");
}

#[tokio::test]
async fn one_signers_dead_payments_never_stop_the_others_in_a_2_of_3() {
    one_signers_dead_payments((2, 3), 1311).await;
}

#[tokio::test]
async fn one_signers_dead_payments_never_stop_the_others_in_a_3_of_5() {
    one_signers_dead_payments((3, 5), 1312).await;
}

#[tokio::test]
async fn one_signers_dead_payments_never_stop_the_others_in_a_5_of_6() {
    one_signers_dead_payments((5, 6), 1313).await;
}

#[tokio::test]
async fn an_amount_two_signers_made_up_never_makes_the_others_wait() {
    let policy = PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    };
    let deposits = [30 * ZEC; 3];
    let (mut members, chain) = members_of((2, 3), 1314, Some(policy), &deposits).await;
    let at_first = members[1]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await;
    let id = members[0].pay(address_of(SOMEONE_ELSE), ZEC).await.unwrap();
    members[1].approve(id).await;
    chain.mine(1);
    let_blocks_pass(&chain, &mut members, 40);
    let left = members[0]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await;
    let mut spent = *at_first
        .iter()
        .find(|coin| !left.iter().any(|other| other.id == coin.id))
        .unwrap();
    spent.value = 300 * ZEC;
    let invented = 250 * ZEC;
    let id = members[1]
        .log_a_payment_with_a_coin_that_is_gone(spent, invented)
        .await;
    let pczt = members[2]
        .at(async |desk| desk.state().payment(&id).unwrap().pczt.clone())
        .await;
    let payees = [Payee {
        address: address_of(SHOP),
        amount: invented,
        memo: None,
    }];
    members[2]
        .approve_with_a_coin_that_is_gone(id, &pczt, spent, &payees)
        .await;
    let (checked, _) = members[0]
        .at(async |desk| desk.quote(terms_for(address_of(SOMEONE_ELSE), ZEC)))
        .await
        .unwrap();
    assert!(checked.wait.is_none());
}

async fn both_go_out(second_address: String, seed: u64) -> [bool; 2] {
    let policy = PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    };
    let (mut members, shown) = members_of((2, 3), seed, Some(policy), &[30 * ZEC, 30 * ZEC]).await;
    let real = chain_like(&shown);
    let first = members[0].pay(address_of(SHOP), 4 * ZEC).await.unwrap();
    members[1].approve(first).await;
    let mut kept: Vec<Vec<u8>> = Vec::new();
    shown.set(|node| kept.append(&mut node.mempool));
    let answer = members[0]
        .at(async |desk| desk.cancel(&first, &mut rng()).await)
        .await
        .unwrap();
    let Cancelled::Replaced(way_out) = answer else {
        panic!("{answer:?}");
    };
    members[1].approve(way_out).await;
    shown.set(|node| kept.append(&mut node.mempool));
    let handed_over = |kept: &[Vec<u8>], member: &Member, id: TxId| {
        let sent = kept.iter().find(|bytes| read(bytes).txid() == id).cloned();
        sent.unwrap_or_else(|| member.files.ready(&id).unwrap().unwrap().bytes)
    };
    let first_bytes = handed_over(&kept, &members[1], first);
    let cancel = handed_over(&kept, &members[1], way_out);
    shown.set(|node| node.mempool = vec![cancel]);
    shown.mine(1);
    let_blocks_pass(&shown, &mut members, 40);
    let status = members[0].status(first).await;
    assert!(
        matches!(status, PaymentStatus::CoinsSpentElsewhere { .. }),
        "{status:?}"
    );

    let again = members[0].pay(second_address, 4 * ZEC).await.unwrap();
    members[1].approve(again).await;
    shown.set(|node| kept.append(&mut node.mempool));
    let again_bytes = handed_over(&kept, &members[1], again);
    real.mine_to(shown.height());
    for bytes in [&first_bytes, &again_bytes] {
        let _ = real.clone().send(bytes).await;
        real.mine(1);
    }
    let node = real.0.lock().unwrap();
    [first, again].map(|id| {
        let mut mined = node.mined.iter();
        mined.any(|(_, bytes)| read(bytes).txid() == id)
    })
}

#[tokio::test]
async fn the_same_address_twice_is_paid_once() {
    assert_eq!(both_go_out(address_of(SHOP), 1302).await, [true, false]);
}

#[tokio::test]
async fn the_same_payee_in_another_spelling_is_paid_once() {
    let other = same_payee_written_as_a_unified_address(SHOP);
    assert_eq!(both_go_out(other, 1303).await, [true, false]);
}
