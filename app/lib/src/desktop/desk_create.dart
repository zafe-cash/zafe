part of '../features/onboarding/create_vault_screen.dart';

extension _DeskCreate on _CreateVaultScreenState {
  Widget _desk() {
    final d = context.desk;
    final relayUrl = _relayUrl ?? ref.watch(endpointsProvider).relayUrl;
    final valid =
        _name.text.trim().isNotEmpty &&
        _threshold >= 2 &&
        _threshold <= _members &&
        (!_policyOn || _policy != null);
    return DeskSplit(
      art: 'create_stones',
      artAlignment: const Alignment(-0.3, 0),
      foot: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DeskActionButton(
            alignStart: true,
            label: 'Create vault',
            large: true,
            enabled: valid,
            errorFallback: 'Couldn\'t create the vault. Try again.',
            onPressed: _create,
          ),
          if (!_more)
            DeskLink(
              'More options',
              onTap: () => _deskOpen(_windowKey, () => _more = true),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DeskHeading(
            title: 'A new vault',
            sub: 'You invite the others next. Nobody can spend alone.',
          ),
          const DeskLabel('Vault name'),
          DeskInput(
            controller: _name,
            focusNode: _nameFocus,
            autofocus: true,
            hint: 'e.g. Grants committee',
            onChanged: (_) => _deskRefresh(),
            onSubmitted: (_) => _myNameFocus.requestFocus(),
          ),
          const DeskLabel('Your name'),
          DeskInput(
            controller: _myName,
            focusNode: _myNameFocus,
            hint: kOthersSeeIt,
            inputFormatters: [
              MemberNames.ownName,
              LengthLimitingTextInputFormatter(MemberNames.maxLength),
            ],
          ),
          const SizedBox(height: 6),
          DeskStepperRow(
            label: 'Signers',
            value: _members,
            min: _sizes.fewestMembers,
            max: _sizes.mostMembers,
            onChanged: (v) => _deskSet(() {
              _members = v;
              if (_threshold > v) _threshold = v;
            }),
          ),
          DeskStepperRow(
            label: 'Approvals needed',
            value: _threshold,
            min: 2,
            max: _members,
            onChanged: (v) => _deskSet(() => _threshold = v),
          ),
          DeskNote(
            [
              whatLosingKeysMeans(threshold: _threshold, signers: _members),
              if (_threshold == _members) loseOneLoseAll(_members),
            ].join(' '),
            color: _threshold == _members ? d.goldText : null,
          ),
          const DeskNote(kPublicVaultNote),
          ..._deskLimit(d),
          if (_more) ...[
            DeskLabel('Approval window', key: _windowKey),
            DeskSegmented<int>(
              value: _expiryDays,
              options: [
                for (final days in _CreateVaultScreenState._expiryChoices)
                  (days, '$days day${days == 1 ? '' : 's'}'),
              ],
              onChanged: (v) => _deskSet(() => _expiryDays = v),
            ),
            DeskNote(
              'Unsent payments expire after $_expiryDays '
              'day${_expiryDays == 1 ? '' : 's'}. This can\'t be changed later.',
            ),
            const DeskLabel('Server'),
            DeskHover(
              semanticsLabel: 'Server',
              onTap: _busy ? null : () => _pickRelay(relayUrl),
              builder: (context, hover) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: hover ? d.window : d.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: d.line),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        relayHost(relayUrl),
                        style: DesktopType.body.copyWith(color: d.ink),
                      ),
                    ),
                    Text(
                      'Change',
                      style: DesktopType.bodyMedium.copyWith(
                        color: d.brandText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _deskOpen(GlobalKey opened, VoidCallback open) {
    _deskSet(open);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final shown = opened.currentContext;
      if (shown == null) return;
      unawaited(
        Scrollable.ensureVisible(
          shown,
          alignment: 0.3,
          duration: MediaQuery.disableAnimationsOf(shown)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  List<Widget> _deskLimit(AppDesktopColors d) => [
    Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              kLimitTitle,
              style: DesktopType.body.copyWith(color: d.ink),
            ),
          ),
          DeskSwitch(
            value: _policyOn,
            label: kLimitTitle,
            onChanged: (on) => _deskOpen(_limitKey, () => _policyOn = on),
          ),
        ],
      ),
    ),
    if (_policyOn) ...[
      DeskLabel('Limit', key: _limitKey),
      DeskInput(
        controller: _limit,
        focusNode: _limitFocus,
        hint: '50',
        inputFormatters: [
          DecimalAmountInputFormatter(maxFractionDigits: 8, maxLength: 17),
        ],
        onChanged: (_) => _deskRefresh(),
        trailing: [
          Text(
            kZcashDefaultCurrencyTicker,
            style: DesktopType.bodyMedium.copyWith(color: d.muted),
          ),
        ],
      ),
      const DeskLabel(kLimitEvery),
      DeskSegmented<int>(
        value: _period,
        options: [for (final days in kPolicyPeriods) (days, daysText(days))],
        onChanged: (v) => _deskSet(() => _period = v),
      ),
      const DeskLabel(kLimitDelay),
      DeskSegmented<int>(
        value: _delay,
        options: [for (final days in kPolicyDelays) (days, daysText(days + 1))],
        onChanged: (v) => _deskSet(() => _delay = v),
      ),
      if (_policy case final policy?)
        DeskPolicyRule(
          policy: policy,
          threshold: _threshold,
          members: _members,
        ),
    ],
  ];
}
