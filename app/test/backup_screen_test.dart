import 'package:file_picker/file_picker.dart' show FilePickerPlatform;
import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:zafe/src/core/errors/sync_failure.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart';
import 'package:zafe/src/features/backup/export_screen.dart';
import 'package:zafe/src/rust/api/backup.dart' as rust;
import 'package:zafe/src/rust/api/names.dart' as rust_names;
import 'package:zafe/src/rust/frb_generated.dart';

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/saver.dart';
import 'support/fakes.dart';

class _Api extends FakeApi {
  Object? refused;

  @override
  String crateApiBackupSuggestBackupPassphrase() =>
      List.filled(12, 'zebra').join(' ');

  @override
  Future<rust.ExportedBackup> crateApiBackupExportVaultBackup({
    required List<int> seeds,
    required List<int> material,
    required String invite,
    required List<rust_names.SignerName> names,
    required String passphrase,
  }) async {
    if (refused case final error?) throw error;
    return rust.ExportedBackup(
      bytes: Uint8List.fromList([1]),
      text: 'zafe-backup',
    );
  }
}

class _Vault extends FakeVaultState {
  @override
  String? get invite => 'zafe-invite-v4:abc';
}

ZafeError _error(ZafeErrorKind kind) =>
    ZafeError(kind: kind, message: 'detail', endpoint: ZafeEndpoint.relay);

final _damaged = _error(ZafeErrorKind.logCopyInvalid);

void main() {
  final api = _Api();
  TestWidgetsFlutterBinding.ensureInitialized();
  final support = Directory.systemTemp.createTempSync('zafe-backup-screen');

  setUpAll(() async {
    await loadFonts();
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('xyz.zafe/clipboard'),
          (_) async => null,
        );
  });
  setUp(() {
    api.refused = null;
    VaultSummaries.forgetQueue();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final vaults = Directory('${support.path}/vaults');
    if (vaults.existsSync()) vaults.deleteSync(recursive: true);
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester tester,
    String from, {
    Size size = const Size(600, 1600),
    double textScale = 1,
    Object? relayError,
    List<Override> overrides = const [],
    FakeVault Function()? notifier,
  }) async {
    await pumpRoute(
      tester,
      location: from,
      size: size,
      textScale: textScale,
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          vault: _Vault(),
          notifier: notifier,
          relayError: relayError,
        ),
        ...overrides,
      ],
      routes: {
        '/backup-prompt': (_) => const BackupPromptScreen(),
        '/settings': (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () => context.push('/export'),
            child: const Text('SETTINGS ROUTE'),
          ),
        ),
        '/export': (s) =>
            ExportScreen(thenHome: s.uri.queryParameters['then'] == 'home'),
        '/home': (_) => const Text('HOME ROUTE'),
        '/status': (_) => const Text('STATUS ROUTE'),
      },
    );
  }

  Future<void> make(WidgetTester tester) async {
    await tester.tap(find.text('I saved them'));
    await settle(tester);
    for (var i = 0; i < 3; i++) {
      await tester.enterText(find.byType(TextField).at(i), 'zebra');
    }
    await settle(tester);
    await tester.tap(find.text('Create backup'));
    await settle(tester);
  }

  Future<bool> isMarked(WidgetTester tester, [String id = vaultId]) async {
    final kept = await tester.runAsync(() => VaultSummaries.read(id));
    return kept?.backedUp ?? false;
  }

  Future<void> settleUntil(WidgetTester tester, Finder shown) async {
    final waited = Stopwatch()..start();
    do {
      await settle(tester);
    } while (shown.evaluate().isEmpty && waited.elapsed.inSeconds < 20);
    expect(shown, findsOneWidget);
  }

  Future<void> copy(WidgetTester tester, {required Finder until}) async {
    await tester.tap(find.text('Copy as text'));
    await settleUntil(tester, until);
  }

  testWidgets('checking the words starts at the top on a small phone', (
    tester,
  ) async {
    await open(tester, '/export', size: const Size(320, 568), textScale: 2);
    await settle(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
    await settle(tester);
    await tester.tap(find.text('I saved them'));
    await settle(tester);
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(list.position.maxScrollExtent, greaterThan(0));
    expect(list.position.pixels, 0);
  });

  testWidgets('a copied backup counts once I say it is saved', (tester) async {
    await open(tester, '/backup-prompt');
    await tester.tap(find.text('Back up now'));
    await settle(tester);
    await make(tester);
    expect(find.text('Backup ready'), findsOneWidget);
    expect(find.text(kDidYouSave), findsNothing);
    await copy(tester, until: find.text(kSavedIt));
    expect(find.text(kDidYouSave), findsOneWidget);
    expect(await isMarked(tester), isFalse, reason: 'a copy is no backup yet');
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Leave without the backup?'), findsOneWidget);
    await tester.tap(find.text('Stay'));
    await settle(tester);
    expect(await isMarked(tester), isFalse);
    await tester.tap(find.text(kSavedIt));
    final leaving = Stopwatch()..start();
    do {
      await settle(tester);
    } while (find.text('HOME ROUTE').evaluate().isEmpty &&
        leaving.elapsed.inSeconds < 20);
    expect(await isMarked(tester), isTrue);
    expect(find.text('Later'), findsNothing);
    expect(find.text('HOME ROUTE'), findsOneWidget);

    for (final isDesktop in [false, true]) {
      debugDefaultTargetPlatformOverride = isDesktop
          ? TargetPlatform.linux
          : null;
      try {
        await tester.pumpWidget(const SizedBox());
        await open(tester, '/settings', size: const Size(1280, 1600));
        await tester.tap(find.text('SETTINGS ROUTE'));
        await settle(tester);
        await make(tester);
        await copy(tester, until: find.text(kSavedIt));
        await tester.tap(find.text(kSavedIt));
        final waited = Stopwatch()..start();
        do {
          await settle(tester);
        } while (find.text('SETTINGS ROUTE').evaluate().isEmpty &&
            waited.elapsed.inSeconds < 20);
        expect(find.text('SETTINGS ROUTE'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }
    await tester.pump(const Duration(minutes: 2));
  });

  for (final isDesktop in [false, true]) {
    final where = isDesktop ? 'computer' : 'phone';
    Future<SwitchingVault> ready(WidgetTester tester) async {
      final vaults = SwitchingVault();
      await open(
        tester,
        '/settings',
        size: const Size(1280, 1600),
        notifier: () => vaults,
      );
      await tester.tap(find.text('SETTINGS ROUTE'));
      await settle(tester);
      await make(tester);
      expect(find.text('Backup ready'), findsOneWidget);
      return vaults;
    }

    testWidgets('$where: the vault it was opened for is the one marked', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = isDesktop
          ? TargetPlatform.linux
          : null;
      try {
        final vaults = await ready(tester);
        vaults.show(TwoVaultsState(open: 'other'));
        await settle(tester);
        await copy(tester, until: find.text(kSavedIt));
        await tester.tap(find.text(kSavedIt));
        await settle(tester);
        expect(await isMarked(tester), isTrue);
        expect(await isMarked(tester, 'other'), isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
      await tester.pump(const Duration(minutes: 2));
    });

    testWidgets('$where: a backup of keys the vault left is not marked', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = isDesktop
          ? TargetPlatform.linux
          : null;
      try {
        final vaults = await ready(tester);
        await copy(tester, until: find.text(kSavedIt));
        vaults.show(TwoVaultsState(keys: const [3]));
        await settle(tester);
        await tester.tap(find.text(kSavedIt));
        await settle(tester);
        expect(shownText(tester), contains('The vault changed after'));
        expect(await isMarked(tester), isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
      await tester.pump(const Duration(minutes: 2));
    });
  }

  for (final (result, marked) in [
    ('dev.fluttercommunity.plus/share/unavailable', false),
    ('', false),
    ('com.example.files', true),
  ]) {
    testWidgets('sharing that ends as "$result" marks it: $marked', (
      tester,
    ) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      addTearDown(() => messenger.setMockMethodCallHandler(share, null));
      await open(tester, '/settings');
      await tester.tap(find.text('SETTINGS ROUTE'));
      await settle(tester);
      await make(tester);
      var isShared = false;
      messenger.setMockMethodCallHandler(share, (_) async {
        isShared = true;
        return result;
      });
      await tester.tap(find.text('Share backup file'));
      final waited = Stopwatch()..start();
      while (!isShared && waited.elapsed.inSeconds < 20) {
        await settle(tester);
      }
      expect(isShared, isTrue);
      if (marked) {
        await settleUntil(tester, find.text('SETTINGS ROUTE'));
      } else if (result.contains('unavailable')) {
        await settleUntil(tester, find.text(kDidYouSave));
      } else {
        for (var i = 0; i < 4; i++) {
          await settle(tester);
        }
      }
      expect(await isMarked(tester), marked);
      expect(
        find.text(kDidYouSave),
        result.contains('unavailable') ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('SETTINGS ROUTE'),
        marked ? findsOneWidget : findsNothing,
      );
      if (!result.contains('unavailable')) return;
      await tester.tap(find.text(kSavedIt));
      await settle(tester);
      expect(await isMarked(tester), isTrue);
    });
  }

  for (final (where, isKept) in [
    (Uri.parse('content://downloads/1'), true),
    (null, false),
  ]) {
    testWidgets('saving the file on the phone to $where marks it: $isKept', (
      tester,
    ) async {
      final before = FilePickerPlatform.instance;
      addTearDown(() => FilePickerPlatform.instance = before);
      final saver = Saver(where);
      FilePickerPlatform.instance = saver;
      await open(tester, '/settings');
      await tester.tap(find.text('SETTINGS ROUTE'));
      await settle(tester);
      await make(tester);
      await tester.tap(find.text('Save backup file'));
      for (var i = 0; i < 4; i++) {
        await settle(tester);
      }
      expect(saver.name, endsWith('.zafebackup'));
      expect(saver.bytes, isNotEmpty);
      expect(await isMarked(tester), isKept);
      expect(
        find.text('SETTINGS ROUTE'),
        isKept ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('leaving before the file is kept asks first', (tester) async {
    await open(tester, '/settings');
    await tester.tap(find.text('SETTINGS ROUTE'));
    await settle(tester);
    await make(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Leave without the backup?'), findsOneWidget);
    await tester.tap(find.text('Stay'));
    await settle(tester);
    expect(find.text('Backup ready'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.tap(find.text('Leave'));
    await settle(tester);
    expect(find.text('SETTINGS ROUTE'), findsOneWidget);
  });

  for (final isDesktop in [false, true]) {
    final where = isDesktop ? 'computer' : 'phone';
    Future<void> on(Future<void> Function(Size size, double scale) act) async {
      debugDefaultTargetPlatformOverride = isDesktop
          ? TargetPlatform.linux
          : null;
      try {
        await (isDesktop
            ? act(const Size(1280, 1600), 1)
            : act(const Size(360, 640), 2));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    testWidgets('$where: a damaged history is read again before the backup', (
      tester,
    ) async {
      await on((size, scale) async {
        await open(
          tester,
          '/export',
          size: size,
          textScale: scale,
          relayError: _damaged,
        );
        await settle(tester);
        expect(shownText(tester), contains('saved history is damaged'));
        expect(find.text('I saved them'), findsNothing);
        await tester.tap(find.text(reloadHistoryLabel));
        await settle(tester);
        expect(shownText(tester), contains('12 words'));
        expect(shownText(tester), isNot(contains('history is damaged')));
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('$where: a refused backup offers the history, then goes on', (
      tester,
    ) async {
      await on((_, _) async {
        await open(tester, '/export', size: const Size(1280, 1600));
        api.refused = _damaged;
        await make(tester);
        expect(find.text('Backup ready'), findsNothing);
        api.refused = null;
        await tester.tap(find.text(reloadHistoryLabel));
        await settle(tester);
        await tester.tap(find.text('Create backup'));
        await settle(tester);
        expect(find.text('Backup ready'), findsOneWidget);
      });
    });

    testWidgets('$where: another history leads to Status', (tester) async {
      await on((size, scale) async {
        await open(
          tester,
          '/export',
          size: size,
          textScale: scale,
          relayError: _damaged,
        );
        await settle(tester);
        final proposals = ProviderScope.containerOf(
          tester.element(find.byType(ExportScreen)),
        ).read(proposalsProvider.notifier);
        (proposals as RecordingProposals).refuseHistory = _error(
          ZafeErrorKind.relayForked,
        );
        expect(find.text('Open Status'), findsNothing);
        await tester.tap(find.text(reloadHistoryLabel));
        await settle(tester);
        await tester.tap(find.text('Open Status'));
        await settle(tester);
        expect(find.text('STATUS ROUTE'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('the back-up reminder says the history comes first', (
    tester,
  ) async {
    for (final (error, says) in [
      (_damaged, backUpNeedsHistory),
      (null, 'It holds money'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await pumpRoute(
        tester,
        location: '/home',
        size: const Size(360, 640),
        textScale: 2,
        routes: {'/home': (_) => HomeView(onRefresh: () async {})},
        overrides: [
          ...vaultOverrides(
            items: const [],
            calls: [],
            vault: _Vault(),
            relayError: error,
          ),
          ...homeOverrides(isBackedUp: false),
        ],
      );
      await settle(tester);
      await tester.scrollUntilVisible(
        find.textContaining(says),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Back up this vault'), findsOneWidget);
    }
  });
}
