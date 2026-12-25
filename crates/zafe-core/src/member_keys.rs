use std::{
    collections::HashMap,
    sync::{Mutex, OnceLock},
};

use serde::{de::Error, Deserialize, Deserializer, Serialize, Serializer};
use zafe_bonsai::{
    keys::{KeyError, MemberId, MemberKey, MemberSeed, PUBLIC_KEY_BYTES},
    rules::{Delay, Period, Rules},
};
use zafe_proto::Identity;
use zcash_protocol::consensus::NetworkType;

const PERSONAL_SEED: &[u8; 16] = b"Zafe_MemberSeed_";
const PERSONAL_RECORD: &[u8; 16] = b"Zafe_KeyRecord__";

pub fn member_seed(identity: &Identity) -> MemberSeed {
    MemberSeed::new(seed_bytes(identity))
}

fn seed_bytes(identity: &Identity) -> [u8; 64] {
    let seeds = identity.seeds();
    let hash = blake2b_simd::Params::new()
        .hash_length(64)
        .personal(PERSONAL_SEED)
        .to_state()
        .update(&seeds.sig_seed)
        .update(&seeds.enc_seed)
        .finalize();
    let mut seed = [0u8; 64];
    seed.copy_from_slice(hash.as_bytes());
    seed
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct WireKey(pub MemberId);

impl core::fmt::Debug for WireKey {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        write!(f, "WireKey({})", hex::encode(&self.0[..4]))
    }
}

impl Serialize for WireKey {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        self.0.as_slice().serialize(serializer)
    }
}

impl<'de> Deserialize<'de> for WireKey {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let bytes = Vec::<u8>::deserialize(deserializer)?;
        <[u8; PUBLIC_KEY_BYTES]>::try_from(bytes)
            .map(Self)
            .map_err(|_| D::Error::custom("a member key has 40 bytes"))
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct KeyRecord {
    pub seed_fingerprint: [u8; 32],
    pub set: u32,
    pub key: WireKey,
    pub ahead: Vec<WireKey>,
}

impl KeyRecord {
    pub fn of(me: &Identity, network: NetworkType, set: u32) -> Result<Self, KeyError> {
        type Known = HashMap<([u8; 32], u32, u32), KeyRecord>;
        static KNOWN: OnceLock<Mutex<Known>> = OnceLock::new();
        use zcash_protocol::consensus::NetworkConstants;
        let known = KNOWN.get_or_init(Default::default);
        let name = (me.public().sig_pk, network.coin_type(), set);
        if let Some(record) = known.lock().expect("not poisoned").get(&name) {
            return Ok(record.clone());
        }
        let seed = member_seed(me);
        let own = seed.member_key(network, set)?;
        let record = Self {
            seed_fingerprint: own.seed_fingerprint,
            set,
            key: WireKey(own.public_key),
            ahead: seed
                .keys_ahead(network, set)?
                .iter()
                .map(|key| WireKey(key.public_key))
                .collect(),
        };
        known
            .lock()
            .expect("not poisoned")
            .insert(name, record.clone());
        Ok(record)
    }

    pub fn member_key(&self) -> MemberKey {
        MemberKey {
            seed_fingerprint: self.seed_fingerprint,
            set: self.set,
            public_key: self.key.0,
        }
    }

    pub fn keys_ahead(&self) -> Option<Vec<MemberKey>> {
        (1u32..)
            .zip(&self.ahead)
            .map(|(step, key)| {
                Some(MemberKey {
                    seed_fingerprint: self.seed_fingerprint,
                    set: self.set.checked_add(step)?,
                    public_key: key.0,
                })
            })
            .collect()
    }

    pub fn hash(&self) -> [u8; 32] {
        let mut state = blake2b_simd::Params::new()
            .hash_length(32)
            .personal(PERSONAL_RECORD)
            .to_state();
        state.update(&self.seed_fingerprint);
        state.update(&self.set.to_le_bytes());
        state.update(&self.key.0);
        for key in &self.ahead {
            state.update(&key.0);
        }
        state.finalize().as_bytes().try_into().expect("32 bytes")
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PolicyTerms {
    pub limit: u64,
    pub period_days: u8,
    pub delay_days: u8,
}

impl PolicyTerms {
    pub fn rules(&self) -> Option<Rules> {
        Some(Rules {
            limit: self.limit,
            period: Period::from_days(self.period_days)?,
            delay: Delay::from_days(self.delay_days)?,
        })
    }
}

impl From<Rules> for PolicyTerms {
    fn from(rules: Rules) -> Self {
        Self {
            limit: rules.limit,
            period_days: rules.period.days(),
            delay_days: rules.delay.days(),
        }
    }
}

#[cfg(test)]
mod tests {
    use rand::{rngs::StdRng, SeedableRng};
    use zafe_proto::version::{self, Format};

    use super::*;

    #[test]
    fn the_member_seed_follows_from_the_identity_and_is_pinned() {
        use zafe_proto::IdentitySeeds;
        let identity = |sig, enc| {
            Identity::from_seeds(IdentitySeeds {
                sig_seed: [sig; 32],
                enc_seed: [enc; 32],
            })
        };
        let one = member_seed(&identity(1, 2)).fingerprint();
        assert_eq!(one, member_seed(&identity(1, 2)).fingerprint());
        assert_ne!(one, member_seed(&identity(2, 1)).fingerprint());
        assert_eq!(
            hex::encode(one),
            "a6c61c4af12ca48a0d4a14c0680bfce2769032bf2d3a690a8b41977a862bc065"
        );
    }

    #[test]
    fn the_member_seed_and_keys_are_the_ones_python_computes() {
        use serde_json::Value;
        use zafe_proto::IdentitySeeds;
        const VECTORS: &str = include_str!("../../zafe-bonsai/tests/vectors/bonsai.json");
        let vectors: Value = serde_json::from_str(VECTORS).unwrap();
        let cases = vectors["member_seeds"].as_array().unwrap();
        assert_eq!(cases.len(), 4);
        for case in cases {
            let text = |name: &str| case[name].as_str().unwrap();
            let bytes = |name| hex::decode(text(name)).unwrap().try_into().unwrap();
            let me = Identity::from_seeds(IdentitySeeds {
                sig_seed: bytes("sig_seed"),
                enc_seed: bytes("enc_seed"),
            });
            let network = match text("network") {
                "main" => NetworkType::Main,
                _ => NetworkType::Test,
            };
            let set = case["set"].as_u64().unwrap().try_into().unwrap();
            let record = KeyRecord::of(&me, network, set).unwrap();
            assert_eq!(hex::encode(seed_bytes(&me)), text("seed"));
            assert_eq!(hex::encode(record.seed_fingerprint), text("fingerprint"));
            assert_eq!(hex::encode(record.key.0), text("public_key"));
            assert_eq!(hex::encode(record.ahead[0].0), text("next_public_key"));
        }
    }

    #[test]
    fn a_key_record_survives_the_wire_and_its_hash_covers_every_key() {
        let me = Identity::generate(&mut StdRng::seed_from_u64(1));
        let record = KeyRecord::of(&me, NetworkType::Regtest, 0).unwrap();
        assert_eq!(record.ahead.len(), 20);
        let bytes = version::encode(Format::SetupMessage, &record).unwrap();
        let back: KeyRecord = version::decode(Format::SetupMessage, &bytes).unwrap();
        assert_eq!(back, record);
        let mut other = record.clone();
        other.ahead[19].0[39] ^= 1;
        assert_ne!(other.hash(), record.hash());
        other = record.clone();
        other.key.0[0] ^= 1;
        assert_ne!(other.hash(), record.hash());
        other = record.clone();
        other.set = 1;
        assert_ne!(other.hash(), record.hash());
        assert_eq!(record.keys_ahead().unwrap()[0].set, 1);
    }

    #[test]
    fn unknown_policy_values_are_refused() {
        let terms = |period_days, delay_days| PolicyTerms {
            limit: 1,
            period_days,
            delay_days,
        };
        assert!(terms(7, 1).rules().is_some());
        assert_eq!(terms(8, 1).rules(), None);
        assert_eq!(terms(7, 2).rules(), None);
    }
}
