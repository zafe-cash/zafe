use rust_lib_zafe::api::error::{ZafeEndpoint, ZafeError, ZafeErrorKind};
use zafe_core::{chain_access::NotSentBecause, payments::NotSent};

#[test]
fn a_send_that_fails_names_its_cause() {
    for (because, kind) in [
        (NotSentBecause::NoAnswer, ZafeErrorKind::Network),
        (NotSentBecause::Refused, ZafeErrorKind::SendRefused),
        (
            NotSentBecause::CoinsMayBeSpent,
            ZafeErrorKind::CoinsMayBeSpent,
        ),
    ] {
        let error = ZafeError::from(&NotSent {
            because,
            said: None,
        });
        assert_eq!(error.kind, kind);
        assert_eq!(error.endpoint, ZafeEndpoint::Lightwalletd);
    }
}
