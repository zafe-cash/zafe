use rand::{rngs::StdRng, SeedableRng};
use zafe_core::log_cache::{LogCache, LogCacheError};
use zafe_proto::{log::GENESIS_PREV_HASH, Identity, LogEntry, LogKey};

const MAILBOX: [u8; 16] = [7; 16];

fn entries(n: u64) -> Vec<LogEntry> {
    let mut rng = StdRng::seed_from_u64(1);
    let id = Identity::generate(&mut rng);
    let key = LogKey::generate(0, &mut rng);
    let mut prev = GENESIS_PREV_HASH;
    (0..n)
        .map(|i| {
            let e = LogEntry::create(&id, &key, MAILBOX, i, prev, b"event", &mut rng).unwrap();
            prev = e.hash().unwrap();
            e
        })
        .collect()
}

#[test]
fn a_copy_round_trips_and_never_shrinks() {
    let dir = tempfile::tempdir().unwrap();
    let cache = LogCache::in_dir(dir.path().join("log"));
    assert!(
        cache.read(&MAILBOX).unwrap().is_empty(),
        "no file: no anchor"
    );
    let all = entries(5);
    assert!(cache.write(&MAILBOX, &all[..3]).unwrap());
    assert_eq!(cache.read(&MAILBOX).unwrap(), all[..3]);
    assert!(cache.write(&MAILBOX, &all).unwrap());
    assert!(!cache.write(&MAILBOX, &all[..4]).unwrap());
    assert!(!cache.write(&MAILBOX, &all).unwrap());
    assert_eq!(cache.read(&MAILBOX).unwrap(), all);
    assert!(cache.read(&[8; 16]).unwrap().is_empty());
    let names: Vec<_> = std::fs::read_dir(cache.dir())
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    assert_eq!(names.len(), 2, "{names:?}");
    cache.remove(&MAILBOX);
    assert!(cache.read(&MAILBOX).unwrap().is_empty());
}

fn file(cache: &LogCache, ending: &str) -> std::path::PathBuf {
    cache
        .dir()
        .join(format!("{}.{ending}", hex::encode(MAILBOX)))
}

fn is_damaged(cache: &LogCache) -> bool {
    matches!(cache.read(&MAILBOX), Err(LogCacheError::Damaged))
}

fn harm(path: &std::path::Path, how: &str) {
    let mut bytes = std::fs::read(path).unwrap();
    match how {
        "cut" => bytes.truncate(bytes.len() / 2),
        "emptied" => bytes.clear(),
        "gone" => return std::fs::remove_file(path).unwrap(),
        _ => panic!("{how}"),
    }
    std::fs::write(path, bytes).unwrap();
}

#[test]
fn a_damaged_or_missing_copy_is_never_an_empty_one() {
    for how in ["cut", "emptied", "gone"] {
        let dir = tempfile::tempdir().unwrap();
        let cache = LogCache::in_dir(dir.path());
        let all = entries(4);
        cache.write(&MAILBOX, &all).unwrap();
        harm(&file(&cache, "log"), how);
        assert!(is_damaged(&cache), "{how}");
        assert!(
            matches!(cache.write(&MAILBOX, &all), Err(LogCacheError::Damaged)),
            "{how}"
        );
        let last_seen = cache.remains(&MAILBOX).unwrap().last_seen.unwrap();
        assert_eq!(
            (last_seen.len, last_seen.head),
            (4, all[3].hash().unwrap()),
            "{how}"
        );
        cache.replace(&MAILBOX, &all).unwrap();
        assert_eq!(cache.read(&MAILBOX).unwrap(), all, "{how}");
    }
}

#[test]
fn a_copy_with_an_older_or_no_record_of_its_head_is_whole() {
    let dir = tempfile::tempdir().unwrap();
    let cache = LogCache::in_dir(dir.path());
    let all = entries(4);
    cache.write(&MAILBOX, &all[..2]).unwrap();
    let older = std::fs::read(file(&cache, "head")).unwrap();
    cache.write(&MAILBOX, &all).unwrap();
    std::fs::write(file(&cache, "head"), older).unwrap();
    assert_eq!(cache.read(&MAILBOX).unwrap(), all);
    std::fs::remove_file(file(&cache, "head")).unwrap();
    assert_eq!(cache.read(&MAILBOX).unwrap(), all);
    std::fs::write(file(&cache, "head"), [1]).unwrap();
    assert!(is_damaged(&cache));
}

#[test]
fn an_older_copy_put_back_does_not_pass_for_the_last_one() {
    let dir = tempfile::tempdir().unwrap();
    let cache = LogCache::in_dir(dir.path());
    let all = entries(4);
    cache.write(&MAILBOX, &all[..2]).unwrap();
    let older = std::fs::read(file(&cache, "log")).unwrap();
    cache.write(&MAILBOX, &all).unwrap();
    std::fs::write(file(&cache, "log"), older).unwrap();
    assert!(is_damaged(&cache));
    cache.mend(&MAILBOX, &all[..3]).unwrap();
    assert!(is_damaged(&cache));
    assert_eq!(cache.remains(&MAILBOX).unwrap().entries, all[..3]);
    cache.mend(&MAILBOX, &all).unwrap();
    assert_eq!(cache.read(&MAILBOX).unwrap(), all);
}

#[test]
fn a_newer_apps_copy_is_an_error() {
    let dir = tempfile::tempdir().unwrap();
    let cache = LogCache::in_dir(dir.path());
    cache.write(&MAILBOX, &entries(2)).unwrap();
    let file = file(&cache, "log");
    let mut bytes = std::fs::read(&file).unwrap();
    bytes[..2].copy_from_slice(&99u16.to_le_bytes());
    std::fs::write(&file, &bytes).unwrap();
    let err = cache.read(&MAILBOX).unwrap_err();
    assert!(
        matches!(&err, LogCacheError::UnsupportedVersion(v) if v.is_newer()),
        "{err:?}"
    );
    assert!(cache.write(&MAILBOX, &entries(3)).is_err());
}

#[test]
fn concurrent_writers_never_leave_a_shorter_copy() {
    let dir = tempfile::tempdir().unwrap();
    let cache = LogCache::in_dir(dir.path());
    let all = entries(12);
    std::thread::scope(|s| {
        for n in 1..=12usize {
            let (cache, all) = (&cache, &all);
            s.spawn(move || {
                cache.write(&MAILBOX, &all[..n]).unwrap();
            });
        }
    });
    assert_eq!(cache.read(&MAILBOX).unwrap().len(), 12);
}
