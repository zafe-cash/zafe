use rust_lib_zafe::api::{
    payments::{check_address, draft_request, parse_payment_request},
    vault_ops::PaymentInput,
};
use zafe_core::link::draft::DRAFT_MAX_URI_BYTES;

const PAYEE: &str = "u13j3q8q8f9hx2nx0w9l52dqksy4png7fgm0lqjh8ahn9enyvz5z9xnwzdcdjmpf756s2y88rnyr9px4f4k9w03sl6fr4vwsqcvg8ggfjx";

fn payees(count: u64, memo: &str) -> Vec<PaymentInput> {
    (1..=count)
        .map(|n| PaymentInput {
            address: PAYEE.into(),
            amount_zat: n * 12_500_000,
            memo: format!("{memo}{n}"),
        })
        .collect()
}

#[test]
fn several_payments_travel_as_one_request_in_order() {
    assert!(check_address("main".into(), PAYEE.into()).valid);
    let sent = payees(5, "Invoice ");
    let uri = draft_request(payees(5, "Invoice ")).unwrap().uri.unwrap();
    let read = parse_payment_request("main".into(), uri);
    assert_eq!(read.problem, "");
    assert_eq!(read.payments.len(), sent.len());
    for (read, sent) in read.payments.iter().zip(&sent) {
        assert_eq!(read.address, sent.address);
        assert_eq!(read.amount_zat, sent.amount_zat);
        assert_eq!(read.memo, sent.memo);
    }
}

#[test]
fn a_request_over_the_bound_says_how_many_fit() {
    let many = draft_request(payees(50, "")).unwrap();
    assert!(many.uri.is_none());
    let fit = u64::from(many.first_that_fit);
    assert!((10..50).contains(&fit), "{fit}");
    let most = draft_request(payees(fit, "")).unwrap();
    assert_eq!(u64::from(most.first_that_fit), fit);
    assert!(most.uri.unwrap().len() <= DRAFT_MAX_URI_BYTES);
    assert!(draft_request(payees(fit + 1, "")).unwrap().uri.is_none());
}

#[test]
fn a_request_nothing_fits_in_holds_none() {
    let bad = PaymentInput {
        address: "nowhere".into(),
        amount_zat: 1,
        memo: String::new(),
    };
    assert!(draft_request(vec![bad]).is_err());
    assert!(draft_request(vec![]).unwrap().uri.is_none());
}
