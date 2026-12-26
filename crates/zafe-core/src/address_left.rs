use zafe_bonsai::{
    history::{History, Movement},
    TxId,
};

use crate::vault::{Purpose, VaultState};

fn is_in_use_since(state: &VaultState, movement: &Movement, height: u32) -> bool {
    let is_ordinary = state
        .payment(&movement.id)
        .is_some_and(|payment| matches!(payment.purpose, Purpose::Pay(_) | Purpose::ToOurselves));
    let is_a_move = state
        .records_of(&movement.id)
        .any(|known| known.is_a_move());
    let is_logged =
        state.payment_cancelled_by(&movement.id).is_some() || (is_ordinary && !is_a_move);
    is_logged && movement.youngest_coin > height
}

fn is_explained_by_the_log(state: &VaultState, id: &TxId) -> bool {
    let is_a_move = state.records_of(id).any(|known| known.is_a_move());
    match is_a_move {
        true => state.moves_with_consent(id),
        false => state.payment(id).is_some(),
    }
}

pub fn address_left(history: &History, current: usize, state: &VaultState) -> Option<TxId> {
    let left = history.movements.iter().rev().find(|movement| {
        let is_from_here = movement
            .moved_out
            .as_ref()
            .is_some_and(|moved| moved.from == current);
        is_from_here && !is_explained_by_the_log(state, &movement.id)
    })?;
    let is_used = history
        .movements
        .iter()
        .any(|movement| is_in_use_since(state, movement, left.height));
    (!is_used).then_some(left.id)
}
