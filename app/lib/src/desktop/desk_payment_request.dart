part of '../features/send/payment_request_screen.dart';

extension _DeskPaymentRequestView on PaymentRequestView {
  Widget _deskProblem() => DeskDocumentPage(
    crumb: 'Payment request',
    onBack: onDecline,
    bar: DeskBarRow(
      actions: [
        DeskButton(
          label: 'Close',
          kind: DeskButtonKind.secondary,
          onPressed: onDecline,
        ),
      ],
    ),
    child: DeskNext(
      expired || from != null
          ? 'This draft can\'t be paid'
          : 'This link can\'t be paid',
      body: expired
          ? kDraftExpiredMessage
          : from != null
          ? _draftProblem
          : _linkProblem,
      icon: DeskIcons.warn,
      tone: DeskTone.warn,
      lifted: true,
    ),
  );

  Widget _desk(
    BuildContext context,
    PayFromVault? selected,
    _Funds Function(PayFromVault) funds, {
    required bool canPay,
  }) {
    final d = context.desk;
    return DeskDocumentPage(
      crumb: 'Payment request',
      onBack: onDecline,
      bar: DeskBarRow(
        actions: [
          DeskButton(
            label: from != null ? 'Discard' : 'Don\'t pay',
            kind: DeskButtonKind.ghost,
            onPressed: busy ? null : onDecline,
          ),
          DeskButton(
            label: 'Continue',
            large: true,
            onPressed: confirmed && canPay && !busy ? onContinue : null,
          ),
        ],
      ),
      child: DeskDocument(
        addresses: [for (final p in payments) p.address],
        children: [
          if (from == null)
            const DeskBlock(
              child: DeskNext(
                _kCheckSender,
                body: _kCheckSenderBody,
                icon: DeskIcons.warn,
                tone: DeskTone.warn,
              ),
            ),
          DeskBlock(
            top: from == null ? 22 : 0,
            child: DeskTitle(
              child: Text(
                _heading,
                style: DesktopType.bodyStrong.copyWith(color: d.inkSecondary),
              ),
            ),
          ),
          for (final (i, p) in payments.indexed) ...[
            if (i > 0) const DeskBlock(child: DeskRule(bottom: 12)),
            ..._deskPayment(d, p),
          ],
          const DeskBlock(child: DeskRule(bottom: 12)),
          if (selected != null)
            DeskBlock(
              child: Row(
                children: [
                  Expanded(
                    child: _DeskVaultChoice(
                      vault: selected,
                      funds: funds(selected),
                      hideBalance: hideBalances,
                      label: 'Pay from',
                    ),
                  ),
                  if (vaults.length > 1 && !busy)
                    DeskLink('Change', onTap: () => _pickVault(context, funds)),
                ],
              ),
            ),
          if (selected != null && !canPay)
            DeskBlock(
              top: 10,
              child: Text(
                _tooLittle(selected),
                style: DesktopType.body.copyWith(color: d.goldText),
              ),
            ),
          DeskBlock(
            top: 18,
            child: _DeskConfirm(
              isChecked: confirmed,
              label: _confirmLabel,
              onTap: busy ? null : onConfirm,
            ),
          ),
        ],
      ),
    );
  }

  Iterable<Widget> _deskPayment(
    AppDesktopColors d,
    rust.ScannedPayment p,
  ) sync* {
    yield DeskBlock(
      top: 8,
      child: Align(
        alignment: Alignment.centerLeft,
        child: p.amountZat > BigInt.zero
            ? FittedBox(
                fit: BoxFit.scaleDown,
                child: Zec(
                  amount: ZecAmount.fromZatoshi(p.amountZat).receipt.amountText,
                  style: DesktopType.reviewAmount,
                  tickerStyle: DesktopType.reviewTicker,
                ),
              )
            : Text(
                'Amount not set: you\'ll enter it next',
                style: DesktopType.section.copyWith(color: d.ink),
              ),
      ),
    );
    yield DeskBlock(
      top: 6,
      child: DeskFact(
        'To',
        '',
        child: GroupedAddress(address: p.address, align: TextAlign.end),
      ),
    );
    for (final (label, value) in [
      ('Name in the link (not verified)', p.label),
      ('Message in the link (not verified)', p.message),
      ('Memo sent with the payment', p.memo),
    ]) {
      if (value.isNotEmpty) {
        yield DeskBlock(child: DeskFact(label, '"$value"'));
      }
    }
  }
}

class _DeskVaultChoice extends StatelessWidget {
  const _DeskVaultChoice({
    required this.vault,
    required this.funds,
    required this.hideBalance,
    this.isSelected = false,
    this.label,
    this.onTap,
  });

  final PayFromVault vault;
  final _Funds funds;
  final bool hideBalance;
  final bool isSelected;
  final String? label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final isShort = funds.check == FundsCheck.short;
    final row = Row(
      children: [
        VaultEmblem(vaultId: vault.id),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (label case final label?)
                Text(label, style: DesktopType.body.copyWith(color: d.muted)),
              Text(
                vault.name,
                style: DesktopType.bodyStrong.copyWith(color: d.ink),
              ),
              Text(
                _vaultDetail(vault, hide: hideBalance),
                style: DesktopType.body.copyWith(color: d.muted),
              ),
              if (isShort)
                Text(
                  _shortText(funds, hide: hideBalance),
                  style: DesktopType.body.copyWith(color: d.goldText),
                ),
            ],
          ),
        ),
        if (isSelected) ...[
          const SizedBox(width: 12),
          DeskIcon(DeskIcons.check, size: 16, color: d.brandText),
        ],
      ],
    );
    if (onTap == null) return row;
    return Semantics(
      selected: isSelected,
      child: DeskHover(
        semanticsLabel: vault.name,
        onTap: onTap,
        builder: (context, hover) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: hover ? d.window : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: row,
        ),
      ),
    );
  }
}

class _DeskConfirm extends StatelessWidget {
  const _DeskConfirm({
    required this.isChecked,
    required this.label,
    required this.onTap,
  });

  final bool isChecked;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return MergeSemantics(
      child: Semantics(
        checked: isChecked,
        child: DeskHover(
          onTap: onTap,
          builder: (context, hover) => Row(
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: isChecked ? d.ink : (hover ? d.window : d.surface),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: isChecked ? d.ink : d.muted),
                ),
                alignment: Alignment.center,
                child: isChecked
                    ? DeskIcon(DeskIcons.check, size: 13, color: d.surface)
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: DesktopType.body.copyWith(color: d.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
