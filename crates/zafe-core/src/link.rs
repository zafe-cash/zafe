use serde::{Deserialize, Serialize};
use zafe_proto::{
    envelope::ReplayGuard,
    version::{self, DecodeError, Format},
    Envelope, Identity, IdentityPublic, Kind, MailboxId,
};

use crate::{
    node::{LogAnchor, NodeError, VaultIds},
    relay_client::RelayClient,
};

pub mod computer;
pub mod draft;
pub mod phone;
pub mod watch;

pub const CODE_PREFIX: &str = "zafe-link-v";
pub const CODE_LIFETIME_SECS: u64 = 120;
pub const CODE_CLOCK_SKEW_SECS: u64 = 30;
pub const LINK_PAD_BYTES: usize = 1024;

const MAC_PERSONAL: &[u8; 16] = b"Zafe_LinkHello__";
const WORDS_PERSONAL: &[u8; 16] = b"Zafe_LinkWords__";
const NONCE_KEY_PERSONAL: &[u8; 16] = b"Zafe_LinkNonceK_";
const NONCE_PERSONAL: &[u8; 16] = b"Zafe_LinkNonce__";
const MATERIAL_CONTEXT: &[u8] = b"Zafe link view material v1";
const NEXT_CONTEXT: &[u8] = b"Zafe link next vault v1";
const DRAFT_CONTEXT: &[u8] = b"Zafe link draft v1";

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum LinkError {
    #[error("not a link code")]
    BadCode,
    #[error("this link code expired: show a new one")]
    Expired,
    #[error("the vault is on {vault}, the computer listens on {code}: set that server on the computer first")]
    OtherServer { vault: String, code: String },
    #[error("more than one phone answered this code: show a new one")]
    Contested,
    #[error("the computer's key doesn't match its code")]
    WrongKey,
    #[error("the phone sent view material that doesn't check out: {0}")]
    BadMaterial(String),
    #[error("the phone this computer is linked to is no longer a member of the vault")]
    OwnerLeft,
    #[error("not a payment request this phone can take as a draft")]
    BadDraft,
    #[error("too many payments for one request to the phone: send some of them after it")]
    DraftTooLarge,
    #[error("the vault moved to {to}: the phone links this computer again there")]
    Moved { to: String },
    #[error("the phone sent the vault's next address: follow it here")]
    NewMembers,
    #[error("the vault has new members: open Zafe on the phone, then follow it here")]
    PhoneFirst,
    #[error("the phone hasn't sent the vault's next address yet")]
    NothingToFollow,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum Device {
    #[default]
    Other,
    Windows,
    Mac,
    Linux,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LinkCode {
    pub reader: IdentityPublic,
    pub pq_key_hash: [u8; 32],
    pub secret: [u8; 32],
    pub server: String,
    pub expires: u64,
    pub device: Device,
}

impl core::fmt::Debug for LinkCode {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.debug_struct("LinkCode")
            .field("reader", &hex::encode(self.reader.sig_pk))
            .field("server", &self.server)
            .field("expires", &self.expires)
            .finish_non_exhaustive()
    }
}

impl LinkCode {
    pub fn encode(&self) -> String {
        let body = postcard::to_allocvec(self).expect("encodable");
        format!("{CODE_PREFIX}{}:{}", version::LINK_CODE, hex::encode(body))
    }

    pub fn decode(text: &str) -> Result<Self, NodeError> {
        let rest = text
            .trim()
            .strip_prefix(CODE_PREFIX)
            .ok_or(LinkError::BadCode)?;
        let (found, body) = rest.split_once(':').ok_or(LinkError::BadCode)?;
        let found: u16 = found.parse().map_err(|_| LinkError::BadCode)?;
        version::check(Format::LinkCode, found)?;
        let bytes = hex::decode(body.trim()).map_err(|_| LinkError::BadCode)?;
        let code: Self = postcard::from_bytes(&bytes).map_err(|_| LinkError::BadCode)?;
        let server = crate::moves::normalize_relay_url(&code.server).ok_or(LinkError::BadCode)?;
        Ok(Self { server, ..code })
    }

    pub fn expired(&self, now: u64) -> bool {
        now >= self.expires
    }

    pub fn listens_on(&self, url: &str) -> bool {
        crate::moves::normalize_relay_url(url).as_deref() == Some(self.server.as_str())
    }
}

fn same_relay(a: &str, b: &str) -> bool {
    crate::moves::normalize_relay_url(a) == crate::moves::normalize_relay_url(b)
}

fn binding(personal: &[u8; 16], key: Option<&[u8; 32]>, parts: &[&[u8]]) -> blake2b_simd::Hash {
    let mut params = blake2b_simd::Params::new();
    params.hash_length(32).personal(personal);
    if let Some(key) = key {
        params.key(key);
    }
    let mut state = params.to_state();
    for part in parts {
        state.update(&(part.len() as u32).to_le_bytes());
        state.update(part);
    }
    state.finalize()
}

fn bound_to(
    personal: &[u8; 16],
    key: Option<&[u8; 32]>,
    reader: &IdentityPublic,
    member: &IdentityPublic,
    ids: VaultIds,
) -> blake2b_simd::Hash {
    binding(
        personal,
        key,
        &[
            &reader.fingerprint(),
            &member.fingerprint(),
            &ids.vault,
            &ids.label,
        ],
    )
}

pub fn hello_mac(code: &LinkCode, member: &IdentityPublic, ids: VaultIds) -> [u8; 32] {
    let mac = bound_to(MAC_PERSONAL, Some(&code.secret), &code.reader, member, ids);
    mac.as_bytes().try_into().expect("32 bytes")
}

fn hello_mac_ok(code: &LinkCode, member: &IdentityPublic, ids: VaultIds, mac: &[u8; 32]) -> bool {
    bound_to(MAC_PERSONAL, Some(&code.secret), &code.reader, member, ids) == mac[..]
}

pub fn words(code: &LinkCode, member: &IdentityPublic, ids: VaultIds, nonce: &[u8; 32]) -> String {
    let parts = [
        &code.secret[..],
        &code.reader.fingerprint(),
        &member.fingerprint(),
        &ids.vault,
        &ids.label,
        &nonce[..],
    ];
    let h = binding(WORDS_PERSONAL, None, &parts);
    crate::sas::words_of(
        h.as_bytes().try_into().expect("32 bytes"),
        crate::sas::LINK_WORDS,
    )
}

fn key_nonce(reader: &Identity, member: &IdentityPublic, ids: VaultIds) -> [u8; 32] {
    let seeds = zeroize::Zeroizing::new(reader.seeds().to_bytes());
    let key = binding(NONCE_KEY_PERSONAL, None, &[&seeds[..]]);
    let key: [u8; 32] = key.as_bytes().try_into().expect("32 bytes");
    let key = zeroize::Zeroizing::new(key);
    let nonce = bound_to(NONCE_PERSONAL, Some(&key), reader.public(), member, ids);
    nonce.as_bytes().try_into().expect("32 bytes")
}

pub fn material_context(
    reader: &IdentityPublic,
    member: &IdentityPublic,
    ids: VaultIds,
) -> Vec<u8> {
    sealing_context(MATERIAL_CONTEXT, reader, member, ids)
}

pub fn next_context(reader: &IdentityPublic, member: &IdentityPublic, old: VaultIds) -> Vec<u8> {
    sealing_context(NEXT_CONTEXT, reader, member, old)
}

pub fn draft_context(reader: &IdentityPublic, member: &IdentityPublic, ids: VaultIds) -> Vec<u8> {
    sealing_context(DRAFT_CONTEXT, reader, member, ids)
}

fn sealing_context(
    label: &[u8],
    reader: &IdentityPublic,
    member: &IdentityPublic,
    ids: VaultIds,
) -> Vec<u8> {
    let mut out = label.to_vec();
    out.extend_from_slice(&reader.fingerprint());
    out.extend_from_slice(&member.fingerprint());
    out.extend_from_slice(&ids.vault);
    out.extend_from_slice(&ids.label);
    out
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum LinkMessage {
    Hello {
        member: IdentityPublic,
        vault_id: MailboxId,
        label: MailboxId,
        mac: [u8; 32],
    },
    Key {
        pq_key: Vec<u8>,
        nonce: [u8; 32],
    },
    Material {
        sealed: Vec<u8>,
    },
    Sync {
        names: Vec<([u8; 32], String)>,
    },
    Draft {
        sealed: Vec<u8>,
    },
    Moved {
        to: String,
        label: MailboxId,
    },
    NextVault {
        sealed: Vec<u8>,
    },
}

#[derive(Serialize, Deserialize)]
pub struct MaterialBody {
    pub view: Vec<u8>,
    pub anchor: LogAnchor,
}

impl LinkMessage {
    pub fn kind(&self) -> Kind {
        match self {
            LinkMessage::Hello { .. } | LinkMessage::Key { .. } => Kind::LinkHello,
            LinkMessage::Material { .. } | LinkMessage::NextVault { .. } => Kind::LinkMaterial,
            LinkMessage::Sync { .. } | LinkMessage::Moved { .. } => Kind::LinkSync,
            LinkMessage::Draft { .. } => Kind::Draft,
        }
    }

    pub fn to_padded(&self) -> Vec<u8> {
        let body = postcard::to_allocvec(self).expect("encodable");
        let mut inner = (body.len() as u32).to_le_bytes().to_vec();
        inner.extend_from_slice(&body);
        let framed = version::frame(Format::LinkMessage, &inner);
        let size = framed.len().div_ceil(LINK_PAD_BYTES).max(1) * LINK_PAD_BYTES;
        let mut out = framed;
        out.resize(size, 0);
        out
    }

    pub fn from_padded(bytes: &[u8]) -> Result<Self, DecodeError> {
        let inner = version::unframe(Format::LinkMessage, bytes)?;
        let bad = DecodeError::Malformed(Format::LinkMessage);
        let (len, rest) = inner.split_at_checked(4).ok_or(bad)?;
        let len = u32::from_le_bytes(len.try_into().expect("4 bytes")) as usize;
        let body = rest.get(..len).ok_or(bad)?;
        postcard::from_bytes(body).map_err(|_| bad)
    }
}

pub fn is_link_kind(kind: Kind) -> bool {
    matches!(
        kind,
        Kind::LinkHello | Kind::LinkMaterial | Kind::LinkSync | Kind::Draft
    )
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Received {
    pub id: [u8; 32],
    pub cursor: u64,
    pub message: LinkMessage,
}

pub struct Inbox {
    pub messages: Vec<Received>,
    pub dropped: Vec<u64>,
}

pub async fn read(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
    sender: &IdentityPublic,
) -> Result<Inbox, NodeError> {
    let mut inbox = Inbox {
        messages: Vec::new(),
        dropped: Vec::new(),
    };
    let mut guard = ReplayGuard::default();
    let mut pages = relay.inbox_pages(me, label, 0);
    while let Some(page) = pages.next().await? {
        for (c, envelope) in page {
            let h = &envelope.header;
            if h.mailbox != label || h.from != sender.sig_pk || !is_link_kind(h.kind) {
                continue;
            }
            if envelope.verify(sender).is_err() || guard.check_and_record(h).is_err() {
                inbox.dropped.push(c);
                continue;
            }
            let message = envelope
                .open(me, sender)
                .ok()
                .and_then(|b| LinkMessage::from_padded(&b).ok())
                .filter(|m| m.kind() == envelope.header.kind);
            match message.zip(envelope.digest().ok()) {
                Some((message, id)) => inbox.messages.push(Received {
                    id,
                    cursor: c,
                    message,
                }),
                None => inbox.dropped.push(c),
            }
        }
    }
    Ok(inbox)
}

pub async fn ack(
    relay: &RelayClient,
    me: &Identity,
    label: MailboxId,
    cursors: &[u64],
) -> Result<(), NodeError> {
    if !cursors.is_empty() {
        relay.ack_inbox(me, label, cursors).await?;
    }
    Ok(())
}

pub(crate) async fn send(
    relay: &RelayClient,
    me: &Identity,
    to: &IdentityPublic,
    label: MailboxId,
    message: &LinkMessage,
) -> Result<(), NodeError> {
    let padded = message.to_padded();
    let mut seq = crate::node::SeqCounter::default();
    crate::node::send_fresh(relay, me, &mut seq, |n| {
        Envelope::sealed(
            me,
            to,
            label,
            n,
            message.kind(),
            &padded,
            &mut rand::rngs::OsRng,
        )
        .map_err(|e| NodeError::Protocol(format!("{e:?}")))
    })
    .await
}

#[cfg(test)]
mod tests {
    use rand::{rngs::StdRng, SeedableRng};

    use super::*;

    fn code(rng: &mut StdRng) -> LinkCode {
        LinkCode {
            reader: *Identity::generate(rng).public(),
            pq_key_hash: [3; 32],
            secret: [5; 32],
            server: "https://relay.example".into(),
            expires: 1000,
            device: Device::Linux,
        }
    }

    #[test]
    fn codes_round_trip_and_refuse_other_versions() {
        let mut rng = StdRng::seed_from_u64(1);
        let c = code(&mut rng);
        let text = c.encode();
        assert!(text.starts_with("zafe-link-v1:"));
        assert_eq!(LinkCode::decode(&text).unwrap(), c);
        assert!(LinkCode::decode(&text.replace("-v1:", "-v2:")).is_err());
        assert!(LinkCode::decode("zafe-invite-v3:00").is_err());
        assert!(c.listens_on("https://RELAY.example/"));
        assert!(!c.listens_on("https://relay.other"));
        assert!(!c.expired(999) && c.expired(1000));
        assert!(!format!("{c:?}").contains(&hex::encode([5u8; 32])));
    }

    #[test]
    fn words_and_mac_bind_every_part() {
        let mut rng = StdRng::seed_from_u64(2);
        let c = code(&mut rng);
        let member = *Identity::generate(&mut rng).public();
        let ids = VaultIds {
            vault: [1; 16],
            label: [2; 16],
        };
        let nonce = [8; 32];
        let base = words(&c, &member, ids, &nonce);
        assert_eq!(base.split(' ').count(), crate::sas::LINK_WORDS);
        let other_member = *Identity::generate(&mut rng).public();
        let other_reader = LinkCode {
            reader: other_member,
            ..c.clone()
        };
        let other_secret = LinkCode {
            secret: [6; 32],
            ..c.clone()
        };
        let other_vault = VaultIds {
            vault: [9; 16],
            ..ids
        };
        let other_label = VaultIds {
            label: [9; 16],
            ..ids
        };
        for changed in [
            words(&c, &other_member, ids, &nonce),
            words(&other_reader, &member, ids, &nonce),
            words(&other_secret, &member, ids, &nonce),
            words(&c, &member, other_vault, &nonce),
            words(&c, &member, other_label, &nonce),
            words(&c, &member, ids, &[9; 32]),
        ] {
            assert_ne!(changed, base);
        }
        let mac = hello_mac(&c, &member, ids);
        assert!(hello_mac_ok(&c, &member, ids, &mac));
        assert!(!hello_mac_ok(&other_secret, &member, ids, &mac));
        assert!(!hello_mac_ok(&c, &other_member, ids, &mac));
        assert!(!hello_mac_ok(&c, &member, other_label, &mac));
    }

    #[test]
    fn the_key_nonce_is_the_computers_own_and_binds_the_pinned_hello() {
        let mut rng = StdRng::seed_from_u64(3);
        let computer = Identity::generate(&mut rng);
        let other_computer = Identity::generate(&mut rng);
        let member = *Identity::generate(&mut rng).public();
        let ids = VaultIds {
            vault: [1; 16],
            label: [2; 16],
        };
        let n = key_nonce(&computer, &member, ids);
        assert_eq!(
            n,
            key_nonce(&computer, &member, ids),
            "the same pin, the same nonce"
        );
        let ground = VaultIds {
            label: [3; 16],
            ..ids
        };
        assert_ne!(n, key_nonce(&computer, &member, ground));
        assert_ne!(n, key_nonce(&other_computer, &member, ids));
    }

    #[test]
    fn messages_pad_to_whole_kibibytes() {
        let messages = [
            LinkMessage::Key {
                pq_key: vec![7; crate::pq::PUBLIC_KEY_LEN],
                nonce: [4; 32],
            },
            LinkMessage::Sync {
                names: vec![([1; 32], "Ana".into())],
            },
            LinkMessage::Material {
                sealed: vec![1; 3000],
            },
            LinkMessage::Draft {
                sealed: vec![2; 1800],
            },
            LinkMessage::Moved {
                to: "https://relay.example".into(),
                label: [6; 16],
            },
        ];
        for m in messages {
            let bytes = m.to_padded();
            assert_eq!(bytes.len() % LINK_PAD_BYTES, 0);
            assert_eq!(LinkMessage::from_padded(&bytes).unwrap(), m);
        }
        assert_eq!(
            LinkMessage::Sync { names: vec![] }.to_padded().len(),
            LINK_PAD_BYTES
        );
    }
}
