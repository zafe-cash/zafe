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
import 'package:zafe/src/desktop/desk_machine_gate.dart';
import 'package:zafe/src/desktop/desk_security_chip.dart';
import 'package:zafe/src/desktop/desk_welcome.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/features/backup/export_screen.dart';
import 'package:zafe/src/features/backup/restore_screen.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/old_vault/old_vault_notice.dart';
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/received/received_screen.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/received.dart' as rust;
import 'package:zafe/src/rust/api/signing.dart' as signing;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'desktop_render_test.dart' show loadDesktopFonts;

const _txid =
    '83c52fae3762bea4c5ae0e7bf8e81865ae1a39dfc3875568bc47a896918f162f';

class _Api implements RustLibApi {
  @override
  int? crateApiProposalsNu7ActivationHeight({required String network}) => null;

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
  const _State([this.error]);

  final Object? error;

  @override
  Object? get syncError => error;

  @override
  rust.VaultSummary? get summary => const rust.VaultSummary(
    vaultId: 'v',
    name: 'Ops fund',
    network: 'test',
    address: 'u1',
    threshold: 2,
    members: ['a', 'b', 'c'],
    birthdayHeight: 2,
  );
}

class _Vault extends VaultNotifier {
  _Vault([this.error]);

  final Object? error;

  @override
  VaultState build() => _State(error);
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

class _Privacy extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

const _physical = signing.MachineCheck(
  verdict: signing.MachineVerdict.physical,
  reasons: ['no hypervisor flag'],
);

signing.AnchorState _anchor(
  signing.AnchorKind kind, {
  bool oneTap = true,
  List<String> reasons = const [],
  signing.MachineCheck machine = _physical,
}) => signing.AnchorState(
  kind: kind,
  reasons: reasons,
  oneTap: oneTap,
  failClosed: kind != signing.AnchorKind.tpm,
  machine: machine,
);

List<Override> _chip(
  signing.AnchorState state, [
  ChipHost host = ChipHost.windows,
]) => [
  anchorStateProvider.overrideWith((ref) async => state),
  chipHostProvider.overrideWithValue(host),
];

Widget _overStatus(Widget dialog, {Widget? under}) => Builder(
  builder: (context) => Stack(
    children: [
      under ?? const SyncStatusScreen(),
      Positioned.fill(child: ColoredBox(color: context.desk.scrim)),
      Center(
        child: Padding(padding: const EdgeInsets.all(24), child: dialog),
      ),
    ],
  ),
);

Widget _secureDialog({String? error, ChipHost host = ChipHost.windows}) =>
    _overStatus(
      DeskSecureDialog(
        host: host,
        initialError: error,
        secure: () async => throw StateError('not in a test'),
        onClose: (_) {},
      ),
    );

void main() {
  testWidgets('render desktop onboarding and detail pages', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    RustLib.initMock(api: _Api());
    await tester.runAsync(loadDesktopFonts);
    final out = Directory(
      Platform.environment['DESKTOP_PREVIEW_OUT'] ?? 'build/desktop_preview',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    final memory = _anchor(
      signing.AnchorKind.memory,
      reasons: const ['this computer is not secured with its TPM'],
    );
    final pages = <String, (Widget Function(), List<Override>)>{
      'create': (() => const CreateVaultScreen(), const []),
      'old-vault': (() => const OldVaultNoticeScreen(), const []),
      'no-new-vaults': (() => const NewVaultsStoppedScreen(), const []),
      'join': (() => const JoinVaultScreen(), const []),
      'restore': (() => const RestoreScreen(), const []),
      'export': (() => const ExportScreen(), const []),
      'status': (() => const SyncStatusScreen(), _chip(memory)),
      'status-chip-on': (
        () => const SyncStatusScreen(),
        _chip(_anchor(signing.AnchorKind.tpm)),
      ),
      'status-chip-mac': (
        () => const SyncStatusScreen(),
        _chip(memory, ChipHost.mac),
      ),
      'status-chip-appimage': (
        () => const SyncStatusScreen(),
        _chip(memory, ChipHost.appImage),
      ),
      'status-chip-vm': (
        () => const SyncStatusScreen(),
        _chip(
          _anchor(
            signing.AnchorKind.unavailable,
            oneTap: false,
            reasons: const ['this computer is a virtual machine: hypervisor'],
            machine: const signing.MachineCheck(
              verdict: signing.MachineVerdict.vm,
              reasons: ['hypervisor'],
            ),
          ),
        ),
      ),
      'status-chip-unavailable': (
        () => const SyncStatusScreen(),
        _chip(
          _anchor(
            signing.AnchorKind.unavailable,
            oneTap: false,
            reasons: const ['this OS gives no sleep clock'],
          ),
        ),
      ),
      'secure-dialog': (() => _secureDialog(), _chip(memory)),
      'secure-dialog-linux': (
        () => _secureDialog(host: ChipHost.linux),
        _chip(memory, ChipHost.linux),
      ),
      'secure-dialog-error': (
        () => _secureDialog(
          error:
              'Couldn\'t set up the security chip: the setup step failed (exit code 1).',
        ),
        _chip(memory),
      ),
      'vm-dialog': (
        () => _overStatus(
          under: DeskWelcome(adding: false, onCancel: () {}),
          DeskVmDialog(
            verdict: signing.MachineVerdict.vm,
            onBack: () {},
            onLink: () {},
          ),
        ),
        const [],
      ),
      'vm-dialog-uncertain': (
        () => _overStatus(
          under: DeskWelcome(adding: false, onCancel: () {}),
          DeskVmDialog(
            verdict: signing.MachineVerdict.uncertain,
            onBack: () {},
            onLink: () {},
          ),
        ),
        const [],
      ),
      'received': (() => const ReceivedScreen(txid: _txid), const []),
      'status-down': (() => const SyncStatusScreen(), _chip(memory)),
    };
    final only = Platform.environment['DESKTOP_ONLY'];
    final problems = <String>[];
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    for (final MapEntry(key: name, value: (build, extra)) in pages.entries) {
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
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
