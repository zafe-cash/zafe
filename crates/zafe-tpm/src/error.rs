use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Class {
    Transient,
    Gone,
    Fatal,
}

impl fmt::Display for Class {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Class::Transient => "transient",
            Class::Gone => "gone",
            Class::Fatal => "fatal",
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
#[error("{what} ({class})")]
pub struct TpmError {
    pub class: Class,
    pub code: Option<u32>,
    pub what: String,
}

impl TpmError {
    pub fn new(class: Class, what: impl Into<String>) -> Self {
        Self {
            class,
            code: None,
            what: what.into(),
        }
    }

    pub fn coded(class: Class, code: u32, what: impl Into<String>) -> Self {
        Self {
            class,
            code: Some(code),
            what: what.into(),
        }
    }

    pub fn transient(what: impl Into<String>) -> Self {
        Self::new(Class::Transient, what)
    }

    pub fn gone(what: impl Into<String>) -> Self {
        Self::new(Class::Gone, what)
    }

    pub fn fatal(what: impl Into<String>) -> Self {
        Self::new(Class::Fatal, what)
    }

    pub fn malformed(command: &str) -> Self {
        Self::fatal(format!("malformed TPM response to {command}"))
    }

    pub fn with_class(mut self, class: Class) -> Self {
        self.class = class;
        self
    }

    pub fn is_rc(&self, rc: u32) -> bool {
        self.code.is_some_and(|code| Rc::decode(code).base() == rc)
    }
}

pub const RC_SUCCESS: u32 = 0x000;
pub const RC_INITIALIZE: u32 = 0x100;
pub const RC_FAILURE: u32 = 0x101;
pub const RC_NV_RANGE: u32 = 0x146;
pub const RC_NV_SIZE: u32 = 0x147;
pub const RC_NV_LOCKED: u32 = 0x148;
pub const RC_NV_AUTHORIZATION: u32 = 0x149;
pub const RC_NV_UNINITIALIZED: u32 = 0x14A;
pub const RC_NV_SPACE: u32 = 0x14B;
pub const RC_NV_DEFINED: u32 = 0x14C;
pub const RC_AUTH_FAIL: u32 = 0x08E;
pub const RC_VALUE: u32 = 0x084;
pub const RC_HANDLE: u32 = 0x08B;
pub const RC_INTEGRITY: u32 = 0x09F;
pub const RC_BAD_AUTH: u32 = 0x0A2;
pub const RC_CONTEXT_GAP: u32 = 0x901;
pub const RC_OBJECT_MEMORY: u32 = 0x902;
pub const RC_SESSION_MEMORY: u32 = 0x903;
pub const RC_MEMORY: u32 = 0x904;
pub const RC_SESSION_HANDLES: u32 = 0x905;
pub const RC_OBJECT_HANDLES: u32 = 0x906;
pub const RC_YIELDED: u32 = 0x908;
pub const RC_CANCELED: u32 = 0x909;
pub const RC_TESTING: u32 = 0x90A;
pub const RC_NV_RATE: u32 = 0x920;
pub const RC_LOCKOUT: u32 = 0x921;
pub const RC_RETRY: u32 = 0x922;
pub const RC_NV_UNAVAILABLE: u32 = 0x923;

pub const TPM_E_COMMAND_BLOCKED: u32 = 0x8028_0400;
pub const TBS_E_INTERNAL_ERROR: u32 = 0x8028_4001;
pub const TBS_E_INSUFFICIENT_BUFFER: u32 = 0x8028_4005;
pub const TBS_E_IOERROR: u32 = 0x8028_4006;
pub const TBS_E_SERVICE_NOT_RUNNING: u32 = 0x8028_4008;
pub const TBS_E_TOO_MANY_TBS_CONTEXTS: u32 = 0x8028_4009;
pub const TBS_E_TOO_MANY_RESOURCES: u32 = 0x8028_400A;
pub const TBS_E_SERVICE_START_PENDING: u32 = 0x8028_400B;
pub const TBS_E_COMMAND_CANCELED: u32 = 0x8028_400D;
pub const TBS_E_TPM_NOT_FOUND: u32 = 0x8028_400F;
pub const TBS_E_SERVICE_DISABLED: u32 = 0x8028_4010;
pub const TBS_E_ACCESS_DENIED: u32 = 0x8028_4012;

const WINDOWS_TPM_FACILITY: u32 = 0x8028_0000;
const FMT1: u32 = 0x080;
const FMT1_PARAMETER: u32 = 0x040;
const SESSION_NUMBERS: u32 = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rc {
    Success,
    Format1 {
        base: u32,
        parameter: bool,
        number: u32,
    },
    Format0(u32),
    Windows(u32),
}

impl Rc {
    pub fn decode(rc: u32) -> Self {
        if rc == RC_SUCCESS {
            Rc::Success
        } else if rc & 0xFFFF_0000 != 0 {
            Rc::Windows(rc)
        } else if rc & FMT1 != 0 {
            Rc::Format1 {
                base: FMT1 | (rc & 0x3F),
                parameter: rc & FMT1_PARAMETER != 0,
                number: (rc >> 8) & 0xF,
            }
        } else {
            Rc::Format0(rc)
        }
    }

    pub fn base(self) -> u32 {
        match self {
            Rc::Success => RC_SUCCESS,
            Rc::Format1 { base, .. } => base,
            Rc::Format0(rc) | Rc::Windows(rc) => rc,
        }
    }

    pub fn tpm_base(self) -> u32 {
        match self {
            Rc::Windows(rc) if rc & 0xFFFF_F000 == WINDOWS_TPM_FACILITY && rc & 0x400 == 0 => {
                Rc::decode(rc & 0xFFF).base()
            }
            other => other.base(),
        }
    }

    pub fn not_executed(self) -> bool {
        matches!(
            self.base(),
            RC_NV_RATE | RC_RETRY | RC_TESTING | RC_NV_UNAVAILABLE
        ) || matches!(
            self,
            Rc::Windows(
                TBS_E_SERVICE_START_PENDING
                    | TBS_E_TOO_MANY_RESOURCES
                    | TBS_E_TOO_MANY_TBS_CONTEXTS
                    | TBS_E_SERVICE_NOT_RUNNING
            )
        )
    }

    pub fn class(self) -> Class {
        match self {
            Rc::Success => Class::Fatal,
            Rc::Format1 {
                base: RC_HANDLE,
                parameter: false,
                number,
            } if number < SESSION_NUMBERS => Class::Gone,
            Rc::Format1 { .. } => Class::Fatal,
            Rc::Format0(
                RC_NV_RATE | RC_RETRY | RC_TESTING | RC_NV_UNAVAILABLE | RC_YIELDED | RC_CANCELED
                | RC_CONTEXT_GAP | RC_OBJECT_MEMORY | RC_SESSION_MEMORY | RC_MEMORY
                | RC_SESSION_HANDLES | RC_OBJECT_HANDLES,
            ) => Class::Transient,
            Rc::Format0(_) => Class::Fatal,
            Rc::Windows(
                TBS_E_SERVICE_START_PENDING
                | TBS_E_TOO_MANY_RESOURCES
                | TBS_E_TOO_MANY_TBS_CONTEXTS
                | TBS_E_SERVICE_NOT_RUNNING
                | TBS_E_COMMAND_CANCELED
                | TBS_E_IOERROR,
            ) => Class::Transient,
            Rc::Windows(rc) if rc & 0xFFFF_F000 == WINDOWS_TPM_FACILITY && rc & 0x400 == 0 => {
                Rc::decode(rc & 0xFFF).class()
            }
            Rc::Windows(_) => Class::Fatal,
        }
    }

    pub fn name(self) -> &'static str {
        match self.base() {
            RC_SUCCESS => "success",
            RC_INITIALIZE => "TPM_RC_INITIALIZE",
            RC_FAILURE => "TPM_RC_FAILURE",
            RC_NV_RANGE => "TPM_RC_NV_RANGE",
            RC_NV_SIZE => "TPM_RC_NV_SIZE",
            RC_NV_LOCKED => "TPM_RC_NV_LOCKED",
            RC_NV_AUTHORIZATION => "TPM_RC_NV_AUTHORIZATION",
            RC_NV_UNINITIALIZED => "TPM_RC_NV_UNINITIALIZED",
            RC_NV_SPACE => "TPM_RC_NV_SPACE",
            RC_NV_DEFINED => "TPM_RC_NV_DEFINED",
            RC_AUTH_FAIL => "TPM_RC_AUTH_FAIL",
            RC_VALUE => "TPM_RC_VALUE",
            RC_HANDLE => "TPM_RC_HANDLE",
            RC_INTEGRITY => "TPM_RC_INTEGRITY",
            RC_BAD_AUTH => "TPM_RC_BAD_AUTH",
            RC_YIELDED => "TPM_RC_YIELDED",
            RC_CANCELED => "TPM_RC_CANCELED",
            RC_TESTING => "TPM_RC_TESTING",
            RC_NV_RATE => "TPM_RC_NV_RATE",
            RC_LOCKOUT => "TPM_RC_LOCKOUT",
            RC_RETRY => "TPM_RC_RETRY",
            RC_NV_UNAVAILABLE => "TPM_RC_NV_UNAVAILABLE",
            TPM_E_COMMAND_BLOCKED => "TPM_E_COMMAND_BLOCKED (needs an administrator)",
            TBS_E_TPM_NOT_FOUND => "TBS_E_TPM_NOT_FOUND",
            TBS_E_SERVICE_DISABLED => "TBS_E_SERVICE_DISABLED",
            TBS_E_SERVICE_NOT_RUNNING => "TBS_E_SERVICE_NOT_RUNNING",
            TBS_E_SERVICE_START_PENDING => "TBS_E_SERVICE_START_PENDING",
            TBS_E_TOO_MANY_TBS_CONTEXTS => "TBS_E_TOO_MANY_TBS_CONTEXTS",
            TBS_E_TOO_MANY_RESOURCES => "TBS_E_TOO_MANY_RESOURCES",
            TBS_E_COMMAND_CANCELED => "TBS_E_COMMAND_CANCELED",
            TBS_E_IOERROR => "TBS_E_IOERROR",
            TBS_E_ACCESS_DENIED => "TBS_E_ACCESS_DENIED",
            TBS_E_INTERNAL_ERROR => "TBS_E_INTERNAL_ERROR",
            TBS_E_INSUFFICIENT_BUFFER => "TBS_E_INSUFFICIENT_BUFFER",
            _ => "unlisted",
        }
    }

    pub fn error(rc: u32, command: &str) -> TpmError {
        let decoded = Rc::decode(rc);
        TpmError::coded(
            decoded.class(),
            rc,
            format!("TPM {command}: {rc:#x} {}", decoded.name()),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_missing_index_is_gone_whatever_handle_number_it_names() {
        for rc in [0x08B, 0x18B, 0x28B, 0x78B] {
            assert_eq!(Rc::decode(rc).base(), RC_HANDLE, "{rc:#x}");
            assert_eq!(Rc::decode(rc).class(), Class::Gone, "{rc:#x}");
        }
        assert_eq!(Rc::decode(0x1CB).class(), Class::Fatal);
        assert_eq!(Rc::decode(0x98B).class(), Class::Fatal, "a session handle");
    }

    #[test]
    fn auth_failures_are_fatal_with_session_bits() {
        for rc in [0x9A2, 0x1A2, 0x98E] {
            let decoded = Rc::decode(rc);
            assert!(matches!(decoded.base(), RC_BAD_AUTH | RC_AUTH_FAIL));
            assert_eq!(decoded.class(), Class::Fatal, "{rc:#x}");
        }
    }

    #[test]
    fn only_codes_that_prove_nothing_ran_may_be_repeated() {
        for rc in [RC_NV_RATE, RC_RETRY, RC_TESTING, RC_NV_UNAVAILABLE] {
            assert!(Rc::decode(rc).not_executed());
            assert_eq!(Rc::decode(rc).class(), Class::Transient);
        }
        for rc in [
            RC_YIELDED,
            RC_CANCELED,
            TBS_E_IOERROR,
            TBS_E_COMMAND_CANCELED,
        ] {
            assert!(!Rc::decode(rc).not_executed(), "{rc:#x}");
            assert_eq!(Rc::decode(rc).class(), Class::Transient);
        }
        assert!(!Rc::decode(RC_LOCKOUT).not_executed());
        assert_eq!(Rc::decode(RC_LOCKOUT).class(), Class::Fatal);
    }

    #[test]
    fn windows_codes() {
        assert_eq!(Rc::decode(TPM_E_COMMAND_BLOCKED).class(), Class::Fatal);
        assert_eq!(Rc::decode(TBS_E_TPM_NOT_FOUND).class(), Class::Fatal);
        assert_eq!(Rc::decode(TBS_E_SERVICE_DISABLED).class(), Class::Fatal);
        assert_eq!(
            Rc::decode(TBS_E_SERVICE_START_PENDING).class(),
            Class::Transient
        );
        assert_eq!(Rc::decode(0x8028_0922).class(), Class::Transient);
        assert_eq!(Rc::decode(0x8028_018B).class(), Class::Gone);
        assert_eq!(Rc::decode(0x8028_09A2).class(), Class::Fatal);
        assert_eq!(Rc::decode(0x8028_0921).class(), Class::Fatal);
        assert_eq!(Rc::decode(0x8028_019F).tpm_base(), RC_INTEGRITY);
        assert_eq!(
            Rc::decode(TPM_E_COMMAND_BLOCKED).tpm_base(),
            TPM_E_COMMAND_BLOCKED
        );
        assert_eq!(Rc::decode(TBS_E_ACCESS_DENIED).class(), Class::Fatal);
    }

    #[test]
    fn nv_errors_are_fatal() {
        for rc in [
            RC_NV_UNINITIALIZED,
            RC_NV_LOCKED,
            RC_NV_DEFINED,
            RC_NV_SPACE,
            RC_INITIALIZE,
            RC_FAILURE,
        ] {
            assert_eq!(Rc::decode(rc).class(), Class::Fatal, "{rc:#x}");
        }
    }
}
