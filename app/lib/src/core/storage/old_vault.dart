import 'dart:typed_data';

import '../../rust/api/old_vault.dart' as rust;

const kLastOldVersion = '0.1.32';

const _lastOldMaterial = 2;

final _oldInvite = RegExp(r'^zafe-invite-v[1-3]:');
final _oldSeatCode = RegExp(r'zafe-(seat|recover)-v\d+:');

const kOldInviteMessage =
    'This invite is from an earlier Zafe. Ask whoever sent it to update Zafe '
    'and create a new vault.';

const kOldSeatCodeMessage =
    'This is for a vault made with an earlier Zafe. Use it in Zafe '
    '$kLastOldVersion.';

const kOldBackupMessage =
    'This backup is from an earlier Zafe. Restore it in Zafe '
    '$kLastOldVersion, on another phone.';

bool isOldMaterial(Uint8List material) =>
    material.length > 2 &&
    material[1] == 0 &&
    material[0] >= 1 &&
    material[0] <= _lastOldMaterial;

bool isOldInvite(String invite) => _oldInvite.hasMatch(invite.trim());

String? oldCodeMessage(String text) => _oldSeatCode.hasMatch(text)
    ? kOldSeatCodeMessage
    : text.split(RegExp(r'[\s=#&]+')).any(isOldInvite)
    ? kOldInviteMessage
    : null;

enum OldVaultKind { vault, setup, recovery }

class OldVault {
  const OldVault._(this.kind, {this.identity, this.material, this.invite});

  static const recovery = OldVault._(OldVaultKind.recovery);

  static OldVault? of({
    Uint8List? identity,
    Uint8List? material,
    String? invite,
  }) {
    if (material != null) {
      return isOldMaterial(material)
          ? OldVault._(
              OldVaultKind.vault,
              identity: identity,
              material: material,
              invite: invite,
            )
          : null;
    }
    return invite != null && isOldInvite(invite)
        ? OldVault._(OldVaultKind.setup, identity: identity, invite: invite)
        : null;
  }

  final OldVaultKind kind;
  final Uint8List? identity;
  final Uint8List? material;
  final String? invite;

  rust.OldVaultFacts? get facts => material != null
      ? rust.oldVaultFacts(material: material!)
      : invite != null
      ? rust.oldInviteFacts(invite: invite!)
      : null;

  String get name => switch (kind) {
    OldVaultKind.recovery => 'Unfinished recovery',
    _ => facts?.name ?? 'Old vault',
  };

  bool get canBackUp => identity != null && material != null && invite != null;
}
