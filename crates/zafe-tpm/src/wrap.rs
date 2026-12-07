use std::{fs, io, path::Path};

use rand::RngCore;
use serde::{Deserialize, Serialize};
use zafe_proto::version::{self, DecodeError, Format};
use zeroize::Zeroizing;

use crate::{
    anchor::{AnchorError, WrappedSecret},
    command::{self, RH_OWNER},
    durable,
    error::{Class, Rc, TpmError, RC_INTEGRITY, RC_LOCKOUT, RC_VALUE},
    transport::{Repeat, Tpm},
};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Wrapped {
    Pcp { key: String, ciphertext: Vec<u8> },
    Sealed { private: Vec<u8>, public: Vec<u8> },
}

impl Wrapped {
    pub fn encode(&self) -> Vec<u8> {
        version::encode(Format::AnchoredKey, self).expect("a wrapped key encodes")
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, DecodeError> {
        version::decode(Format::AnchoredKey, bytes)
    }
}

pub struct TpmSecret {
    wrapped: Wrapped,
}

pub fn key_name(app_id: &str) -> String {
    format!("Zafe anchored store {app_id}")
}

fn random_secret() -> Zeroizing<[u8; 32]> {
    let mut secret = Zeroizing::new([0u8; 32]);
    rand::rngs::OsRng.fill_bytes(&mut *secret);
    secret
}

impl TpmSecret {
    pub fn load(path: &Path) -> Result<Self, TpmError> {
        let bytes = match fs::read(path) {
            Ok(bytes) => bytes,
            Err(e) if e.kind() == io::ErrorKind::NotFound => {
                return Err(TpmError::gone(format!("{} is missing", path.display())))
            }
            Err(e) => return Err(TpmError::transient(format!("{}: {e}", path.display()))),
        };
        match Wrapped::decode(&bytes) {
            Ok(wrapped) => Ok(Self { wrapped }),
            Err(DecodeError::Unsupported(e)) if e.is_newer() => {
                Err(TpmError::fatal(format!("{}: {e}", path.display())))
            }
            Err(e) => Err(TpmError::gone(format!("{}: {e}", path.display()))),
        }
    }

    pub fn create(path: &Path, app_id: &str) -> Result<(Self, Zeroizing<[u8; 32]>), TpmError> {
        if path.exists() {
            return Err(TpmError::fatal(format!("{} exists", path.display())));
        }
        let secret = random_secret();
        let wrapped = platform::wrap(app_id, &secret)?;
        if *platform::unwrap(&wrapped)? != *secret {
            return Err(TpmError::fatal("the wrapped secret did not unwrap"));
        }
        let created = path
            .parent()
            .map_or(Ok(()), fs::create_dir_all)
            .and_then(|()| durable::create_new(path, &wrapped.encode()));
        match created {
            Ok(true) => Ok((Self { wrapped }, secret)),
            Ok(false) => Err(TpmError::fatal(format!("{} exists", path.display()))),
            Err(e) => Err(TpmError::transient(format!("{}: {e}", path.display()))),
        }
    }

    pub fn delete_key(app_id: &str) -> Result<(), TpmError> {
        platform::delete(&Wrapped::Pcp {
            key: key_name(app_id),
            ciphertext: Vec::new(),
        })
    }

    pub fn delete(path: &Path) -> Result<(), TpmError> {
        let secret = match Self::load(path) {
            Ok(secret) => secret,
            Err(e) if e.class == Class::Gone => return Ok(()),
            Err(e) => return Err(e),
        };
        platform::delete(&secret.wrapped)?;
        durable::remove(path).map_err(|e| TpmError::fatal(format!("{}: {e}", path.display())))
    }

    pub fn wrapped(&self) -> &Wrapped {
        &self.wrapped
    }

    pub fn unwrap_tpm(&self) -> Result<Zeroizing<[u8; 32]>, TpmError> {
        platform::unwrap(&self.wrapped)
    }
}

impl WrappedSecret for TpmSecret {
    fn unwrap_secret(&self) -> Result<Zeroizing<[u8; 32]>, AnchorError> {
        Ok(self.unwrap_tpm()?)
    }
}

pub fn unwrap_failure(e: TpmError) -> TpmError {
    let base = e.code.map(|code| Rc::decode(code).tpm_base());
    match base {
        Some(RC_INTEGRITY | RC_VALUE) => e.with_class(Class::Gone),
        Some(RC_LOCKOUT) => e.with_class(Class::Transient),
        _ if e.class == Class::Gone => e.with_class(Class::Fatal),
        _ => e,
    }
}

fn flush(tpm: &mut Tpm, handle: u32) {
    let _ = tpm.run(&command::flush_context(handle), Repeat::WhenNotExecuted);
}

fn primary(tpm: &mut Tpm) -> Result<u32, TpmError> {
    let response = tpm.run(
        &command::create_primary(RH_OWNER, &command::storage_primary_template()),
        Repeat::WhenNotExecuted,
    )?;
    response
        .handles
        .first()
        .copied()
        .ok_or_else(|| TpmError::malformed("CreatePrimary"))
}

pub fn seal_secret(tpm: &mut Tpm, secret: &[u8; 32]) -> Result<Wrapped, TpmError> {
    let parent = primary(tpm)?;
    let created = tpm
        .run(
            &command::create(parent, &command::sealed_object_template(), secret),
            Repeat::WhenNotExecuted,
        )
        .and_then(|r| command::parse_create(&r.parameters));
    flush(tpm, parent);
    let created = created?;
    Ok(Wrapped::Sealed {
        private: created.private,
        public: created.public,
    })
}

pub fn unseal_secret(
    tpm: &mut Tpm,
    private: &[u8],
    public: &[u8],
) -> Result<Zeroizing<[u8; 32]>, TpmError> {
    let parent = primary(tpm).map_err(unwrap_failure)?;
    let loaded = tpm
        .run(
            &command::load(parent, private, public),
            Repeat::WhenNotExecuted,
        )
        .and_then(|r| {
            r.handles
                .first()
                .copied()
                .ok_or_else(|| TpmError::malformed("Load"))
        });
    let item = match loaded {
        Ok(item) => item,
        Err(e) => {
            flush(tpm, parent);
            return Err(unwrap_failure(e));
        }
    };
    let data = tpm
        .run(&command::unseal(item), Repeat::WhenNotExecuted)
        .and_then(|r| command::parse_unseal(&r.parameters).map(Zeroizing::new));
    flush(tpm, item);
    flush(tpm, parent);
    let data = data.map_err(unwrap_failure)?;
    if data.len() != 32 {
        return Err(TpmError::gone("the sealed secret has the wrong length"));
    }
    let mut secret = Zeroizing::new([0u8; 32]);
    secret.copy_from_slice(&data);
    Ok(secret)
}

#[cfg(target_os = "linux")]
mod platform {
    use zeroize::Zeroizing;

    use super::Wrapped;
    use crate::{error::TpmError, transport::Tpm};

    pub fn wrap(_app_id: &str, secret: &[u8; 32]) -> Result<Wrapped, TpmError> {
        super::seal_secret(&mut Tpm::open()?, secret)
    }

    pub fn unwrap(wrapped: &Wrapped) -> Result<Zeroizing<[u8; 32]>, TpmError> {
        match wrapped {
            Wrapped::Sealed { private, public } => {
                super::unseal_secret(&mut Tpm::open()?, private, public)
            }
            Wrapped::Pcp { .. } => Err(TpmError::gone("a Windows key on Linux")),
        }
    }

    pub fn delete(_wrapped: &Wrapped) -> Result<(), TpmError> {
        Ok(())
    }
}

#[cfg(windows)]
mod platform {
    use zeroize::Zeroizing;

    use super::Wrapped;
    use crate::{error::TpmError, pcp};

    pub fn wrap(app_id: &str, secret: &[u8; 32]) -> Result<Wrapped, TpmError> {
        pcp::wrap(&super::key_name(app_id), secret)
    }

    pub fn unwrap(wrapped: &Wrapped) -> Result<Zeroizing<[u8; 32]>, TpmError> {
        match wrapped {
            Wrapped::Pcp { key, ciphertext } => pcp::unwrap(key, ciphertext),
            Wrapped::Sealed { .. } => Err(TpmError::gone("a Linux sealed object on Windows")),
        }
    }

    pub fn delete(wrapped: &Wrapped) -> Result<(), TpmError> {
        match wrapped {
            Wrapped::Pcp { key, .. } => pcp::delete(key),
            Wrapped::Sealed { .. } => Ok(()),
        }
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
mod platform {
    use zeroize::Zeroizing;

    use super::Wrapped;
    use crate::error::TpmError;

    pub fn wrap(_app_id: &str, _secret: &[u8; 32]) -> Result<Wrapped, TpmError> {
        Err(TpmError::gone("no TPM on this platform"))
    }

    pub fn unwrap(_wrapped: &Wrapped) -> Result<Zeroizing<[u8; 32]>, TpmError> {
        Err(TpmError::gone("no TPM on this platform"))
    }

    pub fn delete(_wrapped: &Wrapped) -> Result<(), TpmError> {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{command::*, transport::script::Script};

    fn session_ok(handles: &[u32], parameters: &[u8]) -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_SESSIONS)
            .u32((HEADER + 4 * handles.len() + 4 + parameters.len() + 5) as u32)
            .u32(0);
        for h in handles {
            w.u32(*h);
        }
        w.u32(parameters.len() as u32)
            .bytes(parameters)
            .sized(&[])
            .u8(1)
            .sized(&[]);
        w.finish().to_vec()
    }

    fn plain_ok() -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_NO_SESSIONS).u32(HEADER as u32).u32(0);
        w.finish().to_vec()
    }

    fn fail(rc: u32) -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_NO_SESSIONS).u32(HEADER as u32).u32(rc);
        w.finish().to_vec()
    }

    const PARENT: u32 = 0x8000_0000;
    const ITEM: u32 = 0x8000_0001;

    fn primary_ok(script: &Script) {
        script.expect(
            create_primary(RH_OWNER, &storage_primary_template()).encode(),
            session_ok(&[PARENT], &[0, 0]),
        );
    }

    #[test]
    fn seal_then_unseal_flushes_every_handle() {
        let secret = [0x5Au8; 32];
        let script = Script::default();
        primary_ok(&script);
        let mut created = Writer::new();
        created.sized(b"private").sized(b"public").sized(&[]);
        script
            .expect(
                create(PARENT, &sealed_object_template(), &secret).encode(),
                session_ok(&[], &created.finish()),
            )
            .expect(flush_context(PARENT).encode(), plain_ok());
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let wrapped = seal_secret(&mut tpm, &secret).unwrap();
        assert_eq!(
            wrapped,
            Wrapped::Sealed {
                private: b"private".to_vec(),
                public: b"public".to_vec(),
            }
        );
        assert!(script.done());

        primary_ok(&script);
        let mut data = Writer::new();
        data.sized(&secret);
        script
            .expect(
                load(PARENT, b"private", b"public").encode(),
                session_ok(&[ITEM], &[0, 0]),
            )
            .expect(unseal(ITEM).encode(), session_ok(&[], &data.finish()))
            .expect(flush_context(ITEM).encode(), plain_ok())
            .expect(flush_context(PARENT).encode(), plain_ok());
        let Wrapped::Sealed { private, public } = wrapped else {
            unreachable!()
        };
        assert_eq!(
            *super::unseal_secret(&mut tpm, &private, &public).unwrap(),
            secret
        );
        assert!(script.done());
    }

    #[test]
    fn a_blob_from_another_tpm_is_gone_and_busy_is_transient() {
        let script = Script::default();
        primary_ok(&script);
        script
            .expect(load(PARENT, b"p", b"q").encode(), fail(0x9F | 0x100))
            .expect(flush_context(PARENT).encode(), plain_ok());
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let e = super::unseal_secret(&mut tpm, b"p", b"q").unwrap_err();
        assert_eq!(e.class, Class::Gone);
        assert!(script.done());

        primary_ok(&script);
        script
            .expect(load(PARENT, b"p", b"q").encode(), fail(0x908))
            .expect(flush_context(PARENT).encode(), plain_ok());
        let e = super::unseal_secret(&mut tpm, b"p", b"q").unwrap_err();
        assert_eq!(e.class, Class::Transient);
        assert!(script.done());
        script.expect(
            create_primary(RH_OWNER, &storage_primary_template()).encode(),
            fail(0x9A2),
        );
        let e = super::unseal_secret(&mut tpm, b"p", b"q").unwrap_err();
        assert_eq!(e.class, Class::Fatal, "owner auth refused is not gone");
        assert!(script.done());

        primary_ok(&script);
        script
            .expect(load(PARENT, b"p", b"q").encode(), fail(0x921))
            .expect(flush_context(PARENT).encode(), plain_ok());
        let e = super::unseal_secret(&mut tpm, b"p", b"q").unwrap_err();
        assert_eq!(e.class, Class::Transient, "lockout clears with time");
        assert!(script.done());
    }

    #[test]
    fn key_file_is_versioned() {
        let wrapped = Wrapped::Pcp {
            key: key_name("cash.zafe.Zafe"),
            ciphertext: vec![1, 2, 3],
        };
        let bytes = wrapped.encode();
        assert_eq!(&bytes[..2], &1u16.to_le_bytes());
        assert_eq!(Wrapped::decode(&bytes).unwrap(), wrapped);

        let dir = std::env::temp_dir().join(format!("zafe-tpm-wrap-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("anchored.key");
        assert_eq!(TpmSecret::load(&path).err().unwrap().class, Class::Gone);
        let mut newer = bytes.clone();
        newer[0] = 2;
        fs::write(&path, &newer).unwrap();
        assert_eq!(TpmSecret::load(&path).err().unwrap().class, Class::Fatal);
        fs::write(&path, b"\x01\x00junk").unwrap();
        assert_eq!(TpmSecret::load(&path).err().unwrap().class, Class::Gone);
        fs::remove_dir_all(dir).unwrap();
    }
}
