import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'safety_words.dart';

import '../../desktop/desk_rows.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/layout/mobile/seen_gate.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_document.dart';
import '../../desktop/desk_dial.dart';
import '../../desktop/desk_scene.dart' show DeskArtScene;
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desk_words.dart';
import '../../desktop/desktop_page.dart';
import '../../providers/words_differ_provider.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/storage/join_invite.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/storage/zafe_paths.dart';
import '../../core/storage/zafe_secure_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../notifications/notices.dart' show joinFacts, seatFacts;
import '../../notifications/notification_primer.dart';
import '../../notifications/seen.dart';
import '../../notifications/vault_watch.dart' show reregisterPush;
import '../../providers/endpoints_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../../providers/vault_reads.dart';
import '../../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../../rust/api/members.dart' as rust;
import '../../rust/api/vault.dart' show VaultSummary;
import '../onboarding/onboarding_art.dart';
import '../payments/payment_page_model.dart' show daysText;
import '../payments/payment_widgets.dart';
import '../policy/policy_words.dart' show shownDelayDays;
import '../vaults/vault_actions.dart';

part '../../desktop/desk_join_change.dart';

String joinPendingKey(String vaultId) => 'zafe_join_${vaultId}_pending';

class SeatState {
  const SeatState({required this.inEffect, this.over = const []});
  final bool inEffect;
  final List<String> over;
}

final seatProvider = FutureProvider.autoDispose<SeatState>((ref) async {
  final vault = ref.watch(vaultProvider);
  ref.watch(proposalsProvider.select((p) => p.refreshedAt));
  final source = vault.source;
  final invite = vault.invite;
  if (!vault.isJoiningChange || vault.material == null || source == null) {
    return const SeatState(inEffect: true);
  }
  final id = vault.activeId!;
  if (await SeatInEffect.read(id)) return const SeatState(inEffect: true);
  final (:isIn, :over) = await readSeat(
    source: source,
    seeds: vault.identity!,
    invite: invite!,
    lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
  );
  if (isIn) {
    markSeen(ref, id, seatFacts(vaultName: ''));
    await SeatInEffect.write(id);
  }
  return SeatState(inEffect: isIn, over: over);
});

enum SeatStep { signer, checking, unknown, notYet }

SeatStep seatStep(WidgetRef ref) {
  final joined = ref.watch(
    vaultProvider.select((v) => v.isJoiningChange && v.material != null),
  );
  if (!joined) return SeatStep.signer;
  final seat = ref.watch(seatProvider);
  return switch (seat.value?.inEffect) {
    true => SeatStep.signer,
    false => SeatStep.notYet,
    null when seat.hasError => SeatStep.unknown,
    null => SeatStep.checking,
  };
}

const kNotASigner = 'You\'re not a signer';
const kNotASignerYet = 'You\'re not a signer yet';

bool notASignerYet(WidgetRef ref) => seatStep(ref) != SeatStep.signer;

String saysOver(List<String> keys) => keys.length == 1
    ? 'A signer says the change is over.'
    : '${keys.length} signers say the change is over.';

class NotASignerYet extends ConsumerWidget {
  const NotASignerYet({super.key, required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = seatStep(ref);
    final over = ref.watch(seatProvider).value?.over ?? const <String>[];
    if (isDesktopPlatform) {
      return _DeskNotYet(title: title, body: body, step: step, over: over);
    }
    return ZafeScreen(
      title: title,
      bottom: step != SeatStep.unknown
          ? null
          : AppButton(
              expand: true,
              variant: AppButtonVariant.secondary,
              onPressed: () => ref.invalidate(seatProvider),
              child: const Text('Try again'),
            ),
      children: [
        if (step == SeatStep.checking) ...[
          const SizedBox(height: 120),
          Center(
            child: AppLoadingIcon(size: 24, color: context.colors.icon.muted),
          ),
        ] else if (step == SeatStep.unknown)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: InfoStrip(
              kSeatUnknown,
              body: body,
              icon: AppIcons.warningCircle,
            ),
          )
        else if (over.isNotEmpty)
          InfoStrip(
            kNotASigner,
            body: '${saysOver(over)} Check with the person who invited you.',
            icon: AppIcons.warningCircle,
          )
        else
          InfoStrip(kNotASignerYet, body: body, icon: AppIcons.users),
      ],
    );
  }
}

const kSeatUnknown = 'Couldn\'t check if you are a signer yet';

final joinPendingProvider = FutureProvider.autoDispose<bool>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  if (id == null) return false;
  return await ZafeSecureStore.instance.readNote(joinPendingKey(id)) != null;
});

class JoinActions {
  JoinActions(this._ref);
  final Ref _ref;

  Future<rust.JoinStep> step(String confirmedWords) async {
    final vault = _ref.read(vaultProvider);
    final id = vault.activeId!;
    final step = await rust.joinStep(
      seeds: vault.identity!,
      invite: vault.invite!,
      stateDir: await (await ZafePaths.get()).stateDir(id),
      confirmedWords: confirmedWords,
    );
    unawaited(
      sayMyName(
        id,
        seeds: vault.identity!,
        invite: vault.invite!.trim(),
        step: step,
      ),
    );
    markSeen(
      _ref,
      id,
      joinFacts(
        vaultName: '',
        step: step,
        isConfirmed: confirmedWords.isNotEmpty,
      ),
    );
    if (confirmedWords.isNotEmpty) await JoinWords.write(id, confirmedWords);
    if (step.material case final material?) {
      await ZafeSecureStore.instance.writeNote(joinPendingKey(id), '1');
      await VaultSummaries.write(id, backedUp: false);
      await _ref.read(vaultProvider.notifier).replaceMaterial(id, material);
      await JoinWords.write(id, null);
      unawaited(reregisterPush());
    }
    return step;
  }

  Future<String> confirmedWords() async {
    final id = _ref.read(vaultProvider).activeId;
    return id == null ? '' : JoinWords.read(id);
  }

  Future<void> forgetConfirmed() async {
    final id = _ref.read(vaultProvider).activeId;
    if (id != null) await JoinWords.write(id, null);
  }

  Future<void> startWatch(BuildContext context) =>
      startWatchWithPrimer(context);

  Future<List<String>> over() async {
    final vault = _ref.read(vaultProvider);
    final says = await rust.joinRoomSays(
      seeds: vault.identity!,
      invite: vault.invite!,
    );
    return says.over;
  }

  Future<void> ready() async {
    final vault = _ref.read(vaultProvider);
    final id = vault.activeId!;
    await rust.joinReady(
      seeds: vault.identity!,
      invite: vault.invite!,
      stateDir: await (await ZafePaths.get()).stateDir(id),
      materialBytes: Uint8List.fromList(vault.material!),
      backedUpAt: BigInt.from(DateTime.now().millisecondsSinceEpoch ~/ 1000),
    );
    await ZafeSecureStore.instance.writeNote(joinPendingKey(id), null);
    _ref.invalidate(joinPendingProvider);
  }
}

final joinActionsProvider = Provider<JoinActions>(JoinActions.new);

class JoinChangeScreen extends ConsumerStatefulWidget {
  const JoinChangeScreen({super.key, this.after = false});
  final bool after;

  @override
  ConsumerState<JoinChangeScreen> createState() => _JoinChangeState();
}

class _JoinChangeState extends ConsumerState<JoinChangeScreen> {
  Timer? _poll;
  rust.JoinStep? _step;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_start);
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _tick());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    if (!widget.after) {
      final words = await ref.read(joinActionsProvider).confirmedWords();
      if (!mounted) return;
      if (words.isNotEmpty) {
        setState(() {
          _confirmed = words;
          _isRestored = true;
        });
      }
    }
    await _tick();
  }

  bool _isRestored = false;
  bool _isWatching = false;
  String _confirmed = '';
  List<String> _over = const [];
  Future<void>? _running;

  Future<void> _tick() async {
    final running = _running;
    if (running != null) return running;
    final run = _pollOnce();
    _running = run;
    try {
      await run;
    } finally {
      _running = null;
    }
  }

  Future<void> _pollOnce() async {
    try {
      final step = await ref.read(joinActionsProvider).step(_confirmed);
      if (!mounted) return;
      if (step.material != null && !widget.after) {
        _poll?.cancel();
        context.go('/home');
        return;
      }
      final over = widget.after
          ? const <String>[]
          : await ref.read(joinActionsProvider).over();
      if (!mounted) return;
      setState(() {
        _step = step;
        _over = over;
        _error = null;
      });
      if (!widget.after && !_isWatching) {
        _isWatching = true;
        unawaited(ref.read(joinActionsProvider).startWatch(context));
      }
    } catch (e) {
      if (!mounted) return;
      if (_isRestored &&
          e is ZafeError &&
          e.kind == ZafeErrorKind.verification) {
        await ref.read(joinActionsProvider).forgetConfirmed();
        if (!mounted) return;
        _isRestored = false;
        _confirmed = '';
      }
      setState(
        () => _error = zafeErrorMessage(
          e,
          fallback: 'Couldn\'t reach the server.',
        ),
      );
    }
  }

  Future<void> _confirm(String words) async {
    await _running;
    if (!mounted) return;
    setState(() => _confirmed = words);
    await _tick();
    if (_error != null && mounted) {
      setState(() => _confirmed = '');
      throw const ActionCancelled();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final vault = ref.watch(vaultProvider);
    final invite = vault.invite;
    if (invite == null) {
      return const ZafeScreen(title: 'Joining', children: []);
    }
    final info = rust.readJoinInvite(invite: invite.trim());
    rust.JoinPeer? proposer;
    for (final p in _step?.peers ?? const <rust.JoinPeer>[]) {
      if (p.isProposer) proposer = p;
    }
    final words = proposer?.words;
    final confirmed = _confirmed.isNotEmpty;
    final others = [
      for (final p in _step?.peers ?? const <rust.JoinPeer>[])
        if (!p.isProposer || widget.after) p,
    ];
    if (widget.after) {
      if (isDesktopPlatform) return _deskAfter(info, others);
      return ZafeScreen(
        title: 'Safety words',
        children: [
          const InfoStrip(
            kWaitingToApprove,
            body: kStillAsks,
            icon: AppIcons.users,
          ),
          const SizedBox(height: AppSpacing.md),
          if (_step == null && _error == null)
            Center(child: AppLoadingIcon(size: 24, color: colors.icon.muted)),
          if (others.isNotEmpty) _PeerWords(others),
          if (_error case final error?) ...[
            const SizedBox(height: AppSpacing.s),
            PageNote(error, warning: true),
          ],
        ],
      );
    }
    if (isDesktopPlatform) {
      return _desk(
        info: info,
        words: words,
        others: others,
        activeId: vault.activeId!,
      );
    }
    final leave = AppButton(
      expand: true,
      variant: AppButtonVariant.ghost,
      onPressed: () => unawaited(
        confirmRemoveVault(
          context,
          ref,
          vaultId: vault.activeId!,
          name: info.name,
          body: words != null && !confirmed && _over.isEmpty
              ? '${differJoining(shortKey(info.proposer))} $kLeavingRemoves'
              : null,
        ),
      ),
      child: Text(
        words != null && !confirmed && _over.isEmpty ? kDontMatch : 'Leave',
      ),
    );
    return ZafeScreen(
      title: 'Joining ${info.name}',
      showBack: false,
      commits: true,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (words != null && !confirmed) ...[
            ActionButton(
              label: kReadOutAndMatch,
              icon: AppIcons.check,
              doneLabel: 'Confirmed',
              afterSeen: true,
              onPressed: () => _confirm(words),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          leave,
        ],
      ),
      children: [
        if (_over.isNotEmpty) ...[
          MustSee(
            what: saysOver(_over),
            child: InfoStrip(
              saysOver(_over),
              body: kAskFirst,
              icon: AppIcons.warningCircle,
            ),
          ),
          const SizedBox(height: AppSpacing.s),
        ],
        if (words == null || confirmed) ...[
          const OnboardingBanner('join_doorway'),
          const SizedBox(height: AppSpacing.md),
          InfoStrip(
            confirmed ? 'Waiting for the vault' : kWaitingForSigners,
            body: confirmed
                ? inviterConfirms(info.proposer)
                : wordsShowOnce(info.proposer),
            icon: AppIcons.users,
          ),
        ] else
          MustSee(
            what: words,
            child: MobileSurfaceCard(
              cornerRadius: AppRadii.large,
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AppIcon(
                        AppIcons.shieldKeyhole,
                        size: 18,
                        color: colors.icon.brand,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        'Safety words',
                        style: AppTypography.labelMedium.copyWith(
                          color: colors.text.secondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Text(
                    words,
                    textAlign: TextAlign.center,
                    style: AppTypography.headlineLarge.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Text(
                    readTheseTo(info.proposer),
                    textAlign: TextAlign.center,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          const PageNote(kEachAsks),
          const SizedBox(height: AppSpacing.xs),
          _PeerWords(others),
        ],
        if (_step == null && _error == null) ...[
          const SizedBox(height: AppSpacing.md),
          Center(child: AppLoadingIcon(size: 24, color: colors.icon.muted)),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: AppSpacing.s),
          PageNote(error, warning: true),
        ],
      ],
    );
  }
}

String get kWaitingForSigners => isDesktopPlatform
    ? 'Waiting for the signers'
    : 'Waiting for the signers\' phones';

String get kTheirsClosed => isDesktopPlatform
    ? 'Zafe isn\'t open on their device yet'
    : 'Their phone isn\'t open yet';

String inviterConfirms(String proposer) =>
    '${shortKey(proposer)}, who invited you, confirms your words on their $aDevice. Keep Zafe open.';

String wordsShowOnce(String proposer) =>
    'Your safety words show once ${shortKey(proposer)}, who invited you, has Zafe open.';

String readTheseTo(String proposer) =>
    'Call ${shortKey(proposer)}, who invited you, and read these to them. $kNotInThatChat';

const kEachAsks =
    'Each other signer calls you too. Read them the words under their code.';
const kAskFirst = 'Ask the signer who invited you before you go on.';
const kWaitingToApprove = 'Waiting for the signers to approve';
const kStillAsks =
    'One who hasn\'t compared yet calls you. Read them the words under their code.';

String joinedTitle(String name) =>
    'You become a signer of $name when the change is done';

class _PeerWords extends StatelessWidget {
  const _PeerWords(this.others);
  final List<rust.JoinPeer> others;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in others)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    shortKey(p.member),
                    style: AppTypography.mono.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                  Text(
                    p.words ?? kTheirsClosed,
                    style: AppTypography.labelLarge.copyWith(
                      color: p.words == null
                          ? colors.text.muted
                          : colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

const kWordsAgain = 'Signers may still ask for your safety words';

class JoinWaitingCard extends ConsumerStatefulWidget {
  const JoinWaitingCard({super.key});

  @override
  ConsumerState<JoinWaitingCard> createState() => _JoinWaitingCardState();
}

class _JoinWaitingCardState extends ConsumerState<JoinWaitingCard> {
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _answer());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool _answering = false;

  Future<void> _answer() async {
    final vault = ref.read(vaultProvider);
    final waiting =
        vault.isJoiningChange &&
        vault.material != null &&
        !(ref.read(seatProvider).value?.inEffect ?? true);
    if (!waiting || _answering) return;
    if (GoRouter.of(context).state.matchedLocation != '/home') return;
    _answering = true;
    try {
      await ref.read(joinActionsProvider).step('');
    } catch (_) {
    } finally {
      _answering = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final seat = seatStep(ref);
    final over = ref.watch(seatProvider).value?.over ?? const <String>[];
    return switch (seat) {
      SeatStep.signer => const SizedBox.shrink(),
      SeatStep.checking => const _SeatCard(kNotASignerYet),
      SeatStep.unknown => const _SeatCard(
        kSeatUnknown,
        body: 'Zafe tries again by itself.',
      ),
      SeatStep.notYet when over.isNotEmpty => _SeatCard(
        kNotASigner,
        body:
            '${saysOver(over)} Check with the person who invited you before removing this vault.',
      ),
      SeatStep.notYet => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SeatCard(
            kNotASignerYet,
            body:
                'The balance shows here once the others approve and the money moves.',
          ),
          if (!isDesktopPlatform) const SizedBox(height: AppSpacing.md),
          if (isDesktopPlatform)
            DeskNextRow(
              title: kWordsAgain,
              icon: DeskIcons.signers,
              onOpen: () => context.push('/join-words'),
            )
          else
            AppTappable(
              onTap: () => context.push('/join-words'),
              child: const InfoStrip(kWordsAgain, icon: AppIcons.users),
            ),
        ],
      ),
    };
  }
}

class _SeatCard extends StatelessWidget {
  const _SeatCard(this.title, {this.body});
  final String title;
  final String? body;

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) {
      return DeskNextCard(
        icon: DeskIcons.signers,
        title: title,
        lines: [?body],
      );
    }
    final card = context.colors.vaultCard;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: card.background,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppTypography.heading.copyWith(color: card.text)),
          if (body case final text?) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              text,
              style: AppTypography.bodyMedium.copyWith(
                color: card.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class JoinBackupCard extends ConsumerStatefulWidget {
  const JoinBackupCard({super.key});

  @override
  ConsumerState<JoinBackupCard> createState() => _JoinBackupCardState();
}

class _JoinBackupCardState extends ConsumerState<JoinBackupCard> {
  bool _backedUp = false;

  Future<void> _backUp() async {
    if (!_backedUp) {
      await context.push('/export');
      final id = ref.read(vaultProvider).activeId;
      if (id == null || !(await VaultSummaries.read(id)).backedUp) {
        throw const ActionCancelled();
      }
      if (mounted) setState(() => _backedUp = true);
    }
    await ref.read(joinActionsProvider).ready();
  }

  @override
  Widget build(BuildContext context) {
    if (!(ref.watch(joinPendingProvider).value ?? false)) {
      return const SizedBox.shrink();
    }
    final title = _backedUp
        ? 'Backup saved'
        : 'Save your backup to finish joining';
    final body = _backedUp
        ? 'Telling the signers.'
        : 'The signers can\'t approve before you have.';
    if (isDesktopPlatform) {
      return DeskNextCard(
        icon: DeskIcons.lock,
        title: title,
        lines: [body],
        actions: [
          DeskActionButton(
            label: _backedUp ? 'Finish' : 'Back up now',
            doneLabel: 'Saved',
            onPressed: _backUp,
            onDone: () {
              if (context.mounted) context.push('/joined');
            },
          ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InfoStrip(
              title,
              body: body,
              icon: _backedUp ? AppIcons.checkCircle : AppIcons.lock,
            ),
            const SizedBox(height: AppSpacing.s),
            ActionButton(
              label: _backedUp ? 'Finish' : 'Back up now',
              icon: AppIcons.lock,
              doneLabel: 'Saved',
              onPressed: _backUp,
              onDone: () {
                if (context.mounted) context.push('/joined');
              },
            ),
          ],
        ),
      ),
    );
  }
}

final moveWaitProvider = Provider.autoDispose<String?>((ref) {
  final invite = ref.watch(vaultProvider.select((v) => v.invite));
  if (invite == null) return null;
  try {
    final policy = rust.readJoinInvite(invite: invite.trim()).policy;
    return policy == null
        ? 'in a few minutes'
        : 'in about ${daysText(shownDelayDays(policy))}';
  } catch (_) {
    return null;
  }
});

class JoinedScreen extends ConsumerWidget {
  const JoinedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final summary = ref.watch(vaultProvider).summary;
    final name = summary?.name ?? 'the vault';
    if (isDesktopPlatform) return _DeskJoined(name: name, summary: summary);
    final wait = ref.watch(moveWaitProvider);
    return ZafeScreen(
      title: name,
      showBack: false,
      bottom: AppButton(
        expand: true,
        onPressed: () => context.go('/home'),
        child: Text('Open $name'),
      ),
      children: [
        const OnboardingBanner('join_doorway'),
        const SizedBox(height: AppSpacing.md),
        Text(
          joinedTitle(name),
          textAlign: TextAlign.center,
          style: AppTypography.headlineLarge.copyWith(
            color: colors.text.accent,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          [
            'Your backup is saved. Now the other signers approve.',
            'After that the money moves${wait == null ? '' : ' $wait'}.',
          ].join(' '),
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
      ],
    );
  }
}
