import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_review_row.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/proposals/proposal_parts.dart';
import 'package:zafe/src/features/proposals/proposal_status.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';
import 'package:zafe/src/features/received/received_row.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'ui3_kit.dart';
import 'ui3_parts.dart';

const _done = stDone;
const _now = stNow;
const _failed = stFailed;

final _ask = payment(
  'ask',
  80,
  memo: 'Q1 grants',
  approvals: const [maya],
  oneMemberCancels: true,
  sendsAtHeight: tipHeight + 6912,
  expiryHeight: tipHeight + 6912 * 2,
);

final _small = payment('small', 12.5, memo: 'Audit', approvals: const [maya]);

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

Widget _askCard({String detail = 'Q1 grants · waits until $goesOutDay'}) =>
    RequestCard(
      tileKey: maya,
      who: 'Maya',
      amount: '80',
      detail: detail,
      action: 'Approve',
      onTap: () {},
      onAction: () {},
      onDecline: () {},
    );

const _waitingRow = StepRow(
  icon: AppIcons.time,
  title: 'Goes out $goesOutDay',
  detail: 'Approved by Maya and you',
  amount: '80',
);

const _held = '100 held until $goesOutDay · 42.3748 free';

Widget _request({
  required rust.ProposalInfo p,
  Widget? note,
  bool blocked = false,
}) => ZafeScreen(
  title: 'Payment request',
  bottom: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActionButton(
        label: 'Approve',
        icon: AppIcons.check,
        doneLabel: 'Approved',
        enabled: !blocked,
        onPressed: () async {},
      ),
      gap,
      ActionButton(
        label: 'Decline',
        variant: AppButtonVariant.ghost,
        onPressed: () async {},
      ),
    ],
  ),
  children: [
    PaymentRequestView(
      proposal: p,
      members: members3,
      me: me,
      names: names,
      height: tipHeight,
      note: note,
    ),
  ],
);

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
            MobileTopNav.back(title: 'Enter amount', onBack: () {}),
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

Widget _review({
  required String amount,
  required List<Widget> rows,
  Widget? above,
}) => ZafeScreen(
  title: 'Review payment',
  children: [
    PaymentCard(
      label: 'New payment',
      amountText: amount,
      address: payee,
      isPublic: false,
      onFullAddress: () {},
    ),
    if (above != null) ...[gapS, above],
    gapM,
    Rows(rows),
    const SizedBox(height: AppSpacing.lg),
    ActionButton(
      label: 'Propose and approve',
      icon: AppIcons.plane,
      onPressed: () async {},
    ),
    gapS,
    ghost('Cancel'),
  ],
);

const _fee = DetailRow(label: 'Network fee', value: '0.0001 $kTicker');
const _message = DetailRow(label: 'Message', value: 'Q1 grants');

List<TimelineStep> _approved() => const [
  TimelineStep(_done, 'Proposed by Maya', 'Dec 22, 10:00'),
  TimelineStep(_done, 'Approved by Maya'),
  TimelineStep(_done, 'Approved by You'),
];

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
}

List<Shot> homeShots() => [
  Shot(
    'home-collecting',
    baseOverrides(),
    child: () => ProtoHome(
      inProgress: const [
        StepRow(
          icon: AppIcons.users,
          title: '1 of 2 approved',
          detail: 'Approve by $approveByDay',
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
                  MobileSurfaceCard(
                    cornerRadius: AppRadii.large,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionHead('In progress'),
                        gapS,
                        _waitingRow,
                        gapS,
                        const StepRow(
                          icon: AppIcons.users,
                          title: '1 of 2 approved',
                          detail: 'Hosting · expires Dec 29',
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
                        const SectionHead('This week'),
                        gapS,
                        const StepRow(
                          icon: AppIcons.cross,
                          title: 'Cancelled by Ravi',
                          detail: 'Dec 21, 14:20',
                          amount: '40',
                          faded: true,
                        ),
                        gapS,
                        ...[
                          for (final row in recentRows()) ...[row, gapS],
                        ],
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
  Shot(
    'home-queue-tab',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: _held,
      notices: const [
        StepRow(
          icon: AppIcons.history,
          title: '2 in the queue',
          detail: '1 needs you',
          chevron: true,
        ),
      ],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-idle',
    baseOverrides(),
    child: () => ProtoHome(recent: recentRows()),
  ),
  Shot(
    'home-asked',
    baseOverrides(),
    child: () => ProtoHome(needsYou: [_askCard()], recent: recentRows()),
  ),
  Shot(
    'home-waiting',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: _held,
      inProgress: const [_waitingRow],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-both',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: _held,
      needsYou: [
        RequestCard(
          tileKey: ravi,
          who: 'Ravi',
          amount: '12.5',
          detail: 'Audit',
          action: 'Approve',
          onTap: () {},
          onAction: () {},
          onDecline: () {},
        ),
      ],
      inProgress: const [_waitingRow],
      recent: recentRows(),
    ),
  ),
  Shot(
    'home-cancelled-mine',
    baseOverrides(),
    child: () => ProtoHome(
      notices: [
        NoticeCard(
          title: 'Ravi cancelled your payment',
          body: '80 $kTicker to $payeeShort. Nothing left the vault.',
          onTap: () {},
        ),
      ],
      recent: [
        const StepRow(
          icon: AppIcons.cross,
          title: 'Cancelled by Ravi',
          detail: 'Dec 23, 14:20',
          amount: '80',
          faded: true,
        ),
        ...recentRows(),
      ],
    ),
  ),
  Shot(
    'home-ready',
    baseOverrides(),
    child: () => ProtoHome(
      heldText: '100 held for a payment · 42.3748 free',
      needsYou: [
        RequestCard(
          tileKey: maya,
          who: 'Maya',
          amount: '80',
          detail: 'Ready since $goesOutDay · send by $sendByDay',
          action: 'Send now',
          onTap: () {},
          onAction: () {},
        ),
      ],
      recent: recentRows(),
    ),
  ),
];

const _waitStrip = NextStrip(
  'Goes out $goesOutTime',
  detail: 'Unless a signer cancels it. Zafe sends it by itself.',
);

List<Shot> paymentShots() => [
  Shot(
    'compose-waits',
    baseOverrides(),
    child: () => _compose(
      amount: '80',
      available: '142.3748',
      note: const WaitNote(
        pill: 'Waits until $goesOutDay',
        lines: ['With this, more than 50 $kTicker leaves in 7 days.'],
      ),
    ),
  ),
  Shot(
    'compose-within',
    baseOverrides(),
    child: () => _compose(amount: '12.5', available: '142.3748'),
  ),
  Shot(
    'compose-held',
    baseOverrides(),
    child: () => _compose(
      amount: '60',
      available: '42.3748',
      held: '100 more is held for a payment until $goesOutDay.',
      tooMuch: true,
    ),
  ),
  Shot(
    'review-waits',
    baseOverrides(),
    child: () => _review(
      amount: '80.00',
      above: const NextStrip(
        'Waits until $goesOutDay',
        detail:
            'More than 50 $kTicker would leave in 7 days. Any signer can cancel it while it waits.',
      ),
      rows: const [
        _message,
        DetailRow(label: 'Approve by', value: approveByTime),
        DetailRow(label: 'Approvals needed', value: '2 of 3 signers'),
        _fee,
      ],
    ),
  ),
  Shot(
    'review-within',
    baseOverrides(),
    child: () => _review(
      amount: '12.50',
      rows: const [
        DetailRow(label: 'Message', value: 'Audit'),
        DetailRow(label: 'Approvals needed', value: '2 of 3 signers'),
        _fee,
      ],
    ),
  ),
  Shot(
    'review-pair',
    baseOverrides(),
    child: () => _review(
      amount: '30.00',
      above: const NextStrip(
        'Only this or Ravi\'s 15 $kTicker can go out',
        detail:
            'Together they pass 50 $kTicker in 7 days. The one approved first goes out. The other has to be proposed again.',
        icon: AppIcons.warningCircle,
      ),
      rows: const [
        DetailRow(label: 'Message', value: 'Hosting'),
        DetailRow(label: 'Approvals needed', value: '2 of 3 signers'),
        _fee,
      ],
    ),
  ),
  Shot(
    'request-waits',
    baseOverrides(items: [_ask], waits: true),
    child: () => _request(
      p: _ask,
      note: const WaitNote(
        pill: 'Waits until $goesOutDay',
        lines: ['More than 50 $kTicker in 7 days. Approve by $approveByTime.'],
      ),
    ),
  ),
  Shot(
    'request-within',
    baseOverrides(items: [_small]),
    child: () => _request(p: _small),
  ),
  Shot(
    'pay-collecting',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Proposed',
      next: const NextStrip(
        'Approve by $approveByTime',
        detail: 'Then it waits until $goesOutDay.',
      ),
      steps: const [
        TimelineStep(_done, 'Proposed by You', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by You'),
        TimelineStep(_now, 'Waiting for 1 more approval', 'Maya or Ravi'),
      ],
      rows: const [_message, _fee],
      bottom: [ghost('Cancel payment')],
    ),
  ),
  Shot(
    'pay-waiting',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Waiting',
      next: _waitStrip,
      steps: [
        ..._approved(),
        const TimelineStep(_now, 'Waiting 1 day', 'Over 50 $kTicker in 7 days'),
      ],
      rows: const [_message, _fee],
      bottom: [secondary('Cancel payment')],
    ),
  ),
  Shot(
    'pay-cancel-confirm',
    baseOverrides(),
    child: () => Builder(
      builder: (context) => PaymentPage(
        title: 'Waiting',
        next: _waitStrip,
        steps: [
          ..._approved(),
          const TimelineStep(
            _now,
            'Waiting 1 day',
            'Over 50 $kTicker in 7 days',
          ),
        ],
        rows: const [_message, _fee],
        bottom: [
          AppButton(
            expand: true,
            variant: AppButtonVariant.secondary,
            onPressed: () => showAppConfirm(
              context,
              title: 'Cancel this payment?',
              body:
                  '80 $kTicker to $payeeShort won\'t go out. Maya and Ravi see that you cancelled it. It can be proposed again.',
              confirmLabel: 'Cancel payment',
              cancelLabel: 'Keep it',
            ),
            child: const Text('Cancel payment'),
          ),
        ],
      ),
    ),
    after: (tester) => _tap(tester, 'Cancel payment'),
  ),
  Shot(
    'pay-cancelling',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Cancelling',
      next: const NextStrip(
        'Cancelling',
        detail:
            'Confirming on the network, a few minutes. The 100 $kTicker it held is free again after that.',
        icon: AppIcons.renew,
      ),
      steps: [
        ..._approved(),
        const TimelineStep(_now, 'Cancelled by You', 'Dec 23, 14:20'),
      ],
      rows: const [_message],
    ),
  ),
  Shot(
    'pay-cancelled-by-me',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Cancelled',
      struck: true,
      steps: [
        ..._approved(),
        const TimelineStep(
          _failed,
          'Cancelled by You',
          'Dec 23, 14:20. Nothing left the vault.',
        ),
      ],
      rows: const [_message],
      bottom: [secondary('Propose again')],
    ),
  ),
  Shot(
    'pay-cancelled-by-other',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Cancelled',
      struck: true,
      steps: const [
        TimelineStep(_done, 'Proposed by You', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by You'),
        TimelineStep(_done, 'Approved by Maya'),
        TimelineStep(
          _failed,
          'Cancelled by Ravi',
          'Dec 23, 14:20. Nothing left the vault.',
        ),
      ],
      rows: const [_message],
      notes: const [
        Note(
          'Any signer can cancel a payment while it waits. If one keeps doing it, the others can remove them in Signers.',
        ),
      ],
      bottom: [secondary('Propose again')],
    ),
  ),
  Shot(
    'pay-cancelled-no-name',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Cancelled',
      struck: true,
      next: NoticeCard(
        title: 'No signer asked for this in Zafe',
        body:
            'Someone who can read this vault sent the cancel another way. Check with the other signers.',
      ),
      steps: [
        ..._approved(),
        const TimelineStep(
          _failed,
          'Cancelled',
          'Dec 23, 14:20. Nothing left the vault.',
        ),
      ],
      rows: const [_message],
      bottom: [secondary('Propose again')],
    ),
  ),
  Shot(
    'pay-sent-anyway',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Sent anyway',
      next: NoticeCard(
        title: '80 $kTicker went out',
        body:
            'The cancel didn\'t confirm before the payment went out. Check with the other signers.',
      ),
      steps: [
        ..._approved(),
        const TimelineStep(_failed, 'Cancelled by You', 'Dec 24, 09:40'),
        const TimelineStep(_done, 'Sent', 'Dec 24, 10:02'),
      ],
      rows: const [
        _message,
        DetailRow(label: 'Tx ID', value: '9f3c2a1b...b2a1f0e9'),
      ],
    ),
  ),
  Shot(
    'pay-not-approved',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Expired',
      struck: true,
      steps: const [
        TimelineStep(_done, 'Proposed by You', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by You'),
        TimelineStep(
          _failed,
          'Not approved in time',
          'It needed 2 approvals by $approveByDay. Nothing left the vault.',
        ),
      ],
      rows: const [_message],
      bottom: [primary('Propose again')],
    ),
  ),
  Shot(
    'pay-ready',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Ready to send',
      next: const NextStrip(
        'Send by $sendByDay',
        detail: 'No phone sent it on $goesOutDay. After $sendByDay it expires.',
      ),
      steps: [
        ..._approved(),
        const TimelineStep(_done, 'Waited 1 day'),
        const TimelineStep(_now, 'Ready to send'),
      ],
      rows: const [_message, _fee],
      bottom: [
        primary('Send now', icon: AppIcons.plane),
        gap,
        ghost('Cancel payment'),
      ],
    ),
  ),
  Shot(
    'pay-pair',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Proposed',
      amount: '30.00',
      next: const NextStrip(
        'Only this or Ravi\'s 15 $kTicker can go out',
        detail: 'Together they pass 50 $kTicker in 7 days.',
        icon: AppIcons.warningCircle,
      ),
      steps: const [
        TimelineStep(_done, 'Proposed by You', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by You'),
        TimelineStep(_now, 'Waiting for 1 more approval', 'Maya or Ravi'),
      ],
      rows: const [
        DetailRow(label: 'Message', value: 'Hosting'),
        _fee,
      ],
      bottom: [ghost('Cancel payment')],
    ),
  ),
  Shot(
    'pay-pair-lost',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Not sent',
      amount: '30.00',
      struck: true,
      steps: const [
        TimelineStep(_done, 'Proposed by You', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by You'),
        TimelineStep(
          _failed,
          'Ravi\'s 15 $kTicker went out instead',
          'Dec 22, 16:05. Together they passed 50 $kTicker in 7 days.',
        ),
      ],
      rows: const [DetailRow(label: 'Message', value: 'Hosting')],
      notes: const [Note('Proposed again now, it waits until Fri, Dec 25.')],
      bottom: [primary('Propose again')],
    ),
  ),
  Shot(
    'pay-declined-by-me',
    baseOverrides(),
    child: () => PaymentPage(
      title: 'Proposed',
      next: const NextStrip(
        'Approve by $approveByTime',
        detail: 'Then it waits until $goesOutDay.',
      ),
      steps: const [
        TimelineStep(_done, 'Proposed by Maya', 'Dec 22, 10:00'),
        TimelineStep(_done, 'Approved by Maya'),
        TimelineStep(_failed, 'Declined by You'),
        TimelineStep(_now, 'Waiting for 1 more approval', 'Ravi'),
      ],
      rows: const [_message, _fee],
      bottom: [ghost('Cancel payment')],
    ),
  ),
  Shot(
    'review-same-coin',
    baseOverrides(),
    child: () => _review(
      amount: '30.00',
      above: const NextStrip(
        'Only this or Ravi\'s 15 $kTicker can go out',
        detail:
            'Both need the same coin in the vault. The one approved first goes out. The other has to be proposed again.',
        icon: AppIcons.warningCircle,
      ),
      rows: const [
        DetailRow(label: 'Message', value: 'Hosting'),
        DetailRow(label: 'Approvals needed', value: '2 of 3 signers'),
        _fee,
      ],
    ),
  ),
  Shot(
    'request-blocked',
    baseOverrides(items: [_small]),
    child: () => _request(
      p: _small,
      blocked: true,
      note: const WaitNote(
        icon: AppIcons.warningCircle,
        pill: 'Can\'t be approved now',
        lines: [
          'Ravi\'s 15 $kTicker was approved first and only one of the two can go out.',
        ],
      ),
    ),
  ),
];

Widget motionAskCard() => _askCard();

Widget motionWaitingRow() => _waitingRow;

String motionHeld() => _held;

rust.ProposalInfo motionAsk() => _ask;

Widget motionWaitingPage(VoidCallback onCancel) => PaymentPage(
  title: 'Waiting',
  next: _waitStrip,
  steps: [
    ..._approved(),
    const TimelineStep(_now, 'Waiting 1 day', 'Over 50 $kTicker in 7 days'),
  ],
  rows: const [_message, _fee],
  bottom: [
    AppButton(
      expand: true,
      variant: AppButtonVariant.secondary,
      onPressed: onCancel,
      child: const Text('Cancel payment'),
    ),
  ],
);

Widget motionCancellingPage() => PaymentPage(
  title: 'Cancelling',
  next: const NextStrip(
    'Cancelling',
    detail:
        'Confirming on the network, a few minutes. The 100 $kTicker it held is free again after that.',
    icon: AppIcons.renew,
  ),
  steps: [
    ..._approved(),
    const TimelineStep(_now, 'Cancelled by You', 'Dec 23, 14:20'),
  ],
  rows: const [_message],
);
