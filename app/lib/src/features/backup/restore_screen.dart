import 'dart:async';

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/docs_links.dart';
import '../onboarding/leave_setup.dart' show offerUnfinished;
import '../../core/errors/zafe_error_copy.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/storage/member_names.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../providers/vault_provider.dart';
import '../onboarding/onboarding_art.dart';
import '../../core/security/desktop_secrets.dart';
import '../../core/storage/old_vault.dart';
import '../../rust/api/backup.dart' as rust;
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';

part '../../desktop/desk_restore.dart';

class RestoreScreen extends ConsumerStatefulWidget {
  const RestoreScreen({super.key});

  @override
  ConsumerState<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends ConsumerState<RestoreScreen> {
  final _text = TextEditingController();
  final _textFocus = FocusNode();
  final _pass = TextEditingController();
  final _passFocus = FocusNode();
  List<int>? _file;
  String? _fileName;
  bool _busy = false;

  String? _pasteProblem;

  @override
  void dispose() {
    _text.dispose();
    _textFocus.dispose();
    _pass.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  List<int>? get _data =>
      _file ??
      (_text.text.trim().isEmpty ? null : utf8.encode(_text.text.trim()));

  Future<void> _pickFile() async {
    final PlatformFile? picked;
    final List<int> bytes;
    try {
      picked = await FilePicker.pickFile(dialogTitle: 'Choose backup file');
      if (picked == null) return;
      bytes = await picked.readAsBytes();
    } catch (_) {
      if (mounted) {
        setState(
          () => _pasteProblem =
              'Couldn\'t open the file. Try again, or paste the backup text.',
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _file = bytes;
      _fileName = picked!.name;
      _pasteProblem = null;
      _text.clear();
      _passFocus.requestFocus();
    });
  }

  Future<void> _pasteText() async {
    final pasted = await pastedBackupText();
    if (!mounted) return;
    setState(() {
      _pasteProblem = pasted.problem;
      if (pasted.text == null) return;
      _text.text = pasted.text!;
      _file = null;
      _fileName = null;
    });
    if (pasted.text != null) _passFocus.requestFocus();
  }

  Future<void> _restore() async {
    setState(() => _busy = true);
    try {
      final present = everyVaultId(ref.read(vaultProvider).vaults);
      final v = await _open(_data!, _pass.text, present);
      final notifier = ref.read(vaultProvider.notifier);
      final here = vaultWithId(ref.read(vaultProvider).vaults, v.vaultId);
      if (here != null && !here.usable) {
        if (mounted) await offerUnfinished(context, ref, here.id);
        throw const ActionCancelled();
      }
      if (v.alreadyHere) {
        throw UserFacingError('"${v.name}" is already on $thisDevice.');
      }
      final names = MemberNames.fromSigners(v.names);
      if (names.isNotEmpty) await MemberNames.write(v.vaultId, names);
      await notifier.addRestoredVault(
        vaultId: v.vaultId,
        identity: v.identitySeeds,
        material: v.material,
        invite: v.invite,
      );
      await VaultSummaries.write(v.vaultId, backedUp: true);
      if (mounted) context.go('/home');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Future<rust.ImportedVault> _open(
    List<int> data,
    String typed,
    List<String> present,
  ) async {
    try {
      return await rust.importVaultBackup(
        data: data,
        passphrase: typed,
        present: present,
      );
    } catch (e, st) {
      final tidy = typed.trim().toLowerCase().split(RegExp(r'\s+')).join(' ');
      if (tidy == typed) rethrow;
      try {
        return await rust.importVaultBackup(
          data: data,
          passphrase: tidy,
          present: present,
        );
      } catch (_) {
        Error.throwWithStackTrace(e, st);
      }
    }
  }

  bool get _old {
    final data = _data;
    return data != null && rust.isOldBackup(data: data);
  }

  void _deskRefresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) return _desk();
    final colors = context.colors;
    final old = _old;
    return ZafeScreen(
      title: 'Restore vault',
      bottom: ActionButton(
        label: 'Restore vault',
        busyLabel: 'Decrypting...',
        enabled: _data != null && !old && _pass.text.isNotEmpty,
        onPressed: _restore,
      ),
      children: [
        const OnboardingBanner('restore_key'),
        const SizedBox(height: AppSpacing.s),
        Text(
          'Your key comes back on $thisDevice. If you still have the old one, remove the vault there. If it was stolen, ask another signer to replace you.',
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          leading: const AppIcon(AppIcons.importWallet, size: 20),
          onPressed: _busy ? null : _pickFile,
          child: Text(_fileName ?? 'Choose backup file'),
        ),
        if (_fileName == null) ...[
          const SizedBox(height: AppSpacing.s),
          Center(
            child: Text(
              'or paste the backup text',
              style: AppTypography.labelMedium.copyWith(
                color: colors.text.muted,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          MobileTextField(
            secret: true,
            controller: _text,
            focusNode: _textFocus,
            hintText: 'zafe-backup-v1:...',
            onChanged: (_) => setState(() {
              _file = null;
              _fileName = null;
              _pasteProblem = null;
            }),
            trailing: GestureDetector(
              onTap: _pasteText,
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.background.neutralSubtleOpacity,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Paste',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
            ),
          ),
        ],
        if (_pasteProblem != null)
          Padding(
            padding: const EdgeInsets.only(
              top: AppSpacing.xs,
              left: AppSpacing.xxs,
            ),
            child: Text(
              _pasteProblem!,
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.destructive,
              ),
            ),
          ),
        if (old) ...[
          const SizedBox(height: AppSpacing.s),
          Text(
            kOldBackupMessage,
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.destructive,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Text(
          'Backup words',
          style: AppTypography.labelLarge.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        MobileTextField(
          secret: true,
          controller: _pass,
          focusNode: _passFocus,
          hintText: 'The 12 words from your backup',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.s),
        AppButton(
          expand: true,
          variant: AppButtonVariant.ghost,
          onPressed: _busy ? null : () => context.push('/no-backup'),
          child: const Text('I don\'t have a backup'),
        ),
        AppButton(
          expand: true,
          variant: AppButtonVariant.ghost,
          onPressed: () => unawaited(
            launchUrl(
              Uri.parse(kDocsOldVaultsUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
          child: const Text('My vault is in the old app'),
        ),
      ],
    );
  }
}

const _backupTextPrefix = 'zafe-backup-v';

typedef PastedBackup = ({String? text, String? problem});

@visibleForTesting
Future<PastedBackup> pastedBackupText() async {
  final text =
      (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
  if (text.isEmpty) {
    return (
      text: null,
      problem:
          'Nothing on the clipboard. Copy the backup text again, or choose the file.',
    );
  }
  if (!text.startsWith(_backupTextPrefix)) {
    return (
      text: null,
      problem: 'That isn\'t backup text. It starts with zafe-backup-v1:',
    );
  }
  return (text: text, problem: null);
}
