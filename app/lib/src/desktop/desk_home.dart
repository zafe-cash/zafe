import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/config/network_config.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/feedback/app_haptics.dart';
import '../core/formatting/chain_day.dart';
import '../core/formatting/member_label.dart';
import '../core/formatting/zec_amount.dart';
import '../core/layout/detail_pane.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/theme/app_theme.dart';
import '../features/backup/backup_prompt_screen.dart' show backupStatusProvider;
import '../features/home/home_model.dart';
import '../features/home/home_screen.dart' show CountUp, isOffline;
import '../features/home/needs_you.dart';
import '../features/home/server_trust.dart';
import '../features/home/unapproved_spend.dart';
import '../features/payments/payment_input.dart';
import '../features/payments/payment_page_model.dart';
import '../features/payments/unapproved_words.dart';
import '../features/proposals/activity_feed.dart';
import '../features/proposals/proposal_status.dart';
import '../features/relay_move/relay_move_screen.dart' show relayMoveNews;
import '../features/signers/change_model.dart';
import '../features/signers/change_screens.dart'
    show
        ChangeWatch,
        LeftCard,
        MovedCard,
        changeInputOf,
        kShowNewAddress,
        kSignersChanged,
        switchedBody;
import '../features/signers/join_change_screen.dart'
    show JoinBackupCard, JoinWaitingCard, notASignerYet;
import '../providers/app_notices_provider.dart';
import '../providers/chain_clock_provider.dart';
import '../providers/member_changes_provider.dart';
import '../providers/member_names_provider.dart';
import '../providers/policy_provider.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/quiet_changes_provider.dart';
import '../providers/quiet_silence_provider.dart';
import '../providers/received_provider.dart';
import '../providers/relay_move_provider.dart';
import '../providers/seen_cancels_provider.dart';
import '../providers/sent_before_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import '../providers/zec_price_provider.dart';
import '../rust/api/members.dart' as rust_members;
import '../rust/api/vault_ops.dart' as rust;
import '../services/desktop_update.dart';
import 'desk_dial.dart';
import 'desk_rows.dart';
import 'desk_scene.dart';
import 'desk_waiting.dart';
import 'desktop_dialog.dart' show showDeskConfirm;
import 'desktop_frame.dart' show deskFailure;
import 'desktop_kit.dart';

part 'desk_home_items.dart';

const kNothingWaits = 'Nothing waits for you';

class DeskHome extends ConsumerStatefulWidget {
  const DeskHome({super.key});

  @override
  ConsumerState<DeskHome> createState() => _DeskHomeState();
}

class _DeskHomeState extends ConsumerState<DeskHome> {
  final _busy = <String>{};
  final _errors = <String, String>{};
  bool _all = false;
  String? _askedUpdate;
  final _stops = <String, FocusNode>{};
  List<String> _order = const [];

  @override
  void dispose() {
    for (final node in _stops.values) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _stop(String key, Widget child) => Focus(
    focusNode: _stops.putIfAbsent(key, FocusNode.new),
    canRequestFocus: false,
    skipTraversal: true,
    child: child,
  );

  KeyEventResult _move(FocusNode node, KeyEvent event) {
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (step == 0 || event is KeyUpEvent) return KeyEventResult.ignored;
    final stops = [
      for (final key in _order)
        if (_stops[key] case final stop?)
          if (stop.context != null && stop.traversalDescendants.isNotEmpty)
            stop,
    ];
    if (stops.isEmpty) return KeyEventResult.ignored;
    final at = stops.indexWhere((s) => s.hasFocus);
    final to = at < 0
        ? (step > 0 ? 0 : stops.length - 1)
        : (at + step).clamp(0, stops.length - 1);
    final target = stops[to].traversalDescendants.last..requestFocus();
    if (target.context case final context?) {
      unawaited(
        Scrollable.ensureVisible(
          context,
          alignmentPolicy: step > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    }
    return KeyEventResult.handled;
  }

  void _askForUpdate(DesktopUpdate update, bool sending) {
    final version = update.offer?.version;
    if (!update.mandatory ||
        version == null ||
        sending ||
        update.phase != DesktopUpdatePhase.available ||
        _askedUpdate == version) {
      return;
    }
    final card = desktopUpdateCard(update, sending: false);
    final action = card?.action;
    if (card == null || action == null) return;
    _askedUpdate = version;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final ok = await showDeskConfirm(
        context,
        title: card.title,
        body: update.relayRequires
            ? 'Your vault\'s server needs a newer Zafe.'
            : 'This update is required.',
        confirmLabel: action,
        cancelLabel: 'Later',
        destructive: false,
      );
      if (ok) unawaited(ref.read(desktopUpdateProvider.notifier).act());
    });
  }

  Future<void> _run(DeskItem item) async {
    final runs = item.runs;
    if (runs == null || !_busy.add(item.key)) return;
    setState(() => _errors.remove(item.key));
    try {
      await runs();
    } catch (e) {
      if (mounted) {
        setState(
          () => _errors[item.key] = zafeErrorMessage(
            e,
            fallback: 'That didn\'t work. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(item.key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(vaultProvider);
    if (vault.summary == null) return const SizedBox.shrink();
    final sending = ref
        .watch(proposalsProvider)
        .sends
        .values
        .any((s) => s.running);
    if (vault.canSign) {
      _askForUpdate(ref.watch(desktopUpdateProvider), sending);
    }
    final changes = ref.watch(memberChangesProvider);
    final held = heldBy(changes.changes);
    final over = held?.stage == rust_members.MemberChangeStage.done;
    final left = over && held?.action == rust_members.MemberChangeAction.left
        ? held
        : null;
    final moved = over && left == null ? held : null;
    final notYet = notASignerYet(ref);
    final items = soonestFirst(_items(vault, held: over ? null : held));
    final lead = left != null
        ? LeftCard(change: left)
        : notYet
        ? const Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [JoinWaitingCard(), JoinBackupCard()],
          )
        : moved != null
        ? MovedCard(change: moved)
        : null;
    final urgent = items.firstOrNull?.order == DeskRank.urgent;
    final next = lead == null || urgent ? items.firstOrNull : null;
    final rest = next == null ? items : items.skip(1).toList();
    final height = MediaQuery.sizeOf(context).height;
    final most = height < kDeskShort
        ? 3
        : height < 860
        ? 4
        : 6;
    final (rows, hidden) = _all ? (rest, false) : rowsThatFit(rest, most);
    final showsMoney = left == null && !notYet;
    final short = deskIsShort(context);
    _order = [
      if (next != null) next.key,
      if (lead != null) 'lead',
      for (final item in rows) item.key,
      if (hidden) 'all',
    ];
    final scene = DeskVaultScene(
      top: showsMoney ? _Balance(moved: moved) : null,
      foot: showsMoney
          ? _Foot(
              lines: short && hidden
                  ? 0
                  : short || rows.length > 2
                  ? 1
                  : 3,
              held: held,
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ChangeWatch(),
          if (next != null) _stop(next.key, _card(next)),
          if (lead != null) ...[
            if (next != null) const SizedBox(height: 10),
            _stop('lead', lead),
          ],
          if (next == null && lead == null)
            Semantics(
              header: true,
              child: Text(
                kNothingWaits,
                style: DesktopType.wordsTitle.copyWith(
                  color: context.desk.hero.text,
                ),
              ),
            ),
          if (rows.isNotEmpty) const SizedBox(height: 4),
          for (final item in rows) _stop(item.key, _row(item)),
          if (hidden)
            _stop(
              'all',
              DeskNextRow(
                title: 'See all',
                icon: DeskIcons.activity,
                onOpen: () => setState(() => _all = true),
              ),
            ),
        ],
      ),
    );
    return Focus(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: _move,
      child: scene,
    );
  }

  Widget _card(DeskItem item) {
    final act = item.act;
    final other = item.other;
    return DeskNextCard(
      key: ValueKey(item.key),
      title: item.title,
      amount: item.amount,
      lines: item.lines,
      tileKey: item.tileKey,
      icon: item.icon,
      tone: item.tone,
      share: item.share,
      asks: item.asks,
      onOpen: item.open,
      error: _errors[item.key],
      actions: [
        if (other != null)
          DeskButton(
            label: other,
            kind: item.quietOther
                ? DeskButtonKind.ghost
                : DeskButtonKind.secondary,
            onPressed: item.otherAct,
          ),
        if (act != null)
          DeskButton(
            label: act,
            busy: _busy.contains(item.key),
            onPressed: item.runs == null
                ? item.open
                : () => unawaited(_run(item)),
          ),
      ],
    );
  }

  Widget _row(DeskItem item) {
    final runs = item.runs;
    final other = item.other;
    final acts = item.open == null && runs != null;
    return DeskNextRow(
      key: ValueKey(item.key),
      title: item.title,
      amount: item.amount == null
          ? null
          : '${item.amount} $kZcashDefaultCurrencyTicker',
      detail: _errors[item.key] ?? item.detail ?? item.lines.join(' '),
      icon: item.icon,
      asks: item.asks,
      onOpen: item.open,
      action: acts ? item.act : other,
      onAction: acts ? () => unawaited(_run(item)) : item.otherAct,
    );
  }
}

rust_members.MemberChangeInfo? heldBy(
  List<rust_members.MemberChangeInfo> changes,
) {
  rust_members.MemberChangeInfo? held;
  for (final c in changes) {
    if (changeHoldsPayments(c) &&
        (held == null || c.stage == rust_members.MemberChangeStage.done)) {
      held = c;
    }
  }
  return held;
}

class _Balance extends ConsumerWidget {
  const _Balance({this.moved});

  final rust_members.MemberChangeInfo? moved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.desk.hero;
    final vault = ref.watch(vaultProvider);
    final hide = ref.watch(privacyModeProvider);
    final balance = vault.balance;
    final change = moved;
    final movedZat = change != null && change.movingZat > BigInt.zero
        ? change.movingZat
        : null;
    final total = movedZat ?? balance?.totalZat;
    final fiat = total == null || hide
        ? null
        : fiatText(total, ref.watch(zecPriceProvider));
    final held = hide ? null : heldLine(balance);
    final lines = [?held, ?fiat];
    final short = deskIsShort(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                movedZat == null ? kVaultBalance : kAtNewAddress,
                style: DesktopType.bodyMedium.copyWith(color: h.labelText),
              ),
            ),
            const SizedBox(width: 4),
            DeskHover(
              semanticsLabel: hide ? 'Show balance' : 'Hide balance',
              ring: h.text,
              radius: 8,
              onTap: () {
                AppHaptics.privacyToggle();
                ref.read(privacyModeProvider.notifier).toggle();
              },
              builder: (context, hover) => Padding(
                padding: const EdgeInsets.all(6),
                child: DeskIcon(
                  hide ? DeskIcons.eyeOff : DeskIcons.eye,
                  size: 16,
                  color: hover ? h.text : h.signersText,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: short ? 0 : 6),
        CountUp(
          value: total,
          builder: (shown) {
            final amount = shown == null
                ? '—'
                : hide
                ? fixedPrivacyMask()
                : ZecAmount.fromZatoshi(shown).balance.amountText;
            return Semantics(
              label: hide
                  ? 'Balance hidden'
                  : 'Balance $amount $kZcashDefaultCurrencyTicker',
              child: ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Zec(
                    amount: amount,
                    style: short
                        ? DesktopType.composerAmount
                        : DesktopType.balance,
                    tickerStyle: short
                        ? DesktopType.composerTicker
                        : DesktopType.balanceTicker,
                    color: h.text,
                    tickerColor: h.ticker,
                  ),
                ),
              ),
            );
          },
        ),
        if (lines.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: short ? 2 : 6),
            child: Text(
              lines.join(' · '),
              style: DesktopType.body.copyWith(color: h.fiatText),
            ),
          ),
      ],
    );
  }
}

class _Foot extends ConsumerWidget {
  const _Foot({required this.lines, required this.held});

  final int lines;
  final rust_members.MemberChangeInfo? held;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultProvider);
    final empty = vault.balance?.totalZat == BigInt.zero && held == null;
    final trouble = ref.watch(clockTroubleProvider);
    final offline = isOffline(deskFailure(ref));
    final off = held != null || trouble != null || offline;
    final reason = held != null
        ? held!.stage == rust_members.MemberChangeStage.done
              ? null
              : kNoNewPayments
        : trouble != null
        ? kPaused
        : null;
    final h = context.desk.hero;
    final canSign = vault.canSign;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kDeskColumn),
          child: _Recent(lines: lines),
        ),
        SizedBox(height: deskIsShort(context) ? 8 : 12),
        if (reason != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '$reason.',
              style: DesktopType.body.copyWith(color: h.signersText),
            ),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (empty && canSign)
              DeskButton(
                label: kReceiveFirst,
                kind: DeskButtonKind.onHero,
                height: 44,
                leading: DeskIcons.received,
                onPressed: () => context.push('/receive'),
              )
            else ...[
              DeskButton(
                label: canSign ? 'New payment' : 'Draft a payment',
                kind: off ? DeskButtonKind.onHeroGhost : DeskButtonKind.onHero,
                height: 44,
                leading: DeskIcons.plus,
                keycap: off ? null : deskKeys('N'),
                onPressed: off ? null : () => context.push('/send'),
              ),
              DeskButton(
                label: 'Receive',
                kind: DeskButtonKind.onHeroGhost,
                height: 44,
                leading: DeskIcons.received,
                onPressed: () => context.push('/receive'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _Recent extends ConsumerWidget {
  const _Recent({required this.lines});

  final int lines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.desk.hero;
    final vault = ref.watch(vaultProvider);
    final proposals = ref.watch(proposalsProvider);
    final clock = ref.watch(chainClockProvider);
    final names = ref.watch(signerNamesProvider);
    final hide = ref.watch(privacyModeProvider);
    final me = vault.myKeyHex;
    final height = vault.balance?.height;
    final items = withChanges(
      past: ref.watch(pastChangesProvider).value ?? const [],
      withLapsed(
        mergeActivity(
          [
            for (final p in proposals.items)
              if (vault.canSign
                  ? inRecent(p, clock)
                  : !linkedWaiting(p, height: height))
                p,
          ],
          ref.watch(receivedProvider).items,
          before: activityBefore(
            ref.watch(sentBeforeProvider),
            proposals.items,
            clock: clock,
          ),
        ),
        ref.watch(policyProvider).value,
      ),
      ref.watch(memberChangesProvider).changes,
    ).take(lines == 0 ? 1 : lines).toList();
    final quiet = DesktopType.body.copyWith(color: h.signersText);
    if (items.isEmpty) {
      return Text(
        proposals.loaded ? 'No activity yet' : 'Loading activity...',
        style: quiet,
      );
    }
    return Transform.translate(
      offset: const Offset(-6, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: DeskTextAction(
              label: 'Recent activity',
              semanticsLabel: 'See all activity',
              color: h.text,
              ring: h.text,
              onTap: () => context.go('/activity'),
            ),
          ),
          for (final item in items.take(lines))
            DeskHover(
              ring: h.text,
              radius: 6,
              onTap: () => openActivity(context, item),
              builder: (context, hover) => Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
                child: Text(
                  [
                    activityTitle(item, me: me, names: names, clock: clock),
                    if (_amountOf(item) case final zat?)
                      hide
                          ? fixedPrivacyMask(length: 3)
                          : '${ZecAmount.fromZatoshi(zat).receipt.amountText} $kZcashDefaultCurrencyTicker',
                    if (item.time case final at?) momentOf(at),
                  ].join(' · '),
                  style: quiet.copyWith(
                    color: hover ? h.text : null,
                    decoration: hover ? TextDecoration.underline : null,
                    decorationColor: h.text,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

BigInt? _amountOf(ActivityItem item) => switch (item) {
  ProposalActivity(:final proposal) when proposal.payments.isNotEmpty =>
    proposal.totalZat,
  PastPaymentActivity(:final past) when past.proposal.payments.isNotEmpty =>
    past.proposal.totalZat,
  UnloggedActivity(:final spend) => spend.leftZat,
  ReceivedActivity(:final received) => received.amountZat,
  _ => null,
};
