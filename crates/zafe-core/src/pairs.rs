use std::path::Path;

use crate::{
    node::{NodeError, MAX_MEMBERS},
    state_dir,
};

pub const MOST_PAIRS: usize = 256;
pub const USUAL_PAIRS: usize = 2 * MAX_MEMBERS as usize;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Crowd {
    #[default]
    Usual,
    Unusual,
    Full,
}

pub(crate) fn has_started(pair_dir: &Path) -> bool {
    pair_dir.join(state_dir::SAFETY_PIN).exists()
}

fn started(dir: &Path) -> Result<usize, NodeError> {
    let failed = |error: std::io::Error| NodeError::Io(error.to_string());
    let pairs = match std::fs::read_dir(dir.join(state_dir::PAIRS)) {
        Ok(pairs) => pairs,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(0),
        Err(error) => return Err(failed(error)),
    };
    let mut count = 0;
    for pair in pairs {
        if has_started(&pair.map_err(failed)?.path()) {
            count += 1;
        }
    }
    Ok(count)
}

pub(crate) fn has_room(dir: &Path) -> Result<bool, NodeError> {
    Ok(started(dir)? < MOST_PAIRS)
}

pub fn crowd(dir: &Path) -> Result<Crowd, NodeError> {
    Ok(match started(dir)? {
        count if count >= MOST_PAIRS => Crowd::Full,
        count if count > USUAL_PAIRS => Crowd::Unusual,
        _ => Crowd::Usual,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn start(dir: &Path, count: usize) {
        for pair in 0..count {
            let pair = dir.join(state_dir::PAIRS).join(pair.to_string());
            std::fs::create_dir_all(&pair).unwrap();
            std::fs::write(pair.join(state_dir::SAFETY_PIN), []).unwrap();
        }
    }

    #[test]
    fn only_pairs_this_phone_revealed_to_count() {
        let dir = tempfile::tempdir().unwrap();
        assert_eq!(crowd(dir.path()).unwrap(), Crowd::Usual);
        for quiet in 0..=MOST_PAIRS {
            let pair = dir.path().join(state_dir::PAIRS).join(format!("q{quiet}"));
            std::fs::create_dir_all(pair).unwrap();
        }
        start(dir.path(), USUAL_PAIRS);
        assert_eq!(crowd(dir.path()).unwrap(), Crowd::Usual);
        start(dir.path(), USUAL_PAIRS + 1);
        assert_eq!(crowd(dir.path()).unwrap(), Crowd::Unusual);
        start(dir.path(), MOST_PAIRS - 1);
        assert!(has_room(dir.path()).unwrap());
        start(dir.path(), MOST_PAIRS);
        assert_eq!(crowd(dir.path()).unwrap(), Crowd::Full);
        assert!(!has_room(dir.path()).unwrap());
    }
}
