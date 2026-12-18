use std::{path::PathBuf, time::Duration};

use rand::rngs::OsRng;
use zafe_core::{
    link::{
        computer::{self, PendingLink, Pinned},
        draft, Device, LinkCode,
    },
    node::{self, NodeError},
    relay_client::{RelayClient, RelayClientError},
    vault::{ProposalStatus, VaultState},
    view::ViewMaterial,
    wallet::{check_server, connect_pooled as connect, latest_height, VaultWallet, ZafeNetwork},
};
use zafe_proto::{Identity, IdentitySeeds};

use super::{
    error::{ZafeEndpoint, ZafeError, ZafeErrorKind},
    link::now,
    proposals::{
        backed_up, memo_text, shared_names, MyVote, PaymentInfo, ProposalInfo, ProposalList,
        ProposalStage,
    },
    received::{chain_facts_at, received_at, ReceivedInfo, TxChainFacts},
    vault::{identity, network, runtime, wallet_key, wallet_lock, Balance, VaultSummary},
    watch::VaultActivity,
};
use crate::frb_generated::StreamSink;

type Result<T, E = ZafeError> = std::result::Result<T, E>;

fn this_device() -> Device {
    if cfg!(target_os = "windows") {
        Device::Windows
    } else if cfg!(target_os = "macos") {
        Device::Mac
    } else if cfg!(target_os = "linux") {
        Device::Linux
    } else {
        Device::Other
    }
}

fn view(bytes: &[u8]) -> Result<ViewMaterial> {
    match ViewMaterial::from_bytes(bytes) {
        Ok(v) => Ok(v),
        Err(e @ NodeError::UnsupportedVersion(_)) => Err(e.into()),
        Err(_) => Err(ZafeError::invalid("invalid linked vault data")),
    }
}

fn view_relay(v: &ViewMaterial) -> RelayClient {
    RelayClient::pooled(v.relay.url.clone())
}

fn reading(e: NodeError) -> ZafeError {
    let not_here = |e: &NodeError| {
        ZafeError::new(ZafeErrorKind::NotLinkedHere, e.to_string()).at(ZafeEndpoint::Relay)
    };
    match &e {
        NodeError::Relay(RelayClientError::Status { status: 403, .. })
        | NodeError::RelayLostVault { .. } => not_here(&e),
        NodeError::Relay(RelayClientError::Status { status: 404, body })
            if body.contains("unknown mailbox") =>
        {
            not_here(&e)
        }
        _ => e.into(),
    }
}

fn pending(seeds: &[u8], code: &str) -> Result<PendingLink> {
    let code = LinkCode::decode(code)?;
    let seeds = IdentitySeeds::from_bytes(seeds).map_err(|_| ZafeError::invalid("invalid key"))?;
    Ok(
        PendingLink::from_parts(seeds, code.secret, &code.server, code.expires)?
            .with_device(code.device),
    )
}

fn pinned(bytes: &[u8]) -> Result<Pinned> {
    postcard::from_bytes(bytes).map_err(|_| ZafeError::invalid("invalid link state"))
}

pub struct PendingLinkInfo {
    pub seeds: Vec<u8>,
    pub code: String,
    pub expires_at: u64,
    pub server: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn new_link_code(server: String) -> Result<PendingLinkInfo> {
    let link = PendingLink::new(&server, now(), &mut OsRng)?.with_device(this_device());
    Ok(PendingLinkInfo {
        seeds: link.identity().seeds().to_bytes(),
        code: link.code().encode(),
        expires_at: link.code().expires,
        server: link.code().server.clone(),
    })
}

pub struct LinkHello {
    pub member_hex: String,
    pub words: String,
    pub pinned: Vec<u8>,
}

pub fn await_link_hello(seeds: Vec<u8>, code: String) -> Result<Option<LinkHello>> {
    identity(&seeds)?;
    let link = pending(&seeds, &code)?;
    let relay = RelayClient::pooled(link.code().server.clone());
    let found = runtime().block_on(computer::await_hello(&relay, &link, now()))?;
    found
        .map(|p| {
            Ok(LinkHello {
                member_hex: hex::encode(p.member.sig_pk),
                words: p.words.clone(),
                pinned: postcard::to_allocvec(&p).map_err(|_| ZafeError::invalid("link state"))?,
            })
        })
        .transpose()
}

pub fn await_link_material(
    seeds: Vec<u8>,
    code: String,
    pinned: Vec<u8>,
) -> Result<Option<Vec<u8>>> {
    identity(&seeds)?;
    let link = pending(&seeds, &code)?;
    let confirmed = self::pinned(&pinned)?.words_match();
    let relay = RelayClient::pooled(link.code().server.clone());
    let view = runtime().block_on(computer::await_material(&relay, &link, &confirmed))?;
    view.map(|v| v.to_bytes().map_err(ZafeError::from))
        .transpose()
}

pub fn abandon_link(seeds: Vec<u8>, code: String, pinned: Option<Vec<u8>>) -> Result<()> {
    identity(&seeds)?;
    let link = pending(&seeds, &code)?;
    let pinned = pinned.as_deref().map(self::pinned).transpose()?;
    let relay = RelayClient::pooled(link.code().server.clone());
    Ok(runtime().block_on(computer::abandon(&relay, &link, pinned.as_ref()))?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn linked_vault_summary(view: Vec<u8>) -> Result<VaultSummary> {
    let v = self::view(&view)?;
    let d = &v.descriptor;
    Ok(VaultSummary {
        vault_id: hex::encode(d.vault_id),
        name: d.name.clone(),
        network: d.network.clone(),
        address: node::ufvk_address(d)?,
        threshold: d.threshold,
        members: d
            .members
            .iter()
            .map(|x| hex::encode(x.identity.sig_pk))
            .collect(),
        birthday_height: d.birthday_height,
    })
}

pub struct LinkedVaultInfo {
    pub owner_hex: String,
    pub relay_url: String,
    pub label_hex: String,
}

#[flutter_rust_bridge::frb(sync)]
pub fn linked_vault_info(view: Vec<u8>) -> Result<LinkedVaultInfo> {
    let v = self::view(&view)?;
    Ok(LinkedVaultInfo {
        owner_hex: hex::encode(v.owner.sig_pk),
        relay_url: v.relay.url.clone(),
        label_hex: hex::encode(v.label()),
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn linked_viewing_key(view: Vec<u8>) -> Result<String> {
    let v = self::view(&view)?;
    v.ufvk()?;
    Ok(v.descriptor.ufvk.clone())
}

fn view_wallet_path(db_dir: &str, v: &ViewMaterial) -> PathBuf {
    PathBuf::from(db_dir).join(format!(
        "linked-{}.sqlite",
        hex::encode(v.descriptor.vault_id)
    ))
}

const SYNC_PASS_TIMEOUT: Duration = Duration::from_secs(300);

pub fn sync_linked_vault(
    db_dir: String,
    db_key: Vec<u8>,
    lightwalletd_url: String,
    view: Vec<u8>,
) -> Result<Balance> {
    let v = self::view(&view)?;
    let net: ZafeNetwork = network(&v.descriptor.network)?;
    let key = wallet_key(&db_key)?;
    let path = view_wallet_path(&db_dir, &v);
    let (mut client, server_tip) = runtime().block_on(async {
        let mut client = connect(&lightwalletd_url).await?;
        let tip = check_server(&mut client, &v.descriptor.network, None).await?;
        Ok::<_, ZafeError>((client, tip))
    })?;
    let _guard = wallet_lock();
    runtime().block_on(async {
        let mut wallet = if VaultWallet::exists(&path, &key, net) {
            VaultWallet::open(&path, &key, net)?
        } else {
            let _ = std::fs::remove_file(&path);
            VaultWallet::create_view_only(
                &path,
                &key,
                net,
                &v.descriptor.name,
                &v.ufvk()?,
                v.descriptor.birthday_height,
                &mut client,
            )
            .await?
        };
        zafe_core::wallet::check_server_tip(server_tip, wallet.chain_height()?)?;
        if wallet.needs_scan(server_tip)? {
            let (_slot, progress) = super::vault::SyncProgressSlot::open(v.descriptor.vault_id);
            let pass = wallet.sync_reporting(&mut client, Some(server_tip), &progress);
            tokio::time::timeout(SYNC_PASS_TIMEOUT, pass)
                .await
                .map_err(|_| {
                    ZafeError::new(
                        ZafeErrorKind::NetworkTimeout,
                        "sync took too long; it will continue on the next try",
                    )
                    .at(ZafeEndpoint::Lightwalletd)
                })??;
        }
        let b = wallet.balance()?;
        let height = match wallet.chain_height()? {
            Some(h) => h,
            None => latest_height(&mut client).await?,
        };
        Ok(Balance {
            height,
            spendable_zat: b.ironwood_spendable,
            locked_zat: b.ironwood_locked,
            change_pending_zat: b.ironwood_change_pending,
            incoming_pending_zat: b.ironwood_pending,
            total_zat: b.total,
        })
    })
}

pub fn linked_received(
    db_dir: String,
    db_key: Vec<u8>,
    view: Vec<u8>,
) -> Result<Vec<ReceivedInfo>> {
    let v = self::view(&view)?;
    let net = network(&v.descriptor.network)?;
    let key = wallet_key(&db_key)?;
    let _guard = wallet_lock();
    received_at(&view_wallet_path(&db_dir, &v), &key, net)
}

pub fn linked_tx_chain_facts(
    db_dir: String,
    db_key: Vec<u8>,
    view: Vec<u8>,
    txid: String,
) -> Result<TxChainFacts> {
    let v = self::view(&view)?;
    let net = network(&v.descriptor.network)?;
    let key = wallet_key(&db_key)?;
    let _guard = wallet_lock();
    chain_facts_at(&view_wallet_path(&db_dir, &v), &key, net, &txid)
}

fn items(state: &VaultState, owner: [u8; 32]) -> Vec<ProposalInfo> {
    let d = &state.descriptor;
    let mut out: Vec<(u64, ProposalInfo)> = state
        .proposals
        .values()
        .map(|p| {
            (
                p.log_index,
                ProposalInfo {
                    id: hex::encode(p.id),
                    author: hex::encode(p.author),
                    is_mine: p.author == owner,
                    payments: p
                        .payments
                        .iter()
                        .map(|x| PaymentInfo {
                            address: x.address.clone(),
                            amount_zat: x.amount_zat,
                            memo: memo_text(&x.memo),
                        })
                        .collect(),
                    total_zat: p.payments.iter().map(|x| x.amount_zat).sum(),
                    stage: match p.status {
                        ProposalStatus::Open => ProposalStage::Open,
                        ProposalStatus::Approved => ProposalStage::Approved,
                        ProposalStatus::Rejected => ProposalStage::Rejected,
                        ProposalStatus::Cancelled => ProposalStage::Cancelled,
                        ProposalStatus::Broadcast => ProposalStage::Sent,
                    },
                    approvals: p.approvals.keys().map(hex::encode).collect(),
                    rejections: p.rejections.keys().map(hex::encode).collect(),
                    my_vote: if p.approvals.contains_key(&owner) {
                        MyVote::Approved
                    } else if p.rejections.contains_key(&owner) {
                        MyVote::Rejected
                    } else {
                        MyVote::None
                    },
                    threshold: d.threshold,
                    rejection_threshold: d.rejection_threshold() as u16,
                    created_at: p.created_at,
                    txid: p.txid.map(|t| {
                        let mut t = t;
                        t.reverse();
                        hex::encode(t)
                    }),
                    signing_started: false,
                    one_tap: p.preprocessed.is_some(),
                    ready: false,
                    completed_by_me: false,
                    auto_send: p.auto_send,
                    expiry_height: p.expiry_height,
                    needs_reapproval: false,
                    still_sendable: false,
                    sent_anyway: false,
                    maybe_signed: p.possibly_signed,
                    invalidated_by: None,
                    needs_new_proposal: false,
                    can_approve_again: false,
                },
            )
        })
        .collect();
    out.sort_by_key(|(index, _)| std::cmp::Reverse(*index));
    out.into_iter().map(|(_, p)| p).collect()
}

pub fn linked_proposals(seeds: Vec<u8>, view: Vec<u8>) -> Result<ProposalList> {
    let me = identity(&seeds)?;
    let v = self::view(&view)?;
    let relay = view_relay(&v);
    let (_, state) = runtime()
        .block_on(computer::load_view(&relay, &me, &v))
        .map_err(reading)?;
    Ok(ProposalList {
        items: items(&state, v.owner.sig_pk),
        newer_version_entries: state.newer_version_entries() as u32,
        shared_names: shared_names(&state),
        backed_up: backed_up(&state),
        seat_finishing: false,
        seat_moves: Vec::new(),
        pending_seat_moves: Vec::new(),
        seat_keeps: Vec::new(),
        repairs: Vec::new(),
        moves: Vec::new(),
        updated_material: None,
    })
}

pub fn follow_linked_move(seeds: Vec<u8>, view: Vec<u8>) -> Result<Vec<u8>> {
    let me = identity(&seeds)?;
    let v = self::view(&view)?;
    let relay = view_relay(&v);
    let next = runtime()
        .block_on(computer::follow_moved(&relay, &me, &v))
        .map_err(reading)?;
    Ok(next.to_bytes()?)
}

pub fn send_draft(seeds: Vec<u8>, view: Vec<u8>, uri: String) -> Result<()> {
    let me = identity(&seeds)?;
    let v = self::view(&view)?;
    let relay = view_relay(&v);
    runtime()
        .block_on(draft::send_draft(
            &relay,
            &me,
            &v.owner,
            v.label(),
            &uri,
            now(),
        ))
        .map_err(reading)
}

pub fn unlink_this_computer(seeds: Vec<u8>, view: Vec<u8>) -> Result<()> {
    let me = identity(&seeds)?;
    let v = self::view(&view)?;
    let relay = view_relay(&v);
    match runtime().block_on(computer::unlink(&relay, &me, &v)) {
        Ok(())
        | Err(NodeError::Relay(
            RelayClientError::ReaderRevoked | RelayClientError::Status { status: 403, .. },
        )) => Ok(()),
        Err(e) => Err(e.into()),
    }
}

pub fn forget_linked_vault(db_dir: String, view: Vec<u8>) -> Result<()> {
    let v = self::view(&view)?;
    let path = view_wallet_path(&db_dir, &v);
    let _guard = wallet_lock();
    for suffix in ["", "-journal", "-wal", "-shm"] {
        let mut side = path.as_os_str().to_owned();
        side.push(suffix);
        let _ = std::fs::remove_file(side);
    }
    if let Some(cache) = zafe_core::log_cache::configured() {
        cache.remove(&v.descriptor.vault_id);
    }
    Ok(())
}

pub fn watch_linked_vault(
    seeds: Vec<u8>,
    view: Vec<u8>,
    watch_id: i64,
    sink: StreamSink<VaultActivity>,
) -> Result<()> {
    let me: Identity = identity(&seeds)?;
    let v = self::view(&view)?;
    super::watch::start_watch(
        view_relay(&v),
        me,
        v.label(),
        v.descriptor.vault_id,
        watch_id,
        move |event| sink.add(event).is_ok(),
    );
    Ok(())
}
