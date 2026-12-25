use bip0039::{English, Language};
use zafe_proto::{IdentityPublic, MailboxId};

pub const SETUP_WORDS: usize = 4;
pub const LINK_WORDS: usize = 4;
pub const PAIR_WORDS: usize = 6;
const BITS_PER_WORD: usize = 11;

fn hash(personal: &[u8; 16], parts: &[&[u8]]) -> [u8; 32] {
    let mut state = blake2b_simd::Params::new()
        .hash_length(32)
        .personal(personal)
        .to_state();
    for p in parts {
        state.update(p);
    }
    state.finalize().as_bytes().try_into().expect("32 bytes")
}

pub fn commitment(
    mailbox: &MailboxId,
    sig_pk: &[u8; 32],
    secret: &[u8; 32],
    bound: &[u8; 32],
) -> [u8; 32] {
    hash(b"Zafe_SasCommit2_", &[mailbox, sig_pk, secret, bound])
}

pub fn bound(terms: &[u8], pq_key: &[u8; 32], key_record: &[u8; 32]) -> [u8; 32] {
    hash(b"Zafe_SasBound___", &[pq_key, key_record, terms])
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Shown {
    pub identity: IdentityPublic,
    pub secret: [u8; 32],
    pub bound: [u8; 32],
}

pub fn words(mailbox: &MailboxId, members: &[Shown], count: usize) -> String {
    let mut sorted: Vec<&Shown> = members.iter().collect();
    sorted.sort_by_key(|m| m.identity);
    let mut parts: Vec<Vec<u8>> = vec![
        mailbox.to_vec(),
        (sorted.len() as u32).to_le_bytes().to_vec(),
    ];
    for member in sorted {
        parts.push(member.identity.fingerprint().to_vec());
        parts.push(member.secret.to_vec());
        parts.push(member.bound.to_vec());
    }
    let refs: Vec<&[u8]> = parts.iter().map(Vec::as_slice).collect();
    words_of(&hash(b"Zafe_SafetyWord2", &refs), count)
}

pub(crate) fn words_of(h: &[u8; 32], count: usize) -> String {
    let bits = u128::from_be_bytes(h[..16].try_into().expect("16 bytes"));
    let last = u128::BITS as usize - BITS_PER_WORD;
    (0..count)
        .map(|i| English::word_of(((bits >> (last - BITS_PER_WORD * i)) & 0x7ff) as usize))
        .collect::<Vec<_>>()
        .join(" ")
}

pub fn normalize(words: &str) -> String {
    words
        .split_whitespace()
        .map(str::to_lowercase)
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod tests {
    use rand::{rngs::StdRng, RngCore, SeedableRng};
    use zafe_proto::Identity;

    use super::*;

    #[test]
    fn words_cover_every_member_and_value() {
        let mut rng = StdRng::seed_from_u64(1);
        let ids: Vec<Identity> = (0..3).map(|_| Identity::generate(&mut rng)).collect();
        let mailbox = [7; 16];
        let set: Vec<_> = ids
            .iter()
            .map(|i| {
                let mut value = [0; 32];
                rng.fill_bytes(&mut value);
                Shown {
                    identity: *i.public(),
                    secret: value,
                    bound: [4; 32],
                }
            })
            .collect();
        for count in [SETUP_WORDS, PAIR_WORDS] {
            assert_eq!(words(&mailbox, &set, count).split(' ').count(), count);
        }
        let words = |mailbox: &MailboxId, set: &[Shown]| words(mailbox, set, PAIR_WORDS);
        let w = words(&mailbox, &set);
        let mut reversed = set.clone();
        reversed.reverse();
        assert_eq!(w, words(&mailbox, &reversed), "order-independent");
        let mut other_value = set.clone();
        other_value[1].secret[0] ^= 1;
        assert_ne!(w, words(&mailbox, &other_value));
        let mut other_keys = set.clone();
        other_keys[1].bound[0] ^= 1;
        assert_ne!(w, words(&mailbox, &other_keys));
        assert_ne!(w, words(&[0; 16], &set), "bound to the vault");
        assert_eq!(
            normalize("  Apple  BANANA\tcat dog "),
            "apple banana cat dog"
        );
    }

    #[test]
    fn every_word_takes_its_own_bits() {
        let plain = [0; 32];
        let same = words_of(&plain, PAIR_WORDS);
        for word in 0..PAIR_WORDS {
            let bit = word * BITS_PER_WORD;
            let mut other = plain;
            other[bit / 8] |= 0x80 >> (bit % 8);
            let other = words_of(&other, PAIR_WORDS);
            let changed: Vec<usize> = same
                .split(' ')
                .zip(other.split(' '))
                .enumerate()
                .filter(|(_, (before, after))| before != after)
                .map(|(place, _)| place)
                .collect();
            assert_eq!(changed, [word]);
        }
    }
}
