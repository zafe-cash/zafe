import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/desktop/desktop_page.dart';
import 'package:zafe/src/features/settings/relay_picker.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;

import '../tool/screens/desktop_render_test.dart' show loadDesktopFonts;
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/moves.dart';
import 'support/payments.dart';
import 'support/setup.dart';

class _NoVault extends FakeVaultState {
  @override
  Uint8List? get material => null;

  @override
  rust.VaultSummary? get summary => null;

  @override
  List<StoredVault> get vaults => const [];
}

typedef _Open = ({String at, Object? extra, List<Override> Function() from});

List<Override> _member() => deskWith(
  items: [asked],
  changes: [changeWords],
  policy: policyNow(changes: [limitChange('p1', policy: policyOf(200))]),
);

List<Override> _nobody() => deskWith(vault: _NoVault());

_Open _in(
  String at, {
  Object? extra,
  List<Override> Function() from = _member,
}) => (at: at, extra: extra, from: from);

final Map<String, _Open> _screens = {
  '/link': _in('/link', from: _nobody),
  '/welcome': _in('/welcome', from: _nobody),
  '/create': _in('/create', from: _nobody),
  '/join': _in('/join', from: _nobody),
  '/scan-invite': _in('/scan-invite', from: _nobody),
  '/scan-relay': _in('/scan-relay'),
  '/restore': _in('/restore', from: _nobody),
  '/no-backup': _in('/no-backup', from: _nobody),
  '/setup': _in(
    '/setup',
    from: () => deskWith(notifier: () => SetupVault(setupProgress())),
  ),
  '/zcash-server': _in('/zcash-server'),
  '/pick-server': _in(
    '/pick-server',
    extra: const RelayPickerArgs(
      title: 'Move to',
      selectedUrl: 'https://relay.dao.org',
      currentUrl: 'https://server.zafe.cash',
    ),
  ),
  '/scan-link': _in('/scan-link'),
  '/linked-computers': _in('/linked-computers'),
  '/link-check': _in('/link-check'),
  '/scan-recipient': _in('/scan-recipient'),
  '/joined': _in(
    '/joined',
    from: () => deskWith(vault: JoinedVaultState(total: 0)),
  ),
  '/join-words': _in(
    '/join-words',
    from: () => deskWith(vault: JoinedVaultState(total: 0), inEffect: false),
  ),
  '/signers/change': _in('/signers/change'),
  '/signers/change/:id': _in('/signers/change/${changeWords.id}'),
  '/signers/change/:id/invite': _in('/signers/change/${changeWords.id}/invite'),
  '/signers/change/:id/words/:joiner': _in(
    '/signers/change/${changeWords.id}/words/$nina',
  ),
  '/home': _in('/home'),
  '/activity': _in('/activity'),
  '/signers': _in('/signers'),
  '/settings': _in('/settings'),
  '/receive': _in('/receive'),
  '/unapproved': _in('/unapproved'),
  '/left/:txid': _in('/left/gone'),
  '/received/:txid': _in('/received/gone'),
  '/export': _in('/export'),
  '/backup-prompt': _in('/backup-prompt'),
  '/computer-password': _in('/computer-password'),
  '/diagnostics': _in('/diagnostics'),
  '/licenses': _in('/licenses'),
  '/status': _in('/status'),
  '/vault-server': _in('/vault-server'),
  '/vault-server/follow': _in(
    '/vault-server/follow?link=${Uri.encodeQueryComponent(moveLinkTo(vaultId))}',
  ),
  '/vault-server/link': _in('/vault-server/link'),
  '/vault-server/link/scan': _in('/vault-server/link/scan'),
  '/vault-server/moved': _in('/vault-server/moved'),
  '/vaults': _in('/vaults'),
  '/vault-protection': _in('/vault-protection'),
  '/spending-policy': _in('/spending-policy'),
  '/spending-policy/edit': _in('/spending-policy/edit'),
  '/spending-policy/change/:id': _in('/spending-policy/change/p1'),
  '/payment-request': _in('/payment-request'),
  '/send': _in('/send'),
  '/proposal/:id': _in('/proposal/${asked.id}'),
  '/proposal/:id/send': _in('/proposal/${asked.id}/send'),
};

Set<String> _paths(List<RouteBase> routes, [String above = '']) => {
  for (final route in routes) ...[
    if (route case GoRoute(:final path)) _join(above, path),
    ..._paths(
      route.routes,
      route is GoRoute ? _join(above, route.path) : above,
    ),
  ],
};

String _join(String above, String path) =>
    path.startsWith('/') ? path : '$above/$path';

void main() {
  setUpAll(() {
    mockBridge();
    emptyPreferences();
  });

  testWidgets('every route a computer can open has a computer layout', (
    tester,
  ) async {
    onLinux();
    FakeApi.answers['CheckLightwalletd'] = (_) => Future.value(tipHeight);
    addTearDown(FakeApi.answers.clear);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => '/nowhere',
    );
    await tester.runAsync(loadDesktopFonts);
    addTearDown(tester.view.reset);
    final router = await pumpDesk(tester, overrides: _member());
    final paths = _paths(router.configuration.routes);
    final problems = <String>[
      for (final path in paths.difference(_screens.keys.toSet()))
        '$path: new route. Give it a computer layout, then list it here.',
      for (final path in _screens.keys.toSet().difference(paths))
        '$path: no longer a route',
    ];
    for (final MapEntry(key: path, value: screen) in _screens.entries) {
      await tester.pumpWidget(const SizedBox.shrink());
      final opened = await pumpDesk(
        tester,
        overrides: screen.from(),
        path: screen.at,
        extra: screen.extra,
        size: const Size(1280, 800),
      );
      final at = opened.state.fullPath;
      if (at != path) problems.add('$path: opened $at instead');
      for (final phone in [DeskSubPage, DeskLegacyPage]) {
        if (find.byType(phone).evaluate().isNotEmpty) {
          problems.add('$path: shows the phone layout ($phone)');
        }
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    offLinux();
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
