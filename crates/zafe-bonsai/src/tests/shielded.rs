use ff::PrimeField;
use orchard::pczt::{Action, Bundle, Output, Spend};
use pczt::{
    roles::redactor::{orchard::OrchardRedactor, Redactor},
    Pczt,
};
use zcash_protocol::{local_consensus::LocalNetwork, memo::MemoBytes};

use super::support::*;
use crate::{
    check::Refusal,
    payment::{Destination, Payee, Target},
};
use orchard::{bundle::BundleVersion, note::NoteVersion};
use zcash_primitives::transaction::builder::PcztParts;

struct ActionEdit {
    ephemeral_key: [u8; 32],
    ciphertext: Vec<u8>,
    value: u64,
    signature: Option<[u8; 64]>,
    dummy_key: Option<[u8; 32]>,
}

fn rebuild(action: &Action, edit: impl Fn(&mut ActionEdit)) -> Action {
    let (spend, output) = (action.spend(), action.output());
    let mut edited = ActionEdit {
        ephemeral_key: output.encrypted_note().epk_bytes,
        ciphertext: output.encrypted_note().enc_ciphertext.0.to_vec(),
        value: output.value().unwrap().inner(),
        signature: None,
        dummy_key: spend.dummy_sk().as_ref().map(|key| *key.to_bytes()),
    };
    edit(&mut edited);
    let witness = spend.witness().as_ref().map(|path| {
        (
            path.position(),
            path.auth_path().map(|hash| hash.to_bytes()),
        )
    });
    Action::parse(
        action.cv_net().to_bytes(),
        Spend::parse(
            spend.nullifier().to_bytes(),
            spend.rk().into(),
            edited.signature,
            spend
                .recipient()
                .map(|address| address.to_raw_address_bytes()),
            spend.value().map(|value| value.inner()),
            spend.rho().map(|rho| rho.to_bytes()),
            spend.rseed().map(|rseed| *rseed.as_bytes()),
            spend.fvk().as_ref().map(|key| key.to_bytes()),
            witness,
            spend.alpha().map(|alpha| alpha.to_repr()),
            None,
            edited.dummy_key,
            NoteVersion::V3,
            Default::default(),
        )
        .unwrap(),
        Output::parse(
            *spend.nullifier(),
            output.cmx().to_bytes(),
            edited.ephemeral_key,
            edited.ciphertext,
            output.encrypted_note().out_ciphertext.to_vec(),
            output
                .recipient()
                .map(|address| address.to_raw_address_bytes()),
            Some(edited.value),
            output.rseed().map(|rseed| *rseed.as_bytes()),
            None,
            None,
            None,
            NoteVersion::V3,
            Default::default(),
        )
        .unwrap(),
        action.rcv().as_ref().map(|rcv| rcv.to_bytes()),
    )
    .unwrap()
}

fn tamper(
    parts: &mut PcztParts<LocalNetwork>,
    anchor: Option<[u8; 32]>,
    edit: impl Fn(&mut ActionEdit),
) {
    let bundle = parts.ironwood.take().unwrap();
    let actions = bundle
        .actions()
        .iter()
        .map(|action| rebuild(action, &edit))
        .collect();
    let sum = i64::try_from(*bundle.value_sum()).unwrap();
    parts.ironwood = Some(
        Bundle::parse(
            actions,
            bundle.flag_byte(),
            BundleVersion::ironwood_v3(),
            (sum.unsigned_abs(), sum < 0),
            anchor.or(bundle.anchor().map(|anchor| anchor.to_bytes())),
            None,
            None,
        )
        .unwrap(),
    );
}

fn payees() -> Vec<Payee> {
    vec![shielded_payee(11, 3 * ZEC, "hello")]
}

fn refusals_after(anchor: Option<[u8; 32]>, edit: impl Fn(&mut ActionEdit)) -> Vec<Refusal> {
    let world = World::new();
    let mut parts = parts(&world, &honest_draft(&world, &world.coins, &payees(), None));
    tamper(&mut parts, anchor, edit);
    world.refusals(&sealed(parts, &world.vault), &payees())
}

#[test]
fn rebuilding_without_an_edit_passes() {
    assert_eq!(refusals_after(None, |_| {}), []);
}

#[test]
fn a_payee_who_could_not_open_the_note() {
    let wrong_key = refusals_after(None, |edited| {
        if edited.value > 0 {
            edited.ephemeral_key = shielded_ephemeral_key();
        }
    });
    let wrong_text = refusals_after(None, |edited| {
        if edited.value > 0 {
            edited.ciphertext[570] ^= 1;
        }
    });
    for refusals in [wrong_key, wrong_text] {
        assert!(
            matches!(
                refusals[..],
                [
                    Refusal::ShieldedOutputUnreadable(_),
                    Refusal::MissingPayees(1)
                ]
            ),
            "{refusals:?}"
        );
    }
}

fn shielded_ephemeral_key() -> [u8; 32] {
    let raw = shielded_address(21).to_raw_address_bytes();
    raw[11..].try_into().unwrap()
}

#[test]
fn padding_that_hides_data() {
    let refusals = refusals_after(None, |edited| {
        if edited.value == 0 {
            edited.ciphertext[570] ^= 1;
        }
    });
    assert!(matches!(
        refusals[..],
        [Refusal::UnexpectedShieldedOutput(_)]
    ));
}

#[test]
fn a_shielded_spend_nobody_signed() {
    let refusals = refusals_after(None, |edited| {
        if edited.value == 0 {
            edited.dummy_key = None;
        }
    });
    assert!(matches!(refusals[..], [Refusal::ShieldedSpend(_)]));
}

#[test]
fn a_shielded_spend_with_a_junk_signature() {
    let refusals = refusals_after(None, |edited| {
        if edited.value == 0 {
            edited.dummy_key = None;
            edited.signature = Some([0; 64]);
        }
    });
    assert!(matches!(refusals[..], [Refusal::ShieldedSpend(_)]));
}

#[test]
fn a_shielded_part_with_another_anchor() {
    assert_eq!(
        refusals_after(Some([0; 32]), |_| {}),
        [Refusal::WrongShieldedShape]
    );
}

fn hidden(number: u8, amount: u64) -> Target {
    Target {
        destination: Destination::Shielded(shielded_address(number)),
        amount,
        memo: MemoBytes::from_bytes(&[]).unwrap(),
    }
}

#[test]
fn a_hidden_shielded_payee() {
    let world = World::new();
    let mut draft = honest_draft(&world, &world.coins, &payees(), None);
    draft.targets.push(hidden(12, 4 * ZEC));
    for value in &mut draft.home_values {
        *value -= ZEC;
    }
    let refusals = world.refusals(&forge(&world, &draft), &payees());
    assert!(matches!(
        refusals[..],
        [Refusal::UnexpectedShieldedOutput(_)]
    ));
}

#[test]
fn extra_padding() {
    let world = World::new();
    let mut draft = honest_draft(&world, &world.coins, &payees(), None);
    let mut empty = hidden(12, 0);
    empty.memo = MemoBytes::from_bytes(&[0; 512]).unwrap();
    draft.targets.extend([empty.clone(), empty]);
    let refusals = world.refusals(&forge(&world, &draft), &payees());
    assert_eq!(refusals, [Refusal::WrongShieldedShape]);
}

#[test]
fn a_shielded_part_for_public_payees() {
    let world = World::new();
    let shown = [legacy_payee(ZEC)];
    let mut draft = honest_draft(&world, &world.coins, &shown, None);
    let mut empty = hidden(12, 0);
    empty.memo = MemoBytes::from_bytes(&[0; 512]).unwrap();
    draft.targets.push(empty);
    let refusals = world.refusals(&forge(&world, &draft), &shown);
    assert_eq!(refusals, [Refusal::WrongShieldedShape]);
}

#[test]
fn another_memo_or_payee() {
    let world = World::new();
    for swapped in [
        shielded_payee(11, 3 * ZEC, "goodbye"),
        shielded_payee(12, 3 * ZEC, "hello"),
        shielded_payee(11, 3 * ZEC - 1, "hello"),
    ] {
        let draft = honest_draft(&world, &world.coins, &[swapped], None);
        let refusals = world.refusals(&forge(&world, &draft), &payees());
        assert!(matches!(
            refusals[..],
            [
                Refusal::ShieldedOutputUnreadable(_) | Refusal::UnexpectedShieldedOutput(_),
                Refusal::MissingPayees(1)
            ]
        ));
    }
}

#[test]
fn a_real_shielded_spend() {
    let world = World::new();
    let draft = honest_draft(&world, &world.coins, &payees(), None);
    let key = orchard::keys::SpendingKey::from_bytes([31; 32]).unwrap();
    let viewing = orchard::keys::FullViewingKey::from(&key);
    let rho = orchard::note::Rho::from_bytes(&[3; 32]).unwrap();
    let note = orchard::Note::from_parts(
        shielded_address(31),
        orchard::value::NoteValue::from_raw(ZEC),
        rho,
        orchard::note::RandomSeed::from_bytes([4; 32], &rho).unwrap(),
        NoteVersion::V3,
    )
    .unwrap();
    let path = orchard::tree::MerklePath::from_parts(
        0,
        [orchard::tree::MerkleHashOrchard::from_bytes(&[2; 32]).unwrap(); 32],
    );
    let anchor = path.root(note.commitment().into());
    let mut spending = zcash_primitives::transaction::builder::Builder::new(
        network(2),
        (TIP + 1).into(),
        zcash_primitives::transaction::builder::BuildConfig::Standard {
            sapling_anchor: None,
            orchard_anchor: None,
            ironwood_anchor: Some(anchor),
            orchard_padding: zcash_primitives::transaction::builder::BundlePadding::DEFAULT,
            ironwood_padding: zcash_primitives::transaction::builder::BundlePadding::DEFAULT,
        },
    );
    type Never = std::convert::Infallible;
    spending
        .propose_version::<Never>(zcash_primitives::transaction::TxVersion::V7)
        .unwrap();
    spending
        .add_ironwood_spend::<Never>(viewing, note, path)
        .unwrap();
    let mut parts = parts(&world, &draft);
    let spent = crate::payment::assemble(spending, ZEC, &mut rng(3)).unwrap();
    let legacy = parts.transparent.take();
    parts.ironwood = spent.ironwood;
    parts.transparent = legacy;
    let parts = parts.with_v7_amounts(
        crate::payment::zatoshis(draft.fee + 4 * ZEC).unwrap(),
        zcash_protocol::value::Zatoshis::ZERO,
    );
    let refusals = world.refusals(&sealed(parts, &world.vault), &payees());
    assert!(refusals
        .iter()
        .any(|refusal| matches!(refusal, Refusal::ShieldedSpend(_))));
}

fn varint(mut value: u64) -> Vec<u8> {
    let mut out = Vec::new();
    while value >= 0x80 {
        out.push((value & 0x7f) as u8 | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
    out
}

fn patched(bytes: &[u8], old: u64, new: u64, wanted: impl Fn(&Pczt) -> bool) -> Vec<u8> {
    let (old, new) = (varint(old), varint(new));
    assert_eq!(old.len(), new.len());
    (0..bytes.len() - old.len())
        .filter(|start| bytes[*start..].starts_with(&old))
        .find_map(|start| {
            let mut edited = bytes.to_vec();
            edited[start..start + new.len()].copy_from_slice(&new);
            Pczt::parse(&edited)
                .is_ok_and(|pczt| wanted(&pczt))
                .then_some(edited)
        })
        .unwrap()
}

#[test]
fn a_stated_shielded_total_that_is_wrong() {
    let world = World::new();
    let draft = honest_draft(&world, &world.coins, &payees(), None);
    let change = draft.home_values[0];
    assert_eq!(draft.home_values, [change; 4]);
    let mut bytes = forge(&world, &draft);
    for position in 0..4 {
        bytes = patched(&bytes, change, change - 1, |pczt| {
            *pczt.transparent().pq_outputs()[position].value() == change - 1
        });
    }
    let bytes = patched(&bytes, 3 * ZEC, 3 * ZEC + 4, |pczt| {
        *pczt.ironwood().value_sum() == (3 * ZEC + 4, true)
    });
    assert_eq!(
        world.refusals(&bytes, &payees()),
        [Refusal::WrongShieldedBalance]
    );
}

fn stripped(strip: impl FnOnce(OrchardRedactor<'_>)) -> Vec<Refusal> {
    let world = World::new();
    let bytes = forge(&world, &honest_draft(&world, &world.coins, &payees(), None));
    let bytes = Redactor::new(Pczt::parse(&bytes).unwrap())
        .unwrap()
        .redact_ironwood_with(strip)
        .finish()
        .serialize()
        .unwrap();
    world.refusals(&bytes, &payees())
}

#[test]
fn a_shielded_amount_nobody_can_check() {
    assert_eq!(
        stripped(|mut bundle| bundle.redact_action(0, |mut one| one.clear_rcv())),
        [Refusal::WrongShieldedBalance]
    );
}

#[test]
fn a_shielded_part_nobody_can_finish() {
    for refusals in [
        stripped(|mut bundle| bundle.clear_bsk()),
        stripped(|mut bundle| bundle.redact_action(1, |mut one| one.clear_spend_witness())),
    ] {
        assert_eq!(refusals, [Refusal::WrongShieldedShape]);
    }
}
