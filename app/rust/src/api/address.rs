use super::{error::ZafeError, vault_ops::VaultSource};

pub fn address_left_in(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Option<String>, ZafeError> {
    let seat = source.seat()?;
    let left = match seat.recent_overview(&lightwalletd_url) {
        Ok(seen) => seen.address_left,
        Err(error) => seat.last_seen()?.ok_or(error)?.address_left,
    };
    Ok(left.map(|id| id.to_string()))
}
