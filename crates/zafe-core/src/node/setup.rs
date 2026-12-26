use zafe_bonsai::keys::KeyError;

use zafe_proto::relay::{LeaveNote, Signed};

use super::*;
use crate::{
    member_keys::member_seed,
    vault::{MemberInfo, VaultError},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SetupStage {
    Words,
    Keys,
    Signatures,
    LogKey,
}

#[derive(Clone, Debug)]
pub enum SetupProgress {
    Waiting {
        stage: SetupStage,
        missing: Vec<[u8; 32]>,
        wrong: Vec<[u8; 32]>,
    },
    Done(Box<VaultMaterial>),
}

#[derive(Clone, Serialize, Deserialize)]
pub enum SetupMessage {
    Keys(KeyRecord),
    Signed {
        policy_id: [u8; 32],
        commitment: [u8; 32],
        descriptor_hash: [u8; 32],
        signature: Vec<u8>,
    },
    LogKey {
        epoch: u32,
        key: [u8; 32],
        create_token: Option<String>,
    },
}

const MAY_EXIST: &str = "setup-may-exist";

pub fn vault_may_exist(state_dir: &Path) -> bool {
    !matches!(state_dir.join(MAY_EXIST).try_exists(), Ok(false))
}

fn note_may_exist(state_dir: &Path) -> Result<(), NodeError> {
    match vault_may_exist(state_dir) {
        true => Ok(()),
        false => crate::durable::create_new(&state_dir.join(MAY_EXIST), b"1")
            .map(drop)
            .map_err(|e| NodeError::Io(e.to_string())),
    }
}

pub fn setup_envelope<R: RngCore + CryptoRng>(
    me: &Identity,
    to: &IdentityPublic,
    pq_key: &PqPublic,
    invite: &Invite,
    seq: u64,
    message: &SetupMessage,
    rng: &mut R,
) -> Result<Envelope, NodeError> {
    let plain = version::encode(Format::SetupMessage, message)?;
    let sealed = pq_key.seal(
        &context(invite, &me.public().sig_pk, &to.sig_pk),
        &plain,
        &mut *rng,
    );
    Envelope::sealed(me, to, invite.label, seq, Kind::Setup, &sealed, rng).map_err(proto)
}

struct Desk<'a, R> {
    relay: &'a RelayClient,
    me: &'a Identity,
    pq: PqKeys,
    invite: &'a Invite,
    agreed: Agreed,
    rng: &'a mut R,
}

#[derive(Clone, PartialEq, Eq)]
struct Built {
    policy_id: [u8; 32],
    commitment: [u8; 32],
    descriptor_hash: [u8; 32],
}

#[derive(Default)]
struct Received {
    keys: BTreeMap<[u8; 32], KeyRecord>,
    other_keys: BTreeSet<[u8; 32]>,
    signed: BTreeMap<[u8; 32], Vec<(Built, Vec<u8>)>>,
    log_key: Option<(LogKey, Option<String>)>,
}

enum Log {
    OurVault,
    Empty,
    Other,
}

fn context(invite: &Invite, from: &[u8; 32], to: &[u8; 32]) -> Vec<u8> {
    [
        b"Zafe setup message v1".as_slice(),
        &invite.vault_id,
        from,
        to,
    ]
    .concat()
}

impl<R: RngCore + CryptoRng> Desk<'_, R> {
    fn my_pk(&self) -> [u8; 32] {
        self.me.public().sig_pk
    }

    async fn send_to_all(&mut self, message: &SetupMessage) -> Result<(), NodeError> {
        let plain = version::encode(Format::SetupMessage, message)?;
        let my_pk = self.my_pk();
        for (pk, member) in &self.agreed.members {
            if *pk == my_pk {
                continue;
            }
            let content = [pk.as_slice(), &plain].concat();
            let rng = &mut *self.rng;
            send_once(
                self.relay,
                self.me,
                self.invite.label,
                Kind::Setup,
                &content,
                |seq| {
                    setup_envelope(
                        self.me,
                        &member.identity,
                        &member.pq_key,
                        self.invite,
                        seq,
                        message,
                        &mut *rng,
                    )
                },
            )
            .await?;
        }
        Ok(())
    }

    async fn read(&self) -> Result<Received, NodeError> {
        let my_pk = self.my_pk();
        let identities = self
            .agreed
            .members
            .iter()
            .map(|(pk, member)| (*pk, member.identity))
            .collect();
        let mut out = Received::default();
        for (_, sender, env) in
            read_inbox(self.relay, self.me, self.invite.label, &identities, 0).await?
        {
            if env.header.kind != Kind::Setup {
                continue;
            }
            let from = sender.sig_pk;
            let Some(message) = env
                .open(self.me, &sender)
                .ok()
                .and_then(|sealed| {
                    self.pq
                        .open(&context(self.invite, &from, &my_pk), &sealed)
                        .ok()
                })
                .and_then(|plain| {
                    version::decode::<SetupMessage>(Format::SetupMessage, &plain).ok()
                })
            else {
                continue;
            };
            match message {
                SetupMessage::Keys(record) => {
                    if record.hash() == self.agreed.members[&from].key_record {
                        out.keys.insert(from, record);
                    } else {
                        out.other_keys.insert(from);
                    }
                }
                SetupMessage::Signed {
                    policy_id,
                    commitment,
                    descriptor_hash,
                    signature,
                } => {
                    let built = Built {
                        policy_id,
                        commitment,
                        descriptor_hash,
                    };
                    out.signed.entry(from).or_default().push((built, signature));
                }
                SetupMessage::LogKey {
                    epoch,
                    key,
                    create_token,
                } if from == self.invite.creator => {
                    out.log_key
                        .get_or_insert((LogKey::from_bytes(epoch, key), create_token));
                }
                SetupMessage::LogKey { .. } => {}
            }
        }
        Ok(out)
    }

    fn missing<T>(&self, have: &BTreeMap<[u8; 32], T>) -> Vec<[u8; 32]> {
        self.agreed
            .members
            .keys()
            .filter(|pk| !have.contains_key(*pk))
            .copied()
            .collect()
    }

    async fn finished(
        &self,
        log_key: &LogKey,
        descriptor: &VaultDescriptor,
    ) -> Result<Log, NodeError> {
        let ids = self.invite.ids();
        match Box::pin(load_log(self.relay, self.me, ids, log_key)).await {
            Ok((_, state)) if state.descriptor == *descriptor => Ok(Log::OurVault),
            Err(NodeError::Invalid(VaultError::NotCreatedFirst)) => Ok(Log::Empty),
            Ok(_) | Err(NodeError::Invalid(_)) => Ok(Log::Other),
            Err(e) => Err(e),
        }
    }

    fn descriptor(
        &self,
        keys: &BTreeMap<[u8; 32], KeyRecord>,
    ) -> Result<VaultDescriptor, NodeError> {
        let members = self
            .agreed
            .members
            .iter()
            .map(|(pk, member)| MemberInfo {
                identity: member.identity,
                name: crate::vault::unnamed(pk),
                keys: keys[pk].clone(),
                pq_key: member.pq_key.to_bytes(),
            })
            .collect();
        let descriptor = VaultDescriptor::new(
            self.invite.vault_id,
            &self.invite.name,
            self.invite.threshold,
            &self.invite.terms,
            members,
        )
        .map_err(vault_err)?;
        descriptor
            .vault()
            .map_err(vault_err)?
            .own_key(&member_seed(self.me))
            .map_err(|e| NodeError::Verification(e.to_string()))?;
        Ok(descriptor)
    }
}

fn setup_log_key<R: RngCore + CryptoRng>(
    state_dir: &Path,
    key: &FileKey,
    rng: &mut R,
) -> Result<LogKey, NodeError> {
    let path = state_dir.join(state_dir::SETUP_LOG_KEY);
    let fresh = LogKey::generate(0, rng);
    let sealed = key.seal(
        state_dir::SETUP_LOG_KEY,
        &version::encode(Format::SetupLogKey, fresh.as_bytes())?,
    );
    if !path.exists() {
        crate::durable::create_new(&path, &sealed).map_err(|e| NodeError::Io(e.to_string()))?;
    }
    let saved = fs::read(&path).map_err(|e| NodeError::Io(e.to_string()))?;
    let plain = key
        .open(state_dir::SETUP_LOG_KEY, &saved)
        .ok_or_else(|| NodeError::Io("this device's setup log key can't be read".into()))?;
    Ok(LogKey::from_bytes(
        0,
        version::decode(Format::SetupLogKey, &plain)?,
    ))
}

pub async fn setup_step<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    invite: &Invite,
    state_dir: &Path,
    key: &FileKey,
    confirmed_words: &str,
    rng: &mut R,
) -> Result<SetupProgress, NodeError> {
    let waiting = |stage, missing, wrong| {
        Ok(SetupProgress::Waiting {
            stage,
            missing,
            wrong,
        })
    };
    let members = relay.members(me, invite.label).await?;
    if !members.sealed || members.members.len() != usize::from(invite.members) {
        return Err(NodeError::NotReady("members are still joining".into()));
    }
    let safety = safety_check(relay, me, invite, &members.members, state_dir, key).await?;
    let Some(agreed) = safety.agreed else {
        return waiting(SetupStage::Words, safety.waiting_for, Vec::new());
    };
    if crate::sas::normalize(confirmed_words) != agreed.words {
        return Err(NodeError::WordsDiffer);
    }
    let mut desk = Desk {
        relay,
        me,
        pq: PqKeys::derive(me.seeds()),
        invite,
        agreed,
        rng,
    };
    let my_pk = desk.my_pk();
    let network = ZafeNetwork::from_name(&invite.terms.network)
        .ok_or_else(|| NodeError::BadTerms("unknown network".into()))?
        .network_type();
    let mine = KeyRecord::of(me, network, FIRST_SET)
        .map_err(|e: KeyError| NodeError::Verification(e.to_string()))?;
    desk.send_to_all(&SetupMessage::Keys(mine.clone())).await?;
    let mut received = desk.read().await?;
    received.keys.insert(my_pk, mine);
    let missing = desk.missing(&received.keys);
    let wrong: Vec<_> = missing
        .iter()
        .filter(|pk| received.other_keys.contains(*pk))
        .copied()
        .collect();
    if let (Some(pk), false) = (wrong.first(), vault_may_exist(state_dir)) {
        return Err(NodeError::Verification(format!(
            "{} sent other keys than the safety words cover: stop, and start a new setup",
            hex::encode(&pk[..4])
        )));
    }
    if !missing.is_empty() {
        return waiting(SetupStage::Keys, missing, wrong);
    }

    let descriptor = desk.descriptor(&received.keys)?;
    let message = descriptor.signing_message().map_err(vault_err)?;
    let ours = Built {
        policy_id: descriptor.policy_id,
        commitment: descriptor.commitment,
        descriptor_hash: descriptor.hash().map_err(vault_err)?,
    };
    let signature = me.sign(&message).to_vec();
    let is_creator = my_pk == invite.creator;
    if !is_creator {
        note_may_exist(state_dir)?;
    }
    desk.send_to_all(&SetupMessage::Signed {
        policy_id: ours.policy_id,
        commitment: ours.commitment,
        descriptor_hash: ours.descriptor_hash,
        signature: signature.clone(),
    })
    .await?;
    let mut signatures = BTreeMap::from([(my_pk, signature)]);
    for (pk, sent) in &received.signed {
        let identity = &desk.agreed.members[pk].identity;
        let good = sent.iter().find(|(theirs, signature)| {
            *theirs == ours && identity.verify(&message, signature).is_ok()
        });
        if let Some((_, signature)) = good {
            signatures.insert(*pk, signature.clone());
        }
    }
    let missing = desk.missing(&signatures);
    let wrong: Vec<_> = missing
        .iter()
        .filter(|pk| received.signed.contains_key(*pk))
        .copied()
        .collect();

    let (log_key, create_token) = if is_creator {
        if !missing.is_empty() {
            return waiting(SetupStage::Signatures, missing, wrong);
        }
        let log_key = setup_log_key(state_dir, key, &mut *desk.rng)?;
        let created = VaultEvent::Created {
            descriptor: descriptor.clone(),
            signatures: signatures.into_iter().collect(),
        };
        let entry = LogEntry::create(
            me,
            &log_key,
            invite.vault_id,
            0,
            zafe_proto::log::GENESIS_PREV_HASH,
            &created.to_bytes().map_err(vault_err)?,
            &mut *desk.rng,
        )
        .map_err(proto)?;
        note_may_exist(state_dir)?;
        append_entry(relay, me, invite.ids(), &entry).await?;
        let (_, state) = Box::pin(load_log(relay, me, invite.ids(), &log_key)).await?;
        if state.descriptor != descriptor {
            return Err(NodeError::Verification(
                "the vault log starts with another vault: stop, and start a new setup".into(),
            ));
        }
        let create_token = relay.create_token().map(str::to_owned);
        desk.send_to_all(&SetupMessage::LogKey {
            epoch: log_key.epoch,
            key: *log_key.as_bytes(),
            create_token: create_token.clone(),
        })
        .await?;
        (log_key, create_token)
    } else {
        let Some((log_key, create_token)) = received.log_key else {
            return match missing.is_empty() {
                true => waiting(SetupStage::LogKey, vec![invite.creator], wrong),
                false => waiting(SetupStage::Signatures, missing, wrong),
            };
        };
        let creator = vec![invite.creator];
        match desk.finished(&log_key, &descriptor).await? {
            Log::OurVault => {}
            Log::Empty => return waiting(SetupStage::LogKey, creator, wrong),
            Log::Other => return waiting(SetupStage::LogKey, creator.clone(), creator),
        }
        (log_key, create_token)
    };
    let policy = descriptor.vault().map_err(vault_err)?.policy_bytes();
    Ok(SetupProgress::Done(Box::new(VaultMaterial {
        descriptor,
        log_key_epoch: log_key.epoch,
        log_key: *log_key.as_bytes(),
        relay: VaultRelay {
            url: invite.relay_url.clone(),
            label: invite.label,
            create_token,
        },
        policies: vec![policy],
        next: None,
        before: None,
    })))
}

pub async fn wait_for_setup<R: RngCore + CryptoRng>(
    relay: &RelayClient,
    me: &Identity,
    invite: &Invite,
    state_dir: &Path,
    key: &FileKey,
    confirmed_words: &str,
    timeout: Duration,
    rng: &mut R,
) -> Result<VaultMaterial, NodeError> {
    let deadline = Instant::now() + timeout;
    loop {
        let progress = Box::pin(setup_step(
            relay,
            me,
            invite,
            state_dir,
            key,
            confirmed_words,
            &mut *rng,
        ))
        .await?;
        if let SetupProgress::Done(material) = progress {
            return Ok(*material);
        }
        if Instant::now() > deadline {
            return Err(NodeError::Timeout("the other members to finish the setup"));
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

pub async fn signers_without_vault(
    relay: &RelayClient,
    me: &Identity,
    material: &VaultMaterial,
) -> Result<Vec<[u8; 32]>, NodeError> {
    let (log, state) = Box::pin(load_state(relay, me, material)).await?;
    if state.descriptor.set != FIRST_SET {
        return Ok(Vec::new());
    }
    let mut here: BTreeSet<[u8; 32]> = log
        .entries()
        .iter()
        .map(|entry| entry.header.author)
        .collect();
    here.insert(me.public().sig_pk);
    let is_everyone = |here: &BTreeSet<[u8; 32]>| {
        let members = &state.descriptor.members;
        members.iter().all(|m| here.contains(&m.identity.sig_pk))
    };
    if !is_everyone(&here) {
        let ids = material.ids();
        for note in relay.notes(me, ids.label).await? {
            let Ok(note) = Signed::<LeaveNote>::from_bytes(&note) else {
                continue;
            };
            let told = &note.payload;
            let anchor = LogAnchor {
                vault_id: told.vault_id,
                len: told.len,
                head: told.head,
            };
            let is_ours = told.len > 0 && told.mailbox == ids.label && told.vault_id == ids.vault;
            if is_ours && note.verify().is_ok() && anchor.check(&log).is_ok() {
                here.insert(note.signer.sig_pk);
            }
        }
    }
    Ok(state
        .descriptor
        .members
        .iter()
        .map(|member| member.identity.sig_pk)
        .filter(|member| !here.contains(member))
        .collect())
}
