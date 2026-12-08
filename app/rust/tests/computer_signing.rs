use rand::{rngs::StdRng, SeedableRng};
use reddsa::frost::redpallas::{keys::SigningShare, round1::SigningNonces};
use rust_lib_zafe::{
    api::signing::{anchor_state, init_signing, set_window_shown, AnchorKind},
    power::{zafe_signing_hooks, zafe_signing_wake, zafe_signing_wipe},
    signing::stores,
};
use zafe_core::{
    session::{NonceStore, PoolStore},
    signing_store::{Nonces, Pool},
};

const VAULT: [u8; 16] = [4; 16];
const SEEDS: &[u8] = b"computer seeds";

fn nonces(seed: u64) -> SigningNonces {
    let mut one = [0u8; 32];
    one[0] = 1;
    let share = SigningShare::deserialize(&one).unwrap();
    SigningNonces::new(&share, &mut StdRng::seed_from_u64(seed))
}

fn publishes(state_dir: &str) -> bool {
    match stores(state_dir, SEEDS, VAULT).unwrap() {
        (Nonces::Session(_), pool @ Pool::Session(..)) => pool.publishes(),
        _ => panic!("a computer without anchor.bin uses the memory store"),
    }
}

#[test]
fn a_computer_without_a_tpm_counter_signs_from_memory_and_fails_closed_before_setup() {
    rust_lib_zafe::testing::assume_physical_machine();
    let tmp = tempfile::tempdir().unwrap();
    let state_dir = tmp.path().join("vaults").join("v").join("signing");
    let state_dir_str = state_dir.to_string_lossy().into_owned();

    assert!(stores(&state_dir_str, SEEDS, VAULT).is_err());
    assert!(matches!(anchor_state().kind, AnchorKind::Unavailable));

    let nonce_dir = state_dir.join("nonces");
    std::fs::create_dir_all(&nonce_dir).unwrap();
    std::fs::write(nonce_dir.join("old-file.bin"), b"x").unwrap();
    std::fs::write(nonce_dir.join("kept.reply"), b"x").unwrap();

    init_signing(
        tmp.path().to_string_lossy().into_owned(),
        "cash.zafe.Zafe.Test".into(),
    );
    assert!(
        !publishes(&state_dir_str),
        "no pool before the hooks are armed"
    );
    assert!(!nonce_dir.join("old-file.bin").exists());
    assert!(nonce_dir.join("kept.reply").exists());

    zafe_signing_hooks(1);
    assert!(
        !publishes(&state_dir_str),
        "no pool before the window has focus"
    );
    set_window_shown(true);
    assert!(publishes(&state_dir_str));
    set_window_shown(false);
    assert!(
        !publishes(&state_dir_str),
        "no pool while hidden in the tray"
    );
    set_window_shown(true);

    let state = anchor_state();
    assert!(matches!(state.kind, AnchorKind::Memory));
    assert!(state.one_tap && state.fail_closed);
    assert!(
        state.reasons[0].contains("not secured"),
        "{:?}",
        state.reasons
    );

    let (mut before_sleep, _) = stores(&state_dir_str, SEEDS, VAULT).unwrap();
    zafe_signing_wipe();
    assert!(before_sleep
        .put([1; 16], [2; 32], vec![nonces(1)], None)
        .is_err());
    let (mut asleep, _) = stores(&state_dir_str, SEEDS, VAULT).unwrap();
    assert!(asleep.put([1; 16], [2; 32], vec![nonces(2)], None).is_err());
    zafe_signing_wake();
    assert!(
        !publishes(&state_dir_str),
        "a wake publishes nothing until focus"
    );
    set_window_shown(true);
    let (mut awake, _) = stores(&state_dir_str, SEEDS, VAULT).unwrap();
    awake.put([1; 16], [2; 32], vec![nonces(3)], None).unwrap();
    assert!(awake.take(&[1; 16], &[2; 32]).is_some());

    zafe_signing_hooks(0);
    assert!(!publishes(&state_dir_str));
    assert!(!anchor_state().one_tap);
}
