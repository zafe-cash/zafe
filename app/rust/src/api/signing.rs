use std::path::PathBuf;

use crate::signing::{self, Kind};

pub enum AnchorKind {
    Phone,
    Tpm,
    Memory,
    Unavailable,
}

pub struct AnchorState {
    pub kind: AnchorKind,
    pub reasons: Vec<String>,
    pub one_tap: bool,
    pub fail_closed: bool,
}

pub enum MachineVerdict {
    Physical,
    Vm,
    Uncertain,
}

pub struct MachineCheck {
    pub verdict: MachineVerdict,
    pub reasons: Vec<String>,
}

fn anchor_state_of(state: signing::State) -> AnchorState {
    AnchorState {
        kind: match state.kind {
            Kind::Phone => AnchorKind::Phone,
            Kind::Tpm => AnchorKind::Tpm,
            Kind::Memory => AnchorKind::Memory,
            Kind::Unavailable => AnchorKind::Unavailable,
        },
        reasons: state.reasons,
        one_tap: state.one_tap,
        fail_closed: state.fail_closed,
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn init_signing(root_dir: String, app_id: String) {
    signing::configure(PathBuf::from(root_dir), app_id);
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_window_shown(shown: bool) {
    signing::set_shown(shown);
}

pub fn anchor_state() -> AnchorState {
    anchor_state_of(signing::state())
}

pub fn secure_this_computer() -> Result<AnchorState, super::error::ZafeError> {
    signing::secure_this_computer()
        .map(anchor_state_of)
        .map_err(|e| super::error::ZafeError::new(super::error::ZafeErrorKind::Other, e))
}

pub fn machine_check() -> MachineCheck {
    let machine = zafe_tpm::machine::detect();
    MachineCheck {
        verdict: match machine.verdict {
            zafe_tpm::machine::Verdict::Physical => MachineVerdict::Physical,
            zafe_tpm::machine::Verdict::Vm => MachineVerdict::Vm,
            zafe_tpm::machine::Verdict::Uncertain => MachineVerdict::Uncertain,
        },
        reasons: machine.reasons,
    }
}
