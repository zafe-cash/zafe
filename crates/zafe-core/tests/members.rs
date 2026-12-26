pub mod common;

use common::{
    chain::{chain_like, TestChain, NOW, START, ZEC},
    regtest_terms,
    relay_vault::{spend_the_budget, start_counted_relay, start_relay_with, vault_with, Requests},
};
use rand::{rngs::StdRng, Rng, SeedableRng};
use zafe_bonsai::{
    check::Refusal,
    payment::{propose_transfer, Timing, MOST_MOVED_COINS},
    rules::{Delay, Period, Rules},
    vault::Vault,
    TxId,
};
use zafe_core::{
    backup::Contents,
    chain_access::VaultFiles,
    changes::{BlockerKind, BlockerState, ChangePreview, ChangeRequest, ChangeStatus},
    file_key::FileKey,
    history::{Direction, HistoryRow},
    join::{join_dir, join_ready, join_step, say_my_name, JoinInvite, JoinProgress},
    log_cache::LogCache,
    member_keys::{member_seed, PolicyTerms},
    network::ZafeNetwork,
    node::{self, append_event, load_state, NodeError, Terms, VaultMaterial},
    overview::{changes_of, ChangeView, Overview, PolicyChangeView},
    pairs::{crowd, Crowd, MOST_PAIRS, USUAL_PAIRS},
    payments::{Cancelled, Desk, PayError, PaymentStatus, ProposedAgain, SendResult},
    relay_client::RelayClient,
    sas::PAIR_WORDS,
    second_server::ask_a_second_server,
    state_dir,
    vault::{ChangeSigned, PayeeTerms, Purpose, VaultError, VaultEvent, VaultState},
    zrng::zrng,
};
use zafe_proto::{relay::MAX_ENTRY_BYTES, Identity};
use zcash_address::{ToAddress, ZcashAddress};
use zcash_protocol::consensus::NetworkType;

const DAY: u32 = 3456;

fn rng() -> StdRng {
    StdRng::from_entropy()
}

fn policy() -> PolicyTerms {
    PolicyTerms::from(Rules {
        limit: 10 * ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    })
}

fn payee(amount: u64) -> PayeeTerms {
    PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [7; 20]).encode(),
        amount,
        memo: Vec::new(),
    }
}

struct Member {
    id: Identity,
    relay: RelayClient,
    material: VaultMaterial,
    files: VaultFiles,
    chain: TestChain,
    dir: tempfile::TempDir,
    now: u64,
}

fn files_in(dir: &tempfile::TempDir, id: &Identity, material: &VaultMaterial) -> VaultFiles {
    let vault_id = material.descriptor.vault_id;
    let key = FileKey::derive(&id.public().sig_pk, &vault_id);
    VaultFiles::new(dir.path().join(hex::encode(vault_id)), key)
}

impl Member {
    fn new(relay: &RelayClient, id: Identity, material: VaultMaterial, chain: &TestChain) -> Self {
        let dir = tempfile::tempdir().unwrap();
        Self {
            relay: relay
                .clone()
                .with_log_cache(Some(LogCache::in_dir(dir.path().join("log")))),
            files: files_in(&dir, &id, &material),
            chain: chain.clone(),
            id,
            material,
            dir,
            now: NOW,
        }
    }

    fn pk(&self) -> [u8; 32] {
        self.id.public().sig_pk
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

    async fn sync(&mut self) -> Vec<SendResult> {
        self.at(async |desk| desk.sync(&mut rng()).await)
            .await
            .unwrap()
            .unwrap()
            .into_iter()
            .map(|tried| tried.result)
            .collect()
    }

    async fn state(&mut self) -> VaultState {
        self.at(async |desk| desk.state().clone()).await.unwrap()
    }

    async fn total(&mut self) -> u64 {
        self.at(async |desk| desk.balance())
            .await
            .unwrap()
            .unwrap()
            .total
    }

    async fn pay(&mut self, amount: u64) -> Result<TxId, PayError> {
        self.at(async |desk| desk.pay(vec![payee(amount)], &mut rng()).await)
            .await?
            .map(|(id, _)| id)
    }

    async fn approve(&mut self, id: TxId) -> Result<(), PayError> {
        self.at(async |desk| desk.approve(&id, &mut rng()).await)
            .await?
            .map(drop)
    }

    async fn payment(&mut self, id: TxId) -> PaymentStatus {
        self.at(async |desk| desk.status(desk.state().payment(&id).unwrap()))
            .await
            .unwrap()
    }

    async fn propose(
        &mut self,
        leaving: &[[u8; 32]],
        joining: u16,
        threshold: u16,
    ) -> Result<[u8; 32], PayError> {
        let request = ChangeRequest {
            leaving: leaving.to_vec(),
            joining,
            threshold,
        };
        self.at(async |desk| desk.propose_change(request, &mut rng()).await)
            .await?
    }

    async fn invite(&mut self, change: [u8; 32]) -> JoinInvite {
        let invite = self.at(async |desk| desk.invite(&change)).await.unwrap();
        JoinInvite::decode(&invite.unwrap().unwrap().encode()).unwrap()
    }

    async fn words_with(&mut self, change: [u8; 32], joiner: [u8; 32]) -> Option<String> {
        let candidates = self
            .at(async |desk| desk.candidates(&change).await)
            .await
            .unwrap()
            .unwrap();
        candidates
            .into_iter()
            .find(|candidate| candidate.identity.sig_pk == joiner)
            .and_then(|candidate| candidate.compared)
            .map(|compared| compared.words)
    }

    async fn confirm(
        &mut self,
        change: [u8; 32],
        joiner: [u8; 32],
        words: &str,
    ) -> Result<(), PayError> {
        self.at(async |desk| desk.confirm_words(&change, &joiner, words).await)
            .await?
    }

    async fn save_next(&mut self, change: [u8; 32]) -> Result<(), PayError> {
        self.material = self
            .at(async |desk| desk.next_material(&change).await)
            .await??;
        Ok(())
    }

    async fn ready(&mut self, change: [u8; 32]) -> Result<(), PayError> {
        self.save_next(change).await?;
        self.at(async |desk| desk.ready(&change, NOW, &mut rng()).await)
            .await?
    }

    async fn approve_change(&mut self, change: [u8; 32]) -> Result<(), PayError> {
        self.at(async |desk| desk.approve_change(&change, &mut rng()).await)
            .await?
            .map(drop)
    }

    async fn change(&mut self, change: [u8; 32]) -> ChangeStatus {
        self.at(async |desk| desk.change_status(desk.state().change(&change).unwrap()))
            .await
            .unwrap()
    }

    async fn follow(&mut self) -> Result<bool, PayError> {
        self.chain.mine(30);
        let next = self.at(async |desk| desk.follow().await).await??;
        Ok(match next {
            Some(material) => {
                self.files = files_in(&self.dir, &self.id, &material);
                self.material = material;
                true
            }
            None => false,
        })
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

struct Newcomer {
    id: Identity,
    relay: RelayClient,
    invite: JoinInvite,
    dir: tempfile::TempDir,
}

impl Newcomer {
    fn new(relay: &RelayClient, invite: &JoinInvite, seed: u64) -> Self {
        let dir = tempfile::tempdir().unwrap();
        Self {
            id: Identity::generate(&mut StdRng::seed_from_u64(seed)),
            relay: relay
                .clone()
                .with_log_cache(Some(LogCache::in_dir(dir.path().join("log")))),
            invite: invite.clone(),
            dir,
        }
    }

    fn pk(&self) -> [u8; 32] {
        self.id.public().sig_pk
    }

    fn key(&self) -> FileKey {
        FileKey::derive(&self.pk(), &self.invite.vault_id())
    }

    async fn step(&self, words: &str) -> Result<JoinProgress, NodeError> {
        join_step(
            &self.relay,
            &self.id,
            &self.invite,
            &join_dir(self.dir.path(), &self.invite),
            &self.key(),
            words,
            &mut rng(),
        )
        .await
    }

    async fn words_with(&self, peer: [u8; 32]) -> Option<String> {
        let words = match self.step("").await.unwrap() {
            JoinProgress::Waiting { words, .. } | JoinProgress::Formed { words, .. } => words,
        };
        words
            .into_iter()
            .find(|one| one.peer == peer)
            .and_then(|one| one.words)
    }

    async fn material(&self, words: &str) -> Option<VaultMaterial> {
        match self.step(words).await.unwrap() {
            JoinProgress::Formed { material, .. } => Some(*material),
            JoinProgress::Waiting { .. } => None,
        }
    }

    async fn ready(&self, material: &VaultMaterial) {
        join_ready(
            &self.relay,
            &self.id,
            &self.invite,
            material,
            &join_dir(self.dir.path(), &self.invite),
            NOW,
            &mut rng(),
        )
        .await
        .unwrap();
    }

    fn settle(self, material: VaultMaterial, chain: &TestChain) -> Member {
        let files = files_in(&self.dir, &self.id, &material);
        Member {
            relay: self.relay,
            files,
            chain: chain.clone(),
            id: self.id,
            material,
            dir: self.dir,
            now: NOW,
        }
    }
}

struct World {
    relay: RelayClient,
    chain: TestChain,
    members: Vec<Member>,
    address: String,
}

async fn world(size: (u16, u16), seed: u64, policy: Option<PolicyTerms>, coins: &[u64]) -> World {
    world_on(zafe_relay::Relay::new(), size, seed, policy, coins).await
}

async fn world_on(
    relay: zafe_relay::Relay,
    size: (u16, u16),
    seed: u64,
    policy: Option<PolicyTerms>,
    coins: &[u64],
) -> World {
    let mut terms = regtest_terms();
    terms.policy = policy;
    world_with(relay, size, seed, terms, coins).await
}

async fn world_with(
    relay: zafe_relay::Relay,
    size: (u16, u16),
    seed: u64,
    terms: Terms,
    coins: &[u64],
) -> World {
    let relay = start_relay_with(relay).await;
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
    if !coins.is_empty() {
        chain.fund(&address, coins);
    }
    let members = ids
        .into_iter()
        .zip(materials)
        .map(|(id, material)| Member::new(&relay, id, material, &chain))
        .collect();
    World {
        relay,
        chain,
        members,
        address,
    }
}

impl World {
    async fn compare(&mut self, change: [u8; 32], who: &[usize], joiner: &Newcomer) {
        for _ in 0..4 {
            joiner.step("").await.unwrap();
            for member in who {
                self.members[*member].sync().await;
            }
        }
        for member in who {
            let member = &mut self.members[*member];
            let words = member.words_with(change, joiner.pk()).await.unwrap();
            assert_eq!(joiner.words_with(member.pk()).await, Some(words.clone()));
            member.confirm(change, joiner.pk(), &words).await.unwrap();
        }
    }

    async fn admit(&mut self, proposer: usize, joiner: &Newcomer) -> VaultMaterial {
        joiner.step("").await.unwrap();
        self.members[proposer].sync().await;
        self.members[proposer].sync().await;
        let words = joiner
            .words_with(self.members[proposer].pk())
            .await
            .unwrap();
        let material = joiner.material(&words).await.unwrap();
        joiner.ready(&material).await;
        self.members[proposer].sync().await;
        material
    }

    async fn replace_the_third(&mut self, seed: u64) -> ([u8; 32], Newcomer, VaultMaterial) {
        self.replace_the_third_among(seed, &[0, 1], 2).await
    }

    async fn replace_the_third_among(
        &mut self,
        seed: u64,
        staying: &[usize],
        threshold: u16,
    ) -> ([u8; 32], Newcomer, VaultMaterial) {
        let leaver = self.members[2].pk();
        let change = self.members[0]
            .propose(&[leaver], 1, threshold)
            .await
            .unwrap();
        let invite = self.members[0].invite(change).await;
        let joiner = Newcomer::new(&self.relay, &invite, seed);
        self.compare(change, staying, &joiner).await;
        let material = self.admit(0, &joiner).await;
        for member in staying {
            self.members[*member].ready(change).await.unwrap();
        }
        (change, joiner, material)
    }
}

fn next_address(material: &VaultMaterial) -> String {
    material.descriptor.vault().unwrap().address()
}

#[tokio::test]
async fn names_the_members_gave_themselves_survive_a_change_of_members() {
    let mut world = world((2, 3), 1, None, &[30 * ZEC]).await;
    let said = |name: &str| VaultEvent::Name { name: name.into() };
    world.members[0].log(&said("Anna")).await.unwrap();
    let bruno = world.members[1].pk();
    world.members[1].log(&said("Bruno")).await.unwrap();
    world.members[0].log(&said("")).await.unwrap();
    let (change, ..) = world.replace_the_third(11).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    assert!(world.members[1].follow().await.unwrap());
    let names = world.members[1].state().await.names;
    assert_eq!(
        names,
        std::collections::BTreeMap::from([(bruno, "Bruno".to_owned())])
    );
}

#[tokio::test]
async fn a_member_is_replaced_and_the_money_follows() {
    let mut world = world((2, 3), 1, None, &[30 * ZEC, 20 * ZEC]).await;
    let (change, joiner, material) = world.replace_the_third(11).await;
    assert_eq!(world.members[1].change(change).await, ChangeStatus::Formed);
    world.members[0].approve_change(change).await.unwrap();
    assert_eq!(world.chain.offered(), 0);
    assert_eq!(world.members[2].change(change).await, ChangeStatus::Formed);
    world.members[1].approve_change(change).await.unwrap();
    assert_eq!(
        world.members[2].change(change).await,
        ChangeStatus::Approved { sends_at: None }
    );
    world.chain.mine(1);
    for member in &mut world.members {
        assert_eq!(
            member.change(change).await,
            ChangeStatus::Done {
                height: Some(START + 2)
            }
        );
        assert!(matches!(member.pay(ZEC).await, Err(PayError::Moved)));
    }
    let arrived = amounts(&mut world.members[0], change).await.0;
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[1].follow().await.unwrap());
    assert!(matches!(
        world.members[2].follow().await,
        Err(PayError::NotStaying)
    ));
    let mut dana = joiner.settle(material.clone(), &world.chain);
    let [first, second, ..] = &mut world.members[..] else {
        panic!("three members");
    };
    for member in [first, second, &mut dana] {
        let total = member.total().await;
        assert!(total > 49 * ZEC && total < 50 * ZEC, "{total}");
        assert_eq!(total, arrived);
        assert_eq!(member.material.descriptor, material.descriptor);
        assert_ne!(next_address(&member.material), world.address);
    }
    let overview = dana
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(overview.unapproved, []);
    let sent = |row: &&HistoryRow| row.direction == Direction::Sent;
    let moved: Vec<_> = overview.rows.iter().filter(sent).collect();
    assert!(!moved.is_empty());
    for row in moved {
        assert_eq!(row.amount_zat, 0);
        assert!(row.fee_zat.is_some_and(|fee| fee > 0), "{row:?}");
    }
    let payment = world.members[0].pay(3 * ZEC).await.unwrap();
    dana.approve(payment).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].payment(payment).await,
        PaymentStatus::Mined { .. }
    ));
    let removed = &world.members[2];
    let read = load_state(&removed.relay, &removed.id, &material).await;
    assert!(matches!(read, Err(NodeError::Relay(_))), "{read:?}");
    let before = world.members[0].material.before.as_ref().unwrap();
    assert_eq!(next_address(before), world.address);
    assert!(world.members[0].material.next.is_none());
}

fn stored(relay: &zafe_relay::Relay, label: zafe_proto::MailboxId) -> u64 {
    let usage = relay.usage(&label).unwrap();
    usage.log_bytes + usage.delivery_bytes
}

#[tokio::test]
async fn a_busy_first_month_stays_far_below_a_new_vaults_allowance() {
    let allowance = zafe_relay::quota::Quotas::hosted().young_bytes.unwrap();
    let server = zafe_relay::Relay::new();
    let coins = [10 * ZEC; 4];
    let mut world = world_on(server.clone(), (2, 3), 40, None, &coins).await;
    let label = world.members[0].material.label();
    let setup = stored(&server, label);
    let mut payments = Vec::new();
    for amount in 1..=3 {
        let before = stored(&server, label);
        let id = world.members[0].pay(amount * 4 * ZEC).await.unwrap();
        for member in &mut world.members {
            let _ = member.approve(id).await;
        }
        payments.push(stored(&server, label) - before);
        world.chain.mine(1);
        world.chain.fund(&world.address, &[11 * ZEC]);
    }
    let before = stored(&server, label);
    let (change, _, material) = world.replace_the_third(41).await;
    for member in [0, 1] {
        world.members[member].approve_change(change).await.unwrap();
    }
    let change = stored(&server, label) - before + stored(&server, material.label());
    let largest = payments.iter().max().unwrap();
    println!("setup {setup}, payments {payments:?}, change {change}, allowance {allowance}");
    assert!(setup + 60 * largest + 2 * change < allowance);

    let server = zafe_relay::Relay::new();
    let mut world = world_on(server.clone(), (2, 10), 42, None, &[30 * ZEC]).await;
    let label = world.members[0].material.label();
    let largest_setup = stored(&server, label);
    let (change, _, material) = world.replace_the_third(43).await;
    for member in [0, 1] {
        world.members[member].approve_change(change).await.unwrap();
    }
    let with_a_change = stored(&server, label) + stored(&server, material.label());
    println!("largest setup {largest_setup}, with a change {with_a_change}");
    assert!(with_a_change < allowance / 4);
}

#[tokio::test]
async fn nobody_approves_before_words_keys_and_backups_are_in_place() {
    let mut world = world((2, 3), 2, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    assert!(matches!(
        world.members[1].approve_change(change).await,
        Err(PayError::NotFormed)
    ));
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 12);
    for _ in 0..4 {
        joiner.step("").await.unwrap();
        world.members[0].sync().await;
        world.members[1].sync().await;
    }
    assert!(matches!(
        world.members[0]
            .confirm(change, joiner.pk(), "one two three four")
            .await,
        Err(PayError::WordsDiffer)
    ));
    assert_eq!(
        world.members[0].change(change).await,
        ChangeStatus::Gathering
    );
    let words = world.members[0]
        .words_with(change, joiner.pk())
        .await
        .unwrap();
    world.members[0]
        .confirm(change, joiner.pk(), &words)
        .await
        .unwrap();
    assert!(matches!(
        joiner.step("one two three four").await,
        Err(NodeError::WordsDiffer)
    ));
    world.members[0].sync().await;
    world.members[0].sync().await;
    assert_eq!(world.members[1].change(change).await, ChangeStatus::Formed);
    assert!(matches!(
        world.members[0].approve_change(change).await,
        Err(PayError::NotReady {
            ready: 0,
            needed: 2
        })
    ));
    let material = joiner.material(&words).await.unwrap();
    joiner.ready(&material).await;
    world.members[0].sync().await;
    assert!(matches!(
        world.members[0].approve_change(change).await,
        Err(PayError::NotReady {
            ready: 1,
            needed: 2
        })
    ));
    world.members[1].ready(change).await.unwrap();
    assert!(matches!(
        world.members[0].approve_change(change).await,
        Err(PayError::SaveFirst)
    ));
    world.members[0].ready(change).await.unwrap();
    assert!(matches!(
        world.members[1].approve_change(change).await,
        Err(PayError::WordsNotConfirmed(pk)) if pk == joiner.pk()
    ));
    assert!(matches!(
        world.members[2].approve_change(change).await,
        Err(PayError::WordsNotConfirmed(_))
    ));
    world.members[0].approve_change(change).await.unwrap();
    world.compare(change, &[2], &joiner).await;
    world.members[2].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].change(change).await,
        ChangeStatus::Done { .. }
    ));
    assert_eq!(world.chain.offered(), 1);
}

#[tokio::test]
async fn a_member_is_removed_and_k_changes_without_an_invite() {
    let mut world = world((2, 3), 3, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    assert!(matches!(
        world.members[0].propose(&[leaver], 0, 3).await,
        Err(PayError::Node(NodeError::Invalid(VaultError::BadChange(
            ..
        ))))
    ));
    let own = world.members[0].pk();
    assert!(world.members[0].propose(&[own], 0, 2).await.is_err());
    assert!(world.members[0].propose(&[], 0, 2).await.is_err());
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    for member in [0, 1] {
        world.members[member].ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[1].follow().await.unwrap());
    let state = world.members[1].state().await;
    assert_eq!(
        (state.descriptor.threshold, state.descriptor.members.len()),
        (2, 2)
    );
    assert_eq!(state.descriptor.set, 1);
    assert!(world.members[0].total().await > 29 * ZEC);
    let raised = world.members[0].propose(&[], 0, 2).await;
    assert!(raised.is_err());
}

#[tokio::test]
async fn with_a_policy_the_move_waits_and_no_one_member_stops_it() {
    let mut world = world((2, 3), 4, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (change, joiner, material) = world.replace_the_third(13).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = world.members[2].change(change).await
    else {
        panic!("the move should wait");
    };
    assert_eq!(sends_at, START + 1 + 2 * DAY);
    assert_eq!(world.chain.offered(), 0);
    let state = world.members[2].state().await;
    let moved = state.changes[0].moves[0].payments[0];
    let record = state.changes[0].moves[0].records[0];
    let removed = &mut world.members[2];
    for event in [
        VaultEvent::TakeBack { record, at: NOW },
        VaultEvent::Decline {
            payment: *moved.as_ref(),
            at: NOW,
        },
        VaultEvent::Cancel {
            record,
            signature: None,
            at: NOW,
        },
        VaultEvent::ChangeTakeBack { change, at: NOW },
    ] {
        assert!(matches!(
            removed.log(&event).await,
            Err(NodeError::Invalid(_))
        ));
    }
    assert!(matches!(
        removed
            .at(async |desk| desk.cancel(&moved, &mut rng()).await)
            .await
            .unwrap(),
        Err(PayError::PartOfAChange)
    ));
    let proposer = &mut world.members[0];
    assert!(proposer
        .at(async |desk| desk.take_back_change(&change, &mut rng()).await)
        .await
        .unwrap()
        .is_err());
    assert!(matches!(
        world.members[1].pay(ZEC).await,
        Err(PayError::MembersChanging)
    ));
    assert!(matches!(
        world.members[1]
            .at(async |desk| desk.change_policy(None, &mut rng()).await)
            .await
            .unwrap(),
        Err(PayError::MembersChanging)
    ));
    let kept = world.members[1].files.ready(&moved).unwrap().unwrap();
    world.chain.mine_to(sends_at - 1);
    let early = {
        use zafe_core::chain_access::ChainServer;
        world.chain.clone().send(&kept.bytes).await
    };
    assert!(early.is_err());
    world.chain.mine(1);
    assert_eq!(
        world.members[2].sync().await,
        [SendResult::Accepted, SendResult::Accepted]
    );
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    let mut dana = joiner.settle(material, &world.chain);
    assert!(dana.total().await > 49 * ZEC);
    let rules = dana.at(async |desk| desk.rules()).await.unwrap();
    assert_eq!(rules.map(PolicyTerms::from), Some(policy()));
}

#[tokio::test]
async fn calling_a_change_off_takes_k_members() {
    let mut world = world((2, 3), 5, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (change, _joiner, _) = world.replace_the_third(14).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let call_off = world.members[2]
        .at(async |desk| desk.call_off_change(&change, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Approved { .. }
    ));
    assert_eq!(
        world.members[0].payment(call_off).await,
        PaymentStatus::Open
    );
    world.members[1].approve(call_off).await.unwrap();
    world.chain.mine(40);
    assert_eq!(world.members[0].change(change).await, ChangeStatus::Lapsed);
    assert!(view_of(&mut world.members[0], change).await.was_called_off);
    assert!(!world.members[0].follow().await.unwrap());
    let payment = world.members[0].pay(ZEC).await.unwrap();
    world.members[2].approve(payment).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].payment(payment).await,
        PaymentStatus::Mined { .. }
    ));
    assert!(world.members[0].total().await > 48 * ZEC);
}

#[tokio::test]
async fn a_rival_change_and_a_hoarding_payment_stop_nobody() {
    let mut world = world((3, 4), 6, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (unwanted, accomplice) = (world.members[3].pk(), world.members[2].pk());
    let hoard = world.members[3].pay(45 * ZEC).await.unwrap();
    world.members[2].approve(hoard).await.unwrap();
    let first = world.members[0].pk();
    let rival = world.members[3].propose(&[first], 0, 3).await.unwrap();
    world.members[3].sync().await;
    world.members[3].ready(rival).await.unwrap();
    world.members[2].ready(rival).await.unwrap();
    world.members[1].ready(rival).await.unwrap();
    world.members[3].approve_change(rival).await.unwrap();
    world.members[2].approve_change(rival).await.unwrap();
    assert_eq!(world.members[0].change(rival).await, ChangeStatus::Formed);

    let change = world.members[0]
        .propose(&[unwanted, accomplice], 0, 2)
        .await
        .unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    assert_eq!(world.members[0].change(change).await, ChangeStatus::Formed);
    let state = world.members[0].state().await;
    let moves = &state.change(&change).unwrap().moves[0];
    assert!(moves.replaces.contains(&hoard));
    assert_eq!(moves.replaces.len(), 3);
    world.members[2].approve_change(change).await.unwrap();
    assert!(matches!(
        world.members[3].change(change).await,
        ChangeStatus::Approved { .. }
    ));
    assert!(matches!(
        world.members[2].approve_change(rival).await,
        Err(PayError::MembersChanging)
    ));
}

#[tokio::test]
async fn once_a_change_is_approved_no_other_is() {
    let mut world = world((2, 3), 7, Some(policy()), &[30 * ZEC]).await;
    let (first, last) = (world.members[0].pk(), world.members[2].pk());
    let change = world.members[0].propose(&[last], 0, 2).await.unwrap();
    let other = world.members[2].propose(&[first], 0, 2).await.unwrap();
    for member in &mut world.members {
        member.sync().await;
    }
    world.members[1].ready(other).await.unwrap();
    world.members[2].ready(other).await.unwrap();
    world.members[2].approve_change(other).await.unwrap();
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    assert!(matches!(
        world.members[1].approve_change(other).await,
        Err(PayError::MembersChanging)
    ));
    let states = [
        world.members[0].state().await.changes,
        world.members[1].state().await.changes,
        world.members[2].state().await.changes,
    ];
    assert_eq!(states[0], states[1]);
    assert_eq!(states[0], states[2]);
    assert_eq!(
        states[0]
            .iter()
            .map(|one| one.terms.set)
            .collect::<Vec<_>>(),
        [1, 2]
    );
}

#[tokio::test]
async fn a_dishonest_proposer_cant_swap_the_new_member_for_a_puppet() {
    let mut world = world((2, 3), 8, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let dana = Newcomer::new(&world.relay, &invite, 15);
    let puppet = Newcomer::new(&world.relay, &invite, 16);
    for _ in 0..4 {
        dana.step("").await.unwrap();
        puppet.step("").await.unwrap();
        world.members[0].sync().await;
        world.members[1].sync().await;
    }
    let honest_words = world.members[1]
        .words_with(change, dana.pk())
        .await
        .unwrap();
    world.members[1]
        .confirm(change, dana.pk(), &honest_words)
        .await
        .unwrap();
    let with_the_puppet = world.members[0]
        .words_with(change, puppet.pk())
        .await
        .unwrap();
    world.members[0]
        .confirm(change, puppet.pk(), &with_the_puppet)
        .await
        .unwrap();
    let material = world.admit(0, &puppet).await;
    assert!(material.descriptor.member(&puppet.pk()).is_some());
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    assert!(matches!(
        world.members[1].approve_change(change).await,
        Err(PayError::WordsNotConfirmed(pk)) if pk == puppet.pk()
    ));
    assert_eq!(world.chain.offered(), 0);
}

async fn sign_dishonestly(member: &mut Member, change: [u8; 32], to: &Vault) -> VaultEvent {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let vault = member.material.descriptor.vault().unwrap();
    let coins = member
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let chain = zafe_bonsai::chain::Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let tip = zafe_bonsai::chain::Tip {
        height: member.chain.height(),
        time_secs: NOW,
    };
    let timing = Timing {
        tip,
        window: 7 * DAY,
        delay: None,
    };
    let proposal = propose_transfer(&chain, &vault, to, &coins, &timing, &mut zrng()).unwrap();
    let seed = member_seed(&member.id);
    let book = zafe_bonsai::rules::RuleBook::new([1; 32], None);
    let view = zafe_bonsai::check::View {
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
        rules: &book,
        left: &[],
        live: &[],
        ended: &[],
        window: 7 * DAY,
    };
    let approval = zafe_bonsai::approve::approve(
        &view,
        &proposal.pczt,
        zafe_bonsai::check::Intent::Pay(&[zafe_bonsai::payment::Payee {
            address: to.address(),
            amount: 0,
            memo: None,
        }]),
        &[],
        &seed,
    );
    let payments = match approval {
        Ok(approval) => vec![approval.encode()],
        Err(_) => vec![vec![0; 32 + 40 + 7812]],
    };
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[proposal.id],
    )
    .unwrap();
    VaultEvent::ChangeMove {
        change,
        pczts: vec![proposal.pczt],
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments,
        },
        at: NOW,
    }
}

#[tokio::test]
async fn a_move_to_any_other_address_is_no_move() {
    let mut world = world((2, 3), 9, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    let seeds = [91, 92].map(|number| zafe_bonsai::keys::MemberSeed::new([number; 64]));
    let keys = seeds
        .iter()
        .map(|seed| seed.member_key(NetworkType::Regtest, 1).unwrap())
        .collect();
    let theirs = Vault::new(NetworkType::Regtest, 1, 2, keys).unwrap();
    let event = sign_dishonestly(&mut world.members[0], change, &theirs).await;
    assert!(matches!(
        world.members[0].log(&event).await,
        Err(NodeError::Invalid(_))
    ));
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[1].state().await;
    let logged = state.change(&change).unwrap();
    assert_eq!(logged.moves.len(), 1);
    assert_eq!(logged.moves[0].author, world.members[1].pk());
    assert_eq!(world.chain.offered(), 0);
}

#[tokio::test]
async fn a_stayer_who_was_away_follows_from_the_old_log() {
    let mut world = world((2, 3), 10, None, &[30 * ZEC]).await;
    let change = world.members[0].propose(&[], 0, 3).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    assert!(matches!(
        world.members[0].approve_change(change).await,
        Err(PayError::NotReady {
            ready: 2,
            needed: 3
        })
    ));
    let lowered = world.members[0].propose(&[], 1, 2).await.unwrap();
    let invite = world.members[0].invite(lowered).await;
    let joiner = Newcomer::new(&world.relay, &invite, 17);
    world.compare(lowered, &[0, 1], &joiner).await;
    let material = world.admit(0, &joiner).await;
    world.members[0].ready(lowered).await.unwrap();
    world.members[1].ready(lowered).await.unwrap();
    world.members[0].approve_change(lowered).await.unwrap();
    world.members[1].approve_change(lowered).await.unwrap();
    world.chain.mine(1);

    let away = &mut world.members[2];
    let contents = Contents {
        identity_seeds: away.id.seeds().to_bytes(),
        material: away.material.to_bytes().unwrap(),
        invite: String::new(),
        created_at: NOW,
        names: Default::default(),
        log: Vec::new(),
    };
    let restored = contents.validate().unwrap();
    assert!(restored.next.is_none());
    assert!(away.follow().await.unwrap());
    assert_eq!(away.material.descriptor, material.descriptor);
    assert_eq!(away.material.descriptor.members.len(), 4);
    let after = Contents {
        material: away.material.to_bytes().unwrap(),
        ..contents
    };
    assert_eq!(after.validate().unwrap().before, away.material.before);
    assert!(world.members[0].follow().await.unwrap());
    let away = &mut world.members[2];
    let payment = away.pay(ZEC).await.unwrap();
    let mut dana = joiner.settle(material, &world.chain);
    dana.approve(payment).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(payment).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn an_empty_vault_changes_members_by_signature_alone() {
    let mut world = world((2, 3), 20, Some(policy()), &[]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    assert_eq!(world.members[1].change(change).await, ChangeStatus::Formed);
    world.members[1].approve_change(change).await.unwrap();
    assert_eq!(
        world.members[2].change(change).await,
        ChangeStatus::Done { height: None }
    );
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[1].follow().await.unwrap());
    world.chain.fund(&world.address, &[5 * ZEC]);
    world
        .chain
        .fund(&next_address(&world.members[0].material), &[ZEC]);
    let late = world.members[0]
        .at(async |desk| desk.late_coins())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        (late[0].amount, late[0].holders, late[0].required),
        (5 * ZEC, 2, 2)
    );
    let moved = world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let state = world.members[1].state().await;
    assert_eq!(
        state.payment(&moved[0]).unwrap().purpose,
        Purpose::FromOld { set: 0 }
    );
    world.members[1]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.chain.mine(1);
    let total = world.members[1].total().await;
    assert!(total > 5 * ZEC && total < 6 * ZEC, "{total}");
    let none = world.members[1]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(none, Err(PayError::NoLateCoins)));
}

#[tokio::test]
async fn a_leaver_approves_and_late_coins_need_the_old_k() {
    let mut world = world((2, 2), 21, None, &[30 * ZEC]).await;
    let leaver = world.members[1].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 18);
    world.compare(change, &[0, 1], &joiner).await;
    let material = world.admit(0, &joiner).await;
    world.members[0].ready(change).await.unwrap();
    assert!(matches!(
        world.members[1].ready(change).await,
        Err(PayError::NotStaying)
    ));
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].sync().await;
    world.chain.fund(&world.address, &[4 * ZEC]);
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    let mut dana = joiner.settle(material, &world.chain);
    let total = dana.total().await;
    assert!(total > 29 * ZEC && total < 30 * ZEC, "{total}");
    let late = world.members[0]
        .at(async |desk| desk.late_coins())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        (late[0].amount, late[0].holders, late[0].required),
        (4 * ZEC, 1, 2)
    );
    let refused = world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(refused, Err(PayError::TooFewOldKeys)));
}

#[tokio::test]
async fn a_new_member_who_never_finishes_holds_up_only_that_change() {
    let mut world = world((2, 3), 22, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 19);
    world.compare(change, &[0, 1], &joiner).await;
    world.members[0].sync().await;
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    assert!(matches!(
        world.members[1].approve_change(change).await,
        Err(PayError::NotReady {
            ready: 2,
            needed: 2
        })
    ));
    let payment = world.members[1].pay(ZEC).await.unwrap();
    world.members[2].approve(payment).await.unwrap();
    world.members[0]
        .at(async |desk| desk.take_back_change(&change, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        world.members[1].change(change).await,
        ChangeStatus::TakenBack
    );
    assert!(matches!(
        world.members[1].approve_change(change).await,
        Err(PayError::ChangeTakenBack)
    ));
    let again = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    let state = world.members[1].state().await;
    assert_eq!(state.change(&again).unwrap().terms.set, 2);
    let reaches = state
        .keys_ahead
        .reaches(&member_seed(&world.members[0].id).fingerprint(), 0);
    assert_eq!(reaches, 21);
}

#[tokio::test]
async fn a_policy_change_in_between_means_proposing_again() {
    let mut world = world((2, 3), 23, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    let stricter = Rules {
        limit: ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    };
    let tightened = world.members[1]
        .at(async |desk| desk.change_policy(Some(stricter), &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[2]
        .at(async |desk| desk.approve_policy_change(&tightened, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert!(matches!(
        world.members[0].approve_change(change).await,
        Err(PayError::PolicyChanged)
    ));
    let looser = Rules {
        limit: 20 * ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    };
    let loosened = world.members[1]
        .at(async |desk| desk.change_policy(Some(looser), &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[2]
        .at(async |desk| desk.approve_policy_change(&loosened, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert!(matches!(
        world.members[0].propose(&[leaver], 0, 2).await,
        Err(PayError::PolicyChangePending)
    ));
    assert!(matches!(
        world.members[0].approve_change(change).await,
        Err(PayError::PolicyChangePending)
    ));
}

#[tokio::test]
async fn coins_that_can_be_spent_first_stay_out_and_too_many_coins_still_move() {
    let coins: Vec<u64> = (1..=MOST_MOVED_COINS as u64 + 12)
        .map(|n| n * ZEC / 10)
        .collect();
    let mut world = world((2, 3), 24, Some(policy()), &coins).await;
    let waiting = world.members[2].pay(30 * ZEC).await.unwrap();
    world.members[1].approve(waiting).await.unwrap();
    let held = world.members[0]
        .state()
        .await
        .payment(&waiting)
        .unwrap()
        .live
        .coins
        .clone();
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let moves = &state.change(&change).unwrap().moves[0];
    let moved: Vec<_> = moves
        .payments
        .iter()
        .flat_map(|id| state.payment(id).unwrap().live.coins.clone())
        .collect();
    assert_eq!(moved.len(), MOST_MOVED_COINS);
    assert!(!held.is_empty() && held.len() < 12);
    assert!(held.iter().all(|coin| !moved.contains(coin)));
    assert!(moves.replaces.is_empty());
    let entry = VaultEvent::ChangeMove {
        change,
        pczts: moves
            .payments
            .iter()
            .map(|id| state.payment(id).unwrap().pczt.clone())
            .collect(),
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: vec![0; 7812],
            payments: Vec::new(),
        },
        at: NOW,
    };
    let unsigned = entry.to_bytes().unwrap().len();
    assert!(
        unsigned + moved.len() * 7900 < MAX_ENTRY_BYTES,
        "{unsigned}"
    );
    world.members[1].approve_change(change).await.unwrap();
    assert!(matches!(
        world.members[2].change(change).await,
        ChangeStatus::Approved { .. }
    ));
}

#[tokio::test]
async fn the_member_being_removed_cant_keep_coins_out_with_payments_of_their_own() {
    let mut world = world((2, 3), 25, Some(policy()), &[30 * ZEC, 20 * ZEC, 5 * ZEC]).await;
    let waiting = world.members[2].pay(28 * ZEC).await.unwrap();
    let taken_back = world.members[2].pay(15 * ZEC).await.unwrap();
    world.members[2]
        .at(async |desk| desk.cancel(&taken_back, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[0].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(taken_back).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    let state = world.members[0].state().await;
    let theirs = state.payment(&waiting).unwrap().live.coins.clone();
    assert!(!theirs.is_empty());
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let moved: Vec<_> = state.change(&change).unwrap().moves[0]
        .payments
        .iter()
        .flat_map(|id| state.payment(id).unwrap().live.coins.clone())
        .collect();
    assert_eq!(amounts(&mut world.members[0], change).await.1, 0);
    assert!(theirs.iter().all(|coin| moved.contains(coin)));
    let again = world.members[2].pay(28 * ZEC).await;
    assert!(matches!(again, Err(PayError::MembersChanging)));
}

#[tokio::test]
async fn an_invented_spend_never_finishes_a_change_of_signers() {
    let mut world = world((2, 3), 981, None, &[20 * ZEC, 9 * ZEC]).await;
    let (change, _, _) = world.replace_the_third(982).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let open = world.members[1].change(change).await;
    assert!(matches!(open, ChangeStatus::Approved { .. }), "{open:?}");
    let coins: Vec<_> = {
        let state = world.members[0].state().await;
        let moves = &state.change(&change).unwrap().moves[0];
        let payments = moves.payments.iter();
        payments
            .map(|id| state.payment(id).unwrap().live.coins.clone())
            .collect::<Vec<_>>()
            .concat()
    };
    let stranger = payee(1).address;
    world.chain.set(|node| {
        node.mempool = coins
            .iter()
            .map(|coin| common::chain::spend_signed_by_strangers(*coin, &[(&stranger, ZEC)]))
            .collect();
    });
    world.chain.mine(100);
    assert_eq!(world.members[1].change(change).await, open);
    let unproven = world.members[1]
        .at(async |desk| desk.chain().history.unproven.len())
        .await
        .unwrap();
    assert_eq!(unproven, coins.len());
}

async fn finish_dishonestly(world: &mut World, who: usize, id: TxId) -> bool {
    use zafe_core::chain_access::ChainServer;
    let member = &mut world.members[who];
    let logged = member.state().await.payment(&id).unwrap().clone();
    let coins = member
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let chain = zafe_bonsai::chain::Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let vault = member.material.descriptor.vault().unwrap();
    let seed = member_seed(&member.id);
    let book = zafe_bonsai::rules::RuleBook::new([1; 32], None);
    let view = zafe_bonsai::check::View {
        chain: &chain,
        tip: zafe_bonsai::chain::Tip {
            height: member.chain.height(),
            time_secs: NOW,
        },
        wait_from: member.chain.height(),
        known_to: zafe_bonsai::spending::KnownTo(member.chain.height()),
        unread: None,
        now_secs: NOW,
        vault: &vault,
        current: &vault,
        past: &[],
        me: vault.own_key(&seed).unwrap(),
        coins: &coins,
        received: &coins,
        nullifiers: &[],
        rules: &book,
        left: &[],
        live: &[],
        ended: &[],
        window: 7 * DAY,
    };
    let Purpose::Pay(payees) = &logged.purpose else {
        panic!("a payment");
    };
    let payees: Vec<_> = payees
        .iter()
        .map(|payee| zafe_bonsai::payment::Payee {
            address: payee.address.clone(),
            amount: payee.amount,
            memo: None,
        })
        .collect();
    let theirs = zafe_bonsai::approve::approve(
        &view,
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&payees),
        &[],
        &seed,
    )
    .unwrap();
    let mut approvals = logged.approvals.clone();
    approvals.push(theirs);
    let pczt = zafe_bonsai::Pczt::parse(&logged.pczt).unwrap();
    let finished = zafe_bonsai::approve::finish(&pczt, &vault, &approvals, None, &mut zrng());
    match finished {
        Ok(finished) => world.chain.clone().send(&finished.bytes).await.is_ok(),
        Err(_) => false,
    }
}

#[tokio::test]
async fn dishonest_members_holding_one_honest_approval_break_only_that_part_of_the_move() {
    let coins = [ZEC; 24];
    let mut world = world((3, 5), 26, None, &coins).await;
    let alone = world.members[3].pay(ZEC / 2).await.unwrap();
    assert!(!finish_dishonestly(&mut world, 4, alone).await);
    let signed_once = world.members[3].pay(ZEC / 4).await.unwrap();
    world.members[0].approve(signed_once).await.unwrap();
    let leaving = [world.members[3].pk(), world.members[4].pk()];
    let change = world.members[0].propose(&leaving, 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in [0, 1, 2] {
        world.members[member].ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let moves = state.change(&change).unwrap().moves[0].clone();
    assert!(moves.payments.len() >= 2, "{}", moves.payments.len());
    assert!(moves.replaces.contains(&signed_once));
    assert!(finish_dishonestly(&mut world, 4, signed_once).await);
    world.members[2].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { .. }
    ));
    for member in [0, 1, 2] {
        assert!(world.members[member].follow().await.unwrap());
    }
    let arrived = world.members[0].total().await;
    assert!(arrived > 4 * ZEC && arrived < 23 * ZEC, "{arrived}");
    let late = world.members[0]
        .at(async |desk| desk.late_coins())
        .await
        .unwrap()
        .unwrap();
    assert_eq!((late[0].holders, late[0].required), (3, 3));
    for member in [0, 1, 2] {
        world.members[member]
            .at(async |desk| desk.move_late_coins(&mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    world.chain.mine(1);
    let total = world.members[1].total().await;
    assert!(total > 23 * ZEC + ZEC / 2 && total < 24 * ZEC, "{total}");
}

async fn move_of_the_smallest_coins(
    member: &mut Member,
    change: [u8; 32],
    take: usize,
) -> VaultEvent {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let vault = member.material.descriptor.vault().unwrap();
    let mut coins = member
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    coins.sort_by_key(|coin| coin.value);
    coins.truncate(take);
    let chain = zafe_bonsai::chain::Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let tip = zafe_bonsai::chain::Tip {
        height: member.chain.height(),
        time_secs: NOW,
    };
    let timing = Timing {
        tip,
        window: DAY,
        delay: None,
    };
    let to = formed.next.vault();
    let proposal = propose_transfer(&chain, &vault, to, &coins, &timing, &mut zrng()).unwrap();
    let seed = member_seed(&member.id);
    let book = zafe_bonsai::rules::RuleBook::new([1; 32], None);
    let view = zafe_bonsai::check::View {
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
        rules: &book,
        left: &[],
        live: &[],
        ended: &[],
        window: DAY,
    };
    let pczts = vec![proposal.pczt];
    let approvals =
        zafe_bonsai::approve::approve_move(&view, &pczts, &formed.next, &[], tip.height, &seed)
            .unwrap();
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[proposal.id],
    )
    .unwrap();
    VaultEvent::ChangeMove {
        change,
        pczts,
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    }
}

#[tokio::test]
async fn a_mined_transaction_logged_as_a_move_switches_nobody() {
    let mut world = world((2, 3), 30, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let waiting = world.members[2].pay(28 * ZEC).await.unwrap();
    world.members[0].approve(waiting).await.unwrap();
    world.members[1]
        .at(async |desk| desk.cancel(&waiting, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.chain.mine(1);
    let cancel = world.members[2]
        .state()
        .await
        .payment(&waiting)
        .unwrap()
        .cancel
        .clone()
        .unwrap();
    assert!(world.chain.offered() > 0);
    let first = world.members[0].pk();
    let change = world.members[2].propose(&[first], 0, 2).await.unwrap();
    let liar = &mut world.members[2];
    let state = liar.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let vault = liar.material.descriptor.vault().unwrap();
    let seed = member_seed(&liar.id);
    let own = vault.own_key(&seed).unwrap().public_key;
    let signed = cancel
        .signatures
        .iter()
        .find(|signature| signature.member == own)
        .unwrap();
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[cancel.id],
    )
    .unwrap();
    let event = VaultEvent::ChangeMove {
        change,
        pczts: vec![cancel.pczt.clone()],
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: vec![signed.encode()],
        },
        at: NOW,
    };
    assert!(matches!(liar.log(&event).await, Err(NodeError::Invalid(_))));
    let half = move_of_the_smallest_coins(liar, change, 1).await;
    liar.log(&half).await.unwrap();
    world.chain.mine(40);
    let honest = &mut world.members[1];
    assert_eq!(honest.change(change).await, ChangeStatus::Formed);
    assert!(!honest.follow().await.unwrap());
    assert!(honest.pay(ZEC).await.is_ok());
}

#[tokio::test]
async fn the_new_mailbox_exists_before_its_key_is_in_the_log() {
    let mut world = world((2, 3), 31, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    assert_eq!(world.members[1].change(change).await, ChangeStatus::Formed);
}

#[tokio::test]
async fn an_empty_move_isnt_signed_once_coins_arrived() {
    let mut world = world((2, 3), 32, None, &[]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].sync().await;
    world.chain.fund(&world.address, &[5 * ZEC]);
    world.members[1].approve_change(change).await.unwrap();
    assert_eq!(world.members[2].change(change).await, ChangeStatus::Formed);
    world.members[0].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[0].total().await > 4 * ZEC);
}

#[tokio::test]
async fn a_move_without_a_policy_is_open_for_a_day_and_restoring_midway_works() {
    let mut world = world((2, 3), 33, None, &[30 * ZEC]).await;
    let open = world.members[2].pay(ZEC).await.unwrap();
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let moved = state.change(&change).unwrap().moves[0].payments[0];
    assert_eq!(state.payment(&moved).unwrap().live.expiry, START + 1 + DAY);

    let lost = &world.members[1];
    let (relay, chain) = (world.relay.clone(), world.chain.clone());
    let id = Identity::from_seeds(lost.id.seeds().clone().clone());
    let mut before = lost.material.clone();
    before.next = None;
    world.members[1] = Member::new(&relay, id, before, &chain);
    assert!(matches!(
        world.members[1].approve_change(change).await,
        Err(PayError::SaveFirst)
    ));
    world.members[1].ready(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[1].follow().await.unwrap());
    let gone = world.members[2]
        .at(async |desk| desk.cancel(&open, &mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(gone, Err(PayError::Moved)));
}

#[tokio::test]
async fn a_move_names_only_payments_whose_coins_it_spends() {
    let mut world = world((2, 3), 34, None, &[30 * ZEC, 20 * ZEC]).await;
    let payment = world.members[1].pay(25 * ZEC).await.unwrap();
    let leaver = world.members[1].pk();
    let change = world.members[2].propose(&[leaver], 0, 2).await.unwrap();
    let event = move_of_the_smallest_coins(&mut world.members[2], change, 1).await;
    let VaultEvent::ChangeMove {
        pczts, approval, ..
    } = event
    else {
        panic!("a move");
    };
    let naming_a_stranger = VaultEvent::ChangeMove {
        change,
        pczts,
        replaces: vec![*payment.as_ref()],
        approval,
        at: NOW,
    };
    assert!(matches!(
        world.members[2].log(&naming_a_stranger).await,
        Err(NodeError::Invalid(_))
    ));
}

const SMALL: u64 = 237_480_000;
const VAULT_TOTAL: u64 = 142 * ZEC + 37_480_000;

async fn amounts(member: &mut Member, change: [u8; 32]) -> (u64, u64, bool) {
    let views = member
        .at(async |desk| zafe_core::overview::changes_of(desk).await)
        .await
        .unwrap()
        .unwrap();
    let view = views.into_iter().find(|view| view.id == change).unwrap();
    (view.moving, view.left_behind, view.late_coins_can_follow)
}

async fn late(member: &mut Member) -> Vec<(u64, usize, u8)> {
    member
        .at(async |desk| desk.late_coins())
        .await
        .unwrap()
        .unwrap()
        .into_iter()
        .map(|late| (late.amount, late.holders, late.required))
        .collect()
}

#[tokio::test]
async fn a_fully_approved_waiting_payment_keeps_its_coin_and_its_change_follows_later() {
    let mut world = world((2, 3), 40, Some(policy()), &[100 * ZEC, 40 * ZEC, SMALL]).await;
    assert_eq!(world.members[0].total().await, VAULT_TOTAL);
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    let PaymentStatus::Waiting { sends_at: pays_at } = world.members[2].payment(payment).await
    else {
        panic!("the payment waits");
    };
    world.chain.mine(1);
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    assert_eq!(
        amounts(&mut world.members[1], change).await,
        (VAULT_TOTAL - 100 * ZEC, 100 * ZEC, true)
    );
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    assert_eq!(
        amounts(&mut world.members[2], change).await,
        (VAULT_TOTAL - 100 * ZEC, 100 * ZEC, true)
    );
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[2].change(change).await
    else {
        panic!("the move waits");
    };
    assert!(pays_at < moves_at);
    world.chain.mine_to(pays_at);
    assert_eq!(world.members[2].sync().await, [SendResult::Accepted]);
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(payment).await,
        PaymentStatus::Mined { .. }
    ));
    world.chain.mine_to(moves_at);
    assert_eq!(
        world.members[1].sync().await,
        [SendResult::Accepted, SendResult::Accepted]
    );
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[1].follow().await.unwrap());
    let arrived = world.members[0].total().await;
    let moved = VAULT_TOTAL - 100 * ZEC;
    assert!(arrived < moved && arrived > moved - ZEC / 100, "{arrived}");
    let waiting = late(&mut world.members[0]).await;
    let [(change_left, 2, 2)] = waiting[..] else {
        panic!("{waiting:?}");
    };
    assert!(change_left < 20 * ZEC && change_left > 20 * ZEC - ZEC / 100);
    for member in [0, 1] {
        world.members[member]
            .at(async |desk| desk.move_late_coins(&mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    world.chain.mine(1);
    let total = world.members[1].total().await;
    assert!(total < moved + 20 * ZEC && total > moved + 20 * ZEC - ZEC / 50);
}

#[tokio::test]
async fn a_waiting_payment_short_of_approvals_loses_its_coin_to_the_move() {
    let mut world = world((2, 3), 41, Some(policy()), &[100 * ZEC, 40 * ZEC, SMALL]).await;
    let payment = world.members[2].pay(80 * ZEC).await.unwrap();
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    assert_eq!(
        amounts(&mut world.members[1], change).await,
        (VAULT_TOTAL, 0, true)
    );
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();

    world.members[1].approve(payment).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let moves = &state.change(&change).unwrap().moves;
    assert_eq!(moves.len(), 2);
    assert_eq!(moves[1].author, world.members[1].pk());
    let kept = state.payment(&payment).unwrap().live.coins.clone();
    let second: Vec<_> = moves[1]
        .payments
        .iter()
        .flat_map(|id| state.payment(id).unwrap().live.coins.clone())
        .collect();
    assert!(kept.iter().all(|coin| !second.contains(coin)));
    assert_eq!(
        amounts(&mut world.members[0], change).await,
        (VAULT_TOTAL - 100 * ZEC, 100 * ZEC, true)
    );
}

#[tokio::test]
async fn with_too_few_old_members_left_nothing_at_the_old_address_can_follow() {
    let mut world = world((3, 4), 42, Some(policy()), &[100 * ZEC, 40 * ZEC, SMALL]).await;
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    world.members[0].sync().await;
    assert_eq!(
        amounts(&mut world.members[1], change).await,
        (VAULT_TOTAL, 0, false)
    );
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    for member in [0, 1, 2] {
        world.members[member].approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[3].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[3].sync().await;
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    world.chain.fund(&world.address, &[3 * ZEC]);
    assert_eq!(late(&mut world.members[0]).await, [(3 * ZEC, 2, 3)]);
    let refused = world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(refused, Err(PayError::TooFewOldKeys)));
}

async fn cancel_signatures(member: &mut Member, id: TxId) -> usize {
    let state = member.state().await;
    let payment = state.payment(&id).unwrap();
    payment.cancel.as_ref().unwrap().signatures.len()
}

async fn first_move(member: &mut Member, change: [u8; 32]) -> (Vec<TxId>, usize, usize) {
    let state = member.state().await;
    let moves = state.change(&change).unwrap().moves[0].clone();
    let coins = moves
        .payments
        .iter()
        .map(|id| state.payment(id).unwrap().live.coins.len())
        .sum();
    (moves.replaces, coins, moves.approvers.len())
}

#[tokio::test]
async fn a_cancel_others_signed_for_keeps_its_coin_out_of_the_move_and_still_finishes() {
    let mut world = world((3, 4), 50, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let payment = world.members[3].pay(25 * ZEC).await.unwrap();
    world.members[2].approve(payment).await.unwrap();
    world.members[1]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(cancel_signatures(&mut world.members[0], payment).await, 3);
    let leaving = [world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in [0, 1, 2] {
        world.members[member].ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    let (replaces, coins, _) = first_move(&mut world.members[0], change).await;
    assert_eq!((replaces.len(), coins), (0, 1));
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(payment).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

async fn ask_to_cancel(member: &mut Member, id: TxId) {
    let record = member.state().await.payment(&id).unwrap().record;
    let event = VaultEvent::Cancel {
        record,
        signature: None,
        at: NOW,
    };
    member.log(&event).await.unwrap();
}

#[tokio::test]
async fn a_cancel_is_backed_whatever_a_move_says_about_the_payment() {
    let mut world = world((3, 4), 51, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let payment = world.members[3].pay(25 * ZEC).await.unwrap();
    world.members[2].approve(payment).await.unwrap();
    let other = world.members[3].pay(15 * ZEC).await.unwrap();
    world.members[2].approve(other).await.unwrap();
    let leaving = [world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in [0, 1, 2] {
        world.members[member].ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    let (replaces, coins, _) = first_move(&mut world.members[0], change).await;
    assert_eq!((replaces.len(), coins), (2, 2));

    ask_to_cancel(&mut world.members[3], payment).await;
    assert_eq!(cancel_signatures(&mut world.members[1], payment).await, 2);
    world.members[1].sync().await;
    assert_eq!(cancel_signatures(&mut world.members[1], payment).await, 3);

    assert_eq!(amounts(&mut world.members[1], change).await.0, 20 * ZEC);
    world.members[1].approve_change(change).await.unwrap();
    world.members[2].approve_change(change).await.unwrap();
    assert!(matches!(
        world.members[0].approve_change(change).await,
        Err(PayError::AlreadyApproved)
    ));
    let state = world.members[0].state().await;
    let sets = &state.change(&change).unwrap().moves;
    assert_eq!((sets.len(), sets[0].approvers.len()), (1, 3));
    ask_to_cancel(&mut world.members[3], other).await;
    world.members[1].sync().await;
    assert_eq!(cancel_signatures(&mut world.members[1], other).await, 3);
}

#[tokio::test]
async fn a_move_takes_the_coins_of_a_declined_payment_and_of_one_proposed_again() {
    let mut world = world((2, 3), 52, None, &[30 * ZEC, 20 * ZEC, 10 * ZEC]).await;
    let declined = world.members[2].pay(25 * ZEC).await.unwrap();
    for member in [0, 1] {
        world.members[member]
            .at(async |desk| desk.decline(&declined, &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    assert_eq!(
        world.members[0].payment(declined).await,
        PaymentStatus::Declined
    );
    let first = world.members[2].pay(15 * ZEC).await.unwrap();
    world.members[2]
        .at(async |desk| desk.cancel(&first, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let again = world.members[2].pay(15 * ZEC).await.unwrap();
    let state = world.members[0].state().await;
    assert!(state.payment(&again).unwrap().replaces.contains(&first));

    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    let (replaces, coins, _) = first_move(&mut world.members[0], change).await;
    assert_eq!(coins, 3);
    assert!(replaces.contains(&declined) && replaces.contains(&first));
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    for id in [declined, first, again] {
        assert!(matches!(
            world.members[1].payment(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
    let overview = world.members[1]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let view = overview.payment(&again).unwrap();
    assert_eq!(
        view.spender,
        Some(zafe_core::overview::Spender::MemberChange(change))
    );
}

#[tokio::test]
async fn strangers_filling_the_room_dont_keep_the_real_member_out() {
    let mut world = world((2, 3), 53, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let strangers: Vec<Newcomer> = (0..20)
        .map(|number| Newcomer::new(&world.relay, &invite, 600 + number))
        .collect();
    for stranger in &strangers {
        stranger.step("").await.unwrap();
    }
    let joiner = Newcomer::new(&world.relay, &invite, 700);
    world.compare(change, &[0, 1], &joiner).await;
    let room = async |world: &World| {
        let members = world.relay.members(&world.members[0].id, invite.room).await;
        members.unwrap().members.len()
    };
    assert_eq!(room(&world).await, 23);
    let gone = strangers[0].pk();
    world.members[0]
        .at(async |desk| desk.dismiss(&change, &gone).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(room(&world).await, 22);
    let not_theirs = world.members[1]
        .at(async |desk| desk.dismiss(&change, &strangers[1].pk()).await)
        .await
        .unwrap();
    assert!(not_theirs.is_err());
    let material = world.admit(0, &joiner).await;
    assert!(material.descriptor.member(&joiner.pk()).is_some());
    world.members[0].sync().await;
    assert_eq!(room(&world).await, 3);
    assert!(world
        .relay
        .renew_invite(&world.members[0].id, invite.room)
        .await
        .unwrap());
}

#[tokio::test]
async fn a_reorganisation_after_the_switch_is_answered_from_the_old_vaults_files() {
    let mut world = world((2, 3), 60, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let mined_at = world.chain.height() + 1;
    world.chain.mine(1);
    world.members[0].sync().await;
    let old = world.members[0].material.clone();
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[0].total().await > 29 * ZEC);

    world.chain.reorganise_from(mined_at);
    assert_eq!(world.members[0].total().await, 0);
    let member = &mut world.members[0];
    let mut before = old.clone();
    before.next = None;
    let old_files = files_in(&member.dir, &member.id, &before);
    let sent_before = world.chain.offered();
    let resent = member
        .at(async |desk| desk.resend_earlier(&old_files).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(resent.len(), 1);
    assert_eq!(resent[0].result, SendResult::Accepted);
    assert_eq!(world.chain.offered(), sent_before + 1);
    world.chain.mine(1);
    assert!(world.members[0].total().await > 29 * ZEC);
    world.chain.mine(3456 + 2);
    let member = &mut world.members[0];
    let quiet = member
        .at(async |desk| desk.resend_earlier(&old_files).await)
        .await
        .unwrap()
        .unwrap();
    assert!(quiet.is_empty());
    assert!(old_files.all_ready().unwrap().is_empty());
}

#[tokio::test]
async fn a_wrong_log_key_for_a_staying_member_is_sent_again_by_another() {
    let mut world = world((2, 3), 61, None, &[30 * ZEC]).await;
    let (proposer, unlucky) = (world.members[0].pk(), world.members[2].pk());
    zafe_core::changes::faults::seal_a_wrong_key(proposer, unlucky);
    let change = world.members[0].propose(&[], 0, 3).await.unwrap();
    assert!(matches!(
        world.members[2].ready(change).await,
        Err(PayError::WrongLogKey)
    ));
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    assert!(matches!(
        world.members[2].ready(change).await,
        Err(PayError::WrongLogKey)
    ));
    world.members[1].sync().await;
    let state = world.members[2].state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    assert_eq!(formed.sent_again.len(), 1);
    assert_eq!(
        (formed.sent_again[0].from, formed.sent_again[0].to),
        (world.members[1].pk(), unlucky)
    );
    world.members[2].ready(change).await.unwrap();
    let from_a_leaver = VaultEvent::ChangeKey {
        change,
        keys: vec![(proposer, vec![1, 2, 3])],
    };
    let other = world.members[0].propose(&[unlucky], 0, 2).await.unwrap();
    let to_a_leaver = VaultEvent::ChangeKey {
        change: other,
        keys: vec![(unlucky, vec![1, 2, 3])],
    };
    assert!(world.members[2].log(&from_a_leaver).await.is_ok());
    assert!(matches!(
        world.members[1].log(&to_a_leaver).await,
        Err(NodeError::Invalid(_))
    ));
    world.members[2].ready(change).await.unwrap();
}

#[tokio::test]
async fn a_wrong_log_key_for_a_new_member_is_sent_again_by_another() {
    let mut world = world((2, 3), 62, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 710);
    zafe_core::changes::faults::seal_a_wrong_key(world.members[0].pk(), joiner.pk());
    world.compare(change, &[0, 1], &joiner).await;
    world.members[0].sync().await;
    world.members[0].sync().await;
    let words = joiner.words_with(world.members[0].pk()).await.unwrap();
    assert!(joiner.material(&words).await.is_none());
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[1].sync().await;
    let material = joiner.material(&words).await.unwrap();
    joiner.ready(&material).await;
    world.members[0].sync().await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    let mut dana = joiner.settle(material, &world.chain);
    assert!(dana.total().await > 29 * ZEC);
}

#[tokio::test]
async fn changes_taken_back_make_room_for_new_ones() {
    let relay = zafe_relay::Relay::new().with_quotas(zafe_relay::quota::Quotas {
        mailboxes_per_key: Some(3),
        ..zafe_relay::quota::Quotas::none()
    });
    let mut world = world_on(relay, (2, 3), 983, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let proposer = &mut world.members[1];
    let kept = proposer.propose(&[leaver], 1, 2).await.unwrap();
    for _ in 0..2 {
        let change = proposer.propose(&[leaver], 1, 2).await.unwrap();
        proposer
            .at(async |desk| desk.take_back_change(&change, &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    proposer.propose(&[leaver], 1, 2).await.unwrap();
    let kept = proposer.invite(kept).await;
    let joiner = Identity::generate(&mut StdRng::seed_from_u64(984));
    let joined = world.relay.join(&joiner, kept.room, kept.join_token).await;
    assert!(joined.is_ok());
}

#[tokio::test]
async fn the_proposers_app_renews_the_invite_before_it_runs_out() {
    use std::sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    };
    let ahead = Arc::new(AtomicU64::new(0));
    let clock = {
        let ahead = ahead.clone();
        Arc::new(move || {
            let now = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_secs();
            now + ahead.load(Ordering::SeqCst)
        })
    };
    let relay = zafe_relay::Relay::with_clock(clock);
    let mut world = world_on(relay, (2, 3), 63, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let kept = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let left = world.members[1].propose(&[leaver], 1, 2).await.unwrap();
    let kept = world.members[0].invite(kept).await;
    let left = world.members[1].invite(left).await;
    let hours = |count: u64| count * 3600;
    world.members[0]
        .at(async |desk| {
            ahead.store(hours(71), Ordering::SeqCst);
            desk.keep_rooms().await;
        })
        .await
        .unwrap();
    ahead.store(hours(73), Ordering::SeqCst);
    let late = Identity::generate(&mut StdRng::seed_from_u64(720));
    assert!(world
        .relay
        .join(&late, kept.room, kept.join_token)
        .await
        .is_ok());
    assert!(world
        .relay
        .join(&late, left.room, left.join_token)
        .await
        .is_err());
}

#[tokio::test]
async fn getting_ready_for_a_second_change_costs_no_seat_in_the_first() {
    let mut world = world((2, 3), 64, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let first = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    let second = world.members[1].propose(&[], 0, 3).await.unwrap();
    world.members[0].ready(first).await.unwrap();
    world.members[1].ready(first).await.unwrap();
    world.members[1].ready(second).await.unwrap();
    let saved = world.members[1].material.next.clone().unwrap();
    assert_eq!(saved.descriptor.threshold, 3);
    assert!(matches!(
        world.members[1].approve_change(first).await,
        Err(PayError::SaveFirst)
    ));
    world.members[0].approve_change(first).await.unwrap();
    world.members[2].approve_change(first).await.unwrap();
    world.chain.mine(1);
    let with_the_second_saved = world.members[1].material.clone();
    assert!(world.members[1].follow().await.unwrap());
    let now = &world.members[1].material;
    assert_eq!(
        (now.descriptor.threshold, now.descriptor.members.len()),
        (2, 2)
    );
    assert!(world.members[1].total().await > 29 * ZEC);

    let lost = &world.members[1];
    let (relay, chain) = (world.relay.clone(), world.chain.clone());
    let id = Identity::from_seeds(lost.id.seeds().clone().clone());
    let mut restored = Member::new(&relay, id, with_the_second_saved, &chain);
    assert!(restored.follow().await.unwrap());
    assert_eq!(restored.material.descriptor.members.len(), 2);
    let payment = restored.pay(ZEC).await.unwrap();
    world.members[0].follow().await.unwrap();
    world.members[0].approve(payment).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        restored.payment(payment).await,
        PaymentStatus::Mined { .. }
    ));
}

async fn approve_dishonestly(member: &mut Member, id: TxId) -> VaultEvent {
    let logged = member.state().await.payment(&id).unwrap().clone();
    let coins = member
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let chain = zafe_bonsai::chain::Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let vault = member.material.descriptor.vault().unwrap();
    let seed = member_seed(&member.id);
    let book = zafe_bonsai::rules::RuleBook::new([1; 32], None);
    let view = zafe_bonsai::check::View {
        chain: &chain,
        tip: zafe_bonsai::chain::Tip {
            height: member.chain.height(),
            time_secs: NOW,
        },
        wait_from: member.chain.height(),
        known_to: zafe_bonsai::spending::KnownTo(member.chain.height()),
        unread: None,
        now_secs: NOW,
        vault: &vault,
        current: &vault,
        past: &[],
        me: vault.own_key(&seed).unwrap(),
        coins: &coins,
        received: &coins,
        nullifiers: &[],
        rules: &book,
        left: &[],
        live: &[],
        ended: &[],
        window: 7 * DAY,
    };
    let Purpose::Pay(payees) = &logged.purpose else {
        panic!("a payment");
    };
    let payees: Vec<_> = payees
        .iter()
        .map(|payee| zafe_bonsai::payment::Payee {
            address: payee.address.clone(),
            amount: payee.amount,
            memo: None,
        })
        .collect();
    let theirs = zafe_bonsai::approve::approve(
        &view,
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&payees),
        &[],
        &seed,
    )
    .unwrap();
    VaultEvent::Approval {
        record: logged.record,
        approval: theirs.encode(),
        cancel: None,
        at: NOW,
    }
}

#[tokio::test]
async fn a_payment_taken_back_stays_closed_whoever_approves_afterwards() {
    let mut world = world((3, 5), 71, None, &[30 * ZEC]).await;
    let payment = world.members[0].pay(ZEC).await.unwrap();
    let taken = world.members[0]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(taken, zafe_core::payments::Cancelled::TakenBack);
    assert_eq!(
        world.members[2].payment(payment).await,
        PaymentStatus::TakenBack
    );
    assert!(matches!(
        world.members[2].approve(payment).await,
        Err(PayError::TakenBack)
    ));
    let event = approve_dishonestly(&mut world.members[1], payment).await;
    let logged = world.members[1].log(&event).await;
    let status = world.members[2].payment(payment).await;
    let honest = world.members[2].approve(payment).await;
    world.chain.mine(1);
    let after = world.members[3].payment(payment).await;
    assert!(
        status == PaymentStatus::TakenBack && honest.is_err(),
        "the late approval was logged: {logged:?}; then the payment was {status:?}, an honest \
         member's approval gave {honest:?}, and the payment ended {after:?}"
    );
}

#[tokio::test]
async fn a_payment_to_a_rival_changes_address_still_counts_toward_the_limit() {
    let mut world = world((3, 5), 72, Some(policy()), &[20 * ZEC; 4]).await;
    let honest = [0, 1, 2].map(|member| world.members[member].pk());
    let rival = world.members[3].propose(&honest, 0, 2).await.unwrap();
    world.members[3].sync().await;
    let state = world.members[3].state().await;
    let formed = state.change(&rival).unwrap().formed.clone().unwrap();
    let theirs = PayeeTerms {
        address: formed.next.vault().address(),
        amount: 9 * ZEC,
        memo: Vec::new(),
    };
    let first = world.members[3]
        .at(async |desk| desk.pay(vec![theirs], &mut rng()).await)
        .await
        .unwrap()
        .unwrap()
        .0;
    world.members[4].approve(first).await.unwrap();
    world.members[0].approve(first).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(first).await,
        PaymentStatus::Mined { .. }
    ));
    let counted = async |member: &mut Member| {
        member
            .at(async |desk| desk.counted())
            .await
            .unwrap()
            .unwrap()
    };
    let before = counted(&mut world.members[1]).await;
    assert!(before >= 9 * ZEC, "{before}");
    world.chain.mine(30);
    world.members[3].ready(rival).await.unwrap();
    world.members[4].ready(rival).await.unwrap();
    world.members[3].approve_change(rival).await.unwrap();
    assert_eq!(world.members[1].change(rival).await, ChangeStatus::Formed);
    let after = counted(&mut world.members[1]).await;
    let second = world.members[4].pay(9 * ZEC).await.unwrap();
    let waits = world.members[1]
        .state()
        .await
        .payment(&second)
        .unwrap()
        .live
        .waits;
    let approvals = [
        world.members[1].approve(second).await,
        world.members[2].approve(second).await,
    ];
    world.chain.mine(1);
    let ended = world.members[0].payment(second).await;
    assert!(
        after == before && waits,
        "{before} zatoshis counted toward the limit of 10 ZEC before a member logged a move for \
         the rival change and {after} after; the next payment of 9 ZEC waits: {waits}; two honest \
         approvals gave {approvals:?} and it ended {ended:?}"
    );
}

#[tokio::test]
async fn one_member_cancels_a_waiting_payment_even_after_the_vault_changed_members() {
    let mut world = world((2, 3), 73, Some(policy()), &[100 * ZEC]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    assert!(matches!(
        world.members[2].payment(payment).await,
        PaymentStatus::Waiting { .. }
    ));
    world.chain.mine(1);
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    let shown = amounts(&mut world.members[1], change).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let status = world.members[2].change(change).await;
    let still = world.members[2].payment(payment).await;
    let cancelled = world.members[2]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap();
    assert!(
        cancelled.is_ok(),
        "the screen said {shown:?} (moving, left behind, late coins can follow); the change is \
         {status:?} while the payment is {still:?}, and one member's cancel gave {cancelled:?}"
    );
}

#[tokio::test]
async fn the_amount_shown_as_moving_is_the_amount_an_approval_signs() {
    let mut world = world((2, 3), 74, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].sync().await;
    world.chain.fund(&world.address, &[5 * ZEC]);
    let shown = amounts(&mut world.members[1], change).await;
    world.members[1].approve_change(change).await.unwrap();
    let signed = amounts(&mut world.members[1], change).await;
    assert_eq!(
        (shown.0, shown.1),
        (signed.0, signed.1),
        "(moving, left behind) shown before the tap, and what the tap approved"
    );
}

#[tokio::test]
async fn a_change_approved_again_after_its_first_move_lapsed_is_approved() {
    let mut world = world((2, 3), 75, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = world.members[2].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(sends_at + 2 * DAY + 31);
    assert_eq!(world.members[2].change(change).await, ChangeStatus::Lapsed);
    let again = [
        world.members[0].approve_change(change).await,
        world.members[1].approve_change(change).await,
    ];
    let state = world.members[2].state().await;
    let sets: Vec<usize> = state
        .change(&change)
        .unwrap()
        .moves
        .iter()
        .map(|moves| moves.approvers.len())
        .collect();
    let status = world.members[2].change(change).await;
    let pays = world.members[2].pay(ZEC).await;
    assert!(
        again.iter().any(Result::is_err)
            || (matches!(status, ChangeStatus::Approved { .. })
                && matches!(pays, Err(PayError::MembersChanging))),
        "approving again gave {again:?}; the sets have {sets:?} approvals, the change shows as \
         {status:?} and a new payment gave {pays:?}"
    );
}

#[tokio::test]
async fn a_cancel_from_before_the_change_is_no_unapproved_spend_afterwards() {
    let mut world = world((2, 3), 76, Some(policy()), &[100 * ZEC, 40 * ZEC]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    world.members[2]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(payment).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    let alerts = async |member: &mut Member| {
        member
            .at(async |desk| Overview::of(desk))
            .await
            .unwrap()
            .unwrap()
            .unapproved
    };
    assert_eq!(alerts(&mut world.members[0]).await, []);
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[2].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    assert_eq!(
        alerts(&mut world.members[0]).await,
        [],
        "spends reported as never approved, on the phone of a member who stayed"
    );
}

async fn another_set(member: &mut Member, change: [u8; 32]) -> VaultEvent {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let vault = member.material.descriptor.vault().unwrap();
    let coins = member
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let chain = zafe_bonsai::chain::Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let tip = zafe_bonsai::chain::Tip {
        height: member.chain.height(),
        time_secs: NOW,
    };
    let timing = Timing {
        tip,
        window: DAY,
        delay: None,
    };
    let proposals = zafe_bonsai::payment::propose_move(
        &chain,
        &vault,
        formed.next.vault(),
        &coins,
        &timing,
        &mut zrng(),
    )
    .unwrap();
    let pczts: Vec<Vec<u8>> = proposals
        .iter()
        .map(|proposal| proposal.pczt.clone())
        .collect();
    let seed = member_seed(&member.id);
    let book = zafe_bonsai::rules::RuleBook::new([1; 32], None);
    let view = zafe_bonsai::check::View {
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
        rules: &book,
        left: &[],
        live: &[],
        ended: &[],
        window: 7 * DAY,
    };
    let approvals =
        zafe_bonsai::approve::approve_move(&view, &pczts, &formed.next, &[], tip.height, &seed)
            .unwrap();
    let ids: Vec<TxId> = approvals.iter().map(|approval| approval.payment).collect();
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &vault,
        &state.vault_hash,
        &formed.vault_hash,
        &ids,
    )
    .unwrap();
    VaultEvent::ChangeMove {
        change,
        pczts,
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    }
}

#[tokio::test]
async fn approvals_converge_on_one_set_whatever_sets_one_member_logs() {
    let mut world = world((3, 5), 77, None, &[30 * ZEC]).await;
    let removed = world.members[4].pk();
    let change = world.members[0].propose(&[removed], 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in &mut world.members[0..4] {
        member.ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let mut approved = Vec::new();
    for member in [2, 3] {
        if world.members[0].change(change).await != ChangeStatus::Formed {
            break;
        }
        world.chain.mine(1);
        let event = another_set(&mut world.members[4], change).await;
        world.members[4].log(&event).await.unwrap();
        approved.push(world.members[member].approve_change(change).await);
    }
    let state = world.members[0].state().await;
    let sets: Vec<usize> = state
        .change(&change)
        .unwrap()
        .moves
        .iter()
        .map(|moves| moves.approvers.len())
        .collect();
    let status = world.members[0].change(change).await;
    let views = world.members[0]
        .at(async |desk| zafe_core::overview::changes_of(desk).await)
        .await
        .unwrap()
        .unwrap();
    let action = views[0].action;
    assert!(
        !matches!(status, ChangeStatus::Formed),
        "all four staying members approved ({approved:?}) in a 3 of 5; the sets have {sets:?} \
         approvals, the change is still {status:?} and the first approver's screen offers \
         {action:?}"
    );
}

#[tokio::test]
async fn what_is_left_behind_is_still_true_once_the_move_is_mined() {
    let mut world = world((2, 3), 78, Some(policy()), &[100 * ZEC, 40 * ZEC, SMALL]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    world.chain.mine(1);
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let before = amounts(&mut world.members[2], change).await;
    assert_eq!((before.0, before.1), (VAULT_TOTAL - 100 * ZEC, 100 * ZEC));
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[2].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[2].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[2].change(change).await,
        ChangeStatus::Done { .. }
    ));
    let at_the_old_address = world.members[2].total().await;
    let after = amounts(&mut world.members[2], change).await;
    assert_eq!(
        (after.0, after.1),
        (before.0 - 2 * 20_000, at_the_old_address),
        "(moving, left behind) on the leaver's screen once the move is mined, against what \
         arrived and what is at the old address"
    );
}

#[tokio::test]
async fn a_set_number_a_rival_proposal_used_is_never_used_again() {
    let mut world = world((2, 4), 79, None, &[30 * ZEC]).await;
    let (third, fourth) = (world.members[2].pk(), world.members[3].pk());
    let change = world.members[0].propose(&[fourth], 0, 2).await.unwrap();
    world.members[0].sync().await;
    let rival = world.members[1]
        .propose(&[third, fourth], 0, 2)
        .await
        .unwrap();
    world.members[1].sync().await;
    let state = world.members[1].state().await;
    let rivals = state.change(&rival).unwrap().formed.clone().unwrap();
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    let third_now = world.members[2].pk();
    let later = world.members[0].propose(&[third_now], 0, 2).await.unwrap();
    world.members[0].sync().await;
    let state = world.members[0].state().await;
    let formed = state.change(&later).unwrap().formed.clone().unwrap();
    assert!(
        formed.next.vault().set() != rivals.next.vault().set(),
        "the next change of the new vault uses set {} again; the rival proposal's address was \
         {} and the new one is {}",
        formed.next.vault().set(),
        rivals.next.vault().address(),
        formed.next.vault().address()
    );
}
#[tokio::test]
async fn a_payment_from_the_old_address_needs_the_old_vaults_approvals() {
    let mut world = world((2, 3), 80, None, &[30 * ZEC]).await;
    let change = world.members[0].propose(&[], 0, 3).await.unwrap();
    for member in [0, 1, 2] {
        world.members[member].ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    for member in [0, 1, 2] {
        assert!(world.members[member].follow().await.unwrap());
    }
    world.chain.fund(&world.address, &[4 * ZEC]);
    let moved = world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let needed = async |member: &mut Member| {
        let overview = member
            .at(async |desk| Overview::of(desk))
            .await
            .unwrap()
            .unwrap();
        let view = overview.payment(&moved[0]).unwrap();
        (view.approvals_needed, view.declines_needed)
    };
    assert_eq!(needed(&mut world.members[2]).await, (2, 2));
    world.members[1]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[2].payment(moved[0]).await,
        PaymentStatus::Mined { .. }
    ));
    let own = world.members[0].pay(ZEC).await.unwrap();
    let overview = world.members[1]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let view = overview.payment(&own).unwrap();
    assert_eq!((view.approvals_needed, view.declines_needed), (3, 1));
}

#[tokio::test]
async fn a_backup_holding_only_the_second_change_still_follows_the_first() {
    let mut world = world((2, 3), 80, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let first = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(first).await.unwrap();
    world.members[1].ready(first).await.unwrap();
    world.members[0].approve_change(first).await.unwrap();
    let second = world.members[1].propose(&[], 0, 3).await.unwrap();
    world.members[1].sync().await;
    world.members[0].ready(second).await.unwrap();
    let saved = world.members[0].material.next.clone().unwrap();
    let second_vault = world.members[0]
        .state()
        .await
        .change(&second)
        .unwrap()
        .formed
        .clone()
        .unwrap();
    assert_eq!(saved.descriptor, second_vault.descriptor);
    world.members[1].approve_change(first).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[2].change(first).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[2].sync().await;
    world.chain.mine(1);
    let (relay, chain) = (world.relay.clone(), world.chain.clone());
    let id = Identity::from_seeds(world.members[0].id.seeds().clone());
    let backup = world.members[0].material.clone();
    let mut restored = Member::new(&relay, id, backup, &chain);
    assert!(restored.follow().await.unwrap());
    assert!(world.members[0].follow().await.unwrap());
    for member in [&mut restored, &mut world.members[0]] {
        assert_eq!(member.material.descriptor.threshold, 2);
        assert_eq!(member.material.descriptor.members.len(), 2);
        assert!(member.total().await > 29 * ZEC);
    }
}

#[tokio::test]
async fn a_move_reorganised_away_before_it_is_deep_is_sent_again() {
    let mut world = world((2, 3), 81, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { height: Some(_) }
    ));
    let early = world.members[0]
        .at(async |desk| desk.follow().await)
        .await
        .unwrap()
        .unwrap();
    assert!(early.is_none());
    world.chain.set(|node| {
        node.mined.pop();
    });
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Approved { .. }
    ));
    assert_eq!(world.members[1].sync().await, [SendResult::Accepted]);
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[0].total().await > 29 * ZEC);
}

#[tokio::test]
async fn cancelling_one_payment_never_signs_away_another() {
    let mut world = world((3, 5), 82, None, &[10 * ZEC, 10 * ZEC, 10 * ZEC]).await;
    let mine = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(mine).await.unwrap();
    let theirs = world.members[2].pay(2 * ZEC).await.unwrap();
    world.members[3].approve(theirs).await.unwrap();
    let state = world.members[4].state().await;
    let spent = |id: &TxId| state.payment(id).unwrap().live.coins[0];
    let all = world.members[4]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let coins: Vec<_> = all
        .into_iter()
        .filter(|coin| [spent(&mine), spent(&theirs)].contains(&coin.id))
        .collect();
    assert_eq!(coins.len(), 2);
    let chain = zafe_bonsai::chain::Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let timing = Timing {
        tip: zafe_bonsai::chain::Tip {
            height: world.chain.height(),
            time_secs: NOW,
        },
        window: DAY,
        delay: None,
    };
    let vault = world.members[4].material.descriptor.vault().unwrap();
    let both = propose_transfer(&chain, &vault, &vault, &coins, &timing, &mut zrng()).unwrap();
    let planted = VaultEvent::Payment {
        pczt: both.pczt,
        purpose: Purpose::ToOurselves,
        replaces: vec![*mine.as_ref(), *theirs.as_ref()],
        cancel: None,
        at: NOW,
    };
    world.members[4].log(&planted).await.unwrap();
    let cancelled = world.members[0]
        .at(async |desk| desk.cancel(&mine, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let zafe_core::payments::Cancelled::Replaced(by) = cancelled else {
        panic!("{cancelled:?}");
    };
    let state = world.members[0].state().await;
    let signed = state.payment(&by).unwrap();
    assert_eq!(
        (signed.author, signed.replaces.clone()),
        (world.members[0].pk(), vec![mine]),
        "who wrote the payment that the tap on Cancel approved, and what it replaces; the other \
         payment is {theirs}"
    );
}

#[tokio::test]
async fn a_new_member_cant_claim_the_seed_of_someone_who_was_a_member() {
    let mut world = world((2, 3), 90, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let state = world.members[0].state().await;
    let theirs = state.descriptor.member(&leaver).unwrap().keys.clone();
    let impostor = Identity::generate(&mut StdRng::seed_from_u64(730));
    let honest = zafe_core::member_keys::KeyRecord::of(&impostor, NetworkType::Regtest, 1).unwrap();
    let proposer = &world.members[0].id;
    let joined = |keys: zafe_core::member_keys::KeyRecord| {
        let joiners = vec![zafe_core::vault::Joiner {
            identity: *impostor.public(),
            pq_key: zafe_core::pq::PqKeys::derive(impostor.seeds())
                .public()
                .to_bytes(),
            keys,
        }];
        let vouch = state
            .next_vault(state.applied, &change, &joiners)
            .map(|(_, hash, _)| {
                let message = zafe_core::vault::formed_message(&change, &hash, &[7; 32]);
                proposer.sign(&message).to_vec()
            })
            .unwrap_or_default();
        VaultEvent::ChangeJoined {
            change,
            joiners,
            log_key_hash: [7; 32],
            keys: vec![
                (world.members[0].pk(), vec![1]),
                (world.members[1].pk(), vec![1]),
            ],
            vouch,
            at: NOW,
        }
    };
    let mut claiming = honest.clone();
    claiming.seed_fingerprint = theirs.seed_fingerprint;
    let (claimed, plain) = (joined(claiming), joined(honest));
    assert!(matches!(
        world.members[0].log(&claimed).await,
        Err(NodeError::Invalid(_))
    ));
    assert!(world.members[0].log(&plain).await.is_ok());
}

#[tokio::test]
async fn the_same_payments_logged_again_count_as_an_approval_of_the_same_set() {
    let mut world = world((2, 3), 91, None, &[30 * ZEC, 20 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    let first = move_of_the_smallest_coins(&mut world.members[0], change, 2).await;
    world.members[0].log(&first).await.unwrap();
    let again = move_of_the_smallest_coins(&mut world.members[1], change, 2).await;
    world.members[1].log(&again).await.unwrap();
    let state = world.members[2].state().await;
    let moves = &state.change(&change).unwrap().moves;
    assert_eq!(moves.len(), 1);
    assert_eq!(moves[0].approvers.len(), 2);
    assert!(state.ignored.is_empty());
    world.members[0].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[2].change(change).await,
        ChangeStatus::Done { .. }
    ));
}

async fn a_new_member_after_the_move(seed: u64) -> Member {
    let coins = [ZEC; 24];
    let mut world = world((2, 3), seed, None, &coins).await;
    let open = world.members[1].pay(ZEC / 2).await.unwrap();
    let (change, joiner, material) = world.replace_the_third(740).await;
    let mut dana = joiner.settle(material, &world.chain);
    assert_eq!(late(&mut dana).await, []);
    world.members[0].approve_change(change).await.unwrap();
    let overview = world.members[1]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let listed: Vec<TxId> = overview.payments.iter().map(|payment| payment.id).collect();
    let rivals = &overview.payment(&open).unwrap().competes_with;
    assert!(rivals.iter().all(|id| listed.contains(id)), "{rivals:?}");
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    assert!(state.change(&change).unwrap().moves[0].payments.len() >= 2);
    world.chain.mine(1);
    assert!(dana.total().await > 23 * ZEC);
    dana
}

#[tokio::test]
async fn a_new_members_phone_shows_no_late_coins_for_the_move_itself() {
    let mut dana = a_new_member_after_the_move(92).await;
    assert_eq!(late(&mut dana).await, []);
}

#[tokio::test]
async fn a_new_members_phone_raises_no_alert_for_the_move_itself() {
    let mut dana = a_new_member_after_the_move(93).await;
    let alerts = dana
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap()
        .unapproved;
    assert_eq!(alerts, []);
}

#[tokio::test]
async fn a_new_members_phone_doesnt_read_the_move_as_money_received() {
    let mut dana = a_new_member_after_the_move(94).await;
    let seen = dana
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let since = seen.seat_since.unwrap();
    assert_eq!(seen.received.len(), 24);
    assert!(seen.received.iter().all(|coin| coin.facts.height < since));
    assert!(!seen.knows_earlier_payments);
    assert_eq!(seen.paid_before, []);
}

#[tokio::test]
async fn payments_from_before_a_change_stay_known_to_those_who_stayed() {
    let mut world = world((2, 3), 95, None, &[30 * ZEC, 20 * ZEC]).await;
    let sent = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(sent).await.unwrap();
    world.chain.mine(1);
    let open = world.members[0].pay(2 * ZEC).await.unwrap();
    let (change, joiner, material) = world.replace_the_third(741).await;
    let mut dana = joiner.settle(material, &world.chain);
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[1].follow().await.unwrap());
    let look = async |member: &mut Member| {
        member
            .at(async |desk| Overview::of(desk))
            .await
            .unwrap()
            .unwrap()
    };
    let stayer = look(&mut world.members[1]).await;
    assert!(stayer.knows_earlier_payments, "{open}");
    let paid: Vec<_> = stayer
        .paid_before
        .iter()
        .map(|paid| (paid.address.clone(), paid.amount))
        .collect();
    assert_eq!(paid, [(payee(ZEC).address, ZEC)]);
    let newcomer = look(&mut dana).await;
    assert!(!newcomer.knows_earlier_payments);
    assert_eq!(newcomer.paid_before, []);
}

impl Newcomer {
    async fn say(&self, name: &str) -> Result<usize, NodeError> {
        say_my_name(
            &self.relay,
            &self.id,
            &self.invite,
            &join_dir(self.dir.path(), &self.invite),
            &self.key(),
            name,
            &mut rng(),
        )
        .await
    }
}

impl Member {
    async fn names(&mut self, change: [u8; 32]) -> Vec<([u8; 32], String)> {
        self.at(async |desk| {
            desk.candidates(&change).await.unwrap();
            desk.claimed_names(&change).unwrap()
        })
        .await
        .unwrap()
        .into_iter()
        .collect()
    }
}

#[tokio::test]
async fn a_new_members_name_waits_for_the_words_and_reaches_only_the_vaults_signers() {
    let mut world = world((2, 3), 96, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 742);
    let stranger = Newcomer::new(&world.relay, &invite, 743);
    stranger.step("").await.unwrap();
    assert!(joiner.say("").await.is_err());
    assert!(joiner.say(&"x".repeat(65)).await.is_err());
    world.compare(change, &[0, 1], &joiner).await;
    for _ in 0..2 {
        stranger.step("").await.unwrap();
        joiner.step("").await.unwrap();
    }
    assert!(stranger.words_with(joiner.pk()).await.is_some());
    assert_eq!(joiner.say("Dana").await.unwrap(), 0);
    for member in [0, 1] {
        assert_eq!(world.members[member].names(change).await, []);
    }

    let words = joiner.words_with(world.members[0].pk()).await.unwrap();
    let formed_before = joiner.material(&words).await;
    assert!(formed_before.is_none());
    assert_eq!(joiner.say("Dana").await.unwrap(), 1);
    let hers = [(joiner.pk(), "Dana".to_owned())];
    assert_eq!(world.members[0].names(change).await, hers);
    assert_eq!(world.members[1].names(change).await, []);

    world.members[0].sync().await;
    world.members[0].sync().await;
    world.members[1].sync().await;
    let material = joiner.material(&words).await.unwrap();
    assert_eq!(joiner.say("Someone else").await.unwrap(), 2);
    joiner.ready(&material).await;
    world.members[0].sync().await;
    assert_eq!(world.members[0].names(change).await, hers);
    assert_eq!(
        world.members[1].names(change).await,
        [(joiner.pk(), "Someone else".to_owned())]
    );
}

#[tokio::test]
async fn a_strangers_name_never_shows() {
    let mut world = world((2, 3), 98, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let stranger = Newcomer::new(&world.relay, &invite, 744);
    for _ in 0..3 {
        stranger.step("").await.unwrap();
        world.members[0].sync().await;
    }
    let words = stranger.words_with(world.members[0].pk()).await.unwrap();
    assert!(stranger.material(&words).await.is_none());
    assert_eq!(stranger.say("Dana").await.unwrap(), 1);
    assert_eq!(world.members[0].names(change).await, []);
}

fn start_pairs(dir: &std::path::Path, count: usize) {
    for peer in 0..count {
        let pair = dir.join(state_dir::PAIRS).join(format!("{peer:064x}"));
        std::fs::create_dir_all(&pair).unwrap();
        std::fs::write(pair.join(state_dir::SAFETY_PIN), []).unwrap();
    }
}

#[tokio::test]
async fn one_change_starts_only_so_many_pairs_and_the_people_it_names_still_compare() {
    const LEFT: usize = 2;
    let mut world = world((2, 3), 8, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let crowd_of = async |member: &mut Member| {
        let views = member
            .at(async |desk| changes_of(desk).await)
            .await
            .unwrap()
            .unwrap();
        views[0].crowd
    };
    let dana = Newcomer::new(&world.relay, &invite, 15);
    let old_dir = world.members[1]
        .files
        .path()
        .join(state_dir::CHANGES)
        .join(hex::encode(change));
    let dana_dir = join_dir(dana.dir.path(), &invite);
    for _ in 0..2 {
        world.members[1].sync().await;
        dana.step("").await.unwrap();
    }
    assert_eq!(crowd_of(&mut world.members[1]).await, Crowd::Usual);
    start_pairs(&old_dir, USUAL_PAIRS);
    assert_eq!(crowd_of(&mut world.members[1]).await, Crowd::Unusual);
    start_pairs(&old_dir, MOST_PAIRS - LEFT - 1);
    start_pairs(&dana_dir, MOST_PAIRS - LEFT - 1);

    let strangers: Vec<Newcomer> = (100..105)
        .map(|seed| Newcomer::new(&world.relay, &invite, seed))
        .collect();
    for _ in 0..3 {
        for one in strangers.iter().chain([&dana]) {
            one.step("").await.unwrap();
        }
        world.members[0].sync().await;
        world.members[1].sync().await;
        crowd_of(&mut world.members[1]).await;
    }
    let old = world.members[1].pk();
    let mut with_old = 0;
    let mut with_dana = 0;
    for one in &strangers {
        with_old += usize::from(one.words_with(old).await.is_some());
        with_dana += usize::from(one.words_with(dana.pk()).await.is_some());
    }
    assert!((1..=LEFT + 1).contains(&with_old), "{with_old}");
    assert!(with_dana <= LEFT + 1, "{with_dana}");
    assert_eq!(crowd_of(&mut world.members[1]).await, Crowd::Full);
    assert_eq!(crowd(&dana_dir).unwrap(), Crowd::Full);

    let late = Newcomer::new(&world.relay, &invite, 16);
    for _ in 0..3 {
        late.step("").await.unwrap();
        world.members[0].sync().await;
        world.members[1].sync().await;
        crowd_of(&mut world.members[1]).await;
    }
    assert_eq!(late.words_with(old).await, None);
    world.compare(change, &[0], &late).await;
    let words = late.words_with(world.members[0].pk()).await.unwrap();
    assert_eq!(words.split(' ').count(), PAIR_WORDS);
    late.step(&words).await.unwrap();
    world.members[0].sync().await;
    world.members[0].sync().await;
    for _ in 0..3 {
        crowd_of(&mut world.members[1]).await;
        late.step(&words).await.unwrap();
    }
    let named = world.members[1].words_with(change, late.pk()).await;
    assert!(named.is_some());
    assert_eq!(late.words_with(old).await, named);
}

#[tokio::test]
async fn a_pair_that_never_finishes_is_told_from_a_phone_that_never_opened() {
    let mut world = world((2, 3), 13, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 17);
    let silent = Newcomer::new(&world.relay, &invite, 18);
    let has_started = async |member: &mut Member, who: [u8; 32]| {
        let candidates = member
            .at(async |desk| desk.candidates(&change).await)
            .await
            .unwrap()
            .unwrap();
        let one = candidates
            .into_iter()
            .find(|one| one.identity.sig_pk == who)
            .unwrap();
        assert!(one.compared.is_none());
        one.has_started
    };
    world
        .relay
        .join(&silent.id, invite.room, invite.join_token)
        .await
        .unwrap();
    assert!(!has_started(&mut world.members[1], silent.pk()).await);
    joiner.step("").await.unwrap();
    for _ in 0..2 {
        assert!(has_started(&mut world.members[1], joiner.pk()).await);
        assert!(!has_started(&mut world.members[1], silent.pk()).await);
    }
    let JoinProgress::Waiting { words, .. } = joiner.step("").await.unwrap() else {
        panic!("not formed yet");
    };
    let with = |who: [u8; 32]| words.iter().find(|one| one.peer == who).unwrap().clone();
    let old = with(world.members[1].pk());
    assert!(old.has_started && old.words.is_some());
    let unopened = with(silent.pk());
    assert!(!unopened.has_started && unopened.words.is_none());
}

async fn a_server_that_stops_here(member: &Member) -> RelayClient {
    let server = start_relay_with(zafe_relay::Relay::new()).await;
    let client = server
        .clone()
        .with_log_cache(member.relay.log_cache().cloned());
    let ids = member.material.ids();
    node::reseed_relay(&client, &member.id, ids, &member.material.log_key())
        .await
        .unwrap();
    server
}

async fn address_left(member: &mut Member) -> Option<TxId> {
    member
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap()
        .address_left
}

#[tokio::test]
async fn an_old_backup_on_a_server_that_hides_the_change_learns_its_address_was_left() {
    let mut world = world((2, 3), 9, None, &[30 * ZEC]).await;
    let oldest = world.members[1].material.clone();
    world.members[1].state().await;
    let before_it = a_server_that_stops_here(&world.members[1]).await;
    let (change, joiner, material) = world.replace_the_third(11).await;
    world.members[1].state().await;
    let formed = Member {
        relay: world.members[1].relay.clone(),
        id: Identity::from_seeds(world.members[1].id.seeds().clone()),
        material: oldest.clone(),
        files: files_in(&world.members[1].dir, &world.members[1].id, &oldest),
        chain: world.chain.clone(),
        dir: tempfile::tempdir().unwrap(),
        now: NOW,
    };
    let once_formed = a_server_that_stops_here(&formed).await;
    let id = || Identity::from_seeds(formed.id.seeds().clone());
    let mut hidden = [
        Member::new(&before_it, id(), oldest.clone(), &world.chain),
        Member::new(&once_formed, id(), oldest.clone(), &world.chain),
    ];
    for restored in &mut hidden {
        assert_eq!(address_left(restored).await, None);
    }
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.members[0].sync().await;
    world.chain.mine(1);
    for restored in &mut hidden {
        assert!(address_left(restored).await.is_some());
        assert_eq!(restored.total().await, 0);
    }
    let mut honest = Member::new(&world.relay, id(), oldest, &world.chain);
    assert_eq!(address_left(&mut honest).await, None);
    assert_eq!(address_left(&mut world.members[2]).await, None);
    assert!(world.members[0].follow().await.unwrap());
    assert_eq!(address_left(&mut world.members[0]).await, None);
    let mut dana = joiner.settle(material, &world.chain);
    assert_eq!(address_left(&mut dana).await, None);
}

#[tokio::test]
async fn the_oldest_backup_follows_two_changes_to_the_address_in_use() {
    let mut world = world((2, 3), 9, None, &[30 * ZEC]).await;
    let oldest = world.members[1].material.clone();
    let (change, joiner, material) = world.replace_the_third(11).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    assert!(world.members[1].follow().await.unwrap());
    world.members[2] = joiner.settle(material, &world.chain);
    for member in &mut world.members {
        member.sync().await;
    }
    let (second, _, last) = world.replace_the_third(12).await;
    world.members[0].approve_change(second).await.unwrap();
    world.members[1].approve_change(second).await.unwrap();
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    let id = Identity::from_seeds(world.members[1].id.seeds().clone());
    let mut restored = Member::new(&world.relay, id, oldest, &world.chain);
    assert!(matches!(restored.pay(ZEC).await, Err(PayError::Moved)));
    assert!(restored.follow().await.unwrap());
    assert!(restored.follow().await.unwrap());
    assert!(!restored.follow().await.unwrap());
    assert_eq!(next_address(&restored.material), next_address(&last));
    assert_eq!(address_left(&mut restored).await, None);
}

#[tokio::test]
async fn a_waiting_payment_blocks_a_change_that_would_strand_its_money_until_it_is_cancelled() {
    let mut world = world((3, 4), 201, Some(policy()), &[100 * ZEC]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let early = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(early).await.unwrap();
    world.members[1].ready(early).await.unwrap();
    world.members[2].approve(payment).await.unwrap();
    assert!(matches!(
        world.members[3].payment(payment).await,
        PaymentStatus::Waiting { .. }
    ));
    let in_the_way = |tried: Result<[u8; 32], PayError>| match tried {
        Err(PayError::PaymentsInTheWay(found)) => found.payments(),
        other => panic!("{other:?}"),
    };
    let approved = world.members[0].approve_change(early).await;
    assert!(
        matches!(&approved, Err(PayError::PaymentsInTheWay(found)) if found.payments() == [payment]),
        "{approved:?}"
    );
    let proposed = world.members[1].propose(&leaving, 0, 2).await;
    assert_eq!(in_the_way(proposed), [payment]);
    let one_leaves = world.members[1].propose(&leaving[1..], 0, 3).await;
    assert!(one_leaves.is_ok(), "{one_leaves:?}");
    let tapped = world.members[3]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(tapped, Ok(Cancelled::Asked { .. })), "{tapped:?}");
    world.members[0].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(payment).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    let proposed = world.members[1].propose(&leaving, 0, 2).await;
    assert_eq!(in_the_way(proposed), [payment]);
    world.chain.mine(30);
    let views = world.members[0]
        .at(async |desk| zafe_core::overview::changes_of(desk).await)
        .await
        .unwrap()
        .unwrap();
    let view = views.iter().find(|view| view.id == early).unwrap();
    assert!(!view.late_coins_can_follow);
    assert_eq!(view.stuck_if_approved, view.left_behind);
    for member in &mut world.members[0..3] {
        member.approve_change(early).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(early).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    assert!(world.members[0].total().await > 99 * ZEC);
    world.chain.fund(&world.address, &[5 * ZEC]);
    let waiting = late(&mut world.members[0]).await;
    assert_eq!(waiting, [(5 * ZEC, 2, 3)]);
    let moved = world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(moved, Err(PayError::TooFewOldKeys)));
    let overview = world.members[0]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let stuck: Vec<(u64, usize, u8)> = overview
        .stuck
        .iter()
        .map(|late| (late.amount, late.holders, late.required))
        .collect();
    assert_eq!(stuck, waiting);
}

#[tokio::test]
async fn once_a_change_is_approved_a_payment_gets_no_last_approval() {
    let mut world = world((3, 4), 213, Some(policy()), &[60 * ZEC, 40 * ZEC]).await;
    let payment = world.members[0].pay(30 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    for member in &mut world.members[0..3] {
        member.approve_change(change).await.unwrap();
    }
    assert!(matches!(
        world.members[2].approve(payment).await,
        Err(PayError::MembersChanging)
    ));
    assert!(matches!(
        world.members[3].approve(payment).await,
        Err(PayError::MembersChanging)
    ));
}

#[tokio::test]
async fn two_leavers_cancel_a_payment_they_approved_and_the_change_still_happens() {
    let mut world = world((3, 5), 215, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let theirs = world.members[3].pay(25 * ZEC).await.unwrap();
    world.members[4].approve(theirs).await.unwrap();
    world.chain.mine(1);
    let leaving = [world.members[3].pk(), world.members[4].pk()];
    let change = world.members[0].propose(&leaving, 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in &mut world.members[0..3] {
        member.ready(change).await.unwrap();
    }
    for member in &mut world.members[0..3] {
        member.approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    ask_to_cancel(&mut world.members[3], theirs).await;
    world.members[0].sync().await;
    world.members[1].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(theirs).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { height: Some(_) }
    ));
    world.chain.mine(30);
    let arrived = the_rest_follows_as_late_money(&mut world, &[0, 1, 2]).await;
    assert!(arrived > 49 * ZEC, "{arrived}");
}

#[tokio::test]
async fn a_coin_arriving_between_two_approvals_doesnt_split_them_for_good() {
    let mut world = world((2, 3), 202, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.chain.fund(&world.address, &[ZEC / 100]);
    let second = world.members[1].approve_change(change).await;
    let again = [
        world.members[0].approve_change(change).await,
        world.members[1].approve_change(change).await,
    ];
    let state = world.members[0].state().await;
    let sets: Vec<usize> = state
        .change(&change)
        .unwrap()
        .moves
        .iter()
        .map(|moves| moves.approvers.len())
        .collect();
    let status = world.members[0].change(change).await;
    let views = world.members[0]
        .at(async |desk| zafe_core::overview::changes_of(desk).await)
        .await
        .unwrap()
        .unwrap();
    let action = views[0].action;
    assert!(
        !matches!(status, ChangeStatus::Formed),
        "both staying members of a 2 of 3 approved (second: {second:?}), then tried again \
         ({again:?}); sets have {sets:?} approvals, the change is {status:?} and the first \
         approver's screen offers {action:?}"
    );
}

#[tokio::test]
async fn an_approval_of_a_change_is_checked_again_when_the_log_moved_on() {
    let mut world = world((3, 5), 203, None, &[30 * ZEC]).await;
    let removed = world.members[4].pk();
    let change = world.members[0].propose(&[removed], 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in &mut world.members[0..4] {
        member.ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].sync().await;
    let (early, rest) = world.members.split_at_mut(2);
    let late_one = &mut early[1];
    let mut stale = Desk::open(
        &late_one.relay,
        &late_one.id,
        &late_one.material,
        &mut late_one.chain,
        &late_one.files,
        NOW,
    )
    .await
    .unwrap();
    let rival = rest[2].pay(ZEC).await.unwrap();
    rest[1].approve(rival).await.unwrap();
    rest[0].approve(rival).await.unwrap();
    let signed = stale.approve_change(&change, &mut rng()).await;
    assert!(
        matches!(signed, Err(PayError::Node(NodeError::NoLongerFine(_)))),
        "{signed:?}"
    );
}

#[tokio::test]
async fn the_member_being_removed_cant_break_the_approved_move_with_one_cancel() {
    let mut world = world((2, 3), 204, Some(policy()), &[30 * ZEC]).await;
    let theirs = world.members[2].pay(20 * ZEC).await.unwrap();
    world.chain.mine(1);
    let removed = world.members[2].pk();
    let change = world.members[0].propose(&[removed], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    let asked = world.members[2]
        .at(async |desk| desk.cancel(&theirs, &mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(asked, Ok(Cancelled::Asked { .. })), "{asked:?}");
    world.members[0].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(theirs).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    assert_eq!(
        world.members[0].change(change).await,
        ChangeStatus::Approved {
            sends_at: Some(moves_at)
        }
    );
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    assert_eq!(
        world.members[0].change(change).await,
        ChangeStatus::Done { height: None }
    );
    let arrived = the_rest_follows_as_late_money(&mut world, &[0, 1]).await;
    assert!(arrived > 29 * ZEC, "{arrived}");
}

async fn the_rest_follows_as_late_money(world: &mut World, stay: &[usize]) -> u64 {
    for member in stay {
        assert!(world.members[*member].follow().await.unwrap());
    }
    for member in stay {
        let moved = world.members[*member]
            .at(async |desk| desk.move_late_coins(&mut rng()).await)
            .await
            .unwrap();
        assert!(
            matches!(moved, Ok(_) | Err(PayError::NoLateCoins)),
            "{moved:?}"
        );
    }
    world.chain.mine(1);
    assert_eq!(late(&mut world.members[stay[0]]).await, []);
    world.members[stay[0]].total().await
}

#[derive(serde::Serialize)]
enum ForgedMessage {
    Keys(zafe_core::member_keys::KeyRecord),
    Formed {
        terms: zafe_core::vault::ChangeTerms,
        descriptor: Box<zafe_core::vault::VaultDescriptor>,
        log_key_epoch: u32,
        log_key: [u8; 32],
        create_token: Option<String>,
        vouch: Vec<u8>,
    },
}

async fn send_forged(
    world: &World,
    from: usize,
    change: [u8; 32],
    joiner: &Newcomer,
    message: &ForgedMessage,
) {
    use zafe_core::pq::PqKeys;
    use zafe_proto::{version, Envelope, Format, Kind};
    let from = &world.members[from];
    let plain = version::encode(Format::ChangeMessage, message).unwrap();
    let context = [
        b"Zafe change message v1".as_slice(),
        &change,
        &from.pk(),
        &joiner.pk(),
    ]
    .concat();
    let sealed = PqKeys::derive(joiner.id.seeds())
        .public()
        .seal(&context, &plain, &mut rng());
    let seq = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_micros() as u64
        + 500_000_000;
    let envelope = Envelope::sealed(
        &from.id,
        joiner.id.public(),
        joiner.invite.room,
        seq,
        Kind::Change,
        &sealed,
        &mut rng(),
    )
    .unwrap();
    world.relay.send(&from.id, &envelope).await.unwrap();
}

fn swap_a_key(descriptor: &mut zafe_core::vault::VaultDescriptor, member: [u8; 32]) {
    let honest = descriptor.vault().unwrap();
    let place = descriptor
        .members
        .iter()
        .position(|one| one.identity.sig_pk == member)
        .unwrap();
    descriptor.members[place].keys.key.0[39] ^= 1;
    assert!(descriptor.vault().is_err(), "the commitment is another");
    let keys = descriptor.members.iter().map(|one| one.keys.member_key());
    let swapped = Vault::new(
        NetworkType::Regtest,
        descriptor.set,
        honest.required(),
        keys.collect(),
    )
    .unwrap();
    assert_eq!(swapped.policy_id(), honest.policy_id());
    descriptor.commitment = swapped.commitment_bytes();
    assert!(descriptor.vault().is_ok());
}

#[tokio::test]
async fn a_new_member_refuses_the_new_vault_with_a_swapped_key() {
    let mut world = world((2, 3), 206, None, &[]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 743);
    world.compare(change, &[0, 1], &joiner).await;
    world.members[0].sync().await;
    world.members[1].save_next(change).await.unwrap();
    let state = world.members[1].state().await;
    let logged = state.change(&change).unwrap().clone();
    let formed = logged.formed.unwrap();
    let key = world.members[1].material.next.as_ref().unwrap().log_key();
    let message = |descriptor: &zafe_core::vault::VaultDescriptor| ForgedMessage::Formed {
        terms: logged.terms.clone(),
        descriptor: Box::new(descriptor.clone()),
        log_key_epoch: key.epoch,
        log_key: *key.as_bytes(),
        create_token: None,
        vouch: formed.vouch.clone(),
    };
    let words = joiner.words_with(world.members[0].pk()).await.unwrap();
    for member in [world.members[0].pk(), joiner.pk()] {
        let mut swapped = formed.descriptor.clone();
        swap_a_key(&mut swapped, member);
        send_forged(&world, 1, change, &joiner, &message(&swapped)).await;
        assert!(joiner.material(&words).await.is_none());
    }
    send_forged(&world, 1, change, &joiner, &message(&formed.descriptor)).await;
    let taken = joiner.material(&words).await.unwrap();
    assert_eq!(taken.descriptor, formed.descriptor);
}

#[tokio::test]
async fn staying_members_refuse_a_new_vault_with_a_swapped_key() {
    let mut world = world((2, 3), 207, None, &[]).await;
    let (change, ..) = world.replace_the_third(744).await;
    let (chain, state) = {
        let member = &world.members[1];
        load_state(&member.relay, &member.id, &member.material)
            .await
            .unwrap()
    };
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let key = world.members[1].material.log_key();
    let is_the_forming = |event: &VaultEvent| matches!(event, VaultEvent::ChangeJoined { .. });
    let (index, event) = chain
        .entries()
        .iter()
        .map(|entry| VaultEvent::from_bytes(&entry.decrypt(&key).unwrap()).unwrap())
        .enumerate()
        .find(|(_, event)| is_the_forming(event))
        .unwrap();
    let before = VaultState::replay(&chain.entries()[..index], &key).unwrap();
    let proposer = world.members[0].pk();
    before.check(proposer, &event).unwrap();
    for ahead in [false, true] {
        let mut swapped = event.clone();
        let VaultEvent::ChangeJoined { joiners, .. } = &mut swapped else {
            unreachable!();
        };
        match ahead {
            false => joiners[0].keys.key.0[39] ^= 1,
            true => joiners[0].keys.ahead[0].0[39] ^= 1,
        }
        let (built, hash, _) = before.next_vault(0, &change, joiners).unwrap();
        assert_eq!(built.policy_id, formed.descriptor.policy_id);
        assert_ne!(hash, formed.vault_hash);
        assert!(matches!(
            before.check(proposer, &swapped),
            Err(VaultError::BadChange(_, why)) if why == "the proposer didn't sign the new vault"
        ));
    }
}

#[tokio::test]
async fn a_new_member_takes_only_a_vault_the_proposer_vouched_for() {
    use zafe_core::{member_keys::KeyRecord, pq::PqKeys, vault::MemberInfo};
    use zafe_proto::{LogEntry, LogKey};
    let mut world = world((2, 3), 205, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 741);
    world.compare(change, &[0, 1, 2], &joiner).await;
    let state = world.members[2].state().await;
    let logged = state.change(&change).unwrap().clone();
    assert!(logged.formed.is_none());
    let puppet = Identity::generate(&mut StdRng::seed_from_u64(742));
    let set = logged.terms.set;
    let info = |id: &Identity, name: &str| MemberInfo {
        identity: *id.public(),
        name: name.to_owned(),
        keys: KeyRecord::of(id, NetworkType::Regtest, set).unwrap(),
        pq_key: PqKeys::derive(id.seeds()).public().to_bytes(),
    };
    let members = vec![
        info(&world.members[2].id, "leaver"),
        info(&puppet, "puppet"),
        info(&joiner.id, "joiner"),
    ];
    let theirs = Vault::new(
        NetworkType::Regtest,
        set,
        2,
        members
            .iter()
            .map(|member| member.keys.member_key())
            .collect(),
    )
    .unwrap();
    let old = &state.descriptor;
    let descriptor = zafe_core::vault::VaultDescriptor {
        vault_id: zafe_core::vault::next_vault_id(&change),
        version: old.version,
        name: old.name.clone(),
        network: old.network.clone(),
        threshold: 2,
        members,
        proposal_expiry_blocks: old.proposal_expiry_blocks,
        epoch: old.epoch + 1,
        set,
        policy_id: theirs.policy_id(),
        commitment: theirs.commitment_bytes(),
        policy: logged.terms.policy,
        previous: Some(state.vault_hash),
        earlier: vec![state.vault.policy_bytes()],
        sets_used: set,
        sets_limit: set,
    };
    let dishonest = &world.members[2];
    let key = LogKey::generate(descriptor.epoch, &mut rng());
    let created = VaultEvent::Created {
        descriptor: descriptor.clone(),
        signatures: vec![(
            dishonest.pk(),
            dishonest
                .id
                .sign(&descriptor.signing_message().unwrap())
                .to_vec(),
        )],
    };
    let entry = LogEntry::create(
        &dishonest.id,
        &key,
        descriptor.vault_id,
        0,
        zafe_proto::log::GENESIS_PREV_HASH,
        &created.to_bytes().unwrap(),
        &mut rng(),
    )
    .unwrap();
    let reseed = zafe_proto::relay::Reseed {
        mailbox: zafe_core::vault::next_label(&key),
        members: descriptor.member_identities(),
        threshold: 2,
        from: 0,
        entries: vec![entry.to_bytes().unwrap()],
        finish: true,
        timestamp: 0,
    };
    world.relay.reseed(&dishonest.id, reseed).await.unwrap();
    drop(ForgedMessage::Keys(
        KeyRecord::of(&puppet, NetworkType::Regtest, set).unwrap(),
    ));
    let message = ForgedMessage::Formed {
        terms: logged.terms.clone(),
        descriptor: Box::new(descriptor.clone()),
        log_key_epoch: key.epoch,
        log_key: *key.as_bytes(),
        create_token: None,
        vouch: dishonest
            .id
            .sign(&descriptor.signing_message().unwrap())
            .to_vec(),
    };
    send_forged(&world, 2, change, &joiner, &message).await;
    let words = joiner.words_with(world.members[0].pk()).await.unwrap();
    let taken = joiner.material(&words).await;
    assert!(
        taken.is_none(),
        "the proposer has named nobody yet; the new member's phone took a vault from the member \
         who is leaving: {} of {} members, the proposer among them: {}, address {}",
        taken.as_ref().unwrap().descriptor.threshold,
        taken.as_ref().unwrap().descriptor.members.len(),
        taken
            .as_ref()
            .unwrap()
            .descriptor
            .member(&world.members[0].pk())
            .is_some(),
        theirs.address()
    );
    let honest = world.admit(0, &joiner).await;
    assert!(honest.descriptor.member(&world.members[0].pk()).is_some());
    assert_ne!(
        honest.descriptor.vault().unwrap().address(),
        theirs.address()
    );
    joiner.ready(&honest).await;
    for member in [0, 1] {
        world.members[member].ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
}

struct TwoLeavers {
    world: World,
    change: [u8; 32],
    alone: TxId,
    later: TxId,
    moves_at: u32,
}

async fn two_leavers_with_payments_of_their_own(seed: u64) -> TwoLeavers {
    let world = world((3, 5), seed, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    two_leavers_in(world).await
}

async fn two_leavers_in(mut world: World) -> TwoLeavers {
    let alone = world.members[3].pay(25 * ZEC).await.unwrap();
    world.chain.mine(1);
    let leaving = [world.members[3].pk(), world.members[4].pk()];
    let change = world.members[0].propose(&leaving, 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in &mut world.members[0..3] {
        member.ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    let later = world.members[3].pay(15 * ZEC).await.unwrap();
    world.members[4].approve(later).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.members[2].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let sets = &state.change(&change).unwrap().moves;
    assert_eq!((sets.len(), sets[0].approvers.len()), (1, 3));
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    for id in [alone, later] {
        ask_to_cancel(&mut world.members[3], id).await;
    }
    TwoLeavers {
        world,
        change,
        alone,
        later,
        moves_at,
    }
}

#[tokio::test]
async fn two_leavers_cancel_every_coin_and_the_change_still_happens() {
    let TwoLeavers {
        mut world,
        change,
        alone,
        later,
        moves_at,
    } = two_leavers_with_payments_of_their_own(206).await;
    for member in &mut world.members[0..3] {
        member.sync().await;
    }
    world.chain.mine(1);
    for id in [alone, later] {
        assert!(matches!(
            world.members[0].payment(id).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
    assert_eq!(
        world.members[0].change(change).await,
        ChangeStatus::Approved {
            sends_at: Some(moves_at)
        }
    );
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    assert_eq!(
        world.members[0].change(change).await,
        ChangeStatus::Done { height: None }
    );
    let arrived = the_rest_follows_as_late_money(&mut world, &[0, 1, 2]).await;
    assert!(arrived > 49 * ZEC, "{arrived}");
}

#[tokio::test]
async fn a_payment_that_can_go_out_is_cancelled_by_one_member_while_members_change() {
    let mut world = world((2, 3), 208, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let waiting = world.members[2].pay(25 * ZEC).await.unwrap();
    world.members[1].approve(waiting).await.unwrap();
    assert!(matches!(
        world.members[0].payment(waiting).await,
        PaymentStatus::Waiting { .. }
    ));
    world.chain.mine(1);
    let removed = world.members[2].pk();
    let change = world.members[0].propose(&[removed], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    let tapped = world.members[0]
        .at(async |desk| desk.cancel(&waiting, &mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(tapped, Ok(Cancelled::Asked { .. })), "{tapped:?}");
    world.members[1].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(waiting).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { .. }
    ));
}

#[tokio::test]
async fn a_coin_arriving_between_approvals_of_a_3_of_5_follows_as_late_money() {
    let mut world = world((3, 5), 209, None, &[30 * ZEC]).await;
    let removed = world.members[4].pk();
    let change = world.members[0].propose(&[removed], 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in &mut world.members[0..4] {
        member.ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    world.chain.fund(&world.address, &[ZEC / 100]);
    world.members[1].approve_change(change).await.unwrap();
    world.members[2].approve_change(change).await.unwrap();
    for member in &mut world.members[0..3] {
        assert!(matches!(
            member.approve_change(change).await,
            Err(PayError::AlreadyApproved | PayError::Moved | PayError::MembersChanging)
        ));
    }
    let state = world.members[0].state().await;
    let approvals: Vec<usize> = state
        .change(&change)
        .unwrap()
        .moves
        .iter()
        .map(|moves| moves.approvers.len())
        .collect();
    assert_eq!(approvals, [3]);
    world.chain.mine(1);
    assert!(matches!(
        world.members[3].change(change).await,
        ChangeStatus::Done { .. }
    ));
    world.chain.mine(30);
    let arrived = the_rest_follows_as_late_money(&mut world, &[0, 1, 2]).await;
    assert!(arrived > 30 * ZEC, "{arrived}");
}

#[tokio::test]
async fn the_log_key_goes_once_from_each_member_to_each_other() {
    let mut world = world((2, 3), 210, None, &[30 * ZEC]).await;
    let removed = world.members[2].pk();
    let change = world.members[0].propose(&[removed], 0, 2).await.unwrap();
    world.members[0].sync().await;
    let to = world.members[0].pk();
    let again = |sealed: u8| VaultEvent::ChangeKey {
        change,
        keys: vec![(to, vec![sealed; 40])],
    };
    world.members[1].log(&again(1)).await.unwrap();
    assert!(matches!(
        world.members[1].log(&again(2)).await,
        Err(NodeError::Invalid(_))
    ));
    let state = world.members[0].state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    assert_eq!(formed.sent_again.len(), 1);
    assert_eq!(formed.sent_again[0].sealed, vec![1; 40]);
}

#[tokio::test]
async fn a_member_proposes_only_so_many_changes_of_one_vault() {
    let mut world = world((2, 3), 211, None, &[30 * ZEC]).await;
    let most = zafe_core::vault::MOST_PROPOSALS_EACH;
    let raise = VaultEvent::SetsUsed { up_to: 1 };
    assert!(matches!(
        world.members[1].log(&raise).await,
        Err(NodeError::Invalid(_))
    ));
    let last = world.members[2].pk();
    for _ in 0..most {
        world.members[0].propose(&[last], 0, 2).await.unwrap();
    }
    assert!(matches!(
        world.members[0].propose(&[last], 1, 2).await,
        Err(PayError::TooManyProposals)
    ));
    let state = world.members[2].state().await;
    assert_eq!(state.changes.len(), most as usize);
    assert_eq!(state.sets_used, most);
    assert_eq!(state.sets_limit(), 3 * most);
}

#[tokio::test]
async fn set_numbers_rise_only_as_far_as_the_earlier_vault_could_have_used_them() {
    let mut world = world((2, 3), 212, None, &[30 * ZEC]).await;
    let (first, last) = (world.members[0].pk(), world.members[2].pk());
    let change = world.members[0].propose(&[last], 0, 2).await.unwrap();
    world.members[0].sync().await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].ready(change).await.unwrap();
    world.members[2].propose(&[first], 0, 2).await.unwrap();
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    world.chain.mine(1);
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    world.members[0].sync().await;
    let state = world.members[0].state().await;
    let limit = 3 * zafe_core::vault::MOST_PROPOSALS_EACH;
    assert_eq!((state.sets_used, state.descriptor.sets_limit), (2, limit));
    let raise = |up_to: u32| VaultEvent::SetsUsed { up_to };
    assert!(matches!(
        world.members[1].log(&raise(limit + 1)).await,
        Err(NodeError::Invalid(_))
    ));
    world.members[1].log(&raise(limit)).await.unwrap();
    let entries = world.members[0].state().await.applied;
    world.members[0].sync().await;
    let state = world.members[0].state().await;
    let fingerprint = member_seed(&world.members[0].id).fingerprint();
    let set = state.vault.set();
    let reach = set + state.keys_ahead.reaches(&fingerprint, set);
    assert_eq!(reach, limit + zafe_bonsai::keys::SETS_AHEAD);
    assert!(state.applied >= entries + 3, "{}", state.applied - entries);
}

struct Bench {
    chain: zafe_bonsai::chain::Chain<ZafeNetwork>,
    tip: zafe_bonsai::chain::Tip,
    vault: Vault,
    coins: Vec<zafe_bonsai::payment::Coin>,
    book: zafe_bonsai::rules::RuleBook,
    me: zafe_bonsai::keys::MemberKey,
    window: u32,
}

impl Bench {
    async fn of(member: &mut Member, rules: Option<PolicyTerms>, window: u32) -> Self {
        let vault = member.material.descriptor.vault().unwrap();
        Self {
            chain: zafe_bonsai::chain::Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None),
            tip: zafe_bonsai::chain::Tip {
                height: member.chain.height(),
                time_secs: NOW,
            },
            coins: member.at(async |desk| desk.coins_now()).await.unwrap(),
            book: zafe_bonsai::rules::RuleBook::new([1; 32], rules.and_then(|rules| rules.rules())),
            me: vault.own_key(&member_seed(&member.id)).unwrap(),
            vault,
            window,
        }
    }

    fn view(&self) -> zafe_bonsai::check::View<'_, ZafeNetwork> {
        zafe_bonsai::check::View {
            chain: &self.chain,
            tip: self.tip,
            wait_from: self.tip.height,
            known_to: zafe_bonsai::spending::KnownTo(self.tip.height),
            unread: None,
            now_secs: NOW,
            vault: &self.vault,
            current: &self.vault,
            past: &[],
            me: self.me,
            coins: &self.coins,
            received: &self.coins,
            nullifiers: &[],
            rules: &self.book,
            left: &[],
            live: &[],
            ended: &[],
            window: self.window,
        }
    }
}

fn paid(amount: u64) -> zafe_bonsai::payment::Payee {
    zafe_bonsai::payment::Payee {
        address: payee(amount).address,
        amount,
        memo: None,
    }
}

async fn log_a_set(
    member: &mut Member,
    change: [u8; 32],
    window: u32,
    keep_out: &[zafe_bonsai::spending::CoinId],
) -> TxId {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let mut bench = Bench::of(member, None, window).await;
    bench.coins.retain(|coin| !keep_out.contains(&coin.id));
    let timing = Timing {
        tip: bench.tip,
        window,
        delay: None,
    };
    let to = formed.next.vault();
    let proposal = propose_transfer(
        &bench.chain,
        &bench.vault,
        to,
        &bench.coins,
        &timing,
        &mut zrng(),
    )
    .unwrap();
    let seed = member_seed(&member.id);
    let pczts = vec![proposal.pczt];
    let approvals = zafe_bonsai::approve::approve_move(
        &bench.view(),
        &pczts,
        &formed.next,
        &[],
        bench.tip.height,
        &seed,
    )
    .unwrap();
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &bench.vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[proposal.id],
    )
    .unwrap();
    let event = VaultEvent::ChangeMove {
        change,
        pczts,
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    };
    member.log(&event).await.unwrap();
    proposal.id
}

async fn sign_in_secret(member: &mut Member, id: TxId, amount: u64) -> Vec<u8> {
    let logged = member.state().await.payment(&id).unwrap().clone();
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let theirs = zafe_bonsai::approve::approve(
        &bench.view(),
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&[paid(amount)]),
        &[],
        &member_seed(&member.id),
    )
    .unwrap();
    let mut approvals = logged.approvals.clone();
    approvals.push(theirs);
    let pczt = zafe_bonsai::Pczt::parse(&logged.pczt).unwrap();
    zafe_bonsai::approve::finish(&pczt, &bench.vault, &approvals, None, &mut zrng())
        .unwrap()
        .bytes
}

async fn waits_as_short_as_it_can(member: &mut Member, amount: u64) -> TxId {
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let coin = *bench.coins.iter().max_by_key(|coin| coin.value).unwrap();
    let timing = Timing {
        tip: zafe_bonsai::chain::Tip {
            height: bench.tip.height + 20 - zafe_bonsai::rules::APPROVAL_BLOCKS,
            ..bench.tip
        },
        window: 7 * DAY,
        delay: Some(Delay::OneDay),
    };
    let proposal = zafe_bonsai::payment::propose_payment(
        &bench.chain,
        &bench.vault,
        &[],
        &[coin],
        &[paid(amount)],
        &timing,
        &mut zrng(),
    )
    .unwrap();
    let cancel = zafe_bonsai::payment::propose_cancel(
        &bench.chain,
        &bench.vault,
        &proposal.coins,
        &bench.coins,
        bench.tip,
        proposal.expiry - bench.tip.height,
        &mut zrng(),
    )
    .unwrap();
    let event = VaultEvent::Payment {
        pczt: proposal.pczt,
        purpose: Purpose::Pay(vec![payee(amount)]),
        replaces: Vec::new(),
        cancel: Some(cancel.pczt),
        at: NOW,
    };
    member.log(&event).await.unwrap();
    approve_with_other_software(member, proposal.id, amount).await;
    proposal.id
}

async fn approve_with_other_software(member: &mut Member, id: TxId, amount: u64) {
    let logged = member.state().await.payment(&id).unwrap().clone();
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let both = zafe_bonsai::approve::approve_with_cancel(
        &bench.view(),
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&[paid(amount)]),
        &[],
        &logged.cancel.as_ref().unwrap().pczt,
        &member_seed(&member.id),
    )
    .unwrap();
    let event = VaultEvent::Approval {
        record: logged.record,
        approval: both.payment.encode(),
        cancel: Some(both.cancel.encode()),
        at: NOW,
    };
    member.log(&event).await.unwrap();
}

async fn send_bytes(chain: &TestChain, bytes: &[u8]) -> bool {
    use zafe_core::chain_access::ChainServer;
    chain.clone().send(bytes).await.is_ok()
}

#[tokio::test]
async fn review3_a_payment_that_goes_out_before_the_approved_move_can_be_cancelled() {
    let mut world = world((3, 5), 301, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let leaving = [world.members[3].pk(), world.members[4].pk()];
    let change = world.members[0].propose(&leaving, 0, 3).await.unwrap();
    world.members[0].sync().await;
    for member in &mut world.members[0..3] {
        member.ready(change).await.unwrap();
    }
    world.members[0].approve_change(change).await.unwrap();
    world.chain.mine(1);
    let theirs = waits_as_short_as_it_can(&mut world.members[3], 25 * ZEC).await;
    world.members[1].approve(theirs).await.unwrap();
    let in_secret = sign_in_secret(&mut world.members[4], theirs, 25 * ZEC).await;
    world.members[1].approve_change(change).await.unwrap();
    world.members[2].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    let state = world.members[0].state().await;
    let pays_at = state.payment(&theirs).unwrap().live.expiry - zafe_bonsai::rules::SEND_BLOCKS;
    let mut taps = Vec::new();
    for member in [2, 1, 0] {
        let tapped = world.members[member]
            .at(async |desk| desk.cancel(&theirs, &mut rng()).await)
            .await
            .unwrap();
        taps.push(format!("{tapped:?}"));
    }
    for member in &mut world.members[0..3] {
        member.sync().await;
    }
    world.chain.mine_to(pays_at);
    for member in &mut world.members[0..3] {
        member.sync().await;
    }
    let sent = send_bytes(&world.chain, &in_secret).await;
    world.chain.mine(1);
    let status = world.members[0].payment(theirs).await;
    let height = world.chain.height();
    assert!(
        !matches!(status, PaymentStatus::Mined { .. }),
        "taps {taps:?}; sent {sent}; {status:?} at {height}, {} blocks before the move",
        moves_at - height
    );
}

#[tokio::test]
async fn review3_a_move_only_one_member_wants_doesnt_stop_a_cancel() {
    let mut world = world((2, 3), 302, Some(policy()), &[30 * ZEC]).await;
    let payment = world.members[0].pay(20 * ZEC).await.unwrap();
    let in_secret = sign_in_secret(&mut world.members[1], payment, 20 * ZEC).await;
    let other = world.members[2].pk();
    let change = world.members[1].propose(&[other], 0, 2).await.unwrap();
    world.members[1].sync().await;
    log_a_set(&mut world.members[1], change, 400_000_000, &[]).await;
    let tapped = world.members[0]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap();
    for _ in 0..2 {
        world.members[2].sync().await;
        world.members[0].sync().await;
    }
    let state = world.members[0].state().await;
    let pays_at = state.payment(&payment).unwrap().live.expiry - zafe_bonsai::rules::SEND_BLOCKS;
    world.chain.mine_to(pays_at);
    let sent = send_bytes(&world.chain, &in_secret).await;
    world.chain.mine(1);
    let status = world.members[0].payment(payment).await;
    assert!(
        !matches!(status, PaymentStatus::Mined { .. }),
        "tap {tapped:?}; sent {sent}; {status:?}; the move: {:?}",
        world.members[0].change(change).await
    );
}

#[tokio::test]
async fn review3_a_move_only_one_member_wants_stops_cancels_for_a_year() {
    let mut world = world((2, 3), 303, Some(policy()), &[30 * ZEC]).await;
    let other = world.members[2].pk();
    let change = world.members[1].propose(&[other], 0, 2).await.unwrap();
    world.members[1].sync().await;
    log_a_set(&mut world.members[1], change, 400_000_000, &[]).await;
    world.chain.mine(365 * DAY);
    let payment = world.members[0].pay(20 * ZEC).await.unwrap();
    let tapped = world.members[0]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap();
    assert!(tapped.is_ok(), "{tapped:?}");
}

async fn agree(world: &mut World, change: [u8; 32], stay: &[usize]) {
    world.members[stay[0]].sync().await;
    for member in stay {
        world.members[*member].ready(change).await.unwrap();
    }
}

async fn at_the_old_address(world: &mut World) -> String {
    let late = late(&mut world.members[0]).await;
    let moved = world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap();
    format!(
        "at the old address {late:?}, moving it: {moved:?}, in the new vault {}",
        world.members[0].total().await
    )
}

#[tokio::test]
async fn review3_a_payment_being_cancelled_doesnt_strand_its_coin() {
    let mut world = world((3, 4), 304, Some(policy()), &[100 * ZEC, 40 * ZEC]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    world.members[1]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    for member in 0..3 {
        if let Err(error) = world.members[member].approve_change(change).await {
            assert!(matches!(error, PayError::PaymentsInTheWay(_)), "{error:?}");
            return;
        }
        world.chain.mine(1);
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    panic!("{}", at_the_old_address(&mut world).await);
}

#[tokio::test]
async fn review3_a_coin_there_before_the_last_approvals_isnt_stranded() {
    let mut world = world((3, 4), 305, None, &[40 * ZEC]).await;
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    world.members[0].approve_change(change).await.unwrap();
    for member in &mut world.members[1..3] {
        member.sync().await;
    }
    world.chain.fund(&world.address, &[100 * ZEC]);
    world.chain.mine(1000);
    for member in &mut world.members[1..3] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    if !matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { .. }
    ) {
        return;
    }
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    panic!("{}", at_the_old_address(&mut world).await);
}

#[tokio::test]
async fn review3_a_paid_payments_change_isnt_stranded_by_a_set_logged_before() {
    let mut world = world((3, 4), 306, None, &[100 * ZEC, 40 * ZEC]).await;
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    let payment = world.members[0].pay(5 * ZEC).await.unwrap();
    for member in &mut world.members[1..3] {
        member.approve(payment).await.unwrap();
    }
    let state = world.members[3].state().await;
    let coins = state.payment(&payment).unwrap().live.coins.clone();
    log_a_set(&mut world.members[3], change, DAY, &coins).await;
    for member in &mut world.members[0..3] {
        let refused = member.approve_change(change).await;
        assert!(
            matches!(refused, Err(PayError::PaymentsInTheWay(_))),
            "{refused:?}"
        );
    }
    world.chain.mine(32);
    let views = world.members[0]
        .at(async |desk| zafe_core::overview::changes_of(desk).await)
        .await
        .unwrap()
        .unwrap();
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    if !matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { .. }
    ) {
        return;
    }
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    panic!(
        "screen before approving: moving {}, stuck {}; {}",
        views[0].moving,
        views[0].stuck_if_approved,
        at_the_old_address(&mut world).await
    );
}

#[tokio::test]
async fn review3_a_second_change_doesnt_strand_what_waits_at_the_first_address() {
    let mut world = world((3, 4), 307, Some(policy()), &[100 * ZEC, 40 * ZEC]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    for member in &mut world.members[1..3] {
        member.approve(payment).await.unwrap();
    }
    let PaymentStatus::Waiting { sends_at: pays_at } = world.members[0].payment(payment).await
    else {
        panic!("the payment waits");
    };
    world.chain.mine(1);
    let last = world.members[3].pk();
    let first = world.members[0].propose(&[last], 0, 2).await.unwrap();
    agree(&mut world, first, &[0, 1, 2]).await;
    for member in &mut world.members[0..3] {
        member.approve_change(first).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(first).await
    else {
        panic!("the move waits");
    };
    for height in [pays_at, moves_at] {
        world.chain.mine_to(height);
        world.members[1].sync().await;
        world.chain.mine(1);
    }
    for member in &mut world.members[0..3] {
        assert!(member.follow().await.unwrap());
    }
    let before = late(&mut world.members[0]).await;
    assert!(matches!(before[..], [(_, 3, 3)]), "{before:?}");
    let next = world.members[2].pk();
    let second = world.members[0].propose(&[next], 0, 2).await.unwrap();
    agree(&mut world, second, &[0, 1]).await;
    let view = view_of(&mut world.members[0], second).await;
    let warned: Vec<(u64, usize, u8)> = view
        .stuck_at_earlier
        .iter()
        .map(|late| (late.amount, late.holders, late.required))
        .collect();
    assert_eq!(warned, [(before[0].0, 2, 3)]);
    assert_eq!(view.in_the_way.items, []);
    assert_eq!(
        (view.stuck_if_approved, view.late_coins_can_follow),
        (0, true)
    );
    world.chain.fund(&world.address, &[2 * ZEC]);
    let grown = before[0].0 + 2 * ZEC;
    let asked_again = world.members[0]
        .at(async |desk| {
            desk.approve_change_seeing(&second, before[0].0, &mut rng())
                .await
        })
        .await
        .unwrap();
    assert!(
        matches!(asked_again, Err(PayError::StuckAtOldAddresses { now }) if now == grown),
        "{asked_again:?}"
    );
    for member in &mut world.members[0..2] {
        member
            .at(async |desk| desk.approve_change_seeing(&second, grown, &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(second).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    assert!(world.members[0].total().await > 39 * ZEC);
    let overview = world.members[0]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap()
        .unwrap();
    let stuck: Vec<(u64, usize, u8)> = overview
        .stuck
        .iter()
        .map(|late| (late.amount, late.holders, late.required))
        .collect();
    assert_eq!(stuck, [(grown, 2, 3)]);
}

#[tokio::test]
async fn review3_two_leavers_cant_keep_every_set_from_its_last_approval() {
    let mut world = world((3, 5), 308, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let leaving = [world.members[3].pk(), world.members[4].pk()];
    let change = world.members[0].propose(&leaving, 0, 3).await.unwrap();
    agree(&mut world, change, &[0, 1, 2]).await;
    let start = world.chain.height();
    let mut seen = Vec::new();
    for tap in 0..12 {
        let honest = tap % 3;
        let tapped = world.members[honest].approve_change(change).await;
        let state = world.members[0].state().await;
        let sets: Vec<usize> = state
            .change(&change)
            .unwrap()
            .moves
            .iter()
            .map(|moves| moves.approvers.len())
            .collect();
        seen.push(format!("{honest}: {:?} {sets:?}", tapped.is_ok()));
        world.chain.mine(1);
        if let ChangeStatus::Approved {
            sends_at: Some(moves_at),
        } = world.members[0].change(change).await
        {
            world.chain.mine_to(moves_at);
            for member in &mut world.members[0..3] {
                member.sync().await;
            }
            world.chain.mine(31);
            assert!(matches!(
                world.members[0].change(change).await,
                ChangeStatus::Done { .. }
            ));
            let arrived = the_rest_follows_as_late_money(&mut world, &[0, 1, 2]).await;
            assert!(arrived > 49 * ZEC, "{arrived}: {seen:#?}");
            return;
        }
        let theirs = waits_as_short_as_it_can(&mut world.members[3], ZEC).await;
        approve_with_other_software(&mut world.members[4], theirs, ZEC).await;
        ask_to_cancel(&mut world.members[4], theirs).await;
        seen.push("their payment and its cancel".into());
    }
    panic!(
        "never approved in {} blocks: {seen:#?}",
        world.chain.height() - start
    );
}

#[tokio::test]
async fn review3_control_without_their_move_the_same_cancel_works() {
    let mut world = world((2, 3), 309, Some(policy()), &[30 * ZEC]).await;
    let payment = world.members[0].pay(20 * ZEC).await.unwrap();
    let in_secret = sign_in_secret(&mut world.members[1], payment, 20 * ZEC).await;
    world.members[0]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[2].sync().await;
    world.chain.mine(1);
    let state = world.members[0].state().await;
    let pays_at = state.payment(&payment).unwrap().live.expiry - zafe_bonsai::rules::SEND_BLOCKS;
    world.chain.mine_to(pays_at);
    assert!(!send_bytes(&world.chain, &in_secret).await);
    assert!(matches!(
        world.members[0].payment(payment).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}

#[tokio::test]
async fn one_leaver_holds_up_a_change_that_keeps_too_few_old_members_and_strands_nothing() {
    let mut world = world((3, 4), 216, Some(policy()), &[60 * ZEC, 40 * ZEC]).await;
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    let mut taps = 0;
    for round in 0..3 {
        let theirs = world.members[3].pay(15 * ZEC).await.unwrap();
        ask_to_cancel(&mut world.members[3], theirs).await;
        let held_up = world.members[0].approve_change(change).await;
        assert!(
            matches!(&held_up, Err(PayError::PaymentsInTheWay(found)) if found.payments() == [theirs]),
            "round {round}: {held_up:?}"
        );
        for member in &mut world.members[0..3] {
            member.sync().await;
        }
        world.chain.mine(1);
        assert!(matches!(
            world.members[0].payment(theirs).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
        world.chain.mine(28);
        assert!(world.members[0].approve_change(change).await.is_err());
        world.chain.mine(2);
        for member in &mut world.members[0..3] {
            member.approve_change(change).await.unwrap();
            taps += 1;
        }
        assert!(matches!(
            world.members[0].change(change).await,
            ChangeStatus::Approved { .. }
        ));
        let again = world.members[3].pay(15 * ZEC).await;
        assert!(matches!(again, Err(PayError::MembersChanging)));
        let mut logged = None;
        for coin in 0..8 {
            if logged.is_none() {
                logged = their_payment(&mut world.members[3], 11 * ZEC, coin).await;
            }
        }
        let theirs = logged.unwrap();
        ask_to_cancel(&mut world.members[3], theirs).await;
        for member in &mut world.members[0..3] {
            member.sync().await;
        }
        world.chain.mine(31);
        assert_eq!(world.members[0].change(change).await, ChangeStatus::Lapsed);
    }
    assert_eq!(taps, 9);
    assert!(world.members[0].total().await > 99 * ZEC);
    assert_eq!(late(&mut world.members[0]).await, []);
}

async fn approved_and_mined(world: &mut World, change: [u8; 32], approvers: &[usize]) {
    for member in approvers {
        world.members[*member].approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[approvers[0]].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[approvers[0]].sync().await;
    world.chain.mine(1);
}

#[tokio::test]
async fn the_others_remove_a_member_who_stalls_alone_and_then_finish() {
    let mut world = world((3, 5), 217, Some(policy()), &[60 * ZEC, 40 * ZEC]).await;
    let pk = |world: &World, member: usize| world.members[member].pk();
    let three = [pk(&world, 2), pk(&world, 3), pk(&world, 4)];
    let wanted = world.members[0].propose(&three, 0, 2).await.unwrap();
    agree(&mut world, wanted, &[0, 1]).await;
    let theirs = world.members[4].pay(15 * ZEC).await.unwrap();
    ask_to_cancel(&mut world.members[4], theirs).await;
    assert!(matches!(
        world.members[0].approve_change(wanted).await,
        Err(PayError::PaymentsInTheWay(_))
    ));

    let staller = [pk(&world, 4)];
    let alone = world.members[0].propose(&staller, 0, 3).await.unwrap();
    agree(&mut world, alone, &[0, 1, 2, 3]).await;
    for member in &mut world.members[0..3] {
        member.approve_change(alone).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(alone).await
    else {
        panic!("the move waits");
    };
    let mut again = None;
    for coin in 0..8 {
        if again.is_none() {
            again = their_payment(&mut world.members[4], 11 * ZEC, coin).await;
        }
    }
    ask_to_cancel(&mut world.members[4], again.unwrap()).await;
    for member in &mut world.members[0..4] {
        member.sync().await;
    }
    world.chain.mine_to(moves_at);
    world.members[0].sync().await;
    world.chain.mine(31);
    assert!(matches!(
        world.members[0].change(alone).await,
        ChangeStatus::Done { .. }
    ));
    let arrived = the_rest_follows_as_late_money(&mut world, &[0, 1, 2, 3]).await;
    assert!(arrived > 99 * ZEC, "{arrived}");
    world.chain.mine(31);

    let two = [pk(&world, 2), pk(&world, 3)];
    let last = world.members[0].propose(&two, 0, 2).await.unwrap();
    agree(&mut world, last, &[0, 1]).await;
    approved_and_mined(&mut world, last, &[0, 1, 2]).await;
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    assert!(world.members[0].total().await > 99 * ZEC);
    assert_eq!(late(&mut world.members[0]).await, []);
    assert_eq!(world.members[0].material.descriptor.members.len(), 2);
}

#[tokio::test]
async fn too_many_coins_are_combined_and_then_the_change_goes_ahead() {
    let coins = [ZEC; 40];
    let mut world = world((3, 4), 218, None, &coins).await;
    world.chain.mine(31);
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let refused = world.members[0].propose(&leaving, 0, 2).await;
    let Err(PayError::PaymentsInTheWay(found)) = refused else {
        panic!("{refused:?}");
    };
    assert_eq!(
        (found.payments().len(), found.too_many_coins()),
        (0, 28 * ZEC)
    );
    let combined = world.members[0]
        .at(async |desk| desk.combine_coins(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(combined.len(), 4);
    for id in &combined {
        for member in &mut world.members[1..3] {
            member.approve(*id).await.unwrap();
        }
    }
    world.chain.mine(1);
    let held_up = world.members[0].propose(&leaving, 0, 2).await;
    assert!(
        matches!(&held_up, Err(PayError::PaymentsInTheWay(found)) if found.payments().len() == 4),
        "{held_up:?}"
    );
    world.chain.mine(30);
    let left = world.members[0]
        .at(async |desk| desk.coins_now())
        .await
        .unwrap();
    assert_eq!(left.len(), 4);
    assert!(world.members[0].total().await > 39 * ZEC);
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    assert!(until_done(&mut world, change, &[0, 1, 2]).await);
    assert_eq!(left_at_old_addresses(&mut world, &[0, 1]).await, 0);
    assert!(world.members[0].total().await > 39 * ZEC);
}

async fn view_of(member: &mut Member, change: [u8; 32]) -> zafe_core::overview::ChangeView {
    member
        .at(async |desk| zafe_core::overview::changes_of(desk).await)
        .await
        .unwrap()
        .unwrap()
        .into_iter()
        .find(|view| view.id == change)
        .unwrap()
}

async fn preview(member: &mut Member, leaving: &[[u8; 32]], threshold: u16) -> ChangePreview {
    let request = ChangeRequest {
        leaving: leaving.to_vec(),
        joining: 0,
        threshold,
    };
    member
        .at(async |desk| desk.preview_change(&request))
        .await
        .unwrap()
        .unwrap()
}

#[tokio::test]
async fn what_is_in_the_way_is_listed_with_its_state_and_the_block_it_clears_at() {
    let mut world = world((3, 4), 219, Some(policy()), &[100 * ZEC]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    for member in &mut world.members[1..3] {
        member.approve(payment).await.unwrap();
    }
    let two = [world.members[2].pk(), world.members[3].pk()];
    let one = [world.members[3].pk()];
    let mild = preview(&mut world.members[0], &one, 3).await;
    assert!(mild.late_coins_can_follow && mild.everyone_must_approve);
    assert_eq!(
        (mild.stuck_if_approved, mild.in_the_way.items.len()),
        (0, 0)
    );
    assert_eq!(mild.wait_blocks, zafe_bonsai::rules::APPROVAL_BLOCKS + DAY);
    let items = async |member: &mut Member| preview(member, &two, 2).await.in_the_way.items;
    let before = preview(&mut world.members[0], &two, 2).await;
    assert!(!before.late_coins_can_follow && before.everyone_must_approve);
    let [item] = &before.in_the_way.items[..] else {
        panic!("{:?}", before.in_the_way);
    };
    assert_eq!(
        (
            item.kind,
            item.payment,
            item.amount,
            item.state,
            item.clear_at
        ),
        (
            BlockerKind::Payment,
            Some(payment),
            100 * ZEC,
            BlockerState::CanGoOut,
            None
        )
    );
    world.members[3]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let asked = items(&mut world.members[0]).await;
    assert_eq!(asked[0].state, BlockerState::BeingCancelled);
    world.members[0].sync().await;
    world.chain.mine(1);
    let settling = items(&mut world.members[0]).await;
    let clear_at = settling[0].clear_at.unwrap();
    assert_eq!(settling[0].state, BlockerState::Settling);
    assert_eq!(clear_at, world.chain.height() + 30);
    world.chain.mine_to(clear_at - 1);
    assert_eq!(items(&mut world.members[0]).await.len(), 1);
    world.chain.mine(1);
    assert_eq!(items(&mut world.members[0]).await, []);
}

#[tokio::test]
async fn the_view_says_when_the_switch_is_possible_and_a_rival_offers_nothing() {
    let mut world = world((2, 3), 220, None, &[30 * ZEC]).await;
    let (first, last) = (world.members[0].pk(), world.members[2].pk());
    let change = world.members[0].propose(&[last], 0, 2).await.unwrap();
    let rival = world.members[2].propose(&[first], 0, 2).await.unwrap();
    world.members[2].sync().await;
    world.members[2].ready(rival).await.unwrap();
    world.members[1].ready(rival).await.unwrap();
    assert_eq!(
        view_of(&mut world.members[1], rival).await.action,
        zafe_core::overview::ChangeAction::Approve
    );
    agree(&mut world, change, &[0, 1]).await;
    assert_eq!(
        view_of(&mut world.members[1], rival).await.action,
        zafe_core::overview::ChangeAction::SaveAndBackUp
    );
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    let ChangeStatus::Done { height: Some(done) } = world.members[0].change(change).await else {
        panic!("the move is mined");
    };
    let view = view_of(&mut world.members[0], change).await;
    assert_eq!((view.can_follow, view.follows_at), (false, Some(done + 30)));
    assert_eq!(
        view_of(&mut world.members[1], rival).await.action,
        zafe_core::overview::ChangeAction::Nothing
    );
    world.chain.mine_to(done + 30);
    assert!(view_of(&mut world.members[0], change).await.can_follow);
    assert!(!view_of(&mut world.members[2], change).await.can_follow);
}

#[tokio::test]
async fn late_money_says_who_can_sign_and_which_payment_moves_it() {
    let mut world = world((2, 3), 221, None, &[30 * ZEC]).await;
    let (change, joiner, material) = world.replace_the_third(743).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    for member in &mut world.members[0..2] {
        member.sync().await;
    }
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let says = zafe_core::join::what_the_room_says(&joiner.relay, &joiner.id, &joiner.invite)
        .await
        .unwrap();
    assert!(says.is_done && says.over.is_empty() && says.done.len() == 2);
    let mut dana = joiner.settle(material, &world.chain);
    assert!(dana.at(async |desk| desk.is_in_effect()).await.unwrap());
    world.chain.fund(&world.address, &[5 * ZEC]);
    let facts = async |member: &mut Member| {
        let late = member
            .at(async |desk| desk.late_coins())
            .await
            .unwrap()
            .unwrap();
        (late[0].can_sign, late[0].move_payment, late[0].holders)
    };
    assert_eq!(facts(&mut world.members[0]).await, (true, None, 2));
    assert_eq!(facts(&mut dana).await, (false, None, 2));
    let asked = dana
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap();
    assert!(matches!(asked, Err(PayError::TooFewOldKeys)), "{asked:?}");
    world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let (_, moving, _) = facts(&mut world.members[1]).await;
    assert!(moving.is_some());
    assert_eq!(facts(&mut dana).await.1, moving);
}

#[tokio::test]
async fn a_lapsed_change_with_a_new_member_is_approved_again_or_put_away() {
    let mut world = world((2, 3), 222, Some(policy()), &[30 * ZEC]).await;
    let (change, _joiner, _) = world.replace_the_third(744).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    let early = world.members[1]
        .at(async |desk| desk.put_away(&change))
        .await
        .unwrap();
    assert!(early.is_err());
    world
        .chain
        .mine_to(moves_at + zafe_bonsai::rules::SEND_BLOCKS + 31);
    assert_eq!(world.members[0].change(change).await, ChangeStatus::Lapsed);
    let view = view_of(&mut world.members[0], change).await;
    assert_eq!(view.action, zafe_core::overview::ChangeAction::Approve);
    assert!(!view.was_called_off && !view.is_put_away);
    world.members[0].approve_change(change).await.unwrap();
    world.members[1]
        .at(async |desk| desk.put_away(&change))
        .await
        .unwrap()
        .unwrap();
    assert!(view_of(&mut world.members[1], change).await.is_put_away);
    assert!(!view_of(&mut world.members[0], change).await.is_put_away);
}

#[tokio::test]
async fn a_signer_compares_words_after_the_new_vault_was_formed() {
    let mut world = world((2, 3), 223, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 745);
    world.compare(change, &[0], &joiner).await;
    let material = world.admit(0, &joiner).await;
    world.members[0].ready(change).await.unwrap();
    world.members[1].sync().await;
    assert_eq!(world.members[1].words_with(change, joiner.pk()).await, None);
    assert!(matches!(
        world.members[1].approve_change(change).await,
        Err(PayError::WordsNotConfirmed(_) | PayError::NotReady { .. } | PayError::SaveFirst)
    ));
    world.compare(change, &[1], &joiner).await;
    let progress = joiner
        .step(&joiner.words_with(world.members[0].pk()).await.unwrap())
        .await
        .unwrap();
    let JoinProgress::Formed {
        words,
        material: again,
    } = progress
    else {
        panic!("the new vault is formed");
    };
    assert!(words.iter().all(|peer| peer.words.is_some()));
    assert_eq!(again.descriptor, material.descriptor);
    world.members[1].ready(change).await.unwrap();
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { .. }
    ));
}

#[tokio::test]
async fn a_new_members_phone_knows_it_isnt_a_signer_yet_and_when_the_change_is_over() {
    let mut world = world((2, 3), 224, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    assert_eq!(invite.policy, Some(policy()));
    let joiner = Newcomer::new(&world.relay, &invite, 746);
    world.compare(change, &[0, 1], &joiner).await;
    let material = world.admit(0, &joiner).await;
    let said = async |joiner: &Newcomer| {
        zafe_core::join::what_the_room_says(&joiner.relay, &joiner.id, &joiner.invite)
            .await
            .unwrap()
            .over
    };
    assert_eq!(said(&joiner).await, Vec::<[u8; 32]>::new());
    world.members[0]
        .at(async |desk| desk.take_back_change(&change, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[0].sync().await;
    world.members[1].sync().await;
    assert_eq!(
        said(&joiner).await,
        [world.members[0].pk(), world.members[1].pk()]
    );
    let mut dana = joiner.settle(material, &world.chain);
    let in_effect = dana.at(async |desk| desk.is_in_effect()).await.unwrap();
    assert!(!in_effect);
    let old = world.members[0]
        .at(async |desk| desk.is_in_effect())
        .await
        .unwrap();
    assert!(old);
}

async fn their_payment(member: &mut Member, amount: u64, coin: usize) -> Option<TxId> {
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let coin = *bench.coins.get(coin % bench.coins.len().max(1))?;
    let timing = Timing {
        tip: zafe_bonsai::chain::Tip {
            height: bench.tip.height + 20 - zafe_bonsai::rules::APPROVAL_BLOCKS,
            ..bench.tip
        },
        window: 7 * DAY,
        delay: Some(Delay::OneDay),
    };
    let proposal = zafe_bonsai::payment::propose_payment(
        &bench.chain,
        &bench.vault,
        &[],
        &[coin],
        &[paid(amount)],
        &timing,
        &mut zrng(),
    )
    .ok()?;
    let cancel = zafe_bonsai::payment::propose_cancel(
        &bench.chain,
        &bench.vault,
        &proposal.coins,
        &bench.coins,
        bench.tip,
        proposal.expiry - bench.tip.height,
        &mut zrng(),
    )
    .ok()?;
    let event = VaultEvent::Payment {
        pczt: proposal.pczt,
        purpose: Purpose::Pay(vec![payee(amount)]),
        replaces: Vec::new(),
        cancel: Some(cancel.pczt),
        at: NOW,
    };
    member.log(&event).await.ok()?;
    their_approval(member, proposal.id).await;
    Some(proposal.id)
}

fn amount_of(logged: &zafe_core::vault::LoggedPayment) -> Option<u64> {
    match &logged.purpose {
        Purpose::Pay(payees) if payees.len() == 1 => Some(payees[0].amount),
        _ => None,
    }
}

async fn their_approval(member: &mut Member, id: TxId) -> Option<()> {
    let logged = member.state().await.payment(&id)?.clone();
    let amount = amount_of(&logged)?;
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let both = zafe_bonsai::approve::approve_with_cancel(
        &bench.view(),
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&[paid(amount)]),
        &[],
        &logged.cancel.as_ref()?.pczt,
        &member_seed(&member.id),
    )
    .ok()?;
    let event = VaultEvent::Approval {
        record: logged.record,
        approval: both.payment.encode(),
        cancel: Some(both.cancel.encode()),
        at: NOW,
    };
    member.log(&event).await.ok().map(drop)
}

async fn their_secret_signature(member: &mut Member, id: TxId) -> Option<Vec<u8>> {
    let logged = member.state().await.payment(&id)?.clone();
    let amount = amount_of(&logged)?;
    let bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let theirs = zafe_bonsai::approve::approve(
        &bench.view(),
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&[paid(amount)]),
        &[],
        &member_seed(&member.id),
    )
    .ok()?;
    let mut approvals = logged.approvals.clone();
    approvals.push(theirs);
    let pczt = zafe_bonsai::Pczt::parse(&logged.pczt).ok()?;
    zafe_bonsai::approve::finish(&pczt, &bench.vault, &approvals, None, &mut zrng())
        .ok()
        .map(|finished| finished.bytes)
}

async fn their_set(member: &mut Member, change: [u8; 32]) -> Option<TxId> {
    let state = member.state().await;
    let formed = state.change(&change)?.formed.clone()?;
    let mut bench = Bench::of(member, None, DAY).await;
    let tip = bench.tip.height;
    bench.coins.retain(|coin| coin.height + 30 <= tip);
    let timing = Timing {
        tip: bench.tip,
        window: DAY,
        delay: None,
    };
    let to = formed.next.vault();
    let proposal = propose_transfer(
        &bench.chain,
        &bench.vault,
        to,
        &bench.coins,
        &timing,
        &mut zrng(),
    )
    .ok()?;
    let seed = member_seed(&member.id);
    let pczts = vec![proposal.pczt];
    let approvals =
        zafe_bonsai::approve::approve_move(&bench.view(), &pczts, &formed.next, &[], tip, &seed)
            .ok()?;
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &bench.vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[proposal.id],
    )
    .ok()?;
    let event = VaultEvent::ChangeMove {
        change,
        pczts,
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    };
    member.log(&event).await.ok().map(|_| proposal.id)
}

async fn until_done(world: &mut World, change: [u8; 32], approvers: &[usize]) -> bool {
    for _ in 0..3 {
        for member in approvers {
            let _ = world.members[*member].approve_change(change).await;
        }
        if let ChangeStatus::Approved { sends_at } =
            world.members[approvers[0]].change(change).await
        {
            if let Some(at) = sends_at.filter(|at| *at > world.chain.height()) {
                world.chain.mine_to(at);
            }
            for member in approvers {
                world.members[*member].sync().await;
            }
        }
        world.chain.mine(31);
        for member in approvers {
            world.members[*member].sync().await;
        }
        let status = world.members[approvers[0]].change(change).await;
        if matches!(status, ChangeStatus::Done { .. }) {
            return true;
        }
    }
    false
}

async fn left_at_old_addresses(world: &mut World, stay: &[usize]) -> u64 {
    for member in stay {
        assert!(world.members[*member].follow().await.unwrap());
    }
    for member in stay {
        let _ = world.members[*member]
            .at(async |desk| desk.move_late_coins(&mut rng()).await)
            .await
            .unwrap();
    }
    world.chain.mine(1);
    late(&mut world.members[stay[0]])
        .await
        .iter()
        .map(|(amount, _, _)| amount)
        .sum()
}

async fn a_cancel_at_the_worst_moment(seed: u64, dice: &mut StdRng) {
    let (required, members) = [(2u16, 3usize), (3, 5)][dice.gen_range(0..2)];
    let honest: Vec<usize> = (0..members + 1 - usize::from(required)).collect();
    let coins: Vec<u64> = (0..dice.gen_range(2..4))
        .map(|_| dice.gen_range(25..60) * ZEC)
        .collect();
    let all: u64 = coins.iter().sum();
    let size = (required, members as u16);
    let mut world = world(size, 2000 + seed, Some(policy()), &coins).await;
    let leaving: Vec<[u8; 32]> = (honest.len()..members)
        .map(|member| world.members[member].pk())
        .collect();
    let order = (seed / 3) % 3;
    let amount = dice.gen_range(11..20) * ZEC;
    let mut change = None;
    let mut payment = None;
    let mut secret = None;
    let mut tapped = None;
    let steps: [&str; 4] = match order {
        0 => ["pay", "propose", "approve", "cancel"],
        1 => ["pay", "propose", "cancel", "approve"],
        _ => ["propose", "pay", "cancel", "approve"],
    };
    for step in steps {
        match step {
            "pay" => {
                let id = world.members[0].pay(amount).await.unwrap();
                for member in &mut world.members[1..usize::from(required) - 1] {
                    member.approve(id).await.unwrap();
                }
                secret = their_secret_signature(&mut world.members[members - 1], id).await;
                payment = Some(id);
            }
            "propose" => {
                let id = world.members[0]
                    .propose(&leaving, 0, required)
                    .await
                    .unwrap();
                agree(&mut world, id, &honest).await;
                change = Some(id);
            }
            "approve" => {
                for member in &honest {
                    let _ = world.members[*member].approve_change(change.unwrap()).await;
                }
            }
            _ => {
                world.chain.mine(dice.gen_range(0..40));
                let id = payment.unwrap();
                tapped = Some(
                    world.members[0]
                        .at(async |desk| desk.cancel(&id, &mut rng()).await)
                        .await
                        .unwrap(),
                );
                for _ in 0..2 {
                    for member in &honest {
                        world.members[*member].sync().await;
                    }
                    world.chain.mine(1);
                }
            }
        }
    }
    let (change, payment) = (change.unwrap(), payment.unwrap());
    assert!(
        matches!(tapped, Some(Ok(Cancelled::Asked { .. }))),
        "seed {seed}, order {order}: {tapped:?}"
    );
    let state = world.members[0].state().await;
    let pays_at = state.payment(&payment).unwrap().live.expiry - zafe_bonsai::rules::SEND_BLOCKS;
    world.chain.mine_to(pays_at + dice.gen_range(0..3));
    let sent = send_bytes(&world.chain, &secret.unwrap()).await;
    world.chain.mine(1);
    let paid = world.members[0]
        .at(async |desk| desk.chain().history.mined_at(&payment))
        .await
        .unwrap();
    assert!(
        paid.is_none(),
        "seed {seed}, order {order}: cancelled by its proposer and paid anyway (sent: {sent})"
    );
    assert!(
        until_done(&mut world, change, &honest).await,
        "seed {seed}, order {order}: enough old members stay and the change didn't happen"
    );
    let left = left_at_old_addresses(&mut world, &honest).await;
    let arrived = world.members[0].total().await;
    assert!(
        left == 0 && arrived > all - ZEC,
        "seed {seed}, order {order}: {left} left, {arrived} of {all} arrived"
    );
}

async fn a_coin_between_approvals(seed: u64, dice: &mut StdRng) {
    let members = [4usize, 5][dice.gen_range(0..2)];
    let coins: Vec<u64> = (0..dice.gen_range(1..4))
        .map(|_| dice.gen_range(15..60) * ZEC)
        .collect();
    let mut world = world((3, members as u16), 2000 + seed, None, &coins).await;
    let leaving: Vec<[u8; 32]> = (2..members)
        .map(|member| world.members[member].pk())
        .collect();
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    world.members[0].approve_change(change).await.unwrap();
    for member in &mut world.members[1..3] {
        member.sync().await;
    }
    let arriving = dice.gen_range(3..40) * ZEC;
    world.chain.fund(&world.address, &[arriving]);
    world.chain.mine(dice.gen_range(31..200));
    assert!(
        until_done(&mut world, change, &[1, 2, 0]).await,
        "seed {seed}: the change didn't happen"
    );
    let left = left_at_old_addresses(&mut world, &[0, 1]).await;
    let arrived = world.members[0].total().await;
    assert!(
        left <= arrived / 100,
        "seed {seed}: {left} is stuck at the old address, {arrived} arrived"
    );
}

async fn change_of_our_own_and_a_leavers_set(seed: u64, dice: &mut StdRng) {
    let coins = [dice.gen_range(60..120) * ZEC, dice.gen_range(20..50) * ZEC];
    let mut world = world((3, 4), 2000 + seed, None, &coins).await;
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    world.chain.mine(31);
    let payment = world.members[0]
        .pay(dice.gen_range(2..9) * ZEC)
        .await
        .unwrap();
    for member in &mut world.members[1..3] {
        member.approve(payment).await.unwrap();
    }
    world.chain.mine(1);
    world.chain.mine(dice.gen_range(0..25));
    let theirs = their_set(&mut world.members[3], change).await;
    assert!(
        theirs.is_some(),
        "seed {seed}: the leaver's set wasn't logged"
    );
    for (at, member) in world.members[0..3].iter_mut().enumerate() {
        let early = member.approve_change(change).await;
        assert!(
            matches!(early, Err(PayError::PaymentsInTheWay(_))),
            "seed {seed}: {at} signed while change of our own was shallow: {early:?}"
        );
    }
    world.chain.mine(31);
    assert!(
        until_done(&mut world, change, &[0, 1, 2]).await,
        "seed {seed}: the change didn't happen"
    );
    let left = left_at_old_addresses(&mut world, &[0, 1]).await;
    let arrived = world.members[0].total().await;
    assert!(
        left <= arrived / 100,
        "seed {seed}: {left} is stuck at the old address, {arrived} arrived"
    );
}

#[tokio::test]
async fn seeded_runs_keep_cancels_working_and_strand_nothing() {
    let seeds: u64 = std::env::var("ZAFE_MEMBER_SEEDS")
        .ok()
        .and_then(|seeds| seeds.parse().ok())
        .unwrap_or(7);
    let first: u64 = std::env::var("ZAFE_MEMBER_FIRST_SEED")
        .ok()
        .and_then(|seed| seed.parse().ok())
        .unwrap_or(0);
    for seed in first..first + seeds {
        let mut dice = StdRng::seed_from_u64(seed);
        match seed % 7 {
            0 => a_cancel_at_the_worst_moment(seed, &mut dice).await,
            1 => a_coin_between_approvals(seed, &mut dice).await,
            2 => change_of_our_own_and_a_leavers_set(seed, &mut dice).await,
            3 => a_cancel_after_the_switch(seed, &mut dice).await,
            4 => paying_again_after_a_cancel(seed, &mut dice).await,
            5 => a_cancel_finished_in_secret(seed, &mut dice).await,
            _ => sets_that_run_out(seed, &mut dice).await,
        }
    }
}

#[tokio::test]
async fn a_move_by_the_payments_own_proposer_doesnt_stop_its_cancel() {
    a_cancel_at_the_worst_moment(18, &mut StdRng::seed_from_u64(18)).await;
}

#[tokio::test]
async fn review4_a_cancelled_payment_doesnt_go_out_because_its_proposer_paid_again() {
    let mut world = world((2, 3), 401, Some(policy()), &[30 * ZEC]).await;
    let wrong = world.members[0].pay(20 * ZEC).await.unwrap();
    let in_secret = sign_in_secret(&mut world.members[1], wrong, 20 * ZEC).await;
    let first_tap = world.members[0]
        .at(async |desk| desk.cancel(&wrong, &mut rng()).await)
        .await
        .unwrap();
    world.chain.mine(1);
    let right = world.members[0].pay(21 * ZEC).await;
    assert!(
        matches!(right, Err(PayError::MayPayTwice(found)) if found.payment == wrong),
        "{right:?}"
    );
    let second_tap = world.members[2]
        .at(async |desk| desk.cancel(&wrong, &mut rng()).await)
        .await
        .unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(wrong).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
    let approved = match world.members[0].pay(21 * ZEC).await {
        Ok(right) => world.members[2].approve(right).await,
        Err(error) => Err(error),
    };
    assert!(approved.is_ok(), "{approved:?}");
    for _ in 0..3 {
        for member in [0, 2] {
            world.members[member].sync().await;
        }
        world.chain.mine(10);
    }
    let state = world.members[0].state().await;
    let pays_at = state.payment(&wrong).unwrap().live.expiry - zafe_bonsai::rules::SEND_BLOCKS;
    world.chain.mine_to(pays_at);
    for member in [0, 2] {
        world.members[member].sync().await;
    }
    let sent = send_bytes(&world.chain, &in_secret).await;
    world.chain.mine(1);
    let status = world.members[0].payment(wrong).await;
    assert!(
        !matches!(status, PaymentStatus::Mined { .. }),
        "proposer's cancel {first_tap:?}; paid again {right:?}, approved {approved:?}; another member's cancel \
         {second_tap:?}; sent {sent}; {status:?}"
    );
}

async fn cancel_after_the_switch(world: &mut World, payment: TxId, stay: &[usize]) -> String {
    let mut said = Vec::new();
    for member in stay {
        let old_files = files_in(
            &world.members[*member].dir,
            &world.members[*member].id,
            world.members[*member].material.before.as_ref().unwrap(),
        );
        let tapped = world.members[*member]
            .at(async |desk| {
                let _ = desk.sync(&mut rng()).await;
                let _ = desk.resend_earlier(&old_files).await;
                desk.cancel(&payment, &mut rng()).await
            })
            .await
            .unwrap();
        said.push(format!("{tapped:?}"));
    }
    said.join(", ")
}

#[tokio::test]
async fn review4_a_waiting_payment_is_cancelled_after_an_empty_move_and_the_switch() {
    let mut world = world((2, 3), 402, Some(policy()), &[100 * ZEC]).await;
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    let PaymentStatus::Waiting { sends_at } = world.members[0].payment(payment).await else {
        panic!("the payment waits");
    };
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let status = world.members[0].change(change).await;
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let left = sends_at - world.chain.height();
    let taps = cancel_after_the_switch(&mut world, payment, &[0, 1]).await;
    world.chain.mine_to(sends_at);
    cancel_after_the_switch(&mut world, payment, &[0]).await;
    world.chain.mine(1);
    let after = world.members[2].payment(payment).await;
    assert!(
        !matches!(after, PaymentStatus::Mined { .. }),
        "the change was {status:?}; {left} blocks before the payment's date both stayers tapped \
         cancel: {taps}; the payment: {after:?}"
    );
}

#[tokio::test]
async fn review4_a_payment_dated_after_the_move_is_cancelled_after_the_switch() {
    let mut world = world((2, 3), 403, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].sync().await;
    world.chain.mine(2000);
    world.chain.fund(&world.address, &[100 * ZEC]);
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let PaymentStatus::Waiting { sends_at } = world.members[0].payment(payment).await else {
        panic!("the payment waits");
    };
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[0].sync().await;
    world.chain.mine(1);
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let left = sends_at - world.chain.height();
    let taps = cancel_after_the_switch(&mut world, payment, &[0, 1]).await;
    world.chain.mine_to(sends_at);
    cancel_after_the_switch(&mut world, payment, &[0]).await;
    world.chain.mine(1);
    let after = world.members[2].payment(payment).await;
    assert!(
        !matches!(after, PaymentStatus::Mined { .. }),
        "{left} blocks before the payment's date both stayers tapped cancel: {taps}; the \
         payment: {after:?}"
    );
}

#[tokio::test]
async fn a_cancel_still_running_at_the_old_address_holds_back_the_same_payee() {
    let mut world = world((2, 3), 413, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].sync().await;
    world.chain.mine(2000);
    world.chain.fund(&world.address, &[100 * ZEC]);
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[0].sync().await;
    world.chain.mine(1);
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let looked = world.members[0]
        .at(async |desk| {
            let old = is_listed_as_old(desk, payment);
            assert!(old, "the old payment is listed");
            desk.quote(vec![payee(ZEC)]).map(drop)
        })
        .await
        .unwrap();
    assert!(looked.is_ok(), "{looked:?}");

    world.chain.set(|node| node.swallows = true);
    let old_files = files_in(
        &world.members[1].dir,
        &world.members[1].id,
        world.members[1].material.before.as_ref().unwrap(),
    );
    let (terms, asked) = world.members[1]
        .at(async |desk| {
            desk.keep_earlier(&old_files);
            let terms = desk.terms_before(&payment).unwrap();
            (terms, desk.cancel(&payment, &mut rng()).await)
        })
        .await
        .unwrap();
    assert!(terms.fee > 0 && terms.is_public && terms.waits && terms.is_approved);
    assert!(terms.change > 0);
    assert!(
        matches!(asked, Ok(Cancelled::Asked { missing: 0, .. })),
        "{asked:?}"
    );
    world.chain.mine(1);
    for (at, member) in world.members[0..2].iter_mut().enumerate() {
        let quoted = member
            .at(async |desk| {
                desk.read_log_before().await;
                let (checked, _) = desk.quote(vec![payee(ZEC)]).unwrap();
                desk.may_pay_twice(&[payee(ZEC)], &checked.coins)
            })
            .await
            .unwrap();
        assert_eq!(quoted.map(|found| found.payment), Some(payment), "{at}");
        let paid = member.pay(ZEC).await;
        assert!(
            matches!(paid, Err(PayError::MayPayTwice(found)) if found.payment == payment),
            "member {at}: {paid:?}"
        );
    }
    let another = PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [8; 20]).encode(),
        ..payee(ZEC)
    };
    let elsewhere = world.members[0]
        .at(async |desk| desk.quote(vec![another]).map(drop))
        .await
        .unwrap();
    assert!(elsewhere.is_ok(), "{elsewhere:?}");

    world.chain.set(|node| node.swallows = false);
    cancel_after_the_switch(&mut world, payment, &[1]).await;
    world.chain.mine(1);
    let at_once = world.members[0].pay(ZEC).await;
    assert!(
        matches!(at_once, Err(PayError::MayPayTwice(found)) if found.payment == payment),
        "{at_once:?}"
    );
    move_what_came_back(&mut world).await;
    let paid = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(paid).await.unwrap();
}

async fn move_what_came_back(world: &mut World) {
    for member in &mut world.members[0..2] {
        member
            .at(async |desk| desk.move_late_coins(&mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    world.chain.mine(1);
}

fn is_listed_as_old(desk: &Desk<'_, TestChain>, payment: TxId) -> bool {
    desk.waiting_before()
        .iter()
        .any(|(found, _)| found.live.id == payment)
}

async fn their_waiting_set(member: &mut Member, change: [u8; 32], lead: u32) -> TxId {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let mut bench = Bench::of(member, Some(policy()), 7 * DAY).await;
    let tip = bench.tip.height;
    bench.coins.retain(|coin| coin.height + 30 <= tip);
    let timing = Timing {
        tip: zafe_bonsai::chain::Tip {
            height: tip + lead - zafe_bonsai::rules::APPROVAL_BLOCKS,
            ..bench.tip
        },
        window: 7 * DAY,
        delay: Some(Delay::OneDay),
    };
    let to = formed.next.vault();
    let proposal = propose_transfer(
        &bench.chain,
        &bench.vault,
        to,
        &bench.coins,
        &timing,
        &mut zrng(),
    )
    .unwrap();
    let seed = member_seed(&member.id);
    let pczts = vec![proposal.pczt];
    let approvals =
        zafe_bonsai::approve::approve_move(&bench.view(), &pczts, &formed.next, &[], tip, &seed)
            .unwrap();
    let statement = zafe_bonsai::members::sign_members(
        &seed,
        &bench.vault,
        &state.vault_hash,
        &formed.vault_hash,
        &[proposal.id],
    )
    .unwrap();
    let event = VaultEvent::ChangeMove {
        change,
        pczts,
        replaces: Vec::new(),
        approval: ChangeSigned {
            statement: statement.signature,
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    };
    member.log(&event).await.unwrap();
    proposal.id
}

#[tokio::test]
async fn review4_a_cancel_finished_in_secret_doesnt_strand_its_coin() {
    let mut world = world((3, 4), 404, Some(policy()), &[100 * ZEC, 40 * ZEC]).await;
    world.chain.mine(31);
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[2].approve(payment).await.unwrap();
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;

    let logged = world.members[3]
        .state()
        .await
        .payment(&payment)
        .unwrap()
        .clone();
    let cancel = logged.cancel.clone().unwrap();
    assert!(cancel.asked_by.is_none());
    let bench = Bench::of(&mut world.members[3], Some(policy()), 7 * DAY).await;
    let both = zafe_bonsai::approve::approve_with_cancel(
        &bench.view(),
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&[paid(80 * ZEC)]),
        &[],
        &cancel.pczt,
        &member_seed(&world.members[3].id),
    )
    .unwrap();
    let mut signatures = cancel.signatures.clone();
    signatures.push(both.cancel);
    let pczt = zafe_bonsai::Pczt::parse(&cancel.pczt).unwrap();
    let bytes = zafe_bonsai::approve::finish(&pczt, &bench.vault, &signatures, None, &mut zrng())
        .unwrap()
        .bytes;
    assert!(send_bytes(&world.chain, &bytes).await);
    world.chain.mine(1);
    their_waiting_set(
        &mut world.members[2],
        change,
        zafe_bonsai::rules::APPROVAL_BLOCKS,
    )
    .await;
    let mut taps = Vec::new();
    for member in &mut world.members[0..2] {
        taps.push(format!("{:?}", member.approve_change(change).await));
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        eprintln!("not approved: {taps:?}");
        return;
    };
    world.chain.mine_to(moves_at);
    world.members[1].sync().await;
    world.chain.mine(1);
    for member in [0, 1] {
        assert!(world.members[member].follow().await.unwrap());
    }
    panic!("{taps:?}; {}", at_the_old_address(&mut world).await);
}

#[tokio::test]
async fn review4_a_leaver_cant_block_their_removal_with_money_at_an_earlier_address() {
    let mut world = world((3, 4), 405, None, &[100 * ZEC]).await;
    let first_address = world.address.clone();
    world.chain.mine(31);
    let gone = world.members[2].pk();
    let first = world.members[0].propose(&[gone], 0, 2).await.unwrap();
    agree(&mut world, first, &[0, 1, 3]).await;
    for member in [0, 1, 3] {
        world.members[member].approve_change(first).await.unwrap();
    }
    world.chain.mine(1);
    for member in [0, 1, 3] {
        assert!(world.members[member].follow().await.unwrap());
    }
    world.chain.fund(&first_address, &[2 * ZEC]);
    world.chain.mine(31);
    let leaver = world.members[3].pk();
    let mut tried = Vec::new();
    for week in 0..4 {
        for member in [0, 1] {
            let moved = world.members[member]
                .at(async |desk| desk.move_late_coins(&mut rng()).await)
                .await
                .unwrap();
            let proposed = world.members[member].propose(&[leaver], 0, 2).await;
            if proposed.is_ok() {
                return;
            }
            tried.push(format!(
                "week {week}: late {:?}, {proposed:?}",
                moved.is_ok()
            ));
        }
        world.chain.mine(7 * DAY);
    }
    panic!("two of three members can't remove the third: {tried:#?}");
}

async fn taps_until_approved(seed: u64, stalls: bool) -> Option<usize> {
    let mut world = world((3, 5), seed, None, &[30 * ZEC, 20 * ZEC]).await;
    world.chain.mine(31);
    let removed = world.members[4].pk();
    let change = world.members[0].propose(&[removed], 0, 3).await.unwrap();
    agree(&mut world, change, &[0, 1, 2, 3]).await;
    for tap in 0..16 {
        if stalls {
            log_a_set(&mut world.members[4], change, 20, &[]).await;
        }
        world.members[tap % 4].approve_change(change).await.unwrap();
        let status = world.members[0].change(change).await;
        if !matches!(status, ChangeStatus::Formed) {
            return Some(tap + 1);
        }
        world.chain.mine(25);
    }
    None
}

#[tokio::test]
async fn review4_sets_that_run_out_in_minutes_dont_keep_a_change_from_its_approvals() {
    assert_eq!(taps_until_approved(406, false).await, Some(3));
    let taps = taps_until_approved(407, true).await;
    assert!(
        taps.is_some(),
        "16 taps by four staying members, 25 blocks apart, and no set has 3 approvals"
    );
}

#[tokio::test]
async fn review4_a_change_approved_again_is_called_off_by_k_members() {
    let mut world = world((2, 3), 408, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(sends_at + 2 * DAY + 31);
    assert_eq!(world.members[0].change(change).await, ChangeStatus::Lapsed);
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let mut taps = Vec::new();
    for member in &mut world.members[0..2] {
        let tapped = member
            .at(async |desk| desk.call_off_change(&change, &mut rng()).await)
            .await
            .unwrap();
        taps.push(format!("{tapped:?}"));
    }
    world.chain.mine(40);
    let status = world.members[0].change(change).await;
    assert_eq!(status, ChangeStatus::Lapsed, "{taps:?}");
}

#[tokio::test]
async fn review4_strangers_in_the_room_dont_make_a_change_look_done() {
    #[derive(serde::Serialize)]
    enum Said {
        Keys(zafe_core::member_keys::KeyRecord),
        Formed(u8),
        Ready { signature: Vec<u8> },
        Over,
        Done,
    }
    let unused = |keys| {
        (
            Said::Keys(keys),
            Said::Formed(0),
            Said::Ready {
                signature: Vec::new(),
            },
            Said::Over,
        )
    };
    let mut world = world((2, 3), 409, Some(policy()), &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 747);
    drop(unused(
        zafe_core::member_keys::KeyRecord::of(&joiner.id, NetworkType::Regtest, 1).unwrap(),
    ));
    joiner.step("").await.unwrap();
    for seed in [748, 749] {
        let stranger = Newcomer::new(&world.relay, &invite, seed);
        stranger.step("").await.unwrap();
        let plain =
            zafe_proto::version::encode(zafe_proto::version::Format::ChangeMessage, &Said::Done)
                .unwrap();
        let envelope = zafe_proto::Envelope::public(
            &stranger.id,
            invite.room,
            zafe_core::node::SeqCounter::default().next_seq(),
            zafe_proto::Kind::Change,
            &plain,
        )
        .unwrap();
        stranger.relay.send(&stranger.id, &envelope).await.unwrap();
    }
    let says = zafe_core::join::what_the_room_says(&joiner.relay, &joiner.id, &joiner.invite)
        .await
        .unwrap();
    assert!(
        !says.is_done,
        "{} strangers said done; the change is {:?}",
        says.done.len(),
        world.members[0].change(change).await
    );
}

#[tokio::test]
async fn a_change_is_done_by_the_phones_line_not_by_what_a_server_says() {
    let mut terms = Terms::new(&ZafeNetwork::Test);
    terms.policy = Some(policy());
    let relay = zafe_relay::Relay::new();
    let world = world_with(relay, (3, 5), 410, terms, &[30 * ZEC, 20 * ZEC]).await;
    let TwoLeavers {
        mut world,
        change,
        moves_at,
        ..
    } = two_leavers_in(world).await;
    for member in &mut world.members[0..3] {
        member.sync().await;
    }
    world.chain.mine(31);
    let still = ChangeStatus::Approved {
        sends_at: Some(moves_at),
    };
    assert_eq!(world.members[0].change(change).await, still);
    let lead = moves_at - world.chain.height();
    let follow = async |member: &mut Member| {
        member
            .at(async |desk| desk.follow().await)
            .await
            .unwrap()
            .map(|material| material.is_some())
    };
    world.chain.set(|node| node.tip_lead = lead);
    assert_eq!(world.members[0].change(change).await, still);
    let early = follow(&mut world.members[0]).await;
    assert!(matches!(early, Err(PayError::OffTheClock)), "{early:?}");
    world.chain.set(|node| node.tip_lead = 0);
    assert!(matches!(follow(&mut world.members[0]).await, Ok(false)));

    world.chain.mine_to(moves_at);
    let later = u64::from(lead) * zafe_bonsai::chain::BLOCK_SECS;
    world.chain.set(|node| node.later_secs = later);
    for member in &mut world.members {
        member.now = NOW + later;
    }
    assert_eq!(
        world.members[0].change(change).await,
        ChangeStatus::Done { height: None }
    );
    assert!(matches!(follow(&mut world.members[0]).await, Ok(true)));
}

#[tokio::test]
async fn review4_one_cancel_takes_one_coin_out_of_a_set_a_leaver_logged() {
    let mut world = world((3, 5), 411, Some(policy()), &[40 * ZEC, 30 * ZEC, 20 * ZEC]).await;
    world.chain.mine(31);
    let theirs = world.members[4].pay(15 * ZEC).await.unwrap();
    let removed = world.members[4].pk();
    let change = world.members[0].propose(&[removed], 0, 3).await.unwrap();
    agree(&mut world, change, &[0, 1, 2, 3]).await;
    their_waiting_set(
        &mut world.members[4],
        change,
        zafe_bonsai::rules::APPROVAL_BLOCKS,
    )
    .await;
    for member in &mut world.members[0..3] {
        member.approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    ask_to_cancel(&mut world.members[4], theirs).await;
    for member in &mut world.members[0..3] {
        member.sync().await;
    }
    world.chain.mine_to(moves_at);
    world.members[0].sync().await;
    world.chain.mine(31);
    let status = world.members[0].change(change).await;
    assert!(world.members[0].follow().await.unwrap());
    let moved = world.members[0].total().await;
    let left = late(&mut world.members[0]).await;
    assert!(
        moved > 0,
        "one cancel, the change is {status:?}, {moved} moved, {left:?} left"
    );
}

#[tokio::test]
async fn review4_a_seat_is_in_effect_once_money_reached_a_vault_that_changed_while_empty() {
    let mut world = world((2, 3), 412, None, &[]).await;
    let (change, joiner, material) = world.replace_the_third(750).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let address = next_address(&material);
    let mut dana = joiner.settle(material, &world.chain);
    world.chain.fund(&address, &[5 * ZEC]);
    world.chain.mine(100);
    let new_one = dana.at(async |desk| desk.is_in_effect()).await.unwrap();
    let stayer = world.members[0]
        .at(async |desk| desk.is_in_effect())
        .await
        .unwrap();
    assert!(
        new_one && stayer,
        "5 ZEC at the new address for 100 blocks: new member {new_one}, staying member {stayer}"
    );
}

async fn finished_by_anyone(member: &mut Member, id: TxId) -> Option<Vec<u8>> {
    let logged = member.state().await.payment(&id)?.clone();
    let vault = member.material.descriptor.vault().ok()?;
    let pczt = zafe_bonsai::Pczt::parse(&logged.pczt).ok()?;
    zafe_bonsai::approve::finish(&pczt, &vault, &logged.approvals, None, &mut zrng())
        .ok()
        .map(|finished| finished.bytes)
}

async fn a_cancel_after_the_switch(seed: u64, dice: &mut StdRng) {
    let extra = dice.gen_range(0..2) * 40 * ZEC;
    let coins: Vec<u64> = [100 * ZEC, extra]
        .into_iter()
        .filter(|coin| *coin > 0)
        .collect();
    let mut world = world((2, 3), 2000 + seed, Some(policy()), &coins).await;
    let amount = dice.gen_range(70..95) * ZEC;
    let payment = world.members[0].pay(amount).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    let in_secret = finished_by_anyone(&mut world.members[2], payment).await;
    let PaymentStatus::Waiting { sends_at } = world.members[0].payment(payment).await else {
        panic!("the payment waits");
    };
    world.chain.mine(dice.gen_range(1..300));
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    if let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    {
        if moves_at < sends_at {
            world.chain.mine_to(moves_at);
            world.members[0].sync().await;
            world.chain.mine(1);
        }
    }
    let followed = [
        world.members[0].follow().await,
        world.members[1].follow().await,
    ];
    if !matches!(followed, [Ok(true), Ok(true)]) {
        let tapped = world.members[1]
            .at(async |desk| desk.cancel(&payment, &mut rng()).await)
            .await
            .unwrap();
        assert!(tapped.is_ok(), "seed {seed}: {tapped:?}");
        world.members[0].sync().await;
    } else {
        let overview = world.members[0]
            .at(async |desk| Overview::of(desk))
            .await
            .unwrap()
            .unwrap();
        let shown = overview
            .payment(&payment)
            .map(|shown| shown.is_at_an_earlier_address);
        assert_eq!(
            shown,
            Some(true),
            "seed {seed}: the old vault's payment isn't shown"
        );
        let by = [vec![0, 1], vec![1, 0]][dice.gen_range(0..2)].clone();
        let taps = cancel_after_the_switch(&mut world, payment, &by).await;
        assert!(!taps.contains("Err"), "seed {seed}: {taps}");
    }
    world.chain.mine_to(sends_at.max(world.chain.height()));
    let sent = match in_secret {
        Some(bytes) => send_bytes(&world.chain, &bytes).await,
        None => false,
    };
    world.chain.mine(1);
    let paid = world.members[2]
        .at(async |desk| desk.chain().history.mined_at(&payment))
        .await
        .unwrap();
    assert!(
        paid.is_none(),
        "seed {seed}: cancelled after the switch and paid anyway (sent: {sent})"
    );
}

async fn paying_again_after_a_cancel(seed: u64, dice: &mut StdRng) {
    let coin = dice.gen_range(30..60) * ZEC;
    let mut world = world((2, 3), 2000 + seed, Some(policy()), &[coin]).await;
    let amount = dice.gen_range(11..20) * ZEC;
    let wrong = world.members[0].pay(amount).await.unwrap();
    let in_secret = sign_in_secret(&mut world.members[1], wrong, amount).await;
    world.chain.mine(dice.gen_range(0..40));
    let tapped = world.members[0]
        .at(async |desk| desk.cancel(&wrong, &mut rng()).await)
        .await
        .unwrap();
    assert!(tapped.is_ok(), "seed {seed}: {tapped:?}");
    let again = world.members[0].pay(amount + ZEC).await;
    assert!(
        matches!(again, Err(PayError::MayPayTwice(found)) if found.payment == wrong),
        "seed {seed}: paid again before the cancel was through: {again:?}"
    );
    world.members[2].sync().await;
    world.chain.mine(1);
    let right = world.members[0].pay(amount + ZEC).await;
    assert!(right.is_ok(), "seed {seed}: {right:?}");
    let state = world.members[0].state().await;
    let pays_at = state.payment(&wrong).unwrap().live.expiry - zafe_bonsai::rules::SEND_BLOCKS;
    world.chain.mine_to(pays_at + dice.gen_range(0..3));
    let sent = send_bytes(&world.chain, &in_secret).await;
    world.chain.mine(1);
    let paid = world.members[0]
        .at(async |desk| desk.chain().history.mined_at(&wrong))
        .await
        .unwrap();
    assert!(
        paid.is_none(),
        "seed {seed}: the mistake was paid (sent: {sent})"
    );
}

async fn a_cancel_finished_in_secret(seed: u64, dice: &mut StdRng) {
    let coins = [dice.gen_range(80..120) * ZEC, dice.gen_range(20..50) * ZEC];
    let mut world = world((3, 4), 2000 + seed, Some(policy()), &coins).await;
    world.chain.mine(31);
    let amount = dice.gen_range(60..75) * ZEC;
    let payment = world.members[0].pay(amount).await.unwrap();
    world.members[2].approve(payment).await.unwrap();
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    let logged = world.members[3]
        .state()
        .await
        .payment(&payment)
        .unwrap()
        .clone();
    let cancel = logged.cancel.clone().unwrap();
    let bench = Bench::of(&mut world.members[3], Some(policy()), 7 * DAY).await;
    let both = zafe_bonsai::approve::approve_with_cancel(
        &bench.view(),
        &logged.pczt,
        zafe_bonsai::check::Intent::Pay(&[paid(amount)]),
        &[],
        &cancel.pczt,
        &member_seed(&world.members[3].id),
    )
    .unwrap();
    let mut signatures = cancel.signatures.clone();
    signatures.push(both.cancel);
    let pczt = zafe_bonsai::Pczt::parse(&cancel.pczt).unwrap();
    let bytes = zafe_bonsai::approve::finish(&pczt, &bench.vault, &signatures, None, &mut zrng())
        .unwrap()
        .bytes;
    assert!(send_bytes(&world.chain, &bytes).await);
    world.chain.mine(1 + dice.gen_range(0..20));
    their_waiting_set(
        &mut world.members[2],
        change,
        zafe_bonsai::rules::APPROVAL_BLOCKS,
    )
    .await;
    for (at, member) in world.members[0..2].iter_mut().enumerate() {
        let early = member.approve_change(change).await;
        assert!(
            matches!(early, Err(PayError::PaymentsInTheWay(_))),
            "seed {seed}: {at} signed while the cancelled coin was shallow: {early:?}"
        );
    }
    world.chain.mine(31);
    assert!(
        until_done(&mut world, change, &[0, 1, 2]).await,
        "seed {seed}: the change didn't happen"
    );
    let left = left_at_old_addresses(&mut world, &[0, 1]).await;
    let arrived = world.members[0].total().await;
    assert!(
        left <= arrived / 100,
        "seed {seed}: {left} is stuck at the old address, {arrived} arrived"
    );
}

async fn their_short_set(member: &mut Member, change: [u8; 32], life: u32) {
    let state = member.state().await;
    let formed = state.change(&change).unwrap().formed.clone().unwrap();
    let bench = Bench::of(member, None, life).await;
    let timing = Timing {
        tip: bench.tip,
        window: life,
        delay: None,
    };
    let to = formed.next.vault();
    let proposals = zafe_bonsai::payment::propose_move(
        &bench.chain,
        &bench.vault,
        to,
        &bench.coins,
        &timing,
        &mut zrng(),
    )
    .unwrap();
    let seed = member_seed(&member.id);
    let ids: Vec<TxId> = proposals.iter().map(|proposal| proposal.id).collect();
    let pczts: Vec<Vec<u8>> = proposals
        .into_iter()
        .map(|proposal| proposal.pczt)
        .collect();
    let approvals = zafe_bonsai::approve::approve_move(
        &bench.view(),
        &pczts,
        &formed.next,
        &[],
        bench.tip.height,
        &seed,
    )
    .unwrap();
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
            payments: approvals.iter().map(|approval| approval.encode()).collect(),
        },
        at: NOW,
    };
    member.log(&event).await.unwrap();
}

async fn sets_that_run_out(seed: u64, dice: &mut StdRng) {
    let mut world = world((3, 5), 2000 + seed, None, &[30 * ZEC, 20 * ZEC]).await;
    world.chain.mine(31);
    let removed = world.members[4].pk();
    let change = world.members[0].propose(&[removed], 0, 3).await.unwrap();
    agree(&mut world, change, &[0, 1, 2, 3]).await;
    let (life, apart) = (dice.gen_range(15..200), dice.gen_range(20..60));
    let mut taps = 0;
    for tap in 0..8 {
        their_short_set(&mut world.members[4], change, life).await;
        let tapped = world.members[tap % 4].approve_change(change).await;
        taps += usize::from(tapped.is_ok());
        let status = world.members[0].change(change).await;
        if !matches!(status, ChangeStatus::Formed) {
            assert_eq!(taps, 3, "seed {seed}");
            return;
        }
        world.chain.mine(apart);
    }
    panic!("seed {seed}: sets living {life} blocks kept the change from 3 approvals, taps {apart} apart");
}

async fn refresh(member: &mut Member) -> Result<Vec<ChangeView>, PayError> {
    member
        .at(async |desk| {
            desk.sync(&mut rng()).await?;
            zafe_core::overview::changes_of(desk).await
        })
        .await?
}

async fn cost_of_a_refresh(requests: &Requests, member: &mut Member) -> Vec<String> {
    for _ in 0..3 {
        refresh(member).await.unwrap();
    }
    requests.lock().unwrap().clear();
    refresh(member).await.unwrap();
    std::mem::take(&mut *requests.lock().unwrap())
}

async fn cost_of_a_step(requests: &Requests, joiner: &Newcomer, words: &str) -> Vec<String> {
    joiner.step(words).await.unwrap();
    requests.lock().unwrap().clear();
    joiner.step(words).await.unwrap();
    std::mem::take(&mut *requests.lock().unwrap())
}

const LOG_ONLY: [&str; 1] = ["/v1/log/read"];
const ROOM_ONLY: [&str; 2] = ["/v1/mailbox/members", "/v1/inbox"];
const LOG_AND_ROOM: [&str; 3] = ["/v1/log/read", "/v1/mailbox/members", "/v1/inbox"];

#[tokio::test]
async fn a_refresh_asks_the_relay_only_what_may_have_changed() {
    let (relay, requests) = start_counted_relay(zafe_relay::Relay::new()).await;
    let mut terms = regtest_terms();
    terms.policy = Some(policy());
    let mut world = world_at(relay, (2, 3), 330, terms, &[30 * ZEC]).await;
    for member in &mut world.members {
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_ONLY);
    }

    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    for member in &mut world.members {
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_AND_ROOM);
    }

    let joiner = Newcomer::new(&world.relay, &invite, 331);
    world.compare(change, &[0, 1], &joiner).await;
    for member in &mut world.members {
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_AND_ROOM);
    }
    assert_eq!(cost_of_a_step(&requests, &joiner, "").await, ROOM_ONLY);

    let material = world.admit(0, &joiner).await;
    for member in [0, 1] {
        world.members[member].ready(change).await.unwrap();
    }
    for member in [0, 1] {
        let member = &mut world.members[member];
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_ONLY);
    }

    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    for member in [0, 1] {
        let member = &mut world.members[member];
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_ONLY);
    }
    drop(material);
}

#[tokio::test]
async fn a_waiting_payment_and_its_cancel_add_nothing_to_a_refresh() {
    let (relay, requests) = start_counted_relay(zafe_relay::Relay::new()).await;
    let mut terms = regtest_terms();
    terms.policy = Some(policy());
    let mut world = world_at(relay, (2, 3), 334, terms, &[30 * ZEC]).await;
    let id = world.members[0].pay(20 * ZEC).await.unwrap();
    for member in &mut world.members {
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_ONLY);
    }
    world.members[1].approve(id).await.unwrap();
    assert!(matches!(
        world.members[2].payment(id).await,
        PaymentStatus::Waiting { .. }
    ));
    for member in &mut world.members {
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_ONLY);
    }
    world.members[2]
        .at(async |desk| desk.cancel(&id, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    for member in &mut world.members {
        assert_eq!(cost_of_a_refresh(&requests, member).await, LOG_ONLY);
    }
}

#[tokio::test]
async fn a_busy_relay_is_said_and_never_looks_like_waiting_for_someone() {
    use std::sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    };
    let start = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let time = Arc::new(AtomicU64::new(start));
    let clock = {
        let time = time.clone();
        Arc::new(move || time.load(Ordering::SeqCst))
    };
    let limits = zafe_relay::limits::Limits {
        per_key: Some(zafe_relay::limits::Rate::new(60, 400)),
        ..zafe_relay::limits::Limits::none()
    };
    let relay = zafe_relay::Relay::with_clock(clock).with_limits(limits);
    let mut world = world_on(relay, (2, 3), 332, None, &[30 * ZEC]).await;
    let leaver = world.members[2].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 333);
    world.compare(change, &[0, 1], &joiner).await;

    for member in [0, 1] {
        let label = world.members[member].material.label();
        let before = refresh(&mut world.members[member]).await.unwrap();
        for tokens in 0..3 {
            let member = &mut world.members[member];
            spend_the_budget(&member.relay, &member.id, label).await;
            time.fetch_add(tokens, Ordering::SeqCst);
            let refused = refresh(member).await;
            assert!(
                matches!(
                    &refused,
                    Err(PayError::Node(NodeError::Relay(error))) if error.is_busy()
                ),
                "with {tokens} requests left: {refused:?}"
            );
        }
        let member = &mut world.members[member];
        spend_the_budget(&member.relay, &member.id, label).await;
        time.fetch_add(20, Ordering::SeqCst);
        let after = refresh(member).await.unwrap();
        assert_eq!(after[0].joiners, before[0].joiners);
    }
}

async fn plant_a_false_call_off(world: &mut World, who: usize, change: [u8; 32]) {
    use zafe_bonsai::chain::{Chain, Tip};
    let member = &mut world.members[who];
    let state = member.state().await;
    let replaces = state.change(&change).unwrap().moves[0]
        .payments
        .iter()
        .map(|id| *id.as_ref())
        .collect();
    let coins = member
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap()
        .into_iter()
        .map(|mut coin| {
            coin.value -= 1;
            coin
        })
        .collect::<Vec<_>>();
    let chain = Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None);
    let vault = member.material.descriptor.vault().unwrap();
    let timing = Timing {
        tip: Tip {
            height: world.chain.height(),
            time_secs: NOW,
        },
        window: 24_192,
        delay: None,
    };
    let planted = propose_transfer(&chain, &vault, &vault, &coins, &timing, &mut zrng()).unwrap();
    world.members[who]
        .log(&VaultEvent::Payment {
            pczt: planted.pczt,
            purpose: Purpose::ToOurselves,
            replaces,
            cancel: None,
            at: NOW,
        })
        .await
        .unwrap();
}

async fn call_off_with(seed: u64, is_planted: bool) -> (Vec<String>, ChangeStatus) {
    let mut world = world((2, 3), seed, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (change, _joiner, _) = world.replace_the_third(seed + 50).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move should wait");
    };
    if is_planted {
        plant_a_false_call_off(&mut world, 1, change).await;
    }
    let mut answers = Vec::new();
    for who in [2, 0] {
        let answer = world.members[who]
            .at(async |desk| desk.call_off_change(&change, &mut rng()).await)
            .await
            .unwrap();
        answers.push(match answer {
            Ok(_) => "ok".to_owned(),
            Err(error) => error.to_string(),
        });
    }
    world.chain.mine_to(sends_at);
    for member in &mut world.members {
        member.sync().await;
    }
    world.chain.mine(1);
    (answers, world.members[0].change(change).await)
}

#[tokio::test]
async fn k_members_call_a_change_off_whatever_one_member_logged_first() {
    let (answers, end) = call_off_with(710, false).await;
    println!("without the plant: {answers:?}, {end:?}");
    assert!(!matches!(end, ChangeStatus::Done { .. }));
    let (answers, end) = call_off_with(711, true).await;
    println!("with the plant: {answers:?}, {end:?}");
    assert!(
        !matches!(end, ChangeStatus::Done { .. }),
        "two of two needed members called it off and the money moved"
    );
}

#[tokio::test]
async fn a_newcomers_payment_waits_for_a_cancel_at_the_old_address() {
    let mut world = world((2, 3), 740, Some(policy()), &[30 * ZEC]).await;
    let (change, joiner, material) = world.replace_the_third(741).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].sync().await;
    world.chain.mine(2000);
    world.chain.fund(&world.address, &[100 * ZEC]);
    let payment = world.members[0].pay(80 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[0].sync().await;
    world.chain.mine(1);
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let mut newcomer = joiner.settle(material, &world.chain);
    world.chain.set(|node| node.swallows = true);
    cancel_after_the_switch(&mut world, payment, &[1]).await;
    world.chain.mine(1);
    let again = newcomer.pay(ZEC).await.unwrap();
    let refused = world.members[0].approve(again).await;
    assert!(
        matches!(refused, Err(PayError::MayPayTwice(found)) if found.payment == payment),
        "{refused:?}"
    );
    world.chain.set(|node| node.swallows = false);
    cancel_after_the_switch(&mut world, payment, &[1]).await;
    world.chain.mine(1);
    let refused = world.members[0].approve(again).await;
    assert!(
        matches!(refused, Err(PayError::MayPayTwice(found)) if found.payment == payment),
        "{refused:?}"
    );
    move_what_came_back(&mut world).await;
    let once_more = world.members[0].pay(ZEC).await.unwrap();
    newcomer.approve(once_more).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        newcomer.payment(once_more).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn a_change_of_many_coins_is_called_off_in_as_many_parts() {
    let mut world = world((2, 3), 742, Some(policy()), &[2 * ZEC; 30]).await;
    let (change, _, _) = world.replace_the_third(743).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(sends_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    let soon = world.chain.height() + 100;
    world.chain.set(|node| node.announces = Some(soon));
    for who in [2, 0, 0] {
        world.members[who]
            .at(async |desk| desk.call_off_change(&change, &mut rng()).await)
            .await
            .unwrap()
            .unwrap();
    }
    world.chain.set(|node| node.announces = None);
    world.chain.mine_to(sends_at);
    for member in &mut world.members {
        member.sync().await;
    }
    world.chain.mine(40);
    let end = world.members[0].change(change).await;
    assert!(!matches!(end, ChangeStatus::Done { .. }), "{end:?}");
}

#[tokio::test]
async fn new_rules_then_new_members_then_another_server_keep_every_promise() {
    let mut terms = Terms::new(&ZafeNetwork::Test);
    terms.policy = Some(policy());
    let relay = zafe_relay::Relay::new();
    let mut world = world_with(relay, (2, 3), 744, terms, &[30 * ZEC, 30 * ZEC]).await;
    let mut secs = 0;
    let mut pass = |world: &mut World, blocks: u32| {
        world.chain.mine(blocks);
        secs += u64::from(blocks) * 25;
        world.chain.set(|node| node.later_secs = secs);
        for member in &mut world.members {
            member.now = NOW + secs;
        }
    };
    for member in &mut world.members {
        member.sync().await;
    }
    let looser = Rules {
        limit: 20 * ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    };
    let loosened = world.members[0]
        .at(async |desk| desk.change_policy(Some(looser), &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[1]
        .at(async |desk| desk.approve_policy_change(&loosened, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    for _ in 0..3 {
        pass(&mut world, 3456);
        for member in &mut world.members {
            member.sync().await;
        }
    }
    let (change, joiner, material) = world.replace_the_third(745).await;
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    let blocks = moves_at - world.chain.height();
    pass(&mut world, blocks);
    world.members[0].sync().await;
    pass(&mut world, 31);
    for member in &mut world.members[0..2] {
        let next = member
            .at(async |desk| desk.follow().await)
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        member.files = files_in(&member.dir, &member.id, &next);
        member.material = next;
    }
    let mut newcomer = joiner.settle(material, &world.chain);
    newcomer.now = world.members[0].now;

    let first = world.members[0].pay(15 * ZEC).await.unwrap();
    newcomer.approve(first).await.unwrap();
    pass(&mut world, 1);
    newcomer.now = world.members[0].now;
    let another = TestChain::new();
    let (height, mined, later) = {
        let node = world.chain.0.lock().unwrap();
        (node.height, node.mined.clone(), node.later_secs)
    };
    another.set(|node| {
        node.height = height;
        node.mined = mined;
        node.later_secs = later;
    });
    newcomer.chain = another.clone();
    for member in &mut world.members {
        member.chain = another.clone();
    }
    let second = newcomer.pay(15 * ZEC).await.unwrap();
    world.members[1].approve(second).await.unwrap();
    let PaymentStatus::Waiting { .. } = world.members[0].payment(second).await else {
        panic!("30 ZEC in a day is over the limit of 20");
    };
    let answer = world.members[0]
        .at(async |desk| desk.cancel(&second, &mut rng()).await)
        .await
        .unwrap();
    assert!(
        matches!(
            answer,
            Ok(Cancelled::Asked {
                missing: 0,
                refused: None
            })
        ),
        "{answer:?}"
    );
    another.mine(1);
    assert!(matches!(
        newcomer.payment(second).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));

    let third = newcomer.pay(15 * ZEC).await.unwrap();
    world.members[1].approve(third).await.unwrap();
    assert!(matches!(
        world.members[0].payment(third).await,
        PaymentStatus::Waiting { .. }
    ));
    let new_home = start_relay_with(zafe_relay::Relay::new()).await;
    let first = &world.members[0];
    let started = zafe_core::node::move_vault(
        &first.relay,
        &first.id,
        &first.material,
        new_home.base_url(),
        None,
        &mut rng(),
    )
    .await
    .unwrap();
    let link = zafe_core::moves::MoveLink::decode(&started.link).unwrap();
    for member in [&world.members[1], &newcomer] {
        Box::pin(zafe_core::node::follow_move(
            &member.relay,
            &member.id,
            &member.material,
            &link,
            &mut rng(),
        ))
        .await
        .unwrap();
    }
    zafe_core::node::move_progress(&first.relay, &first.id, &first.material, &mut rng())
        .await
        .unwrap();
    for member in world.members[0..2].iter_mut().chain([&mut newcomer]) {
        let copies = member.dir.path().join("log");
        member.material.relay = zafe_core::node::followed_relay_in(&copies, &member.material)
            .unwrap()
            .unwrap();
        member.relay = new_home
            .clone()
            .with_log_cache(Some(LogCache::in_dir(copies)));
    }
    let answer = world.members[0]
        .at(async |desk| desk.cancel(&third, &mut rng()).await)
        .await
        .unwrap();
    assert!(
        matches!(
            answer,
            Ok(Cancelled::Asked {
                missing: 0,
                refused: None
            })
        ),
        "{answer:?}"
    );
    another.mine(1);
    for member in [&mut world.members[1], &mut newcomer] {
        assert!(matches!(
            member.payment(third).await,
            PaymentStatus::CoinsSpentElsewhere { .. }
        ));
    }
}

#[tokio::test]
async fn an_approved_payment_from_before_the_change_counts_toward_the_limit() {
    let mut world = world((2, 3), 746, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (change, _, _) = world.replace_the_third(747).await;
    world.chain.set(|node| node.swallows = true);
    let small = world.members[0].pay(9 * ZEC).await.unwrap();
    world.members[1].approve(small).await.unwrap();
    approved_and_mined_without(&mut world, change, small).await;
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let another = world.members[0].pay(9 * ZEC).await.unwrap();
    let state = world.members[0].state().await;
    assert!(state.payment(&another).unwrap().live.waits);
}

async fn approved_and_mined_without(world: &mut World, change: [u8; 32], held_back: TxId) {
    for member in [0, 1] {
        world.members[member].approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.chain.set(|node| node.swallows = false);
    world.members[0].sync().await;
    world.chain.set(|node| {
        node.mempool
            .retain(|bytes| common::chain::read(bytes).txid() != held_back);
    });
    world.chain.mine(1);
}

#[tokio::test]
async fn a_move_logged_first_under_a_false_name_blocks_no_change() {
    let mut world = world((2, 3), 747, None, &[30 * ZEC]).await;
    let (change, _, _) = world.replace_the_third(748).await;
    let state = world.members[2].state().await;
    let next = state.change(&change).unwrap().formed.clone().unwrap();
    let coins = world.members[2]
        .at(async |desk| desk.chain().history.coins_of(0))
        .await
        .unwrap();
    let chain = zafe_bonsai::chain::Chain::new(
        zafe_core::network::ZafeNetwork::from_name("regtest").unwrap(),
        None,
    );
    let planted = zafe_bonsai::payment::propose_move(
        &chain,
        &state.vault,
        next.next.vault(),
        &coins,
        &Timing {
            tip: zafe_bonsai::chain::Tip {
                height: world.chain.height(),
                time_secs: NOW,
            },
            window: state
                .descriptor
                .proposal_expiry_blocks
                .min(zafe_bonsai::rules::APPROVAL_BLOCKS),
            delay: None,
        },
        &mut zafe_core::zrng::zrng(),
    )
    .unwrap()
    .remove(0);
    world.members[2]
        .log(&VaultEvent::Payment {
            pczt: planted.pczt,
            purpose: Purpose::Pay(vec![payee(ZEC)]),
            replaces: Vec::new(),
            cancel: None,
            at: NOW,
        })
        .await
        .unwrap();
    for member in &mut world.members[0..2] {
        member.approve_change(change).await.unwrap();
    }
    let state = world.members[0].state().await;
    let moves = &state.change(&change).unwrap().moves[0];
    assert_eq!(moves.payments, [planted.id]);
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { .. }
    ));
}

#[tokio::test]
async fn a_flood_of_small_coins_slows_nothing_and_stops_no_change() {
    let mut world = world((2, 2), 749, Some(policy()), &[100 * ZEC, 60 * ZEC]).await;
    let chain = zafe_bonsai::chain::Chain::new(
        zafe_core::network::ZafeNetwork::from_name("regtest").unwrap(),
        None,
    );
    let vault = world.members[0].state().await.vault.clone();
    let height = world.chain.height();
    let cost = zafe_bonsai::payment::cost_of_spending_a_coin(&chain, &vault, height).unwrap();
    world.chain.fund(&world.address, &[cost + 1_000; 100]);
    let started = std::time::Instant::now();
    let (checked, _) = world.members[0]
        .at(async |desk| desk.quote(vec![payee(80 * ZEC)]))
        .await
        .unwrap()
        .unwrap();
    let took = started.elapsed();
    println!(
        "a coin costs {cost}; opened and planned in {took:?}, {} coins, fee {}",
        checked.coins.len(),
        checked.fee
    );
    assert!(checked.wait.is_some());
    world.chain.mine(100);
    let leaver = world.members[1].pk();
    let change = world.members[0].propose(&[leaver], 1, 2).await.unwrap();
    let invite = world.members[0].invite(change).await;
    let joiner = Newcomer::new(&world.relay, &invite, 750);
    world.compare(change, &[0, 1], &joiner).await;
    world.admit(0, &joiner).await;
    world.members[0].ready(change).await.unwrap();
    for member in &mut world.members {
        member.approve_change(change).await.unwrap();
    }
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Approved { .. }
    ));
}

#[path = "log_records/relogged.rs"]
mod relogged;

#[path = "log_records/flood.rs"]
mod flood;

#[path = "log_records/false_cancel.rs"]
mod false_cancel;
#[path = "log_records/false_move.rs"]
mod false_move;
#[path = "log_records/false_stop.rs"]
mod false_stop;

#[path = "log_records/any_entry.rs"]
mod any_entry;

#[path = "log_records/declined.rs"]
mod declined;

async fn risky_change(world: &mut World) -> [u8; 32] {
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(world, change, &[0, 1]).await;
    for member in &mut world.members {
        member.sync().await;
    }
    change
}

fn is_still_reading<T: std::fmt::Debug>(answer: &Result<T, PayError>, from: u32, to: u32) {
    use zafe_core::chain_access::ChainError;
    assert!(
        matches!(
            answer,
            Err(PayError::Chain(ChainError::StillReading { read_to, height }))
                if (*read_to, *height) == (from, to)
        ),
        "{answer:?}"
    );
}

async fn a_deposit_nobody_could_read(seed: u64, coins: &[u64]) {
    let mut world = world((3, 4), seed, None, coins).await;
    world.chain.mine(40);
    let change = risky_change(&mut world).await;
    let read_to = world.chain.height();
    world.chain.fund(&world.address, &[50 * ZEC]);
    world.chain.mine(40);
    world.chain.set(|node| node.fails_reads = true);
    let height = world.chain.height();
    let leaving = [world.members[2].pk(), world.members[3].pk()];
    for member in &mut world.members[..3] {
        is_still_reading(&member.approve_change(change).await, read_to, height);
        let seen = member
            .at(async |desk| desk.approve_change_seeing(&change, 0, &mut rng()).await)
            .await
            .unwrap();
        is_still_reading(&seen, read_to, height);
    }
    is_still_reading(
        &world.members[0].propose(&leaving, 0, 2).await,
        read_to,
        height,
    );
    let request = ChangeRequest {
        leaving: leaving.to_vec(),
        joining: 0,
        threshold: 2,
    };
    let previewed = world.members[0]
        .at(async |desk| desk.preview_change(&request))
        .await
        .unwrap();
    is_still_reading(&previewed, read_to, height);
    assert_eq!(
        view_of(&mut world.members[0], change).await.status,
        ChangeStatus::Formed
    );
    world.chain.set(|node| node.fails_reads = false);
    for member in &mut world.members[..3] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
    assert_eq!(late(&mut world.members[0]).await, []);
    let all: u64 = coins.iter().sum::<u64>() + 50 * ZEC;
    assert!(world.members[0].total().await > all - ZEC);
}

#[tokio::test]
async fn an_empty_vault_changes_signers_only_once_every_block_is_read() {
    a_deposit_nobody_could_read(901, &[]).await;
}

#[tokio::test]
async fn a_whole_move_waits_until_every_block_is_read() {
    a_deposit_nobody_could_read(903, &[100 * ZEC]).await;
}

#[tokio::test]
async fn a_block_that_arrives_during_a_read_refuses_nobody() {
    let mut world = world((3, 4), 904, None, &[100 * ZEC]).await;
    world.chain.mine(40);
    let change = risky_change(&mut world).await;
    world.chain.set(|node| node.mines_while_read = true);
    for member in &mut world.members[..3] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    assert!(world.members[0].follow().await.unwrap());
}

#[tokio::test]
async fn one_failed_read_is_tried_again() {
    let mut world = world((3, 4), 905, None, &[100 * ZEC]).await;
    world.chain.mine(40);
    let change = risky_change(&mut world).await;
    for member in &mut world.members[..3] {
        world.chain.mine(1);
        world.chain.set(|node| node.reads_to_fail = 1);
        member.approve_change(change).await.unwrap();
    }
}

#[tokio::test]
async fn a_change_whose_last_blocks_arent_read_isnt_called_over() {
    let mut world = world((2, 3), 906, None, &[100 * ZEC]).await;
    world.chain.mine(40);
    let leaving = [world.members[2].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    for member in &mut world.members {
        member.sync().await;
    }
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let expiry = state.payments.values().next().unwrap().live.expiry;
    world.chain.mine(1);
    world.chain.set(|node| node.fails_reads = true);
    world.chain.mine_to(expiry + 40);
    assert_eq!(
        world.members[0].change(change).await,
        ChangeStatus::Approved { sends_at: None }
    );
    let paid = world.members[0].pay(ZEC).await;
    assert!(matches!(paid, Err(PayError::MembersChanging)), "{paid:?}");
    let followed = world.members[0]
        .at(async |desk| desk.follow().await.map(|next| next.is_some()))
        .await
        .unwrap();
    assert!(matches!(followed, Ok(false)), "{followed:?}");
    world.chain.set(|node| node.fails_reads = false);
    assert!(matches!(
        world.members[0].change(change).await,
        ChangeStatus::Done { height: Some(_) }
    ));
    assert!(world.members[0].follow().await.unwrap());
}

#[tokio::test]
async fn a_change_that_ran_out_is_over_once_its_blocks_are_read() {
    let mut world = world((2, 3), 907, None, &[100 * ZEC]).await;
    world.chain.mine(40);
    world.chain.set(|node| node.swallows = true);
    let leaving = [world.members[2].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    world.members[0].approve_change(change).await.unwrap();
    world.members[1].approve_change(change).await.unwrap();
    let state = world.members[0].state().await;
    let expiry = state.payments.values().next().unwrap().live.expiry;
    world.chain.mine_to(expiry);
    assert_eq!(world.members[0].change(change).await, ChangeStatus::Lapsed);
}

#[tokio::test]
async fn coins_being_combined_stay_held_until_the_last_blocks_are_read() {
    let mut world = world((2, 3), 908, None, &[ZEC, ZEC, ZEC]).await;
    let combine = async |member: &mut Member| {
        member
            .at(async |desk| desk.combine_coins(&mut rng()).await)
            .await
            .unwrap()
    };
    let combined = combine(&mut world.members[0]).await.unwrap();
    world.members[1].approve(combined[0]).await.unwrap();
    let state = world.members[0].state().await;
    let expiry = state.payment(&combined[0]).unwrap().live.expiry;
    world.chain.mine(1);
    world.chain.set(|node| node.fails_reads = true);
    world.chain.mine_to(expiry + 40);
    assert_eq!(
        world.members[0].payment(combined[0]).await,
        PaymentStatus::CantTellYet
    );
    assert!(combine(&mut world.members[0]).await.is_err());
    world.chain.set(|node| node.fails_reads = false);
    assert!(matches!(
        world.members[0].payment(combined[0]).await,
        PaymentStatus::Mined { .. }
    ));
}

#[tokio::test]
async fn late_coins_stay_with_their_move_until_the_last_blocks_are_read() {
    let mut world = world((2, 3), 909, None, &[30 * ZEC]).await;
    let leaving = [world.members[2].pk()];
    let change = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, change, &[0, 1]).await;
    for member in &mut world.members[..2] {
        member.approve_change(change).await.unwrap();
    }
    world.chain.mine(1);
    for member in &mut world.members[..2] {
        member.sync().await;
        assert!(member.follow().await.unwrap());
    }
    world.chain.fund(&world.address, &[5 * ZEC]);
    let moved = async |member: &mut Member| {
        let late = member.at(async |desk| desk.late_coins()).await.unwrap();
        late.unwrap().first().map(|late| late.move_payment)
    };
    world.members[0]
        .at(async |desk| desk.move_late_coins(&mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    let id = moved(&mut world.members[1]).await.unwrap().unwrap();
    world.members[1].approve(id).await.unwrap();
    let state = world.members[0].state().await;
    let expiry = state.payment(&id).unwrap().live.expiry;
    world.chain.mine(1);
    world.chain.set(|node| node.fails_reads = true);
    world.chain.mine_to(expiry + 40);
    assert_eq!(moved(&mut world.members[0]).await, Some(Some(id)));
    world.chain.set(|node| node.fails_reads = false);
    assert_eq!(moved(&mut world.members[0]).await, None);
}

#[tokio::test]
async fn unread_blocks_stop_nobody_from_leaving_a_change() {
    let mut world = world((2, 3), 910, None, &[100 * ZEC]).await;
    world.chain.mine(40);
    let leaving = [world.members[2].pk()];
    let first = world.members[0].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, first, &[0, 1]).await;
    let second = world.members[1].propose(&leaving, 0, 2).await.unwrap();
    agree(&mut world, second, &[1, 0]).await;
    world.chain.set(|node| node.swallows = true);
    for member in &mut world.members[..2] {
        member.approve_change(second).await.unwrap();
    }
    world.chain.mine(40);
    world.chain.set(|node| node.fails_reads = true);
    let declined = world.members[1]
        .at(async |desk| desk.decline_change(&first, &mut rng()).await)
        .await
        .unwrap();
    assert!(
        matches!(declined, Ok(zafe_core::changes::DeclineAnswer::Declined)),
        "{declined:?}"
    );
    world.members[0]
        .at(async |desk| desk.take_back_change(&first, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[0]
        .at(async |desk| desk.call_off_change(&second, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
}

#[tokio::test]
async fn a_payment_the_move_replaced_isnt_made_again_from_other_coins() {
    let mut world = world((2, 3), 760, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (change, _, _) = world.replace_the_third(761).await;
    let first = world.members[0].pay(9 * ZEC).await.unwrap();
    let signed = sign_in_secret(&mut world.members[1], first, 9 * ZEC).await;
    approved_and_mined_without(&mut world, change, first).await;
    let shown = world.chain.clone();
    let moved: Vec<TxId> = shown.0.lock().unwrap().mined[2..]
        .iter()
        .map(|(_, bytes)| common::chain::read(bytes).txid())
        .collect();
    for member in &mut world.members[0..2] {
        assert!(member.follow().await.unwrap());
    }
    let address = world.members[0]
        .material
        .descriptor
        .vault()
        .unwrap()
        .address();
    world.chain.fund(&address, &[ZEC * 4, ZEC * 60]);
    let again = world.members[0].pay(2 * ZEC).await.unwrap();
    let state = world.members[0].state().await;
    let coins = &state.payment(&again).unwrap().live.coins;
    assert!(coins
        .iter()
        .any(|coin| moved.iter().any(|id| *id.as_ref() == coin.txid)));
    world.members[1].approve(again).await.unwrap();
    let again = world.members[1].files.ready(&again).unwrap();
    let again = again.unwrap().bytes;

    let real = common::chain::chain_like(&shown);
    real.set(|node| {
        let is_from_us = |bytes: &[u8]| moved.contains(&common::chain::read(bytes).txid());
        node.mined.retain(|(_, bytes)| !is_from_us(bytes));
    });
    assert!(send_bytes(&real, &signed).await);
    real.mine(1);
    assert!(!send_bytes(&real, &again).await);
}

#[tokio::test]
async fn a_change_called_off_only_on_one_server_moves_the_money_once_and_everyone_follows() {
    let mut world = world((2, 3), 762, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let (change, _, _) = world.replace_the_third(763).await;
    for member in [0, 1] {
        world.members[member].approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    let state = world.members[0].state().await;
    let moves = state.change(&change).unwrap().moves[0].payments.clone();
    let files = world.members[1].files.clone();
    let signed: Vec<Vec<u8>> = moves
        .iter()
        .filter_map(|record| state.payment(record))
        .map(|payment| files.ready(&payment.live.id).unwrap().unwrap().bytes)
        .collect();
    let before = world.chain.height();
    let call_off = world.members[2]
        .at(async |desk| desk.call_off_change(&change, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    world.members[1].approve(call_off).await.unwrap();
    world.chain.mine(40);
    assert_eq!(world.members[0].change(change).await, ChangeStatus::Lapsed);
    let after = world.members[0].pay(9 * ZEC).await.unwrap();
    world.members[1].approve(after).await.unwrap();
    world.chain.mine(1);
    assert!(matches!(
        world.members[0].payment(after).await,
        PaymentStatus::Mined { .. }
    ));

    world.chain.reorganise_from(before + 1);
    world.chain.set(|node| node.mempool.clear());
    world.chain.mine_to(moves_at.max(world.chain.height() + 1));
    for bytes in &signed {
        use zafe_core::chain_access::ChainServer;
        world.chain.clone().send(bytes).await.unwrap();
    }
    world.chain.mine(1);
    for member in &mut world.members[0..2] {
        member.sync().await;
        assert!(member.follow().await.unwrap());
        assert!(member.total().await > 49 * ZEC);
    }
    let next = world.members[0].pay(ZEC).await.unwrap();
    world.members[1].approve(next).await.unwrap();
}

async fn after_two_changes(seed: u64) -> (World, [String; 2]) {
    let mut world = world((2, 3), seed, None, &[30 * ZEC]).await;
    let mut addresses = vec![world.address.clone()];
    for round in 1..=2 {
        let (change, joiner, material) = world.replace_the_third(seed + 10 * round).await;
        for member in &mut world.members[0..2] {
            member.approve_change(change).await.unwrap();
        }
        world.chain.mine(1);
        for member in &mut world.members[0..2] {
            assert!(member.follow().await.unwrap());
        }
        addresses.push(next_address(&material));
        let joined = joiner.settle(material, &world.chain);
        world.members[2] = joined;
        if round == 1 {
            world.members.rotate_left(1);
        }
    }
    (world, [addresses[0].clone(), addresses[1].clone()])
}

async fn move_what_is_late(world: &mut World) {
    for member in &mut world.members {
        let _ = member
            .at(async |desk| desk.move_late_coins(&mut rng()).await)
            .await
            .unwrap();
    }
    world.chain.mine(1);
}

async fn late_money_arrives(also_at_the_first_address: bool, seed: u64) -> Vec<(u64, usize, u8)> {
    let (mut world, [first, second]) = after_two_changes(seed).await;
    if also_at_the_first_address {
        world.chain.fund(&first, &[ZEC / 100]);
    }
    world.chain.fund(&second, &[5 * ZEC]);
    world.chain.mine(40);
    move_what_is_late(&mut world).await;
    late(&mut world.members[0]).await
}

#[tokio::test]
async fn late_money_at_the_last_address_can_be_moved() {
    assert_eq!(late_money_arrives(false, 1310).await, []);
}

#[tokio::test]
async fn a_strangers_coin_at_an_older_address_doesnt_lock_late_money_at_the_last_one() {
    assert_eq!(late_money_arrives(true, 1340).await, [(ZEC / 100, 1, 2)]);
}

struct CancelledBefore {
    world: World,
    newcomer: Member,
    cancelled: TxId,
}

async fn a_newcomer_after_a_cancel(seed: u64) -> CancelledBefore {
    a_newcomer_among((2, 3), seed).await
}

async fn a_newcomer_among((k, n): (u16, u16), seed: u64) -> CancelledBefore {
    let (needed, everyone) = (usize::from(k), usize::from(n));
    let staying: Vec<usize> = (0..everyone).filter(|member| *member != 2).collect();
    let approvers = &staying[..needed];
    let mut world = world((k, n), seed, Some(policy()), &[30 * ZEC, 20 * ZEC]).await;
    let cancelled = world.members[0].pay(4 * ZEC).await.unwrap();
    for member in &approvers[1..] {
        world.members[*member].approve(cancelled).await.unwrap();
    }
    world.chain.set(|node| node.mempool.clear());
    let answer = world.members[0]
        .at(async |desk| desk.cancel(&cancelled, &mut rng()).await)
        .await
        .unwrap();
    let Ok(Cancelled::Replaced(way_out)) = answer else {
        panic!("{answer:?}");
    };
    world.chain.set(|node| node.mempool.clear());
    for member in &approvers[1..] {
        world.members[*member].approve(way_out).await.unwrap();
    }
    let last = &world.members[*approvers.last().unwrap()];
    let cancel = last.files.ready(&way_out).unwrap().unwrap().bytes;
    world.chain.set(|node| node.mempool = vec![cancel]);
    world.chain.mine(1);
    let (change, joiner, material) = world.replace_the_third_among(seed + 1, &staying, k).await;
    for member in approvers {
        world.members[*member].approve_change(change).await.unwrap();
    }
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = world.members[0].change(change).await
    else {
        panic!("the move waits");
    };
    world.chain.mine_to(moves_at);
    world.members[0].sync().await;
    world.chain.mine(1);
    for member in &staying {
        assert!(world.members[*member].follow().await.unwrap());
    }
    world
        .chain
        .fund(&next_address(&material), &[100 * ZEC, 101 * ZEC]);
    world.chain.mine(1);
    let newcomer = joiner.settle(material, &world.chain);
    CancelledBefore {
        world,
        newcomer,
        cancelled,
    }
}

fn is_refused_for(refused: &Result<(), PayError>, payment: TxId) -> bool {
    matches!(refused, Err(PayError::MayPayTwice(found)) if found.payment == payment)
}

async fn seen_again(member: &mut Member, payment: TxId) -> Option<ProposedAgain> {
    member
        .at(async |desk| {
            let found = desk.state().payment(&payment).unwrap();
            desk.proposed_again(desk.state(), found)
        })
        .await
        .unwrap()
}

async fn proposed_again_by_two(seed: u64, amount: u64) -> (CancelledBefore, [TxId; 3]) {
    let mut now = a_newcomer_after_a_cancel(seed).await;
    let hers = now.newcomer.pay(amount).await.unwrap();
    for member in &mut now.world.members[0..2] {
        let refused = member.approve(hers).await;
        assert!(is_refused_for(&refused, now.cancelled), "{refused:?}");
    }
    let first = now.world.members[0].pay(amount).await.unwrap();
    let second = now.world.members[1].pay(amount).await.unwrap();
    let state = now.newcomer.state().await;
    let [original, first_of_two, second_of_two] =
        [hers, first, second].map(|id| state.payment(&id).unwrap());
    for again in [first_of_two, second_of_two] {
        assert!(again.replaces.contains(&hers));
        assert!(again.live.shares_a_coin(&original.live.coins));
        assert_eq!(again.purpose, original.purpose);
        assert_eq!(again.live.approvers.len(), 1, "only who proposed it");
    }
    assert!(first_of_two.live.shares_a_coin(&second_of_two.live.coins));
    let seen = seen_again(&mut now.newcomer, hers).await.unwrap();
    assert_eq!(
        (seen.id, seen.author, seen.i_approved),
        (second, now.world.members[1].pk(), false)
    );
    let own = seen_again(&mut now.world.members[1], hers).await.unwrap();
    assert!(own.i_approved);
    now.newcomer.approve(first).await.unwrap();
    (now, [hers, first, second])
}

#[tokio::test]
async fn a_newcomers_refused_payment_proposed_again_by_two_is_paid_once() {
    let (mut now, [hers, first, second]) = proposed_again_by_two(1350, 4 * ZEC).await;
    now.world.chain.mine(1);
    let paid = now.newcomer.payment(first).await;
    assert!(matches!(paid, PaymentStatus::Mined { .. }), "{paid:?}");
    for other in [hers, second] {
        let status = now.newcomer.payment(other).await;
        assert!(
            matches!(status, PaymentStatus::CoinsSpentElsewhere { .. }),
            "{status:?}"
        );
    }
}

#[tokio::test]
async fn a_newcomers_refused_payment_over_the_limit_waits_when_it_is_proposed_again() {
    let (mut now, [_, first, _]) = proposed_again_by_two(1352, 12 * ZEC).await;
    let status = now.newcomer.payment(first).await;
    assert!(
        matches!(status, PaymentStatus::Waiting { .. }),
        "{status:?}"
    );
}

#[tokio::test]
async fn a_different_payment_to_that_payee_leaves_the_newcomers_alone() {
    let mut now = a_newcomer_after_a_cancel(1354).await;
    let hers = now.newcomer.pay(4 * ZEC).await.unwrap();
    let other = now.world.members[0].pay(3 * ZEC).await.unwrap();
    let state = now.newcomer.state().await;
    assert!(state.payment(&other).unwrap().replaces.is_empty());
    assert_eq!(seen_again(&mut now.newcomer, hers).await, None);
}

#[tokio::test]
async fn a_newcomers_payment_is_approved_as_it_is_once_a_second_server_shows_the_cancel() {
    let mut now = a_newcomer_after_a_cancel(1356).await;
    let mut second = chain_like(&now.world.chain);
    for member in &mut now.world.members[0..2] {
        let wanted = member
            .at(async |desk| desk.for_a_second_server().unwrap())
            .await
            .unwrap();
        assert!(ask_a_second_server(&mut second, &member.files, &wanted)
            .await
            .unwrap());
    }
    let hers = now.newcomer.pay(4 * ZEC).await.unwrap();
    now.world.members[0].approve(hers).await.unwrap();
    now.world.chain.mine(1);
    let paid = now.newcomer.payment(hers).await;
    assert!(matches!(paid, PaymentStatus::Mined { .. }), "{paid:?}");
}

#[tokio::test]
async fn in_a_3_of_5_a_newcomers_payment_somebody_approved_is_proposed_again() {
    let mut now = a_newcomer_among((3, 5), 1360).await;
    let mut second = chain_like(&now.world.chain);
    let convinced = &mut now.world.members[1];
    let wanted = convinced
        .at(async |desk| desk.for_a_second_server().unwrap())
        .await
        .unwrap();
    assert!(ask_a_second_server(&mut second, &convinced.files, &wanted)
        .await
        .unwrap());
    let hers = now.newcomer.pay(4 * ZEC).await.unwrap();
    now.world.members[1].approve(hers).await.unwrap();
    let refused = now.world.members[0].approve(hers).await;
    assert!(is_refused_for(&refused, now.cancelled), "{refused:?}");
    let again = now.world.members[0].pay(4 * ZEC).await.unwrap();
    let state = now.newcomer.state().await;
    let original = state.payment(&hers).unwrap();
    let proposed = state.payment(&again).unwrap();
    assert!(proposed.replaces.contains(&hers));
    assert!(proposed.live.shares_a_coin(&original.live.coins));
    now.newcomer.approve(again).await.unwrap();
    now.world.members[1].approve(again).await.unwrap();
    now.world.chain.mine(1);
    let paid = now.newcomer.payment(again).await;
    assert!(matches!(paid, PaymentStatus::Mined { .. }), "{paid:?}");
    let first = now.newcomer.payment(hers).await;
    assert!(
        matches!(first, PaymentStatus::CoinsSpentElsewhere { .. }),
        "{first:?}"
    );
}

async fn move_everyone(now: &mut CancelledBefore) -> RelayClient {
    let new_home = start_relay_with(zafe_relay::Relay::new()).await;
    let first = &now.world.members[0];
    let started = zafe_core::node::move_vault(
        &first.relay,
        &first.id,
        &first.material,
        new_home.base_url(),
        None,
        &mut rng(),
    )
    .await
    .unwrap();
    let link = zafe_core::moves::MoveLink::decode(&started.link).unwrap();
    for member in [&now.world.members[1], &now.newcomer] {
        Box::pin(zafe_core::node::follow_move(
            &member.relay,
            &member.id,
            &member.material,
            &link,
            &mut rng(),
        ))
        .await
        .unwrap();
    }
    zafe_core::node::move_progress(&first.relay, &first.id, &first.material, &mut rng())
        .await
        .unwrap();
    let stayed = now.world.members[0..2].iter_mut();
    for member in stayed.chain([&mut now.newcomer]) {
        let copies = member.dir.path().join("log");
        member.material.relay = zafe_core::node::followed_relay_in(&copies, &member.material)
            .unwrap()
            .unwrap();
        member.relay = new_home
            .clone()
            .with_log_cache(Some(LogCache::in_dir(copies)));
    }
    new_home
}

fn restored_from(lost: &Member, material: VaultMaterial, chain: &TestChain) -> Member {
    let id = Identity::from_seeds(lost.id.seeds().clone());
    Member::new(&lost.relay, id, material, chain)
}

fn with_the_earlier_server_gone(material: &VaultMaterial) -> VaultMaterial {
    let mut material = material.clone();
    let before = material.before.as_mut().unwrap();
    before.relay.url = "http://127.0.0.1:9".into();
    material
}

async fn lacks_the_earlier_payments(member: &mut Member) -> bool {
    let seen = member.at(async |desk| Overview::of(desk)).await.unwrap();
    seen.unwrap().earlier_payments_unread
}

#[tokio::test]
async fn a_phone_restored_after_a_move_reads_the_earlier_log_at_the_earlier_server() {
    let mut now = a_newcomer_after_a_cancel(1370).await;
    move_everyone(&mut now).await;
    let hers = now.newcomer.pay(4 * ZEC).await.unwrap();
    let lost = &now.world.members[0];
    let mut restored = restored_from(lost, lost.material.clone(), &now.world.chain);
    assert!(!lacks_the_earlier_payments(&mut restored).await);
    let refused = restored.approve(hers).await;
    assert!(is_refused_for(&refused, now.cancelled), "{refused:?}");
}

#[tokio::test]
async fn a_restored_phone_says_when_it_couldnt_read_the_earlier_payments() {
    let mut now = a_newcomer_after_a_cancel(1371).await;
    let lost = &now.world.members[0];
    let gone = with_the_earlier_server_gone(&lost.material);
    let mut restored = restored_from(lost, gone, &now.world.chain);
    assert!(lacks_the_earlier_payments(&mut restored).await);
    assert!(!lacks_the_earlier_payments(&mut now.world.members[0]).await);
    assert!(!lacks_the_earlier_payments(&mut now.newcomer).await);
}

#[tokio::test]
async fn an_earlier_log_that_stops_before_the_change_isnt_taken_for_the_whole() {
    for (seed, is_server_gone) in [(1372, true), (1373, false)] {
        let mut now = a_newcomer_after_a_cancel(seed).await;
        let lost = &now.world.members[0];
        let material = match is_server_gone {
            true => with_the_earlier_server_gone(&lost.material),
            false => lost.material.clone(),
        };
        let mut restored = restored_from(lost, material, &now.world.chain);
        let before = restored.material.before.as_deref().unwrap();
        let copies = LogCache::in_dir(lost.dir.path().join("log"));
        let entries = copies.remains(&before.descriptor.vault_id).unwrap().entries;
        let formed = restored.material.descriptor.vault_id;
        let earlier = zafe_core::node::state_from_copy(&lost.relay, before).unwrap();
        let (state, _) = earlier.unwrap();
        let mut changes = state.changes.iter();
        let change = changes.find(|change| zafe_core::vault::next_vault_id(&change.id) == formed);
        let upto = usize::try_from(change.unwrap().index).unwrap() + 1;
        assert!(upto < entries.len());
        let first: Vec<Vec<u8>> = entries[..upto]
            .iter()
            .map(|entry| entry.to_bytes().unwrap())
            .collect();
        let cache = LogCache::in_dir(restored.dir.path().join("log"));
        zafe_core::node::install_log_copy(&cache, before, &first).unwrap();
        assert_eq!(
            lacks_the_earlier_payments(&mut restored).await,
            is_server_gone
        );
        let hers = now.newcomer.pay(4 * ZEC).await.unwrap();
        let answer = restored.approve(hers).await;
        assert!(is_refused_for(&answer, now.cancelled), "{answer:?}");
    }
}

#[tokio::test]
async fn a_phone_restored_after_the_change_still_knows_what_was_cancelled_before_it() {
    let mut now = a_newcomer_after_a_cancel(1358).await;
    let lost = &now.world.members[0];
    let mut restored = restored_from(lost, lost.material.clone(), &now.world.chain);
    let hers = now.newcomer.pay(4 * ZEC).await.unwrap();
    let refused = restored.approve(hers).await;
    assert!(is_refused_for(&refused, now.cancelled), "{refused:?}");
}
