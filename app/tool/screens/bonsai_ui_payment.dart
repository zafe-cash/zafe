import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_review_row.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/features/home/needs_you.dart';
import 'package:zafe/src/features/proposals/proposal_parts.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;

import 'bonsai_ui_parts.dart';

final big = proposal('p1', payZat, memo: 'Q1 grants', approvals: const [maya]);

final bigApproved = proposal(
  'p1',
  payZat,
  memo: 'Q1 grants',
  stage: rust.ProposalStage.approved,
  approvals: const [maya, me],
  myVote: rust.MyVote.approved,
);

const goesOut = 'Goes out $goes';
final heldLine = '${zec(heldZat)} held until $goes';

Widget compose({
  required String amount,
  required int availableZat,
  String? held,
  Widget? note,
  bool tooMuch = false,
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
                            '${zec(availableZat)} ZEC available',
                            style: AppTypography.labelLarge.copyWith(
                              color: colors.text.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (held != null) ...[gapXs, quiet(held)],
                  gap,
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: amount,
                            style: AppTypography.hero.copyWith(
                              color: tooMuch
                                  ? colors.text.destructive
                                  : colors.text.accent,
                            ),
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
                  ),
                  if (note != null) ...[gapXs, note],
                  gap,
                  fieldLabel('Sending to'),
                  gapXs,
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
                                compactAddress(payee),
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
                        Expanded(
                          child: Text(
                            'Q1 grants',
                            style: AppTypography.labelLarge.copyWith(
                              color: colors.text.primary,
                            ),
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
                  child: Text(tooMuch ? 'Not enough ZEC' : 'Finish & review'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

Widget composeOver() => compose(
  amount: '80',
  availableZat: balanceZat,
  note: const WaitNote(goesOut, why: 'Over 50 ZEC this week'),
);

Widget composeHeld({bool block = false}) => compose(
  amount: '60',
  availableZat: freeZat,
  held: '${zec(heldZat)} ZEC is held for a payment until $goes.',
  tooMuch: true,
  note: Builder(
    builder: (context) => Text(
      '${zec(afterZat)} ZEC available from $goes',
      textAlign: TextAlign.center,
      style: AppTypography.labelLarge.copyWith(
        color: context.colors.text.accent,
      ),
    ),
  ),
);

Widget reviewOver() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            MobileTopNav.back(title: 'Review payment', onBack: () {}),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                children: [
                  PaymentCard(
                    label: 'New payment',
                    amountText: zec(payZat),
                    address: payee,
                  ),
                  gapS,
                  const WaitNote(
                    goesOut,
                    center: false,
                    why: 'Over 50 ZEC this week. Approvals close $approveBy.',
                  ),
                  gap,
                  MobileSurfaceCard(
                    cornerRadius: AppRadii.large,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.md,
                    ),
                    child: Column(
                      children: [
                        const DetailRow(label: 'Message', value: 'Q1 grants'),
                        const DetailDivider(),
                        const DetailRow(
                          label: 'Approvals needed',
                          value: '2 of 3 signers',
                        ),
                        const DetailDivider(),
                        DetailRow(
                          label: 'Network fee',
                          value: '${zec(feeZat)} ZEC',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  AppButton(
                    expand: true,
                    onPressed: () {},
                    leading: const AppIcon(AppIcons.plane, size: 20),
                    child: const Text('Propose payment'),
                  ),
                  gapS,
                  AppButton(
                    expand: true,
                    variant: AppButtonVariant.ghost,
                    onPressed: () {},
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  },
);

Widget request() => ZafeScreen(
  title: 'Payment request',
  bottom: buttons('Approve', icon: AppIcons.check, ghost: 'Decline'),
  children: [
    PaymentRequestView(
      proposal: big,
      members: members,
      me: me,
      names: SignerNames(local: names),
      note: const Column(
        children: [
          WaitNote(goesOut, why: 'Over 50 ZEC this week'),
          gap,
          ApprovalStrip(
            approved: [maya],
            label: 'Maya approved. 1 more by $approveBy.',
          ),
        ],
      ),
    ),
  ],
);

Widget afterApprove() => Moment(
  top: const ApprovalStrip(
    approved: [maya, me],
    label: 'Maya and you',
    size: 56,
  ),
  label: 'Approved',
  hero: heroAmount(zec(payZat)),
  second: goesOut,
  third: 'Any 2 of 3 can cancel before then.',
  primary: 'Done',
);

Widget afterApproveDate() => Builder(
  builder: (context) {
    final colors = context.colors;
    return Moment(
      label: 'Approved',
      hero: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          goes,
          maxLines: 1,
          style: AppTypography.hero.copyWith(color: colors.text.accent),
        ),
      ),
      second: '${zec(payZat)} ZEC goes out then',
      third: 'Any 2 of 3 can cancel before then.',
      primary: 'Done',
    );
  },
);

Widget waiting({String? why, List<String> cancels = const []}) =>
    Builder(
      builder: (context) => ZafeScreen(
        title: 'Approved',
        bottom: cancels.contains(me)
            ? null
            : buttons(
                'Cancel payment',
                variant: AppButtonVariant.secondary,
                primaryKey: 'cancel',
                onPrimary: () => showAppConfirm(
                  context,
                  title: 'Cancel this payment?',
                  body: 'Needs 2 of 3 before $goes.',
                  confirmLabel: 'Ask to cancel',
                  cancelLabel: 'Keep it',
                ),
              ),
        children: [
          PaymentRequestView(
            proposal: bigApproved,
            members: members,
            me: me,
            names: SignerNames(local: names),
            note: Column(
              children: [
                WaitNote(
                  goesOut,
                  why:
                      why ??
                      'Holds ${zec(heldZat)} ZEC until then. ${zec(changeZat)} comes back.',
                ),
                gap,
                const ApprovalStrip(
                  approved: [maya, me],
                  label: 'Approved by Maya and you',
                ),
                if (cancels.isNotEmpty) ...[
                  gapS,
                  Text(
                    'You asked to cancel. 1 more before $goes.',
                    textAlign: TextAlign.center,
                    style: AppTypography.labelLarge.copyWith(
                      color: context.colors.text.accent,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

Widget homeWaiting({bool spendFirst = false}) => homeShell(
  balance: VaultCard(
    spendZat: freeZat,
    heldLine: heldLine,
    spendFirst: spendFirst,
  ),
  first: const [
    ActivityRow(
      icon: AppIcons.time,
      title: 'Approved',
      subtitle: goesOut,
      amount: '80',
    ),
  ],
);

Widget homeCancelRequest() => homeShell(
  balance: VaultCard(spendZat: freeZat, heldLine: heldLine),
  needs: [
    RequestCard(
      tileKey: ravi,
      who: 'Ravi asks to cancel',
      amount: '80',
      detail: goesOut,
      action: 'Cancel payment',
      declineLabel: 'Let it go out',
      onTap: () {},
      onAction: () {},
      onDecline: () {},
    ),
  ],
);

Widget homeCancelled() => homeShell(
  balance: const VaultCard(totalZat: balanceZat - feeZat),
  first: const [
    ActivityRow(
      icon: AppIcons.cross,
      title: 'Cancelled',
      subtitle: 'Dec 23, 14:20',
      amount: '80',
      struck: true,
    ),
  ],
);

Widget homeReady() => homeShell(
  balance: VaultCard(spendZat: freeZat, heldLine: '${zec(heldZat)} held'),
  needs: [
    RequestCard(
      tileKey: maya,
      who: 'Ready to send',
      amount: '80',
      detail: 'Expires Dec 26, 10:00',
      action: 'Send now',
      onTap: () {},
      onAction: () {},
    ),
  ],
);

Widget late() => ZafeScreen(
  title: 'Payment request',
  bottom: buttons('Propose again'),
  children: [
    PaymentRequestView(
      proposal: big,
      members: members,
      me: me,
      names: SignerNames(local: names),
      note: warn('Approvals closed $approveBy', align: TextAlign.center),
    ),
  ],
);

final paymentShots = <Shot>[
  Shot('3-over-limit', '01-home', homeShell),
  Shot('3-over-limit', '02-compose', composeOver),
  Shot('3-over-limit', '03-review', reviewOver),
  Shot('3-over-limit', '04-request', request),
  Shot('3-over-limit', '05-after-approve', afterApprove),
  Shot('3-over-limit', '06-home-waiting', homeWaiting),
  Shot('3-over-limit', '07-waiting-detail', waiting),
  Shot('3-over-limit', '08-compose-held', composeHeld),
  Shot('3-over-limit', '09-cancel-confirm', waiting, act: tapKey('cancel')),
  Shot(
    '3-over-limit',
    '10-cancel-asked',
    () => waiting(cancels: const [me]),
  ),
  Shot('3-over-limit', '11-cancel-other-home', homeCancelRequest),
  Shot('3-over-limit', '12-cancelled-home', homeCancelled),
  Shot('3-over-limit', '13-approvals-closed', late),
  Shot('3-over-limit', '14-ready-to-send', homeReady),
  Shot('discarded', 'after-approve-date-hero', afterApproveDate),
  Shot('discarded', 'home-spendable-hero', () => homeWaiting(spendFirst: true)),
];
