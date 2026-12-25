import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/home/home_parts.dart';
import 'package:zafe/src/core/layout/mobile/app_mobile_tab_bar.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/vaults/vault_emblem.dart';
import 'package:zafe/src/features/link/link_screens.dart';
import 'package:zafe/src/features/send/payment_request_screen.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/rust/api/payments.dart' show ScannedPayment;

const _me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const _alice =
    '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const _bob = 'c84d1e0f9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b9c8d7e6f5a4be8d7';
const _vaultId =
    '7b2e9c41d0a8f3e6b5c4d3e2f1a0b9c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2';

Future<void> _loadFonts() async {
  final families = <String, List<String>>{
    'DM Sans': ['Regular', 'Medium', 'SemiBold'],
    'JetBrains Mono': ['Regular', 'Medium'],
    'Space Grotesk': ['Medium', 'SemiBold'],
  };
  for (final MapEntry(key: family, value: weights) in families.entries) {
    final loader = FontLoader(family);
    final file = family.replaceAll(' ', '');
    for (final w in weights) {
      final bytes = File('assets/fonts/$file-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

Widget _tabs(int index) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
  child: AppMobileTabBar(
    items: const [
      AppMobileTabItem(iconName: AppIcons.home, label: 'Home'),
      AppMobileTabItem(iconName: AppIcons.history, label: 'Activity'),
      AppMobileTabItem(iconName: AppIcons.users, label: 'Signers'),
      AppMobileTabItem(iconName: AppIcons.cog, label: 'Settings'),
    ],
    currentIndex: index,
    onSelect: (_) {},
  ),
);

Widget _signers() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Material(
      color: colors.background.window,
      child: Column(
        children: [
          const SizedBox(height: 40),
          const MobileTopNav.back(title: 'Signers'),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: [
                MobileSurfaceCard(
                  cornerRadius: AppRadii.large,
                  child: Text(
                    '2 of 3 to send',
                    style: AppTypography.headlineSmall.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                MobileSurfaceCard(
                  cornerRadius: AppRadii.large,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SignerRow(keyHex: _me, me: _me, onTap: () {}),
                      SignerRow(
                        keyHex: _alice,
                        me: _me,
                        name: 'Treasurer Alice',
                        onTap: () {},
                      ),
                      SignerRow(
                        keyHex: _bob,
                        me: _me,
                        name: 'Bob',
                        onTap: () {},
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                AppButton(
                  expand: true,
                  variant: AppButtonVariant.secondary,
                  leading: const AppIcon(AppIcons.renew, size: 20),
                  onPressed: () {},
                  child: const Text('Replace a lost device'),
                ),
                const SizedBox(height: AppSpacing.s),
                AppButton(
                  expand: true,
                  variant: AppButtonVariant.secondary,
                  leading: const AppIcon(AppIcons.monitor, size: 20),
                  onPressed: () {},
                  child: const Text('Link a computer'),
                ),
              ],
            ),
          ),
          _tabs(2),
        ],
      ),
    );
  },
);

Widget _intro() => LinkIntroView(onScan: () {}, onBack: () {});

Widget _check() => LinkCheckView(
  vaultId: _vaultId,
  vaultName: 'Ops fund',
  rule: '2 of 3 to send',
  words: 'lamp river onion quiz',
  onMatch: () async {},
  onMismatch: () {},
  onBack: () {},
);

final _now = DateTime(2026, 12, 8, 14, 2);
final _today = _now.toUtc().millisecondsSinceEpoch ~/ 86400000;

Widget _linked() => LinkedComputersView(
  now: _now,
  rows: [
    ComputerRow(
      reader: _alice,
      name: 'Linux computer',
      linkedDay: DateTime(2026, 12, 6),
      lastSeenDay: _today,
      unknown: false,
    ),
  ],
  onUnlink: (_) {},
  onLinkAnother: () {},
  onBack: () {},
);

Widget _unknown() => LinkedComputersView(
  now: _now,
  rows: [
    ComputerRow(
      reader: _bob,
      name: 'Computer',
      linkedDay: DateTime(2026, 12, 7),
      lastSeenDay: _today,
      unknown: true,
    ),
    ComputerRow(
      reader: _alice,
      name: 'Windows computer',
      linkedDay: DateTime(2026, 12, 6),
      lastSeenDay: _today,
      unknown: false,
    ),
  ],
  onUnlink: (_) {},
  onLinkAnother: () {},
  onBack: () {},
);

Widget _request() => PaymentRequestView(
  from: 'From your computer',
  payments: [
    ScannedPayment(
      address:
          'u1k3v8mzq4c7d0w2p9xr5ye6t8n3h1jl0s4g7f2a9k5d8c3v6b1x4z7q0w3e6r9t2y5u8i1o4p7a0s3d6f9g2h5j8k1l4f6d8s0a',
      amountZat: BigInt.from(1250000000),
      memo: 'Grant: Q4 audit milestone',
      label: '',
      message: '',
    ),
  ],
  problem: '',
  vaults: const [
    PayFromVault(id: _vaultId, name: 'Ops fund', threshold: 2, members: 3),
  ],
  selectedId: _vaultId,
  onSelect: (_) {},
  confirmed: false,
  onConfirm: () {},
  onContinue: () {},
  onDecline: () {},
);

Widget _home() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Material(
      color: colors.background.window,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 40),
          const MobileTopNav.account(
            accountName: 'Ops fund',
            syncLabel: 'Synced',
            avatar: VaultEmblem(vaultId: _vaultId),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
                HomeBalanceCard(
                  totalZat: BigInt.from(4237485000),
                  fiatText: r'$5,668.30',
                  hidden: false,
                  onToggle: () {},
                  threshold: 2,
                  members: 3,
                ),
                const SizedBox(height: AppSpacing.s),
                Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        expand: true,
                        onPressed: () {},
                        leading: const AppIcon(AppIcons.plane, size: 20),
                        child: const Text('New payment'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: AppButton(
                        expand: true,
                        variant: AppButtonVariant.secondary,
                        onPressed: () {},
                        leading: const AppIcon(
                          AppIcons.arrowDownCircle,
                          size: 20,
                        ),
                        child: const Text('Receive'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                NoticeCard(
                  title: 'A computer you didn’t link',
                  body: 'It can see Ops fund’s balance and payments.',
                  onTap: () {},
                ),
                const SizedBox(height: AppSpacing.md),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xs,
                    AppSpacing.s,
                    AppSpacing.xs,
                    AppSpacing.s,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Needs you',
                        style: AppTypography.labelLarge.copyWith(
                          color: colors.text.brand,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s),
                      RequestCard(
                        tileKey: _me,
                        who: 'From your computer',
                        amount: '12.5',
                        detail: 'Grant: Q4 audit milestone · expires in 8 min',
                        action: 'Review',
                        onTap: () {},
                        onDecline: () {},
                        declineLabel: 'Discard',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _tabs(0),
        ],
      ),
    );
  },
);

void main() {
  testWidgets('render linked computer phone mocks', (tester) async {
    await tester.runAsync(_loadFonts);
    final out = Directory(
      Platform.environment['SCREEN_PREVIEW_OUT'] ?? 'build/screen_preview',
    )..createSync(recursive: true);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.reset);

    for (final (name, screen) in [
      ('signers', _signers),
      ('intro', _intro),
      ('check', _check),
      ('linked', _linked),
      ('unknown', _unknown),
      ('home', _home),
      ('request', _request),
    ]) {
      for (final (theme, data) in [
        ('dark', AppThemeData.dark),
        ('light', AppThemeData.light),
      ]) {
        final boundary = GlobalKey();
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('$name-$theme'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              scrollBehavior: const MaterialScrollBehavior().copyWith(
                scrollbars: false,
              ),
              home: RepaintBoundary(
                key: boundary,
                child: AppTheme(data: data, child: screen()),
              ),
            ),
          ),
        );
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 300));
        }
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final bytes = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          return data!.buffer.asUint8List();
        });
        final path = '${out.path}/link_${name}_$theme.png';
        File(path).writeAsBytesSync(bytes!);
        stdout.writeln(path);
      }
    }
  });

  testWidgets('linked computer screens fit 360x640 at 200 % text', (
    tester,
  ) async {
    await tester.runAsync(_loadFonts);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    for (final (name, screen) in [
      ('intro', _intro),
      ('check', _check),
      ('linked', _linked),
      ('unknown', _unknown),
      ('request', _request),
    ]) {
      for (final data in [AppThemeData.dark, AppThemeData.light]) {
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('fit-$name-${data.hashCode}'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: AppTheme(data: data, child: screen()),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        final error = tester.takeException();
        expect(error, isNull, reason: '$name: $error');
      }
    }
  });
}
