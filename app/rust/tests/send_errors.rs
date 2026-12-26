use rust_lib_zafe::api::error::{ZafeEndpoint, ZafeError, ZafeErrorKind};
use zafe_core::{
    chain_access::NotSentBecause, node::NodeError, payments::NotSent,
    relay_client::RelayClientError,
};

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

#[test]
fn a_proxy_without_its_server_is_a_server_out_of_reach() {
    let answered = |status| {
        ZafeError::from(NodeError::Relay(RelayClientError::Status {
            status,
            body: String::new(),
        }))
    };
    for status in [502, 503, 504] {
        assert_eq!(answered(status).kind, ZafeErrorKind::Network);
        assert_eq!(answered(status).endpoint, ZafeEndpoint::Relay);
    }
    assert_ne!(answered(500).kind, ZafeErrorKind::Network);
}
