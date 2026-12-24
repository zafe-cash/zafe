part of '../features/onboarding/create_vault_screen.dart';

extension _DeskCreate on _CreateVaultScreenState {
  Widget _desk() {
    final d = context.desk;
    final relayUrl = _relayUrl ?? ref.watch(endpointsProvider).relayUrl;
    final valid =
        _name.text.trim().isNotEmpty &&
        _threshold >= 2 &&
        _threshold <= _members;
    return DeskSplit(
      art: 'create_stones',
      artAlignment: const Alignment(-0.3, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DeskHeading(
            title: 'A new vault',
            sub: 'You invite the others next. Nobody can spend alone.',
          ),
          DeskNote(kOldVaultCreateNote, color: d.goldText),
          const DeskLabel('Vault name'),
          DeskInput(
            controller: _name,
            focusNode: _nameFocus,
            autofocus: true,
            hint: 'e.g. Grants committee',
            onChanged: (_) => _deskRefresh(),
          ),
          const DeskLabel('Your name'),
          DeskInput(
            controller: _myName,
            focusNode: _myNameFocus,
            hint: 'Shown to the other members',
            inputFormatters: [
              MemberNames.ownName,
              LengthLimitingTextInputFormatter(MemberNames.maxLength),
            ],
          ),
          const SizedBox(height: 6),
          DeskStepperRow(
            label: 'Members',
            value: _members,
            min: 2,
            max: 15,
            onChanged: (v) => _deskSet(() {
              _members = v;
              if (_threshold > v) _threshold = v;
            }),
          ),
          DeskStepperRow(
            label: 'Signatures needed',
            value: _threshold,
            min: 2,
            max: _members,
            onChanged: (v) => _deskSet(() => _threshold = v),
          ),
          if (_threshold == _members)
            DeskNote(
              'Payments need every member to sign. If any member loses their key, '
              'the funds can\'t be recovered.',
              color: d.goldText,
            ),
          if (_more) ...[
            const DeskLabel('Approval window'),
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
          const SizedBox(height: 22),
          Row(
            children: [
              DeskActionButton(
                alignStart: true,
                label: 'Create vault',
                large: true,
                enabled: valid,
                errorFallback: 'Couldn\'t create the vault. Try again.',
                onPressed: () async {
                  await deskSeatGate(context);
                  await _create();
                },
              ),
              const SizedBox(width: 10),
              if (!_more)
                DeskLink(
                  'More options',
                  onTap: () => _deskSet(() => _more = true),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
