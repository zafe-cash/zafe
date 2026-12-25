use rust_lib_zafe::api::payees::{book_of, check_payees, PayeeStanding};
use zafe_bonsai::payment::PayeeAddress;
use zafe_core::{
    network::ZafeNetwork,
    payees::{KnownPayee, PayeeBook, Standing},
};

const PAID: &str = "turegtest13eze2anze3pvcsz2ck90h5j9kglaymsea54vfq336zr7zzmfdwxk64k96hz7m5u5ya3ez4yryg07k86uqgrfkxgf";
const FAKE: &str = "turegtest10eze2fw4f222hdwg23f724gx4gef92ygaak7fuvr2a53lf3xufjw6z8stndllpehskavep0ajq9nhn6azs2fajg4";
const PUBLIC: &str = "tmEZhbWHTpdKMw5it8YDspUXSMGQyFwovpU";

fn book(network: &str, address: &str) -> PayeeBook {
    let network = ZafeNetwork::from_name(network).unwrap();
    PayeeBook {
        known: vec![KnownPayee {
            address: PayeeAddress::read(&network, address).unwrap(),
            standing: Standing::Paid,
            times: 2,
            last_paid_secs: Some(1_800_000_000),
            payment: Some("ab".into()),
        }],
    }
}

#[test]
fn the_book_the_app_is_given_finds_a_lookalike_however_it_is_typed() {
    for typed in [
        FAKE.to_owned(),
        format!(" {FAKE}\n"),
        FAKE.to_ascii_uppercase(),
    ] {
        let given = book_of(&book("regtest", PAID));
        let checks = check_payees("regtest".into(), given, vec![PAID.into(), typed]);
        let known = checks[0].known.as_ref().unwrap();
        assert_eq!((known.standing, known.times), (PayeeStanding::Paid, 2));
        assert!(checks[0].lookalike.is_none());
        assert!(checks[1].known.is_none());
        let found = checks[1].lookalike.as_ref().unwrap();
        assert_eq!(found.known.as_ref().unwrap().address, PAID);
        assert_eq!(found.recipient, None);
        assert_eq!(found.beginning_here, "turegtest1");
        let shown: String = found.start.iter().map(|piece| &piece.here[..]).collect();
        assert_eq!(shown, FAKE["turegtest1".len()..][..10]);
        assert!(found.start.iter().chain(&found.end).any(|x| !x.is_same));
        assert!(found.start.iter().chain(&found.end).any(|x| x.is_same));
    }
}

#[test]
fn the_app_and_the_core_name_the_networks_alike() {
    for network in ["test", "regtest"] {
        let given = book_of(&book(network, PUBLIC));
        let checks = check_payees(network.into(), given, vec![PUBLIC.into()]);
        assert!(checks[0].known.is_some(), "{network}");
    }
    let given = book_of(&book("test", PUBLIC));
    let checks = check_payees("test".into(), given, vec!["nonsense".into()]);
    assert_eq!(checks.len(), 1);
    assert!(checks[0].known.is_none() && checks[0].lookalike.is_none());
}
