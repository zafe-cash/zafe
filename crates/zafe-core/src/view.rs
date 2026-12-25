use serde::{Deserialize, Serialize};
use zafe_proto::{
    version::{self, Format},
    IdentityPublic, LogKey, MailboxId,
};

use crate::{
    node::{NodeError, VaultIds},
    vault::VaultDescriptor,
};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ViewRelay {
    pub url: String,
    pub label: MailboxId,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ViewMaterial {
    pub descriptor: VaultDescriptor,
    pub log_key_epoch: u32,
    pub log_key: [u8; 32],
    pub relay: ViewRelay,
    pub owner: IdentityPublic,
    pub before: Option<Box<ViewMaterial>>,
}

impl core::fmt::Debug for ViewMaterial {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.debug_struct("ViewMaterial")
            .field("vault", &self.descriptor.name)
            .field("relay", &self.relay.url)
            .finish_non_exhaustive()
    }
}

impl ViewMaterial {
    pub fn to_bytes(&self) -> Result<Vec<u8>, NodeError> {
        Ok(version::encode(Format::ViewMaterial, self)?)
    }

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, NodeError> {
        let view: Self = version::decode(Format::ViewMaterial, bytes)?;
        version::check(Format::Descriptor, view.descriptor.version)?;
        Ok(view)
    }

    pub fn earlier(&self) -> Vec<&ViewMaterial> {
        std::iter::successors(self.before.as_deref(), |view| view.before.as_deref()).collect()
    }

    pub fn ids(&self) -> VaultIds {
        VaultIds {
            vault: self.descriptor.vault_id,
            label: self.relay.label,
        }
    }

    pub fn label(&self) -> MailboxId {
        self.relay.label
    }

    pub fn log_key(&self) -> LogKey {
        LogKey::from_bytes(self.log_key_epoch, self.log_key)
    }
}
