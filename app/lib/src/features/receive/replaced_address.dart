import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/member_changes_provider.dart';
import '../../rust/api/members.dart' show MemberChangeInfo, MemberChangeStage;
import '../../core/formatting/joined.dart';
import '../../core/formatting/member_label.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../signers/change_model.dart' show changeHoldsPayments, hasLeft;

const kAddressIsPublic =
    'Anyone with this address can see the vault\'s balance and payments.';
const kVaultMovedSwitch = 'The vault has moved. Switch to see the new address.';
const kOldAddress = 'Old address';
const kShowOldAddress = 'Show the old address';
const kCopyReplaced = 'Copy the address being replaced';

String askForNewAddress(List<String> signers) =>
    'You\'re no longer a signer. Ask ${signers.isEmpty || signers.length > 3 ? 'its signers' : joinOr(signers)} for the new address.';

const kVaultMovedSoon =
    'The vault has moved. The new address shows here in a few minutes.';

MemberChangeInfo? changeReplacingAddress(WidgetRef ref) {
  MemberChangeInfo? held;
  for (final c in ref.watch(memberChangesProvider).changes) {
    if (changeHoldsPayments(c)) held = c;
  }
  return held;
}

bool isOldAddress(MemberChangeInfo change) =>
    change.stage == MemberChangeStage.done;

List<String> _signersNow(WidgetRef ref, MemberChangeInfo change) {
  final me = ref.watch(vaultProvider).myKeyHex;
  final names = ref.watch(signerNamesProvider);
  return [
    for (final key in change.staying)
      if (key != me) memberLabel(key, me: me, names: names),
  ];
}

String replacedTitle(MemberChangeInfo change) => isOldAddress(change)
    ? 'This is the old address'
    : 'This address is being replaced';

String replacedBody(WidgetRef ref, MemberChangeInfo change) =>
    hasLeft(change, ref.watch(vaultProvider).myKeyHex)
    ? askForNewAddress(_signersNow(ref, change))
    : isOldAddress(change)
    ? change.canFollow
          ? kVaultMovedSwitch
          : kVaultMovedSoon
    : change.lateCoinsCanFollow
    ? 'Signers are changing. Money sent here after the move stays behind until signers move it.'
    : 'Signers are changing. Once they have, nobody can move money sent here in Zafe.';
