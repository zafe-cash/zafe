use std::{sync::Arc, time::Instant};

use zafe_core::{
    chain_access::{Lightwalletd, VaultFiles},
    contact::Contact,
    file_key::FileKey,
    link::watch::Computer,
    node,
    payments::PayError,
    reading::Reading,
    relay_client::RelayClient,
    view::ViewMaterial,
};
use zafe_proto::Identity;

use crate::{
    api::{
        error::ZafeError,
        link::now,
        linked::{reading, view, view_relay},
        vault::{identity, runtime},
    },
    desk::{
        begun_since, compare_heights, files_dir, forget, hear_a_second_server, now_on, recent,
        remember, turn, Key,
    },
    seen::Seen,
};

pub(crate) fn watching(error: PayError) -> ZafeError {
    match error {
        PayError::Node(error) => reading(error),
        error => error.into(),
    }
}

pub(crate) struct LinkedSeat {
    pub view: ViewMaterial,
    me: Identity,
    relay: RelayClient,
    files: VaultFiles,
    earlier: Option<VaultFiles>,
    key: Key,
}

impl LinkedSeat {
    pub fn open(seeds: &[u8], bytes: &[u8]) -> Result<Self, ZafeError> {
        let me = identity(seeds)?;
        let view = view(bytes)?;
        let vault_id = view.descriptor.vault_id;
        let holder = me.public().sig_pk;
        let files_of = |id: [u8; 16]| {
            files_dir(&(id, holder)).map(|dir| VaultFiles::new(dir, FileKey::derive(seeds, &id)))
        };
        let before = view.before.as_ref();
        let earlier = before.map(|before| files_of(before.descriptor.vault_id));
        Ok(Self {
            key: (vault_id, holder),
            files: files_of(vault_id)?,
            earlier: earlier.transpose()?,
            relay: view_relay(&view),
            me,
            view,
        })
    }

    fn look(&self, seen: &Reading) -> Result<Seen, ZafeError> {
        Seen::of(seen, self.view.owner.sig_pk)
    }

    fn computer(&self) -> Computer<'_> {
        Computer {
            relay: &self.relay,
            me: &self.me,
            view: &self.view,
            files: &self.files,
            earlier_files: self.earlier.as_ref(),
        }
    }

    async fn server(&self, url: &str) -> Result<(Lightwalletd, u64), ZafeError> {
        let network = &self.view.descriptor.network;
        let mut server = Lightwalletd::connect_pooled(url, network).await?;
        let now = now_on(network, &mut server).await?;
        Ok((server, now))
    }

    pub fn read<T>(
        &self,
        lightwalletd_url: &str,
        show: impl FnOnce(&Reading) -> Result<T, ZafeError>,
    ) -> Result<T, ZafeError> {
        self.unless_answered(lightwalletd_url, || None, show)
    }

    fn unless_answered<T>(
        &self,
        lightwalletd_url: &str,
        answer: impl FnOnce() -> Option<T>,
        show: impl FnOnce(&Reading) -> Result<T, ZafeError>,
    ) -> Result<T, ZafeError> {
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            if let Some(answer) = answer() {
                return Ok(answer);
            }
            let began = Instant::now();
            forget(&self.key);
            let (mut server, now) = self.server(lightwalletd_url).await?;
            let seen = Box::pin(self.computer().read(&mut server, now))
                .await
                .map_err(watching)?;
            let overview = Arc::new(self.look(&seen)?);
            remember(self.key, began, lightwalletd_url, overview);
            show(&seen)
        })
    }

    pub fn overview(&self, lightwalletd_url: &str) -> Result<Arc<Seen>, ZafeError> {
        let asked = Instant::now();
        self.unless_answered(
            lightwalletd_url,
            || begun_since(&self.key, asked, lightwalletd_url),
            |seen| Ok(Arc::new(self.look(seen)?)),
        )
    }

    pub fn recent_overview(&self, lightwalletd_url: &str) -> Result<Arc<Seen>, ZafeError> {
        match recent(&self.key) {
            Some(overview) => Ok(overview),
            None => self.unless_answered(
                lightwalletd_url,
                || recent(&self.key),
                |seen| Ok(Arc::new(self.look(seen)?)),
            ),
        }
    }

    pub fn reload_history(&self) -> Result<(), ZafeError> {
        let view = &self.view;
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            forget(&self.key);
            node::reload_log(
                &self.relay,
                &self.me,
                view.ids(),
                &view.descriptor,
                &view.log_key(),
                now(),
            )
            .await
            .map_err(reading)
        })
    }

    pub fn contact(&self) -> Result<Option<Contact>, ZafeError> {
        Ok(Contact::kept(&self.files)?)
    }

    pub fn ask_second_server(&self, seen: &Seen, second_url: &str) -> Result<bool, ZafeError> {
        let network = &self.view.descriptor.network;
        hear_a_second_server(self.key, network, &self.files, seen.wanted(), second_url)
    }

    pub fn confirm_height(
        &self,
        lightwalletd_url: &str,
        second_url: &str,
    ) -> Result<u32, ZafeError> {
        let network = &self.view.descriptor.network;
        compare_heights(self.key, network, &self.files, lightwalletd_url, second_url)
    }

    pub fn last_read_at(&self) -> Option<u64> {
        self.files.last_read_at()
    }

    pub fn last_seen(&self) -> Result<Option<Seen>, ZafeError> {
        let seen = self.computer().last_seen().map_err(watching)?;
        seen.map(|seen| self.look(&seen)).transpose()
    }

    pub fn address(&self, lightwalletd_url: &str) -> Result<String, ZafeError> {
        let known = runtime()
            .block_on(Box::pin(self.computer().known_address()))
            .map_err(watching)?;
        match known {
            Some(address) => Ok(address),
            None => self.read(lightwalletd_url, |seen| {
                self.computer().address_by(seen).map_err(watching)
            }),
        }
    }

    pub fn send_draft(&self, uri: &str) -> Result<(), ZafeError> {
        runtime()
            .block_on(self.computer().send_draft(uri, now()))
            .map_err(watching)
    }

    pub fn follow(&self, lightwalletd_url: &str) -> Result<ViewMaterial, ZafeError> {
        runtime().block_on(async {
            let turn = turn(self.key);
            let _turn = turn.lock().await;
            let (mut server, now) = self.server(lightwalletd_url).await?;
            Box::pin(self.computer().follow(&mut server, now))
                .await
                .map_err(watching)
        })
    }
}
