use std::{collections::BTreeMap, time::Instant};

use orchard::keys::Scope;
use pczt::roles::prover::Prover;
use rand::{rngs::StdRng, SeedableRng};
use zafe_core::{
    session::{Leader, Member, MemoryNonceStore},
    verify::{verify_pczt, Payment},
};
use zcash_protocol::memo::MemoBytes;

#[path = "../tests/common/mod.rs"]
pub mod common;
use common::*;

fn peak_rss_kb() -> u64 {
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| {
            s.lines()
                .find(|l| l.starts_with("VmHWM:"))
                .and_then(|l| l.split_whitespace().nth(1).and_then(|v| v.parse().ok()))
        })
        .unwrap_or(0)
}

fn main() {
    let mode = std::env::args().nth(1).unwrap_or_else(|| "prove".into());
    let threads = std::env::var("RAYON_NUM_THREADS").unwrap_or_else(|_| "default".into());

    let mut rng = StdRng::seed_from_u64(1);
    let members = run_keygen(params(2, 3), &mut rng);
    let fvk = members[0].1.vault_keys.fvk().clone();
    let note = receive_ironwood_note(&fvk, fvk.address_at(0u32, Scope::External), 1_000_000);
    let (anchor, path) = witness(&note);
    let payee = outside_address(7);
    let outputs = vec![
        Out {
            ovk: Some(fvk.to_ovk(Scope::External)),
            recipient: payee,
            value: 400_000,
            memo: MemoBytes::empty(),
        },
        Out {
            ovk: Some(fvk.to_ovk(Scope::Internal)),
            recipient: fvk.address_at(0u32, Scope::Internal),
            value: 590_000,
            memo: MemoBytes::empty(),
        },
    ];
    let pczt = build_pczt(&fvk, note, path, anchor, outputs);
    let expected = expectations(vec![Payment {
        recipient: payee,
        amount_zat: 400_000,
        memo: *MemoBytes::empty().as_array(),
    }]);

    match mode.as_str() {
        "prove" => {
            let t = Instant::now();
            let pk = orchard::circuit::ProvingKey::build(
                orchard::circuit::OrchardCircuitVersion::PostNu6_3,
            );
            let keygen_ms = t.elapsed().as_millis();
            let t = Instant::now();
            let _proved = Prover::new(pczt)
                .unwrap()
                .create_ironwood_proof(zafe_core::zrng::zrng(), &pk)
                .unwrap()
                .finish();
            let prove_ms = t.elapsed().as_millis();
            println!(
                r#"{{"mode":"prove","threads":"{threads}","proving_key_build_ms":{keygen_ms},"prove_2_actions_ms":{prove_ms},"peak_rss_kb":{}}}"#,
                peak_rss_kb()
            );
        }
        "sign" => {
            let proposal = [1u8; 16];
            let verified = verify_pczt(&pczt, &fvk, &expected).unwrap();
            let mut leader = Leader::new(proposal, &pczt, &verified, 2).unwrap();
            let mut stores: Vec<MemoryNonceStore> =
                (0..2).map(|_| MemoryNonceStore::default()).collect();
            for (i, store) in stores.iter_mut().enumerate() {
                let (id, out) = &members[i];
                let m = Member {
                    identifier: *id,
                    key_package: &out.key_package,
                    vault_fvk: out.vault_keys.fvk(),
                };
                leader.add_approval(
                    m.approve(proposal, &pczt, &expected, store, &mut rng)
                        .unwrap()
                        .0,
                );
            }
            let request = leader.request(&[members[0].0, members[1].0]).unwrap();

            let (id, out) = &members[1];
            let m = Member {
                identifier: *id,
                key_package: &out.key_package,
                vault_fvk: out.vault_keys.fvk(),
            };
            let t = Instant::now();
            let shares = m.sign(&request, &pczt, &expected, &mut stores[1]).unwrap();
            let round2_ms = t.elapsed().as_micros() as f64 / 1000.0;
            let mut all = BTreeMap::new();
            all.insert(*id, shares);
            println!(
                r#"{{"mode":"sign","round2_verify_and_sign_ms":{round2_ms:.2},"peak_rss_kb":{}}}"#,
                peak_rss_kb()
            );
        }
        other => panic!("unknown mode {other}; use prove or sign"),
    }
}
