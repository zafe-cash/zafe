import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/config/endpoints.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/backup/export_screen.dart';
import 'package:zafe/src/features/backup/restore_screen.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/received/received_screen.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'desktop_render_test.dart' show loadDesktopFonts;
import 'desktop_cases.dart' show previewSizes;

const _txid =
    '83c52fae3762bea4c5ae0e7bf8e81865ae1a39dfc3875568bc47a896918f162f';

class _Api implements RustLibApi {
  @override
  rust.VaultSizes crateApiVaultVaultSizes() =>
      const rust.VaultSizes(fewestMembers: 2, mostMembers: 10);

  @override
  int? crateApiVaultNu7ActivationHeight({required String network}) => null;

  @override
  String crateApiBackupSuggestBackupPassphrase() =>
      'orbit velvet canyon lantern meadow flame harbor quiet sketch tunnel amber violin';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Endpoints extends EndpointsNotifier {
  @override
  ZafeEndpoints build() => const ZafeEndpoints(
    relayUrl: 'https://relay.zafe.cash',
    lightwalletdUrl: 'https://zec.rocks:443',
  );
}

class _State extends VaultState {
  const _State(this.error, {required this.isSigner});

  final Object? error;
  final bool isSigner;

  @override
  Uint8List? get material => isSigner ? Uint8List(32) : null;

  @override
  Object? get syncError => error;

  @override
  rust.VaultSummary? get summary => const rust.VaultSummary(
    vaultId: 'v',
    name: 'Ops fund',
    network: 'test',
    threshold: 2,
    members: ['a', 'b', 'c'],
    birthdayHeight: 2,
  );
}

class _Vault extends VaultNotifier {
  _Vault(this.error, {required this.isSigner});

  final Object? error;
  final bool isSigner;

  @override
  VaultState build() => _State(error, isSigner: isSigner);
}

class _Received extends ReceivedNotifier {
  @override
  ReceivedState build() => ReceivedState(
    loaded: true,
    items: [
      rust.ReceivedInfo(
        txid: _txid,
        amountZat: BigInt.from(1250000000),
        minedHeight: 3604912,
        blockTimeSecs: 1796000000,
        confirmations: 16,
        memo: 'Grant: Q4 audit milestone',
        isCoinbase: false,
      ),
    ],
  );
}

class _Failing extends ProposalsNotifier {
  _Failing(this.kind);
  final ZafeErrorKind kind;

  @override
  ProposalsState build() => ProposalsState(
    loaded: true,
    error: ZafeError(
      kind: kind,
      message: 'detail',
      endpoint: ZafeEndpoint.relay,
    ),
  );
}

List<Override> _failing(ZafeErrorKind kind) => [
  proposalsProvider.overrideWith(() => _Failing(kind)),
];

class _Privacy extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

void main() {
  testWidgets('render desktop onboarding and detail pages', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    debugDisableShadows = false;
    RustLib.initMock(api: _Api());
    await tester.runAsync(loadDesktopFonts);
    final out = Directory(
      Platform.environment['DESKTOP_PREVIEW_OUT'] ?? 'build/desktop_preview',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    final pages = <String, (Widget Function(), List<Override>)>{
      'create': (() => const CreateVaultScreen(), const []),
      'join': (() => const JoinVaultScreen(), const []),
      'restore': (() => const RestoreScreen(), const []),
      'export': (() => const ExportScreen(), const []),
      'status': (() => const SyncStatusScreen(), const []),
      'received': (() => const ReceivedScreen(txid: _txid), const []),
      'status-down': (() => const SyncStatusScreen(), const []),
      'status-damaged': (
        () => const SyncStatusScreen(),
        _failing(ZafeErrorKind.logCopyInvalid),
      ),
      'status-address': (
        () => const SyncStatusScreen(),
        _failing(ZafeErrorKind.relayOtherAddress),
      ),
      'export-damaged': (
        () => const ExportScreen(),
        _failing(ZafeErrorKind.logCopyInvalid),
      ),
    };
    final only = Platform.environment['DESKTOP_ONLY'];
    final problems = <String>[];
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    for (final MapEntry(key: name, value: (build, extra)) in pages.entries) {
      if (only != null && !name.startsWith(only)) continue;
      for (final (size, scale, tag) in previewSizes) {
        for (final (theme, data) in [
          ('light', AppThemeData.light),
          ('dark', AppThemeData.dark),
        ]) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          final boundary = GlobalKey();
          final seen = errors.length;
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('$name$tag$theme'),
              overrides: [
                endpointsProvider.overrideWith(_Endpoints.new),
                vaultProvider.overrideWith(
                  () => _Vault(
                    name == 'status-down'
                        ? 'transport error: tcp connect error: Connection refused'
                        : null,
                    isSigner: name == 'status-address',
                  ),
                ),
                receivedProvider.overrideWith(_Received.new),
                privacyModeProvider.overrideWith(_Privacy.new),
                ...extra,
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
                  child: AppTheme(data: data, child: build()),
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
          for (final e in errors.skip(seen)) {
            final text = e.exceptionAsString();
            if (text.contains('overflowed')) {
              problems.add('$name$tag-$theme: ${text.split('\n').first}');
            }
          }
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.png),
          );
          File(
            '${out.path}/page-$name$tag-$theme.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    FlutterError.onError = previous;
    debugDefaultTargetPlatformOverride = null;
    debugDisableShadows = true;
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
