use zeroize::Zeroizing;

use crate::error::{Class, TpmError};

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum AnchorError {
    #[error("the anchor is busy, try again: {0}")]
    Transient(String),
    #[error("the anchor is gone: {0}")]
    Gone(String),
    #[error("the anchor failed: {0}")]
    Fatal(String),
}

impl From<TpmError> for AnchorError {
    fn from(e: TpmError) -> Self {
        match e.class {
            Class::Transient => AnchorError::Transient(e.to_string()),
            Class::Gone => AnchorError::Gone(e.to_string()),
            Class::Fatal => AnchorError::Fatal(e.to_string()),
        }
    }
}

pub trait Counter: Send + Sync {
    fn read(&self) -> Result<u64, AnchorError>;
    fn increment(&self) -> Result<(), AnchorError>;
    fn install_id(&self) -> Result<[u8; 32], AnchorError>;
    fn handles(&self) -> [u32; 2];
}

pub trait WrappedSecret: Send + Sync {
    fn unwrap_secret(&self) -> Result<Zeroizing<[u8; 32]>, AnchorError>;
}
