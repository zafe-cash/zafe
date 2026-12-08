use rust_lib_zafe::{
    api::signing::{anchor_state, init_signing, machine_check, AnchorKind, MachineVerdict},
    power::zafe_signing_hooks,
    signing::stores,
};

#[test]
fn a_virtual_or_uncertain_machine_gets_no_computer_store() {
    let tmp = tempfile::tempdir().unwrap();
    init_signing(
        tmp.path().to_string_lossy().into_owned(),
        "cash.zafe.Zafe.Test".into(),
    );
    zafe_signing_hooks(1);
    let state_dir = tmp.path().join("signing").to_string_lossy().into_owned();
    let state = anchor_state();
    let machine = state.machine.expect("a computer reports its machine check");
    match machine_check().verdict {
        MachineVerdict::Physical => {
            assert!(matches!(machine.verdict, MachineVerdict::Physical));
            assert!(stores(&state_dir, b"seeds", [1; 16]).is_ok());
        }
        _ => {
            assert!(matches!(state.kind, AnchorKind::Unavailable));
            assert!(
                state.reasons[0].contains("virtual machine"),
                "{:?}",
                state.reasons
            );
            assert!(stores(&state_dir, b"seeds", [1; 16]).is_err());
        }
    }
}
