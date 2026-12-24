import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/zec_amount.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/vault.dart' show Balance;
import 'package:zafe/src/rust/frb_generated.dart';

import 'desktop_render_test.dart' show loadDesktopFonts;

const _payee = 'u1payee';

class _Api implements RustLibApi {
  @override
  rust.AddressCheck crateApiProposalsCheckAddress({
    required String networkName,
    required String address,
  }) => rust.AddressCheck(valid: address == _payee, reason: '');

  @override
  BigInt? crateApiProposalsParseZec({required String text}) =>
      parseZecAmount(text);

  @override
  int crateApiProposalsMemoLength({required String memo}) => memo.length;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _State extends VaultState {
  _State({required this.signer})
    : super(
        activeId: 'aa',
        balances: {
          'aa': Balance(
            height: 100,
            spendableZat: BigInt.from(123456789),
            lockedZat: BigInt.zero,
            changePendingZat: BigInt.zero,
            incomingPendingZat: BigInt.zero,
            totalZat: BigInt.from(123456789),
          ),
        },
      );

  final bool signer;

  @override
  bool get canSign => signer;
}

class _Vault extends VaultNotifier {
  _Vault({required this.signer});
  final bool signer;

  @override
  VaultState build() => _State(signer: signer);
}

class _Shown extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

class _Proposals extends ProposalsNotifier {
  _Proposals(this.answer);
  final Future<BigInt> Function() answer;

  @override
  ProposalsState build() => const ProposalsState(loaded: true);

  @override
  Future<BigInt> largestPayment({
    required List<rust.PaymentInput> others,
    required String address,
  }) => answer();
}

Future<void> _open(
  WidgetTester tester, {
  required Size size,
  required double scale,
  required Future<BigInt> Function() answer,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: ProviderScope(
        overrides: [
          vaultProvider.overrideWith(() => _Vault(signer: true)),
          proposalsProvider.overrideWith(() => _Proposals(answer)),
          privacyModeProvider.overrideWith(_Shown.new),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: AppTheme(data: AppThemeData.light, child: child!),
          ),
          home: SendScreen(
            prefill: SendPrefill(
              payments: [
                rust.PaymentInput(
                  address: _payee,
                  amountZat: BigInt.zero,
                  memo: '',
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));

  testWidgets('render the amount step after Send all', (tester) async {
    await tester.runAsync(loadDesktopFonts);
    for (final (size, scale) in [
      (const Size(390, 844), 1.0),
      (const Size(360, 640), 2.0),
    ]) {
      await _open(
        tester,
        size: size,
        scale: scale,
        answer: () async => BigInt.from(123454789),
      );
      await tester.tap(find.text('Send all'));
      await tester.pump();
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final out = Directory('build/screen_preview/old-vault')
          ..createSync(recursive: true);
        File(
          '${out.path}/send_all_${size.width.round()}.png',
        ).writeAsBytesSync(png!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
    }
  });
}
