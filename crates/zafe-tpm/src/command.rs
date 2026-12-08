use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use crate::error::{Rc, TpmError};

pub const ST_NO_SESSIONS: u16 = 0x8001;
pub const ST_SESSIONS: u16 = 0x8002;
pub const RS_PW: u32 = 0x4000_0009;
pub const RH_OWNER: u32 = 0x4000_0001;
pub const RH_NULL: u32 = 0x4000_0007;
pub const ALG_HMAC: u16 = 0x0005;
pub const OBJ_SIGN: u32 = 1 << 18;
pub const SE_HMAC: u8 = 0x00;
pub const HEADER: usize = 10;

pub const CC_NV_UNDEFINE_SPACE: u32 = 0x122;
pub const CC_NV_DEFINE_SPACE: u32 = 0x12A;
pub const CC_CREATE_PRIMARY: u32 = 0x131;
pub const CC_NV_INCREMENT: u32 = 0x134;
pub const CC_NV_WRITE: u32 = 0x137;
pub const CC_NV_WRITE_LOCK: u32 = 0x138;
pub const CC_NV_READ: u32 = 0x14E;
pub const CC_CREATE: u32 = 0x153;
pub const CC_LOAD: u32 = 0x157;
pub const CC_HMAC: u32 = 0x155;
pub const CC_UNSEAL: u32 = 0x15E;
pub const CC_FLUSH_CONTEXT: u32 = 0x165;
pub const CC_NV_READ_PUBLIC: u32 = 0x169;
pub const CC_START_AUTH_SESSION: u32 = 0x176;
pub const CC_GET_CAPABILITY: u32 = 0x17A;

pub const CAP_HANDLES: u32 = 0x1;
pub const CAP_TPM_PROPERTIES: u32 = 0x6;
pub const PT_FAMILY_INDICATOR: u32 = 0x100;
pub const PT_MANUFACTURER: u32 = 0x105;
pub const PT_FIRMWARE_VERSION_1: u32 = 0x10B;
pub const PT_FIRMWARE_VERSION_2: u32 = 0x10C;

pub const ALG_SHA256: u16 = 0x000B;
pub const ALG_AES: u16 = 0x0006;
pub const ALG_KEYEDHASH: u16 = 0x0008;
pub const ALG_NULL: u16 = 0x0010;
pub const ALG_ECC: u16 = 0x0023;
pub const ALG_CFB: u16 = 0x0043;
pub const ECC_NIST_P256: u16 = 0x0003;

pub const NV_AUTHWRITE: u32 = 1 << 2;
pub const NV_TYPE_COUNTER: u32 = 1 << 4;
pub const NV_TYPE_MASK: u32 = 0xF << 4;
pub const NV_WRITELOCKED: u32 = 1 << 11;
pub const NV_WRITEDEFINE: u32 = 1 << 13;
pub const NV_AUTHREAD: u32 = 1 << 18;
pub const NV_NO_DA: u32 = 1 << 25;
pub const NV_ORDERLY: u32 = 1 << 26;
pub const NV_WRITTEN: u32 = 1 << 29;

pub const OBJ_FIXED_TPM: u32 = 1 << 1;
pub const OBJ_FIXED_PARENT: u32 = 1 << 4;
pub const OBJ_SENSITIVE_DATA_ORIGIN: u32 = 1 << 5;
pub const OBJ_USER_WITH_AUTH: u32 = 1 << 6;
pub const OBJ_NO_DA: u32 = 1 << 10;
pub const OBJ_RESTRICTED: u32 = 1 << 16;
pub const OBJ_DECRYPT: u32 = 1 << 17;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HmacAuth {
    pub session: u32,
    pub nonce_caller: Vec<u8>,
    pub attributes: u8,
    pub hmac: [u8; 32],
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Auth {
    None,
    Password,
    Hmac(HmacAuth),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Command {
    pub code: u32,
    pub handles: Vec<u32>,
    pub auth: Auth,
    pub parameters: Zeroizing<Vec<u8>>,
}

pub struct Writer(Zeroizing<Vec<u8>>);

impl Default for Writer {
    fn default() -> Self {
        Self(Zeroizing::new(Vec::with_capacity(1024)))
    }
}

impl Writer {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn u8(&mut self, v: u8) -> &mut Self {
        self.0.push(v);
        self
    }

    pub fn u16(&mut self, v: u16) -> &mut Self {
        self.0.extend_from_slice(&v.to_be_bytes());
        self
    }

    pub fn u32(&mut self, v: u32) -> &mut Self {
        self.0.extend_from_slice(&v.to_be_bytes());
        self
    }

    pub fn bytes(&mut self, v: &[u8]) -> &mut Self {
        self.0.extend_from_slice(v);
        self
    }

    pub fn sized(&mut self, v: &[u8]) -> &mut Self {
        let len = u16::try_from(v.len()).expect("TPM buffers are under 64 KiB");
        self.u16(len).bytes(v)
    }

    pub fn finish(&mut self) -> Zeroizing<Vec<u8>> {
        std::mem::take(self).0
    }
}

pub fn sha256(parts: &[&[u8]]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    for part in parts {
        hasher.update(part);
    }
    hasher.finalize().into()
}

pub fn hmac_sha256(key: &[u8], message: &[u8]) -> [u8; 32] {
    let mut block = [0u8; 64];
    if key.len() > block.len() {
        block[..32].copy_from_slice(&sha256(&[key]));
    } else {
        block[..key.len()].copy_from_slice(key);
    }
    let inner_pad: Vec<u8> = block.iter().map(|b| b ^ 0x36).collect();
    let outer_pad: Vec<u8> = block.iter().map(|b| b ^ 0x5c).collect();
    let inner = sha256(&[&inner_pad, message]);
    sha256(&[&outer_pad, &inner])
}

fn auth_area(auth: &Auth) -> Option<Zeroizing<Vec<u8>>> {
    let mut session = Writer::new();
    match auth {
        Auth::None => return None,
        Auth::Password => {
            session.u32(RS_PW).sized(&[]).u8(0).sized(&[]);
        }
        Auth::Hmac(h) => {
            session
                .u32(h.session)
                .sized(&h.nonce_caller)
                .u8(h.attributes)
                .sized(&h.hmac);
        }
    }
    let session = session.finish();
    let mut area = Writer::new();
    area.u32(session.len() as u32).bytes(&session);
    Some(area.finish())
}

impl Command {
    pub fn new(
        code: u32,
        handles: &[u32],
        authorized: bool,
        parameters: Zeroizing<Vec<u8>>,
    ) -> Self {
        Self {
            code,
            handles: handles.to_vec(),
            auth: if authorized {
                Auth::Password
            } else {
                Auth::None
            },
            parameters,
        }
    }

    pub fn cp_hash(&self, names: &[&[u8]]) -> [u8; 32] {
        let code = self.code.to_be_bytes();
        let mut parts: Vec<&[u8]> = vec![&code];
        parts.extend_from_slice(names);
        parts.push(&self.parameters);
        sha256(&parts)
    }

    pub fn with_session(
        mut self,
        session: u32,
        nonce_tpm: &[u8],
        nonce_caller: Vec<u8>,
        names: &[&[u8]],
    ) -> Self {
        let attributes = 0u8;
        let message = [
            self.cp_hash(names).as_slice(),
            &nonce_caller,
            nonce_tpm,
            &[attributes],
        ]
        .concat();
        self.auth = Auth::Hmac(HmacAuth {
            session,
            nonce_caller,
            attributes,
            hmac: hmac_sha256(&[], &message),
        });
        self
    }

    pub fn encode(&self) -> Zeroizing<Vec<u8>> {
        let mut body = Writer::new();
        for handle in &self.handles {
            body.u32(*handle);
        }
        let area = auth_area(&self.auth);
        if let Some(area) = &area {
            body.bytes(area);
        }
        body.bytes(&self.parameters);
        let body = body.finish();
        let tag = if area.is_some() {
            ST_SESSIONS
        } else {
            ST_NO_SESSIONS
        };
        let mut out = Writer::new();
        out.u16(tag)
            .u32((HEADER + body.len()) as u32)
            .u32(self.code)
            .bytes(&body);
        out.finish()
    }

    pub fn response_handles(&self) -> usize {
        usize::from(matches!(
            self.code,
            CC_CREATE_PRIMARY | CC_LOAD | CC_START_AUTH_SESSION
        ))
    }

    pub fn name(&self) -> &'static str {
        match self.code {
            CC_NV_UNDEFINE_SPACE => "NV_UndefineSpace",
            CC_NV_DEFINE_SPACE => "NV_DefineSpace",
            CC_CREATE_PRIMARY => "CreatePrimary",
            CC_NV_INCREMENT => "NV_Increment",
            CC_NV_WRITE => "NV_Write",
            CC_NV_WRITE_LOCK => "NV_WriteLock",
            CC_NV_READ => "NV_Read",
            CC_CREATE => "Create",
            CC_LOAD => "Load",
            CC_UNSEAL => "Unseal",
            CC_HMAC => "HMAC",
            CC_FLUSH_CONTEXT => "FlushContext",
            CC_NV_READ_PUBLIC => "NV_ReadPublic",
            CC_START_AUTH_SESSION => "StartAuthSession",
            CC_GET_CAPABILITY => "GetCapability",
            _ => "command",
        }
    }
}

pub struct Reader<'a> {
    buf: &'a [u8],
    command: &'static str,
}

impl<'a> Reader<'a> {
    pub fn new(buf: &'a [u8], command: &'static str) -> Self {
        Self { buf, command }
    }

    fn take(&mut self, n: usize) -> Result<&'a [u8], TpmError> {
        let (head, rest) = self
            .buf
            .split_at_checked(n)
            .ok_or_else(|| TpmError::malformed(self.command))?;
        self.buf = rest;
        Ok(head)
    }

    pub fn u8(&mut self) -> Result<u8, TpmError> {
        Ok(self.take(1)?[0])
    }

    pub fn u16(&mut self) -> Result<u16, TpmError> {
        Ok(u16::from_be_bytes(self.take(2)?.try_into().expect("2")))
    }

    pub fn u32(&mut self) -> Result<u32, TpmError> {
        Ok(u32::from_be_bytes(self.take(4)?.try_into().expect("4")))
    }

    pub fn sized(&mut self) -> Result<&'a [u8], TpmError> {
        let len = self.u16()?;
        self.take(usize::from(len))
    }

    pub fn rest(&mut self) -> &'a [u8] {
        std::mem::take(&mut self.buf)
    }

    pub fn end(&self) -> Result<(), TpmError> {
        if self.buf.is_empty() {
            Ok(())
        } else {
            Err(TpmError::malformed(self.command))
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct Response {
    pub handles: Vec<u32>,
    pub parameters: Zeroizing<Vec<u8>>,
}

pub fn response_code(bytes: &[u8]) -> Option<u32> {
    bytes
        .get(6..HEADER)
        .map(|rc| u32::from_be_bytes(rc.try_into().expect("4")))
}

pub fn parse_response(command: &Command, bytes: &[u8]) -> Result<Response, TpmError> {
    let name = command.name();
    let mut r = Reader::new(bytes, name);
    let tag = r.u16()?;
    let size = r.u32()?;
    let rc = r.u32()?;
    if size as usize != bytes.len() {
        return Err(TpmError::malformed(name));
    }
    if rc != 0 {
        return Err(Rc::error(rc, name));
    }
    let handles = (0..command.response_handles())
        .map(|_| r.u32())
        .collect::<Result<Vec<_>, _>>()?;
    let parameters = match tag {
        ST_SESSIONS => {
            let len = r.u32()? as usize;
            Zeroizing::new(r.take(len)?.to_vec())
        }
        ST_NO_SESSIONS => Zeroizing::new(r.rest().to_vec()),
        _ => return Err(TpmError::malformed(name)),
    };
    Ok(Response {
        handles,
        parameters,
    })
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NvPublic {
    pub index: u32,
    pub name_alg: u16,
    pub attributes: u32,
    pub auth_policy: Vec<u8>,
    pub data_size: u16,
}

impl NvPublic {
    pub fn new(index: u32, attributes: u32, data_size: u16) -> Self {
        Self {
            index,
            name_alg: ALG_SHA256,
            attributes,
            auth_policy: Vec::new(),
            data_size,
        }
    }

    fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.u32(self.index)
            .u16(self.name_alg)
            .u32(self.attributes)
            .sized(&self.auth_policy)
            .u16(self.data_size);
        w.finish().to_vec()
    }

    pub fn name(&self) -> Vec<u8> {
        [
            self.name_alg.to_be_bytes().as_slice(),
            &sha256(&[&self.encode()]),
        ]
        .concat()
    }

    fn decode(bytes: &[u8]) -> Result<Self, TpmError> {
        let mut r = Reader::new(bytes, "NV_ReadPublic");
        let public = Self {
            index: r.u32()?,
            name_alg: r.u16()?,
            attributes: r.u32()?,
            auth_policy: r.sized()?.to_vec(),
            data_size: r.u16()?,
        };
        r.end()?;
        Ok(public)
    }
}

pub fn get_capability(capability: u32, property: u32, count: u32) -> Command {
    let mut w = Writer::new();
    w.u32(capability).u32(property).u32(count);
    Command::new(CC_GET_CAPABILITY, &[], false, w.finish())
}

pub enum Capability {
    Handles(Vec<u32>),
    Properties(Vec<(u32, u32)>),
}

pub fn parse_capability(parameters: &[u8]) -> Result<(bool, Capability), TpmError> {
    let mut r = Reader::new(parameters, "GetCapability");
    let more = r.u8()? != 0;
    let capability = r.u32()?;
    let count = r.u32()?;
    let data = match capability {
        CAP_HANDLES => Capability::Handles((0..count).map(|_| r.u32()).collect::<Result<_, _>>()?),
        CAP_TPM_PROPERTIES => Capability::Properties(
            (0..count)
                .map(|_| Ok((r.u32()?, r.u32()?)))
                .collect::<Result<_, TpmError>>()?,
        ),
        _ => return Err(TpmError::malformed("GetCapability")),
    };
    r.end()?;
    Ok((more, data))
}

pub fn nv_define_space(auth: u32, public: &NvPublic) -> Command {
    let mut w = Writer::new();
    w.sized(&[]).sized(&public.encode());
    Command::new(CC_NV_DEFINE_SPACE, &[auth], true, w.finish())
}

pub fn nv_undefine_space(auth: u32, index: u32) -> Command {
    Command::new(
        CC_NV_UNDEFINE_SPACE,
        &[auth, index],
        true,
        Zeroizing::default(),
    )
}

pub fn nv_increment(index: u32) -> Command {
    Command::new(CC_NV_INCREMENT, &[index, index], true, Zeroizing::default())
}

pub fn nv_read(index: u32, size: u16, offset: u16) -> Command {
    let mut w = Writer::new();
    w.u16(size).u16(offset);
    Command::new(CC_NV_READ, &[index, index], true, w.finish())
}

pub fn parse_nv_read(parameters: &[u8]) -> Result<Vec<u8>, TpmError> {
    let mut r = Reader::new(parameters, "NV_Read");
    let data = r.sized()?.to_vec();
    r.end()?;
    Ok(data)
}

pub fn nv_write(index: u32, data: &[u8], offset: u16) -> Command {
    let mut w = Writer::new();
    w.sized(data).u16(offset);
    Command::new(CC_NV_WRITE, &[index, index], true, w.finish())
}

pub fn nv_write_lock(index: u32) -> Command {
    Command::new(
        CC_NV_WRITE_LOCK,
        &[index, index],
        true,
        Zeroizing::default(),
    )
}

pub fn nv_read_public(index: u32) -> Command {
    Command::new(CC_NV_READ_PUBLIC, &[index], false, Zeroizing::default())
}

pub fn parse_nv_read_public(parameters: &[u8]) -> Result<NvPublic, TpmError> {
    let mut r = Reader::new(parameters, "NV_ReadPublic");
    let public = NvPublic::decode(r.sized()?)?;
    let name = r.sized()?;
    r.end()?;
    if name != public.name() {
        return Err(TpmError::fatal(
            "NV_ReadPublic: the Name does not match the public area",
        ));
    }
    Ok(public)
}

pub fn start_auth_session(nonce_caller: &[u8]) -> Command {
    let mut w = Writer::new();
    w.sized(nonce_caller)
        .sized(&[])
        .u8(SE_HMAC)
        .u16(ALG_NULL)
        .u16(ALG_SHA256);
    Command::new(
        CC_START_AUTH_SESSION,
        &[RH_NULL, RH_NULL],
        false,
        w.finish(),
    )
}

pub fn parse_start_auth_session(parameters: &[u8]) -> Result<Vec<u8>, TpmError> {
    let mut r = Reader::new(parameters, "StartAuthSession");
    let nonce = r.sized()?.to_vec();
    r.end()?;
    Ok(nonce)
}

pub fn storage_primary_template() -> Zeroizing<Vec<u8>> {
    let mut w = Writer::new();
    w.u16(ALG_ECC)
        .u16(ALG_SHA256)
        .u32(
            OBJ_FIXED_TPM
                | OBJ_FIXED_PARENT
                | OBJ_SENSITIVE_DATA_ORIGIN
                | OBJ_USER_WITH_AUTH
                | OBJ_NO_DA
                | OBJ_RESTRICTED
                | OBJ_DECRYPT,
        )
        .sized(&[])
        .u16(ALG_AES)
        .u16(128)
        .u16(ALG_CFB)
        .u16(ALG_NULL)
        .u16(ECC_NIST_P256)
        .u16(ALG_NULL)
        .sized(&[])
        .sized(&[]);
    w.finish()
}

pub fn sealed_object_template() -> Zeroizing<Vec<u8>> {
    let mut w = Writer::new();
    w.u16(ALG_KEYEDHASH)
        .u16(ALG_SHA256)
        .u32(OBJ_FIXED_TPM | OBJ_FIXED_PARENT | OBJ_USER_WITH_AUTH | OBJ_NO_DA)
        .sized(&[])
        .u16(ALG_NULL)
        .sized(&[]);
    w.finish()
}

fn sensitive_create(data: &[u8]) -> Zeroizing<Vec<u8>> {
    let mut inner = Writer::new();
    inner.sized(&[]).sized(data);
    inner.finish()
}

fn creation_tail(w: &mut Writer) {
    w.sized(&[]).u32(0);
}

pub fn hmac_key_template() -> Zeroizing<Vec<u8>> {
    let mut w = Writer::new();
    w.u16(ALG_KEYEDHASH)
        .u16(ALG_SHA256)
        .u32(
            OBJ_FIXED_TPM
                | OBJ_FIXED_PARENT
                | OBJ_SENSITIVE_DATA_ORIGIN
                | OBJ_USER_WITH_AUTH
                | OBJ_NO_DA
                | OBJ_SIGN,
        )
        .sized(&[])
        .u16(ALG_HMAC)
        .u16(ALG_SHA256)
        .sized(&[]);
    w.finish()
}

pub fn parse_primary_name(parameters: &[u8]) -> Result<Vec<u8>, TpmError> {
    let mut r = Reader::new(parameters, "CreatePrimary");
    let public = r.sized()?.to_vec();
    r.sized()?;
    r.sized()?;
    r.u16()?;
    r.u32()?;
    r.sized()?;
    let name = r.sized()?.to_vec();
    r.end()?;
    let computed = [
        public
            .get(2..4)
            .ok_or_else(|| TpmError::malformed("CreatePrimary"))?,
        &sha256(&[&public]),
    ]
    .concat();
    if name != computed {
        return Err(TpmError::fatal(
            "CreatePrimary: the Name does not match the public area",
        ));
    }
    Ok(name)
}

pub fn hmac(key: u32, data: &[u8]) -> Command {
    let mut w = Writer::new();
    w.sized(data).u16(ALG_SHA256);
    Command::new(CC_HMAC, &[key], true, w.finish())
}

pub fn create_primary(hierarchy: u32, template: &[u8]) -> Command {
    let mut w = Writer::new();
    w.sized(&sensitive_create(&[])).sized(template);
    creation_tail(&mut w);
    Command::new(CC_CREATE_PRIMARY, &[hierarchy], true, w.finish())
}

pub fn create(parent: u32, template: &[u8], data: &[u8]) -> Command {
    let mut w = Writer::new();
    w.sized(&sensitive_create(data)).sized(template);
    creation_tail(&mut w);
    Command::new(CC_CREATE, &[parent], true, w.finish())
}

pub struct Created {
    pub private: Vec<u8>,
    pub public: Vec<u8>,
}

pub fn parse_create(parameters: &[u8]) -> Result<Created, TpmError> {
    let mut r = Reader::new(parameters, "Create");
    Ok(Created {
        private: r.sized()?.to_vec(),
        public: r.sized()?.to_vec(),
    })
}

pub fn load(parent: u32, private: &[u8], public: &[u8]) -> Command {
    let mut w = Writer::new();
    w.sized(private).sized(public);
    Command::new(CC_LOAD, &[parent], true, w.finish())
}

pub fn unseal(item: u32) -> Command {
    Command::new(CC_UNSEAL, &[item], true, Zeroizing::default())
}

pub fn parse_unseal(parameters: &[u8]) -> Result<Zeroizing<Vec<u8>>, TpmError> {
    let mut r = Reader::new(parameters, "Unseal");
    let data = Zeroizing::new(r.sized()?.to_vec());
    r.end()?;
    Ok(data)
}

pub fn flush_context(handle: u32) -> Command {
    let mut w = Writer::new();
    w.u32(handle);
    Command::new(CC_FLUSH_CONTEXT, &[], false, w.finish())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::{Class, RC_HANDLE};

    fn hex(s: &str) -> Zeroizing<Vec<u8>> {
        let s: String = s.split_whitespace().collect();
        Zeroizing::new(
            (0..s.len())
                .step_by(2)
                .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
                .collect(),
        )
    }

    const PW: &str = "00000009 40000009 0000 00 0000";

    #[test]
    fn get_capability_manufacturer_matches_the_probe() {
        let expected = hex("8001 00000016 0000017A 00000006 00000105 00000001");
        assert_eq!(
            get_capability(CAP_TPM_PROPERTIES, PT_MANUFACTURER, 1).encode(),
            expected
        );
    }

    #[test]
    fn nv_define_space_counter_matches_the_probe() {
        let expected = hex(&format!(
            "8002 0000002D 0000012A 40000001 {PW} 0000 000E 01504A5E 000B 02040014 0000 0008"
        ));
        let public = NvPublic::new(0x0150_4A5E, 0x0204_0014, 8);
        assert_eq!(nv_define_space(RH_OWNER, &public).encode(), expected);
        assert_eq!(
            NV_TYPE_COUNTER | NV_AUTHWRITE | NV_AUTHREAD | NV_NO_DA,
            0x0204_0014
        );
        assert_eq!(
            NV_AUTHWRITE | NV_WRITEDEFINE | NV_AUTHREAD | NV_NO_DA,
            0x0204_2004
        );
    }

    #[test]
    fn nv_increment_read_undefine_match_the_probe() {
        assert_eq!(
            nv_increment(0x0150_4A5E).encode(),
            hex(&format!("8002 0000001F 00000134 01504A5E 01504A5E {PW}"))
        );
        assert_eq!(
            nv_read(0x0150_4A5E, 8, 0).encode(),
            hex(&format!(
                "8002 00000023 0000014E 01504A5E 01504A5E {PW} 0008 0000"
            ))
        );
        assert_eq!(
            nv_undefine_space(RH_OWNER, 0x0150_4A5E).encode(),
            hex(&format!("8002 0000001F 00000122 40000001 01504A5E {PW}"))
        );
        assert_eq!(
            nv_read_public(0x0150_4A5F).encode(),
            hex("8001 0000000E 00000169 01504A5F")
        );
        assert_eq!(
            get_capability(CAP_HANDLES, 0x0100_0000, 64).encode(),
            hex("8001 00000016 0000017A 00000001 01000000 00000040")
        );
    }

    #[test]
    fn nv_write_and_lock() {
        assert_eq!(
            nv_write(0x0180_0001, &[0xAA, 0xBB], 0).encode(),
            hex(&format!(
                "8002 00000025 00000137 01800001 01800001 {PW} 0002 AABB 0000"
            ))
        );
        assert_eq!(
            nv_write_lock(0x0180_0001).encode(),
            hex(&format!("8002 0000001F 00000138 01800001 01800001 {PW}"))
        );
    }

    #[test]
    fn seal_commands() {
        let primary = hex("0023 000B 00030472 0000 0006 0080 0043 0010 0003 0010 0000 0000");
        assert_eq!(storage_primary_template(), primary);
        assert_eq!(
            create_primary(RH_OWNER, &primary).encode(),
            hex(&format!(
                "8002 00000043 00000131 40000001 {PW} 0004 0000 0000 001A {} 0000 00000000",
                "0023 000B 00030472 0000 0006 0080 0043 0010 0003 0010 0000 0000"
            ))
        );
        let sealed = hex("0008 000B 00000452 0000 0010 0000");
        assert_eq!(sealed_object_template(), sealed);
        let secret = [0x11u8; 4];
        assert_eq!(
            create(0x8000_0000, &sealed, &secret).encode(),
            hex(&format!(
                "8002 0000003B 00000153 80000000 {PW} 0008 0000 0004 11111111 000E {} 0000 00000000",
                "0008 000B 00000452 0000 0010 0000"
            ))
        );
        assert_eq!(
            load(0x8000_0000, &[1, 2], &[3]).encode(),
            hex(&format!(
                "8002 00000022 00000157 80000000 {PW} 0002 0102 0001 03"
            ))
        );
        assert_eq!(
            unseal(0x8000_0001).encode(),
            hex(&format!("8002 0000001B 0000015E 80000001 {PW}"))
        );
        assert_eq!(
            flush_context(0x8000_0001).encode(),
            hex("8001 0000000E 00000165 80000001")
        );
    }

    #[test]
    fn responses() {
        let read = nv_read(0x0150_4A5E, 8, 0);
        let ok = hex("8002 0000001D 00000000 0000000A 0008 0000000000000003 0000 00 0000");
        let parsed = parse_response(&read, &ok).unwrap();
        assert_eq!(
            parse_nv_read(&parsed.parameters).unwrap(),
            vec![0, 0, 0, 0, 0, 0, 0, 3]
        );

        let missing = hex("8001 0000000A 0000018B");
        let err = parse_response(&read, &missing).unwrap_err();
        assert_eq!(err.class, Class::Gone);
        assert!(err.is_rc(RC_HANDLE));

        let truncated = hex("8002 0000001D 00000000 0000000A 0008 00");
        assert_eq!(
            parse_response(&read, &truncated).unwrap_err().class,
            Class::Fatal
        );

        let primary = create_primary(RH_OWNER, &storage_primary_template());
        let created = hex("8002 00000019 00000000 80000000 00000002 0000 0000 00 0000");
        let parsed = parse_response(&primary, &created).unwrap();
        assert_eq!(parsed.handles, vec![0x8000_0000]);
        assert_eq!(*parsed.parameters, vec![0, 0]);
    }

    #[test]
    fn responses_captured_on_intel_ptt() {
        let manufacturer = hex("80010000001b0000000001000000060000000100000105494e5443");
        let command = get_capability(CAP_TPM_PROPERTIES, PT_MANUFACTURER, 1);
        let parsed = parse_response(&command, &manufacturer).unwrap();
        let Capability::Properties(props) = parse_capability(&parsed.parameters).unwrap().1 else {
            panic!("properties")
        };
        assert_eq!(props, vec![(PT_MANUFACTURER, u32::from_be_bytes(*b"INTC"))]);

        let missing = hex("80010000000a0000008b");
        for command in [nv_read_public(0x01BF_FFFF), nv_increment(0x01BF_FFFF)] {
            let e = parse_response(&command, &missing).unwrap_err();
            assert_eq!(e.class, Class::Gone);
            assert!(e.is_rc(RC_HANDLE));
        }
    }

    #[test]
    fn capability_and_public() {
        let manufacturer = hex("00 00000006 00000001 00000105 494E5443");
        let (more, cap) = parse_capability(&manufacturer).unwrap();
        assert!(!more);
        let Capability::Properties(props) = cap else {
            panic!("properties")
        };
        assert_eq!(props, vec![(PT_MANUFACTURER, u32::from_be_bytes(*b"INTC"))]);

        let handles = hex("01 00000001 00000002 01800001 01800002");
        let (more, cap) = parse_capability(&handles).unwrap();
        assert!(more);
        let Capability::Handles(list) = cap else {
            panic!("handles")
        };
        assert_eq!(list, vec![0x0180_0001, 0x0180_0002]);

        let area = hex("01800001 000B 22042804 0000 0020");
        let name = [&[0x00, 0x0B][..], &sha256(&[&area])].concat();
        let mut w = Writer::new();
        w.sized(&area).sized(&name);
        let parsed = parse_nv_read_public(&w.finish()).unwrap();
        assert_eq!(parsed.index, 0x0180_0001);
        assert_eq!(parsed.attributes, 0x2204_2804);
        assert_eq!(parsed.data_size, 32);
        assert_eq!(parsed.name(), name);

        let mut w = Writer::new();
        w.sized(&area).sized(&[0x00, 0x0B, 0, 0]);
        assert_eq!(
            parse_nv_read_public(&w.finish()).unwrap_err().class,
            Class::Fatal
        );
    }
}
