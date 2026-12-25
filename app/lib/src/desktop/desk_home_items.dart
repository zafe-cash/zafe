part of 'desk_home.dart';

extension _DeskItems on _DeskHomeState {
  List<DeskItem> _items(
    VaultState vault, {
    required rust_members.MemberChangeInfo? held,
  }) => [
    if (unapprovedNews(ref) case final news?)
      DeskItem(
        key: 'unapproved',
        rank: DeskRank.urgent,
        title: kUnapprovedTitle,
        lines: [news.body],
        icon: DeskIcons.warn,
        tone: DeskTone.danger,
        open: () => news.open(context),
      ),
    if (!isOffline(deskFailure(ref))) ..._trust(),
    if (vault.canSign) ...[
      ..._payments(vault),
      ..._changes(vault, held),
      ..._late(),
      ..._limit(vault),
      ..._relay(vault),
      ..._news(vault),
    ] else
      ..._linked(vault),
    ..._app(vault),
  ];

  List<DeskItem> _trust() => [
    if (ref.watch(clockTroubleProvider) case final trouble?)
      DeskItem(
        key: 'trouble',
        rank: DeskRank.trouble,
        title: kPaused,
        lines: ['${trouble.why} $kCancelStillWorks'],
        icon: DeskIcons.warn,
        tone: DeskTone.warn,
        open: () => context.push('/status'),
      ),
    if (ref.watch(hiddenActivityProvider) case final hidden?)
      DeskItem(
        key: 'hidden',
        rank: DeskRank.trouble,
        title: kMayHide,
        lines: [hidden],
        icon: DeskIcons.warn,
        tone: DeskTone.warn,
        open: () => context.push('/status'),
      ),
  ];

  String? _amount(rust.ProposalInfo p) => p.payments.isEmpty
      ? null
      : ref.watch(privacyModeProvider)
      ? fixedPrivacyMask(length: 3)
      : ZecAmount.fromZatoshi(p.totalZat).receipt.amountText;

  List<DeskItem> _payments(VaultState vault) {
    final proposals = ref.watch(proposalsProvider);
    final clock = ref.watch(chainClockProvider);
    final names = ref.watch(signerNamesProvider);
    final declines = ref.watch(declinesProvider);
    final height = vault.balance?.height;
    final me = vault.myKeyHex;
    final items = <DeskItem>[];
    for (final p in proposals.items) {
      final asks =
          !p.isAtTheOldAddress &&
          needsMyAction(p, height: height) &&
          !declines.pending.contains(p.id);
      if (!asks) continue;
      if (p.stage == rust.ProposalStage.open) {
        ref.watch(proposalReviewProvider(p.id));
      }
      final ready = p.stage == rust.ProposalStage.approved;
      final by = ready ? _positive(p.expiryHeight) : _askBy(p);
      final day = by == null || clock == null ? null : clock.day(by);
      items.add(
        DeskItem(
          key: 'p:${p.id}',
          title: askWho(p, me: me, names: names),
          amount: _amount(p),
          lines: ready || day == null
              ? askDetail(p, clock).split('\n')
              : [
                  ...askDetail(p, clock).split('\n').reversed,
                  'Approve by $day',
                ],
          detail: day == null
              ? rowLabel(p)
              : ready
              ? 'send by $day'
              : 'by $day',
          due: by,
          tileKey: p.author,
          asks: true,
          icon: DeskIcons.check,
          open: () => openProposal(context, p.id),
          act: ready ? 'Send now' : 'Review',
          runs: ready ? () => sendNow(context, ref, p) : null,
        ),
      );
    }
    final policy = ref.watch(policyProvider).value;
    for (final item in inProgress(
      proposals.items,
      clock: clock,
      policy: policy,
    )) {
      final p = item.proposalId == null
          ? null
          : proposals.byId(item.proposalId!);
      if (p == null) {
        final change = policy?.changes
            .where((c) => item.key == 'policy:${c.id}')
            .firstOrNull;
        items.add(
          DeskItem(
            key: item.key,
            title: item.title,
            lines: [item.detail],
            due: change?.approveByHeight ?? policy?.nextHeight,
            icon: kDeskLimit,
            open: () => context.push(
              change == null
                  ? '/spending-policy'
                  : '/spending-policy/change/${change.id}',
            ),
          ),
        );
        continue;
      }
      final cancels =
          !isOffline(deskFailure(ref)) &&
          paymentPage(
            paymentInputOf(ref, p),
          ).buttons.any((b) => b.act == PageAct.cancel && b.enabled);
      items.add(
        DeskItem(
          key: item.key,
          title: item.title,
          amount: _amount(p),
          lines: [item.detail],
          detail: p.stage != rust.ProposalStage.open
              ? null
              : _askBy(p) == null || clock == null
              ? rowLabel(p)
              : 'by ${clock.day(_askBy(p)!)}',
          due: switch (p.stage) {
            rust.ProposalStage.open => _askBy(p),
            _ => p.sendsAtHeight,
          },
          icon: deskIconFor(item.icon),
          share: p.stage == rust.ProposalStage.waiting ? item.ring : null,
          open: () => openProposal(context, p.id),
          other: cancels ? cancelLabel(p) : null,
          otherAct: cancels
              ? () => context.push('/proposal/${p.id}?cancel=1')
              : null,
        ),
      );
    }
    return items;
  }

  List<DeskItem> _changes(
    VaultState vault,
    rust_members.MemberChangeInfo? held,
  ) {
    final quiet = ref.watch(quietChangesProvider);
    final names = ref.watch(signerNamesProvider);
    final clock = ref.watch(chainClockProvider);
    final items = <DeskItem>[];
    for (final c in ref.watch(memberChangesProvider).changes) {
      final card = changeCard(changeInputOf(ref, c));
      if (card == null || c.stage == rust_members.MemberChangeStage.done) {
        continue;
      }
      final asks = asksNow(card, quiet);
      final moves = held?.id == c.id ? c.movesAtHeight : null;
      final by = moves ?? c.approveByHeight;
      final who = c.proposer == vault.myKeyHex
          ? null
          : '${memberLabel(c.proposer, me: vault.myKeyHex, names: names)} asked';
      items.add(
        DeskItem(
          key: 'change:${c.id}',
          title: asks ? card.detail : card.title,
          lines: [
            asks ? card.title : card.detail,
            if (asks) ?who,
            if (moves != null) '$kNoNewPayments.',
            if (moves == null && by != null && clock != null)
              'Approve by ${clock.day(by)}',
          ],
          detail: [
            asks ? card.title : card.detail,
            if (moves == null && by != null && clock != null)
              'by ${clock.day(by)}',
          ].join(' · '),
          due: by,
          tileKey: asks ? c.proposer : null,
          icon: DeskIcons.signers,
          asks: asks,
          share: moves == null || clock == null || clock.reached(moves)
              ? null
              : clock.share(moves - c.waitSecs.toInt() ~/ kBlockSeconds, moves),
          open: () => context.push('/signers/change/${c.id}'),
          act: asks ? 'Review' : null,
        ),
      );
    }
    final past = ref.watch(pastChangesProvider).value ?? const <PastChange>[];
    final latest = past.where((c) => !c.seen).firstOrNull;
    if (latest != null) {
      final actions = ref.read(memberChangeActionsProvider);
      items.add(
        DeskItem(
          key: 'switched',
          title: kSignersChanged,
          lines: [switchedBody(latest)],
          icon: DeskIcons.check,
          act: kShowNewAddress,
          runs: () async {
            unawaited(actions.seenSwitch());
            unawaited(context.push('/receive'));
          },
          other: 'Got it',
          otherAct: () => unawaited(actions.seenSwitch()),
        ),
      );
    }
    return items;
  }

  List<DeskItem> _late() => [
    for (final late in lateWithoutMove(
      ref.watch(memberChangesProvider).lateHere,
      ref.watch(proposalsProvider).items,
    ))
      if (late.movePayment case final asked?)
        DeskItem(
          key: 'late:${late.address}',
          title: lateTitle(late),
          lines: [lateBody(late)],
          icon: DeskIcons.received,
          open: () => openProposal(context, asked),
          act: 'Review',
        )
      else
        DeskItem(
          key: 'late:${late.address}',
          title: lateTitle(late),
          lines: [lateBody(late)],
          icon: late.isStuck ? DeskIcons.warn : DeskIcons.received,
          tone: late.isStuck ? DeskTone.warn : DeskTone.calm,
          act: !late.isStuck && late.canSign ? 'Move it here' : null,
          runs: !late.isStuck && late.canSign
              ? () => moveLateMoney(context, ref, late)
              : null,
        ),
  ];

  List<DeskItem> _limit(VaultState vault) => [
    for (final ask in policyAsks(
      ref.watch(policyProvider).value,
      me: vault.myKeyHex,
      names: ref.watch(signerNamesProvider),
    ))
      DeskItem(
        key: 'policy:${ask.change.id}',
        title: ask.who,
        lines: [
          ask.detail,
          if (_day(ask.change.approveByHeight) case final day?)
            'Approve by $day',
        ],
        detail: [
          ask.detail,
          if (_day(ask.change.approveByHeight) case final day?) 'by $day',
        ].join(' · '),
        due: ask.change.approveByHeight,
        tileKey: ask.change.author,
        asks: true,
        open: () => context.push('/spending-policy/change/${ask.change.id}'),
        act: 'Review',
      ),
  ];

  String? _day(int? height) {
    final clock = ref.watch(chainClockProvider);
    return height == null || clock == null ? null : clock.day(height);
  }

  List<DeskItem> _relay(VaultState vault) {
    final name =
        ref.watch(activeVaultNameProvider) ?? vault.summary?.name ?? '';
    final move = moveRequest(ref.watch(relayMoveProvider));
    return [
      if (move != null)
        DeskItem(
          key: 'move:${move.link}',
          title: moveTitle(move, name),
          lines: [
            if (!move.moved)
              '${memberLabel(move.moverHex, me: vault.myKeyHex, names: ref.watch(signerNamesProvider))} asked',
            moveDetail(move),
          ],
          tileKey: move.moverHex,
          asks: true,
          open: () => context.push(
            Uri(
              path: '/vault-server/follow',
              queryParameters: {'link': move.link},
            ).toString(),
          ),
          act: 'Move',
          runs: () => followRelay(
            context,
            ref,
            link: move.link,
            vaultName: name,
            host: move.host,
          ),
          other: move.moved ? null : 'Not now',
          otherAct: () =>
              ref.read(relayMoveProvider.notifier).notNow(move.link),
          quietOther: true,
        ),
      if (relayMoveNews(ref) case final news?)
        DeskItem(
          key: 'moving',
          title: news.title,
          lines: [news.body],
          icon: news.warning ? DeskIcons.warn : DeskIcons.server,
          tone: news.warning ? DeskTone.warn : DeskTone.calm,
          open: () => context.push('/vault-server'),
        ),
    ];
  }

  List<DeskItem> _news(VaultState vault) {
    final hide = ref.watch(privacyModeProvider);
    final funded = (vault.balance?.totalZat ?? BigInt.zero) > BigInt.zero;
    final quiet = isOffline(deskFailure(ref)) ? null : quietNewsOf(ref);
    final spell = quiet?.spell;
    return [
      for (final notice in cancelNotices(
        ref.watch(proposalsProvider).items,
        me: vault.myKeyHex,
        names: ref.watch(signerNamesProvider),
        seen: ref.watch(seenCancelsProvider),
      ))
        DeskItem(
          key: 'cancelled:${notice.proposalId}',
          title: notice.title,
          lines: hide ? const [] : [notice.body],
          icon: DeskIcons.cross,
          open: () {
            unawaited(
              ref
                  .read(seenCancelsProvider.notifier)
                  .markSeen(notice.proposalId),
            );
            openProposal(context, notice.proposalId);
          },
        ),
      if (quiet != null)
        DeskItem(
          key: 'quiet',
          title: quiet.title,
          lines: [quiet.body],
          icon: DeskIcons.signers,
          open: () => context.go('/signers'),
          other: spell == null ? null : 'Got it',
          otherAct: spell == null
              ? null
              : () => unawaited(
                  ref.read(quietSilenceProvider.notifier).putAway(spell),
                ),
        ),
      if (ref.watch(backupStatusProvider).value == false && funded)
        DeskItem(
          key: 'backup',
          title: kBackUpTitle,
          lines: [backUpBody],
          icon: DeskIcons.lock,
          tone: DeskTone.warn,
          open: () => context.push('/export'),
          act: 'Back up',
        ),
    ];
  }

  List<DeskItem> _linked(VaultState vault) {
    final clock = ref.watch(chainClockProvider);
    final names = ref.watch(signerNamesProvider);
    return [
      for (final p in ref.watch(proposalsProvider).items)
        if (linkedWaiting(p, height: vault.balance?.height))
          () {
            final waits = p.stage == rust.ProposalStage.waiting;
            final due = waits
                ? p.sendsAtHeight
                : p.stage == rust.ProposalStage.approved
                ? _positive(p.expiryHeight)
                : _askBy(p);
            final model = paymentPage(paymentInputOf(ref, p));
            final aside = linkedAside(p);
            return DeskItem(
              key: 'p:${p.id}',
              title: waits
                  ? model.nextTitle
                  : askWho(p, me: vault.myKeyHex, names: names),
              amount: _amount(p),
              lines: [
                payeeLine(p),
                ?aside,
                if (!waits && due != null && clock != null)
                  'Approve by ${clock.day(due)}',
              ],
              detail: aside,
              due: due,
              tileKey: waits ? null : p.author,
              share: waits ? model.ring : null,
              open: () => openProposal(context, p.id),
            );
          }(),
    ];
  }

  List<DeskItem> _app(VaultState vault) {
    final sending = ref
        .watch(proposalsProvider)
        .sends
        .values
        .any((s) => s.running);
    final update = ref.watch(desktopUpdateProvider);
    final card = vault.canSign
        ? desktopUpdateCard(update, sending: sending)
        : null;
    final stale = vault.canSign ? desktopStaleCard(update) : null;
    return [
      if (ref.watch(proposalsProvider.select((p) => p.newerVersionEntries)) > 0)
        const DeskItem(
          key: 'newer',
          title: kUpdateZafe,
          lines: [kUpdateZafeBody],
          icon: DeskIcons.warn,
          tone: DeskTone.warn,
        ),
      if (ref.watch(appUpdateProvider) == AppUpdateState.ready)
        DeskItem(
          key: 'restart',
          title: 'Update ready',
          lines: [
            sending
                ? 'Restarts after the payment is sent'
                : 'Restart Zafe to finish updating',
          ],
          icon: kDeskTurn,
          act: sending ? null : 'Restart',
          runs: sending
              ? null
              : () => ref.read(appUpdateProvider.notifier).restart(),
        ),
      if (stale != null)
        DeskItem(
          key: 'stale',
          title: stale.title,
          lines: [stale.memo],
          icon: kDeskTurn,
        ),
      if (card != null)
        DeskItem(
          key: 'update',
          title: card.title,
          lines: [card.memo],
          icon: kDeskTurn,
          act: card.action,
          runs: card.action == null
              ? null
              : () => ref.read(desktopUpdateProvider.notifier).act(),
        ),
      for (final n in ref.watch(appNoticesProvider))
        DeskItem(
          key: 'notice:${n.id}',
          title: n.title,
          lines: [n.body],
          icon: DeskIcons.check,
          other: 'Got it',
          otherAct: () => ref.read(appNoticesProvider.notifier).dismiss(n.id),
        ),
    ];
  }
}

int? _positive(int height) => height > 0 ? height : null;

int? _askBy(rust.ProposalInfo p) =>
    p.approveByHeight ?? _positive(p.expiryHeight);
