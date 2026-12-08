pub mod anchor;
pub mod anchors;
pub mod command;
pub mod durable;
pub mod elevate;
pub mod error;
pub mod machine;
pub mod nv;
#[cfg(windows)]
pub mod pcp;
pub mod sleep;
pub mod transport;
pub mod update;
pub mod wrap;

pub use anchor::{AnchorError, Counter, WrappedSecret};
pub use error::{Class, TpmError};
pub use nv::{AnchorRecord, TpmCounter};
pub use transport::Tpm;
pub use wrap::TpmSecret;

pub const ANCHOR_FILE: &str = "anchor.bin";
pub const ANCHORED_KEY_FILE: &str = "anchored.key";
