import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/layout/mobile/app_mobile_tab_bar.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/point_row.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/onboarding/onboarding_art.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/vaults/vault_emblem.dart';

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

Widget _computerRow(BuildContext context, String title, String detail) {
  final colors = context.colors;
  return Row(
    children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: colors.background.brandAlpha,
          borderRadius: BorderRadius.circular(AppRadii.medium),
        ),
        alignment: Alignment.center,
        child: AppIcon(AppIcons.monitor, size: 22, color: colors.text.brand),
      ),
      const SizedBox(width: AppSpacing.s),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              detail,
              style: AppTypography.labelMedium.copyWith(
                color: colors.text.secondary,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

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

Widget _intro() => ZafeScreen(
  title: 'Link a computer',
  onBack: () {},
  bottom: AppButton(
    expand: true,
    leading: const AppIcon(AppIcons.qr, size: 20),
    onPressed: () {},
    child: const Text('Scan its code'),
  ),
  children: const [
    OnboardingBanner('link_window'),
    SizedBox(height: AppSpacing.md),
    MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PointRow(
            icon: AppIcons.eye,
            title: 'Sees the vault',
            body: 'Balance, payments and history on a bigger screen.',
          ),
          PointRow(
            icon: AppIcons.edit,
            title: 'Drafts payments',
            body: 'You read and approve them on this phone.',
          ),
          PointRow(
            icon: AppIcons.lock,
            title: 'Never signs',
            body: 'Your key share stays on this phone.',
            last: true,
          ),
        ],
      ),
    ),
  ],
);

Widget _confirm() => Builder(
  builder: (context) {
    final colors = context.colors;
    final section = AppTypography.labelLarge.copyWith(
      color: colors.text.secondary,
    );
    return ZafeScreen(
      title: 'Link this computer?',
      onBack: () {},
      bottom: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppButton(expand: true, onPressed: () {}, child: const Text('Link')),
          const SizedBox(height: AppSpacing.xs),
          AppButton(
            expand: true,
            variant: AppButtonVariant.ghost,
            onPressed: () {},
            child: const Text('Cancel'),
          ),
        ],
      ),
      children: [
        Text('Vault', style: section),
        const SizedBox(height: AppSpacing.xs),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Row(
            children: [
              const VaultEmblem(vaultId: _vaultId),
              const SizedBox(width: AppSpacing.s),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ops fund',
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    '2 of 3 to send',
                    style: AppTypography.labelMedium.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text('Computer', style: section),
        const SizedBox(height: AppSpacing.xs),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: _computerRow(context, 'Linux computer', 'relay.zafe.cash'),
        ),
        const SizedBox(height: AppSpacing.md),
        const MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PointRow(
                icon: AppIcons.eye,
                title: 'It sees everything, for good',
                body:
                    'Balance, history and payments, past and future. Unlinking stops new payments, not what it already saw.',
              ),
              PointRow(
                icon: AppIcons.lock,
                title: 'It can’t approve or send',
                body: 'Only this phone signs for you.',
                last: true,
              ),
            ],
          ),
        ),
      ],
    );
  },
);

Widget _words() => ZafeScreen(
  title: 'Check the words',
  onBack: () {},
  bottom: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AppButton(
        expand: true,
        onPressed: () {},
        child: const Text('They match'),
      ),
      const SizedBox(height: AppSpacing.xs),
      AppButton(
        expand: true,
        variant: AppButtonVariant.ghost,
        onPressed: () {},
        child: const Text('They don’t match'),
      ),
    ],
  ),
  children: const [
    SetupSafetyWordsCard(
      words: 'lamp river onion quiz',
      waiting: 0,
      note:
          'Your computer shows four words. If any differs, someone else may have seen its code: don’t link it.',
    ),
  ],
);

Widget _linked() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Linked computer',
      onBack: () {},
      bottom: AppButton(
        expand: true,
        variant: AppButtonVariant.secondary,
        onPressed: () {},
        child: const Text('Unlink this computer'),
      ),
      children: [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: _computerRow(
            context,
            'Linux computer',
            'Linked 6 Dec · seen today',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PointRow(
                icon: AppIcons.eye,
                title: 'Sees Ops fund',
                body: 'New payments reach it as they happen.',
              ),
              PointRow(
                icon: AppIcons.edit,
                title: 'Hands you drafts',
                body: 'They wait on Home, for you to read and approve here.',
                last: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Unlinking stops new payments reaching it. What it already saw can’t be taken back.',
          style: AppTypography.bodySmall.copyWith(color: colors.text.secondary),
        ),
      ],
    );
  },
);

class HandoffStrip extends StatelessWidget {
  const HandoffStrip({
    super.key,
    required this.from,
    required this.amount,
    required this.to,
  });

  final String from;
  final String amount;
  final String to;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.s,
        AppSpacing.s,
        AppSpacing.s,
      ),
      decoration: BoxDecoration(
        color: colors.background.brandAlpha,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Row(
        children: [
          AppIcon(AppIcons.monitor, size: 22, color: colors.text.brand),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Continue on this phone',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.brand,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  '$amount · from your $from',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.labelMedium.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
            ),
          ),
          AppButton(
            size: AppButtonSize.small,
            onPressed: () {},
            child: const Text('Review'),
          ),
        ],
      ),
    );
  }
}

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
                BalanceCard(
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
                const SizedBox(height: AppSpacing.s),
                const HandoffStrip(
                  from: 'Linux computer',
                  amount: '12.5 ZEC',
                  to: 'u1k3v8m…f6d8s0a',
                ),
                const SizedBox(height: AppSpacing.md),
                NoticeCard(
                  title: 'Unknown computer linked',
                  body: 'A computer you didn’t link reads Ops fund. Unlink it.',
                  onTap: () {},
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
      ('confirm', _confirm),
      ('words', _words),
      ('linked', _linked),
      ('home', _home),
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
}
