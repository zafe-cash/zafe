use std::{collections::BTreeSet, sync::Arc};

use orchard::keys::Scope;
use rand::{rngs::StdRng, SeedableRng};
use reddsa::frost::redpallas::{keys::SigningShare, round1::SigningNonces, round2::SignatureShare};
use zafe_core::{
    anchor::{ManualSleepClock, MemoryCounter, MemorySecret},
    anchored_store::{AnchoredNonces, AnchoredPool, AnchoredStore},
    log_cache::LogCache,
    node::{
        append_event, approve, load_state, refresh_dead_rounds, refresh_due, reject,
        request_signatures, respond, sign_own_shares, top_up_pool, Approved, ChainView, NodeError,
        SilentSigners, VaultMaterial,
    },
    nonce_store::{FileNonceStore, FilePoolStore, NonceKey},
    relay_client::RelayClient,
    session::{
        aggregate_request, pczt_hash, Member, MemoryNonceStore, MemoryPoolStore, NonceStore,
        PoolStore, ProposalId, SigningRequest,
    },
    session_store::{SessionNonces, SessionPool, SessionStore},
    tx,
    vault::{approval_cap, VaultEvent, VaultState},
};
use zafe_proto::Identity;
use zcash_protocol::memo::MemoBytes;

pub mod common;
use common::{
    build_pczt, nu6_3_network, receive_ironwood_note, relay_vault::vault, witness, Out,
    TARGET_HEIGHT,
};

const TIP: u32 = TARGET_HEIGHT - 1;

fn view() -> ChainView {
    ChainView {
        tip: TIP,
        spends: Vec::new(),
        dropped: Vec::new(),
        settled: true,
    }
}

fn rng(seed: u64) -> StdRng {
    StdRng::seed_from_u64(seed)
}

fn note(m: &VaultMaterial, i: u32) -> orchard::Note {
    let fvk = m.vault_keys().unwrap().fvk().clone();
    receive_ironwood_note(&fvk, fvk.address_at(i, Scope::External), 1_000_000)
}

async fn propose(relay: &RelayClient, author: &Identity, m: &VaultMaterial, id: u8) -> ProposalId {
    let fvk = m.vault_keys().unwrap().fvk().clone();
    let note = note(m, u32::from(id));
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
    append_event(
        relay,
        author,
        m,
        &mut chain,
        &mut state,
        &event,
        &mut rng(u64::from(id)),
    )
    .await
    .unwrap();
    [id; 16]
}

async fn tap(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    proposal: ProposalId,
    store: &mut impl NonceStore,
    pool: &mut impl PoolStore,
    seed: u64,
) -> Result<Approved, NodeError> {
    approve(
        relay,
        me,
        m,
        &nu6_3_network(),
        &view(),
        proposal,
        store,
        pool,
        &mut rng(seed),
    )
    .await
}

async fn background(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    store: &mut impl NonceStore,
    pool: &mut impl PoolStore,
    seed: u64,
) -> Vec<ProposalId> {
    let due = refresh_due(relay, m, &me.public().sig_pk, TIP, store).unwrap();
    let refreshed = refresh_dead_rounds(
        relay,
        me,
        m,
        &nu6_3_network(),
        &view(),
        store,
        pool,
        &mut rng(seed),
    )
    .await
    .unwrap();
    assert!(
        due || refreshed.is_empty(),
        "refresh_due tells the app when the background check has work"
    );
    refreshed
}

async fn state_of(relay: &RelayClient, me: &Identity, m: &VaultMaterial) -> VaultState {
    load_state(relay, me, m).await.unwrap().1
}

async fn log_len(relay: &RelayClient, me: &Identity, m: &VaultMaterial) -> u64 {
    state_of(relay, me, m).await.applied
}

fn silent(tag: &str) -> SilentSigners {
    let path = std::env::temp_dir().join(format!(
        "zafe-reapproval-{}-{tag}.silent",
        std::process::id()
    ));
    let _ = std::fs::remove_file(&path);
    SilentSigners::at(path)
}

async fn sign(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    request: &SigningRequest,
    store: &mut impl NonceStore,
) -> Vec<Vec<u8>> {
    sign_own_shares(relay, me, m, &nu6_3_network(), TIP, request, store)
        .await
        .unwrap()
        .expect("a signer of the request")
}

async fn lead(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    proposal: ProposalId,
    tag: &str,
    store: &mut impl NonceStore,
    pool: &mut impl PoolStore,
) -> SigningRequest {
    request_signatures(
        relay,
        me,
        m,
        &nu6_3_network(),
        &view(),
        proposal,
        &BTreeSet::new(),
        &silent(tag),
        store,
        pool,
        &mut rng(41),
    )
    .await
    .unwrap()
    .request
}

fn aggregates(
    state: &VaultState,
    m: &VaultMaterial,
    request: &SigningRequest,
    shares: &[(&VaultMaterial, Vec<Vec<u8>>)],
) {
    let pczt = pczt::Pczt::parse(&state.proposals[&request.proposal].pczt).unwrap();
    let spends = tx::spends_to_sign(&pczt, m.vault_keys().unwrap().fvk()).unwrap();
    let shares = shares
        .iter()
        .map(|(member, s)| {
            (
                *member.key_package().unwrap().identifier(),
                s.iter()
                    .map(|b| SignatureShare::deserialize(b).unwrap())
                    .collect(),
            )
        })
        .collect();
    let signatures =
        aggregate_request(request, &spends, &shares, &m.public_key_package().unwrap()).unwrap();
    tx::apply_signatures(pczt, &signatures).expect("the round signs");
}

trait Computer {
    type Nonces: NonceStore;
    type Pool: PoolStore;
    fn new(m: &VaultMaterial) -> Self;
    fn stores(&self) -> (Self::Nonces, Self::Pool);
    fn client(&self, relay: &RelayClient) -> RelayClient;
    fn lose(&self);
    fn dir(&self) -> &std::path::Path;
}

struct Anchored {
    dir: tempfile::TempDir,
    key: [u8; 32],
    vault: [u8; 16],
    counter: MemoryCounter,
    secret: Arc<MemorySecret>,
}

impl Computer for Anchored {
    type Nonces = AnchoredNonces;
    type Pool = AnchoredPool;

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
        let key = || NonceKey::derive(&self.key, b"computer");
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

    fn client(&self, relay: &RelayClient) -> RelayClient {
        relay
            .clone()
            .with_log_cache(Some(LogCache::in_dir(self.dir.path().join("log"))))
    }

    fn lose(&self) {
        self.counter.bump();
    }

    fn dir(&self) -> &std::path::Path {
        self.dir.path()
    }
}

struct Session {
    dir: tempfile::TempDir,
    key: [u8; 32],
    vault: [u8; 16],
    clock: ManualSleepClock,
    store: Arc<SessionStore>,
}

impl Computer for Session {
    type Nonces = SessionNonces;
    type Pool = SessionPool;

    fn new(m: &VaultMaterial) -> Self {
        let clock = ManualSleepClock::default();
        Self {
            dir: tempfile::tempdir().unwrap(),
            key: *blake3::hash(&m.descriptor.vault_id).as_bytes(),
            vault: m.descriptor.vault_id,
            store: SessionStore::new(Arc::new(clock.clone())),
            clock,
        }
    }

    fn stores(&self) -> (SessionNonces, SessionPool) {
        let key = || NonceKey::derive(&self.key, b"computer");
        self.store.scope(
            self.vault,
            &self.key,
            FileNonceStore::new(self.dir.path().join("nonces"), key()),
            FilePoolStore::new(self.dir.path().join("pool"), key()),
        )
    }

    fn client(&self, relay: &RelayClient) -> RelayClient {
        relay
            .clone()
            .with_log_cache(Some(LogCache::in_dir(self.dir.path().join("log"))))
    }

    fn lose(&self) {
        self.store.wipe();
        self.clock.sleep(8 * 3600 * 1_000_000_000);
        self.store.unseal_after_wake();
    }

    fn dir(&self) -> &std::path::Path {
        self.dir.path()
    }
}

async fn off_then_one_tap_each<C: Computer>(t: u16, n: u16) {
    let (relay, ids, ms, _) = vault(t, n, false).await;
    let (a, c) = (0, usize::from(n) - 1);
    let computer = C::new(&ms[c]);
    let own = computer.client(&relay);
    let mut pools: Vec<MemoryPoolStore> = (0..c).map(|_| MemoryPoolStore::default()).collect();
    for (i, pool) in pools.iter_mut().enumerate() {
        top_up_pool(&relay, &ids[i], &ms[i], pool, false, None, &mut rng(10))
            .await
            .unwrap();
    }
    top_up_pool(
        &own,
        &ids[c],
        &ms[c],
        &mut computer.stores().1,
        false,
        None,
        &mut rng(11),
    )
    .await
    .unwrap();

    computer.lose();
    let p = propose(&relay, &ids[a], &ms[a], 1).await;
    let mut phone = MemoryNonceStore::default();
    let first = tap(&relay, &ids[a], &ms[a], p, &mut phone, &mut pools[a], 12)
        .await
        .unwrap();
    assert!(first.signed, "the phone's tap signs one-tap");

    let (mut nonces, mut pool) = computer.stores();
    top_up_pool(&own, &ids[c], &ms[c], &mut pool, false, None, &mut rng(13))
        .await
        .unwrap();
    let back = tap(&own, &ids[c], &ms[c], p, &mut nonces, &mut pool, 14)
        .await
        .unwrap();
    assert!(
        !back.signed,
        "its pool nonce is gone: an interactive approval"
    );

    let added = background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 15).await;
    assert_eq!(
        added,
        vec![p],
        "the phone adds commitments in the background"
    );
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let prop = &state.proposals[&p];
    assert!(prop.rounds[0].sealed(t) && !prop.rounds[0].dead);
    assert!(prop.shares.contains_key(&ids[a].public().sig_pk));

    let request = lead(&own, &ids[c], &ms[c], p, "off", &mut nonces, &mut pool).await;
    let theirs = sign(&relay, &ids[a], &ms[a], &request, &mut phone).await;
    let mine = sign(&own, &ids[c], &ms[c], &request, &mut nonces).await;
    aggregates(
        &state,
        &ms[a],
        &request,
        &[(&ms[a], theirs), (&ms[c], mine)],
    );
    if n == 3 {
        assert!(
            !prop.approvals.contains_key(&ids[1].public().sig_pk),
            "the other phone never tapped"
        );
    }
}

#[tokio::test]
async fn a_payment_proposed_while_the_computer_was_off_completes_with_one_tap_each() {
    off_then_one_tap_each::<Session>(2, 3).await;
    off_then_one_tap_each::<Session>(2, 2).await;
    off_then_one_tap_each::<Anchored>(2, 3).await;
    off_then_one_tap_each::<Anchored>(2, 2).await;
}

async fn interactive_revote(
    relay: &RelayClient,
    me: &Identity,
    m: &VaultMaterial,
    proposal: ProposalId,
    seed: u64,
) {
    let (mut chain, mut state) = load_state(relay, me, m).await.unwrap();
    let prop = &state.proposals[&proposal];
    let pczt = pczt::Pczt::parse(&prop.pczt).unwrap();
    let key_package = m.key_package().unwrap();
    let keys = m.vault_keys().unwrap();
    let expected = zafe_core::node::expectations(
        &nu6_3_network(),
        &[],
        TIP,
        m.descriptor.proposal_expiry_blocks,
    )
    .unwrap();
    let (approval, _) = Member {
        identifier: *key_package.identifier(),
        key_package: &key_package,
        vault_fvk: keys.fvk(),
    }
    .approve(
        proposal,
        &pczt,
        &expected,
        &mut MemoryNonceStore::default(),
        &mut rng(500 + seed),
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
    append_event(relay, me, m, &mut chain, &mut state, &event, &mut rng(seed))
        .await
        .unwrap();
}

async fn one_tap_vault() -> (
    RelayClient,
    Vec<Identity>,
    Vec<VaultMaterial>,
    Vec<MemoryPoolStore>,
) {
    vault(2, 3, true).await
}

#[tokio::test]
async fn a_phone_adds_commitments_when_an_approval_waits_in_a_round() {
    let (relay, ids, ms, mut pools) = one_tap_vault().await;
    let (a, b) = (0, 1);
    let p = propose(&relay, &ids[a], &ms[a], 1).await;
    let mut phone = MemoryNonceStore::default();
    assert!(
        tap(&relay, &ids[a], &ms[a], p, &mut phone, &mut pools[a], 20)
            .await
            .unwrap()
            .signed
    );
    assert!(
        background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 21)
            .await
            .is_empty(),
        "nothing waits yet: one-tap may still complete"
    );
    tap(
        &relay,
        &ids[b],
        &ms[b],
        p,
        &mut MemoryNonceStore::default(),
        &mut MemoryPoolStore::default(),
        22,
    )
    .await
    .unwrap();
    let before = log_len(&relay, &ids[a], &ms[a]).await;
    assert_eq!(
        background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 23).await,
        vec![p]
    );
    assert_eq!(
        log_len(&relay, &ids[a], &ms[a]).await,
        before + 1,
        "one entry"
    );
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let prop = &state.proposals[&p];
    let me = ids[a].public().sig_pk;
    assert!(prop.rounds[0].sealed(2) && prop.rounds[0].holds(&me));
    assert!(prop.shares.contains_key(&me), "the one-tap shares stay");
    assert_eq!(prop.charged_approvals(&me), 1);
    assert!(
        background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 24)
            .await
            .is_empty()
    );
}

#[tokio::test]
async fn a_phone_never_replaces_a_nonce() {
    let (relay, ids, ms, mut pools) = one_tap_vault().await;
    let (a, b, c) = (0, 1, 2);
    let me = ids[a].public().sig_pk;
    let p = propose(&relay, &ids[a], &ms[a], 1).await;
    let mut phone = MemoryNonceStore::default();
    tap(&relay, &ids[a], &ms[a], p, &mut phone, &mut pools[a], 30)
        .await
        .unwrap();
    tap(
        &relay,
        &ids[b],
        &ms[b],
        p,
        &mut MemoryNonceStore::default(),
        &mut MemoryPoolStore::default(),
        31,
    )
    .await
    .unwrap();
    background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 32).await;
    let held = phone.held(
        &p,
        &state_of(&relay, &ids[a], &ms[a]).await.proposals[&p].pczt_hash,
    );
    assert!(held.is_some(), "the phone holds its added nonce");

    tap(
        &relay,
        &ids[c],
        &ms[c],
        p,
        &mut MemoryNonceStore::default(),
        &mut MemoryPoolStore::default(),
        33,
    )
    .await
    .unwrap();
    let before = log_len(&relay, &ids[a], &ms[a]).await;
    assert!(
        background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 34)
            .await
            .is_empty(),
        "another waiting round never makes the phone replace its nonce"
    );
    assert_eq!(log_len(&relay, &ids[a], &ms[a]).await, before);
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    assert_eq!(phone.held(&p, &state.proposals[&p].pczt_hash), held);

    let q = propose(&relay, &ids[a], &ms[a], 2).await;
    tap(&relay, &ids[a], &ms[a], q, &mut phone, &mut pools[a], 35)
        .await
        .unwrap();
    tap(
        &relay,
        &ids[b],
        &ms[b],
        q,
        &mut MemoryNonceStore::default(),
        &mut MemoryPoolStore::default(),
        36,
    )
    .await
    .unwrap();
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let prop = &state.proposals[&q];
    let pczt = pczt::Pczt::parse(&prop.pczt).unwrap();
    let key_package = ms[a].key_package().unwrap();
    let keys = ms[a].vault_keys().unwrap();
    let expected = zafe_core::node::expectations(
        &nu6_3_network(),
        &[],
        TIP,
        ms[a].descriptor.proposal_expiry_blocks,
    )
    .unwrap();
    let (unposted, _) = Member {
        identifier: *key_package.identifier(),
        key_package: &key_package,
        vault_fvk: keys.fvk(),
    }
    .approve(q, &pczt, &expected, &mut phone, &mut rng(37))
    .unwrap();
    assert_eq!(
        background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 38).await,
        vec![q]
    );
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let posted: Vec<Vec<u8>> = unposted
        .commitments
        .iter()
        .map(|c| c.serialize().unwrap())
        .collect();
    assert_eq!(
        state.proposals[&q].approvals[&me], posted,
        "an add whose post failed is posted again byte for byte, never replaced"
    );
}

#[tokio::test]
async fn the_phone_rule_is_bounded_by_the_cap() {
    let (relay, ids, ms, mut pools) = one_tap_vault().await;
    let (a, b) = (0, 1);
    let me = ids[a].public().sig_pk;
    let p = propose(&relay, &ids[a], &ms[a], 1).await;
    let mut phone = MemoryNonceStore::default();
    tap(&relay, &ids[a], &ms[a], p, &mut phone, &mut pools[a], 40)
        .await
        .unwrap();
    for round in 0..6u64 {
        interactive_revote(&relay, &ids[b], &ms[b], p, 41 + round).await;
        background(
            &relay,
            &ids[a],
            &ms[a],
            &mut phone,
            &mut pools[a],
            50 + round,
        )
        .await;
    }
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    assert_eq!(
        state.proposals[&p].charged_approvals(&me),
        1,
        "a co-signer voting in a loop makes the phone add once; the rest are free"
    );

    let q = propose(&relay, &ids[a], &ms[a], 2).await;
    for round in 0..approval_cap(2) as u64 {
        interactive_revote(&relay, &ids[a], &ms[a], q, 60 + round).await;
    }
    let tapped = tap(&relay, &ids[a], &ms[a], q, &mut phone, &mut pools[a], 70)
        .await
        .unwrap();
    assert!(tapped.signed);
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    assert_eq!(state.proposals[&q].charged_approvals(&me), approval_cap(2));
    for round in 0..=approval_cap(2) as u64 {
        interactive_revote(&relay, &ids[b], &ms[b], q, 71 + round).await;
    }
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let waiting = state.proposals[&q].rounds.last().unwrap();
    assert!(
        !waiting.dead && !waiting.sealed(2) && !waiting.holds(&me),
        "the co-signer's approval waits in a live round"
    );
    let before = log_len(&relay, &ids[a], &ms[a]).await;
    assert!(
        !background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 72)
            .await
            .contains(&q),
        "past the cap the phone adds nothing"
    );
    let tapped = tap(&relay, &ids[a], &ms[a], q, &mut phone, &mut pools[a], 73)
        .await
        .expect("a tap past the cap keeps today's answer");
    assert!(tapped.signed);
    assert_eq!(log_len(&relay, &ids[a], &ms[a]).await, before);
}

async fn sealed_with_computer<C: Computer>() -> (
    RelayClient,
    Vec<Identity>,
    Vec<VaultMaterial>,
    C,
    MemoryNonceStore,
    ProposalId,
) {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let (a, c) = (0, 2);
    let computer = C::new(&ms[c]);
    let own = computer.client(&relay);
    let p = propose(&relay, &ids[a], &ms[a], 1).await;
    let mut phone = MemoryNonceStore::default();
    tap(
        &relay,
        &ids[a],
        &ms[a],
        p,
        &mut phone,
        &mut MemoryPoolStore::default(),
        80,
    )
    .await
    .unwrap();
    let (mut nonces, mut pool) = computer.stores();
    tap(&own, &ids[c], &ms[c], p, &mut nonces, &mut pool, 81)
        .await
        .unwrap();
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    assert!(state.proposals[&p].rounds[0].sealed(2));
    (relay, ids, ms, computer, phone, p)
}

async fn lost_unreleased_approves_again_once<C: Computer>() {
    let (relay, ids, ms, computer, mut phone, p) = sealed_with_computer::<C>().await;
    let (a, c) = (0, 2);
    let own = computer.client(&relay);
    computer.lose();
    let (mut nonces, mut pool) = computer.stores();
    assert_eq!(
        background(&own, &ids[c], &ms[c], &mut nonces, &mut pool, 82).await,
        vec![p],
        "the computer approves again without a tap"
    );
    assert!(
        background(&own, &ids[c], &ms[c], &mut nonces, &mut pool, 83)
            .await
            .is_empty(),
        "once"
    );
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let prop = &state.proposals[&p];
    let computer_pk = ids[c].public().sig_pk;
    assert!(prop.rounds[0].dead && prop.rounds[0].ended_by == Some(computer_pk));
    assert_eq!(prop.charged_approvals(&computer_pk), 2, "charged as usual");

    assert_eq!(
        background(
            &relay,
            &ids[a],
            &ms[a],
            &mut phone,
            &mut MemoryPoolStore::default(),
            84
        )
        .await,
        vec![p],
        "the phone follows its dead round, free"
    );
    let request = lead(
        &relay,
        &ids[a],
        &ms[a],
        p,
        "lost",
        &mut phone,
        &mut MemoryPoolStore::default(),
    )
    .await;
    let theirs = sign(&relay, &ids[a], &ms[a], &request, &mut phone).await;
    let mine = sign(&own, &ids[c], &ms[c], &request, &mut nonces).await;
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    aggregates(
        &state,
        &ms[a],
        &request,
        &[(&ms[a], theirs), (&ms[c], mine)],
    );
}

#[tokio::test]
async fn a_computer_that_lost_an_unreleased_nonce_approves_again_once() {
    lost_unreleased_approves_again_once::<Session>().await;
    lost_unreleased_approves_again_once::<Anchored>().await;
}

async fn released_then_lost<C: Computer>() -> (
    RelayClient,
    Vec<Identity>,
    Vec<VaultMaterial>,
    C,
    ProposalId,
) {
    let (relay, ids, ms, computer, mut phone, p) = sealed_with_computer::<C>().await;
    let (a, c) = (0, 2);
    let own = computer.client(&relay);
    lead(
        &relay,
        &ids[a],
        &ms[a],
        p,
        "released",
        &mut phone,
        &mut MemoryPoolStore::default(),
    )
    .await;
    let (mut nonces, _) = computer.stores();
    let report = respond(
        &own,
        &ids[c],
        &ms[c],
        &nu6_3_network(),
        TIP,
        &mut nonces,
        &mut rng(85),
    )
    .await
    .unwrap();
    assert_eq!(report.answered, vec![p], "{:?}", report.skipped);
    computer.lose();
    (relay, ids, ms, computer, p)
}

async fn released_never_reapproved<C: Computer>() {
    let (relay, ids, ms, computer, p) = released_then_lost::<C>().await;
    let c = 2;
    let own = computer.client(&relay);
    let before = log_len(&relay, &ids[c], &ms[c]).await;
    let (mut nonces, mut pool) = computer.stores();
    assert!(
        background(&own, &ids[c], &ms[c], &mut nonces, &mut pool, 86)
            .await
            .is_empty(),
        "a share left for this round: no automatic approval"
    );
    assert_eq!(log_len(&relay, &ids[c], &ms[c]).await, before);
    let state = state_of(&relay, &ids[c], &ms[c]).await;
    assert!(state.proposals[&p].rounds[0].sealed(2) && !state.proposals[&p].rounds[0].dead);
}

#[tokio::test]
async fn a_released_nonce_is_never_reapproved_automatically() {
    released_never_reapproved::<Session>().await;
    released_never_reapproved::<Anchored>().await;
}

async fn reject_refused_after_release<C: Computer>() {
    let (relay, ids, ms, computer, p) = released_then_lost::<C>().await;
    let c = 2;
    let own = computer.client(&relay);
    let (mut nonces, pool) = computer.stores();
    let refused = reject(&own, &ids[c], &ms[c], p, &mut nonces, &pool, &mut rng(87)).await;
    assert!(
        matches!(refused, Err(NodeError::AlreadySigned)),
        "{refused:?}"
    );
}

#[tokio::test]
async fn guard_reject_stays_refused_after_a_lost_released_nonce() {
    reject_refused_after_release::<Session>().await;
    reject_refused_after_release::<Anchored>().await;
}

const VAULT: [u8; 16] = [7; 16];
const SEEDS: &[u8] = b"identity seeds";
const P1: ProposalId = [1; 16];
const H: [u8; 32] = [3; 32];

fn raw_nonces(seed: u64) -> SigningNonces {
    let mut one = [0u8; 32];
    one[0] = 1;
    let share = SigningShare::deserialize(&one).unwrap();
    SigningNonces::new(&share, &mut rng(seed))
}

fn commitment(n: &SigningNonces) -> Vec<u8> {
    n.commitments().serialize().unwrap()
}

struct Desk {
    dir: tempfile::TempDir,
    clock: ManualSleepClock,
    store: Arc<SessionStore>,
}

impl Desk {
    fn new() -> Self {
        let clock = ManualSleepClock::default();
        Self {
            dir: tempfile::tempdir().unwrap(),
            store: SessionStore::new(Arc::new(clock.clone())),
            clock,
        }
    }

    fn stores(&self) -> (SessionNonces, SessionPool) {
        let key = || NonceKey::derive(SEEDS, &VAULT);
        self.store.scope(
            VAULT,
            SEEDS,
            FileNonceStore::new(self.dir.path().join("nonces"), key()),
            FilePoolStore::new(self.dir.path().join("pool"), key()),
        )
    }

    fn holding(&self) -> (SessionNonces, SessionPool, Vec<u8>, Vec<u8>) {
        let (mut nonces, mut pool) = self.stores();
        let (interactive, pooled) = (raw_nonces(1), raw_nonces(2));
        let (mine, pooled_c) = (commitment(&interactive), commitment(&pooled));
        nonces.put(P1, H, vec![interactive], None).unwrap();
        pool.put_batch(vec![(pooled_c.clone(), pooled)]).unwrap();
        nonces.settle_destroyed(10);
        assert!(nonces.contains(&P1, &H) && pool.contains(&pooled_c));
        assert!(
            !nonces.claimed(&P1, &H, 11),
            "settled: a later proposal is known"
        );
        (nonces, pool, mine, pooled_c)
    }
}

#[test]
fn a_wipe_before_suspend_leaves_nothing_to_resume() {
    let desk = Desk::new();
    let (mut nonces, mut pool, mine, pooled) = desk.holding();
    desk.store.wipe();
    assert!(!nonces.contains(&P1, &H) && nonces.held(&P1, &H).is_none());
    assert!(!pool.contains(&pooled) && pool.reset_needed(std::slice::from_ref(&pooled)));
    assert!(nonces.take(&P1, &H).is_none());
    assert!(pool
        .take_batch(&P1, &H, std::slice::from_ref(&pooled))
        .is_none());
    assert!(
        nonces.claimed(&P1, &H, 11),
        "a wipe fails closed for reject"
    );
    assert!(
        nonces.lost_unreleased(&P1, &H, std::slice::from_ref(&mine)),
        "a wiped nonce never signed: approving again may be automatic"
    );
    let (mut during, mut during_pool) = desk.stores();
    assert!(during.put(P1, H, vec![raw_nonces(3)], None).is_err());
    assert!(during_pool
        .put_batch(vec![(commitment(&raw_nonces(4)), raw_nonces(4))])
        .is_err());

    desk.store.unseal_after_wake();
    let (mut woken, mut woken_pool) = desk.stores();
    assert!(!woken.contains(&P1, &H) && !woken_pool.contains(&pooled));
    assert!(nonces.put(P1, H, vec![raw_nonces(5)], None).is_err());
    assert!(during.put(P1, H, vec![raw_nonces(6)], None).is_err());
    let fresh = raw_nonces(7);
    let fresh_c = commitment(&fresh);
    woken.put(P1, H, vec![raw_nonces(8)], None).unwrap();
    woken_pool
        .put_batch(vec![(fresh_c.clone(), fresh)])
        .unwrap();
    assert!(woken.take(&P1, &H).is_some());
    assert!(woken_pool.take_batch(&P1, &H, &[fresh_c]).is_some());
    assert!(during_pool.take_batch(&P1, &H, &[pooled]).is_none());
}

#[test]
fn a_put_racing_the_wipe_is_refused() {
    let desk = Desk::new();
    let (mut began, mut began_pool) = desk.stores();
    desk.store.wipe();
    desk.store.unseal_after_wake();
    assert!(
        began.put(P1, H, vec![raw_nonces(1)], None).is_err(),
        "nonces made before the wipe never enter the store"
    );
    assert!(began_pool
        .put_batch(vec![(commitment(&raw_nonces(2)), raw_nonces(2))])
        .is_err());

    let (mut began, mut began_pool) = desk.stores();
    desk.clock.sleep(30 * 1_000_000_000);
    assert!(
        began.put(P1, H, vec![raw_nonces(3)], None).is_err(),
        "nor do nonces made before an unannounced sleep"
    );
    assert!(began_pool
        .put_batch(vec![(commitment(&raw_nonces(4)), raw_nonces(4))])
        .is_err());

    let (mut now, _) = desk.stores();
    now.put(P1, H, vec![raw_nonces(5)], None).unwrap();
    desk.clock.fail();
    let (mut blind, _) = desk.stores();
    assert!(
        blind.put(P1, H, vec![raw_nonces(6)], None).is_err(),
        "no sleep clock, no nonce"
    );
    assert!(!now.contains(&P1, &H));
}

#[tokio::test]
async fn a_top_up_racing_the_wipe_publishes_nothing() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let c = 1;
    let computer = Session::new(&ms[c]);
    let own = computer.client(&relay);
    let (_, mut began) = computer.stores();
    computer.lose();
    let before = log_len(&relay, &ids[c], &ms[c]).await;
    assert!(
        top_up_pool(&own, &ids[c], &ms[c], &mut began, false, None, &mut rng(90))
            .await
            .is_err()
    );
    assert_eq!(log_len(&relay, &ids[c], &ms[c]).await, before);
}

#[test]
fn the_sleep_backstop_destroys_a_nonce_put_before_a_sleep() {
    let desk = Desk::new();
    let (mut nonces, pool, mine, pooled) = desk.holding();
    desk.clock.sleep(SLEEP_JITTER);
    assert!(
        nonces.contains(&P1, &H) && pool.contains(&pooled),
        "clock jitter is not a sleep"
    );
    desk.clock.sleep(30 * 1_000_000_000);
    assert!(nonces.take(&P1, &H).is_none(), "no wipe ran, the clock did");
    assert!(!pool.contains(&pooled) && pool.reset_needed(std::slice::from_ref(&pooled)));
    assert!(
        nonces.claimed(&P1, &H, 11),
        "a sleep fails closed for reject"
    );
    assert!(nonces.lost_unreleased(&P1, &H, std::slice::from_ref(&mine)));
}

const SLEEP_JITTER: u64 = 1_000_000;

#[test]
fn a_taken_nonce_is_released_for_good() {
    let desk = Desk::new();
    let (mut nonces, _, mine, _) = desk.holding();
    assert!(nonces.take(&P1, &H).is_some());
    desk.store.wipe();
    desk.store.unseal_after_wake();
    let (fresh, _) = desk.stores();
    assert!(
        !fresh.lost_unreleased(&P1, &H, std::slice::from_ref(&mine)),
        "the release mark is on disk, so it outlives the wipe"
    );
    let clock = ManualSleepClock::default();
    let restarted = Desk {
        dir: desk.dir,
        store: SessionStore::new(Arc::new(clock.clone())),
        clock,
    };
    let (after_quit, _) = restarted.stores();
    assert!(!after_quit.lost_unreleased(&P1, &H, std::slice::from_ref(&mine)));
    assert!(
        after_quit.claimed(&P1, &H, 11),
        "a new process knows nothing before it settles"
    );
}

async fn added_then_lost<C: Computer>() {
    let (relay, ids, ms, _) = vault(2, 3, false).await;
    let (a, b) = (0, 1);
    let computer = C::new(&ms[a]);
    let own = computer.client(&relay);
    let (mut nonces, mut pool) = computer.stores();
    top_up_pool(&own, &ids[a], &ms[a], &mut pool, false, None, &mut rng(100))
        .await
        .unwrap();
    for i in [1, 2] {
        top_up_pool(
            &relay,
            &ids[i],
            &ms[i],
            &mut MemoryPoolStore::default(),
            false,
            None,
            &mut rng(100 + i as u64),
        )
        .await
        .unwrap();
    }
    let p = propose(&relay, &ids[b], &ms[b], 1).await;
    assert!(
        tap(&own, &ids[a], &ms[a], p, &mut nonces, &mut pool, 103)
            .await
            .unwrap()
            .signed
    );
    let mut phone = MemoryNonceStore::default();
    tap(
        &relay,
        &ids[b],
        &ms[b],
        p,
        &mut phone,
        &mut MemoryPoolStore::default(),
        104,
    )
    .await
    .unwrap();
    state_of(&own, &ids[a], &ms[a]).await;
    assert_eq!(
        background(&own, &ids[a], &ms[a], &mut nonces, &mut pool, 105).await,
        vec![p],
        "the computer adds commitments and seals the round"
    );
    computer.lose();
    let (mut nonces, mut pool) = computer.stores();
    let before = log_len(&relay, &ids[a], &ms[a]).await;
    assert_eq!(
        background(&own, &ids[a], &ms[a], &mut nonces, &mut pool, 106).await,
        vec![p]
    );
    assert_eq!(
        log_len(&relay, &ids[a], &ms[a]).await,
        before + 1,
        "the lost add is approved again, logged"
    );
    assert!(
        background(&own, &ids[a], &ms[a], &mut nonces, &mut pool, 107)
            .await
            .is_empty()
    );
    let me = ids[a].public().sig_pk;
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    assert_eq!(state.proposals[&p].charged_approvals(&me), 2);
    assert_eq!(
        background(
            &relay,
            &ids[b],
            &ms[b],
            &mut phone,
            &mut MemoryPoolStore::default(),
            108
        )
        .await,
        vec![p]
    );
    let request = lead(
        &relay,
        &ids[b],
        &ms[b],
        p,
        "added-lost",
        &mut phone,
        &mut MemoryPoolStore::default(),
    )
    .await;
    let theirs = sign(&relay, &ids[b], &ms[b], &request, &mut phone).await;
    let mine = sign(&own, &ids[a], &ms[a], &request, &mut nonces).await;
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    aggregates(
        &state,
        &ms[a],
        &request,
        &[(&ms[b], theirs), (&ms[a], mine)],
    );
}

#[tokio::test]
async fn a_computer_that_lost_its_added_commitments_approves_again() {
    added_then_lost::<Session>().await;
    added_then_lost::<Anchored>().await;
}

async fn leader_lost<C: Computer>() {
    let (relay, ids, ms, computer, mut phone, p) = sealed_with_computer::<C>().await;
    let (a, c) = (0, 2);
    let own = computer.client(&relay);
    computer.lose();
    let (mut nonces, mut pool) = computer.stores();
    let asked = request_signatures(
        &own,
        &ids[c],
        &ms[c],
        &nu6_3_network(),
        &view(),
        p,
        &BTreeSet::new(),
        &silent("leader-lost"),
        &mut nonces,
        &mut pool,
        &mut rng(110),
    )
    .await;
    assert!(
        matches!(asked, Err(NodeError::NotReady(_))),
        "{:?}",
        asked.err()
    );
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let prop = &state.proposals[&p];
    let computer_pk = ids[c].public().sig_pk;
    assert!(prop.rounds[0].dead && prop.rounds[0].ended_by == Some(computer_pk));
    assert_eq!(prop.charged_approvals(&computer_pk), 2);
    let report = respond(
        &relay,
        &ids[a],
        &ms[a],
        &nu6_3_network(),
        TIP,
        &mut phone,
        &mut rng(111),
    )
    .await
    .unwrap();
    assert!(
        report.answered.is_empty(),
        "the leader never asked a round it can't sign"
    );
    background(
        &relay,
        &ids[a],
        &ms[a],
        &mut phone,
        &mut MemoryPoolStore::default(),
        112,
    )
    .await;
    let request = lead(
        &own,
        &ids[c],
        &ms[c],
        p,
        "leader-lost-2",
        &mut nonces,
        &mut pool,
    )
    .await;
    let theirs = sign(&relay, &ids[a], &ms[a], &request, &mut phone).await;
    let mine = sign(&own, &ids[c], &ms[c], &request, &mut nonces).await;
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    aggregates(
        &state,
        &ms[a],
        &request,
        &[(&ms[a], theirs), (&ms[c], mine)],
    );
}

#[tokio::test]
async fn a_leader_that_lost_its_nonce_approves_again_before_asking() {
    leader_lost::<Session>().await;
    leader_lost::<Anchored>().await;
}

fn marks_files(dir: &std::path::Path) -> Vec<std::path::PathBuf> {
    std::fs::read_dir(dir.join("nonces"))
        .unwrap()
        .filter_map(Result::ok)
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x == "marks"))
        .collect()
}

async fn unreadable_marks<C: Computer>() {
    let (relay, ids, ms, computer, _, _) = sealed_with_computer::<C>().await;
    let c = 2;
    let own = computer.client(&relay);
    let files = marks_files(computer.dir());
    assert!(!files.is_empty());
    for file in files {
        std::fs::write(file, b"\x01\x00garbage").unwrap();
    }
    computer.lose();
    let (mut nonces, mut pool) = computer.stores();
    let before = log_len(&relay, &ids[c], &ms[c]).await;
    assert!(
        background(&own, &ids[c], &ms[c], &mut nonces, &mut pool, 120)
            .await
            .is_empty(),
        "unreadable marks prove nothing: no automatic approval"
    );
    assert_eq!(log_len(&relay, &ids[c], &ms[c]).await, before);
}

#[tokio::test]
async fn unreadable_marks_never_automate() {
    unreadable_marks::<Session>().await;
    unreadable_marks::<Anchored>().await;
}

async fn rolled_back_mark<C: Computer>() {
    let (relay, ids, ms, computer, mut phone, p) = sealed_with_computer::<C>().await;
    let (a, c) = (0, 2);
    let own = computer.client(&relay);
    let made_only: Vec<(std::path::PathBuf, Vec<u8>)> = marks_files(computer.dir())
        .into_iter()
        .map(|f| {
            let bytes = std::fs::read(&f).unwrap();
            (f, bytes)
        })
        .collect();
    let first = lead(
        &relay,
        &ids[a],
        &ms[a],
        p,
        "rolled-back",
        &mut phone,
        &mut MemoryPoolStore::default(),
    )
    .await;
    let (mut nonces, _) = computer.stores();
    let report = respond(
        &own,
        &ids[c],
        &ms[c],
        &nu6_3_network(),
        TIP,
        &mut nonces,
        &mut rng(130),
    )
    .await
    .unwrap();
    assert_eq!(report.answered, vec![p]);
    let computer_pk = ids[c].public().sig_pk;
    let signed_with =
        state_of(&relay, &ids[a], &ms[a]).await.proposals[&p].approvals[&computer_pk].clone();
    for (file, bytes) in &made_only {
        std::fs::write(file, bytes).unwrap();
    }
    computer.lose();
    let (mut nonces, mut pool) = computer.stores();
    assert_eq!(
        background(&own, &ids[c], &ms[c], &mut nonces, &mut pool, 131).await,
        vec![p],
        "a rolled-back mark lets the computer approve again"
    );
    assert!(
        background(&own, &ids[c], &ms[c], &mut nonces, &mut pool, 132)
            .await
            .is_empty()
    );
    let state = state_of(&relay, &ids[a], &ms[a]).await;
    let prop = &state.proposals[&p];
    assert_ne!(
        prop.approvals[&computer_pk], signed_with,
        "the new approval is a fresh nonce"
    );
    assert_eq!(
        prop.charged_approvals(&computer_pk),
        2,
        "charged, so bounded by the cap"
    );
    let again = sign_own_shares(
        &own,
        &ids[c],
        &ms[c],
        &nu6_3_network(),
        TIP,
        &first,
        &mut nonces,
    )
    .await;
    assert!(
        again.is_err(),
        "the released round never signs twice: {again:?}"
    );
}

#[tokio::test]
async fn a_rolled_back_release_mark_costs_one_fresh_approval_and_never_a_reuse() {
    rolled_back_mark::<Session>().await;
    rolled_back_mark::<Anchored>().await;
}

#[tokio::test]
async fn a_tap_keeps_its_answer_when_the_add_cannot_run() {
    let (relay, ids, ms, mut pools) = one_tap_vault().await;
    let (a, b) = (0, 1);
    let p = propose(&relay, &ids[a], &ms[a], 1).await;
    let mut phone = MemoryNonceStore::default();
    tap(&relay, &ids[a], &ms[a], p, &mut phone, &mut pools[a], 140)
        .await
        .unwrap();
    tap(
        &relay,
        &ids[b],
        &ms[b],
        p,
        &mut MemoryNonceStore::default(),
        &mut MemoryPoolStore::default(),
        141,
    )
    .await
    .unwrap();
    let behind = ChainView {
        tip: TIP - 100,
        spends: Vec::new(),
        dropped: Vec::new(),
        settled: true,
    };
    let before = log_len(&relay, &ids[a], &ms[a]).await;
    let tapped = approve(
        &relay,
        &ids[a],
        &ms[a],
        &nu6_3_network(),
        &behind,
        p,
        &mut phone,
        &mut pools[a],
        &mut rng(142),
    )
    .await
    .expect("the vote stands: a tap never shows the add's error");
    assert!(tapped.signed);
    assert_eq!(log_len(&relay, &ids[a], &ms[a]).await, before);
    assert_eq!(
        background(&relay, &ids[a], &ms[a], &mut phone, &mut pools[a], 143).await,
        vec![p],
        "the background adds once the phone is synced"
    );
}

#[tokio::test]
async fn a_computer_that_may_not_publish_retires_its_pool_and_adds_none() {
    let (relay, ids, ms, _) = vault(2, 2, false).await;
    let c = 1;
    let computer = Session::new(&ms[c]);
    let own = computer.client(&relay);
    let (_, pool) = computer.stores();
    let mut pool = zafe_core::signing_store::Pool::Session(pool, true);
    let published = top_up_pool(&own, &ids[c], &ms[c], &mut pool, false, None, &mut rng(20))
        .await
        .unwrap();
    assert!(published > 0);

    computer.lose();
    let (_, pool) = computer.stores();
    let mut pool = zafe_core::signing_store::Pool::Session(pool, false);
    let added = top_up_pool(&own, &ids[c], &ms[c], &mut pool, false, None, &mut rng(21))
        .await
        .unwrap();
    assert_eq!(added, 0);
    let state = state_of(&own, &ids[c], &ms[c]).await;
    assert_eq!(
        state
            .pools
            .get(&ids[c].public().sig_pk)
            .map_or(0, |p| p.available()),
        0,
        "the lost pool is reset and nothing new is published"
    );
}
