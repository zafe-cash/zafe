use std::{collections::BTreeMap, time::Duration};

use serde::{Deserialize, Serialize};
use zafe_bonsai::{
    chain::BLOCK_SECS,
    spending::{KnownTo, REORG_MARGIN_BLOCKS},
    TxId,
};

use crate::{
    chain_access::{ChainError, ChainServer, SendError, VaultFiles},
    payments::PaymentStatus,
    reading::Reading,
    vault::{LoggedChange, LoggedPayment, Purpose, VaultState},
};

const LONGEST_LOOK: Duration = Duration::from_secs(60);
const MOST_SENT: usize = 8;
const MOST_ASKED: usize = 8;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SecondWord {
    pub server: String,
    pub mined_at: Option<u32>,
    pub is_final: bool,
    pub asked_at: u64,
}

pub type SecondWords = BTreeMap<[u8; 32], SecondWord>;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ForASecondServer {
    pub first: String,
    pub now_secs: u64,
    pub surely_reached: u32,
    pub to_send: Vec<TxId>,
    pub to_ask: Vec<Fact>,
    pub ran_out: Vec<RanOut>,
}

impl ForASecondServer {
    pub fn is_empty(&self) -> bool {
        self.to_send.is_empty() && self.to_ask.is_empty() && self.ran_out.is_empty()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RanOut {
    pub id: TxId,
    pub last_height: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Fact {
    pub mined: TxId,
    pub instead_of: Option<TxId>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
pub enum Backing {
    #[default]
    Settled,
    OneServer,
    SecondDiffers,
}

pub fn operator_of(server: &str) -> &str {
    let host = server.split_once("://").map_or(server, |(_, rest)| rest);
    let host = host.split(['/', ':']).next().unwrap_or(host);
    match host.rmatch_indices('.').nth(1) {
        Some((dot, _)) => &host[dot + 1..],
        None => host,
    }
}

impl Reading {
    pub fn for_a_second_server(&self) -> Result<ForASecondServer, ChainError> {
        let view = &self.facts.view;
        let to_send = self
            .files
            .all_ready()?
            .into_iter()
            .filter(|ready| !ready.replaces.is_empty())
            .filter(|ready| !view.is_surely_past(ready.expiry))
            .filter(|ready| ready.lock_height <= self.facts.height())
            .map(|ready| TxId::from_bytes(ready.id));
        let logs = std::iter::once(&self.state).chain(&self.earlier);
        let mut to_ask: Vec<Fact> = logs
            .flat_map(|state| state.payments.values().map(move |payment| (state, payment)))
            .filter_map(|(state, payment)| self.rests_on(state, payment))
            .filter(|fact| !self.facts.is_confirmed(&fact.mined))
            .collect();
        to_ask.sort_unstable();
        to_ask.dedup();
        Ok(ForASecondServer {
            first: view.server.clone(),
            now_secs: self.facts.now_secs,
            surely_reached: view.surely_reached,
            to_send: to_send.filter(|id| !self.facts.is_confirmed(id)).collect(),
            to_ask,
            ran_out: std::iter::once(&self.state)
                .chain(&self.earlier)
                .flat_map(|state| self.facts.all_ran_out_unconfirmed(state))
                .collect(),
        })
    }

    fn rests_on(&self, state: &VaultState, payment: &LoggedPayment) -> Option<Fact> {
        let live = &payment.live;
        let may_matter = matches!(payment.purpose, Purpose::Pay(_) | Purpose::Move { .. })
            && !live.approvers.is_empty()
            && !self.is_over_for_good(payment);
        if !may_matter {
            return None;
        }
        match self.facts.status(state, payment) {
            PaymentStatus::Mined { .. } => Some(Fact {
                mined: live.id,
                instead_of: None,
            }),
            PaymentStatus::CoinsSpentElsewhere { .. } => {
                let history = &self.facts.view.history;
                history
                    .spender_of(&live.id, &live.coins)
                    .map(|(spender, _)| Fact {
                        mined: spender,
                        instead_of: Some(live.id),
                    })
            }
            _ => None,
        }
    }

    fn is_over_for_good(&self, payment: &LoggedPayment) -> bool {
        let last = payment.live.expiry.saturating_add(REORG_MARGIN_BLOCKS);
        self.facts.view.is_surely_past(last)
    }

    pub fn backing_of_change(&self, change: &LoggedChange) -> Backing {
        let state = &self.state;
        let moved = change.moves.iter().flat_map(|moves| state.moved_by(moves));
        moved
            .map(|payment| self.backing(state, payment))
            .max()
            .unwrap_or_default()
    }

    pub fn backing(&self, state: &VaultState, payment: &LoggedPayment) -> Backing {
        let facts = &self.facts;
        let open = self
            .rests_on(state, payment)
            .filter(|_| facts.stands(payment))
            .filter(|fact| !facts.is_confirmed(&fact.mined));
        let Some(fact) = open else {
            return Backing::Settled;
        };
        let word = |id: &TxId| facts.second_word(id);
        let is_deep_here = facts
            .view
            .history
            .mined_at(&fact.mined)
            .is_some_and(|height| is_deep(height, facts.view.surely_reached));
        let differs = match fact.instead_of {
            Some(ended) => word(&ended).is_some_and(|word| word.mined_at.is_some()),
            None => is_deep_here && word(&fact.mined).is_some_and(|word| word.mined_at.is_none()),
        };
        match differs {
            true => Backing::SecondDiffers,
            false => Backing::OneServer,
        }
    }
}

fn is_deep(height: u32, surely_reached: u32) -> bool {
    KnownTo(surely_reached).is_deep(height)
}

pub async fn ask_a_second_server<S: ChainServer>(
    second: &mut S,
    files: &VaultFiles,
    wanted: &ForASecondServer,
) -> Result<bool, ChainError> {
    let name = second.name();
    if operator_of(&name) == operator_of(&wanted.first) {
        return Err(ChainError::SameServer);
    }
    let mut look = Look {
        second,
        files,
        wanted,
        words: files.second_words()?,
        is_news: false,
        name,
    };
    match tokio::time::timeout(LONGEST_LOOK, look.run()).await {
        Ok(looked) => looked?,
        Err(_) => tracing::warn!("the second Zcash server took too long"),
    }
    Ok(look.is_news)
}

struct Look<'a, S> {
    second: &'a mut S,
    files: &'a VaultFiles,
    wanted: &'a ForASecondServer,
    words: SecondWords,
    is_news: bool,
    name: String,
}

impl<S: ChainServer> Look<'_, S> {
    async fn run(&mut self) -> Result<(), ChainError> {
        let sent = self.wanted.to_send.iter();
        let sent: Vec<TxId> = sent
            .filter(|id| self.is_due(id))
            .take(MOST_SENT)
            .copied()
            .collect();
        let mut facts: Vec<Fact> = sent
            .iter()
            .map(|id| Fact {
                mined: *id,
                instead_of: None,
            })
            .chain(self.wanted.to_ask.iter().copied())
            .filter(|fact| self.is_due(&fact.mined))
            .collect();
        facts.sort_by_key(|fact| (self.asked_at(&fact.mined), fact.mined, fact.instead_of));
        facts.dedup();
        facts.truncate(MOST_SENT + MOST_ASKED);
        for id in &sent {
            if !self.send(id).await? {
                return Ok(());
            }
        }
        for fact in facts {
            let is_mined = self.ask(&fact.mined, false).await?;
            if let (false, Some(ended)) = (is_mined, &fact.instead_of) {
                self.ask(ended, false).await?;
            }
        }
        self.ask_about_those_that_ran_out().await
    }

    async fn ask_about_those_that_ran_out(&mut self) -> Result<(), ChainError> {
        let ran_out = self.wanted.ran_out.iter().copied();
        let mut due: Vec<RanOut> = ran_out.filter(|one| self.is_due(&one.id)).collect();
        if due.is_empty() {
            return Ok(());
        }
        let reached = match self.second.tip().await {
            Ok(server) => server.tip.height,
            Err(error) => {
                tracing::warn!("asking the second server for its height: {error}");
                return Ok(());
            }
        };
        due.retain(|one| one.last_height < reached);
        due.sort_by_key(|one| (self.asked_at(&one.id), one.id));
        for one in due.iter().take(MOST_ASKED) {
            self.ask(&one.id, true).await?;
        }
        Ok(())
    }

    fn asked_at(&self, id: &TxId) -> u64 {
        self.words.get(id.as_ref()).map_or(0, |word| word.asked_at)
    }

    fn is_due(&self, id: &TxId) -> bool {
        self.words.get(id.as_ref()).is_none_or(|word| {
            let is_worth_asking = word
                .mined_at
                .is_none_or(|height| !word.is_final && is_deep(height, self.wanted.surely_reached));
            let is_a_while_ago = self.wanted.now_secs.abs_diff(word.asked_at) >= BLOCK_SECS;
            word.server != self.name || (is_worth_asking && is_a_while_ago)
        })
    }

    async fn send(&mut self, id: &TxId) -> Result<bool, ChainError> {
        let Some(ready) = self.files.ready(id)? else {
            return Ok(true);
        };
        match self.second.send(&ready.bytes).await {
            Ok(()) => Ok(true),
            Err(SendError::Refused(why)) => {
                tracing::info!("the second server didn't take a cancel: {why}");
                Ok(true)
            }
            Err(SendError::Server(error)) => {
                tracing::warn!("sending a cancel to the second server: {error}");
                Ok(false)
            }
        }
    }

    async fn ask(&mut self, id: &TxId, ran_out: bool) -> Result<bool, ChainError> {
        let mined_at = match self.second.mined_at(id).await {
            Ok(mined_at) => mined_at,
            Err(error) => {
                tracing::warn!("asking the second server: {error}");
                return Ok(false);
            }
        };
        let word = SecondWord {
            server: self.name.clone(),
            mined_at,
            is_final: mined_at.map_or(ran_out, |height| {
                is_deep(height, self.wanted.surely_reached)
            }),
            asked_at: self.wanted.now_secs,
        };
        let before = self.words.insert(*id.as_ref(), word.clone());
        let known = |word: &SecondWord| (word.mined_at, word.is_final);
        self.is_news |= before.as_ref().map(known) != Some(known(&word));
        self.files.keep_second_words(&self.words)?;
        Ok(mined_at.is_some())
    }
}

#[cfg(test)]
mod tests {
    use super::operator_of;

    #[test]
    fn regions_of_one_operator_are_one_operator() {
        for same in [
            "https://zec.rocks:443",
            "https://eu.zec.rocks:443",
            "https://sa.zec.rocks",
        ] {
            assert_eq!(operator_of(same), "zec.rocks", "{same}");
        }
        assert_eq!(
            operator_of("https://us.zec.stardust.rest:443"),
            "stardust.rest"
        );
        assert_eq!(operator_of("http://localhost:9067"), "localhost");
    }
}
