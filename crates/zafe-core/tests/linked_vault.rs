pub mod common;

use std::{
    sync::{atomic::Ordering, Arc},
    time::{SystemTime, UNIX_EPOCH},
};

use common::{
    chain::{chain_like, TestChain, NOW, ZEC},
    regtest_terms,
    relay_vault::{start_relay_holding, start_relay_with, vault_with, HeldGrants},
};
use rand::{rngs::StdRng, SeedableRng};
use zafe_bonsai::rules::{Delay, Period, Rules};
use zafe_core::{
    chain_access::{confirm_height, Clock, VaultFiles},
    changes::{ChangeRequest, ChangeStatus},
    contact::Contact,
    file_key::FileKey,
    link::{
        computer::{self, PendingLink},
        next_context, phone,
        watch::Computer,
        LinkError, LinkMessage,
    },
    log_cache::LogCache,
    member_keys::PolicyTerms,
    network::ZafeNetwork,
    node::{append_event, load_state, LogAnchor, NodeError, SeqCounter, Terms, VaultMaterial},
    overview::{changes_watched, ChangeAction, Overview, Stage},
    payments::{Desk, PayError},
    pq::PqKeys,
    relay_client::{RelayClient, RelayClientError},
    vault::{PayeeTerms, Purpose, VaultEvent},
    view::ViewMaterial,
};
use zafe_proto::{Envelope, Identity, MailboxId};
use zcash_address::{ToAddress, ZcashAddress};
use zcash_protocol::consensus::NetworkType;

const DEEP: u32 = 30;
const DAY_SECS: u64 = 24 * 3600;

fn rng() -> StdRng {
    StdRng::from_entropy()
}

fn clock() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs()
}

fn payee(amount: u64) -> PayeeTerms {
    PayeeTerms {
        address: ZcashAddress::from_transparent_p2pkh(NetworkType::Regtest, [7; 20]).encode(),
        amount,
        memo: Vec::new(),
    }
}

fn files_in(dir: &tempfile::TempDir, id: &Identity, vault_id: MailboxId) -> VaultFiles {
    let key = FileKey::derive(&id.public().sig_pk, &vault_id);
    VaultFiles::new(dir.path().join(hex::encode(vault_id)), key)
}

fn own_log(relay: &RelayClient, dir: &tempfile::TempDir) -> RelayClient {
    relay
        .clone()
        .with_log_cache(Some(LogCache::in_dir(dir.path().join("log"))))
}

struct Phone {
    id: Identity,
    relay: RelayClient,
    material: VaultMaterial,
    chain: TestChain,
    dir: tempfile::TempDir,
}

impl Phone {
    async fn at<T>(
        &mut self,
        act: impl AsyncFnOnce(&mut Desk<'_, TestChain>) -> Result<T, PayError>,
    ) -> Result<T, PayError> {
        let files = files_in(&self.dir, &self.id, self.material.descriptor.vault_id);
        let mut desk = Desk::open(
            &self.relay,
            &self.id,
            &self.material,
            &mut self.chain,
            &files,
            NOW,
        )
        .await?;
        act(&mut desk).await
    }

    fn pk(&self) -> [u8; 32] {
        self.id.public().sig_pk
    }

    async fn sync(&mut self) {
        self.at(async |desk| desk.sync(&mut rng()).await)
            .await
            .unwrap();
    }

    async fn back_up(&self) {
        self.log(&VaultEvent::BackupVerified {
            epoch: self.material.descriptor.epoch,
            at: NOW,
        })
        .await;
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

    async fn ready(&mut self, change: [u8; 32]) {
        self.material = self
            .at(async |desk| desk.next_material(&change).await)
            .await
            .unwrap();
        self.at(async |desk| desk.ready(&change, NOW, &mut rng()).await)
            .await
            .unwrap();
    }

    async fn follow(&mut self) -> (VaultMaterial, usize) {
        let old = self.material.clone();
        let next = self.at(async |desk| desk.follow().await).await.unwrap();
        self.material = next.expect("the change is done");
        let told = self.tell(&old).await.unwrap();
        (old, told)
    }

    async fn tell(&self, old: &VaultMaterial) -> Result<usize, NodeError> {
        phone::notify_readers_moved(
            &self.relay,
            &self.relay,
            &self.id,
            old,
            &self.material,
            self.dir.path(),
        )
        .await
    }

    async fn unlink(&self, desk: &Watcher) {
        phone::unlink(
            &self.relay,
            &self.id,
            &self.material,
            &desk.pk(),
            self.dir.path(),
        )
        .await
        .unwrap();
    }
}

struct Watcher {
    pending: PendingLink,
    relay: RelayClient,
    view: ViewMaterial,
    chain: TestChain,
    dir: tempfile::TempDir,
}

impl Watcher {
    fn me(&self) -> &Identity {
        self.pending.identity()
    }

    fn pk(&self) -> [u8; 32] {
        self.me().public().sig_pk
    }

    async fn with<T>(&self, act: impl AsyncFnOnce(Computer<'_>, TestChain) -> T) -> T {
        let files = files_in(&self.dir, self.me(), self.view.descriptor.vault_id);
        let before = self.view.before.as_ref();
        let earlier = before.map(|view| files_in(&self.dir, self.me(), view.descriptor.vault_id));
        let computer = Computer {
            relay: &self.relay,
            me: self.me(),
            view: &self.view,
            files: &files,
            earlier_files: earlier.as_ref(),
        };
        act(computer, self.chain.clone()).await
    }

    async fn overview(&self) -> Result<Overview, PayError> {
        self.overview_at(NOW).await
    }

    async fn overview_at(&self, now: u64) -> Result<Overview, PayError> {
        self.with(async |computer, mut chain| Overview::of(&computer.read(&mut chain, now).await?))
            .await
    }

    async fn contact(&self) -> Contact {
        self.with(async |computer, _| Contact::kept(computer.files).unwrap().unwrap())
            .await
    }

    async fn address(&self) -> Result<String, PayError> {
        self.with(
            async |computer, mut chain| match computer.known_address().await? {
                Some(address) => Ok(address),
                None => computer.address_by(&computer.read(&mut chain, NOW).await?),
            },
        )
        .await
    }

    async fn draft(&self) -> Result<(), PayError> {
        self.with(async |computer, _| computer.send_draft("zcash:u1x?amount=1", clock()).await)
            .await
    }

    async fn next(&self) -> Result<ViewMaterial, PayError> {
        self.with(async |computer, mut chain| computer.follow(&mut chain, NOW).await)
            .await
    }

    async fn follow(&mut self) {
        self.view = self.next().await.unwrap();
    }
}

struct World {
    db: std::path::PathBuf,
    _dir: tempfile::TempDir,
    chain: TestChain,
    phones: Vec<Phone>,
    old_address: String,
}

async fn world(seed: u64, size: (u16, u16), policy: Option<PolicyTerms>) -> World {
    world_with(seed, size, policy, None).await
}

async fn testnet_world(seed: u64) -> World {
    world_of(seed, (2, 3), Terms::new(&ZafeNetwork::Test, 2), None).await
}

async fn world_with(
    seed: u64,
    size: (u16, u16),
    policy: Option<PolicyTerms>,
    held: Option<Arc<HeldGrants>>,
) -> World {
    let mut terms = regtest_terms();
    terms.policy = policy;
    world_of(seed, size, terms, held).await
}

async fn world_of(
    seed: u64,
    size: (u16, u16),
    terms: Terms,
    held: Option<Arc<HeldGrants>>,
) -> World {
    let dir = tempfile::tempdir().unwrap();
    let db = dir.path().join("relay.db");
    let store = zafe_relay::Relay::open(&db).unwrap();
    let relay = match held {
        Some(held) => start_relay_holding(store, held).await,
        None => start_relay_with(store).await,
    };
    let (ids, materials) = vault_with(&relay, size.0, size.1, seed, terms).await;
    let chain = TestChain::new();
    let old_address = materials[0].descriptor.vault().unwrap().address();
    chain.fund(&old_address, &[30 * ZEC, 20 * ZEC]);
    let phones = ids
        .into_iter()
        .zip(materials)
        .map(|(id, material)| {
            let dir = tempfile::tempdir().unwrap();
            Phone {
                relay: own_log(&relay, &dir),
                chain: chain.clone(),
                id,
                material,
                dir,
            }
        })
        .collect();
    World {
        db,
        _dir: dir,
        chain,
        phones,
        old_address,
    }
}

impl World {
    fn tell_addresses_apart(&self) {
        let vault = self.phones[0].material.descriptor.vault().unwrap();
        self.chain.set(|node| node.told_apart.push(vault));
    }

    async fn link(&self, phone: usize) -> Watcher {
        let phone = &self.phones[phone];
        let dir = tempfile::tempdir().unwrap();
        let relay = own_log(&phone.relay, &dir);
        let pending = PendingLink::new(relay.base_url(), clock(), &mut rng()).unwrap();
        let (me, material, code) = (&phone.id, &phone.material, pending.code().clone());
        phone::grant(&phone.relay, me, material, &code, phone.dir.path(), clock())
            .await
            .unwrap();
        let pinned = computer::await_hello(&relay, &pending, clock())
            .await
            .unwrap()
            .expect("the hello waits");
        let words = phone::await_words(&phone.relay, me, material, &code)
            .await
            .unwrap();
        assert_eq!(words.as_ref(), Some(&pinned.words));
        assert!(
            phone::send_material(&phone.relay, me, material, &code, phone.dir.path())
                .await
                .unwrap()
        );
        let view = computer::await_material(&relay, &pending, &pinned.words_match())
            .await
            .unwrap()
            .expect("the view waits");
        Watcher {
            pending,
            relay,
            view,
            chain: self.chain.clone(),
            dir,
        }
    }

    async fn remove(&mut self, leaver: usize, stay: &[usize], threshold: u16) -> [u8; 32] {
        let request = ChangeRequest {
            leaving: vec![self.phones[leaver].pk()],
            joining: 0,
            threshold,
        };
        let first = stay[0];
        let change = self.phones[first]
            .at(async |desk| desk.propose_change(request, &mut rng()).await)
            .await
            .unwrap();
        self.phones[first].sync().await;
        for phone in stay {
            self.phones[*phone].ready(change).await;
        }
        for phone in stay {
            self.phones[*phone]
                .at(async |desk| desk.approve_change(&change, &mut rng()).await)
                .await
                .unwrap();
        }
        self.phones[first].sync().await;
        change
    }

    fn deliver_again(&self, label: MailboxId, to: [u8; 32], from: [u8; 32], envelope: &[u8]) {
        let relay = rusqlite::Connection::open(&self.db).unwrap();
        let cursor: i64 = relay
            .query_row(
                "SELECT next_cursor FROM mailboxes WHERE id = ?1",
                [&label[..]],
                |row| row.get(0),
            )
            .unwrap();
        relay
            .execute(
                "INSERT INTO deliveries (mailbox, cursor, recipient, envelope, created_at, sender)
                 VALUES (?1, ?2, ?3, ?4, 0, ?5)",
                rusqlite::params![&label[..], cursor, &to[..], envelope, &from[..]],
            )
            .unwrap();
        relay
            .execute(
                "UPDATE mailboxes SET next_cursor = next_cursor + 1 WHERE id = ?1",
                [&label[..]],
            )
            .unwrap();
    }

    fn sent(&self, to: [u8; 32], from: [u8; 32]) -> Vec<Vec<u8>> {
        let relay = rusqlite::Connection::open(&self.db).unwrap();
        let mut rows = relay
            .prepare(
                "SELECT envelope FROM deliveries WHERE recipient = ?1 AND sender = ?2
                 ORDER BY cursor",
            )
            .unwrap();
        let found = rows
            .query_map([&to[..], &from[..]], |row| row.get(0))
            .unwrap();
        found.map(Result::unwrap).collect()
    }
}

fn link_error<T: std::fmt::Debug>(result: Result<T, PayError>) -> LinkError {
    match result {
        Err(PayError::Node(NodeError::Link(error))) => error,
        other => panic!("expected a link error, got {other:?}"),
    }
}

async fn send_next(phone: &Phone, old: &VaultMaterial, to: &Watcher, next: &ViewMaterial) {
    let reader = *to.me().public();
    let sealed = PqKeys::derive(to.me().seeds()).public().seal(
        &next_context(&reader, phone.id.public(), old.ids()),
        &next.to_bytes().unwrap(),
        &mut rand::rngs::OsRng,
    );
    let message = LinkMessage::NextVault { sealed };
    let envelope = Envelope::sealed(
        &phone.id,
        &reader,
        old.label(),
        SeqCounter::default().next_seq(),
        message.kind(),
        &message.to_padded(),
        &mut rand::rngs::OsRng,
    )
    .unwrap();
    phone.relay.send(&phone.id, &envelope).await.unwrap();
}

#[tokio::test]
async fn a_computer_sees_what_its_phone_sees_and_sends_nothing() {
    let mut world = world(201, (2, 3), None).await;
    let computer = world.link(0).await;
    assert!(matches!(
        computer.address().await,
        Err(PayError::BackupFirst)
    ));
    world.phones[0].back_up().await;
    assert_eq!(computer.address().await.unwrap(), world.old_address);
    let id = world.phones[0]
        .at(async |desk| desk.pay(vec![payee(ZEC)], &mut rng()).await)
        .await
        .unwrap()
        .0;
    let seen = computer.overview().await.unwrap();
    assert_eq!(seen.balance.total, 50 * ZEC);
    assert_eq!(seen.payment(&id).unwrap().stage, Stage::Open);
    let (checked, change) = computer
        .with(async |computer, mut chain| {
            let reading = computer.read(&mut chain, NOW).await.unwrap();
            let checked = reading.review_watched(&id).unwrap();
            (checked.payees.len(), checked.change)
        })
        .await;
    assert_eq!(checked, 1);
    assert!(change > 0);

    world.phones[1].chain.set(|node| node.swallows = true);
    world.phones[1]
        .at(async |desk| desk.approve(&id, &mut rng()).await)
        .await
        .unwrap();
    let offered = world.chain.offered();
    let seen = computer.overview().await.unwrap();
    assert_eq!(seen.payment(&id).unwrap().approvers.len(), 2);
    assert_eq!(
        world.chain.offered(),
        offered,
        "a computer never sends a payment"
    );
    let copied = computer
        .with(async |computer, _| {
            computer
                .last_seen()
                .unwrap()
                .map(|r| Overview::of(&r).unwrap())
        })
        .await
        .expect("its own copies are enough to show the vault again");
    assert_eq!(copied.balance.total, seen.balance.total);
    let phone = world.phones[0]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap();
    assert!(phone.payees.known.len() > 1);
    assert_eq!(seen.payees, phone.payees);
    assert_eq!(copied.payees, phone.payees);
}

#[tokio::test]
async fn a_computer_shows_the_true_record_of_a_transaction_logged_three_times() {
    let mut world = world(214, (2, 3), None).await;
    let computer = world.link(0).await;
    let id = world.phones[0]
        .at(async |desk| desk.pay(vec![payee(ZEC)], &mut rng()).await)
        .await
        .unwrap()
        .0;
    let first = world.phones[0]
        .at(async |desk| Ok(desk.state().payment(&id).unwrap().clone()))
        .await
        .unwrap();
    let again = |payees| VaultEvent::Payment {
        pczt: first.pczt.clone(),
        purpose: Purpose::Pay(payees),
        replaces: Vec::new(),
        cancel: None,
        at: NOW,
    };
    let taken_back = VaultEvent::TakeBack {
        record: first.record,
        at: NOW,
    };
    world.phones[0].log(&taken_back).await;
    world.phones[2].log(&again(vec![payee(2 * ZEC)])).await;
    world.phones[0].log(&again(vec![payee(ZEC)])).await;
    world.phones[1]
        .at(async |desk| desk.approve(&id, &mut rng()).await)
        .await
        .unwrap();

    let (records, approved) = computer
        .with(async |computer, mut chain| {
            let reading = computer.read(&mut chain, NOW).await.unwrap();
            let state = reading.state();
            let known = reading.record_for(state, &id).unwrap();
            assert_eq!(reading.one_record_each(state).count(), 1);
            (state.records_of(&id).count(), known.approvals.len())
        })
        .await;
    assert_eq!((records, approved), (3, 1));
    let seen = computer.overview().await.unwrap();
    let on_the_phone = world.phones[0]
        .at(async |desk| Overview::of(desk))
        .await
        .unwrap();
    let shown = seen.payment(&id).unwrap();
    assert_eq!(shown.payees, vec![payee(ZEC)]);
    assert_eq!(shown.author, world.phones[0].pk());
    assert_eq!(shown.approvers, vec![world.phones[1].pk()]);
    assert_eq!(seen.payments, on_the_phone.payments);
    assert_eq!(seen.balance, on_the_phone.balance);
}

#[tokio::test]
async fn a_computer_retires_the_old_address_without_its_phone_then_follows() {
    let mut world = world(202, (2, 3), None).await;
    let mut computer = world.link(0).await;
    let leavers = world.link(2).await;
    world.phones[0].back_up().await;
    world.phones[2].back_up().await;
    assert_eq!(computer.address().await.unwrap(), world.old_address);
    let change = world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1);

    let views = computer
        .with(async |computer, mut chain| {
            changes_watched(&computer.read(&mut chain, NOW).await.unwrap()).unwrap()
        })
        .await;
    assert_eq!(views[0].id, change);
    assert!(matches!(views[0].status, ChangeStatus::Done { .. }));
    assert_eq!(views[0].action, ChangeAction::Nothing);
    assert!(!views[0].can_follow && !views[0].can_take_back);
    assert!(matches!(
        link_error(computer.address().await),
        LinkError::PhoneFirst
    ));
    assert!(matches!(
        link_error(computer.draft().await),
        LinkError::PhoneFirst
    ));

    world.chain.mine(DEEP);
    assert!(matches!(
        link_error(computer.overview().await),
        LinkError::PhoneFirst
    ));
    assert!(matches!(
        link_error(leavers.overview().await),
        LinkError::OwnerLeft
    ));
    assert!(matches!(
        link_error(computer.next().await),
        LinkError::NothingToFollow
    ));

    let (_, told) = world.phones[0].follow().await;
    assert_eq!(told, 1);
    assert!(matches!(
        link_error(computer.overview().await),
        LinkError::NewMembers
    ));
    computer.follow().await;
    assert!(computer.view.before.is_some());
    let phones = world.phones[0].material.clone();
    assert_eq!(computer.view.ids(), phones.ids());
    let new = phones.descriptor.vault().unwrap().address();
    assert_ne!(new, world.old_address);
    computer.overview().await.unwrap();
    assert_eq!(computer.address().await.unwrap(), new);
    computer.draft().await.unwrap();
    assert_eq!(
        world.phones[0].tell(&phones).await.unwrap(),
        0,
        "telling again tells nobody twice"
    );
    assert!(leavers.next().await.is_err());

    world.phones[0].unlink(&computer).await;
    assert!(matches!(
        computer.overview().await,
        Err(PayError::Node(NodeError::Relay(
            RelayClientError::ReaderRevoked
        )))
    ));
}

#[tokio::test]
async fn a_computer_that_was_off_follows_two_changes_one_after_the_other() {
    let mut world = world(203, (2, 4), None).await;
    let mut computer = world.link(0).await;
    let first = world.sent(computer.pk(), world.phones[0].pk());
    world.remove(3, &[0, 1, 2], 2).await;
    world.chain.mine(1 + DEEP);
    let before = world.phones[0].material.clone();
    world.tell_addresses_apart();
    world.phones[0].follow().await;
    for phone in [1, 2] {
        world.phones[phone].follow().await;
    }
    let next = world.sent(computer.pk(), world.phones[0].pk());
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    world.phones[0].follow().await;
    world.tell_addresses_apart();

    computer.follow().await;
    assert!(matches!(
        link_error(computer.overview().await),
        LinkError::NewMembers
    ));
    let middle = computer.view.clone();
    computer.follow().await;
    assert_eq!(computer.view.ids(), world.phones[0].material.ids());
    assert_eq!(computer.view.earlier().len(), 2);
    assert_eq!(computer.view.earlier()[0].ids(), middle.ids());
    let seen = computer.overview().await.unwrap();
    assert!(seen.balance.total > 49 * ZEC);

    let phone = world.phones[0].pk();
    for envelope in first.iter().chain(&next) {
        world.deliver_again(computer.view.label(), computer.pk(), phone, envelope);
    }
    computer.overview().await.unwrap();
    assert!(
        matches!(
            link_error(computer.next().await),
            LinkError::NothingToFollow
        ),
        "an earlier vault's messages put back by the server change nothing"
    );
    assert_ne!(before.ids(), computer.view.ids());
}

#[tokio::test]
async fn a_computer_follows_only_to_the_vault_its_own_log_names() {
    let mut world = world(204, (2, 3), None).await;
    let mut computer = world.link(0).await;
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let old = world.phones[0].material.clone();
    let phone = &mut world.phones[0];
    phone.material = phone
        .at(async |desk| desk.follow().await)
        .await
        .unwrap()
        .unwrap();
    let phone = &world.phones[0];
    let honest = {
        let mut view = phone::view_of(&phone.material, phone.relay.base_url(), phone.id.public());
        view.relay.label = phone.material.label();
        view
    };
    let mut other_vault = honest.clone();
    other_vault.descriptor.vault_id = [9; 16];
    let mut other_key = honest.clone();
    other_key.log_key = [7; 32];
    let mut other_owner = honest.clone();
    other_owner.owner = *world.phones[1].id.public();
    let mut other_server = honest.clone();
    other_server.relay.url = "http://127.0.0.1:9".into();
    let mut other_mailbox = honest.clone();
    other_mailbox.relay.label = [5; 16];
    let mut with_a_past = honest.clone();
    with_a_past.before = Some(Box::new(honest.clone()));
    for forged in [
        other_vault,
        other_key,
        other_owner,
        other_server,
        other_mailbox,
        with_a_past,
    ] {
        send_next(phone, &old, &computer, &forged).await;
        assert!(matches!(
            link_error(computer.next().await),
            LinkError::BadMaterial(_)
        ));
    }

    let (reader, stranger) = (*computer.me().public(), &world.phones[1]);
    let message = LinkMessage::NextVault { sealed: vec![1] };
    let forged = Envelope::sealed(
        &stranger.id,
        &reader,
        old.label(),
        u64::MAX / 4,
        message.kind(),
        &message.to_padded(),
        &mut rand::rngs::OsRng,
    )
    .unwrap();
    world.deliver_again(
        old.label(),
        reader.sig_pk,
        stranger.pk(),
        &forged.to_bytes().unwrap(),
    );
    assert_eq!(world.phones[0].tell(&old).await.unwrap(), 1);
    computer.follow().await;
    assert_eq!(computer.view.ids(), world.phones[0].material.ids());
}

#[tokio::test]
async fn a_view_sent_before_the_money_moved_is_not_followed() {
    let mut world = world(205, (2, 3), None).await;
    let computer = world.link(0).await;
    let old = world.phones[0].material.clone();
    world.remove(2, &[0, 1], 2).await;
    let next = world.phones[0].material.clone();
    let material = next.next.as_deref().unwrap_or(&next).clone();
    let phone = &world.phones[0];
    let view = phone::view_of(&material, phone.relay.base_url(), phone.id.public());
    send_next(phone, &old, &computer, &view).await;
    assert!(matches!(
        computer.next().await,
        Err(PayError::Node(NodeError::NotReady(_)))
    ));
}

#[tokio::test]
async fn a_computer_whose_key_the_phone_lost_is_unlinked_at_the_change() {
    let mut world = world(206, (2, 3), None).await;
    let computer = world.link(0).await;
    std::fs::remove_dir_all(world.phones[0].dir.path().join("link-readers")).unwrap();
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let (_, told) = world.phones[0].follow().await;
    assert_eq!(told, 0);
    assert!(matches!(
        computer.next().await,
        Err(PayError::Node(NodeError::Relay(
            RelayClientError::ReaderRevoked
        )))
    ));
    let linked = phone::linked(
        &world.phones[0].relay,
        &world.phones[0].id,
        &world.phones[0].material,
    )
    .await
    .unwrap();
    assert!(linked.is_empty(), "it was never let into the new vault");
}

#[tokio::test]
async fn an_unlinked_computer_isnt_taken_along() {
    let mut world = world(207, (2, 3), None).await;
    let gone = world.link(0).await;
    let kept = world.link(0).await;
    world.phones[0].unlink(&gone).await;
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let (_, told) = world.phones[0].follow().await;
    assert_eq!(told, 1);
    kept.next().await.unwrap();
    assert!(gone.next().await.is_err());
}

#[tokio::test]
async fn a_server_that_forgets_an_unlink_never_brings_the_computer_back() {
    let mut world = world(212, (2, 3), None).await;
    let gone = world.link(0).await;
    world.phones[0].unlink(&gone).await;
    let relay = rusqlite::Connection::open(&world.db).unwrap();
    let restored = relay
        .execute(
            "UPDATE readers SET revoked = 0 WHERE reader_sig = ?1",
            [&gone.pk()[..]],
        )
        .unwrap();
    assert_eq!(restored, 1);
    gone.overview().await.unwrap();
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let (_, told) = world.phones[0].follow().await;
    assert_eq!(told, 0);
    assert!(gone.next().await.is_err());
    let phone = &world.phones[0];
    let linked = phone::linked(&phone.relay, &phone.id, &phone.material)
        .await
        .unwrap();
    assert!(linked.is_empty(), "the server let it into the new vault");
}

#[tokio::test]
async fn unlinking_before_the_computer_followed_ends_it_in_both_vaults() {
    let mut world = world(208, (2, 3), None).await;
    let computer = world.link(0).await;
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    world.phones[0].follow().await;
    world.phones[0].unlink(&computer).await;
    assert!(matches!(
        computer.next().await,
        Err(PayError::Node(NodeError::Relay(
            RelayClientError::ReaderRevoked
        )))
    ));
}

#[tokio::test]
async fn a_waiting_payment_shows_its_send_height_and_stays_unsent() {
    let policy = PolicyTerms::from(Rules {
        limit: ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    });
    let mut world = world(209, (2, 3), Some(policy)).await;
    let computer = world.link(0).await;
    let id = world.phones[0]
        .at(async |desk| desk.pay(vec![payee(5 * ZEC)], &mut rng()).await)
        .await
        .unwrap()
        .0;
    world.phones[1]
        .at(async |desk| desk.approve(&id, &mut rng()).await)
        .await
        .unwrap();
    let seen = computer.overview().await.unwrap();
    let payment = seen.payment(&id).unwrap();
    assert!(matches!(payment.stage, Stage::Waiting { .. }));
    let sends_at = payment.sends_at.unwrap();
    assert!(seen.policy.now.is_some());
    world.chain.mine_to(sends_at + 1);
    let offered = world.chain.offered();
    computer.overview().await.unwrap();
    assert_eq!(world.chain.offered(), offered);
}

#[tokio::test]
async fn a_server_that_drops_the_newest_entry_is_caught() {
    let world = world(210, (2, 3), None).await;
    let computer = world.link(0).await;
    world.phones[0].back_up().await;
    computer.address().await.unwrap();
    computer.overview().await.unwrap();
    let relay = rusqlite::Connection::open(&world.db).unwrap();
    relay
        .execute(
            "DELETE FROM log_entries WHERE mailbox = ?1 AND idx =
             (SELECT MAX(idx) FROM log_entries WHERE mailbox = ?1)",
            [&computer.view.label()[..]],
        )
        .unwrap();
    assert!(matches!(
        computer.overview().await,
        Err(PayError::Node(NodeError::RelayRolledBack { .. }))
    ));
    assert!(matches!(
        computer.address().await,
        Err(PayError::Node(NodeError::RelayRolledBack { .. }))
    ));
}

#[tokio::test]
async fn a_payment_that_can_still_leave_the_old_address_shows_after_following() {
    let policy = PolicyTerms::from(Rules {
        limit: ZEC,
        period: Period::SevenDays,
        delay: Delay::OneDay,
    });
    let mut world = world(211, (2, 3), Some(policy)).await;
    let mut computer = world.link(0).await;
    let id = world.phones[0]
        .at(async |desk| desk.pay(vec![payee(5 * ZEC)], &mut rng()).await)
        .await
        .unwrap()
        .0;
    world.phones[1]
        .at(async |desk| desk.approve(&id, &mut rng()).await)
        .await
        .unwrap();
    let seen = computer.overview().await.unwrap();
    let sends_at = seen.payment(&id).unwrap().sends_at.unwrap();
    world.chain.mine(10);
    let change = world.remove(2, &[0, 1], 2).await;
    let status = world.phones[0]
        .at(async |desk| Ok(desk.change_status(desk.state().change(&change).unwrap())))
        .await
        .unwrap();
    let ChangeStatus::Approved {
        sends_at: Some(moves_at),
    } = status
    else {
        panic!("the move waits: {status:?}");
    };
    assert!(sends_at < moves_at);
    world.chain.mine_to(sends_at);
    world.phones[0].sync().await;
    let payment_at = world.chain.0.lock().unwrap().mined.len();
    world.chain.mine(1);
    world.chain.set(|node| node.hides = vec![payment_at]);
    world.chain.mine_to(moves_at);
    world.phones[0].sync().await;
    world.chain.mine(1 + DEEP);
    world.phones[0].follow().await;

    computer.follow().await;
    let offered = world.chain.offered();
    let seen = computer.overview().await.unwrap();
    let payment = seen.payment(&id).expect("the old vault's payment shows");
    assert!(payment.is_at_an_earlier_address);
    assert_eq!(payment.stage, Stage::Approved);
    let terms = computer
        .with(async |computer, mut chain| {
            let reading = computer.read(&mut chain, NOW).await.unwrap();
            reading.terms_before(&id)
        })
        .await
        .expect("its fee shows without a review by the new members");
    assert!(terms.is_approved && terms.waits && terms.fee > 0);
    assert_eq!(world.chain.offered(), offered);
}

#[tokio::test]
async fn a_second_computer_with_the_code_gets_nothing() {
    let world = world(213, (2, 3), None).await;
    let phone = &world.phones[0];
    let dir = tempfile::tempdir().unwrap();
    let relay = own_log(&phone.relay, &dir);
    let pending = PendingLink::new(relay.base_url(), clock(), &mut rng()).unwrap();
    let thief = PendingLink::new(relay.base_url(), clock(), &mut rng()).unwrap();
    let mut altered = pending.code().clone();
    altered.pq_key_hash = thief.code().pq_key_hash;
    let state = phone.dir.path();
    phone::grant(
        &phone.relay,
        &phone.id,
        &phone.material,
        &altered,
        state,
        clock(),
    )
    .await
    .unwrap();
    let label = phone.material.label();
    let read = relay.inbox(thief.identity(), label, 0).await;
    assert!(
        matches!(read, Err(RelayClientError::Status { status: 403, .. })),
        "the grant names the first computer's key"
    );
    computer::await_hello(&relay, &pending, clock())
        .await
        .unwrap()
        .expect("the hello waits");
    let answer = phone::await_words(&phone.relay, &phone.id, &phone.material, &altered).await;
    assert!(matches!(answer, Err(NodeError::Link(LinkError::WrongKey))));
    let sent =
        phone::send_material(&phone.relay, &phone.id, &phone.material, &altered, state).await;
    assert!(matches!(sent, Err(NodeError::Link(LinkError::WrongKey))));
}

#[tokio::test]
async fn an_address_asked_for_before_a_new_reading_isnt_the_retired_one() {
    let mut world = world(301, (2, 3), None).await;
    let computer = world.link(0).await;
    world.phones[0].back_up().await;
    computer.overview().await.unwrap();
    assert_eq!(computer.address().await.unwrap(), world.old_address);
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let shown = computer.address().await;
    assert!(
        shown.is_err(),
        "the vault moved 30 blocks ago and the computer still gives out {shown:?}"
    );
}

#[tokio::test]
async fn a_dead_earlier_server_doesnt_leave_a_newer_computer_behind() {
    let mut world = world(302, (2, 3), None).await;
    let mut computer = world.link(0).await;
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let phone = &mut world.phones[0];
    let before_the_server_move = VaultMaterial {
        relay: zafe_core::node::VaultRelay {
            url: "http://127.0.0.1:9".into(),
            label: [6; 16],
            create_token: None,
        },
        ..phone.material.clone()
    };
    phone.material = phone
        .at(async |desk| desk.follow().await)
        .await
        .unwrap()
        .unwrap();
    let dead = phone.relay.at("http://127.0.0.1:9");
    let told = phone::notify_readers_moved(
        &dead,
        &phone.relay,
        &phone.id,
        &before_the_server_move,
        &phone.material,
        phone.dir.path(),
    )
    .await;
    let next = computer.next().await;
    assert!(
        next.is_ok(),
        "linked on the live server, never told: phone {:?}, computer {:?}",
        told.map_err(|error| error.to_string()),
        next.map(|_| ()).map_err(|error| error.to_string()),
    );
    computer.view = next.unwrap();
    computer.overview().await.unwrap();
}

#[tokio::test]
async fn an_unlink_while_the_phone_tells_its_computers_holds() {
    let held = Arc::new(HeldGrants::default());
    let mut world = world_with(303, (2, 3), None, Some(held.clone())).await;
    let computer = world.link(0).await;
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let old = world.phones[0].material.clone();
    let phone = &mut world.phones[0];
    phone.material = phone
        .at(async |desk| desk.follow().await)
        .await
        .unwrap()
        .unwrap();
    let phone = &world.phones[0];
    held.is_on.store(true, Ordering::SeqCst);
    let unlinked_meanwhile = async {
        held.asked.notified().await;
        let inbox = zafe_core::link::read(
            &computer.relay,
            computer.me(),
            old.label(),
            phone.id.public(),
        )
        .await
        .unwrap();
        let context = next_context(computer.me().public(), phone.id.public(), old.ids());
        let taken = inbox.messages.iter().find_map(|r| match &r.message {
            LinkMessage::NextVault { sealed } => PqKeys::derive(computer.me().seeds())
                .open(&context, sealed)
                .ok(),
            _ => None,
        });
        phone.unlink(&computer).await;
        held.let_go.notify_one();
        ViewMaterial::from_bytes(&taken.expect("the view waits")).unwrap()
    };
    let (_, view) = tokio::join!(phone.tell(&old), unlinked_meanwhile);
    let linked = phone::linked(&phone.relay, &phone.id, &phone.material)
        .await
        .unwrap();
    let read = computer::load_view(&computer.relay, computer.me(), &view).await;
    assert!(
        read.is_err(),
        "unlinked, and reading the new vault: {} of the phone's computers are active there",
        linked.iter().filter(|r| !r.revoked).count(),
    );
}

#[tokio::test]
async fn unlinking_on_the_computer_ends_it_in_every_mailbox() {
    let mut world = world(304, (2, 3), None).await;
    let computer = world.link(0).await;
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let (_, told) = world.phones[0].follow().await;
    assert_eq!(told, 1);
    computer::unlink(&computer.relay, computer.me(), &computer.view)
        .await
        .unwrap();
    let phone = &world.phones[0];
    let linked = phone::linked(&phone.relay, &phone.id, &phone.material)
        .await
        .unwrap();
    assert_eq!(linked.len(), 1);
    assert!(
        linked[0].revoked,
        "unlinked, and still one of the phone's computers in the new vault"
    );
    computer::unlink(&computer.relay, computer.me(), &computer.view)
        .await
        .unwrap();
}

#[tokio::test]
async fn a_link_left_open_before_the_members_changed_ends_at_the_next_sweep() {
    let mut world = world(305, (2, 3), None).await;
    let phone = &world.phones[0];
    let left = PendingLink::new(phone.relay.base_url(), clock(), &mut rng()).unwrap();
    let state = phone.dir.path();
    phone::grant(
        &phone.relay,
        &phone.id,
        &phone.material,
        left.code(),
        state,
        clock(),
    )
    .await
    .unwrap();
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    let phone = &mut world.phones[0];
    let old = phone.material.clone();
    phone.material = phone
        .at(async |desk| desk.follow().await)
        .await
        .unwrap()
        .unwrap();
    let state = phone.dir.path();
    let settled = phone::settle_pending(&phone.relay, &phone.id, &phone.material, state, &[])
        .await
        .unwrap();
    assert_eq!(settled, 1);
    assert!(phone::pending_grants(state, &phone.id, &old)
        .unwrap()
        .is_empty());
    let there = phone::linked(&phone.relay, &phone.id, &old).await.unwrap();
    assert!(there.iter().all(|reader| reader.revoked));
}

#[tokio::test]
async fn a_height_a_server_made_up_never_moves_a_computer_or_gives_an_address() {
    let mut world = testnet_world(401).await;
    let mut computer = world.link(0).await;
    world.phones[0].back_up().await;
    assert_eq!(computer.overview().await.unwrap().clock, Clock::Fits);
    let change = world.remove(2, &[0, 1], 2).await;
    assert_eq!(computer.address().await.unwrap(), world.old_address);

    let liar = chain_like(&world.chain);
    liar.mine(5000);
    computer.chain = liar.clone();
    let seen = computer.overview().await.unwrap();
    assert_eq!(seen.clock, Clock::Ahead);
    assert_eq!(seen.server_height, liar.height());
    assert!(
        seen.tip.height < world.chain.height() + 1000,
        "the computer shows its own clock's height, not {}",
        seen.tip.height
    );
    let views = computer
        .with(async |computer, mut chain| {
            changes_watched(&computer.read(&mut chain, NOW).await.unwrap()).unwrap()
        })
        .await;
    assert_eq!(views[0].id, change);
    assert!(
        matches!(views[0].status, ChangeStatus::Approved { .. }),
        "{:?}",
        views[0].status
    );
    let shown = computer.address().await;
    assert!(matches!(shown, Err(PayError::OffTheClock)), "{shown:?}");

    world.chain.mine(1);
    let liar = chain_like(&world.chain);
    liar.mine(5000);
    computer.chain = liar;
    let seen = computer.overview().await;
    assert!(seen.is_ok(), "mined, but not known to be settled: {seen:?}");
    assert!(matches!(
        link_error(computer.address().await),
        LinkError::PhoneFirst
    ));

    computer.chain = world.chain.clone();
    world.chain.mine(DEEP);
    assert!(matches!(
        link_error(computer.overview().await),
        LinkError::PhoneFirst
    ));
}

#[tokio::test]
async fn a_computer_follows_nobody_on_a_made_up_height() {
    let mut world = testnet_world(402).await;
    let mut computer = world.link(0).await;
    computer.overview().await.unwrap();
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    world.phones[0].follow().await;
    let liar = chain_like(&world.chain);
    liar.mine(5000);
    computer.chain = liar;
    let followed = computer.next().await.map(drop);
    assert!(
        matches!(followed, Err(PayError::OffTheClock)),
        "{followed:?}"
    );
    computer.chain = world.chain.clone();
    computer.follow().await;
}

#[tokio::test]
async fn a_computer_keeps_its_clock_when_it_follows_new_members() {
    let mut world = testnet_world(403).await;
    let mut computer = world.link(0).await;
    computer.overview().await.unwrap();
    world.remove(2, &[0, 1], 2).await;
    world.chain.mine(1 + DEEP);
    world.phones[0].follow().await;
    computer.follow().await;

    let liar = chain_like(&world.chain);
    liar.mine(5000);
    computer.chain = liar;
    assert_eq!(computer.overview().await.unwrap().clock, Clock::Ahead);
    computer.chain = world.chain.clone();
    assert_eq!(computer.overview().await.unwrap().clock, Clock::Fits);
}

#[tokio::test]
async fn two_servers_that_agree_end_a_computers_doubt_about_the_height() {
    let world = testnet_world(404).await;
    let computer = world.link(0).await;
    computer.overview().await.unwrap();
    world.chain.mine(2000);
    assert_eq!(computer.overview().await.unwrap().clock, Clock::Ahead);
    let mut second = chain_like(&world.chain);
    computer
        .with(async |computer, mut chain| {
            confirm_height(&mut chain, &mut second, computer.files, NOW)
                .await
                .unwrap()
        })
        .await;
    assert_eq!(computer.overview().await.unwrap().clock, Clock::Fits);
}

#[tokio::test]
async fn money_one_server_made_up_or_hid_leaves_the_computer_with_that_server() {
    let world = world(405, (2, 3), None).await;
    let mut computer = world.link(0).await;
    let total = |seen: Overview| seen.balance.total;
    let honest = world.chain.clone();
    assert_eq!(total(computer.overview().await.unwrap()), 50 * ZEC);

    let liar = chain_like(&honest);
    liar.fund(&world.old_address, &[1000 * ZEC]);
    liar.mine(500);
    computer.chain = liar;
    assert_eq!(total(computer.overview().await.unwrap()), 1050 * ZEC);

    honest.fund(&world.old_address, &[7 * ZEC]);
    honest.mine(600);
    let hider = chain_like(&honest);
    hider.set(|node| node.hides = vec![2]);
    computer.chain = hider;
    assert_eq!(total(computer.overview().await.unwrap()), 50 * ZEC);
    honest.mine(600);
    computer.chain = honest;
    assert_eq!(total(computer.overview().await.unwrap()), 57 * ZEC);
}

#[tokio::test]
async fn a_deposit_a_server_hid_at_first_shows_on_the_computer_within_a_day() {
    let world = world(406, (2, 3), None).await;
    let computer = world.link(0).await;
    world.chain.set(|node| node.hides = vec![1]);
    assert_eq!(computer.overview().await.unwrap().balance.total, 30 * ZEC);
    world.chain.set(|node| node.hides = Vec::new());
    world.chain.mine(500);
    let seen = computer.overview_at(NOW + DAY_SECS).await.unwrap();
    assert_eq!(seen.balance.total, 50 * ZEC);
}

#[tokio::test]
async fn a_computer_notices_a_server_that_hides_entries() {
    let mut world = world(407, (2, 3), None).await;
    let computer = world.link(0).await;
    let owner = world.phones[0].pk();
    world.phones[0].sync().await;
    computer.overview().await.unwrap();
    let told = computer.contact().await;
    assert_eq!(told.others.len(), 3);
    assert!(told.others.iter().all(|other| !other.knows_other_entries));
    assert!(told
        .others
        .iter()
        .all(|other| other.at.is_some() == (other.member == owner)));
    assert_eq!(told.quiet_since(NOW + 2 * DAY_SECS), None);
    assert_eq!(told.quiet_since(NOW + 3 * DAY_SECS), None);

    world.phones[0].back_up().await;
    let phone = &world.phones[0];
    let (log, _) = load_state(&phone.relay, &phone.id, &phone.material)
        .await
        .unwrap();
    let relay = rusqlite::Connection::open(&world.db).unwrap();
    relay
        .execute(
            "DELETE FROM log_entries WHERE mailbox = ?1 AND idx =
             (SELECT MAX(idx) FROM log_entries WHERE mailbox = ?1)",
            [&computer.view.label()[..]],
        )
        .unwrap();
    phone
        .relay
        .leave_note(
            &phone.id,
            phone.material.label(),
            &LogAnchor::of(&log),
            NOW + 3600,
        )
        .await
        .unwrap();
    let heard = NOW + 3600;
    computer.overview_at(heard).await.unwrap();
    let told = computer.contact().await;
    for other in &told.others {
        assert_eq!(other.knows_other_entries, other.member == owner);
    }
    for day in 1..=3 {
        let now = heard + day * DAY_SECS;
        computer.overview_at(now).await.unwrap();
        let silence = computer.contact().await.quiet_since(now);
        assert_eq!(silence, (day == 3).then_some(heard), "day {day}");
    }
}

#[tokio::test]
async fn a_computer_leaves_no_note_and_works_with_a_server_that_shows_it_none() {
    let world = world(408, (2, 3), None).await;
    let computer = world.link(0).await;
    computer.overview().await.unwrap();
    let relay = rusqlite::Connection::open(&world.db).unwrap();
    let notes: i64 = relay
        .query_row("SELECT COUNT(*) FROM notes", [], |row| row.get(0))
        .unwrap();
    assert_eq!(notes, 0);
    relay.execute("DROP TABLE notes", []).unwrap();
    computer.overview_at(NOW + 2 * 3600).await.unwrap();
    assert_eq!(computer.contact().await.read_at, NOW);
}
