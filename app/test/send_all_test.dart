import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/zec_amount.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/vault.dart' show Balance, VaultSummary;
import 'package:zafe/src/rust/frb_generated.dart';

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
  _State({required this.signer, int spendable = 123456789})
    : super(
        activeId: 'aa',
        balances: {
          'aa': Balance(
            height: 100,
            spendableZat: BigInt.from(spendable),
            lockedZat: BigInt.zero,
            changePendingZat: BigInt.zero,
            incomingPendingZat: BigInt.zero,
            totalZat: BigInt.from(spendable),
          ),
        },
      );

  final bool signer;

  @override
  VaultSummary get summary => const VaultSummary(
    vaultId: 'aa',
    name: 'Grants',
    network: 'regtest',
    address: 'u1vault',
    threshold: 2,
    members: ['a', 'b', 'c'],
    birthdayHeight: 2,
  );

  @override
  bool get canSign => signer;
}

class _Vault extends VaultNotifier {
  _Vault({required this.signer, this.synced = 123456789});
  final bool signer;
  final int synced;

  @override
  VaultState build() => _State(signer: signer);

  @override
  Future<void> syncToEnd() async =>
      state = _State(signer: signer, spendable: synced);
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
  Future<BigInt> estimateFee(List<rust.PaymentInput> payments) async =>
      BigInt.from(2000);

  @override
  Future<BigInt> largestPayment({
    required List<rust.PaymentInput> others,
    required String address,
  }) => answer();
}

Future<void> _open(
  WidgetTester tester, {
  bool signer = true,
  int synced = 123456789,
  required Future<BigInt> Function() answer,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        vaultProvider.overrideWith(
          () => _Vault(signer: signer, synced: synced),
        ),
        proposalsProvider.overrideWith(() => _Proposals(answer)),
        privacyModeProvider.overrideWith(_Shown.new),
      ],
      child: MaterialApp(
        builder: (_, child) =>
            AppTheme(data: AppThemeData.light, child: child!),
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
  );
  await tester.pump();
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));

  testWidgets('Send all fills in the exact amount', (tester) async {
    await _open(tester, answer: () async => BigInt.from(123454789));
    await tester.tap(find.text('Send all'));
    await tester.pump();
    await tester.pump();
    expect(find.text('1.23454789'), findsOneWidget);
    expect(find.textContaining('again for the rest'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Finish & review'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2 of 3 signers'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a balance below the fee says so', (tester) async {
    await _open(
      tester,
      answer: () async => throw const ZafeError(
        kind: ZafeErrorKind.insufficientFunds,
        message: '',
        endpoint: ZafeEndpoint.none,
        members: [],
      ),
    );
    await tester.tap(find.text('Send all'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('What\'s left can\'t pay the network fee'),
      findsOneWidget,
    );
  });

  testWidgets('any other failure reads as a sentence', (tester) async {
    for (final (kind, words) in [
      (
        ZafeErrorKind.walletDatabase,
        'This phone couldn\'t read the vault\'s wallet data. Try again.',
      ),
      (
        ZafeErrorKind.invalidInput,
        'Too many small payments came in to send this at once. Send part of it '
            'first.',
      ),
      (
        ZafeErrorKind.other,
        'Couldn\'t work it out. Enter part of the balance instead.',
      ),
    ]) {
      await _open(
        tester,
        answer: () async => throw ZafeError(
          kind: kind,
          message: kind == ZafeErrorKind.invalidInput
              ? 'too many small payments came in to send this at once. Send '
                    'part of it first'
              : 'TransactionTooLarge { estimated_size: 2000001 }',
          endpoint: ZafeEndpoint.none,
          members: const [],
        ),
      );
      await tester.tap(find.text('Send all'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('TransactionTooLarge'), findsNothing);
      expect(find.text(words), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a payment that can\'t carry it all says to go again', (
    tester,
  ) async {
    await _open(tester, answer: () async => BigInt.from(50000000));
    await tester.tap(find.text('Send all'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    final again = find.text(
      'The most one payment can carry. Use Send all again for the rest.',
    );
    expect(find.text('0.5'), findsOneWidget);
    expect(again, findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '0.4');
    await tester.pump();
    expect(again, findsNothing);
  });

  testWidgets('money spent since the last sync is not left for later', (
    tester,
  ) async {
    await _open(
      tester,
      synced: 50002000,
      answer: () async => BigInt.from(50000000),
    );
    await tester.tap(find.text('Send all'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.text('0.5'), findsOneWidget);
    expect(find.textContaining('again for the rest'), findsNothing);
  });

  testWidgets('money that arrived since the last sync is sent too', (
    tester,
  ) async {
    await _open(
      tester,
      synced: 200002000,
      answer: () async => BigInt.from(200000000),
    );
    await tester.tap(find.text('Send all'));
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Finish & review'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2 of 3 signers'), findsOneWidget);
  });

  testWidgets('a linked computer has no Send all', (tester) async {
    await _open(
      tester,
      signer: false,
      answer: () async => throw UnimplementedError(),
    );
    expect(find.text('Send all'), findsNothing);
  });
}
