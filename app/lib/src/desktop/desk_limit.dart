part of '../features/policy/spending_policy_screen.dart';

Future<void> _showDeskEnforced(BuildContext context, int k, int n) =>
    showDeskDialog<void>(
      context,
      builder: (dialog) => DeskDialog(
        title: kEnforced,
        width: 560,
        onEscape: () => Navigator.of(dialog).pop(),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (icon, title, body) in enforcedPoints(k, n))
              DeskPoint(icon: deskIconFor(icon), title: title, body: body),
          ],
        ),
        actions: [
          DeskButton(
            label: 'Open Signers',
            kind: DeskButtonKind.ghost,
            onPressed: () {
              Navigator.of(dialog).pop();
              context.go('/signers');
            },
          ),
          DeskButton(
            label: 'Close',
            kind: DeskButtonKind.secondary,
            keycap: 'Esc',
            onPressed: () => Navigator.of(dialog).pop(),
          ),
        ],
      ),
    );

class _DeskHeadline extends StatelessWidget {
  const _DeskHeadline(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: DesktopType.wordsTitle.copyWith(color: context.desk.ink),
  );
}

class _DeskSmallTitle extends StatelessWidget {
  const _DeskSmallTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DeskTitle(
    child: Text(
      text,
      style: DesktopType.section.copyWith(color: context.desk.ink),
    ),
  );
}

class _DeskQuiet extends StatelessWidget {
  const _DeskQuiet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: DesktopType.body.copyWith(color: context.desk.inkSecondary),
  );
}

class _DeskLimitWaiting extends StatelessWidget {
  const _DeskLimitWaiting({required this.hasError});

  final bool hasError;

  @override
  Widget build(BuildContext context) => DeskDocumentPage(
    crumb: DeskLocation.of(context)?.place?.label ?? 'Settings',
    child: hasError
        ? const DeskNext(kLimitNotLoaded, icon: DeskIcons.warn, lifted: true)
        : const Padding(
            padding: EdgeInsets.only(top: 120),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
  );
}

double _shareOf(rust.PolicyChangeInfo? change, ChainClock? clock, int? end) =>
    change == null || clock == null || end == null
    ? 0
    : clock.share(clock.heightAt(change.createdAt), end);

class _DeskLimit extends ConsumerWidget {
  const _DeskLimit();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loading = ref.watch(policyProvider);
    final policy = loading.value;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (policy == null || summary == null) {
      return _DeskLimitWaiting(hasError: loading.hasError);
    }
    final k = summary.threshold;
    final n = summary.members.length;
    final clock = ref.watch(chainClockProvider);
    final names = ref.watch(signerNamesProvider);
    final now = policy.now;
    final open = _openChange(policy);
    final undo = _undoOf(policy);
    final next = policy.nextHeight;
    final canStart =
        vault.canSign && open == null && next == null && !notASignerYet(ref);
    void opens(rust.PolicyChangeInfo change) =>
        unawaited(context.push('/spending-policy/change/${change.id}'));
    void edits([String how = '']) =>
        unawaited(context.push('/spending-policy/edit$how'));
    Widget strip(Widget child) => DeskBlock(top: 16, child: child);
    final actions = <Widget>[
      if (canStart && now == null)
        DeskButton(label: kSetLimit, large: true, onPressed: edits),
      if (canStart && now != null) ...[
        DeskButton(
          label: 'Turn off',
          kind: DeskButtonKind.ghost,
          onPressed: () => edits('?off=1'),
        ),
        DeskButton(
          label: 'Change',
          kind: DeskButtonKind.secondary,
          onPressed: edits,
        ),
      ],
      if (vault.canSign && now != null && next != null && undo == null)
        DeskActionButton(
          label: kCancelChange,
          kind: DeskButtonKind.secondary,
          doneLabel: 'Proposed',
          resetAfterDone: true,
          onPressed: () => _askToKeep(context, ref, policy),
        ),
    ];
    return DeskDocumentPage(
      crumb: DeskLocation.of(context)?.place?.label ?? 'Settings',
      bar: actions.isEmpty
          ? null
          : DeskBarRow(
              note: now != null && next != null
                  ? stopsWhen(clock, next, k, n)
                  : null,
              actions: actions,
            ),
      child: DeskDocument(
        children: [
          const DeskBlock(child: _DeskSmallTitle(kLimitTitle)),
          if (next != null)
            strip(switch (_scheduledWords(
              policy,
              clock,
              vault.myKeyHex,
              names,
              isNoteBelow: now != null && actions.isNotEmpty,
            )) {
              (final title, final body) => DeskNext(
                title,
                body: body,
                share: _shareOf(_scheduled(policy), clock, next),
              ),
            })
          else if (open != null)
            strip(switch (_openWords(policy, open, clock, k)) {
              (final title, final body) => DeskNext(
                title,
                body: body,
                share: _shareOf(open, clock, open.approveByHeight),
                onTap: () => opens(open),
              ),
            }),
          if (undo != null)
            strip(
              DeskNext(
                _undoTitle(undo, k),
                body: kChangeStaysSet,
                icon: DeskIcons.signers,
                onTap: () => opens(undo),
              ),
            ),
          if (now == null) ...[
            DeskBlock(top: 14, child: _DeskHeadline(everyPayment(k, n))),
            for (final (icon, title, body) in firstLimitPoints(k, n))
              DeskBlock(
                child: DeskPoint(
                  icon: deskIconFor(icon),
                  title: title,
                  body: body,
                ),
              ),
          ] else ...[
            for (final (i, (title, body)) in ruleParts(now, k, n).indexed)
              DeskBlock(
                top: i == 0 ? 14 : 18,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    if (i == 0)
                      _DeskHeadline(title)
                    else
                      Text(
                        title,
                        style: DesktopType.bodyStrong.copyWith(
                          color: context.desk.ink,
                        ),
                      ),
                    _DeskQuiet(body),
                  ],
                ),
              ),
            const DeskBlock(child: DeskRule(bottom: 0)),
            DeskBlock(
              top: 4,
              child: DeskFact(
                countedLabel(now),
                countedOf(policy.countedZat, now),
              ),
            ),
            const DeskBlock(top: 4, child: _DeskQuiet(kWhatCounts)),
            strip(
              DeskNext(
                kEnforced,
                icon: DeskIcons.shieldCheck,
                onTap: () =>
                    showEnforcedSheet(context, threshold: k, members: n),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

extension on _PolicyEditorState {
  Widget _desk({
    required SpendingPolicy? now,
    required SpendingPolicy? typed,
    required LimitStrip? words,
    required bool ready,
    required int k,
    required int n,
    required Object seen,
    required double? share,
  }) {
    final d = context.desk;
    final body = DesktopType.body.copyWith(color: d.inkSecondary);
    return DeskDocumentPage(
      crumb: kLimitTitle,
      bar: DeskBarRow(
        actions: [
          DeskActionButton(
            label: _proposeLabel,
            kind: ref.watch(hiddenActivityProvider) == null
                ? DeskButtonKind.primary
                : DeskButtonKind.secondary,
            large: true,
            doneLabel: 'Proposed',
            enabled: ready && !approvingIsPaused(ref),
            afterSeen: true,
            onPressed: _propose,
            onDone: () {
              if (mounted) _leave(context);
            },
          ),
        ],
      ),
      child: DeskDocument(
        children: [
          const DeskBlock(child: DeskTrustStrips()),
          if (widget.turnOff) ...[
            const DeskBlock(
              child: DeskTitle(child: _DeskHeadline('$kTurnOff?')),
            ),
            DeskBlock(top: 6, child: _DeskQuiet(unchangedParts(now, null))),
          ] else ...[
            DeskBlock(
              child: Text(
                'Limit',
                style: DesktopType.body.copyWith(color: d.muted),
              ),
            ),
            DeskBlock(
              top: 4,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: IntrinsicWidth(
                      child: TextField(
                        controller: _limit,
                        focusNode: _focus,
                        autofocus: true,
                        inputFormatters: [
                          DecimalAmountInputFormatter(
                            maxFractionDigits: 8,
                            maxLength: 17,
                          ),
                        ],
                        onChanged: (_) => _changed(),
                        cursorColor: d.brandText,
                        style: DesktopType.composerAmount.copyWith(
                          color: d.ink,
                        ),
                        decoration: InputDecoration(
                          isCollapsed: true,
                          border: InputBorder.none,
                          hintText: _limit.text.isEmpty ? '50' : null,
                          hintStyle: DesktopType.composerAmount.copyWith(
                            color: d.line,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    kZcashDefaultCurrencyTicker,
                    style: DesktopType.composerTicker.copyWith(
                      color: d.goldText,
                    ),
                  ),
                  if (now != null &&
                      typed != null &&
                      typed.limitZat != now.limitZat) ...[
                    const SizedBox(width: 16),
                    Text(limitNow(now), style: body),
                  ],
                ],
              ),
            ),
            DeskBlock(
              top: 14,
              child: Wrap(
                spacing: 36,
                runSpacing: 14,
                children: [
                  _DeskDays(
                    label: kLimitEvery,
                    options: kPolicyPeriods,
                    selected: _period,
                    shown: (days) => days,
                    onPick: _pickPeriod,
                  ),
                  _DeskDays(
                    label: kLimitDelay,
                    options: kPolicyDelays,
                    selected: _delay,
                    shown: (days) => days + 1,
                    onPick: _pickDelay,
                  ),
                ],
              ),
            ),
          ],
          if (words != null)
            DeskBlock(
              top: 16,
              child: MustSee(
                what: seen,
                child: DeskNext(
                  words.title,
                  body: words.body,
                  share: words.waits ? share : null,
                  icon: words.waits ? DeskIcons.clock : DeskIcons.check,
                ),
              ),
            ),
          if (_quoteError case final error?)
            DeskBlock(
              top: 16,
              child: DeskNext(error, icon: DeskIcons.warn, tone: DeskTone.warn),
            ),
          if (typed != null) ...[
            const DeskBlock(child: DeskRule(bottom: 0)),
            for (final (title, body) in ruleParts(typed, k, n))
              DeskBlock(
                top: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      title,
                      style: DesktopType.bodyStrong.copyWith(color: d.ink),
                    ),
                    _DeskQuiet(body),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class DeskPolicyRule extends StatelessWidget {
  const DeskPolicyRule({
    super.key,
    required this.policy,
    required this.threshold,
    required this.members,
  });

  final SpendingPolicy policy;
  final int threshold;
  final int members;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (title, body) in ruleParts(policy, threshold, members)) ...[
        const SizedBox(height: 14),
        Text(
          title,
          style: DesktopType.bodyStrong.copyWith(color: context.desk.ink),
        ),
        const SizedBox(height: 2),
        _DeskQuiet(body),
      ],
    ],
  );
}

class _DeskDays extends StatelessWidget {
  const _DeskDays({
    required this.label,
    required this.options,
    required this.selected,
    required this.shown,
    required this.onPick,
  });

  final String label;
  final List<int> options;
  final int selected;
  final int Function(int days) shown;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: DesktopType.body.copyWith(color: d.muted)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final days in options)
              Semantics(
                selected: days == selected,
                inMutuallyExclusiveGroup: true,
                child: DeskHover(
                  semanticsLabel: '$label ${daysText(shown(days))}',
                  onTap: () => onPick(days),
                  radius: 12,
                  builder: (context, hover) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: days == selected
                          ? Color.lerp(d.surface, d.brandText, 0.14)
                          : hover
                          ? d.window
                          : null,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: days == selected ? d.brandText : d.line,
                      ),
                    ),
                    child: Text(
                      daysText(shown(days)),
                      style: DesktopType.bodyMedium.copyWith(color: d.ink),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _DeskLimitChange extends ConsumerWidget {
  const _DeskLimitChange({required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final loading = ref.watch(policyProvider);
    final policy = loading.value;
    if (policy == null || ref.watch(vaultProvider).summary == null) {
      return _DeskLimitWaiting(hasError: loading.hasError);
    }
    final change = policy.changes.where((c) => c.id == id).firstOrNull;
    final crumb = DeskLocation.of(context)?.place?.label ?? 'Home';
    if (change == null) {
      return const DeskNothingHere(
        title: kChangeOver,
        body: 'Spending limit shows what applies now.',
        action: 'See the limit',
        path: '/spending-policy',
      );
    }
    final view = _ChangeView(change, policy, ref);
    final strip = view.strip;
    return DeskDocumentPage(
      key: ValueKey(id),
      crumb: crumb,
      bar: !view.canApprove
          ? null
          : DeskBarRow(
              actions: [
                if (view.canDecline)
                  DeskActionButton(
                    key: const ValueKey('decline'),
                    label: kDecline,
                    kind: DeskButtonKind.secondary,
                    doneLabel: kDeclined,
                    onPressed: () => view.decline(ref),
                  ),
                if (view.canWarn)
                  DeskButton(
                    label: kWarnOthers,
                    kind: DeskButtonKind.secondary,
                    onPressed: () => view.warnOthers(context),
                  ),
                DeskActionButton(
                  label: ref.watch(hiddenActivityProvider) == null
                      ? view.approveLabel
                      : kApproveAnyway,
                  large: true,
                  kind: ref.watch(hiddenActivityProvider) == null
                      ? DeskButtonKind.primary
                      : DeskButtonKind.secondary,
                  doneLabel: 'Approved',
                  enabled: !approvingIsPaused(ref),
                  afterSeen: true,
                  onPressed: () => view.approve(context, ref),
                ),
              ],
            ),
      child: DeskDocument(
        children: [
          if (view.canApprove) const DeskBlock(child: DeskTrustStrips()),
          if (view.declined != null)
            DeskBlock(child: DeclinedCard(view.declined)),
          DeskBlock(
            top: view.declined == null ? 0 : 16,
            child: Row(
              children: [
                SignerTile(keyHex: change.author, size: 28),
                const SizedBox(width: 10),
                Flexible(child: _DeskSmallTitle(view.asks)),
              ],
            ),
          ),
          for (final part in view.parts)
            DeskBlock(
              top: deskIsShort(context) ? 10 : 16,
              child: MustSee(what: part, child: _DeskHeadline(part)),
            ),
          if (view.below.isNotEmpty)
            DeskBlock(top: 6, child: _DeskQuiet(view.below)),
          if (view.tag case final tag?)
            DeskBlock(
              top: 8,
              child: Text(
                tag,
                style: DesktopType.bodyStrong.copyWith(
                  color: view.kind == PolicyChangeKind.stricter
                      ? d.brandText
                      : d.goldText,
                ),
              ),
            ),
          DeskBlock(
            top: 16,
            child: DeskNext(
              strip.title,
              body: strip.body,
              share: strip.mark == ChangeMark.waits
                  ? _shareOf(change, view.clock, change.startsAtHeight)
                  : null,
              icon: switch (strip.mark) {
                ChangeMark.waits => DeskIcons.clock,
                ChangeMark.done => DeskIcons.check,
                ChangeMark.over => DeskIcons.cross,
              },
            ),
          ),
          if (view.canApprove && view.sayNo != null)
            DeskBlock(top: 0, child: SayNoStrip(view.sayNo, lifted: false)),
          const DeskBlock(child: DeskRule()),
          DeskBlock(
            child: DeskHistory(
              steps: _changeSteps(change, view.me, view.names),
            ),
          ),
        ],
      ),
    );
  }
}
