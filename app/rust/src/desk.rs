use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use rand::rngs::OsRng;
use zafe_core::{
    chain_access::{confirm_height, ChainServer, Lightwalletd, VaultFiles},
    changes::claimed_names,
    contact::Contact,
    file_key::FileKey,
    node::VaultMaterial,
    overview::Overview,
    payments::{self, Desk},
};
use zafe_proto::Identity;

use crate::api::{
    error::{ZafeError, ZafeErrorKind},
    vault::{identity, material, runtime, vault_relay},
};

const RECENT: Duration = Duration::from_secs(30);

type Key = ([u8; 16], [u8; 32]);
type Turns = HashMap<Key, Arc<tokio::sync::Mutex<()>>>;
type Seen = HashMap<Key, (Instant, Arc<Overview>)>;

static VAULTS_DIR: Mutex<Option<PathBuf>> = Mutex::new(None);
static TURNS: Mutex<Option<Turns>> = Mutex::new(None);
static SEEN: Mutex<Option<Seen>> = Mutex::new(None);

fn locked<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(PoisonError::into_inner)
}

pub(crate) fn configure(vaults_dir: PathBuf) {
    *locked(&VAULTS_DIR) = Some(vaults_dir);
}

fn system_time() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |since| since.as_secs())
}

fn turn(key: Key) -> Arc<tokio::sync::Mutex<()>> {
    locked(&TURNS)
        .get_or_insert_with(HashMap::new)
        .entry(key)
        .or_default()
        .clone()
}

fn remember(key: Key, overview: Arc<Overview>) {
    locked(&SEEN)
        .get_or_insert_with(HashMap::new)
        .insert(key, (Instant::now(), overview));
}

fn forget(key: &Key) {
    if let Some(seen) = locked(&SEEN).as_mut() {
        seen.remove(key);
    }
}

fn recent(key: &Key) -> Option<Arc<Overview>> {
    locked(&SEEN)
        .as_ref()?
        .get(key)
        .filter(|(at, _)| at.elapsed() < RECENT)
        .map(|(_, overview)| overview.clone())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Needs {
    TheLog,
    ItsLogCopy,
    ItsCopies,
}

pub(crate) struct Seat {
    pub me: Identity,
    pub material: VaultMaterial,
    key: Key,
    files: VaultFiles,
    earlier: Option<VaultFiles>,
}

impl Seat {
    pub fn open(seeds: &[u8], bytes: &[u8]) -> Result<Self, ZafeError> {
        let me = identity(seeds)?;
        let material = material(bytes)?;
        let vault_id = material.descriptor.vault_id;
        let dir = locked(&VAULTS_DIR)
            .as_ref()
            .ok_or_else(|| ZafeError::new(ZafeErrorKind::Other, "no place for the vault's files"))?
            .join(hex::encode(vault_id))
            .join("state")
            .join(hex::encode(me.public().sig_pk));
        let earlier = material.before.as_ref().and_then(|before| {
            let before_id = before.descriptor.vault_id;
            let dir = locked(&VAULTS_DIR)
                .as_ref()?
                .join(hex::encode(before_id))
                .join("state")
                .join(hex::encode(me.public().sig_pk));
            Some(VaultFiles::new(dir, FileKey::derive(seeds, &before_id)))
        });
        Ok(Self {
            key: (vault_id, me.public().sig_pk),
            files: VaultFiles::new(dir, FileKey::derive(seeds, &vault_id)),
            earlier,
            me,
            material,
        })
    }

    pub fn joiner_names(&self, change: &[u8; 32]) -> Result<Vec<([u8; 32], String)>, ZafeError> {
        Ok(claimed_names(&self.files, change)?.into_iter().collect())
    }

    pub fn contact(&self) -> Result<Option<Contact>, ZafeError> {
        Ok(Contact::kept(&self.files)?)
    }

    pub fn confirm_height(
        &self,
        lightwalletd_url: &str,
        second_url: &str,
    ) -> Result<u32, ZafeError> {
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            forget(&self.key);
            let network = &self.material.descriptor.network;
            let mut server = Lightwalletd::connect_pooled(lightwalletd_url, network).await?;
            let mut second = Lightwalletd::connect_pooled(second_url, network).await?;
            let now = self.now(&mut server).await?;
            Ok(confirm_height(&mut server, &mut second, &self.files, now).await?)
        })
    }

    async fn now(&self, server: &mut Lightwalletd) -> Result<u64, ZafeError> {
        if self.material.descriptor.network == "regtest" {
            return Ok(server.tip().await?.tip.time_secs);
        }
        Ok(system_time())
    }

    pub fn at_desk<T>(
        &self,
        lightwalletd_url: &str,
        act: impl AsyncFnOnce(&mut Desk<'_, Lightwalletd>) -> Result<T, ZafeError>,
    ) -> Result<T, ZafeError> {
        self.at_desk_with(lightwalletd_url, Needs::TheLog, act)
    }

    pub fn at_desk_with<T>(
        &self,
        lightwalletd_url: &str,
        needs: Needs,
        act: impl AsyncFnOnce(&mut Desk<'_, Lightwalletd>) -> Result<T, ZafeError>,
    ) -> Result<T, ZafeError> {
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            forget(&self.key);
            let network = &self.material.descriptor.network;
            let mut server = match needs {
                Needs::ItsCopies => {
                    Lightwalletd::connect_if_it_answers(lightwalletd_url, network).await
                }
                _ => Lightwalletd::connect_pooled(lightwalletd_url, network).await?,
            };
            let now = match self.now(&mut server).await {
                Err(_) if needs == Needs::ItsCopies => system_time(),
                now => now?,
            };
            let relay = vault_relay(&self.material);
            if let Some(earlier) = &self.earlier {
                self.files.take_clock_of(earlier)?;
            }
            let (me, vault, files) = (&self.me, &self.material, &self.files);
            let mut desk = match needs {
                Needs::TheLog => {
                    Box::pin(Desk::open(&relay, me, vault, &mut server, files, now)).await?
                }
                Needs::ItsLogCopy => {
                    Box::pin(Desk::open_with_or_without_the_relay(
                        &relay,
                        me,
                        vault,
                        &mut server,
                        files,
                        now,
                    ))
                    .await?
                }
                Needs::ItsCopies => {
                    Box::pin(Desk::open_to_cancel(
                        &relay,
                        me,
                        vault,
                        &mut server,
                        files,
                        now,
                    ))
                    .await?
                }
            };
            if let Some(earlier) = &self.earlier {
                desk.keep_earlier(earlier);
            }
            Box::pin(act(&mut desk)).await
        })
    }

    pub fn overview(&self, lightwalletd_url: &str) -> Result<Arc<Overview>, ZafeError> {
        self.at_desk_with(lightwalletd_url, Needs::ItsLogCopy, async |desk| {
            if let Err(error) = desk.sync(&mut OsRng).await {
                eprintln!("sending approved payments: {error}");
            }
            if let Some(earlier) = &self.earlier {
                if let Err(error) = desk.resend_earlier(earlier).await {
                    eprintln!("sending the earlier vault's payments again: {error}");
                }
            }
            if let Some(unreachable) = desk.no_log() {
                return Err(unreachable.into());
            }
            let overview = Arc::new(Overview::of(desk)?);
            remember(self.key, overview.clone());
            Ok(overview)
        })
    }

    pub fn last_read_at(&self) -> Option<u64> {
        self.files.last_read_at()
    }

    pub fn last_seen(&self) -> Result<Option<Overview>, ZafeError> {
        let relay = vault_relay(&self.material);
        Ok(payments::last_seen(
            &relay,
            &self.me,
            &self.material,
            &self.files,
        )?)
    }

    pub fn recent_overview(&self, lightwalletd_url: &str) -> Result<Arc<Overview>, ZafeError> {
        match recent(&self.key) {
            Some(overview) => Ok(overview),
            None => self.overview(lightwalletd_url),
        }
    }
}
