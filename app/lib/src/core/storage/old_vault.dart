final _oldInvite = RegExp(r'^zafe-invite-v[1-3]:');
final _oldSeatCode = RegExp(r'zafe-(seat|recover)-v\d+:');

const kOldInviteMessage =
    'This invite is from the old Zafe app. Ask whoever sent it for one made in '
    'the new app.';

const kOldSeatCodeMessage =
    'This is for a vault in the old Zafe app. Use it there.';

const kOldBackupMessage =
    'This backup is from the old Zafe app. Restore it there.';

bool isOldInvite(String invite) => _oldInvite.hasMatch(invite.trim());

String? oldCodeMessage(String text) => _oldSeatCode.hasMatch(text)
    ? kOldSeatCodeMessage
    : text.split(RegExp(r'[\s=#&]+')).any(isOldInvite)
    ? kOldInviteMessage
    : null;
