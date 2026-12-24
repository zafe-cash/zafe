const String? kOldVaultsEnd = null;

const kOldVaultTitle = 'This vault is being retired';

const kOldVaultRow = 'Being retired';

const kOldVaultWhy =
    'Zcash is moving away from the way this vault signs. Money left here could '
    'be lost in a later Zcash upgrade.';

const kOldVaultNewKind =
    'They aren\'t out yet. Unlike here, anyone will be able to see their '
    'balance and payments.';

const kOldVaultCreateNote =
    'This kind of vault is being retired. Create one only for money you can '
    'move out later.';

String oldVaultCardBody(String? end) => end == null
    ? 'Your money is safe and payments work.'
    : 'Move the money out by $end. Until then, payments work.';

String oldVaultMoveTitle(String? end) =>
    end == null ? 'Plan to move it out' : 'Move it out by $end';

String oldVaultMoveBody(String? end) =>
    '${end == null ? 'There is no date yet. ' : ''}'
    'Pay it to a shielded address the signers agree on. Whoever holds that '
    'wallet controls the money.';
