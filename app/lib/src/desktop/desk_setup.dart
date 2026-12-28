part of '../features/onboarding/setup_screen.dart';

const kLeaveThisSetup = 'Leave this setup';

extension _DeskSetup on _SetupScreenState {
  Widget _desk(VaultState vault, VoidCallback? back) {
    final d = context.desk;
    final info = vault.inviteInfo!;
    final membership = vault.membership;
    final sealed = membership?.sealed ?? false;
    final isCreator = membership?.isCreator ?? false;
    final words = membership?.safetyNumber;
    final me = _myKeyHex(vault);
    final members = membership?.members ?? const <String>[];
    final problem = _stopped
        ? 'The safety check changed after your device took part. '
              'Abandon this setup and start again with a new invite.'
        : _tapError ?? _error;

    if (_keysReady || _confirming) {
      final wait = _waitWords(vault);
      final isUnknown =
          !_keysReady &&
          ((vault.keysWait?.isGone ?? false) ||
              vault.keysWait?.problem != null);
      return DeskCeremony(
        step: 3,
        gold: true,
        onBack: _keysReady ? null : back,
        backdrop: Opacity(
          opacity: _keysReady ? 1 : artBehindWords(context),
          child: KeyShardsArt(
            piecesOnly: true,
            assembled: _keysReady,
            onAssembled: () {
              if (mounted) context.go('/backup-prompt');
            },
          ),
        ),
        child: Column(
          children: [
            const Spacer(),
            Text(
              _keysReady
                  ? 'Vault keys ready'
                  : wait?.title ?? 'Creating your vault keys',
              textAlign: TextAlign.center,
              style: DesktopType.pageTitle.copyWith(color: d.ink),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Text(
                _keysReady
                    ? 'Your key is on $thisDevice.'
                    : wait?.body ??
                          'Each of you makes a key on your own device.',
                textAlign: TextAlign.center,
                style: DesktopType.body.copyWith(
                  color: wait == null ? d.muted : d.ink,
                ),
              ),
            ),
            const SizedBox(height: 20),
            _MemberChips(
              members: members,
              me: me,
              waiting: _keysReady || isUnknown
                  ? const []
                  : vault.keysWait?.waitingFor ?? members,
              doneWord: isUnknown ? null : 'done',
            ),
            const SizedBox(height: 18),
            if (!_keysReady)
              DeskButton(
                label: _mayExist ? kManageVaults : 'Abandon setup',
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
        onBack: back,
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
        onBack: back,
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
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Text(
                    '${readTogether(info.members)} $kNotInThatChat',
                    textAlign: TextAlign.center,
                    style: DesktopType.lede.copyWith(color: d.muted),
                  ),
                ),
                const SizedBox(height: 60),
                if (list.isEmpty)
                  Text(
                    waitingForSigners(waiting.length),
                    style: DesktopType.body.copyWith(color: d.muted),
                  )
                else
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 14,
                    runSpacing: 14,
                    children: [
                      for (var i = 0; i < list.length; i++)
                        DeskWordCard(index: i + 1, word: list[i]),
                    ],
                  ),
                const SizedBox(height: 30),
                _MemberChips(
                  members: members,
                  me: me,
                  waiting: waiting,
                  canName: true,
                ),
                if (problem != null) ...[
                  const SizedBox(height: 18),
                  Text(
                    problem,
                    textAlign: TextAlign.center,
                    style: DesktopType.body.copyWith(
                      color: _tapError == null ? d.goldText : d.destructiveText,
                    ),
                  ),
                ],
                const SizedBox(height: 34),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    DeskButton(
                      label: kDontMatch,
                      kind: DeskButtonKind.ghost,
                      onPressed: _leaving
                          ? null
                          : () => unawaited(_abandon(differ: true)),
                    ),
                    DeskButton(
                      label: kAllReadAndMatch(info.members),
                      large: true,
                      onPressed: words == null ? null : _confirm,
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
      onBack: back,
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
                  DeskQrCard(
                    data: link,
                    semanticsLabel: 'QR code of the invite',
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
                  canName: !gone,
                  expected: gone ? members.length : info.members,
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
                    label: isCreator ? 'Cancel setup' : kLeaveThisSetup,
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

class _MemberChips extends ConsumerWidget {
  const _MemberChips({
    required this.members,
    required this.me,
    required this.waiting,
    this.doneWord,
    this.expected,
    this.canName = false,
  });

  final List<String> members;
  final String? me;
  final List<String> waiting;
  final String? doneWord;
  final int? expected;
  final bool canName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final names = ref.watch(signerNamesProvider);
    final open = (expected ?? members.length) - members.length;
    final chips = Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        for (final m in members)
          _Chip(
            tile: SignerTile(keyHex: m, size: 22),
            label: [
              memberLabel(m, me: me, names: names),
              if (!waiting.contains(m)) ?doneWord,
            ].join(' · '),
            code: canName ? shortKey(m) : null,
            pulse: waiting.contains(m),
            onTap: !canName || m == me
                ? null
                : () => unawaited(
                    showRenameSignerSheet(context, ref, m, title: kWhoseCode),
                  ),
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
    if (!canName || !members.any((m) => m != me)) return chips;
    return Column(
      children: [
        chips,
        const SizedBox(height: 14),
        Text(
          '$kWhoIsEachCode $tapWord one to name it.',
          textAlign: TextAlign.center,
          style: DesktopType.body.copyWith(color: d.muted),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.tile,
    required this.label,
    required this.pulse,
    this.code,
    this.onTap,
  });

  final Widget tile;
  final String label;
  final bool pulse;
  final String? code;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final chip = Container(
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
          if (code case final code? when !label.contains(code)) ...[
            const SizedBox(width: 8),
            Text(code, style: DesktopType.mono.copyWith(color: d.muted)),
          ],
          if (pulse) ...[const SizedBox(width: 8), const DeskPulse()],
        ],
      ),
    );
    return onTap == null
        ? chip
        : DeskHover(
            semanticsLabel: [label, ?code].join(' '),
            radius: 999,
            onTap: onTap,
            builder: (context, hover) => chip,
          );
  }
}

class DeskCeremony extends StatelessWidget {
  const DeskCeremony({
    super.key,
    required this.step,
    required this.child,
    this.gold = false,
    this.backdrop,
    this.onBack,
  });

  final VoidCallback? onBack;

  final int step;
  final Widget child;
  final bool gold;
  final Widget? backdrop;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    const steps = ['Invite', 'Safety words', 'Create keys'];
    final onBack = this.onBack;
    return DeskEscape(
      onEscape: onBack,
      child: Material(
        color: d.window,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: GradientFill(
                  RadialGradient(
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
            Positioned.fill(
              child: backdrop == null ? _UnderSteps(child: child) : child,
            ),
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
            if (onBack != null)
              Positioned(left: 30, top: 30, child: DeskBackChip(onBack)),
          ],
        ),
      ),
    );
  }
}

class _UnderSteps extends StatelessWidget {
  const _UnderSteps({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final steps = 24 + MediaQuery.textScalerOf(context).scale(22);
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0, steps / rect.height, (steps + 10) / rect.height],
        colors: const [Color(0x00000000), Color(0x00000000), Color(0xFF000000)],
      ).createShader(rect),
      child: child,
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
    final dot = MediaQuery.textScalerOf(context).scale(22);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: dot,
          height: dot,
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
    paintGradient(
      canvas,
      rect,
      RadialGradient(
        center: const Alignment(0, -0.2),
        radius: 0.6,
        colors: [
          Color.lerp(d.window, d.goldGlow, 0.3)!,
          d.window.withValues(alpha: 0),
        ],
      ),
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
    paintGradient(
      canvas,
      rect,
      RadialGradient(
        center: const Alignment(0, -0.2),
        radius: 0.9,
        colors: [d.window.withValues(alpha: 0), d.window],
        stops: const [0.45, 1],
      ),
    );
  }

  @override
  bool shouldRepaint(_RaysPainter old) => old.d != d;
}
