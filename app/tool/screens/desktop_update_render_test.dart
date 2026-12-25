import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/config/endpoints.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desk_home.dart';
import 'package:zafe/src/desktop/desk_update_row.dart';
import 'package:zafe/src/desktop/desktop_routes.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart';
import 'package:zafe/src/features/settings/settings_screen.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/member_names_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/update.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';
import 'package:zafe/src/services/desktop_update.dart';
import 'package:zafe/src/services/relaunch_guard.dart';

import '../../test/support/fakes.dart' show emptyPreferences;
import '../../test/support/payments.dart' show maya, ravi;
import '../../test/support/update_ops.dart';
import 'desktop_render_test.dart' show loadDesktopFonts;
import 'desktop_cases.dart' show previewSizes;

const _me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';

class _State extends VaultState {
  const _State();

  @override
  String? get activeId => 'v';

  @override
  Uint8List? get identity => Uint8List(32);

  @override
  Uint8List? get material => Uint8List(32);

  @override
  rust.VaultSummary? get summary => const rust.VaultSummary(
    vaultId: 'v',
    name: 'Ops fund',
    network: 'test',
    threshold: 2,
    members: [_me, maya, ravi],
    birthdayHeight: 2,
  );

  @override
  String? get myKeyHex => _me;

  @override
  rust.Balance? get balance => rust.Balance(
    height: 3600000,
    tipTimeSecs: BigInt.zero,
    spendableZat: BigInt.from(4237485000),
    heldZat: BigInt.zero,
    totalZat: BigInt.from(4237485000),
  );
}

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const _State();
}

class _Proposals extends ProposalsNotifier {
  @override
  ProposalsState build() => const ProposalsState(loaded: true);

  @override
  Future<void> refresh() async {}
}

class _Received extends ReceivedNotifier {
  @override
  ReceivedState build() => const ReceivedState(loaded: true);
}

class _Privacy extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

class _Endpoints extends EndpointsNotifier {
  @override
  ZafeEndpoints build() => const ZafeEndpoints(
    relayUrl: 'https://relay.zafe.cash',
    lightwalletdUrl: 'https://zec.rocks:443',
  );
}

class _Move extends RelayMoveNotifier {
  @override
  RelayMoveView build() => const RelayMoveView();
}

class _Updates extends DesktopUpdateNotifier {
  _Updates(this.update);

  final DesktopUpdate update;

  @override
  DesktopUpdate build() => update;
}

class _Api implements RustLibApi {
  @override
  int? crateApiVaultNu7ActivationHeight({required String network}) => null;

  @override
  Future<List<rust.UnapprovedSpendDetail>>
  crateApiVaultOpsUnapprovedSpendDetails({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DesktopUpdate _out(UpdateMethod method, {UpdateTrouble? trouble}) =>
    DesktopUpdate(
      phase: DesktopUpdatePhase.available,
      offer: updateOffer('0.3.0', method: method),
      trouble: trouble,
      checksUpdates: true,
    );

const _ready = DesktopUpdate(
  phase: DesktopUpdatePhase.ready,
  ready: ReadyUpdate(version: '0.3.0', sha256: 'x', isInPlace: true),
  checksUpdates: true,
);

typedef _Case = (String path, DesktopUpdate update, RelaunchWait? wait);

final _cases = <String, _Case>{
  'line-ready': ('/home', _ready, null),
  'line-waits': ('/home', _ready, RelaunchWait.sending),
  'line-failed': (
    '/home',
    _ready.copyWith(relaunchError: () => 'Couldn\'t update. Try again.'),
    null,
  ),
  'line-relaunching': ('/home', _ready.copyWith(isRelaunching: true), null),
  'required': (
    '/home',
    _ready.copyWith(offer: () => updateOffer('0.3.0', mandatory: true)),
    null,
  ),
  'settings-current': (
    '/settings',
    DesktopUpdate(checkedAt: DateTime(2026, 12, 25), checksUpdates: true),
    null,
  ),
  'settings-downloading': (
    '/settings',
    _out(UpdateMethod.appImage).copyWith(phase: DesktopUpdatePhase.working),
    null,
  ),
  'settings-ready': ('/settings', _ready, null),
  'settings-unchecked': (
    '/settings',
    DesktopUpdate(staleSince: BigInt.from(1796000000), checksUpdates: true),
    null,
  ),
  'settings-apt': ('/settings', _out(UpdateMethod.systemUpdater), null),
  'settings-read-only': ('/settings', _out(UpdateMethod.readOnly), null),
  'settings-metered': (
    '/settings',
    _out(UpdateMethod.appImage, trouble: UpdateTrouble.metered),
    null,
  ),
};

void main() {
  testWidgets('render the update line and the Settings row', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    debugDisableShadows = false;
    emptyPreferences();
    RustLib.initMock(api: _Api());
    await tester.runAsync(loadDesktopFonts);
    final out = Directory(
      Platform.environment['DESKTOP_PREVIEW_OUT'] ?? 'build/desktop_preview',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    final only = Platform.environment['DESKTOP_ONLY'];
    final problems = <String>[];
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    try {
      for (final MapEntry(key: name, value: (path, update, wait))
          in _cases.entries) {
        if (only != null && !name.startsWith(only)) continue;
        for (final (size, scale, tag) in previewSizes) {
          for (final (theme, data) in [
            ('light', AppThemeData.light),
            ('dark', AppThemeData.dark),
          ]) {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            await tester.pumpWidget(const SizedBox());
            final boundary = GlobalKey();
            final seen = errors.length;
            final guard = RelaunchGuard();
            final work = Completer<void>();
            if (wait != null) unawaited(guard.hold(wait, () => work.future));
            final router = GoRouter(
              initialLocation: path,
              routes: desktopRoutes([
                StatefulShellRoute.indexedStack(
                  builder: (_, _, shell) => shell,
                  branches: [
                    for (final (path, screen) in const [
                      ('/home', DeskHome()),
                      ('/settings', SettingsScreen()),
                    ])
                      StatefulShellBranch(
                        routes: [
                          GoRoute(path: path, builder: (_, _) => screen),
                        ],
                      ),
                  ],
                ),
              ]),
            );
            await tester.pumpWidget(
              ProviderScope(
                key: ValueKey('$name$tag$theme'),
                overrides: [
                  vaultProvider.overrideWith(_Vault.new),
                  proposalsProvider.overrideWith(_Proposals.new),
                  receivedProvider.overrideWith(_Received.new),
                  privacyModeProvider.overrideWith(_Privacy.new),
                  signerNamesProvider.overrideWithValue(SignerNames.none),
                  endpointsProvider.overrideWith(_Endpoints.new),
                  relayMoveProvider.overrideWith(_Move.new),
                  backupStatusProvider.overrideWith((_) => true),
                  desktopUpdateProvider.overrideWith(() => _Updates(update)),
                  relaunchGuardProvider.overrideWithValue(guard),
                ],
                child: MaterialApp.router(
                  debugShowCheckedModeBanner: false,
                  routerConfig: router,
                  builder: (context, app) => RepaintBoundary(
                    key: boundary,
                    child: AppTheme(
                      data: data,
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          textScaler: TextScaler.linear(scale),
                          disableAnimations: true,
                        ),
                        child: app!,
                      ),
                    ),
                  ),
                ),
              ),
            );
            Future<void> settleFrames() async {
              for (var i = 0; i < 4; i++) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 30)),
                );
                await tester.pump(const Duration(milliseconds: 50));
              }
            }

            await settleFrames();
            if (path == '/settings') {
              await tester.ensureVisible(find.byType(DeskUpdateRow).last);
              await settleFrames();
            }
            for (final e in errors.skip(seen)) {
              problems.add(
                '$name$tag-$theme: ${e.exceptionAsString().split('\n').first}',
              );
            }
            final image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await tester.runAsync(
              () => image.toByteData(format: ui.ImageByteFormat.png),
            );
            File(
              '${out.path}/update-$name$tag-$theme.png',
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
          }
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    } finally {
      FlutterError.onError = previous;
      debugDefaultTargetPlatformOverride = null;
      debugDisableShadows = true;
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
