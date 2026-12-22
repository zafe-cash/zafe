#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
    crate::diag::install();
}

#[flutter_rust_bridge::frb(sync)]
pub fn init_log_cache(dir: String) {
    crate::diag::write_beside(std::path::Path::new(&dir));
    zafe_core::log_cache::configure(dir);
}
