use bip0039::{English, Language};
use zafe_proto::{IdentityPublic, MailboxId};

pub const WORDS: usize = 4;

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

pub fn words(mailbox: &MailboxId, members: &[Shown]) -> String {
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
    words_of(&hash(b"Zafe_SafetyWord2", &refs))
}

pub(crate) fn words_of(h: &[u8; 32]) -> String {
    let bits = u64::from_be_bytes(h[..8].try_into().expect("8 bytes"));
    (0..WORDS)
        .map(|i| English::word_of(((bits >> (64 - 11 * (i + 1))) & 0x7ff) as usize))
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
        let w = words(&mailbox, &set);
        assert_eq!(w.split(' ').count(), WORDS);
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
}
