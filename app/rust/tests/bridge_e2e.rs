use std::{path::PathBuf, process::Command, time::Duration};

use rust_lib_zafe::api::{
    app::init_storage,
    error::ZafeErrorKind,
    link, linked,
    members::{self, MemberChangeAction, MemberChangeInfo, MemberChangeStage},
    vault::{self, SpendingPolicy, VaultTerms},
    vault_log,
    vault_ops::{
        self, ChangeDeclineResult, MyVote, PastKind, PastPayment, PaymentInput, ProposalInfo,
        ProposalStage, RefusalDetail, RefusalReason, SentBefore, SpenderKind, VaultSource,
        VaultSourceKind,
    },
};

const ZEC: u64 = 100_000_000;
const PAYEE: &str = "tmEZhbWHTpdKMw5it8YDspUXSMGQyFwovpU";

struct Phone {
    seeds: Vec<u8>,
    material: Vec<u8>,
    dir: PathBuf,
}

fn server() -> String {
    std::env::var("ZAFE_SERVER").expect("run scripts/bridge-e2e.sh")
}

fn is_done(args: &[&str]) -> bool {
    Command::new(std::env::var("THS").unwrap())
        .args(["--name", &std::env::var("ZAFE_REGTEST_NAME").unwrap()])
        .args(args)
        .stdout(std::process::Stdio::null())
        .status()
        .unwrap()
        .success()
}

fn ths(args: &[&str]) {
    let tries = match args[0] {
        "faucet" => 6,
        _ => 1,
    };
    assert!((0..tries).any(|_| is_done(args)), "ths {args:?}");
}

fn mine(blocks: u32) {
    const AT_ONCE: u32 = 1000;
    let end = vault::chain_tip(server()).unwrap() + blocks;
    for left in (1..=blocks).rev().step_by(AT_ONCE as usize) {
        let part = left.min(AT_ONCE);
        let is_synced = is_done(&["mine", &part.to_string()]);
        let reached = end - (left - part);
        let is_mined = poll_tip(reached);
        assert!(is_mined, "the server didn't reach {reached}: {is_synced}");
    }
}

fn poll_tip(height: u32) -> bool {
    (0..240).any(|_| {
        let is_there = vault::chain_tip(server()).unwrap() >= height;
        if !is_there {
            std::thread::sleep(Duration::from_millis(250));
        }
        is_there
    })
}

impl Phone {
    fn new(root: &std::path::Path, name: &str) -> Self {
        Self {
            seeds: vault::generate_identity().seeds,
            material: Vec::new(),
            dir: root.join(name),
        }
    }

    fn here(&self) {
        let path = |name: &str| self.dir.join(name).to_string_lossy().into_owned();
        init_storage(path("log"), path("vaults"));
    }

    fn setup_dir(&self) -> String {
        let dir = self.dir.join("setup");
        std::fs::create_dir_all(&dir).unwrap();
        dir.to_string_lossy().into_owned()
    }

    fn source(&self) -> VaultSource {
        self.here();
        VaultSource {
            kind: VaultSourceKind::Member,
            seeds: self.seeds.clone(),
            bytes: self.material.clone(),
        }
    }

    fn payment(&self, id: &str) -> ProposalInfo {
        vault_ops::list_proposals(self.source(), server())
            .unwrap()
            .into_iter()
            .find(|payment| payment.id == id)
            .unwrap()
    }

    fn balance(&self) -> vault_ops::Balance {
        vault_ops::vault_balance(self.source(), server()).unwrap()
    }
}

fn pay(amount_zat: u64) -> Vec<PaymentInput> {
    vec![PaymentInput {
        address: PAYEE.into(),
        amount_zat,
        memo: String::new(),
    }]
}

fn set_up(phones: &mut [Phone], policy: Option<SpendingPolicy>) {
    let relay = std::env::var("ZAFE_RELAY").unwrap();
    phones[0].here();
    let terms = VaultTerms {
        network_name: "regtest".into(),
        threshold: 2,
        members: phones.len() as u16,
        expiry_days: 3,
        policy,
    };
    let seeds = phones[0].seeds.clone();
    let invite = vault::create_vault(relay, seeds, "Grants".into(), terms, None).unwrap();
    for phone in &phones[1..] {
        phone.here();
        vault::join_vault("regtest".into(), phone.seeds.clone(), invite.clone()).unwrap();
    }
    let mut words = vec![None; phones.len()];
    for _ in 0..20 {
        for (phone, words) in phones.iter().zip(&mut words) {
            phone.here();
            *words = vault::setup_step(phone.seeds.clone(), invite.clone(), phone.setup_dir())
                .unwrap()
                .safety_number;
        }
        if words.iter().all(Option::is_some) {
            break;
        }
    }
    assert_eq!(words[0].as_ref().unwrap().split(' ').count(), 4);
    assert!(words.iter().all(|seen| *seen == words[0]));
    let step = |phone: &Phone, words: &str| {
        phone.here();
        vault::make_keys_step(
            phone.seeds.clone(),
            invite.clone(),
            phone.setup_dir(),
            words.into(),
            None,
        )
    };
    assert!(step(&phones[0], "one two three four").is_err());
    let words = words[0].clone().unwrap();
    for _ in 0..20 {
        for phone in phones.iter_mut() {
            if phone.material.is_empty() {
                phone.material = step(phone, &words).unwrap().material.unwrap_or_default();
            }
        }
        if phones.iter().all(|phone| !phone.material.is_empty()) {
            return;
        }
    }
    panic!("the keys were never finished");
}

fn fund(phones: &[Phone], times: usize) {
    let refused = vault_ops::vault_address(phones[0].source(), server()).unwrap_err();
    assert_eq!(refused.kind, ZafeErrorKind::BackupFirst);
    let addresses: Vec<String> = phones
        .iter()
        .map(|phone| {
            phone.here();
            vault_log::attest_backup(phone.seeds.clone(), phone.material.clone()).unwrap();
            vault_ops::vault_address(phone.source(), server()).unwrap()
        })
        .collect();
    assert!(addresses.iter().all(|address| *address == addresses[0]));
    for _ in 0..times {
        ths(&["faucet", &addresses[0], "--amount", "5"]);
    }
    mine(12);
}

#[test]
#[ignore = "needs regtest: scripts/bridge-e2e.sh"]
fn two_phones_set_up_receive_pay_delay_and_cancel() {
    let root = tempfile::tempdir().unwrap();
    let mut phones = ["a", "b"].map(|name| Phone::new(root.path(), name));
    let policy = SpendingPolicy {
        limit_zat: 3 * ZEC,
        period_days: 7,
        delay_days: 1,
    };
    set_up(&mut phones, Some(policy));
    fund(&phones, 3);
    let [a, b] = &phones;

    let balance = a.balance();
    assert_eq!(
        (balance.total_zat, balance.spendable_zat, balance.held_zat),
        (15 * ZEC, 15 * ZEC, 0)
    );
    let received = vault_ops::received_payments(b.source(), server()).unwrap();
    assert_eq!(received.len(), 3);
    assert!(received.iter().all(|coin| coin.amount_zat == 5 * ZEC
        && coin.block_time_secs > 0
        && coin.confirmations > 0));

    let fee = vault_ops::quote_payment(a.source(), server(), pay(2 * ZEC))
        .unwrap()
        .fee_zat;
    let id = vault_ops::propose_payment(a.source(), server(), pay(2 * ZEC)).unwrap();
    let seen = b.payment(&id);
    assert_eq!(
        (seen.stage, seen.my_vote, seen.is_mine),
        (ProposalStage::Open, MyVote::None, false)
    );
    let review = vault_ops::review_proposal(b.source(), server(), id.clone()).unwrap();
    assert!(review.verified && review.is_public && !review.waits);
    assert_eq!(review.fee_zat, fee);
    let approved = vault_ops::approve_proposal(b.source(), server(), id.clone(), false).unwrap();
    assert!(approved.completed);
    assert_eq!(
        vault_ops::send_proposal(b.source(), server(), id.clone()).unwrap(),
        id
    );
    mine(1);
    let sent = a.payment(&id);
    assert_eq!(sent.stage, ProposalStage::Sent);
    assert_eq!(sent.txid.as_deref(), Some(id.as_str()));
    assert_eq!(a.balance().total_zat, 13 * ZEC - fee);
    let left = || vault_ops::money_out_on_chain(a.source(), server()).unwrap();
    assert_eq!(left().len(), 1);
    assert_eq!((&left()[0].txid, left()[0].left_zat), (&id, 2 * ZEC + fee));
    assert_eq!(
        vault_ops::spent_txids(a.source(), server()).unwrap(),
        std::slice::from_ref(&id)
    );
    let damaged = a.dir.join("log");
    let whole: Vec<(PathBuf, Vec<u8>)> = std::fs::read_dir(&damaged)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ending| ending == "log"))
        .map(|path| (path.clone(), std::fs::read(&path).unwrap()))
        .collect();
    assert_eq!(whole.len(), 1);
    std::fs::write(&whole[0].0, b"damaged").unwrap();
    assert!(vault_ops::vault_balance(a.source(), server()).is_err());
    assert_eq!(left()[0].txid, id);
    std::fs::write(&whole[0].0, &whole[0].1).unwrap();
    let facts = vault_ops::tx_chain_facts(a.source(), server(), id.clone()).unwrap();
    assert!(facts.mined_height > 0 && facts.block_time_secs > 0);
    let csv = vault_ops::export_history_csv(a.source(), server(), vec![]).unwrap();
    assert!(csv.contains(&id) && csv.contains(PAYEE), "{csv}");

    let large = vault_ops::propose_payment(b.source(), server(), pay(4 * ZEC)).unwrap();
    let review = vault_ops::review_proposal(a.source(), server(), large.clone()).unwrap();
    assert!(review.waits);
    let approved = vault_ops::approve_proposal(a.source(), server(), large.clone(), false).unwrap();
    assert!(!approved.completed);
    let waiting = b.payment(&large);
    assert_eq!(waiting.stage, ProposalStage::Waiting);
    assert!(waiting.sends_at_height > Some(b.balance().height));
    let early = vault_ops::send_proposal(b.source(), server(), large.clone()).unwrap_err();
    assert_eq!(early.kind, ZafeErrorKind::NotReady);

    let cancel = vault_ops::cancel_proposal(b.source(), server(), large.clone()).unwrap();
    assert_eq!((cancel.missing_signatures, cancel.problem), (0, None));
    assert_eq!(a.payment(&large).stage, ProposalStage::Cancelling);
    mine(1);
    let cancelled = b.payment(&large);
    assert_eq!(cancelled.stage, ProposalStage::Cancelled);
    assert!(cancelled.settled_height.is_some() && cancelled.settled_time_secs.is_some());
    assert!(vault_ops::unapproved_spends(a.source(), server())
        .unwrap()
        .is_empty());
    a.balance();
    assert_eq!(left().len(), 1);
    assert_eq!(
        vault_ops::spent_txids(a.source(), server()).unwrap().len(),
        2
    );
    let balance = b.balance();
    assert_eq!(balance.held_zat, 0);
    assert!(balance.total_zat > 12 * ZEC);

    let stricter = || {
        Some(SpendingPolicy {
            limit_zat: ZEC,
            period_days: 7,
            delay_days: 1,
        })
    };
    let looser_starts = vault_ops::quote_policy_change(a.source(), server(), None).unwrap();
    assert!(looser_starts.starts_at_height > looser_starts.approve_by_height);
    assert!(looser_starts.approve_by_height > Some(b.balance().height));
    let at_once = vault_ops::quote_policy_change(a.source(), server(), stricter()).unwrap();
    assert_eq!(at_once.starts_at_height, None);
    let change = vault_ops::propose_policy_change(a.source(), server(), stricter()).unwrap();
    vault_ops::list_proposals(b.source(), server()).unwrap();
    let seen = vault_ops::vault_policy(b.source(), server()).unwrap();
    assert!(seen.now.unwrap().limit_zat > ZEC);
    assert!(!seen.changes[0].approved_by_me && !seen.changes[0].accepted);
    let b_key = vault::identity_public_key(b.seeds.clone()).unwrap();
    let declines = |phone: &Phone| {
        vault_ops::decline_policy_change(phone.source(), server(), change.clone()).unwrap()
    };
    assert_eq!(declines(a), ChangeDeclineResult::ApprovalStands);
    assert_eq!(declines(b), ChangeDeclineResult::Declined);
    vault_ops::list_proposals(a.source(), server()).unwrap();
    let seen = vault_ops::vault_policy(a.source(), server()).unwrap();
    assert_eq!(seen.changes[0].declined[0].member, b_key);
    vault_ops::approve_policy_change(b.source(), server(), change).unwrap();
    vault_ops::list_proposals(a.source(), server()).unwrap();
    let seen = vault_ops::vault_policy(a.source(), server()).unwrap();
    assert_eq!(seen.now.unwrap().limit_zat, ZEC);
    let copy = vault_ops::last_seen(b.source()).unwrap().unwrap();
    assert_eq!(copy.balance.total_zat, b.balance().total_zat);
    assert!(copy.at_secs.is_some());
    assert_eq!(copy.policy.now.unwrap().limit_zat, ZEC);
    assert!(!copy.proposals.is_empty() && !copy.received.is_empty());
    assert_eq!(seen.changes[0].approvals.len(), 2);
    assert!(seen.changes[0].declined.is_empty());
    assert!(!seen.changes[0].lapsed && seen.changes[0].approvals[1].at > 0);
    let quote = vault_ops::quote_payment(a.source(), server(), pay(2 * ZEC)).unwrap();
    assert!(quote.sends_at_height.is_some() && quote.counted_zat > 2 * ZEC);

    let mine_alone = vault_ops::propose_payment(a.source(), server(), pay(ZEC)).unwrap();
    let nobody = "http://127.0.0.1:1".to_owned();
    let cancel = vault_ops::cancel_proposal(a.source(), nobody, mine_alone.clone()).unwrap();
    assert_eq!(cancel.missing_signatures, 1);
    let held = vault_ops::propose_payment(b.source(), server(), pay(ZEC)).unwrap_err();
    assert_eq!(held.kind, ZafeErrorKind::PaymentRefused);
    let quote = vault_ops::quote_payment(b.source(), server(), pay(ZEC)).unwrap();
    assert_eq!(quote.cancel_first, Some(mine_alone.clone()));
    assert_eq!(b.payment(&mine_alone).stage, ProposalStage::Cancelling);
    mine(1);
    assert_eq!(b.payment(&mine_alone).stage, ProposalStage::Cancelled);
    vault_ops::reject_proposal(
        b.source(),
        server(),
        vault_ops::propose_payment(a.source(), server(), pay(ZEC)).unwrap(),
    )
    .unwrap();
    let all = vault_ops::list_proposals(a.source(), server()).unwrap();
    assert_eq!(all[0].stage, ProposalStage::Rejected);
    let broke = vault_ops::propose_payment(a.source(), server(), pay(500 * ZEC)).unwrap_err();
    assert_eq!(broke.kind, ZafeErrorKind::NotEnoughFunds);
}

fn pay_two_and_cancel_one(phones: &[Phone; 2]) -> [String; 2] {
    let [a, b] = phones;
    let paid = vault_ops::propose_payment(a.source(), server(), pay(2 * ZEC)).unwrap();
    vault_ops::approve_proposal(b.source(), server(), paid.clone(), false).unwrap();
    vault_ops::send_proposal(b.source(), server(), paid.clone()).unwrap();
    mine(1);
    let stopped = vault_ops::propose_payment(a.source(), server(), pay(7 * ZEC)).unwrap();
    vault_ops::approve_proposal(b.source(), server(), stopped.clone(), false).unwrap();
    assert_eq!(a.payment(&stopped).stage, ProposalStage::Waiting);
    vault_ops::cancel_proposal(a.source(), server(), stopped.clone()).unwrap();
    assert_eq!(b.payment(&stopped).stage, ProposalStage::Cancelling);
    mine(1);
    let cancelled = a.payment(&stopped);
    assert_eq!(cancelled.stage, ProposalStage::Cancelled);
    let balance = a.balance();
    let waiting = balance.total_zat - balance.spendable_zat;
    let held = cancelled
        .still_held
        .map(|held| (held.amount_zat, held.until_height));
    let ends = cancelled.settled_height.unwrap() + 30;
    assert_eq!(held, (waiting > 0).then_some((waiting, ends)));
    mine(ends - 1 - balance.height);
    assert_eq!(a.payment(&stopped).still_held.is_some(), waiting > 0);
    mine(1);
    assert!(a.payment(&stopped).still_held.is_none());
    let balance = a.balance();
    assert_eq!(balance.total_zat, balance.spendable_zat);
    assert!(sent_before(a.source()).payments.is_empty());
    [paid, stopped]
}

fn sent_before(source: VaultSource) -> SentBefore {
    vault_ops::sent_before_member_changes(source, server()).unwrap()
}

fn computer_linked_to(phone: &Phone) -> VaultSource {
    phone.here();
    let code = linked::new_link_code(std::env::var("ZAFE_RELAY").unwrap()).unwrap();
    let (dir, seeds, material) = (
        phone.setup_dir(),
        phone.seeds.clone(),
        phone.material.clone(),
    );
    link::link_grant(
        dir.clone(),
        seeds.clone(),
        material.clone(),
        code.code.clone(),
    )
    .unwrap();
    let pinned = poll(|| {
        linked::await_link_hello(code.seeds.clone(), code.code.clone())
            .unwrap()
            .map(|hello| hello.pinned)
    });
    poll(|| link::link_words(seeds.clone(), material.clone(), code.code.clone()).unwrap());
    poll(|| {
        link::link_send_material(
            dir.clone(),
            seeds.clone(),
            material.clone(),
            code.code.clone(),
        )
        .unwrap()
        .then_some(())
    });
    let view = poll(|| {
        linked::await_link_material(code.seeds.clone(), code.code.clone(), pinned.clone()).unwrap()
    });
    VaultSource {
        kind: VaultSourceKind::Linked,
        seeds: code.seeds.clone(),
        bytes: view,
    }
}

fn poll<T>(mut ask: impl FnMut() -> Option<T>) -> T {
    for _ in 0..100 {
        if let Some(answer) = ask() {
            return answer;
        }
        std::thread::sleep(Duration::from_millis(500));
    }
    panic!("never answered");
}

fn change_seen_by(phone: &Phone, id: &str) -> MemberChangeInfo {
    members::member_changes(phone.source(), server())
        .unwrap()
        .into_iter()
        .find(|change| change.id == id)
        .unwrap()
}

#[test]
#[ignore = "needs regtest: scripts/bridge-e2e.sh"]
fn two_phones_take_in_a_third_and_the_money_follows() {
    let root = tempfile::tempdir().unwrap();
    let mut phones = ["a", "b"].map(|name| Phone::new(root.path(), name));
    let policy = SpendingPolicy {
        limit_zat: 5 * ZEC,
        period_days: 7,
        delay_days: 1,
    };
    set_up(&mut phones, Some(policy));
    fund(&phones, 4);
    let [paid_first, stopped] = pay_two_and_cancel_one(&phones);
    let total = phones[0].balance().total_zat;
    let old_address = vault_ops::vault_address(phones[0].source(), server()).unwrap();
    let open = vault_ops::propose_payment(phones[0].source(), server(), pay(ZEC)).unwrap();

    let proposed =
        members::propose_member_change(phones[0].source(), server(), Vec::new(), 1, 2).unwrap();
    let invite = proposed.invite.clone().unwrap();
    let seen = members::read_join_invite(invite.clone()).unwrap();
    assert_eq!((seen.threshold, seen.members), (2, 3));
    let mut carol = Phone::new(root.path(), "c");
    let join = |carol: &Phone, words: &str| {
        carol.here();
        members::join_step(
            carol.seeds.clone(),
            invite.clone(),
            carol.setup_dir(),
            words.into(),
        )
        .unwrap()
    };
    for _ in 0..4 {
        join(&carol, "");
        for phone in &phones {
            change_seen_by(phone, &proposed.id);
        }
    }
    let carol_key = vault::identity_public_key(carol.seeds.clone()).unwrap();
    let hers = join(&carol, "");
    let mut with_the_proposer = String::new();
    for phone in &phones {
        let key = vault::identity_public_key(phone.seeds.clone()).unwrap();
        let change = change_seen_by(phone, &proposed.id);
        assert_eq!(change.action, MemberChangeAction::CompareWords);
        let words = change.joiners[0].words.clone().unwrap();
        let peer = hers.peers.iter().find(|peer| peer.member == key).unwrap();
        assert_eq!(peer.words.as_ref(), Some(&words));
        if peer.is_proposer {
            with_the_proposer = words.clone();
        }
        let wrong = members::confirm_joiner_words(
            phone.source(),
            server(),
            proposed.id.clone(),
            carol_key.clone(),
            "one two three four".into(),
        );
        assert_eq!(wrong.unwrap_err().kind, ZafeErrorKind::WordsDiffer);
        members::confirm_joiner_words(
            phone.source(),
            server(),
            proposed.id.clone(),
            carol_key.clone(),
            words,
        )
        .unwrap();
    }
    change_seen_by(&phones[0], &proposed.id);
    change_seen_by(&phones[0], &proposed.id);
    let early = members::approve_member_change(phones[0].source(), server(), proposed.id.clone());
    assert_eq!(early.unwrap_err().kind, ZafeErrorKind::MemberChangeNotReady);
    carol.material = join(&carol, &with_the_proposer).material.unwrap();
    carol.here();
    members::join_ready(
        carol.seeds.clone(),
        invite.clone(),
        carol.setup_dir(),
        carol.material.clone(),
        1,
    )
    .unwrap();
    change_seen_by(&phones[0], &proposed.id);
    for phone in &mut phones {
        let change = change_seen_by(phone, &proposed.id);
        assert_eq!(change.action, MemberChangeAction::SaveAndBackUp);
        phone.material =
            members::next_vault_material(phone.source(), server(), proposed.id.clone()).unwrap();
        members::ready_for_member_change(phone.source(), server(), proposed.id.clone(), 1).unwrap();
    }
    let change = change_seen_by(&phones[1], &proposed.id);
    assert_eq!(change.action, MemberChangeAction::Approve);
    assert_eq!((change.moving_zat, change.left_behind_zat), (total, 0));
    assert!(change.late_coins_can_follow);
    assert_eq!((change.new_threshold, change.new_members), (2, 3));
    let declines = |phone: &Phone| {
        members::decline_member_change(phone.source(), server(), proposed.id.clone()).unwrap()
    };
    assert_eq!(declines(&phones[1]), ChangeDeclineResult::Declined);
    let declined = change_seen_by(&phones[0], &proposed.id).declined;
    let second = vault::identity_public_key(phones[1].seeds.clone()).unwrap();
    assert_eq!((declined.len(), &declined[0].member), (1, &second));
    for phone in &phones {
        members::approve_member_change(phone.source(), server(), proposed.id.clone()).unwrap();
        assert_eq!(declines(phone), ChangeDeclineResult::ApprovalStands);
    }
    let approved = change_seen_by(&phones[0], &proposed.id);
    assert!(approved.declined.is_empty() && approved.approvals.len() == 2);
    let moves_at = change_seen_by(&phones[0], &proposed.id).moves_at_height;
    mine(moves_at.unwrap() - phones[0].balance().height);
    change_seen_by(&phones[0], &proposed.id);
    mine(1);
    let done = change_seen_by(&phones[0], &proposed.id);
    assert_eq!(done.stage, MemberChangeStage::Done);
    assert_eq!(done.action, MemberChangeAction::Follow);
    let moved = vault_ops::propose_payment(phones[1].source(), server(), pay(ZEC)).unwrap_err();
    assert_eq!(moved.kind, ZafeErrorKind::MovedToNewMembers);
    let not_deep = members::follow_member_change(phones[0].source(), server()).unwrap();
    assert!(not_deep.is_none());
    mine(30);
    let before = phones[0].source();
    for phone in &mut phones {
        phone.material = members::follow_member_change(phone.source(), server())
            .unwrap()
            .unwrap();
    }
    let lost = vault_ops::list_proposals(before, server())
        .unwrap()
        .into_iter()
        .find(|payment| payment.id == open)
        .unwrap();
    let spender = lost.spender.unwrap();
    assert_eq!(spender.kind, SpenderKind::MemberChange);
    assert_eq!(spender.id, proposed.id);

    let new_address = vault_ops::vault_address(carol.source(), server()).unwrap();
    assert_ne!(new_address, old_address);
    assert_eq!(
        vault_ops::vault_address(phones[0].source(), server()).unwrap(),
        new_address
    );
    let arrived = carol.balance().total_zat;
    assert!(arrived < total && arrived > total - ZEC / 100, "{arrived}");

    for phone in &phones {
        let before = sent_before(phone.source());
        assert!(before.unlogged.is_empty());
        let mut kinds: Vec<PastKind> = before.payments.iter().map(|past| past.kind).collect();
        kinds.dedup();
        assert_eq!(
            kinds,
            [
                PastKind::MovedToNewSigners,
                PastKind::Cancelled,
                PastKind::Paid
            ],
            "newest first"
        );
        let of = |id: &String| {
            let mut found = before
                .payments
                .iter()
                .filter(|past| past.proposal.id == *id);
            let one = found.next().unwrap();
            assert!(found.next().is_none(), "each once");
            &one.proposal
        };
        let sent = of(&paid_first);
        assert_eq!(
            (sent.stage, sent.total_zat, sent.approvals.len()),
            (ProposalStage::Sent, 2 * ZEC, 2)
        );
        assert_eq!(sent.payments[0].address, PAYEE);
        assert!(sent.txid.is_some() && sent.settled_height.is_some() && !sent.steps.is_empty());
        let cancelled = of(&stopped);
        assert_eq!(
            (cancelled.stage, cancelled.total_zat, &cancelled.txid),
            (ProposalStage::Cancelled, 7 * ZEC, &None)
        );
        assert_eq!(cancelled.canceller.as_ref(), Some(&cancelled.author));
        let copy = vault_ops::last_seen(phone.source()).unwrap().unwrap();
        assert_eq!(copy.sent_before.payments.len(), before.payments.len());
        vault_ops::tx_chain_facts(phone.source(), server(), paid_first.clone()).unwrap();
    }
    let hers = sent_before(carol.source());
    let stayed = |past: &PastPayment| past.kind == PastKind::StayedInTheVault;
    assert!(!hers.payments.is_empty() && hers.payments.iter().all(stayed));
    assert!(!hers.unlogged.is_empty() && hers.unlogged.iter().all(|spend| !spend.is_unapproved));
    let on_a_computer = sent_before(computer_linked_to(&phones[0]));
    assert_eq!(
        on_a_computer.payments.len() + on_a_computer.unlogged.len(),
        hers.payments.len() + hers.unlogged.len()
    );

    ths(&["faucet", &old_address, "--amount", "2"]);
    mine(1);
    let late = members::late_coins(phones[0].source(), server()).unwrap();
    assert_eq!(
        (late[0].amount_zat, late[0].holders, late[0].required),
        (2 * ZEC, 2, 2)
    );
    for phone in &phones {
        members::move_late_coins(phone.source(), server()).unwrap();
    }
    mine(1);
    let total = carol.balance().total_zat;
    assert!(total > arrived + 2 * ZEC - ZEC / 100, "{total}");
    let hers = vault_ops::propose_payment(carol.source(), server(), pay(ZEC)).unwrap();
    let review = vault_ops::review_proposal(phones[1].source(), server(), hers.clone()).unwrap();
    assert_eq!(review.refusal, Some(RefusalReason::Over));
    assert_eq!(review.detail, Some(RefusalDetail::MaySendTwice));
    assert!(carol.payment(&hers).proposed_again.is_none());
    let paid = vault_ops::propose_payment(phones[1].source(), server(), pay(ZEC)).unwrap();
    let again = carol.payment(&hers).proposed_again.unwrap();
    assert_eq!(again.id, paid);
    assert!(!again.i_approved);
    assert!(phones[1].payment(&hers).proposed_again.unwrap().i_approved);
    let hers_again = carol.payment(&paid);
    assert_eq!(hers_again.payments[0].address, PAYEE);
    assert_eq!((hers_again.total_zat, hers_again.approvals.len()), (ZEC, 1));
    vault_ops::approve_proposal(carol.source(), server(), paid.clone(), false).unwrap();
    mine(1);
    assert_eq!(carol.payment(&paid).stage, ProposalStage::Sent);
    assert_ne!(carol.payment(&hers).stage, ProposalStage::Sent);
}

#[test]
#[ignore = "needs regtest: scripts/bridge-e2e.sh"]
fn without_a_limit_a_removal_moves_the_money_in_the_next_block() {
    let root = tempfile::tempdir().unwrap();
    let mut phones = ["a", "b", "c"].map(|name| Phone::new(root.path(), name));
    set_up(&mut phones, None);
    fund(&phones, 2);
    let [a, b, c] = &mut phones;
    let old_address = vault_ops::vault_address(a.source(), server()).unwrap();
    let paid = vault_ops::propose_payment(a.source(), server(), pay(2 * ZEC)).unwrap();
    vault_ops::approve_proposal(b.source(), server(), paid.clone(), false).unwrap();
    vault_ops::send_proposal(b.source(), server(), paid.clone()).unwrap();
    mine(1);
    let total = a.balance().total_zat;

    let leaver = vault::identity_public_key(c.seeds.clone()).unwrap();
    let proposed =
        members::propose_member_change(a.source(), server(), vec![leaver], 0, 2).unwrap();
    assert!(proposed.invite.is_none());
    let id = proposed.id;
    for phone in [&mut *a, &mut *b] {
        let change = change_seen_by(phone, &id);
        assert_eq!(change.action, MemberChangeAction::SaveAndBackUp);
        phone.material =
            members::next_vault_material(phone.source(), server(), id.clone()).unwrap();
        members::ready_for_member_change(phone.source(), server(), id.clone(), 1).unwrap();
    }
    for phone in [&*a, &*b] {
        assert_eq!(
            change_seen_by(phone, &id).action,
            MemberChangeAction::Approve
        );
        members::approve_member_change(phone.source(), server(), id.clone()).unwrap();
    }
    assert_eq!(change_seen_by(a, &id).wait_blocks, 0);
    mine(1);
    assert_eq!(change_seen_by(a, &id).stage, MemberChangeStage::Done);
    assert_eq!(change_seen_by(c, &id).action, MemberChangeAction::Left);
    mine(30);
    for phone in [&mut *a, &mut *b] {
        phone.material = members::follow_member_change(phone.source(), server())
            .unwrap()
            .unwrap();
        let address = vault_ops::vault_address(phone.source(), server()).unwrap();
        assert_ne!(address, old_address);
    }
    let arrived = a.balance().total_zat;
    assert!(arrived < total && arrived > total - ZEC / 100, "{arrived}");
    let before = sent_before(a.source()).payments;
    let ids: std::collections::BTreeSet<&String> =
        before.iter().map(|past| &past.proposal.id).collect();
    assert_eq!(ids.len(), before.len(), "a row is a transaction");
    eprintln!("the move took {} transactions", before.len() - 1);
    let mut kinds: Vec<PastKind> = before.iter().map(|past| past.kind).collect();
    kinds.dedup();
    assert_eq!(kinds, [PastKind::MovedToNewSigners, PastKind::Paid]);
}
