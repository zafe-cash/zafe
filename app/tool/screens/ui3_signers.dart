import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_scroll_fade.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/app_menu.dart';
import 'package:zafe/src/core/widgets/dot_qr_shape.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/point_row.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/signers/signers_screen.dart';

import 'ui3_kit.dart';
import 'ui3_parts.dart';
import 'ui3_parts2.dart';
import 'ui3_payments.dart' show recentRows;
import 'ui3_policy.dart' show joinScreen;

const _words = 'regular fancy about business';
const _newAddress = 't3aQm7P4s9XcKEdg16Yv4FFneEL1zc8v7b6';

Widget _tag(BuildContext context, String label, {bool joins = false}) =>
    SignerTag(
      label: label,
      color: joins ? context.colors.text.brand : context.colors.text.secondary,
      background: context.colors.background.neutralSubtleOpacity,
    );

Widget _signersTab({
  List<String> keys = members3,
  Set<String> saved = const {me, maya, ravi},
  bool menu = false,
  Widget? top,
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return tabShell(
      tab: 2,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const MobileTopNav.back(title: 'Signers'),
            Expanded(
              child: MobileTopScrollFade(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
                  children: [
                    if (top != null) ...[top, gapM],
                    MobileSurfaceCard(
                      cornerRadius: AppRadii.large,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '2 of ${keys.length} to send',
                            style: AppTypography.headlineSmall.copyWith(
                              color: colors.text.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                    gapM,
                    BackupHealthCard(
                      signers: keys.length,
                      threshold: 2,
                      backedUp: keys.where(saved.contains).length,
                    ),
                    gapM,
                    MobileSurfaceCard(
                      cornerRadius: AppRadii.large,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final m in keys)
                            AppMenu(
                              items: [
                                AppMenuItem(
                                  icon: AppIcons.edit,
                                  label: 'Rename',
                                  onTap: () {},
                                ),
                                AppMenuItem(
                                  icon: AppIcons.renew,
                                  label: 'Replace ${who(m)}',
                                  onTap: () {},
                                ),
                                AppMenuItem(
                                  icon: AppIcons.trash,
                                  label: 'Remove ${who(m)}',
                                  destructive: true,
                                  onTap: () {},
                                ),
                              ],
                              builder: (context, open) => SignerRow(
                                keyHex: m,
                                me: me,
                                name: names.nameOf(m),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    BackupLabel(backedUp: saved.contains(m)),
                                    const SizedBox(width: AppSpacing.xs),
                                    AppIcon(
                                      AppIcons.more,
                                      size: 18,
                                      color: colors.icon.muted,
                                    ),
                                  ],
                                ),
                                onTap: open,
                              ),
                            ),
                        ],
                      ),
                    ),
                    gapM,
                    secondary('Add a signer', icon: AppIcons.plus),
                    gap,
                    secondary('Link a computer', icon: AppIcons.monitor),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

Widget _whatHappens({required bool policy, required String backups}) => Column(
  children: [
    const PointRow(
      icon: AppIcons.wallet,
      title: 'The vault gets a new address',
      body: 'Give the new one to whoever pays you. Stop using the old one.',
    ),
    PointRow(
      icon: AppIcons.time,
      title: policy
          ? 'The money moves 2 days after the first approval'
          : 'The money moves when 2 of 3 approve',
      body: policy
          ? 'From the second approval until it moves, nobody can pay from the vault.'
          : 'All 142.3748 $kTicker, at once.',
    ),
    PointRow(
      icon: AppIcons.lock,
      title: 'New backups first',
      body: backups,
      last: true,
    ),
  ],
);

Widget _plan({
  required String title,
  required List<Widget> top,
  required String send,
  String? was,
  bool policy = true,
  String cta = 'Propose and invite',
  String backups =
      'You, Maya and Nina each save one before anyone can approve.',
  String? warning,
}) => Builder(
  builder: (context) => Screen2(
    title: title,
    bottom: [ActionButton(label: cta, onPressed: () async {})],
    children: [
      ...top,
      gapM,
      MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    send,
                    style: AppTypography.headlineSmall.copyWith(
                      color: context.colors.text.accent,
                    ),
                  ),
                  if (was != null) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Note(was, start: true),
                  ],
                ],
              ),
            ),
            if (warning == null)
              AppButton(
                variant: AppButtonVariant.ghost,
                size: AppButtonSize.small,
                onPressed: () {},
                child: const Text('Change'),
              ),
          ],
        ),
      ),
      if (warning != null) ...[gap, Note(warning, warning: true, start: true)],
      gapM,
      _whatHappens(policy: policy, backups: backups),
    ],
  ),
);

Widget _leaving(BuildContext context, String key) => MobileSurfaceCard(
  cornerRadius: AppRadii.large,
  child: SignerRow(
    keyHex: key,
    me: me,
    name: names.nameOf(key),
    trailing: _tag(context, 'Leaves'),
  ),
);

List<Widget> _newSigner(String name) => [
  const FieldLabel('Name for the new signer'),
  gap,
  Field(name, hint: 'How they show on this phone'),
];

Widget _head({
  String? leaves = ravi,
  String? joins = nina,
  String line = 'You asked to change signers',
  String what = 'Nina replaces Ravi',
  String sub = 'Still 2 of 3 to send',
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gapS,
        Center(
          child: SwapTiles(leaves: leaves, joins: joins),
        ),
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
          sub,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        gapM,
      ],
    );
  },
);

const _moveStrip = Strip(
  'Vault would move $goesOutDay',
  body:
      'Around 10:00. 142.3748 $kTicker goes to the new address. After 2 approve, nobody can pay until it moves.',
);

List<TimelineStep> _todo(int at, {String who = 'Nina'}) => [
  TimelineStep(
    at > 0 ? stDone : stNow,
    'Compare safety words with $who',
    at > 0 ? 'They matched' : null,
  ),
  TimelineStep(
    at > 1 ? stDone : stNow,
    'Save your new backup',
    at > 1 ? 'Saved' : null,
  ),
  TimelineStep(
    stNow,
    'Approve',
    at > 1 ? 'Ready: you and Nina. Maya hasn\'t saved hers.' : null,
  ),
].sublist(0, 3);

Widget _change({
  String line = 'You asked to change signers',
  required List<Widget> children,
  List<Widget> bottom = const [],
  String? leaves = ravi,
  String? joins = nina,
  String what = 'Nina replaces Ravi',
  String sub = 'Still 2 of 3 to send',
}) => Screen2(
  title: 'Signer change',
  bottom: bottom,
  children: [
    _head(line: line, leaves: leaves, joins: joins, what: what, sub: sub),
    ...children,
  ],
);

Widget _wordsCard(String with_, String words, String state, bool done) =>
    Builder(
      builder: (context) {
        final colors = context.colors;
        return MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'With $with_',
                style: AppTypography.labelMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
              gap,
              Text(
                words,
                style: AppTypography.headlineSmall.copyWith(
                  color: colors.text.accent,
                ),
              ),
              gap,
              Text(
                state,
                style: AppTypography.bodySmall.copyWith(
                  color: done ? colors.text.brand : colors.text.secondary,
                ),
              ),
            ],
          ),
        );
      },
    );

const _history = [
  TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00'),
  TimelineStep(stDone, 'Nina joined', 'Dec 22, 11:30'),
];

Widget _invite() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Screen2(
      title: 'Invite Nina',
      bottom: [primary('Done')],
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
                  data: 'https://zafe.cash/join#example-invite-for-nina',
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
                  Expanded(
                    child: AppButton(
                      variant: AppButtonVariant.secondary,
                      onPressed: () {},
                      leading: const AppIcon(AppIcons.copy, size: 20),
                      child: const Text('Copy'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        gapM,
        const Note(
          'Each signer who approves compares safety words with Nina first.',
        ),
      ],
    );
  },
);

Widget _receive({
  required List<String> lines,
  String address = vaultAddress,
  Widget? strip,
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    final compact =
        '${address.substring(0, 13)} ... ${address.substring(address.length - 11)}';
    return Screen2(
      title: 'Receive',
      children: [
        gapM,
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
                  data: address,
                  decoration: PrettyQrDecoration(
                    shape: DotQrShape(color: colors.text.darkCard),
                  ),
                ),
              ),
            ),
          ),
        ),
        gapM,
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
        if (strip != null) ...[gapM, strip],
        for (final line in lines) ...[gapS, Note(line)],
        const SizedBox(height: AppSpacing.base),
        primary('Share vault address', icon: AppIcons.share),
        gapS,
        ghost('Copy vault address'),
      ],
    );
  },
);

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.text('Ravi'));
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
}

List<Shot> signerShots() => [
  Shot('signers', baseOverrides(), child: _signersTab),
  Shot('signer-menu', baseOverrides(), child: _signersTab, after: _openMenu),
  Shot(
    'replace',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => _plan(
        title: 'Replace Ravi',
        top: [_leaving(context, ravi), gapM, ..._newSigner('Nina')],
        send: '2 of 3 to send',
      ),
    ),
  ),
  Shot(
    'add',
    baseOverrides(),
    child: () => _plan(
      title: 'Add a signer',
      top: _newSigner('Nina'),
      send: '2 of 4 to send',
      was: 'Now 2 of 3',
      backups:
          'You, Maya, Ravi and Nina: 2 of you and Nina, before anyone can approve.',
    ),
  ),
  Shot(
    'remove',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => _plan(
        title: 'Remove Ravi',
        top: [_leaving(context, ravi)],
        send: '2 of 2 to send',
        was: 'Now 2 of 3',
        cta: 'Propose',
        backups: 'You and Maya each save one before anyone can approve.',
        warning:
            'Every signer must approve every payment. One phone lost without a backup locks the vault.',
      ),
    ),
  ),
  Shot('invite', baseOverrides(), child: _invite),
  Shot(
    'change-proposed',
    baseOverrides(),
    child: () => _change(
      children: const [
        Strip(
          'Waiting for Nina to join',
          body:
              'Nothing changes until she has. The invite works until Fri, Dec 25.',
          icon: AppIcons.user,
        ),
        gapM,
        History([TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00')]),
      ],
      bottom: [const Quiet('Show invite'), gap, ghost('Take back')],
    ),
  ),
  Shot(
    'home-change-joined',
    baseOverrides(),
    child: () => ProtoHome(
      needsYou: [
        RequestCard(
          tileKey: nina,
          who: 'Nina joined',
          detail: 'Nina replaces Ravi. Compare safety words with her.',
          action: 'Review',
          onTap: () {},
          onAction: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'change-step-words',
    baseOverrides(),
    child: () => _change(
      children: [History(_todo(0))],
      bottom: [primary('Compare words with Nina'), gap, ghost('Take back')],
    ),
  ),
  Shot(
    'change-words',
    baseOverrides(),
    child: () => Screen2(
      title: 'Check with Nina',
      bottom: [
        ActionButton(
          label: 'They match',
          icon: AppIcons.check,
          onPressed: () async {},
        ),
        gap,
        ghost('They don\'t match'),
      ],
      children: const [
        SetupSafetyWordsCard(
          words: _words,
          waiting: 0,
          note:
              'Ask Nina to read hers to you, on a call or in person. If they differ, someone else may hold her invite.',
        ),
      ],
    ),
  ),
  Shot(
    'change-words-confirm',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => Screen2(
        title: 'Check with Nina',
        bottom: [
          ActionButton(
            label: 'They match',
            icon: AppIcons.check,
            onPressed: () async {},
          ),
          gap,
          AppButton(
            expand: true,
            variant: AppButtonVariant.ghost,
            onPressed: () => showAppConfirm(
              context,
              title: 'The words differ?',
              body:
                  'You won\'t be able to approve this change. Someone else may hold Nina\'s invite.',
              confirmLabel: 'They differ',
              cancelLabel: 'Check again',
            ),
            child: const Text('They don\'t match'),
          ),
        ],
        children: const [
          SetupSafetyWordsCard(
            words: _words,
            waiting: 0,
            note:
                'Ask Nina to read hers to you, on a call or in person. If they differ, someone else may hold her invite.',
          ),
        ],
      ),
    ),
    after: (tester) => _tapText(tester, 'They don\'t match'),
    large: false,
  ),
  Shot(
    'change-words-differ',
    baseOverrides(),
    child: () => _change(
      children: const [
        Alert(
          'Your words with Nina differed',
          body:
              'This phone won\'t approve the change. Someone else may hold her invite. Tell Maya before she approves.',
        ),
        gapM,
        History(_history),
      ],
      bottom: const [Quiet('Take back and invite again')],
    ),
  ),
  Shot(
    'change-step-backup',
    baseOverrides(),
    child: () => _change(
      children: [History(_todo(1))],
      bottom: [
        primary('Back up now', icon: AppIcons.lock),
        gap,
        ghost('Take back'),
      ],
    ),
  ),
  Shot(
    'change-step-approve',
    baseOverrides(),
    child: () => _change(
      children: [_moveStrip, gapM, History(_todo(2))],
      bottom: [
        ActionButton(
          label: 'Approve',
          icon: AppIcons.check,
          onPressed: () async {},
        ),
        gap,
        ghost('Take back'),
      ],
    ),
  ),
  Shot(
    'home-change-ask',
    baseOverrides(),
    child: () => ProtoHome(
      needsYou: [
        RequestCard(
          tileKey: maya,
          who: 'Maya asks to change signers',
          detail: 'Nina replaces Ravi. Still 2 of 3 to send.',
          action: 'Review',
          onTap: () {},
          onAction: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'change-ask',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to change signers',
      children: [_moveStrip, gapM, History(_todo(0))],
      bottom: [primary('Compare words with Nina'), gap, ghost('Not now')],
    ),
  ),
  Shot(
    'change-ask-last',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to change signers',
      children: const [
        _moveStrip,
        gapM,
        History([
          TimelineStep(stDone, 'Proposed by Maya', 'Dec 22, 10:00'),
          TimelineStep(stDone, 'Nina joined', 'Dec 22, 11:30'),
          TimelineStep(stDone, 'Approved by Maya', 'Dec 22, 15:10'),
          TimelineStep(stDone, 'Your words with Nina matched'),
          TimelineStep(stDone, 'Your new backup is saved'),
        ]),
      ],
      bottom: [
        ActionButton(
          label: 'Approve and start the wait',
          icon: AppIcons.check,
          onPressed: () async {},
        ),
        gap,
        ghost('Not now'),
      ],
    ),
  ),
  Shot(
    'change-ask-remove',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to change signers',
      joins: null,
      what: 'Ravi leaves',
      sub: '2 of 2 to send, now 2 of 3',
      children: [
        const Note(
          'Every signer must approve every payment. One phone lost without a backup locks the vault.',
          warning: true,
        ),
        gapM,
        _moveStrip,
        gapM,
        const History([
          TimelineStep(stNow, 'Save your new backup'),
          TimelineStep(stNow, 'Approve'),
        ]),
      ],
      bottom: [
        primary('Back up now', icon: AppIcons.lock),
        gap,
        ghost('Not now'),
      ],
    ),
  ),
  Shot(
    'change-ask-no-policy',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to change signers',
      children: [
        const Strip(
          'Vault moves when 2 of 3 approve',
          body: '142.3748 $kTicker goes to the new address at once.',
          icon: AppIcons.wallet,
        ),
        gapM,
        History(_todo(0)),
      ],
      bottom: [primary('Compare words with Nina'), gap, ghost('Not now')],
    ),
  ),
  Shot(
    'change-scheduled',
    baseOverrides(),
    child: () => _change(
      children: const [
        Strip(
          'Vault moves $goesOutDay',
          body: 'Around 10:00. Nobody can pay from the vault until then.',
          ring: 0.35,
        ),
        gapM,
        History([
          ..._history,
          TimelineStep(stDone, 'Approved by You', 'Dec 22, 14:05'),
          TimelineStep(stDone, 'Approved by Maya', 'Dec 22, 15:10'),
        ]),
      ],
      bottom: [ghost('Call it off (needs 2 of 3)')],
    ),
  ),
  Shot(
    'home-change-waiting',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: 'No payments until $goesOutDay',
      canPay: false,
      inProgress: const [
        StepRow(
          icon: AppIcons.users,
          leading: WaitRing(0.35),
          title: 'Vault moves $goesOutDay',
          detail: 'Nina replaces Ravi',
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'receive-during',
    baseOverrides(),
    child: () => _receive(
      strip: const Strip(
        'This address changes $goesOutDay',
        body: 'Ask payers to wait for the new one.',
      ),
      lines: const [
        'Anyone with this address can see the vault\'s balance and payments.',
      ],
    ),
  ),
  Shot(
    'home-after-change',
    baseOverrides(),
    child: () => ProtoHome(
      total: 142.3747,
      notices: const [
        Alert(
          'The vault has a new address',
          body: 'Give it to whoever pays you. Stop using the old one.',
          chevron: true,
        ),
      ],
      recent: [
        const StepRow(
          icon: AppIcons.users,
          title: 'Signers changed',
          detail: 'Nina replaced Ravi · Dec 24, 10:02',
        ),
        ...recentRows(),
      ],
    ),
  ),
  Shot(
    'receive',
    baseOverrides(),
    child: () => _receive(
      lines: const [
        'Anyone with this address can see the vault\'s balance and payments.',
      ],
    ),
  ),
  Shot(
    'receive-new',
    baseOverrides(),
    child: () => _receive(
      address: _newAddress,
      strip: const Strip(
        'New since Dec 24',
        body:
            'Stop using the old address. Money sent there needs 2 of its signers to move.',
        icon: AppIcons.warningCircle,
      ),
      lines: const [
        'Anyone with this address can see the vault\'s balance and payments.',
      ],
    ),
  ),
  Shot(
    'signers-after',
    baseOverrides(),
    child: () => _signersTab(
      keys: const [me, maya, nina],
      saved: const {me, maya, nina},
    ),
  ),
  Shot(
    'home-late-money',
    baseOverrides(),
    child: () => ProtoHome(
      total: 142.3747,
      needsYou: [
        RequestCard(
          tileKey: vaultId,
          who: 'Arrived at the old address',
          amount: '0.5',
          detail: 'You and Maya can move it here',
          action: 'Move it here',
          onTap: () {},
          onAction: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-late-stuck',
    baseOverrides(),
    child: () => ProtoHome(
      total: 142.3747,
      notices: const [
        Alert(
          '0.5 $kTicker at an old address can\'t be moved from here',
          body:
              'It needs 2 of that address\'s 3 signers. Only you are still in this vault.',
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'leaver-home',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: 'No payments until $goesOutDay',
      canPay: false,
      notices: const [
        Alert(
          'You leave Grants on $goesOutDay',
          body: 'Maya and Alex approved replacing you with Nina.',
          chevron: true,
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'leaver-page',
    baseOverrides(),
    child: () => _change(
      line: 'Alex asked to change signers',
      leaves: me,
      what: 'Nina replaces you',
      children: const [
        Strip(
          'Vault moves $goesOutDay',
          body:
              'Around 10:00. After that you are no longer a signer. One signer can\'t stop it.',
          ring: 0.35,
        ),
        gapM,
        History([
          TimelineStep(stDone, 'Proposed by Alex', 'Dec 22, 10:00'),
          TimelineStep(stDone, 'Nina joined', 'Dec 22, 11:30'),
          TimelineStep(stDone, 'Approved by Alex', 'Dec 22, 14:05'),
          TimelineStep(stDone, 'Approved by Maya', 'Dec 22, 15:10'),
        ]),
      ],
      bottom: [ghost('Call it off (needs 2 of 3)')],
    ),
  ),
  Shot(
    'leaver-after',
    baseOverrides(),
    child: () => Screen2(
      title: 'Grants',
      bottom: [ghost('Remove from this phone')],
      children: const [
        Strip(
          'You left Grants on Dec 24',
          body:
              'Nina replaced you. Your key still counts at the old address: its signers may ask you to help move money sent there.',
          icon: AppIcons.user,
        ),
      ],
    ),
  ),
  Shot(
    'nina-join',
    baseOverrides(),
    child: () =>
        joinScreen(fact: 'You replace Ravi · 2 of 3 signers', name: 'Nina'),
  ),
  Shot(
    'nina-words',
    baseOverrides(),
    child: () => Screen2(
      title: 'Joining Grants',
      bottom: [ghost('Leave')],
      children: [
        const Note(
          'Each signer compares four words with you, on a call or in person. If theirs differ, tap Leave.',
          start: true,
        ),
        gapM,
        _wordsCard('Alex', _words, 'Alex says they match', true),
        gapS,
        _wordsCard(
          'Maya',
          'ocean timber lamp verify',
          'Not compared yet',
          false,
        ),
      ],
    ),
  ),
  Shot(
    'nina-backup',
    baseOverrides(),
    child: () => Screen2(
      title: 'Joining Grants',
      bottom: [
        primary('Back up now', icon: AppIcons.lock),
        gap,
        ghost('Leave'),
      ],
      children: const [
        History([
          TimelineStep(stDone, 'Words with Alex matched'),
          TimelineStep(stDone, 'Words with Maya matched'),
          TimelineStep(
            stNow,
            'Save your backup',
            'Nobody can approve before you have.',
          ),
        ]),
      ],
    ),
  ),
  Shot(
    'nina-ready',
    baseOverrides(),
    child: () => Screen2(
      title: 'Joining Grants',
      bottom: [ghost('Leave')],
      children: const [
        Strip(
          'Needs 2 approvals',
          body:
              'The vault moves 2 days after the first one. Then you are a signer.',
          ring: 0.1,
        ),
        gapM,
        History([
          TimelineStep(stDone, 'Words with Alex matched'),
          TimelineStep(stDone, 'Words with Maya matched'),
          TimelineStep(stDone, 'Backup saved'),
          TimelineStep(stDone, 'Approved by Alex', 'Dec 22, 14:05'),
        ]),
      ],
    ),
  ),
  Shot(
    'nina-home',
    baseOverrides(),
    child: () => ProtoHome(
      total: 142.3747,
      notices: const [
        Strip(
          'You are a signer of Grants',
          body: 'Since Dec 24. Its balance and payments are public.',
          icon: AppIcons.checkCircle,
        ),
      ],
    ),
  ),
];
