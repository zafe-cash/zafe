import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/docs_links.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/storage/zafe_paths.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/point_row.dart';
import '../../providers/vault_provider.dart';
import '../home/home_screen.dart' show NoticeCard;
import 'old_vault_words.dart';

const kOldVaultPath = '/old-vault';

const kNewVaults = bool.fromEnvironment('ZAFE_NEW_VAULTS');

final kOldVaultLeftoverZat = BigInt.from(10000);

bool oldVaultHoldsMoney(BigInt zat) => zat > kOldVaultLeftoverZat;

class OldVaultSnooze {
  static const length = Duration(days: 7);

  static Future<File> _file(String vaultId) async =>
      File('${(await ZafePaths.get()).vaultDir(vaultId)}/old_vault_hidden.txt');

  static Future<Duration> left(String vaultId) async =>
      leftIn(await _file(vaultId), now: DateTime.now());

  static Future<void> start(String vaultId) async =>
      startIn(await _file(vaultId), now: DateTime.now());

  static Future<Duration> leftIn(
    File file, {
    required DateTime now,
    String? end = kOldVaultsEnd,
  }) async {
    try {
      final [at, ...rest] = await file.readAsLines();
      if (rest.join() != (end ?? '')) return Duration.zero;
      final since = now.difference(DateTime.parse(at));
      return since.isNegative || since >= length
          ? Duration.zero
          : length - since;
    } catch (_) {
      return Duration.zero;
    }
  }

  static Future<void> startIn(
    File file, {
    required DateTime now,
    String? end = kOldVaultsEnd,
  }) async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '${now.toUtc().toIso8601String()}\n${end ?? ''}',
        flush: true,
      );
    } catch (_) {}
  }
}

final oldVaultFundedProvider = FutureProvider.autoDispose<bool?>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  final live = ref.watch(vaultProvider.select((v) => v.balance?.totalZat));
  if (id == null) return null;
  final zat = live ?? (await VaultSummaries.read(id)).balanceZat;
  return zat == null ? null : oldVaultHoldsMoney(zat);
});

final oldVaultAlarmProvider = FutureProvider.autoDispose<bool>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  final funded = await ref.watch(oldVaultFundedProvider.future);
  if (id == null || funded != true) return false;
  final left = await OldVaultSnooze.left(id);
  if (left == Duration.zero) return true;
  final timer = Timer(left, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return false;
});

Future<void> hideOldVaultAlarm(WidgetRef ref) async {
  final id = ref.read(vaultProvider).activeId;
  if (id == null) return;
  final container = ProviderScope.containerOf(ref.context, listen: false);
  await OldVaultSnooze.start(id);
  container.invalidate(oldVaultAlarmProvider);
}

class OldVaultCard extends ConsumerWidget {
  const OldVaultCard({super.key, this.end = kOldVaultsEnd});

  final String? end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(oldVaultAlarmProvider).value != true) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: NoticeCard(
        title: oldVaultTitle(end),
        body: kOldVaultWhy,
        whole: true,
        onTap: () => context.push(kOldVaultPath),
        action: AppButton(
          expand: true,
          onPressed: () => context.push('/send'),
          child: const Text(kOldVaultMove),
        ),
      ),
    );
  }
}

class OldVaultNoticeScreen extends ConsumerWidget {
  const OldVaultNoticeScreen({super.key});

  Future<void> _later(BuildContext context, WidgetRef ref) async {
    await hideOldVaultAlarm(ref);
    if (context.mounted) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final funded = ref.watch(oldVaultFundedProvider).value;
    final alarm = ref.watch(oldVaultAlarmProvider).value ?? false;
    return ZafeScreen(
      title: 'This vault',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (funded != false) ...[
            AppButton(
              expand: true,
              onPressed: () => context.push('/send'),
              child: const Text(kOldVaultMove),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          if (alarm)
            AppButton(
              expand: true,
              variant: AppButtonVariant.ghost,
              onPressed: () => unawaited(_later(context, ref)),
              child: const Text(kOldVaultLater),
            )
          else
            const OldVaultGuideButton(),
        ],
      ),
      children: [
        OldVaultNoticeBody(
          canSign: ref.watch(vaultProvider.select((v) => v.canSign)),
          empty: funded == false,
        ),
      ],
    );
  }
}

class OldVaultGuideButton extends StatelessWidget {
  const OldVaultGuideButton({super.key});

  @override
  Widget build(BuildContext context) => AppButton(
    expand: true,
    variant: AppButtonVariant.ghost,
    onPressed: () => unawaited(
      launchUrl(
        Uri.parse(kDocsOldVaultsUrl),
        mode: LaunchMode.externalApplication,
      ),
    ),
    child: const Text('Read the guide'),
  );
}

class OldVaultNoticeBody extends StatelessWidget {
  const OldVaultNoticeBody({
    super.key,
    required this.canSign,
    this.empty = false,
    this.end = kOldVaultsEnd,
  });

  final bool canSign;
  final bool empty;
  final String? end;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          empty ? kOldVaultEmptyTitle : oldVaultTitle(end),
          style: AppTypography.title.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          empty ? kOldVaultEmptyWhy : kOldVaultWhy,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (!empty) ...[
          const PointRow(
            icon: AppIcons.users,
            title: 'Agree on where it goes',
            body:
                'A shielded wallet one of you holds, or split across your own '
                'wallets. Whoever holds a wallet controls what\'s in it.',
          ),
          const PointRow(
            icon: AppIcons.plane,
            title: 'Send a small amount first',
            body: 'Payments work as before. Once it arrives, use Send all.',
          ),
          PointRow(
            icon: AppIcons.lock,
            title: canSign ? 'Keep Zafe and the backup' : 'Keep Zafe',
            body: 'Until everything has arrived.',
          ),
        ],
        PointRow(
          icon: AppIcons.help,
          title: empty ? 'A tiny amount can stay' : 'If some of it stays',
          body: empty
              ? kOldVaultDust
              : 'Money in a waiting payment, or still confirming, comes free '
                    'later. Use Send all again. $kOldVaultDust',
          last: true,
        ),
      ],
    );
  }
}

class NewVaultsStoppedScreen extends StatelessWidget {
  const NewVaultsStoppedScreen({super.key, this.invited = false});

  final bool invited;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final body = AppTypography.bodyMedium.copyWith(
      color: colors.text.secondary,
    );
    return ZafeScreen(
      title: invited ? 'Join a vault' : 'New vault',
      bottom: const OldVaultGuideButton(),
      children: [
        Text(
          kNewVaultsTitle,
          style: AppTypography.title.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(kNewVaultsWhy, style: body),
        if (invited) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Ask the person who invited you to cancel this setup.',
            style: body,
          ),
        ],
      ],
    );
  }
}
