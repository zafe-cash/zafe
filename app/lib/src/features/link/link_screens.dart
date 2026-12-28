import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../desktop/desk_dial.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_document.dart';
import '../../desktop/desk_group.dart';
import '../../desktop/desk_words.dart';
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_page.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/storage/zafe_paths.dart';
import '../../core/theme/app_theme.dart';
import '../../core/layout/mobile/seen_gate.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../payments/payment_widgets.dart' show InfoStrip;
import '../signers/safety_words.dart';
import '../../core/widgets/app_confirm.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/mobile_review_row.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/point_row.dart';
import '../../notifications/vault_watch.dart' show scheduleLinkNotice;
import '../../providers/linked_computers_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/error.dart';
import '../../rust/api/link.dart' as rust_link;
import '../onboarding/onboarding_art.dart';
import '../onboarding/setup_screen.dart' show SetupSafetyWordsCard;
import '../vaults/vault_emblem.dart';
import 'link_records.dart';

part '../../desktop/desk_linked_computers.dart';

final _kUnknownComputer =
    'If you restored $thisDevice, it may be your own computer: unlink it and link it again. If not, someone may have your key and can approve as you. Unlink it, tell the other signers, and ask one of them to replace you.';
const _kWhatItSees =
    'Until you unlink it, it sees the balance, every payment and the signers\' names. What it has seen stays on it.';

Future<void> startLink(BuildContext context, WidgetRef ref) async {
  final vault = ref.read(vaultProvider);
  if (!vault.canSign) return;
  final name =
      ref.read(activeVaultNameProvider) ?? vault.summary?.name ?? 'this vault';
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Link a computer to $name',
    action: 'Link',
  )) {
    return;
  }
  if (!context.mounted) return;
  final code = await context.push<String>('/scan-link');
  if (code == null || !context.mounted) return;
  final again = await context.push<bool>('/link-check', extra: code);
  if (again == true && context.mounted) await startLink(context, ref);
}

class LinkIntroView extends StatelessWidget {
  const LinkIntroView({
    super.key,
    required this.onScan,
    this.onBack,
    this.unchecked = false,
  });
  final bool unchecked;
  final VoidCallback onScan;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => isDesktopPlatform
      ? _DeskLinkIntro(this)
      : ZafeScreen(
          title: 'Link a computer',
          onBack: onBack,
          bottom: AppButton(
            expand: true,
            leading: const AppIcon(AppIcons.qr, size: 20),
            onPressed: onScan,
            child: const Text('Scan its code'),
          ),
          children: [
            if (unchecked) ...[
              const InfoStrip(
                'Couldn\'t check with the vault\'s server',
                body: 'A computer may already be linked.',
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            const OnboardingBanner('link_window'),
            const SizedBox(height: AppSpacing.md),
            MobileSurfaceCard(
              cornerRadius: AppRadii.large,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PointRow(
                    icon: AppIcons.eye,
                    title: 'Sees the vault',
                    body:
                        'The balance, every payment and who signs, on a bigger screen.',
                  ),
                  PointRow(
                    icon: AppIcons.edit,
                    title: 'Drafts payments',
                    body: 'You check and propose them on $thisDevice.',
                  ),
                  PointRow(
                    icon: AppIcons.lock,
                    title: 'Never signs',
                    body: 'Your key stays on $thisDevice.',
                    last: true,
                  ),
                ],
              ),
            ),
          ],
        );
}

class ComputerRowView extends StatelessWidget {
  const ComputerRowView({
    super.key,
    required this.title,
    required this.detail,
    this.warning = false,
    this.error,
    this.onTap,
  });

  final String title;
  final String detail;
  final bool warning;
  final String? error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final large = MediaQuery.textScalerOf(context).scale(1) >= 1.4;
    final unlink = onTap == null
        ? null
        : Text(
            'Unlink',
            style: AppTypography.labelLarge.copyWith(color: colors.text.brand),
          );
    final row = Container(
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          MobileReviewIconBadge(
            child: AppIcon(
              warning ? AppIcons.warning : AppIcons.monitor,
              size: 20,
              color: warning ? colors.text.warning : colors.icon.regular,
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  error ?? detail,
                  style: AppTypography.labelMedium.copyWith(
                    color: warning || error != null
                        ? colors.text.warning
                        : colors.text.secondary,
                  ),
                ),
                if (unlink != null && large) ...[
                  const SizedBox(height: AppSpacing.xs),
                  unlink,
                ],
              ],
            ),
          ),
          if (unlink != null && !large) ...[
            const SizedBox(width: AppSpacing.s),
            unlink,
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return AppTappable(
      onTap: onTap,
      semanticsLabel: 'Unlink $title, ${error ?? detail}',
      child: ExcludeSemantics(child: row),
    );
  }
}

class LinkedComputersView extends StatelessWidget {
  const LinkedComputersView({
    super.key,
    required this.rows,
    required this.now,
    required this.onUnlink,
    required this.onLinkAnother,
    this.outOfDate = false,
    this.unlinking = const {},
    this.errors = const {},
    this.onBack,
  });

  final List<ComputerRow> rows;
  final DateTime now;
  final ValueChanged<ComputerRow> onUnlink;
  final VoidCallback onLinkAnother;
  final bool outOfDate;
  final Set<String> unlinking;
  final Map<String, String> errors;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (isDesktopPlatform) return _DeskLinkedComputers(this);
    return ZafeScreen(
      title: rows.length > 1 ? 'Linked computers' : 'Linked computer',
      onBack: onBack,
      children: [
        if (outOfDate) ...[
          const InfoStrip(
            'Couldn\'t check with the vault\'s server',
            body: 'This list may be out of date.',
          ),
          const SizedBox(height: AppSpacing.s),
        ],
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.s),
          MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            padding: rows[i].unknown && !rows[i].revoked
                ? const EdgeInsets.fromLTRB(
                    AppSpacing.sm,
                    0,
                    AppSpacing.sm,
                    AppSpacing.sm,
                  )
                : const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ComputerRowView(
                  title: rows[i].name,
                  detail: unlinking.contains(rows[i].reader)
                      ? 'Unlinking...'
                      : rows[i].detail(now),
                  warning: rows[i].unknown && !rows[i].revoked,
                  error: errors[rows[i].reader],
                  onTap: rows[i].revoked || unlinking.contains(rows[i].reader)
                      ? null
                      : () => onUnlink(rows[i]),
                ),
                if (rows[i].unknown && !rows[i].revoked)
                  Text(
                    _kUnknownComputer,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (rows.where((r) => !r.revoked).length < 2) ...[
          const SizedBox(height: AppSpacing.md),
          AppButton(
            expand: true,
            variant: AppButtonVariant.secondary,
            leading: const AppIcon(AppIcons.plus, size: 20),
            onPressed: onLinkAnother,
            child: const Text('Link another computer'),
          ),
        ],
      ],
    );
  }
}

class LinkedComputersScreen extends ConsumerStatefulWidget {
  const LinkedComputersScreen({super.key});

  @override
  ConsumerState<LinkedComputersScreen> createState() =>
      _LinkedComputersScreenState();
}

class _LinkedComputersScreenState extends ConsumerState<LinkedComputersScreen> {
  final Map<String, String> _errors = {};
  final Set<String> _unlinking = {};

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(linkedComputersProvider.notifier).refresh(),
    );
  }

  Future<void> _unlink(ComputerRow row) async {
    final ok = await showAppConfirm(
      context,
      title: unlinkTitle(row.name),
      body: 'It stops seeing this vault. What it already saw stays on it.',
      confirmLabel: 'Unlink',
    );
    if (!ok || !mounted) return;
    setState(() {
      _errors.remove(row.reader);
      _unlinking.add(row.reader);
    });
    try {
      await ref.read(linkedComputersProvider.notifier).unlink(row.reader);
    } catch (e) {
      _errors[row.reader] = stillLinked(e);
    } finally {
      _unlinking.remove(row.reader);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(linkedComputersProvider);
    if (!state.anyLinked) {
      return LinkIntroView(
        unchecked: state.error != null,
        onScan: () => unawaited(startLink(context, ref)),
      );
    }
    return LinkedComputersView(
      rows: state.shown,
      now: DateTime.now(),
      errors: _errors,
      outOfDate: state.error != null,
      unlinking: _unlinking,
      onUnlink: (row) => unawaited(_unlink(row)),
      onLinkAnother: () => unawaited(startLink(context, ref)),
    );
  }
}

String unlinkTitle(String name) =>
    'Unlink this ${name == 'Computer' ? 'computer' : name}?';

String stillLinked(Object e) =>
    'Still linked. ${zafeErrorMessage(e, fallback: 'Try again.')}';

class LinkCheckView extends StatelessWidget {
  const LinkCheckView({
    super.key,
    required this.vaultId,
    required this.vaultName,
    required this.rule,
    required this.words,
    required this.onMatch,
    required this.onMismatch,
    this.busy = false,
    this.onBack,
  });

  final String vaultId;
  final String vaultName;
  final String rule;
  final String? words;
  final Future<void> Function() onMatch;
  final VoidCallback onMismatch;
  final bool busy;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (isDesktopPlatform) return _DeskLinkCheck(this);
    final ready = words != null && !busy;
    return ZafeScreen(
      title: 'Link this computer?',
      onBack: onBack,
      commits: true,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ActionButton(
            label: kComparedAndMatch,
            busyLabel: 'Linking...',
            icon: AppIcons.check,
            enabled: words != null,
            afterSeen: true,
            onPressed: onMatch,
          ),
          const SizedBox(height: AppSpacing.xs),
          AppButton(
            expand: true,
            variant: AppButtonVariant.ghost,
            onPressed: ready ? onMismatch : null,
            child: const Text(kDontMatch),
          ),
        ],
      ),
      children: [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Row(
            children: [
              VaultEmblem(vaultId: vaultId),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vaultName,
                      style: AppTypography.labelLarge.copyWith(
                        color: colors.text.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      rule,
                      style: AppTypography.labelMedium.copyWith(
                        color: colors.text.secondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        MustSee(
          what: words ?? '',
          child: SetupSafetyWordsCard(
            words: words,
            waiting: words == null ? 1 : 0,
            note:
                'Compare them with your computer\'s screen. Link only a computer in front of you.',
            waitingText: 'Waiting for your computer',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        MustSee(
          what: vaultName,
          child: Text(
            _kWhatItSees,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ),
      ],
    );
  }
}

class LinkFailedView extends StatelessWidget {
  const LinkFailedView({
    super.key,
    required this.title,
    required this.body,
    required this.onScanAgain,
    this.onBack,
  });

  final String title;
  final String body;
  final VoidCallback onScanAgain;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) {
      return DeskColumnPage(
        title: title,
        sub: body,
        onBack: onBack,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: DeskButton(
              label: 'Scan again',
              leading: DeskIcons.qr,
              large: true,
              onPressed: onScanAgain,
            ),
          ),
        ],
      );
    }
    final colors = context.colors;
    return ZafeScreen(
      title: title,
      onBack: onBack,
      bottom: AppButton(
        expand: true,
        leading: const AppIcon(AppIcons.qr, size: 20),
        onPressed: onScanAgain,
        child: const Text('Scan again'),
      ),
      children: [
        Text(
          body,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}

String linkErrorText(Object e, String vaultName) {
  if (e is ZafeError) {
    switch (e.kind) {
      case ZafeErrorKind.linkOtherServer:
        return '$vaultName is on ${e.message}. Set that server on the computer, then scan again.';
      case ZafeErrorKind.relayOutdated:
        return 'This server can\'t link computers yet.';
      case ZafeErrorKind.unlinked:
        return 'Show a new code on your computer.';
      default:
        break;
    }
  }
  return zafeErrorMessage(
    e,
    fallback: 'Couldn\'t link. Show a new code on the computer and scan again.',
  );
}

class LinkSteps {
  const LinkSteps({
    required this.grant,
    required this.words,
    required this.send,
    required this.refuse,
  });

  final Future<void> Function() grant;
  final Future<String?> Function() words;
  final Future<bool> Function() send;
  final Future<void> Function() refuse;

  static Future<LinkSteps> bridge({
    required String vaultId,
    required List<int> seeds,
    required List<int> material,
    required String code,
  }) async {
    final stateDir = await (await ZafePaths.get()).stateDir(vaultId);
    return LinkSteps(
      grant: () => rust_link.linkGrant(
        stateDir: stateDir,
        seeds: seeds,
        material: material,
        code: code,
      ),
      words: () =>
          rust_link.linkWords(seeds: seeds, material: material, code: code),
      send: () => rust_link.linkSendMaterial(
        stateDir: stateDir,
        seeds: seeds,
        material: material,
        code: code,
      ),
      refuse: () => rust_link.linkRefuse(
        stateDir: stateDir,
        seeds: seeds,
        material: material,
        code: code,
      ),
    );
  }
}

class LinkCheckScreen extends ConsumerStatefulWidget {
  const LinkCheckScreen({
    super.key,
    required this.code,
    this.steps,
    this.poll = const Duration(seconds: 1),
  });
  final String code;

  final LinkSteps? steps;
  final Duration poll;

  @override
  ConsumerState<LinkCheckScreen> createState() => _LinkCheckScreenState();
}

enum _Stage { granting, words, sending, linked, failed }

class _LinkCheckScreenState extends ConsumerState<LinkCheckScreen> {
  _Stage _stage = _Stage.granting;
  String? _words;
  String _failTitle = 'Not linked';
  String _failBody = '';
  rust_link.LinkCodeInfo? _info;
  late final String _vaultId = ref.read(vaultProvider).activeId!;
  late final String _vaultName =
      ref.read(activeVaultNameProvider) ??
      ref.read(vaultProvider).summary?.name ??
      'This vault';
  late final LinkedComputersNotifier _computers = ref.read(
    linkedComputersProvider.notifier,
  );
  late final Future<LinkSteps> _steps = () {
    final given = widget.steps;
    if (given != null) return Future.value(given);
    final vault = ref.read(vaultProvider);
    return LinkSteps.bridge(
      vaultId: _vaultId,
      seeds: vault.identity!,
      material: vault.material!,
      code: widget.code,
    );
  }();
  bool _refused = false;
  bool _grantSettled = false;

  static const _materialWait = Duration(minutes: 2);

  @override
  void initState() {
    super.initState();
    unawaited(_grant());
  }

  bool _expired(rust_link.LinkCodeInfo info) =>
      info.expiresAt <=
      BigInt.from(DateTime.now().millisecondsSinceEpoch ~/ 1000);

  Future<void> _grant() async {
    try {
      _info = rust_link.parseLinkCode(text: widget.code);
    } catch (e) {
      return _fail('Not linked', linkErrorText(e, _vaultName));
    }
    final info = _info!;
    if (_expired(info)) {
      return _fail(
        'Not linked',
        'That code expired. Scan the new one on your computer.',
      );
    }
    grantedThisRun.add(info.readerHex);
    await LinkRecords.put(
      _vaultId,
      LinkRecord(
        reader: info.readerHex,
        device: info.device,
        at: DateTime.now(),
        state: LinkState.pending,
      ),
    );
    final steps = await _steps;
    try {
      try {
        await steps.grant();
      } finally {
        _grantSettled = true;
      }
      String? words;
      while (words == null && mounted && _stage == _Stage.granting) {
        words = await steps.words();
        if (words != null) break;
        if (_expired(info)) {
          await _refuse();
          return _fail(
            'Not linked',
            'That code expired. Scan the new one on your computer.',
          );
        }
        await Future<void>.delayed(widget.poll);
      }
      if (!mounted || words == null || _stage != _Stage.granting) {
        await _refuse();
        return;
      }
      setState(() {
        _words = words;
        _stage = _Stage.words;
      });
    } catch (e) {
      final kind = e is ZafeError ? e.kind : null;
      final nothingGranted = const {
        ZafeErrorKind.linkExpired,
        ZafeErrorKind.linkOtherServer,
        ZafeErrorKind.linkBadCode,
        ZafeErrorKind.tooManyReaders,
        ZafeErrorKind.linkTaken,
        ZafeErrorKind.relayOutdated,
      }.contains(kind);
      if (nothingGranted) {
        await LinkRecords.drop(_vaultId, info.readerHex);
      } else {
        await _refuse();
      }
      _fail('Not linked', linkErrorText(e, _vaultName));
    }
  }

  Future<void> _refuse() async {
    final info = _info;
    if (info == null || _refused) return;
    final settled = _grantSettled;
    _refused = settled;
    try {
      await (await _steps).refuse();
      await LinkRecords.drop(_vaultId, info.readerHex);
    } catch (_) {
      _refused = false;
    }
  }

  void _fail(String title, String body) {
    if (!mounted) return;
    setState(() {
      _stage = _Stage.failed;
      _failTitle = title;
      _failBody = body;
    });
  }

  Future<void> _match() async {
    final info = _info;
    if (info == null || _stage != _Stage.words) return;
    setState(() => _stage = _Stage.sending);
    final steps = await _steps;
    final deadline = DateTime.now().add(_materialWait);
    try {
      var sent = false;
      while (!sent && DateTime.now().isBefore(deadline)) {
        sent = await steps.send();
        if (!sent) await Future<void>.delayed(widget.poll);
      }
      if (!sent) {
        await _refuse();
        return _fail(
          'Not linked',
          'Your computer didn\'t answer. Show a new code on it and scan again.',
        );
      }
      final now = DateTime.now();
      final noticeAt = linkNoticeTime(now);
      await LinkRecords.put(
        _vaultId,
        LinkRecord(
          reader: info.readerHex,
          device: info.device,
          at: now,
          state: LinkState.linked,
          noticeAt: noticeAt,
        ),
      );
      unawaited(
        scheduleLinkNotice(
          vaultId: _vaultId,
          reader: info.readerHex,
          delay: noticeAt.difference(now),
        ),
      );
      _stage = _Stage.linked;
      unawaited(_computers.refresh());
      if (mounted) context.pop();
    } catch (e) {
      await _refuse();
      _fail('Not linked', linkErrorText(e, _vaultName));
    }
  }

  Future<void> _mismatch() async {
    await _refuse();
    _fail(
      'Not linked',
      'Someone else may have seen the code. Show a new one on the computer and scan again.',
    );
  }

  void _leave() {
    if (_stage == _Stage.words) unawaited(_refuse());
    if (_stage != _Stage.sending) context.pop();
  }

  @override
  void dispose() {
    if (_stage == _Stage.words) unawaited(_refuse());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_stage == _Stage.failed) {
      return LinkFailedView(
        title: _failTitle,
        body: _failBody,
        onScanAgain: () => context.pop(true),
        onBack: () => context.pop(),
      );
    }
    final summary = ref.watch(vaultProvider).summary;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: LinkCheckView(
        vaultId: _vaultId,
        vaultName: ref.watch(activeVaultNameProvider) ?? summary?.name ?? '',
        rule: summary == null
            ? ''
            : '${summary.threshold} of ${summary.members.length} to send',
        words: _words,
        busy: _stage == _Stage.sending,
        onMatch: _match,
        onMismatch: () => unawaited(_mismatch()),
        onBack: _leave,
      ),
    );
  }
}
