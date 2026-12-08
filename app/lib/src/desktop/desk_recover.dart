part of '../features/recover/recover_screen.dart';

extension _DeskRecover on _RecoverScreenState {
  Future<void> _deskStart() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (!await seatAllowedHere(context)) {
      if (mounted) deskBack(context);
      return;
    }
    await _start();
  }

  Widget _desk() {
    final d = context.desk;
    final found = _found;
    if (found != null) {
      final address = rust_vault.vaultSummary(material: found.material).address;
      final tail = address.length > 8
          ? address.substring(address.length - 8)
          : address;
      return DeskSplit(
        art: 'join_doorway',
        artAlignment: const Alignment(-0.4, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DeskHeading(
              title: 'Check your vault',
              sub:
                  'Your key is back. Before saving "${found.name}", ask a co-signer '
                  'to read you the end of the vault address (Home, Receive).',
            ),
            const DeskLabel('Vault address ends in'),
            Text(tail, style: DesktopType.wordsTitle.copyWith(color: d.ink)),
            const SizedBox(height: 8),
            GroupedAddress(address: address),
            const DeskNote(
              'If it\'s different, don\'t save it: it may be a fake vault.',
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                DeskActionButton(
                  alignStart: true,
                  label: 'It matches: save the vault',
                  large: true,
                  errorFallback: 'Couldn\'t save the vault.',
                  onPressed: () => _save(found),
                ),
                DeskButton(
                  label: 'It doesn\'t match',
                  kind: DeskButtonKind.ghost,
                  onPressed: _saving
                      ? null
                      : () async {
                          final ok = await showDeskConfirm(
                            context,
                            title: 'Discard this recovery?',
                            body:
                                'Zafe doesn\'t save this vault and makes a new code. '
                                'Tell your co-signers.',
                            confirmLabel: 'Discard',
                            cancelLabel: 'Keep checking',
                          );
                          if (ok) await _reject();
                        },
                ),
              ],
            ),
          ],
        ),
      );
    }
    final code = _code;
    final p = _progress;
    final checks = p?.checks ?? const <rust.CosignerWords>[];
    final status = switch (p?.stage) {
      rust.RecoveryStage.repairing when _confirmed.isEmpty =>
        'Approved. Press Words match for a co-signer you compared words with.',
      rust.RecoveryStage.repairing =>
        (p?.needed ?? 0) == 0
            ? 'Approved. Your co-signers\' devices are rebuilding your key.'
            : 'Approved. Rebuilding your key: ${p!.received} of ${p.needed} co-signers done.',
      rust.RecoveryStage.done => 'Done. Saving the vault on $thisDevice.',
      rust.RecoveryStage.pending =>
        'Your co-signers wait up to 3 days before finishing, in case the old device still works.',
      _ => 'Waiting for your co-signers to approve.',
    };
    final error = _error == null
        ? null
        : zafeErrorMessage(_error!, fallback: 'Can\'t reach the server.');
    return DeskSplit(
      art: 'join_doorway',
      artAlignment: const Alignment(-0.4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DeskHeading(
            title: 'Ask your co-signers',
            sub:
                'Send a co-signer this code. They open Signers, Replace a lost '
                'device, and send back the vault link. Then compare the words on a call.',
          ),
          const DeskLabel('Your code'),
          if (code != null)
            DeskCard(
              radius: 14,
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      shortAddress(code.code),
                      style: DesktopType.monoShort.copyWith(color: d.ink),
                    ),
                  ),
                  DeskChip(
                    'Copy',
                    onTap: () =>
                        Clipboard.setData(ClipboardData(text: code.code)),
                  ),
                ],
              ),
            ),
          const DeskLabel('Vault link'),
          DeskCard(
            radius: 14,
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _link == null
                        ? 'Paste the link your co-signer sends'
                        : 'Server · ${_host(_link!.relayUrl)}',
                    style: DesktopType.body.copyWith(
                      color: _link == null ? d.muted : d.ink,
                    ),
                  ),
                ),
                DeskChip(
                  _link == null ? 'Paste' : 'Paste another',
                  onTap: _pasteLink,
                ),
                const SizedBox(width: 6),
                DeskChip('Scan', onTap: _scanLink),
              ],
            ),
          ),
          if (_linkError != null)
            DeskNote(_linkError!, color: d.destructiveText),
          if (checks.isNotEmpty) ...[
            const SizedBox(height: 14),
            DeskCard(
              radius: 18,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(
                children: [
                  for (var i = 0; i < checks.length; i++) ...[
                    if (i > 0) Container(height: 1, color: d.line),
                    _CosignerRow(
                      check: checks[i],
                      confirmed: _confirmed.contains(checks[i].cosignerKeyHex),
                      onConfirm: () => _confirm(checks[i].cosignerKeyHex),
                    ),
                  ],
                ],
              ),
            ),
          ],
          DeskNote(error ?? status, color: error == null ? null : d.goldText),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskLink('Start over with a new code', onTap: _startOver),
          ),
        ],
      ),
    );
  }
}

class _CosignerRow extends StatelessWidget {
  const _CosignerRow({
    required this.check,
    required this.confirmed,
    required this.onConfirm,
  });

  final rust.CosignerWords check;
  final bool confirmed;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          SignerTile(keyHex: check.cosignerKeyHex, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shortKey(check.cosignerKeyHex),
                  style: DesktopType.bodyMedium.copyWith(color: d.ink),
                ),
                Text(
                  check.updateNeeded
                      ? 'Needs to update Zafe before you can compare words'
                      : check.words.split(' ').join(' · '),
                  style:
                      (check.updateNeeded
                              ? DesktopType.body
                              : DesktopType.bodyStrong)
                          .copyWith(
                            color: check.updateNeeded ? d.muted : d.ink,
                          ),
                ),
              ],
            ),
          ),
          if (!check.updateNeeded)
            confirmed
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DeskIcon(DeskIcons.check, size: 16, color: d.okText),
                      const SizedBox(width: 6),
                      Text(
                        'Confirmed',
                        style: DesktopType.body.copyWith(color: d.muted),
                      ),
                    ],
                  )
                : DeskButton(label: 'Words match', onPressed: onConfirm),
        ],
      ),
    );
  }
}
