use tonic::transport::{Channel, ClientTlsConfig};
use zcash_client_backend::proto::service::{
    self, compact_tx_streamer_client::CompactTxStreamerClient,
};
use zcash_protocol::consensus::Parameters;

use crate::network::ZafeNetwork;

pub type Client = CompactTxStreamerClient<Channel>;

#[derive(Debug, thiserror::Error)]
pub enum ServerError {
    #[error("lightwalletd: {message}")]
    Remote {
        failure: crate::net::NetFailure,
        message: String,
    },
    #[error("lightwalletd serves {server}, the vault is on {expected}")]
    WrongNetwork { server: String, expected: String },
    #[error("lightwalletd is at block {server_tip}, behind this device ({known})")]
    ServerBehind { server_tip: u32, known: u32 },
    #[error("lightwalletd follows branch {branch:08x}, which ended before its tip {tip}: it hasn't upgraded")]
    ServerOnOldChain { branch: u32, tip: u32 },
}

pub const CONNECT_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(10);
pub const REQUEST_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);
const KEEPALIVE_INTERVAL: std::time::Duration = std::time::Duration::from_secs(15);
const KEEPALIVE_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(10);

const HOSTS_ON_THIS_COMPUTER: [&str; 4] = ["localhost", "127.0.0.1", "[::1]", "10.0.2.2"];

fn check_encrypted(endpoint: &str) -> Result<(), ServerError> {
    let uri = endpoint
        .parse::<tonic::transport::Uri>()
        .map_err(|e| remote_error(&e))?;
    let host = uri.host().unwrap_or_default().to_ascii_lowercase();
    match uri.scheme_str() {
        Some("https") => Ok(()),
        Some("http") if HOSTS_ON_THIS_COMPUTER.contains(&host.as_str()) => Ok(()),
        _ => Err(ServerError::Remote {
            failure: crate::net::NetFailure::Tls,
            message: format!("{host} has to be reached over https"),
        }),
    }
}

pub async fn connect(endpoint: &str) -> Result<Client, ServerError> {
    use crate::tor::{self, Purpose, Route};
    check_encrypted(endpoint)?;
    let route = tor::route(Purpose::Lightwalletd, tor::ROUTE_WAIT)
        .await
        .map_err(|b| ServerError::Remote {
            failure: b.into(),
            message: b.to_string(),
        })?;
    let lease = match route {
        Route::Tor(tor) => {
            let uri = endpoint
                .parse::<tonic::transport::Uri>()
                .map_err(|e| remote_error(&e))?;
            return tokio::time::timeout(
                TOR_CONNECT_TIMEOUT,
                tor.connect_to_lightwalletd(uri, false),
            )
            .await
            .map_err(|_| ServerError::Remote {
                failure: crate::net::NetFailure::Timeout,
                message: "connecting through Tor took too long".into(),
            })?
            .map_err(|e| remote_error(&e));
        }
        Route::Direct(lease) => lease,
    };
    connect_direct(endpoint, lease).await
}

async fn connect_direct(
    endpoint: &str,
    lease: crate::tor::DirectLease,
) -> Result<Client, ServerError> {
    let mut channel = Channel::from_shared(endpoint.to_owned()).map_err(|e| remote_error(&e))?;
    if endpoint.starts_with("https://") {
        channel = channel
            .tls_config(ClientTlsConfig::new().with_webpki_roots())
            .map_err(|e| remote_error(&e))?;
    }
    let channel = channel
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(REQUEST_TIMEOUT)
        .http2_keep_alive_interval(KEEPALIVE_INTERVAL)
        .keep_alive_timeout(KEEPALIVE_TIMEOUT)
        .keep_alive_while_idle(true)
        .connect_with_connector(crate::tor::DirectConnector(lease))
        .await
        .map_err(|e| remote_error(&e))?;
    Ok(CompactTxStreamerClient::new(channel))
}

pub async fn connect_pooled(endpoint: &str) -> Result<Client, ServerError> {
    use crate::tor::{self, Purpose, Route};
    check_encrypted(endpoint)?;
    use std::collections::HashMap;
    static POOL: std::sync::Mutex<Option<HashMap<String, (tor::DirectLease, Client)>>> =
        std::sync::Mutex::new(None);
    if let Ok(pool) = POOL.lock() {
        if let Some((lease, client)) = pool.as_ref().and_then(|p| p.get(endpoint)) {
            if !lease.is_revoked() {
                return Ok(client.clone());
            }
        }
    }
    let route = tor::route(Purpose::Lightwalletd, tor::ROUTE_WAIT)
        .await
        .map_err(|b| ServerError::Remote {
            failure: b.into(),
            message: b.to_string(),
        })?;
    let Route::Direct(lease) = route else {
        return connect(endpoint).await;
    };
    let client = connect_direct(endpoint, lease.clone()).await?;
    if let Ok(mut pool) = POOL.lock() {
        pool.get_or_insert_with(HashMap::new)
            .insert(endpoint.to_owned(), (lease, client.clone()));
    }
    Ok(client)
}

pub const TOR_CONNECT_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(90);

fn remote_error(e: &(dyn std::error::Error + 'static)) -> ServerError {
    ServerError::Remote {
        failure: crate::net::NetFailure::of(e),
        message: crate::net::error_chain(e),
    }
}

fn status_error(s: &tonic::Status) -> ServerError {
    ServerError::Remote {
        failure: crate::net::NetFailure::of_status(s),
        message: crate::net::error_chain(s),
    }
}

fn server_error(message: impl Into<String>) -> ServerError {
    ServerError::Remote {
        failure: crate::net::NetFailure::Server,
        message: message.into(),
    }
}

pub async fn check_server(
    client: &mut Client,
    network: &str,
    known_height: Option<u32>,
) -> Result<u32, ServerError> {
    let info = client
        .get_lightd_info(service::Empty {})
        .await
        .map_err(|e| status_error(&e))?
        .into_inner();
    let is_main = |n: &str| matches!(n, "main" | "mainnet");
    if !info.chain_name.is_empty() && is_main(&info.chain_name) != is_main(network) {
        return Err(ServerError::WrongNetwork {
            server: info.chain_name,
            expected: network.to_owned(),
        });
    }
    let tip = u32::try_from(info.block_height).map_err(|_| server_error("height out of range"))?;
    if let Some(params) = ZafeNetwork::from_name(network) {
        check_branch_current(&info.consensus_branch_id, tip, &params)?;
    }
    check_server_tip(tip, known_height)?;
    Ok(tip)
}

pub fn check_branch_current<P: Parameters>(
    server_branch: &str,
    tip: u32,
    params: &P,
) -> Result<(), ServerError> {
    use zcash_protocol::consensus::BranchId;
    let hex = server_branch.trim().trim_start_matches("0x");
    let Ok(raw) = u32::from_str_radix(hex, 16) else {
        return Ok(());
    };
    let Ok(branch) = BranchId::try_from(raw) else {
        return Ok(());
    };
    match branch.height_bounds(params) {
        Some((_, Some(end))) if u32::from(end) <= tip => {
            Err(ServerError::ServerOnOldChain { branch: raw, tip })
        }
        _ => Ok(()),
    }
}

pub fn check_server_tip(server_tip: u32, known_height: Option<u32>) -> Result<(), ServerError> {
    if let Some(known) = known_height {
        if server_tip.saturating_add(SERVER_LAG_SLACK) < known {
            return Err(ServerError::ServerBehind { server_tip, known });
        }
    }
    Ok(())
}
const SERVER_LAG_SLACK: u32 = 3;

pub async fn latest_height(client: &mut Client) -> Result<u32, ServerError> {
    client
        .get_latest_block(service::ChainSpec::default())
        .await
        .map_err(|e| status_error(&e))?
        .into_inner()
        .height
        .try_into()
        .map_err(|_| server_error("height out of range"))
}

pub async fn block_time(client: &mut Client, height: u32) -> Result<u64, ServerError> {
    let block = client
        .get_block(service::BlockId {
            height: u64::from(height),
            hash: Vec::new(),
        })
        .await
        .map_err(|e| status_error(&e))?
        .into_inner();
    if block.height != u64::from(height) {
        return Err(server_error("the server sent another block"));
    }
    Ok(u64::from(block.time))
}

pub async fn tip_with_time(
    client: &mut Client,
) -> Result<crate::chain_access::ServerTip, ServerError> {
    let info = client
        .get_lightd_info(service::Empty {})
        .await
        .map_err(|e| status_error(&e))?
        .into_inner();
    let height = latest_height(client).await?;
    let time_secs = block_time(client, height).await?;
    Ok(crate::chain_access::ServerTip {
        tip: zafe_bonsai::chain::Tip { height, time_secs },
        announced_upgrade: u32::try_from(info.upgrade_height)
            .ok()
            .filter(|upgrade| *upgrade > height),
    })
}

pub(crate) const MOST_RANGE_BYTES: usize = 8 * 1024 * 1024;

pub async fn address_transactions(
    client: &mut Client,
    address: &str,
    from: u32,
    to: u32,
) -> Result<Vec<(u64, Vec<u8>)>, ServerError> {
    let block = |height| {
        Some(service::BlockId {
            height: u64::from(height),
            hash: Vec::new(),
        })
    };
    let mut stream = client
        .get_taddress_transactions(service::TransparentAddressBlockFilter {
            address: address.to_owned(),
            range: Some(service::BlockRange {
                start: block(from),
                end: block(to),
                pool_types: Vec::new(),
            }),
        })
        .await
        .map_err(|e| status_error(&e))?
        .into_inner();
    let mut found = Vec::new();
    let mut bytes = 0usize;
    while let Some(transaction) = stream.message().await.map_err(|e| status_error(&e))? {
        bytes = bytes.saturating_add(transaction.data.len());
        if bytes > MOST_RANGE_BYTES {
            return Err(server_error("too many transactions in these blocks"));
        }
        found.push((transaction.height, transaction.data));
    }
    Ok(found)
}

pub async fn mined_at(
    client: &mut Client,
    id: &zafe_bonsai::TxId,
) -> Result<Option<u32>, ServerError> {
    let filter = service::TxFilter {
        block: None,
        index: 0,
        hash: id.as_ref().to_vec(),
    };
    let found = match client.get_transaction(filter).await {
        Ok(found) => found.into_inner(),
        Err(status) if says_unknown(&status) => return Ok(None),
        Err(status) => return Err(status_error(&status)),
    };
    height_of(id, &found)
}

fn says_unknown(status: &tonic::Status) -> bool {
    status.code() == tonic::Code::NotFound
        || UNKNOWN_TRANSACTION
            .iter()
            .any(|known| status.message().contains(known))
}

const UNKNOWN_TRANSACTION: [&str; 2] = ["No such mempool or", "ransaction not found"];

fn height_of(
    id: &zafe_bonsai::TxId,
    found: &service::RawTransaction,
) -> Result<Option<u32>, ServerError> {
    if zafe_bonsai::history::id_of(&found.data) != Some(*id) {
        return Err(server_error("the server sent another transaction"));
    }
    Ok(u32::try_from(found.height)
        .ok()
        .filter(|height| *height > 0))
}

pub async fn send_transaction(
    client: &mut Client,
    transaction: service::RawTransaction,
) -> Result<service::SendResponse, ServerError> {
    Ok(client
        .send_transaction(transaction)
        .await
        .map_err(|e| status_error(&e))?
        .into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_missing_transaction_counts_as_unknown() {
        let unknown = |message: &str| says_unknown(&tonic::Status::unknown(message));
        assert!(unknown("-5: No such mempool or main chain transaction"));
        assert!(unknown("Transaction not found in mempool or best chain"));
        assert!(!unknown("404 page not found"));
        assert!(!unknown("method not found"));
    }

    #[test]
    fn only_a_server_on_this_computer_may_be_unencrypted() {
        for fine in [
            "https://zec.rocks:443",
            "http://127.0.0.1:9067",
            "http://LOCALHOST:9067",
            "http://10.0.2.2:9067",
            "http://[::1]:9067",
        ] {
            assert!(check_encrypted(fine).is_ok(), "{fine}");
        }
        for refused in [
            "http://zec.rocks:443",
            "http://192.168.1.5:9067",
            "http://localhost.example.com",
            "http://127.0.0.1@example.com",
            "ftp://127.0.0.1",
            "zec.rocks:443",
        ] {
            assert!(check_encrypted(refused).is_err(), "{refused}");
        }
    }

    #[test]
    fn a_server_on_a_finished_branch_is_refused() {
        use zcash_protocol::consensus::{BranchId, NetworkUpgrade};
        let net = ZafeNetwork::Test;
        let nu8 = u32::from(net.activation_height(NetworkUpgrade::Nu8).unwrap());
        let hex = |b: BranchId| format!("{:08x}", u32::from(b));
        assert!(matches!(
            check_branch_current(&hex(BranchId::Nu7), nu8 + 1808, &net),
            Err(ServerError::ServerOnOldChain { .. })
        ));
        assert!(check_branch_current(&hex(BranchId::Nu7), nu8 - 1, &net).is_ok());
        assert!(check_branch_current(&hex(BranchId::Nu8), nu8 + 1808, &net).is_ok());
        assert!(check_branch_current("deadbeef", nu8 + 1808, &net).is_ok());
        assert!(check_branch_current("", nu8 + 1808, &net).is_ok());
    }
}
