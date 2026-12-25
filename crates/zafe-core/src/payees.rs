use std::collections::BTreeMap;

use zafe_bonsai::payment::{PayeeAddress, PayeeId};

use crate::{
    reading::Reading,
    vault::{LoggedPayment, Purpose, VaultState},
};

pub const COMPARED_AT_EACH_END: usize = 6;
pub const ALIKE_FROM: usize = 6;
const SHOWN_AT_EACH_END: usize = 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Standing {
    AskedFor,
    Ours,
    Paid,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KnownPayee {
    pub address: PayeeAddress,
    pub standing: Standing,
    pub times: u32,
    pub last_paid_secs: Option<u64>,
    pub payment: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct PayeeBook {
    pub known: Vec<KnownPayee>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Piece {
    pub here: String,
    pub there: String,
    pub is_same: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Likeness {
    pub same: usize,
    pub beginning_here: String,
    pub beginning_there: String,
    pub start: Vec<Piece>,
    pub end: Vec<Piece>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Resembles {
    Known(KnownPayee),
    Recipient(usize),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Lookalike {
    pub of: Resembles,
    pub likeness: Likeness,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Verdict {
    pub known: Option<KnownPayee>,
    pub lookalike: Option<Lookalike>,
}

fn after_beginning(address: &PayeeAddress) -> Vec<char> {
    address.text[address.shared_beginning..].chars().collect()
}

fn pieces(here: &[char], there: &[char]) -> Vec<Piece> {
    let mut pieces: Vec<Piece> = Vec::new();
    for (here, there) in here.iter().zip(there) {
        let is_same = here == there;
        match pieces.last_mut() {
            Some(last) if last.is_same == is_same => {
                last.here.push(*here);
                last.there.push(*there);
            }
            _ => pieces.push(Piece {
                here: here.to_string(),
                there: there.to_string(),
                is_same,
            }),
        }
    }
    pieces
}

pub fn likeness(here: &PayeeAddress, there: &PayeeAddress) -> Option<Likeness> {
    if here.payee == there.payee {
        return None;
    }
    let (a, b) = (after_beginning(here), after_beginning(there));
    let count = |a: &[char], b: &[char]| a.iter().zip(b).filter(|(a, b)| a == b).count();
    let end_of = |text: &[char], length: usize| text[text.len().saturating_sub(length)..].to_vec();
    let ends = |length| (end_of(&a, length), end_of(&b, length));
    let start_of = |text: &[char], length: usize| text[..text.len().min(length)].to_vec();
    let starts = |length| (start_of(&a, length), start_of(&b, length));
    let (start, end) = (starts(COMPARED_AT_EACH_END), ends(COMPARED_AT_EACH_END));
    let same = count(&start.0, &start.1) + count(&end.0, &end.1);
    if same < ALIKE_FROM {
        return None;
    }
    let (start, end) = (starts(SHOWN_AT_EACH_END), ends(SHOWN_AT_EACH_END));
    Some(Likeness {
        same,
        beginning_here: here.text[..here.shared_beginning].to_owned(),
        beginning_there: there.text[..there.shared_beginning].to_owned(),
        start: pieces(&start.0, &start.1),
        end: pieces(&end.0, &end.1),
    })
}

impl PayeeBook {
    pub(crate) fn of(desk: &Reading) -> Self {
        let network = *desk.network();
        let mut found: BTreeMap<PayeeId, Noted> = BTreeMap::new();
        for vault in &desk.facts.vaults {
            if let Some(address) = PayeeAddress::read(&network, &vault.address()) {
                found.insert(
                    address.payee,
                    Noted {
                        standing: Standing::Ours,
                        written: vec![address],
                        ..Noted::default()
                    },
                );
            }
        }
        let mut logged: Vec<(&VaultState, &LoggedPayment)> = desk
            .earlier_states()
            .iter()
            .chain([desk.state()])
            .flat_map(|state| {
                state
                    .payments
                    .values()
                    .map(move |one| (state, one.as_ref()))
            })
            .collect();
        logged.sort_by_key(|(_, payment)| (payment.at, payment.live.id));
        for (state, payment) in logged {
            let Purpose::Pay(payees) = &payment.purpose else {
                continue;
            };
            let mined = desk.chain().history.mined_at(&payment.live.id);
            let paid_at = mined.filter(|_| state.still_wants(payment));
            let mut seen_here: Vec<PayeeId> = Vec::new();
            for payee in payees {
                let Some(address) = PayeeAddress::read(&network, &payee.address) else {
                    continue;
                };
                if seen_here.contains(&address.payee) {
                    continue;
                }
                seen_here.push(address.payee);
                found.entry(address.payee).or_default().note(
                    address,
                    payment.live.id.to_string(),
                    paid_at.map(|height| desk.chain().times.get(&height).copied()),
                );
            }
        }
        let mut known: Vec<KnownPayee> = found.into_values().flat_map(Noted::spelled).collect();
        known.sort_by(|a, b| {
            (b.standing, b.last_paid_secs, &a.address.text).cmp(&(
                a.standing,
                a.last_paid_secs,
                &b.address.text,
            ))
        });
        Self { known }
    }

    pub fn judge(&self, addresses: &[Option<PayeeAddress>]) -> Vec<Verdict> {
        addresses
            .iter()
            .enumerate()
            .map(|(position, address)| {
                let Some(address) = address else {
                    return Verdict {
                        known: None,
                        lookalike: None,
                    };
                };
                let known = self
                    .known
                    .iter()
                    .find(|known| known.address.payee == address.payee)
                    .filter(|known| known.standing != Standing::AskedFor)
                    .cloned();
                let lookalike = known
                    .is_none()
                    .then(|| self.lookalike_of(address, &addresses[..position], addresses))
                    .flatten();
                Verdict { known, lookalike }
            })
            .collect()
    }

    fn lookalike_of(
        &self,
        address: &PayeeAddress,
        before: &[Option<PayeeAddress>],
        asked_here: &[Option<PayeeAddress>],
    ) -> Option<Lookalike> {
        let is_asked_here = |known: &&KnownPayee| {
            known.standing == Standing::AskedFor
                && asked_here
                    .iter()
                    .flatten()
                    .any(|here| here.payee == known.address.payee)
        };
        let others = self.known.iter().filter(|known| !is_asked_here(known));
        let known = others.filter_map(|known| {
            Some(Lookalike {
                likeness: likeness(address, &known.address)?,
                of: Resembles::Known(known.clone()),
            })
        });
        let beside = before.iter().enumerate().filter_map(|(position, other)| {
            Some(Lookalike {
                likeness: likeness(address, other.as_ref()?)?,
                of: Resembles::Recipient(position),
            })
        });
        known.chain(beside).max_by_key(|found| {
            let weight = match &found.of {
                Resembles::Known(known) if known.standing != Standing::AskedFor => 2,
                Resembles::Recipient(_) => 1,
                Resembles::Known(_) => 0,
            };
            (weight, found.likeness.same)
        })
    }
}

struct Noted {
    standing: Standing,
    written: Vec<PayeeAddress>,
    times: u32,
    last_paid_secs: Option<u64>,
    payment: Option<String>,
}

impl Default for Noted {
    fn default() -> Self {
        Self {
            standing: Standing::AskedFor,
            written: Vec::new(),
            times: 0,
            last_paid_secs: None,
            payment: None,
        }
    }
}

impl Noted {
    fn note(&mut self, address: PayeeAddress, payment: String, paid: Option<Option<u64>>) {
        match (paid, self.standing) {
            (_, Standing::Ours) | (None, Standing::Paid) => return,
            (Some(at), _) => {
                if self.standing == Standing::AskedFor {
                    self.written.clear();
                }
                self.standing = Standing::Paid;
                self.times += 1;
                if at >= self.last_paid_secs {
                    self.last_paid_secs = at;
                    self.payment = Some(payment);
                }
            }
            (None, Standing::AskedFor) => self.payment = Some(payment),
        }
        if !self.written.contains(&address) {
            self.written.push(address);
        }
    }

    fn spelled(self) -> Vec<KnownPayee> {
        self.written
            .into_iter()
            .map(|address| KnownPayee {
                address,
                standing: self.standing,
                times: self.times,
                last_paid_secs: self.last_paid_secs,
                payment: self.payment.clone(),
            })
            .collect()
    }
}
