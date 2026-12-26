use zafe_proto::{Identity, IdentityPublic, MailboxId};

use super::{ack, read, send, LinkError, LinkMessage, Received, CODE_CLOCK_SKEW_SECS};
use crate::node::NodeError;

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

pub async fn send_draft(
    relay: &crate::relay_client::RelayClient,
    me: &Identity,
    member: &IdentityPublic,
    label: MailboxId,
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
    let draft = LinkMessage::Draft {
        uri: uri.to_owned(),
        created_at: now,
    };
    send(relay, me, member, label, &draft).await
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

pub fn sort(messages: Vec<Received>, now: u64) -> Drafts {
    let mut out = Drafts::default();
    for Received {
        id,
        cursor,
        message,
    } in messages
    {
        let LinkMessage::Draft { uri, created_at } = message else {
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
    label: MailboxId,
    reader: &IdentityPublic,
    now: u64,
) -> Result<(Drafts, Vec<u64>), NodeError> {
    let inbox = read(relay, me, label, reader).await?;
    Ok((sort(inbox.messages, now), inbox.dropped))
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
    use super::*;

    fn received(cursor: u8, message: LinkMessage) -> Received {
        Received {
            id: [cursor; 32],
            cursor: cursor.into(),
            message,
        }
    }

    fn draft(uri: &str, created_at: u64) -> LinkMessage {
        LinkMessage::Draft {
            uri: uri.into(),
            created_at,
        }
    }

    #[test]
    fn drafts_live_ten_minutes_on_the_phones_clock() {
        let now = 10_000;
        let sorted = sort(
            vec![
                received(1, draft("zcash:u1a?amount=1", now - 10)),
                received(2, draft("zcash:u1b?amount=1", now - DRAFT_LIFETIME_SECS)),
                received(3, draft("zcash:u1c?amount=1", now + 3600)),
                received(4, draft("bitcoin:abc", now)),
                received(5, draft(&format!("zcash:{}", "a".repeat(3000)), now)),
                received(6, LinkMessage::Sync { names: vec![] }),
                received(7, draft("ZCASH:u1d?amount=2", now - 5)),
            ],
            now,
        );
        let live: Vec<u64> = sorted.live.iter().map(|d| d.cursor).collect();
        assert_eq!(live, vec![7, 1]);
        assert_eq!(sorted.stale, vec![2, 3, 4, 5]);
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
        assert!(biggest.to_padded().len() <= 3 * super::super::LINK_PAD_BYTES);
    }
}
