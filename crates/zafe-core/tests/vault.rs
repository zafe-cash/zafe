use rand::{rngs::StdRng, SeedableRng};
use zafe_core::vault::{MemberInfo, VaultDescriptor, VaultError, VaultEvent, VaultState};
use zafe_proto::{
    version::{self, Format, UnsupportedVersion},
    Chain, Identity, LogEntry, LogKey,
};

const MAILBOX: [u8; 16] = [4; 16];

struct Log {
    rng: StdRng,
    ids: Vec<Identity>,
    key: LogKey,
    chain: Chain,
}

impl Log {
    fn new() -> Self {
        let mut rng = StdRng::seed_from_u64(33);
        Self {
            ids: (0..4).map(|_| Identity::generate(&mut rng)).collect(),
            key: LogKey::generate(0, &mut rng),
            chain: Chain::new(MAILBOX),
            rng,
        }
    }

    fn descriptor(&self) -> VaultDescriptor {
        VaultDescriptor {
            vault_id: MAILBOX,
            version: version::DESCRIPTOR,
            name: "Grants".into(),
            network: "regtest".into(),
            threshold: 2,
            members: self.ids[..3]
                .iter()
                .enumerate()
                .map(|(i, id)| MemberInfo {
                    identity: *id.public(),
                    name: format!("m{i}"),
                })
                .collect(),
            birthday_height: 2,
            proposal_expiry_blocks: 8064,
            epoch: 0,
        }
    }

    fn created(&self, signers: &[usize]) -> VaultEvent {
        let descriptor = self.descriptor();
        let message = descriptor.signing_message().unwrap();
        VaultEvent::Created {
            descriptor,
            signatures: signers
                .iter()
                .map(|i| {
                    (
                        self.ids[*i].public().sig_pk,
                        self.ids[*i].sign(&message).to_vec(),
                    )
                })
                .collect(),
        }
    }

    fn push(&mut self, author: usize, event: &VaultEvent) {
        self.push_raw(author, &event.to_bytes().unwrap());
    }

    fn push_raw(&mut self, author: usize, bytes: &[u8]) {
        let entry = LogEntry::create(
            &self.ids[author],
            &self.key,
            MAILBOX,
            self.chain.len(),
            self.chain.head(),
            bytes,
            &mut self.rng,
        )
        .unwrap();
        let everyone: Vec<_> = self.ids.iter().map(|i| *i.public()).collect();
        self.chain.append(entry, &everyone).unwrap();
    }

    fn replay(&self) -> Result<VaultState, VaultError> {
        VaultState::replay(self.chain.entries(), &self.key)
    }
}

fn name(name: &str) -> VaultEvent {
    VaultEvent::Name { name: name.into() }
}

#[test]
fn creation_needs_every_member_signature() {
    let mut log = Log::new();
    log.push(0, &log.created(&[0, 1]));
    assert_eq!(
        log.replay().unwrap_err(),
        VaultError::MissingDescriptorSignature
    );
}

#[test]
fn log_must_start_with_creation() {
    let mut log = Log::new();
    log.push(0, &name("Alice"));
    assert_eq!(log.replay().unwrap_err(), VaultError::NotCreatedFirst);
}

#[test]
fn a_second_creation_and_a_stranger_are_ignored_not_fatal() {
    let mut log = Log::new();
    log.push(0, &log.created(&[0, 1, 2]));
    log.push(1, &log.created(&[0, 1, 2]));
    log.push(3, &name("Mallory"));
    log.push(1, &name("Bob"));
    let state = log.replay().expect("log stays readable");
    assert_eq!(
        state.ignored,
        vec![
            (1, VaultError::DuplicateCreated),
            (2, VaultError::NotAMember(2))
        ]
    );
    assert_eq!(state.names.len(), 1);
    assert_eq!(state.applied, 4);
}

#[test]
fn events_of_other_versions_are_ignored_after_creation() {
    let tagged = |event: &VaultEvent, version: u16| {
        let mut bytes = event.to_bytes().unwrap();
        assert_eq!(&bytes[..2], &version::VAULT_EVENT.to_le_bytes());
        bytes[..2].copy_from_slice(&version.to_le_bytes());
        bytes
    };
    let unsupported = |found| {
        VaultError::UnsupportedVersion(UnsupportedVersion {
            format: Format::VaultEvent,
            found,
            supported: version::VAULT_EVENT,
        })
    };
    let (older, newer) = (version::VAULT_EVENT - 1, version::VAULT_EVENT + 1);

    let mut log = Log::new();
    log.push(0, &log.created(&[0, 1, 2]));
    log.push_raw(1, &tagged(&name("Bob"), older));
    log.push_raw(1, &tagged(&name("Bob"), newer));
    log.push(2, &name("Carol"));
    let state = log.replay().expect("log stays readable");
    assert_eq!(
        state.ignored,
        vec![(1, unsupported(older)), (2, unsupported(newer))]
    );
    assert_eq!(state.newer_version_entries(), 1);
    assert_eq!(state.names.len(), 1);

    for found in [older, newer] {
        let mut log = Log::new();
        let created = log.created(&[0, 1, 2]);
        log.push_raw(0, &tagged(&created, found));
        assert_eq!(log.replay().unwrap_err(), unsupported(found));
    }
}

#[test]
fn members_share_their_names() {
    let mut log = Log::new();
    log.push(0, &log.created(&[0, 1, 2]));
    log.push(0, &name("Alice"));
    log.push(1, &name("Bob"));
    log.push(0, &name("Alice K."));
    log.push(1, &name(""));
    log.push(2, &name(" padded "));
    log.push(2, &name(&"x".repeat(33)));
    log.push(2, &name("tab\there"));
    log.push(3, &name("Mallory"));
    let state = log.replay().unwrap();
    let pk: Vec<_> = log.ids.iter().map(|i| i.public().sig_pk).collect();
    assert_eq!(state.names.len(), 1);
    assert_eq!(state.names[&pk[0]], "Alice K.");
    assert_eq!(
        state.ignored,
        vec![
            (5, VaultError::BadName(5)),
            (6, VaultError::BadName(6)),
            (7, VaultError::BadName(7)),
            (8, VaultError::NotAMember(8)),
        ]
    );
    log.push(2, &name(&"桜".repeat(32)));
    assert_eq!(log.replay().unwrap().names[&pk[2]], "桜".repeat(32));
}

#[test]
fn members_attest_backups() {
    let mut log = Log::new();
    log.push(0, &log.created(&[0, 1, 2]));
    let attest = |epoch, at| VaultEvent::BackupVerified { epoch, at };
    log.push(0, &attest(0, 100));
    log.push(1, &attest(0, 200));
    log.push(0, &attest(0, 300));
    log.push(2, &attest(1, 400));
    log.push(3, &attest(0, 500));
    let state = log.replay().unwrap();
    let pk: Vec<_> = log.ids.iter().map(|i| i.public().sig_pk).collect();
    assert_eq!(state.backups.len(), 2);
    assert_eq!(state.backups[&pk[0]].at, 300);
    assert_eq!(state.backups[&pk[1]].at, 200);
    assert_eq!(
        state.ignored,
        vec![
            (4, VaultError::BadBackup(4)),
            (5, VaultError::NotAMember(5))
        ]
    );
}

#[test]
fn unknown_descriptor_version_is_fatal() {
    let mut log = Log::new();
    let mut d = log.descriptor();
    d.version = version::DESCRIPTOR + 1;
    let msg = d.signing_message().unwrap();
    let signatures = (0..3)
        .map(|i| (log.ids[i].public().sig_pk, log.ids[i].sign(&msg).to_vec()))
        .collect();
    log.push(
        0,
        &VaultEvent::Created {
            descriptor: d,
            signatures,
        },
    );
    assert!(matches!(
        log.replay().unwrap_err(),
        VaultError::UnsupportedVersion(v) if v.format == Format::Descriptor && v.is_newer()
    ));
}

#[test]
fn descriptor_version_is_signed() {
    let log = Log::new();
    let mut d = log.descriptor();
    let signed = d.signing_message().unwrap();
    d.version += 1;
    assert_ne!(d.signing_message().unwrap(), signed);
}

fn move_target(log: &Log, base: u64, move_id: u8) -> zafe_core::moves::MoveTarget {
    zafe_core::moves::MoveTarget {
        vault_id: MAILBOX,
        move_id: [move_id; 16],
        relay: "https://relay.dao.org".into(),
        label: [7; 16],
        base_index: base,
        base_hash: log.chain.entries()[base as usize].hash().unwrap(),
        expiry: 2_000_000_000,
    }
}

fn moved(log: &Log, target: &zafe_core::moves::MoveTarget, signers: &[usize]) -> VaultEvent {
    VaultEvent::VaultMoved {
        target: target.clone(),
        arrivals: signers
            .iter()
            .map(|i| (log.ids[*i].public().sig_pk, target.sign(&log.ids[*i])))
            .collect(),
        at: target.expiry - 100,
    }
}

#[test]
fn a_switch_needs_m_current_members_arrivals() {
    let mut log = Log::new();
    log.push(0, &log.created(&[0, 1, 2]));
    log.push(1, &name("Bob"));
    let target = move_target(&log, 1, 1);
    log.push(0, &moved(&log, &target, &[0]));
    log.push(0, &moved(&log, &target, &[0, 3]));
    log.push(0, &moved(&log, &target, &[0, 0]));
    let other = move_target(&log, 1, 2);
    let mut forged = moved(&log, &target, &[0, 1]);
    if let VaultEvent::VaultMoved { arrivals, .. } = &mut forged {
        arrivals[1].1 = other.sign(&log.ids[1]);
    }
    log.push(0, &forged);
    let mut elsewhere = move_target(&log, 1, 3);
    elsewhere.base_hash = [0; 32];
    log.push(0, &moved(&log, &elsewhere, &[0, 1]));
    let state = log.replay().unwrap();
    assert_eq!(state.moved(), None);
    assert!(state
        .ignored
        .iter()
        .all(|(i, e)| *e == VaultError::BadMove(*i)));
    assert_eq!(
        state.ignored.iter().map(|(i, _)| *i).collect::<Vec<_>>(),
        vec![2, 3, 4, 5, 6]
    );
    log.push(0, &name("Alice"));

    log.push(1, &moved(&log, &target, &[0, 1]));
    let state = log.replay().unwrap();
    let m = state.moved().expect("switched");
    assert_eq!((m.index, &m.target), (8, &target));
    assert_eq!(state.switch_threshold(), 2);
    log.push(1, &moved(&log, &target, &[0, 1]));
    let older = move_target(&log, 1, 4);
    log.push(1, &moved(&log, &older, &[0, 1]));
    let newer = move_target(&log, 8, 5);
    log.push(2, &moved(&log, &newer, &[1, 2]));
    let state = log.replay().unwrap();
    assert_eq!(state.moves.len(), 2);
    assert_eq!(state.moved().unwrap().target, newer);
    assert_eq!(
        state.ignored.iter().map(|(i, _)| *i).collect::<Vec<_>>(),
        vec![2, 3, 4, 5, 6, 9, 10]
    );
}
