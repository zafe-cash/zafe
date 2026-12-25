import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/member_changes_provider.dart';
import '../../rust/api/members.dart' show MemberChangeInfo, MemberChangeStage;
import '../signers/change_model.dart' show changeHoldsPayments, hasLeft;

const kAddressIsPublic =
    'Anyone with this address can see the vault\'s balance and payments.';
const kVaultMovedSwitch = 'The vault has moved. Switch to see the new address.';
const kAskForNewAddress =
    'You\'re no longer a signer of this vault. Ask its signers for the new address.';
const kVaultMovedSoon =
    'The vault has moved. The new address shows here in a few minutes.';

MemberChangeInfo? changeReplacingAddress(WidgetRef ref) {
  MemberChangeInfo? held;
  for (final c in ref.watch(memberChangesProvider).changes) {
    if (changeHoldsPayments(c)) held = c;
  }
  return held;
}

String replacedTitle(MemberChangeInfo change) =>
    change.stage == MemberChangeStage.done
    ? 'This is the old address'
    : 'This address is being replaced';

String replacedBody(MemberChangeInfo change, String? me) => hasLeft(change, me)
    ? kAskForNewAddress
    : change.stage == MemberChangeStage.done
    ? change.canFollow
          ? kVaultMovedSwitch
          : kVaultMovedSoon
    : change.lateCoinsCanFollow
    ? 'Signers are changing. Money sent here after the move stays behind until signers move it.'
    : 'Signers are changing. Once they have, nobody can move money sent here in Zafe.';
