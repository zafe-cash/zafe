import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/core/layout/mobile/app_mobile_shell.dart';
import 'package:zafe/src/core/layout/mobile/app_mobile_tab_bar.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_scroll_fade.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/app_tappable.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_list_row.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile_text_field.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/row_amount.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/vaults/vault_emblem.dart';

import 'ui3_kit.dart';

const kTicker = kZcashDefaultCurrencyTicker;
const goesOutDay = 'Thu, Dec\u00a024';
const goesOutTime = 'Thu, Dec\u00a024';
const approveByDay = 'Wed, Dec\u00a023';
const approveByTime = 'Wed, Dec\u00a023';
const sendByDay = 'Sat, Dec 26';
const payeeShort = 'u1k3v8m .... f6d8s0a';

Widget tabShell({required int tab, required Widget body}) => AppMobileShell(
  body: body,
  tabBar: AppMobileTabBar(
    items: const [
      AppMobileTabItem(iconName: AppIcons.home, label: 'Home'),
      AppMobileTabItem(iconName: AppIcons.history, label: 'Activity'),
      AppMobileTabItem(iconName: AppIcons.users, label: 'Signers'),
      AppMobileTabItem(iconName: AppIcons.cog, label: 'Settings'),
    ],
    currentIndex: tab,
    onSelect: (_) {},
  ),
);

class SectionHead extends StatelessWidget {
  const SectionHead(this.title, {super.key, this.brand = false, this.more});
  final String title;
  final bool brand;
  final String? more;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: AppTypography.labelLarge.copyWith(
                color: brand ? colors.text.brand : colors.text.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (more != null) ...[
            Text(
              more!,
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
        ],
      ),
    );
  }
}

class StepRow extends StatelessWidget {
  const StepRow({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    this.amount,
    this.faded = false,
    this.chevron = false,
    this.leading,
  });
  final Widget? leading;
  final String icon;
  final String title;
  final String detail;
  final String? amount;
  final bool faded;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final large = MediaQuery.textScalerOf(context).scale(10) > 14;
    final amountText = RowAmount(
      '$amount $kTicker',
      color: faded ? colors.text.muted : colors.text.accent,
      tickerColor: faded ? colors.text.muted : colors.text.value,
    );
    return AppTappable(
      onTap: () {},
      child: ConstrainedBox(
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
                child:
                    leading ??
                    AppIcon(icon, size: 18, color: colors.icon.regular),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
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
                      large ? detail.replaceAll('\u00a0', ' ') : detail,
                      style: AppTypography.labelLarge.copyWith(
                        color: colors.text.secondary,
                      ),
                    ),
                    if (amount != null && large)
                      Align(alignment: Alignment.centerLeft, child: amountText),
                  ],
                ),
              ),
              if (amount != null && !large)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 128),
                  child: amountText,
                ),
              if (chevron)
                AppIcon(
                  AppIcons.chevronForward,
                  size: 16,
                  color: colors.icon.muted,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class WaitNote extends StatelessWidget {
  const WaitNote({
    super.key,
    required this.pill,
    this.lines = const [],
    this.icon = AppIcons.time,
  });
  final String icon;
  final String pill;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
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
              AppIcon(icon, size: 16, color: colors.icon.regular),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  pill,
                  textAlign: TextAlign.center,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        for (final line in lines) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            line,
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
      ],
    );
  }
}

class NextStrip extends StatelessWidget {
  const NextStrip(
    this.text, {
    super.key,
    this.detail,
    this.icon = AppIcons.time,
  });
  final String text;
  final String? detail;
  final String icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.s,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadii.large),
        border: Border.all(color: colors.border.medium),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: AppIcon(icon, size: 18, color: colors.icon.regular),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    detail!,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class Rows extends StatelessWidget {
  const Rows(this.rows, {super.key});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => MobileSurfaceCard(
    cornerRadius: AppRadii.large,
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.sm,
      vertical: AppSpacing.md,
    ),
    child: Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const DetailDivider(),
          rows[i],
        ],
      ],
    ),
  );
}

class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.warning = false, this.start = false});
  final String text;
  final bool warning;
  final bool start;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: start ? TextAlign.start : TextAlign.center,
    style: AppTypography.bodySmall.copyWith(
      color: warning
          ? context.colors.text.warning
          : context.colors.text.secondary,
    ),
  );
}

class PaymentPage extends StatelessWidget {
  const PaymentPage({
    super.key,
    required this.title,
    required this.steps,
    this.amount = '80.00',
    this.struck = false,
    this.rows = const [],
    this.bottom = const [],
    this.label = 'Payment',
    this.next,
    this.notes = const [],
  });
  final Widget? next;
  final List<Widget> notes;
  final String title;
  final List<TimelineStep> steps;
  final String amount;
  final bool struck;
  final List<Widget> rows;
  final List<Widget> bottom;
  final String label;

  @override
  Widget build(BuildContext context) => ZafeScreen(
    title: title,
    bottom: bottom.isEmpty
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: bottom,
          ),
    children: [
      PaymentCard(
        label: label,
        amountText: amount,
        address: payee,
        strikethrough: struck,
        isPublic: false,
        onFullAddress: () {},
      ),
      if (next != null) ...[const SizedBox(height: AppSpacing.s), next!],
      const SizedBox(height: AppSpacing.md),
      ProposalTimeline(steps: steps),
      if (rows.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.md),
        Rows(rows),
      ],
      for (final n in notes) ...[const SizedBox(height: AppSpacing.md), n],
    ],
  );
}

Widget primary(String label, {String? icon}) => AppButton(
  expand: true,
  onPressed: () {},
  leading: icon == null ? null : AppIcon(icon, size: 20),
  child: Text(label),
);

Widget secondary(String label, {String? icon}) => AppButton(
  expand: true,
  variant: AppButtonVariant.secondary,
  onPressed: () {},
  leading: icon == null ? null : AppIcon(icon, size: 20),
  child: Text(label),
);

Widget ghost(String label) => AppButton(
  expand: true,
  variant: AppButtonVariant.ghost,
  onPressed: () {},
  child: Text(label),
);

const gap = SizedBox(height: AppSpacing.xs);
const gapS = SizedBox(height: AppSpacing.s);
const gapM = SizedBox(height: AppSpacing.md);

class ProtoHome extends ConsumerWidget {
  const ProtoHome({
    super.key,
    this.total = 142.3748,
    this.heldText,
    this.notices = const [],
    this.needsYou = const [],
    this.inProgress = const [],
    this.recent = const [],
    this.canPay = true,
    this.sync = 'Synced',
  });
  final String sync;
  final num total;
  final String? heldText;
  final List<Widget> notices;
  final List<Widget> needsYou;
  final List<Widget> inProgress;
  final List<Widget> recent;
  final bool canPay;

  @override
  Widget build(BuildContext context, WidgetRef ref) => tabShell(
    tab: 0,
    body: SafeArea(
      bottom: false,
      child: Column(
        children: [
          MobileTopNav.account(
            accountName: 'Grants',
            syncLabel: sync,
            syncLabelColor: sync == 'Synced'
                ? null
                : context.colors.text.warning,
            avatar: const VaultEmblem(vaultId: vaultId),
          ),
          Expanded(
            child: MobileTopScrollFade(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 64 + 48),
                children: [
                  BalanceX(total: total, line: heldText),
                  gapS,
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
                  gapM,
                  for (final n in notices) ...[n, gapM],
                  AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: needsYou.isEmpty
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.xs,
                              AppSpacing.s,
                              AppSpacing.xs,
                              AppSpacing.s,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SectionHead('Needs you', brand: true),
                                gapS,
                                for (var i = 0; i < needsYou.length; i++) ...[
                                  if (i > 0) gapS,
                                  needsYou[i],
                                ],
                              ],
                            ),
                          ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: inProgress.isEmpty
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppSpacing.s,
                            ),
                            child: MobileSurfaceCard(
                              cornerRadius: AppRadii.large,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const SectionHead('In progress'),
                                  gapS,
                                  for (
                                    var i = 0;
                                    i < inProgress.length;
                                    i++
                                  ) ...[if (i > 0) gapS, inProgress[i]],
                                ],
                              ),
                            ),
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                      vertical: AppSpacing.s,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionHead('Recent activity', more: 'See all'),
                        gapM,
                        for (var i = 0; i < recent.length; i++) ...[
                          if (i > 0) gapS,
                          recent[i],
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

String who(String key) => memberLabel(key, me: me, names: names);

const stDone = StepState.done;
const stNow = StepState.current;
const stFailed = StepState.failed;

class RuleCard extends StatelessWidget {
  const RuleCard({
    super.key,
    this.limit = '50',
    this.period = '7 days',
    this.delay = '2 days',
    this.k = 2,
    this.n = 3,
  });
  final String limit;
  final String period;
  final String delay;
  final int k;
  final int n;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget part(String title, String body) => Column(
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
          body,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
      ],
    );
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          part(
            'Up to $limit $kTicker in $period',
            'Goes out when $k of $n approve.',
          ),
          const DetailDivider(),
          part(
            'Above that',
            'Goes out $delay after it is proposed. Needs its approvals in the first day. Any signer can cancel.',
          ),
        ],
      ),
    );
  }
}

class Choices extends StatelessWidget {
  const Choices({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
  });
  final String label;
  final List<String> options;
  final String selected;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: AppTypography.labelMedium.copyWith(
          color: context.colors.text.secondary,
        ),
      ),
      gap,
      Row(
        children: [
          for (final o in options) ...[
            if (o != options.first) const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: AppButton(
                expand: true,
                size: AppButtonSize.medium,
                variant: o == selected
                    ? AppButtonVariant.primary
                    : AppButtonVariant.secondary,
                onPressed: () {},
                child: Text(o),
              ),
            ),
          ],
        ],
      ),
    ],
  );
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AppTypography.labelMedium.copyWith(
      color: context.colors.text.secondary,
    ),
  );
}

class Field extends StatefulWidget {
  const Field(this.value, {super.key, this.hint, this.suffix});
  final String value;
  final String? hint;
  final String? suffix;

  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MobileTextField(
    controller: _controller,
    focusNode: _focus,
    hintText: widget.hint,
    trailing: widget.suffix == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: Text(
              widget.suffix!,
              style: AppTypography.labelLarge.copyWith(
                color: context.colors.text.secondary,
              ),
            ),
          ),
  );
}

class CountStepper extends StatelessWidget {
  const CountStepper({
    super.key,
    required this.label,
    required this.value,
    this.canLower = true,
    this.canRaise = true,
  });
  final String label;
  final int value;
  final bool canLower;
  final bool canRaise;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget button(String icon, bool enabled) => AppButton(
      variant: AppButtonVariant.secondary,
      size: AppButtonSize.mediumLarge,
      onPressed: enabled ? () {} : null,
      child: AppIcon(icon, size: 16),
    );
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: AppTypography.bodyMedium.copyWith(color: colors.text.accent),
          ),
        ),
        button(AppIcons.cancel, canLower),
        SizedBox(
          width: 44,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: AppTypography.headlineSmall.copyWith(
              color: colors.text.accent,
            ),
          ),
        ),
        button(AppIcons.plus, canRaise),
      ],
    );
  }
}

class ChangeAsk extends StatelessWidget {
  const ChangeAsk({
    super.key,
    required this.asker,
    required this.line,
    required this.what,
    required this.was,
    this.tiles,
    this.children = const [],
  });
  final String asker;
  final String line;
  final String what;
  final String was;
  final Widget? tiles;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gapM,
        Center(child: tiles ?? SignerTile(keyHex: asker, size: 56)),
        gapS,
        Text(
          line,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        gap,
        Text(
          what,
          textAlign: TextAlign.center,
          style: AppTypography.headlineLarge.copyWith(
            color: colors.text.accent,
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          was,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        gapM,
        ...children,
      ],
    );
  }
}

class SwapTiles extends StatelessWidget {
  const SwapTiles({super.key, this.leaves, this.joins});
  final String? leaves;
  final String? joins;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget tile(String key, String label, bool joining) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Opacity(
          opacity: joining ? 1 : 0.5,
          child: SignerTile(keyHex: key, size: 56),
        ),
        gap,
        Text(
          label,
          style: AppTypography.labelMedium.copyWith(
            color: joining ? colors.text.brand : colors.text.secondary,
          ),
        ),
      ],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (leaves != null) tile(leaves!, 'Leaves', false),
        if (leaves != null && joins != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
            child: AppIcon(
              AppIcons.chevronForward,
              size: 20,
              color: colors.icon.muted,
            ),
          ),
        if (joins != null) tile(joins!, 'Joins', true),
      ],
    );
  }
}

Widget approveDecline({String? note}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    if (note != null) ...[Note(note), gapS],
    ActionButton(
      label: 'Approve',
      icon: AppIcons.check,
      doneLabel: 'Approved',
      onPressed: () async {},
    ),
    gap,
    ActionButton(
      label: 'Decline',
      variant: AppButtonVariant.ghost,
      onPressed: () async {},
    ),
  ],
);

Widget settingsRow(
  BuildContext context, {
  required String icon,
  required String label,
  String? value,
  Widget? trailing,
  bool chevron = false,
}) {
  final colors = context.colors;
  final style = AppTypography.labelLarge.copyWith(
    fontWeight: FontWeight.w400,
    color: colors.text.accent,
  );
  return MobileListRow(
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

class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.title, required this.rows});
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

class BalanceX extends StatelessWidget {
  const BalanceX({super.key, required this.total, this.line});
  final num total;
  final String? line;

  @override
  Widget build(BuildContext context) {
    final card = context.colors.vaultCard;
    final whole = total.toStringAsFixed(4);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
      decoration: BoxDecoration(
        color: card.background,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(
                AppIcons.zcashCurrency,
                size: 18,
                color: card.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  'Vault balance',
                  style: AppTypography.labelMedium.copyWith(
                    color: card.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: card.chip,
                  borderRadius: BorderRadius.circular(AppRadii.xSmall),
                ),
                alignment: Alignment.center,
                child: AppIcon(AppIcons.eye, size: 16, color: card.text),
              ),
            ],
          ),
          const SizedBox(height: 56),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: whole,
                    style: AppTypography.hero.copyWith(color: card.text),
                  ),
                  TextSpan(
                    text: ' $kTicker',
                    style: AppTypography.heroTicker.copyWith(
                      color: card.ticker,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: line == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      line!,
                      style: AppTypography.bodySmall.copyWith(
                        color: card.textSecondary,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (var i = 0; i < 3; i++)
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < 2 ? card.accent : null,
                    border: Border.all(
                      color: i < 2 ? card.accent : card.emptyDot,
                      width: 1.5,
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '2 of 3 signers to send',
                  style: AppTypography.labelSmall.copyWith(
                    color: card.textSecondary,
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
