import '../../features/onboarding/invite_link.dart' show extractInvite;
import '../../rust/api/members.dart' show readJoinInvite;
import '../../rust/api/vault.dart' show parseInvite;
import 'join_invite.dart';

String? nameInInvite(String? text) {
  if (text == null) return null;
  final invite = extractInvite(text) ?? text;
  try {
    final name = isJoinInvite(invite)
        ? readJoinInvite(invite: invite).name
        : parseInvite(invite: invite).name;
    return name.isEmpty ? null : name;
  } catch (_) {
    return null;
  }
}
