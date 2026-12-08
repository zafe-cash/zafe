pub use zafe_tpm::{
    anchor::{AnchorError, Counter, WrappedSecret},
    sleep::{OsSleepClock, SleepClock},
};

#[cfg(feature = "test-util")]
pub use memory::{ManualSleepClock, MemoryCounter, MemorySecret};

#[cfg(feature = "test-util")]
mod memory {
    use std::sync::{Arc, Mutex};

    use zeroize::Zeroizing;

    use super::{AnchorError, Counter, SleepClock, WrappedSecret};

    #[derive(Clone)]
    pub struct ManualSleepClock(Arc<Mutex<Option<u64>>>);

    impl Default for ManualSleepClock {
        fn default() -> Self {
            Self(Arc::new(Mutex::new(Some(0))))
        }
    }

    impl ManualSleepClock {
        fn slept(&self) -> std::sync::MutexGuard<'_, Option<u64>> {
            self.0.lock().unwrap_or_else(|e| e.into_inner())
        }

        pub fn sleep(&self, nanos: u64) {
            let mut slept = self.slept();
            *slept = Some(slept.unwrap_or(0) + nanos);
        }

        pub fn fail(&self) {
            *self.slept() = None;
        }
    }

    impl SleepClock for ManualSleepClock {
        fn slept_nanos(&self) -> Option<u64> {
            *self.slept()
        }
    }

    type Observer = Box<dyn FnMut(u64) + Send>;

    struct CounterState {
        value: u64,
        install_id: [u8; 32],
        handles: [u32; 2],
        increments: u64,
        failures: u32,
        fatal_failures: u32,
        applied_failures: u32,
        unapplied_failures: u32,
        gone: bool,
        before_increment: Option<Observer>,
        after_increment: Option<Observer>,
    }

    #[derive(Clone)]
    pub struct MemoryCounter(Arc<Mutex<CounterState>>);

    impl MemoryCounter {
        pub fn new(start: u64, install_id: [u8; 32]) -> Self {
            Self(Arc::new(Mutex::new(CounterState {
                value: start,
                install_id,
                handles: [0x0180_0010, 0x0180_0011],
                increments: 0,
                failures: 0,
                fatal_failures: 0,
                applied_failures: 0,
                unapplied_failures: 0,
                gone: false,
                before_increment: None,
                after_increment: None,
            })))
        }

        fn state(&self) -> std::sync::MutexGuard<'_, CounterState> {
            self.0.lock().unwrap_or_else(|e| e.into_inner())
        }

        pub fn with_handles(self, handles: [u32; 2]) -> Self {
            self.state().handles = handles;
            self
        }

        pub fn value(&self) -> u64 {
            self.state().value
        }

        pub fn bump(&self) {
            self.state().value += 1;
        }

        pub fn increments(&self) -> u64 {
            self.state().increments
        }

        pub fn fail_next(&self, calls: u32) {
            self.state().failures = calls;
        }

        pub fn fail_fatally_next(&self, calls: u32) {
            self.state().fatal_failures = calls;
        }

        pub fn fail_after_applying_next(&self, increments: u32) {
            self.state().applied_failures = increments;
        }

        pub fn fail_next_increment(&self) {
            self.state().unapplied_failures += 1;
        }

        pub fn remove(&self) {
            self.state().gone = true;
        }

        pub fn redefine(&self, install_id: [u8; 32]) {
            let mut state = self.state();
            state.gone = false;
            state.install_id = install_id;
            state.value += 1;
        }

        pub fn before_increment(&self, observer: impl FnMut(u64) + Send + 'static) {
            self.state().before_increment = Some(Box::new(observer));
        }

        pub fn after_increment(&self, observer: impl FnMut(u64) + Send + 'static) {
            self.state().after_increment = Some(Box::new(observer));
        }

        pub fn stop_observing(&self) {
            let mut state = self.state();
            state.before_increment = None;
            state.after_increment = None;
        }

        fn notify(&self, take: fn(&mut CounterState) -> &mut Option<Observer>, value: u64) {
            let observer = take(&mut self.state()).take();
            if let Some(mut observer) = observer {
                observer(value);
                let mut state = self.state();
                let slot = take(&mut state);
                if slot.is_none() {
                    *slot = Some(observer);
                }
            }
        }

        fn check(state: &mut CounterState) -> Result<(), AnchorError> {
            if state.gone {
                return Err(AnchorError::Gone("counter index undefined".into()));
            }
            if state.fatal_failures > 0 {
                state.fatal_failures -= 1;
                return Err(AnchorError::Fatal("counter refused".into()));
            }
            if state.failures > 0 {
                state.failures -= 1;
                return Err(AnchorError::Transient("counter busy".into()));
            }
            Ok(())
        }
    }

    impl Counter for MemoryCounter {
        fn read(&self) -> Result<u64, AnchorError> {
            let mut state = self.state();
            Self::check(&mut state)?;
            Ok(state.value)
        }

        fn increment(&self) -> Result<(), AnchorError> {
            let before = {
                let mut state = self.state();
                Self::check(&mut state)?;
                if state.unapplied_failures > 0 {
                    state.unapplied_failures -= 1;
                    return Err(AnchorError::Transient("increment refused".into()));
                }
                state.value
            };
            self.notify(|s| &mut s.before_increment, before);
            let value = {
                let mut state = self.state();
                state.value += 1;
                state.increments += 1;
                state.value
            };
            self.notify(|s| &mut s.after_increment, value);
            let mut state = self.state();
            if state.applied_failures > 0 {
                state.applied_failures -= 1;
                return Err(AnchorError::Transient(
                    "no answer after the increment".into(),
                ));
            }
            Ok(())
        }

        fn install_id(&self) -> Result<[u8; 32], AnchorError> {
            let mut state = self.state();
            Self::check(&mut state)?;
            Ok(state.install_id)
        }

        fn handles(&self) -> [u32; 2] {
            self.state().handles
        }
    }

    pub struct MemorySecret(Mutex<Option<[u8; 32]>>);

    impl MemorySecret {
        pub fn new(secret: [u8; 32]) -> Self {
            Self(Mutex::new(Some(secret)))
        }

        pub fn remove(&self) {
            *self.0.lock().unwrap_or_else(|e| e.into_inner()) = None;
        }
    }

    impl WrappedSecret for MemorySecret {
        fn unwrap_secret(&self) -> Result<Zeroizing<[u8; 32]>, AnchorError> {
            let secret = *self.0.lock().unwrap_or_else(|e| e.into_inner());
            secret
                .map(Zeroizing::new)
                .ok_or_else(|| AnchorError::Gone("wrapping key missing".into()))
        }
    }
}
