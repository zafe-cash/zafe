use std::{
    path::Path,
    sync::{Arc, Mutex},
};

use rand::{rngs::StdRng, SeedableRng};
use reddsa::frost::redpallas::{keys::SigningShare, round1::SigningNonces};
use zafe_core::{
    anchor::{MemoryCounter, MemorySecret},
    anchored_store::{image_generation, AnchoredNonces, AnchoredPool, AnchoredStore},
    nonce_store::{FileNonceStore, FilePoolStore, NonceKey},
    session::{NonceStore, PoolStore},
};

const VAULT: [u8; 16] = [7; 16];
const SEEDS: &[u8] = b"identity seeds";
const P1: [u8; 16] = [1; 16];
const P2: [u8; 16] = [2; 16];
const H: [u8; 32] = [3; 32];

fn nonces(seed: u64) -> SigningNonces {
    let mut one = [0u8; 32];
    one[0] = 1;
    let share = SigningShare::deserialize(&one).unwrap();
    SigningNonces::new(&share, &mut StdRng::seed_from_u64(seed))
}

fn commitment(n: &SigningNonces) -> Vec<u8> {
    n.commitments().serialize().unwrap()
}

struct Computer {
    dir: tempfile::TempDir,
    counter: MemoryCounter,
    secret: Arc<MemorySecret>,
}

impl Computer {
    fn new() -> Self {
        Self {
            dir: tempfile::tempdir().unwrap(),
            counter: MemoryCounter::new(100, [9; 32]),
            secret: Arc::new(MemorySecret::new([5; 32])),
        }
    }

    fn stores(&self) -> (AnchoredNonces, AnchoredPool) {
        stores_at(self.dir.path(), &self.counter, &self.secret)
    }

    fn settled(&self) -> (AnchoredNonces, AnchoredPool) {
        let (mut nonces, pool) = self.stores();
        nonces.settle_destroyed(0);
        (nonces, pool)
    }

    fn image(&self) -> tempfile::TempDir {
        image_of(self.dir.path())
    }
}

fn stores_at(
    dir: &Path,
    counter: &MemoryCounter,
    secret: &Arc<MemorySecret>,
) -> (AnchoredNonces, AnchoredPool) {
    vault_stores(dir, counter, secret, VAULT, SEEDS)
}

fn vault_stores(
    dir: &Path,
    counter: &MemoryCounter,
    secret: &Arc<MemorySecret>,
    vault: [u8; 16],
    seeds: &[u8],
) -> (AnchoredNonces, AnchoredPool) {
    let key = || NonceKey::derive(seeds, &vault);
    AnchoredStore::new(dir, Arc::new(counter.clone()), secret.clone()).scope(
        vault,
        seeds,
        FileNonceStore::new(dir.join("nonces"), key()),
        FilePoolStore::new(dir.join("pool"), key()),
    )
}

fn image_of(dir: &Path) -> tempfile::TempDir {
    let copy = tempfile::tempdir().unwrap();
    copy_tree(dir, copy.path());
    copy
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

type Images = Arc<Mutex<Vec<(tempfile::TempDir, u64)>>>;

fn capture(computer: &Computer, images: &Images) {
    images
        .lock()
        .unwrap()
        .push((computer.image(), computer.counter.value()));
}

fn observe(computer: &Computer) -> Images {
    let images: Images = Arc::default();
    let (dir, sink) = (computer.dir.path().to_path_buf(), images.clone());
    computer.counter.before_increment(move |value| {
        sink.lock().unwrap().push((image_of(&dir), value));
    });
    let (dir, sink) = (computer.dir.path().to_path_buf(), images.clone());
    computer.counter.after_increment(move |value| {
        sink.lock().unwrap().push((image_of(&dir), value));
    });
    images
}

#[test]
fn a_store_image_is_never_ahead_of_the_counter() {
    let computer = Computer::new();
    let (mut store, mut pool) = computer.settled();
    let images = observe(&computer);

    capture(&computer, &images);
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    capture(&computer, &images);
    let n = nonces(2);
    let c = commitment(&n);
    pool.put_batch(vec![(c.clone(), n)]).unwrap();
    capture(&computer, &images);
    assert!(store.take(&P1, &H).is_some());
    capture(&computer, &images);
    assert!(pool.take_batch(&P2, &H, std::slice::from_ref(&c)).is_some());
    capture(&computer, &images);
    computer.counter.stop_observing();

    let images = std::mem::take(&mut *images.lock().unwrap());
    assert_eq!(
        images.len(),
        13,
        "five boundaries plus both sides of four increments"
    );
    for (image, counter_then) in &images {
        let g = image_generation(image.path()).expect("every image holds a store");
        assert!(
            g <= *counter_then,
            "image at {g}, counter then {counter_then}"
        );
    }

    for bumps in 0..3 {
        for (image, _) in &images {
            let copy = image_of(image.path());
            let (mut restored, mut restored_pool) =
                stores_at(copy.path(), &computer.counter, &computer.secret);
            assert!(
                restored.take(&P1, &H).is_none(),
                "an image restored after {bumps} outside increments never gives the nonce back"
            );
            assert!(restored_pool
                .take_batch(&P2, &H, std::slice::from_ref(&c))
                .is_none());
        }
        computer.counter.bump();
    }
}

#[test]
fn a_crash_between_increment_and_write_destroys() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    let images = observe(&computer);
    assert!(store.take(&P1, &H).is_some());
    computer.counter.stop_observing();
    let (crashed, _) = images.lock().unwrap().remove(1);

    let (mut after_crash, _) = stores_at(crashed.path(), &computer.counter, &computer.secret);
    assert!(after_crash.held(&P1, &H).is_none());
    assert!(after_crash.take(&P1, &H).is_none());
    assert!(
        after_crash.claimed(&P1, &H, 0),
        "a destroyed store can't tell what it signed"
    );
}

#[test]
fn another_process_bumping_the_counter_destroys() {
    let computer = Computer::new();
    let (mut store, mut pool) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    let n = nonces(2);
    let c = commitment(&n);
    pool.put_batch(vec![(c.clone(), n)]).unwrap();
    assert!(!store.claimed(&P1, &H, 0));

    computer.counter.bump();
    assert!(store.held(&P1, &H).is_none());
    assert!(!pool.contains(&c));
    assert!(store.claimed(&P1, &H, 0));
    store.settle_destroyed(5);
    assert!(store.claimed(&P1, &H, 4), "logged before the destroy");
    assert!(!store.claimed(&P1, &H, 5), "logged after it");
}

#[test]
fn a_transient_counter_error_never_destroys() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    store.put(P2, H, vec![nonces(2)], None).unwrap();

    computer.counter.fail_next(3);
    assert!(store.take(&P1, &H).is_none());
    assert!(store.held(&P1, &H).is_none());
    assert!(store.contains(&P1, &H), "unknown means stop");
    assert!(store.held(&P1, &H).is_some(), "the store is still valid");
    assert!(!store.claimed(&P1, &H, 0));

    computer.counter.fail_after_applying_next(1);
    assert!(
        store.take(&P1, &H).is_some(),
        "an increment that applied but went unanswered reads back as g + 1"
    );
    assert!(store.held(&P2, &H).is_some());

    let failed_put = {
        computer.counter.fail_next_increment();
        store.put([8; 16], H, vec![nonces(3)], None)
    };
    assert!(failed_put.is_err());
    assert!(store.held(&[8; 16], &H).is_none());
    assert!(store.held(&P2, &H).is_some());

    let counter = computer.counter.clone();
    computer
        .counter
        .after_increment(move |_| counter.fail_next(2));
    assert!(
        store.take(&P2, &H).is_some(),
        "a busy read-back after the increment is retried"
    );
    computer.counter.stop_observing();
    store.put(P1, H, vec![nonces(4)], None).unwrap();
    assert!(store.held(&P1, &H).is_some(), "still the same store");
}

#[test]
fn a_store_opened_through_another_counter_pair_is_destroyed() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    let image = computer.image();

    let elsewhere = MemoryCounter::new(computer.counter.value(), [9; 32])
        .with_handles([0x0180_0020, 0x0180_0021]);
    let (swapped, _) = stores_at(image.path(), &elsewhere, &computer.secret);
    assert!(
        swapped.held(&P1, &H).is_none(),
        "same install id and value, other handles: the store does not open"
    );
    assert!(swapped.claimed(&P1, &H, 0), "and it fails closed");
    assert!(store.held(&P1, &H).is_some(), "the real store is untouched");
}

#[test]
fn a_fatal_counter_error_stops_without_destroying() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();

    computer.counter.fail_fatally_next(1);
    assert!(store.take(&P1, &H).is_none());
    computer.counter.fail_fatally_next(1);
    assert!(store.contains(&P1, &H), "unknown means stop");
    assert!(store.held(&P1, &H).is_some(), "the store is still valid");
    assert!(!store.claimed(&P1, &H, 0));
    assert!(store.take(&P1, &H).is_some());
}

#[test]
fn discard_keeps_claimed_exact() {
    let computer = Computer::new();
    let (mut store, mut pool) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    store.put(P2, H, vec![nonces(2)], None).unwrap();
    let n = nonces(3);
    let c = commitment(&n);
    pool.put_batch(vec![(c.clone(), n)]).unwrap();

    let before = computer.counter.increments();
    assert!(store.discard(&P1, &H));
    pool.forget(&c);
    assert_eq!(
        computer.counter.increments(),
        before,
        "a discard moves nothing"
    );
    assert!(!store.contains(&P1, &H) && !pool.contains(&c));
    assert!(!store.claimed(&P1, &H, 0));
    assert!(!store.discard(&P1, &H));

    assert!(store.take(&P2, &H).is_some());
    assert!(store.claimed(&P2, &H, 0));
    assert_eq!(computer.counter.increments(), before + 1);
}

#[test]
fn pool_takes_are_claimed_per_proposal() {
    let computer = Computer::new();
    let (store, mut pool) = computer.settled();
    let (a, b) = (nonces(1), nonces(2));
    let (ca, cb) = (commitment(&a), commitment(&b));
    pool.put_batch(vec![(ca.clone(), a), (cb.clone(), b)])
        .unwrap();

    assert!(pool
        .take_batch(&P1, &H, &[ca.clone(), vec![0; 3]])
        .is_none());
    assert!(
        pool.contains(&ca),
        "a batch with a missing nonce takes nothing"
    );
    assert!(!store.claimed(&P1, &H, 0));

    let taken = pool.take_batch(&P1, &H, std::slice::from_ref(&ca)).unwrap();
    assert_eq!(commitment(&taken[0]), ca);
    assert!(store.claimed(&P1, &H, 0));
    assert!(!store.claimed(&P2, &H, 0));
    assert!(!store.claimed(&P1, &[4; 32], 0));
    assert!(pool.contains(&cb));
}

#[test]
fn a_fresh_store_fails_closed_until_settled() {
    let computer = Computer::new();
    let (mut store, _) = computer.stores();
    assert!(store.claimed(&P1, &H, 0));
    store.settle_destroyed(3);
    assert!(store.claimed(&P1, &H, 2));
    assert!(!store.claimed(&P1, &H, 3));
}

#[test]
fn a_cloned_disk_cannot_open_the_store() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();

    let clone = computer.image();
    let other_secret = Arc::new(MemorySecret::new([6; 32]));
    let (cloned, _) = stores_at(clone.path(), &computer.counter, &other_secret);
    assert!(cloned.held(&P1, &H).is_none(), "another wrapping key");

    let clone = computer.image();
    let other_tpm = MemoryCounter::new(computer.counter.value(), [1; 32]);
    let (cloned, _) = stores_at(clone.path(), &other_tpm, &computer.secret);
    assert!(cloned.held(&P1, &H).is_none(), "another install id");

    let clone = computer.image();
    let (same, _) = stores_at(clone.path(), &computer.counter, &computer.secret);
    assert!(same.held(&P1, &H).is_some(), "the same computer reads it");
    assert!(store.held(&P1, &H).is_some());
}

#[test]
fn a_gone_anchor_destroys_the_store() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    computer.counter.remove();
    assert!(store.take(&P1, &H).is_none());
    computer.counter.redefine([2; 32]);
    assert!(store.held(&P1, &H).is_none());
    assert!(store.claimed(&P1, &H, 0));
}

#[test]
fn an_increment_that_did_not_apply_changes_nothing() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    let value = computer.counter.value();
    computer.counter.fail_next_increment();
    assert!(store.take(&P1, &H).is_none());
    assert_eq!(computer.counter.value(), value);
    assert!(store.held(&P1, &H).is_some(), "the store is still valid");
    assert!(!store.claimed(&P1, &H, 0));
    assert!(store.take(&P1, &H).is_some());
}

#[test]
fn read_backs_that_never_answer_destroy_on_the_next_open() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    let counter = computer.counter.clone();
    computer
        .counter
        .after_increment(move |_| counter.fail_next(3));
    assert!(store.take(&P1, &H).is_none());
    computer.counter.stop_observing();
    assert!(
        store.held(&P1, &H).is_none(),
        "the counter moved and the store wasn't written: the next open destroys"
    );
    assert!(store.claimed(&P1, &H, 0));
}

#[test]
fn a_newer_store_version_is_an_error_not_a_destroy() {
    let computer = Computer::new();
    let (mut store, _) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    let file = computer.dir.path().join("signing").join("anchored.bin");
    let mut bytes = std::fs::read(&file).unwrap();
    let newer = u16::from_le_bytes([bytes[0], bytes[1]]) + 1;
    bytes[..2].copy_from_slice(&newer.to_le_bytes());
    std::fs::write(&file, &bytes).unwrap();

    assert!(store.held(&P1, &H).is_none());
    assert!(store.contains(&P1, &H), "unknown means stop");
    let refused = store.put(P2, H, vec![nonces(2)], None).unwrap_err();
    assert!(refused.to_string().contains("not supported"), "{refused}");
    assert_eq!(std::fs::read(&file).unwrap(), bytes, "left as it was");
}

#[test]
fn a_scope_that_wont_decrypt_drops_only_that_vault() {
    let computer = Computer::new();
    let (a, b) = ([10; 16], [11; 16]);
    let open = |vault, seeds: &[u8]| {
        vault_stores(
            computer.dir.path(),
            &computer.counter,
            &computer.secret,
            vault,
            seeds,
        )
    };
    let (mut in_a, _) = open(a, b"seeds a");
    let (mut in_b, _) = open(b, b"seeds b");
    in_a.settle_destroyed(0);
    in_b.settle_destroyed(0);
    in_a.put(P1, H, vec![nonces(1)], None).unwrap();
    in_b.put(P2, H, vec![nonces(2)], None).unwrap();

    let (mut recovered, _) = open(a, b"new seeds a");
    assert!(recovered.held(&P1, &H).is_none());
    assert!(
        recovered.claimed(&P1, &H, 0),
        "the dropped vault fails closed"
    );
    assert!(
        in_b.held(&P2, &H).is_some(),
        "the other vault keeps its nonces"
    );
    assert!(!in_b.claimed(&P2, &H, 0));

    recovered.settle_destroyed(3);
    assert!(recovered.claimed(&P1, &H, 2));
    assert!(!recovered.claimed(&P1, &H, 3));
    recovered.put(P1, [5; 32], vec![nonces(3)], None).unwrap();
    assert!(recovered.take(&P1, &[5; 32]).is_some());
    assert!(in_b.take(&P2, &H).is_some());
    assert!(in_a.held(&P1, &H).is_none(), "the old seeds' scope is gone");
}

#[test]
fn one_snapshot_answers_every_query_without_moving_the_counter() {
    let computer = Computer::new();
    let (mut store, mut pool) = computer.settled();
    let (kept, pooled) = (nonces(1), nonces(2));
    let (kept_c, pooled_c) = (commitment(&kept), commitment(&pooled));
    store.put(P1, H, vec![kept], Some([8; 32])).unwrap();
    pool.put_batch(vec![(pooled_c.clone(), pooled)]).unwrap();
    let (taken_c, dropped_c) = (commitment(&nonces(3)), commitment(&nonces(9)));
    store.put(P2, H, vec![nonces(3)], None).unwrap();
    assert!(store.take(&P2, &H).is_some());
    let dropped = [4; 16];
    store.put(dropped, H, vec![nonces(9)], None).unwrap();
    assert!(store.discard(&dropped, &H));

    let before = computer.counter.increments();
    let mut snapshot = store.snapshot(&pool).unwrap();
    assert_eq!(computer.counter.increments(), before);
    assert_eq!(
        NonceStore::contains(&snapshot, &P1, &H),
        store.contains(&P1, &H)
    );
    assert_eq!(snapshot.held(&P1, &H), store.held(&P1, &H));
    assert_eq!(
        snapshot.held(&P1, &H).unwrap().commitments[0]
            .serialize()
            .unwrap(),
        kept_c
    );
    for (p, at) in [(P1, 0), (P2, 0), (P1, 5)] {
        assert_eq!(snapshot.claimed(&p, &H, at), store.claimed(&p, &H, at));
    }
    assert!(PoolStore::contains(&snapshot, &pooled_c));
    assert!(!snapshot.reset_needed(std::slice::from_ref(&pooled_c)));
    assert!(
        !snapshot.lost_unreleased(&P2, &H, std::slice::from_ref(&taken_c)),
        "a taken nonce was released"
    );
    assert!(
        snapshot.lost_unreleased(&dropped, &H, std::slice::from_ref(&dropped_c)),
        "a discarded nonce never signed"
    );

    assert!(snapshot.put(P2, H, vec![nonces(4)], None).is_err());
    assert!(snapshot.take(&P1, &H).is_none() && !snapshot.discard(&P1, &H));
    assert!(snapshot
        .take_batch(&P1, &H, std::slice::from_ref(&pooled_c))
        .is_none());
    assert!(store.contains(&P1, &H) && pool.contains(&pooled_c));
    assert_eq!(computer.counter.increments(), before);
}

#[test]
fn batch_forgets_take_one_step_and_never_move_the_counter() {
    let computer = Computer::new();
    let (mut store, mut pool) = computer.settled();
    store.put(P1, H, vec![nonces(1)], None).unwrap();
    store.put(P2, H, vec![nonces(2)], None).unwrap();
    let (a, b) = (nonces(3), nonces(4));
    let (ca, cb) = (commitment(&a), commitment(&b));
    pool.put_batch(vec![(ca.clone(), a), (cb.clone(), b)])
        .unwrap();
    let before = computer.counter.increments();

    assert_eq!(store.discard_all(&[(P1, H), ([9; 16], H)]), 1);
    assert!(!store.contains(&P1, &H) && store.contains(&P2, &H));
    assert!(!store.claimed(&P1, &H, 0), "a discard is not a release");
    assert_eq!(pool.forget_all(&[ca.clone(), ca.clone(), vec![1, 2]]), 1);
    assert!(!pool.contains(&ca) && pool.contains(&cb));
    assert_eq!(store.discard_all(&[]), 0);
    assert_eq!(pool.forget_all(&[]), 0);
    assert_eq!(computer.counter.increments(), before);
}

#[test]
fn status_reports_fail_closed_and_a_gone_anchor_as_data() {
    let computer = Computer::new();
    let store = AnchoredStore::new(
        computer.dir.path(),
        Arc::new(computer.counter.clone()),
        computer.secret.clone(),
    );
    let first = store.status().unwrap();
    assert!(
        first.fail_closed,
        "a store that never existed starts fail-closed"
    );
    assert!(!store.gone());

    computer.counter.bump();
    let after = store.status().unwrap();
    assert!(after.fail_closed);
    assert_eq!(after.generation, computer.counter.value());

    computer.counter.remove();
    assert!(store.status().is_err());
    assert!(store.gone());
}
