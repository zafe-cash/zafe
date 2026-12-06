use std::{
    collections::{BTreeMap, BTreeSet},
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

use orchard::keys::Scope;
use rand::{rngs::StdRng, SeedableRng};
use reddsa::frost::redpallas::{round1::SigningCommitments, round2::SignatureShare, Identifier};
use zafe_core::{
    log_cache::LogCache,
    node::{
        append_event, approve, encode_request, load_state, request_hash, respond, sign_own_shares,
        top_up_pool, Approved, ChainView, NodeError, SeqCounter, VaultMaterial,
    },
    nonce_store::{FileNonceStore, FilePoolStore, NonceKey},
    relay_client::RelayClient,
    session::{
        aggregate_request, pczt_hash, MemoryNonceStore, MemoryPoolStore, NonceStore, PoolStore,
        SigningRequest,
    },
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

const ROUNDS_ENFORCED: bool = false;

const SEALER_PINNED: bool = false;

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

    for image in &images[..2] {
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
