pub mod common;

use common::{
    chain::{chain_like, read, TestChain, NOW, ZEC},
    regtest_terms,
    relay_vault::{start_relay_with, vault_with},
};
use rand::{rngs::StdRng, SeedableRng};
use zafe_bonsai::TxId;
use zafe_core::{
    chain_access::{ChainError, ChainServer, VaultFiles},
    file_key::FileKey,
    log_cache::LogCache,
    member_keys::PolicyTerms,
    network::ZafeNetwork,
    node::{Terms, VaultMaterial},
    payments::{Cancelled, Desk, PayError, PaymentStatus},
    relay_client::RelayClient,
    second_server::{ask_a_second_server, Backing, Fact, ForASecondServer},
    vault::PayeeTerms,
};
use zafe_proto::Identity;
use zcash_address::{ToAddress, ZcashAddress};
use zcash_protocol::consensus::NetworkType;

struct Member {
    id: Identity,
    relay: RelayClient,
    material: VaultMaterial,
    files: VaultFiles,
    chain: TestChain,
    now: u64,
    _dir: tempfile::TempDir,
}

const SHOP: u8 = 7;
const SOMEONE_ELSE: u8 = 8;

fn address_of(payee: u8) -> String {
    ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [payee; 20]).encode()
}

fn rng() -> StdRng {
    StdRng::from_entropy()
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

    async fn pay(&mut self, amount: u64) -> TxId {
        self.try_to_pay(SHOP, amount).await.unwrap()
    }

    async fn try_to_pay(&mut self, payee: u8, amount: u64) -> Result<TxId, PayError> {
        let payee = PayeeTerms {
            address: address_of(payee),
            amount,
            memo: Vec::new(),
        };
        self.at(async |desk| desk.pay(vec![payee], &mut rng()).await)
            .await
            .map(|(id, _)| id)
    }

    async fn approve(&mut self, id: TxId) {
        self.at(async |desk| desk.approve(&id, &mut rng()).await)
            .await
            .unwrap();
    }

    async fn cancel(&mut self, id: TxId) -> Cancelled {
        self.at(async |desk| desk.cancel(&id, &mut rng()).await)
            .await
            .unwrap()
    }

    async fn status(&mut self, id: TxId) -> PaymentStatus {
        self.at(async |desk| desk.status(desk.state().payment(&id).unwrap()))
            .await
    }
}

async fn members_seeing(seed: u64, coins: &[u64]) -> (Vec<Member>, TestChain, String) {
    members_on(regtest_terms(), seed, coins).await
}

async fn members_on(
    mut terms: Terms,
    seed: u64,
    coins: &[u64],
) -> (Vec<Member>, TestChain, String) {
    terms.policy = Some(PolicyTerms {
        limit: 10 * ZEC,
        period_days: 7,
        delay_days: 1,
    });
    let relay = start_relay_with(zafe_relay::Relay::new()).await;
    let (ids, materials) = vault_with(&relay, 2, 3, seed, terms).await;
    let chain = TestChain::new();
    let address = materials[0].descriptor.vault().unwrap().address();
    chain.fund(&address, coins);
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
    (members, chain, address)
}

fn keep_back(shown: &TestChain, kept: &mut Vec<Vec<u8>>) {
    shown.set(|node| kept.append(&mut node.mempool));
}

fn handed_over(member: &Member, kept: &[Vec<u8>], id: TxId) -> Vec<u8> {
    let sent = kept.iter().find(|bytes| read(bytes).txid() == id).cloned();
    sent.unwrap_or_else(|| member.files.ready(&id).unwrap().unwrap().bytes)
}

fn let_blocks_pass(shown: &TestChain, members: &mut [Member], blocks: u32) {
    shown.mine(blocks);
    let secs = u64::from(blocks) * 25;
    shown.set(|node| node.later_secs += secs);
    for member in members {
        member.now += secs;
    }
}

fn show_as_mined(shown: &TestChain, bytes: &[u8]) {
    shown.set(|node| node.mempool = vec![bytes.to_vec()]);
    shown.mine(1);
}

fn deposit_on_both(shown: &TestChain, real: &TestChain, address: &str, amount: u64) {
    shown.fund(address, &[amount]);
    let (_, bytes) = shown.0.lock().unwrap().mined.last().unwrap().clone();
    real.set(|node| node.mempool.push(bytes));
    real.mine(1);
}

fn is_mined(chain: &TestChain, id: TxId) -> bool {
    let node = chain.0.lock().unwrap();
    node.mined.iter().any(|(_, bytes)| read(bytes).txid() == id)
}

#[derive(Clone, Copy, PartialEq)]
enum Server {
    Honest,
    HidesWhatItMined,
}

async fn offer(real: &TestChain, what: &str, bytes: &[u8]) {
    let answer = real.clone().send(bytes).await;
    println!("{what} at {}: {answer:?}", real.height());
    real.mine(1);
}

async fn pays_out_after_a_cancel(server: Server, amount: u64, seed: u64) -> Vec<bool> {
    let (mut members, shown, address) = members_seeing(seed, &[30 * ZEC, 30 * ZEC]).await;
    let real = chain_like(&shown);
    let mut kept = Vec::new();

    let first = members[0].pay(amount).await;
    members[1].approve(first).await;
    keep_back(&shown, &mut kept);
    let once_signed = handed_over(&members[1], &kept, first);
    let answer = members[0].cancel(first).await;
    println!("cancel: {answer:?}");
    keep_back(&shown, &mut kept);
    let cancel = match answer {
        Cancelled::Replaced(way_out) => {
            members[1].approve(way_out).await;
            keep_back(&shown, &mut kept);
            handed_over(&members[1], &kept, way_out)
        }
        _ => kept
            .iter()
            .find(|bytes| read(bytes).txid() != first)
            .expect("the cancel was handed to the server")
            .clone(),
    };
    if server == Server::Honest {
        offer(&real, "cancel", &cancel).await;
    }
    show_as_mined(&shown, &cancel);
    for decoy in [amount + ZEC, 60 * ZEC] {
        deposit_on_both(&shown, &real, &address, decoy);
    }
    let_blocks_pass(&shown, &mut members, 40);
    let status = members[0].status(first).await;
    println!("first payment is shown as {status:?}");
    assert!(matches!(status, PaymentStatus::CoinsSpentElsewhere { .. }));

    let again = members[0].pay(amount).await;
    members[1].approve(again).await;
    println!("second: {:?}", members[0].status(again).await);
    keep_back(&shown, &mut kept);
    let second = handed_over(&members[1], &kept, again);
    let goes_out = [&once_signed, &second]
        .map(|bytes| read(bytes).lock_time())
        .into_iter()
        .filter(|lock| *lock < u32::MAX)
        .max()
        .unwrap_or(0)
        .max(shown.height());
    real.mine_to(goes_out);
    offer(&real, "first payment", &once_signed).await;
    offer(&real, "second payment", &second).await;
    vec![is_mined(&real, first), is_mined(&real, again)]
}

#[tokio::test]
async fn with_an_honest_server_a_payment_made_again_goes_out_once() {
    let mined = pays_out_after_a_cancel(Server::Honest, 8 * ZEC, 1201).await;
    assert_eq!(mined, [false, true]);
}

#[tokio::test]
async fn a_server_that_shows_a_cancel_as_mined_cant_get_the_payee_paid_twice() {
    let mined = pays_out_after_a_cancel(Server::HidesWhatItMined, 8 * ZEC, 1202).await;
    assert_ne!(mined, [true, true], "16 ZEC left at once, the limit is 10");
}

async fn pays_again_after_it_ran_out(server: Server, seed: u64) -> Vec<bool> {
    let (mut members, shown, address) = members_seeing(seed, &[30 * ZEC]).await;
    let first = members[0].pay(8 * ZEC).await;
    members[1].approve(first).await;
    let mut kept = Vec::new();
    keep_back(&shown, &mut kept);
    let first_bytes = handed_over(&members[1], &kept, first);
    shown.fund(&address, &[50 * ZEC]);
    let real = chain_like(&shown);
    if server == Server::HidesWhatItMined {
        offer(&real, "first payment, hidden", &first_bytes).await;
    }
    let_blocks_pass(&shown, &mut members, 40_000);
    for member in &mut members {
        member
            .at(async |desk| desk.sync(&mut rng()).await)
            .await
            .unwrap();
    }
    shown.set(|node| node.mempool.clear());
    assert_eq!(members[0].status(first).await, PaymentStatus::Expired);
    let again = members[0].pay(8 * ZEC).await;
    members[1].approve(again).await;
    keep_back(&shown, &mut kept);
    let second = handed_over(&members[1], &kept, again);
    real.mine_to(shown.height());
    offer(&real, "first payment", &first_bytes).await;
    offer(&real, "second payment", &second).await;
    vec![is_mined(&real, first), is_mined(&real, again)]
}

#[tokio::test]
async fn with_an_honest_server_a_payment_that_ran_out_goes_out_once_when_made_again() {
    let mined = pays_again_after_it_ran_out(Server::Honest, 1203).await;
    assert_eq!(mined, [false, true]);
}

#[tokio::test]
async fn a_server_that_hides_a_mined_payment_cant_get_the_payee_paid_twice() {
    let mined = pays_again_after_it_ran_out(Server::HidesWhatItMined, 1204).await;
    assert_ne!(mined, [true, true]);
}

#[tokio::test]
async fn with_an_honest_server_a_waiting_payment_made_again_goes_out_once() {
    let mined = pays_out_after_a_cancel(Server::Honest, 20 * ZEC, 1205).await;
    assert_eq!(mined, [false, true]);
}

#[tokio::test]
async fn a_server_that_shows_one_members_cancel_as_mined_cant_get_the_payee_paid_twice() {
    let mined = pays_out_after_a_cancel(Server::HidesWhatItMined, 20 * ZEC, 1206).await;
    assert_ne!(mined, [true, true]);
}

struct Withheld {
    members: Vec<Member>,
    shown: TestChain,
    real: TestChain,
    address: String,
    first: TxId,
    first_bytes: Vec<u8>,
    cancel: Vec<u8>,
}

async fn a_cancel_only_this_server_shows(seed: u64, coins: &[u64], amount: u64) -> Withheld {
    a_withheld_cancel_on(regtest_terms(), seed, coins, amount).await
}

async fn a_withheld_cancel_on(terms: Terms, seed: u64, coins: &[u64], amount: u64) -> Withheld {
    let (mut members, shown, address) = members_on(terms, seed, coins).await;
    let real = chain_like(&shown);
    let mut kept = Vec::new();
    let first = members[0].pay(amount).await;
    members[1].approve(first).await;
    keep_back(&shown, &mut kept);
    let first_bytes = handed_over(&members[1], &kept, first);
    let answer = members[0].cancel(first).await;
    keep_back(&shown, &mut kept);
    let cancel = match answer {
        Cancelled::Replaced(way_out) => {
            members[1].approve(way_out).await;
            keep_back(&shown, &mut kept);
            handed_over(&members[1], &kept, way_out)
        }
        _ => {
            let is_cancel = |bytes: &&Vec<u8>| read(bytes).txid() != first;
            kept.iter().find(is_cancel).unwrap().clone()
        }
    };
    show_as_mined(&shown, &cancel);
    let_blocks_pass(&shown, &mut members, 40);
    Withheld {
        members,
        shown,
        real,
        address,
        first,
        first_bytes,
        cancel,
    }
}

impl Withheld {
    async fn approved(&mut self, id: TxId) -> Vec<u8> {
        self.members[1].approve(id).await;
        let mut kept = Vec::new();
        keep_back(&self.shown, &mut kept);
        handed_over(&self.members[1], &kept, id)
    }

    fn shows(&mut self, bytes: &[u8]) {
        show_as_mined(&self.shown, bytes);
        let_blocks_pass(&self.shown, &mut self.members, 40);
    }

    async fn all_sent_for_real(&self, sent: &[&Vec<u8>]) -> Vec<bool> {
        let last_lock = sent
            .iter()
            .map(|bytes| read(bytes).lock_time())
            .filter(|lock| *lock < u32::MAX)
            .max();
        let height = last_lock.unwrap_or(0).max(self.shown.height());
        self.real.mine_to(height);
        for bytes in sent {
            offer(&self.real, "sent for real", bytes).await;
        }
        let ids = sent.iter().map(|bytes| read(bytes).txid());
        ids.map(|id| is_mined(&self.real, id)).collect()
    }

    async fn after_expiry(&mut self) {
        let_blocks_pass(&self.shown, &mut self.members, 26_000);
        for member in &mut self.members {
            member
                .at(async |desk| desk.sync(&mut rng()).await)
                .await
                .unwrap();
        }
        self.shown.set(|node| node.mempool.clear());
    }
}

#[tokio::test]
async fn the_limit_holds_when_the_cancelled_payment_goes_out_after_all() {
    let mut vault = a_cancel_only_this_server_shows(1210, &[30 * ZEC, 30 * ZEC], 8 * ZEC).await;
    let other = vault.members[0]
        .try_to_pay(SOMEONE_ELSE, 5 * ZEC)
        .await
        .unwrap();
    let bytes = vault.approved(other).await;
    assert_eq!(read(&bytes).lock_time(), 0, "it needn't wait");
    let first = vault.first_bytes.clone();
    let sent = vault.all_sent_for_real(&[&first, &bytes]).await;
    assert_eq!(sent, [true, false]);
}

#[tokio::test]
async fn a_returned_coin_that_is_too_small_is_spent_along_with_others() {
    let mut vault = a_cancel_only_this_server_shows(1211, &[21 * ZEC, 40 * ZEC], 20 * ZEC).await;
    let again = vault.members[0].pay(35 * ZEC).await;
    let bytes = vault.approved(again).await;
    let inputs = read(&bytes).transparent_bundle().unwrap().pq_inputs().len();
    assert_eq!(inputs, 2);
    let first = vault.first_bytes.clone();
    let sent = vault.all_sent_for_real(&[&first, &bytes]).await;
    assert_eq!(sent, [true, false]);
}

#[tokio::test]
async fn change_from_the_returned_coin_does_as_well() {
    let mut vault = a_cancel_only_this_server_shows(1212, &[30 * ZEC], 8 * ZEC).await;
    let other = vault.members[0]
        .try_to_pay(SOMEONE_ELSE, ZEC)
        .await
        .unwrap();
    let other = vault.approved(other).await;
    vault.shows(&other);
    let address = vault.address.clone();
    deposit_on_both(&vault.shown, &vault.real, &address, 60 * ZEC);
    let again = vault.members[0].pay(8 * ZEC).await;
    let again = vault.approved(again).await;
    let first = vault.first_bytes.clone();
    let sent = vault.all_sent_for_real(&[&first, &other, &again]).await;
    assert_eq!(sent, [true, false, false]);
    let honest = chain_like(&vault.shown);
    offer(&honest, "again", &again).await;
    assert!(is_mined(&honest, read(&again).txid()));
}

async fn nothing_left_of_the_returned_coin(seed: u64) -> Withheld {
    nothing_left_on(regtest_terms(), seed).await
}

async fn nothing_left_on(terms: Terms, seed: u64) -> Withheld {
    let mut vault = a_withheld_cancel_on(terms, seed, &[30 * ZEC], 8 * ZEC).await;
    let returned = 30 * ZEC;
    let mut fee = 0;
    let everything = loop {
        fee += 1_000;
        let paid = vault.members[0].try_to_pay(SOMEONE_ELSE, returned - fee);
        match paid.await {
            Ok(id) => break id,
            Err(error) => assert!(fee < 100_000_000, "{error}"),
        }
    };
    let bytes = vault.approved(everything).await;
    let lock = read(&bytes).lock_time();
    if lock > vault.shown.height() {
        let blocks = lock - vault.shown.height();
        let_blocks_pass(&vault.shown, &mut vault.members, blocks);
    }
    vault.shows(&bytes);
    let address = vault.address.clone();
    vault.shown.fund(&address, &[50 * ZEC]);
    vault
}

#[tokio::test]
async fn with_nothing_left_of_the_returned_coin_only_that_payee_has_to_wait() {
    let mut vault = nothing_left_of_the_returned_coin(1213).await;
    let refused = vault.members[0].try_to_pay(SHOP, 8 * ZEC).await;
    let Err(PayError::MayPayTwice(found)) = refused else {
        panic!("{refused:?}");
    };
    assert_eq!((found.payment, found.others), (vault.first, 0));
    assert!(found.until > vault.shown.height());
    let other = vault.members[0]
        .try_to_pay(SOMEONE_ELSE, 9 * ZEC)
        .await
        .unwrap();
    vault.approved(other).await;
}

impl Withheld {
    async fn is_warned_about_the_first(&mut self) -> bool {
        match self.members[0].try_to_pay(SHOP, 8 * ZEC).await {
            Ok(_) => false,
            Err(PayError::MayPayTwice(found)) => found.payment == self.first,
            Err(error) => panic!("{error}"),
        }
    }
}

#[tokio::test]
async fn past_its_expiry_one_server_alone_doesnt_end_the_warning() {
    let mut vault = nothing_left_of_the_returned_coin(1240).await;
    vault.after_expiry().await;
    let refused = vault.members[0].try_to_pay(SHOP, 8 * ZEC).await;
    let Err(PayError::MayPayTwice(found)) = refused else {
        panic!("{refused:?}");
    };
    assert_eq!((found.payment, found.others), (vault.first, 0));
    assert!(found.until <= vault.shown.height());
    let second = chain_like(&vault.shown);
    for member in &mut vault.members {
        assert!(member.look_at(&second).await);
        assert!(member.wanted().await.is_empty());
    }
    let again = vault.members[0].pay(8 * ZEC).await;
    vault.approved(again).await;
}

#[tokio::test]
async fn a_second_server_that_is_behind_or_answered_too_early_ends_nothing() {
    let mut vault = nothing_left_of_the_returned_coin(1241).await;
    let knows_neither = TestChain::new();
    knows_neither.mine_to(vault.shown.height());
    assert!(vault.members[0].look_at(&knows_neither).await);
    vault.after_expiry().await;
    assert!(vault.is_warned_about_the_first().await);
    assert!(!vault.members[0].look_at(&knows_neither).await);
    assert!(vault.is_warned_about_the_first().await);
    knows_neither.mine_to(vault.shown.height());
    assert!(vault.members[0].look_at(&knows_neither).await);
    assert!(!vault.is_warned_about_the_first().await);
}

#[tokio::test]
async fn a_second_server_that_shows_the_hidden_payment_keeps_the_warning() {
    let mut vault = nothing_left_of_the_returned_coin(1242).await;
    let (second, payment) = (vault.real.clone(), vault.first_bytes.clone());
    offer(&second, "first payment", &payment).await;
    second.mine(1);
    vault.after_expiry().await;
    second.mine_to(vault.shown.height());
    assert!(vault.members[0].look_at(&second).await);
    assert!(vault.is_warned_about_the_first().await);
}

#[tokio::test]
async fn a_second_server_that_shows_the_cancel_lifts_that_wait() {
    let mut vault = nothing_left_of_the_returned_coin(1214).await;
    let refused = vault.members[0].try_to_pay(SHOP, 8 * ZEC).await;
    assert!(
        matches!(refused, Err(PayError::MayPayTwice(_))),
        "{refused:?}"
    );
    let second = chain_like(&vault.shown);
    for member in &mut vault.members {
        assert!(member.look_at(&second).await);
    }
    let again = vault.members[0].pay(8 * ZEC).await;
    vault.approved(again).await;
}

#[tokio::test]
async fn an_approver_asks_for_the_same_as_the_proposer() {
    let mut vault = nothing_left_of_the_returned_coin(1215).await;
    let second = chain_like(&vault.shown);
    assert!(vault.members[0].look_at(&second).await);
    let again = vault.members[0].pay(8 * ZEC).await;
    let refused = vault.members[1]
        .at(async |desk| desk.approve(&again, &mut rng()).await)
        .await;
    let Err(PayError::MayPayTwice(found)) = refused else {
        panic!("{refused:?}");
    };
    assert_eq!(found.payment, vault.first);
    let anyway = vault.members[1]
        .at(async |desk| desk.approve_anyway(&again, &mut rng()).await)
        .await;
    assert!(anyway.is_ok(), "{anyway:?}");
}

#[tokio::test]
async fn proposing_the_next_one_before_the_cancel_doesnt_get_around_it() {
    let (mut members, shown, _) = members_seeing(1216, &[30 * ZEC, 31 * ZEC, 32 * ZEC]).await;
    let first = members[0].pay(3 * ZEC).await;
    members[1].approve(first).await;
    shown.set(|node| node.mempool.clear());
    let also = members[0].pay(4 * ZEC).await;
    let elsewhere = members[0].try_to_pay(SOMEONE_ELSE, ZEC).await.unwrap();
    let answer = members[0].cancel(first).await;
    let Cancelled::Replaced(way_out) = answer else {
        panic!("{answer:?}");
    };
    members[1].approve(way_out).await;
    let cancel = handed_over(&members[1], &[], way_out);
    show_as_mined(&shown, &cancel);
    let_blocks_pass(&shown, &mut members, 40);
    let refused = members[1]
        .at(async |desk| desk.approve(&also, &mut rng()).await)
        .await;
    let Err(PayError::MayPayTwice(found)) = refused else {
        panic!("{refused:?}");
    };
    assert_eq!(found.payment, first);
    members[1].approve(elsewhere).await;
    let once_more = members[0].pay(4 * ZEC).await;
    members[1].approve(once_more).await;
}

#[tokio::test]
async fn a_server_that_jumps_ahead_doesnt_end_the_wait() {
    let testnet = Terms::new(&ZafeNetwork::Test);
    let mut vault = nothing_left_on(testnet, 1218).await;
    let refused = vault.members[0].try_to_pay(SHOP, 8 * ZEC).await;
    assert!(
        matches!(refused, Err(PayError::MayPayTwice(_))),
        "{refused:?}"
    );
    vault.shown.set(|node| node.height += 30_000);
    let refused = vault.members[0].try_to_pay(SHOP, 8 * ZEC).await;
    assert!(refused.is_err(), "{refused:?}");
}

#[tokio::test]
async fn a_second_server_that_shows_the_payment_itself_is_heard() {
    let mut vault = a_cancel_only_this_server_shows(1219, &[30 * ZEC, 30 * ZEC], 8 * ZEC).await;
    let (second, payment, first) = (vault.real.clone(), vault.first_bytes.clone(), vault.first);
    offer(&second, "first payment", &payment).await;
    second.mine(1);
    assert!(vault.members[1].look_at(&second).await);
    assert_eq!(
        vault.members[1].backing(first).await,
        Backing::SecondDiffers
    );
}

#[tokio::test]
async fn one_signers_own_payments_never_get_in_the_way_of_others() {
    let coins = [vec![30 * ZEC], vec![ZEC; 12]].concat();
    let (mut members, shown, address) = members_seeing(1217, &coins).await;
    for _ in 1..=12 {
        members[2].pay(ZEC / 2).await;
    }
    let everything = members[0].try_to_pay(SOMEONE_ELSE, 9 * ZEC).await.unwrap();
    members[1].approve(everything).await;
    let_blocks_pass(&shown, &mut members, 40);
    shown.fund(&address, &[20 * ZEC]);
    let paid = members[0].pay(ZEC).await;
    members[1].approve(paid).await;
    assert_eq!(members[0].status(paid).await, PaymentStatus::Approved);
}

impl Member {
    async fn wanted(&mut self) -> ForASecondServer {
        self.at(async |desk| desk.for_a_second_server().unwrap())
            .await
    }

    async fn look_at(&mut self, second: &TestChain) -> bool {
        let wanted = self.wanted().await;
        ask_a_second_server(&mut second.clone(), &self.files, &wanted)
            .await
            .unwrap()
    }

    async fn backing(&mut self, id: TxId) -> Backing {
        self.at(async |desk| desk.backing(desk.state(), desk.state().payment(&id).unwrap()))
            .await
    }

    async fn rests_on_one_server(&mut self, id: TxId) -> bool {
        self.backing(id).await == Backing::OneServer
    }
}

#[tokio::test]
async fn a_second_server_gets_the_cancel_the_first_one_kept_to_itself() {
    let mut vault = a_cancel_only_this_server_shows(1220, &[30 * ZEC, 30 * ZEC], 8 * ZEC).await;
    let (first, second) = (vault.first, vault.real.clone());
    second.mine_to(vault.shown.height());
    assert!(vault.members[1].rests_on_one_server(first).await);
    vault.members[1].look_at(&second).await;
    assert!(vault.members[1].rests_on_one_server(first).await);
    second.mine(1);
    assert!(is_mined(&second, read(&vault.cancel).txid()));
    let offered = second.offered();
    assert!(!vault.members[1].look_at(&second).await, "asked too soon");
    assert_eq!(second.offered(), offered);
    let_blocks_pass(&vault.shown, &mut vault.members, 3);
    assert!(vault.members[1].look_at(&second).await);
    assert!(vault.members[1].rests_on_one_server(first).await, "too new");
    let_blocks_pass(&vault.shown, &mut vault.members, 40);
    assert!(vault.members[1].look_at(&second).await);
    assert!(!vault.members[1].rests_on_one_server(first).await);
    assert_eq!(vault.members[1].wanted().await.to_send, []);
    let payment = vault.first_bytes.clone();
    offer(&second, "first payment", &payment).await;
    assert!(!is_mined(&second, first));
}

#[tokio::test]
async fn a_second_server_that_is_down_changes_nothing() {
    let mut vault = a_cancel_only_this_server_shows(1221, &[30 * ZEC, 30 * ZEC], 8 * ZEC).await;
    let second = vault.real.clone();
    second.set(|node| node.is_down = true);
    for member in &mut vault.members {
        assert!(!member.look_at(&second).await);
    }
    let first = vault.first;
    assert!(vault.members[0].rests_on_one_server(first).await);
    let again = vault.members[0].pay(8 * ZEC).await;
    vault.approved(again).await;
}

#[tokio::test]
async fn a_server_cant_confirm_itself() {
    let mut vault = a_cancel_only_this_server_shows(1222, &[30 * ZEC, 30 * ZEC], 8 * ZEC).await;
    let wanted = vault.members[0].wanted().await;
    let mut same = vault.shown.clone();
    let refused = ask_a_second_server(&mut same, &vault.members[0].files, &wanted).await;
    assert!(matches!(refused, Err(ChainError::SameServer)));

    let second = chain_like(&vault.shown);
    assert!(vault.members[0].look_at(&second).await);
    let first = vault.first;
    assert!(!vault.members[0].rests_on_one_server(first).await);
    vault.members[0].chain = second;
    assert!(vault.members[0].rests_on_one_server(first).await);
}

#[tokio::test]
async fn one_signature_that_ran_out_ties_up_its_coin_or_warns() {
    let (mut members, shown, address) = members_seeing(1243, &[30 * ZEC]).await;
    let first = members[0].pay(8 * ZEC).await;
    let_blocks_pass(&shown, &mut members, 40_000);
    shown.fund(&address, &[31 * ZEC]);
    let again = members[1].pay(8 * ZEC).await;
    let shares_a_coin = members[1]
        .at(async |desk| {
            let coins = |id| desk.state().payment(id).unwrap().live.coins.clone();
            let theirs = coins(&first);
            coins(&again).iter().any(|coin| theirs.contains(coin))
        })
        .await;
    assert!(shares_a_coin);
    members[2].approve(again).await;
    let paid_too = members[1].try_to_pay(SHOP, 8 * ZEC).await;
    assert!(
        matches!(paid_too, Err(PayError::MayPayTwice(found)) if found.payment == first),
        "{paid_too:?}"
    );
}

#[tokio::test]
async fn money_held_by_a_later_payment_only_warns_until_a_second_server_agrees() {
    let (mut members, shown, address) = members_seeing(1230, &[30 * ZEC]).await;
    let mut kept = Vec::new();
    let first = members[0].pay(8 * ZEC).await;
    members[1].approve(first).await;
    keep_back(&shown, &mut kept);
    let_blocks_pass(&shown, &mut members, 40_000);
    for member in &mut members {
        member
            .at(async |desk| desk.sync(&mut rng()).await)
            .await
            .unwrap();
    }
    shown.set(|node| node.mempool.clear());
    assert_eq!(members[0].status(first).await, PaymentStatus::Expired);
    let later = members[0].try_to_pay(SOMEONE_ELSE, ZEC).await.unwrap();
    members[1].approve(later).await;
    keep_back(&shown, &mut kept);
    shown.fund(&address, &[9 * ZEC]);
    let refused = members[0].try_to_pay(SHOP, 2 * ZEC).await;
    assert!(
        matches!(refused, Err(PayError::MayPayTwice(found)) if found.payment == first),
        "{refused:?}"
    );
    let second = chain_like(&shown);
    for member in &mut members[..2] {
        assert!(member.look_at(&second).await);
    }
    let again = members[0].pay(2 * ZEC).await;
    members[1].approve(again).await;
    assert_eq!(members[0].status(again).await, PaymentStatus::Approved);
}

#[tokio::test]
async fn a_sent_payment_the_second_server_lacks_is_doubted_once_it_is_deep() {
    let (mut members, shown, _) = members_seeing(1232, &[30 * ZEC]).await;
    let second = chain_like(&shown);
    let paid = members[0].pay(8 * ZEC).await;
    members[1].approve(paid).await;
    shown.mine(1);
    let_blocks_pass(&shown, &mut members, 5);
    second.mine_to(shown.height());
    assert!(members[0].look_at(&second).await);
    assert_eq!(members[0].backing(paid).await, Backing::OneServer);
    let_blocks_pass(&shown, &mut members, 40);
    second.mine_to(shown.height());
    members[0].look_at(&second).await;
    assert_eq!(members[0].backing(paid).await, Backing::SecondDiffers);
}

#[tokio::test]
async fn a_second_server_is_asked_a_few_things_at_a_time() {
    let (members, shown, _) = members_seeing(1233, &[30 * ZEC]).await;
    let second = chain_like(&shown);
    let mut wanted = ForASecondServer {
        first: "https://zec.rocks:443".into(),
        now_secs: NOW,
        surely_reached: shown.height(),
        to_send: Vec::new(),
        ran_out: Vec::new(),
        to_ask: (1..=20)
            .map(|number| Fact {
                mined: TxId::from_bytes([number; 32]),
                instead_of: Some(TxId::from_bytes([100 + number; 32])),
            })
            .collect(),
    };
    let mut questions = Vec::new();
    for secs_later in [0, 0, 24, 24 + 25] {
        wanted.now_secs = NOW + secs_later;
        let before = second.0.lock().unwrap().asked;
        ask_a_second_server(&mut second.clone(), &members[0].files, &wanted)
            .await
            .unwrap();
        questions.push(second.0.lock().unwrap().asked - before);
    }
    assert_eq!(questions, [32, 8, 0, 32]);
}
