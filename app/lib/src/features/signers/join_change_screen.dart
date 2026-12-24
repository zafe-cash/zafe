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
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/members.dart' as rust;
import '../onboarding/onboarding_art.dart';
import '../payments/payment_widgets.dart';
import '../vaults/vault_actions.dart';

const kJoinInvitePrefix = 'zafe-join-v';

bool isJoinInvite(String? invite) =>
    invite != null && invite.trim().startsWith(kJoinInvitePrefix);

String joinPendingKey(String vaultId) => 'zafe_join_${vaultId}_pending';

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
  const JoinChangeScreen({super.key});

  @override
  ConsumerState<JoinChangeScreen> createState() => _JoinChangeState();
}

class _JoinChangeState extends ConsumerState<JoinChangeScreen> {
  Timer? _poll;
  rust.JoinStep? _step;
  String? _error;
  bool _busy = false;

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

  Future<void> _tick([String words = '']) async {
    if (_busy) return;
    _busy = true;
    try {
      final step = await ref.read(joinActionsProvider).step(words);
      if (!mounted) return;
      setState(() {
        _step = step;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = zafeErrorMessage(
            e,
            fallback: 'Couldn\'t reach the server.',
          ),
        );
      }
      if (words.isNotEmpty) rethrow;
    } finally {
      _busy = false;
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
    final confirmed = _step?.wordsConfirmed ?? false;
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
          if (words != null && !confirmed) ...[
            ActionButton(
              label: 'They match',
              icon: AppIcons.check,
              doneLabel: 'Confirmed',
              onPressed: () => _tick(words),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          leave,
        ],
      ),
      children: [
        if (words == null || confirmed)
          InfoStrip(
            confirmed
                ? 'Waiting for the vault'
                : 'Waiting for the signers\' phones',
            body: confirmed
                ? 'It arrives once the one who invited you confirms your words.'
                : 'Your safety words show here in a moment.',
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
        if (_step != null && _step!.peers.length > 1) ...[
          const SizedBox(height: AppSpacing.s),
          PageNote(
            'The other ${_step!.peers.length - 1} compare on their own phones.',
          ),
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
          'You\'re a signer of $name',
          textAlign: TextAlign.center,
          style: AppTypography.headlineLarge.copyWith(
            color: colors.text.accent,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          summary == null
              ? ''
              : '${summary.threshold} of ${summary.members.length} to send. The money arrives once the signers approve.',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
      ],
    );
  }
}
