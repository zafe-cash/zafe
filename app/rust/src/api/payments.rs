use zafe_bonsai::payment::{paid_as, PaidAs};
use zafe_core::{link::draft, network::ZafeNetwork};
use zcash_keys::address::Address;
use zcash_protocol::memo::{Memo, MemoBytes};

use super::{error::ZafeError, vault::network, vault_ops::PaymentInput};

pub struct AddressCheck {
    pub valid: bool,
    pub is_public: bool,
    pub reason: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn check_address(network_name: String, address: String) -> AddressCheck {
    let net = match network(&network_name) {
        Ok(net) => net,
        Err(e) => {
            return AddressCheck {
                valid: false,
                is_public: false,
                reason: e.message,
            }
        }
    };
    let paid_as = paid_as(&net, address.trim());
    match paid_as {
        Some(paid_as) => AddressCheck {
            valid: true,
            is_public: paid_as != PaidAs::Shielded,
            reason: String::new(),
        },
        None => AddressCheck {
            valid: false,
            is_public: false,
            reason: {
                let decodes_on = |name: &str| {
                    ZafeNetwork::from_name(name)
                        .is_some_and(|net| Address::decode(&net, address.trim()).is_some())
                };
                if decodes_on(&network_name) {
                    "A vault can't pay this kind of address".into()
                } else if ["main", "test", "regtest"]
                    .iter()
                    .any(|other| *other != network_name && decodes_on(other))
                {
                    "This address is for a different Zcash network".into()
                } else {
                    "Invalid address".into()
                }
            },
        },
    }
}

pub struct ScannedPayment {
    pub address: String,
    pub amount_zat: u64,
    pub memo: String,
    pub label: String,
    pub message: String,
}

pub struct ScannedRequest {
    pub payments: Vec<ScannedPayment>,
    pub problem: String,
}

fn requested(address: &str, amount_zat: u64, memo: &str) -> Result<zip321::Payment, ZafeError> {
    let recipient = zcash_address::ZcashAddress::try_from_encoded(address.trim())
        .map_err(|_| ZafeError::invalid("Invalid address"))?;
    let amount = zcash_protocol::value::Zatoshis::from_u64(amount_zat)
        .map_err(|_| ZafeError::invalid("Invalid amount"))?;
    zip321::Payment::new(
        recipient,
        (amount_zat > 0).then_some(amount),
        memo_bytes(memo.trim())?,
        None,
        None,
        vec![],
    )
    .map_err(|_| ZafeError::invalid("This address can't receive this request"))
}

fn request_of(payments: Vec<zip321::Payment>) -> Result<String, ZafeError> {
    zip321::TransactionRequest::new(payments)
        .map(|request| request.to_uri())
        .map_err(|_| ZafeError::invalid("This request can't be made"))
}

#[flutter_rust_bridge::frb(sync)]
pub fn payment_request_uri(
    address: String,
    amount_zat: u64,
    memo: String,
) -> Result<String, ZafeError> {
    request_of(vec![requested(&address, amount_zat, &memo)?])
}

pub struct DraftRequest {
    pub uri: Option<String>,
    pub first_that_fit: u32,
}

#[flutter_rust_bridge::frb(sync)]
pub fn draft_request(payments: Vec<PaymentInput>) -> Result<DraftRequest, ZafeError> {
    let payments = payments
        .iter()
        .map(|p| requested(&p.address, p.amount_zat, &p.memo))
        .collect::<Result<Vec<_>, _>>()?;
    let mut uri = None;
    let mut first_that_fit = 0;
    for count in 1..=payments.len() {
        let request = request_of(payments[..count].to_vec())?;
        if !draft::fits(&request) {
            uri = None;
            break;
        }
        uri = Some(request);
        first_that_fit = count as u32;
    }
    Ok(DraftRequest {
        uri,
        first_that_fit,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn parse_payment_request(network_name: String, text: String) -> ScannedRequest {
    let text = text.trim();
    let fail = |problem: String| ScannedRequest {
        payments: vec![],
        problem,
    };
    let payments = if text.len() > 6 && text[..6].eq_ignore_ascii_case("zcash:") {
        match zip321::TransactionRequest::from_uri(text) {
            Ok(request) => request
                .payments()
                .values()
                .map(|p| ScannedPayment {
                    address: p.recipient_address().encode(),
                    amount_zat: p.amount().map_or(0, u64::from),
                    memo: p
                        .memo()
                        .map(|m| memo_text(m.as_slice()))
                        .unwrap_or_default(),
                    label: visible_text(p.label().map_or("", String::as_str)),
                    message: visible_text(p.message().map_or("", String::as_str)),
                })
                .collect::<Vec<_>>(),
            Err(_) => return fail("This payment link can't be read".into()),
        }
    } else {
        vec![ScannedPayment {
            address: text.to_owned(),
            amount_zat: 0,
            memo: String::new(),
            label: String::new(),
            message: String::new(),
        }]
    };
    if payments.is_empty() {
        return fail("This payment link has no recipient".into());
    }
    for p in &payments {
        let check = check_address(network_name.clone(), p.address.clone());
        if !check.valid {
            return fail(check.reason);
        }
    }
    ScannedRequest {
        payments,
        problem: String::new(),
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn parse_zec(text: String) -> Option<u64> {
    let t = text.trim().replace(',', ".");
    let (whole, frac) = t.split_once('.').unwrap_or((&t, ""));
    if (whole.is_empty() && frac.is_empty())
        || frac.len() > 8
        || !whole.chars().all(|c| c.is_ascii_digit())
        || !frac.chars().all(|c| c.is_ascii_digit())
    {
        return None;
    }
    let whole: u64 = if whole.is_empty() {
        0
    } else {
        whole.parse().ok()?
    };
    let frac: u64 = format!("{frac:0<8}").parse().ok()?;
    whole.checked_mul(100_000_000)?.checked_add(frac)
}

#[flutter_rust_bridge::frb(sync)]
pub fn memo_length(memo: String) -> u32 {
    memo.len() as u32
}

pub(crate) fn memo_bytes(text: &str) -> Result<Option<MemoBytes>, ZafeError> {
    if text.is_empty() {
        return Ok(None);
    }
    Memo::from_bytes(text.as_bytes())
        .map(|m| Some(m.encode()))
        .map_err(|_| ZafeError::invalid("Message is too long"))
}

fn memo_text(bytes: &[u8]) -> String {
    MemoBytes::from_bytes(bytes)
        .ok()
        .and_then(|b| Memo::try_from(b).ok())
        .and_then(|m| match m {
            Memo::Text(t) => Some(visible_text(&t)),
            _ => None,
        })
        .unwrap_or_default()
}

fn hidden_char(c: char) -> bool {
    matches!(c,
        '\u{00AD}' | '\u{061C}' | '\u{180E}' | '\u{200B}'..='\u{200F}'
        | '\u{202A}'..='\u{202E}' | '\u{2060}'..='\u{206F}' | '\u{FE00}'..='\u{FE0F}'
        | '\u{FEFF}' | '\u{E0000}'..='\u{E007F}')
}

fn visible_text(text: &str) -> String {
    text.chars()
        .map(|c| if hidden_char(c) { '\u{FFFD}' } else { c })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::visible_text;

    #[test]
    fn hidden_characters_show_as_replacements() {
        assert_eq!(visible_text("pay \u{202E}01 ZEC"), "pay \u{FFFD}01 ZEC");
        assert_eq!(visible_text("plain memo"), "plain memo");
    }
}
