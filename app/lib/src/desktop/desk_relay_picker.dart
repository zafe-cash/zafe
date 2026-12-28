part of '../features/settings/relay_picker.dart';

extension _DeskRelayPicker on _RelayPickerScreenState {
  Widget _desk() {
    final d = context.desk;
    final isOther = relayPresetFor(_url) == null;
    final info = _result.info;
    final failed = _result.error != null && !_isCurrent;
    String status(String fallback) => _isCurrent
        ? 'Current'
        : _result.checking
        ? 'Checking...'
        : _result.tooOld
        ? 'Needs an update'
        : _result.error != null
        ? 'Unavailable'
        : fallback;
    final color = failed ? d.destructiveText : null;
    final canRetry = _result.error != null && !_otherPending && !_isCurrent;
    final confirm = _otherPending
        ? _useOther
        : _ready
        ? _confirm
        : null;
    final hasAddress = !isOther || _url.isNotEmpty;
    return DeskColumnPage(
      title: widget.title,
      children: [
        DeskGroup(
          rows: [
            for (final preset in kRelayPresets)
              DeskChoiceRow(
                label: relayHost(preset.url),
                isSelected: preset.url == _url,
                value: preset.url == _url
                    ? status(preset.operator)
                    : preset.operator,
                valueColor: preset.url == _url ? color : null,
                onTap: () => _pickPreset(preset),
              ),
            DeskChoiceRow(
              label: 'Other address',
              isSelected: isOther,
              value: isOther && hasAddress ? status(relayHost(_url)) : null,
              valueColor: isOther ? color : null,
              onTap: _openOther,
            ),
          ],
        ),
        if (_otherOpen) ...[
          const SizedBox(height: 14),
          DeskInput(
            controller: _other,
            focusNode: _otherFocus,
            hint: 'relay.example.org',
            invalid: _otherError != null,
            inputFormatters: [LengthLimitingTextInputFormatter(300)],
            onSubmitted: _submitOther,
          ),
          if (_otherError case final error?)
            DeskNote(error, color: d.destructiveText),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DeskChip('Paste', onTap: _paste),
              DeskChip('From a QR code', onTap: _scan),
            ],
          ),
        ],
        if (!_isCurrent && hasAddress) ...[
          if (_result.tooOld)
            const DeskNote(_kOldServer)
          else if (_result.error case final error?)
            DeskNote(error, color: d.destructiveText),
          if (info != null && !info.tooOld && !info.push)
            const DeskNote('No notifications'),
        ],
        if (_needsToken) ...[
          const DeskLabel('Create token'),
          DeskInput(
            controller: _token,
            focusNode: _tokenFocus,
            hint: 'From the server\'s operator',
            obscure: true,
            inputFormatters: [LengthLimitingTextInputFormatter(200)],
            onChanged: (_) => _deskRefresh(),
            onSubmitted: (_) => confirm?.call(),
          ),
        ],
        const SizedBox(height: 26),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (canRetry && hasAddress)
              DeskButton(
                label: 'Try again',
                kind: DeskButtonKind.secondary,
                large: true,
                onPressed: _check,
              )
            else
              DeskButton(
                label: widget.confirmLabel,
                large: true,
                onPressed: confirm,
              ),
            DeskButton(
              label: 'Run your own server',
              kind: DeskButtonKind.ghost,
              large: true,
              onPressed: _runYourOwn,
            ),
          ],
        ),
      ],
    );
  }
}
