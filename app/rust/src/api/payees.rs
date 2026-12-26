use flutter_rust_bridge::frb;
use zafe_bonsai::payment::PayeeAddress;
use zafe_core::network::ZafeNetwork;
use zafe_core::payees::{self, KnownPayee, Lookalike, Piece, Resembles, Standing};

use super::vault::network;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PayeeStanding {
    Paid,
    Ours,
    AskedFor,
}

#[derive(Clone)]
pub struct BookedPayee {
    pub address: String,
    pub standing: PayeeStanding,
    pub times: u32,
    pub last_paid_secs: Option<u64>,
    pub payment: Option<String>,
}

pub struct PayeeBook {
    pub known: Vec<BookedPayee>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AddressPiece {
    pub here: String,
    pub there: String,
    pub is_same: bool,
}

pub struct LookalikeInfo {
    pub known: Option<BookedPayee>,
    pub recipient: Option<u32>,
    pub beginning_here: String,
    pub beginning_there: String,
    pub start: Vec<AddressPiece>,
    pub end: Vec<AddressPiece>,
}

#[derive(Default)]
pub struct PayeeCheck {
    pub known: Option<BookedPayee>,
    pub lookalike: Option<LookalikeInfo>,
}

fn booked(known: &KnownPayee) -> BookedPayee {
    BookedPayee {
        address: known.address.text.clone(),
        standing: match known.standing {
            Standing::Paid => PayeeStanding::Paid,
            Standing::Ours => PayeeStanding::Ours,
            Standing::AskedFor => PayeeStanding::AskedFor,
        },
        times: known.times,
        last_paid_secs: known.last_paid_secs,
        payment: known.payment.clone(),
    }
}

fn unbooked(net: &ZafeNetwork, known: BookedPayee) -> Option<KnownPayee> {
    Some(KnownPayee {
        address: PayeeAddress::read(net, &known.address)?,
        standing: match known.standing {
            PayeeStanding::Paid => Standing::Paid,
            PayeeStanding::Ours => Standing::Ours,
            PayeeStanding::AskedFor => Standing::AskedFor,
        },
        times: known.times,
        last_paid_secs: known.last_paid_secs,
        payment: known.payment,
    })
}

#[frb(ignore)]
pub fn book_of(book: &payees::PayeeBook) -> PayeeBook {
    PayeeBook {
        known: book.known.iter().map(booked).collect(),
    }
}

fn pieces(found: Vec<Piece>) -> Vec<AddressPiece> {
    found
        .into_iter()
        .map(|piece| AddressPiece {
            here: piece.here,
            there: piece.there,
            is_same: piece.is_same,
        })
        .collect()
}

fn info_of(found: Lookalike) -> LookalikeInfo {
    let (known, recipient) = match &found.of {
        Resembles::Known(known) => (Some(booked(known)), None),
        Resembles::Recipient(position) => (None, Some(*position as u32)),
    };
    LookalikeInfo {
        known,
        recipient,
        beginning_here: found.likeness.beginning_here,
        beginning_there: found.likeness.beginning_there,
        start: pieces(found.likeness.start),
        end: pieces(found.likeness.end),
    }
}

#[frb(sync)]
pub fn payee_key(network_name: String, address: String) -> Option<String> {
    let net = network(&network_name).ok()?;
    let read = PayeeAddress::read(&net, &address)?;
    Some(hex::encode(read.payee.bytes()))
}

#[frb(sync)]
pub fn check_payees(
    network_name: String,
    book: PayeeBook,
    addresses: Vec<String>,
) -> Vec<PayeeCheck> {
    let Ok(net) = network(&network_name) else {
        return addresses.iter().map(|_| PayeeCheck::default()).collect();
    };
    let read: Vec<Option<PayeeAddress>> = addresses
        .iter()
        .map(|address| PayeeAddress::read(&net, address))
        .collect();
    let book = payees::PayeeBook {
        known: book
            .known
            .into_iter()
            .filter_map(|known| unbooked(&net, known))
            .collect(),
    };
    book.judge(&read)
        .into_iter()
        .map(|verdict| PayeeCheck {
            known: verdict.known.as_ref().map(booked),
            lookalike: verdict.lookalike.map(info_of),
        })
        .collect()
}
