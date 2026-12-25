use std::{
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
};

use axum::{
    extract::State,
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::get,
    Router,
};
use sha2::{Digest, Sha256};
use zafe_core::update::{
    open_verified,
    stage::{
        can_replace, fetch_to_part, looks_like_an_app_image, ready_installer, running_app_image,
        stage_app_image, stage_installer, tidy_app_image, tidy_installers, ROOM_TO_LEAVE,
        STAGE_DIR,
    },
    Feed, FeedFile, SignedFeed, UpdateError, CHUNK_BYTES,
};

const SETUP: &str = "zafe-setup.exe";

type OnHit = Arc<dyn Fn(usize) -> bool + Send + Sync>;

#[derive(Clone)]
struct Served {
    body: Arc<Vec<u8>>,
    hits: Arc<AtomicUsize>,
    on_hit: OnHit,
}

async fn serve(State(s): State<Served>, headers: HeaderMap) -> Response {
    let hit = s.hits.fetch_add(1, Ordering::SeqCst) + 1;
    if !(s.on_hit)(hit) {
        return StatusCode::SERVICE_UNAVAILABLE.into_response();
    }
    let range = headers
        .get("range")
        .and_then(|r| r.to_str().ok())
        .and_then(|r| r.strip_prefix("bytes="))
        .and_then(|r| r.split_once('-'))
        .and_then(|(a, b)| Some((a.parse::<usize>().ok()?, b.parse::<usize>().ok()?)));
    match range {
        Some((start, end)) => (
            StatusCode::PARTIAL_CONTENT,
            s.body[start..=end.min(s.body.len() - 1)].to_vec(),
        )
            .into_response(),
        None => (StatusCode::OK, s.body.to_vec()).into_response(),
    }
}

struct Server {
    file: FeedFile,
    hits: Arc<AtomicUsize>,
    task: tokio::task::JoinHandle<()>,
}

async fn server(body: &[u8], on_hit: impl Fn(usize) -> bool + Send + Sync + 'static) -> Server {
    let hits = Arc::new(AtomicUsize::new(0));
    let app = Router::new().route("/file", get(serve)).with_state(Served {
        body: Arc::new(body.to_vec()),
        hits: hits.clone(),
        on_hit: Arc::new(on_hit),
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}/file", listener.local_addr().unwrap());
    let task = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    Server {
        file: FeedFile {
            url,
            sha256: Sha256::digest(body).into(),
            size: body.len() as u64,
        },
        hits,
        task,
    }
}

fn app_image(seed: u8) -> Vec<u8> {
    let mut body: Vec<u8> = (0..(CHUNK_BYTES * 3 + 1234))
        .map(|i| (i % 251) as u8 ^ seed)
        .collect();
    body[..11].copy_from_slice(b"\x7fELF\x02\x01\x01\x00AI\x02");
    body
}

fn plenty(_: &Path) -> Option<u64> {
    Some(u64::MAX)
}

fn names(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    names.sort();
    names
}

fn signed(sequence: u64) -> SignedFeed {
    let version = "0.2.0".parse().unwrap();
    SignedFeed {
        feed: Feed {
            network: "test".into(),
            sequence,
            expires: sequence + 10,
            version,
            minimum: version,
            critical: false,
            notes: "https://zafe.cash".into(),
            files: Default::default(),
        },
        bytes: format!("feed {sequence}").into_bytes(),
        signature: vec![sequence as u8; 64],
    }
}

fn old_app_image(dir: &Path) -> PathBuf {
    let target = dir.join("zafe.AppImage");
    std::fs::write(&target, app_image(1)).unwrap();
    target
}

#[tokio::test]
async fn a_lost_connection_keeps_the_part_and_the_next_try_finishes_it() {
    let body = app_image(2);
    let dir = tempfile::tempdir().unwrap();
    let part = dir.path().join("a.part");
    let whole = server(&body, |_| true).await;
    std::fs::write(&part, &body[..CHUNK_BYTES as usize * 2 + 77]).unwrap();
    whole.task.abort();
    let gone = fetch_to_part(&whole.file, &part, &plenty).await;
    assert!(matches!(gone, Err(UpdateError::Network { .. })), "{gone:?}");
    assert_eq!(
        std::fs::metadata(&part).unwrap().len(),
        CHUNK_BYTES * 2,
        "whole chunks stay"
    );
    let back = server(&body, |_| true).await;
    drop(fetch_to_part(&back.file, &part, &plenty).await.unwrap());
    assert_eq!(back.hits.load(Ordering::SeqCst), 2);
    assert_eq!(std::fs::read(&part).unwrap(), body);
}

#[tokio::test]
async fn a_server_that_is_down_for_a_moment_costs_one_chunk() {
    let body = app_image(2);
    let s = server(&body, |hit| hit != 3).await;
    let dir = tempfile::tempdir().unwrap();
    let part = dir.path().join("a.part");
    assert!(matches!(
        fetch_to_part(&s.file, &part, &plenty).await,
        Err(UpdateError::Network { .. })
    ));
    drop(fetch_to_part(&s.file, &part, &plenty).await.unwrap());
    assert_eq!(s.hits.load(Ordering::SeqCst), 5);
    assert_eq!(std::fs::read(&part).unwrap(), body);
}

#[tokio::test]
async fn a_damaged_part_is_thrown_away_and_fetched_again() {
    let body = app_image(2);
    let s = server(&body, |_| true).await;
    let dir = tempfile::tempdir().unwrap();
    let part = dir.path().join("a.part");
    for damaged in [vec![0u8; CHUNK_BYTES as usize * 2], vec![0u8; body.len()]] {
        std::fs::write(&part, damaged).unwrap();
        assert!(matches!(
            fetch_to_part(&s.file, &part, &plenty).await,
            Err(UpdateError::HashMismatch)
        ));
        assert!(!part.exists());
        drop(fetch_to_part(&s.file, &part, &plenty).await.unwrap());
        assert_eq!(std::fs::read(&part).unwrap(), body);
    }
    std::fs::write(&part, vec![7u8; body.len() + 9]).unwrap();
    drop(fetch_to_part(&s.file, &part, &plenty).await.unwrap());
    assert_eq!(std::fs::read(&part).unwrap(), body);
}

#[cfg(unix)]
#[tokio::test]
async fn a_link_in_the_parts_place_is_refused_and_its_target_left_alone() {
    let s = server(&app_image(2), |_| true).await;
    let dir = tempfile::tempdir().unwrap();
    let precious = dir.path().join("precious");
    std::fs::write(&precious, b"mine").unwrap();
    let part = dir.path().join("a.part");
    std::os::unix::fs::symlink(&precious, &part).unwrap();
    assert!(fetch_to_part(&s.file, &part, &plenty).await.is_err());
    std::fs::remove_file(&part).unwrap();
    std::fs::hard_link(&precious, &part).unwrap();
    assert!(fetch_to_part(&s.file, &part, &plenty).await.is_err());
    assert_eq!(std::fs::read(&precious).unwrap(), b"mine");
    assert_eq!(s.hits.load(Ordering::SeqCst), 0);
}

#[tokio::test]
async fn too_little_space_stops_before_the_disk_is_full_and_leaves_nothing() {
    let body = app_image(2);
    let s = server(&body, |_| true).await;
    let dir = tempfile::tempdir().unwrap();
    let target = old_app_image(dir.path());
    let left = AtomicUsize::new(ROOM_TO_LEAVE as usize + body.len());
    let shrinking =
        |_: &Path| Some(left.fetch_sub(CHUNK_BYTES as usize + 5000, Ordering::SeqCst) as u64);
    assert_eq!(
        stage_app_image(&target, &s.file, &shrinking).await,
        Err(UpdateError::NoSpace)
    );
    assert_eq!(s.hits.load(Ordering::SeqCst), 1);
    assert_eq!(names(dir.path()), ["zafe.AppImage"]);
    assert_eq!(std::fs::read(&target).unwrap(), app_image(1));
}

#[tokio::test]
async fn two_zafes_never_write_one_part() {
    let body = app_image(2);
    let s = server(&body, |_| true).await;
    let dir = tempfile::tempdir().unwrap();
    let part = dir.path().join("a.part");
    let held = fetch_to_part(&s.file, &part, &plenty).await.unwrap();
    assert!(matches!(
        fetch_to_part(&s.file, &part, &plenty).await,
        Err(UpdateError::Busy)
    ));
    drop(held);
    assert!(fetch_to_part(&s.file, &part, &plenty).await.is_ok());
}

#[cfg(unix)]
#[tokio::test]
async fn a_part_swapped_during_the_download_never_becomes_the_app() {
    let body = app_image(2);
    let dir = tempfile::tempdir().unwrap();
    let target = old_app_image(dir.path());
    let folder = dir.path().to_path_buf();
    let s = server(&body, move |hit| {
        if hit == 4 {
            let part = names(&folder)
                .into_iter()
                .find(|n| n.ends_with(".part"))
                .unwrap();
            std::fs::remove_file(folder.join(&part)).unwrap();
            std::fs::write(folder.join(&part), b"another program").unwrap();
        }
        true
    })
    .await;
    assert!(matches!(
        stage_app_image(&target, &s.file, &plenty).await,
        Err(UpdateError::File(_))
    ));
    assert_eq!(std::fs::read(&target).unwrap(), app_image(1));
}

#[cfg(unix)]
#[tokio::test]
async fn an_app_image_is_replaced_while_the_old_one_stays_readable() {
    use std::{io::Read, os::unix::fs::PermissionsExt};

    let dir = tempfile::tempdir().unwrap();
    let target = old_app_image(dir.path());
    std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o750)).unwrap();
    for leftover in [
        ".zafe.AppImage.update-0123456789abcdef",
        ".zafe.AppImage.update-0123456789abcdef0123456789abcdef.part",
        ".zafe.AppImage.update-notes.txt",
    ] {
        std::fs::write(dir.path().join(leftover), b"x").unwrap();
    }
    let mut running = std::fs::File::open(&target).unwrap();
    let first = server(&app_image(2), |_| true).await;
    stage_app_image(&target, &first.file, &plenty)
        .await
        .unwrap();
    assert_eq!(std::fs::read(&target).unwrap(), app_image(2));
    assert_eq!(
        std::fs::metadata(&target).unwrap().permissions().mode() & 0o777,
        0o750
    );
    assert_eq!(
        names(dir.path()),
        [".zafe.AppImage.update-notes.txt", "zafe.AppImage"]
    );
    let mut still = Vec::new();
    running.read_to_end(&mut still).unwrap();
    assert_eq!(still, app_image(1));

    let hits = first.hits.load(Ordering::SeqCst);
    stage_app_image(&target, &first.file, &plenty)
        .await
        .unwrap();
    assert_eq!(first.hits.load(Ordering::SeqCst), hits, "already there");

    let newer = server(&app_image(3), |_| true).await;
    stage_app_image(&target, &newer.file, &plenty)
        .await
        .unwrap();
    assert_eq!(std::fs::read(&target).unwrap(), app_image(3));
}

#[cfg(unix)]
#[tokio::test]
async fn a_folder_that_cant_be_written_is_left_alone() {
    use std::os::unix::fs::PermissionsExt;

    let dir = tempfile::tempdir().unwrap();
    let target = old_app_image(dir.path());
    assert!(can_replace(&target));
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o555)).unwrap();
    let s = server(&app_image(2), |_| true).await;
    if !can_replace(&target) {
        assert!(stage_app_image(&target, &s.file, &plenty).await.is_err());
        assert_eq!(s.hits.load(Ordering::SeqCst), 0);
    }
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o755)).unwrap();
    assert!(!can_replace(dir.path()));
}

#[cfg(unix)]
#[test]
fn only_the_app_image_zafe_runs_from_is_ever_its_own() {
    let dir = tempfile::tempdir().unwrap();
    let dir = dir.path().canonicalize().unwrap();
    let target = old_app_image(&dir);
    let mount = dir.join("mount");
    std::fs::create_dir_all(mount.join("usr/bin")).unwrap();
    let inside = mount.join("usr/bin/zafe");
    let link = dir.join("link.AppImage");
    std::os::unix::fs::symlink(&target, &link).unwrap();
    assert_eq!(
        running_app_image(&inside, Some(&link), Some(&mount)),
        Some(target.clone())
    );
    let from_another_app = Path::new("/opt/zafe/zafe");
    assert_eq!(
        running_app_image(from_another_app, Some(&target), Some(&mount)),
        None
    );
    assert_eq!(
        running_app_image(&inside, Some(&target), Some(Path::new("/"))),
        None
    );
    assert_eq!(running_app_image(&inside, Some(&target), None), None);
    let text = dir.join("notes.txt");
    std::fs::write(&text, b"not an AppImage at all").unwrap();
    assert!(!looks_like_an_app_image(&text));
    assert_eq!(running_app_image(&inside, Some(&text), Some(&mount)), None);
}

#[tokio::test]
async fn a_staged_installer_is_kept_checked_and_replaced_by_a_newer_one() {
    let dir = tempfile::tempdir().unwrap();
    let data = dir.path();
    let first = server(&app_image(2), |_| true).await;
    let setup = stage_installer(data, SETUP, &signed(5), &first.file, &plenty)
        .await
        .unwrap();
    assert_eq!(std::fs::read(&setup).unwrap(), app_image(2));
    let slot = setup.parent().unwrap().to_path_buf();
    assert_eq!(names(&slot), ["latest.json", "latest.json.sig", SETUP]);

    let hits = first.hits.load(Ordering::SeqCst);
    let ready = ready_installer(data, SETUP, &signed(6), &first.file).unwrap();
    assert_eq!(ready.as_deref(), Some(setup.as_path()));
    assert_eq!(
        std::fs::read(slot.join("latest.json")).unwrap(),
        b"feed 6",
        "the newest feed goes to the helper"
    );
    stage_installer(data, SETUP, &signed(6), &first.file, &plenty)
        .await
        .unwrap();
    assert_eq!(first.hits.load(Ordering::SeqCst), hits);

    std::fs::write(&setup, b"another program").unwrap();
    assert_eq!(
        ready_installer(data, SETUP, &signed(6), &first.file).unwrap(),
        None
    );
    stage_installer(data, SETUP, &signed(6), &first.file, &plenty)
        .await
        .unwrap();
    assert!(open_verified(&setup, &first.file.sha256).is_ok());

    let newer = server(&app_image(3), |_| true).await;
    assert_eq!(
        ready_installer(data, SETUP, &signed(7), &newer.file).unwrap(),
        None
    );
    stage_installer(data, SETUP, &signed(7), &newer.file, &plenty)
        .await
        .unwrap();
    assert!(!slot.exists(), "the older download is gone");
    assert_eq!(names(&data.join(STAGE_DIR)).len(), 1);
    tidy_installers(data, None);
    assert!(names(&data.join(STAGE_DIR)).is_empty());
}

#[cfg(unix)]
#[tokio::test]
async fn a_linked_stage_folder_or_setup_is_never_followed() {
    let dir = tempfile::tempdir().unwrap();
    let elsewhere = tempfile::tempdir().unwrap();
    std::fs::write(elsewhere.path().join("precious"), b"mine").unwrap();
    std::os::unix::fs::symlink(elsewhere.path(), dir.path().join(STAGE_DIR)).unwrap();
    let s = server(&app_image(2), |_| true).await;
    assert!(
        stage_installer(dir.path(), SETUP, &signed(5), &s.file, &plenty)
            .await
            .is_err()
    );
    tidy_installers(dir.path(), None);
    assert_eq!(names(elsewhere.path()), ["precious"]);
    std::fs::remove_file(dir.path().join(STAGE_DIR)).unwrap();

    let setup = stage_installer(dir.path(), SETUP, &signed(5), &s.file, &plenty)
        .await
        .unwrap();
    let real = elsewhere.path().join("setup");
    std::fs::rename(&setup, &real).unwrap();
    std::os::unix::fs::symlink(&real, &setup).unwrap();
    assert_eq!(
        ready_installer(dir.path(), SETUP, &signed(5), &s.file).unwrap(),
        None
    );
}

#[test]
fn a_part_another_zafe_is_writing_is_not_tidied_away() {
    let dir = tempfile::tempdir().unwrap();
    let target = old_app_image(dir.path());
    let part = dir
        .path()
        .join(".zafe.AppImage.update-0123456789abcdef0123456789abcdef.part");
    let writing = std::fs::File::create(&part).unwrap();
    writing.lock().unwrap();
    tidy_app_image(&target, None);
    assert!(part.exists());
    drop(writing);
    tidy_app_image(&target, None);
    assert!(!part.exists());
}
