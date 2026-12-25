import '../../providers/member_changes_provider.dart';
import '../signers/change_model.dart';
import '../signers/change_screens.dart' show changeInputOf;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/detail_pane.dart';
import '../../core/config/network_config.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../rust/api/members.dart' show LateCoinsInfo;
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/privacy_mask.dart';
import '../../core/theme/app_theme.dart';
import '../../core/security/unlock_act.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/widgets/animated_keyed_column.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/quiet_changes_provider.dart';
import '../../providers/relay_move_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/payments.dart' as rust;
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_acts.dart';
import '../proposals/proposal_status.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/policy_provider.dart';
import 'home_model.dart';
import '../../providers/linked_computers_provider.dart';
import '../link/link_records.dart' show computerName;
import '../send/payment_link.dart' show LinkedDraft, PendingPaymentLink;

class Declines {
  const Declines({this.pending = const {}, this.failed = const {}});
  final Set<String> pending;
  final Map<String, String> failed;
}

class DeclinesNotifier extends Notifier<Declines> {
  @override
  Declines build() => const Declines();

  Future<void> decline(String id) async {
    state = Declines(
      pending: {...state.pending, id},
      failed: {...state.failed}..remove(id),
    );
    String? error;
    try {
      await ref.read(proposalsProvider.notifier).reject(id);
    } catch (e) {
      error = zafeErrorMessage(e, fallback: 'Couldn\'t decline. Try again.');
    }
    state = Declines(
      pending: {...state.pending}..remove(id),
      failed: {...state.failed, id: ?error},
    );
  }
}

final declinesProvider = NotifierProvider<DeclinesNotifier, Declines>(
  DeclinesNotifier.new,
);

bool asksNow(ChangeCard card, Set<String> quiet) =>
    card.needsMe && !card.follows && !quiet.contains(card.moment);

Future<void> sendNow(
  BuildContext context,
  WidgetRef ref,
  rust.ProposalInfo payment,
) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Send this payment',
    action: 'Send',
    act: sendAct(payment, clock: ref.read(chainClockProvider)),
  )) {
    return;
  }
  if (context.mounted) {
    unawaited(context.push('/proposal/${payment.id}/send'));
  }
}

Future<bool> followRelay(
  BuildContext context,
  WidgetRef ref, {
  required String link,
  required String vaultName,
  required String host,
}) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Move $vaultName to $host',
    action: 'Move',
    act: UnlockAct(title: 'Move $vaultName to $host', line: kFundsStay),
  )) {
    return false;
  }
  await ref.read(relayMoveProvider.notifier).follow(link);
  return true;
}

const kFundsStay = 'Your funds don\'t move.';

String moveDetail(MoveRequest move) => move.moved
    ? 'Move to continue · your funds don\'t move'
    : '${move.arrived} of ${move.members} moved · your funds don\'t move';

String moveTitle(MoveRequest move, String vaultName) => move.moved
    ? '$vaultName moved to ${move.host}'
    : 'Move $vaultName to ${move.host}';

Future<void> moveLateMoney(
  BuildContext context,
  WidgetRef ref,
  LateCoinsInfo late,
) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Move this money to the vault',
    action: 'Move',
    act: UnlockAct(
      title: 'Move this money to the vault',
      amount: ZecAmount.fromZatoshi(late.amountZat).receipt.amountText,
      line: lateBody(late),
    ),
  )) {
    return;
  }
  final payments = await ref.read(memberChangeActionsProvider).moveLate();
  if (context.mounted && payments.isNotEmpty) {
    openProposal(context, payments.first);
  }
}

class NeedsYou extends ConsumerStatefulWidget {
  const NeedsYou({super.key, this.height, this.isQuiet = false});
  final int? height;
  final bool isQuiet;

  static const stackFrom = 3;

  @override
  ConsumerState<NeedsYou> createState() => _NeedsYouState();
}

class _NeedsYouState extends ConsumerState<NeedsYou> {
  bool _open = false;

  bool _following = false;
  String? _followError;

  Future<void> _follow(String link, String vaultName, String host) async {
    if (_following) return;
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Move $vaultName to $host',
      action: 'Move',
    )) {
      return;
    }
    setState(() {
      _following = true;
      _followError = null;
    });
    try {
      await ref.read(relayMoveProvider.notifier).follow(link);
    } catch (e) {
      if (mounted) {
        setState(
          () => _followError = zafeErrorMessage(
            e,
            fallback: 'Couldn\'t move. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _following = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final mine = ref.watch(vaultProvider).myKeyHex;
    if (ref.watch(memberChangesProvider).changes.any((c) => hasLeft(c, mine))) {
      return const SizedBox(width: double.infinity);
    }
    final height = widget.height;
    final isQuiet = widget.isQuiet;
    final colors = context.colors;
    final proposals = ref.watch(proposalsProvider);
    final me = ref.watch(vaultProvider).myKeyHex;
    final names = ref.watch(signerNamesProvider);
    final hide = ref.watch(privacyModeProvider);
    final declines = ref.watch(declinesProvider);
    final vaultName =
        ref.watch(activeVaultNameProvider) ??
        ref.watch(vaultProvider.select((v) => v.summary?.name)) ??
        '';
    final changes = ref.watch(memberChangesProvider);
    final quiet = ref.watch(quietChangesProvider);
    final move = moveRequest(ref.watch(relayMoveProvider));
    final now = DateTime.now();
    final linkRecords = ref.watch(linkedComputersProvider).records;
    final myComputers = linkRecords.where((r) => r.linked).toList();
    final drafts = [
      for (final d in ref.watch(linkDraftsProvider))
        if (draftLive(d, now)) d,
    ];
    final lateHere = lateWithoutMove(changes.lateHere, proposals.items);
    final waiting =
        (move == null ? 0 : 1) +
        drafts.length +
        proposals.items
            .where(
              (p) =>
                  !p.isAtTheOldAddress &&
                  needsMyAction(p, height: height) &&
                  !declines.pending.contains(p.id),
            )
            .length +
        policyAsks(
          ref.watch(policyProvider).value,
          me: me,
          names: names,
        ).length +
        changes.changes
            .map((c) => changeCard(changeInputOf(ref, c)))
            .where((card) => card != null && asksNow(card, quiet))
            .length +
        lateHere
            .where((l) => !l.isStuck && (l.canSign || l.movePayment != null))
            .length;
    final stacks = waiting >= NeedsYou.stackFrom;
    if (!stacks && _open) _open = false;
    var first = true;
    VoidCallback tap(VoidCallback open) {
      final collapsedTop = first && stacks && !_open;
      first = false;
      if (collapsedTop) return () => setState(() => _open = true);
      return () {
        if (_open) setState(() => _open = false);
        open();
      };
    }

    final changeCards = [
      for (final c in changes.changes) ?changeCard(changeInputOf(ref, c)),
    ];
    final clock = ref.watch(chainClockProvider);
    final asks = policyAsks(
      ref.watch(policyProvider).value,
      me: me,
      names: names,
    );
    final cards = <Widget>[
      for (final d in drafts)
        () {
          final request = rust.parsePaymentRequest(
            networkName: kZafeNetwork,
            text: d.uri,
          );
          final payments = request.problem.isEmpty
              ? request.payments
              : const <rust.ScannedPayment>[];
          final total = payments.fold(
            BigInt.zero,
            (sum, p) => sum + p.amountZat,
          );
          final device = myComputers
              .where((r) => r.reader == d.readerHex)
              .firstOrNull
              ?.device;
          final from = myComputers.length > 1
              ? 'From your ${computerName(device)}'
              : 'From your computer';
          final first = payments.firstOrNull;
          final base = first == null
              ? 'This draft can\'t be paid'
              : payments.length > 1
              ? 'To ${payments.length} recipients'
              : first.memo.isNotEmpty
              ? first.memo
              : 'To ${compactAddress(first.address)}';
          void review() => context.push(
            '/payment-request',
            extra: PendingPaymentLink(
              d.uri,
              now,
              draft: LinkedDraft(
                cursor: d.cursor,
                vaultId: ref.read(vaultProvider).activeId!,
                expiresAt: DateTime.fromMillisecondsSinceEpoch(
                  d.expiresAt.toInt() * 1000,
                ),
                from: from,
              ),
            ),
          );
          return RequestCard(
            key: ValueKey('draft:${d.cursor}'),
            tileKey: me ?? '',
            who: from,
            amount: payments.isEmpty
                ? null
                : hide
                ? fixedPrivacyMask(length: 3)
                : ZecAmount.fromZatoshi(total).listed.amountText,
            detail: '$base · ${draftExpiresIn(d, now)}',
            action: 'Review',
            isQuiet: isQuiet,
            onTap: tap(review),
            onAction: review,
            onDecline: () => unawaited(
              ref
                  .read(linkDraftsProvider.notifier)
                  .clear(d.cursor)
                  .catchError((Object _) {}),
            ),
            declineLabel: 'Discard',
          );
        }(),
      for (final p in proposals.items)
        if (!p.isAtTheOldAddress &&
            needsMyAction(p, height: height) &&
            !declines.pending.contains(p.id))
          RequestCard(
            key: ValueKey('p:${p.id}'),
            tileKey: p.author,
            who: askWho(p, me: me, names: names),
            amount: p.payments.isEmpty
                ? null
                : hide
                ? fixedPrivacyMask(length: 3)
                : ZecAmount.fromZatoshi(p.totalZat).listed.amountText,
            detail: askDetail(p, clock),
            onTap: tap(() => openProposal(context, p.id)),
            action: p.stage == rust.ProposalStage.approved
                ? 'Send now'
                : 'Review',
            isQuiet: isQuiet,
            onAction: p.stage == rust.ProposalStage.approved
                ? () => sendNow(context, ref, p)
                : () => openProposal(context, p.id),
          ),
      for (final card in changeCards)
        if (asksNow(card, quiet))
          RequestCard(
            key: ValueKey('change:${card.id}'),
            tileKey: changes.byId(card.id)!.proposer,
            who: card.detail,
            detail: card.title,
            action: 'Review',
            isQuiet: isQuiet,
            onTap: tap(() => context.push('/signers/change/${card.id}')),
            onAction: () => context.push('/signers/change/${card.id}'),
          ),
      for (final late in lateHere)
        if (!late.isStuck && (late.canSign || late.movePayment != null))
          _LateCard(key: ValueKey('late:${late.address}'), late: late),
      for (final ask in asks)
        RequestCard(
          key: ValueKey('policy:${ask.change.id}'),
          tileKey: ask.change.author,
          who: ask.who,
          detail: ask.detail,
          action: 'Review',
          isQuiet: isQuiet,
          onTap: tap(
            () => context.push('/spending-policy/change/${ask.change.id}'),
          ),
          onAction: () =>
              context.push('/spending-policy/change/${ask.change.id}'),
        ),
      if (move != null)
        RequestCard(
          key: ValueKey('move:${move.link}'),
          tileKey: move.moverHex,
          who: moveTitle(move, vaultName),
          by: move.moved
              ? null
              : '${memberLabel(move.moverHex, me: me, names: names)} asked',
          detail: moveDetail(move),
          action: _following ? 'Moving...' : 'Move',
          onTap: tap(
            () => context.push(
              Uri(
                path: '/vault-server/follow',
                queryParameters: {'link': move.link},
              ).toString(),
            ),
          ),
          onAction: () => _follow(move.link, vaultName, move.host),
          onDecline: move.moved
              ? null
              : () => ref.read(relayMoveProvider.notifier).notNow(move.link),
          declineLabel: 'Not now',
          error: _followError,
        ),
    ];
    return AnimatedSize(
      duration: AnimatedKeyedColumn.duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: cards.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Needs you',
                          style: AppTypography.labelLarge.copyWith(
                            color: colors.text.brand,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (stacks && !_open)
                        Text(
                          '${cards.length} waiting',
                          style: AppTypography.labelMedium.copyWith(
                            color: colors.text.secondary,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s),
                  if (stacks)
                    _FanStack(
                      open: _open,
                      cards: cards,
                      onOpen: () => setState(() => _open = true),
                    )
                  else
                    AnimatedKeyedColumn(spacing: AppSpacing.s, children: cards),
                ],
              ),
            ),
    );
  }
}

class _FanStack extends StatefulWidget {
  const _FanStack({
    required this.open,
    required this.cards,
    required this.onOpen,
  });
  final bool open;
  final List<Widget> cards;

  final VoidCallback onOpen;

  @override
  State<_FanStack> createState() => _FanStackState();
}

class _FanStackState extends State<_FanStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: widget.open ? 1 : 0,
  );
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  static const _edge = 8.0;

  @override
  void didUpdateWidget(_FanStack old) {
    super.didUpdateWidget(old);
    if (widget.open != old.open) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _c.value = widget.open ? 1 : 0;
      } else if (widget.open) {
        _c.forward();
      } else {
        _c.reverse();
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final edges = (widget.cards.length - 1).clamp(0, 2);
    Widget edge(int i) => Container(
      height: 24,
      margin: EdgeInsets.symmetric(horizontal: AppSpacing.s * (i + 1)),
      decoration: BoxDecoration(
        color: colors.background.ground.withValues(alpha: i == 0 ? 0.7 : 0.4),
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
    );
    return AnimatedBuilder(
      animation: _t,
      builder: (context, _) {
        final t = _t.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                if (t < 1)
                  for (var i = edges - 1; i >= 0; i--)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: (edges - 1 - i) * _edge * (1 - t),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onOpen,
                        child: Opacity(opacity: 1 - t, child: edge(i)),
                      ),
                    ),
                Padding(
                  padding: EdgeInsets.only(bottom: _edge * edges * (1 - t)),
                  child: widget.cards.first,
                ),
              ],
            ),
            for (final card in widget.cards.skip(1))
              IgnorePointer(
                ignoring: t < 1,
                child: Padding(
                  padding: EdgeInsets.only(top: AppSpacing.s * t),
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: t,
                      child: Opacity(
                        opacity: t,
                        child: Transform.translate(
                          offset: Offset(0, -24 * (1 - t)),
                          child: card,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class RequestCard extends StatelessWidget {
  const RequestCard({
    super.key,
    required this.tileKey,
    required this.who,
    this.by,
    this.amount,
    required this.detail,
    required this.action,
    required this.onTap,
    this.onAction,
    this.onDecline,
    this.declineLabel = 'Decline',
    this.error,
    this.isQuiet = false,
  });

  final bool isQuiet;

  final String tileKey;

  final String who;

  final String? by;

  final String? amount;
  final String detail;
  final String action;
  final VoidCallback onTap;
  final VoidCallback? onAction;

  final VoidCallback? onDecline;
  final String declineLabel;

  final String? error;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final strong = AppTypography.labelLarge.copyWith(
      color: colors.text.accent,
      fontWeight: FontWeight.w600,
    );
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.all(AppSpacing.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTappable(
            onTap: onTap,
            semanticsLabel:
                '${amount == null ? '' : '$amount. '}$who. ${by == null ? '' : '$by. '}$detail',
            child: Row(
              children: [
                SignerTile(keyHex: tileKey, size: 40),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (amount == null)
                        Text(who, style: strong)
                      else
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: amount),
                              TextSpan(
                                text: ' $kZcashDefaultCurrencyTicker',
                                style: AppTypography.amountTicker.copyWith(
                                  color: colors.text.value,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.amount.copyWith(
                            color: colors.text.accent,
                          ),
                        ),
                      const SizedBox(height: 2),
                      for (final line in [if (amount != null) who, ?by])
                        Text(
                          line,
                          style: AppTypography.bodySmall.copyWith(
                            color: colors.text.secondary,
                          ),
                        ),
                      Text(
                        detail,
                        maxLines: large ? 6 : 3,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodySmall.copyWith(
                          color: colors.text.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          Row(
            children: [
              if (onDecline != null) ...[
                Expanded(
                  child: AppButton(
                    expand: true,
                    variant: AppButtonVariant.ghost,
                    size: AppButtonSize.medium,
                    growWithContent: large,
                    onPressed: onDecline,
                    child: Text(declineLabel),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              Expanded(
                child: AppButton(
                  expand: true,
                  size: AppButtonSize.medium,
                  growWithContent: large,
                  variant: isQuiet
                      ? AppButtonVariant.secondary
                      : AppButtonVariant.primary,
                  enabledBackgroundColor: isQuiet
                      ? null
                      : colors.background.brandAlpha,
                  enabledLabelColor: isQuiet ? null : colors.text.brand,
                  enabledBorderColor: isQuiet ? null : const Color(0x00000000),
                  onPressed: onAction ?? onTap,
                  child: Text(action),
                ),
              ),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              error!,
              textAlign: TextAlign.center,
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.destructive,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class MoveRequest {
  const MoveRequest({
    required this.link,
    required this.host,
    required this.moverHex,
    required this.arrived,
    required this.members,
    required this.moved,
  });

  final String link;
  final String host;
  final String moverHex;
  final int arrived;
  final int members;

  final bool moved;
}

MoveRequest? moveRequest(RelayMoveView view) {
  final status = view.status;
  if (status != null && status.movedElsewhere) {
    return MoveRequest(
      link: status.link,
      host: status.host,
      moverHex: status.moverHex,
      arrived: status.arrived.length,
      members: status.members,
      moved: true,
    );
  }
  final n = view.card;
  if (n == null || view.twoMoves) return null;
  return MoveRequest(
    link: n.link,
    host: n.host,
    moverHex: n.moverHex,
    arrived: n.arrived,
    members: n.members,
    moved: n.moved,
  );
}

class _LateCard extends ConsumerStatefulWidget {
  const _LateCard({super.key, required this.late});
  final LateCoinsInfo late;

  @override
  ConsumerState<_LateCard> createState() => _LateCardState();
}

class _LateCardState extends ConsumerState<_LateCard> {
  bool _busy = false;
  String? _error;

  Future<void> _move() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await moveLateMoney(context, ref, widget.late);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = zafeErrorMessage(e, fallback: 'Couldn\'t move it.'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final late = widget.late;
    final asked = late.movePayment;
    return RequestCard(
      tileKey: ref.watch(vaultProvider).myKeyHex ?? '',
      who: lateTitle(late),
      detail: lateBody(late),
      action: asked != null
          ? 'Review'
          : _busy
          ? 'Moving…'
          : 'Move it here',
      onTap: asked == null
          ? () => unawaited(_move())
          : () => openProposal(context, asked),
      onAction: asked != null
          ? () => openProposal(context, asked)
          : _busy
          ? null
          : () => unawaited(_move()),
      error: _error,
    );
  }
}
