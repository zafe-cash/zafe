use std::path::Path;

pub fn network_manager_says_metered(answer: &str) -> Option<bool> {
    match answer.trim().strip_prefix("u ")?.trim() {
        "1" | "3" => Some(true),
        "2" | "4" => Some(false),
        _ => None,
    }
}

pub fn cost_is_metered(cost: u32) -> Option<bool> {
    const UNRESTRICTED: u32 = 0x1;
    const FIXED: u32 = 0x2;
    const VARIABLE: u32 = 0x4;
    const OVER_LIMIT: u32 = 0x1_0000;
    const ROAMING: u32 = 0x4_0000;
    if cost & (FIXED | VARIABLE | OVER_LIMIT | ROAMING) != 0 {
        Some(true)
    } else if cost & UNRESTRICTED != 0 {
        Some(false)
    } else {
        None
    }
}

#[cfg(target_os = "linux")]
pub fn is_metered() -> Option<bool> {
    let out = std::process::Command::new("/usr/bin/busctl")
        .args([
            "--system",
            "--timeout=3",
            "get-property",
            "org.freedesktop.NetworkManager",
            "/org/freedesktop/NetworkManager",
            "org.freedesktop.NetworkManager",
            "Metered",
        ])
        .stdin(std::process::Stdio::null())
        .output()
        .ok()?;
    network_manager_says_metered(&String::from_utf8_lossy(&out.stdout))
}

#[cfg(windows)]
pub fn is_metered() -> Option<bool> {
    use std::ffi::c_void;

    use windows_sys::{
        core::{GUID, HRESULT},
        Win32::System::Com::{
            CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_ALL, COINIT_MULTITHREADED,
        },
    };

    const NETWORK_LIST_MANAGER: GUID = GUID::from_u128(0xdcb00c01_570f_4a9b_8d69_199fdba5723b);
    const NETWORK_COST_MANAGER: GUID = GUID::from_u128(0xdcb00008_570f_4a9b_8d69_199fdba5723b);

    #[repr(C)]
    struct CostManagerCalls {
        query_interface: usize,
        add_ref: usize,
        release: unsafe extern "system" fn(*mut c_void) -> u32,
        get_cost: unsafe extern "system" fn(*mut c_void, *mut u32, *const c_void) -> HRESULT,
    }

    unsafe {
        let began = CoInitializeEx(std::ptr::null(), COINIT_MULTITHREADED as u32) >= 0;
        let mut manager: *mut c_void = std::ptr::null_mut();
        let made = CoCreateInstance(
            &NETWORK_LIST_MANAGER,
            std::ptr::null_mut(),
            CLSCTX_ALL,
            &NETWORK_COST_MANAGER,
            &mut manager,
        );
        let mut answer = None;
        if made >= 0 && !manager.is_null() {
            let calls = &**(manager as *mut *const CostManagerCalls);
            let mut cost = 0u32;
            if (calls.get_cost)(manager, &mut cost, std::ptr::null()) >= 0 {
                answer = cost_is_metered(cost);
            }
            (calls.release)(manager);
        }
        if began {
            CoUninitialize();
        }
        answer
    }
}

#[cfg(not(any(target_os = "linux", windows)))]
pub fn is_metered() -> Option<bool> {
    None
}

#[cfg(unix)]
pub fn free_space(dir: &Path) -> Option<u64> {
    let stats = rustix::fs::statvfs(dir).ok()?;
    stats.f_bavail.checked_mul(stats.f_frsize)
}

#[cfg(windows)]
pub fn free_space(dir: &Path) -> Option<u64> {
    use std::os::windows::ffi::OsStrExt;

    use windows_sys::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;

    let name: Vec<u16> = dir
        .as_os_str()
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let mut free = 0u64;
    let ok = unsafe {
        GetDiskFreeSpaceExW(
            name.as_ptr(),
            &mut free,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
        )
    };
    (ok != 0).then_some(free)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_metered_answer_is_read_and_anything_else_is_unknown() {
        assert_eq!(network_manager_says_metered("u 1\n"), Some(true));
        assert_eq!(network_manager_says_metered("u 3\n"), Some(true));
        assert_eq!(network_manager_says_metered("u 2\n"), Some(false));
        assert_eq!(network_manager_says_metered("u 4\n"), Some(false));
        assert_eq!(network_manager_says_metered("u 0\n"), None);
        assert_eq!(network_manager_says_metered(""), None);
    }

    #[test]
    fn windows_costs_map_to_metered() {
        assert_eq!(cost_is_metered(0), None);
        assert_eq!(cost_is_metered(1), Some(false));
        assert_eq!(cost_is_metered(2), Some(true));
        assert_eq!(cost_is_metered(4), Some(true));
        assert_eq!(cost_is_metered(0x4_0001), Some(true));
    }

    #[test]
    fn this_disk_has_a_size() {
        assert!(free_space(&std::env::temp_dir()).is_some());
    }
}
