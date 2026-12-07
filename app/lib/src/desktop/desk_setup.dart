part of '../features/onboarding/setup_screen.dart';

extension _DeskSetup on _SetupScreenState {
  Widget _desk(VaultState vault) {
    final d = context.desk;
    final info = vault.inviteInfo!;
    final membership = vault.membership;
    final sealed = membership?.sealed ?? false;
    final isCreator = membership?.isCreator ?? false;
    final started = membership?.started ?? false;
    final words = membership?.safetyNumber;
    final me = _myKeyHex(vault);
    final members = membership?.members ?? const <String>[];
    final problem = _stopped
        ? 'The safety check changed after your device took part. Don\'t make '
              'keys with this setup: abandon it and start again with a new invite.'
        : _tapError ?? _error;

    if ((started && membership != null) || _keysReady || _confirming) {
      final waiting = membership?.keygenWaitingFor ?? const <String>[];
      return DeskCeremony(
        step: 3,
        gold: true,
        backdrop: KeyShardsArt(
          piecesOnly: true,
          assembled: _keysReady,
          onAssembled: () {
            if (mounted) context.go('/backup-prompt');
          },
        ),
        child: Column(
          children: [
            const Spacer(),
            Text(
              _keysReady ? 'Vault keys ready' : 'Creating your vault keys',
              style: DesktopType.pageTitle.copyWith(color: d.ink),
            ),
            const SizedBox(height: 8),
            Text(
              _keysReady
                  ? 'Your share is on $thisDevice.'
                  : 'Each of you makes a share on your own device. Nothing leaves in one piece.',
              textAlign: TextAlign.center,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
            const SizedBox(height: 20),
            _MemberChips(
              members: members,
              me: me,
              waiting: waiting,
              doneWord: 'done',
            ),
            const SizedBox(height: 18),
            if (!_keysReady)
              DeskButton(
                label: 'Abandon setup',
                kind: DeskButtonKind.ghost,
                onPressed: _leaving ? null : () => unawaited(_abandon()),
              ),
            const SizedBox(height: 40),
          ],
        ),
      );
    }

    if (_stopped) {
      return DeskCeremony(
        step: 2,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 80, 24, 40),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                children: [
                  Text(
                    info.name,
                    textAlign: TextAlign.center,
                    style: DesktopType.wordsTitle.copyWith(color: d.ink),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    problem!,
                    textAlign: TextAlign.center,
                    style: DesktopType.lede.copyWith(color: d.destructiveText),
                  ),
                  const SizedBox(height: 30),
                  DeskButton(
                    label: 'Abandon setup',
                    large: true,
                    kind: DeskButtonKind.destructive,
                    onPressed: _leaving ? null : () => unawaited(_abandon()),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (sealed) {
      final waiting = membership?.waitingFor ?? const <String>[];
      final list = words?.split(RegExp(r'\s+')) ?? const <String>[];
      return DeskCeremony(
        step: 2,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 80, 24, 40),
            child: Column(
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Say these words out loud',
                    textAlign: TextAlign.center,
                    style: DesktopType.wordsTitle.copyWith(color: d.ink),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'On a call or in person. If anyone sees different words, stop.',
                  textAlign: TextAlign.center,
                  style: DesktopType.lede.copyWith(color: d.muted),
                ),
                const SizedBox(height: 60),
                if (list.isEmpty)
                  Text(
                    waiting.length == 1
                        ? 'Waiting for 1 member.'
                        : 'Waiting for ${waiting.length} members.',
                    style: DesktopType.body.copyWith(color: d.muted),
                  )
                else
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 14,
                    runSpacing: 14,
                    children: [
                      for (var i = 0; i < list.length; i++)
                        _WordCard(index: i + 1, word: list[i]),
                    ],
                  ),
                const SizedBox(height: 30),
                _MemberChips(
                  members: members,
                  me: me,
                  waiting: [...waiting, ?me],
                  doneWord: 'confirmed',
                ),
                if (problem != null) ...[
                  const SizedBox(height: 18),
                  Text(
                    problem,
                    textAlign: TextAlign.center,
                    style: DesktopType.body.copyWith(color: d.destructiveText),
                  ),
                ],
                const SizedBox(height: 34),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    DeskButton(
                      label: 'They don\'t match',
                      kind: DeskButtonKind.ghost,
                      onPressed: _leaving ? null : () => unawaited(_abandon()),
                    ),
                    DeskButton(
                      label: 'They match',
                      large: true,
                      onPressed: words == null ? null : () => _confirm(words),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final gone = _gone && !sealed;
    final link = vault.invite == null ? null : inviteLink(vault.invite!);
    return DeskCeremony(
      step: 1,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 80, 24, 40),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    info.name,
                    textAlign: TextAlign.center,
                    style: DesktopType.wordsTitle.copyWith(color: d.ink),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  gone
                      ? (isCreator
                            ? 'This setup is no longer on the server.'
                            : 'The creator cancelled this setup. Ask them for a new invite.')
                      : isCreator
                      ? 'Send it only to your co-signers, over a channel you trust. Anyone with it can join, for 3 days.'
                      : 'You can close Zafe. It tells you when it\'s your turn.',
                  textAlign: TextAlign.center,
                  style: DesktopType.lede.copyWith(
                    color: gone ? d.destructiveText : d.muted,
                  ),
                ),
                if (isCreator && link != null && !gone) ...[
                  const SizedBox(height: 30),
                  Container(
                    width: 240,
                    height: 240,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: d.paper,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: deskRaisedShadow(d),
                    ),
                    child: PrettyQrView.data(
                      data: link,
                      decoration: PrettyQrDecoration(
                        shape: PrettyQrSquaresSymbol(
                          color: d.paperInk,
                          rounding: 0.3,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _CopyInvite(
                    link: link,
                    onCopy: () => unawaited(
                      ref.read(vaultProvider.notifier).renewInvite(),
                    ),
                  ),
                ],
                const SizedBox(height: 30),
                Text(
                  '${members.length} of ${info.members} joined · '
                  '${info.threshold} of ${info.members} to send',
                  style: DesktopType.body.copyWith(color: d.muted),
                ),
                const SizedBox(height: 12),
                _MemberChips(
                  members: members,
                  me: me,
                  waiting: const [],
                  doneWord: 'joined',
                  expected: info.members,
                ),
                if (problem != null) ...[
                  const SizedBox(height: 18),
                  Text(
                    problem,
                    textAlign: TextAlign.center,
                    style: DesktopType.body.copyWith(color: d.goldText),
                  ),
                ],
                const SizedBox(height: 30),
                if (gone)
                  DeskButton(
                    label: 'Leave setup',
                    large: true,
                    onPressed: () =>
                        unawaited(_cancel(creator: false, confirm: false)),
                  )
                else
                  DeskButton(
                    label: isCreator ? 'Cancel setup' : 'Leave setup',
                    kind: DeskButtonKind.ghost,
                    onPressed: _leaving
                        ? null
                        : () => unawaited(_cancel(creator: isCreator)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CopyInvite extends StatefulWidget {
  const _CopyInvite({required this.link, required this.onCopy});

  final String link;
  final VoidCallback onCopy;

  @override
  State<_CopyInvite> createState() => _CopyInviteState();
}

class _CopyInviteState extends State<_CopyInvite> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) => DeskButton(
    label: _copied ? 'Copied' : 'Copy link',
    leading: _copied ? DeskIcons.check : DeskIcons.copy,
    onPressed: () async {
      widget.onCopy();
      await Clipboard.setData(ClipboardData(text: widget.link));
      if (!mounted) return;
      setState(() => _copied = true);
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted) setState(() => _copied = false);
    },
  );
}

class _WordCard extends StatelessWidget {
  const _WordCard({required this.index, required this.word});

  final int index;
  final String word;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Container(
      width: 180,
      padding: const EdgeInsets.symmetric(vertical: 22),
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: deskRaisedShadow(d),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 14,
            top: -12,
            child: Text(
              '$index',
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ),
          Center(
            child: Text(word, style: DesktopType.word.copyWith(color: d.ink)),
          ),
        ],
      ),
    );
  }
}

class _MemberChips extends StatelessWidget {
  const _MemberChips({
    required this.members,
    required this.me,
    required this.waiting,
    required this.doneWord,
    this.expected,
  });

  final List<String> members;
  final String? me;
  final List<String> waiting;
  final String doneWord;
  final int? expected;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final open = (expected ?? members.length) - members.length;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        for (final m in members)
          _Chip(
            tile: SignerTile(keyHex: m, size: 22),
            label: waiting.contains(m)
                ? memberLabel(m, me: me)
                : '${memberLabel(m, me: me)} · $doneWord',
            pulse: waiting.contains(m),
          ),
        for (var i = 0; i < open; i++)
          _Chip(
            tile: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: d.surfaceSunk,
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            label: 'Waiting...',
            pulse: true,
          ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.tile, required this.label, required this.pulse});

  final Widget tile;
  final String label;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(999),
        boxShadow: deskCardShadow(d),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          tile,
          const SizedBox(width: 8),
          Text(label, style: DesktopType.body.copyWith(color: d.ink)),
          if (pulse) ...[const SizedBox(width: 8), const _Pulse()],
        ],
      ),
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse();

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => Opacity(
      opacity: 1 - 0.75 * (1 - (2 * _c.value - 1).abs()),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: context.desk.goldGlow,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );
}

class DeskCeremony extends StatelessWidget {
  const DeskCeremony({
    super.key,
    required this.step,
    required this.child,
    this.gold = false,
    this.backdrop,
  });

  final int step;
  final Widget child;
  final bool gold;
  final Widget? backdrop;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    const steps = ['Invite', 'Safety words', 'Create keys'];
    return Material(
      color: d.window,
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.2),
                  radius: gold ? 0.7 : 0.8,
                  colors: [
                    Color.lerp(
                      d.window,
                      gold ? d.goldGlow : d.brandText,
                      gold ? 0.3 : 0.1,
                    )!,
                    d.window,
                  ],
                ),
              ),
            ),
          ),
          if (backdrop != null) ...[
            Positioned.fill(child: CustomPaint(painter: _RaysPainter(d))),
            Positioned.fill(
              child: ExcludeSemantics(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final w = box.maxWidth.clamp(0.0, 1180.0);
                    final h = (box.maxHeight * 0.975).clamp(0.0, 780.0);
                    final s = (w / 1080) < (h / 1240) ? w / 1080 : h / 1240;
                    return Stack(
                      children: [
                        Positioned(
                          left: (box.maxWidth - 1080 * s) / 2,
                          top: box.maxHeight * 0.4 - 1240 * s / 2,
                          width: 1080 * s,
                          height: 1240 * s,
                          child: backdrop!,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
          Positioned.fill(child: child),
          Positioned(
            top: 22,
            left: 0,
            right: 0,
            child: Semantics(
              label: 'Step $step of 3: ${steps[step - 1]}',
              child: ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < steps.length; i++) ...[
                      if (i > 0)
                        Container(
                          width: 34,
                          height: 1,
                          margin: const EdgeInsets.symmetric(horizontal: 10),
                          color: d.line,
                        ),
                      _StepDot(
                        n: i + 1,
                        label: steps[i],
                        done: i + 1 < step,
                        current: i + 1 == step,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepDot extends StatelessWidget {
  const _StepDot({
    required this.n,
    required this.label,
    required this.done,
    required this.current,
  });

  final int n;
  final String label;
  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: done ? d.primary.bg : d.surface,
            shape: BoxShape.circle,
            border: done
                ? null
                : Border.all(
                    color: current ? d.brandText : d.line,
                    width: current ? 2 : 1,
                  ),
          ),
          alignment: Alignment.center,
          child: done
              ? DeskIcon(
                  DeskIcons.check,
                  size: 12,
                  stroke: 2.6,
                  color: d.primary.label,
                )
              : Text(
                  '$n',
                  style: DesktopType.step.copyWith(
                    color: current ? d.brandText : d.muted,
                  ),
                ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: DesktopType.bodyMedium.copyWith(
            color: current ? d.ink : d.muted,
          ),
        ),
      ],
    );
  }
}

class _RaysPainter extends CustomPainter {
  _RaysPainter(this.d);

  final AppDesktopColors d;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.4);
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = d.window);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.2),
          radius: 0.6,
          colors: [
            Color.lerp(d.window, d.goldGlow, 0.3)!,
            d.window.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );
    final reach = size.longestSide;
    final ray = Paint()..color = d.ink.withValues(alpha: 0.07);
    const step = math.pi / 30;
    const wedge = step * 0.35 / 6;
    for (var a = 0.0; a < 2 * math.pi; a += step) {
      final path = Path()
        ..moveTo(c.dx, c.dy)
        ..lineTo(c.dx + reach * math.cos(a), c.dy + reach * math.sin(a))
        ..lineTo(
          c.dx + reach * math.cos(a + wedge),
          c.dy + reach * math.sin(a + wedge),
        )
        ..close();
      canvas.drawPath(path, ray);
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.2),
          radius: 0.9,
          colors: [d.window.withValues(alpha: 0), d.window],
          stops: const [0.45, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_RaysPainter old) => old.d != d;
}
