import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/layout/mobile/app_mobile_sheet.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/app_menu.dart';
import 'package:zafe/src/core/widgets/app_switch.dart';
import 'package:zafe/src/core/widgets/app_tappable.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_list_row.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/mobile_text_field.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';

import 'bonsai_ui_parts.dart';

const everyPayment = 'Every payment goes out as soon as 2 of 3 approve.';

class RuleSentence extends StatelessWidget {
  const RuleSentence({
    super.key,
    this.amount = '50',
    this.period = 'a week',
    this.delay = '2 days',
    this.wasAmount,
    this.wasPeriod,
    this.wasDelay,
    this.editable = false,
    this.center = false,
    this.style,
  });
  final String amount;
  final String period;
  final String delay;
  final String? wasAmount;
  final String? wasPeriod;
  final String? wasDelay;
  final bool editable;
  final bool center;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final base = (style ?? AppTypography.title).copyWith(
      color: editable ? colors.text.accent : colors.text.secondary,
      height: 1.5,
    );
    Widget chip(String s, {String? key, VoidCallback? onTap}) => AppTappable(
      key: key == null ? null : ValueKey(key),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        decoration: BoxDecoration(
          color: colors.background.brandAlpha,
          borderRadius: BorderRadius.circular(AppRadii.small),
        ),
        child: Text(
          s,
          maxLines: 1,
          softWrap: false,
          style: base.copyWith(color: colors.text.brand, height: 1.25),
        ),
      ),
    );
    InlineSpan span(Widget w) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: MediaQuery.withNoTextScaling(child: w),
    );
    InlineSpan fixed(String s) => TextSpan(
      text: s,
      style: base.copyWith(color: colors.text.accent),
    );
    List<InlineSpan> was(String? s) => [
      if (s != null) ...[
        TextSpan(
          text: s,
          style: base.copyWith(
            color: colors.text.muted,
            decoration: TextDecoration.lineThrough,
          ),
        ),
        const TextSpan(text: ' '),
      ],
    ];
    Widget menu(String key, String current, List<String> options) => AppMenu(
      items: [
        for (final o in options)
          AppMenuItem(label: o, selected: o == current, onTap: () {}),
      ],
      builder: (context, open) => chip(current, key: key, onTap: open),
    );
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'Over '),
          ...was(wasAmount == null ? null : '$wasAmount ZEC'),
          editable
              ? span(
                  chip(
                    '$amount ZEC',
                    key: 'amount',
                    onTap: () => showAppMobileSheet<void>(
                      context: context,
                      builder: (sheet) => AmountSheet(amount, period),
                    ),
                  ),
                )
              : fixed('$amount ZEC'),
          const TextSpan(text: ' '),
          ...was(wasPeriod),
          editable
              ? span(menu('period', period, const ['a day', 'a week', 'a month']))
              : fixed(period),
          const TextSpan(text: ', a payment goes out '),
          ...was(wasDelay),
          editable
              ? span(menu('delay', delay, const ['2 days', '4 days', '8 days']))
              : fixed(delay),
          const TextSpan(text: ' after it’s proposed.'),
        ],
      ),
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: base,
    );
  }
}

class AmountSheet extends StatelessWidget {
  const AmountSheet(this.amount, this.period, {super.key});
  final String amount;
  final String period;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileModalScaffold(
      title: 'Wait when over',
      onClose: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MobileTextField(
            controller: TextEditingController(text: amount),
            focusNode: FocusNode(),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            trailing: Text(
              'ZEC $period',
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.secondary,
              ),
            ),
          ),
          gap,
          AppButton(
            expand: true,
            onPressed: () {},
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}

Widget plainRule(String s, {TextAlign align = TextAlign.start}) => Builder(
  builder: (context) => Text(
    s,
    textAlign: align,
    style: AppTypography.title.copyWith(
      color: context.colors.text.accent,
      height: 1.5,
    ),
  ),
);

Widget settings({String policy = 'Off'}) => Builder(
  builder: (context) {
    final colors = context.colors;
    Widget row(
      String icon,
      String label, {
      String? value,
      bool chevron = true,
      Widget? trailing,
    }) => settingsRow(
      context,
      icon: icon,
      label: label,
      value: value,
      chevron: chevron,
      trailing: trailing,
    );
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            const MobileTopNav.back(title: 'Settings'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.sm,
                  AppSpacing.s,
                  AppSpacing.sm,
                  AppSpacing.sm,
                ),
                children: [
                  SettingsGroup('Privacy', [
                    row(
                      AppIcons.tor,
                      'Use Tor',
                      chevron: false,
                      trailing: AppSwitch(value: true, onChanged: (_) {}),
                    ),
                    row(
                      AppIcons.eye,
                      'Hide amounts',
                      chevron: false,
                      trailing: AppSwitch(value: false, onChanged: (_) {}),
                    ),
                  ]),
                  gap,
                  SettingsGroup('Security', [
                    row(AppIcons.lock, 'Lock app', value: 'After 1 minute'),
                  ]),
                  gap,
                  SettingsGroup('Grants', [
                    row(AppIcons.lock, 'Back up', value: 'Saved'),
                    row(AppIcons.time, 'Large payments', value: policy),
                    row(AppIcons.key, 'Viewing key'),
                    row(AppIcons.shieldKeyhole, 'How it’s protected'),
                    row(AppIcons.server, 'Server', value: 'relay.zafe.cash'),
                  ]),
                  gap,
                  SettingsGroup('This phone', [
                    row(AppIcons.globe, 'Zcash server', value: 'zec.rocks'),
                    row(AppIcons.bell, 'Notifications', value: 'On'),
                  ]),
                ],
              ),
            ),
            tabBar(3),
          ],
        ),
      ),
    );
  },
);

Widget policyOff({bool create = false}) => ZafeScreen(
  title: 'Large payments',
  bottom: buttons('Make large payments wait'),
  children: [
    gapS,
    plainRule(everyPayment),
    if (create) ...[gap, quiet('You can add one later in Settings.')],
  ],
);

Widget policyOn({
  String cancel = 'Any 2 of 3 can cancel it before then',
  bool create = false,
}) => ZafeScreen(
  title: 'Large payments',
  bottom: create
      ? buttons('Done', ghost: 'No wait')
      : buttons('Turn off', variant: AppButtonVariant.secondary),
  children: [
    gapS,
    const RuleSentence(editable: true),
    gap,
    Fact(AppIcons.users, cancel),
    gap,
    quiet('The network holds the wait. Each signer’s Zafe checks the amount.'),
  ],
);

Widget policyAdd() => ZafeScreen(
  title: 'Large payments',
  bottom: buttons('Ask signers', ghost: 'Undo'),
  children: [
    gapS,
    const RuleSentence(editable: true),
    gap,
    const Fact(AppIcons.checkCircle, 'Applies when 2 of 3 approve'),
  ],
);

Widget policyStricter() => ZafeScreen(
  title: 'Large payments',
  bottom: buttons('Ask signers', ghost: 'Undo'),
  children: [
    gapS,
    const RuleSentence(editable: true, amount: '20', wasAmount: '50'),
    gap,
    const Fact(AppIcons.checkCircle, 'Applies when 2 of 3 approve'),
  ],
);

Widget policyLooser() => ZafeScreen(
  title: 'Large payments',
  bottom: buttons('Ask signers', ghost: 'Undo'),
  children: [
    gapS,
    const RuleSentence(editable: true, amount: '200', wasAmount: '50'),
    gap,
    const WaitNote(
      'Applies $goes',
      center: false,
      why: 'A looser rule waits like a large payment.',
    ),
  ],
);

Widget policyPeriod() => ZafeScreen(
  title: 'Large payments',
  bottom: buttons('Ask signers', ghost: 'Undo'),
  children: [
    gapS,
    const RuleSentence(editable: true, period: 'a month', wasPeriod: 'a week'),
    gap,
    const WaitNote(
      'Applies $goes',
      center: false,
      why: 'A new period waits like a large payment.',
    ),
  ],
);

Widget policyTurnOff() => ZafeScreen(
  title: 'Large payments',
  bottom: buttons('Ask signers', ghost: 'Undo'),
  children: [
    gapS,
    plainRule(everyPayment),
    gap,
    const WaitNote(
      'Applies $goes',
      center: false,
      why: 'Until then: over 50 ZEC a week waits 2 days.',
    ),
  ],
);

Widget policyWaiting({bool approved = true}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Large payments',
      bottom: buttons('Cancel change', variant: AppButtonVariant.secondary),
      children: [
        gapS,
        const RuleSentence(),
        gap,
        card([
          WaitNote(
            approved ? 'Changes $goes' : 'Waiting for 1 more signer',
            center: false,
          ),
          gapS,
          const RuleSentence(amount: '200', style: AppTypography.bodyLarge),
          gapXs,
          Text(
            approved
                ? 'Approved by Maya and You'
                : 'You asked. Approve by $approveBy.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ]),
      ],
    );
  },
);

Widget policyRequest({bool stricter = false}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Rule change',
      bottom: buttons('Approve', icon: AppIcons.check, ghost: 'Decline'),
      children: [
        gap,
        const Center(child: SignerTile(keyHex: maya, size: 56)),
        gapS,
        Text(
          'Maya asks to change the rule',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        gap,
        RuleSentence(
          amount: stricter ? '20' : '200',
          wasAmount: '50',
          center: true,
        ),
        gap,
        if (stricter)
          Center(child: quiet('Applies when 2 of 3 approve'))
        else
          const WaitNote('Applies $goes'),
        gap,
        ApprovalStrip(
          approved: const [maya],
          label: stricter
              ? 'Maya approved. 1 more needed.'
              : 'Maya approved. 1 more by $approveBy.',
        ),
      ],
    );
  },
);

Widget policyHomeRequest() => homeShell(
  needs: [
    RequestCard(
      tileKey: maya,
      who: 'Maya asks to change the rule',
      detail: 'Over 200 ZEC a week, was 50. Applies $goes.',
      action: 'Review',
      onTap: () {},
      onAction: () {},
    ),
  ],
);

Widget _stepper(String label, int value, {bool down = true, bool up = true}) =>
    Builder(
      builder: (context) {
        final colors = context.colors;
        Widget b(String icon, bool on) => AppButton(
          variant: AppButtonVariant.secondary,
          size: AppButtonSize.mediumLarge,
          onPressed: on ? () {} : null,
          child: AppIcon(icon, size: 16),
        );
        return Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: AppTypography.bodyMedium.copyWith(
                  color: colors.text.accent,
                ),
              ),
            ),
            b(AppIcons.cancel, down),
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
            b(AppIcons.plus, up),
          ],
        );
      },
    );

Widget stepper(String label, int value, {bool down = true, bool up = true}) =>
    _stepper(label, value, down: down, up: up);

Widget _window() => Row(
  children: [
    for (final d in [1, 3, 7, 14]) ...[
      if (d != 1) const SizedBox(width: AppSpacing.xs),
      Expanded(
        child: AppButton(
          expand: true,
          size: AppButtonSize.medium,
          variant: d == 7
              ? AppButtonVariant.primary
              : AppButtonVariant.secondary,
          onPressed: () {},
          child: Text('$d day${d == 1 ? '' : 's'}'),
        ),
      ),
    ],
  ],
);

Widget newVault({required Widget policy, bool top = true}) => ZafeScreen(
  title: 'New vault',
  bottom: buttons('Create vault'),
  children: [
    if (top) ...[
      fieldLabel('Vault name'),
      gapXs,
      MobileTextField(
        controller: TextEditingController(text: 'Grants'),
        focusNode: FocusNode(),
        hintText: 'e.g. Grants committee',
      ),
      gap,
      fieldLabel('Your name'),
      gapXs,
      MobileTextField(
        controller: TextEditingController(text: 'Anmol'),
        focusNode: FocusNode(),
        hintText: 'Shown to the other members',
      ),
      gap,
    ],
    MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        children: [
          stepper('Members', 3),
          const SizedBox(height: AppSpacing.sm),
          stepper('Signatures needed', 2, down: false),
        ],
      ),
    ),
    const SizedBox(height: AppSpacing.sm),
    quiet(
      'Payments need 2 of 3 members to sign. If more than 1 member lose '
      'their keys, the funds can’t be recovered.',
    ),
    gap,
    policy,
    gap,
    fieldLabel('Approval window'),
    gapXs,
    _window(),
    gapXs,
    quiet('Unsent payments expire after 7 days. This can’t be changed later.'),
    gap,
    Center(
      child: AppButton(
        variant: AppButtonVariant.ghost,
        size: AppButtonSize.small,
        onPressed: () {},
        child: const Text('More options'),
      ),
    ),
  ],
);

Widget policySwitchCard(bool on) => Builder(
  builder: (context) {
    final colors = context.colors;
    return card([
      Row(
        children: [
          Expanded(
            child: Text(
              'Make large payments wait',
              style: AppTypography.bodyMedium.copyWith(
                color: colors.text.accent,
              ),
            ),
          ),
          AppSwitch(
            value: on,
            semanticsLabel: 'Make large payments wait',
            onChanged: (_) {},
          ),
        ],
      ),
      if (on) ...[
        gapS,
        const RuleSentence(editable: true, style: AppTypography.bodyLarge),
        gapXs,
        quiet('Any 2 of 3 can cancel it before then.'),
      ],
    ]);
  },
);

Widget policyRowCard(String value) => Builder(
  builder: (context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: MobileListRow(
        leading: AppIcon(AppIcons.time, size: 20, color: colors.icon.muted),
        label: 'Large payments',
        value: value,
        valueColor: colors.text.secondary,
        showChevron: true,
        minRowHeight: 48,
        onTap: () {},
      ),
    );
  },
);

Widget joinVault({bool policy = true}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Join a vault',
      bottom: buttons('Join vault'),
      children: [
        card([
          Text(
            'Grants',
            style: AppTypography.heading.copyWith(color: colors.text.accent),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '2 of 3 signers to send',
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
          gapS,
          if (policy)
            const RuleSentence(style: AppTypography.bodyLarge)
          else
            Text(
              everyPayment,
              style: AppTypography.bodyLarge.copyWith(
                color: colors.text.secondary,
                height: 1.5,
              ),
            ),
        ]),
        gap,
        fieldLabel('Your name'),
        gapXs,
        MobileTextField(
          controller: TextEditingController(text: 'Ravi'),
          focusNode: FocusNode(),
          hintText: 'Shown to the other members',
        ),
        gap,
        quiet(
          'Join only if you expected this invite. You’ll compare safety '
          'words with every member first.',
        ),
      ],
    );
  },
);

final policyShots = <Shot>[
  Shot('1-policy', '01-settings-off', settings),
  Shot('1-policy', '02-off', policyOff),
  Shot('1-policy', '03-add', policyAdd),
  Shot('1-policy', '04-edit-amount', policyAdd, act: tapKey('amount')),
  Shot('1-policy', '05-edit-period', policyAdd, act: tapKey('period')),
  Shot('1-policy', '06-edit-wait', policyAdd, act: tapKey('delay')),
  Shot('1-policy', '07-on', policyOn),
  Shot('1-policy', '08-stricter', policyStricter),
  Shot('1-policy', '09-looser', policyLooser),
  Shot('1-policy', '10-period-change', policyPeriod),
  Shot('1-policy', '11-turn-off', policyTurnOff),
  Shot('1-policy', '12-asked', () => policyWaiting(approved: false)),
  Shot('1-policy', '13-looser-waiting', policyWaiting),
  Shot('1-policy', '14-approver-home', policyHomeRequest),
  Shot('1-policy', '15-approver', policyRequest),
  Shot('1-policy', '16-approver-stricter', () => policyRequest(stricter: true)),
  Shot(
    '1-policy',
    '17-on-2of2',
    () => policyOn(cancel: 'Cancelling takes both signers'),
  ),
  Shot('1-policy', '18-settings-on', () => settings(policy: '50 ZEC a week')),
  Shot('2-new-vault', '00-today', () => const CreateVaultScreen()),
  Shot(
    '2-new-vault',
    '01-new-vault',
    () => newVault(policy: policySwitchCard(false)),
  ),
  Shot(
    '2-new-vault',
    '02-policy-off',
    () => newVault(policy: policySwitchCard(false), top: false),
  ),
  Shot(
    '2-new-vault',
    '03-policy-on',
    () => newVault(policy: policySwitchCard(true), top: false),
  ),
  Shot('2-new-vault', '04-invited-joins', joinVault),
  Shot(
    'discarded',
    'new-vault-row',
    () => newVault(policy: policyRowCard('No wait'), top: false),
  ),
  Shot('discarded', 'new-vault-row-screen', () => policyOff(create: true)),
];
