use super::{error::ZafeError, vault_ops::VaultSource};

pub fn address_left_in(
    source: VaultSource,
    lightwalletd_url: String,
) -> Result<Option<String>, ZafeError> {
    let viewing = source.viewing()?;
    let left = match viewing.recent_overview(&lightwalletd_url) {
        Ok(seen) => seen.address_left,
        Err(error) => viewing.last_seen()?.ok_or(error)?.address_left,
    };
    Ok(left.map(|id| id.to_string()))
}
