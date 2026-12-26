use std::collections::{BTreeMap, BTreeSet};

use rand::{rngs::StdRng, Rng, SeedableRng};
use zafe_bonsai::{
    approve::{approve, approve_cancel, approve_move, finish, Approval},
    chain::{Chain, Tip},
    check::{Cancels, Intent, View},
    keys::{MemberId, MemberSeed},
    members::sign_members,
    payment::{
        propose_cancel, propose_combined, propose_payment, propose_transfer, Coin, Payee, Proposal,
        Timing,
    },
    rules::RuleBook,
    spending::{CoinId, KnownTo},
    vault::Vault,
    Pczt, TxId,
};
use zafe_core::{
    chain_access::VaultFiles,
    changes::ChangeRequest,
    file_key::FileKey,
    log_cache::LogCache,
    member_keys::{member_seed, PolicyTerms},
    network::ZafeNetwork,
    node::{append_event, load_state, VaultMaterial},
    payments::{Cancelled, Desk, PayError, PaymentStatus},
    relay_client::RelayClient,
    vault::{ChangeSigned, PayeeTerms, Purpose, RecordId, VaultEvent},
    zrng::zrng,
};
use zafe_proto::Identity;

use crate::common::{
    chain::{TestChain, NOW},
    regtest_terms,
    relay_vault::{start_relay_with, vault_with},
};

pub const WINDOW: u32 = 24_192;
pub const BLOCK_SECS: u64 = 25;

pub struct Member {
    pub id: Identity,
    pub chain: TestChain,
    pub now: u64,
    relay: RelayClient,
    material: VaultMaterial,
    files: VaultFiles,
    dir: tempfile::TempDir,
    dice: StdRng,
}

pub struct Shown {
    pub id: TxId,
    pub payees: Option<Vec<PayeeTerms>>,
    pub status: PaymentStatus,
}

#[derive(Clone)]
pub struct Logged {
    pub record: RecordId,
    pub id: TxId,
    pub author: [u8; 32],
    pub pczt: Vec<u8>,
    pub cancel: Option<(TxId, Vec<u8>)>,
    pub purpose: Purpose,
}

#[derive(Clone, Default, Debug)]
pub struct Signed {
    pub coins: Vec<CoinId>,
    pub signers: BTreeSet<MemberId>,
    pub waits: bool,
    pub expiry: u32,
    pub mined: bool,
}

pub struct Book {
    pub logged: Vec<Logged>,
    pub signed: BTreeMap<TxId, Signed>,
    pub approvals: BTreeMap<TxId, Vec<Approval>>,
    pub unspent: Vec<Coin>,
    pub received: Vec<Coin>,
    pub height: u32,
}

#[derive(Clone, Copy, Debug)]
pub enum Home {
    Cancel,
    Combined,
    Transfer,
}

pub struct Record {
    pub pczt: Vec<u8>,
    pub purpose: Purpose,
    pub names: Vec<TxId>,
    pub cancel: Option<Vec<u8>>,
}

fn phone_dir(relay: &RelayClient, id: &Identity, material: &VaultMaterial) -> Phone {
    let dir = tempfile::tempdir().unwrap();
    let key = FileKey::derive(&id.public().sig_pk, &material.descriptor.vault_id);
    Phone {
        relay: relay
            .clone()
            .with_log_cache(Some(LogCache::in_dir(dir.path().join("log")))),
        files: VaultFiles::new(dir.path().join("vault"), key),
        dir,
    }
}

struct Phone {
    relay: RelayClient,
    files: VaultFiles,
    dir: tempfile::TempDir,
}

pub async fn members_of(
    (k, n): (u16, u16),
    seed: u64,
    policy: Option<PolicyTerms>,
    chain: &TestChain,
) -> Vec<Member> {
    let mut terms = regtest_terms();
    terms.policy = policy;
    let relay = start_relay_with(zafe_relay::Relay::new()).await;
    let (ids, materials) = vault_with(&relay, k, n, seed, terms).await;
    ids.into_iter()
        .zip(materials)
        .zip(seed * 100..)
        .map(|((id, material), dice)| {
            let phone = phone_dir(&relay, &id, &material);
            Member {
                relay: phone.relay,
                files: phone.files,
                dir: phone.dir,
                chain: chain.clone(),
                now: NOW,
                dice: StdRng::seed_from_u64(dice),
                id,
                material,
            }
        })
        .collect()
}

impl Member {
    pub fn pk(&self) -> [u8; 32] {
        self.id.public().sig_pk
    }

    pub fn vault(&self) -> Vault {
        self.material.descriptor.vault().unwrap()
    }

    pub fn key(&self) -> MemberId {
        let seed = member_seed(&self.id);
        self.vault().own_key(&seed).unwrap().public_key
    }

    async fn at<T>(
        &mut self,
        act: impl AsyncFnOnce(&mut Desk<'_, TestChain>) -> Result<T, PayError>,
    ) -> Result<T, PayError> {
        let mut desk = Desk::open(
            &self.relay,
            &self.id,
            &self.material,
            &mut self.chain,
            &self.files,
            self.now,
        )
        .await?;
        act(&mut desk).await
    }

    pub fn lose_the_phone(&mut self) {
        let phone = phone_dir(&self.relay, &self.id, &self.material);
        self.relay = phone.relay;
        self.files = phone.files;
        self.dir = phone.dir;
    }

    pub async fn open_the_app(&mut self) -> Result<(), PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.sync(&mut dice).await.map(drop))
            .await
    }

    pub async fn pay(&mut self, terms: PayeeTerms) -> Result<TxId, PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.pay(vec![terms], &mut dice).await)
            .await
            .map(|(id, _)| id)
    }

    pub async fn approve(&mut self, id: TxId) -> Result<(), PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.approve(&id, &mut dice).await.map(drop))
            .await
    }

    pub async fn pay_anyway(&mut self, terms: PayeeTerms) -> Result<TxId, PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.pay_anyway(vec![terms], &mut dice).await)
            .await
            .map(|(id, _)| id)
    }

    pub async fn approve_anyway(&mut self, id: TxId) -> Result<(), PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.approve_anyway(&id, &mut dice).await.map(drop))
            .await
    }

    pub async fn give_up(&mut self, id: TxId) -> Result<Cancelled, PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.cancel(&id, &mut dice).await)
            .await
    }

    pub async fn decline(&mut self, id: TxId) -> Result<(), PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.decline(&id, &mut dice).await)
            .await
    }

    pub async fn combine(&mut self) -> Result<Vec<TxId>, PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.combine_coins(&mut dice).await)
            .await
    }

    pub async fn remove(&mut self, leaver: [u8; 32], k: u16) -> Result<[u8; 32], PayError> {
        let mut dice = self.next_dice();
        let request = ChangeRequest {
            leaving: vec![leaver],
            joining: 0,
            threshold: k,
        };
        self.at(async |desk| desk.propose_change(request, &mut dice).await)
            .await
    }

    pub async fn get_ready(&mut self, change: [u8; 32]) -> Result<(), PayError> {
        let mut dice = self.next_dice();
        self.material = self
            .at(async |desk| desk.next_material(&change).await)
            .await?;
        let now = self.now;
        self.at(async |desk| desk.ready(&change, now, &mut dice).await)
            .await
    }

    pub async fn approve_change(&mut self, change: [u8; 32]) -> Result<(), PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.approve_change(&change, &mut dice).await.map(drop))
            .await
    }

    pub async fn approve_change_outside(&mut self, change: [u8; 32]) -> Option<bool> {
        let (_, state) = load_state(&self.relay, &self.id, &self.material)
            .await
            .unwrap();
        let known = state.change(&change)?;
        let formed = known.formed.as_ref()?;
        let moves = known.moves.first()?;
        let pczts: Vec<Vec<u8>> = moves
            .records
            .iter()
            .filter_map(|record| state.payments.get(record))
            .map(|payment| payment.pczt.clone())
            .collect();
        let coins = self.book().await.received;
        let policy = self.material.descriptor.policy;
        let height = self.chain.height();
        let approvals = self.with_view(height, policy, &coins, |view, seed| {
            approve_move(view, &pczts, &formed.next, &[], height, seed).ok()
        })?;
        let statement = sign_members(
            &member_seed(&self.id),
            &self.vault(),
            &state.vault_hash,
            &formed.vault_hash,
            &moves.payments,
        )
        .ok()?;
        let event = VaultEvent::ChangeApproval {
            change,
            moves: moves.id,
            approval: ChangeSigned {
                statement: statement.signature,
                payments: approvals.iter().map(Approval::encode).collect(),
            },
            at: self.now,
        };
        Some(self.log(&event).await)
    }

    pub async fn call_off(&mut self, change: [u8; 32]) -> Result<TxId, PayError> {
        let mut dice = self.next_dice();
        self.at(async |desk| desk.call_off_change(&change, &mut dice).await)
            .await
    }

    pub async fn was_called_off(&mut self, change: [u8; 32]) -> bool {
        self.at(async |desk| {
            let known = desk.state().change(&change);
            Ok(known.is_some_and(|known| desk.was_called_off(known)))
        })
        .await
        .unwrap()
    }

    pub async fn shown(&mut self) -> Vec<Shown> {
        self.at(async |desk| {
            let shown = desk.payments().into_iter().map(|(payment, status)| Shown {
                id: payment.live.id,
                payees: match &payment.purpose {
                    Purpose::Pay(payees) => Some(payees.clone()),
                    _ => None,
                },
                status,
            });
            Ok(shown.collect())
        })
        .await
        .unwrap()
    }

    async fn every_signature(&self) -> Vec<Approval> {
        let (chain, state) = load_state(&self.relay, &self.id, &self.material)
            .await
            .unwrap();
        let key = self.material.log_key();
        let events = chain.entries().iter().filter_map(|entry| {
            let event = VaultEvent::from_bytes(&entry.decrypt(&key).ok()?).ok()?;
            Some((entry.header.author, event))
        });
        let mut signatures = Vec::new();
        for (author, event) in events {
            let member = state.descriptor.member(&author);
            let own = member.map(|member| member.keys.member_key().public_key);
            let bytes = match event {
                VaultEvent::Approval {
                    approval, cancel, ..
                } => [Some(approval), cancel],
                VaultEvent::Cancel { signature, .. } => [signature, None],
                _ => [None, None],
            };
            let read = bytes.into_iter().flatten();
            let read = read.filter_map(|bytes| Approval::decode(&bytes).ok());
            signatures.extend(read.filter(|one| Some(one.member) == own));
        }
        signatures
    }

    pub async fn book(&mut self) -> Book {
        let every = self.every_signature().await;
        self.at(async |desk| {
            let mut signed: BTreeMap<TxId, Signed> = BTreeMap::new();
            let mut approvals: BTreeMap<TxId, Vec<Approval>> = BTreeMap::new();
            let history = &desk.chain().history;
            let mut logged = Vec::new();
            for payment in desk.state().payments.values() {
                logged.push((
                    payment.index,
                    Logged {
                        record: payment.record,
                        id: payment.live.id,
                        author: payment.author,
                        pczt: payment.pczt.clone(),
                        cancel: payment
                            .cancel
                            .as_ref()
                            .map(|cancel| (cancel.id, cancel.pczt.clone())),
                        purpose: payment.purpose.clone(),
                    },
                ));
                let known = signed.entry(payment.live.id).or_default();
                known.coins = payment.live.coins.clone();
                known.waits = payment.live.waits;
                known.expiry = payment.live.expiry;
                known
                    .signers
                    .extend(payment.approvals.iter().map(|one| one.member));
                approvals
                    .entry(payment.live.id)
                    .or_default()
                    .extend(payment.approvals.iter().cloned());
                if let Some(cancel) = &payment.cancel {
                    let known = signed.entry(cancel.id).or_default();
                    known.coins = cancel.coins.clone();
                    known.expiry = payment.live.expiry;
                    approvals
                        .entry(cancel.id)
                        .or_default()
                        .extend(cancel.signatures.iter().cloned());
                    known
                        .signers
                        .extend(cancel.signatures.iter().map(|one| one.member));
                }
            }
            for one in every {
                if let Some(known) = signed.get_mut(&one.payment) {
                    known.signers.insert(one.member);
                    let approvals = approvals.entry(one.payment).or_default();
                    if approvals.iter().all(|other| other.member != one.member) {
                        approvals.push(one);
                    }
                }
            }
            for (id, known) in &mut signed {
                known.mined = history.mined_at(id).is_some();
            }
            logged.sort_by_key(|(index, _)| *index);
            Ok(Book {
                logged: logged.into_iter().map(|(_, one)| one).collect(),
                signed,
                approvals,
                unspent: history.coins_of(0),
                received: history.received.clone(),
                height: desk.chain().tip.height,
            })
        })
        .await
        .unwrap()
    }

    pub async fn log(&mut self, event: &VaultEvent) -> bool {
        let mut dice = self.next_dice();
        let (mut chain, mut state) = load_state(&self.relay, &self.id, &self.material)
            .await
            .unwrap();
        append_event(
            &self.relay,
            &self.id,
            &self.material,
            &mut chain,
            &mut state,
            event,
            &mut dice,
        )
        .await
        .is_ok()
    }

    pub async fn log_record(&mut self, record: Record) -> Option<RecordId> {
        let event = VaultEvent::Payment {
            pczt: record.pczt,
            purpose: record.purpose,
            replaces: record.names.iter().map(|id| *id.as_ref()).collect(),
            cancel: record.cancel,
            at: self.now,
        };
        if !self.log(&event).await {
            return None;
        }
        let me = self.pk();
        let mine = self.book().await.logged.into_iter();
        mine.filter(|one| one.author == me)
            .last()
            .map(|one| one.record)
    }

    pub async fn log_signature(&mut self, record: RecordId, approval: &Approval) -> bool {
        self.log(&VaultEvent::Approval {
            record,
            approval: approval.encode(),
            cancel: None,
            at: self.now,
        })
        .await
    }

    pub async fn log_take_back(&mut self, record: RecordId) -> bool {
        self.log(&VaultEvent::TakeBack {
            record,
            at: self.now,
        })
        .await
    }

    fn next_dice(&mut self) -> StdRng {
        StdRng::seed_from_u64(self.dice.gen())
    }

    fn tip(&self, ahead: u32) -> Tip {
        Tip {
            height: self.chain.height() + ahead,
            time_secs: self.now,
        }
    }

    pub fn build_payment(&self, coins: &[Coin], payees: &[Payee]) -> Option<Proposal> {
        let timing = Timing {
            tip: self.tip(0),
            window: WINDOW,
            delay: None,
        };
        let (chain, vault) = (network_rules(), self.vault());
        propose_payment(&chain, &vault, &[], coins, payees, &timing, &mut zrng()).ok()
    }

    pub fn build_home(&self, coins: &[Coin], home: Home, ahead: u32) -> Option<Proposal> {
        let tip = self.tip(ahead);
        let timing = Timing {
            tip,
            window: WINDOW,
            delay: None,
        };
        let (chain, vault) = (network_rules(), self.vault());
        match home {
            Home::Cancel => {
                let ids: Vec<CoinId> = coins.iter().map(|coin| coin.id).collect();
                propose_cancel(&chain, &vault, &ids, coins, tip, WINDOW, &mut zrng()).ok()
            }
            Home::Combined => propose_combined(&chain, &vault, coins, &timing, &mut zrng()).ok(),
            Home::Transfer => {
                propose_transfer(&chain, &vault, &vault, coins, &timing, &mut zrng()).ok()
            }
        }
    }

    pub fn sign_outside(
        &self,
        pczt: &[u8],
        coins: &[Coin],
        intent: Intent<'_>,
    ) -> Option<Approval> {
        let height = self.chain.height();
        self.sign_as_if_at(height, false, pczt, coins, Goal::Intent(intent))
    }

    pub fn sign_whatever(
        &self,
        (pczt, signed): (&[u8], &Signed),
        coins: &[Coin],
        payees: Option<&[Payee]>,
    ) -> Option<Approval> {
        let values: Vec<u64> = signed
            .coins
            .iter()
            .filter_map(|id| coins.iter().find(|coin| coin.id == *id))
            .map(|coin| coin.value)
            .collect();
        let ids: Vec<CoinId> = signed.coins.clone();
        let cancels = Cancels {
            coins: &ids,
            values: &values,
            expiry: signed.expiry,
        };
        let goals = match payees {
            Some(payees) => vec![Goal::Intent(Intent::Pay(payees))],
            None => vec![Goal::Intent(Intent::ToOurselves), Goal::Cancel(cancels)],
        };
        let heights = [
            self.chain.height(),
            signed.expiry.saturating_sub(100),
            signed.expiry.saturating_sub(WINDOW),
        ];
        heights.iter().find_map(|height| {
            goals
                .iter()
                .find_map(|goal| self.sign_as_if_at(*height, signed.waits, pczt, coins, *goal))
        })
    }

    fn sign_as_if_at(
        &self,
        height: u32,
        waits: bool,
        pczt: &[u8],
        coins: &[Coin],
        goal: Goal<'_>,
    ) -> Option<Approval> {
        let policy = self.material.descriptor.policy.filter(|_| waits);
        self.with_view(height, policy, coins, |view, seed| match goal {
            Goal::Intent(intent) => approve(view, pczt, intent, &[], seed).ok(),
            Goal::Cancel(cancels) => approve_cancel(view, pczt, cancels, seed).ok(),
        })
    }

    fn with_view<T>(
        &self,
        height: u32,
        policy: Option<PolicyTerms>,
        coins: &[Coin],
        act: impl FnOnce(&View<'_, ZafeNetwork>, &MemberSeed) -> Option<T>,
    ) -> Option<T> {
        let (chain, vault, seed) = (network_rules(), self.vault(), member_seed(&self.id));
        let view = View {
            chain: &chain,
            tip: Tip {
                height,
                time_secs: self.now,
            },
            wait_from: height,
            known_to: KnownTo(height),
            unread: None,
            now_secs: self.now,
            vault: &vault,
            current: &vault,
            past: &[],
            me: vault.own_key(&seed).ok()?,
            coins,
            received: coins,
            nullifiers: &[],
            rules: &RuleBook::new([1; 32], policy.and_then(|policy| policy.rules())),
            left: &[],
            live: &[],
            ended: &[],
            window: WINDOW,
        };
        act(&view, &seed)
    }
}

#[derive(Clone, Copy)]
enum Goal<'a> {
    Intent(Intent<'a>),
    Cancel(Cancels<'a>),
}

fn network_rules() -> Chain<ZafeNetwork> {
    Chain::new(ZafeNetwork::from_name("regtest").unwrap(), None)
}

pub fn finish_outside(vault: &Vault, pczt: &[u8], approvals: &[Approval]) -> Option<Vec<u8>> {
    let pczt = Pczt::parse(pczt).ok()?;
    let done = finish(&pczt, vault, approvals, None, &mut zrng()).ok()?;
    Some(done.bytes)
}
