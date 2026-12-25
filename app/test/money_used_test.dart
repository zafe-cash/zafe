import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/proposals/sending_screen.dart';
import 'package:zafe/src/providers/member_names_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

const _me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const _bob = '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const _taken =
    'Another payment already used this money, so this one can\'t be sent.';

rust.ProposalInfo _payment({required bool isMine}) => rust.ProposalInfo(
  id: 'p1',
  author: isMine ? _me : _bob,
  isMine: isMine,
  payments: [
    rust.PaymentInfo(
      address: 'u1payee',
      amountZat: BigInt.from(1250000000),
      memo: '',
    ),
  ],
  totalZat: BigInt.from(1250000000),
  stage: rust.ProposalStage.approved,
  approvals: const [_bob, _me],
  rejections: const [],
  myVote: rust.MyVote.approved,
  threshold: 2,
  rejectionThreshold: 1,
  createdAt: BigInt.from(1796000000),
  signingStarted: false,
  oneTap: true,
  ready: true,
  completedByMe: false,
  autoSend: true,
  expiryHeight: 3606000,
  needsReapproval: false,
  stillSendable: false,
  maybeSigned: true,
  sentAnyway: false,
  needsNewProposal: false,
  canApproveAgain: true,
);

class _Api implements RustLibApi {
  @override
  int? crateApiProposalsNu7ActivationHeight({required String network}) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _State extends VaultState {
  const _State();

  @override
  rust.VaultSummary? get summary => const rust.VaultSummary(
    vaultId: 'v',
    name: 'Ops fund',
    network: 'test',
    address: 'u1vault',
    threshold: 2,
    members: [_me, _bob],
    birthdayHeight: 2,
  );

  @override
  String? get myKeyHex => _me;

  @override
  bool get canSign => true;
}

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const _State();
}

class _Proposals extends ProposalsNotifier {
  _Proposals(this.payment, this.cancelled);
  final rust.ProposalInfo payment;
  final List<String> cancelled;

  @override
  ProposalsState build() => ProposalsState(
    items: [payment],
    loaded: true,
    sends: {payment.id: const SendState(error: _taken, moneyUsed: true)},
  );

  @override
  Future<void> refresh() async {}

  @override
  Future<void> startSend(String id, {bool auto = false}) async {}

  @override
  Future<void> cancel(String id) async => cancelled.add(id);
}

class _Shown extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

Future<void> _open(
  WidgetTester tester,
  Widget screen,
  rust.ProposalInfo payment, {
  required Size size,
  double scale = 1,
  required List<String> cancelled,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: '/screen',
    routes: [
      GoRoute(path: '/screen', builder: (_, _) => screen),
      GoRoute(path: '/home', builder: (_, _) => const Text('Home')),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        vaultProvider.overrideWith(_Vault.new),
        proposalsProvider.overrideWith(() => _Proposals(payment, cancelled)),
        signerNamesProvider.overrideWithValue(
          SignerNames(local: const {_bob: 'Bob'}),
        ),
        proposalReviewProvider.overrideWith(
          (ref, id) async => rust.ReviewInfo(
            verified: true,
            problem: '',
            feeZat: BigInt.from(2000),
            changeZat: BigInt.zero,
            inputZat: BigInt.from(1250002000),
            spends: 1,
            expiryHeight: 3606000,
            tipHeight: 3600000,
          ),
        ),
        privacyModeProvider.overrideWith(_Shown.new),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: AppTheme(data: AppThemeData.light, child: child!),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _loadFonts() async {
  for (final MapEntry(key: family, value: weights) in {
    'DM Sans': ['Regular', 'Medium', 'SemiBold'],
    'JetBrains Mono': ['Regular', 'Medium'],
    'Space Grotesk': ['Medium', 'SemiBold'],
  }.entries) {
    final loader = FontLoader(family);
    for (final weight in weights) {
      final file = File(
        'assets/fonts/${family.replaceAll(' ', '')}-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  }
}

Future<void> _show(WidgetTester tester, Finder words) async {
  if (words.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      words,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  expect(words, findsOneWidget);
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: _Api());
    await _loadFonts();
  });

  for (final (platform, size, scale) in [
    (TargetPlatform.android, const Size(360, 640), 1.0),
    (TargetPlatform.android, const Size(360, 640), 2.0),
    (TargetPlatform.linux, const Size(1280, 800), 1.0),
  ]) {
    for (final (name, screen) in [
      ('sending screen', const SendingScreen(id: 'p1')),
      ('payment page', const ProposalScreen(id: 'p1')),
    ]) {
      testWidgets('$name, ${platform.name} at $scale: the proposer cancels', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        final cancelled = <String>[];
        await _open(
          tester,
          screen,
          _payment(isMine: true),
          size: size,
          scale: scale,
          cancelled: cancelled,
        );
        await _show(
          tester,
          find.textContaining(
            '$_taken Cancel it, then propose it again in about 15 minutes.',
          ),
        );
        expect(find.text('Try again'), findsNothing);
        expect(find.text('Approve again'), findsNothing);
        expect(find.textContaining('haven\'t moved'), findsNothing);
        await _show(tester, find.text('Cancel payment'));
        await tester.ensureVisible(find.text('Cancel payment'));
        await tester.pump();
        await tester.tap(find.text('Cancel payment').last);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(
          find.textContaining('Another payment already used its money'),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel payment').last);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(cancelled, ['p1']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('$name, ${platform.name} at $scale: others read who can', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        await _open(
          tester,
          screen,
          _payment(isMine: false),
          size: size,
          scale: scale,
          cancelled: [],
        );
        await _show(
          tester,
          find.textContaining(
            '$_taken Bob has to cancel it, then propose it again in about 15 '
            'minutes.',
          ),
        );
        expect(find.text('Try again'), findsNothing);
        expect(find.text('Approve again'), findsNothing);
        expect(find.text('Cancel payment'), findsNothing);
        if (screen is SendingScreen) {
          await tester.ensureVisible(find.text('Return home'));
          await tester.tap(find.text('Return home'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('Home'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
