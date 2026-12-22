use super::support::*;
use crate::{
    approve::finish,
    check::Intent,
    history::{read_history, HistoryError, Mined},
    payment::{propose_payment, propose_transfer, Coin, Payee},
    rules::Delay,
};

fn paid(world: &World, coins: &[Coin], payees: &[Payee], delay: Option<Delay>) -> Vec<u8> {
    let proposal = propose_payment(
        &world.chain,
        &world.vault,
        &[],
        coins,
        payees,
        &timing(delay),
        &mut rng(5),
    )
    .unwrap();
    finished(world, &proposal.pczt, Intent::Pay(payees))
}

fn finished(world: &World, pczt: &[u8], intent: Intent<'_>) -> Vec<u8> {
    let approvals = [
        world.approve_as(1, pczt, intent),
        world.approve_as(2, pczt, intent),
    ];
    let pczt = pczt::Pczt::parse(pczt).unwrap();
    finish(&pczt, &world.vault, &approvals, None, &mut rng(6))
        .unwrap()
        .bytes
}

fn funding(world: &World, amount: u64) -> Mined {
    let mut other = World::new();
    other.vault = vault(0, 2, &[1, 2, 5]);
    let payee = Payee {
        address: world.vault.address(),
        amount,
        memo: None,
    };
    let coins = [other.coins[0]];
    Mined {
        height: TIP - 10,
        bytes: paid(&other, &coins, &[payee], None),
    }
}

fn funded(rules: bool) -> (World, Mined) {
    let mut world = if rules {
        World::with_rules()
    } else {
        World::new()
    };
    let funding = funding(&world, 90 * ZEC);
    let history = read_history(&[&world.vault], std::slice::from_ref(&funding)).unwrap();
    world.coins = history.coins_of(0);
    (world, funding)
}

fn mined(bytes: Vec<u8>) -> Mined {
    Mined { height: TIP, bytes }
}

#[test]
fn coins_and_payments_come_from_the_transactions() {
    let (world, funding) = funded(false);
    assert_eq!(world.coins.len(), 1);
    assert_eq!(world.coins[0].value, 90 * ZEC);
    assert_eq!(world.coins[0].height, TIP - 10);
    let payees = [legacy_payee(ZEC), quantum_payee(2 * ZEC)];
    let payment = mined(paid(&world, &world.coins, &payees, None));
    let history = read_history(&[&world.vault], &[payment, funding]).unwrap();
    let left = history.left();
    assert_eq!(left.len(), 1);
    let fee = left[0].amount - 3 * ZEC;
    assert!(fee > 0 && fee < 100_000);
    assert!(!left[0].waited);
    assert_eq!(history.movements[0].received, 90 * ZEC);
    assert_eq!(history.movements[1].spent, 90 * ZEC);
    let coins = history.coins_of(0);
    assert_eq!(coins.len(), 4);
    let total: u64 = coins.iter().map(|coin| coin.value).sum();
    assert_eq!(total, 87 * ZEC - fee);
    assert_eq!(history.mined_at(&history.movements[1].id), Some(TIP));
    let spent = [world.coins[0].id];
    assert_eq!(
        history.spent_elsewhere(&history.movements[1].id, &spent),
        None
    );
    assert_eq!(
        history.spent_elsewhere(&history.movements[0].id, &spent),
        Some(TIP)
    );
}

#[test]
fn a_mined_payment_says_itself_that_it_waited() {
    let (world, funding) = funded(true);
    let payees = [legacy_payee(80 * ZEC)];
    let payment = mined(paid(&world, &world.coins, &payees, Some(Delay::OneDay)));
    let history = read_history(&[&world.vault], &[funding, payment]).unwrap();
    assert!(history.left()[0].waited);
}

#[test]
fn change_and_joined_coins_have_not_left() {
    let (world, funding) = funded(false);
    let joined = propose_transfer(
        &world.chain,
        &world.vault,
        &world.vault,
        &world.coins,
        &timing(None),
        &mut rng(5),
    )
    .unwrap();
    let joined = mined(finished(&world, &joined.pczt, Intent::ToOurselves));
    let history = read_history(&[&world.vault], &[funding, joined]).unwrap();
    assert_eq!(history.left(), []);
    assert_eq!(history.movements[1].outflow, 0);
}

#[test]
fn a_server_cannot_pass_off_other_transactions() {
    let (world, funding) = funded(false);
    let stranger = vault(0, 2, &[2, 3, 4]);
    let read = |mined: &[Mined]| read_history(&[&world.vault], mined);
    assert!(matches!(
        read_history(&[&stranger], std::slice::from_ref(&funding)),
        Err(HistoryError::Unrelated(_))
    ));
    assert!(matches!(
        read(&[funding.clone(), funding.clone()]),
        Err(HistoryError::Repeated(_))
    ));
    let one = mined(paid(&world, &world.coins, &[legacy_payee(ZEC)], None));
    let two = mined(paid(&world, &world.coins, &[legacy_payee(2 * ZEC)], None));
    assert_eq!(
        read(&[funding.clone(), one.clone(), two]),
        Err(HistoryError::SpentTwice)
    );
    let mut cut = funding.clone();
    cut.bytes.truncate(100);
    assert!(matches!(read(&[cut]), Err(HistoryError::Unreadable(_))));
    let mut longer = funding;
    longer.bytes.push(0);
    assert!(matches!(read(&[longer]), Err(HistoryError::Unreadable(_))));
    assert!(matches!(read(&[one]), Err(HistoryError::HiddenCoin(_))));
}
