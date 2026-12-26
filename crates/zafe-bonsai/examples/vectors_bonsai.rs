use std::io::BufRead;

use rand_chacha::{rand_core::SeedableRng, ChaCha20Rng};
use transparent::{
    address::Script,
    bundle::pq::{self, verification::BonsaiSignatureChecker, Commitment},
};
use zafe_bonsai::{
    approve::{approve, approve_cancel, finish, ProofKeys},
    chain::{Chain, Tip},
    check::{Cancels, Intent, View},
    history::{read_history, Mined},
    keys::{MemberSeed, Statement, SEED_BYTES},
    payment::{
        cost_of_spending_a_coin, propose_cancel, propose_payment, propose_transfer, Coin, Payee,
        Timing,
    },
    rules::{Delay, Period, RuleBook, Rules},
    spending::CoinId,
    vault::Vault,
    Pczt,
};
use zcash_primitives::transaction::Transaction;
use zcash_protocol::{
    consensus::{BlockHeight, NetworkUpgrade, Parameters, MAIN_NETWORK, TEST_NETWORK},
    local_consensus::LocalNetwork,
    memo::MemoBytes,
    value::Zatoshis,
};

const NOW: u64 = 1_800_000_000;

type Answer = Result<Vec<(&'static str, String)>, String>;

fn text(error: impl std::fmt::Debug) -> String {
    format!("{error:?}")
}

fn bytes(hex_text: &str) -> Vec<u8> {
    hex::decode(hex_text).expect("hex")
}

fn number<T: std::str::FromStr>(digits: &str) -> T
where
    T::Err: std::fmt::Debug,
{
    digits.parse().expect("a number")
}

fn list(field: &str) -> impl Iterator<Item = &str> {
    field.split(',').filter(|item| *item != "-")
}

fn seed(hex_text: &str) -> MemberSeed {
    MemberSeed::new(<[u8; SEED_BYTES]>::try_from(bytes(hex_text)).expect("a 64-byte seed"))
}

fn delay(days: &str) -> Option<Delay> {
    Delay::from_days(number(days))
}

struct Group {
    vault: Vault,
    seeds: Vec<MemberSeed>,
}

fn group<P: Parameters + Clone>(chain: &Chain<P>, field: &str) -> Result<Group, String> {
    let parts: Vec<&str> = field.split(':').collect();
    let set = number(parts[0]);
    let seeds: Vec<MemberSeed> = list(parts[2]).map(seed).collect();
    let members = seeds
        .iter()
        .map(|seed| seed.member_key(chain.network(), set).map_err(text))
        .collect::<Result<Vec<_>, _>>()?;
    let vault = Vault::new(chain.network(), set, number(parts[1]), members).map_err(text)?;
    Ok(Group { vault, seeds })
}

fn coins(field: &str, tip: u32) -> Vec<Coin> {
    list(field)
        .map(|coin| {
            let parts: Vec<&str> = coin.split(':').collect();
            Coin {
                id: CoinId {
                    txid: bytes(parts[0]).try_into().expect("a 32-byte txid"),
                    index: number(parts[1]),
                },
                value: number(parts[2]),
                height: tip - 1000,
            }
        })
        .collect()
}

fn payees(field: &str) -> Vec<Payee> {
    list(field)
        .map(|payee| {
            let parts: Vec<&str> = payee.split(':').collect();
            Payee {
                address: parts[0].to_owned(),
                amount: number(parts[1]),
                memo: parts
                    .get(2)
                    .map(|memo| MemoBytes::from_bytes(&bytes(memo)).expect("a memo")),
            }
        })
        .collect()
}

fn rule_book(field: &str) -> RuleBook {
    let rules = field.split_once(':').map(|(limit, days)| Rules {
        limit: number(limit),
        period: Period::SevenDays,
        delay: delay(days).expect("a delay"),
    });
    RuleBook::new([8; 32], rules)
}

fn describe<P: Parameters + Clone>(chain: &Chain<P>, field: &str, tip: u32) -> Answer {
    let vault = group(chain, field)?.vault;
    let keys = vault.members().iter();
    Ok(vec![
        ("address", vault.address()),
        ("policy", hex::encode(vault.policy_bytes())),
        ("policy_id", hex::encode(vault.policy_id())),
        (
            "keys",
            keys.map(|member| hex::encode(member.public_key)).collect(),
        ),
        (
            "one_coin_fee",
            cost_of_spending_a_coin(chain, &vault, tip)
                .map_err(text)?
                .to_string(),
        ),
    ])
}

fn spend<P: Parameters + Clone>(chain: &Chain<P>, fields: &[&str]) -> Answer {
    let [kind, from, to, tip, window, wait, rules, coin_field, payee_field, signers] = fields
    else {
        return Err("ten fields".into());
    };
    let height: u32 = number(tip);
    let tip = Tip {
        height,
        time_secs: NOW,
    };
    let from = group(chain, from)?;
    let to = group(chain, to)?;
    let coins = coins(coin_field, height);
    let ids: Vec<CoinId> = coins.iter().map(|coin| coin.id).collect();
    let values: Vec<u64> = coins.iter().map(|coin| coin.value).collect();
    let payees = payees(payee_field);
    let timing = Timing {
        tip,
        window: number(window),
        delay: delay(wait),
    };
    let mut rng = ChaCha20Rng::seed_from_u64(1);
    let (home, past) = match *kind {
        "forward" => (&to.vault, std::slice::from_ref(&from.vault)),
        _ => (&from.vault, &[][..]),
    };
    let proposal = match *kind {
        "pay" => propose_payment(chain, home, past, &coins, &payees, &timing, &mut rng),
        "cancel" => propose_cancel(chain, home, &ids, &coins, tip, timing.window, &mut rng),
        _ => propose_transfer(chain, &from.vault, home, &coins, &timing, &mut rng),
    }
    .map_err(text)?;
    let book = rule_book(rules);
    let mut approvals = Vec::new();
    for position in list(signers) {
        let seed = &from.seeds[number::<usize>(position)];
        let view = View {
            chain,
            tip,
            wait_from: height,
            known_to: zafe_bonsai::spending::KnownTo(height),
            unread: None,
            now_secs: NOW,
            vault: &from.vault,
            current: home,
            past,
            me: from.vault.own_key(seed).map_err(text)?,
            coins: &coins,
            received: &coins,
            nullifiers: &[],
            rules: &book,
            left: &[],
            live: &[],
            ended: &[],
            window: timing.window,
        };
        let intent = match *kind {
            "pay" => Intent::Pay(&payees),
            "forward" => Intent::FromOldAddress,
            _ => Intent::ToOurselves,
        };
        approvals.push(
            match *kind {
                "cancel" => {
                    let cancels = Cancels {
                        coins: &ids,
                        values: &values,
                        expiry: proposal.expiry,
                    };
                    approve_cancel(&view, &proposal.pczt, cancels, seed)
                }
                _ => approve(&view, &proposal.pczt, intent, &[], seed),
            }
            .map_err(text)?,
        );
    }
    let pczt = Pczt::parse(&proposal.pczt).map_err(text)?;
    let is_shielded = !pczt.ironwood().actions().is_empty();
    let proof_keys = is_shielded.then(ProofKeys::build);
    let finished = finish(
        &pczt,
        &from.vault,
        &approvals,
        proof_keys.as_ref(),
        &mut rng,
    )
    .map_err(text)?;
    let transaction = Transaction::read_and_validate_v7(&finished.bytes[..]).map_err(text)?;
    let mined = Mined {
        height: finished.expiry,
        bytes: finished.bytes.clone(),
    };
    let received = read_history(&[&to.vault], &[mined])
        .map(|history| {
            let found = history.coins_of(0);
            let named = found
                .iter()
                .map(|coin| format!("{}:{}", coin.id.index, coin.value));
            named.collect::<Vec<_>>().join(",")
        })
        .unwrap_or_default();
    Ok(vec![
        ("tx", hex::encode(&finished.bytes)),
        ("txid", hex::encode(finished.id.as_ref())),
        (
            "auth_digest",
            hex::encode(transaction.auth_commitment(&()).map_err(text)?.as_bytes()),
        ),
        ("fee", proposal.fee.to_string()),
        ("lock_height", finished.lock_height.to_string()),
        ("expiry", finished.expiry.to_string()),
        (
            "sendable",
            format!(
                "{} {} {} {}",
                finished.can_be_sent(finished.lock_height.wrapping_sub(1)),
                finished.can_be_sent(finished.lock_height),
                finished.can_be_sent(finished.expiry - 1),
                finished.can_be_sent(finished.expiry)
            ),
        ),
        ("received", received),
    ])
}

fn judge(fields: &[&str]) -> Answer {
    let [value, commitment, digest, lock_time, sequence, script] = fields else {
        return Err("six fields".into());
    };
    let coin = pq::Output::new(
        Zatoshis::from_u64(number(value)).map_err(text)?,
        pq::Scheme::BONSAI,
        Commitment::from_bytes(bytes(commitment).try_into().expect("32 bytes")),
    );
    let digest = bytes(digest).try_into().expect("32 bytes");
    let checker = BonsaiSignatureChecker::new(digest, number(lock_time), number(sequence));
    coin.verify_spend(&Script(zcash_script::script::Code(bytes(script))), &checker)
        .map_err(text)?;
    Ok(Vec::new())
}

fn on_network<P: Parameters + Clone>(params: P, action: &str, fields: &[&str]) -> Answer {
    let chain = Chain::new(params, None);
    match action {
        "vault" => describe(&chain, fields[0], number(fields[1])),
        "spend" => spend(&chain, fields),
        "read_at" => {
            let height = BlockHeight::from_u32(number(fields[0]));
            Transaction::read_and_validate_v7_at(&bytes(fields[1])[..], chain.params(), height)
                .map_err(text)?;
            Ok(Vec::new())
        }
        "statement" => {
            let signed = seed(fields[1])
                .sign_statement(
                    chain.network(),
                    number(fields[0]),
                    Statement::Ready,
                    &bytes(fields[2]),
                )
                .map_err(text)?;
            Ok(vec![("signature", hex::encode(signed.signature))])
        }
        _ => Err("unknown action".into()),
    }
}

fn answer(action: &str, fields: &[&str]) -> Answer {
    if action == "judge" {
        return judge(fields);
    }
    if action == "read" {
        let transaction = Transaction::read_and_validate_v7(&bytes(fields[0])[..]).map_err(text)?;
        return Ok(vec![("txid", hex::encode(transaction.txid().as_ref()))]);
    }
    match fields[0] {
        "main" => on_network(MAIN_NETWORK, action, &fields[1..]),
        "test" => on_network(TEST_NETWORK, action, &fields[1..]),
        _ => {
            let regtest = LocalNetwork::new(&[
                (NetworkUpgrade::Nu7, BlockHeight::from_u32(1)),
                (NetworkUpgrade::Nu8, BlockHeight::from_u32(2)),
            ])
            .expect("a regtest network");
            on_network(regtest, action, &fields[1..])
        }
    }
}

fn main() {
    for line in std::io::stdin().lock().lines() {
        let line = line.expect("a line of input");
        let fields: Vec<&str> = line.split(' ').collect();
        let shown = match answer(fields[1], &fields[2..]) {
            Ok(values) => values,
            Err(error) => vec![("error", error)],
        };
        let pairs: Vec<String> = shown
            .iter()
            .map(|(name, value)| format!("{name:?}:{value:?}"))
            .collect();
        println!("{{\"case\":{:?},{}}}", fields[0], {
            let joined = pairs.join(",");
            if joined.is_empty() {
                "\"ok\":true".to_owned()
            } else {
                joined
            }
        });
    }
}
