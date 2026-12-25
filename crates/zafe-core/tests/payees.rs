use rand::{rngs::StdRng, Rng, SeedableRng};
use zafe_bonsai::payment::PayeeAddress;
use zafe_core::{
    network::ZafeNetwork,
    payees::{
        likeness, KnownPayee, Lookalike, PayeeBook, Resembles, Standing, ALIKE_FROM,
        COMPARED_AT_EACH_END,
    },
};
use zcash_address::{
    unified::{self, Encoding, PqP2shReceiver, PqScheme, Receiver},
    ToAddress, ZcashAddress,
};
use zcash_keys::address::UnifiedAddress;
use zcash_protocol::consensus::NetworkType;

const COMPARED: u64 = 2 * COMPARED_AT_EACH_END as u64;

fn read(address: &str) -> PayeeAddress {
    PayeeAddress::read(&ZafeNetwork::from_name("main").unwrap(), address).unwrap()
}

fn legacy(hash: [u8; 20]) -> PayeeAddress {
    read(&ZcashAddress::from_transparent_p2pkh(NetworkType::Main, hash).encode())
}

fn unified_legacy(hash: [u8; 20]) -> PayeeAddress {
    let address = unified::Address::try_from_items(
        unified::Revision::R2,
        vec![unified::Uitem::Data(Receiver::P2pkh(hash))],
    );
    match address {
        Ok(address) => read(&ZcashAddress::from_unified(NetworkType::Main, address).encode()),
        Err(error) => panic!("{error}"),
    }
}

fn quantum(commitment: [u8; 32]) -> PayeeAddress {
    let receiver = PqP2shReceiver::from_parts(PqScheme::BONSAI, commitment);
    read(
        &UnifiedAddress::from_pq_p2sh_receiver(None, receiver, None, None)
            .to_zcash_address(NetworkType::Main)
            .encode(),
    )
}

fn with_ends(like: &PayeeAddress, change: impl Fn(usize, usize, char) -> char) -> PayeeAddress {
    let length = like.text.len() - like.shared_beginning;
    let text = like
        .text
        .chars()
        .enumerate()
        .map(|(at, c)| match at.checked_sub(like.shared_beginning) {
            Some(at) => change(at, length - 1 - at, c),
            None => c,
        })
        .collect();
    PayeeAddress {
        text,
        shared_beginning: like.shared_beginning,
        payee: quantum([99; 32]).payee,
    }
}

fn other(c: char) -> char {
    if c == 'q' {
        'p'
    } else {
        'q'
    }
}

fn copied(like: &PayeeAddress, start: usize, end: usize) -> PayeeAddress {
    with_ends(like, |from_start, from_end, c| {
        if from_start < start || from_end < end {
            c
        } else {
            other(c)
        }
    })
}

fn paid(address: &PayeeAddress) -> KnownPayee {
    known(address, Standing::Paid)
}

fn known(address: &PayeeAddress, standing: Standing) -> KnownPayee {
    KnownPayee {
        address: address.clone(),
        standing,
        times: u32::from(standing == Standing::Paid),
        last_paid_secs: None,
        payment: None,
    }
}

#[test]
fn six_of_the_twelve_end_characters_make_a_lookalike() {
    let real = quantum([5; 32]);
    for start in 0..=8 {
        for end in 0..=8 {
            let same = start.min(COMPARED_AT_EACH_END) + end.min(COMPARED_AT_EACH_END);
            let found = likeness(&copied(&real, start, end), &real);
            assert_eq!(found.is_some(), same >= ALIKE_FROM, "{start} and {end}");
            assert!(found.is_none_or(|found| found.same == same));
        }
    }
}

#[test]
fn a_changed_first_or_last_character_does_not_hide_a_lookalike() {
    let real = quantum([5; 32]);
    let sly = with_ends(&real, |from_start, from_end, c| {
        let is_copied = (1..6).contains(&from_start) || (1..6).contains(&from_end);
        if is_copied {
            c
        } else {
            other(c)
        }
    });
    assert_eq!(likeness(&sly, &real).unwrap().same, 10);
}

#[test]
fn the_middle_and_the_shared_beginning_prove_nothing() {
    let real = quantum([5; 32]);
    let same_middle = with_ends(&real, |from_start, from_end, c| {
        if from_start < 6 || from_end < 6 {
            other(c)
        } else {
            c
        }
    });
    assert_eq!(likeness(&same_middle, &real), None);
    assert_eq!(
        real.text[..real.shared_beginning],
        same_middle.text[..same_middle.shared_beginning]
    );
}

#[test]
fn the_pieces_spell_both_addresses_and_mark_what_differs() {
    let real = quantum([5; 32]);
    let fake = copied(&real, 4, 5);
    let found = likeness(&fake, &real).unwrap();
    let spelled = |here: bool| -> String {
        let of = |pieces: &[zafe_core::payees::Piece]| -> String {
            pieces
                .iter()
                .map(|piece| if here { &piece.here } else { &piece.there })
                .cloned()
                .collect()
        };
        format!(
            "{}{} {}",
            found.beginning_here,
            of(&found.start),
            of(&found.end)
        )
    };
    for (address, here) in [(&fake, true), (&real, false)] {
        let shown = spelled(here);
        let (start, end) = shown.split_once(' ').unwrap();
        assert!(address.text.starts_with(start), "{start}");
        assert!(address.text.ends_with(end), "{end}");
    }
    assert!(found.start[0].is_same && found.start[0].here.len() == 4);
    assert!(!found.end[0].is_same && found.end[1].here.len() == 5);
}

#[test]
fn a_known_payee_is_never_a_lookalike_and_never_asked_for_means_known() {
    let real = quantum([5; 32]);
    let fake = copied(&real, 6, 6);
    let judge = |book: Vec<KnownPayee>, address: &PayeeAddress| {
        PayeeBook { known: book }
            .judge(&[Some(address.clone())])
            .remove(0)
    };
    let verdict = judge(vec![paid(&real)], &fake);
    assert_eq!(verdict.known, None);
    assert_eq!(verdict.lookalike.unwrap().of, Resembles::Known(paid(&real)));

    let verdict = judge(vec![paid(&real)], &real);
    assert_eq!(
        (verdict.known, verdict.lookalike),
        (Some(paid(&real)), None)
    );

    let asked = known(&fake, Standing::AskedFor);
    let verdict = judge(vec![asked.clone(), paid(&real)], &real);
    assert_eq!(
        (verdict.known, verdict.lookalike),
        (Some(paid(&real)), None)
    );
    let verdict = judge(vec![asked, paid(&real)], &fake);
    assert_eq!(verdict.known, None);
    assert_eq!(verdict.lookalike.unwrap().of, Resembles::Known(paid(&real)));

    let ours = known(&real, Standing::Ours);
    let verdict = judge(vec![ours.clone()], &fake);
    assert_eq!(verdict.lookalike.unwrap().of, Resembles::Known(ours));
}

#[test]
fn two_recipients_of_one_payment_are_held_against_each_other_once() {
    let real = quantum([5; 32]);
    let fake = copied(&real, 6, 6);
    let addresses = [Some(real.clone()), None, Some(fake.clone())];
    let verdicts = PayeeBook::default().judge(&addresses);
    assert_eq!(verdicts[0].lookalike, None);
    assert_eq!(verdicts[1].lookalike, None);
    assert!(matches!(
        verdicts[2].lookalike,
        Some(Lookalike {
            of: Resembles::Recipient(0),
            ..
        })
    ));
    let verdicts = PayeeBook {
        known: vec![paid(&fake)],
    }
    .judge(&addresses);
    assert!(verdicts[0].lookalike.is_some());
    assert!(verdicts[2].known.is_some() && verdicts[2].lookalike.is_none());
}

fn chance_of_at_least(same: u64, alphabet: f64) -> f64 {
    let choose = |k: u64| (0..k).fold(1.0, |all, i| all * (COMPARED - i) as f64 / (i + 1) as f64);
    (same..=COMPARED)
        .map(|k| {
            choose(k)
                * alphabet.recip().powi(k as i32)
                * (1.0 - alphabet.recip()).powi((COMPARED - k) as i32)
        })
        .sum()
}

#[test]
fn honest_addresses_look_alike_as_rarely_as_the_docs_say() {
    let odds = chance_of_at_least(ALIKE_FROM as u64, 32.0).recip();
    assert!((1_300_000.0..1_500_000.0).contains(&odds), "{odds}");
}

fn ends(address: &PayeeAddress) -> [u8; 2 * COMPARED_AT_EACH_END] {
    let text = address.text.as_bytes();
    let mut ends = [0; 2 * COMPARED_AT_EACH_END];
    let start = address.shared_beginning;
    ends[..COMPARED_AT_EACH_END].copy_from_slice(&text[start..start + COMPARED_AT_EACH_END]);
    ends[COMPARED_AT_EACH_END..].copy_from_slice(&text[text.len() - COMPARED_AT_EACH_END..]);
    ends
}

fn pairs_with_same(all: &[PayeeAddress]) -> Vec<u64> {
    let all: Vec<_> = all.iter().map(ends).collect();
    let mut found = vec![0; COMPARED as usize + 1];
    for (at, one) in all.iter().enumerate() {
        for two in &all[..at] {
            found[one.iter().zip(two).filter(|(a, b)| a == b).count()] += 1;
        }
    }
    found
}

#[test]
fn random_addresses_of_every_kind_follow_the_odds() {
    let mut rng = StdRng::seed_from_u64(2026);
    let count = 4_000;
    let pairs = (count * (count - 1) / 2) as f64;
    let kinds: [(&str, f64, Vec<PayeeAddress>); 3] = [
        (
            "bonsai",
            32.0,
            (0..count).map(|_| quantum(rng.gen())).collect(),
        ),
        (
            "unified",
            32.0,
            (0..count).map(|_| unified_legacy(rng.gen())).collect(),
        ),
        (
            "transparent",
            40.0,
            (0..count).map(|_| legacy(rng.gen())).collect(),
        ),
    ];
    for (kind, alphabet, all) in kinds {
        let found = pairs_with_same(&all);
        for least in [2, 3] {
            let seen: u64 = found[least..].iter().sum();
            let expected = chance_of_at_least(least as u64, alphabet) * pairs;
            let ratio = seen as f64 / expected;
            assert!(ratio < 1.15, "{kind} {least}: {seen}, not {expected}");
            assert!(
                kind == "transparent" || ratio > 0.85,
                "{kind} {least}: {ratio}"
            );
        }
        assert!(found[ALIKE_FROM..].iter().sum::<u64>() <= 40, "{kind}");
    }
}
