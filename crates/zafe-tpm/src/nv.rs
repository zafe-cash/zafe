use std::{
    fs, io,
    path::Path,
    sync::{Mutex, MutexGuard},
};

use rand::{Rng, RngCore};
use serde::{Deserialize, Serialize};
use zafe_proto::version::{self, DecodeError, Format};

use crate::{
    anchor::{AnchorError, Counter},
    command::{
        self, Command, NvPublic, ALG_SHA256, NV_AUTHREAD, NV_AUTHWRITE, NV_NO_DA, NV_TYPE_COUNTER,
        NV_WRITEDEFINE, NV_WRITELOCKED, NV_WRITTEN, RH_OWNER,
    },
    durable,
    error::{Class, TpmError, RC_HANDLE},
    transport::{Repeat, Tpm},
    ANCHOR_FILE,
};

pub const OWNER_FIRST: u32 = 0x0180_0000;
pub const OWNER_LAST: u32 = 0x01BF_FFFF;
pub const COUNTER_ATTRIBUTES: u32 = NV_TYPE_COUNTER | NV_AUTHWRITE | NV_AUTHREAD | NV_NO_DA;
pub const INSTALL_ID_ATTRIBUTES: u32 = NV_AUTHWRITE | NV_WRITEDEFINE | NV_AUTHREAD | NV_NO_DA;
const COUNTER_SIZE: u16 = 8;
const INSTALL_ID_SIZE: u16 = 32;
const INSTALL_ID_RANDOM: usize = 28;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct AnchorRecord {
    pub counter: u32,
    pub install_id_index: u32,
    pub install_id: [u8; 32],
}

pub fn bound_counter(install_id: &[u8; 32]) -> u32 {
    u32::from_be_bytes(install_id[INSTALL_ID_RANDOM..].try_into().expect("4 bytes"))
}

pub fn new_install_id(counter: u32, rng: &mut impl RngCore) -> [u8; 32] {
    let mut id = [0u8; 32];
    rng.fill_bytes(&mut id[..INSTALL_ID_RANDOM]);
    id[INSTALL_ID_RANDOM..].copy_from_slice(&counter.to_be_bytes());
    id
}

impl AnchorRecord {
    pub fn encode(&self) -> Vec<u8> {
        version::encode(Format::NonceAnchor, self).expect("a fixed-size record encodes")
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, DecodeError> {
        version::decode(Format::NonceAnchor, bytes)
    }

    pub fn load(path: &Path) -> Result<Option<Self>, TpmError> {
        match fs::read(path) {
            Ok(bytes) => Self::decode(&bytes)
                .map(Some)
                .map_err(|e| TpmError::fatal(format!("{}: {e}", path.display()))),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(TpmError::transient(format!("{}: {e}", path.display()))),
        }
    }

    pub fn is_bound(&self) -> bool {
        bound_counter(&self.install_id) == self.counter && self.counter != self.install_id_index
    }
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn read_public(tpm: &mut Tpm, index: u32) -> Result<NvPublic, TpmError> {
    let response = tpm.run(&command::nv_read_public(index), Repeat::WhenNotExecuted)?;
    command::parse_nv_read_public(&response.parameters)
}

#[derive(Clone, Copy)]
pub struct Shape {
    pub attributes: &'static [u32],
    pub size: u16,
    pub what: &'static str,
}

pub const COUNTER: Shape = Shape {
    attributes: &[COUNTER_ATTRIBUTES | NV_WRITTEN],
    size: COUNTER_SIZE,
    what: "counter",
};
const NEW_COUNTER: Shape = Shape {
    attributes: &[COUNTER_ATTRIBUTES, COUNTER_ATTRIBUTES | NV_WRITTEN],
    size: COUNTER_SIZE,
    what: "counter",
};
pub const INSTALL_ID: Shape = Shape {
    attributes: &[INSTALL_ID_ATTRIBUTES | NV_WRITTEN | NV_WRITELOCKED],
    size: INSTALL_ID_SIZE,
    what: "install id",
};

fn named(tpm: &mut Tpm, index: u32, shape: Shape) -> Result<Vec<u8>, TpmError> {
    let public = read_public(tpm, index)?;
    let matches = public.index == index
        && public.name_alg == ALG_SHA256
        && shape.attributes.contains(&public.attributes)
        && public.auth_policy.is_empty()
        && public.data_size == shape.size;
    if matches {
        Ok(public.name())
    } else {
        Err(TpmError::gone(format!(
            "NV index {index:#010x} is not our {} (attributes {:#010x}, size {})",
            shape.what, public.attributes, public.data_size
        )))
    }
}

fn authorized(
    tpm: &mut Tpm,
    index: u32,
    shape: Shape,
    command: &Command,
) -> Result<command::Response, TpmError> {
    let name = named(tpm, index, shape)?;
    tpm.run_in_session(command, &[&name, &name], Repeat::WhenNotExecuted)
}

fn session_read(tpm: &mut Tpm, index: u32, shape: Shape) -> Result<Vec<u8>, TpmError> {
    let response = authorized(tpm, index, shape, &command::nv_read(index, shape.size, 0))?;
    let data = command::parse_nv_read(&response.parameters)?;
    if data.len() != usize::from(shape.size) {
        return Err(TpmError::malformed("NV_Read"));
    }
    Ok(data)
}

pub fn check_counter(tpm: &mut Tpm, index: u32) -> Result<(), TpmError> {
    named(tpm, index, COUNTER).map(drop)
}

pub fn read_install_id(tpm: &mut Tpm, index: u32) -> Result<[u8; 32], TpmError> {
    let data = session_read(tpm, index, INSTALL_ID)?;
    Ok(data.try_into().expect("32 bytes"))
}

pub fn read_counter(tpm: &mut Tpm, index: u32) -> Result<u64, TpmError> {
    let data = session_read(tpm, index, COUNTER)?;
    Ok(u64::from_be_bytes(data.try_into().expect("8 bytes")))
}

fn increment_shaped(tpm: &mut Tpm, index: u32, shape: Shape) -> Result<(), TpmError> {
    authorized(tpm, index, shape, &command::nv_increment(index)).map(drop)
}

pub fn increment(tpm: &mut Tpm, index: u32) -> Result<(), TpmError> {
    increment_shaped(tpm, index, COUNTER)
}

type Opener = Box<dyn Fn() -> Result<Tpm, TpmError> + Send + Sync>;

pub struct TpmCounter {
    record: AnchorRecord,
    open: Opener,
    tpm: Mutex<Option<Tpm>>,
    install_id: Mutex<Option<[u8; 32]>>,
}

impl TpmCounter {
    pub fn new(record: AnchorRecord) -> Self {
        Self::with_opener(record, Box::new(Tpm::open))
    }

    pub fn with_opener(record: AnchorRecord, open: Opener) -> Self {
        Self {
            record,
            open,
            tpm: Mutex::new(None),
            install_id: Mutex::new(None),
        }
    }

    pub fn record(&self) -> &AnchorRecord {
        &self.record
    }

    fn with<R>(&self, f: impl FnOnce(&mut Tpm) -> Result<R, TpmError>) -> Result<R, TpmError> {
        let mut guard = lock(&self.tpm);
        let tpm = match guard.as_mut() {
            Some(tpm) => tpm,
            None => guard.insert((self.open)()?),
        };
        let result = f(tpm);
        if matches!(&result, Err(e) if e.code.is_none_or(|code| code > 0xFFFF)) {
            *guard = None;
        }
        result
    }

    fn verified(&self) -> Result<[u8; 32], TpmError> {
        let mut cached = lock(&self.install_id);
        if let Some(id) = *cached {
            return Ok(id);
        }
        let record = &self.record;
        if !record.is_bound() {
            return Err(TpmError::gone(
                "anchor.bin names a counter its install id is not bound to",
            ));
        }
        let id = self.with(|tpm| read_install_id(tpm, record.install_id_index))?;
        if id != record.install_id {
            return Err(TpmError::gone(
                "the install id index holds another install's id",
            ));
        }
        *cached = Some(id);
        Ok(id)
    }
}

impl Counter for TpmCounter {
    fn read(&self) -> Result<u64, AnchorError> {
        self.verified()?;
        Ok(self.with(|tpm| read_counter(tpm, self.record.counter))?)
    }

    fn increment(&self) -> Result<(), AnchorError> {
        self.verified()?;
        Ok(self.with(|tpm| increment(tpm, self.record.counter))?)
    }

    fn install_id(&self) -> Result<[u8; 32], AnchorError> {
        Ok(self.verified()?)
    }

    fn handles(&self) -> [u32; 2] {
        [self.record.counter, self.record.install_id_index]
    }
}

fn pick(taken: &mut Vec<u32>, rng: &mut impl RngCore) -> u32 {
    loop {
        let index = rng.gen_range(OWNER_FIRST..=OWNER_LAST);
        if !taken.contains(&index) {
            taken.push(index);
            return index;
        }
    }
}

fn undefine(tpm: &mut Tpm, index: u32) -> Result<(), TpmError> {
    match tpm.run(
        &command::nv_undefine_space(RH_OWNER, index),
        Repeat::WhenNotExecuted,
    ) {
        Err(e) if e.is_rc(RC_HANDLE) => Ok(()),
        other => other.map(drop),
    }
}

pub type Log<'a> = &'a mut dyn FnMut(String);

pub fn install(
    tpm: &mut Tpm,
    rng: &mut impl RngCore,
    log: Log<'_>,
) -> Result<AnchorRecord, TpmError> {
    let mut taken = tpm.handles(OWNER_FIRST, OWNER_LAST)?;
    let counter = pick(&mut taken, rng);
    let install_id_index = pick(&mut taken, rng);
    log(format!(
        "picked counter {counter:#010x} and install id {install_id_index:#010x}"
    ));
    tpm.run(
        &command::nv_define_space(
            RH_OWNER,
            &NvPublic::new(counter, COUNTER_ATTRIBUTES, COUNTER_SIZE),
        ),
        Repeat::Never,
    )?;
    log(format!("defined counter {counter:#010x}"));
    let mut defined = vec![counter];
    let result = define_rest(tpm, rng, counter, install_id_index, &mut defined, log);
    if let Err(e) = &result {
        log(format!("failed: {e}"));
        for index in defined {
            match undefine(tpm, index) {
                Ok(()) => log(format!("undid {index:#010x}")),
                Err(u) => log(format!("could not undo {index:#010x}: {u}")),
            }
        }
    }
    result
}

fn define_rest(
    tpm: &mut Tpm,
    rng: &mut impl RngCore,
    counter: u32,
    install_id_index: u32,
    defined: &mut Vec<u32>,
    log: Log<'_>,
) -> Result<AnchorRecord, TpmError> {
    increment_shaped(tpm, counter, NEW_COUNTER)?;
    log(format!(
        "counter {counter:#010x} reads {}",
        read_counter(tpm, counter)?
    ));
    tpm.run(
        &command::nv_define_space(
            RH_OWNER,
            &NvPublic::new(install_id_index, INSTALL_ID_ATTRIBUTES, INSTALL_ID_SIZE),
        ),
        Repeat::Never,
    )?;
    defined.push(install_id_index);
    log(format!("defined install id {install_id_index:#010x}"));
    let install_id = new_install_id(counter, rng);
    tpm.run(
        &command::nv_write(install_id_index, &install_id, 0),
        Repeat::WhenNotExecuted,
    )?;
    tpm.run(
        &command::nv_write_lock(install_id_index),
        Repeat::WhenNotExecuted,
    )?;
    if read_install_id(tpm, install_id_index)? != install_id {
        return Err(TpmError::fatal("the install id did not read back"));
    }
    log(format!(
        "install id {install_id_index:#010x} written, locked and read back"
    ));
    Ok(AnchorRecord {
        counter,
        install_id_index,
        install_id,
    })
}

#[derive(Debug, PartialEq, Eq)]
pub enum Removed {
    Removed,
    AlreadyGone,
    NotOurs(String),
}

fn absent_or_foreign(e: TpmError) -> Result<Removed, TpmError> {
    if e.is_rc(RC_HANDLE) {
        Ok(Removed::AlreadyGone)
    } else if e.class == Class::Gone {
        Ok(Removed::NotOurs(e.to_string()))
    } else {
        Err(e)
    }
}

fn remove_counter(tpm: &mut Tpm, counter: u32) -> Result<Removed, TpmError> {
    match check_counter(tpm, counter) {
        Ok(()) => undefine(tpm, counter).map(|()| Removed::Removed),
        Err(e) => absent_or_foreign(e),
    }
}

fn remove_install_id(
    tpm: &mut Tpm,
    index: u32,
    counter: u32,
    expected: Option<&[u8; 32]>,
) -> Result<Removed, TpmError> {
    match read_install_id(tpm, index) {
        Ok(id) if bound_counter(&id) != counter => {
            Ok(Removed::NotOurs("bound to another counter".into()))
        }
        Ok(id) if expected.is_some_and(|e| *e != id) => {
            Ok(Removed::NotOurs("another install's id".into()))
        }
        Ok(_) => undefine(tpm, index).map(|()| Removed::Removed),
        Err(e) => absent_or_foreign(e),
    }
}

fn keep_counter(tpm: &mut Tpm, counter: u32) -> Result<Removed, TpmError> {
    match read_public(tpm, counter) {
        Ok(_) => Ok(Removed::NotOurs(
            "left in place: no install id of ours is bound to it".into(),
        )),
        Err(e) => absent_or_foreign(e),
    }
}

pub fn uninstall(tpm: &mut Tpm, record: &AnchorRecord) -> Result<(Removed, Removed), TpmError> {
    let install_id = remove_install_id(
        tpm,
        record.install_id_index,
        record.counter,
        Some(&record.install_id),
    )?;
    let counter = match install_id {
        Removed::Removed => remove_counter(tpm, record.counter)?,
        _ => keep_counter(tpm, record.counter)?,
    };
    Ok((counter, install_id))
}

pub fn uninstall_handles(
    tpm: &mut Tpm,
    counter: u32,
    install_id_index: u32,
) -> Result<(Removed, Removed), TpmError> {
    let install_id = remove_install_id(tpm, install_id_index, counter, None)?;
    let counter = match install_id {
        Removed::Removed | Removed::AlreadyGone => remove_counter(tpm, counter)?,
        Removed::NotOurs(_) => keep_counter(tpm, counter)?,
    };
    Ok((counter, install_id))
}

pub fn install_in(tpm: &mut Tpm, dir: &Path, log: Log<'_>) -> Result<AnchorRecord, TpmError> {
    fs::create_dir_all(dir).map_err(|e| TpmError::fatal(format!("{}: {e}", dir.display())))?;
    install_record(tpm, &dir.join(ANCHOR_FILE), log)
}

pub fn install_record(tpm: &mut Tpm, path: &Path, log: Log<'_>) -> Result<AnchorRecord, TpmError> {
    match AnchorRecord::load(path) {
        Ok(None) => {}
        Ok(Some(old)) => {
            match check_counter(tpm, old.counter) {
                Ok(()) => {
                    return Err(TpmError::fatal(format!(
                        "already secured: {} and its counter {:#010x} exist",
                        path.display(),
                        old.counter
                    )))
                }
                Err(e) if e.class == Class::Gone => {}
                Err(e) => return Err(e),
            }
            let left = remove_install_id(
                tpm,
                old.install_id_index,
                old.counter,
                Some(&old.install_id),
            )?;
            log(format!(
                "old install id {:#010x}: {left:?}",
                old.install_id_index
            ));
        }
        Err(e) if e.class == Class::Fatal => log(format!("replacing an unreadable record: {e}")),
        Err(e) => return Err(e),
    }
    let record = install(tpm, &mut rand::rngs::OsRng, log)?;
    if let Err(e) = crate::anchors::write_record(path, &record.encode()) {
        log(format!("could not write {}: {e}", path.display()));
        log(format!("undo: {:?}", uninstall(tpm, &record)));
        return Err(e);
    }
    log(format!("wrote {}", path.display()));
    Ok(record)
}

pub fn uninstall_in(tpm: &mut Tpm, dir: &Path) -> Result<Option<(Removed, Removed)>, TpmError> {
    uninstall_record(tpm, &dir.join(ANCHOR_FILE))
}

pub fn uninstall_record(
    tpm: &mut Tpm,
    path: &Path,
) -> Result<Option<(Removed, Removed)>, TpmError> {
    let Some(record) = AnchorRecord::load(path)? else {
        return Ok(None);
    };
    let removed = uninstall(tpm, &record)?;
    crate::anchors::refuse_link(path)?;
    durable::remove(path).map_err(|e| TpmError::fatal(format!("{}: {e}", path.display())))?;
    Ok(Some(removed))
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use rand::SeedableRng;

    use super::*;
    use crate::{command::*, transport::script::Script};

    const SESSION: u32 = 0x0300_0000;
    const NONCE_TPM: [u8; 32] = [0x11; 32];
    const NONCE: [u8; 32] = [0xA5; 32];

    fn ok(parameters: &[u8]) -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_SESSIONS)
            .u32((HEADER + 4 + parameters.len() + 5) as u32)
            .u32(0)
            .u32(parameters.len() as u32)
            .bytes(parameters)
            .sized(&[])
            .u8(1)
            .sized(&[]);
        w.finish().to_vec()
    }

    fn plain(parameters: &[u8]) -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_NO_SESSIONS)
            .u32((HEADER + parameters.len()) as u32)
            .u32(0)
            .bytes(parameters);
        w.finish().to_vec()
    }

    fn fail(rc: u32) -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_NO_SESSIONS).u32(HEADER as u32).u32(rc);
        w.finish().to_vec()
    }

    fn public_of(index: u32, attributes: u32, size: u16) -> NvPublic {
        NvPublic::new(index, attributes, size)
    }

    fn read_public_response(public: &NvPublic) -> Vec<u8> {
        let mut inner = Writer::new();
        inner
            .u32(public.index)
            .u16(public.name_alg)
            .u32(public.attributes)
            .sized(&public.auth_policy)
            .u16(public.data_size);
        let mut w = Writer::new();
        w.sized(&inner.finish()).sized(&public.name());
        plain(&w.finish())
    }

    fn sized(data: &[u8]) -> Vec<u8> {
        let mut w = Writer::new();
        w.sized(data);
        w.finish().to_vec()
    }

    fn session_started() -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_NO_SESSIONS)
            .u32((HEADER + 4 + 2 + NONCE_TPM.len()) as u32)
            .u32(0)
            .u32(SESSION)
            .sized(&NONCE_TPM);
        w.finish().to_vec()
    }

    fn expect_session(script: &Script, public: &NvPublic, command: Command, response: Vec<u8>) {
        let name = public.name();
        script
            .expect(
                nv_read_public(public.index).encode(),
                read_public_response(public),
            )
            .expect(start_auth_session(&NONCE).encode(), session_started())
            .expect(
                command
                    .with_session(SESSION, &NONCE_TPM, NONCE.to_vec(), &[&name, &name])
                    .encode(),
                response,
            );
    }

    fn record() -> AnchorRecord {
        let mut install_id = [7u8; 32];
        install_id[28..].copy_from_slice(&0x0180_0010u32.to_be_bytes());
        AnchorRecord {
            counter: 0x0180_0010,
            install_id_index: 0x0180_0011,
            install_id,
        }
    }

    fn counter_public() -> NvPublic {
        public_of(record().counter, COUNTER_ATTRIBUTES | NV_WRITTEN, 8)
    }

    fn id_public(index: u32) -> NvPublic {
        public_of(
            index,
            INSTALL_ID_ATTRIBUTES | NV_WRITTEN | NV_WRITELOCKED,
            32,
        )
    }

    fn counter_on(script: &Script, record: AnchorRecord) -> TpmCounter {
        let script = Arc::new(Mutex::new(Some(script.clone())));
        TpmCounter::with_opener(
            record,
            Box::new(move || {
                let s = lock(&script).clone().expect("one open");
                Ok(Tpm::without_waiting(Box::new(s)))
            }),
        )
    }

    fn expect_verify(script: &Script, id: [u8; 32]) {
        let r = record();
        expect_session(
            script,
            &id_public(r.install_id_index),
            nv_read(r.install_id_index, 32, 0),
            ok(&sized(&id)),
        );
    }

    #[test]
    fn hmac_matches_rfc_4231() {
        assert_eq!(
            hmac_sha256(b"Jefe", b"what do ya want for nothing?"),
            <[u8; 32]>::try_from(
                (0..32)
                    .map(|i| {
                        u8::from_str_radix(
                            &"5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
                                [2 * i..2 * i + 2],
                            16,
                        )
                        .unwrap()
                    })
                    .collect::<Vec<_>>()
            )
            .unwrap()
        );
    }

    #[test]
    fn record_round_trips_with_its_version_and_binds_its_counter() {
        let r = record();
        assert!(r.is_bound());
        let bytes = r.encode();
        assert_eq!(&bytes[..2], &1u16.to_le_bytes());
        assert_eq!(AnchorRecord::decode(&bytes).unwrap(), r);
        let mut newer = bytes.clone();
        newer[0] = 2;
        assert!(AnchorRecord::decode(&newer).is_err());
        let id = new_install_id(0x0180_1234, &mut rand::rngs::StdRng::seed_from_u64(1));
        assert_eq!(bound_counter(&id), 0x0180_1234);
    }

    #[test]
    fn counter_verifies_once_then_reads_and_increments_under_hmac() {
        let script = Script::default();
        let r = record();
        expect_verify(&script, r.install_id);
        expect_session(
            &script,
            &counter_public(),
            nv_read(r.counter, 8, 0),
            ok(&sized(&41u64.to_be_bytes())),
        );
        expect_session(
            &script,
            &counter_public(),
            nv_increment(r.counter),
            fail(0x920),
        );
        let name = counter_public().name();
        script
            .expect(flush_context(SESSION).encode(), plain(&[]))
            .expect(start_auth_session(&NONCE).encode(), session_started())
            .expect(
                nv_increment(r.counter)
                    .with_session(SESSION, &NONCE_TPM, NONCE.to_vec(), &[&name, &name])
                    .encode(),
                ok(&[]),
            );
        expect_session(
            &script,
            &counter_public(),
            nv_read(r.counter, 8, 0),
            ok(&sized(&42u64.to_be_bytes())),
        );
        let counter = counter_on(&script, r.clone());
        assert_eq!(counter.install_id().unwrap(), r.install_id);
        assert_eq!(counter.read().unwrap(), 41);
        counter.increment().unwrap();
        assert_eq!(counter.read().unwrap(), 42);
        assert_eq!(counter.install_id().unwrap(), r.install_id);
        assert_eq!(counter.handles(), [r.counter, r.install_id_index]);
        assert!(script.done());
    }

    #[test]
    fn a_failed_session_is_flushed_and_auth_failure_stops() {
        let script = Script::default();
        let r = record();
        expect_verify(&script, r.install_id);
        expect_session(
            &script,
            &counter_public(),
            nv_increment(r.counter),
            fail(0x98E),
        );
        script.expect(flush_context(SESSION).encode(), plain(&[]));
        let counter = counter_on(&script, r);
        assert!(matches!(counter.increment(), Err(AnchorError::Fatal(_))));
        assert!(script.done());
    }

    #[test]
    fn an_edited_anchor_file_is_gone_before_touching_the_tpm() {
        let script = Script::default();
        let mut r = record();
        r.counter = 0x0180_0099;
        let counter = counter_on(&script, r);
        assert!(matches!(counter.install_id(), Err(AnchorError::Gone(_))));
        assert!(matches!(counter.read(), Err(AnchorError::Gone(_))));
        assert!(script.done());
    }

    #[test]
    fn an_ambiguous_increment_is_not_repeated() {
        let script = Script::default();
        let r = record();
        expect_verify(&script, r.install_id);
        expect_session(
            &script,
            &counter_public(),
            nv_increment(r.counter),
            fail(0x908),
        );
        script.expect(flush_context(SESSION).encode(), plain(&[]));
        let counter = counter_on(&script, r);
        assert!(matches!(
            counter.increment(),
            Err(AnchorError::Transient(_))
        ));
        assert!(script.done());
    }

    #[test]
    fn a_missing_index_is_gone() {
        let script = Script::default();
        let r = record();
        script.expect(nv_read_public(r.install_id_index).encode(), fail(0x18B));
        let counter = counter_on(&script, r);
        assert!(matches!(counter.read(), Err(AnchorError::Gone(_))));
        assert!(script.done());
    }

    #[test]
    fn an_ordinary_index_at_the_counter_handle_is_gone() {
        let script = Script::default();
        let r = record();
        expect_verify(&script, r.install_id);
        script.expect(
            nv_read_public(r.counter).encode(),
            read_public_response(&public_of(
                r.counter,
                NV_AUTHWRITE | NV_AUTHREAD | NV_NO_DA | NV_WRITTEN,
                8,
            )),
        );
        let counter = counter_on(&script, r);
        assert!(matches!(counter.read(), Err(AnchorError::Gone(_))));
        assert!(script.done());
    }

    #[test]
    fn another_install_id_is_gone() {
        let script = Script::default();
        let r = record();
        let mut other = r.install_id;
        other[0] ^= 1;
        expect_verify(&script, other);
        let counter = counter_on(&script, r);
        assert!(matches!(counter.install_id(), Err(AnchorError::Gone(_))));
    }

    #[test]
    fn nv_rate_waits_are_bounded() {
        let script = Script::default();
        let r = record();
        expect_verify(&script, r.install_id);
        script.expect(
            nv_read_public(r.counter).encode(),
            read_public_response(&counter_public()),
        );
        let name = counter_public().name();
        for _ in 0..=8 {
            script
                .expect(start_auth_session(&NONCE).encode(), session_started())
                .expect(
                    nv_increment(r.counter)
                        .with_session(SESSION, &NONCE_TPM, NONCE.to_vec(), &[&name, &name])
                        .encode(),
                    fail(0x920),
                )
                .expect(flush_context(SESSION).encode(), plain(&[]));
        }
        let counter = counter_on(&script, r);
        assert!(matches!(
            counter.increment(),
            Err(AnchorError::Transient(_))
        ));
        assert!(script.done());
    }

    fn handles_response(handles: &[u32]) -> Vec<u8> {
        let mut w = Writer::new();
        w.u8(0).u32(CAP_HANDLES).u32(handles.len() as u32);
        for h in handles {
            w.u32(*h);
        }
        plain(&w.finish())
    }

    #[test]
    fn install_defines_increments_writes_and_locks() {
        let mut rng = rand::rngs::StdRng::seed_from_u64(5);
        let mut probe = rand::rngs::StdRng::seed_from_u64(5);
        let counter = probe.gen_range(OWNER_FIRST..=OWNER_LAST);
        let id_index = probe.gen_range(OWNER_FIRST..=OWNER_LAST);
        let id = new_install_id(counter, &mut probe);

        let script = Script::default();
        script
            .expect(
                get_capability(CAP_HANDLES, OWNER_FIRST, 64).encode(),
                handles_response(&[0x01C0_0002]),
            )
            .expect(
                nv_define_space(RH_OWNER, &NvPublic::new(counter, COUNTER_ATTRIBUTES, 8)).encode(),
                ok(&[]),
            );
        expect_session(
            &script,
            &public_of(counter, COUNTER_ATTRIBUTES, 8),
            nv_increment(counter),
            ok(&[]),
        );
        expect_session(
            &script,
            &public_of(counter, COUNTER_ATTRIBUTES | NV_WRITTEN, 8),
            nv_read(counter, 8, 0),
            ok(&sized(&3u64.to_be_bytes())),
        );
        script
            .expect(
                nv_define_space(
                    RH_OWNER,
                    &NvPublic::new(id_index, INSTALL_ID_ATTRIBUTES, 32),
                )
                .encode(),
                ok(&[]),
            )
            .expect(nv_write(id_index, &id, 0).encode(), ok(&[]))
            .expect(nv_write_lock(id_index).encode(), ok(&[]));
        expect_session(
            &script,
            &id_public(id_index),
            nv_read(id_index, 32, 0),
            ok(&sized(&id)),
        );
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let mut lines = Vec::new();
        let record = install(&mut tpm, &mut rng, &mut |l| lines.push(l)).unwrap();
        assert_eq!(
            record,
            AnchorRecord {
                counter,
                install_id_index: id_index,
                install_id: id,
            }
        );
        assert!(record.is_bound());
        assert!(lines[0].contains(&format!("{counter:#010x}")));
        assert!(script.done());
    }

    #[test]
    fn a_refused_define_is_tried_once_and_a_failed_second_undoes_the_first() {
        let mut probe = rand::rngs::StdRng::seed_from_u64(6);
        let counter = probe.gen_range(OWNER_FIRST..=OWNER_LAST);
        let id_index = probe.gen_range(OWNER_FIRST..=OWNER_LAST);

        let script = Script::default();
        script
            .expect(
                get_capability(CAP_HANDLES, OWNER_FIRST, 64).encode(),
                handles_response(&[]),
            )
            .expect(
                nv_define_space(RH_OWNER, &NvPublic::new(counter, COUNTER_ATTRIBUTES, 8)).encode(),
                fail(0x9A2),
            );
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let seeded = || rand::rngs::StdRng::seed_from_u64(6);
        let e = install(&mut tpm, &mut seeded(), &mut |_| {}).unwrap_err();
        assert_eq!(e.class, Class::Fatal);
        assert!(script.done());

        script
            .expect(
                get_capability(CAP_HANDLES, OWNER_FIRST, 64).encode(),
                handles_response(&[]),
            )
            .expect(
                nv_define_space(RH_OWNER, &NvPublic::new(counter, COUNTER_ATTRIBUTES, 8)).encode(),
                ok(&[]),
            );
        expect_session(
            &script,
            &public_of(counter, COUNTER_ATTRIBUTES, 8),
            nv_increment(counter),
            ok(&[]),
        );
        expect_session(
            &script,
            &public_of(counter, COUNTER_ATTRIBUTES | NV_WRITTEN, 8),
            nv_read(counter, 8, 0),
            ok(&sized(&3u64.to_be_bytes())),
        );
        script
            .expect(
                nv_define_space(
                    RH_OWNER,
                    &NvPublic::new(id_index, INSTALL_ID_ATTRIBUTES, 32),
                )
                .encode(),
                fail(0x14B),
            )
            .expect(nv_undefine_space(RH_OWNER, counter).encode(), fail(0x920))
            .expect(nv_undefine_space(RH_OWNER, counter).encode(), ok(&[]));
        let mut lines = Vec::new();
        let e = install(&mut tpm, &mut seeded(), &mut |l| lines.push(l)).unwrap_err();
        assert_eq!(e.class, Class::Fatal);
        assert!(lines.iter().any(|l| l.starts_with("undid")));
        assert!(script.done());
    }

    #[test]
    fn uninstall_removes_only_our_indices() {
        let script = Script::default();
        let r = record();
        let mut foreign = [1u8; 32];
        foreign[28..].copy_from_slice(&r.counter.to_be_bytes());
        expect_session(
            &script,
            &id_public(r.install_id_index),
            nv_read(r.install_id_index, 32, 0),
            ok(&sized(&foreign)),
        );
        script.expect(
            nv_read_public(r.counter).encode(),
            read_public_response(&counter_public()),
        );
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let (counter, id) = uninstall(&mut tpm, &r).unwrap();
        assert!(matches!(counter, Removed::NotOurs(_)), "{counter:?}");
        assert!(matches!(id, Removed::NotOurs(_)));
        assert!(script.done());

        script
            .expect(nv_read_public(r.install_id_index).encode(), fail(0x18B))
            .expect(nv_read_public(r.counter).encode(), fail(0x18B));
        assert_eq!(
            uninstall(&mut tpm, &r).unwrap(),
            (Removed::AlreadyGone, Removed::AlreadyGone)
        );
        assert!(script.done());
    }

    #[test]
    fn uninstall_by_handles_checks_the_binding() {
        let script = Script::default();
        let r = record();
        expect_session(
            &script,
            &id_public(r.install_id_index),
            nv_read(r.install_id_index, 32, 0),
            ok(&sized(&r.install_id)),
        );
        script
            .expect(
                nv_undefine_space(RH_OWNER, r.install_id_index).encode(),
                ok(&[]),
            )
            .expect(
                nv_read_public(r.counter).encode(),
                read_public_response(&counter_public()),
            )
            .expect(nv_undefine_space(RH_OWNER, r.counter).encode(), ok(&[]));
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        assert_eq!(
            uninstall_handles(&mut tpm, r.counter, r.install_id_index).unwrap(),
            (Removed::Removed, Removed::Removed)
        );
        assert!(script.done());

        expect_session(
            &script,
            &id_public(r.install_id_index),
            nv_read(r.install_id_index, 32, 0),
            ok(&sized(&r.install_id)),
        );
        script.expect(
            nv_read_public(0x0180_0077).encode(),
            read_public_response(&public_of(0x0180_0077, COUNTER_ATTRIBUTES | NV_WRITTEN, 8)),
        );
        let (counter, id) = uninstall_handles(&mut tpm, 0x0180_0077, r.install_id_index).unwrap();
        assert!(matches!(id, Removed::NotOurs(_)));
        assert!(matches!(counter, Removed::NotOurs(_)));
        assert!(script.done());
    }
}
