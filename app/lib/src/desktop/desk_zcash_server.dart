part of '../features/settings/zcash_server_screen.dart';

extension _DeskZcashServer on _ZcashServerScreenState {
  Widget _desk(
    ZafeEndpoints endpoints,
    bool busy,
    bool isDefault,
    VoidCallback openCustom,
  ) {
    final d = context.desk;
    final selected = endpoints.lightwalletdUrl;
    final isCustom = lightwalletdPresetFor(selected) == null;
    return DeskColumnPage(
      title: 'Zcash server',
      sub: _kWhatItDoes,
      children: [
        if (_error case final error? when !_customOpen) ...[
          Text(
            error,
            style: DesktopType.body.copyWith(color: d.destructiveText),
          ),
          const SizedBox(height: 12),
        ],
        DeskGroup(
          rows: [
            for (final preset in kLightwalletdPresets)
              () {
                final probe = _probes[preset.url] ?? ServerProbe.checking;
                return DeskChoiceRow(
                  label: preset.label,
                  isSelected: preset.url == selected,
                  value: _busyUrl == preset.url ? 'Connecting...' : probe.label,
                  valueColor: switch (probe.check) {
                    ServerCheck.unavailable ||
                    ServerCheck.wrongNetwork => d.destructiveText,
                    _ => null,
                  },
                  onTap: busy ? null : () => _select(preset),
                );
              }(),
            DeskChoiceRow(
              label: 'Custom server',
              isSelected: isCustom,
              value: isCustom && !_customOpen ? endpointHost(selected) : null,
              onTap: busy ? null : openCustom,
            ),
          ],
        ),
        if (_customOpen) ...[
          const SizedBox(height: 14),
          DeskInput(
            controller: _url,
            focusNode: _focus,
            enabled: !busy,
            hint: 'https://',
            invalid: _error != null,
            inputFormatters: [LengthLimitingTextInputFormatter(200)],
            onSubmitted: (_) => _deskSave.currentState?.run(),
          ),
          if (_error case final error?)
            DeskNote(error, color: d.destructiveText),
        ],
        if (_customOpen || !isDefault) ...[
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (_customOpen)
                DeskActionButton(
                  key: _deskSave,
                  alignStart: true,
                  label: 'Test and save',
                  busyLabel: 'Connecting...',
                  doneLabel: 'Saved',
                  resetAfterDone: true,
                  errorFallback: 'Couldn\'t save the server.',
                  onPressed: _saveCustom,
                ),
              if (!isDefault)
                DeskButton(
                  label: 'Reset to default',
                  kind: DeskButtonKind.ghost,
                  onPressed: busy ? null : _reset,
                ),
            ],
          ),
        ],
      ],
    );
  }
}
