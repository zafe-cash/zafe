include!("windows_version.rs");

fn main() {
    if let Some(rc) = windows_version_rc(
        "Zafe update installer",
        "zafe-install-update.exe",
        "VFT_APP",
    ) {
        embed_resource::compile_for(&rc, ["zafe-install-update"], embed_resource::NONE)
            .manifest_optional()
            .unwrap();
    }
}
