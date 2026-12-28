use std::{
    sync::Arc,
    time::{Duration, Instant},
};

const RECENT: Duration = Duration::from_secs(30);

pub(crate) struct KeptRead<T> {
    began: Instant,
    ended: Instant,
    server: String,
    seen: Arc<T>,
}

impl<T> KeptRead<T> {
    pub fn ended_now(began: Instant, server: &str, seen: Arc<T>) -> Self {
        Self {
            began,
            ended: Instant::now(),
            server: server.to_owned(),
            seen,
        }
    }

    pub fn for_asker(&self, asked: Instant, server: &str) -> Option<Arc<T>> {
        (self.began >= asked && self.server == server).then(|| self.seen.clone())
    }

    pub fn if_recent(&self) -> Option<Arc<T>> {
        (self.ended.elapsed() < RECENT).then(|| self.seen.clone())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HERE: &str = "https://here";

    #[test]
    fn a_read_answers_only_those_who_asked_before_it_began() {
        let before = Instant::now();
        let began = before + Duration::from_millis(1);
        let after = began + Duration::from_millis(1);
        let read = KeptRead::ended_now(began, HERE, Arc::new(7));
        assert_eq!(read.for_asker(before, HERE).as_deref(), Some(&7));
        assert_eq!(read.for_asker(after, HERE), None);
    }

    #[test]
    fn a_read_from_one_server_never_answers_for_another() {
        let asked = Instant::now();
        let read = KeptRead::ended_now(asked, HERE, Arc::new(7));
        assert_eq!(read.for_asker(asked, "https://there"), None);
    }
}
