#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
    crate::diag::install();
}

#[flutter_rust_bridge::frb(sync)]
pub fn init_storage(log_dir: String, vaults_dir: String) {
    crate::diag::write_beside(std::path::Path::new(&log_dir));
    zafe_core::log_cache::configure(log_dir);
    crate::desk::configure(vaults_dir.into());
}
