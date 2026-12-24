import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../core/config/network_config.dart';
import '../core/errors/sync_failure.dart' show fromUnixSeconds;
import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/member_label.dart';
import '../core/storage/member_names.dart' show SignerNames;
import '../core/formatting/zec_amount.dart';
import '../core/layout/detail_pane.dart';
import '../core/privacy/amount_display.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/security/desktop_secrets.dart' show thisDevice;
import '../core/security/unlock_gate.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import '../features/backup/backup_prompt_screen.dart' show backupStatusProvider;
import '../features/home/needs_you.dart' show declinesProvider, moveRequest;
import '../features/home/seat_elsewhere.dart';
import '../features/old_vault/old_vault_notice.dart'
    show
        hideOldVaultAlarm,
        kOldVaultPath,
        oldVaultAlarmProvider,
        oldVaultEmptyTitle,
        oldVaultHoldsMoney,
        oldVaultRestProvider;
import '../features/old_vault/old_vault_words.dart';
import '../features/proposals/activity_feed.dart';
import '../features/proposals/proposal_status.dart';
import '../features/signers/keep_seat.dart';
import '../notifications/vault_updates.dart' show unapprovedSpendText;
import '../providers/app_notices_provider.dart';
import '../providers/member_names_provider.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/received_provider.dart';
import '../providers/relay_move_provider.dart';
import '../providers/seat_provider.dart';
import '../providers/unapproved_spends_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import '../providers/zec_price_provider.dart';
import '../rust/api/proposals.dart' as rust;
import '../services/app_update.dart';
import '../services/desktop_update.dart';
import 'desk_activity_parts.dart';
import 'desk_machine_gate.dart' show seatAllowedHere;
import 'desktop_dialog.dart' show showDeskConfirm;
import 'desktop_frame.dart';
import 'desktop_kit.dart';
import 'desktop_page.dart';

class DeskHome extends ConsumerWidget {
  const DeskHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return const SizedBox.shrink();
    final proposals = ref.watch(proposalsProvider);
    final received = ref.watch(receivedProvider);
    final hide = ref.watch(privacyModeProvider);
    final height = vault.balance?.height;
    final funded = (vault.balance?.totalZat ?? BigInt.zero) > BigInt.zero;
    final canSign = vault.canSign;
    final recent = mergeActivity([
      for (final p in proposals.items)
        if (canSign
            ? !needsMyAction(p, height: height)
            : !linkedWaiting(p, height: height))
          p,
    ], received.items).take(5).toList();
    return DeskPage(
      padding: const EdgeInsets.fromLTRB(40, 54, 40, 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DeskHero(),
          const DeskNeedsYou(),
          const DeskOldVaultEmpty(),
          DeskSection(
            title: 'Recent activity',
            action: recent.isEmpty ? null : 'All activity',
            onAction: () => context.go('/activity'),
          ),
          if (recent.isEmpty)
            DeskEmpty(
              loading: !proposals.loaded,
              failed: proposals.error != null,
              funded: funded,
            )
          else
            DeskFeed(items: recent, hide: hide, height: height),
        ],
      ),
    );
  }
}

class DeskEmpty extends StatelessWidget {
  const DeskEmpty({
    super.key,
    required this.loading,
    required this.failed,
    required this.funded,
  });

  final bool loading;
  final bool failed;
  final bool funded;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dark = context.appTheme == AppThemeData.dark;
    if (loading) {
      return DeskCard(
        padding: const EdgeInsets.all(28),
        child: Center(
          child: Text(
            failed
                ? 'Couldn\'t load activity. Try again in a moment.'
                : 'Loading activity...',
            style: DesktopType.body.copyWith(
              color: failed ? d.destructiveText : d.muted,
            ),
          ),
        ),
      );
    }
    return DeskCard(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 28),
      child: Column(
        children: [
          SizedBox(
            height: 170,
            child: SvgPicture.asset(
              'assets/illustrations/empty_ledger_${dark ? 'dark' : 'light'}.svg',
              fit: BoxFit.contain,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'No activity yet',
            style: DesktopType.section.copyWith(color: d.ink),
          ),
          if (funded) ...[
            const SizedBox(height: 4),
            Text(
              'How about proposing your first payment?',
              textAlign: TextAlign.center,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ],
        ],
      ),
    );
  }
}

class DeskOldVaultEmpty extends ConsumerWidget {
  const DeskOldVaultEmpty({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zat = ref.watch(vaultProvider.select((v) => v.balance?.totalZat));
    if (zat == null || oldVaultHoldsMoney(zat)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: DeskAsk(
        who: oldVaultEmptyTitle(zat),
        memo: ref.watch(oldVaultRestProvider).words,
        onTap: () => context.push(kOldVaultPath),
      ),
    );
  }
}

class DeskHero extends ConsumerWidget {
  const DeskHero({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final h = d.hero;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary!;
    final name = ref.watch(activeVaultNameProvider) ?? summary.name;
    final hide = ref.watch(privacyModeProvider);
    final balance = vault.balance;
    final total = balance?.totalZat;
    final amount = total == null
        ? '—'
        : hide
        ? fixedPrivacyMask()
        : ZecAmount.fromZatoshi(total).compactBalance.amountText;
    final fiat = total == null || hide
        ? null
        : fiatText(total, ref.watch(zecPriceProvider));
    final pending = balance == null
        ? BigInt.zero
        : balance.incomingPendingZat + balance.changePendingZat;
    final confirming = pending > BigInt.zero
        ? '${amountWithTicker(ZecAmount.fromZatoshi(pending).balance.amountText, hide: hide)} confirming'
        : null;
    final stale = deskSyncState(ref).failure != null && balance != null
        ? 'balance as of block ${balance.height}'
        : null;
    final lines = [?fiat, ?confirming, ?stale];
    final members = summary.members.length;
    final threshold = summary.threshold;
    return Container(
      constraints: const BoxConstraints(minHeight: 270),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0, 0.55, 1],
          colors: [h.start, h.middle, h.end],
        ),
        boxShadow: deskRaisedShadow(d),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            right: -60,
            top: -150,
            width: 520,
            height: 560,
            child: ExcludeSemantics(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => const RadialGradient(
                  center: Alignment(0.2, 0.04),
                  radius: 0.6,
                  colors: [
                    Color(0xFF000000),
                    Color(0xFF000000),
                    Color(0x00000000),
                  ],
                  stops: [0, 0.69, 1],
                ).createShader(rect),
                child: Opacity(
                  opacity: 0.95,
                  child: SvgPicture.asset(
                    'assets/illustrations/welcome_vault_dark.svg',
                    fit: BoxFit.fitWidth,
                    alignment: Alignment.topCenter,
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  stops: const [0.4, 0.7, 0.9],
                  colors: [
                    h.start,
                    h.start.withValues(alpha: 0.35),
                    h.start.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(34, 30, 30, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    DeskIcon(DeskIcons.shield, color: h.labelText),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '$name · shielded',
                        style: DesktopType.bodyMedium.copyWith(
                          color: h.labelText,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Semantics(
                  label: hide
                      ? 'Balance hidden'
                      : 'Balance $amount $kZcashDefaultCurrencyTicker',
                  child: ExcludeSemantics(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Zec(
                        amount: amount,
                        style: DesktopType.balance,
                        tickerStyle: DesktopType.balanceTicker,
                        color: h.text,
                        tickerColor: h.ticker,
                      ),
                    ),
                  ),
                ),
                if (lines.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    lines.join(' · '),
                    style: DesktopType.body.copyWith(color: h.fiatText),
                  ),
                ],
                const SizedBox(height: 40),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (var i = 0; i < members; i++)
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: i < threshold ? h.dot : null,
                                border: i < threshold
                                    ? null
                                    : Border.all(color: h.dot, width: 1.5),
                              ),
                            ),
                          Text(
                            '$threshold of $members signers to send',
                            style: DesktopType.body.copyWith(
                              color: h.signersText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    DeskButton(
                      label: 'Receive',
                      kind: DeskButtonKind.onHeroGhost,
                      height: 44,
                      onPressed: () => context.push('/receive'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class DeskAsk extends StatelessWidget {
  const DeskAsk({
    super.key,
    this.tileKey,
    required this.who,
    this.amount,
    this.memo,
    this.meta,
    this.progress,
    this.action,
    this.onAction,
    this.secondary,
    this.onSecondary,
    this.onTap,
    this.error,
    this.busy = false,
    this.blocked,
    this.asyncAction,
    this.aside,
  });

  final String? aside;

  final (String, Future<void> Function())? asyncAction;

  final String? tileKey;
  final String who;
  final String? amount;
  final String? memo;
  final String? meta;
  final Widget? progress;
  final String? action;
  final VoidCallback? onAction;
  final String? secondary;
  final VoidCallback? onSecondary;
  final VoidCallback? onTap;
  final String? error;
  final bool busy;
  final String? blocked;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final problem = error ?? blocked;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (tileKey != null) ...[
              SignerTile(keyHex: tileKey!, size: 28),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                who,
                style: DesktopType.body.copyWith(
                  color: amount == null ? d.ink : d.muted,
                ),
              ),
            ),
          ],
        ),
        if (amount != null) ...[
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Zec(
              amount: amount!,
              style: DesktopType.askAmount,
              tickerStyle: DesktopType.askTicker,
            ),
          ),
          const SizedBox(height: 6),
        ],
        if (memo != null && memo!.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: amount == null ? 8 : 0),
            child: Text(
              memo!,
              style: DesktopType.body.copyWith(color: d.inkSecondary),
            ),
          ),
        if (meta != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              meta!,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ),
      ],
    );
    final side = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ?progress,
        if (progress != null) const SizedBox(height: 10),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 10,
          children: [
            if (secondary != null)
              DeskButton(
                label: secondary!,
                kind: DeskButtonKind.ghost,
                onPressed: onSecondary,
              ),
            if (action != null)
              DeskButton(
                label: action!,
                busy: busy,
                onPressed: blocked != null ? null : onAction,
              ),
            if (asyncAction case (final label, final run))
              DeskActionButton(label: label, onPressed: run),
            if (aside != null)
              Text(
                aside!,
                textAlign: TextAlign.end,
                style: DesktopType.bodyMedium.copyWith(color: d.muted),
              ),
          ],
        ),
        if (problem != null) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DeskIcon(DeskIcons.warn, size: 14, color: d.destructiveText),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    problem,
                    style: DesktopType.body.copyWith(color: d.destructiveText),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(
        builder: (context, box) {
          final roomy =
              box.maxWidth >= 560 * MediaQuery.textScalerOf(context).scale(1);
          return DeskHover(
            semanticsLabel: [who, ?amount, ?memo].join(', '),
            onTap: onTap,
            builder: (context, hover) => AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              decoration: BoxDecoration(
                color: d.surface,
                borderRadius: BorderRadius.circular(20),
                boxShadow: hover ? deskRaisedShadow(d) : deskCardShadow(d),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
                    child: roomy
                        ? Row(
                            children: [
                              Expanded(child: text),
                              const SizedBox(width: 20),
                              side,
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              text,
                              const SizedBox(height: 16),
                              Align(
                                alignment: Alignment.centerRight,
                                child: side,
                              ),
                            ],
                          ),
                  ),
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 4,
                    child: ColoredBox(color: d.goldGlow),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class DeskNeedsYou extends ConsumerStatefulWidget {
  const DeskNeedsYou({super.key});

  @override
  ConsumerState<DeskNeedsYou> createState() => _DeskNeedsYouState();
}

class _DeskNeedsYouState extends ConsumerState<DeskNeedsYou> {
  bool _keeping = false;
  String? _keepError;
  bool _following = false;
  String? _followError;
  final _sending = <String>{};
  bool _usingHere = false;
  String? _seatError;
  String? _askedUpdate;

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

  Future<void> _send(String id) async {
    setState(() => _sending.add(id));
    try {
      if (!await seatAllowedHere(context) || !mounted) return;
      if (!await confirmUnlock(
        context,
        ref,
        reason: 'Send this payment',
        action: 'Send',
      )) {
        return;
      }
      if (mounted) unawaited(context.push('/proposal/$id/send'));
    } finally {
      if (mounted) setState(() => _sending.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(vaultProvider);
    if (!vault.canSign) return _linked(vault);
    final height = vault.balance?.height;
    final proposals = ref.watch(proposalsProvider);
    final me = vault.myKeyHex;
    final names = ref.watch(signerNamesProvider);
    final hide = ref.watch(privacyModeProvider);
    final declines = ref.watch(declinesProvider);
    final unapproved = ref.watch(unapprovedSpendsProvider);
    final oldVault = ref.watch(oldVaultAlarmProvider).value ?? false;
    final needsBackup = ref.watch(backupStatusProvider).value == false;
    final funded = (vault.balance?.totalZat ?? BigInt.zero) > BigInt.zero;
    final serverDown = deskSyncState(ref).failure != null;
    final vaultName =
        ref.watch(activeVaultNameProvider) ?? vault.summary?.name ?? '';
    final move = moveRequest(ref.watch(relayMoveProvider));
    final mySeat = proposals.myPendingSeat(me);
    final update = ref.watch(appUpdateProvider) == AppUpdateState.ready;
    final sendingNow = proposals.sends.values.any((s) => s.running);
    final desktopUpdate = ref.watch(desktopUpdateProvider);
    final desktopCard = desktopUpdateCard(desktopUpdate, sending: sendingNow);
    _askForUpdate(desktopUpdate, sendingNow);
    for (final p in proposals.items) {
      if (p.stage == rust.ProposalStage.open && p.myVote == rust.MyVote.none) {
        ref.watch(proposalReviewProvider(p.id));
      }
    }
    String expiry(rust.ProposalInfo p) =>
        height == null || p.expiryHeight <= 0 || height >= p.expiryHeight
        ? ''
        : ' · expires in ${expiresIn(p, height).replaceFirst('about ', '')}';
    final seat = ref.watch(seatProvider).value;
    final seatText = seat == null ? null : seatCopy(seat, vaultName);
    final cards = <Widget>[
      if (seatText != null)
        DeskAsk(
          tileKey: me,
          who: seatText.who,
          memo: seatText.memo,
          meta: seatText.meta,
          secondary: removeFromThisDeviceLabel,
          onSecondary: () => unawaited(removeSeatHere(context, ref)),
          action: useThisDeviceLabel,
          busy: _usingHere,
          onAction: _useHere,
          error: _seatError,
        ),
      if (unapproved.spends.isNotEmpty)
        DeskAsk(
          who: 'Money left without approval',
          memo: unapprovedSpendText(
            fromCopyAt: fromUnixSeconds(unapproved.fromCopyAt),
          ),
          action: 'See activity',
          onAction: () => context.go('/activity'),
        ),
      if (mySeat case final m?)
        DeskAsk(
          tileKey: m.newKeyHex,
          who: 'Your seat is moving to a new device',
          memo: switch (timeLeft(m.completesAt)) {
            final left? => 'Every approval is in · moves in $left',
            null => 'Every approval is in',
          },
          action: _keeping ? 'Keeping...' : 'Keep my seat',
          busy: _keeping,
          onAction: _keep,
          onTap: () => context.go('/signers'),
          error: _keepError,
        ),
      for (final p in proposals.items)
        if (needsMyAction(p, height: height) &&
            !declines.pending.contains(p.id))
          _paymentAsk(p, me, names, hide, expiry(p), serverDown),
      if (move != null)
        DeskAsk(
          tileKey: move.moverHex,
          who: move.moved
              ? '$vaultName moved to ${move.host}'
              : 'Move $vaultName to ${move.host}',
          memo: move.moved
              ? 'Move to continue · your funds don\'t move'
              : '${memberLabel(move.moverHex, me: me, names: names)} asked · '
                    '${move.arrived} of ${move.members} moved · your funds don\'t move',
          action: _following ? 'Moving...' : 'Move',
          busy: _following,
          onAction: () => _follow(move.link, vaultName, move.host),
          secondary: move.moved ? null : 'Not now',
          onSecondary: () =>
              ref.read(relayMoveProvider.notifier).notNow(move.link),
          onTap: () => context.push(
            Uri(
              path: '/vault-server/follow',
              queryParameters: {'link': move.link},
            ).toString(),
          ),
          error: _followError,
        ),
      for (final m in proposals.seatMoves)
        if (m.oldKeyHex != me && !m.approvals.contains(me))
          DeskAsk(
            tileKey: m.oldKeyHex,
            who:
                '${memberLabel(m.oldKeyHex, me: me, names: names)} is moving to a new device',
            memo: switch (dayOf(m.keptAt)) {
              final day? =>
                'The old device kept the seat on $day. Call them first.',
              null =>
                'Compare safety words on a call before you approve. '
                    '${m.approvals.length} of ${m.needed} approvals.',
            },
            action: 'Compare safety words',
            onAction: () =>
                context.push('/replace-signer', extra: (m.oldKeyHex, m.code)),
          ),
      if (oldVault)
        DeskAsk(
          who: oldVaultTitle(kOldVaultsEnd),
          memo: kOldVaultWhy,
          action: kOldVaultMove,
          onAction: () => context.push('/send'),
          secondary: kOldVaultLater,
          onSecondary: () => unawaited(hideOldVaultAlarm(ref)),
          onTap: () => context.push(kOldVaultPath),
        ),
      if (needsBackup && funded)
        DeskAsk(
          who: 'Back up this vault',
          memo: 'It holds money, and your key share lives only on $thisDevice',
          action: 'Back up',
          onAction: () => context.push('/export'),
        ),
      if (update)
        DeskAsk(
          who: 'Update ready',
          memo: sendingNow
              ? 'Restarts after the payment is sent'
              : 'Restart Zafe to finish updating',
          action: sendingNow ? null : 'Restart',
          onAction: () =>
              unawaited(ref.read(appUpdateProvider.notifier).restart()),
        ),
      if (desktopStaleCard(desktopUpdate) case final stale?)
        DeskAsk(who: stale.title, memo: stale.memo),
      if (desktopCard case final card?)
        DeskAsk(
          who: card.title,
          memo: card.memo,
          action: card.action,
          busy: desktopUpdate.phase == DesktopUpdatePhase.working,
          onAction: () =>
              unawaited(ref.read(desktopUpdateProvider.notifier).act()),
        ),
      if (ref.watch(proposalsProvider.select((p) => p.newerVersionEntries)) > 0)
        const DeskAsk(
          who: 'Update Zafe',
          memo:
              'Other members use a newer version. Some vault activity only '
              'shows after you update.',
        ),
      for (final n in ref.watch(appNoticesProvider))
        DeskAsk(
          who: n.title,
          memo: n.body,
          action: 'Dismiss',
          onAction: () => ref.read(appNoticesProvider.notifier).dismiss(n.id),
        ),
    ];
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const DeskSection(title: 'Needs you'),
        ...cards,
      ],
    );
  }

  Widget _linked(VaultState vault) {
    final height = vault.balance?.height;
    final proposals = ref.watch(proposalsProvider);
    final me = vault.myKeyHex;
    final names = ref.watch(signerNamesProvider);
    final hide = ref.watch(privacyModeProvider);
    final unapproved = ref.watch(unapprovedSpendsProvider);
    final oldVault = ref.watch(oldVaultAlarmProvider).value ?? false;
    final update = ref.watch(appUpdateProvider) == AppUpdateState.ready;
    final asks = <Widget>[
      if (unapproved.spends.isNotEmpty)
        DeskAsk(
          who: 'Money left without approval',
          memo: unapprovedSpendText(
            fromCopyAt: fromUnixSeconds(unapproved.fromCopyAt),
          ),
          action: 'See activity',
          onAction: () => context.go('/activity'),
        ),
      if (oldVault)
        DeskAsk(
          who: oldVaultTitle(kOldVaultsEnd),
          memo: kOldVaultWhy,
          action: kOldVaultMove,
          onAction: () => context.push('/send'),
          secondary: kOldVaultLater,
          onSecondary: () => unawaited(hideOldVaultAlarm(ref)),
          onTap: () => context.push(kOldVaultPath),
        ),
      if (update)
        DeskAsk(
          who: 'Update ready',
          memo: 'Restart Zafe to finish updating',
          action: 'Restart',
          onAction: () =>
              unawaited(ref.read(appUpdateProvider.notifier).restart()),
        ),
      if (proposals.newerVersionEntries > 0)
        const DeskAsk(
          who: 'Update Zafe',
          memo:
              'Other members use a newer version. Some vault activity only '
              'shows after you update.',
        ),
      for (final n in ref.watch(appNoticesProvider))
        DeskAsk(
          who: n.title,
          memo: n.body,
          action: 'Dismiss',
          onAction: () => ref.read(appNoticesProvider.notifier).dismiss(n.id),
        ),
    ];
    final waiting = [
      for (final p in proposals.items)
        if (linkedWaiting(p, height: height))
          _linkedAsk(p, me, names, hide, height),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (asks.isNotEmpty) ...[
          const DeskSection(title: 'Needs you'),
          ...asks,
        ],
        if (waiting.isNotEmpty) ...[
          const DeskSection(title: 'Waiting'),
          ...waiting,
        ],
      ],
    );
  }

  Widget _linkedAsk(
    rust.ProposalInfo p,
    String? me,
    SignerNames names,
    bool hide,
    int? height,
  ) {
    final payment = p.payments.isEmpty ? null : p.payments.first;
    final who = memberLabel(p.author, me: me, names: names);
    final to = payment == null
        ? 'Back to the vault'
        : p.payments.length > 1
        ? 'To ${p.payments.length} recipients'
        : 'To ${shortAddress(payment.address)}';
    final expiry =
        height == null || p.expiryHeight <= 0 || height >= p.expiryHeight
        ? ''
        : ' · expires in ${expiresIn(p, height).replaceFirst('about ', '')}';
    return DeskAsk(
      tileKey: p.author,
      who: p.author == me
          ? 'You proposed sending'
          : payment == null
          ? '$who asks to move funds'
          : '$who asks to send',
      amount: payment == null
          ? null
          : hide
          ? fixedPrivacyMask(length: 3)
          : ZecAmount.fromZatoshi(p.totalZat).balance.amountText,
      memo: payment?.memo,
      meta: '$to$expiry',
      progress: ProgressDots(
        done: p.approvals.length,
        of: p.threshold,
        label: '${p.approvals.length} of ${p.threshold} approved',
      ),
      aside: linkedAside(p),
      onTap: () => openProposal(context, p.id),
    );
  }

  Widget _paymentAsk(
    rust.ProposalInfo p,
    String? me,
    SignerNames names,
    bool hide,
    String expiry,
    bool serverDown,
  ) {
    final ready = p.stage == rust.ProposalStage.approved && !p.needsReapproval;
    final payment = p.payments.isEmpty ? null : p.payments.first;
    final who = memberLabel(p.author, me: me, names: names);
    final to = payment == null
        ? 'Back to the vault'
        : p.payments.length > 1
        ? 'To ${p.payments.length} recipients'
        : 'To ${shortAddress(payment.address)}';
    final declineError = ref.watch(declinesProvider).failed[p.id];
    return DeskAsk(
      tileKey: p.author,
      who: ready
          ? '$who · approved'
          : p.author == me
          ? 'You proposed sending'
          : '$who asks you to approve',
      amount: payment == null
          ? null
          : hide
          ? fixedPrivacyMask(length: 3)
          : ZecAmount.fromZatoshi(p.totalZat).balance.amountText,
      memo: payment?.memo,
      meta: '$to$expiry',
      progress: ProgressDots(
        done: p.approvals.length,
        of: p.threshold,
        label: '${p.approvals.length} of ${p.threshold} approved',
      ),
      action: ready ? 'Send now' : 'Review payment',
      busy: _sending.contains(p.id),
      onAction: ready ? () => _send(p.id) : () => openProposal(context, p.id),
      onTap: () => openProposal(context, p.id),
      error: declineError,
      blocked: serverDown && !ready ? 'Approving needs the server' : null,
    );
  }
}

bool linkedWaiting(rust.ProposalInfo p, {int? height}) =>
    !proposalExpired(p, height) &&
    (p.stage == rust.ProposalStage.open ||
        p.stage == rust.ProposalStage.approved);

String? linkedAside(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.open when p.myVote == rust.MyVote.none =>
    'Approve on your phone',
  rust.ProposalStage.approved when !(p.ready && p.autoSend) =>
    'Send on your phone',
  _ => null,
};
