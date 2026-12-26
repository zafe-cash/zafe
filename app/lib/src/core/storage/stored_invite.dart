import '../../rust/api/members.dart' show readJoinInvite;
import '../../rust/api/vault.dart' show parseInvite;
import 'join_invite.dart';

String? nameInInvite(String? invite) {
  if (invite == null) return null;
  try {
    final name = isJoinInvite(invite)
        ? readJoinInvite(invite: invite.trim()).name
        : parseInvite(invite: invite).name;
    return name.isEmpty ? null : name;
  } catch (_) {
    return null;
  }
}
