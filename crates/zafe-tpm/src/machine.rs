use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    Physical,
    Vm,
    Uncertain,
}

impl fmt::Display for Verdict {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Verdict::Physical => "physical",
            Verdict::Vm => "vm",
            Verdict::Uncertain => "uncertain",
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Cpu {
    NoCpuid,
    Bare,
    Hypervisor {
        vendor: String,
        privileges_high: Option<u32>,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Probe {
    pub cpu: Cpu,
    pub firmware: Option<Vec<(String, String)>>,
    pub markers: Vec<String>,
    pub platform_vm: Option<bool>,
    pub raw: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Machine {
    pub verdict: Verdict,
    pub reasons: Vec<String>,
    pub raw: Vec<String>,
}

pub const HYPERV_VENDOR: &str = "Microsoft Hv";
pub const CREATE_PARTITIONS: u32 = 1 << 0;
pub const CPU_MANAGEMENT: u32 = 1 << 12;

const VENDOR_PREFIXES: [&str; 17] = [
    "KVM",
    "OpenStack",
    "KubeVirt",
    "Amazon EC2",
    "QEMU",
    "VMware",
    "VMW",
    "innotek GmbH",
    "VirtualBox",
    "Oracle Corporation",
    "Xen",
    "Bochs",
    "Parallels",
    "BHYVE",
    "Hyper-V",
    "Apple Virtualization",
    "Google Compute Engine",
];

const ANYWHERE: [&str; 5] = ["VMware", "VirtualBox", "QEMU", "Parallels", "Hyper-V"];

pub fn firmware_marker(value: &str) -> Option<&'static str> {
    let value = value.trim();
    if value.eq_ignore_ascii_case("Virtual Machine") {
        return Some("Virtual Machine");
    }
    if value.starts_with("VirtualMac") {
        return Some("VirtualMac");
    }
    let lower = value.to_ascii_lowercase();
    VENDOR_PREFIXES
        .iter()
        .find(|p| lower.starts_with(&p.to_ascii_lowercase()))
        .or_else(|| {
            ANYWHERE
                .iter()
                .find(|p| lower.contains(&p.to_ascii_lowercase()))
        })
        .copied()
}

pub fn hyperv_root(privileges_high: u32) -> bool {
    privileges_high & CREATE_PARTITIONS != 0 && privileges_high & CPU_MANAGEMENT != 0
}

pub fn judge(probe: &Probe) -> Machine {
    let mut vm = Vec::new();
    let mut gaps = Vec::new();
    let mut fine = Vec::new();

    match &probe.firmware {
        None => gaps.push("the firmware tables could not be read".to_string()),
        Some(fields) => {
            let named: Vec<_> = fields
                .iter()
                .filter(|(_, v)| !v.trim().is_empty())
                .collect();
            for (field, value) in &named {
                if let Some(marker) = firmware_marker(value) {
                    vm.push(format!("{field} is {value:?} ({marker})"));
                }
            }
            if named.is_empty() {
                gaps.push("the firmware tables name no vendor or product".to_string());
            } else if vm.is_empty() {
                fine.push(format!(
                    "firmware: {}",
                    named
                        .iter()
                        .map(|(f, v)| format!("{f}={}", v.trim()))
                        .collect::<Vec<_>>()
                        .join(", ")
                ));
            }
        }
    }

    match &probe.cpu {
        Cpu::NoCpuid => {
            if probe.platform_vm.is_none() {
                gaps.push("no CPUID on this processor".to_string());
            }
        }
        Cpu::Bare => fine.push("CPUID: no hypervisor".to_string()),
        Cpu::Hypervisor {
            vendor,
            privileges_high,
        } if vendor == HYPERV_VENDOR => match privileges_high {
            Some(high) if hyperv_root(*high) => fine.push(format!(
                "CPUID: Hyper-V root partition (privileges {high:#010x})"
            )),
            Some(high) => vm.push(format!(
                "CPUID: Hyper-V guest partition (privileges {high:#010x})"
            )),
            None => gaps.push("CPUID: Hyper-V without a feature leaf".to_string()),
        },
        Cpu::Hypervisor { vendor, .. } => vm.push(format!("CPUID: hypervisor {vendor:?}")),
    }

    vm.extend(probe.markers.iter().cloned());

    match probe.platform_vm {
        Some(true) => vm.push("the OS reports a virtual machine".to_string()),
        Some(false) => fine.push("the OS reports no virtual machine".to_string()),
        None => {}
    }

    let (verdict, reasons) = if !vm.is_empty() {
        (Verdict::Vm, vm)
    } else if !gaps.is_empty() {
        (Verdict::Uncertain, gaps)
    } else {
        (Verdict::Physical, fine)
    };
    Machine {
        verdict,
        reasons,
        raw: probe.raw.clone(),
    }
}

pub fn detect() -> Machine {
    judge(&probe())
}

pub fn probe() -> Probe {
    let (cpu, mut raw) = cpu::probe();
    let (firmware, markers, platform_vm, more) = os::probe();
    raw.extend(more);
    Probe {
        cpu,
        firmware,
        markers,
        platform_vm,
        raw,
    }
}

#[cfg(any(target_arch = "x86", target_arch = "x86_64"))]
mod cpu {
    #[cfg(target_arch = "x86")]
    use core::arch::x86::{__cpuid, CpuidResult};
    #[cfg(target_arch = "x86_64")]
    use core::arch::x86_64::{__cpuid, CpuidResult};

    use super::Cpu;

    const HYPERVISOR_BIT: u32 = 1 << 31;
    const BASE: u32 = 0x4000_0000;
    const FEATURES: u32 = 0x4000_0003;

    fn show(leaf: u32, r: &CpuidResult) -> String {
        format!(
            "cpuid {leaf:#010x}: eax={:#010x} ebx={:#010x} ecx={:#010x} edx={:#010x}",
            r.eax, r.ebx, r.ecx, r.edx
        )
    }

    fn vendor(r: &CpuidResult) -> String {
        [r.ebx, r.ecx, r.edx]
            .iter()
            .flat_map(|w| w.to_le_bytes())
            .map(|b| {
                if b.is_ascii_graphic() || b == b' ' {
                    b as char
                } else {
                    '.'
                }
            })
            .collect::<String>()
            .trim_end_matches('.')
            .to_string()
    }

    pub fn probe() -> (Cpu, Vec<String>) {
        let one = __cpuid(1);
        let mut raw = vec![show(1, &one)];
        if one.ecx & HYPERVISOR_BIT == 0 {
            return (Cpu::Bare, raw);
        }
        let base = __cpuid(BASE);
        raw.push(show(BASE, &base));
        let top = base.eax.clamp(BASE, BASE + 6);
        for leaf in BASE + 1..=top {
            raw.push(show(leaf, &__cpuid(leaf)));
        }
        let vendor = vendor(&base);
        let privileges_high = (base.eax >= FEATURES).then(|| __cpuid(FEATURES).ebx);
        (
            Cpu::Hypervisor {
                vendor,
                privileges_high,
            },
            raw,
        )
    }
}

#[cfg(not(any(target_arch = "x86", target_arch = "x86_64")))]
mod cpu {
    use super::Cpu;

    pub fn probe() -> (Cpu, Vec<String>) {
        (Cpu::NoCpuid, Vec::new())
    }
}

type OsProbe = (
    Option<Vec<(String, String)>>,
    Vec<String>,
    Option<bool>,
    Vec<String>,
);

#[cfg(any(target_os = "linux", target_os = "android"))]
mod os {
    use std::{fs, path::Path};

    use super::OsProbe;

    const DMI: &str = "/sys/class/dmi/id";
    const DMI_FIELDS: [&str; 6] = [
        "sys_vendor",
        "product_name",
        "product_version",
        "board_vendor",
        "bios_vendor",
        "chassis_vendor",
    ];
    const HYPERVISOR_NODES: [&str; 4] = [
        "/sys/hypervisor/type",
        "/proc/xen",
        "/proc/device-tree/hypervisor",
        "/sys/firmware/devicetree/base/hypervisor",
    ];

    fn read(path: &Path) -> Option<String> {
        fs::read_to_string(path).ok().map(|s| s.trim().to_string())
    }

    pub fn probe() -> OsProbe {
        let fields: Vec<(String, String)> = DMI_FIELDS
            .iter()
            .filter_map(|f| Some((f.to_string(), read(&Path::new(DMI).join(f))?)))
            .collect();
        let raw = fields
            .iter()
            .map(|(f, v)| format!("dmi {f}: {v:?}"))
            .collect();
        let firmware = (!fields.is_empty()).then_some(fields);
        let mut markers = Vec::new();
        if let Some(release) = read(Path::new("/proc/sys/kernel/osrelease")) {
            let lower = release.to_ascii_lowercase();
            if lower.contains("microsoft") || lower.contains("wsl") {
                markers.push(format!("a WSL kernel ({release})"));
            }
        }
        for node in HYPERVISOR_NODES {
            let path = Path::new(node);
            if path.exists() {
                let shown = read(path).filter(|s| !s.is_empty());
                markers.push(match shown {
                    Some(value) => format!("{node} says {value:?}"),
                    None => format!("{node} exists"),
                });
            }
        }
        (firmware, markers, None, raw)
    }
}

#[cfg(windows)]
mod os {
    use windows_sys::Win32::System::SystemInformation::GetSystemFirmwareTable;

    use super::{smbios, OsProbe};

    const RSMB: u32 = u32::from_be_bytes(*b"RSMB");

    fn table() -> Option<Vec<u8>> {
        let size = unsafe { GetSystemFirmwareTable(RSMB, 0, std::ptr::null_mut(), 0) };
        if size == 0 {
            return None;
        }
        let mut buf = vec![0u8; size as usize];
        let got = unsafe { GetSystemFirmwareTable(RSMB, 0, buf.as_mut_ptr(), size) };
        (got != 0 && got <= size).then(|| {
            buf.truncate(got as usize);
            buf
        })
    }

    pub fn probe() -> OsProbe {
        let fields = table().and_then(|t| smbios::fields(&t));
        let raw = fields
            .iter()
            .flatten()
            .map(|(f, v)| format!("smbios {f}: {v:?}"))
            .collect();
        (fields, Vec::new(), None, raw)
    }
}

#[cfg(target_os = "macos")]
mod os {
    use std::ffi::CString;

    use super::OsProbe;

    extern "C" {
        fn sysctlbyname(
            name: *const std::ffi::c_char,
            oldp: *mut std::ffi::c_void,
            oldlenp: *mut usize,
            newp: *mut std::ffi::c_void,
            newlen: usize,
        ) -> i32;
    }

    fn int(name: &str) -> Option<i32> {
        let name = CString::new(name).ok()?;
        let mut value: i32 = 0;
        let mut len = std::mem::size_of::<i32>();
        let rc = unsafe {
            sysctlbyname(
                name.as_ptr(),
                (&mut value as *mut i32).cast(),
                &mut len,
                std::ptr::null_mut(),
                0,
            )
        };
        (rc == 0 && len == std::mem::size_of::<i32>()).then_some(value)
    }

    fn text(name: &str) -> Option<String> {
        let name = CString::new(name).ok()?;
        let mut len = 0usize;
        let rc = unsafe {
            sysctlbyname(
                name.as_ptr(),
                std::ptr::null_mut(),
                &mut len,
                std::ptr::null_mut(),
                0,
            )
        };
        if rc != 0 || len == 0 {
            return None;
        }
        let mut buf = vec![0u8; len];
        let rc = unsafe {
            sysctlbyname(
                name.as_ptr(),
                buf.as_mut_ptr().cast(),
                &mut len,
                std::ptr::null_mut(),
                0,
            )
        };
        if rc != 0 {
            return None;
        }
        buf.truncate(len);
        let end = buf.iter().position(|b| *b == 0).unwrap_or(buf.len());
        Some(String::from_utf8_lossy(&buf[..end]).into_owned())
    }

    pub fn probe() -> OsProbe {
        let present = int("kern.hv_vmm_present");
        let model = text("hw.model");
        let raw = vec![
            format!("sysctl kern.hv_vmm_present: {present:?}"),
            format!("sysctl hw.model: {model:?}"),
        ];
        (
            model.map(|m| vec![("hw.model".to_string(), m)]),
            Vec::new(),
            present.map(|p| p != 0),
            raw,
        )
    }
}

#[cfg(not(any(
    target_os = "linux",
    target_os = "android",
    target_os = "macos",
    windows
)))]
mod os {
    use super::OsProbe;

    pub fn probe() -> OsProbe {
        (None, Vec::new(), None, Vec::new())
    }
}

pub mod smbios {
    const HEADER: usize = 8;
    const END_OF_TABLE: u8 = 127;

    const WANTED: [(u8, u8, &str); 7] = [
        (0, 0x04, "bios_vendor"),
        (0, 0x05, "bios_version"),
        (1, 0x04, "sys_vendor"),
        (1, 0x05, "product_name"),
        (1, 0x06, "product_version"),
        (2, 0x04, "board_vendor"),
        (2, 0x05, "board_name"),
    ];

    fn strings(area: &[u8]) -> (Vec<String>, usize) {
        if area.starts_with(&[0, 0]) {
            return (Vec::new(), 2);
        }
        let mut out = Vec::new();
        let mut i = 0;
        while i < area.len() {
            let end = area[i..]
                .iter()
                .position(|b| *b == 0)
                .map_or(area.len(), |p| i + p);
            out.push(String::from_utf8_lossy(&area[i..end]).into_owned());
            match area.get(end + 1) {
                None => return (out, area.len()),
                Some(0) => return (out, end + 2),
                Some(_) => i = end + 1,
            }
        }
        (out, area.len())
    }

    pub fn fields(raw: &[u8]) -> Option<Vec<(String, String)>> {
        let declared = u32::from_le_bytes(raw.get(4..HEADER)?.try_into().ok()?) as usize;
        let table = raw.get(HEADER..HEADER + declared.min(raw.len() - HEADER))?;
        let mut out = Vec::new();
        let mut at = 0;
        while at + 4 <= table.len() {
            let kind = table[at];
            let len = usize::from(table[at + 1]);
            if len < 4 || at + len > table.len() {
                break;
            }
            let formatted = &table[at..at + len];
            let (texts, used) = strings(&table[at + len..]);
            for (want, offset, name) in WANTED {
                if kind != want {
                    continue;
                }
                let index = formatted.get(usize::from(offset)).copied().unwrap_or(0);
                if index == 0 {
                    continue;
                }
                if let Some(value) = texts.get(usize::from(index) - 1) {
                    out.push((name.to_string(), value.trim().to_string()));
                }
            }
            if kind == END_OF_TABLE {
                break;
            }
            at += len + used;
        }
        Some(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn probe(cpu: Cpu, firmware: &[(&str, &str)]) -> Probe {
        Probe {
            cpu,
            firmware: Some(
                firmware
                    .iter()
                    .map(|(f, v)| (f.to_string(), v.to_string()))
                    .collect(),
            ),
            markers: Vec::new(),
            platform_vm: None,
            raw: Vec::new(),
        }
    }

    fn hyperv(high: u32) -> Cpu {
        Cpu::Hypervisor {
            vendor: HYPERV_VENDOR.into(),
            privileges_high: Some(high),
        }
    }

    const LAPTOP: [(&str, &str); 2] = [
        ("sys_vendor", "ASUSTeK COMPUTER INC."),
        ("product_name", "ROG Strix G614JV_G614JV"),
    ];

    #[test]
    fn bare_metal_with_clean_firmware_is_physical() {
        assert_eq!(judge(&probe(Cpu::Bare, &LAPTOP)).verdict, Verdict::Physical);
    }

    #[test]
    fn a_vbs_host_is_the_hyperv_root_and_physical() {
        let m = judge(&probe(hyperv(CREATE_PARTITIONS | CPU_MANAGEMENT), &LAPTOP));
        assert_eq!(m.verdict, Verdict::Physical, "{:?}", m.reasons);
    }

    #[test]
    fn a_hyperv_guest_or_l1_host_is_a_vm() {
        for high in [0, CREATE_PARTITIONS, CPU_MANAGEMENT] {
            assert_eq!(judge(&probe(hyperv(high), &LAPTOP)).verdict, Verdict::Vm);
        }
    }

    #[test]
    fn nested_root_bits_with_vm_firmware_is_a_vm() {
        let m = judge(&probe(
            hyperv(CREATE_PARTITIONS | CPU_MANAGEMENT),
            &[
                ("sys_vendor", "Microsoft Corporation"),
                ("product_name", "Virtual Machine"),
            ],
        ));
        assert_eq!(m.verdict, Verdict::Vm);
    }

    #[test]
    fn a_surface_is_not_taken_for_hyperv() {
        let m = judge(&probe(
            Cpu::Bare,
            &[
                ("sys_vendor", "Microsoft Corporation"),
                ("product_name", "Surface Laptop 7"),
            ],
        ));
        assert_eq!(m.verdict, Verdict::Physical);
    }

    #[test]
    fn other_hypervisors_and_vm_firmware_are_vms() {
        let vmware = Cpu::Hypervisor {
            vendor: "VMwareVMware".into(),
            privileges_high: None,
        };
        assert_eq!(judge(&probe(vmware, &LAPTOP)).verdict, Verdict::Vm);
        for vendor in ["QEMU", "innotek GmbH", "VMware, Inc.", "Parallels Software"] {
            assert_eq!(
                judge(&probe(Cpu::Bare, &[("sys_vendor", vendor)])).verdict,
                Verdict::Vm,
                "{vendor}"
            );
        }
    }

    #[test]
    fn missing_evidence_is_uncertain_never_physical() {
        let mut p = probe(Cpu::Bare, &LAPTOP);
        p.firmware = None;
        assert_eq!(judge(&p).verdict, Verdict::Uncertain);
        assert_eq!(
            judge(&probe(Cpu::Bare, &[("sys_vendor", " ")])).verdict,
            Verdict::Uncertain
        );
        assert_eq!(
            judge(&probe(
                Cpu::Hypervisor {
                    vendor: HYPERV_VENDOR.into(),
                    privileges_high: None
                },
                &LAPTOP
            ))
            .verdict,
            Verdict::Uncertain
        );
    }

    #[test]
    fn os_markers_and_the_platform_flag_win() {
        let mut p = probe(Cpu::Bare, &LAPTOP);
        p.markers.push("a WSL kernel".into());
        assert_eq!(judge(&p).verdict, Verdict::Vm);
        let mac = Probe {
            cpu: Cpu::NoCpuid,
            firmware: Some(vec![("hw.model".into(), "Mac14,2".into())]),
            markers: Vec::new(),
            platform_vm: Some(false),
            raw: Vec::new(),
        };
        assert_eq!(judge(&mac).verdict, Verdict::Physical);
        let guest = Probe {
            platform_vm: Some(true),
            ..mac.clone()
        };
        assert_eq!(judge(&guest).verdict, Verdict::Vm);
        let unknown = Probe {
            platform_vm: None,
            ..mac
        };
        assert_eq!(judge(&unknown).verdict, Verdict::Uncertain);
    }

    fn structure(kind: u8, formatted: &[u8], texts: &[&str]) -> Vec<u8> {
        let mut out = vec![kind, (formatted.len() + 4) as u8, 0, 0];
        out.extend_from_slice(formatted);
        if texts.is_empty() {
            out.extend_from_slice(&[0, 0]);
        } else {
            for t in texts {
                out.extend_from_slice(t.as_bytes());
                out.push(0);
            }
            out.push(0);
        }
        out
    }

    #[test]
    fn smbios_strings_are_read_by_index() {
        let mut table = Vec::new();
        table.extend(structure(
            0,
            &[1, 2],
            &["American Megatrends", "G614JV.318"],
        ));
        table.extend(structure(
            1,
            &[1, 2, 0],
            &["ASUSTeK COMPUTER INC.", "ROG Strix"],
        ));
        table.extend(structure(4, &[0, 0], &[]));
        table.extend(structure(2, &[2, 1], &["G614JV", "ASUSTeK"]));
        table.extend(structure(127, &[], &[]));
        let mut raw = vec![0, 3, 4, 0];
        raw.extend((table.len() as u32).to_le_bytes());
        raw.extend(table);
        let fields = smbios::fields(&raw).unwrap();
        assert_eq!(
            fields,
            [
                ("bios_vendor", "American Megatrends"),
                ("bios_version", "G614JV.318"),
                ("sys_vendor", "ASUSTeK COMPUTER INC."),
                ("product_name", "ROG Strix"),
                ("board_vendor", "ASUSTeK"),
                ("board_name", "G614JV"),
            ]
            .map(|(f, v)| (f.to_string(), v.to_string()))
        );
        assert_eq!(smbios::fields(&raw[..6]), None);
    }
}
