import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/platform/save_folder.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/platform/sensitive_clipboard.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/storage/member_names.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/clipboard_countdown.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../providers/proposals_provider.dart';
import '../payments/payment_widgets.dart' show showCancelConfirm;
import '../../providers/vault_address_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../core/widgets/line_icon.dart';
import 'backup_prompt_screen.dart' show backupStatusProvider;
import '../../rust/api/backup.dart' as rust;

import 'package:flutter/foundation.dart' show listEquals;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../../core/errors/sync_failure.dart';
import '../../core/errors/zafe_error_copy.dart' show UserFacingError;
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_document.dart' show DeskTitle;
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';

part '../../desktop/desk_export.dart';

const kKeepApart =
    'Keep the file and the words in different places. Anyone with both can sign for you.';

const kDidYouSave = 'Did you save the backup?';
const kSavedIt = 'I saved it';

class ExportScreen extends ConsumerStatefulWidget {
  const ExportScreen({super.key, this.thenHome = false});
  final bool thenHome;

  @override
  ConsumerState<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends ConsumerState<ExportScreen> {
  late final List<String> _words = rust
      .suggestBackupPassphrase()
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toList();

  late final List<int> _asked = () {
    final rng = math.Random.secure();
    final picked = <int>{};
    while (picked.length < 3) {
      picked.add(rng.nextInt(_words.length));
    }
    return picked.toList()..sort();
  }();
  final _answers = [for (var i = 0; i < 3; i++) TextEditingController()];
  final _focus = [for (var i = 0; i < 3; i++) FocusNode()];
  final _deskCreate = GlobalKey<DeskActionButtonState>();

  late VaultState _opened = ref.read(vaultProvider);
  late String? _name = ref.read(activeVaultNameProvider);

  VaultState get _vault {
    final now = ref.read(vaultProvider);
    return now.activeId == _opened.activeId ? _opened = now : _opened;
  }

  Uint8List? get _keysNow {
    final id = _opened.activeId;
    final listed = ref.read(vaultProvider).vaults.where((v) => v.id == id);
    return listed.firstOrNull?.material ?? _vault.material;
  }

  Uint8List? _keysInBackup;
  bool _asksIfSaved = false;

  bool _showWords = true;
  rust.ExportedBackup? _done;
  bool _isKept = false;
  bool _wasRefused = false;
  bool _otherHistory = false;
  DateTime? _wordsCopiedAt;
  DateTime? _textCopiedAt;

  @override
  void dispose() {
    for (final c in _answers) {
      c.dispose();
    }
    for (final f in _focus) {
      f.dispose();
    }
    super.dispose();
  }

  bool _matches(int i) =>
      _answers[i].text.trim().toLowerCase() == _words[_asked[i]].toLowerCase();

  bool get _checked =>
      [for (var i = 0; i < 3; i++) _matches(i)].every((m) => m);

  bool _writing = false;
  bool get _needsHistory {
    if (_done != null) return false;
    return _wasRefused ||
        isHistoryDamaged(ref.watch(proposalsProvider.select((p) => p.error)));
  }

  Future<void> _reloadHistory() async {
    try {
      await ref.read(proposalsProvider.notifier).reloadHistory();
    } catch (e) {
      if (mounted) setState(() => _otherHistory = showsOtherHistory(e));
      rethrow;
    }
    if (!mounted) return;
    setState(() {
      _otherHistory = false;
      _wasRefused = false;
    });
  }

  Future<void> _export() async {
    try {
      await _makeBackup();
    } catch (e) {
      if (mounted && isHistoryDamaged(e)) setState(() => _wasRefused = true);
      rethrow;
    }
  }

  Future<void> _makeBackup() async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Export a backup',
      action: 'Export',
    )) {
      throw const ActionCancelled();
    }
    if (mounted) setState(() => _writing = true);
    try {
      await _write();
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _write() async {
    final vault = _vault;
    final keys = _keysNow;
    final names = MemberNames.toSigners(
      await MemberNames.read(vault.activeId!),
    );
    final backup = await rust.exportVaultBackup(
      seeds: vault.identity!,
      material: keys!,
      invite: vault.invite!,
      names: names,
      passphrase: _words.join(' '),
    );
    if (!mounted) return;
    setState(() {
      _done = backup;
      _keysInBackup = keys;
    });
  }

  String get _fileName {
    final name = _name ?? 'vault';
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-');
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'Zafe-$safe-${d.year}-${two(d.month)}-${two(d.day)}.zafebackup';
  }

  Future<void> _saved() async {
    if (!listEquals(_keysNow, _keysInBackup)) {
      throw const UserFacingError(
        'The vault changed after this backup was made. Back it up again.',
      );
    }
    await VaultSummaries.write(
      _opened.activeId!,
      backedUp: true,
      backedUpAt: DateTime.now(),
    );
    ref.invalidate(backupStatusProvider);
    ref.read(vaultAddressProvider.notifier).backupSaved();
    if (mounted) setState(() => _isKept = true);
    unawaited(ref.read(proposalsProvider.notifier).refreshFresh());
  }

  void _leave() {
    if (!widget.thenHome && context.canPop()) return context.pop();
    context.go('/home');
  }

  Future<void> _back() async {
    if (_done != null && !_isKept) {
      final leaves = await showCancelConfirm(
        context,
        title: 'Leave without the backup?',
        body: [
          'The 12 words open nothing without it. You\'d start again with new words.',
          if (_asksIfSaved) 'If you saved it, tap Stay, then $kSavedIt.',
        ].join(' '),
        confirmLabel: 'Leave',
        keepLabel: 'Stay',
      );
      if (!leaves || !mounted) return;
      return context.pop();
    }
    if (_isKept) return _leave();
    context.pop();
  }

  Widget _guarded(Widget child) => PopScope(
    canPop: _done == null || (_isKept && !widget.thenHome),
    onPopInvokedWithResult: (popped, _) {
      if (!popped) unawaited(_back());
    },
    child: child,
  );

  Future<void> _saveFile() async {
    final backup = _done!;
    Uri? where;
    try {
      where = await FilePicker.saveFile(
        dialogTitle: 'Save backup file',
        initialDirectory: await saveFolder(),
        fileName: _fileName,
        bytes: Uint8List.fromList(backup.bytes),
      );
    } catch (_) {
      throw const UserFacingError('Backup not saved. Try again.');
    }
    if (where == null) throw const ActionCancelled();
    await _savedAndLeave();
  }

  Future<void> _shareFile() async {
    final backup = _done!;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$_fileName');
    await file.writeAsBytes(backup.bytes, flush: true);
    final ShareResultStatus status;
    try {
      final result = await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], fileNameOverrides: [_fileName]),
      );
      status = result.status;
    } finally {
      unawaited(file.delete().then<void>((_) {}, onError: (_) {}));
    }
    if (status == ShareResultStatus.success) return _savedAndLeave();
    if (mounted && status == ShareResultStatus.unavailable) {
      setState(() => _asksIfSaved = true);
    }
    throw const ActionCancelled();
  }

  Future<void> _savedAndLeave() async {
    await _saved();
    if (mounted) _leave();
  }

  Future<void> _copyText() async {
    await copySecret(_done!.text);
    if (!mounted) return;
    setState(() {
      _textCopiedAt = DateTime.now();
      _asksIfSaved = true;
    });
  }

  String _nameNow() {
    final now = ref.watch(activeVaultNameProvider);
    if (now != null && ref.read(vaultProvider).activeId == _opened.activeId) {
      _name = now;
    }
    return _name ?? 'this vault';
  }

  void _deskSet(VoidCallback change) => setState(change);

  @override
  Widget build(BuildContext context) {
    return _guarded(isDesktopPlatform ? _desk() : _phone(context));
  }

  Widget _phone(BuildContext context) {
    final colors = context.colors;
    final name = _nameNow();
    if (_done != null) {
      return ZafeScreen(
        key: const ValueKey('Backup ready'),
        title: 'Backup ready',
        onBack: _back,
        bottom: _asksIfSaved
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    kDidYouSave,
                    textAlign: TextAlign.center,
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s),
                  ActionButton(label: kSavedIt, onPressed: _savedAndLeave),
                ],
              )
            : null,
        children: [
          _Note(
            icon: AppIcons.checkCircle,
            iconColor: colors.icon.brand,
            text: kKeepApart,
          ),
          const SizedBox(height: AppSpacing.md),
          ActionButton(
            label: 'Save backup file',
            icon: AppIcons.arrowDownCircle,
            resetAfterDone: true,
            variant: _asksIfSaved
                ? AppButtonVariant.secondary
                : AppButtonVariant.primary,
            onPressed: _saveFile,
          ),
          const SizedBox(height: AppSpacing.s),
          ActionButton(
            label: 'Share backup file',
            icon: AppIcons.share,
            resetAfterDone: true,
            variant: AppButtonVariant.secondary,
            onPressed: _shareFile,
          ),
          const SizedBox(height: AppSpacing.s),
          ActionButton(
            label: 'Copy as text',
            icon: AppIcons.copy,
            doneLabel: 'Copied',
            resetAfterDone: true,
            variant: AppButtonVariant.secondary,
            onPressed: _copyText,
          ),
          if (_textCopiedAt != null) ...[
            const SizedBox(height: AppSpacing.xs),
            ClipboardCountdown(copiedAt: _textCopiedAt!),
          ],
        ],
      );
    }

    if (_needsHistory) {
      return ZafeScreen(
        key: const ValueKey('Back up vault'),
        title: 'Back up vault',
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ActionButton(
              label: reloadHistoryLabel,
              busyLabel: 'Getting history...',
              errorFallback: 'Couldn\'t get the history.',
              onPressed: _reloadHistory,
            ),
            if (_otherHistory) ...[
              const SizedBox(height: AppSpacing.xs),
              AppButton(
                expand: true,
                variant: AppButtonVariant.secondary,
                onPressed: () => context.push('/status'),
                child: const Text('Open Status'),
              ),
            ],
          ],
        ),
        children: [
          _Note(
            icon: AppIcons.warning,
            iconColor: colors.icon.accent,
            text: '$backUpNeedsHistory Your funds are safe.',
          ),
        ],
      );
    }

    if (_showWords) {
      return ZafeScreen(
        key: const ValueKey('Back up vault'),
        title: 'Back up vault',
        bottom: AppButton(
          expand: true,
          onPressed: () => setState(() => _showWords = false),
          child: const Text('I saved them'),
        ),
        children: [
          _Note(
            icon: AppIcons.lock,
            iconColor: colors.icon.accent,
            text:
                'Your backup of "$name" is two things: these 12 words, and a file you save next. You need both.',
          ),
          const SizedBox(height: AppSpacing.md),
          BackupWordGrid(words: _words),
          const SizedBox(height: AppSpacing.sm),
          ActionButton(
            label: 'Copy words',
            icon: AppIcons.copy,
            doneLabel: 'Copied',
            resetAfterDone: true,
            variant: AppButtonVariant.secondary,
            onPressed: () async {
              await copySecret(_words.join(' '));
              if (mounted) setState(() => _wordsCopiedAt = DateTime.now());
            },
          ),
          if (_wordsCopiedAt != null) ...[
            const SizedBox(height: AppSpacing.xs),
            ClipboardCountdown(copiedAt: _wordsCopiedAt!),
          ],
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Write them down or keep them in a password manager. After this backup is made, Zafe can\'t show them.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
      );
    }

    return ZafeScreen(
      key: const ValueKey('Check your words'),
      title: 'Check your words',
      bottom: ActionButton(
        label: 'Create backup',
        busyLabel: 'Encrypting...',
        enabled: _checked,
        onPressed: _export,
      ),
      children: [
        for (var i = 0; i < 3; i++) ...[
          Text(
            'Word ${_asked[i] + 1}',
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          MobileTextField(
            secret: true,
            controller: _answers[i],
            focusNode: _focus[i],
            onChanged: (_) => setState(() {}),
          ),
          if (_answers[i].text.trim().isNotEmpty && !_matches(i))
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                "That's not word ${_asked[i] + 1}",
                style: AppTypography.bodySmall.copyWith(
                  color: colors.text.destructive,
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
        ],
        AppButton(
          variant: AppButtonVariant.ghost,
          onPressed: () => setState(() => _showWords = true),
          child: const Text('Show the words again'),
        ),
      ],
    );
  }
}

class BackupWordGrid extends StatelessWidget {
  const BackupWordGrid({super.key, required this.words});
  final List<String> words;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final oneColumn = MediaQuery.textScalerOf(context).scale(16) > 21;
    final half = oneColumn ? words.length : (words.length / 2).ceil();
    Widget column(int from, int to) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = from; i < to; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${i + 1}'.padLeft(2),
                      style: TextStyle(color: colors.text.secondary),
                    ),
                    TextSpan(text: '  ${words[i]}'),
                  ],
                ),
                style: AppTypography.mono.copyWith(
                  height: 1.6,
                  color: colors.text.primary,
                ),
              ),
            ),
        ],
      ),
    );
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [column(0, half), if (!oneColumn) column(half, words.length)],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({
    required this.icon,
    required this.iconColor,
    required this.text,
  });
  final String icon;
  final Color iconColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LineIcon(
            size: 20,
            line: AppTypography.bodySmall,
            icon: AppIcon(icon, size: 20, color: iconColor),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              text,
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
