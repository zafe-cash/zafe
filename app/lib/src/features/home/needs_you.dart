import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/detail_pane.dart';
import '../../core/config/network_config.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/privacy_mask.dart';
import '../../core/theme/app_theme.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/widgets/animated_keyed_column.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_confirm.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/relay_move_provider.dart';
import '../../providers/seat_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/proposals.dart' as rust;
import '../proposals/proposal_status.dart';
import '../signers/keep_seat.dart';
import 'seat_elsewhere.dart';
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

class NeedsYou extends ConsumerStatefulWidget {
  const NeedsYou({super.key, this.height});
  final int? height;

  static const stackFrom = 3;

  @override
  ConsumerState<NeedsYou> createState() => _NeedsYouState();

  static Future<void> _send(
    BuildContext context,
    WidgetRef ref,
    String id,
  ) async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Send this payment',
      action: 'Send',
    )) {
      return;
    }
    if (context.mounted) unawaited(context.push('/proposal/$id/send'));
  }

  static String _detail(rust.ProposalInfo p, int? height) {
    final payment = p.payments.isEmpty ? null : p.payments.first;
    final base = payment == null
        ? 'Back to the vault'
        : p.payments.length > 1
        ? 'To ${p.payments.length} recipients'
        : payment.memo.isNotEmpty
        ? payment.memo
        : 'To ${compactAddress(payment.address)}';
    if (height == null || p.expiryHeight <= 0) return base;
    final secs = blocksToSeconds(height, p.expiryHeight);
    return secs > 0 && secs < 86400
        ? '$base · expires in ${expiresIn(p, height)}'
        : base;
  }
}

class _NeedsYouState extends ConsumerState<NeedsYou> {
  bool _open = false;

  bool _following = false;
  String? _followError;

  bool _keeping = false;
  String? _keepError;

  bool _usingHere = false;
  String? _seatError;

  Future<void> _useHere() async {
    if (_usingHere) return;
    setState(() {
      _usingHere = true;
      _seatError = null;
    });
    final error = await useThisDeviceTapped(context, ref);
    if (mounted) {
      setState(() {
        _usingHere = false;
        _seatError = error;
      });
    }
  }

  Future<void> _explainSeat(SeatCopy copy) async {
    final use = await showAppConfirm(
      context,
      title: copy.who,
      body: '${copy.memo} ${copy.meta}',
      confirmLabel: useThisDeviceLabel,
      cancelLabel: 'Not now',
      destructive: false,
    );
    if (use && mounted) await _useHere();
  }

  Future<void> _keep() async {
    if (_keeping) return;
    setState(() {
      _keeping = true;
      _keepError = null;
    });
    final error = await keepMySeat(context, ref);
    if (mounted) {
      setState(() {
        _keeping = false;
        _keepError = error;
      });
    }
  }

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
    final height = widget.height;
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
    final move = moveRequest(ref.watch(relayMoveProvider));
    final mySeat = proposals.myPendingSeat(me);
    final now = DateTime.now();
    final linkRecords = ref.watch(linkedComputersProvider).records;
    final myComputers = linkRecords.where((r) => r.linked).toList();
    final drafts = [
      for (final d in ref.watch(linkDraftsProvider))
        if (draftLive(d, now)) d,
    ];
    final seat = ref.watch(seatProvider).value;
    final seatText = seat == null ? null : seatCopy(seat, vaultName);
    final waiting =
        (seatText == null ? 0 : 1) +
        (move == null ? 0 : 1) +
        (mySeat == null ? 0 : 1) +
        drafts.length +
        proposals.items
            .where(
              (p) =>
                  needsMyAction(p, height: height) &&
                  !declines.pending.contains(p.id),
            )
            .length +
        proposals.seatMoves
            .where((m) => m.oldKeyHex != me && !m.approvals.contains(me))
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

    for (final p in proposals.items) {
      if (p.stage == rust.ProposalStage.open && p.myVote == rust.MyVote.none) {
        ref.watch(proposalReviewProvider(p.id));
      }
    }
    final cards = <Widget>[
      if (seatText != null)
        RequestCard(
          key: const ValueKey('seat-here'),
          tileKey: me ?? '',
          who: seatText.who,
          detail: seatText.short,
          action: _usingHere ? 'Switching...' : useThisDeviceLabel,
          onTap: tap(() => unawaited(_explainSeat(seatText))),
          onAction: _useHere,
          onDecline: () => unawaited(removeSeatHere(context, ref)),
          declineLabel: 'Remove',
          error: _seatError,
        ),
      if (mySeat case final m?)
        RequestCard(
          key: ValueKey('keep:${m.replacement}'),
          tileKey: m.newKeyHex,
          who: 'Your seat is moving to a new device',
          detail: switch (timeLeft(m.completesAt)) {
            final left? => 'Every approval is in · moves in $left',
            null => 'Every approval is in',
          },
          action: _keeping ? 'Keeping...' : 'Keep my seat',
          onTap: tap(() => context.go('/signers')),
          onAction: _keep,
          error: _keepError,
        ),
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
                : ZecAmount.fromZatoshi(total).activity.amountText,
            detail: '$base · ${draftExpiresIn(d, now)}',
            action: 'Review',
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
        if (needsMyAction(p, height: height) &&
            !declines.pending.contains(p.id))
          RequestCard(
            key: ValueKey('p:${p.id}'),
            tileKey: p.author,
            who: memberLabel(p.author, me: me, names: names),
            amount: p.payments.isEmpty
                ? null
                : hide
                ? fixedPrivacyMask(length: 3)
                : ZecAmount.fromZatoshi(p.totalZat).activity.amountText,
            detail: NeedsYou._detail(p, height),
            onTap: tap(() => openProposal(context, p.id)),
            action: p.stage == rust.ProposalStage.approved && !p.needsReapproval
                ? 'Send now'
                : 'Approve',
            onAction:
                p.stage == rust.ProposalStage.approved && !p.needsReapproval
                ? () => NeedsYou._send(context, ref, p.id)
                : () => openProposal(context, p.id),
            onDecline:
                p.stage == rust.ProposalStage.open &&
                    p.myVote == rust.MyVote.none
                ? () => ref.read(declinesProvider.notifier).decline(p.id)
                : null,
            error: declines.failed[p.id],
          ),
      if (move != null)
        RequestCard(
          key: ValueKey('move:${move.link}'),
          tileKey: move.moverHex,
          who: move.moved
              ? '$vaultName moved to ${move.host}'
              : 'Move $vaultName to ${move.host}',
          by: move.moved
              ? null
              : '${memberLabel(move.moverHex, me: me, names: names)} asked',
          detail: move.moved
              ? 'Move to continue · your funds don\'t move'
              : '${move.arrived} of ${move.members} moved · your funds don\'t move',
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
      for (final m in proposals.seatMoves)
        if (m.oldKeyHex != me && !m.approvals.contains(me))
          RequestCard(
            key: ValueKey('m:${m.oldKeyHex}:${m.newKeyHex}'),
            tileKey: m.oldKeyHex,
            who: memberLabel(m.oldKeyHex, me: me, names: names),
            detail: switch (dayOf(m.keptAt)) {
              final day? =>
                'Old device kept the seat on $day · call them first',
              null =>
                'Moving to a new device · ${m.approvals.length} of ${m.needed} approved',
            },
            action: 'Compare safety words',
            onTap: tap(
              () =>
                  context.push('/replace-signer', extra: (m.oldKeyHex, m.code)),
            ),
          ),
    ];
    return AnimatedSize(
      duration: AnimatedKeyedColumn.duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: cards.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xs,
                AppSpacing.s,
                AppSpacing.xs,
                AppSpacing.s,
              ),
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
  });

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
                        maxLines: 2,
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
                  enabledBackgroundColor: colors.background.brandAlpha,
                  enabledLabelColor: colors.text.brand,
                  enabledBorderColor: const Color(0x00000000),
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
