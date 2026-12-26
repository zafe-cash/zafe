import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

void main() {
  testWidgets('computer home', (tester) async {
    await shootDesk(tester, 'home', [
      DeskShot('00-nothing', () => deskWith(items: sentTwo)),
      DeskShot('01-empty', () => deskWith(vault: FakeVaultState(total: 0))),
      DeskShot('02-one-ask', () => deskWith(items: [asked, ...sentTwo])),
      DeskShot('03-waiting', () => deskWith(items: [waiting, ...sentTwo])),
      DeskShot('04-two', () => deskWith(items: [waiting, asked, ...sentTwo])),
      DeskShot('05-four', () => fourWaiting()),
      DeskShot(
        '05b-cancel-from-row',
        () => fourWaiting(),
        act: (t) => pressSeen(t, 'Cancel for everyone'),
      ),
      DeskShot(
        '05c-cancel-from-row-end',
        () => fourWaiting(),
        act: (t) async {
          await pressSeen(t, 'Cancel for everyone');
          await t.ensureVisible(find.text('Keep it'));
        },
      ),
      DeskShot('06-six', () => fourWaiting(more: true)),
      DeskShot('07-collecting', () => deskWith(items: [collecting])),
      DeskShot('08-cancelling', () => deskWith(items: [cancelling])),
      DeskShot('09-ready', () => deskWith(items: [ready, ...sentTwo])),
      for (final (name, c) in [
        ('10-change-invited', changeInvited),
        ('11-change-words', changeWords),
        ('12-change-backup', changeBackup),
        ('13-change-approve', changeApprove),
        ('14-change-others', changeOthers),
        ('15-change-moving', changeMoving),
        ('16-change-lapsed', changeLapsed),
        ('17-moved', changeMoved),
        ('18-left', changeLeft),
      ])
        DeskShot(name, () => deskWith(changes: [c])),
      DeskShot(
        '19-switched',
        () => deskWith(
          past: MemoryPastChanges([
            PastChange(at: now, text: 'Nina replaced Ravi'),
          ]),
        ),
      ),
      DeskShot(
        '20-limit-asked',
        () => deskWith(
          policy: policyNow(
            changes: [limitChange('p1', policy: policyOf(200))],
          ),
        ),
      ),
      DeskShot(
        '21-limit-scheduled',
        () => deskWith(policy: policyNow(scheduled: true)),
      ),
      DeskShot('22-late', () => deskWith(late: [lateAt()])),
      DeskShot(
        '23-late-stuck',
        () => deskWith(late: [lateAt(holders: 1, canSign: false)]),
      ),
      DeskShot('24-newcomer', () => newcomerHome()),
      DeskShot('25-newcomer-over', () => newcomerHome(over: [maya])),
      DeskShot(
        '26-offline',
        () => deskWith(
          items: [waiting],
          vault: FakeVaultState(
            error: offlineError,
            at: DateTime(2026, 12, 22, 9, 12),
          ),
          relayError: offlineError,
        ),
      ),
      DeskShot(
        '27-server-down',
        () => deskWith(items: [asked], relayError: relayDownError),
      ),
      DeskShot(
        '28-server-ahead',
        () => deskWith(
          items: [waiting],
          serverClock: serverClock(rust.HeightCheck.ahead),
        ),
      ),
      DeskShot(
        '29-server-hides',
        () => deskWith(
          items: [asked],
          contact: contactWith(knowMore: [maya]),
        ),
      ),
      DeskShot(
        '37-status-ahead',
        path: '/status',
        () => deskWith(serverClock: serverClock(rust.HeightCheck.ahead)),
      ),
      DeskShot(
        '38-status-hides',
        path: '/status',
        () => deskWith(contact: contactWith(knowMore: [maya])),
      ),
      DeskShot(
        '29b-earlier-unread',
        () => deskWith(items: [asked], isEarlierUnread: true),
      ),
      DeskShot(
        '30-quiet',
        () => deskWith(
          items: [waiting],
          contact: contactWith(
            heard: {maya: proposedAt, ravi: proposedAt},
            quietSince: proposedAt,
          ),
        ),
      ),
      DeskShot(
        '31-unapproved',
        () => deskWith(items: [asked], left: [spent('x')]),
      ),
      DeskShot('32-backup', () => deskWith(isBackedUp: false)),
      DeskShot('33-linked', () => linkedHome(items: [waiting, asked])),
      DeskShot('34-big', () => bigHome()),
      DeskShot('35-five-of-nine', () => nineHome()),
      DeskShot('36-hidden', () => deskWith(items: [asked], hideAmounts: true)),
    ]);
  });
}
