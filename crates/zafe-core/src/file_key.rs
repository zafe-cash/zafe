use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    XChaCha20Poly1305, XNonce,
};
use rand::RngCore;

#[derive(Clone)]
pub struct FileKey([u8; 32]);

impl FileKey {
    pub fn derive(identity_seeds: &[u8], vault_id: &[u8]) -> Self {
        let mut hasher = blake3::Hasher::new_derive_key("Zafe file key v2");
        hasher.update(&(identity_seeds.len() as u64).to_le_bytes());
        hasher.update(identity_seeds);
        hasher.update(vault_id);
        Self(*hasher.finalize().as_bytes())
    }

    pub(crate) fn from_raw(key: [u8; 32]) -> Self {
        Self(key)
    }

    pub(crate) fn seal(&self, name: &str, plain: &[u8]) -> Vec<u8> {
        let mut nonce = [0u8; 24];
        rand::rngs::OsRng.fill_bytes(&mut nonce);
        let aead = XChaCha20Poly1305::new((&self.0).into());
        let sealed = aead
            .encrypt(
                XNonce::from_slice(&nonce),
                Payload {
                    msg: plain,
                    aad: name.as_bytes(),
                },
            )
            .expect("encryption of a small buffer can't fail");
        [nonce.as_slice(), &sealed].concat()
    }

    pub(crate) fn open(&self, name: &str, sealed: &[u8]) -> Option<Vec<u8>> {
        let (nonce, body) = sealed.split_at_checked(24)?;
        XChaCha20Poly1305::new((&self.0).into())
            .decrypt(
                XNonce::from_slice(nonce),
                Payload {
                    msg: body,
                    aad: name.as_bytes(),
                },
            )
            .ok()
    }
}
