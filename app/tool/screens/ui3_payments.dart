import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_review_row.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/proposals/proposal_status.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/received/received_row.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'ui3_kit.dart';
import 'ui3_parts.dart';
import 'ui3_parts2.dart';

const _done = stDone;
const _failed = stFailed;

Widget _compose({
  required String amount,
  required String available,
  String? held,
  Widget? note,
  bool tooMuch = false,
  String? cta,
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            MobileTopNav.back(
              title: 'Enter amount',
              onBack: () {},
              titleMaxLines: MediaQuery.textScalerOf(context).scale(10) > 13
                  ? 2
                  : 1,
              height: MediaQuery.textScalerOf(context).scale(10) > 13
                  ? 104
                  : 72,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      children: [
                        const ZecCoin(),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            '$available $kTicker available',
                            style: AppTypography.labelLarge.copyWith(
                              color: colors.text.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (held != null) ...[
                    gap,
                    Text(
                      held,
                      style: AppTypography.bodySmall.copyWith(
                        color: colors.text.secondary,
                      ),
                    ),
                  ],
                  gapM,
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 64),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          amount,
                          style: AppTypography.hero.copyWith(
                            color: tooMuch
                                ? colors.text.destructive
                                : colors.text.accent,
                          ),
                        ),
                        Text(
                          ' $kTicker',
                          style: AppTypography.heroTicker.copyWith(
                            color: colors.text.value,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (note != null) ...[gap, note],
                  gapM,
                  Text(
                    'Sending to',
                    style: AppTypography.labelMedium.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                  gap,
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 68),
                    child: Row(
                      children: [
                        MobileReviewIconBadge(
                          child: AppIcon(
                            AppIcons.wallet,
                            size: 20,
                            color: colors.icon.regular,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.s),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Shielded address',
                                style: AppTypography.labelLarge.copyWith(
                                  color: colors.text.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xxs),
                              Text(
                                payeeShort,
                                style: AppTypography.labelMedium.copyWith(
                                  color: colors.text.secondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  gapS,
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      children: [
                        AppIcon(
                          AppIcons.edit,
                          size: 20,
                          color: colors.icon.regular,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Text(
                          'Q1 grants',
                          style: AppTypography.labelLarge.copyWith(
                            color: colors.text.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: AppButton(
                  expand: true,
                  onPressed: tooMuch ? null : () {},
                  child: Text(
                    cta ??
                        (tooMuch ? 'Not enough $kTicker' : 'Finish & review'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

List<Widget> recentRows() => [
  ReceivedRow(received: received.first, onTap: () {}),
  ProposalRow(
    proposal: payment(
      's1',
      3,
      stage: rust.ProposalStage.sent,
      approvals: const [maya, me],
      createdAt: 1797500000,
    ),
    onTap: () {},
  ),
];

Widget askCard({
  String who = 'Maya asks to send',
  String key = maya,
  String amount = '80',
  String detail = 'To $payeeFull · "Q1 grants"\nWaits until $goesOutDay',
  String action = 'Review',
}) => RequestCard(
  tileKey: key,
  who: who,
  amount: amount,
  detail: detail,
  action: action,
  onTap: () {},
  onAction: () {},
);

const waitingRow = StepRow(
  icon: AppIcons.time,
  leading: WaitRing(0.35),
  title: 'Goes out $goesOutDay',
  detail: 'Q1 grants · to $payeeFull',
  amount: '80',
);

const collectingRow = StepRow(
  icon: AppIcons.users,
  leading: WaitRing(0.2),
  title: 'Needs 1 more approval',
  detail: 'Q1 grants · by $approveByDay, would go out $goesOutDay',
  amount: '80',
);

const heldLine = '42.3748 free · 100 held until $goesOutDay';

Widget requestScreen({
  String asker = maya,
  String line = 'Maya asks to send',
  String amount = '80.00',
  String memo = 'Q1 grants',
  Widget? wait,
  bool first = false,
  String approve = 'Approve',
  String? refused,
  String? reason,
  Future<void> Function()? onApprove,
  VoidCallback? onDone,
}) => Builder(
  builder: (context) {
    final colors = context.colors;
    return Screen2(
      title: 'Payment request',
      bottom: [
        ActionButton(
          label: approve,
          icon: AppIcons.check,
          doneLabel: 'Approved',
          enabled: refused == null,
          onPressed: onApprove ?? () async {},
          onDone: onDone,
        ),
        gap,
        ActionButton(
          label: 'Decline',
          variant: AppButtonVariant.ghost,
          onPressed: () async {},
        ),
      ],
      children: [
        gapM,
        Center(child: SignerTile(keyHex: asker, size: 56)),
        gapS,
        Text(
          line,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        gap,
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: amount,
                  style: AppTypography.hero.copyWith(color: colors.text.accent),
                ),
                TextSpan(
                  text: ' $kTicker',
                  style: AppTypography.heroTicker.copyWith(
                    color: colors.text.value,
                  ),
                ),
              ],
            ),
          ),
        ),
        gapS,
        ToChip(first: first),
        gapS,
        Text(
          '"$memo"',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(color: colors.text.accent),
        ),
        if (wait != null) ...[gapM, wait],
        if (refused != null) ...[
          gapM,
          WaitNote(
            icon: AppIcons.warningCircle,
            pill: refused,
            lines: [?reason],
          ),
        ],
        if (refused == null) ...[
          gapM,
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppIcon(AppIcons.checkCircle, size: 18, color: colors.icon.value),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  'Checked on this phone',
                  style: AppTypography.bodyMediumStrong.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
            ],
          ),
        ],
        gapS,
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Details',
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.secondary,
              ),
            ),
            const SizedBox(width: AppSpacing.xxs),
            Transform.rotate(
              angle: 1.5708,
              child: AppIcon(
                AppIcons.chevronForward,
                size: 16,
                color: colors.icon.muted,
              ),
            ),
          ],
        ),
      ],
    );
  },
);

const waitPill = WaitNote(
  pill: 'Waits until $goesOutDay',
  lines: ['Over 50 $kTicker in 7 days.'],
);

Widget _review({
  required String amount,
  required List<Widget> rows,
  Widget? above,
}) => Screen2(
  title: 'Review payment',
  bottom: [
    ActionButton(
      label: 'Propose and approve',
      icon: AppIcons.plane,
      onPressed: () async {},
    ),
    gap,
    ghost('Cancel'),
  ],
  children: [
    Hero2(label: 'New payment', amount: amount),
    if (above != null) ...[gapS, above],
    gapM,
    Rows(rows),
  ],
);

const _approvals = DetailRow(label: 'Approvals', value: '2 of 3 signers');

List<TimelineStep> _mine() => const [
  TimelineStep(_done, 'Proposed by You', 'Dec 22, 10:00'),
  TimelineStep(_done, 'Approved by You', 'Dec 22, 10:00'),
];

List<TimelineStep> _approved() => const [
  TimelineStep(_done, 'Proposed by Maya', 'Dec 22, 10:00'),
  TimelineStep(_done, 'Approved by Maya', 'Dec 22, 10:00'),
  TimelineStep(_done, 'Approved by You', 'Dec 22, 14:05'),
];

const _goesOut = NextLine(
  'Goes out $goesOutDay',
  body: 'Around 10:00, unless a signer cancels it.',
  ring: 0.35,
  onCard: true,
);

const _needsOne = NextLine(
  'Needs 1 more approval',
  body: 'By $approveByTime. Then it would go out $goesOutDay.',
  ring: 0.2,
  onCard: true,
);

const _confirmBody =
    '80 $kTicker to $payeeShort. Maya and Ravi see that you cancelled it.';

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
}

List<Shot> homeShots() => [
  Shot(
    'home-idle',
    baseOverrides(),
    child: () => ProtoHome(recent: recentRows()),
  ),
  Shot(
    'home-collecting',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: '42.3748 free · 100 set aside for your payment',
      inProgress: const [collectingRow],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-asked',
    baseOverrides(),
    child: () => ProtoHome(needsYou: [askCard()], recent: recentRows()),
  ),
  Shot(
    'home-waiting',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: heldLine,
      inProgress: const [waitingRow],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-both',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: heldLine,
      needsYou: [
        askCard(
          who: 'Ravi asks to send',
          key: ravi,
          amount: '12.5',
          detail: 'To $payeeFull · "Audit"',
        ),
      ],
      inProgress: const [waitingRow],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-changes',
    baseOverrides(),
    child: () => ProtoHome(
      inProgress: const [
        StepRow(
          icon: AppIcons.time,
          leading: WaitRing(0.35),
          title: 'Policy changes $goesOutDay',
          detail: 'Up to 200 $kTicker in 7 days',
        ),
        StepRow(
          icon: AppIcons.users,
          leading: WaitRing(0.2),
          title: 'Nina replaces Ravi',
          detail: '1 of 2 approved, by $approveByDay',
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-cancelled-mine',
    baseOverrides(),
    child: () => ProtoHome(
      notices: const [
        Alert(
          'Ravi cancelled your payment',
          body: '80 $kTicker to $payeeFull',
          chevron: true,
        ),
      ],
      recent: [
        const StepRow(
          icon: AppIcons.cross,
          title: 'Cancelled by Ravi',
          detail: 'Q1 grants · Dec 23, 14:20',
          amount: '80',
          faded: true,
        ),
        ...recentRows(),
      ],
    ),
  ),
  Shot(
    'home-cancelling',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: heldLine,
      inProgress: const [
        StepRow(
          icon: AppIcons.renew,
          title: 'Cancelling',
          detail: 'Q1 grants · can still go out $goesOutDay',
          amount: '80',
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-ready',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: '42.3748 free · 100 held until $expiresDay',
      needsYou: [
        askCard(
          who: 'Ready to send',
          detail: 'To $payeeFull · "Q1 grants"\nSend before $expiresDay, 10:00',
          action: 'Send now',
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-server-behind',
    baseOverrides(),
    child: () => ProtoHome(
      sync: 'Server behind',
      heldText: '42.3748 free · 100 held until about $goesOutDay',
      inProgress: const [
        StepRow(
          icon: AppIcons.time,
          leading: WaitRing(0.35),
          title: 'Goes out about $goesOutDay',
          detail: 'Q1 grants · to $payeeFull',
          amount: '80',
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'activity',
    baseOverrides(),
    child: () => tabShell(
      tab: 1,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const MobileTopNav.back(title: 'Activity'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
                children: [
                  const MobileSurfaceCard(
                    cornerRadius: AppRadii.large,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionHead('In progress'),
                        gapS,
                        waitingRow,
                        gapS,
                        StepRow(
                          icon: AppIcons.users,
                          leading: WaitRing(0.1),
                          title: 'Needs 1 more approval',
                          detail: 'Hosting · by Dec 29',
                          amount: '12.5',
                        ),
                      ],
                    ),
                  ),
                  gapM,
                  MobileSurfaceCard(
                    cornerRadius: AppRadii.large,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionHead('Last 7 days'),
                        gapS,
                        ReceivedRow(received: received.first, onTap: () {}),
                        gapS,
                        const StepRow(
                          icon: AppIcons.cross,
                          title: 'Cancelled by Ravi',
                          detail: 'Rent · Dec 21, 14:20',
                          amount: '40',
                          faded: true,
                        ),
                        gapS,
                        recentRows().last,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  ),
];

List<Shot> paymentShots() => [
  Shot(
    'compose-within',
    baseOverrides(),
    child: () => _compose(amount: '12.5', available: '142.3748'),
  ),
  Shot(
    'compose-waits',
    baseOverrides(),
    child: () => _compose(amount: '80', available: '142.3748', note: waitPill),
  ),
  Shot(
    'compose-held',
    baseOverrides(),
    child: () => _compose(
      amount: '60',
      available: '42.3748',
      held: 'An 80 $kTicker payment holds 100 until $goesOutDay.',
      tooMuch: true,
    ),
  ),
  Shot(
    'review-within',
    baseOverrides(),
    child: () =>
        _review(amount: '12.50', rows: const [message, _approvals, fee]),
  ),
  Shot(
    'review-waits',
    baseOverrides(),
    child: () => _review(
      amount: '80.00',
      above: const Strip(
        'Waits until $goesOutDay',
        body:
            'Over 50 $kTicker in 7 days. Any signer can cancel it until then.',
      ),
      rows: const [
        message,
        DetailRow(label: 'Approve by', value: approveByTime),
        _approvals,
        fee,
      ],
    ),
  ),
  Shot(
    'review-pair',
    baseOverrides(),
    child: () => _review(
      amount: '30.00',
      above: const Strip(
        'Only one of them can go out',
        body:
            'This or Ravi\'s 15 $kTicker. 18.5 counted + 15 + 30 is over 50 $kTicker in 7 days. The other has to be proposed again.',
        icon: AppIcons.warningCircle,
      ),
      rows: const [
        DetailRow(label: 'Message', value: 'Hosting'),
        _approvals,
        fee,
      ],
    ),
  ),
  Shot(
    'review-same-money',
    baseOverrides(),
    child: () => _review(
      amount: '30.00',
      above: const Strip(
        'Only one of them can go out',
        body:
            'This or Ravi\'s 15 $kTicker. Both would spend the same 100 $kTicker. The other has to be proposed again.',
        icon: AppIcons.warningCircle,
      ),
      rows: const [
        DetailRow(label: 'Message', value: 'Hosting'),
        _approvals,
        fee,
      ],
    ),
  ),
  Shot(
    'request-within',
    baseOverrides(),
    child: () => requestScreen(
      amount: '12.50',
      memo: 'Audit',
      approve: 'Approve and send',
    ),
  ),
  Shot(
    'request-waits',
    baseOverrides(),
    child: () => requestScreen(
      wait: waitPill,
      first: true,
      approve: 'Approve and start the wait',
    ),
  ),
  Shot(
    'request-more-needed',
    baseOverrides(),
    child: () => requestScreen(
      wait: const WaitNote(
        pill: 'Waits until $goesOutDay',
        lines: ['Over 50 $kTicker in 7 days. Needs 2 more by $approveByDay.'],
      ),
    ),
  ),
  Shot(
    'request-refused-again',
    baseOverrides(),
    child: () => requestScreen(
      amount: '30.00',
      memo: 'Hosting',
      refused: 'This phone won\'t approve it',
      reason:
          'Only one of this and Ravi\'s 15 $kTicker can go out, and Ravi\'s has 2 approvals. Maya has to propose it again.',
    ),
  ),
  Shot(
    'request-refused-time',
    baseOverrides(),
    child: () => requestScreen(
      wait: waitPill,
      refused: 'This phone won\'t approve it',
      reason: 'It can\'t check the wait now. The server\'s time is off.',
    ),
  ),
  Shot(
    'request-refused-mismatch',
    baseOverrides(),
    child: () => requestScreen(
      refused: 'This phone won\'t approve it',
      reason: 'It doesn\'t match what is shown. Don\'t approve it anywhere.',
    ),
  ),
  Shot(
    'pay-collecting',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Proposed',
      next: _needsOne,
      steps: _mine(),
      rows: const [message, fee],
      bottom: [ghost('Cancel payment')],
    ),
  ),
  Shot(
    'pay-unapproved',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Proposed',
      next: const NextLine(
        'Not approved by you yet',
        body: 'Approving didn\'t go through. Approve by $approveByTime.',
        icon: AppIcons.warningCircle,
        onCard: true,
      ),
      steps: const [TimelineStep(_done, 'Proposed by You', 'Dec 22, 10:00')],
      rows: const [message, fee],
      bottom: [primary('Approve', icon: AppIcons.check)],
    ),
  ),
  Shot(
    'pay-declined-by-me',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Proposed',
      next: const NextLine(
        'Ravi can still approve it',
        body: 'By $approveByTime. Then it would go out $goesOutDay.',
        ring: 0.2,
        onCard: true,
      ),
      steps: const [
        TimelineStep(_done, 'Proposed by Maya', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by Maya', 'Dec 22, 10:00'),
        TimelineStep(_failed, 'Declined by You', 'Dec 22, 14:05'),
      ],
      rows: const [message, fee],
      bottom: [const Quiet('Cancel payment'), gap, ghost('Approve instead')],
      keepPinned: true,
    ),
  ),
  Shot(
    'pay-declined',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Declined',
      next: const NextLine(
        'Maya\'s approval works until Tue, Dec 29',
        body: 'Signed outside Zafe it could still go out.',
        icon: AppIcons.cross,
        onCard: true,
      ),
      amount: '12.50',
      steps: const [
        TimelineStep(_done, 'Proposed by Maya', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by Maya', 'Dec 22, 10:00'),
        TimelineStep(_failed, 'Declined by Ravi', 'Dec 22, 12:30'),
        TimelineStep(_failed, 'Declined by You', 'Dec 22, 14:05'),
      ],
      rows: const [DetailRow(label: 'Message', value: 'Audit')],
    ),
  ),
  Shot(
    'pay-waiting',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Waiting',
      next: _goesOut,
      steps: _approved(),
      rows: const [message, holds, fee],
      bottom: const [Quiet('Cancel payment')],
      keepPinned: true,
    ),
  ),
  Shot(
    'pay-cancel-confirm',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => PaymentPage2(
        title: 'Waiting',
        next: _goesOut,
        steps: _approved(),
        rows: const [message, holds, fee],
        keepPinned: true,
        bottom: [
          Quiet(
            'Cancel payment',
            onPressed: () => showAppConfirm(
              context,
              title: 'Cancel this payment?',
              body: _confirmBody,
              confirmLabel: 'Cancel payment',
              cancelLabel: 'Keep it',
            ),
          ),
        ],
      ),
    ),
    after: (tester) => _tap(tester, 'Cancel payment'),
  ),
  Shot(
    'pay-cancelling-needs-phone',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Cancelling',
      next: const NextLine(
        'Needs 1 more signer\'s phone to open Zafe',
        body:
            'In this 3 of 5 vault a cancel needs 3 signers\' apps. Until then it can still go out $goesOutDay.',
        icon: AppIcons.renew,
        onCard: true,
      ),
      steps: const [
        TimelineStep(_done, 'Proposed by Maya', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by Maya', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Cancel asked by You', 'Dec 22, 14:20'),
      ],
      rows: const [message],
    ),
  ),
  Shot(
    'pay-cancelling',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Cancelling',
      next: const NextLine(
        'Confirming on the network',
        body: 'Until it confirms, it can still go out $goesOutDay.',
        icon: AppIcons.renew,
        onCard: true,
      ),
      steps: [
        ..._approved(),
        const TimelineStep(_done, 'Cancel asked by You', 'Dec 23, 14:20'),
      ],
      rows: const [message],
    ),
  ),
  Shot(
    'pay-cancelled-by-me',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Cancelled',
      struck: true,
      next: const NextLine(
        'It can\'t go out',
        body: 'The cancel confirmed Dec 23, 14:31.',
        icon: AppIcons.cross,
        onCard: true,
      ),
      steps: [
        ..._approved(),
        const TimelineStep(_failed, 'Cancelled by You', 'Dec 23, 14:20'),
      ],
      rows: const [message],
      bottom: const [Quiet('Propose again')],
    ),
  ),
  Shot(
    'pay-cancelled-by-other',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Cancelled',
      struck: true,
      next: const NextLine(
        'It can\'t go out',
        body: 'The cancel confirmed Dec 23, 14:31.',
        icon: AppIcons.cross,
        onCard: true,
      ),
      steps: [
        ..._mine(),
        const TimelineStep(_done, 'Approved by Maya', 'Dec 22, 14:05'),
        const TimelineStep(_failed, 'Cancelled by Ravi', 'Dec 23, 14:20'),
      ],
      rows: const [message],
      bottom: const [Quiet('Propose again')],
    ),
  ),
  Shot(
    'pay-stopped',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Stopped',
      struck: true,
      next: const NextLine(
        'Your approval works until $expiresDay',
        body:
            'Zafe won\'t approve or send it. Signed outside Zafe it could still go out.',
        icon: AppIcons.cross,
        onCard: true,
      ),
      steps: [
        ..._mine(),
        const TimelineStep(_failed, 'Stopped by You', 'Dec 22, 11:40'),
      ],
      rows: const [message],
    ),
  ),
  Shot(
    'pay-cancelled-no-name',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Cancelled',
      struck: true,
      next: const NextLine(
        'It can\'t go out',
        body: 'Its cancel confirmed Dec 23, 14:31.',
        icon: AppIcons.cross,
        onCard: true,
      ),
      alert: const Alert(
        'Cancelled outside Zafe',
        body: 'No signer\'s Zafe asked for this. Ask Maya and Ravi who did.',
      ),
      steps: _approved(),
      rows: const [message],
    ),
  ),
  Shot(
    'pay-money-gone',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Not sent',
      struck: true,
      alert: const Alert(
        'A payment Zafe doesn\'t know spent its money',
        body:
            '100 $kTicker left the vault on Dec 23, 14:31. Ask Maya and Ravi now.',
        chevron: true,
      ),
      steps: _approved(),
      rows: const [message],
    ),
  ),
  Shot(
    'pay-sent-anyway',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Sent anyway',
      alert: const Alert(
        '80 $kTicker went out after you cancelled',
        body:
            'It was signed outside Zafe, or the cancel was too late. Ask Maya and Ravi which app they approved with.',
      ),
      steps: [
        ..._approved(),
        const TimelineStep(_done, 'Cancel asked by You', 'Dec 24, 09:40'),
        const TimelineStep(_done, 'Sent', 'Dec 24, 10:02'),
      ],
      rows: const [
        message,
        DetailRow(label: 'Tx ID', value: '9f3c2a1b...b2a1f0e9'),
      ],
    ),
  ),
  Shot(
    'pay-not-approved',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Not approved',
      next: const NextLine(
        'Your approval works until $expiresDay',
        body:
            'It needed 2 by $approveByDay. Zafe won\'t approve it now. Signed outside Zafe it could still go out.',
        icon: AppIcons.time,
        onCard: true,
      ),
      steps: _mine(),
      rows: const [message],
      bottom: [
        const Note('The new one replaces this. Only one can go out.'),
        gapS,
        primary('Propose again'),
      ],
    ),
  ),
  Shot(
    'pay-expired',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Expired',
      struck: true,
      next: const NextLine(
        'It can\'t go out',
        body: 'Expired $expiresDay.',
        icon: AppIcons.cross,
        onCard: true,
      ),
      steps: _mine(),
      rows: const [message],
      bottom: const [Quiet('Propose again')],
    ),
  ),
  Shot(
    'pay-ready',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Ready to send',
      next: const NextLine(
        'Send before $expiresDay, 10:00',
        body: 'No phone has sent it yet. After that it expires.',
        ring: 1,
        onCard: true,
      ),
      steps: _approved(),
      rows: const [message, fee],
      bottom: [
        primary('Send now', icon: AppIcons.plane),
        gap,
        ghost('Cancel payment'),
      ],
    ),
  ),
  Shot(
    'pay-sending',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Sending',
      next: const NextLine(
        'On its way',
        body: 'Sent to the network Dec 24, 10:02. Not confirmed yet.',
        icon: AppIcons.plane,
        onCard: true,
      ),
      steps: _approved(),
      rows: const [message, fee],
      bottom: const [Quiet('Send again')],
    ),
  ),
  Shot(
    'pay-pair',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Proposed',
      amount: '30.00',
      next: const NextLine(
        'Needs 1 more approval',
        body: 'Only this or Ravi\'s 15 $kTicker can go out.',
        ring: 0.1,
        onCard: true,
      ),
      steps: _mine(),
      rows: const [
        DetailRow(label: 'Message', value: 'Hosting'),
        fee,
      ],
      bottom: [ghost('Cancel payment')],
    ),
  ),
  Shot(
    'pay-pair-lost',
    baseOverrides(),
    child: () => PaymentPage2(
      title: 'Not sent',
      amount: '30.00',
      struck: true,
      next: const NextLine(
        'It can\'t go out',
        body: 'Ravi\'s 15 $kTicker went out instead, Dec 22, 16:05.',
        icon: AppIcons.cross,
        onCard: true,
      ),
      steps: _mine(),
      rows: const [DetailRow(label: 'Message', value: 'Hosting')],
      bottom: [primary('Propose again')],
    ),
  ),
];

Widget motionWaiting(VoidCallback onCancel) => PaymentPage2(
  title: 'Waiting',
  next: _goesOut,
  steps: _approved(),
  rows: const [message, holds, fee],
  keepPinned: true,
  bottom: [Quiet('Cancel payment', onPressed: onCancel)],
);

Widget motionCancelling() => PaymentPage2(
  title: 'Cancelling',
  next: const NextLine(
    'Confirming on the network',
    body: 'Until it confirms, it can still go out $goesOutDay.',
    icon: AppIcons.renew,
    onCard: true,
  ),
  steps: [
    ..._approved(),
    const TimelineStep(_done, 'Cancel asked by You', 'Dec 23, 14:20'),
  ],
  rows: const [message],
);

const motionConfirmBody = _confirmBody;
