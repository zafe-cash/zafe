import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/reading_line.dart';
import '../../core/config/network_config.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/storage/member_names.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/layout/mobile/seen_gate.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/privacy/privacy_mask.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/app_tappable.dart';
import 'package:go_router/go_router.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../home/server_trust.dart';
import '../../core/security/desktop_secrets.dart' show tapWord, thisDevice;
import '../../core/widgets/mobile/mobile_address_verify_sheet.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/policy_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/tx_chain_facts_provider.dart';
import '../../rust/api/payments.dart' as payments_api;
import '../../rust/api/vault_ops.dart' as rust;
import '../home/home_model.dart' show heldUntil;
import '../proposals/past_words.dart';
import '../proposals/proposal_parts.dart';
import '../proposals/proposal_status.dart';
import '../proposals/proposal_timeline.dart';
import 'cancel_words.dart' show kServerSaid;
import 'payment_page_model.dart';
import 'payment_widgets.dart';

List<TimelineStep> historySteps(PaymentPageInput input) => [
  for (final line in paymentHistory(input))
    TimelineStep(
      line.failed ? StepState.failed : StepState.done,
      line.title,
      line.at == null ? null : momentOfSeconds(line.at!),
    ),
];

bool paymentReviewed(rust.ProposalInfo p) =>
    p.stage == rust.ProposalStage.open ||
    p.stage == rust.ProposalStage.waiting ||
    p.stage == rust.ProposalStage.approved ||
    p.stage == rust.ProposalStage.cancelling;

String asksLine(rust.ProposalInfo p, String who) =>
    p.payments.isEmpty ? '$who asks to move funds' : '$who asks to send';

String publicLine(int recipients) => recipients > 1
    ? 'Includes a public address. Anyone can see that payment.'
    : 'Public address. Anyone can see this payment.';

const kBackToVault = 'Back to the vault';
String get checkedHere => 'Checked on $thisDevice';
String get checkingHere => 'Checking on $thisDevice...';

List<(String, String)> requestFacts(
  rust.ReviewInfo checked, {
  required bool hide,
}) => [
  _feeFact(checked.feeZat, hide),
  (
    'Change to vault',
    amountWithTicker(
      ZecAmount.fromZatoshi(checked.changeZat).receipt.amountText,
      hide: hide,
    ),
  ),
];

(String, String)? serverSaidFact(PaymentPageInput input) =>
    switch (input.cancelFailed?.serverSaid) {
      null => null,
      final said => (kServerSaid, said),
    };

(String, String) _feeFact(BigInt fee, bool hide) => (
  'Network fee',
  amountWithTicker(ZecAmount.fromZatoshi(fee).fee.amountText, hide: hide),
);

const kHeldWithIt = 'Held with it';

String backAfterSent(BigInt zat, {required bool hide}) =>
    '${hide ? fixedPrivacyMask() : zecText(zat)}, back after it\'s sent';

List<(String, String)> paymentFacts(
  PaymentPageInput input, {
  required rust.ReviewInfo? checked,
  required rust.PastPayment? past,
  required rust.TxChainFacts? mined,
  required bool hide,
}) {
  final p = input.proposal;
  String zec(BigInt zat) => amountWithTicker(
    ZecAmount.fromZatoshi(zat).receipt.amountText,
    hide: hide,
  );
  return [
    if (p.payments.isNotEmpty &&
        p.holdsZat > p.totalZat &&
        paymentReviewed(p) &&
        checked != null &&
        checked.changeZat > BigInt.zero)
      (
        kHeldWithIt,
        p.stage == rust.ProposalStage.cancelling
            ? '${zec(checked.changeZat)}, back when the cancel is through'
            : backAfterSent(checked.changeZat, hide: hide),
      ),
    if ((p.stillHeld, input.clock) case (
      final held?,
      final clock?,
    ) when !clock.reached(held.untilHeight))
      (kHeldWithIt, heldUntil(held, clock, hide: hide)),
    ?serverSaidFact(input),
    if (countedStill(input) case final counted?)
      (
        'Counts to the limit',
        counted == '' ? zec(p.totalZat) : '${zec(p.totalZat)}, for $counted',
      ),
    if (checked?.feeZat ?? past?.feeZat case final fee?) _feeFact(fee, hide),
    if (mined != null) ...[
      ('Block', '${mined.minedHeight}'),
      ('Confirmations', '${mined.confirmations}'),
    ],
  ];
}

class PaymentPageBody extends ConsumerWidget {
  const PaymentPageBody({
    super.key,
    required this.input,
    required this.model,
    this.send,
    this.onAlert,
    this.asks = false,
    this.past,
  });

  final rust.PastPayment? past;
  final PaymentPageInput input;
  final PaymentPageModel model;
  final SendState? send;
  final VoidCallback? onAlert;
  final bool asks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = input.proposal;
    final hide = ref.watch(privacyModeProvider) && !asks;
    final payment = p.payments.isEmpty ? null : p.payments.first;
    final review =
        paymentReviewed(p) &&
            !p.isAtTheOldAddress &&
            !pastExpiry(p, input.clock)
        ? ref.watch(proposalReviewProvider(p.id)).value
        : null;
    final checked = review?.verified == true ? review : null;
    final txid = p.txid ?? send?.txid;
    final facts = txid != null && proposalSent(p)
        ? ref.watch(txChainFactsProvider(txid)).value
        : null;
    final mined = facts != null && facts.minedHeight > 0;
    final details = <Widget>[
      if (payment != null && p.payments.length == 1 && payment.memo.isNotEmpty)
        DetailRow(label: 'Message', value: payment.memo),
      for (final (label, value) in paymentFacts(
        input,
        checked: checked,
        past: past,
        mined: mined ? facts : null,
        hide: hide,
      ))
        DetailRow(label: label, value: value),
      if (txid != null) TxIdRow(txid: txid),
    ];
    final alert = switch (model.alert) {
      null => null,
      final a => AlertCard(
        a.title,
        body: a.body.isEmpty ? null : a.body,
        urgent: a.isUrgent,
        onTap: a.opens == null ? null : onAlert,
      ),
    };
    final next = NextLine(
      model.nextTitle,
      body: model.nextBody,
      ring: model.ring,
      icon: model.icon,
      onCard: payment != null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (model.buttons.any((b) => b.approves)) const HiddenActivityCard(),
        const ReadingLine(),
        if (alert != null && model.alert!.isFirst) ...[
          alert,
          const SizedBox(height: AppSpacing.s),
        ],
        if (payment == null) ...[
          if (past == null) ...[
            const SweepCard(),
            const SizedBox(height: AppSpacing.s),
          ],
          InfoStrip(
            model.nextTitle,
            body: past == null || stayedTitle(past!.kind) == null
                ? model.nextBody
                : [?model.nextBody, stayedBody(past!.kind)].join('\n'),
            ring: model.ring,
            icon: model.icon,
          ),
        ] else
          PaymentHero(
            amountText: hide
                ? fixedPrivacyMask()
                : ZecAmount.fromZatoshi(p.totalZat).receipt.amountText,
            struck: model.struck,
            next: next,
            chip: PayeeChip(
              address: payment.address,
              recipients: p.payments.length,
              isPublic:
                  checked?.isPublic ??
                  (p.payments.length > 1
                      ? null
                      : payments_api
                            .checkAddress(
                              networkName: kZafeNetwork,
                              address: payment.address,
                            )
                            .isPublic),
              onCard: true,
              full: asks,
              onTap: () => showMobileAddressVerifySheet(
                context,
                title: 'Full address',
                address: payment.address,
              ),
            ),
          ),
        if (alert != null && !model.alert!.isFirst) ...[
          const SizedBox(height: AppSpacing.s),
          alert,
        ],
        for (final warning in lookalikesWhileOpen(input)) ...[
          const SizedBox(height: AppSpacing.s),
          LookalikeCard(warning),
        ],
        if (p.payments.length > 1) ...[
          const SizedBox(height: AppSpacing.md),
          RecipientsCard.fromProposal(p.payments, inFull: asks),
        ],
        const SizedBox(height: AppSpacing.md),
        if (historySteps(input) case final steps when steps.isNotEmpty)
          ProposalTimeline(steps: steps),
        if (details.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.md,
            ),
            child: Column(
              children: [
                ...details.expand((w) => [const DetailDivider(), w]).skip(1),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class WaitPill extends StatelessWidget {
  const WaitPill(this.text, {super.key, this.icon = AppIcons.time});
  final String text;
  final String icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.s,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.xLarge),
          border: Border.all(color: colors.border.medium),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 16, color: colors.icon.brand),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(
                text,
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
    );
  }
}

class HiddenActivityCard extends ConsumerWidget {
  const HiddenActivityCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      switch (ref.watch(hiddenActivityProvider)) {
        null => const SizedBox.shrink(),
        final hidden => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: AlertCard(
            kMayHide,
            body: hidden,
            onTap: () => context.push('/status'),
          ),
        ),
      };
}

class PaymentRequestBody extends ConsumerStatefulWidget {
  const PaymentRequestBody({
    super.key,
    required this.input,
    required this.model,
  });

  final PaymentPageInput input;
  final RequestModel model;

  @override
  ConsumerState<PaymentRequestBody> createState() => _PaymentRequestBodyState();
}

class _PaymentRequestBodyState extends ConsumerState<PaymentRequestBody> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final input = widget.input;
    final model = widget.model;
    final p = input.proposal;
    final hide = ref.watch(privacyModeProvider);
    final payment = p.payments.isEmpty ? null : p.payments.first;
    final reviewing = ref.watch(proposalReviewProvider(p.id));
    final review = reviewing.value;
    final checked = review?.verified == true ? review : null;
    final amountZat = payment != null ? p.totalZat : checked?.changeZat;
    final who = input.who(p.author);
    final quiet = AppTypography.bodySmall.copyWith(
      color: colors.text.secondary,
    );
    Widget line(String text) =>
        Text(text, textAlign: TextAlign.center, style: quiet);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HiddenActivityCard(),
        const ReadingLine(),
        switch (model.kind) {
          RequestKind.fine when model.mayPayTwice != null => MustSee(
            what: model.mayPayTwice!,
            child: AlertCard(
              model.mayPayTwice!,
              onTap: switch (input.find(review?.mayPayTwice?.payment ?? '')) {
                final earlier? => () => openProposal(context, earlier.id),
                null => null,
              },
            ),
          ),
          RequestKind.fine || RequestKind.checking => const SizedBox.shrink(),
          RequestKind.dontApprove => AlertCard(
            model.pill!,
            body: model.line,
            urgent: true,
          ),
          RequestKind.cantCheck when model.opensStatus => AlertCard(
            model.pill!,
            body: model.line,
            onTap: () => context.push('/status'),
          ),
          RequestKind.over when model.opens != null => AlertCard(
            model.pill!,
            body: model.line,
            onTap: () => openProposal(context, model.opens!),
          ),
          RequestKind.cantCheck || RequestKind.over => InfoStrip(
            model.pill!,
            body: model.line,
            icon: AppIcons.warningCircle,
          ),
        },
        const SizedBox(height: AppSpacing.md),
        Center(child: SignerTile(keyHex: p.author, size: 56)),
        const SizedBox(height: AppSpacing.s),
        Text(
          asksLine(p, who),
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (amountZat != null)
          MustSee(
            what: amountZat,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: ZecAmount.fromZatoshi(amountZat).receipt.amountText,
                      style: AppTypography.hero.copyWith(
                        color: colors.text.accent,
                      ),
                    ),
                    TextSpan(
                      text: ' $kZcashDefaultCurrencyTicker',
                      style: AppTypography.heroTicker.copyWith(
                        color: colors.text.value,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.s),
        if (payment == null)
          Text(
            kBackToVault,
            textAlign: TextAlign.center,
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          )
        else
          PayeeChip(
            address: payment.address,
            recipients: p.payments.length,
            isPublic:
                checked?.isPublic ??
                (p.payments.length > 1
                    ? null
                    : payments_api
                          .checkAddress(
                            networkName: kZafeNetwork,
                            address: payment.address,
                          )
                          .isPublic),
            full: true,
            firstPayment: model.firstLine,
            paidBefore: model.paidBefore,
            onTap: () => showMobileAddressVerifySheet(
              context,
              title: 'Full address',
              address: payment.address,
            ),
          ),
        if (checked?.isPublic == true) ...[
          const SizedBox(height: AppSpacing.xs),
          MustSee(
            what: 'public',
            clearance: 12,
            child: line(publicLine(p.payments.length)),
          ),
        ],
        for (final warning in model.lookalikes) ...[
          const SizedBox(height: AppSpacing.s),
          LookalikeCard(warning),
        ],
        if (payment != null &&
            p.payments.length == 1 &&
            payment.memo.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          PaymentMessage(payment.memo),
        ],
        if (p.payments.length > 1) ...[
          const SizedBox(height: AppSpacing.md),
          RecipientsCard.fromProposal(
            p.payments,
            inFull: true,
            newPayees: model.newPayees,
            lookalikes: {for (final w in model.lookalikes) w.position},
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        if (model.waitPill case final pill?) ...[
          WaitPill(pill),
          if (model.waitLine case final text?) ...[
            const SizedBox(height: AppSpacing.xs),
            line(text),
          ],
          const SizedBox(height: AppSpacing.md),
        ],
        switch (model.kind) {
          RequestKind.checking => _Checking(
            id: p.id,
            error: reviewing.hasError ? reviewing.error : null,
          ),
          RequestKind.fine => const _Checked(),
          _ => const SizedBox.shrink(),
        },
        const SizedBox(height: AppSpacing.xs),
        AppTappable(
          semanticsLabel: _details ? 'Hide details' : 'Show details',
          onTap: () => setState(() => _details = !_details),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Details',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
                const SizedBox(width: AppSpacing.xxs),
                AnimatedRotation(
                  turns: _details ? 0.75 : 0.25,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: AppIcon(
                    AppIcons.chevronForward,
                    size: 16,
                    color: colors.icon.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !_details
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.s),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ProposalTimeline(steps: historySteps(input)),
                      if (serverSaidFact(input) case (
                        final label,
                        final said,
                      )) ...[
                        const SizedBox(height: AppSpacing.md),
                        DetailRow(label: label, value: said),
                      ],
                      if (checked != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        MobileSurfaceCard(
                          cornerRadius: AppRadii.large,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.md,
                          ),
                          child: Column(
                            children: [
                              ...requestFacts(checked, hide: hide)
                                  .map<Widget>(
                                    (fact) => DetailRow(
                                      label: fact.$1,
                                      value: fact.$2,
                                    ),
                                  )
                                  .expand((w) => [const DetailDivider(), w])
                                  .skip(1),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _Checked extends StatelessWidget {
  const _Checked();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: AppTappable(
        semanticsLabel: checkedHere,
        onTap: () => showDeviceCheckSheet(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                AppIcons.checkCircle,
                size: 18,
                color: colors.icon.brand,
                patina: colors.icon.brand,
              ),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  checkedHere,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Checking extends ConsumerWidget {
  const _Checking({required this.id, this.error});
  final String id;
  final Object? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    if (error != null) {
      return AppTappable(
        onTap: () => ref.invalidate(proposalReviewProvider(id)),
        child: Text(
          zafeErrorMessage(
            error!,
            fallback: 'Couldn\'t check. $tapWord to retry.',
          ),
          textAlign: TextAlign.center,
          style: AppTypography.bodySmall.copyWith(color: colors.text.warning),
        ),
      );
    }
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppLoadingIcon(size: 16, color: colors.icon.muted),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              checkingHere,
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.secondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final policyNowProvider = Provider.autoDispose(
  (ref) => ref.watch(policyProvider).value?.now,
);

class PaymentPageView extends StatelessWidget {
  const PaymentPageView({
    super.key,
    required this.proposal,
    required this.members,
    required this.me,
    this.names,
    this.clock,
    this.all = const [],
    this.send,
  });

  final rust.ProposalInfo proposal;
  final List<String> members;
  final String? me;
  final SignerNames? names;
  final ChainClock? clock;
  final List<rust.ProposalInfo> all;
  final SendState? send;

  @override
  Widget build(BuildContext context) {
    final input = PaymentPageInput(
      proposal: proposal,
      me: me,
      members: members,
      names: names ?? SignerNames.none,
      clock: clock,
      all: all,
    );
    return PaymentPageBody(input: input, model: paymentPage(input), send: send);
  }
}

class PaymentRequestView extends ConsumerWidget {
  const PaymentRequestView({
    super.key,
    required this.proposal,
    required this.members,
    required this.me,
    required this.names,
    this.clock,
    this.all = const [],
  });

  final rust.ProposalInfo proposal;
  final List<String> members;
  final String? me;
  final SignerNames names;
  final ChainClock? clock;
  final List<rust.ProposalInfo> all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final input = PaymentPageInput(
      proposal: proposal,
      me: me,
      members: members,
      names: names,
      clock: clock,
      all: all,
    );
    return PaymentRequestBody(
      input: input,
      model: requestModel(
        input,
        review: ref.watch(proposalReviewProvider(proposal.id)).value,
        policy: ref.watch(policyNowProvider),
      ),
    );
  }
}
