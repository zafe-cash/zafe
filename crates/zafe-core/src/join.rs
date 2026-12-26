use std::path::{Path, PathBuf};

use rand_core::{CryptoRng, RngCore};
use serde::{Deserialize, Serialize};
use zafe_bonsai::members::sign_ready;
use zafe_proto::{
    version::{self, Format},
    Envelope, Identity, IdentityPublic, Kind, LogKey, MailboxId, Recipient,
};
use zcash_protocol::consensus::Parameters;

use crate::{
    file_key::FileKey,
    member_keys::{member_seed, KeyRecord, PolicyTerms},
    network::ZafeNetwork,
    node::{
        attest_backup, read_inbox, read_next_log, relay_may_answer_later, safety_circle,
        send_fresh, Circle, NodeError, SeqCounter, VaultMaterial, VaultRelay,
    },
    pairs,
    pq::{PqKeys, PqPublic},
    relay_client::{RelayClient, RelayClientError},
    sas, state_dir,
    vault::{
        formed_message, log_key_hash, next_label, next_vault_id, ChangeTerms, VaultDescriptor,
    },
};

pub const ROOM_PLACES: u16 = 64;
pub const MOST_PEERS: usize = ROOM_PLACES as usize;
const PAIR_TERMS: &[u8] = b"Zafe change of members: pair v2";
const MESSAGE_CONTEXT: &[u8] = b"Zafe change message v1";
const NAME_SENT: &str = "name-sent";
const WORDS_MATCHED: &str = "words-matched";
const KEYS_SENT: &str = "keys.sent";
const READY_SENT: &str = "ready.sent";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct JoinInvite {
    pub relay_url: String,
    pub room: MailboxId,
    pub join_token: [u8; 32],
    pub change: [u8; 32],
    pub proposer: [u8; 32],
    pub network: String,
    pub name: String,
    pub threshold: u16,
    pub members: u16,
    pub set: u32,
    pub policy: Option<PolicyTerms>,
}

impl JoinInvite {
    const PREFIX: &'static str = "zafe-join-v";

    pub fn encode(&self) -> String {
        format!(
            "{}{}:{}",
            Self::PREFIX,
            version::JOIN_INVITE,
            hex::encode(postcard::to_allocvec(self).expect("encodable"))
        )
    }

    pub fn decode(text: &str) -> Result<Self, NodeError> {
        let rest = text
            .trim()
            .strip_prefix(Self::PREFIX)
            .ok_or(NodeError::BadInvite)?;
        let (found, body) = rest.split_once(':').ok_or(NodeError::BadInvite)?;
        let found: u16 = found.parse().map_err(|_| NodeError::BadInvite)?;
        version::check(Format::JoinInvite, found)?;
        let body = hex::decode(body).map_err(|_| NodeError::BadInvite)?;
        let invite: Self = postcard::from_bytes(&body).map_err(|_| NodeError::BadInvite)?;
        crate::node::check_size(invite.threshold, invite.members)?;
        if ZafeNetwork::from_name(&invite.network).is_none() {
            return Err(NodeError::BadTerms("unknown network".into()));
        }
        crate::node::check_vault_name(&invite.name)?;
        Ok(invite)
    }

    pub fn vault_id(&self) -> MailboxId {
        next_vault_id(&self.change)
    }
}

#[derive(Clone, Serialize, Deserialize)]
pub(crate) enum ChangeMessage {
    Keys(KeyRecord),
    Formed {
        terms: ChangeTerms,
        descriptor: Box<VaultDescriptor>,
        log_key_epoch: u32,
        log_key: [u8; 32],
        create_token: Option<String>,
        vouch: Vec<u8>,
    },
    Ready {
        signature: Vec<u8>,
    },
    Over,
    Done,
    Name(String),
}

pub const MOST_NAME_BYTES: usize = 64;

fn context(change: &[u8; 32], from: &[u8; 32], to: &[u8; 32]) -> Vec<u8> {
    [MESSAGE_CONTEXT, change, from, to].concat()
}

pub(crate) fn seal_to<R: RngCore + CryptoRng>(
    me: &Identity,
    to: &IdentityPublic,
    pq_key: &PqPublic,
    change: &[u8; 32],
    plain: &[u8],
    rng: &mut R,
) -> Vec<u8> {
    pq_key.seal(
        &context(change, &me.public().sig_pk, &to.sig_pk),
        plain,
        rng,
    )
}

pub(crate) fn open_from(
    me: &Identity,
    from: &IdentityPublic,
    change: &[u8; 32],
    sealed: &[u8],
) -> Option<Vec<u8>> {
    PqKeys::derive(me.seeds())
        .open(&context(change, &from.sig_pk, &me.public().sig_pk), sealed)
        .ok()
}

pub(crate) async fn send_sealed<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    room: MailboxId,
    change: &[u8; 32],
    to: (&IdentityPublic, &PqPublic),
    message: &ChangeMessage,
    rng: &mut R,
) -> Result<(), NodeError> {
    let plain = version::encode(Format::ChangeMessage, message)?;
    let sealed = seal_to(me, to.0, to.1, change, &plain, rng);
    send_fresh(relay, me, &mut SeqCounter::default(), |seq| {
        Envelope::sealed(me, to.0, room, seq, Kind::Change, &sealed, &mut *rng)
            .map_err(|error| NodeError::Protocol(format!("{error:?}")))
    })
    .await
}

pub(crate) struct RoomMail {
    pub members: Vec<IdentityPublic>,
    mail: Vec<(u64, IdentityPublic, Envelope)>,
}

impl RoomMail {
    pub async fn read(
        relay: &RelayClient,
        me: &Identity,
        room: MailboxId,
        join_token: Option<[u8; 32]>,
    ) -> Result<Self, NodeError> {
        let members = match (relay.members(me, room).await, join_token) {
            (Err(RelayClientError::Status { status: 403, .. }), Some(token)) => {
                relay.join(me, room, token).await?;
                relay.members(me, room).await?
            }
            (read, _) => read?,
        }
        .members;
        let by_pk = members
            .iter()
            .map(|member| (member.sig_pk, *member))
            .collect();
        let mail = read_inbox(relay, me, room, &by_pk, 0).await?;
        Ok(Self { members, mail })
    }

    pub fn envelopes(&self) -> impl Iterator<Item = (&IdentityPublic, &Envelope)> {
        self.mail
            .iter()
            .map(|(_, sender, envelope)| (sender, envelope))
    }

    pub fn messages(
        &self,
        me: &Identity,
        change: &[u8; 32],
    ) -> Vec<(IdentityPublic, ChangeMessage)> {
        self.envelopes()
            .filter(|(_, envelope)| envelope.header.kind == Kind::Change)
            .filter_map(|(sender, envelope)| {
                let opened = envelope.open(me, sender).ok()?;
                let plain = match envelope.header.to {
                    Recipient::All => opened,
                    Recipient::One(_) => open_from(me, sender, change, &opened)?,
                };
                let message = version::decode(Format::ChangeMessage, &plain).ok()?;
                Some((*sender, message))
            })
            .collect()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Compared {
    pub identity: IdentityPublic,
    pub words: String,
    pub pq_key: PqPublic,
    pub key_record: [u8; 32],
}

fn pair_dir(dir: &Path, peer: &[u8; 32]) -> PathBuf {
    dir.join(state_dir::PAIRS).join(hex::encode(peer))
}

pub(crate) fn has_started_with(dir: &Path, peer: &[u8; 32]) -> bool {
    pairs::has_started(&pair_dir(dir, peer))
}

pub(crate) struct Pair<'a> {
    pub change: &'a [u8; 32],
    pub own_record: [u8; 32],
    pub peer: &'a IdentityPublic,
    pub is_named: bool,
}

pub(crate) async fn compare_with(
    relay: &RelayClient,
    me: &Identity,
    (room, mail): (MailboxId, &RoomMail),
    pair: Pair<'_>,
    dir: &Path,
    key: &FileKey,
) -> Result<Option<Compared>, NodeError> {
    let Pair {
        change,
        own_record,
        peer,
        is_named,
    } = pair;
    let pair_dir = pair_dir(dir, &peer.sig_pk);
    if !is_named && !pairs::has_started(&pair_dir) && !pairs::has_room(dir)? {
        return Ok(None);
    }
    let members = [*me.public(), *peer];
    let circle = Circle {
        domain: next_vault_id(change),
        label: room,
        terms: [PAIR_TERMS, change].concat(),
        key_record: own_record,
        members: &members,
        only_with: Some(*peer),
        words: sas::PAIR_WORDS,
    };
    let safety = safety_circle(relay, me, &circle, mail.envelopes(), &pair_dir, key).await?;
    Ok(safety.agreed.and_then(|agreed| {
        let other = agreed.members.get(&peer.sig_pk)?;
        Some(Compared {
            identity: *peer,
            words: agreed.words.clone(),
            pq_key: other.pq_key.clone(),
            key_record: other.key_record,
        })
    }))
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PeerWords {
    pub peer: [u8; 32],
    pub words: Option<String>,
    pub has_started: bool,
    pub is_proposer: bool,
}

#[derive(Clone, Debug)]
pub enum JoinProgress {
    Waiting {
        words: Vec<PeerWords>,
        confirmed: bool,
    },
    Formed {
        words: Vec<PeerWords>,
        material: Box<VaultMaterial>,
    },
}

pub(crate) fn unless_it_may_answer_later(error: NodeError) -> Result<Option<Compared>, NodeError> {
    if relay_may_answer_later(&error) {
        return Err(error);
    }
    tracing::warn!("comparing words: {error}");
    Ok(None)
}

fn mark(dir: &Path, name: &str) -> Result<(), NodeError> {
    std::fs::create_dir_all(dir).map_err(|error| NodeError::Io(error.to_string()))?;
    crate::durable::create_new(&dir.join(name), &[])
        .map(drop)
        .map_err(|error| NodeError::Io(error.to_string()))
}

fn own_record(me: &Identity, invite: &JoinInvite) -> Result<KeyRecord, NodeError> {
    let network = ZafeNetwork::from_name(&invite.network)
        .ok_or_else(|| NodeError::BadTerms("unknown network".into()))?
        .network_type();
    KeyRecord::of(me, network, invite.set)
        .map_err(|error| NodeError::Verification(error.to_string()))
}

pub fn join_dir(base: &Path, invite: &JoinInvite) -> PathBuf {
    base.join(state_dir::CHANGES)
        .join(hex::encode(invite.change))
}

pub async fn say_my_name<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    invite: &JoinInvite,
    dir: &Path,
    key: &FileKey,
    name: &str,
    rng: &mut R,
) -> Result<usize, NodeError> {
    let name = name.trim();
    if name.is_empty() || name.len() > MOST_NAME_BYTES {
        return Err(NodeError::BadTerms("a name of 1 to 64 bytes".into()));
    }
    if !crate::message::hides_nothing(name) {
        return Err(NodeError::BadTerms("a name without hidden letters".into()));
    }
    if !dir.join(WORDS_MATCHED).exists() {
        return Ok(0);
    }
    let own_record = own_record(me, invite)?.hash();
    let mail = RoomMail::read(relay, me, invite.room, None).await?;
    let mut may_know = named_by_the_proposer(me, invite, &mail.messages(me, &invite.change));
    may_know.push(invite.proposer);
    let mut peers = mail.members.clone();
    peers.retain(|peer| peer.sig_pk != me.public().sig_pk && may_know.contains(&peer.sig_pk));
    let (room, change) = (invite.room, &invite.change);
    let mut told = 0;
    for peer in &peers {
        let marker = format!("{NAME_SENT}-{}", hex::encode(peer.sig_pk));
        if dir.join(&marker).exists() {
            told += 1;
            continue;
        }
        let pair = Pair {
            change,
            own_record,
            peer,
            is_named: true,
        };
        let compared = compare_with(relay, me, (room, &mail), pair, dir, key).await;
        let compared = match compared {
            Err(error) if relay_may_answer_later(&error) => return Err(error),
            Ok(Some(compared)) => compared,
            Ok(None) | Err(_) => continue,
        };
        let to = (&compared.identity, &compared.pq_key);
        let message = ChangeMessage::Name(name.to_owned());
        send_sealed(relay, me, room, change, to, &message, rng).await?;
        mark(dir, &marker)?;
        told += 1;
    }
    Ok(told)
}

pub async fn join_step<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    invite: &JoinInvite,
    dir: &Path,
    key: &FileKey,
    confirmed_words: &str,
    rng: &mut R,
) -> Result<JoinProgress, NodeError> {
    let my_pk = me.public().sig_pk;
    let mail = RoomMail::read(relay, me, invite.room, Some(invite.join_token)).await?;
    let record = own_record(me, invite)?;
    let mut peers = mail.members.clone();
    peers.retain(|member| member.sig_pk != my_pk);
    peers.sort_by_key(|peer| peer.sig_pk != invite.proposer);
    peers.truncate(MOST_PEERS);
    let mut words = Vec::new();
    let mut proposer = None;
    for peer in &peers {
        let is_proposer = peer.sig_pk == invite.proposer;
        let compared = compare_with(
            relay,
            me,
            (invite.room, &mail),
            Pair {
                change: &invite.change,
                own_record: record.hash(),
                peer,
                is_named: is_proposer,
            },
            dir,
            key,
        )
        .await
        .or_else(unless_it_may_answer_later)?;
        words.push(PeerWords {
            peer: peer.sig_pk,
            has_started: has_started_with(dir, &peer.sig_pk),
            words: compared.as_ref().map(|compared| compared.words.clone()),
            is_proposer,
        });
        if is_proposer {
            proposer = compared;
        }
    }
    let waiting = |words, confirmed| Ok(JoinProgress::Waiting { words, confirmed });
    let Some(proposer) = proposer else {
        return waiting(words, false);
    };
    if !dir.join(KEYS_SENT).exists() {
        send_sealed(
            relay,
            me,
            invite.room,
            &invite.change,
            (&proposer.identity, &proposer.pq_key),
            &ChangeMessage::Keys(record.clone()),
            rng,
        )
        .await?;
        mark(dir, KEYS_SENT)?;
    }
    let confirmed = sas::normalize(confirmed_words);
    if confirmed.is_empty() {
        return waiting(words, false);
    }
    if confirmed != proposer.words {
        return Err(NodeError::WordsDiffer);
    }
    mark(dir, WORDS_MATCHED)?;
    let compared: Vec<[u8; 32]> = words
        .iter()
        .filter(|peer| peer.words.is_some())
        .map(|peer| peer.peer)
        .collect();
    let mut offers: Vec<_> = mail
        .messages(me, &invite.change)
        .into_iter()
        .filter(|(sender, _)| compared.contains(&sender.sig_pk))
        .filter_map(|(sender, message)| match message {
            ChangeMessage::Formed {
                terms,
                descriptor,
                log_key_epoch,
                log_key,
                create_token,
                vouch,
            } => Some((
                sender.sig_pk,
                terms,
                *descriptor,
                LogKey::from_bytes(log_key_epoch, log_key),
                create_token,
                vouch,
            )),
            _ => None,
        })
        .filter(|(_, _, descriptor, log_key, _, vouch)| {
            descriptor.hash().is_ok_and(|hash| {
                let message = formed_message(&invite.change, &hash, &log_key_hash(log_key));
                proposer.identity.verify(&message, vouch).is_ok()
            })
        })
        .collect();
    offers.sort_by_key(|(sender, ..)| *sender != invite.proposer);
    let mut opened = None;
    for (sender, terms, descriptor, log_key, create_token, _) in offers {
        if check_formed(me, invite, &record, &terms, &descriptor).is_err() {
            continue;
        }
        let create_token = create_token.filter(|_| sender == invite.proposer);
        let next_relay = relay.at(&terms.relay_url);
        match Box::pin(read_next_log(&next_relay, me, &descriptor, &log_key)).await {
            Ok(_) => {
                opened = Some((terms, descriptor, log_key, create_token));
                break;
            }
            Err(error) => tracing::warn!("opening the new vault's log: {error}"),
        }
    }
    let Some((terms, descriptor, log_key, create_token)) = opened else {
        return waiting(words, true);
    };
    let policies = descriptor
        .policies()
        .map_err(|error| NodeError::Verification(error.to_string()))?;
    Ok(JoinProgress::Formed {
        words,
        material: Box::new(VaultMaterial {
            descriptor,
            log_key_epoch: log_key.epoch,
            log_key: *log_key.as_bytes(),
            relay: VaultRelay {
                url: terms.relay_url,
                label: next_label(&log_key),
                create_token,
            },
            policies,
            next: None,
            before: None,
        }),
    })
}

fn check_formed(
    me: &Identity,
    invite: &JoinInvite,
    record: &KeyRecord,
    terms: &ChangeTerms,
    descriptor: &VaultDescriptor,
) -> Result<(), NodeError> {
    let refuse = |what: &str| {
        Err(NodeError::Verification(format!(
            "the proposer described another vault than the invite ({what}): stop, and ask for a \
             new invite"
        )))
    };
    let Some(previous) = descriptor.previous else {
        return refuse("no earlier vault");
    };
    let same_change = terms.id(&previous).is_ok_and(|id| id == invite.change);
    if !same_change || descriptor.vault_id != invite.vault_id() {
        return refuse("another change");
    }
    let same_terms = descriptor.threshold == terms.threshold
        && descriptor.set == terms.set
        && descriptor.policy == terms.policy
        && descriptor.policy == invite.policy
        && descriptor.network == invite.network
        && invite.threshold == terms.threshold
        && invite.set == terms.set
        && descriptor.members.len() == usize::from(invite.members);
    if !same_terms {
        return refuse("other settings");
    }
    let mine = descriptor.member(&me.public().sig_pk);
    let is_me = mine.is_some_and(|mine| {
        mine.identity == *me.public()
            && mine.keys == *record
            && mine.pq_key == PqKeys::derive(me.seeds()).public().to_bytes()
    });
    if !is_me {
        return refuse("this phone's keys are missing");
    }
    let vault = descriptor
        .vault()
        .map_err(|error| NodeError::Verification(error.to_string()))?;
    descriptor
        .earlier_vaults()
        .map_err(|error| NodeError::Verification(error.to_string()))?;
    vault
        .own_key(&member_seed(me))
        .map_err(|error| NodeError::Verification(error.to_string()))?;
    Ok(())
}

pub(crate) async fn tell_the_room(
    relay: &RelayClient,
    me: &Identity,
    room: MailboxId,
    message: &ChangeMessage,
) -> Result<(), NodeError> {
    let plain = version::encode(Format::ChangeMessage, message)?;
    send_fresh(relay, me, &mut SeqCounter::default(), |seq| {
        Envelope::public(me, room, seq, Kind::Change, &plain)
            .map_err(|error| NodeError::Protocol(format!("{error:?}")))
    })
    .await
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RoomSays {
    pub over: Vec<[u8; 32]>,
    pub done: Vec<[u8; 32]>,
    pub is_done: bool,
}

fn named_by_the_proposer(
    me: &Identity,
    invite: &JoinInvite,
    messages: &[(IdentityPublic, ChangeMessage)],
) -> Vec<[u8; 32]> {
    let proposer = messages
        .iter()
        .map(|(sender, _)| sender)
        .find(|sender| sender.sig_pk == invite.proposer);
    let Some(proposer) = proposer else {
        return Vec::new();
    };
    messages
        .iter()
        .filter_map(|(_, message)| match message {
            ChangeMessage::Formed {
                terms,
                descriptor,
                log_key_epoch,
                log_key,
                vouch,
                ..
            } => {
                let key = LogKey::from_bytes(*log_key_epoch, *log_key);
                let hash = descriptor.hash().ok()?;
                let signed = formed_message(&invite.change, &hash, &log_key_hash(&key));
                proposer.verify(&signed, vouch).ok()?;
                let is_this_change = descriptor.previous.is_some_and(|previous| {
                    terms.id(&previous).is_ok_and(|id| id == invite.change)
                });
                let leaving = terms.leaving.iter().filter(|_| is_this_change).copied();
                let members = descriptor.member_identities();
                Some(
                    members
                        .into_iter()
                        .map(|member| member.sig_pk)
                        .chain(leaving)
                        .collect::<Vec<_>>(),
                )
            }
            _ => None,
        })
        .flatten()
        .filter(|member| *member != me.public().sig_pk)
        .collect()
}

pub async fn what_the_room_says(
    relay: &RelayClient,
    me: &Identity,
    invite: &JoinInvite,
) -> Result<RoomSays, NodeError> {
    let messages = RoomMail::read(relay, me, invite.room, None)
        .await?
        .messages(me, &invite.change);
    let mut named = named_by_the_proposer(me, invite, &messages);
    named.push(invite.proposer);
    let senders_of = |wanted: fn(&ChangeMessage) -> bool| {
        let mut said: Vec<[u8; 32]> = messages
            .iter()
            .filter(|(_, message)| wanted(message))
            .map(|(sender, _)| sender.sig_pk)
            .filter(|sender| named.contains(sender))
            .collect();
        said.sort();
        said.dedup();
        said.sort_by_key(|sender| *sender != invite.proposer);
        said
    };
    let over = senders_of(|message| matches!(message, ChangeMessage::Over));
    let done = senders_of(|message| matches!(message, ChangeMessage::Done));
    let enough = usize::from(invite.threshold.min(invite.members.saturating_sub(1)));
    Ok(RoomSays {
        is_done: done.len() >= enough,
        over,
        done,
    })
}

pub async fn join_ready<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    invite: &JoinInvite,
    material: &VaultMaterial,
    dir: &Path,
    backed_up_at: u64,
    rng: &mut R,
) -> Result<(), NodeError> {
    let descriptor = &material.descriptor;
    let verification = |error: &dyn core::fmt::Display| NodeError::Verification(error.to_string());
    let vault = descriptor.vault().map_err(|error| verification(&error))?;
    let vault_hash = descriptor.hash().map_err(|error| verification(&error))?;
    let signature = sign_ready(
        &member_seed(me),
        &vault,
        &vault_hash,
        &log_key_hash(&material.log_key()),
    )
    .map_err(|error| verification(&error))?;
    let next_relay = relay.at(&material.relay.url);
    Box::pin(attest_backup(&next_relay, me, material, backed_up_at, rng)).await?;
    if dir.join(READY_SENT).exists() {
        return Ok(());
    }
    let message = ChangeMessage::Ready {
        signature: signature.signature,
    };
    let plain = version::encode(Format::ChangeMessage, &message)?;
    send_fresh(relay, me, &mut SeqCounter::default(), |seq| {
        Envelope::public(me, invite.room, seq, Kind::Change, &plain)
            .map_err(|error| NodeError::Protocol(format!("{error:?}")))
    })
    .await?;
    mark(dir, READY_SENT)
}
