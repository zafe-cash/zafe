import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show EditableText;
import 'package:zafe/src/providers/vault_provider.dart' show VaultState;
import 'package:zafe/src/rust/api/members.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/desk_change.dart';
import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payees.dart';
import '../../test/support/payments.dart';
import '../../test/support/setup.dart';
import 'desk_kit.dart';

const _path = '/signers/change/c1';
const _newPhone = '/signers/change?leave=$ravi&join=1&phone=1';

Future<void> _press(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pump();
  await tester.tap(find.text(label).last);
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

final _confirmed = change(
  'c1',
  proposer: maya,
  stage: MemberChangeStage.waitingForJoiners,
  action: MemberChangeAction.approve,
  joiners: [joiner(confirmed: true)],
  waitSecs: twoDays,
);

final _leftWithMoneyBehind = change(
  'c1',
  stage: MemberChangeStage.done,
  action: MemberChangeAction.left,
  leaving: [me],
  proposer: maya,
  approvals: [maya, ravi],
  lateCanFollow: false,
);

SetupState _setup({
  List<String> members = members3,
  bool sealed = true,
  String? words = 'regular fancy about business',
}) => SetupState(setupProgress(members: members, sealed: sealed, words: words));

List<Override> Function() _trust({
  rust.HeightCheck check = rust.HeightCheck.fits,
  bool hides = false,
  bool reads = false,
  DateTime? lastFullCheck,
  VaultState? vault,
}) =>
    () => deskWith(
      items: [asked],
      changes: [changeApprove],
      vault: vault,
      policy: policyNow(changes: [limitChange('p1', policy: policyOf(200))]),
      serverClock: reads || lastFullCheck != null
          ? readUntil(
              reads ? 3543000 : 3543405,
              3543405,
              lastFullCheck: lastFullCheck,
            )
          : serverClock(check),
      clockNow: check == rust.HeightCheck.wrongTime
          ? now.add(const Duration(hours: 3))
          : null,
      review: check == rust.HeightCheck.fits
          ? null
          : reviewRefused(
              rust.RefusalReason.cantJudge,
              detail: rust.RefusalDetail.clock,
            ),
      contact: hides
          ? rust.ContactInfo(
              readAt: secs(now),
              others: const [
                rust.HeardFrom(signer: maya, knowsOtherEntries: true),
              ],
            )
          : null,
    );

rust.ProposalInfo _payTo(
  String id,
  List<String> addresses, {
  rust.ProposalStage stage = rust.ProposalStage.open,
}) => pay(
  id,
  stage: stage,
  approvals: stage == rust.ProposalStage.waiting ? [maya, me] : [maya],
  payments: [
    for (final address in addresses)
      rust.PaymentInfo(address: address, amountZat: zat(5), memo: ''),
  ],
);

List<Override> Function() _lookalike(
  List<rust.ProposalInfo> items, {
  VaultState? vault,
}) => () {
  FakeApi.checks[poisoned] = looksLike(
    poisoned,
    fullAddress,
    known: booked(fullAddress),
  );
  return deskWith(items: items, vault: vault);
};

void main() {
  testWidgets('computer: states shared with the phone', (tester) async {
    await shootDesk(tester, 'shared', [
      DeskShot(
        '01-money-left-home',
        () => deskWith(items: sentTwo, left: [spent('x')]),
      ),
      DeskShot(
        '02-money-left',
        () => deskWith(items: sentTwo, left: [spent('x')], policy: policyNow()),
        path: '/unapproved',
      ),
      DeskShot(
        '03-money-left-receive',
        () => signersWith(left: [spent('x')]),
        path: '/receive',
      ),
      DeskShot(
        '04-signer-menu',
        signersWith,
        path: '/signers',
        act: (t) => _press(t, 'Ravi'),
      ),
      DeskShot(
        '05-new-phone-plan',
        () => signersWith(preview: previewWith(waitSecs: twoDays)),
        path: _newPhone,
      ),
      DeskShot(
        '06-new-phone-invite',
        () => signersWith(changes: [changeInvited]),
        path: '$_path/invite?phone=1',
      ),
      DeskShot(
        '07-new-phone-asked',
        () => signersWith(changes: [changeWords]),
        path: _path,
      ),
      DeskShot(
        '08-new-phone-compared',
        () => signersWith(changes: [_confirmed]),
        path: _path,
      ),
      DeskShot(
        '09-cancel-of-change',
        () => signersWith(changes: [changeMoving], items: [cancelAsked]),
        path: _path,
      ),
      DeskShot('10-removed-home', () => signersWith(changes: [changeLeft])),
      DeskShot(
        '11-removed',
        () => signersWith(changes: [changeLeft]),
        path: _path,
      ),
      DeskShot(
        '12-removed-key-counts',
        () => signersWith(changes: [_leftWithMoneyBehind]),
        path: _path,
      ),
      DeskShot(
        '13-newcomer-unknown',
        () => signersWith(vault: JoinedVaultState(total: 0), seatFails: true),
      ),
      DeskShot(
        '14-just-became-signer',
        () => signersWith(vault: JoinedVaultState()),
      ),
      DeskShot(
        '15-setup-invite',
        () => deskWith(
          vault: _setup(members: [me, maya], sealed: false, words: null),
        ),
        path: '/setup',
      ),
      DeskShot(
        '16-setup-words',
        () => deskWith(vault: _setup()),
        path: '/setup',
      ),
      DeskShot(
        '17-setup-differ',
        () => deskWith(vault: _setup()),
        path: '/setup',
        act: (t) => _press(t, 'They don\'t match'),
      ),
      for (final (name, trust) in [
        ('clock', _trust(check: rust.HeightCheck.wrongTime)),
        ('ahead', _trust(check: rust.HeightCheck.ahead)),
        ('hidden', _trust(hides: true)),
        ('reading', _trust(reads: true)),
        ('unchecked', _trust(lastFullCheck: DateTime(2026, 12, 18, 9, 5))),
      ])
        for (final (page, path) in [
          ('home', '/home'),
          ('request', '/proposal/a'),
          ('change', _path),
          ('limit', '/spending-policy/change/p1'),
          ('status', '/status'),
        ])
          DeskShot('18-$name-$page', trust, path: path),
      DeskShot(
        '19-linked-clock',
        _trust(check: rust.HeightCheck.wrongTime, vault: LinkedVaultState()),
      ),
      DeskShot(
        '19-linked-hidden',
        _trust(hides: true, vault: LinkedVaultState()),
      ),
      for (final (name, items) in [
        (
          'request',
          [
            _payTo('ask', [poisoned]),
          ],
        ),
        (
          'batch',
          [
            _payTo('ask', [fullAddress, poisoned]),
          ],
        ),
        (
          'waiting',
          [
            _payTo('ask', [poisoned], stage: rust.ProposalStage.waiting),
          ],
        ),
      ])
        DeskShot(
          '20-lookalike-$name',
          _lookalike(items),
          path: '/proposal/ask',
        ),
      DeskShot(
        '20-lookalike-new',
        _lookalike(const []),
        path: '/send',
        act: (t) => t.enterText(find.byType(EditableText).first, poisoned),
      ),
      DeskShot(
        '20-lookalike-linked',
        _lookalike(const [], vault: LinkedVaultState()),
        path: '/send',
        act: (t) => t.enterText(find.byType(EditableText).first, poisoned),
      ),
    ]);
    FakeApi.checks.clear();
  });
}
