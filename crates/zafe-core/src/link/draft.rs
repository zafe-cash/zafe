use serde::{Deserialize, Serialize};
use zafe_proto::{Identity, IdentityPublic, MailboxId};

use super::{
    ack, draft_context, read, send, LinkError, LinkMessage, Received, CODE_CLOCK_SKEW_SECS,
};
use crate::{
    node::{NodeError, VaultIds},
    pq::{PqKeys, PqPublic},
    view::ViewMaterial,
};

pub const DRAFT_LIFETIME_SECS: u64 = 600;
pub const DRAFT_MAX_URI_BYTES: usize = 2048;
pub const DRAFT_SCHEME: &str = "zcash:";

pub fn fits(uri: &str) -> bool {
    uri.len() <= DRAFT_MAX_URI_BYTES
}

fn well_formed(uri: &str) -> bool {
    !uri.is_empty()
        && fits(uri)
        && uri
            .get(..DRAFT_SCHEME.len())
            .is_some_and(|s| s.eq_ignore_ascii_case(DRAFT_SCHEME))
}

#[derive(Serialize, Deserialize)]
struct DraftBody {
    uri: String,
    created_at: u64,
}

impl DraftBody {
    fn seal(&self, to: &PqPublic, context: &[u8]) -> LinkMessage {
        let plain = postcard::to_allocvec(self).expect("encodable");
        LinkMessage::Draft {
            sealed: to.seal(context, &plain, &mut rand::rngs::OsRng),
        }
    }

    fn open(keys: &PqKeys, context: &[u8], sealed: &[u8]) -> Option<Self> {
        postcard::from_bytes(&keys.open(context, sealed).ok()?).ok()
    }
}

fn phone_key(view: &ViewMaterial) -> Result<PqPublic, NodeError> {
    let member = view
        .descriptor
        .member(&view.owner.sig_pk)
        .ok_or(LinkError::OwnerLeft)?;
    PqPublic::from_bytes(&member.pq_key).map_err(|e| NodeError::Protocol(e.to_string()))
}

pub async fn send_draft(
    relay: &crate::relay_client::RelayClient,
    me: &Identity,
    view: &ViewMaterial,
    uri: &str,
    now: u64,
) -> Result<(), NodeError> {
    let uri = uri.trim();
    if !fits(uri) {
        return Err(LinkError::DraftTooLarge.into());
    }
    if !well_formed(uri) {
        return Err(LinkError::BadDraft.into());
    }
    let draft = DraftBody {
        uri: uri.to_owned(),
        created_at: now,
    };
    let context = draft_context(me.public(), &view.owner, view.ids());
    let sealed = draft.seal(&phone_key(view)?, &context);
    send(relay, me, &view.owner, view.label(), &sealed).await
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Draft {
    pub id: [u8; 32],
    pub cursor: u64,
    pub uri: String,
    pub created_at: u64,
}

impl Draft {
    pub fn expires_at(&self) -> u64 {
        self.created_at + DRAFT_LIFETIME_SECS
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Drafts {
    pub live: Vec<Draft>,
    pub stale: Vec<u64>,
}

fn sort(messages: Vec<Received>, keys: &PqKeys, context: &[u8], now: u64) -> Drafts {
    let mut out = Drafts::default();
    for Received {
        id,
        cursor,
        message,
    } in messages
    {
        let LinkMessage::Draft { sealed } = message else {
            continue;
        };
        let Some(DraftBody { uri, created_at }) = DraftBody::open(keys, context, &sealed) else {
            out.stale.push(cursor);
            continue;
        };
        let draft = Draft {
            id,
            cursor,
            uri,
            created_at,
        };
        let fresh = created_at <= now + CODE_CLOCK_SKEW_SECS && now < draft.expires_at();
        match fresh && well_formed(&draft.uri) {
            true => out.live.push(draft),
            false => out.stale.push(cursor),
        }
    }
    out.live.sort_by_key(|d| std::cmp::Reverse(d.created_at));
    out
}

pub async fn drafts(
    relay: &crate::relay_client::RelayClient,
    me: &Identity,
    ids: VaultIds,
    reader: &IdentityPublic,
    now: u64,
) -> Result<(Drafts, Vec<u64>), NodeError> {
    let inbox = read(relay, me, ids.label, reader).await?;
    let keys = PqKeys::derive(me.seeds());
    let context = draft_context(reader, me.public(), ids);
    let drafts = sort(inbox.messages, &keys, &context, now);
    Ok((drafts, inbox.dropped))
}

pub async fn clear(
    relay: &crate::relay_client::RelayClient,
    me: &Identity,
    label: MailboxId,
    cursors: &[u64],
) -> Result<(), NodeError> {
    ack(relay, me, label, cursors).await
}

#[cfg(test)]
mod tests {
    use zafe_proto::IdentitySeeds;

    use super::*;

    const CONTEXT: &[u8] = b"this computer, this phone, this vault";

    fn phone() -> PqKeys {
        PqKeys::derive(&IdentitySeeds {
            sig_seed: [1; 32],
            enc_seed: [2; 32],
        })
    }

    fn received(cursor: u8, message: LinkMessage) -> Received {
        Received {
            id: [cursor; 32],
            cursor: cursor.into(),
            message,
        }
    }

    fn draft(uri: &str, created_at: u64) -> LinkMessage {
        DraftBody {
            uri: uri.into(),
            created_at,
        }
        .seal(phone().public(), CONTEXT)
    }

    #[test]
    fn drafts_live_ten_minutes_on_the_phones_clock() {
        let now = 10_000;
        let elsewhere = DraftBody {
            uri: "zcash:u1e?amount=1".into(),
            created_at: now,
        }
        .seal(phone().public(), b"another vault");
        let sorted = sort(
            vec![
                received(1, draft("zcash:u1a?amount=1", now - 10)),
                received(2, draft("zcash:u1b?amount=1", now - DRAFT_LIFETIME_SECS)),
                received(3, draft("zcash:u1c?amount=1", now + 3600)),
                received(4, draft("bitcoin:abc", now)),
                received(5, draft(&format!("zcash:{}", "a".repeat(3000)), now)),
                received(6, LinkMessage::Sync { names: vec![] }),
                received(7, draft("ZCASH:u1d?amount=2", now - 5)),
                received(8, elsewhere),
            ],
            &phone(),
            CONTEXT,
            now,
        );
        let live: Vec<u64> = sorted.live.iter().map(|d| d.cursor).collect();
        assert_eq!(live, vec![7, 1]);
        assert_eq!(sorted.stale, vec![2, 3, 4, 5, 8]);
        assert_eq!(sorted.live[1].expires_at(), now - 10 + DRAFT_LIFETIME_SECS);
    }

    #[test]
    fn a_draft_is_a_bounded_payment_request() {
        assert!(well_formed("zcash:u1abc?amount=1.5"));
        assert!(!well_formed(""));
        assert!(!well_formed("zafe-link-v1:00"));
        assert!(!well_formed(&format!(
            "zcash:{}",
            "x".repeat(DRAFT_MAX_URI_BYTES)
        )));
        let biggest = draft(&format!("zcash:{}", "x".repeat(DRAFT_MAX_URI_BYTES - 6)), 1);
        assert!(biggest.to_padded().len() <= 4 * super::super::LINK_PAD_BYTES);
    }
}
