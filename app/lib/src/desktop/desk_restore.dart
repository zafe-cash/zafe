part of '../features/backup/restore_screen.dart';

extension _DeskRestore on _RestoreScreenState {
  Widget _desk() {
    final d = context.desk;
    final chosen =
        _fileName ?? (_text.text.isNotEmpty ? 'Backup text pasted' : null);
    return DeskSplit(
      art: 'restore_key',
      artAlignment: const Alignment(-0.6, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DeskHeading(
            title: 'Restore your key',
            sub:
                'Restoring puts your key on this computer. Remove the vault from '
                'the old device.',
          ),
          const SizedBox(height: 18),
          DeskHover(
            semanticsLabel: chosen ?? 'Choose backup file',
            onTap: _busy ? null : _pickFile,
            builder: (context, hover) => Container(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
              decoration: BoxDecoration(
                color: hover ? d.surface : d.window,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: chosen == null ? d.line : d.brandText,
                ),
              ),
              child: Column(
                children: [
                  DeskIcon(
                    chosen == null ? DeskIcons.received : DeskIcons.check,
                    color: d.brandText,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    chosen ?? 'Choose backup file',
                    textAlign: TextAlign.center,
                    style: DesktopType.bodyStrong.copyWith(color: d.ink),
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'or ',
                        style: DesktopType.body.copyWith(color: d.muted),
                      ),
                      DeskLink('paste the backup text', onTap: _pasteText),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_pasteProblem != null)
            DeskNote(_pasteProblem!, color: d.destructiveText),
          const DeskLabel('Backup words'),
          _DeskWords(
            onPhrase: (phrase) {
              _pass.text = phrase;
              _deskRefresh();
            },
          ),
          const SizedBox(height: 22),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskActionButton(
              alignStart: true,
              label: 'Restore vault',
              busyLabel: 'Decrypting...',
              large: true,
              enabled: _data != null && _pass.text.trim().isNotEmpty,
              onPressed: _restore,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            children: [
              DeskLink(
                'I don\'t have a backup',
                onTap: _busy ? null : () => context.push('/no-backup'),
              ),
              DeskLink(
                'My vault is in the old app',
                onTap: () => unawaited(
                  launchUrl(
                    Uri.parse(kDocsOldVaultsUrl),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeskWords extends StatefulWidget {
  const _DeskWords({required this.onPhrase});

  final ValueChanged<String> onPhrase;

  @override
  State<_DeskWords> createState() => _DeskWordsState();
}

class _DeskWordsState extends State<_DeskWords> {
  final _words = List.generate(12, (_) => TextEditingController());
  final _focus = List.generate(12, (_) => FocusNode());
  final _free = TextEditingController();
  bool _passphrase = false;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < 12; i++) {
      _focus[i].addListener(() {
        if (!_focus[i].hasFocus) _complete(i);
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    for (final c in [..._words, _free]) {
      c.dispose();
    }
    for (final f in _focus) {
      f.dispose();
    }
    super.dispose();
  }

  void _complete(int i) {
    final word = rust.backupWordCompletion(prefix: _words[i].text);
    if (word != null && word != _words[i].text) {
      _words[i].text = word;
      _emit();
    }
  }

  void _emit() => widget.onPhrase(
    _passphrase
        ? _free.text
        : _words.map((c) => c.text.trim().toLowerCase()).join(' ').trim(),
  );

  void _changed(int i) {
    final text = _words[i].text;
    final parts = text.trim().split(RegExp(r'\s+'));
    if (parts.length > 1) {
      for (var k = 0; k < parts.length && i + k < 12; k++) {
        _words[i + k].text = parts[k].toLowerCase();
      }
      final next = (i + parts.length).clamp(0, 11);
      _focus[next].requestFocus();
    } else if (text.endsWith(' ')) {
      _words[i].text = text.trim();
      _complete(i);
      if (i < 11) _focus[i + 1].requestFocus();
    }
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    if (_passphrase) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DeskInput(
            controller: _free,
            autofocus: true,
            hint: 'The 12 words, or your passphrase',
            onChanged: (_) => _emit(),
          ),
          DeskLink(
            'Type the 12 words',
            onTap: () => setState(() {
              _passphrase = false;
              _emit();
            }),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DeskWordGrid(
          controllers: _words,
          focusNodes: _focus,
          onChanged: _changed,
        ),
        DeskLink(
          'Use a passphrase instead',
          onTap: () => setState(() {
            _passphrase = true;
            _emit();
          }),
        ),
      ],
    );
  }
}
