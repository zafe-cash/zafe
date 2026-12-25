import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/old_vault/old_vault_words.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

const _me = '1d426b3769983ed225fd919e80f48a4de61c76cdf31e4c805e78b81873000bef';

class _Api implements RustLibApi {
  @override
  String crateApiVaultIdentityPublicKey({required List<int> seeds}) => _me;

  @override
  rust.InviteInfo crateApiVaultParseInvite({required String invite}) =>
      const rust.InviteInfo(
        vaultId: 'aa',
        name: 'Grants committee',
        threshold: 2,
        members: 3,
        creatorHex: _me,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Vault extends VaultNotifier {
  _Vault({required this.creator, required this.joined, this.words});
  final bool creator;
  final int joined;
  final String? words;
  int renewed = 0;

  @override
  VaultState build() => VaultState(
    vaults: [StoredVault(id: 'aa', identity: Uint8List(32), invite: 'invite')],
    activeId: 'aa',
    membership: rust.SetupProgress(
      members: [for (var i = 0; i < joined; i++) i == 0 ? _me : '$i$_me'],
      sealed: words != null,
      isCreator: creator,
      safetyNumber: words,
      waitingFor: const [],
      started: false,
      keygenWaitingFor: const [],
    ),
  );

  @override
  Future<rust.SetupProgress> setupStep({String? confirmed}) async =>
      state.membership!;

  @override
  Future<void> renewInvite() async => renewed++;
}

Future<_Vault> _open(
  WidgetTester tester, {
  bool creator = true,
  int joined = 1,
  String? words,
  Size size = const Size(360, 640),
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = defaultTargetPlatform == TargetPlatform.linux
      ? const Size(1280, 800)
      : size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({kNotificationsPrimedKey: true});
  final vault = _Vault(creator: creator, joined: joined, words: words);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [vaultProvider.overrideWith(() => vault)],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: AppTheme(data: AppThemeData.light, child: child!),
        ),
        home: const SetupScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return vault;
}

const _everywhere = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.linux,
});

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));

  testWidgets(
    'an unfinished setup offers its way out instead of an invite',
    variant: _everywhere,
    (tester) async {
      for (final (creator, words, button) in [
        (true, kSetupStoppedCreator, 'Cancel setup'),
        (false, kSetupStoppedMember, 'Leave setup'),
      ]) {
        for (final scale in [1.0, 2.0]) {
          final vault = await _open(tester, creator: creator, scale: scale);
          expect(find.text(words), findsOneWidget);
          expect(find.byType(PrettyQrView), findsNothing);
          expect(find.text('Invite members'), findsNothing);
          expect(find.textContaining('your turn'), findsNothing);
          expect(vault.renewed, 0);
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.text(button));
          await tester.pump();
          await tester.tap(find.text(button));
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            find.text(creator ? 'Cancel this setup?' : 'Leave this setup?'),
            findsOneWidget,
          );
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a setup everyone joined goes on', variant: _everywhere, (
    tester,
  ) async {
    await _open(tester, joined: 3);
    expect(find.text(kSetupStoppedCreator), findsNothing);
    expect(find.byType(PrettyQrView), findsNothing);
    await _open(tester, joined: 3, words: 'regular fancy about business');
    expect(find.text(kSetupStoppedCreator), findsNothing);
    expect(find.text('They match'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
