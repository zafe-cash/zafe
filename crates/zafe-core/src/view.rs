use serde::{Deserialize, Serialize};
use zafe_proto::{
    version::{self, Format},
    IdentityPublic, LogKey, MailboxId,
};
use zcash_keys::keys::UnifiedFullViewingKey;

use crate::{
    node::{check_address, NodeError, VaultIds},
    vault::VaultDescriptor,
    wallet::ZafeNetwork,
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
}

impl core::fmt::Debug for ViewMaterial {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.debug_struct("ViewMaterial")
            .field("vault", &self.descriptor.name)
            .field("address", &self.descriptor.address)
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

    pub fn network(&self) -> Result<ZafeNetwork, NodeError> {
        ZafeNetwork::from_name(&self.descriptor.network)
            .ok_or_else(|| NodeError::Protocol("unknown network".into()))
    }

    pub fn ufvk(&self) -> Result<UnifiedFullViewingKey, NodeError> {
        check_address(&self.descriptor)?;
        UnifiedFullViewingKey::decode(&self.network()?, &self.descriptor.ufvk)
            .map_err(|e| NodeError::Protocol(format!("viewing key: {e}")))
    }

    pub fn fvk(&self) -> Result<orchard::keys::FullViewingKey, NodeError> {
        self.ufvk()?
            .orchard()
            .cloned()
            .ok_or_else(|| NodeError::Protocol("the viewing key has no Orchard key".into()))
    }
}
