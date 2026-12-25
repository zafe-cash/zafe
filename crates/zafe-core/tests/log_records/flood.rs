use super::*;
use zafe_core::{
    chain_access::{read_chain, ChainServer, SendError, ServerTip},
    lightwalletd::ServerError,
    net::NetFailure,
};

#[derive(Clone)]
struct Capped {
    chain: TestChain,
    most_bytes: usize,
    fails_above: Option<u32>,
    given: usize,
}

impl Capped {
    fn of(chain: &TestChain) -> Self {
        Self {
            chain: chain.clone(),
            most_bytes: usize::MAX,
            fails_above: None,
            given: 0,
        }
    }
}

impl ChainServer for Capped {
    fn name(&self) -> String {
        self.chain.name()
    }

    async fn tip(&mut self) -> Result<ServerTip, ServerError> {
        self.chain.tip().await
    }

    async fn transactions(
        &mut self,
        address: &str,
        from: u32,
        to: u32,
    ) -> Result<Vec<(u64, Vec<u8>)>, ServerError> {
        if self.fails_above.is_some_and(|height| to > height) {
            return Err(ServerError::Remote {
                failure: NetFailure::Server,
                message: "these blocks can't be read".into(),
            });
        }
        let found = self.chain.transactions(address, from, to).await?;
        let bytes: usize = found.iter().map(|(_, bytes)| bytes.len()).sum();
        match bytes > self.most_bytes {
            true => Err(ServerError::Remote {
                failure: NetFailure::Server,
                message: "the vault's history is too large".into(),
            }),
            false => {
                self.given += found.len();
                Ok(found)
            }
        }
    }

    async fn block_time(&mut self, height: u32) -> Result<u64, ServerError> {
        self.chain.block_time(height).await
    }

    async fn send(&mut self, bytes: &[u8]) -> Result<(), SendError> {
        self.chain.send(bytes).await
    }
}

#[tokio::test]
async fn a_phone_that_read_a_large_history_in_parts_still_reads_it_a_day_later() {
    let world = world((2, 3), 8100, None, &[30 * ZEC]).await;
    let member = &world.members[0];
    let vault = member.material.descriptor.vault().unwrap();
    let network = ZafeNetwork::from_name("regtest").unwrap();
    let birthday = member.material.descriptor.birthday_height;
    let sizes = world
        .chain
        .clone()
        .transactions(&world.address, 0, world.chain.height())
        .await
        .unwrap();
    let mut server = Capped {
        most_bytes: sizes[0].1.len() * 5,
        ..Capped::of(&world.chain)
    };
    let mut answers = Vec::new();
    for round in 0..8u64 {
        let now = NOW + round * 25 * 400;
        let read = read_chain(
            &mut server,
            network,
            &[&vault],
            birthday,
            &member.files,
            now,
        )
        .await;
        world.chain.fund(&world.address, &[ZEC / 10]);
        world.chain.mine(399);
        world
            .chain
            .set(|node| node.later_secs = (round + 1) * 25 * 400);
        answers.push(
            read.map(|view| view.history.coins.len())
                .map_err(|e| e.to_string()),
        );
    }
    let now = NOW + 8 * 25 * 400 + 24 * 3600;
    world.chain.mine(DAY);
    world
        .chain
        .set(|node| node.later_secs = 8 * 25 * 400 + 24 * 3600);
    let after = read_chain(
        &mut server,
        network,
        &[&vault],
        birthday,
        &member.files,
        now,
    )
    .await
    .map(|view| view.history.coins.len());
    assert!(
        after.is_ok(),
        "in parts: {answers:?}; a day later: {after:?}"
    );
}

async fn read_at(
    member: &Member,
    server: &mut Capped,
    files: &VaultFiles,
    now: u64,
) -> Result<zafe_core::chain_access::ChainView, zafe_core::chain_access::ChainError> {
    let vault = member.material.descriptor.vault().unwrap();
    let network = ZafeNetwork::from_name("regtest").unwrap();
    let birthday = member.material.descriptor.birthday_height;
    read_chain(server, network, &[&vault], birthday, files, now).await
}

#[tokio::test]
async fn a_phone_keeps_its_history_when_new_blocks_cant_be_read() {
    let world = world((2, 3), 8101, None, &[30 * ZEC]).await;
    let member = &world.members[0];
    let mut server = Capped::of(&world.chain);
    let known = read_at(member, &mut server, &member.files, NOW)
        .await
        .unwrap();
    assert_eq!(known.read_to, world.chain.height());
    server.fails_above = Some(known.read_to + 50);
    world.chain.fund(&world.address, &[ZEC]);
    world.chain.mine(200);
    for later in [600, 2 * 24 * 3600, 5 * 24 * 3600] {
        world.chain.set(|node| node.later_secs = later);
        let view = read_at(member, &mut server, &member.files, NOW + later)
            .await
            .unwrap();
        assert_eq!(view.tip.height, world.chain.height());
        assert_eq!(view.read_to, known.read_to + 50);
        assert!(view.surely_reached <= view.read_to);
        assert_eq!(view.history.coins.len(), 2);
        let is_said = view.unchecked.is_some_and(|check| check.since_secs == NOW);
        assert_eq!(is_said, later > 4 * 24 * 3600);
    }
    server.fails_above = None;
    let view = read_at(member, &mut server, &member.files, NOW + 5 * 24 * 3600)
        .await
        .unwrap();
    assert_eq!(view.read_to, world.chain.height());
    assert_eq!(view.unchecked, None);
}

#[tokio::test]
async fn a_new_phone_goes_on_where_it_stopped() {
    let world = world((2, 3), 8102, None, &[ZEC; 6]).await;
    world.chain.mine(500);
    let middle = world.chain.height();
    world.chain.fund(&world.address, &[ZEC; 2]);
    world.chain.mine(500);
    let member = &world.members[0];
    let mut server = Capped {
        fails_above: Some(middle),
        ..Capped::of(&world.chain)
    };
    let fresh = VaultFiles::new(
        member.dir.path().join("fresh"),
        FileKey::derive(&[1; 32], &[1; 16]),
    );
    assert!(read_at(member, &mut server, &fresh, NOW).await.is_err());
    assert_eq!(server.given, 6);
    server.fails_above = None;
    let view = read_at(member, &mut server, &fresh, NOW).await.unwrap();
    assert_eq!((view.history.coins.len(), server.given), (8, 8));
}

#[tokio::test]
async fn a_history_that_stops_adding_up_leaves_the_old_one() {
    let world = world((2, 3), 8103, None, &[30 * ZEC]).await;
    let member = &world.members[0];
    let mut server = Capped::of(&world.chain);
    let known = read_at(member, &mut server, &member.files, NOW)
        .await
        .unwrap();
    world.chain.mine(10);
    world.chain.set(|node| node.shift = 1_000);
    let view = read_at(member, &mut server, &member.files, NOW)
        .await
        .unwrap();
    assert_eq!(view.history, known.history);
    assert_eq!(view.surely_reached, known.read_to);
    let told = view.unchecked.unwrap();
    assert!(told.stopped_by.is_some() && told.since_secs == NOW);
}

#[tokio::test]
async fn one_unreadable_kept_file_stops_no_cancel() {
    let mut world = world((2, 3), 8104, Some(policy()), &[30 * ZEC]).await;
    let payment = world.members[0].pay(25 * ZEC).await.unwrap();
    world.members[1].approve(payment).await.unwrap();
    for member in &world.members {
        let kept = member
            .files
            .path()
            .join(zafe_core::state_dir::READY_PAYMENTS);
        std::fs::create_dir_all(&kept).unwrap();
        for entry in std::fs::read_dir(&kept).unwrap() {
            std::fs::write(entry.unwrap().path(), b"not a payment").unwrap();
        }
        std::fs::write(kept.join(hex::encode([7; 32])), b"nor this").unwrap();
    }
    world.members[2]
        .at(async |desk| desk.cancel(&payment, &mut rng()).await)
        .await
        .unwrap()
        .unwrap();
    for member in &mut world.members {
        member.sync().await;
    }
    world.chain.mine(1);
    assert!(matches!(
        world.members[1].payment(payment).await,
        PaymentStatus::CoinsSpentElsewhere { .. }
    ));
}
