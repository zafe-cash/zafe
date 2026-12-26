import '../../core/security/desktop_secrets.dart' show thisDevice;
import '../../providers/vault_provider.dart';
import '../../rust/api/relay_move.dart' as rust;
import '../onboarding/invite_link.dart';

const kMoveLinkHost = 'move-server';
const kMoveLinkPath = '/$kMoveLinkHost';

const _webHost = 'zafe.cash';
const _webPaths = {kMoveLinkPath, '$kMoveLinkPath/'};

String sharedMoveLink(String link, {String linkHost = kZafeLinkHost}) {
  final code = link.substring(link.indexOf('#') + 1);
  return linkHost.isEmpty
      ? '$kInviteLinkScheme://$kMoveLinkHost#$code'
      : 'https://${linkHost.toLowerCase()}$kMoveLinkPath#$code';
}

bool isMoveLink(Uri uri, {String linkHost = kZafeLinkHost}) {
  final host = uri.host.toLowerCase();
  if (kInviteLinkSchemes.contains(uri.scheme.toLowerCase())) {
    return host == kMoveLinkHost;
  }
  return uri.scheme.toLowerCase() == 'https' &&
      (host == _webHost ||
          (linkHost.isNotEmpty && host == linkHost.toLowerCase())) &&
      _webPaths.contains(uri.path);
}

rust.MoveLinkInfo? readMoveLink(String text) {
  try {
    return rust.parseMoveLink(text: text.trim());
  } catch (_) {
    return null;
  }
}

const kDamagedMoveLink =
    'This link is incomplete or damaged. Ask for it again.';

String? moveLinkProblem(VaultState vaults, rust.MoveLinkInfo? link) {
  if (link == null) return kDamagedMoveLink;
  final target = vaultWithId(vaults.vaults, link.vaultId);
  if (target == null) {
    return 'This link is for a vault that isn\'t on $thisDevice.';
  }
  if (target.linked) {
    return 'Only a signer\'s own device can move the vault. Open this link '
        'there.';
  }
  return target.ready
      ? null
      : 'This link is for a vault you haven\'t finished joining on '
            '$thisDevice.';
}
