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
import 'package:zafe/src/features/onboarding/onboarding_art.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/signers/signers_screen.dart';

import 'ui3_kit.dart';
import 'ui3_parts.dart';
import 'ui3_parts2.dart';
import 'ui3_payments.dart' show recentRows;
import 'ui3_policy.dart' show joinScreen;

const _words = 'regular fancy about business orange trap';
const _newAddress = 't3aQm7P4s9XcKEdg16Yv4FFneEL1zc8v7b6';

Widget _tag(BuildContext context, String label, {bool joins = false}) =>
    SignerTag(
      label: label,
      color: joins ? context.colors.text.brand : context.colors.text.secondary,
      background: context.colors.background.neutralSubtleOpacity,
    );

Widget _signersTab({
  List<String> keys = members3,
  Set<String> saved = const {me, maya},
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
                                    SignerNote(hasNoBackup: !saved.contains(m)),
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
      body: policy ? 'No new payments once 2 approve.' : 'At once.',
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
  String backups = 'Nina, and each signer before approving.',
  String? warning,
  Widget? blocked,
}) => Builder(
  builder: (context) => Screen2(
    title: title,
    bottom: [
      ActionButton(
        label: cta,
        enabled: blocked == null,
        onPressed: () async {},
      ),
    ],
    children: [
      if (blocked != null) ...[blocked, gapM],
      ...top,
      gapM,
      MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        child: warning == null
            ? settingsRow(
                context,
                icon: AppIcons.users,
                label: send,
                chevron: true,
              )
            : settingsRow(context, icon: AppIcons.users, label: send),
      ),
      if (was != null) ...[gap, Note(was, start: true)],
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
  String? selfNamed,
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
        if (selfNamed != null) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(
            selfNamed,
            textAlign: TextAlign.center,
            style: AppTypography.mono.copyWith(color: colors.text.secondary),
          ),
        ],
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
  'Vault would move 2 days after the first approval',
  body: '142.3748 $kTicker moves. No new payments once 2 approve.',
);

const _moveDated = Strip(
  'Vault would move $goesOutDay',
  body: '142.3748 $kTicker moves. No new payments once you approve.',
);

const _joiner = 'Nina (0b92e4...9d8c)';
const _joinerKey = '0b92e4...9d8c';

List<TimelineStep> _todo(int at, {String who = 'Nina'}) => [
  TimelineStep(
    at > 0 ? stDone : stNow,
    at > 0 ? 'Compare safety words with $who' : 'Compare safety words',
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
    at > 1 ? 'You and Nina are ready. Maya isn\'t.' : null,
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
  String? selfNamed,
}) => Screen2(
  title: 'Signer change',
  bottom: bottom,
  children: [
    _head(
      line: line,
      leaves: leaves,
      joins: joins,
      what: what,
      sub: sub,
      selfNamed: selfNamed,
    ),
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

Widget _wordsScreen() => Screen2(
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
          'Ask Nina to read hers to you, on a call or in person. If they differ, someone else holds her invite.',
    ),
  ],
);

List<Shot> signerShots() => [
  Shot('signers', baseOverrides(), child: _signersTab),
  Shot(
    'signer-menu',
    baseOverrides(),
    child: _signersTab,
    after: _openMenu,
    large: false,
  ),
  Shot(
    'replace',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => _plan(
        title: 'Replace Ravi',
        top: [
          const Strip(
            'Has Ravi got his backup?',
            body: 'He can restore it on a new phone and nothing changes.',
            icon: AppIcons.help,
          ),
          gapM,
          _leaving(context, ravi),
          gapM,
          ..._newSigner('Nina'),
        ],
        send: '2 of 3 to send',
      ),
    ),
  ),
  Shot(
    'replace-blocked',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => _plan(
        title: 'Replace Ravi',
        blocked: const Alert(
          'A policy change is scheduled',
          body:
              'Signers can change after $goesOutDay, or once it is cancelled.',
        ),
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
        backups: 'Each signer before approving.',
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
          body: 'The invite works until Fri, Dec${nb}25.',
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
          who: 'Someone joined with Nina\'s invite',
          detail: 'Compare safety words to know it is her.',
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
      bottom: [primary('Compare safety words'), gap, ghost('Take back')],
    ),
  ),
  Shot('change-words', baseOverrides(), child: _wordsScreen),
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
              body: 'This phone won\'t approve the change.',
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
                'Ask Nina to read hers to you, on a call or in person. If they differ, someone else holds her invite.',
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
          'The words differed',
          body:
              'Someone else may hold Nina\'s invite. Tell Maya not to approve.',
        ),
        gapM,
        History([TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00')]),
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
      children: [_moveDated, gapM, History(_todo(2))],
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
          detail: '$_joiner replaces Ravi',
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
      selfNamed: _joinerKey,
      children: [
        _moveStrip,
        gapM,
        History(_todo(0, who: 'Nina')),
      ],
      bottom: [primary('Compare safety words'), gap, ghost('Not now')],
    ),
  ),
  Shot(
    'change-ask-last',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to change signers',
      selfNamed: _joinerKey,
      children: const [
        _moveDated,
        gapM,
        History([
          TimelineStep(stDone, 'Proposed by Maya', 'Dec 22, 10:00'),
          TimelineStep(stDone, 'Approved by Maya', 'Dec 22, 15:10'),
          TimelineStep(stDone, 'Your words with Nina matched'),
          TimelineStep(stDone, 'Your new backup is saved'),
        ]),
      ],
      bottom: [
        ActionButton(
          label: 'Approve',
          icon: AppIcons.check,
          onPressed: () async {},
        ),
        gap,
        ghost('Not now'),
      ],
    ),
  ),
  Shot(
    'change-ask-with-payment',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to change signers',
      selfNamed: _joinerKey,
      children: [
        const Strip(
          'Vault would move $goesOutDay',
          body:
              '42.3748 $kTicker moves. 100 $kTicker stays for the payment going out $goesOutDay. Its 20 $kTicker change moves later. Payments still collecting approvals are dropped.',
        ),
        gapM,
        History(_todo(0, who: 'Nina')),
      ],
      bottom: [primary('Compare safety words'), gap, ghost('Not now')],
    ),
  ),
  Shot(
    'change-ask-strands',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to change signers',
      leaves: ravi,
      what: '3 signers replaced',
      sub: 'Still 3 of 5 to send',
      children: [
        const Note(
          'After this, money sent to the old address can\'t be moved.',
          warning: true,
        ),
        gapM,
        _moveStrip,
        gapM,
        History(_todo(0, who: 'them')),
      ],
      bottom: [primary('Compare safety words'), gap, ghost('Not now')],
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
      selfNamed: _joinerKey,
      children: [
        const Strip(
          'Vault moves when 2 of 3 approve',
          body: 'All 142.3748 $kTicker, at once. Check with Ravi first.',
          icon: AppIcons.wallet,
        ),
        gapM,
        History(_todo(0, who: 'Nina')),
      ],
      bottom: [primary('Compare safety words'), gap, ghost('Not now')],
    ),
  ),
  Shot(
    'change-scheduled',
    baseOverrides(),
    child: () => _change(
      children: const [
        Strip(
          'Vault moves $goesOutDay',
          body: 'No new payments until then.',
          ring: 0.35,
        ),
        gapM,
        History([
          TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00'),
          TimelineStep(stDone, 'Approved by You', 'Dec 22, 14:05'),
          TimelineStep(stDone, 'Approved by Maya', 'Dec 22, 15:10'),
        ]),
      ],
      bottom: [ghost('Cancel the change (2 of 3)')],
    ),
  ),
  Shot(
    'change-cancel-ask',
    baseOverrides(),
    child: () => _change(
      line: 'Maya asks to cancel the signer change',
      what: 'Ravi stays',
      sub: 'Nina doesn\'t join. Nothing moves.',
      children: const [
        Strip(
          'Needs 2 of 3 before $goesOutDay',
          body: 'Otherwise the vault moves as planned.',
        ),
        gapM,
        History([
          TimelineStep(stDone, 'Cancel asked by Maya', 'Dec 23, 09:15'),
        ]),
      ],
      bottom: [
        ActionButton(
          label: 'Approve',
          icon: AppIcons.check,
          onPressed: () async {},
        ),
        gap,
        ghost('Not now'),
      ],
    ),
  ),
  Shot(
    'change-ended',
    baseOverrides(),
    child: () => _change(
      children: const [
        Strip(
          'Not finished in time',
          body: 'Nothing moved. The vault works as before.',
          icon: AppIcons.cross,
        ),
        gapM,
        History([
          TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00'),
          TimelineStep(stDone, 'Approved by You', 'Dec 22, 14:05'),
          TimelineStep(stFailed, 'Not approved by a second signer'),
        ]),
      ],
      bottom: const [Quiet('Propose again')],
    ),
  ),
  Shot(
    'home-change-waiting',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: 'No new payments until $goesOutDay',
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
          body: 'Give it to whoever pays you.',
          chevron: true,
        ),
      ],
      recent: [
        const StepRow(
          icon: AppIcons.users,
          title: 'Signers changed',
          detail: 'Nina replaced Ravi · Dec 24, 14:10',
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
        body: 'Stop using the old address.',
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
          '0.5 $kTicker at an old address can\'t be moved',
          body:
              'It needs 2 of its 3 signers. Only you are still in this vault.',
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'leaver-home',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: 'No new payments until $goesOutDay',
      canPay: false,
      inProgress: const [
        StepRow(
          icon: AppIcons.users,
          leading: WaitRing(0.35),
          title: 'You leave Grants $goesOutDay',
          detail: 'Alex and Maya approved replacing you',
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
      selfNamed: _joinerKey,
      children: const [
        Strip(
          'Vault moves $goesOutDay',
          body:
              'After that you are no longer a signer. One signer can\'t stop it.',
          ring: 0.35,
        ),
        gapM,
        History([
          TimelineStep(stDone, 'Proposed by Alex', 'Dec 22, 10:00'),
          TimelineStep(stDone, 'Approved by Alex', 'Dec 22, 14:05'),
          TimelineStep(stDone, 'Approved by Maya', 'Dec 22, 15:10'),
        ]),
      ],
      bottom: [ghost('Cancel the change (2 of 3)')],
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
          body: 'Your key still opens the old address. Keep your backup.',
          icon: AppIcons.user,
        ),
      ],
    ),
  ),
  Shot(
    'nina-join',
    baseOverrides(),
    child: () =>
        joinScreen(fact: 'Alex invites you · 2 of 3 signers', name: 'Nina'),
  ),
  Shot(
    'nina-words',
    baseOverrides(),
    child: () => Screen2(
      title: 'Joining Grants',
      bottom: [
        ActionButton(
          label: 'They match',
          icon: AppIcons.check,
          onPressed: () async {},
        ),
        gap,
        ghost('They don\'t match'),
      ],
      children: [
        const SetupSafetyWordsCard(
          words: _words,
          waiting: 0,
          note:
              'Read these to Alex, who invited you, on a call or in person. If Alex\'s differ, stop.',
        ),
        gapM,
        _wordsCard(
          '5e17b2...8c9d',
          'ocean timber lamp verify window copper',
          'They will ask you for these',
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
        Strip('Waiting for the signers to approve', icon: AppIcons.users),
        gapM,
        History([
          TimelineStep(stDone, 'Words with Alex matched'),
          TimelineStep(stDone, 'Backup saved'),
        ]),
      ],
    ),
  ),
  Shot(
    'nina-ended',
    baseOverrides(),
    child: () => Screen2(
      title: 'Joining Grants',
      bottom: [ghost('Remove from this phone')],
      children: const [
        Strip(
          'The signers didn\'t finish this',
          body: 'You are not a signer. Ask Alex for a new invite.',
          icon: AppIcons.cross,
        ),
      ],
    ),
  ),
  Shot(
    'nina-welcome',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => Screen2(
        title: 'Grants',
        bottom: [primary('Open Grants')],
        children: [
          const OnboardingBanner('join_doorway'),
          gapM,
          Text(
            'You\'re a signer of Grants',
            textAlign: TextAlign.center,
            style: AppTypography.headlineLarge.copyWith(
              color: context.colors.text.accent,
            ),
          ),
          gap,
          Text(
            '2 of 3, with Alex and Maya',
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(
              color: context.colors.text.secondary,
            ),
          ),
        ],
      ),
    ),
  ),
];
