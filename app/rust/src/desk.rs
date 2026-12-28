use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::{Instant, SystemTime, UNIX_EPOCH},
};

use rand::rngs::OsRng;
use zafe_core::{
    chain_access::{confirm_height, read_chain, ChainServer, Lightwalletd, VaultFiles},
    changes::claimed_names,
    contact::Contact,
    file_key::FileKey,
    node::{self, VaultMaterial},
    payments::{self, Desk},
    second_server::{ask_a_second_server, ForASecondServer},
};
use zafe_proto::Identity;

use crate::{
    api::{
        error::{ZafeError, ZafeErrorKind},
        vault::{identity, material, runtime, vault_relay},
        vault_ops::MoneyOut,
    },
    kept_read::KeptRead,
    seen::Seen,
};

pub(crate) type Key = ([u8; 16], [u8; 32]);
type Turns = HashMap<Key, Arc<tokio::sync::Mutex<()>>>;
type Kept = HashMap<Key, KeptRead<Seen>>;

static VAULTS_DIR: Mutex<Option<PathBuf>> = Mutex::new(None);
static TURNS: Mutex<Option<Turns>> = Mutex::new(None);
static SEEN: Mutex<Option<Kept>> = Mutex::new(None);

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

pub(crate) fn turn(key: Key) -> Arc<tokio::sync::Mutex<()>> {
    locked(&TURNS)
        .get_or_insert_with(HashMap::new)
        .entry(key)
        .or_default()
        .clone()
}

pub(crate) fn remember(key: Key, began: Instant, server: &str, overview: Arc<Seen>) {
    locked(&SEEN)
        .get_or_insert_with(HashMap::new)
        .insert(key, KeptRead::ended_now(began, server, overview));
}

pub(crate) fn begun_since(key: &Key, asked: Instant, server: &str) -> Option<Arc<Seen>> {
    locked(&SEEN).as_ref()?.get(key)?.for_asker(asked, server)
}

pub(crate) fn forget(key: &Key) {
    if let Some(seen) = locked(&SEEN).as_mut() {
        seen.remove(key);
    }
}

pub(crate) fn recent(key: &Key) -> Option<Arc<Seen>> {
    locked(&SEEN).as_ref()?.get(key)?.if_recent()
}

pub(crate) fn files_dir((vault_id, holder): &Key) -> Result<PathBuf, ZafeError> {
    Ok(locked(&VAULTS_DIR)
        .as_ref()
        .ok_or_else(|| ZafeError::new(ZafeErrorKind::Other, "no place for the vault's files"))?
        .join(hex::encode(vault_id))
        .join("state")
        .join(hex::encode(holder)))
}

pub(crate) fn compare_heights(
    key: Key,
    network: &str,
    files: &VaultFiles,
    lightwalletd_url: &str,
    second_url: &str,
) -> Result<u32, ZafeError> {
    runtime().block_on(async {
        let turn = turn(key);
        let _turn = turn.lock().await;
        forget(&key);
        let mut server = Lightwalletd::connect_pooled(lightwalletd_url, network).await?;
        let mut second = Lightwalletd::connect_pooled(second_url, network).await?;
        let now = now_on(network, &mut server).await?;
        Ok(confirm_height(&mut server, &mut second, files, now).await?)
    })
}

pub(crate) fn hear_a_second_server(
    key: Key,
    network: &str,
    files: &VaultFiles,
    wanted: &ForASecondServer,
    second_url: &str,
) -> Result<bool, ZafeError> {
    if wanted.is_empty() {
        return Ok(false);
    }
    runtime().block_on(async {
        let mut second = Lightwalletd::connect_pooled(second_url, network).await?;
        let is_news = ask_a_second_server(&mut second, files, wanted).await?;
        if is_news {
            forget(&key);
        }
        Ok(is_news)
    })
}

pub(crate) async fn now_on(network: &str, server: &mut Lightwalletd) -> Result<u64, ZafeError> {
    if network == "regtest" {
        return Ok(server.tip().await?.tip.time_secs);
    }
    Ok(system_time())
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
        let holder = me.public().sig_pk;
        let files_of = |id: [u8; 16]| {
            files_dir(&(id, holder)).map(|dir| VaultFiles::new(dir, FileKey::derive(seeds, &id)))
        };
        let before = material.before.as_ref();
        let earlier = before.map(|before| files_of(before.descriptor.vault_id));
        Ok(Self {
            key: (vault_id, holder),
            files: files_of(vault_id)?,
            earlier: earlier.transpose()?,
            me,
            material,
        })
    }

    pub fn joiner_names(&self, change: &[u8; 32]) -> Result<Vec<([u8; 32], String)>, ZafeError> {
        Ok(claimed_names(&self.files, change)?.into_iter().collect())
    }

    pub fn reload_history(&self) -> Result<(), ZafeError> {
        let material = &self.material;
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            forget(&self.key);
            node::reload_log(
                &vault_relay(material),
                &self.me,
                material.ids(),
                &material.descriptor,
                &material.log_key(),
                system_time(),
            )
            .await
            .map_err(ZafeError::from)
        })
    }

    pub fn contact(&self) -> Result<Option<Contact>, ZafeError> {
        Ok(Contact::kept(&self.files)?)
    }

    pub fn ask_second_server(&self, seen: &Seen, second_url: &str) -> Result<bool, ZafeError> {
        let network = &self.material.descriptor.network;
        hear_a_second_server(self.key, network, &self.files, seen.wanted(), second_url)
    }

    pub fn confirm_height(
        &self,
        lightwalletd_url: &str,
        second_url: &str,
    ) -> Result<u32, ZafeError> {
        let network = &self.material.descriptor.network;
        compare_heights(self.key, network, &self.files, lightwalletd_url, second_url)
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
        self.unless_answered(
            lightwalletd_url,
            needs,
            || None,
            async |desk, _| act(desk).await,
        )
    }

    fn unless_answered<T>(
        &self,
        lightwalletd_url: &str,
        needs: Needs,
        answer: impl FnOnce() -> Option<T>,
        act: impl AsyncFnOnce(&mut Desk<'_, Lightwalletd>, Instant) -> Result<T, ZafeError>,
    ) -> Result<T, ZafeError> {
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            if let Some(answer) = answer() {
                return Ok(answer);
            }
            let began = Instant::now();
            forget(&self.key);
            let network = &self.material.descriptor.network;
            let mut server = match needs {
                Needs::ItsCopies => {
                    Lightwalletd::connect_if_it_answers(lightwalletd_url, network).await
                }
                _ => Lightwalletd::connect_pooled(lightwalletd_url, network).await?,
            };
            let now = match now_on(network, &mut server).await {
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
            Box::pin(act(&mut desk, began)).await
        })
    }

    pub fn overview(&self, lightwalletd_url: &str) -> Result<Arc<Seen>, ZafeError> {
        let asked = Instant::now();
        self.read(lightwalletd_url, || {
            begun_since(&self.key, asked, lightwalletd_url)
        })
    }

    fn read(
        &self,
        lightwalletd_url: &str,
        answer: impl FnOnce() -> Option<Arc<Seen>>,
    ) -> Result<Arc<Seen>, ZafeError> {
        let needs = Needs::ItsLogCopy;
        self.unless_answered(lightwalletd_url, needs, answer, async |desk, began| {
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
            let overview = Arc::new(Seen::of(desk, self.me.public().sig_pk)?);
            remember(self.key, began, lightwalletd_url, overview.clone());
            Ok(overview)
        })
    }

    pub fn money_out_on_chain(&self, lightwalletd_url: &str) -> Result<Vec<MoneyOut>, ZafeError> {
        let descriptor = &self.material.descriptor;
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            let mut server =
                Lightwalletd::connect_pooled(lightwalletd_url, &descriptor.network).await?;
            let now = now_on(&descriptor.network, &mut server).await?;
            let (network, vaults, _) = payments::vaults_of(&self.material)?;
            let view = read_chain(
                &mut server,
                network,
                &vaults.iter().collect::<Vec<_>>(),
                &self.files,
                now,
            )
            .await?;
            let movements = view.history.movements.iter();
            Ok(movements
                .filter(|movement| movement.outflow > 0)
                .map(|movement| MoneyOut {
                    txid: movement.id.to_string(),
                    left_zat: movement.outflow,
                })
                .collect())
        })
    }

    pub fn last_read_at(&self) -> Option<u64> {
        self.files.last_read_at()
    }

    pub fn last_seen(&self) -> Result<Option<Seen>, ZafeError> {
        let relay = vault_relay(&self.material);
        let copy = payments::last_seen(&relay, &self.me, &self.material, &self.files)?;
        Ok(copy.map(Seen::in_copy))
    }

    pub fn recent_overview(&self, lightwalletd_url: &str) -> Result<Arc<Seen>, ZafeError> {
        match recent(&self.key) {
            Some(overview) => Ok(overview),
            None => self.read(lightwalletd_url, || recent(&self.key)),
        }
    }
}
