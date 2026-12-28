part of '../features/backup/export_screen.dart';

extension _DeskExport on _ExportScreenState {
  Future<void> _deskSave() async {
    final backup = _done!;
    Uri? where;
    try {
      where = await FilePicker.saveFile(
        dialogTitle: 'Save backup file',
        initialDirectory: await saveFolder(),
        fileName: _fileName,
        bytes: Uint8List.fromList(backup.bytes),
      );
    } catch (_) {
      throw const UserFacingError('Backup not saved. Try again.');
    }
    if (where == null) throw const ActionCancelled();
    await _savedAndLeave();
  }

  Widget _desk() {
    final d = context.desk;
    final name = _nameNow();
    const steps = ['Words', 'Check', 'Save'];
    final List<Widget> body;
    final int step;
    if (_done != null) {
      step = 2;
      body = [
        const DeskTitle(
          key: ValueKey('ready'),
          child: DeskHeading(title: 'Backup ready', sub: kKeepApart),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            DeskActionButton(
              alignStart: true,
              label: 'Save backup file',
              kind: _asksIfSaved
                  ? DeskButtonKind.secondary
                  : DeskButtonKind.primary,
              large: true,
              onPressed: _deskSave,
            ),
            DeskActionButton(
              alignStart: true,
              label: 'Copy as text',
              kind: DeskButtonKind.secondary,
              large: true,
              doneLabel: 'Copied',
              onPressed: _copyText,
            ),
          ],
        ),
        if (_textCopiedAt != null)
          Align(
            alignment: Alignment.centerLeft,
            child: ClipboardCountdown(copiedAt: _textCopiedAt!),
          ),
        if (_asksIfSaved) ...[
          const SizedBox(height: 22),
          Text(
            kDidYouSave,
            style: DesktopType.bodyStrong.copyWith(color: d.ink),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskActionButton(
              alignStart: true,
              label: kSavedIt,
              large: true,
              onPressed: _savedAndLeave,
            ),
          ),
        ],
      ];
    } else if (_needsHistory) {
      step = 0;
      body = [
        DeskHeading(
          title: 'Back up vault',
          sub: '$backUpNeedsHistory Your funds are safe.',
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            DeskActionButton(
              alignStart: true,
              label: reloadHistoryLabel,
              busyLabel: 'Getting history...',
              large: true,
              errorFallback: 'Couldn\'t get the history.',
              onPressed: _reloadHistory,
            ),
            if (_otherHistory)
              DeskButton(
                label: 'Open Status',
                kind: DeskButtonKind.secondary,
                large: true,
                onPressed: () => context.push('/status'),
              ),
          ],
        ),
      ];
    } else if (_showWords) {
      step = 0;
      body = [
        const DeskTitle(
          key: ValueKey('words'),
          child: DeskHeading(
            title: 'Write these 12 words down',
            sub:
                'Or keep them in a password manager. After this backup is made, Zafe can\'t show them.',
          ),
        ),
        const SizedBox(height: 18),
        DeskWordGrid(words: _words),
        DeskNote(
          'Anyone with the file and these words can sign for you in "$name".',
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            DeskButton(
              label: 'I saved them',
              large: true,
              onPressed: () => _deskSet(() => _showWords = false),
            ),
            DeskActionButton(
              alignStart: true,
              label: 'Copy words',
              kind: DeskButtonKind.secondary,
              large: true,
              doneLabel: 'Copied',
              onPressed: () async {
                await copySecret(_words.join(' '));
                if (mounted) _deskSet(() => _wordsCopiedAt = DateTime.now());
              },
            ),
          ],
        ),
        if (_wordsCopiedAt != null)
          Align(
            alignment: Alignment.centerLeft,
            child: ClipboardCountdown(copiedAt: _wordsCopiedAt!),
          ),
      ];
    } else {
      step = 1;
      body = [
        const DeskHeading(
          title: 'Check your words',
          sub: 'Type the words Zafe asks for.',
        ),
        for (var i = 0; i < 3; i++) ...[
          DeskLabel('Word ${_asked[i] + 1}'),
          DeskInput(
            controller: _answers[i],
            focusNode: _focus[i],
            autofocus: i == 0,
            invalid: _answers[i].text.trim().isNotEmpty && !_matches(i),
            onChanged: (_) => _deskSet(() {}),
            onSubmitted: (_) => i < 2
                ? _focus[i + 1].requestFocus()
                : _deskCreate.currentState?.run(),
          ),
          if (_answers[i].text.trim().isNotEmpty && !_matches(i))
            DeskNote(
              'That\'s not word ${_asked[i] + 1}',
              color: d.destructiveText,
            ),
        ],
        const SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DeskActionButton(
              key: _deskCreate,
              alignStart: true,
              label: 'Create backup',
              busyLabel: _writing ? 'Encrypting...' : null,
              large: true,
              enabled: _checked,
              onPressed: _export,
            ),
            DeskLink(
              'Show the words again',
              onTap: () => _deskSet(() => _showWords = true),
            ),
          ],
        ),
      ];
    }
    return DeskSplit(
      art: 'backup_seal',
      artAlignment: const Alignment(-0.5, 0),
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeskSteps(steps: steps, current: step),
          const SizedBox(height: 18),
          ...body,
        ],
      ),
    );
  }
}
