use std::sync::{
    atomic::{AtomicUsize, Ordering},
    Arc,
};

use axum::{
    extract::State,
    http::{HeaderMap, StatusCode},
    response::IntoResponse,
    routing::get,
    Router,
};
use ed25519_dalek::{Signer, SigningKey};
use sha2::{Digest, Sha256};
use zafe_core::update::{
    self, offer, parse_feed, redirect_target, verify_feed, FeedFile, Platform, UpdateError,
    Version, CHUNK_BYTES,
};
use zafe_proto::version::UPDATE_FEED;

const SCRIPT_KEY: [u8; 32] = [
    0xff, 0xf4, 0x71, 0xad, 0x17, 0xab, 0x5c, 0xa8, 0x0b, 0x6d, 0x36, 0xf9, 0x23, 0x03, 0x0f, 0x9c,
    0xf9, 0xd4, 0xc1, 0x31, 0xc7, 0x32, 0x11, 0x03, 0x1a, 0xf8, 0x73, 0x7a, 0xc1, 0x79, 0x7e, 0xec,
];
const SCRIPT_SIGNATURE: &str = "075002dfd963b2fb430c53791caa72e263f705eb7bebb9622832bff907384b97bb93ba1d32c72c474a8fdfd8c57890cf7d7a0ccba225711eec69b66a1ce24309";
const SCRIPT_FEED: &[u8] = include_bytes!("data/update_feed.json");

fn v(s: &str) -> Version {
    s.parse().unwrap()
}

fn feed_json(
    network: &str,
    sequence: u64,
    version: &str,
    minimum: &str,
    critical: bool,
) -> Vec<u8> {
    format!(
        r#"{{"format":{UPDATE_FEED},"network":"{network}","sequence":{sequence},"expires":{},"version":"{version}","minimum":"{minimum}","critical":{critical},"notes":"https://github.com/zafe-cash/zafe/releases/tag/desktop-v{version}","files":{{"windows-x64":{{"url":"https://github.com/zafe-cash/zafe/releases/download/desktop-v{version}/setup.exe","sha256":"{}","size":10}}}}}}"#,
        sequence + 1000,
        "ab".repeat(32)
    )
    .into_bytes()
}

fn signer() -> SigningKey {
    SigningKey::from_bytes(&[7u8; 32])
}

#[test]
fn a_feed_signed_by_the_release_scripts_verifies() {
    let signature = hex::decode(SCRIPT_SIGNATURE).unwrap();
    let feed = verify_feed(SCRIPT_FEED, &signature, &[SCRIPT_KEY]).unwrap();
    assert_eq!(feed.network, "test");
    assert_eq!(feed.version, v("0.2.0"));
    assert_eq!(feed.expires, 1_772_776_000);
    assert_eq!(update::stale_since(&feed, 1_772_775_999), None);
    assert_eq!(
        update::stale_since(&feed, 1_772_776_000),
        Some(1_772_776_000)
    );
    assert_eq!(feed.files[Platform::WindowsX64.key()].size, 3_000_000);
    let offered = offer(&feed, "test", v("0.1.0"), 0, Some(Platform::WindowsX64))
        .unwrap()
        .unwrap();
    assert!(!offered.required);
    assert_eq!(offered.file.unwrap().size, 3_000_000);
    assert_eq!(
        offer(&feed, "test", v("0.1.0"), 0, Some(Platform::MacosArm64))
            .unwrap()
            .unwrap()
            .file,
        None
    );
}

#[test]
fn a_bad_signature_or_another_key_is_refused() {
    let signature = hex::decode(SCRIPT_SIGNATURE).unwrap();
    let mut changed = SCRIPT_FEED.to_vec();
    let at = changed.iter().position(|b| *b == b'2').unwrap();
    changed[at] = b'9';
    assert_eq!(
        verify_feed(&changed, &signature, &[SCRIPT_KEY]),
        Err(UpdateError::BadSignature)
    );
    let other = signer().verifying_key().to_bytes();
    assert_eq!(
        verify_feed(SCRIPT_FEED, &signature, &[other]),
        Err(UpdateError::BadSignature)
    );
    assert_eq!(
        verify_feed(SCRIPT_FEED, &signature[..63], &[SCRIPT_KEY]),
        Err(UpdateError::BadSignature)
    );
    assert_eq!(
        verify_feed(SCRIPT_FEED, &signature, &[]),
        Err(UpdateError::NoKey)
    );
    assert_eq!(
        verify_feed(SCRIPT_FEED, &signature, &[other, SCRIPT_KEY]).map(|f| f.version),
        Ok(v("0.2.0"))
    );
}

#[test]
fn an_older_or_equal_version_is_never_offered() {
    let key = signer();
    let bytes = feed_json("test", 5, "0.2.0", "0.1.0", false);
    let feed = verify_feed(
        &bytes,
        &key.sign(&bytes).to_bytes(),
        &[key.verifying_key().to_bytes()],
    )
    .unwrap();
    assert_eq!(offer(&feed, "test", v("0.2.0"), 0, None), Ok(None));
    assert_eq!(offer(&feed, "test", v("0.3.0"), 0, None), Ok(None));
    assert_eq!(offer(&feed, "test", v("0.10.0"), 0, None), Ok(None));
    assert!(offer(&feed, "test", v("0.1.9"), 0, None).unwrap().is_some());
}

#[test]
fn a_replayed_older_feed_or_another_network_is_refused() {
    let feed = parse_feed(&feed_json("test", 5, "0.2.0", "0.1.0", false)).unwrap();
    assert_eq!(
        offer(&feed, "test", v("0.1.0"), 6, None),
        Err(UpdateError::OlderFeed { found: 5, seen: 6 })
    );
    assert!(offer(&feed, "test", v("0.1.0"), 5, None).unwrap().is_some());
    assert_eq!(
        offer(&feed, "main", v("0.1.0"), 0, None),
        Err(UpdateError::WrongNetwork {
            expected: "main".into(),
            found: "test".into()
        })
    );
}

#[test]
fn below_the_minimum_or_critical_is_required() {
    let below = parse_feed(&feed_json("main", 1, "1.4.0", "1.2.0", false)).unwrap();
    assert!(
        offer(&below, "main", v("1.1.9"), 0, None)
            .unwrap()
            .unwrap()
            .required
    );
    assert!(
        !offer(&below, "main", v("1.2.0"), 0, None)
            .unwrap()
            .unwrap()
            .required
    );
    let critical = parse_feed(&feed_json("main", 1, "1.4.0", "1.0.0", true)).unwrap();
    assert!(
        offer(&critical, "main", v("1.3.0"), 0, None)
            .unwrap()
            .unwrap()
            .required
    );
}

#[test]
fn feeds_and_versions_are_parsed_strictly() {
    for bad in [
        "1.2",
        "1.2.3.4",
        "01.2.3",
        "1.2.3-rc1",
        "+1.2.3",
        "1..3",
        "a.b.c",
        "",
    ] {
        assert!(bad.parse::<Version>().is_err(), "{bad}");
    }
    assert!(v("0.9.0") < v("0.10.0"));
    let newer = String::from_utf8(feed_json("test", 1, "0.2.0", "0.1.0", false))
        .unwrap()
        .replace(&format!("\"format\":{UPDATE_FEED}"), "\"format\":99");
    assert!(matches!(
        parse_feed(newer.as_bytes()),
        Err(UpdateError::Unsupported(u)) if u.found == 99
    ));
    let plain = String::from_utf8(feed_json("test", 1, "0.2.0", "0.1.0", false))
        .unwrap()
        .replace(
            "https://github.com/zafe-cash/zafe/releases/download",
            "http://x",
        );
    assert!(matches!(
        parse_feed(plain.as_bytes()),
        Err(UpdateError::Malformed(_))
    ));
    let backwards = String::from_utf8(feed_json("test", 1, "0.2.0", "0.1.0", false))
        .unwrap()
        .replace("\"expires\":1001", "\"expires\":1");
    assert!(matches!(
        parse_feed(backwards.as_bytes()),
        Err(UpdateError::Malformed(_))
    ));
    let short = String::from_utf8(feed_json("test", 1, "0.2.0", "0.1.0", false))
        .unwrap()
        .replace(&"ab".repeat(32), "ab");
    assert!(matches!(
        parse_feed(short.as_bytes()),
        Err(UpdateError::Malformed(_))
    ));
}

#[test]
fn redirects_stay_on_https() {
    assert_eq!(
        redirect_target("https://github.com/a/b", "https://objects.example/x?y=1").unwrap(),
        "https://objects.example/x?y=1"
    );
    assert_eq!(
        redirect_target("https://github.com/a/b", "/c").unwrap(),
        "https://github.com/c"
    );
    assert!(redirect_target("https://github.com/a/b", "http://objects.example/x").is_err());
}

#[derive(Clone)]
struct Served {
    body: Arc<Vec<u8>>,
    ranges: bool,
    hits: Arc<AtomicUsize>,
}

async fn serve(State(s): State<Served>, headers: HeaderMap) -> impl IntoResponse {
    s.hits.fetch_add(1, Ordering::SeqCst);
    let range = headers
        .get("range")
        .and_then(|r| r.to_str().ok())
        .and_then(|r| r.strip_prefix("bytes="))
        .and_then(|r| r.split_once('-'))
        .and_then(|(a, b)| Some((a.parse::<usize>().ok()?, b.parse::<usize>().ok()?)));
    match range {
        Some((start, end)) if s.ranges => (
            StatusCode::PARTIAL_CONTENT,
            s.body[start..=end.min(s.body.len() - 1)].to_vec(),
        ),
        _ => (StatusCode::OK, s.body.to_vec()),
    }
}

async fn served(body: Vec<u8>, ranges: bool) -> (String, Arc<AtomicUsize>) {
    let hits = Arc::new(AtomicUsize::new(0));
    let app = Router::new()
        .route("/file", get(serve))
        .route(
            "/away",
            get(|| async { (StatusCode::FOUND, [("location", "/file")]) }),
        )
        .with_state(Served {
            body: Arc::new(body),
            ranges,
            hits: hits.clone(),
        });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    (format!("http://{addr}"), hits)
}

fn sha(body: &[u8]) -> [u8; 32] {
    Sha256::digest(body).into()
}

#[tokio::test]
async fn a_download_comes_in_ranges_and_must_match_the_feed() {
    let body: Vec<u8> = (0..(CHUNK_BYTES * 2 + 1234))
        .map(|i| (i % 251) as u8)
        .collect();
    let (base, hits) = served(body.clone(), true).await;
    let dir = tempfile::tempdir().unwrap();
    let file = FeedFile {
        url: format!("{base}/file"),
        sha256: sha(&body),
        size: body.len() as u64,
    };
    let dest = dir.path().join("setup.exe");
    update::download(&file, &dest).await.unwrap();
    assert_eq!(std::fs::read(&dest).unwrap(), body);
    assert_eq!(hits.load(Ordering::SeqCst), 3);
    drop(update::open_verified(&dest, &file.sha256).unwrap());
    assert_eq!(
        update::open_verified(&dest, &[0; 32]).map(|_| ()),
        Err(UpdateError::HashMismatch)
    );

    let again = update::download(&file, &dest).await;
    assert!(matches!(again, Err(UpdateError::File(_))));

    let wrong = FeedFile {
        sha256: [1; 32],
        ..file.clone()
    };
    let bad = dir.path().join("bad.exe");
    assert_eq!(
        update::download(&wrong, &bad).await,
        Err(UpdateError::HashMismatch)
    );
    assert!(!bad.exists());

    let longer = FeedFile {
        size: body.len() as u64 + 10,
        ..file.clone()
    };
    let short = dir.path().join("short.exe");
    assert!(matches!(
        update::download(&longer, &short).await,
        Err(UpdateError::Download(_))
    ));
    assert!(!short.exists());
}

#[tokio::test]
async fn a_server_without_ranges_still_works_and_plain_http_redirects_are_refused() {
    let body = b"small installer".to_vec();
    let (base, _) = served(body.clone(), false).await;
    let dir = tempfile::tempdir().unwrap();
    let file = FeedFile {
        url: format!("{base}/file"),
        sha256: sha(&body),
        size: body.len() as u64,
    };
    let dest = dir.path().join("zafe.AppImage");
    std::fs::write(&dest, b"old").unwrap();
    update::replace_file(&dest, &file).await.unwrap();
    assert_eq!(std::fs::read(&dest).unwrap(), body);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(
            std::fs::metadata(&dest).unwrap().permissions().mode() & 0o777,
            0o755
        );
    }
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);

    let redirected = FeedFile {
        url: format!("{base}/away"),
        ..file
    };
    let other = dir.path().join("other");
    assert!(matches!(
        update::download(&redirected, &other).await,
        Err(UpdateError::Download(m)) if m.contains("not https")
    ));
}
