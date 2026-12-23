use std::{path::PathBuf, process::Command, time::Duration};

use rust_lib_zafe::api::{
    app::init_storage,
    error::ZafeErrorKind,
    vault::{self, SpendingPolicy, VaultTerms},
    vault_log,
    vault_ops::{
        self, MyVote, PaymentInput, ProposalInfo, ProposalStage, VaultSource, VaultSourceKind,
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

fn ths(args: &[&str]) {
    let status = Command::new(std::env::var("THS").unwrap())
        .args(["--name", &std::env::var("ZAFE_REGTEST_NAME").unwrap()])
        .args(args)
        .stdout(std::process::Stdio::null())
        .status()
        .unwrap();
    assert!(status.success(), "ths {args:?}");
}

fn mine(blocks: u32) {
    let before = vault::chain_tip(server()).unwrap();
    ths(&["mine", &blocks.to_string()]);
    for _ in 0..240 {
        if vault::chain_tip(server()).unwrap() >= before + blocks {
            return;
        }
        std::thread::sleep(Duration::from_millis(250));
    }
    panic!("the server didn't reach the new block");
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

fn set_up(phones: &mut [Phone; 2], policy: Option<SpendingPolicy>) {
    let relay = std::env::var("ZAFE_RELAY").unwrap();
    phones[0].here();
    let terms = VaultTerms {
        network_name: "regtest".into(),
        threshold: 2,
        members: 2,
        expiry_days: 3,
        policy,
    };
    let seeds = phones[0].seeds.clone();
    let invite = vault::create_vault(relay, server(), seeds, "Grants".into(), terms, None).unwrap();
    phones[1].here();
    vault::join_vault(
        server(),
        "regtest".into(),
        phones[1].seeds.clone(),
        invite.clone(),
    )
    .unwrap();
    let mut words = [None, None];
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
    assert_eq!(words[0], words[1]);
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

fn fund(phones: &[Phone; 2], times: usize) {
    let refused = vault_ops::vault_address(phones[0].source()).unwrap_err();
    assert_eq!(refused.kind, ZafeErrorKind::BackupFirst);
    let addresses: Vec<String> = phones
        .iter()
        .map(|phone| {
            phone.here();
            vault_log::attest_backup(phone.seeds.clone(), phone.material.clone()).unwrap();
            vault_ops::vault_address(phone.source()).unwrap()
        })
        .collect();
    assert_eq!(addresses[0], addresses[1]);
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
    let approved = vault_ops::approve_proposal(b.source(), server(), id.clone()).unwrap();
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
    let facts = vault_ops::tx_chain_facts(a.source(), server(), id.clone()).unwrap();
    assert!(facts.mined_height > 0 && facts.block_time_secs > 0);
    let csv = vault_ops::export_history_csv(a.source(), server(), vec![]).unwrap();
    assert!(csv.contains(&id) && csv.contains(PAYEE), "{csv}");

    let large = vault_ops::propose_payment(b.source(), server(), pay(4 * ZEC)).unwrap();
    let review = vault_ops::review_proposal(a.source(), server(), large.clone()).unwrap();
    assert!(review.waits);
    let approved = vault_ops::approve_proposal(a.source(), server(), large.clone()).unwrap();
    assert!(!approved.completed);
    let waiting = b.payment(&large);
    assert_eq!(waiting.stage, ProposalStage::Waiting);
    assert!(waiting.sends_at_height > Some(b.balance().height));
    let early = vault_ops::send_proposal(b.source(), server(), large.clone()).unwrap_err();
    assert_eq!(early.kind, ZafeErrorKind::NotReady);

    let cancel = vault_ops::cancel_proposal(b.source(), server(), large.clone()).unwrap();
    assert_eq!((cancel.missing_signatures, cancel.refused), (0, None));
    assert_eq!(a.payment(&large).stage, ProposalStage::Cancelling);
    mine(1);
    let cancelled = b.payment(&large);
    assert_eq!(cancelled.stage, ProposalStage::Cancelled);
    assert!(cancelled.settled_height.is_some() && cancelled.settled_time_secs.is_some());
    assert!(vault_ops::unapproved_spends(a.source(), server())
        .unwrap()
        .is_empty());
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
    vault_ops::approve_policy_change(b.source(), server(), change).unwrap();
    vault_ops::list_proposals(a.source(), server()).unwrap();
    let seen = vault_ops::vault_policy(a.source(), server()).unwrap();
    assert_eq!(seen.now.unwrap().limit_zat, ZEC);
    assert_eq!(seen.changes[0].approvals.len(), 2);
    assert!(!seen.changes[0].lapsed && seen.changes[0].approvals[1].at > 0);
    let quote = vault_ops::quote_payment(a.source(), server(), pay(2 * ZEC)).unwrap();
    assert!(quote.sends_at_height.is_some() && quote.counted_zat > 2 * ZEC);

    let mine_alone = vault_ops::propose_payment(a.source(), server(), pay(ZEC)).unwrap();
    let cancel = vault_ops::cancel_proposal(a.source(), server(), mine_alone.clone()).unwrap();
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
