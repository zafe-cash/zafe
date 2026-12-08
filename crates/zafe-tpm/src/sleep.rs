pub trait SleepClock: Send + Sync {
    fn slept_nanos(&self) -> Option<u64>;
}

pub struct OsSleepClock;

impl SleepClock for OsSleepClock {
    fn slept_nanos(&self) -> Option<u64> {
        os::slept_nanos()
    }
}

#[cfg(any(target_os = "linux", target_os = "android"))]
mod os {
    fn read(clock: libc::clockid_t) -> Option<u128> {
        let mut ts = libc::timespec {
            tv_sec: 0,
            tv_nsec: 0,
        };
        if unsafe { libc::clock_gettime(clock, &mut ts) } != 0 {
            return None;
        }
        let secs = u128::try_from(ts.tv_sec).ok()?;
        let nanos = u128::try_from(ts.tv_nsec).ok()?;
        Some(secs * 1_000_000_000 + nanos)
    }

    pub fn slept_nanos() -> Option<u64> {
        let before = read(libc::CLOCK_BOOTTIME)?;
        let awake = read(libc::CLOCK_MONOTONIC)?;
        let after = read(libc::CLOCK_BOOTTIME)?;
        let first = before.saturating_sub(awake);
        let second = after.saturating_sub(awake);
        u64::try_from(first.min(second)).ok()
    }
}

#[cfg(windows)]
mod os {
    use windows_sys::Win32::System::WindowsProgramming::{
        QueryInterruptTime, QueryUnbiasedInterruptTime,
    };

    pub fn slept_nanos() -> Option<u64> {
        let mut awake = 0u64;
        if unsafe { QueryUnbiasedInterruptTime(&mut awake) } == 0 {
            return None;
        }
        let mut since_boot = 0u64;
        unsafe { QueryInterruptTime(&mut since_boot) };
        since_boot.checked_sub(awake)?.checked_mul(100)
    }
}

#[cfg(target_os = "macos")]
mod os {
    #[repr(C)]
    struct Timebase {
        numer: u32,
        denom: u32,
    }

    extern "C" {
        fn mach_absolute_time() -> u64;
        fn mach_continuous_time() -> u64;
        fn mach_timebase_info(info: *mut Timebase) -> i32;
    }

    pub fn slept_nanos() -> Option<u64> {
        let mut base = Timebase { numer: 0, denom: 0 };
        if unsafe { mach_timebase_info(&mut base) } != 0 || base.denom == 0 {
            return None;
        }
        let awake = unsafe { mach_absolute_time() };
        let since_boot = unsafe { mach_continuous_time() };
        let ticks = u128::from(since_boot.checked_sub(awake)?);
        u64::try_from(ticks * u128::from(base.numer) / u128::from(base.denom)).ok()
    }
}

#[cfg(not(any(
    target_os = "linux",
    target_os = "android",
    target_os = "macos",
    windows
)))]
mod os {
    pub fn slept_nanos() -> Option<u64> {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::{OsSleepClock, SleepClock};

    #[cfg(any(
        target_os = "linux",
        target_os = "android",
        target_os = "macos",
        windows
    ))]
    #[test]
    fn the_os_reports_time_slept_and_it_holds_still_while_awake() {
        let first = OsSleepClock
            .slept_nanos()
            .expect("the OS has a sleep clock");
        let again = OsSleepClock
            .slept_nanos()
            .expect("the OS has a sleep clock");
        assert!(again.abs_diff(first) < 50_000_000, "{first} {again}");
    }
}
