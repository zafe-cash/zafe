import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../signers/safety_words.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/feedback/payment_feedback.dart';
import '../../providers/payment_sounds_provider.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/app_column.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/copy_button.dart';
import '../../core/layout/mobile/seen_gate.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_confirm.dart';
import '../../core/widgets/scan_qr.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../../rust/api/vault.dart' as rust;
import 'invite_link.dart';
import 'leave_setup.dart';
import '../../notifications/notification_primer.dart' show startWatchWithPrimer;
import 'key_shards_art.dart';
import 'onboarding_art.dart';
import '../../core/security/desktop_secrets.dart';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../core/storage/member_names.dart' show SignerNames;
import '../../providers/member_names_provider.dart';
import '../home/rename_sheet.dart' show showRenameSignerSheet;
import '../../core/widgets/mobile/zafe_detail.dart'
    show SignerRow, SignerTag, SignerTile;
import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../desktop/desk_onboarding.dart' show DeskBackChip, DeskEscape;
import '../../desktop/desktop_kit.dart';
import '../../desktop/gradient_fill.dart';
import 'setup_words.dart';

part '../../desktop/desk_setup.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key, this.vaultId});

  final String? vaultId;

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  Timer? _poll;
  bool _leaving = false;

  bool _gone = false;
  String? _error;

  bool _keysReady = false;

  late final String? _id = widget.vaultId ?? ref.read(vaultProvider).activeId;

  bool get _isOpen => ref.read(vaultProvider).activeId == _id;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(startWatchWithPrimer(context));
      if (mounted) unawaited(ref.read(vaultProvider.notifier).renewInvite());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final id = _id;
    if (id == null) return;
    final notifier = ref.read(vaultProvider.notifier);
    final hasConfirmed = await notifier.hasConfirmedWords(id);
    if (!mounted) return;
    if (hasConfirmed) {
      _isSlow = ref.read(vaultProvider).waits.containsKey(id);
      unawaited(_confirm());
    }
    unawaited(_refresh(first: true));
  }

  Future<void>? _step;

  DateTime? _lastPoll;

  static const _wordsPoll = Duration(seconds: 10);

  Future<void> _refresh({bool first = false}) async {
    if (_step != null || !_isOpen || (_confirming && !first)) return;
    final last = _lastPoll;
    if (ref.read(vaultProvider).membership?.safetyNumber != null &&
        last != null &&
        DateTime.now().difference(last) < _wordsPoll) {
      return;
    }
    _lastPoll = DateTime.now();
    final step = _runStep();
    _step = step;
    try {
      await step;
    } finally {
      if (identical(_step, step)) _step = null;
    }
  }

  Future<void> _runStep() async {
    if (_leaving || _keysReady) return;
    try {
      await ref.read(vaultProvider.notifier).setupStep();
      if (mounted && (_error != null || _gone)) {
        setState(() {
          _error = null;
          _gone = false;
        });
      }
    } catch (e) {
      if (!mounted || _leaving || _confirming) return;
      if (e is ZafeError && e.kind == ZafeErrorKind.vaultNotOnRelay) {
        setState(() {
          _gone = true;
          _error = null;
        });
      } else if (e is ZafeError && e.kind == ZafeErrorKind.verification) {
        setState(() => _stopped = true);
      } else {
        setState(() => _error = 'Can\'t reach the server. Retrying...');
      }
    }
  }

  String get _name => ref.read(vaultProvider).inviteInfo?.name ?? 'this setup';

  bool get _mayExist {
    final wait = ref.read(vaultProvider).keysWait;
    return wait != null && wait.vaultId == _id && wait.mayExist;
  }

  Future<void> _cancel({required bool creator, bool confirm = true}) async {
    final id = _id;
    if (_leaving || id == null) return;
    if (confirm) {
      final go = await showAppConfirm(
        context,
        title: creator ? 'Cancel "$_name"?' : 'Leave "$_name"?',
        body: creator
            ? 'The invite stops working and those who joined see that you cancelled. You can set it up again.'
            : 'You\'ll need a new invite to join again.',
        confirmLabel: creator ? 'Cancel setup' : 'Leave',
        cancelLabel: 'Keep waiting',
      );
      if (!go || !mounted) return;
    }
    setState(() => _leaving = true);
    final notifier = ref.read(vaultProvider.notifier);
    final wasOpen = _isOpen;
    final ({bool creator, bool deleted, SetupLeft left}) result;
    try {
      result = await notifier.cancelSetup(id);
    } catch (e) {
      return _notLeft(e);
    }
    if (!mounted) return;
    if (result.left != SetupLeft.gone) return _afterLeaving(result.left);
    if (!wasOpen) return;
    if (result.creator) {
      if (ref.read(vaultProvider).hasVault) notifier.beginAddVault();
      final router = GoRouter.of(context);
      router.go('/welcome');
      router.push('/create');
    } else {
      context.go(ref.read(vaultProvider).landing);
    }
  }

  Future<void> _abandon({bool differ = false}) async {
    final id = _id;
    if (_leaving || id == null) return;
    if (_mayExist) return unawaited(context.push('/vaults'));
    final go = await showAppConfirm(
      context,
      title: differ ? 'Different words in "$_name"?' : 'Abandon "$_name"?',
      body: differ
          ? kDifferSetup
          : 'No keys or funds exist yet. Start over with a new invite.',
      confirmLabel: 'Abandon setup',
      cancelLabel: differ ? 'Go back' : 'Keep waiting',
    );
    if (!go || !mounted) return;
    setState(() => _leaving = true);
    final SetupLeft left;
    try {
      left = await ref.read(vaultProvider.notifier).abandonSetup(id);
    } catch (e) {
      return _notLeft(e);
    }
    if (mounted) await _afterLeaving(left);
  }

  void _notLeft(Object e) {
    debugPrint('leaving a setup: ${describeError(e)}');
    if (!mounted) return;
    setState(() {
      _leaving = false;
      _error = 'Couldn\'t remove the setup. Try again.';
    });
  }

  Future<void> _afterLeaving(SetupLeft left) async {
    switch (left) {
      case SetupLeft.finished || SetupLeft.changed:
        await openFinished(context, ref, _id!);
      case SetupLeft.mayExist || SetupLeft.unsaved || SetupLeft.unchecked:
        setState(() {
          _leaving = false;
          _isSlow = true;
        });
        unawaited(_confirm());
      case SetupLeft.gone:
        context.go(ref.read(vaultProvider).landing);
    }
  }

  bool _confirming = false;

  bool _isSlow = false;

  static const _slowAfter = Duration(seconds: 10);

  String? _tapError;

  bool _stopped = false;

  Future<void> _confirm() async {
    final id = _id;
    if (id == null) return;
    setState(() {
      _confirming = true;
      _tapError = null;
    });
    final slow = Timer(_slowAfter, () {
      if (mounted) setState(() => _isSlow = true);
    });
    try {
      final isMade = await ref.read(vaultProvider.notifier).makeVault(id);
      if (!mounted || !isMade) return;
      _poll?.cancel();
      setState(() => _keysReady = true);
      unawaited(
        PaymentFeedback.play(
          PaymentMoment.sent,
          sound: ref.read(paymentSoundsProvider),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      if (e is ZafeError && e.kind == ZafeErrorKind.verification) {
        setState(() {
          _confirming = false;
          _stopped = true;
        });
        return;
      }
      setState(() {
        _confirming = false;
        _tapError = ref.read(vaultProvider.notifier).isUnsaved(id)
            ? 'Couldn\'t save your key. Try again.'
            : zafeErrorMessage(e, fallback: 'Couldn\'t start. Try again.');
      });
    } finally {
      slow.cancel();
    }
  }

  KeysWords? _waitWords(VaultState vault) {
    final wait = vault.keysWait;
    if (wait == null || wait.vaultId != _id || _keysReady) return null;
    final isNews = wait.wrong.isNotEmpty || wait.isGone;
    if (!isNews && !_isSlow) return null;
    final me = _myKeyHex(vault);
    final names = ref.watch(signerNamesProvider);
    List<String> labels(List<String> keys) => [
      for (final key in keys) memberLabel(key, me: me, names: names),
    ];
    return keysWaitWords(
      missing: labels(wait.waitingFor),
      wrong: labels(wait.wrong),
      mayExist: wait.mayExist,
      isGone: wait.isGone,
      isOffline: wait.problem != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(vaultProvider);
    final info = vault.inviteInfo;
    final membership = vault.membership;
    if (info == null || vault.activeId != _id) return const SizedBox.shrink();
    final back = wayOutOfWaiting(context, ref);
    if (isDesktopPlatform) return _desk(vault, back);

    final sealed = membership?.sealed ?? false;
    final isCreator = membership?.isCreator ?? false;

    final words = membership?.safetyNumber;

    if (_keysReady || _confirming) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_keysReady) back?.call();
        },
        child: CreatingKeysScreen(
          ready: _keysReady,
          words: _waitWords(vault),
          mayExist: _mayExist,
          onBack: back,
          onReady: () {
            if (mounted) context.go('/backup-prompt');
          },
          onAbandon: _leaving ? null : () => unawaited(_abandon()),
        ),
      );
    }

    final namesBelow =
        sealed && membership != null && words != null && !_stopped;
    Widget? bottom;
    if (_gone && !sealed) {
      bottom = AppButton(
        expand: true,
        onPressed: () => _cancel(creator: false, confirm: false),
        child: const Text('Leave setup'),
      );
    } else if (sealed && words != null && !_stopped) {
      bottom = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ActionButton(
            label: kAllReadAndMatch(info.members),
            icon: AppIcons.check,
            errorFallback: 'Couldn\'t start. Try again.',
            afterSeen: true,
            onPressed: _confirm,
          ),
          const SizedBox(height: AppSpacing.xs),
          AppButton(
            expand: true,
            variant: AppButtonVariant.ghost,
            onPressed: _leaving ? null : () => _abandon(differ: true),
            child: const Text(kDontMatch),
          ),
        ],
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (back != null) return back();
        if (!sealed && !_gone) _cancel(creator: isCreator);
      },
      child: ZafeScreen(
        title: info.name,
        showBack: back != null,
        onBack: back,
        pinAtLargeText: namesBelow,
        commits: namesBelow,
        bottom: bottom,
        children: [
          if (_gone && !sealed) ...[
            _Hint(
              text: isCreator
                  ? 'This setup is no longer on the server.'
                  : 'The creator cancelled this setup. Ask them for a new invite.',
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (!sealed && isCreator) ...[
            _InviteCard(
              invite: vault.invite!,
              vaultName: info.name,
              onShare: () =>
                  unawaited(ref.read(vaultProvider.notifier).renewInvite()),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (namesBelow) ...[
            MustSee(
              what: words,
              child: SetupSafetyWordsCard(
                words: words,
                waiting: 0,
                lead: kReadOnACall,
                note: '$kSomeoneMissing $kNotInThatChat',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (!sealed && !isCreator && !_gone) ...[
            const OnboardingBanner('join_doorway'),
            const SizedBox(height: AppSpacing.md),
          ],
          _MembersCard(
            members: membership?.members ?? const [],
            expected: info.members,
            threshold: info.threshold,
            myKeyHex: _myKeyHex(vault),
            waiting: sealed ? membership?.waitingFor ?? const [] : const [],
            names: ref.watch(signerNamesProvider),
            onName: (key) => unawaited(
              showRenameSignerSheet(context, ref, key, title: kWhoseCode),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if ((_stopped
                  ? 'The safety check changed after $yourDevice took part. '
                        'Abandon this setup and start again with a new invite.'
                  : _tapError ?? _error)
              case final error?)
            Text(
              error,
              style: AppTypography.bodySmall.copyWith(
                color: context.colors.text.warning,
              ),
            ),
          if (!sealed && !_gone && !_stopped)
            _Hint(
              text: 'You can close Zafe. It tells you when it\'s your turn.',
            ),
          if (sealed && membership != null && !_stopped && !namesBelow)
            SetupSafetyWordsCard(
              words: words,
              waiting: membership.waitingFor.length,
            ),
          if ((sealed || _stopped) && !namesBelow) ...[
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              expand: true,
              variant: AppButtonVariant.ghost,
              onPressed: _leaving ? null : () => _abandon(differ: _stopped),
              child: const Text('Abandon setup'),
            ),
          ],
          if (!sealed && !_gone && !_stopped) ...[
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              expand: true,
              variant: AppButtonVariant.ghost,
              onPressed: _leaving ? null : () => _cancel(creator: isCreator),
              child: Text(isCreator ? 'Cancel setup' : 'Leave setup'),
            ),
          ],
        ],
      ),
    );
  }

  String? _myKeyHex(VaultState vault) {
    final id = vault.identity;
    return id == null ? null : rust.identityPublicKey(seeds: id);
  }
}

class _InviteCard extends StatelessWidget {
  const _InviteCard({
    required this.invite,
    required this.vaultName,
    required this.onShare,
  });
  final String invite;
  final String vaultName;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final link = inviteLink(invite);
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
      child: Column(
        children: [
          Text(
            'Invite signers',
            style: AppTypography.bodyLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'Send it only to your co-signers, over a channel you trust. Anyone with it can join, for 3 days.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ScanQr(
            data: link,
            size: 240,
            semanticsLabel: 'QR code of the invite',
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  variant: AppButtonVariant.secondary,
                  onPressed: () {
                    onShare();
                    SharePlus.instance.share(
                      ShareParams(
                        subject: 'Zafe vault invite',
                        text: 'Join "$vaultName" on Zafe: $link',
                      ),
                    );
                  },
                  leading: const AppIcon(AppIcons.share, size: 20),
                  child: const Text('Share link'),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: CopyButton(
                  label: 'Copy',
                  text: link,
                  sensitive: true,
                  variant: AppButtonVariant.secondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NamesNote extends StatelessWidget {
  const _NamesNote();

  @override
  Widget build(BuildContext context) => Text(
    '$kWhoIsEachCode $tapWord one to name it.',
    style: AppTypography.bodySmall.copyWith(
      color: context.colors.text.secondary,
    ),
  );
}

class _MembersCard extends StatelessWidget {
  const _MembersCard({
    required this.members,
    required this.expected,
    required this.threshold,
    required this.myKeyHex,
    required this.names,
    required this.onName,
    this.waiting = const [],
  });

  final SignerNames names;
  final ValueChanged<String> onName;
  final List<String> members;
  final int expected;
  final int threshold;
  final String? myKeyHex;

  final List<String> waiting;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'Signers',
                style: AppTypography.labelLarge.copyWith(
                  color: colors.text.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${members.length} of $expected joined',
                style: AppTypography.labelMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final m in members)
            SignerRow(
              keyHex: m,
              me: myKeyHex,
              name: names.nameOf(m),
              action: m == myKeyHex ? null : AppIcons.edit,
              onTap: m == myKeyHex ? null : () => onName(m),
              trailing: waiting.contains(m)
                  ? SignerTag(
                      label: 'Waiting',
                      color: colors.text.secondary,
                      background: colors.background.neutralSubtleOpacity,
                    )
                  : null,
            ),
          for (var i = members.length; i < expected; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.border.regular),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Text(
                    'Waiting...',
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.muted,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          const _NamesNote(),
        ],
      ),
    );
  }
}

class SetupSafetyWordsCard extends StatelessWidget {
  const SetupSafetyWordsCard({
    super.key,
    required this.words,
    required this.waiting,
    this.note =
        'Read them to each other on a call or in person. $kNotInThatChat If anyone sees different words, stop.',
    this.waitingText,
    this.lead,
  });

  final String? lead;

  final String? waitingText;

  final String? words;

  final int waiting;

  final String note;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final words = this.words;
    final muted = AppTypography.bodySmall.copyWith(
      color: colors.text.darkCard.withValues(alpha: 0.7),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      decoration: BoxDecoration(
        color: colors.background.darkCard,
        borderRadius: BorderRadius.circular(AppRadii.large),
        border: Border.all(color: const Color(0x12FFFFFF), width: 1.5),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppIcon(
                AppIcons.shieldKeyhole,
                size: 20,
                color: colors.text.darkCard,
              ),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  'Safety words',
                  style: AppTypography.labelMedium.copyWith(
                    color: colors.text.darkCard,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (words == null) ...[
            AppIcon(AppIcons.loader, size: 24, color: colors.text.darkCard),
            const SizedBox(height: AppSpacing.sm),
            Text(
              waitingText ?? waitingForSigners(waiting),
              textAlign: TextAlign.center,
              style: muted,
            ),
          ] else ...[
            if (lead case final text?) ...[
              Text(
                text,
                textAlign: TextAlign.center,
                style: AppTypography.labelLarge.copyWith(
                  color: colors.text.darkCard,
                ),
              ),
              const SizedBox(height: AppSpacing.s),
            ],
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.xs,
              children: [
                for (final w in words.split(' '))
                  Text(
                    w,
                    style: AppTypography.headlineLarge.copyWith(
                      color: colors.text.darkCard,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(note, textAlign: TextAlign.center, style: muted),
          ],
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      children: [
        AppIcon(AppIcons.loader, size: 16, color: colors.icon.muted),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            text,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ),
      ],
    );
  }
}

class CreatingKeysScreen extends StatelessWidget {
  const CreatingKeysScreen({
    super.key,
    this.onAbandon,
    this.ready = false,
    this.onReady,
    this.words,
    this.mayExist = false,
    this.onBack,
  });

  final KeysWords? words;
  final bool mayExist;
  final VoidCallback? onBack;

  final bool ready;
  final VoidCallback? onReady;

  final VoidCallback? onAbandon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final large = isLargeWindow(context);
    return Scaffold(
      backgroundColor: colors.background.window,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Opacity(
            opacity: words == null || ready ? 1 : artBehindWords(context),
            child: Stack(
              children: [
                OnboardingHero(
                  'key_shards',
                  art: KeyShardsArt(assembled: ready, onAssembled: onReady),
                ),
              ],
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: box.maxHeight - 2 * AppSpacing.sm,
                  ),
                  child: IntrinsicHeight(
                    child: Column(
                      mainAxisAlignment: large
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (large)
                          SizedBox(
                            height:
                                OnboardingHero.sizeIn(
                                  MediaQuery.sizeOf(context),
                                ).height *
                                0.7,
                          ),
                        AppIcon(
                          ready ? AppIcons.check : AppIcons.loader,
                          size: 24,
                          color: colors.icon.accent,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          ready
                              ? 'Vault keys ready'
                              : words?.title ?? 'Creating your vault keys...',
                          style: AppTypography.heading.copyWith(
                            color: colors.text.accent,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          ready
                              ? 'Your key is on $thisDevice.'
                              : words?.body ?? 'Keep Zafe open.',
                          style: AppTypography.bodyMedium.copyWith(
                            color: colors.text.secondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        AppButton(
                          expand: true,
                          variant: AppButtonVariant.ghost,
                          onPressed: ready ? null : onAbandon,
                          child: Text(
                            mayExist ? kManageVaults : 'Abandon setup',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (onBack != null && !ready)
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: MobileTopNav.back(title: '', onBack: onBack),
              ),
            ),
        ],
      ),
    );
  }
}
