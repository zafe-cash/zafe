use std::time::Duration;

use crate::{
    command::{
        self, parse_response, Capability, Command, Response, CAP_HANDLES, CAP_TPM_PROPERTIES,
    },
    error::{Class, Rc, TpmError},
};

pub const MAX_RESPONSE: usize = 8192;
const NV_RATE_WAITS_MS: [u64; 8] = [50, 100, 200, 400, 800, 1600, 3200, 3200];

pub trait Transport: Send {
    fn submit(&mut self, command: &[u8]) -> Result<Vec<u8>, TpmError>;
}

pub struct Tpm {
    transport: Box<dyn Transport>,
    sleep: fn(Duration),
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Repeat {
    WhenNotExecuted,
    Never,
}

impl Tpm {
    pub fn with_transport(transport: Box<dyn Transport>) -> Self {
        Self {
            transport,
            sleep: std::thread::sleep,
        }
    }

    #[cfg(test)]
    pub(crate) fn without_waiting(transport: Box<dyn Transport>) -> Self {
        Self {
            transport,
            sleep: |_| {},
        }
    }

    pub fn open() -> Result<Self, TpmError> {
        Ok(Self::with_transport(platform::open()?))
    }

    pub fn raw(&mut self, command: &Command) -> Result<Vec<u8>, TpmError> {
        self.transport.submit(&command.encode())
    }

    pub fn run(&mut self, command: &Command, repeat: Repeat) -> Result<Response, TpmError> {
        let encoded = command.encode();
        let mut waits = NV_RATE_WAITS_MS.iter();
        loop {
            let outcome = self
                .transport
                .submit(&encoded)
                .and_then(|bytes| parse_response(command, &bytes));
            let retry = match &outcome {
                Err(e) if repeat == Repeat::WhenNotExecuted => {
                    e.code.is_some_and(|code| Rc::decode(code).not_executed())
                }
                _ => false,
            };
            if !retry {
                return outcome;
            }
            match waits.next() {
                Some(ms) => (self.sleep)(Duration::from_millis(*ms)),
                None => return outcome.map_err(|e| e.with_class(Class::Transient)),
            }
        }
    }

    pub fn properties(&mut self, first: u32, count: u32) -> Result<Vec<(u32, u32)>, TpmError> {
        let response = self.run(
            &command::get_capability(CAP_TPM_PROPERTIES, first, count),
            Repeat::WhenNotExecuted,
        )?;
        match command::parse_capability(&response.parameters)?.1 {
            Capability::Properties(props) => Ok(props),
            Capability::Handles(_) => Err(TpmError::malformed("GetCapability")),
        }
    }

    pub fn handles(&mut self, first: u32, last: u32) -> Result<Vec<u32>, TpmError> {
        let mut out = Vec::new();
        let mut next = first;
        loop {
            let response = self.run(
                &command::get_capability(CAP_HANDLES, next, 64),
                Repeat::WhenNotExecuted,
            )?;
            let (more, cap) = command::parse_capability(&response.parameters)?;
            let Capability::Handles(list) = cap else {
                return Err(TpmError::malformed("GetCapability"));
            };
            let Some(&highest) = list.last() else {
                break;
            };
            out.extend(list.into_iter().filter(|h| *h <= last));
            if !more || highest >= last {
                break;
            }
            next = highest + 1;
        }
        Ok(out)
    }
}

#[cfg(windows)]
mod platform {
    use windows_sys::Win32::System::TpmBaseServices::{
        Tbsi_Context_Create, Tbsip_Context_Close, Tbsip_Submit_Command, TBS_COMMAND_LOCALITY_ZERO,
        TBS_COMMAND_PRIORITY_NORMAL, TBS_CONTEXT_PARAMS, TBS_CONTEXT_PARAMS2,
        TBS_CONTEXT_VERSION_TWO,
    };

    use super::{Transport, MAX_RESPONSE};
    use crate::error::{Rc, TpmError};

    const INCLUDE_TPM20: u32 = 1 << 2;

    struct Tbs(*mut core::ffi::c_void);

    unsafe impl Send for Tbs {}

    impl Drop for Tbs {
        fn drop(&mut self) {
            unsafe {
                Tbsip_Context_Close(self.0);
            }
        }
    }

    impl Transport for Tbs {
        fn submit(&mut self, command: &[u8]) -> Result<Vec<u8>, TpmError> {
            let mut out = vec![0u8; MAX_RESPONSE];
            let mut len = out.len() as u32;
            let rc = unsafe {
                Tbsip_Submit_Command(
                    self.0,
                    TBS_COMMAND_LOCALITY_ZERO,
                    TBS_COMMAND_PRIORITY_NORMAL,
                    command.as_ptr(),
                    command.len() as u32,
                    out.as_mut_ptr(),
                    &mut len,
                )
            };
            if rc != 0 {
                return Err(Rc::error(rc, "Tbsip_Submit_Command"));
            }
            out.truncate(len as usize);
            Ok(out)
        }
    }

    pub fn open() -> Result<Box<dyn Transport>, TpmError> {
        let mut params = TBS_CONTEXT_PARAMS2 {
            version: TBS_CONTEXT_VERSION_TWO,
            ..Default::default()
        };
        params.Anonymous.asUINT32 = INCLUDE_TPM20;
        let mut context = core::ptr::null_mut();
        let rc = unsafe {
            Tbsi_Context_Create(
                (&params as *const TBS_CONTEXT_PARAMS2).cast::<TBS_CONTEXT_PARAMS>(),
                &mut context,
            )
        };
        if rc != 0 {
            return Err(Rc::error(rc, "Tbsi_Context_Create"));
        }
        Ok(Box::new(Tbs(context)))
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use std::{
        fs::{File, OpenOptions},
        io::{self, Read, Write},
    };

    use super::{Transport, MAX_RESPONSE};
    use crate::error::{Class, TpmError};

    pub const DEVICE: &str = "/dev/tpmrm0";

    struct Device(File);

    fn io_error(e: io::Error, what: &str) -> TpmError {
        let class = match e.kind() {
            io::ErrorKind::NotFound => Class::Gone,
            io::ErrorKind::Interrupted | io::ErrorKind::WouldBlock => Class::Transient,
            _ => Class::Fatal,
        };
        TpmError::new(class, format!("{what} {DEVICE}: {e}"))
    }

    impl Transport for Device {
        fn submit(&mut self, command: &[u8]) -> Result<Vec<u8>, TpmError> {
            self.0
                .write_all(command)
                .map_err(|e| io_error(e, "write").with_class(Class::Transient))?;
            let mut out = vec![0u8; MAX_RESPONSE];
            let len = self
                .0
                .read(&mut out)
                .map_err(|e| io_error(e, "read").with_class(Class::Transient))?;
            out.truncate(len);
            Ok(out)
        }
    }

    pub fn open() -> Result<Box<dyn Transport>, TpmError> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .open(DEVICE)
            .map_err(|e| io_error(e, "open"))?;
        Ok(Box::new(Device(file)))
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
mod platform {
    use super::Transport;
    use crate::error::TpmError;

    pub fn open() -> Result<Box<dyn Transport>, TpmError> {
        Err(TpmError::gone("no TPM on this platform"))
    }
}

#[cfg(test)]
pub(crate) mod script {
    use std::{
        collections::VecDeque,
        sync::{Arc, Mutex},
    };

    use super::Transport;
    use crate::error::TpmError;

    type Exchange = (Vec<u8>, Vec<u8>);

    #[derive(Clone, Default)]
    pub struct Script(Arc<Mutex<VecDeque<Exchange>>>);

    impl Script {
        pub fn expect(&self, command: Vec<u8>, response: Vec<u8>) -> &Self {
            self.0.lock().unwrap().push_back((command, response));
            self
        }

        pub fn done(&self) -> bool {
            self.0.lock().unwrap().is_empty()
        }
    }

    impl Transport for Script {
        fn submit(&mut self, command: &[u8]) -> Result<Vec<u8>, TpmError> {
            let (expected, response) = self
                .0
                .lock()
                .unwrap()
                .pop_front()
                .expect("an unexpected TPM command");
            assert_eq!(command, expected.as_slice());
            Ok(response)
        }
    }
}
