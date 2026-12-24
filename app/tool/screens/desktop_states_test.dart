import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/security/desktop_secrets.dart'
    show ProtectComputerScreen;
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desk_home.dart' show DeskHome;
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/features/old_vault/old_vault_notice.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/seat_provider.dart';
import 'package:zafe/src/rust/api/seat.dart' as seat_api;
import 'package:zafe/src/desktop/desk_review.dart'
    show DeclineRefusals, declineRefusedProvider;
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/providers/member_names_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/signing.dart' show AnchorKind;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'desktop_render_test.dart' show loadDesktopFonts;

const _me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const _bob = '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const _cara =
    'c84d1e0f9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b9c8d7e6f5a4be8d7';
const _addr =
    'u1k3v8m2qa9xw4tzl0pd7hn3cr5ye2jf6g8suv0m4x7nq2w9e5rt3yp8kd6ls1ah4zc7vb0nm2qj5wx8ef3gt6ry9uk4dp7hs0la2zv5cn8bm1qm4ex7rt0yu3ip6od9fs2gh5jk8lz4kd8sw2m9xf6d8s0a';
const _height = 3600000;

rust.ProposalInfo _p({
  rust.ProposalStage stage = rust.ProposalStage.open,
  List<String> approvals = const [_bob],
  rust.MyVote myVote = rust.MyVote.none,
  bool isMine = false,
  int expiryHeight = _height + 6 * 1152,
  bool needsReapproval = false,
  bool stillSendable = false,
  bool sentAnyway = false,
  bool needsNewProposal = false,
  bool canApproveAgain = false,
  bool ready = false,
  String? txid,
}) => rust.ProposalInfo(
  id: 'p1',
  author: isMine ? _me : _bob,
  isMine: isMine,
  payments: [
    rust.PaymentInfo(
      address: _addr,
      amountZat: BigInt.from(1250000000),
      memo: 'Grant: Q4 audit milestone',
    ),
  ],
  totalZat: BigInt.from(1250000000),
  stage: stage,
  approvals: approvals,
  rejections: const [],
  myVote: myVote,
  threshold: 2,
  rejectionThreshold: 2,
  createdAt: BigInt.from(1796000000),
  txid: txid,
  signingStarted: false,
  oneTap: true,
  ready: ready,
  completedByMe: false,
  autoSend: true,
  expiryHeight: expiryHeight,
  needsReapproval: needsReapproval,
  stillSendable: stillSendable,
  maybeSigned: stillSendable || sentAnyway,
  sentAnyway: sentAnyway,
  needsNewProposal: needsNewProposal,
  canApproveAgain: canApproveAgain,
);

rust.ReviewInfo _review({bool verified = true}) => rust.ReviewInfo(
  verified: verified,
  problem: verified
      ? ''
      : 'an output pays an address the request doesn\'t name',
  feeZat: BigInt.from(15000),
  changeZat: BigInt.from(237485000),
  inputZat: BigInt.from(1487500000),
  spends: 2,
  expiryHeight: _height + 6 * 1152,
  tipHeight: _height,
);

class _State extends VaultState {
  const _State();

  @override
  rust.VaultSummary? get summary => const rust.VaultSummary(
    vaultId: 'v',
    name: 'Ops fund',
    network: 'test',
    address: _addr,
    threshold: 2,
    members: [_me, _bob, _cara],
    birthdayHeight: 2,
  );

  @override
  String? get myKeyHex => _me;

  @override
  rust.Balance? get balance => rust.Balance(
    height: _height,
    spendableZat: BigInt.from(4237485000),
    lockedZat: BigInt.zero,
    changePendingZat: BigInt.zero,
    incomingPendingZat: BigInt.zero,
    totalZat: BigInt.from(4237485000),
  );
}

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const _State();
}

class _Proposals extends ProposalsNotifier {
  _Proposals(this.p, this.send);
  final rust.ProposalInfo p;
  final SendState? send;

  @override
  ProposalsState build() => ProposalsState(
    items: [p],
    loaded: true,
    sends: send == null ? const {} : {p.id: send!},
  );

  @override
  Future<void> refresh() async {}
}

class _Api implements RustLibApi {
  @override
  int? crateApiProposalsNu7ActivationHeight({required String network}) => null;

  @override
  int crateApiDesktopStoreDesktopStoreMinPasswordChars() => 10;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Refused extends DeclineRefusals {
  @override
  Map<String, AnchorKind> build() => const {'p1': AnchorKind.memory};
}

class _NoProposals extends ProposalsNotifier {
  @override
  ProposalsState build() => const ProposalsState(loaded: true);

  @override
  Future<void> refresh() async {}
}

class _Received extends ReceivedNotifier {
  @override
  ReceivedState build() => const ReceivedState(loaded: true);
}

seat_api.SeatInfo _seat(seat_api.SeatState state) => seat_api.SeatInfo(
  state: state,
  entryIndex: BigInt.from(214),
  at: BigInt.from(
    DateTime.now()
            .copyWith(hour: 7, minute: 42, second: 0)
            .millisecondsSinceEpoch ~/
        1000,
  ),
  reason: state == seat_api.SeatState.unchecked ? 'journal unreadable' : '',
);

class _Privacy extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

void main() {
  testWidgets('render desktop proposal states', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    RustLib.initMock(api: _Api());
    await tester.runAsync(loadDesktopFonts);
    final out = Directory(
      Platform.environment['DESKTOP_PREVIEW_OUT'] ?? 'build/desktop_preview',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    final cases = <String, (rust.ProposalInfo, Object?, SendState?)>{
      'check-failed': (_p(), _review(verified: false), null),
      'check-unavailable': (_p(), StateError('offline'), null),
      'decline-refused': (_p(), _review(), null),
      'expired': (_p(expiryHeight: _height - 10), _review(), null),
      'needs-new-proposal': (
        _p(isMine: true, needsNewProposal: true, myVote: rust.MyVote.approved),
        _review(),
        null,
      ),
      'still-sendable': (
        _p(stage: rust.ProposalStage.cancelled, stillSendable: true),
        _review(),
        null,
      ),
      'sent-anyway': (
        _p(
          stage: rust.ProposalStage.sent,
          sentAnyway: true,
          txid:
              '9f2c4a1e7b3d5c6f8a0b2d4e6f8a1c3e5b7d9f0a2c4e6a8b0d2f4a6c8e0b2d4f',
        ),
        _review(),
        null,
      ),
      'needs-reapproval': (
        _p(needsReapproval: true, myVote: rust.MyVote.approved),
        _review(),
        null,
      ),
      'can-approve-again': (
        _p(
          stage: rust.ProposalStage.approved,
          approvals: const [_bob, _cara],
          canApproveAgain: true,
          myVote: rust.MyVote.approved,
        ),
        _review(),
        null,
      ),
      'send-failed': (
        _p(
          stage: rust.ProposalStage.approved,
          approvals: const [_bob, _me],
          myVote: rust.MyVote.approved,
          isMine: true,
        ),
        _review(),
        const SendState(
          error: 'Signers didn\'t answer in time.',
          timedOut: true,
        ),
      ),
    };
    final only = Platform.environment['DESKTOP_ONLY'];
    if (only == null ||
        'protect'.startsWith(only) ||
        only.startsWith('protect')) {
      for (final (size, scale, tag) in [
        (const Size(1280, 800), 1.0, ''),
        (const Size(940, 560), 2.0, '-min-200'),
      ]) {
        for (final (theme, data) in [
          ('light', AppThemeData.light),
          ('dark', AppThemeData.dark),
        ]) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          final boundary = GlobalKey();
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('protect$tag$theme'),
              debugShowCheckedModeBanner: false,
              builder: (context, app) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: app!,
              ),
              home: RepaintBoundary(
                key: boundary,
                child: AppTheme(
                  data: data,
                  child: ProtectComputerScreen(path: '', onOpen: () {}),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.png),
          );
          File(
            '${out.path}/protect$tag-$theme.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        }
      }
    }
    final problems = <String>[];
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    for (final (name, seat) in [
      ('home-seat', _seat(seat_api.SeatState.elsewhere)),
      ('home-seat-unchecked', _seat(seat_api.SeatState.unchecked)),
      ('home-old-vault', _seat(seat_api.SeatState.here)),
    ]) {
      if (only != null && !name.startsWith(only)) continue;
      for (final (size, scale, tag) in [
        (const Size(1280, 800), 1.0, ''),
        (const Size(940 - 242, 560), 1.0, '-min-beside-sidebar'),
        (const Size(940, 560), 2.0, '-min-200'),
      ]) {
        for (final (theme, data) in [
          ('light', AppThemeData.light),
          ('dark', AppThemeData.dark),
        ]) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          final boundary = GlobalKey();
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('$name$tag$theme'),
              overrides: [
                vaultProvider.overrideWith(_Vault.new),
                proposalsProvider.overrideWith(_NoProposals.new),
                receivedProvider.overrideWith(_Received.new),
                privacyModeProvider.overrideWith(_Privacy.new),
                signerNamesProvider.overrideWithValue(SignerNames.none),
                seatProvider.overrideWith((ref) async => seat),
                oldVaultAlarmProvider.overrideWith(
                  (ref) async => name == 'home-old-vault',
                ),
              ],
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                builder: (context, app) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    disableAnimations: true,
                  ),
                  child: app!,
                ),
                home: RepaintBoundary(
                  key: boundary,
                  child: AppTheme(
                    data: data,
                    child: Builder(
                      builder: (context) => Material(
                        color: context.desk.window,
                        child: const DeskHome(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          for (var i = 0; i < 4; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          for (final e in errors) {
            problems.add(
              '$name$tag-$theme: ${e.exceptionAsString().split('\n').first}',
            );
          }
          errors.clear();
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.png),
          );
          File(
            '${out.path}/state-$name$tag-$theme.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        }
      }
    }
    for (final MapEntry(key: name, value: (p, review, send)) in cases.entries) {
      if (only != null && !name.startsWith(only)) continue;
      for (final (size, scale, tag) in [
        (const Size(1280, 800), 1.0, ''),
        (const Size(940, 560), 2.0, '-min-200'),
      ]) {
        for (final (theme, data) in [
          ('light', AppThemeData.light),
          ('dark', AppThemeData.dark),
        ]) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          final boundary = GlobalKey();
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('$name$tag$theme'),
              overrides: [
                vaultProvider.overrideWith(_Vault.new),
                proposalsProvider.overrideWith(() => _Proposals(p, send)),
                privacyModeProvider.overrideWith(_Privacy.new),
                signerNamesProvider.overrideWithValue(SignerNames.none),
                if (name == 'decline-refused')
                  declineRefusedProvider.overrideWith(_Refused.new),
                proposalReviewProvider.overrideWith((ref, id) async {
                  if (review is rust.ReviewInfo) return review;
                  throw review!;
                }),
              ],
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                builder: (context, app) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    disableAnimations: true,
                  ),
                  child: app!,
                ),
                home: RepaintBoundary(
                  key: boundary,
                  child: AppTheme(
                    data: data,
                    child: const ProposalScreen(id: 'p1'),
                  ),
                ),
              ),
            ),
          );
          for (var i = 0; i < 4; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.png),
          );
          for (final e in errors) {
            problems.add(
              '$name$tag-$theme: ${e.exceptionAsString().split('\n').first}',
            );
          }
          errors.clear();
          File(
            '${out.path}/state-$name$tag-$theme.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    FlutterError.onError = previous;
    debugDefaultTargetPlatformOverride = null;
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
