pub mod common;

#[path = "paid_twice/adapter.rs"]
mod adapter;
#[path = "paid_twice/ending.rs"]
mod ending;
#[path = "paid_twice/story.rs"]
mod story;

use std::{collections::BTreeMap, time::Instant};

use futures::StreamExt;
use story::{live_through, Hole, Plan, Told};

const SEEDS: u64 = 12;
const STORIES_AT_ONCE: usize = 3;
const MOST_SHRUNK: usize = 6;

fn number(name: &str) -> Option<u64> {
    std::env::var(name).ok()?.parse().ok()
}

async fn tell(plan: &Plan) -> Told {
    let plan = plan.clone();
    tokio::spawn(async move { live_through(&plan).await })
        .await
        .unwrap()
}

async fn shrink(mut plan: Plan, hole: Hole) -> Plan {
    let mut position = plan.steps.len();
    while position > 0 {
        position -= 1;
        let mut shorter = plan.clone();
        shorter.steps.remove(position);
        let is_still_broken = tell(&shorter)
            .await
            .broken
            .iter()
            .any(|one| one.hole == hole);
        if is_still_broken {
            plan = shorter;
        }
    }
    plan
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore = "today's code still has the holes of review 15, docs/tracker.md"]
async fn whatever_dishonest_members_do_nobody_is_paid_twice() {
    let first = number("ZAFE_TWICE_FIRST_SEED").unwrap_or(0);
    let count = number("ZAFE_TWICE_SEEDS").unwrap_or(SEEDS);
    let at_once = number("ZAFE_TWICE_AT_ONCE").map_or(STORIES_AT_ONCE, |one| one as usize);
    let tells_all = number("ZAFE_TWICE_TELL_ALL").is_some();
    let started = Instant::now();
    let mut told = futures::stream::iter(first..first + count)
        .map(|seed| async move {
            let plan = Plan::of(seed);
            let told = tell(&plan).await;
            (plan, told)
        })
        .buffer_unordered(at_once);
    let mut found: BTreeMap<Hole, Vec<Plan>> = BTreeMap::new();
    let mut every = Vec::new();
    while let Some((plan, Told { broken, lines })) = told.next().await {
        println!("seed {}", plan.seed);
        if tells_all {
            println!("  {:?}", plan.shape);
            println!("    {}", lines.join("\n    "));
        }
        for one in &broken {
            println!("  {:?}: {}", one.hole, one.why);
        }
        let mut holes: Vec<Hole> = broken.iter().map(|one| one.hole).collect();
        holes.sort_unstable();
        holes.dedup();
        for hole in holes {
            every.push((plan.seed, hole));
            found.entry(hole).or_default().push(plan.clone());
        }
    }
    let minutes = started.elapsed().as_secs_f64() / 60.0;
    println!("{count} seeds, {:.1} a minute", count as f64 / minutes);
    let shrinks = number("ZAFE_TWICE_SHRINK").map_or(MOST_SHRUNK, |one| one as usize);
    for (hole, plans) in &found {
        println!("{hole:?}: {} seeds", plans.len());
        for plan in plans.iter().take(shrinks) {
            let short = shrink(plan.clone(), *hole).await;
            println!("  seed {} {:?}", short.seed, short.shape);
            println!("    {}", tell(&short).await.lines.join("\n    "));
        }
    }
    assert!(every.is_empty(), "{every:?}");
}
