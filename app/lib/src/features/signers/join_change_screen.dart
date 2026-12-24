import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/mobile/zafe_screen.dart';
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
import '../../providers/endpoints_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/members.dart' as rust;
import '../onboarding/onboarding_art.dart';
import '../payments/payment_widgets.dart';
import '../vaults/vault_actions.dart';

const kJoinInvitePrefix = 'zafe-join-v';

bool isJoinInvite(String? invite) =>
    invite != null && invite.trim().startsWith(kJoinInvitePrefix);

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
  final url = ref.read(endpointsProvider).lightwalletdUrl;
  if (await rust.seatInEffect(source: source, lightwalletdUrl: url)) {
    return const SeatState(inEffect: true);
  }
  final says = await rust.joinRoomSays(seeds: vault.identity!, invite: invite!);
  return SeatState(inEffect: says.isDone, over: says.over);
});

bool notASignerYet(WidgetRef ref) =>
    ref.watch(
      vaultProvider.select((v) => v.isJoiningChange && v.material != null),
    ) &&
    !(ref.watch(seatProvider).value?.inEffect ?? false);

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
    if (step.material case final material?) {
      await ZafeSecureStore.instance.writeNote(joinPendingKey(id), '1');
      await VaultSummaries.write(id, backedUp: false);
      await _ref.read(vaultProvider.notifier).replaceMaterial(id, material);
    }
    return step;
  }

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
    Future.microtask(_tick);
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _tick());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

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
    } catch (e) {
      if (!mounted) return;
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
      return ZafeScreen(
        title: 'Safety words',
        children: [
          const InfoStrip(
            'Waiting for the signers to approve',
            body:
                'One who hasn\'t compared yet asks you for the words beside their key.',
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
    final leave = AppButton(
      expand: true,
      variant: AppButtonVariant.ghost,
      onPressed: () => unawaited(
        confirmRemoveVault(
          context,
          ref,
          vaultId: vault.activeId!,
          name: info.name,
        ),
      ),
      child: const Text('Leave'),
    );
    return ZafeScreen(
      title: 'Joining ${info.name}',
      showBack: false,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (words != null && !confirmed && _over.isEmpty) ...[
            ActionButton(
              label: 'They match',
              icon: AppIcons.check,
              doneLabel: 'Confirmed',
              onPressed: () => _confirm(words),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          leave,
        ],
      ),
      children: [
        if (_over.isNotEmpty)
          AlertCard(
            'This change of signers is over',
            body:
                '${_over.map(shortKey).join(', ')} said so. Leave; ask for a new invite if you still should join.',
          )
        else if (words == null || confirmed)
          InfoStrip(
            confirmed
                ? 'Waiting for the vault'
                : 'Waiting for the signers\' phones',
            body: confirmed
                ? '${shortKey(info.proposer)}, who invited you, confirms your words on their phone. Keep Zafe open.'
                : 'Your safety words show once ${shortKey(info.proposer)}, who invited you, has Zafe open.',
            icon: AppIcons.users,
          )
        else
          MobileSurfaceCard(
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
                  'Read these to ${shortKey(info.proposer)}, who invited you, on a call or in person. If theirs differ, leave.',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodySmall.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
            ),
          ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          const PageNote(
            'Each other signer asks you for the words beside their key.',
          ),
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
                    p.words ?? 'Their phone isn\'t open yet',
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

class JoinWaitingStrip extends ConsumerStatefulWidget {
  const JoinWaitingStrip({super.key});

  @override
  ConsumerState<JoinWaitingStrip> createState() => _JoinWaitingStripState();
}

class _JoinWaitingStripState extends ConsumerState<JoinWaitingStrip> {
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
    if (!notASignerYet(ref)) return const SizedBox.shrink();
    final over = ref.watch(seatProvider).value?.over ?? const <String>[];
    if (over.isNotEmpty) {
      final vault = ref.watch(vaultProvider);
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: AlertCard(
          'This change of signers is over',
          body:
              '${over.map(shortKey).join(', ')} said so. You didn\'t become a signer. Remove this vault.',
          onTap: () => unawaited(
            confirmRemoveVault(
              context,
              ref,
              vaultId: vault.activeId!,
              name: vault.summary?.name ?? 'this vault',
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AppTappable(
        onTap: () => context.push('/join-words'),
        child: const InfoStrip(
          'Not a signer yet',
          body:
              'The signers haven\'t approved. They may ask for your safety words.',
          icon: AppIcons.users,
        ),
      ),
    );
  }
}

class JoinBackupCard extends ConsumerWidget {
  const JoinBackupCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(joinPendingProvider).value ?? false)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const InfoStrip(
              'Save your backup to finish joining',
              body: 'The signers can\'t approve before you have.',
              icon: AppIcons.lock,
            ),
            const SizedBox(height: AppSpacing.s),
            ActionButton(
              label: 'Back up now',
              icon: AppIcons.lock,
              doneLabel: 'Saved',
              onPressed: () async {
                await context.push('/export');
                final id = ref.read(vaultProvider).activeId;
                if (id == null || !(await VaultSummaries.read(id)).backedUp) {
                  throw const ActionCancelled();
                }
                await ref.read(joinActionsProvider).ready();
              },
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

class JoinedScreen extends ConsumerWidget {
  const JoinedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final summary = ref.watch(vaultProvider).summary;
    final name = summary?.name ?? 'the vault';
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
          'You join $name when its signers approve',
          textAlign: TextAlign.center,
          style: AppTypography.headlineLarge.copyWith(
            color: colors.text.accent,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          summary == null
              ? ''
              : '${summary.threshold} of ${summary.members.length} to send. Your backup is saved.',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
      ],
    );
  }
}
