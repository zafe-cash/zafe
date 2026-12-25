import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/features/link/link_screens.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/link.dart' as rust_link;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

const _vaultId = 'aa';

class _Api implements RustLibApi {
  @override
  rust_link.LinkCodeInfo crateApiLinkParseLinkCode({required String text}) =>
      rust_link.LinkCodeInfo(
        readerHex: 'cafe',
        server: 'https://relay.example',
        expiresAt: BigInt.from(4102444800),
        device: rust_link.LinkDevice.linux,
      );

  @override
  rust.VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      const rust.VaultSummary(
        vaultId: _vaultId,
        name: 'Ops fund',
        network: 'regtest',
        threshold: 2,
        members: ['a', 'b', 'c'],
        birthdayHeight: 2,
      );

  @override
  Future<List<rust_link.LinkedComputer>> crateApiLinkLinkedComputers({
    required List<int> seeds,
    required List<int> material,
  }) async => const [];

  final store = <String, String>{};

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => store[key];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async => store[key] = value;

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async => store.remove(key);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _api = _Api();

class _Vault extends VaultNotifier {
  @override
  VaultState build() => VaultState(
    vaults: [StoredVault(id: _vaultId, identity: Uint8List(32))],
    activeId: _vaultId,
  );
}

class _Fake {
  int grants = 0;
  int refusals = 0;
  int sends = 0;
  String? words = 'lamp river onion quiz';
  bool sendOk = true;
  Completer<void>? gate;

  LinkSteps get steps => LinkSteps(
    grant: () async {
      grants++;
      await gate?.future;
    },
    words: () async => words,
    send: () async {
      sends++;
      return sendOk && sends > 1;
    },
    refuse: () async => refusals++,
  );
}

Future<List<Object?>> _open(WidgetTester tester, _Fake fake) async {
  final results = <Object?>[];
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Center(
          child: GestureDetector(
            onTap: () async => results.add(await context.push<bool>('/check')),
            child: const Text('Open check'),
          ),
        ),
      ),
      GoRoute(
        path: '/check',
        builder: (_, _) => LinkCheckScreen(
          code: 'zafe-link-v1:00',
          steps: fake.steps,
          poll: const Duration(milliseconds: 10),
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [vaultProvider.overrideWith(_Vault.new)],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (_, child) =>
            AppTheme(data: AppThemeData.light, child: child!),
      ),
    ),
  );
  await tester.tap(find.text('Open check'));
  await _settle(tester);
  return results;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: _api));
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    _api.store.clear();
  });

  testWidgets('the grant comes first, then the words; backing out refuses', (
    tester,
  ) async {
    final fake = _Fake();
    final results = await _open(tester, fake);
    expect(fake.grants, 1);
    expect(find.text('lamp'), findsOneWidget);
    final pending = await tester.runAsync(() => LinkRecords.read(_vaultId));
    expect(pending!.single.linked, isFalse, reason: 'recorded before the tap');
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(fake.refusals, 1);
    expect(results, [null]);
  });

  testWidgets('They don\'t match refuses, and Scan again starts over', (
    tester,
  ) async {
    final fake = _Fake();
    final results = await _open(tester, fake);
    await tester.tap(find.text(kDontMatch));
    await _settle(tester);
    expect(fake.refusals, 1);
    expect(find.text('Not linked'), findsOneWidget);
    await tester.tap(find.text('Scan again'));
    await _settle(tester);
    expect(results, [true]);
    expect(fake.refusals, 1, reason: 'one refusal is enough');
  });

  testWidgets('Matching sends the view material and records the link', (
    tester,
  ) async {
    final fake = _Fake();
    final results = await _open(tester, fake);
    await tester.tap(find.text(kComparedAndMatch));
    await _settle(tester);
    expect(fake.sends, 2);
    expect(fake.refusals, 0);
    expect(results, [null]);
    final records = await tester.runAsync(() => LinkRecords.read(_vaultId));
    expect(records!.single.linked, isTrue);
    expect(records.single.noticeAt, isNotNull);
  });

  testWidgets('waiting for the computer shows no words and can\'t match', (
    tester,
  ) async {
    final fake = _Fake()..words = null;
    await _open(tester, fake);
    expect(find.text('Waiting for your computer'), findsOneWidget);
    await tester.tap(find.text(kComparedAndMatch));
    await _settle(tester);
    expect(fake.sends, 0);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(fake.refusals, 1, reason: 'a grant left waiting is refused');
  });

  testWidgets(
    'backing out while the grant is in flight revokes it once it lands',
    (tester) async {
      final fake = _Fake()..gate = Completer<void>();
      await _open(tester, fake);
      expect(find.text('Waiting for your computer'), findsOneWidget);
      await tester.tap(find.text(kDontMatch));
      await _settle(tester);
      expect(fake.refusals, 0, reason: 'nothing to refuse before the words');
      await tester.binding.handlePopRoute();
      await _settle(tester);
      fake.gate!.complete();
      await _settle(tester);
      expect(fake.refusals, 1);
      final records = await tester.runAsync(() => LinkRecords.read(_vaultId));
      expect(records, isEmpty);
    },
  );
}
