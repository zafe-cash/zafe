import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/docs_links.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/desktop_secrets.dart' show thisDevice;
import '../../core/storage/zafe_paths.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/point_row.dart';
import '../../providers/vault_provider.dart';
import '../home/home_screen.dart' show NoticeCard;
import 'old_vault_words.dart';

const kOldVaultPath = '/old-vault';

class OldVaultSeen {
  static Future<File> _file(String vaultId) async =>
      File('${(await ZafePaths.get()).vaultDir(vaultId)}/old_vault_seen.txt');

  static String _mark(String? end) => end ?? 'no date';

  static Future<bool> read(String vaultId, {String? end = kOldVaultsEnd}) =>
      _file(vaultId).then((f) => readFrom(f, end: end));

  static Future<void> write(String vaultId, {String? end = kOldVaultsEnd}) =>
      _file(vaultId).then((f) => writeTo(f, end: end));

  static Future<bool> readFrom(File file, {String? end}) async {
    try {
      return await file.readAsString() == _mark(end);
    } catch (_) {
      return false;
    }
  }

  static Future<void> writeTo(File file, {String? end}) async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(_mark(end), flush: true);
    } catch (_) {}
  }
}

final oldVaultSeenProvider = FutureProvider.autoDispose<bool>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  return id == null || await OldVaultSeen.read(id);
});

class OldVaultCard extends ConsumerWidget {
  const OldVaultCard({super.key, this.end = kOldVaultsEnd});

  final String? end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(oldVaultSeenProvider).value != false) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: NoticeCard(
        title: kOldVaultTitle,
        body: oldVaultCardBody(end),
        whole: true,
        onTap: () => context.push(kOldVaultPath),
      ),
    );
  }
}

class OldVaultNoticeScreen extends ConsumerWidget {
  const OldVaultNoticeScreen({super.key});

  Future<void> _gotIt(BuildContext context, WidgetRef ref) async {
    final id = ref.read(vaultProvider).activeId;
    if (id != null) await OldVaultSeen.write(id);
    if (!context.mounted) return;
    ref.invalidate(oldVaultSeenProvider);
    context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => ZafeScreen(
    title: 'This vault',
    bottom: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          expand: true,
          onPressed: () => unawaited(_gotIt(context, ref)),
          child: const Text('Got it'),
        ),
        const SizedBox(height: AppSpacing.xs),
        AppButton(
          expand: true,
          variant: AppButtonVariant.ghost,
          onPressed: () => unawaited(
            launchUrl(
              Uri.parse(kDocsOldVaultsUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
          child: const Text('Read the guide'),
        ),
      ],
    ),
    children: [
      OldVaultNoticeBody(
        canSign: ref.watch(vaultProvider.select((v) => v.canSign)),
      ),
    ],
  );
}

class OldVaultNoticeBody extends StatelessWidget {
  const OldVaultNoticeBody({
    super.key,
    required this.canSign,
    this.end = kOldVaultsEnd,
  });

  final bool canSign;
  final String? end;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          kOldVaultTitle,
          style: AppTypography.title.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          kOldVaultWhy,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const PointRow(
          icon: AppIcons.checkCircle,
          title: 'Your money is safe now',
          body: 'You can receive and pay as before.',
        ),
        PointRow(
          icon: AppIcons.plane,
          title: oldVaultMoveTitle(end),
          body: oldVaultMoveBody(end),
        ),
        if (canSign)
          PointRow(
            icon: AppIcons.lock,
            title: 'Keep Zafe and a backup',
            body:
                'Uninstalling Zafe deletes your part of the key from '
                '$thisDevice.',
          ),
        const PointRow(
          icon: AppIcons.eye,
          title: 'New vaults will be public',
          body: kOldVaultNewKind,
          last: true,
        ),
      ],
    );
  }
}

class OldVaultCreateNote extends StatelessWidget {
  const OldVaultCreateNote({super.key});

  @override
  Widget build(BuildContext context) => const NoticeCard(
    title: 'Not for savings',
    body: kOldVaultCreateNote,
    whole: true,
  );
}
