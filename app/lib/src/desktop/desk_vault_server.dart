part of '../features/settings/vault_server_screen.dart';

extension _DeskVaultServer on _VaultServerScreenState {
  Widget _desk({
    required String name,
    required rust.VaultRelaySettings relay,
    required RelayMoveView view,
    required bool isDown,
    required List<(String, bool)> members,
  }) {
    final d = context.desk;
    final status = view.status;
    if (status != null && view.moving) {
      _sawMoving = true;
      final missing = status.needed - status.arrived.length;
      final isPaused = isDown && missing > 0;
      return DeskColumnPage(
        title: 'Moving $name to ${status.host}',
        sub: isPaused
            ? null
            : switchesWhenText(name, status.needed, status.members),
        children: [
          if (isPaused) ...[
            Text(
              paymentsResumeText(missing, status.host),
              style: DesktopType.lede.copyWith(color: d.goldText),
            ),
            const SizedBox(height: 18),
          ],
          DeskGroup(
            rows: [
              for (final (label, moved) in members)
                DeskRow(label: label, value: moved ? 'Moved' : 'Not yet'),
            ],
          ),
          if (members.any((m) => !m.$2)) ...[
            const SizedBox(height: 14),
            DeskMoveLink(
              link: status.link,
              note: isDown
                  ? 'The old server is down, so they may not see the move in '
                        'Zafe. Send them the link.'
                  : 'They see the move in Zafe. You can also send them this '
                        'link.',
            ),
          ],
          if (status.mine) ...[
            const SizedBox(height: 22),
            DeskActionButton(
              alignStart: true,
              label: 'Cancel move',
              kind: DeskButtonKind.secondary,
              errorFallback: 'Couldn\'t cancel. Try again.',
              onPressed: () => ref.read(relayMoveProvider.notifier).cancel(),
            ),
          ],
        ],
      );
    }
    if (status != null && status.switched && status.mine && _sawMoving) {
      return DeskVaultMoved(name: name, host: status.host, link: status.link);
    }
    final info = _result.info;
    final operator = relayPresetFor(relay.url)?.operator;
    final askToken =
        !relay.hasCreateToken && (info?.createTokenRequired ?? false);
    return DeskColumnPage(
      title: 'Server',
      sub:
          'Everyone in $name uses this server to work on payments together. '
          'It only sees encrypted messages.',
      children: [
        DeskGroup(
          rows: [
            DeskRow(label: 'Address', value: relayHost(relay.url)),
            if (operator != null) DeskRow(label: 'Run by', value: operator),
            DeskRow(
              label: 'Status',
              value: _result.checking
                  ? 'Checking...'
                  : _result.tooOld
                  ? 'Needs an update'
                  : _result.error != null
                  ? 'Can\'t reach it'
                  : 'Connected',
              valueColor: _result.checking || _result.usable
                  ? null
                  : d.goldText,
            ),
            if (info != null && !info.tooOld)
              DeskRow(
                label: 'Notifications',
                value: info.push ? 'On' : 'Not on this server',
              ),
            if (relay.hasCreateToken)
              const DeskRow(label: 'Create token', value: 'Saved'),
            if (status != null &&
                status.switched &&
                status.relayUrl == relay.url)
              DeskRow(
                label: 'Move link',
                value: 'Open',
                onTap: () => context.push('/vault-server/moved'),
              ),
          ],
        ),
        if (isDown) DeskNote('$kAskFirst $kMayHaveStarted', color: d.goldText),
        if (view.twoMoves)
          DeskNote(
            'Two moves were found. Ask your group which server to use.',
            color: d.goldText,
          ),
        if (askToken)
          DeskNarrow(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const DeskLabel('Create token'),
                DeskInput(
                  controller: _token,
                  focusNode: _tokenFocus,
                  obscure: true,
                  hint: 'Needed to restore the vault here',
                  inputFormatters: [LengthLimitingTextInputFormatter(200)],
                  onChanged: (_) => _deskRefresh(),
                ),
                const SizedBox(height: 10),
                DeskActionButton(
                  alignStart: true,
                  label: 'Save token',
                  doneLabel: 'Saved',
                  kind: DeskButtonKind.secondary,
                  enabled: _token.text.trim().isNotEmpty,
                  errorFallback: 'Couldn\'t save the token.',
                  onPressed: _saveToken,
                ),
              ],
            ),
          ),
        const SizedBox(height: 26),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            DeskActionButton(
              alignStart: true,
              label: 'Move to another server',
              kind: DeskButtonKind.secondary,
              enabled: !view.twoMoves,
              errorFallback: 'Couldn\'t start the move. Try again.',
              onPressed: _move,
            ),
            DeskButton(
              label: kHaveMoveLink,
              kind: DeskButtonKind.ghost,
              onPressed: () => context.push('/vault-server/link'),
            ),
          ],
        ),
      ],
    );
  }
}
