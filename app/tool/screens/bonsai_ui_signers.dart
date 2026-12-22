import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zafe/src/core/layout/mobile/app_mobile_sheet.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/app_menu.dart';
import 'package:zafe/src/core/widgets/app_tappable.dart';
import 'package:zafe/src/core/widgets/confirm_option.dart';
import 'package:zafe/src/core/widgets/copy_button.dart';
import 'package:zafe/src/core/widgets/dot_qr_shape.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/mobile_text_field.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/signers/signers_screen.dart';

import 'bonsai_ui_parts.dart';
import 'bonsai_ui_policy.dart';

enum Change { replace, add, remove, number }

extension on Change {
  String get title => switch (this) {
    Change.replace => 'Nina replaces Ravi',
    Change.add => 'Nina joins',
    Change.remove => 'Ravi leaves',
    Change.number => '3 of 3 to send',
  };
  String get sub => switch (this) {
    Change.replace => 'Still 2 of 3 to send',
    Change.add => '2 of 4 to send, was 2 of 3',
    Change.remove => '2 of 2 to send, was 2 of 3',
    Change.number => 'Was 2 of 3',
  };
  String? get risk => switch (this) {
    Change.remove || Change.number =>
      'Every signer must sign. One phone lost without a backup locks the vault.',
    _ => null,
  };
  bool get invites => this == Change.replace || this == Change.add;
  int get threshold => this == Change.number ? 3 : 2;
  int get count => switch (this) {
    Change.add => 4,
    Change.remove => 2,
    _ => 3,
  };
}

Widget signersTab({bool after = false}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return tabShell(
      title: 'Signers',
      tab: 2,
      children: [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '2 of 3 to send',
              style: AppTypography.headlineSmall.copyWith(
                color: colors.text.accent,
              ),
            ),
          ),
        ),
        gap,
        const BackupHealthCard(signers: 3, threshold: 2, backedUp: 3),
        gap,
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final m in after ? const [me, maya, nina] : members)
                SignerRow(
                  keyHex: m,
                  me: me,
                  name: names[m],
                  trailing: const BackupLabel(backedUp: true),
                ),
            ],
          ),
        ),
        gap,
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          leading: const AppIcon(AppIcons.users, size: 20),
          onPressed: () {},
          child: const Text('Change signers'),
        ),
        gapS,
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          leading: const AppIcon(AppIcons.monitor, size: 20),
          onPressed: () {},
          child: const Text('Link a computer'),
        ),
      ],
    );
  },
);

class NameSheet extends StatelessWidget {
  const NameSheet({super.key});

  @override
  Widget build(BuildContext context) => MobileModalScaffold(
    title: 'Name the new signer',
    onClose: () => Navigator.of(context).pop(),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileTextField(
          controller: TextEditingController(text: 'Nina'),
          focusNode: FocusNode(),
          hintText: 'e.g. Alice (treasurer)',
        ),
        gap,
        AppButton(expand: true, onPressed: () {}, child: const Text('Add')),
      ],
    ),
  );
}

Widget _more(String key, String who) => Builder(
  builder: (context) => AppMenu(
    items: [
      AppMenuItem(
        icon: AppIcons.renew,
        label: 'Replace $who',
        onTap: () {},
      ),
      AppMenuItem(
        icon: AppIcons.cross,
        label: 'Remove $who',
        destructive: true,
        onTap: () {},
      ),
    ],
    builder: (context, open) => AppTappable(
      key: ValueKey(key),
      onTap: open,
      semanticsLabel: 'Change $who',
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: AppIcon(
            AppIcons.more,
            size: 20,
            color: context.colors.icon.regular,
          ),
        ),
      ),
    ),
  ),
);

Widget _joining() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: colors.background.brandAlpha,
              borderRadius: BorderRadius.circular(AppRadii.small),
            ),
            alignment: Alignment.center,
            child: AppIcon(AppIcons.user, size: 16, color: colors.icon.brand),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              'Nina',
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          tag('Joins', brand: true),
        ],
      ),
    );
  },
);

Widget _addRow() => Builder(
  builder: (context) {
    final colors = context.colors;
    return AppTappable(
      key: const ValueKey('add'),
      onTap: () => showAppMobileSheet<void>(
        context: context,
        builder: (sheet) => const NameSheet(),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: colors.background.neutralSubtleOpacity,
                borderRadius: BorderRadius.circular(AppRadii.small),
              ),
              alignment: Alignment.center,
              child: AppIcon(AppIcons.plus, size: 16, color: colors.icon.brand),
            ),
            const SizedBox(width: AppSpacing.s),
            Text(
              'Add a signer',
              style: AppTypography.labelLarge.copyWith(color: colors.text.brand),
            ),
          ],
        ),
      ),
    );
  },
);

Widget changeSigners({
  Change? change,
  bool policy = true,
  bool confirm = false,
}) => Builder(
  builder: (context) {
    final leaves = change == Change.replace || change == Change.remove;
    final threshold = change?.threshold ?? 2;
    final count = change?.count ?? 3;
    final label = change == null
        ? 'Ask signers'
        : change.invites
        ? 'Invite Nina and ask signers'
        : 'Ask signers';
    return ZafeScreen(
      title: 'Change signers',
      bottom: confirm
          ? buttons(
              label,
              primaryKey: 'ask',
              onPrimary: () => showAppConfirm(
                context,
                title: 'Move the vault to a new address?',
                body:
                    '${zec(balanceZat)} ZEC moves $goes. The vault can’t pay anyone until then.',
                confirmLabel: 'Ask signers',
                destructive: false,
              ),
            )
          : buttons(label, enabled: change != null),
      children: [
        Builder(
          builder: (context) => card([
            Text(
              '$threshold of $count to send',
              style: AppTypography.headlineSmall.copyWith(
                color: context.colors.text.accent,
              ),
            ),
            if (threshold != 2 || count != 3) quiet('Was 2 of 3'),
          ]),
        ),
        gapS,
        card([
          const SignerRow(keyHex: me, me: me),
          SignerRow(keyHex: maya, me: me, name: 'Maya', trailing: _more('more-maya', 'Maya')),
          if (leaves)
            Opacity(
              opacity: 0.55,
              child: SignerRow(
                keyHex: ravi,
                me: me,
                name: 'Ravi',
                trailing: tag('Leaves'),
              ),
            )
          else
            SignerRow(
              keyHex: ravi,
              me: me,
              name: 'Ravi',
              trailing: _more('more-ravi', 'Ravi'),
            ),
          if (change?.invites ?? false) _joining() else _addRow(),
        ]),
        gapS,
        card([
          stepper(
            'Signatures needed',
            threshold,
            down: threshold > 2,
            up: threshold < count,
          ),
        ]),
        if (change?.risk case final risk?) ...[gapS, warn(risk)],
        gapS,
        if (change == null)
          const Fact(
            AppIcons.wallet,
            'A change gives the vault a new address',
            'New phone? Restore your backup on it. The address stays.',
          )
        else if (policy) ...[
          Fact(
            AppIcons.wallet,
            'New vault address',
            '${zec(balanceZat)} ZEC moves there $goes',
          ),
          const Fact(AppIcons.time, 'No payments until then'),
        ] else
          Fact(
            AppIcons.wallet,
            'New vault address',
            '${zec(balanceZat)} ZEC moves there when 2 of 3 approve',
          ),
      ],
    );
  },
);

Widget invite() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Invite Nina',
      bottom: buttons('Done'),
      children: [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
          child: Column(
            children: [
              Text(
                'Send it only to Nina, over a channel you trust. Anyone with it can join, for 3 days.',
                textAlign: TextAlign.center,
                style: AppTypography.bodySmall.copyWith(
                  color: colors.text.secondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                width: 220,
                height: 220,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: colors.surface.qrCode,
                  borderRadius: BorderRadius.circular(AppRadii.large),
                ),
                child: PrettyQrView.data(
                  data: 'https://zafe.cash/join#$vaultId',
                  decoration: const PrettyQrDecoration(
                    shape: DotQrShape(color: Color(0xFF0C0C0C)),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: AppButton(
                      variant: AppButtonVariant.secondary,
                      onPressed: () {},
                      leading: const AppIcon(AppIcons.share, size: 20),
                      child: const Text('Share link'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  const Expanded(
                    child: CopyButton(
                      label: 'Copy',
                      text: 'x',
                      sensitive: true,
                      variant: AppButtonVariant.secondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        gap,
        const ProposalTimeline(
          steps: [
            TimelineStep(StepState.done, 'You asked', proposedOn),
            TimelineStep(StepState.current, 'Waiting for Nina to join'),
          ],
        ),
      ],
    );
  },
);

Widget invited() => Builder(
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
            'You replace Ravi. 2 of 3 signers to send.',
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
          gapS,
          const RuleSentence(style: AppTypography.bodyLarge),
        ]),
        gap,
        fieldLabel('Your name'),
        gapXs,
        MobileTextField(
          controller: TextEditingController(text: 'Nina'),
          focusNode: FocusNode(),
          hintText: 'Shown to the other members',
        ),
        gap,
        quiet(
          'Join only if you expected this invite. You’ll compare safety '
          'words with the signers who approve.',
        ),
      ],
    );
  },
);

class ChangeTiles extends StatelessWidget {
  const ChangeTiles(this.change, {super.key});
  final Change change;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget who(String key, String tagText, bool leaving) => Column(
      children: [
        Opacity(
          opacity: leaving ? 0.55 : 1,
          child: SignerTile(keyHex: key, size: 64),
        ),
        gapXs,
        Text(
          tagText,
          style: AppTypography.labelMedium.copyWith(
            color: leaving ? colors.text.secondary : colors.text.brand,
          ),
        ),
      ],
    );
    final arrow = Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, 28),
      child: Transform.rotate(
        angle: math.pi,
        child: AppIcon(
          AppIcons.chevronBackward,
          size: 22,
          color: colors.icon.muted,
        ),
      ),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (change != Change.add) who(ravi, 'Leaves', true),
        if (change == Change.replace) arrow,
        if (change != Change.remove) who(nina, 'Joins', false),
      ],
    );
  }
}

class ChangeHero extends StatelessWidget {
  const ChangeHero(this.change, {super.key});
  final Change change;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      children: [
        if (change != Change.number) ...[ChangeTiles(change), gapS],
        Text(
          change.title,
          textAlign: TextAlign.center,
          style: (change == Change.number
                  ? AppTypography.hero
                  : AppTypography.title)
              .copyWith(color: colors.text.accent),
        ),
        gapXs,
        Text(
          change.sub,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(color: colors.text.primary),
        ),
      ],
    );
  }
}

Widget _words() => Builder(
  builder: (context) => card([
    fieldLabel('Nina’s words'),
    const SizedBox(height: AppSpacing.xxs),
    Text(
      'regular fancy about business',
      style: AppTypography.heading.copyWith(color: context.colors.text.accent),
    ),
    gapS,
    ConfirmOption(
      selected: true,
      label: 'Nina sees the same words',
      onTap: () {},
    ),
  ]),
);

Widget changeRequest(Change change, {bool policy = true}) => Builder(
  builder: (context) => ZafeScreen(
    title: 'Signer change',
    bottom: buttons('Approve and save backup', ghost: 'Decline'),
    children: [
      Center(
        child: quiet('Maya asks to change signers', align: TextAlign.center),
      ),
      gapS,
      ChangeHero(change),
      if (change.risk case final risk?) ...[
        gapXs,
        warn(risk, align: TextAlign.center),
      ],
      gap,
      if (policy)
        WaitNote(
          '${zec(balanceZat)} ZEC moves $goes',
          why: 'To a new vault address. No payments until then.',
        )
      else
        Center(
          child: quiet(
            '${zec(balanceZat)} ZEC moves to a new vault address at once.',
            align: TextAlign.center,
          ),
        ),
      if (change.invites) ...[gap, _words()],
      gap,
      const ApprovalStrip(approved: [maya], label: 'Maya approved. 1 more needed.'),
    ],
  ),
);

Widget changeRequestPaymentStyle() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Signer change',
      bottom: buttons('Approve and save backup', ghost: 'Decline'),
      children: [
        gap,
        const Center(child: SignerTile(keyHex: maya, size: 56)),
        gapS,
        Center(child: quiet('Maya asks to move the vault')),
        gapXs,
        heroAmount(zec(balanceZat)),
        gapXs,
        const WaitNote('Moves $goes'),
        gapS,
        Text(
          'Nina replaces Ravi. Still 2 of 3.',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(color: colors.text.accent),
        ),
        gap,
        _words(),
      ],
    );
  },
);

Widget changeWaiting() => ZafeScreen(
  title: 'Signer change',
  bottom: buttons('Cancel change', variant: AppButtonVariant.secondary),
  children: [
    gapS,
    const ChangeHero(Change.replace),
    gap,
    WaitNote(
      '${zec(balanceZat)} ZEC moves $goes',
      why: 'No payments until then',
    ),
    gap,
    const ProposalTimeline(
      steps: [
        TimelineStep(StepState.done, 'Nina joined', 'Words match'),
        TimelineStep(StepState.done, 'Approved by Maya'),
        TimelineStep(StepState.done, 'Approved by You', 'Backup saved'),
        TimelineStep(StepState.current, 'Vault moves'),
      ],
    ),
  ],
);

Widget changeHomeRequest() => homeShell(
  needs: [
    RequestCard(
      tileKey: maya,
      who: 'Maya asks to change signers',
      detail: 'Nina replaces Ravi. Still 2 of 3.',
      action: 'Review',
      onTap: () {},
      onAction: () {},
    ),
  ],
);

Widget changeHomeWaiting() => homeShell(
  canPay: false,
  balance: const VaultCard(spendZat: 0, heldLine: 'Moving to the new signers'),
  needs: const [
    StatusCard(
      icon: AppIcons.users,
      title: 'Nina replaces Ravi',
      detail: 'No payments until $goes',
    ),
  ],
);

Widget changeDone() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Moment(
      top: const ChangeTiles(Change.replace),
      label: 'Nina replaced Ravi',
      hero: Text(
        'New vault address',
        textAlign: TextAlign.center,
        style: AppTypography.title.copyWith(color: colors.text.accent),
      ),
      second: 'Don’t use the old one',
      primary: 'Share new address',
      primaryIcon: AppIcons.share,
      ghost: 'Later',
    );
  },
);

Widget shareNew() => Builder(
  builder: (context) {
    final colors = context.colors;
    final compact =
        '${newAddress.substring(0, 13)} ... ${newAddress.substring(newAddress.length - 11)}';
    return ZafeScreen(
      title: 'Receive',
      children: [
        gap,
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 292),
            child: AspectRatio(
              aspectRatio: 292 / 308,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 24,
                ),
                decoration: BoxDecoration(
                  color: colors.background.darkCard,
                  borderRadius: BorderRadius.circular(AppRadii.xLarge),
                  border: Border.all(color: colors.border.subtleOpacity),
                ),
                child: PrettyQrView.data(
                  data: newAddress,
                  decoration: PrettyQrDecoration(
                    shape: DotQrShape(color: colors.text.darkCard),
                  ),
                ),
              ),
            ),
          ),
        ),
        gap,
        Center(
          child: Text(
            'Grants',
            style: AppTypography.bodyLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Center(
          child: Text(
            compact,
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ),
        gapXs,
        Center(child: warn('New since $goes. Don’t use the old address.')),
        const SizedBox(height: AppSpacing.base),
        AppButton(
          expand: true,
          onPressed: () {},
          leading: const AppIcon(AppIcons.share, size: 20),
          child: const Text('Share vault address'),
        ),
        gapS,
        const CopyButton(label: 'Copy vault address', text: newAddress),
      ],
    );
  },
);

Widget changeHomeDone() => homeShell(
  balance: const VaultCard(totalZat: balanceZat - feeZat),
  needs: [
    RequestCard(
      tileKey: nina,
      who: 'New vault address',
      detail: 'Don’t use the old one.',
      action: 'Share new address',
      onTap: () {},
      onAction: () {},
    ),
  ],
  first: const [
    ActivityRow(
      icon: AppIcons.users,
      title: 'Nina replaced Ravi',
      subtitle: goes,
    ),
  ],
);

final signerShots = <Shot>[
  Shot('4-signer-change', '01-signers-tab', signersTab),
  Shot('4-signer-change', '02-change-signers', changeSigners),
  Shot(
    '4-signer-change',
    '03-signer-menu',
    changeSigners,
    act: tapKey('more-ravi'),
  ),
  Shot('4-signer-change', '04-name-new-signer', changeSigners, act: tapKey('add')),
  Shot(
    '4-signer-change',
    '05-replace-chosen',
    () => changeSigners(change: Change.replace),
  ),
  Shot('4-signer-change', '06-invite', invite),
  Shot('4-signer-change', '07-invited-joins', invited),
  Shot('4-signer-change', '08-approver-home', changeHomeRequest),
  Shot(
    '4-signer-change',
    '09-approver',
    () => changeRequest(Change.replace),
  ),
  Shot('4-signer-change', '10-waiting', changeWaiting),
  Shot('4-signer-change', '11-home-waiting', changeHomeWaiting),
  Shot('4-signer-change', '12-done', changeDone),
  Shot('4-signer-change', '13-share-new-address', shareNew),
  Shot('4-signer-change', '14-home-after', changeHomeDone),
  Shot('4-signer-change', '15-signers-after', () => signersTab(after: true)),
  Shot('5-signer-variants', '01-add-choose', () => changeSigners(change: Change.add)),
  Shot('5-signer-variants', '02-add-approver', () => changeRequest(Change.add)),
  Shot(
    '5-signer-variants',
    '03-remove-choose',
    () => changeSigners(change: Change.remove),
  ),
  Shot(
    '5-signer-variants',
    '04-remove-approver',
    () => changeRequest(Change.remove),
  ),
  Shot(
    '5-signer-variants',
    '05-number-choose',
    () => changeSigners(change: Change.number),
  ),
  Shot(
    '5-signer-variants',
    '06-number-approver',
    () => changeRequest(Change.number),
  ),
  Shot(
    '5-signer-variants',
    '07-no-policy-choose',
    () => changeSigners(change: Change.replace, policy: false),
  ),
  Shot(
    '5-signer-variants',
    '08-no-policy-approver',
    () => changeRequest(Change.replace, policy: false),
  ),
  Shot('discarded', 'signer-approver-amount-hero', changeRequestPaymentStyle),
  Shot(
    'discarded',
    'signer-warning-dialog',
    () => changeSigners(change: Change.replace, confirm: true),
    act: tapKey('ask'),
  ),
];
