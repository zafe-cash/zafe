import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/features/link/link_screens.dart';
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/features/vaults/vault_actions.dart';
import 'package:zafe/src/providers/vault_provider.dart'
    show SetupLeft, UnlinkedAll;
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/rust/api/link.dart' show LinkDevice;

import 'support/fakes.dart';
import 'support/fonts.dart';

class _Vault extends FakeVault {
  _Vault(this.unlinked, this.calls) : super(TwoVaultsState());
  final UnlinkedAll unlinked;
  final List<String> calls;

  @override
  Future<UnlinkedAll> unlinkEveryComputer(
    String id, {
    Duration limit = const Duration(seconds: 20),
  }) async {
    calls.add('unlink');
    return unlinked;
  }

  @override
  Future<SetupLeft> removeVault(
    String id, {
    required ToldOfKey told,
    bool leaveComputers = false,
  }) async {
    calls.add(leaveComputers ? 'remove' : 'remove and unlink');
    return SetupLeft.gone;
  }
}

Future<void> _openDialog(WidgetTester tester) async {
  await tester.tap(find.text('Open'));
  for (
    var i = 0;
    i < 1000 && find.text('Remove from this phone').evaluate().isEmpty;
    i++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  await settleTaps(tester);
}

Future<List<String>> _ask(
  WidgetTester tester, {
  UnlinkedAll unlinked = (left: 0, isListed: true),
  bool computer = true,
  int? threshold = 2,
}) async {
  mockBridge();
  emptyPreferences();
  FakeApi.keptLinks.clear();
  ZafeSecureStore.instance.forgetTurns();
  if (computer) {
    await tester.runAsync(
      () => LinkRecords.put(
        vaultId,
        LinkRecord(
          reader: 'aa',
          device: LinkDevice.linux,
          at: DateTime(2026, 12, 24),
          state: LinkState.linked,
        ),
      ),
    );
  }
  final calls = <String>[];
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => confirmRemoveVault(
              context,
              ref,
              vaultId: vaultId,
              name: 'Grants',
              threshold: threshold,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
      GoRoute(path: '/home', builder: (_, _) => const SizedBox.shrink()),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: vaultOverrides(
        items: const [],
        calls: [],
        notifier: () => _Vault(unlinked, calls),
      ),
      child: MaterialApp.router(
        routerConfig: router,
        builder: (_, child) => AppTheme(data: AppThemeData.dark, child: child!),
      ),
    ),
  );
  await _openDialog(tester);
  return calls;
}

void main() {
  testWidgets('a vault whose data can\'t be read still says a key goes', (
    tester,
  ) async {
    final calls = await _ask(tester, computer: false, threshold: null);
    expect(
      find.text(
        'This deletes your key from this phone. If too few signers keep '
        'theirs, the funds are lost for good.\n\nNo backup was made on this '
        'phone.',
      ),
      findsOne,
    );
    await tester.tap(find.text('Remove from this phone'));
    await settleTaps(tester);
    expect(calls, ['unlink', 'remove']);
  });

  testWidgets('a vault without computers says nothing about them', (
    tester,
  ) async {
    final calls = await _ask(tester, computer: false);
    expect(find.textContaining('unlinks'), findsNothing);
    await tester.tap(find.text('Remove from this phone'));
    await settleTaps(tester);
    expect(calls, ['unlink', 'remove'], reason: 'one may be unknown here');
  });

  testWidgets('a server that doesn\'t answer is said before removing', (
    tester,
  ) async {
    final calls = await _ask(
      tester,
      computer: false,
      unlinked: (left: 0, isListed: false),
    );
    await tester.tap(find.text('Remove from this phone'));
    await settleTaps(tester);
    expect(find.text('Couldn\'t check for linked computers'), findsOne);
    expect(calls, ['unlink']);
    await tester.tap(find.text('Remove anyway'));
    await settleTaps(tester);
    expect(calls, ['unlink', 'remove']);
  });

  testWidgets('removing says it unlinks the computer, then does it', (
    tester,
  ) async {
    final calls = await _ask(tester);
    expect(
      find.textContaining('It also unlinks the linked computer.'),
      findsOne,
    );
    await tester.tap(find.text('Remove from this phone'));
    await settleTaps(tester);
    expect(calls, ['unlink', 'remove']);
  });

  testWidgets('a computer that stays linked is said before removing', (
    tester,
  ) async {
    final calls = await _ask(tester, unlinked: (left: 1, isListed: true));
    await tester.tap(find.text('Remove from this phone'));
    await settleTaps(tester);
    expect(find.text('A computer is still linked'), findsOne);
    await tester.tap(find.text('Keep it'));
    await settleTaps(tester);
    expect(calls, ['unlink']);
    await _openDialog(tester);
    await tester.tap(find.text('Remove from this phone'));
    await settleTaps(tester);
    await tester.tap(find.text('Remove anyway'));
    await settleTaps(tester);
    expect(calls, ['unlink', 'unlink', 'remove']);
  });

  testWidgets('on a small screen the words must be seen before they match', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    await tester.runAsync(loadAppFonts);
    var matched = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: AppTheme(
            data: AppThemeData.dark,
            child: LinkCheckView(
              vaultId: vaultId,
              vaultName: 'Grants',
              rule: '2 of 3 to send',
              words: 'lamp river onion quiz',
              onMatch: () async => matched = true,
              onMismatch: () {},
            ),
          ),
        ),
      ),
    );
    await settleTaps(tester);
    expect(find.text(kComparedAndMatch), findsNothing);
    for (var i = 0; i < 8 && !matched; i++) {
      final match = find.text(kComparedAndMatch);
      final next = match.evaluate().isEmpty ? find.text('See the rest') : match;
      await tester.ensureVisible(next);
      await tester.pump();
      await tester.tap(next);
      await settleTaps(tester);
    }
    expect(matched, isTrue);
  });
}
