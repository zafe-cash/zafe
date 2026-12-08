include!("windows_version.rs");

fn main() {
    if let Some(rc) = windows_version_rc("Zafe TPM setup", "zafe-tpm-setup.exe", "VFT_APP") {
        embed_resource::compile_for(&rc, ["zafe-tpm-setup"], embed_resource::NONE)
            .manifest_optional()
            .unwrap();
    }
}
