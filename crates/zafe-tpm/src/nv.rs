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
        self, NvPublic, ALG_SHA256, NV_AUTHREAD, NV_AUTHWRITE, NV_NO_DA, NV_TYPE_COUNTER,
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

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct AnchorRecord {
    pub counter: u32,
    pub install_id_index: u32,
    pub install_id: [u8; 32],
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
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn read_public(tpm: &mut Tpm, index: u32) -> Result<NvPublic, TpmError> {
    let response = tpm.run(&command::nv_read_public(index), Repeat::WhenNotExecuted)?;
    command::parse_nv_read_public(&response.parameters)
}

pub fn nv_read(tpm: &mut Tpm, index: u32, size: u16) -> Result<Vec<u8>, TpmError> {
    let response = tpm.run(&command::nv_read(index, size, 0), Repeat::WhenNotExecuted)?;
    let data = command::parse_nv_read(&response.parameters)?;
    if data.len() != usize::from(size) {
        return Err(TpmError::malformed("NV_Read"));
    }
    Ok(data)
}

fn expect_public(
    public: &NvPublic,
    index: u32,
    attributes: u32,
    size: u16,
    what: &str,
) -> Result<(), TpmError> {
    let matches = public.index == index
        && public.name_alg == ALG_SHA256
        && public.attributes == attributes
        && public.auth_policy.is_empty()
        && public.data_size == size;
    if matches {
        Ok(())
    } else {
        Err(TpmError::gone(format!(
            "NV index {index:#010x} is not our {what} (attributes {:#010x}, size {})",
            public.attributes, public.data_size
        )))
    }
}

pub fn check_counter(tpm: &mut Tpm, index: u32) -> Result<(), TpmError> {
    let public = read_public(tpm, index)?;
    expect_public(
        &public,
        index,
        COUNTER_ATTRIBUTES | NV_WRITTEN,
        COUNTER_SIZE,
        "counter",
    )
}

pub fn read_install_id(tpm: &mut Tpm, index: u32) -> Result<[u8; 32], TpmError> {
    let public = read_public(tpm, index)?;
    expect_public(
        &public,
        index,
        INSTALL_ID_ATTRIBUTES | NV_WRITTEN | NV_WRITELOCKED,
        INSTALL_ID_SIZE,
        "install id",
    )?;
    let data = nv_read(tpm, index, INSTALL_ID_SIZE)?;
    Ok(data.try_into().expect("32 bytes"))
}

pub fn read_counter(tpm: &mut Tpm, index: u32) -> Result<u64, TpmError> {
    let data = nv_read(tpm, index, COUNTER_SIZE)?;
    Ok(u64::from_be_bytes(data.try_into().expect("8 bytes")))
}

pub fn increment(tpm: &mut Tpm, index: u32) -> Result<(), TpmError> {
    tpm.run(&command::nv_increment(index), Repeat::WhenNotExecuted)
        .map(drop)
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
        let id = self.with(|tpm| {
            check_counter(tpm, record.counter)?;
            read_install_id(tpm, record.install_id_index)
        })?;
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
    match tpm.run(&command::nv_undefine_space(RH_OWNER, index), Repeat::Never) {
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
    increment(tpm, counter)?;
    check_counter(tpm, counter)?;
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
    let mut install_id = [0u8; 32];
    rng.fill_bytes(&mut install_id);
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

fn remove_counter(tpm: &mut Tpm, record: &AnchorRecord) -> Result<Removed, TpmError> {
    match check_counter(tpm, record.counter) {
        Ok(()) => undefine(tpm, record.counter).map(|()| Removed::Removed),
        Err(e) if e.is_rc(RC_HANDLE) => Ok(Removed::AlreadyGone),
        Err(e) if e.class == Class::Gone => Ok(Removed::NotOurs(e.to_string())),
        Err(e) => Err(e),
    }
}

fn remove_install_id(tpm: &mut Tpm, record: &AnchorRecord) -> Result<Removed, TpmError> {
    match read_install_id(tpm, record.install_id_index) {
        Ok(id) if id == record.install_id => {
            undefine(tpm, record.install_id_index).map(|()| Removed::Removed)
        }
        Ok(_) => Ok(Removed::NotOurs("another install's id".into())),
        Err(e) if e.is_rc(RC_HANDLE) => Ok(Removed::AlreadyGone),
        Err(e) if e.class == Class::Gone => Ok(Removed::NotOurs(e.to_string())),
        Err(e) => Err(e),
    }
}

pub fn uninstall(tpm: &mut Tpm, record: &AnchorRecord) -> Result<(Removed, Removed), TpmError> {
    let counter = remove_counter(tpm, record)?;
    let install_id = remove_install_id(tpm, record)?;
    Ok((counter, install_id))
}

pub fn install_in(dir: &Path, log: Log<'_>) -> Result<AnchorRecord, TpmError> {
    let path = dir.join(ANCHOR_FILE);
    let mut tpm = Tpm::open()?;
    if let Some(old) = AnchorRecord::load(&path)? {
        match check_counter(&mut tpm, old.counter) {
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
    }
    let record = install(&mut tpm, &mut rand::rngs::OsRng, log)?;
    let written = fs::create_dir_all(dir).and_then(|()| durable::write(&path, &record.encode()));
    if let Err(e) = written {
        log(format!("could not write {}: {e}", path.display()));
        log(format!("undo: {:?}", uninstall(&mut tpm, &record)));
        return Err(TpmError::fatal(format!("{}: {e}", path.display())));
    }
    log(format!("wrote {}", path.display()));
    Ok(record)
}

pub fn uninstall_in(dir: &Path) -> Result<Option<(Removed, Removed)>, TpmError> {
    let path = dir.join(ANCHOR_FILE);
    let Some(record) = AnchorRecord::load(&path)? else {
        return Ok(None);
    };
    let mut tpm = Tpm::open()?;
    let removed = uninstall(&mut tpm, &record)?;
    durable::remove(&path).map_err(|e| TpmError::fatal(format!("{}: {e}", path.display())))?;
    Ok(Some(removed))
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use rand::SeedableRng;

    use super::*;
    use crate::{command::*, transport::script::Script};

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
        w.finish()
    }

    fn plain(parameters: &[u8]) -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_NO_SESSIONS)
            .u32((HEADER + parameters.len()) as u32)
            .u32(0)
            .bytes(parameters);
        w.finish()
    }

    fn fail(rc: u32) -> Vec<u8> {
        let mut w = Writer::new();
        w.u16(ST_NO_SESSIONS).u32(HEADER as u32).u32(rc);
        w.finish()
    }

    fn public(index: u32, attributes: u32, size: u16) -> Vec<u8> {
        let mut inner = Writer::new();
        inner
            .u32(index)
            .u16(ALG_SHA256)
            .u32(attributes)
            .sized(&[])
            .u16(size);
        let mut w = Writer::new();
        w.sized(&inner.finish()).sized(&[0; 34]);
        plain(&w.finish())
    }

    fn sized(data: &[u8]) -> Vec<u8> {
        let mut w = Writer::new();
        w.sized(data);
        w.finish()
    }

    const RECORD: AnchorRecord = AnchorRecord {
        counter: 0x0180_0010,
        install_id_index: 0x0180_0011,
        install_id: [7; 32],
    };

    fn counter_on(script: &Script) -> TpmCounter {
        let script = Arc::new(Mutex::new(Some(script.clone())));
        TpmCounter::with_opener(
            RECORD,
            Box::new(move || {
                let s = lock(&script).clone().expect("one open");
                Ok(Tpm::without_waiting(Box::new(s)))
            }),
        )
    }

    fn expect_verify(script: &Script, id: [u8; 32]) {
        script
            .expect(
                nv_read_public(RECORD.counter).encode(),
                public(RECORD.counter, COUNTER_ATTRIBUTES | NV_WRITTEN, 8),
            )
            .expect(
                nv_read_public(RECORD.install_id_index).encode(),
                public(
                    RECORD.install_id_index,
                    INSTALL_ID_ATTRIBUTES | NV_WRITTEN | NV_WRITELOCKED,
                    32,
                ),
            )
            .expect(
                command::nv_read(RECORD.install_id_index, 32, 0).encode(),
                ok(&sized(&id)),
            );
    }

    #[test]
    fn record_round_trips_with_its_version() {
        let bytes = RECORD.encode();
        assert_eq!(&bytes[..2], &1u16.to_le_bytes());
        assert_eq!(AnchorRecord::decode(&bytes).unwrap(), RECORD);
        let mut newer = bytes.clone();
        newer[0] = 2;
        assert!(AnchorRecord::decode(&newer).is_err());
    }

    #[test]
    fn counter_verifies_once_then_reads_and_increments() {
        let script = Script::default();
        expect_verify(&script, RECORD.install_id);
        script
            .expect(
                command::nv_read(RECORD.counter, 8, 0).encode(),
                ok(&sized(&41u64.to_be_bytes())),
            )
            .expect(nv_increment(RECORD.counter).encode(), fail(0x920))
            .expect(nv_increment(RECORD.counter).encode(), ok(&[]))
            .expect(
                command::nv_read(RECORD.counter, 8, 0).encode(),
                ok(&sized(&42u64.to_be_bytes())),
            );
        let counter = counter_on(&script);
        assert_eq!(counter.install_id().unwrap(), RECORD.install_id);
        assert_eq!(counter.read().unwrap(), 41);
        counter.increment().unwrap();
        assert_eq!(counter.read().unwrap(), 42);
        assert_eq!(counter.install_id().unwrap(), RECORD.install_id);
        assert!(script.done());
    }

    #[test]
    fn an_ambiguous_increment_is_not_repeated() {
        let script = Script::default();
        expect_verify(&script, RECORD.install_id);
        script.expect(nv_increment(RECORD.counter).encode(), fail(0x908));
        let counter = counter_on(&script);
        assert!(matches!(
            counter.increment(),
            Err(AnchorError::Transient(_))
        ));
        assert!(script.done());
    }

    #[test]
    fn a_missing_counter_is_gone() {
        let script = Script::default();
        script.expect(nv_read_public(RECORD.counter).encode(), fail(0x18B));
        let counter = counter_on(&script);
        assert!(matches!(counter.read(), Err(AnchorError::Gone(_))));
    }

    #[test]
    fn an_ordinary_index_at_the_counter_handle_is_gone() {
        let script = Script::default();
        script.expect(
            nv_read_public(RECORD.counter).encode(),
            public(
                RECORD.counter,
                NV_AUTHWRITE | NV_AUTHREAD | NV_NO_DA | NV_WRITTEN,
                8,
            ),
        );
        let counter = counter_on(&script);
        assert!(matches!(counter.read(), Err(AnchorError::Gone(_))));
    }

    #[test]
    fn another_install_id_is_gone() {
        let script = Script::default();
        expect_verify(&script, [9; 32]);
        let counter = counter_on(&script);
        assert!(matches!(counter.install_id(), Err(AnchorError::Gone(_))));
    }

    #[test]
    fn nv_rate_waits_are_bounded() {
        let script = Script::default();
        expect_verify(&script, RECORD.install_id);
        for _ in 0..=8 {
            script.expect(nv_increment(RECORD.counter).encode(), fail(0x920));
        }
        let counter = counter_on(&script);
        assert!(matches!(
            counter.increment(),
            Err(AnchorError::Transient(_))
        ));
        assert!(script.done());
    }

    #[test]
    fn install_defines_increments_writes_and_locks() {
        let mut rng = rand::rngs::StdRng::seed_from_u64(5);
        let mut probe = rand::rngs::StdRng::seed_from_u64(5);
        let counter = probe.gen_range(OWNER_FIRST..=OWNER_LAST);
        let id_index = probe.gen_range(OWNER_FIRST..=OWNER_LAST);
        let mut id = [0u8; 32];
        probe.fill_bytes(&mut id);

        let script = Script::default();
        let mut handles = Writer::new();
        handles.u8(0).u32(CAP_HANDLES).u32(1).u32(0x01C0_0002);
        script
            .expect(
                get_capability(CAP_HANDLES, OWNER_FIRST, 64).encode(),
                plain(&handles.finish()),
            )
            .expect(
                nv_define_space(RH_OWNER, &NvPublic::new(counter, COUNTER_ATTRIBUTES, 8)).encode(),
                ok(&[]),
            )
            .expect(nv_increment(counter).encode(), ok(&[]))
            .expect(
                nv_read_public(counter).encode(),
                public(counter, COUNTER_ATTRIBUTES | NV_WRITTEN, 8),
            )
            .expect(
                command::nv_read(counter, 8, 0).encode(),
                ok(&sized(&3u64.to_be_bytes())),
            )
            .expect(
                nv_define_space(
                    RH_OWNER,
                    &NvPublic::new(id_index, INSTALL_ID_ATTRIBUTES, 32),
                )
                .encode(),
                ok(&[]),
            )
            .expect(nv_write(id_index, &id, 0).encode(), ok(&[]))
            .expect(nv_write_lock(id_index).encode(), ok(&[]))
            .expect(
                nv_read_public(id_index).encode(),
                public(
                    id_index,
                    INSTALL_ID_ATTRIBUTES | NV_WRITTEN | NV_WRITELOCKED,
                    32,
                ),
            )
            .expect(command::nv_read(id_index, 32, 0).encode(), ok(&sized(&id)));
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let record = install(&mut tpm, &mut rng, &mut |_| {}).unwrap();
        assert_eq!(
            record,
            AnchorRecord {
                counter,
                install_id_index: id_index,
                install_id: id,
            }
        );
        assert!(script.done());
    }

    #[test]
    fn a_refused_define_is_tried_once_and_a_failed_second_undoes_the_first() {
        let mut probe = rand::rngs::StdRng::seed_from_u64(6);
        let counter = probe.gen_range(OWNER_FIRST..=OWNER_LAST);
        let id_index = probe.gen_range(OWNER_FIRST..=OWNER_LAST);
        let mut empty = Writer::new();
        empty.u8(0).u32(CAP_HANDLES).u32(0);
        let empty = plain(&empty.finish());

        let script = Script::default();
        script
            .expect(
                get_capability(CAP_HANDLES, OWNER_FIRST, 64).encode(),
                empty.clone(),
            )
            .expect(
                nv_define_space(RH_OWNER, &NvPublic::new(counter, COUNTER_ATTRIBUTES, 8)).encode(),
                fail(0x9A2),
            );
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let e = install(
            &mut tpm,
            &mut rand::rngs::StdRng::seed_from_u64(6),
            &mut |_| {},
        )
        .unwrap_err();
        assert_eq!(e.class, Class::Fatal);
        assert!(script.done());

        script
            .expect(get_capability(CAP_HANDLES, OWNER_FIRST, 64).encode(), empty)
            .expect(
                nv_define_space(RH_OWNER, &NvPublic::new(counter, COUNTER_ATTRIBUTES, 8)).encode(),
                ok(&[]),
            )
            .expect(nv_increment(counter).encode(), ok(&[]))
            .expect(
                nv_read_public(counter).encode(),
                public(counter, COUNTER_ATTRIBUTES | NV_WRITTEN, 8),
            )
            .expect(
                command::nv_read(counter, 8, 0).encode(),
                ok(&sized(&3u64.to_be_bytes())),
            )
            .expect(
                nv_define_space(
                    RH_OWNER,
                    &NvPublic::new(id_index, INSTALL_ID_ATTRIBUTES, 32),
                )
                .encode(),
                fail(0x14B),
            )
            .expect(nv_undefine_space(RH_OWNER, counter).encode(), ok(&[]));
        let e = install(
            &mut tpm,
            &mut rand::rngs::StdRng::seed_from_u64(6),
            &mut |_| {},
        )
        .unwrap_err();
        assert_eq!(e.class, Class::Fatal);
        assert!(script.done());
    }

    #[test]
    fn uninstall_removes_only_our_indices() {
        let script = Script::default();
        script
            .expect(
                nv_read_public(RECORD.counter).encode(),
                public(RECORD.counter, COUNTER_ATTRIBUTES | NV_WRITTEN, 8),
            )
            .expect(
                nv_undefine_space(RH_OWNER, RECORD.counter).encode(),
                ok(&[]),
            )
            .expect(
                nv_read_public(RECORD.install_id_index).encode(),
                public(
                    RECORD.install_id_index,
                    INSTALL_ID_ATTRIBUTES | NV_WRITTEN | NV_WRITELOCKED,
                    32,
                ),
            )
            .expect(
                command::nv_read(RECORD.install_id_index, 32, 0).encode(),
                ok(&sized(&[1; 32])),
            );
        let mut tpm = Tpm::without_waiting(Box::new(script.clone()));
        let (counter, id) = uninstall(&mut tpm, &RECORD).unwrap();
        assert_eq!(counter, Removed::Removed);
        assert!(matches!(id, Removed::NotOurs(_)));
        assert!(script.done());

        script
            .expect(nv_read_public(RECORD.counter).encode(), fail(0x18B))
            .expect(
                nv_read_public(RECORD.install_id_index).encode(),
                fail(0x18B),
            );
        assert_eq!(
            uninstall(&mut tpm, &RECORD).unwrap(),
            (Removed::AlreadyGone, Removed::AlreadyGone)
        );
    }
}
