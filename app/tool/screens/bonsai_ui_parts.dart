import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/formatting/zec_amount.dart';
import 'package:zafe/src/core/layout/mobile/app_mobile_tab_bar.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/app_tappable.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_list_row.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/row_amount.dart';
import 'package:zafe/src/features/proposals/proposal_status.dart';
import 'package:zafe/src/features/received/received_row.dart';
import 'package:zafe/src/features/vaults/vault_emblem.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/received.dart' as rust;

const me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const maya = '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const ravi = 'c84d1e0f2a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f8091a2be8d7';
const nina = '0b92e4f7c1a6d3588d2e1f0c9b8a7f6e5d4c3b2a19087f6e5d4c3b2a1f0e9d8c';
const members = [me, maya, ravi];
const names = {maya: 'Maya', ravi: 'Ravi', nina: 'Nina'};
const vaultId =
    '7b2e9c41d0a8f3e6b5c4d3e2f1a0b9c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2';
const payee =
    'u1k3v8m2q9x7h5f4d6s8a0p2o4i6u8y0t2r4e6w8q0z9x7c5v3b1n2m4l6k8j0h2g4f6d8s0a';
const newAddress =
    'u1q7m4t9c2x8e5r3w6z0a1s2d3f4g5h6j7k8l9p0o9i8u7y6t5r4e3w2q1z0x9c8v7b6n5m4k';

const balanceZat = 14237480000;
const payZat = 8000000000;
const feeZat = 10000;
const heldZat = 10000000000;
const changeZat = heldZat - payZat - feeZat;
const freeZat = balanceZat - heldZat;
const afterZat = balanceZat - payZat - feeZat;

const proposedOn = 'Dec 22, 10:00';
const approveBy = 'Dec 23, 10:00';
const goes = 'Dec 24, 10:00';

String zec(int zat) =>
    ZecAmount.fromZatoshi(BigInt.from(zat)).balance.amountText;

String zecShort(int zat) =>
    ZecAmount.fromZatoshi(BigInt.from(zat)).pretty(minFractionDigits: 0)
        .amountText;

typedef Act = Future<void> Function(WidgetTester tester);

class Shot {
  const Shot(this.flow, this.name, this.build, {this.act});
  final String flow;
  final String name;
  final Widget Function() build;
  final Act? act;
}

Act tapKey(String key) => (tester) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pump();
};

rust.ProposalInfo proposal(
  String id,
  int zat, {
  String memo = '',
  rust.ProposalStage stage = rust.ProposalStage.open,
  List<String> approvals = const [],
  rust.MyVote myVote = rust.MyVote.none,
  String author = maya,
  int createdAt = 1790000000,
}) => rust.ProposalInfo(
  id: id,
  author: author,
  isMine: author == me,
  payments: [
    rust.PaymentInfo(address: payee, amountZat: BigInt.from(zat), memo: memo),
  ],
  totalZat: BigInt.from(zat),
  stage: stage,
  approvals: approvals,
  rejections: const [],
  myVote: myVote,
  threshold: 2,
  rejectionThreshold: 2,
  createdAt: BigInt.from(createdAt),
  txid: null,
  signingStarted: false,
  oneTap: true,
  ready: false,
  completedByMe: false,
  autoSend: true,
  expiryHeight: 0,
  needsReapproval: false,
  stillSendable: false,
  maybeSigned: false,
  sentAnyway: false,
  needsNewProposal: false,
  canApproveAgain: false,
);

final review = rust.ReviewInfo(
  verified: true,
  problem: '',
  feeZat: BigInt.from(feeZat),
  changeZat: BigInt.from(changeZat),
  inputZat: BigInt.from(heldZat),
  spends: 1,
  expiryHeight: 12000,
  tipHeight: 2000,
);

const gap = SizedBox(height: AppSpacing.md);
const gapS = SizedBox(height: AppSpacing.s);
const gapXs = SizedBox(height: AppSpacing.xs);

class ApprovalStrip extends StatelessWidget {
  const ApprovalStrip({
    super.key,
    required this.approved,
    required this.label,
    this.signers = members,
    this.size = 40,
  });
  final List<String> approved;
  final List<String> signers;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final k in signers)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  width: size + 6,
                  height: size + 6,
                  child: Stack(
                    children: [
                      Opacity(
                        opacity: approved.contains(k) ? 1 : 0.4,
                        child: SignerTile(keyHex: k, me: k == me, size: size),
                      ),
                      if (approved.contains(k))
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: colors.background.brandStrong,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.background.window,
                                width: 2,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: AppIcon(
                              AppIcons.check,
                              size: 10,
                              color: colors.icon.onPrimary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        gapXs,
        quiet(label, align: TextAlign.center),
      ],
    );
  }
}

Widget quiet(String s, {TextAlign align = TextAlign.start}) => Builder(
  builder: (context) => Text(
    s,
    textAlign: align,
    style: AppTypography.bodySmall.copyWith(
      color: context.colors.text.secondary,
    ),
  ),
);

Widget warn(String s, {TextAlign align = TextAlign.start}) => Builder(
  builder: (context) => Text(
    s,
    textAlign: align,
    style: AppTypography.bodySmall.copyWith(color: context.colors.text.warning),
  ),
);

Widget fieldLabel(String s) => Builder(
  builder: (context) => Text(
    s,
    style: AppTypography.labelMedium.copyWith(
      color: context.colors.text.secondary,
    ),
  ),
);

Widget card(List<Widget> children, {EdgeInsets? padding}) => MobileSurfaceCard(
  cornerRadius: AppRadii.large,
  padding: padding ?? const EdgeInsets.all(AppSpacing.sm),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: children,
  ),
);

Widget buttons(
  String primary, {
  String? ghost,
  String? icon,
  AppButtonVariant variant = AppButtonVariant.primary,
  bool enabled = true,
  String? primaryKey,
  VoidCallback? onPrimary,
  Widget? above,
}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    if (above != null) ...[above, gapS],
    if (onPrimary != null)
      AppButton(
        key: primaryKey == null ? null : ValueKey(primaryKey),
        expand: true,
        variant: variant,
        onPressed: onPrimary,
        child: Text(primary),
      )
    else
      ActionButton(
        label: primary,
        icon: icon,
        variant: variant,
        enabled: enabled,
        onPressed: () async {},
      ),
    if (ghost != null) ...[
      gapXs,
      ActionButton(
        label: ghost,
        variant: AppButtonVariant.ghost,
        onPressed: () async {},
      ),
    ],
  ],
);

class WaitNote extends StatelessWidget {
  const WaitNote(this.label, {super.key, this.why, this.center = true});
  final String label;
  final String? why;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.full),
            border: Border.all(color: colors.border.medium),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(AppIcons.time, size: 16, color: colors.icon.regular),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  textAlign: center ? TextAlign.center : TextAlign.start,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (why != null) ...[
          gapXs,
          quiet(why!, align: center ? TextAlign.center : TextAlign.start),
        ],
      ],
    );
  }
}

class Fact extends StatelessWidget {
  const Fact(this.icon, this.title, [this.sub, Key? key]) : super(key: key);
  final String icon;
  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(icon, size: 20, color: colors.icon.regular),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
                if (sub != null)
                  Text(
                    sub!,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget tag(String s, {bool brand = false}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: brand
            ? colors.background.brandAlpha
            : colors.background.neutralSubtleOpacity,
        borderRadius: BorderRadius.circular(AppRadii.xSmall),
      ),
      child: Text(
        s,
        style: AppTypography.labelMedium.copyWith(
          color: brand ? colors.text.brand : colors.text.secondary,
        ),
      ),
    );
  },
);

class SettingsGroup extends StatelessWidget {
  const SettingsGroup(this.title, this.rows, {super.key});
  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => MobileSurfaceCard(
    cornerRadius: AppRadii.large,
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.sm,
      AppSpacing.base,
      AppSpacing.sm,
      AppSpacing.base,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.xxs,
            bottom: AppSpacing.xs,
          ),
          child: Text(
            title,
            style: AppTypography.labelLarge.copyWith(
              fontWeight: FontWeight.w400,
              color: context.colors.text.secondary,
            ),
          ),
        ),
        ...rows,
      ],
    ),
  );
}

Widget settingsRow(
  BuildContext context, {
  required String icon,
  required String label,
  String? value,
  bool chevron = false,
  Widget? trailing,
  Key? key,
}) {
  final colors = context.colors;
  final style = AppTypography.labelLarge.copyWith(
    fontWeight: FontWeight.w400,
    color: colors.text.accent,
  );
  return MobileListRow(
    key: key,
    leading: AppIcon(icon, size: 20, color: colors.icon.muted),
    label: label,
    value: value,
    trailing: trailing,
    minRowHeight: 44,
    textStyle: style,
    valueTextStyle: style,
    valueColor: colors.text.accent,
    chevronColor: colors.icon.accent,
    showChevron: chevron,
    onTap: () {},
  );
}

class VaultCard extends StatelessWidget {
  const VaultCard({
    super.key,
    this.totalZat = balanceZat,
    this.spendZat,
    this.heldLine,
    this.spendFirst = false,
    this.threshold = 2,
    this.signers = 3,
  });
  final int totalZat;
  final int? spendZat;
  final String? heldLine;
  final bool spendFirst;
  final int threshold;
  final int signers;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final c = colors.vaultCard;
    final grow = (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0, 40);
    final held = spendZat != null;
    final hero = spendFirst && held ? spendZat! : totalZat;
    return Container(
      constraints: BoxConstraints(minHeight: 216 + grow * 4),
      decoration: BoxDecoration(
        color: c.background,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              AppIcon(
                AppIcons.zcashCurrency,
                size: 18,
                color: c.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  spendFirst && held ? 'To spend now' : 'Vault balance',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.labelMedium.copyWith(
                    color: c.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: c.chip,
                  borderRadius: BorderRadius.circular(AppRadii.xSmall),
                ),
                alignment: Alignment.center,
                child: AppIcon(AppIcons.eye, size: 16, color: c.text),
              ),
            ],
          ),
          SizedBox(height: held ? AppSpacing.md : AppSpacing.lg + grow * 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: zec(hero),
                    style: AppTypography.hero.copyWith(color: c.text),
                  ),
                  TextSpan(
                    text: ' ZEC',
                    style: AppTypography.heroTicker.copyWith(color: c.ticker),
                  ),
                ],
              ),
              maxLines: 1,
            ),
          ),
          if (held) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              spendFirst
                  ? '${zec(totalZat)} ZEC in the vault'
                  : '${zec(spendZat!)} ZEC to spend now',
              style: AppTypography.labelLarge.copyWith(
                color: c.text,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (heldLine != null) ...[
              const SizedBox(height: 2),
              Text(
                heldLine!,
                style: AppTypography.bodySmall.copyWith(color: c.textSecondary),
              ),
            ],
          ],
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (var i = 0; i < signers; i++)
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < threshold ? c.accent : null,
                    border: Border.all(
                      color: i < threshold ? c.accent : c.emptyDot,
                      width: 1.5,
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '$threshold of $signers signers to send',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.labelSmall.copyWith(
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class ActivityRow extends StatelessWidget {
  const ActivityRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.amount,
    this.struck = false,
  });
  final String icon;
  final String title;
  final String subtitle;
  final String? amount;
  final bool struck;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.background.neutralSubtleOpacity,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: AppIcon(icon, size: 18, color: colors.icon.regular),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    subtitle,
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ),
            ),
            if (amount != null)
              RowAmount(
                '$amount ZEC',
                color: struck ? colors.text.secondary : colors.text.accent,
                tickerColor: colors.text.value,
              ),
          ],
        ),
      ),
    );
  }
}

class StatusCard extends StatelessWidget {
  const StatusCard({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    this.action,
  });
  final String icon;
  final String title;
  final String detail;
  final String? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.all(AppSpacing.s),
      child: AppTappable(
        onTap: () {},
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.background.neutralSubtleOpacity,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: AppIcon(icon, size: 18, color: colors.icon.regular),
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
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ),
            ),
            AppIcon(
              AppIcons.chevronForward,
              size: 16,
              color: colors.icon.muted,
            ),
          ],
        ),
      ),
    );
  }
}

Widget receivedRow() => ReceivedRow(
  received: rust.ReceivedInfo(
    txid: 'aa',
    amountZat: BigInt.from(2500000000),
    minedHeight: 1200,
    blockTimeSecs: 1789850000,
    confirmations: 12,
    memo: '',
    isCoinbase: false,
  ),
  onTap: () {},
);

Widget sentRow() => ProposalRow(
  proposal: proposal(
    'p3',
    300000000,
    stage: rust.ProposalStage.sent,
    approvals: const [ravi, me],
    author: ravi,
    createdAt: 1789600000,
  ),
  onTap: () {},
);

Widget homeShell({
  Widget balance = const VaultCard(),
  List<Widget> needs = const [],
  List<Widget> first = const [],
  bool canPay = true,
  int tab = 0,
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            const MobileTopNav.account(
              accountName: 'Grants',
              syncLabel: 'Synced',
              avatar: VaultEmblem(vaultId: vaultId),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                children: [
                  balance,
                  const SizedBox(height: AppSpacing.s),
                  Row(
                    children: [
                      Expanded(
                        child: AppButton(
                          expand: true,
                          onPressed: canPay ? () {} : null,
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
                  for (final n in needs) ...[
                    const SizedBox(height: AppSpacing.md),
                    n,
                  ],
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Recent activity',
                          style: AppTypography.labelLarge.copyWith(
                            color: colors.text.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        'See all',
                        style: AppTypography.labelLarge.copyWith(
                          color: colors.button.ghost.label,
                        ),
                      ),
                      AppIcon(
                        AppIcons.chevronForward,
                        size: 16,
                        color: colors.button.ghost.label,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  for (final row in <Widget>[
                    ...first,
                    receivedRow(),
                    sentRow(),
                  ]) ...[row, const SizedBox(height: AppSpacing.s)],
                ],
              ),
            ),
            tabBar(tab),
          ],
        ),
      ),
    );
  },
);

Widget tabBar(int index) => Padding(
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

Widget tabShell({
  required String title,
  required int tab,
  required List<Widget> children,
}) => Builder(
  builder: (context) => Scaffold(
    backgroundColor: context.colors.background.window,
    body: SafeArea(
      child: Column(
        children: [
          MobileTopNav.back(title: title),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: children,
            ),
          ),
          tabBar(tab),
        ],
      ),
    ),
  ),
);

class Moment extends StatelessWidget {
  const Moment({
    super.key,
    this.top,
    required this.label,
    required this.hero,
    required this.second,
    this.third,
    required this.primary,
    this.ghost,
    this.primaryIcon,
  });
  final Widget? top;
  final String label;
  final Widget hero;
  final String second;
  final String? third;
  final String primary;
  final String? ghost;
  final String? primaryIcon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (top != null) ...[top!, gap],
                        Text(
                          label,
                          style: AppTypography.bodyMediumStrong.copyWith(
                            color: colors.text.secondary,
                          ),
                        ),
                        gapXs,
                        hero,
                        gapS,
                        Text(
                          second,
                          textAlign: TextAlign.center,
                          style: AppTypography.heading.copyWith(
                            color: colors.text.accent,
                          ),
                        ),
                        if (third != null) ...[
                          gapS,
                          quiet(third!, align: TextAlign.center),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              gapS,
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  expand: true,
                  onPressed: () {},
                  leading: primaryIcon == null
                      ? null
                      : AppIcon(primaryIcon!, size: 20),
                  child: Text(primary),
                ),
              ),
              if (ghost != null) ...[
                gapXs,
                SizedBox(
                  width: double.infinity,
                  child: AppButton(
                    expand: true,
                    variant: AppButtonVariant.ghost,
                    onPressed: () {},
                    child: Text(ghost!),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Widget heroAmount(String amount) => Builder(
  builder: (context) {
    final colors = context.colors;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: amount,
              style: AppTypography.hero.copyWith(color: colors.text.accent),
            ),
            TextSpan(
              text: ' ZEC',
              style: AppTypography.heroTicker.copyWith(
                color: colors.text.value,
              ),
            ),
          ],
        ),
        maxLines: 1,
      ),
    );
  },
);
