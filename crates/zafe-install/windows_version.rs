fn desktop_version() -> (String, [u16; 3]) {
    println!("cargo:rerun-if-env-changed=ZAFE_DESKTOP_VERSION");
    let version = std::env::var("ZAFE_DESKTOP_VERSION")
        .unwrap_or_else(|_| std::env::var("CARGO_PKG_VERSION").unwrap_or_default());
    let mut parts = [0u16; 3];
    let mut fields = version.split('.');
    for part in parts.iter_mut() {
        *part = fields
            .next()
            .and_then(|f| f.parse().ok())
            .unwrap_or_else(|| panic!("ZAFE_DESKTOP_VERSION {version:?} is not like 1.2.3"));
    }
    assert!(
        fields.next().is_none(),
        "ZAFE_DESKTOP_VERSION {version:?} is not like 1.2.3"
    );
    (version, parts)
}

fn windows_version_rc(
    description: &str,
    original: &str,
    file_type: &str,
) -> Option<std::path::PathBuf> {
    let (version, [major, minor, patch]) = desktop_version();
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return None;
    }
    let rc = format!(
        r#"#include <winver.h>
1 VERSIONINFO
FILEVERSION {major},{minor},{patch},0
PRODUCTVERSION {major},{minor},{patch},0
FILEFLAGSMASK 0x3fL
FILEFLAGS 0x0L
FILEOS VOS__WINDOWS32
FILETYPE {file_type}
FILESUBTYPE 0x0L
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904b0"
        BEGIN
            VALUE "CompanyName", "Zafe contributors"
            VALUE "FileDescription", "{description}"
            VALUE "FileVersion", "{version}"
            VALUE "InternalName", "{original}"
            VALUE "LegalCopyright", "Copyright (C) 2026 Zafe contributors"
            VALUE "OriginalFilename", "{original}"
            VALUE "ProductName", "Zafe"
            VALUE "ProductVersion", "{version}"
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x409, 1200
    END
END
"#
    );
    let path = std::path::Path::new(&std::env::var("OUT_DIR").ok()?).join("version.rc");
    std::fs::write(&path, rc).ok()?;
    Some(path)
}
