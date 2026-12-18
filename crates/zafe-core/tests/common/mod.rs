pub mod relay_vault;

use std::collections::BTreeMap;

use rand::rngs::StdRng;
use reddsa::frost::redpallas::{keys::dkg, Identifier};
use zafe_core::keygen::{member_identifier, KeygenOutput, KeygenParams, Round1, SkContribution};

pub fn params(t: u16, n: u16) -> KeygenParams {
    KeygenParams::new([0x5a; 16], t, n).unwrap()
}

pub fn identifiers(params: &KeygenParams) -> Vec<Identifier> {
    (0..params.max_signers)
        .map(|i| member_identifier(&[i as u8 + 1; 32], &params.vault_id).unwrap())
        .collect()
}

pub fn run_keygen(params: KeygenParams, rng: &mut StdRng) -> Vec<(Identifier, KeygenOutput)> {
    let ids = identifiers(&params);

    let round1: Vec<Round1> = ids
        .iter()
        .map(|id| Round1::start(params, *id, rng).unwrap())
        .collect();
    let broadcast: BTreeMap<Identifier, dkg::round1::Package> = round1
        .iter()
        .map(|r| (r.identifier(), r.package().clone()))
        .collect();

    let mut round2 = Vec::new();
    let mut sealed: BTreeMap<(Identifier, Identifier), dkg::round2::Package> = BTreeMap::new();
    for r1 in round1 {
        let me = r1.identifier();
        let others = broadcast
            .iter()
            .filter(|(id, _)| **id != me)
            .map(|(i, p)| (*i, p.clone()))
            .collect();
        let (r2, outgoing) = r1.advance(others).unwrap();
        for (to, pkg) in outgoing {
            sealed.insert((me, to), pkg);
        }
        round2.push((me, r2));
    }

    let echoes: Vec<[u8; 32]> = round2.iter().map(|(_, r2)| r2.echo()).collect();
    assert!(echoes.windows(2).all(|w| w[0] == w[1]), "echo mismatch");

    let dkg_results: Vec<_> = round2
        .into_iter()
        .map(|(me, r2)| {
            let received = sealed
                .iter()
                .filter(|((_, to), _)| *to == me)
                .map(|((from, _), pkg)| (*from, pkg.clone()))
                .collect();
            (me, r2.finish(received).unwrap())
        })
        .collect();

    let contributions: BTreeMap<Identifier, SkContribution> = ids
        .iter()
        .map(|id| (*id, SkContribution::generate(rng)))
        .collect();

    dkg_results
        .into_iter()
        .map(|(me, res)| (me, res.finish(&contributions).unwrap()))
        .collect()
}

use std::sync::OnceLock;

use orchard::{
    builder::BundleType,
    bundle::BundleVersion,
    circuit::{OrchardCircuitVersion, ProvingKey, VerifyingKey},
    keys::{FullViewingKey, OutgoingViewingKey, Scope, SpendingKey},
    note::Note,
    note_encryption::IronwoodDomain,
    tree::{MerkleHashOrchard, MerklePath},
    Address, Anchor,
};
use pczt::{
    roles::{creator::Creator, io_finalizer::IoFinalizer},
    Pczt,
};
use shardtree::{store::memory::MemoryShardStore, ShardTree};
use zcash_note_encryption::try_note_decryption;
use zcash_primitives::transaction::{
    builder::{BuildConfig, Builder, BundlePadding, PcztResult},
    fees::zip317,
};
use zcash_protocol::{
    consensus::{BlockHeight, BranchId},
    local_consensus::LocalNetwork,
    memo::{Memo, MemoBytes},
    value::Zatoshis,
};

pub const TARGET_HEIGHT: u32 = 10_000_000;

pub fn proving_key() -> &'static ProvingKey {
    static PK: OnceLock<ProvingKey> = OnceLock::new();
    PK.get_or_init(|| ProvingKey::build(OrchardCircuitVersion::PostNu6_3))
}

pub fn verifying_key() -> &'static VerifyingKey {
    static VK: OnceLock<VerifyingKey> = OnceLock::new();
    VK.get_or_init(|| VerifyingKey::build(OrchardCircuitVersion::PostNu6_3))
}

pub fn nu6_3_network() -> LocalNetwork {
    use zcash_protocol::consensus::NetworkUpgrade as Nu;
    let steps = [
        Nu::Overwinter,
        Nu::Sapling,
        Nu::Blossom,
        Nu::Heartwood,
        Nu::Canopy,
        Nu::Nu5,
        Nu::Nu6,
        Nu::Nu6_1,
        Nu::Nu6_2,
        Nu::Nu6_3,
    ]
    .into_iter()
    .zip(1..)
    .map(|(nu, h)| (nu, BlockHeight::from_u32(h)))
    .collect::<Vec<_>>();
    LocalNetwork::new(&steps).unwrap()
}

pub fn branch_id() -> u32 {
    BranchId::for_height(&nu6_3_network(), BlockHeight::from_u32(TARGET_HEIGHT)).into()
}

pub fn outside_address(seed: u8) -> Address {
    FullViewingKey::from(&SpendingKey::from_bytes([seed; 32]).unwrap())
        .address_at(0u32, Scope::External)
}

pub fn receive_ironwood_note(fvk: &FullViewingKey, recipient: Address, value: u64) -> Note {
    let version = BundleVersion::ironwood_v3();
    let mut builder = orchard::builder::Builder::new(
        BundleType::DEFAULT,
        version,
        version.default_flags(),
        Anchor::empty_tree(),
    )
    .unwrap();
    builder
        .add_output(
            None,
            recipient,
            orchard::value::NoteValue::from_raw(value),
            Memo::Empty.encode().into_bytes(),
        )
        .unwrap();
    let (bundle, meta) = builder
        .build::<i64>(&mut zafe_core::zrng::zrng())
        .unwrap()
        .unwrap();
    let action = &bundle.actions()[meta.output_action_index(0).unwrap()];
    let ivk = fvk.to_ivk(Scope::External).prepare();
    let (note, _, _) =
        try_note_decryption(&IronwoodDomain::for_action(action), &ivk, action).unwrap();
    note
}

pub fn witness(note: &Note) -> (Anchor, MerklePath) {
    let cmx: orchard::note::ExtractedNoteCommitment = note.commitment().into();
    let leaf = MerkleHashOrchard::from_cmx(&cmx);
    let mut tree =
        ShardTree::<_, 32, 16>::new(MemoryShardStore::<MerkleHashOrchard, u32>::empty(), 100);
    tree.append(leaf, incrementalmerkletree::Retention::Marked)
        .unwrap();
    tree.checkpoint(9_999_999).unwrap();
    let path = tree
        .witness_at_checkpoint_depth(0.into(), 0)
        .unwrap()
        .unwrap();
    (path.root(leaf).into(), path.into())
}

pub struct Out {
    pub ovk: Option<OutgoingViewingKey>,
    pub recipient: Address,
    pub value: u64,
    pub memo: MemoBytes,
}

pub fn build_pczt(
    spend_fvk: &FullViewingKey,
    note: Note,
    path: MerklePath,
    anchor: Anchor,
    outputs: Vec<Out>,
) -> Pczt {
    build_pczt_with_fee(spend_fvk, note, path, anchor, outputs, None)
}

pub fn build_pczt_with_fee(
    spend_fvk: &FullViewingKey,
    note: Note,
    path: MerklePath,
    anchor: Anchor,
    outputs: Vec<Out>,
    fixed_fee: Option<u64>,
) -> Pczt {
    build_pczt_custom(
        spend_fvk,
        vec![(note, path)],
        anchor,
        outputs,
        fixed_fee,
        BundlePadding::DEFAULT,
    )
}

pub fn witness_all(notes: &[Note]) -> (Anchor, Vec<MerklePath>) {
    let mut tree =
        ShardTree::<_, 32, 16>::new(MemoryShardStore::<MerkleHashOrchard, u32>::empty(), 100);
    let leaves: Vec<MerkleHashOrchard> = notes
        .iter()
        .map(|note| {
            let cmx: orchard::note::ExtractedNoteCommitment = note.commitment().into();
            MerkleHashOrchard::from_cmx(&cmx)
        })
        .collect();
    for leaf in &leaves {
        tree.append(*leaf, incrementalmerkletree::Retention::Marked)
            .unwrap();
    }
    tree.checkpoint(9_999_999).unwrap();
    let mut anchor = None;
    let paths = leaves
        .iter()
        .enumerate()
        .map(|(i, leaf)| {
            let path = tree
                .witness_at_checkpoint_depth((i as u64).into(), 0)
                .unwrap()
                .unwrap();
            anchor = Some(Anchor::from(path.root(*leaf)));
            path.into()
        })
        .collect();
    (anchor.unwrap(), paths)
}

pub fn build_pczt_custom(
    spend_fvk: &FullViewingKey,
    spends: Vec<(Note, MerklePath)>,
    anchor: Anchor,
    outputs: Vec<Out>,
    fixed_fee: Option<u64>,
    ironwood_padding: BundlePadding,
) -> Pczt {
    IoFinalizer::new(build_pczt_unfinalized(
        spend_fvk,
        spends,
        anchor,
        outputs,
        fixed_fee,
        ironwood_padding,
    ))
    .finalize_io(zafe_core::zrng::zrng())
    .unwrap()
}

pub fn build_pczt_unfinalized(
    spend_fvk: &FullViewingKey,
    spends: Vec<(Note, MerklePath)>,
    anchor: Anchor,
    outputs: Vec<Out>,
    fixed_fee: Option<u64>,
    ironwood_padding: BundlePadding,
) -> Pczt {
    build_pczt_on(
        nu6_3_network(),
        spend_fvk,
        spends,
        anchor,
        outputs,
        fixed_fee,
        ironwood_padding,
    )
}

pub fn build_pczt_on(
    network: LocalNetwork,
    spend_fvk: &FullViewingKey,
    spends: Vec<(Note, MerklePath)>,
    anchor: Anchor,
    outputs: Vec<Out>,
    fixed_fee: Option<u64>,
    ironwood_padding: BundlePadding,
) -> Pczt {
    use zcash_primitives::transaction::fees::fixed;

    let mut builder = Builder::new(
        network,
        TARGET_HEIGHT.into(),
        BuildConfig::Standard {
            sapling_anchor: None,
            orchard_anchor: None,
            ironwood_anchor: Some(anchor),
            orchard_padding: BundlePadding::DEFAULT,
            ironwood_padding,
        },
    );
    for (note, path) in spends {
        builder
            .add_ironwood_spend::<zip317::FeeRule>(spend_fvk.clone(), note, path)
            .unwrap();
    }
    for out in outputs {
        builder
            .add_ironwood_output::<zip317::FeeRule>(
                out.ovk,
                out.recipient,
                Zatoshis::const_from_u64(out.value),
                out.memo,
            )
            .unwrap();
    }
    let PcztResult { pczt_parts, .. } = match fixed_fee {
        None => builder
            .build_for_pczt(zafe_core::zrng::zrng(), &zip317::FeeRule::standard())
            .unwrap(),
        Some(fee) => builder
            .build_for_pczt(
                zafe_core::zrng::zrng(),
                &fixed::FeeRule::non_standard(Zatoshis::const_from_u64(fee)),
            )
            .unwrap(),
    };
    Creator::build_from_parts(pczt_parts).unwrap()
}

pub fn expectations(payments: Vec<zafe_core::verify::Payment>) -> zafe_core::verify::Expectations {
    zafe_core::verify::Expectations {
        payments,
        consensus_branch_id: branch_id(),
        tip_height: TARGET_HEIGHT - 1,
        max_expiry_delta: 100,
        marginal_fee_zat: zafe_core::wallet::marginal_fee(&nu6_3_network(), TARGET_HEIGHT - 1),
    }
}
