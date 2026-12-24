const String? kOldVaultsEnd = null;

const kOldVaultEmptyTitle = 'This vault is empty';

const kOldVaultWhy =
    'Zcash developers ask everyone to empty vaults like this one. If the '
    'network freezes this kind of money first, it can\'t be recovered.';

const kOldVaultEmptyWhy =
    'Zcash developers ask everyone to stop using vaults like this one. Give '
    'people who pay you another address.';

const kOldVaultDust = '0.00001 ZEC or less can\'t pay its own fee.';

const kOldVaultMove = 'Move money out';

const kOldVaultLater = 'Hide for a week';

const kNewVaultsTitle = 'No new vaults for now';

const kNewVaultsWhy =
    'Zcash is ending the kind of vault Zafe makes. We\'re building a new kind; '
    'anyone will see its balance and payments.';

String oldVaultRow({required bool empty}) =>
    empty ? 'About this vault' : 'Move your money out';

String oldVaultTitle(String? end) =>
    end == null ? 'Move your money out now' : 'Move your money out by $end';

String oldVaultNotificationTitle(String? end) =>
    oldVaultTitle(end).replaceFirst('M', 'm');
