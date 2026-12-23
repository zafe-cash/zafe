import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_scroll_fade.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/app_menu.dart';
import 'package:zafe/src/core/widgets/dot_qr_shape.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/core/widgets/point_row.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/signers/signers_screen.dart';

import 'ui3_kit.dart';
import 'ui3_parts.dart';
import 'ui3_payments.dart' show recentRows;
import 'ui3_policy.dart' show joinScreen;

const _moves = 'Thu, Dec 24, around 10:00';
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
                                trailing: BackupLabel(
                                  backedUp: saved.contains(m),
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

Widget _whatHappens({required bool policy}) => Column(
  children: [
    const PointRow(
      icon: AppIcons.wallet,
      title: 'The vault gets a new address',
      body: 'Give the new one to whoever pays you, and stop using the old one.',
    ),
    PointRow(
      icon: AppIcons.time,
      title: policy
          ? '142.3748 $kTicker moves after a 1-day wait'
          : '142.3748 $kTicker moves when 2 of 3 approve',
      body: policy
          ? 'A change of signers waits like a payment past the limit. From the second approval until it moves, nobody can pay from the vault.'
          : 'It goes to the new address at once.',
    ),
    const PointRow(
      icon: AppIcons.lock,
      title: 'Every signer saves a new backup',
      body: 'Each does it before they approve.',
      last: true,
    ),
  ],
);

Widget _plan({
  required String title,
  required List<Widget> top,
  required int needed,
  required int of,
  String? wasNeeded,
  bool policy = true,
  String cta = 'Propose and approve',
  String? warning,
}) => Builder(
  builder: (context) => ZafeScreen(
    title: title,
    bottom: ActionButton(label: cta, onPressed: () async {}),
    children: [
      ...top,
      gapM,
      MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$needed of $of to send',
              style: AppTypography.headlineSmall.copyWith(
                color: context.colors.text.accent,
              ),
            ),
            gapS,
            CountStepper(
              label: 'Approvals needed',
              value: needed,
              canLower: needed > 2,
              canRaise: needed < of,
            ),
          ],
        ),
      ),
      if (wasNeeded != null) ...[gap, Note(wasNeeded, start: true)],
      if (warning != null) ...[gap, Note(warning, warning: true, start: true)],
      gapM,
      _whatHappens(policy: policy),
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
  const FieldLabel('New signer\'s name'),
  gap,
  Field(name, hint: 'How they show on this phone'),
];

Widget _changeHead({
  String? leaves = ravi,
  String? joins = nina,
  required String what,
  required String sub,
}) => Builder(
  builder: (context) => MobileSurfaceCard(
    cornerRadius: AppRadii.large,
    padding: const EdgeInsets.all(AppSpacing.md),
    child: Column(
      children: [
        SwapTiles(leaves: leaves, joins: joins),
        gapS,
        Text(
          what,
          textAlign: TextAlign.center,
          style: AppTypography.headlineSmall.copyWith(
            color: context.colors.text.accent,
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          sub,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: context.colors.text.secondary,
          ),
        ),
      ],
    ),
  ),
);

Widget _changePage({
  required Widget next,
  required List<TimelineStep> steps,
  List<Widget> bottom = const [],
}) => ZafeScreen(
  title: 'Signer change',
  bottom: bottom.isEmpty
      ? null
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: bottom,
        ),
  children: [
    _changeHead(what: 'Nina replaces Ravi', sub: 'Still 2 of 3 to send'),
    gapS,
    next,
    gapM,
    ProposalTimeline(steps: steps),
  ],
);

Widget _ask({
  String? leaves = ravi,
  String? joins = nina,
  required String what,
  required String sub,
  required Widget strip,
  String? note,
  String? warning,
}) => ZafeScreen(
  title: 'Signer change',
  bottom: approveDecline(note: note),
  children: [
    ChangeAsk(
      asker: maya,
      tiles: SwapTiles(leaves: leaves, joins: joins),
      line: 'Maya asks to change signers',
      what: what,
      was: sub,
      children: [
        if (warning != null) ...[Note(warning, warning: true), gapM],
        strip,
        gapM,
        const ProposalTimeline(
          steps: [
            TimelineStep(stDone, 'Proposed by Maya', 'Dec 22, 10:00'),
            TimelineStep(stDone, 'Approved by Maya'),
            TimelineStep(
              stNow,
              'Waiting for 1 more approval',
              'You, by $approveByDay',
            ),
          ],
        ),
      ],
    ),
  ],
);

Widget _invite() => Builder(
  builder: (context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Invite Nina',
      bottom: primary('Done'),
      children: [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
          child: Column(
            children: [
              Text(
                'Send it only to Nina, over a channel you trust. Anyone with it can join, until $approveByDay.',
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
          'Each signer who approves compares four safety words with Nina first.',
        ),
      ],
    );
  },
);

Widget _receive({
  required List<String> lines,
  String address = vaultAddress,
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    final compact =
        '${address.substring(0, 13)} ... ${address.substring(address.length - 11)}';
    return ZafeScreen(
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
        needed: 2,
        of: 3,
        cta: 'Propose and invite Nina',
      ),
    ),
  ),
  Shot('invite', baseOverrides(), child: _invite),
  Shot(
    'change-proposed',
    baseOverrides(),
    child: () => _changePage(
      next: const NextStrip(
        'Waiting for Nina to join',
        detail:
            'Then each signer who approves checks safety words with her. The invite works until $approveByDay.',
        icon: AppIcons.user,
      ),
      steps: const [
        TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00'),
        TimelineStep(stNow, 'Waiting for Nina to join', 'Invite sent'),
      ],
      bottom: [secondary('Show invite'), gap, ghost('Take back')],
    ),
  ),
  Shot(
    'change-ask-proposer',
    baseOverrides(),
    child: () => ZafeScreen(
      title: 'Signer change',
      bottom: approveDecline(
        note: 'Next: compare safety words with Nina, then save a new backup.',
      ),
      children: [
        const ChangeAsk(
          asker: me,
          tiles: SwapTiles(leaves: ravi, joins: nina),
          line: 'You asked to change signers',
          what: 'Nina replaces Ravi',
          was: 'Still 2 of 3 to send',
          children: [
            NextStrip(
              'Vault would move $_moves',
              detail:
                  '142.3748 $kTicker goes to a new address. Nobody can pay from the vault until then.',
            ),
            gapM,
            ProposalTimeline(
              steps: [
                TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00'),
                TimelineStep(stDone, 'Nina joined', 'Dec 22, 11:30'),
                TimelineStep(
                  stNow,
                  'Waiting for 2 approvals',
                  'You and Maya, by $approveByDay',
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  ),
  Shot(
    'change-words-differ',
    baseOverrides(),
    child: () => ZafeScreen(
      title: 'Signer change',
      children: [
        _changeHead(what: 'Nina replaces Ravi', sub: 'Still 2 of 3 to send'),
        gapS,
        const NoticeCard(
          title: 'Words differed',
          body:
              'You declined the change. Someone else may hold Nina\'s invite. Tell the other signers not to approve it.',
        ),
        gapM,
        const ProposalTimeline(
          steps: [
            TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00'),
            TimelineStep(stDone, 'Nina joined', 'Dec 22, 11:30'),
            TimelineStep(stFailed, 'Declined by You', 'Safety words differed'),
          ],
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
    'nina-waiting',
    baseOverrides(),
    child: () => ZafeScreen(
      title: 'Joining Grants',
      bottom: ghost('Leave'),
      children: const [
        SetupSafetyWordsCard(
          words: _words,
          waiting: 0,
          note:
              'Each signer who approves checks these with you, on a call or in person. If theirs differ, stop.',
        ),
        gapM,
        NextStrip(
          'Needs 2 approvals by $approveByDay',
          detail: 'Then you are a signer and the vault moves on $goesOutDay.',
        ),
        gapM,
        ProposalTimeline(
          steps: [
            TimelineStep(stDone, 'You joined', 'Dec 22, 11:30'),
            TimelineStep(stDone, 'Approved by Maya', 'Words checked'),
            TimelineStep(stNow, 'Waiting for 1 more approval'),
          ],
        ),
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
          who: 'Maya',
          detail: 'Nina replaces Ravi · vault moves $goesOutDay',
          action: 'Review',
          onTap: () {},
          onAction: () {},
          onDecline: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'change-ask',
    baseOverrides(),
    child: () => _ask(
      what: 'Nina replaces Ravi',
      sub: 'Still 2 of 3 to send',
      strip: const NextStrip(
        'Vault would move $_moves',
        detail:
            '142.3748 $kTicker goes to a new address. Nobody can pay from the vault until then.',
      ),
      note: 'Next: compare safety words with Nina, then save a new backup.',
    ),
  ),
  Shot(
    'change-words',
    baseOverrides(),
    child: () => ZafeScreen(
      title: 'Check with Nina',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ActionButton(
            label: 'They match',
            icon: AppIcons.check,
            onPressed: () async {},
          ),
          gap,
          ghost('They don\'t match'),
        ],
      ),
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
    'change-scheduled',
    baseOverrides(),
    child: () => _changePage(
      next: const NextStrip(
        'Vault moves $_moves',
        detail: 'Nobody can pay from the vault until then.',
      ),
      steps: const [
        TimelineStep(stDone, 'Proposed by You', 'Dec 22, 10:00'),
        TimelineStep(stDone, 'Nina joined', 'Dec 22, 11:30'),
        TimelineStep(stDone, 'Approved by You', 'Words checked, backup saved'),
        TimelineStep(stDone, 'Approved by Maya', 'Words checked, backup saved'),
        TimelineStep(stNow, 'Waiting 1 day'),
      ],
      bottom: [ghost('Ask to cancel the change')],
    ),
  ),
  Shot(
    'home-change-waiting',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: 'All of it moves $goesOutDay',
      canPay: false,
      notices: [
        NoticeCard(
          title: 'No payments until $goesOutDay',
          body: 'Nina replaces Ravi and the vault moves to a new address.',
          warning: false,
          onTap: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-after-change',
    baseOverrides(),
    child: () => ProtoHome(
      total: 142.3747,
      notices: [
        NoticeCard(
          title: 'The vault has a new address',
          body: 'Give it to whoever pays you. Don\'t use the old one.',
          warning: false,
          onTap: () {},
        ),
      ],
      recent: [
        const StepRow(
          icon: AppIcons.users,
          title: 'Nina replaced Ravi',
          detail: 'Dec 24, 10:02',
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
      lines: const [
        'New since Dec 24. Don\'t use the old address. Money sent there needs 2 of its old signers to move.',
        'Anyone with this address can see the vault\'s balance and payments.',
      ],
    ),
  ),
  Shot(
    'signers-after',
    baseOverrides(),
    child: () =>
        _signersTab(keys: const [me, maya, nina], saved: const {me, maya}),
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
          detail: 'Needs 2 signers who were in the vault before Dec 24',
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
      notices: [
        NoticeCard(
          title: '0.5 $kTicker at an old address',
          body:
              'It needs 2 of that address\'s signers and only you are still in this vault. Ask Ravi or Dana to help move it.',
          onTap: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'add',
    baseOverrides(),
    child: () => _plan(
      title: 'Add a signer',
      top: _newSigner('Nina'),
      needed: 2,
      of: 4,
      wasNeeded: 'Now 2 of 3.',
      cta: 'Propose and invite Nina',
    ),
  ),
  Shot(
    'remove',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => _plan(
        title: 'Remove Ravi',
        top: [_leaving(context, ravi)],
        needed: 2,
        of: 2,
        wasNeeded: 'Now 2 of 3.',
        warning:
            'Every signer must approve every payment. One phone lost without a backup locks the vault.',
      ),
    ),
  ),
  Shot(
    'change-ask-remove',
    baseOverrides(),
    child: () => _ask(
      joins: null,
      what: 'Ravi leaves',
      sub: '2 of 2 to send, now 2 of 3',
      warning:
          'Every signer must approve every payment. One phone lost without a backup locks the vault.',
      strip: const NextStrip(
        'Vault would move $_moves',
        detail:
            '142.3748 $kTicker goes to a new address. Nobody can pay from the vault until then.',
      ),
      note: 'Next: save a new backup.',
    ),
  ),
  Shot(
    'change-ask-no-policy',
    baseOverrides(),
    child: () => _ask(
      what: 'Nina replaces Ravi',
      sub: 'Still 2 of 3 to send',
      strip: const NextStrip(
        'Vault moves when 2 of 3 approve',
        detail: '142.3748 $kTicker goes to a new address at once.',
        icon: AppIcons.wallet,
      ),
      note: 'Next: compare safety words with Nina, then save a new backup.',
    ),
  ),
];
