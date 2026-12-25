const String? kOldVaultsEnd = null;

const kOldVaultEmptyTitle = 'This vault is empty';

const kOldVaultWhy =
    'Zcash developers ask everyone to empty vaults like this one. If money is '
    'still here when the network freezes it, or switches to its new private '
    'system, it can\'t be recovered.';

const kOldVaultLeftoverTitle = 'Almost nothing is left here';

const kOldVaultRemovable =
    'Nothing is waiting or confirming, so you can remove it. If someone might '
    'still pay its address, keep it for a while.';

const kOldVaultWaiting = 'Don\'t remove it yet: a payment is waiting.';

const kOldVaultConfirming =
    'Don\'t remove it yet: a payment is still confirming.';

const kOldVaultChecking =
    'Don\'t remove it yet: Zafe is still checking for payments.';

const kOldVaultEmptyWhy =
    'Zcash developers ask everyone to stop using vaults like this one. Give '
    'people who pay you another address.';

const kOldVaultReceiveTitle = 'Don\'t give out this address any more';

const kOldVaultReceiveWhy =
    'Money sent here has to be moved out again. Give people an address in '
    'another wallet.';

const kOldVaultDust = '0.00001 ZEC or less can\'t pay its own fee.';

const kOldVaultMove = 'Move money out';

const kOldVaultLater = 'Hide for a week';

const kNewVaultsTitle = 'No new vaults for now';

const kSetupStoppedCreator =
    'This invite no longer works: Zafe has stopped making this kind of vault. '
    'Cancel the setup. No money is in it.';

const kSetupStoppedMember =
    'This setup can\'t finish: Zafe has stopped making this kind of vault. '
    'Leave it. No money is in it.';

const kNewVaultsWhy =
    'Zcash is ending the kind of vault Zafe makes. We\'re building a new kind; '
    'anyone will see its balance and payments.';

String oldVaultRow({required bool empty}) =>
    empty ? 'About this vault' : 'Move your money out';

String oldVaultTitle(String? end) =>
    end == null ? 'Move your money out now' : 'Move your money out by $end';

String oldVaultNotificationTitle(String? end) =>
    oldVaultTitle(end).replaceFirst('M', 'm');
