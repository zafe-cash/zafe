use transparent::address::TransparentAddress;
use zcash_address::unified::{PqP2shReceiver, PqScheme};
use zcash_keys::{address::UnifiedAddress, encoding::AddressCodec};

use super::support::{legacy_payee, network, quantum_payee, shielded_address, shielded_payee, ZEC};
use crate::payment::PayeeAddress;

fn read(address: &str) -> PayeeAddress {
    PayeeAddress::read(&network(2), address).unwrap()
}

fn legacy(number: u8) -> TransparentAddress {
    TransparentAddress::PublicKeyHash([number; 20])
}

fn unified(
    shielded: Option<u8>,
    transparent: Option<TransparentAddress>,
    expiry_time: Option<u64>,
) -> String {
    UnifiedAddress::from_receivers(
        shielded.map(shielded_address),
        None,
        transparent,
        None,
        expiry_time,
    )
    .unwrap()
    .encode(&network(2))
}

#[test]
fn one_payee_in_two_encodings_is_one_payee() {
    let shielded = read(&shielded_payee(11, ZEC, "").address);
    for other in [
        unified(Some(11), Some(legacy(7)), None),
        unified(Some(11), None, Some(4_000_000_000)),
        shielded.text.to_ascii_uppercase(),
        format!("  {}\n", shielded.text),
    ] {
        assert_eq!(read(&other).payee, shielded.payee, "{other}");
    }
    let upper = read(&shielded.text.to_ascii_uppercase());
    assert_eq!(upper, shielded);

    let plain = read(&legacy(7).encode(&network(2)));
    assert_eq!(plain, read(&legacy_payee(ZEC).address));
    assert_eq!(
        read(&unified(None, Some(legacy(7)), None)).payee,
        plain.payee
    );
}

#[test]
fn an_address_that_carries_a_known_receiver_but_pays_another_is_another_payee() {
    let known = read(&legacy(7).encode(&network(2)));
    let wrapped = read(&unified(Some(12), Some(legacy(7)), None));
    assert_ne!(wrapped.payee, known.payee);
    assert_eq!(
        wrapped.payee,
        read(&shielded_payee(12, ZEC, "").address).payee
    );
    let script = TransparentAddress::ScriptHash([7; 20]);
    assert_ne!(read(&script.encode(&network(2))).payee, known.payee);
}

#[test]
fn the_beginning_every_address_shares_is_set_apart() {
    let quantum = |byte: u8| {
        let receiver = PqP2shReceiver::from_parts(PqScheme::BONSAI, [byte; 32]);
        UnifiedAddress::from_pq_p2sh_receiver(None, receiver, None, None).encode(&network(2))
    };
    let families = [
        (1..=40).map(quantum).collect::<Vec<_>>(),
        (1..=40).map(|n| unified(Some(n), None, None)).collect(),
        (1..=40).map(|n| legacy(n).encode(&network(2))).collect(),
    ];
    for family in families {
        let all: Vec<PayeeAddress> = family.iter().map(|address| read(address)).collect();
        let beginning =
            |address: &PayeeAddress| address.text[..address.shared_beginning].to_owned();
        assert!(all.iter().all(|one| beginning(one) == beginning(&all[0])));
        let next = |address: &PayeeAddress| address.text.as_bytes()[address.shared_beginning];
        let distinct: std::collections::BTreeSet<u8> = all.iter().map(next).collect();
        assert!(distinct.len() > 4, "{distinct:?}");
    }
    assert_eq!(
        read(&quantum_payee(ZEC).address).shared_beginning,
        "turegtest1".len()
    );
}

#[test]
fn what_a_vault_cannot_pay_has_no_payee() {
    let params = network(2);
    assert_eq!(PayeeAddress::read(&params, "not an address"), None);
    assert_eq!(PayeeAddress::read(&params, ""), None);
}
