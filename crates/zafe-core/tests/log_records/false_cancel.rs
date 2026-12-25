pub(crate) fn varint(mut value: u64) -> Vec<u8> {
    let mut out = Vec::new();
    while value >= 0x80 {
        out.push(value as u8 | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
    out
}

pub(crate) fn with_another_fee(cancel: &[u8]) -> Vec<u8> {
    let bundle = zafe_bonsai::Pczt::parse(cancel).unwrap();
    let returned = *bundle.transparent().pq_outputs()[0].value();
    let fee = *bundle.transparent().pq_inputs()[0].value() - returned;
    let places = |bytes: &[u8], value: u64| -> Vec<usize> {
        let wanted = varint(value);
        (0..bytes.len())
            .filter(|at| bytes[*at..].starts_with(&wanted))
            .collect()
    };
    let write = |bytes: &mut [u8], at: usize, value: u64| {
        let new = varint(value);
        bytes[at..at + new.len()].copy_from_slice(&new);
    };
    let mut less = cancel.to_vec();
    write(&mut less, places(cancel, returned)[0], returned - 1000);
    places(cancel, fee)
        .into_iter()
        .map(|at| {
            let mut changed = less.clone();
            write(&mut changed, at, fee + 1000);
            changed
        })
        .find(|changed| zafe_bonsai::Pczt::parse(changed).is_ok_and(|pczt| pczt.txid().is_ok()))
        .unwrap()
}
