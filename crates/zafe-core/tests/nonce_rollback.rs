use std::{
    collections::{BTreeMap, BTreeSet},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    },
};

use orchard::keys::Scope;
use rand::{rngs::StdRng, SeedableRng};
use reddsa::frost::redpallas::{round1::SigningCommitments, round2::SignatureShare, Identifier};
use zafe_core::{
    anchor::{ManualSleepClock, MemoryCounter, MemorySecret},
    anchored_store::{AnchoredNonces, AnchoredPool, AnchoredStore},
    log_cache::LogCache,
    node::{
        append_event, approval_unlogged, approve, can_approve_again, encode_request, follow_relay,
        load_state, read_inbox, refresh_dead_rounds, reject, request_hash, request_signatures,
        respond, sign_own_shares, top_up_pool, Approved, ChainView, NodeError, SeqCounter,
        SilentSigners, VaultMaterial,
    },
    nonce_store::{FileNonceStore, FilePoolStore, NonceKey},
    relay_client::RelayClient,
    session::{
        aggregate_request, pczt_hash, MemoryNonceStore, MemoryPoolStore, NonceStore, PoolStore,
        ProposalId, SessionError, SigningRequest,
    },
    session_store::SessionStore,
    signing::signing_package,
    tx,
    vault::{VaultEvent, VaultState},
};
use zafe_proto::{Envelope, Identity, Kind};
use zcash_protocol::memo::MemoBytes;

pub mod common;
use common::{
    build_pczt, nu6_3_network, receive_ironwood_note,
    relay_vault::{start_relay_with, vault, vault_on},
    witness, Out, TARGET_HEIGHT,
};

const ROUNDS_ENFORCED: bool = true;

const SEALER_PINNED: bool = true;

const TIP: u32 = TARGET_HEIGHT - 1;

const COSIGNER: usize = 0;

const VICTIM: usize = 1;

const OTHER: usize = 2;

static APPROVALS: AtomicU64 = AtomicU64::new(0);

fn view() -> ChainView {
    ChainView {
        tip: TIP,
        spends: Vec::new(),
        dropped: Vec::new(),
        settled: true,
    }
}

fn note(m: &VaultMaterial, i: u32) -> orchard::Note {
    let fvk = m.vault_keys().unwrap().fvk().clone();
    receive_ironwood_note(&fvk, fvk.address_at(i, Scope::External), 1_000_000)
}

async fn propose(
    relay: &RelayClient,
    author: &Identity,
    m: &VaultMaterial,
    id: u8,
    note: orchard::Note,
) -> [u8; 16] {
    let fvk = m.vault_keys().unwrap().fvk().clone();
    let (anchor, path) = witness(&note);
    let pczt = build_pczt(
        &fvk,
        note,
        path,
        anchor,
        vec![Out {
            ovk: Some(fvk.to_ovk(Scope::Internal)),
            recipient: fvk.address_at(0u32, Scope::Internal),
            value: 990_000,
            memo: MemoBytes::empty(),
        }],
    );
    let event = VaultEvent::Proposal {
        id: [id; 16],
        payments: vec![],
        pczt_hash: pczt_hash(&pczt).unwrap(),
        pczt: pczt.serialize().unwrap(),
        tip_height: TIP,
        created_at: 0,
        signing_spends: 1,
        auto_send: false,
    };
    let (mut chain, mut state) = load_state(relay, author, m).await.unwrap();
    let mut rng = StdRng::seed_from_u64(u64::from(id));
    append_event(relay, author, m, &mut chain, &mut state, &event, &mut rng)
        .await
        .unwrap();
    [id; 16]
}

async fn approve_as(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    proposal: [u8; 16],
    store: &mut impl NonceStore,
    pool: &mut impl PoolStore,
) -> Result<Approved, NodeError> {
    approve(
        relay,
        &ids[member],
        &ms[member],
        &nu6_3_network(),
        &view(),
        proposal,
        store,
        pool,
        &mut StdRng::seed_from_u64(
            1000 * member as u64 + APPROVALS.fetch_add(1, Ordering::Relaxed),
        ),
    )
    .await
}

async fn approve_with(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    proposal: [u8; 16],
    store: &mut impl NonceStore,
) -> Result<Approved, NodeError> {
    approve_as(
        relay,
        ids,
        ms,
        member,
        proposal,
        store,
        &mut MemoryPoolStore::default(),
    )
    .await
}

fn frost_id(m: &VaultMaterial) -> Identifier {
    *m.key_package().unwrap().identifier()
}

async fn journal_own_entries(disk: &Disk, relay: &RelayClient, me: &Identity, m: &VaultMaterial) {
    let journal = disk.dir.path().join("log").join(format!(
        "{}.{}",
        hex::encode(m.descriptor.vault_id),
        zafe_core::state_dir::SEAT_JOURNAL_EXT
    ));
    let (chain, _) = load_state(relay, me, m).await.unwrap();
    for entry in chain.entries() {
        if entry.header.author == me.public().sig_pk {
            std::fs::write(journal.join(hex::encode(entry.hash().unwrap())), b"").unwrap();
        }
    }
}

async fn logged(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    proposal: [u8; 16],
) -> (Identifier, Vec<u8>) {
    let (_, state) = load_state(relay, &ids[member], &ms[member]).await.unwrap();
    let latest = state.proposals[&proposal].approvals[&ids[member].public().sig_pk][0].clone();
    (frost_id(&ms[member]), latest)
}

fn request_for(
    state: &VaultState,
    proposal: [u8; 16],
    commitments: &[(Identifier, Vec<u8>)],
) -> SigningRequest {
    let p = &state.proposals[&proposal];
    let pczt = pczt::Pczt::parse(&p.pczt).unwrap();
    let sighash = tx::shielded_sighash(&pczt).unwrap();
    let map: BTreeMap<_, _> = commitments
        .iter()
        .map(|(id, c)| (*id, SigningCommitments::deserialize(c).unwrap()))
        .collect();
    SigningRequest {
        proposal,
        pczt_hash: p.pczt_hash,
        signers: map.keys().copied().collect(),
        packages: vec![signing_package(map, &sighash)],
    }
}

async fn request(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    proposal: [u8; 16],
    commitments: &[(Identifier, Vec<u8>)],
) -> SigningRequest {
    let (_, state) = load_state(relay, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    request_for(&state, proposal, commitments)
}

async fn sign_as(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    request: &SigningRequest,
    store: &mut impl NonceStore,
) -> Result<Vec<Vec<u8>>, NodeError> {
    sign_own_shares(
        relay,
        &ids[member],
        &ms[member],
        &nu6_3_network(),
        TIP,
        request,
        store,
    )
    .await
    .map(|shares| shares.expect("the member is a signer"))
}

async fn send_request(
    relay: &RelayClient,
    leader: &Identity,
    to: &Identity,
    m: &VaultMaterial,
    request: &SigningRequest,
) {
    let env = Envelope::sealed(
        leader,
        to.public(),
        m.label(),
        SeqCounter::default().next_seq(),
        Kind::SigningRequest,
        &encode_request(request).unwrap(),
        &mut StdRng::seed_from_u64(5),
    )
    .unwrap();
    relay.send(leader, &env).await.unwrap();
}

async fn answered(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    store: &mut impl NonceStore,
) -> bool {
    !respond(
        relay,
        &ids[VICTIM],
        &ms[VICTIM],
        &nu6_3_network(),
        TIP,
        store,
        &mut StdRng::seed_from_u64(3),
    )
    .await
    .unwrap()
    .answered
    .is_empty()
}

struct Disk {
    dir: tempfile::TempDir,
    key: [u8; 32],
}

impl Disk {
    fn new(m: &VaultMaterial) -> Self {
        Self {
            dir: tempfile::tempdir().unwrap(),
            key: *blake3::hash(&m.descriptor.vault_id).as_bytes(),
        }
    }

    fn nonce_key(&self) -> NonceKey {
        NonceKey::derive(&self.key, b"victim")
    }

    fn nonces(&self) -> FileNonceStore {
        FileNonceStore::new(self.dir.path().join("nonces"), self.nonce_key())
    }

    fn client(&self, relay: &RelayClient) -> RelayClient {
        relay
            .clone()
            .with_log_cache(Some(LogCache::in_dir(self.dir.path().join("log"))))
    }

    fn pool(&self) -> FilePoolStore {
        FilePoolStore::new(self.dir.path().join("pool"), self.nonce_key())
    }

    fn image(&self) -> Self {
        let copy = Self {
            dir: tempfile::tempdir().unwrap(),
            key: self.key,
        };
        copy_tree(self.dir.path(), copy.dir.path());
        copy
    }
}

fn copy_tree(from: &Path, to: &Path) {
    std::fs::create_dir_all(to).unwrap();
    for entry in std::fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let target = to.join(entry.file_name());
        if entry.file_type().unwrap().is_dir() {
            copy_tree(&entry.path(), &target);
        } else {
            std::fs::copy(entry.path(), target).unwrap();
        }
    }
}

struct AnchoredDisk {
    dir: tempfile::TempDir,
    key: [u8; 32],
    vault: [u8; 16],
    counter: MemoryCounter,
    secret: Arc<MemorySecret>,
}

impl AnchoredDisk {
    fn new(m: &VaultMaterial) -> Self {
        Self {
            dir: tempfile::tempdir().unwrap(),
            key: *blake3::hash(&m.descriptor.vault_id).as_bytes(),
            vault: m.descriptor.vault_id,
            counter: MemoryCounter::new(40, [4; 32]),
            secret: Arc::new(MemorySecret::new([6; 32])),
        }
    }

    fn stores(&self) -> (AnchoredNonces, AnchoredPool) {
        let key = || NonceKey::derive(&self.key, b"victim");
        AnchoredStore::new(
            self.dir.path(),
            Arc::new(self.counter.clone()),
            self.secret.clone(),
        )
        .scope(
            self.vault,
            &self.key,
            FileNonceStore::new(self.dir.path().join("nonces"), key()),
            FilePoolStore::new(self.dir.path().join("pool"), key()),
        )
    }

    fn nonces(&self) -> AnchoredNonces {
        self.stores().0
    }

    fn pool(&self) -> AnchoredPool {
        self.stores().1
    }

    fn client(&self, relay: &RelayClient) -> RelayClient {
        relay
            .clone()
            .with_log_cache(Some(LogCache::in_dir(self.dir.path().join("log"))))
    }

    fn image(&self) -> Self {
        let copy = Self {
            dir: tempfile::tempdir().unwrap(),
            key: self.key,
            vault: self.vault,
            counter: self.counter.clone(),
            secret: self.secret.clone(),
        };
        copy_tree(self.dir.path(), copy.dir.path());
        copy
    }
}

struct Server {
    dir: tempfile::TempDir,
    forks: usize,
}

impl Server {
    fn new() -> Self {
        Self {
            dir: tempfile::tempdir().unwrap(),
            forks: 0,
        }
    }

    fn db(&self) -> PathBuf {
        self.dir.path().join("relay.db")
    }

    fn relay(&self) -> zafe_relay::Relay {
        zafe_relay::Relay::open(&self.db()).unwrap()
    }

    async fn fork(&mut self) -> RelayClient {
        self.forks += 1;
        let copy = self.dir.path().join(format!("fork-{}.db", self.forks));
        rusqlite::Connection::open(self.db())
            .unwrap()
            .execute("VACUUM INTO ?1", [copy.to_str().unwrap()])
            .unwrap();
        start_relay_with(zafe_relay::Relay::open(&copy).unwrap()).await
    }
}

fn share_set(shares: &[Vec<u8>]) -> Vec<SignatureShare> {
    shares
        .iter()
        .map(|s| SignatureShare::deserialize(s).unwrap())
        .collect()
}

#[tokio::test]
async fn a_restored_copy_signs_the_canonical_package_to_the_same_share() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let mut cosigner = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, COSIGNER, p, &mut cosigner)
        .await
        .unwrap();
    let disk = Disk::new(&ms[VICTIM]);
    approve_with(&relay, &ids, &ms, VICTIM, p, &mut disk.nonces())
        .await
        .unwrap();
    let image = disk.image();

    let round = [
        logged(&relay, &ids, &ms, COSIGNER, p).await,
        logged(&relay, &ids, &ms, VICTIM, p).await,
    ];
    let canonical = request(&relay, &ids, &ms, p, &round).await;
    let original = sign_as(&relay, &ids, &ms, VICTIM, &canonical, &mut disk.nonces())
        .await
        .unwrap();
    let restored = sign_as(&relay, &ids, &ms, VICTIM, &canonical, &mut image.nonces())
        .await
        .unwrap();
    assert_eq!(
        original, restored,
        "one nonce pair and one package give one share, however often it is signed"
    );

    let theirs = sign_as(&relay, &ids, &ms, COSIGNER, &canonical, &mut cosigner)
        .await
        .unwrap();
    let (_, state) = load_state(&relay, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let pczt = pczt::Pczt::parse(&state.proposals[&p].pczt).unwrap();
    let spends = tx::spends_to_sign(&pczt, ms[VICTIM].vault_keys().unwrap().fvk()).unwrap();
    let shares = BTreeMap::from([
        (frost_id(&ms[COSIGNER]), share_set(&theirs)),
        (frost_id(&ms[VICTIM]), share_set(&original)),
    ]);
    let signatures = aggregate_request(
        &canonical,
        &spends,
        &shares,
        &ms[VICTIM].public_key_package().unwrap(),
    )
    .unwrap();
    tx::apply_signatures(pczt, &signatures).expect("the canonical round still signs");
}

#[tokio::test]
async fn a_cosigner_revote_gives_each_restored_copy_another_package() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    approve_with(
        &relay,
        &ids,
        &ms,
        COSIGNER,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    let disk = Disk::new(&ms[VICTIM]);
    approve_with(&relay, &ids, &ms, VICTIM, p, &mut disk.nonces())
        .await
        .unwrap();
    let images = [disk.image(), disk.image(), disk.image()];
    let victim = logged(&relay, &ids, &ms, VICTIM, p).await;

    let first = logged(&relay, &ids, &ms, COSIGNER, p).await;
    let canonical = request(&relay, &ids, &ms, p, &[first, victim.clone()]).await;
    let original = sign_as(&relay, &ids, &ms, VICTIM, &canonical, &mut disk.nonces())
        .await
        .unwrap();
    let mut packages = BTreeSet::from([request_hash(&canonical).unwrap()]);

    for (seed, image) in images[..2].iter().enumerate() {
        revote(&relay, &ids, &ms, COSIGNER, p, 700 + seed as u64).await;
        let revoted = logged(&relay, &ids, &ms, COSIGNER, p).await;
        assert!(
            !canonical
                .packages
                .iter()
                .any(|pkg| pkg.signing_commitment(&revoted.0)
                    == Some(SigningCommitments::deserialize(&revoted.1).unwrap())),
            "the re-vote logs new commitments"
        );
        let other = request(&relay, &ids, &ms, p, &[revoted, victim.clone()]).await;
        let signed = sign_as(&relay, &ids, &ms, VICTIM, &other, &mut image.nonces()).await;
        assert_eq!(
            signed.is_ok(),
            !ROUNDS_ENFORCED,
            "a restored copy signs the co-signer's newer commitments until rounds are enforced: \
             {signed:?}"
        );
        if signed.is_ok() {
            packages.insert(request_hash(&other).unwrap());
        }
    }
    assert_eq!(
        packages.len(),
        if ROUNDS_ENFORCED { 1 } else { 3 },
        "one nonce pair signs three packages today, one once rounds are enforced"
    );

    let again = sign_as(
        &relay,
        &ids,
        &ms,
        VICTIM,
        &canonical,
        &mut images[2].nonces(),
    )
    .await;
    assert_eq!(
        again.as_ref().is_ok_and(|s| *s == original),
        ROUNDS_ENFORCED,
        "today a re-vote makes the canonical package unsignable; with rounds a restored copy \
         signs it to the same share: {again:?}"
    );
}

#[tokio::test]
async fn a_leader_can_hand_a_restored_copy_another_signer_set() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let disk = Disk::new(&ms[VICTIM]);
    approve_with(&relay, &ids, &ms, VICTIM, p, &mut disk.nonces())
        .await
        .unwrap();
    let image = disk.image();
    for member in [COSIGNER, OTHER] {
        approve_with(
            &relay,
            &ids,
            &ms,
            member,
            p,
            &mut MemoryNonceStore::default(),
        )
        .await
        .unwrap();
    }
    let victim = logged(&relay, &ids, &ms, VICTIM, p).await;
    let canonical = request(
        &relay,
        &ids,
        &ms,
        p,
        &[victim.clone(), logged(&relay, &ids, &ms, COSIGNER, p).await],
    )
    .await;
    let swapped = request(
        &relay,
        &ids,
        &ms,
        p,
        &[victim, logged(&relay, &ids, &ms, OTHER, p).await],
    )
    .await;

    send_request(
        &relay,
        &ids[COSIGNER],
        &ids[VICTIM],
        &ms[COSIGNER],
        &canonical,
    )
    .await;
    assert!(
        answered(&relay, &ids, &ms, &mut disk.nonces()).await,
        "the first two approvals in the log are the round; the original copy answers it"
    );

    send_request(
        &relay,
        &ids[COSIGNER],
        &ids[VICTIM],
        &ms[COSIGNER],
        &swapped,
    )
    .await;
    let mut restored = image.nonces();
    let swapped_signed = answered(&relay, &ids, &ms, &mut restored).await;
    assert_eq!(
        swapped_signed, !ROUNDS_ENFORCED,
        "without a tap, a restored copy answers a request that swaps in the third approver \
         until rounds are enforced"
    );
    assert_eq!(
        restored.contains(&p, &canonical.pczt_hash),
        ROUNDS_ENFORCED,
        "a refused request leaves the nonces in place"
    );
    assert_ne!(
        request_hash(&canonical).unwrap(),
        request_hash(&swapped).unwrap()
    );
}

#[tokio::test]
async fn an_image_taken_before_the_round_closes_signs_once_per_forked_server() {
    let mut server = Server::new();
    let (relay, ids, ms, _) = vault_on(server.relay(), 2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let disk = Disk::new(&ms[VICTIM]);
    approve_with(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        p,
        &mut disk.nonces(),
    )
    .await
    .unwrap();
    let copies = [
        (relay.clone(), disk.image()),
        (server.fork().await, disk.image()),
        (server.fork().await, disk.image()),
    ];

    let mut packages = BTreeSet::new();
    for (shown, image) in &copies {
        approve_with(
            shown,
            &ids,
            &ms,
            COSIGNER,
            p,
            &mut MemoryNonceStore::default(),
        )
        .await
        .unwrap();
        let own = image.client(shown);
        let round = [
            logged(&own, &ids, &ms, VICTIM, p).await,
            logged(shown, &ids, &ms, COSIGNER, p).await,
        ];
        let canonical = request(&own, &ids, &ms, p, &round).await;
        sign_as(&own, &ids, &ms, VICTIM, &canonical, &mut image.nonces())
            .await
            .expect("each copy's log copy accepts its server, which shows a valid first round");
        packages.insert(request_hash(&canonical).unwrap());
    }
    assert_eq!(
        packages.len(),
        3,
        "residual: an early approver's image and a forking server give one package per fork"
    );
}

#[tokio::test]
async fn a_sealer_image_on_a_forked_server_signs_a_second_package() {
    let mut server = Server::new();
    let (relay, ids, ms, _) = vault_on(server.relay(), 2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    approve_with(
        &relay,
        &ids,
        &ms,
        COSIGNER,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    let fork = server.fork().await;
    let disk = Disk::new(&ms[VICTIM]);
    load_state(&disk.client(&relay), &ids[VICTIM], &ms[VICTIM])
        .await
        .unwrap();
    approve_with(&relay, &ids, &ms, VICTIM, p, &mut disk.nonces())
        .await
        .unwrap();
    journal_own_entries(&disk, &relay, &ids[VICTIM], &ms[VICTIM]).await;
    let image = disk.image();
    let round = [
        logged(&relay, &ids, &ms, COSIGNER, p).await,
        logged(&relay, &ids, &ms, VICTIM, p).await,
    ];
    let sealed = request(&disk.client(&relay), &ids, &ms, p, &round).await;
    sign_as(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        &sealed,
        &mut disk.nonces(),
    )
    .await
    .unwrap();
    let saved = disk.image();

    approve_with(&fork, &ids, &ms, OTHER, p, &mut MemoryNonceStore::default())
        .await
        .unwrap();
    let refused = load_state(&saved.client(&fork), &ids[VICTIM], &ms[VICTIM]).await;
    assert!(
        matches!(refused, Err(NodeError::RelayForked { .. })),
        "an image whose log copy holds the sealing approval refuses the fork: {:?}",
        refused.err()
    );

    let restored = image.client(&fork);
    let mut nonces = image.nonces();
    approve_with(&restored, &ids, &ms, VICTIM, p, &mut nonces)
        .await
        .expect("an image saved before its approval reached the log copy reposts it on the fork");
    approve_with(
        &fork,
        &ids,
        &ms,
        COSIGNER,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    let later = [
        logged(&restored, &ids, &ms, VICTIM, p).await,
        logged(&fork, &ids, &ms, COSIGNER, p).await,
    ];
    assert_eq!(later[0], round[1], "the same nonce pair, logged again");
    assert_ne!(later[1], round[0], "the co-signer logged new commitments");
    let second = request(&restored, &ids, &ms, p, &later).await;
    let signed = sign_as(&restored, &ids, &ms, VICTIM, &second, &mut nonces).await;
    assert_eq!(
        signed.is_ok(),
        !SEALER_PINNED,
        "a nonce created when its approval sealed the round signs only that round once pinned: \
         {signed:?}"
    );
}

#[tokio::test]
async fn a_pool_image_taken_before_the_payment_signs_once_per_forked_server() {
    let mut server = Server::new();
    let (relay, ids, ms, _) = vault_on(server.relay(), 2, 2, false).await;
    let disk = Disk::new(&ms[VICTIM]);
    let mut rng = StdRng::seed_from_u64(31);
    top_up_pool(
        &disk.client(&relay),
        &ids[VICTIM],
        &ms[VICTIM],
        &mut disk.pool(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    top_up_pool(
        &relay,
        &ids[COSIGNER],
        &ms[COSIGNER],
        &mut MemoryPoolStore::default(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    load_state(&disk.client(&relay), &ids[VICTIM], &ms[VICTIM])
        .await
        .unwrap();
    let copies = [
        (relay.clone(), disk.image()),
        (server.fork().await, disk.image()),
        (server.fork().await, disk.image()),
    ];

    let victim_pk = ids[VICTIM].public().sig_pk;
    let mut used = BTreeSet::new();
    let mut sighashes = BTreeSet::new();
    for (i, (shown, image)) in copies.iter().enumerate() {
        let id = 10 + i as u8;
        let p = propose(
            shown,
            &ids[COSIGNER],
            &ms[COSIGNER],
            id,
            note(&ms[0], u32::from(id)),
        )
        .await;
        let approved = approve_as(
            &image.client(shown),
            &ids,
            &ms,
            VICTIM,
            p,
            &mut MemoryNonceStore::default(),
            &mut image.pool(),
        )
        .await
        .unwrap();
        assert!(approved.signed, "one tap signs from the pool");
        let (_, state) = load_state(shown, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
        let prop = &state.proposals[&p];
        let pre = prop.preprocessed.as_ref().unwrap();
        let g = pre.groups_of(&victim_pk)[0];
        used.insert(pre.commitment(g, 0, &victim_pk).unwrap().to_vec());
        sighashes.insert(prop.expected_txid.unwrap());
    }
    assert_eq!(used.len(), 1, "every copy spent the same pool commitment");
    assert_eq!(
        sighashes.len(),
        3,
        "residual: a pool image and a forking server give one package per fork"
    );
}

fn silent_list(tag: &str) -> SilentSigners {
    let path =
        std::env::temp_dir().join(format!("zafe-rollback-{}-{tag}.silent", std::process::id()));
    let _ = std::fs::remove_file(&path);
    SilentSigners::at(path)
}

async fn send_as(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    proposal: [u8; 16],
    silent: &SilentSigners,
    store: &mut impl NonceStore,
) -> Result<SigningRequest, NodeError> {
    request_signatures(
        relay,
        &ids[member],
        &ms[member],
        &nu6_3_network(),
        &view(),
        proposal,
        &BTreeSet::new(),
        silent,
        store,
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(40 + member as u64),
    )
    .await
    .map(|sent| sent.request)
}

async fn log_len(relay: &RelayClient, ids: &[Identity], ms: &[VaultMaterial]) -> u64 {
    load_state(relay, &ids[0], &ms[0]).await.unwrap().1.applied
}

async fn requests_for(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
) -> usize {
    let (_, state) = load_state(relay, &ids[member], &ms[member]).await.unwrap();
    read_inbox(
        relay,
        &ids[member],
        ms[member].label(),
        &zafe_core::node::members_by_pk(&state),
        0,
    )
    .await
    .unwrap()
    .iter()
    .filter(|(_, _, env)| env.header.kind == Kind::SigningRequest)
    .count()
}

async fn aggregates(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    request: &SigningRequest,
    shares: &[(usize, Vec<Vec<u8>>)],
) {
    let (_, state) = load_state(relay, &ids[0], &ms[0]).await.unwrap();
    let pczt = pczt::Pczt::parse(&state.proposals[&request.proposal].pczt).unwrap();
    let spends = tx::spends_to_sign(&pczt, ms[0].vault_keys().unwrap().fvk()).unwrap();
    let shares = shares
        .iter()
        .map(|(member, s)| (frost_id(&ms[*member]), share_set(s)))
        .collect();
    let signatures = aggregate_request(
        request,
        &spends,
        &shares,
        &ms[0].public_key_package().unwrap(),
    )
    .unwrap();
    tx::apply_signatures(pczt, &signatures).expect("the round signs");
}

#[tokio::test]
async fn a_restored_2_of_2_member_and_a_background_check_still_sign() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let (other, restored) = (0, 1);
    let p = propose(&relay, &ids[other], &ms[other], 1, note(&ms[0], 0)).await;
    let mut kept = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, other, p, &mut kept)
        .await
        .unwrap();
    approve_with(
        &relay,
        &ids,
        &ms,
        restored,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();

    let mut fresh = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, restored, p, &mut fresh)
        .await
        .expect("the restored phone approves again: one tap, as today");
    let silent = silent_list("restored-2of2");
    let waiting = send_as(&relay, &ids, &ms, restored, p, &silent, &mut fresh).await;
    assert!(
        matches!(waiting, Err(NodeError::NotReady(_))),
        "round 2 waits for the other member: {waiting:?}"
    );

    let refreshed = refresh_dead_rounds(
        &relay,
        &ids[other],
        &ms[other],
        &nu6_3_network(),
        &view(),
        &mut kept,
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(7),
    )
    .await
    .unwrap();
    assert_eq!(
        refreshed,
        vec![p],
        "round 1 is dead: the other member approves again, no tap"
    );

    let request = send_as(&relay, &ids, &ms, restored, p, &silent, &mut fresh)
        .await
        .expect("two fresh approvals always seal a round");
    let theirs = sign_as(&relay, &ids, &ms, other, &request, &mut kept)
        .await
        .unwrap();
    let mine = sign_as(&relay, &ids, &ms, restored, &request, &mut fresh)
        .await
        .unwrap();
    aggregates(
        &relay,
        &ids,
        &ms,
        &request,
        &[(other, theirs), (restored, mine)],
    )
    .await;
}

#[tokio::test]
async fn a_sender_in_a_dead_round_steps_out_and_seals_the_next() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let (sender, restored) = (0, 1);
    let p = propose(&relay, &ids[sender], &ms[sender], 1, note(&ms[0], 0)).await;
    let mut kept = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, sender, p, &mut kept)
        .await
        .unwrap();
    approve_with(
        &relay,
        &ids,
        &ms,
        restored,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    let mut fresh = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, restored, p, &mut fresh)
        .await
        .unwrap();
    let before = log_len(&relay, &ids, &ms).await;

    let request = send_as(
        &relay,
        &ids,
        &ms,
        sender,
        p,
        &silent_list("dead-round"),
        &mut kept,
    )
    .await
    .expect("the sender steps out of the dead round");
    assert_eq!(
        log_len(&relay, &ids, &ms).await,
        before + 1,
        "stepping out is one approval, no tap"
    );
    let (_, state) = load_state(&relay, &ids[0], &ms[0]).await.unwrap();
    let prop = &state.proposals[&p];
    assert!(prop.rounds[0].dead && prop.rounds[1].sealed(2));
    assert!(answered_by(&relay, &ids, &ms, restored, &mut fresh).await);
    let own = sign_as(&relay, &ids, &ms, sender, &request, &mut kept)
        .await
        .unwrap();
    assert_eq!(own.len(), 1);
}

async fn answered_by(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    store: &mut impl NonceStore,
) -> bool {
    !respond(
        relay,
        &ids[member],
        &ms[member],
        &nu6_3_network(),
        TIP,
        store,
        &mut StdRng::seed_from_u64(30 + member as u64),
    )
    .await
    .unwrap()
    .answered
    .is_empty()
}

#[tokio::test]
async fn a_silent_round_one_member_is_never_swapped_out() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let (first, quiet, third) = (0, 1, 2);
    let mut stores: [MemoryNonceStore; 3] = Default::default();
    let p = propose(&relay, &ids[first], &ms[first], 1, note(&ms[0], 0)).await;
    for member in [first, quiet, third] {
        approve_with(&relay, &ids, &ms, member, p, &mut stores[member])
            .await
            .unwrap();
    }
    let silent = silent_list("round-one-first");
    silent.update(&[frost_id(&ms[quiet])], &[]);
    let before = log_len(&relay, &ids, &ms).await;
    let request = send_as(&relay, &ids, &ms, first, p, &silent, &mut stores[first])
        .await
        .unwrap();
    assert_eq!(
        request.signers,
        BTreeSet::from([frost_id(&ms[first]), frost_id(&ms[third])]),
        "the sender steps out of round 1 and seals round 2 with the third approver"
    );
    assert_eq!(log_len(&relay, &ids, &ms).await, before + 1, "no tap");
    assert_eq!(requests_for(&relay, &ids, &ms, quiet).await, 0);
    assert!(answered_by(&relay, &ids, &ms, third, &mut stores[third]).await);

    let q = propose(&relay, &ids[first], &ms[first], 2, note(&ms[0], 1)).await;
    let mut stores: [MemoryNonceStore; 3] = Default::default();
    for member in [first, quiet, third] {
        approve_with(&relay, &ids, &ms, member, q, &mut stores[member])
            .await
            .unwrap();
    }
    let silent = silent_list("round-one-third");
    silent.update(&[frost_id(&ms[quiet])], &[]);
    let before = log_len(&relay, &ids, &ms).await;
    let request = send_as(&relay, &ids, &ms, third, q, &silent, &mut stores[third])
        .await
        .unwrap();
    assert_eq!(
        request.signers,
        BTreeSet::from([frost_id(&ms[first]), frost_id(&ms[quiet])]),
        "a sender outside round 1 asks round 1, silent member included: no swap"
    );
    assert_eq!(log_len(&relay, &ids, &ms).await, before);

    let (_, state) = load_state(&relay, &ids[first], &ms[first]).await.unwrap();
    let me = ids[first].public().sig_pk;
    assert!(
        can_approve_again(&state, &state.proposals[&q], &me, &stores[first]),
        "the app can offer round 1's other member an approval that seals round 2"
    );
    let implicit = approve_with(&relay, &ids, &ms, first, q, &mut stores[first]).await;
    assert!(
        matches!(implicit, Err(NodeError::NotReady(_))),
        "a plain approve keeps a live round: {implicit:?}"
    );
    zafe_core::node::approve_again(
        &relay,
        &ids[first],
        &ms[first],
        &nu6_3_network(),
        &view(),
        q,
        &mut stores[first],
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(77),
    )
    .await
    .expect("the extra tap, asked for");
    let request = send_as(&relay, &ids, &ms, third, q, &silent, &mut stores[third])
        .await
        .unwrap();
    assert_eq!(
        request.signers,
        BTreeSet::from([frost_id(&ms[first]), frost_id(&ms[third])])
    );
}

async fn revote(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    proposal: [u8; 16],
    seed: u64,
) {
    let (mut chain, mut state) = load_state(relay, &ids[member], &ms[member]).await.unwrap();
    let prop = &state.proposals[&proposal];
    let pczt = pczt::Pczt::parse(&prop.pczt).unwrap();
    let key_package = ms[member].key_package().unwrap();
    let keys = ms[member].vault_keys().unwrap();
    let expected = zafe_core::node::expectations(
        &nu6_3_network(),
        &[],
        TIP,
        ms[member].descriptor.proposal_expiry_blocks,
    )
    .unwrap();
    let (approval, _) = zafe_core::session::Member {
        identifier: *key_package.identifier(),
        key_package: &key_package,
        vault_fvk: keys.fvk(),
    }
    .approve(
        proposal,
        &pczt,
        &expected,
        &mut MemoryNonceStore::default(),
        &mut StdRng::seed_from_u64(500 + seed),
    )
    .unwrap();
    let event = VaultEvent::Vote {
        proposal,
        pczt_hash: prop.pczt_hash,
        approve: true,
        commitments: approval
            .commitments
            .iter()
            .map(|c| c.serialize().unwrap())
            .collect(),
        shares: vec![],
    };
    append_event(
        relay,
        &ids[member],
        &ms[member],
        &mut chain,
        &mut state,
        &event,
        &mut StdRng::seed_from_u64(seed),
    )
    .await
    .unwrap();
}

async fn refresh_as(
    relay: &RelayClient,
    ids: &[Identity],
    ms: &[VaultMaterial],
    member: usize,
    store: &mut MemoryNonceStore,
) -> Vec<[u8; 16]> {
    refresh_dead_rounds(
        relay,
        &ids[member],
        &ms[member],
        &nu6_3_network(),
        &view(),
        store,
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(60 + member as u64),
    )
    .await
    .unwrap()
}

#[tokio::test]
async fn a_co_signer_voting_again_in_a_loop_cant_veto_a_payment() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let (sender, other, veto) = (0, 1, 2);
    let p = propose(&relay, &ids[sender], &ms[sender], 1, note(&ms[0], 0)).await;
    let mut stores: [MemoryNonceStore; 3] = Default::default();
    for member in [veto, sender, other] {
        approve_with(&relay, &ids, &ms, member, p, &mut stores[member])
            .await
            .unwrap();
    }
    for round in 0..6u64 {
        revote(&relay, &ids, &ms, veto, p, round).await;
        for member in [other, sender] {
            refresh_as(&relay, &ids, &ms, member, &mut stores[member]).await;
        }
    }
    let silent = silent_list("veto");
    silent.update(&[frost_id(&ms[veto])], &[]);
    let honest = BTreeSet::from([frost_id(&ms[sender]), frost_id(&ms[other])]);
    let first = send_as(&relay, &ids, &ms, sender, p, &silent, &mut stores[sender])
        .await
        .unwrap();
    let request = if first.signers == honest {
        first
    } else {
        assert!(
            first.signers.contains(&frost_id(&ms[other])),
            "the sender asked the round that holds the other honest member"
        );
        let (_, state) = load_state(&relay, &ids[other], &ms[other]).await.unwrap();
        assert!(can_approve_again(
            &state,
            &state.proposals[&p],
            &ids[other].public().sig_pk,
            &stores[other]
        ));
        send_as(&relay, &ids, &ms, other, p, &silent, &mut stores[other])
            .await
            .expect("the member stuck with the silent one steps out")
    };
    assert_eq!(request.signers, honest);
    let theirs = sign_as(&relay, &ids, &ms, other, &request, &mut stores[other])
        .await
        .unwrap();
    let mine = sign_as(&relay, &ids, &ms, sender, &request, &mut stores[sender])
        .await
        .unwrap();
    aggregates(
        &relay,
        &ids,
        &ms,
        &request,
        &[(other, theirs), (sender, mine)],
    )
    .await;
}

#[tokio::test]
async fn an_automatic_approval_whose_post_failed_is_posted_again() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let (other, restored) = (0, 1);
    let p = propose(&relay, &ids[other], &ms[other], 1, note(&ms[0], 0)).await;
    let mut kept = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, other, p, &mut kept)
        .await
        .unwrap();
    approve_with(
        &relay,
        &ids,
        &ms,
        restored,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    let mut fresh = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, restored, p, &mut fresh)
        .await
        .unwrap();

    let (_, state) = load_state(&relay, &ids[other], &ms[other]).await.unwrap();
    let prop = &state.proposals[&p];
    let pczt = pczt::Pczt::parse(&prop.pczt).unwrap();
    let key_package = ms[other].key_package().unwrap();
    let keys = ms[other].vault_keys().unwrap();
    let expected = zafe_core::node::expectations(
        &nu6_3_network(),
        &[],
        TIP,
        ms[other].descriptor.proposal_expiry_blocks,
    )
    .unwrap();
    kept.take(&p, &prop.pczt_hash).unwrap();
    zafe_core::session::Member {
        identifier: *key_package.identifier(),
        key_package: &key_package,
        vault_fvk: keys.fvk(),
    }
    .approve(
        p,
        &pczt,
        &expected,
        &mut kept,
        &mut StdRng::seed_from_u64(12),
    )
    .unwrap();
    let me = ids[other].public().sig_pk;
    assert!(
        approval_unlogged(prop, &me, &kept),
        "the post of the new approval failed"
    );

    let refreshed = refresh_dead_rounds(
        &relay,
        &ids[other],
        &ms[other],
        &nu6_3_network(),
        &view(),
        &mut kept,
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(13),
    )
    .await
    .unwrap();
    assert_eq!(refreshed, vec![p], "the background check posts it");
    let request = send_as(
        &relay,
        &ids,
        &ms,
        restored,
        p,
        &silent_list("repost"),
        &mut fresh,
    )
    .await
    .expect("the reposted approval seals round 2");
    sign_as(&relay, &ids, &ms, other, &request, &mut kept)
        .await
        .expect("with the nonce this phone kept");
}

#[tokio::test]
async fn a_background_check_that_cant_approve_keeps_the_nonce() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let (other, restored) = (0, 1);
    let p = propose(&relay, &ids[other], &ms[other], 1, note(&ms[0], 0)).await;
    let mut kept = MemoryNonceStore::default();
    approve_with(&relay, &ids, &ms, other, p, &mut kept)
        .await
        .unwrap();
    approve_with(
        &relay,
        &ids,
        &ms,
        restored,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    approve_with(
        &relay,
        &ids,
        &ms,
        restored,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    let behind = ChainView {
        tip: TIP - 1000,
        spends: Vec::new(),
        dropped: Vec::new(),
        settled: true,
    };
    let refreshed = refresh_dead_rounds(
        &relay,
        &ids[other],
        &ms[other],
        &nu6_3_network(),
        &behind,
        &mut kept,
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(14),
    )
    .await
    .unwrap();
    assert!(refreshed.is_empty(), "this phone must sync first");
    let (_, state) = load_state(&relay, &ids[other], &ms[other]).await.unwrap();
    assert!(
        kept.contains(&p, &state.proposals[&p].pczt_hash),
        "a failed check never destroys the nonce"
    );
}

#[cfg(unix)]
#[tokio::test]
async fn a_share_waits_until_the_log_copy_that_fixes_its_round_is_saved() {
    use std::os::unix::fs::PermissionsExt;
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let disk = Disk::new(&ms[VICTIM]);
    approve_with(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        p,
        &mut disk.nonces(),
    )
    .await
    .unwrap();
    approve_with(
        &relay,
        &ids,
        &ms,
        COSIGNER,
        p,
        &mut MemoryNonceStore::default(),
    )
    .await
    .unwrap();
    let round = [
        logged(&relay, &ids, &ms, VICTIM, p).await,
        logged(&relay, &ids, &ms, COSIGNER, p).await,
    ];
    let canonical = request(&relay, &ids, &ms, p, &round).await;

    let log_dir = disk.dir.path().join("log");
    let mode = |m: u32| std::fs::set_permissions(&log_dir, std::fs::Permissions::from_mode(m));
    mode(0o555).unwrap();
    if std::fs::File::create(log_dir.join("probe")).is_ok() {
        mode(0o755).unwrap();
        eprintln!("skipped: this user can write to a read-only directory");
        return;
    }
    let refused = sign_as(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        &canonical,
        &mut disk.nonces(),
    )
    .await;
    mode(0o755).unwrap();
    assert!(
        matches!(refused, Err(NodeError::LogCopy(_))),
        "no share before the copy that fixes its round is on disk: {refused:?}"
    );
    assert!(disk.nonces().contains(&p, &canonical.pczt_hash));
    sign_as(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        &canonical,
        &mut disk.nonces(),
    )
    .await
    .expect("the share leaves once the copy is saved");
}

#[tokio::test]
async fn following_a_relay_retires_the_nonce_of_a_dropped_vote() {
    let mut server = Server::new();
    let (relay, ids, ms, _) = vault_on(server.relay(), 2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let fork = server.fork().await;
    let disk = Disk::new(&ms[VICTIM]);
    approve_with(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        p,
        &mut disk.nonces(),
    )
    .await
    .unwrap();
    let dropped = logged(&relay, &ids, &ms, VICTIM, p).await;
    approve_with(&fork, &ids, &ms, OTHER, p, &mut MemoryNonceStore::default())
        .await
        .unwrap();
    let forked = load_state(&disk.client(&fork), &ids[VICTIM], &ms[VICTIM]).await;
    assert!(matches!(forked, Err(NodeError::RelayForked { .. })));

    let followed = follow_relay(
        &disk.client(&fork),
        &ids[VICTIM],
        ms[VICTIM].ids(),
        &ms[VICTIM].log_key(),
    )
    .await
    .unwrap();
    assert_eq!(followed.dropped, 1);
    approve_with(
        &disk.client(&fork),
        &ids,
        &ms,
        VICTIM,
        p,
        &mut disk.nonces(),
    )
    .await
    .unwrap();
    let again = logged(&fork, &ids, &ms, VICTIM, p).await;
    assert_ne!(
        again, dropped,
        "the nonce of the dropped vote is retired, never reposted on the followed history"
    );
}

#[tokio::test]
async fn following_a_relay_that_dropped_a_proposal_resets_the_pool() {
    let mut server = Server::new();
    let (relay, ids, ms, mut pools) = vault_on(server.relay(), 2, 3, true).await;
    let fork = server.fork().await;
    let disk = Disk::new(&ms[VICTIM]);
    let victim = ids[VICTIM].public().sig_pk;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let (_, main) = load_state(&disk.client(&relay), &ids[VICTIM], &ms[VICTIM])
        .await
        .unwrap();
    let pre = main.proposals[&p].preprocessed.clone().unwrap();
    let taken: Vec<Vec<u8>> = pre
        .groups_of(&victim)
        .iter()
        .map(|g| pre.commitment(*g, 0, &victim).unwrap().to_vec())
        .collect();
    assert!(!taken.is_empty() && taken.iter().all(|c| pools[VICTIM].contains(c)));
    propose(&fork, &ids[COSIGNER], &ms[COSIGNER], 2, note(&ms[0], 1)).await;

    follow_relay(
        &disk.client(&fork),
        &ids[VICTIM],
        ms[VICTIM].ids(),
        &ms[VICTIM].log_key(),
    )
    .await
    .unwrap();
    top_up_pool(
        &disk.client(&fork),
        &ids[VICTIM],
        &ms[VICTIM],
        &mut pools[VICTIM],
        false,
        None,
        &mut StdRng::seed_from_u64(8),
    )
    .await
    .unwrap();
    assert!(
        taken.iter().all(|c| !pools[VICTIM].contains(c)),
        "pool nonces the dropped proposal took are forgotten"
    );
    let (chain, _) = load_state(&fork, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let key = ms[VICTIM].log_key();
    let resets = chain
        .entries()
        .iter()
        .filter(|e| e.header.author == victim)
        .filter_map(|e| e.decrypt(&key).ok())
        .filter(|b| matches!(VaultEvent::from_bytes(b), Ok(VaultEvent::PoolReset)))
        .count();
    assert_eq!(
        resets, 1,
        "the next top-up retires the unassigned commitments"
    );
    top_up_pool(
        &disk.client(&fork),
        &ids[VICTIM],
        &ms[VICTIM],
        &mut pools[VICTIM],
        false,
        None,
        &mut StdRng::seed_from_u64(9),
    )
    .await
    .unwrap();
    let (chain, _) = load_state(&fork, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    assert_eq!(
        chain
            .entries()
            .iter()
            .filter(|e| e.header.author == victim)
            .filter_map(|e| e.decrypt(&key).ok())
            .filter(|b| matches!(VaultEvent::from_bytes(b), Ok(VaultEvent::PoolReset)))
            .count(),
        1,
        "once"
    );
}

async fn concentrated_veto(t: u16, n: u16) {
    let (relay, ids, ms, _) = vault(t, n, false).await;
    let veto = usize::from(n) - 1;
    let targets: Vec<usize> = (0..usize::from(t) - 1).collect();
    let others: Vec<usize> = (usize::from(t) - 1..veto).collect();
    let p = propose(&relay, &ids[0], &ms[0], 1, note(&ms[0], 0)).await;
    let mut stores: Vec<MemoryNonceStore> = (0..n).map(|_| MemoryNonceStore::default()).collect();
    for &m in &targets {
        approve_with(&relay, &ids, &ms, m, p, &mut stores[m])
            .await
            .unwrap();
    }
    for round in 0..zafe_core::vault::approval_cap(t) as u64 + 3 {
        revote(&relay, &ids, &ms, veto, p, 900 + round).await;
        for &m in &targets {
            refresh_as(&relay, &ids, &ms, m, &mut stores[m]).await;
        }
    }
    for &m in &others {
        approve_with(&relay, &ids, &ms, m, p, &mut stores[m])
            .await
            .unwrap();
    }
    for &m in &targets {
        refresh_as(&relay, &ids, &ms, m, &mut stores[m]).await;
    }
    let silent = silent_list(&format!("concentrated-{t}-{n}"));
    silent.update(&[frost_id(&ms[veto])], &[]);
    let sender = targets[0];
    let request = send_as(&relay, &ids, &ms, sender, p, &silent, &mut stores[sender])
        .await
        .expect("the honest members still seal a round");
    let honest: BTreeSet<usize> = [sender].into_iter().chain(others.iter().copied()).collect();
    assert_eq!(
        request.signers,
        honest.iter().map(|m| frost_id(&ms[*m])).collect(),
        "a round without the member who keeps voting again"
    );
    let mut shares = Vec::new();
    for &m in &honest {
        shares.push((
            m,
            sign_as(&relay, &ids, &ms, m, &request, &mut stores[m])
                .await
                .unwrap(),
        ));
    }
    aggregates(&relay, &ids, &ms, &request, &shares).await;
}

#[tokio::test]
async fn a_co_signer_ending_one_members_rounds_cant_veto_a_2_of_3() {
    concentrated_veto(2, 3).await;
}

#[tokio::test]
async fn a_co_signer_ending_two_members_rounds_cant_veto_a_3_of_5() {
    concentrated_veto(3, 5).await;
}

#[tokio::test]
async fn start_over_against_a_silent_member_waits_instead_of_spending_approvals() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let (sender, other, quiet) = (0, 1, 2);
    let p = propose(&relay, &ids[sender], &ms[sender], 1, note(&ms[0], 0)).await;
    let mut stores: [MemoryNonceStore; 3] = Default::default();
    for member in [sender, quiet] {
        approve_with(&relay, &ids, &ms, member, p, &mut stores[member])
            .await
            .unwrap();
    }
    let silent = silent_list("start-over");
    silent.update(&[frost_id(&ms[quiet])], &[]);
    let net = nu6_3_network();
    let first = request_signatures(
        &relay,
        &ids[sender],
        &ms[sender],
        &net,
        &view(),
        p,
        &BTreeSet::new(),
        &silent,
        &mut stores[sender],
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(81),
    )
    .await
    .expect("the only round is asked, silent member included");
    let used: BTreeSet<[u8; 32]> = first.used_commitments.iter().copied().collect();
    let me = ids[sender].public().sig_pk;
    for _ in 0..4 {
        let again = request_signatures(
            &relay,
            &ids[sender],
            &ms[sender],
            &net,
            &view(),
            p,
            &used,
            &silent,
            &mut stores[sender],
            &mut MemoryPoolStore::default(),
            &mut StdRng::seed_from_u64(82),
        )
        .await;
        assert!(
            matches!(&again, Err(NodeError::NotReady(m)) if m.contains("wait for another approval")),
            "Start over waits: {:?}",
            again.as_ref().err()
        );
        let tapped = zafe_core::node::approve_again(
            &relay,
            &ids[sender],
            &ms[sender],
            &net,
            &view(),
            p,
            &mut stores[sender],
            &mut MemoryPoolStore::default(),
            &mut StdRng::seed_from_u64(83),
        )
        .await;
        assert!(matches!(tapped, Err(NodeError::NotReady(_))), "{tapped:?}");
    }
    let (_, state) = load_state(&relay, &ids[0], &ms[0]).await.unwrap();
    assert_eq!(
        state.proposals[&p].charged_approvals(&me),
        1,
        "the budget is kept"
    );
    assert!(!can_approve_again(
        &state,
        &state.proposals[&p],
        &me,
        &stores[sender]
    ));

    approve_with(&relay, &ids, &ms, other, p, &mut stores[other])
        .await
        .unwrap();
    let request = request_signatures(
        &relay,
        &ids[sender],
        &ms[sender],
        &net,
        &view(),
        p,
        &used,
        &silent,
        &mut stores[sender],
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(84),
    )
    .await
    .expect("once another member approves, the sender steps out and seals");
    assert_eq!(
        request.request.signers,
        BTreeSet::from([frost_id(&ms[sender]), frost_id(&ms[other])])
    );
    let mine = sign_as(
        &relay,
        &ids,
        &ms,
        sender,
        &request.request,
        &mut stores[sender],
    )
    .await
    .unwrap();
    let theirs = sign_as(
        &relay,
        &ids,
        &ms,
        other,
        &request.request,
        &mut stores[other],
    )
    .await
    .unwrap();
    aggregates(
        &relay,
        &ids,
        &ms,
        &request.request,
        &[(sender, mine), (other, theirs)],
    )
    .await;
}

#[tokio::test]
async fn start_over_in_a_2_of_2_steps_out_and_the_other_member_follows() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let (sender, other) = (0, 1);
    let p = propose(&relay, &ids[sender], &ms[sender], 1, note(&ms[0], 0)).await;
    let mut stores: [MemoryNonceStore; 2] = Default::default();
    for member in [sender, other] {
        approve_with(&relay, &ids, &ms, member, p, &mut stores[member])
            .await
            .unwrap();
    }
    let silent = silent_list("start-over-2of2");
    let first = request_signatures(
        &relay,
        &ids[sender],
        &ms[sender],
        &nu6_3_network(),
        &view(),
        p,
        &BTreeSet::new(),
        &silent,
        &mut stores[sender],
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(91),
    )
    .await
    .unwrap();
    let used: BTreeSet<[u8; 32]> = first.used_commitments.iter().copied().collect();
    let before = log_len(&relay, &ids, &ms).await;
    let waiting = request_signatures(
        &relay,
        &ids[sender],
        &ms[sender],
        &nu6_3_network(),
        &view(),
        p,
        &used,
        &silent,
        &mut stores[sender],
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(92),
    )
    .await;
    assert!(matches!(waiting, Err(NodeError::NotReady(_))));
    assert_eq!(
        log_len(&relay, &ids, &ms).await,
        before + 1,
        "the other member is in the round, so the sender steps out"
    );
    assert_eq!(
        refresh_as(&relay, &ids, &ms, other, &mut stores[other]).await,
        vec![p]
    );
    let request = request_signatures(
        &relay,
        &ids[sender],
        &ms[sender],
        &nu6_3_network(),
        &view(),
        p,
        &used,
        &silent,
        &mut stores[sender],
        &mut MemoryPoolStore::default(),
        &mut StdRng::seed_from_u64(93),
    )
    .await
    .unwrap();
    assert_ne!(request.request.signers.len(), 0);
    sign_as(
        &relay,
        &ids,
        &ms,
        other,
        &request.request,
        &mut stores[other],
    )
    .await
    .unwrap();
}

#[tokio::test]
async fn an_anchored_image_taken_before_the_round_closes_signs_once_per_forked_server() {
    let mut server = Server::new();
    let (relay, ids, ms, _) = vault_on(server.relay(), 2, 3, false).await;
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let disk = AnchoredDisk::new(&ms[VICTIM]);
    approve_with(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        p,
        &mut disk.nonces(),
    )
    .await
    .unwrap();
    let copies = [
        (relay.clone(), disk.image()),
        (server.fork().await, disk.image()),
        (server.fork().await, disk.image()),
    ];

    let mut packages = BTreeSet::new();
    let before = disk.counter.increments();
    for (shown, image) in &copies {
        approve_with(
            shown,
            &ids,
            &ms,
            COSIGNER,
            p,
            &mut MemoryNonceStore::default(),
        )
        .await
        .unwrap();
        let own = image.client(shown);
        let round = [
            logged(&own, &ids, &ms, VICTIM, p).await,
            logged(shown, &ids, &ms, COSIGNER, p).await,
        ];
        let canonical = request(&own, &ids, &ms, p, &round).await;
        if sign_as(&own, &ids, &ms, VICTIM, &canonical, &mut image.nonces())
            .await
            .is_ok()
        {
            packages.insert(request_hash(&canonical).unwrap());
        }
    }
    assert_eq!(
        packages.len(),
        1,
        "the first copy to sign moves the counter, so every other image of that moment is stale"
    );
    assert_eq!(
        disk.counter.increments() - before,
        1,
        "signing a request is one step"
    );
}

#[tokio::test]
async fn a_destroyed_store_logs_a_pool_reset_and_a_new_pool() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let disk = AnchoredDisk::new(&ms[VICTIM]);
    let own = disk.client(&relay);
    let mut rng = StdRng::seed_from_u64(35);
    let victim_pk = ids[VICTIM].public().sig_pk;
    let first = top_up_pool(
        &own,
        &ids[VICTIM],
        &ms[VICTIM],
        &mut disk.pool(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    assert!(first > 0);
    let unassigned = |state: &VaultState| {
        let p = &state.pools[&victim_pk];
        p.commitments[p.next..].to_vec()
    };
    let (_, state) = load_state(&own, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let old = unassigned(&state);
    assert!(!disk.pool().reset_needed(&old));

    disk.counter.bump();
    let again = top_up_pool(
        &own,
        &ids[VICTIM],
        &ms[VICTIM],
        &mut disk.pool(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    assert_eq!(again, first, "a whole new pool");
    let (_, state) = load_state(&own, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let new = unassigned(&state);
    assert_eq!(new.len(), first);
    assert!(
        new.iter().all(|c| !old.contains(c)),
        "the lost pool was reset"
    );
    let pool = disk.pool();
    assert!(new.iter().all(|c| pool.contains(c)));
}

#[tokio::test]
async fn an_anchored_pool_image_taken_before_the_payment_signs_once_per_forked_server() {
    let mut server = Server::new();
    let (relay, ids, ms, _) = vault_on(server.relay(), 2, 2, false).await;
    let disk = AnchoredDisk::new(&ms[VICTIM]);
    let mut rng = StdRng::seed_from_u64(31);
    top_up_pool(
        &disk.client(&relay),
        &ids[VICTIM],
        &ms[VICTIM],
        &mut disk.pool(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    top_up_pool(
        &relay,
        &ids[COSIGNER],
        &ms[COSIGNER],
        &mut MemoryPoolStore::default(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    load_state(&disk.client(&relay), &ids[VICTIM], &ms[VICTIM])
        .await
        .unwrap();
    let copies = [
        (relay.clone(), disk.image()),
        (server.fork().await, disk.image()),
        (server.fork().await, disk.image()),
    ];

    let victim_pk = ids[VICTIM].public().sig_pk;
    let mut used = BTreeSet::new();
    let mut signed_sighashes = BTreeSet::new();
    for (i, (shown, image)) in copies.iter().enumerate() {
        let id = 10 + i as u8;
        let p = propose(
            shown,
            &ids[COSIGNER],
            &ms[COSIGNER],
            id,
            note(&ms[0], u32::from(id)),
        )
        .await;
        let (mut nonces, mut pool) = image.stores();
        let approved = approve_as(
            &image.client(shown),
            &ids,
            &ms,
            VICTIM,
            p,
            &mut nonces,
            &mut pool,
        )
        .await;
        let (_, state) = load_state(shown, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
        let prop = &state.proposals[&p];
        let pre = prop.preprocessed.as_ref().unwrap();
        let g = pre.groups_of(&victim_pk)[0];
        used.insert(pre.commitment(g, 0, &victim_pk).unwrap().to_vec());
        if approved.is_ok_and(|a| a.signed) {
            assert!(prop.shares.contains_key(&victim_pk));
            signed_sighashes.insert(prop.expected_txid.unwrap());
        } else {
            assert!(!prop.shares.contains_key(&victim_pk));
        }
    }
    assert_eq!(
        used.len(),
        1,
        "every fork assigned the same pool commitment"
    );
    assert_eq!(
        signed_sighashes.len(),
        1,
        "the pool nonce signs one package; stale images find their store destroyed"
    );
}

#[tokio::test]
async fn one_increment_per_signing_step() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let disk = AnchoredDisk::new(&ms[VICTIM]);
    let mut rng = StdRng::seed_from_u64(32);
    top_up_pool(
        &disk.client(&relay),
        &ids[VICTIM],
        &ms[VICTIM],
        &mut disk.pool(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    for member in [COSIGNER, OTHER] {
        top_up_pool(
            &relay,
            &ids[member],
            &ms[member],
            &mut MemoryPoolStore::default(),
            false,
            None,
            &mut rng,
        )
        .await
        .unwrap();
    }
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let (_, state) = load_state(&relay, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let victim_pk = ids[VICTIM].public().sig_pk;
    let groups = state.proposals[&p]
        .preprocessed
        .as_ref()
        .unwrap()
        .groups_of(&victim_pk);
    assert_eq!(groups.len(), 2, "a 2-of-3 member sits in two groups");

    let before = disk.counter.increments();
    let (mut nonces, mut pool) = disk.stores();
    let approved = approve_as(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        p,
        &mut nonces,
        &mut pool,
    )
    .await
    .unwrap();
    assert!(approved.signed);
    assert_eq!(disk.counter.increments() - before, 1);

    let p2 = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 2, note(&ms[0], 1)).await;
    let (_, state) = load_state(&relay, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let pre = state.proposals[&p2].preprocessed.clone().unwrap();
    for g in pre.groups_of(&victim_pk) {
        pool.forget(pre.commitment(g, 0, &victim_pk).unwrap());
    }
    let before = disk.counter.increments();
    let approved = approve_as(
        &disk.client(&relay),
        &ids,
        &ms,
        VICTIM,
        p2,
        &mut nonces,
        &mut pool,
    )
    .await
    .unwrap();
    assert!(
        !approved.signed,
        "no pool nonce left: an interactive approval"
    );
    assert_eq!(
        disk.counter.increments() - before,
        1,
        "an interactive approval is one put"
    );
}

#[tokio::test]
async fn a_destroyed_store_fails_closed_for_reject_and_stays_so() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let disk = AnchoredDisk::new(&ms[VICTIM]);
    let own = disk.client(&relay);
    let mut rng = StdRng::seed_from_u64(33);
    let (_, state) = load_state(&own, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    disk.nonces().settle_destroyed(state.applied);
    let p1 = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let p2 = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 2, note(&ms[0], 1)).await;
    approve_with(&own, &ids, &ms, VICTIM, p1, &mut disk.nonces())
        .await
        .unwrap();
    reject(
        &own,
        &ids[VICTIM],
        &ms[VICTIM],
        p2,
        &mut disk.nonces(),
        &disk.pool(),
        &mut rng,
    )
    .await
    .expect("a store that never lost anything rejects");

    disk.counter.bump();
    let refused = reject(
        &own,
        &ids[VICTIM],
        &ms[VICTIM],
        p1,
        &mut disk.nonces(),
        &disk.pool(),
        &mut rng,
    )
    .await;
    assert!(
        matches!(refused, Err(NodeError::AlreadySigned)),
        "a store destroyed by another process can't tell what it signed: {refused:?}"
    );

    let p3 = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 3, note(&ms[0], 2)).await;
    reject(
        &own,
        &ids[VICTIM],
        &ms[VICTIM],
        p3,
        &mut disk.nonces(),
        &disk.pool(),
        &mut rng,
    )
    .await
    .expect("a proposal logged after the destroy rejects");

    let p4 = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 4, note(&ms[0], 3)).await;
    disk.counter.bump();
    let (_, state) = load_state(&own, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let hash = state.proposals[&p1].pczt_hash;
    let nonces = disk.nonces();
    assert!(
        nonces.claimed(&p1, &hash, state.proposals[&p1].log_index),
        "a second destroy keeps the first proposal claimed"
    );
    let refused = reject(
        &own,
        &ids[VICTIM],
        &ms[VICTIM],
        p4,
        &mut disk.nonces(),
        &disk.pool(),
        &mut rng,
    )
    .await;
    assert!(
        matches!(refused, Err(NodeError::AlreadySigned)),
        "a proposal open at the second destroy is claimed too: {refused:?}"
    );
}

struct UnkeptVotes(MemoryPoolStore);

impl PoolStore for UnkeptVotes {
    fn put_batch(
        &mut self,
        batch: Vec<(Vec<u8>, reddsa::frost::redpallas::round1::SigningNonces)>,
    ) -> Result<(), SessionError> {
        self.0.put_batch(batch)
    }
    fn contains(&self, commitment: &[u8]) -> bool {
        self.0.contains(commitment)
    }
    fn take_batch(
        &mut self,
        proposal: &ProposalId,
        pczt_hash: &[u8; 32],
        commitments: &[Vec<u8>],
    ) -> Option<Vec<reddsa::frost::redpallas::round1::SigningNonces>> {
        self.0.take_batch(proposal, pczt_hash, commitments)
    }
    fn forget(&mut self, commitment: &[u8]) {
        self.0.forget(commitment);
    }
    fn forget_every(&mut self) -> Result<usize, SessionError> {
        self.0.forget_every()
    }
    fn keep_vote(&mut self, _: &ProposalId, _: &[u8; 32], _: &[u8]) -> Result<(), SessionError> {
        Err(SessionError::Storage("disk full".into()))
    }
}

#[tokio::test]
async fn a_one_tap_vote_that_cant_be_kept_is_not_posted() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let mut rng = StdRng::seed_from_u64(34);
    let mut pool = UnkeptVotes(MemoryPoolStore::default());
    top_up_pool(
        &relay,
        &ids[VICTIM],
        &ms[VICTIM],
        &mut pool,
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    top_up_pool(
        &relay,
        &ids[COSIGNER],
        &ms[COSIGNER],
        &mut MemoryPoolStore::default(),
        false,
        None,
        &mut rng,
    )
    .await
    .unwrap();
    let p = propose(&relay, &ids[COSIGNER], &ms[COSIGNER], 1, note(&ms[0], 0)).await;
    let result = approve_as(
        &relay,
        &ids,
        &ms,
        VICTIM,
        p,
        &mut MemoryNonceStore::default(),
        &mut pool,
    )
    .await;
    assert!(result.is_err(), "{:?}", result.map(|a| a.signed));
    let (_, state) = load_state(&relay, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    assert!(!state.proposals[&p]
        .shares
        .contains_key(&ids[VICTIM].public().sig_pk));
}

fn nonce_files(dir: &Path) -> Vec<PathBuf> {
    let mut found = Vec::new();
    for sub in ["nonces", "pool"] {
        if let Ok(entries) = std::fs::read_dir(dir.join(sub)) {
            found.extend(
                entries
                    .filter_map(Result::ok)
                    .map(|e| e.path())
                    .filter(|p| p.extension().is_some_and(|x| x == "bin" || x == "taking")),
            );
        }
    }
    found
}

#[tokio::test]
async fn a_restored_computer_holds_no_nonce() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let disk = Disk::new(&ms[VICTIM]);
    let me = ids[VICTIM].public().sig_pk;
    let session = |dir: &Path| {
        SessionStore::new(Arc::new(ManualSleepClock::default())).scope(
            ms[VICTIM].descriptor.vault_id,
            &disk.key,
            FileNonceStore::new(dir.join("nonces"), disk.nonce_key()),
            FilePoolStore::new(dir.join("pool"), disk.nonce_key()),
        )
    };
    let (_, mut pool) = session(disk.dir.path());
    let published = top_up_pool(
        &disk.client(&relay),
        &ids[VICTIM],
        &ms[VICTIM],
        &mut pool,
        false,
        None,
        &mut StdRng::seed_from_u64(36),
    )
    .await
    .unwrap();
    assert!(published > 0);
    let unassigned = |state: &VaultState| {
        let p = &state.pools[&me];
        p.commitments[p.next..].to_vec()
    };
    let (_, state) = load_state(&disk.client(&relay), &ids[VICTIM], &ms[VICTIM])
        .await
        .unwrap();
    let old = unassigned(&state);
    assert!(old.iter().all(|c| pool.contains(c)));

    let image = disk.image();
    assert!(
        nonce_files(image.dir.path()).is_empty(),
        "no nonce reached the disk"
    );
    let (_, mut restored) = session(image.dir.path());
    assert!(old.iter().all(|c| !restored.contains(c)));
    assert!(restored.reset_needed(&old));
    let again = top_up_pool(
        &image.client(&relay),
        &ids[VICTIM],
        &ms[VICTIM],
        &mut restored,
        false,
        None,
        &mut StdRng::seed_from_u64(37),
    )
    .await
    .unwrap();
    assert_eq!(again, published, "a whole new pool");
    let (_, state) = load_state(&relay, &ids[VICTIM], &ms[VICTIM]).await.unwrap();
    let new = unassigned(&state);
    assert!(
        new.iter().all(|c| !old.contains(c) && restored.contains(c)),
        "the restored copy logged a pool reset and holds only its new pool"
    );
}
