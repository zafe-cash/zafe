import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/payments/payment_page.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart' show mockBridge;
import 'vault_updates_test.dart' show proposal;

class _Privacy extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

rust.ReviewInfo _review({required bool verified}) => rust.ReviewInfo(
  verified: verified,
  problem: verified ? '' : 'Change goes to an address that is not the vault',
  refusal: null,
  feeZat: BigInt.from(10000),
  changeZat: verified ? BigInt.from(149990000) : BigInt.zero,
  isPublic: false,
  waits: false,
);

Future<String> _shown(WidgetTester tester, rust.ReviewInfo review) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final p = proposal('p', author: 'a1' * 32);
  final sweep = rust.ProposalInfo(
    id: p.id,
    author: p.author,
    isMine: p.isMine,
    payments: const [],
    totalZat: BigInt.zero,
    stage: p.stage,
    approvals: p.approvals,
    rejections: p.rejections,
    myVote: p.myVote,
    threshold: p.threshold,
    rejectionThreshold: p.rejectionThreshold,
    createdAt: p.createdAt,
    txid: p.txid,
    expiryHeight: p.expiryHeight,
    sendsAtHeight: null,
    holdsZat: BigInt.zero,
    steps: const [],
    cancelSigners: const [],
    sentAnyway: p.sentAnyway,
    oneMemberCancels: p.oneMemberCancels,
    canceller: p.canceller,
    replacedBy: p.replacedBy,
    competesWith: p.competesWith,
    approveByHeight: p.approveByHeight,
    nobodyAskedToCancel: p.nobodyAskedToCancel,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        privacyModeProvider.overrideWith(_Privacy.new),
        proposalReviewProvider.overrideWith((ref, id) async => review),
      ],
      child: MaterialApp(
        home: AppTheme(
          data: AppThemeData.dark,
          child: Scaffold(
            body: SingleChildScrollView(
              child: PaymentRequestView(
                proposal: sweep,
                members: ['a1' * 32, 'b0' * 32],
                me: 'b0' * 32,
                names: SignerNames.none,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return [
    for (final t in tester.widgetList<Text>(find.byType(Text)))
      t.data ?? t.textSpan?.toPlainText() ?? '',
  ].join('\n');
}

void main() {
  setUpAll(mockBridge);
  testWidgets('a sweep request shows what it moves, not 0', (tester) async {
    final shown = await _shown(tester, _review(verified: true));
    expect(shown, contains('1.4999 TAZ'));
    expect(shown, contains('Back to the vault'));
  });

  testWidgets('an unchecked sweep shows no amount', (tester) async {
    final shown = await _shown(tester, _review(verified: false));
    expect(shown, isNot(contains('TAZ')));
  });
}
