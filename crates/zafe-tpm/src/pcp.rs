use std::ptr;

use windows_sys::{
    core::{HRESULT, PCWSTR},
    Win32::{
        Foundation::{NTE_BAD_DATA, NTE_BAD_KEYSET, NTE_DEVICE_NOT_READY},
        Security::Cryptography::{
            NCryptCreatePersistedKey, NCryptDecrypt, NCryptDeleteKey, NCryptEncrypt,
            NCryptFinalizeKey, NCryptFreeObject, NCryptGetProperty, NCryptOpenKey,
            NCryptOpenStorageProvider, NCryptSetProperty, BCRYPT_OAEP_PADDING_INFO,
            BCRYPT_RSA_ALGORITHM, BCRYPT_SHA256_ALGORITHM, MS_PLATFORM_CRYPTO_PROVIDER,
            NCRYPT_ALLOW_DECRYPT_FLAG, NCRYPT_EXPORT_POLICY_PROPERTY, NCRYPT_KEY_USAGE_PROPERTY,
            NCRYPT_LENGTH_PROPERTY, NCRYPT_PAD_OAEP_FLAG, NCRYPT_PCP_NO_DA_PROTECTION_PROPERTY,
            NCRYPT_SILENT_FLAG,
        },
    },
};
use zeroize::Zeroizing;

use crate::{
    error::{Class, Rc, TpmError},
    wrap::{self, Wrapped},
};

const RSA_BITS: u32 = 2048;

struct Handle(usize);

impl Drop for Handle {
    fn drop(&mut self) {
        if self.0 != 0 {
            unsafe {
                NCryptFreeObject(self.0);
            }
        }
    }
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}

fn hr_error(hr: HRESULT, call: &str) -> TpmError {
    let code = hr as u32;
    let class = if hr == NTE_DEVICE_NOT_READY {
        Class::Transient
    } else {
        Rc::decode(code).class()
    };
    TpmError::coded(
        class,
        code,
        format!("{call}: {code:#010x} {}", Rc::decode(code).name()),
    )
}

fn check(hr: HRESULT, call: &str) -> Result<(), TpmError> {
    if hr == 0 {
        Ok(())
    } else {
        Err(hr_error(hr, call))
    }
}

fn unwrap_failure(e: TpmError) -> TpmError {
    if e.code == Some(NTE_BAD_DATA as u32) {
        e.with_class(Class::Gone)
    } else {
        wrap::unwrap_failure(e)
    }
}

fn provider() -> Result<Handle, TpmError> {
    let mut handle = 0;
    check(
        unsafe { NCryptOpenStorageProvider(&mut handle, MS_PLATFORM_CRYPTO_PROVIDER, 0) },
        "NCryptOpenStorageProvider",
    )?;
    Ok(Handle(handle))
}

fn open_key(provider: &Handle, name: &str) -> Result<Option<Handle>, TpmError> {
    let name = wide(name);
    let mut key = 0;
    let hr = unsafe { NCryptOpenKey(provider.0, &mut key, name.as_ptr(), 0, NCRYPT_SILENT_FLAG) };
    if hr == NTE_BAD_KEYSET {
        return Ok(None);
    }
    check(hr, "NCryptOpenKey")?;
    Ok(Some(Handle(key)))
}

fn set_u32(key: &Handle, property: PCWSTR, value: u32, call: &str) -> Result<(), TpmError> {
    let bytes = value.to_le_bytes();
    check(
        unsafe { NCryptSetProperty(key.0, property, bytes.as_ptr(), 4, 0) },
        call,
    )
}

fn create_key(provider: &Handle, name: &str) -> Result<Handle, TpmError> {
    let name = wide(name);
    let mut key = 0;
    check(
        unsafe {
            NCryptCreatePersistedKey(
                provider.0,
                &mut key,
                BCRYPT_RSA_ALGORITHM,
                name.as_ptr(),
                0,
                0,
            )
        },
        "NCryptCreatePersistedKey",
    )?;
    let key = Handle(key);
    set_u32(&key, NCRYPT_LENGTH_PROPERTY, RSA_BITS, "set Length")?;
    set_u32(
        &key,
        NCRYPT_KEY_USAGE_PROPERTY,
        NCRYPT_ALLOW_DECRYPT_FLAG,
        "set Key Usage",
    )?;
    set_u32(
        &key,
        NCRYPT_PCP_NO_DA_PROTECTION_PROPERTY,
        1,
        "set PCP_NO_DA_PROTECTION",
    )?;
    check(
        unsafe { NCryptFinalizeKey(key.0, NCRYPT_SILENT_FLAG) },
        "NCryptFinalizeKey",
    )?;
    Ok(key)
}

fn padding() -> BCRYPT_OAEP_PADDING_INFO {
    BCRYPT_OAEP_PADDING_INFO {
        pszAlgId: BCRYPT_SHA256_ALGORITHM,
        pbLabel: ptr::null_mut(),
        cbLabel: 0,
    }
}

fn encrypt(key: &Handle, plain: &[u8]) -> Result<Vec<u8>, TpmError> {
    let padding = padding();
    let info = (&padding as *const BCRYPT_OAEP_PADDING_INFO).cast();
    let mut len = 0u32;
    check(
        unsafe {
            NCryptEncrypt(
                key.0,
                plain.as_ptr(),
                plain.len() as u32,
                info,
                ptr::null_mut(),
                0,
                &mut len,
                NCRYPT_PAD_OAEP_FLAG,
            )
        },
        "NCryptEncrypt (size)",
    )?;
    let mut out = vec![0u8; len as usize];
    check(
        unsafe {
            NCryptEncrypt(
                key.0,
                plain.as_ptr(),
                plain.len() as u32,
                info,
                out.as_mut_ptr(),
                out.len() as u32,
                &mut len,
                NCRYPT_PAD_OAEP_FLAG,
            )
        },
        "NCryptEncrypt",
    )?;
    out.truncate(len as usize);
    Ok(out)
}

fn decrypt(key: &Handle, ciphertext: &[u8]) -> Result<Zeroizing<Vec<u8>>, TpmError> {
    let padding = padding();
    let info = (&padding as *const BCRYPT_OAEP_PADDING_INFO).cast();
    let mut out = Zeroizing::new(vec![0u8; ciphertext.len()]);
    let mut len = 0u32;
    check(
        unsafe {
            NCryptDecrypt(
                key.0,
                ciphertext.as_ptr(),
                ciphertext.len() as u32,
                info,
                out.as_mut_ptr(),
                out.len() as u32,
                &mut len,
                NCRYPT_PAD_OAEP_FLAG | NCRYPT_SILENT_FLAG,
            )
        },
        "NCryptDecrypt",
    )?;
    out.truncate(len as usize);
    Ok(out)
}

fn get_u32(key: &Handle, property: PCWSTR, call: &str) -> Result<u32, TpmError> {
    let mut value = [0u8; 4];
    let mut len = 0u32;
    check(
        unsafe { NCryptGetProperty(key.0, property, value.as_mut_ptr(), 4, &mut len, 0) },
        call,
    )?;
    Ok(u32::from_le_bytes(value))
}

pub struct KeyFacts {
    pub export_policy: u32,
    pub no_da_protection: Result<u32, TpmError>,
}

pub fn facts(name: &str) -> Result<Option<KeyFacts>, TpmError> {
    let provider = provider()?;
    let Some(key) = open_key(&provider, name)? else {
        return Ok(None);
    };
    Ok(Some(KeyFacts {
        export_policy: get_u32(&key, NCRYPT_EXPORT_POLICY_PROPERTY, "get Export Policy")?,
        no_da_protection: get_u32(
            &key,
            NCRYPT_PCP_NO_DA_PROTECTION_PROPERTY,
            "get PCP_NO_DA_PROTECTION",
        ),
    }))
}

pub fn wrap(name: &str, secret: &[u8; 32]) -> Result<Wrapped, TpmError> {
    let provider = provider()?;
    if open_key(&provider, name)?.is_some() {
        return Err(TpmError::fatal(format!(
            "a PCP key named {name:?} exists: delete it before wrapping a new secret"
        )));
    }
    let key = create_key(&provider, name)?;
    Ok(Wrapped::Pcp {
        key: name.to_owned(),
        ciphertext: encrypt(&key, secret)?,
    })
}

pub fn unwrap(name: &str, ciphertext: &[u8]) -> Result<Zeroizing<[u8; 32]>, TpmError> {
    let provider = provider().map_err(unwrap_failure)?;
    let key = open_key(&provider, name)
        .map_err(unwrap_failure)?
        .ok_or_else(|| TpmError::gone(format!("PCP key {name:?} is missing")))?;
    let plain = decrypt(&key, ciphertext).map_err(unwrap_failure)?;
    let secret: [u8; 32] = plain
        .as_slice()
        .try_into()
        .map_err(|_| TpmError::gone("the unwrapped secret has the wrong length"))?;
    Ok(Zeroizing::new(secret))
}

pub fn delete(name: &str) -> Result<(), TpmError> {
    let provider = provider()?;
    let Some(key) = open_key(&provider, name)? else {
        return Ok(());
    };
    let hr = unsafe { NCryptDeleteKey(key.0, 0) };
    if hr == 0 {
        std::mem::forget(key);
    }
    check(hr, "NCryptDeleteKey")
}
