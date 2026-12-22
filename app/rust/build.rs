include!("../../crates/zafe-install/windows_version.rs");

fn main() {
    if let Some(rc) = windows_version_rc("Zafe core library", "rust_lib_zafe.dll", "VFT_DLL") {
        embed_resource::compile_for_cdylib(&rc, embed_resource::NONE)
            .manifest_optional()
            .unwrap();
    }
}
