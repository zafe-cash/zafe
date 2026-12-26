import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/providers/signers_without_vault_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' show UnprovenReason;

import '../../test/support/desk_change.dart' show FakeAddress;
import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import '../../test/support/setup.dart';
import 'desk_kit.dart';
import 'ui3_kit.dart' as kit;

class _Waiting extends SetupState {
  _Waiting(this.wait)
    : super(
        setupProgress(
          members: const [me, maya, ravi],
          sealed: true,
          words: 'regular fancy about business',
        ),
      );
  final KeysWait wait;

  @override
  KeysWait? get keysWait => wait;
}

class _WaitingVault extends SetupVault {
  _WaitingVault(this.state0) : super(state0.progress);
  final _Waiting state0;

  @override
  VaultState build() => state0;

  @override
  Future<bool> makeVault(String id) => Completer<bool>().future;
}

const _waits = {
  '1-before': KeysWait(vaultId: vaultId, waitingFor: [maya, ravi]),
  '2-signed': KeysWait(vaultId: vaultId, waitingFor: [maya], mayExist: true),
  '3-wrong': KeysWait(
    vaultId: vaultId,
    waitingFor: [maya],
    wrong: [maya],
    mayExist: true,
  ),
  '4-gone-before': KeysWait(vaultId: vaultId, isGone: true),
  '4-gone-signed': KeysWait(vaultId: vaultId, mayExist: true, isGone: true),
  '5-offline': KeysWait(vaultId: vaultId, mayExist: true, problem: 'offline'),
};

List<Override> _setup(KeysWait wait) =>
    deskWith(notifier: () => _WaitingVault(_Waiting(wait)));

List<Override> _invite() => deskWith(
  notifier: () => SetupVault(setupProgress(members: const [me, maya])),
);

List<Override> _receive(Future<List<String>> Function() missing) => [
  ...deskWith(),
  vaultAddressProvider.overrideWith(
    () => FakeAddress(const AsyncData(fullAddress)),
  ),
  everyoneSeenProvider.overrideWith((ref, id) async => false),
  signersWithoutVaultProvider.overrideWith(
    (ref) async => (vaultId: vaultId, signers: await missing()),
  ),
];

final _unproven = {
  for (final reason in UnprovenReason.values)
    'unproven-${reason.name}': () => deskWith(unproven: [unproven(reason)]),
};

final _receives = {
  '7-receive-one': () => _receive(() async => [ravi]),
  '8-receive-two': () => _receive(() async => [maya, ravi]),
  '9-receive-checking': () => _receive(() => Completer<List<String>>().future),
  '9-receive-unknown': () => _receive(() async => throw StateError('offline')),
};

Future<void> _match(WidgetTester tester) async {
  final yes = find.textContaining('They match');
  for (var i = 0; i < 20 && yes.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pump();
  }
  await tester.ensureVisible(yes.last);
  await tester.pump();
  await tester.tap(yes.last);
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<void> _aside(WidgetTester tester) async {
  await _match(tester);
  await tester.ensureVisible(find.text('Set aside').last);
  await tester.pump();
  await tester.tap(find.text('Set aside').last);
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _shootPhone(
  WidgetTester tester,
  Map<
    String,
    (List<Override> Function(), Widget, Future<void> Function(WidgetTester)?)
  >
  shots,
) async {
  mockBridge();
  await tester.runAsync(kit.loadFonts);
  addTearDown(tester.view.reset);
  final root = Platform.environment['DESK_OUT'] ?? 'build/desk';
  final out = Directory('$root/setup-waits-phone')..createSync(recursive: true);
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = kit.smallPhone * 2;
  for (final MapEntry(key: name, value: (overrides, page, act))
      in shots.entries) {
    for (final scale in [1.0, 2.0]) {
      for (final (theme, data) in [
        ('dark', AppThemeData.dark),
        ('light', AppThemeData.light),
      ]) {
        final boundary = GlobalKey();
        final router = GoRouter(
          routes: [GoRoute(path: '/', builder: (_, _) => page)],
        );
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: overrides(),
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerConfig: router,
              builder: (context, child) => RepaintBoundary(
                key: boundary,
                child: AppTheme(
                  data: data,
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(scale),
                      disableAnimations: true,
                    ),
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        );
        await kit.settle(tester);
        await act?.call(tester);
        await kit.settle(tester, 3);
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final png = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          return bytes!.buffer.asUint8List();
        });
        File(
          '${out.path}/$name-360x${scale.toInt()}-$theme.png',
        ).writeAsBytesSync(png!);
        await tester.pumpWidget(const SizedBox.shrink());
        router.dispose();
      }
    }
  }
}

void main() {
  setUp(emptyPreferences);

  testWidgets('phone', (tester) async {
    const setup = SetupScreen(vaultId: vaultId);
    await _shootPhone(tester, {
      '0-invite': (_invite, setup, null),
      for (final MapEntry(key: name, value: wait) in _waits.entries)
        name: (() => _setup(wait), setup, _match),
      '6-aside': (() => _setup(_waits['2-signed']!), setup, _aside),
      for (final MapEntry(key: name, value: overrides) in _receives.entries)
        name: (overrides, const ReceiveScreen(), null),
      for (final MapEntry(key: name, value: overrides)
          in _unproven.entries) ...{
        '10-home-$name': (overrides, HomeView(onRefresh: () async {}), null),
        '11-status-$name': (overrides, const SyncStatusScreen(), null),
      },
    });
  });

  testWidgets('computer', (tester) async {
    await shootDesk(tester, 'setup-waits', [
      const DeskShot('0-invite', _invite, path: '/setup'),
      for (final MapEntry(key: name, value: wait) in _waits.entries)
        DeskShot(name, () => _setup(wait), path: '/setup', act: _match),
      DeskShot(
        '6-aside',
        () => _setup(_waits['2-signed']!),
        path: '/setup',
        act: _aside,
      ),
      for (final MapEntry(key: name, value: overrides) in _receives.entries)
        DeskShot(name, overrides, path: '/receive'),
      for (final MapEntry(key: name, value: overrides)
          in _unproven.entries) ...[
        DeskShot('10-home-$name', overrides),
        DeskShot('11-status-$name', overrides, path: '/status'),
      ],
    ]);
  });
}
