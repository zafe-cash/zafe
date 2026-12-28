import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/home/reading_line.dart';
import '../core/formatting/quoted_message.dart';
import '../core/config/network_config.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/zec_amount.dart';
import '../core/layout/detail_pane.dart';
import '../core/layout/mobile/seen_gate.dart';
import '../core/privacy/amount_display.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/app_icon.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import '../features/home/server_trust.dart';
import '../features/payments/cancel_words.dart';
import '../features/payments/payee_words.dart';
import '../features/payments/payment_widgets.dart' show LookalikeEnds;
import '../features/payments/payment_page.dart';
import '../features/payments/payment_page_model.dart';
import '../features/proposals/past_words.dart';
import '../features/proposals/proposal_parts.dart';
import '../features/proposals/proposal_status.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/tx_chain_facts_provider.dart';
import '../rust/api/payments.dart' as payments_api;
import '../rust/api/vault_ops.dart' as rust;
import 'desk_dial.dart';
import 'desk_document.dart';
import 'desk_scene.dart' show deskIsShort;
import 'desktop_dialog.dart';
import 'desktop_kit.dart';

const kSendingNow = 'Sending...';
const kKeepOpen = 'Keep Zafe open.';

class DeskPaymentRequest extends ConsumerWidget {
  const DeskPaymentRequest({
    super.key,
    required this.input,
    required this.model,
    this.failed,
  });

  final PaymentPageInput input;
  final RequestModel model;
  final CancelFailure? failed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = input.proposal;
    final reviewing = ref.watch(proposalReviewProvider(p.id));
    final review = reviewing.value;
    final checked = review?.verified == true ? review : null;
    final hide = ref.watch(privacyModeProvider);
    final doubted = model.kind == RequestKind.dontApprove;
    final amountZat = p.payments.isEmpty ? checked?.changeZat : p.totalZat;
    final by = approveByLine(input);
    void status() => unawaited(context.push('/status'));
    return DeskDocument(
      addresses: [for (final pay in p.payments) pay.address],
      children: [
        const DeskBlock(child: DeskHiddenActivity()),
        const ReadingLine(),
        _Who(proposal: p, title: asksLine(p, input.who(p.author))),
        if (failed case final why?)
          if (cancelAlert(input, why) case final alert)
            DeskAlertStrip(alert.title, body: alert.body, isUrgent: false),
        if (doubted) DeskAlertStrip(model.pill!, body: model.line),
        if (model.mayPayTwice case final line?)
          MustSee(what: line, child: DeskAlertStrip(line, isUrgent: false)),
        if (amountZat != null)
          _Amount(zat: amountZat, isMuted: doubted, isHidden: false),
        if (p.payments.isEmpty)
          const _BackToVault()
        else
          _Payees(
            input: input,
            payees: PayeeLines.of(input),
            isPublic: checked?.isPublic,
            isMuted: doubted,
          ),
        if (model.kind == RequestKind.cantCheck ||
            model.kind == RequestKind.over)
          _Strip(
            DeskNext(
              model.pill!,
              body: model.line,
              icon: DeskIcons.warn,
              tone: DeskTone.warn,
              onTap: switch (model.opens) {
                final id? => () => openProposal(context, id),
                null => model.opensStatus ? status : null,
              },
            ),
          ),
        if (!doubted)
          if (onlyOneLine(input) case final line?)
            _Strip(DeskNext(line, icon: DeskIcons.warn, tone: DeskTone.warn)),
        if (model.waitPill case final pill? when !doubted)
          _Strip(
            DeskNext(
              pill,
              body: [?model.waitLine, ?by].join(' '),
              share: waitShare(input) ?? 0,
            ),
          )
        else if (by != null && model.kind != RequestKind.over && !doubted)
          DeskBlock(
            top: 14,
            child: Text(
              by,
              style: DesktopType.body.copyWith(
                color: context.desk.inkSecondary,
              ),
            ),
          ),
        if (_messageOf(p) case final memo?) _Message(memo),
        if (model.kind == RequestKind.checking || checked != null)
          DeskBlock(
            top: 12,
            child: _Check(
              id: p.id,
              isChecked: checked != null,
              error: reviewing.hasError ? reviewing.error : null,
            ),
          ),
        const DeskBlock(child: DeskRule()),
        DeskBlock(child: DeskHistory(steps: historySteps(input))),
        if (serverSaidFact(input) case (final label, final said))
          DeskBlock(child: DeskFact(label, said)),
        if (checked != null) ...[
          const DeskBlock(child: DeskRule()),
          for (final (label, value) in requestFacts(checked, hide: hide))
            DeskBlock(child: DeskFact(label, value)),
        ],
      ],
    );
  }
}

class DeskPaymentPage extends ConsumerWidget {
  const DeskPaymentPage({
    super.key,
    required this.input,
    required this.model,
    this.past,
    this.send,
    this.onAlert,
    this.aside,
    this.isWatching = false,
  });

  final PaymentPageInput input;
  final PaymentPageModel model;
  final rust.PastPayment? past;
  final SendState? send;
  final VoidCallback? onAlert;
  final String? aside;
  final bool isWatching;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final p = input.proposal;
    final hide =
        ref.watch(privacyModeProvider) &&
        !model.buttons.any((b) => b.act == PageAct.sendNow);
    final isLive =
        paymentReviewed(p) &&
        !p.isAtTheOldAddress &&
        !pastExpiry(p, input.clock);
    final review = isLive && !isWatching
        ? ref.watch(proposalReviewProvider(p.id)).value
        : null;
    final checked = review?.verified == true ? review : null;
    final txid = p.txid ?? send?.txid;
    final chain = txid != null && proposalSent(p)
        ? ref.watch(txChainFactsProvider(txid)).value
        : null;
    final alert = switch (model.alert) {
      null => null,
      final a => DeskAlertStrip(
        a.title,
        body: a.body.isEmpty ? null : a.body,
        isUrgent: a.isUrgent,
        onTap: a.opens == null ? null : onAlert,
      ),
    };
    final sending = send;
    final kept = past == null ? null : stayedTitle(past!.kind);
    final facts = paymentFacts(
      input,
      checked: checked,
      past: past,
      mined: chain != null && chain.minedHeight > 0 ? chain : null,
      hide: hide,
    );
    final steps = historySteps(input);
    final work = model.approvalsWorkUntil;
    return DeskDocument(
      addresses: [for (final pay in p.payments) pay.address],
      children: [
        if (!isWatching && model.buttons.any((b) => b.approves))
          const DeskBlock(child: DeskHiddenActivity()),
        const ReadingLine(),
        _Who(
          proposal: p,
          title: sending?.running ?? false ? kSendingNow : model.title,
        ),
        if (sending?.error case final why? when !sending!.running)
          DeskAlertStrip(sending.problem, body: why),
        if (alert != null && model.alert!.isFirst) alert,
        if (p.payments.isNotEmpty) ...[
          _Amount(
            zat: p.totalZat,
            isMuted: model.struck,
            isStruck: model.struck,
            isHidden: hide,
          ),
          _Payees(
            input: input,
            payees: isLive
                ? PayeeLines.whileOpen(input)
                : const PayeeLines(isNew: {}),
            isPublic: checked?.isPublic,
            isMuted: model.struck,
          ),
        ] else if (past == null)
          const _BackToVault(),
        if (sending == null || sending.running)
          _Strip(
            DeskNext(
              sending == null ? model.nextTitle : kKeepOpen,
              body: sending != null
                  ? null
                  : [
                      ?model.nextBody,
                      if (kept != null) stayedBody(past!.kind),
                      if (aside != null) '$aside.',
                    ].join(' '),
              share: sending == null ? model.ring : null,
              icon: sending == null
                  ? deskIconFor(model.icon)
                  : deskIconFor(AppIcons.plane),
            ),
          ),
        if (alert != null && !model.alert!.isFirst) alert,
        if (_messageOf(p) case final memo?) _Message(memo),
        if (steps.isNotEmpty) ...[
          const DeskBlock(child: DeskRule()),
          DeskBlock(child: DeskHistory(steps: steps)),
        ],
        if (facts.isNotEmpty || txid != null || work != null) ...[
          const DeskBlock(child: DeskRule()),
          for (final (label, value) in facts)
            DeskBlock(child: DeskFact(label, value)),
          if (work != null)
            DeskBlock(
              top: 10,
              child: Text(
                stillSendsLine(p, work),
                style: DesktopType.body.copyWith(color: d.muted),
              ),
            ),
          if (txid != null)
            DeskBlock(
              child: DeskFact('Tx ID', txid, child: DeskTxId(txid: txid)),
            ),
        ],
      ],
    );
  }
}

String? _messageOf(rust.ProposalInfo p) =>
    p.payments.length == 1 && p.payments.first.memo.isNotEmpty
    ? p.payments.first.memo
    : null;

class _Strip extends StatelessWidget {
  const _Strip(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      DeskBlock(top: deskIsShort(context) ? 12 : 16, child: child);
}

class DeskHiddenActivity extends ConsumerWidget {
  const DeskHiddenActivity({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      switch (ref.watch(hiddenActivityProvider)) {
        null => const SizedBox.shrink(),
        final hidden => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: DeskNext(
            kMayHide,
            body: hidden,
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
            onTap: () => unawaited(context.push('/status')),
          ),
        ),
      };
}

class DeskAlertStrip extends StatelessWidget {
  const DeskAlertStrip(
    this.title, {
    super.key,
    this.body,
    this.isUrgent = true,
    this.onTap,
  });

  final String title;
  final String? body;
  final bool isUrgent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Strip(
    DeskNext(
      title,
      body: body,
      icon: DeskIcons.warn,
      tone: isUrgent ? DeskTone.danger : DeskTone.warn,
      onTap: onTap,
    ),
  );
}

class _Who extends StatelessWidget {
  const _Who({required this.proposal, required this.title});

  final rust.ProposalInfo proposal;
  final String title;

  @override
  Widget build(BuildContext context) => DeskBlock(
    child: Row(
      children: [
        if (proposal.author.isNotEmpty) ...[
          SignerTile(keyHex: proposal.author, size: 28),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: DeskTitle(
            child: Text(
              title,
              style: DesktopType.section.copyWith(color: context.desk.ink),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Amount extends StatelessWidget {
  const _Amount({
    required this.zat,
    required this.isHidden,
    this.isMuted = false,
    this.isStruck = false,
  });

  final BigInt zat;
  final bool isHidden;
  final bool isMuted;
  final bool isStruck;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final text = isHidden
        ? fixedPrivacyMask()
        : ZecAmount.fromZatoshi(zat).receipt.amountText;
    return DeskBlock(
      top: deskIsShort(context) ? 8 : 12,
      child: Align(
        alignment: Alignment.centerLeft,
        child: MustSee(
          what: text,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Zec(
              amount: text,
              style: DesktopType.reviewAmount.copyWith(
                decoration: isStruck ? TextDecoration.lineThrough : null,
                decorationColor: d.muted,
              ),
              tickerStyle: DesktopType.reviewTicker,
              color: isMuted ? d.muted : null,
              tickerColor: isMuted ? d.muted : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _BackToVault extends StatelessWidget {
  const _BackToVault();

  @override
  Widget build(BuildContext context) => DeskBlock(
    top: 10,
    child: Text(
      kBackToVault,
      style: DesktopType.bodyMedium.copyWith(color: context.desk.inkSecondary),
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DeskBlock(
    top: 14,
    child: MustSee(
      what: text,
      child: Text(
        '"$text"',
        style: DesktopType.quote.copyWith(color: context.desk.ink),
      ),
    ),
  );
}

class _Payees extends ConsumerWidget {
  const _Payees({
    required this.input,
    required this.payees,
    required this.isPublic,
    required this.isMuted,
  });

  final PaymentPageInput input;
  final PayeeLines payees;
  final bool? isPublic;
  final bool isMuted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final payments = input.proposal.payments;
    final many = payments.length > 1;
    final hide =
        ref.watch(privacyModeProvider) && !paymentReviewed(input.proposal);
    final public =
        isPublic ??
        (!many &&
            payments_api
                .checkAddress(
                  networkName: kZafeNetwork,
                  address: payments.first.address,
                )
                .isPublic);
    final warning = DesktopType.bodyMedium.copyWith(color: d.goldText);
    return DeskBlock(
      top: deskIsShort(context) ? 8 : 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (many)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${payments.length} recipients',
                style: DesktopType.bodyStrong.copyWith(color: d.ink),
              ),
            ),
          if (many && payees.firstLine != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(payees.firstLine!, style: warning),
            ),
          if (many && public)
            Text(
              publicLine(payments.length),
              style: DesktopType.body.copyWith(color: d.inkSecondary),
            ),
          for (final (i, x) in payments.indexed)
            Padding(
              padding: EdgeInsets.only(top: many ? 8 : 0),
              child: _Well(
                label: many ? 'Recipient ${i + 1}' : 'To',
                amount: many
                    ? amountWithTicker(
                        ZecAmount.fromZatoshi(x.amountZat).receipt.amountText,
                        hide: hide,
                      )
                    : null,
                address: x.address,
                isMuted: isMuted,
                notes: [
                  if (quotedMessage(x.memo) case final said? when many)
                    Text(said, style: DesktopType.body.copyWith(color: d.ink)),
                  if (many)
                    DeskPayeeLine.among(
                      payees,
                      address: x.address,
                      position: i,
                    ),
                  if (!many && !isMuted) DeskPayeeLine(payees),
                  if (!many && public)
                    Text(
                      publicLine(1),
                      style: DesktopType.body.copyWith(color: d.inkSecondary),
                    ),
                ],
              ),
            ),
          DeskLookalikes(payees.lookalikes),
        ],
      ),
    );
  }
}

class _Well extends StatelessWidget {
  const _Well({
    required this.label,
    required this.address,
    required this.isMuted,
    this.amount,
    this.notes = const [],
  });

  final String label;
  final String? amount;
  final String address;
  final bool isMuted;
  final List<Widget> notes;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return MustSee(
      what: (label, amount, address, notes.length),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        decoration: BoxDecoration(
          color: d.window,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: label,
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                        if (amount != null)
                          TextSpan(
                            text: '  $amount',
                            style: DesktopType.bodyStrong.copyWith(
                              color: isMuted ? d.muted : d.ink,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                CopyLink(text: address),
              ],
            ),
            const SizedBox(height: 4),
            Opacity(
              opacity: isMuted ? 0.55 : 1,
              child: GroupedAddress(address: address),
            ),
            for (final note in notes)
              Padding(padding: const EdgeInsets.only(top: 6), child: note),
          ],
        ),
      ),
    );
  }
}

class _Check extends ConsumerWidget {
  const _Check({required this.id, required this.isChecked, this.error});

  final String id;
  final bool isChecked;
  final Object? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final failed = error;
    final (icon, text, tap) = failed != null
        ? (
            DeskIcon(DeskIcons.warn, size: 16, color: d.destructiveText),
            zafeErrorMessage(
              failed,
              fallback: 'Couldn\'t check. Click to retry.',
            ),
            () => ref.invalidate(proposalReviewProvider(id)),
          )
        : isChecked
        ? (
            DeskIcon(DeskIcons.check, size: 16, stroke: 2, color: d.okText),
            checkedHere,
            () => unawaited(showDeskChecks(context)),
          )
        : (
            SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: d.brandText,
              ),
            ),
            checkingHere,
            null,
          );
    return Align(
      alignment: Alignment.centerLeft,
      child: DeskHover(
        semanticsLabel: text,
        onTap: tap,
        radius: 8,
        builder: (context, hover) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  text,
                  style: DesktopType.bodyMedium.copyWith(
                    color: failed != null ? d.destructiveText : d.inkSecondary,
                    decoration: hover ? TextDecoration.underline : null,
                    decorationColor: d.muted,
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

Future<void> showDeskChecks(BuildContext context) => showDeskDialog<void>(
  context,
  builder: (dialog) {
    final d = dialog.desk;
    return DeskDialog(
      title: checkedHere,
      body: checkedItself,
      onEscape: () => Navigator.of(dialog).pop(),
      actions: [
        DeskButton(
          label: 'Close',
          kind: DeskButtonKind.secondary,
          onPressed: () => Navigator.of(dialog).pop(),
        ),
      ],
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (title, body) in kChecks)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$title ',
                      style: DesktopType.bodyStrong.copyWith(color: d.ink),
                    ),
                    TextSpan(
                      text: body,
                      style: DesktopType.body.copyWith(color: d.inkSecondary),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  },
);

class DeskTxId extends StatelessWidget {
  const DeskTxId({super.key, required this.txid});

  final String txid;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Flexible(
        child: Text(
          txid,
          textAlign: TextAlign.end,
          style: DesktopType.monoShort.copyWith(
            color: context.desk.inkSecondary,
          ),
        ),
      ),
      const SizedBox(width: 12),
      CopyLink(text: txid),
    ],
  );
}

class DeskLookalikes extends StatelessWidget {
  const DeskLookalikes(this.warnings, {super.key});

  final List<LookalikeWarning> warnings;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final warning in warnings)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: DeskNext(
            warning.title,
            body: warning.body,
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
            below: LookalikeEnds(warning),
          ),
        ),
    ],
  );
}

class DeskPayeeLine extends StatelessWidget {
  const DeskPayeeLine(this.payees, {super.key}) : address = null, position = 0;

  const DeskPayeeLine.among(
    this.payees, {
    super.key,
    required String this.address,
    required this.position,
  });

  final int position;

  final PayeeLines payees;
  final String? address;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    if (address case final one?) {
      final isLike = payees.looksLikeAnother(position);
      return isLike || payees.isNew.contains(one)
          ? Text(
              isLike ? kLooksLikeAnother : kFirstPayment,
              style: DesktopType.bodyStrong.copyWith(color: d.goldText),
            )
          : const SizedBox.shrink();
    }
    if (payees.firstLine case final line?) {
      return Text(
        line,
        style: DesktopType.bodyStrong.copyWith(color: d.goldText),
      );
    }
    if (payees.paidBefore case final line?) {
      return Text(line, style: DesktopType.body.copyWith(color: d.muted));
    }
    return const SizedBox.shrink();
  }
}
