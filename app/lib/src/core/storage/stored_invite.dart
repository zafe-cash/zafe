import '../../features/onboarding/invite_link.dart'
    show extractInvite, kZafeLinkHost;
import '../../rust/api/members.dart' show readJoinInvite;
import '../../rust/api/vault.dart' show parseInvite;
import 'join_invite.dart';

String? nameInInvite(String? text, {String linkHost = kZafeLinkHost}) {
  if (text == null) return null;
  final invite = extractInvite(text, linkHost: linkHost) ?? text;
  try {
    final name = isJoinInvite(invite)
        ? readJoinInvite(invite: invite).name
        : parseInvite(invite: invite).name;
    return name.isEmpty ? null : name;
  } catch (_) {
    return null;
  }
}
