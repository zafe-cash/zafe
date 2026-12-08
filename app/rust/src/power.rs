use std::panic::catch_unwind;

#[no_mangle]
pub extern "C" fn zafe_signing_wipe() {
    let _ = catch_unwind(crate::signing::wipe);
}

#[no_mangle]
pub extern "C" fn zafe_signing_wake() {
    let _ = catch_unwind(crate::signing::wake);
}

#[no_mangle]
pub extern "C" fn zafe_signing_hooks(armed: u8) {
    let _ = catch_unwind(|| crate::signing::set_armed(armed != 0));
}
