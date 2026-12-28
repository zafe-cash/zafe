import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/platform/save_folder.dart';
import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../core/layout/mobile/mobile_top_scroll_fade.dart';
import '../../core/errors/zafe_error_copy.dart';
import 'set_aside.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/storage/member_names.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../providers/app_notices_provider.dart';
import '../home/home_screen.dart' show AppNoticeCards;
import '../../providers/privacy_mode_provider.dart';
import '../../providers/endpoints_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/received_provider.dart';
import '../../providers/sent_before_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../onboarding/onboarding_art.dart';
import '../../rust/api/vault_ops.dart' as rust;
import 'activity_feed.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/policy_provider.dart';
import '../home/home_model.dart';
import '../home/home_parts.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_activity.dart';
import '../signers/change_model.dart' show changeHoldsPayments;

Future<void> exportHistory(BuildContext context, WidgetRef ref) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Unlock to export the vault history',
    action: 'Unlock',
  )) {
    return;
  }
  final vault = ref.read(vaultProvider);
  try {
    final csv = await rust.exportHistoryCsv(
      source: vault.source!,
      lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
      names: MemberNames.toSigners(
        MemberNames.merge(
          ref.read(proposalsProvider).sharedNames,
          await MemberNames.read(vault.activeId!),
        ),
      ),
    );
    final name = vault.summary!.name.replaceAll(
      RegExp(r'[^A-Za-z0-9_-]+'),
      '-',
    );
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final fileName =
        'Zafe-$name-history-${d.year}-${two(d.month)}-${two(d.day)}.csv';
    if (isDesktopPlatform) {
      await FilePicker.saveFile(
        dialogTitle: 'Export history',
        initialDirectory: await saveFolder(),
        fileName: fileName,
        bytes: Uint8List.fromList(utf8.encode(csv)),
        mimeType: 'text/csv',
        type: FileType.custom,
        allowedExtensions: const ['csv'],
      );
      return;
    }
    final file = File('${(await getTemporaryDirectory()).path}/$fileName');
    await file.writeAsString(csv, flush: true);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], fileNameOverrides: [fileName]),
    );
    try {
      await file.delete();
    } catch (_) {}
  } catch (e) {
    debugPrint('history export failed: ${describeError(e)}');
    ref
        .read(appNoticesProvider.notifier)
        .show(
          AppNotice(
            id: 'history-export',
            title: 'History not exported',
            body: zafeErrorMessage(e, fallback: 'Try again.'),
          ),
        );
  }
}

List<ProgressItem> activityProgress(WidgetRef ref) {
  final proposals = ref.watch(proposalsProvider);
  final clock = ref.watch(chainClockProvider);
  final me = ref.watch(vaultProvider.select((v) => v.myKeyHex));
  final names = ref.watch(signerNamesProvider);
  final isMoving = ref
      .watch(memberChangesProvider)
      .changes
      .any(changeHoldsPayments);
  return [
    for (final p in proposals.items)
      if (needsMe(p, clock, isMoving: isMoving) && !p.isAtTheOldAddress)
        ProgressItem(
          key: '$kAskKey${p.id}',
          title: askWho(p, me: me, names: names),
          detail: rowLabel(p),
          icon: AppIcons.editFilled,
          amountZat: p.payments.isEmpty ? null : p.totalZat,
          proposalId: p.id,
        ),
    ...inProgress(
      proposals.items,
      me: me,
      clock: clock,
      isMoving: isMoving,
      policy: ref.watch(policyProvider).value,
    ),
  ];
}

const kAskKey = 'ask:';

List<ActivityItem> activityHistory(WidgetRef ref) {
  final proposals = ref.watch(proposalsProvider);
  final clock = ref.watch(chainClockProvider);
  final vaultName =
      ref.watch(activeVaultNameProvider) ??
      ref.watch(vaultProvider.select((v) => v.summary?.name)) ??
      'The vault';
  return oneRowPerMove(
    withChanges(
      clock: clock,
      withLapsed(
        mergeActivity(
          [
            for (final p in proposals.items)
              if (inRecent(p, clock)) p,
          ],
          ref.watch(receivedProvider).items,
          before: activityBefore(
            ref.watch(sentBeforeProvider),
            proposals.items,
            clock: clock,
          ),
          moves: [
            for (final m in proposals.relayMoves)
              RelayMovedActivity(vaultName: vaultName, record: m),
          ],
        ),
        ref.watch(policyProvider).value,
      ),
      ref.watch(memberChangesProvider).changes,
      past: ref.watch(pastChangesProvider).value ?? const [],
    ),
  );
}

class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isDesktopPlatform) return const DeskActivity();
    final colors = context.colors;
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final proposals = ref.watch(proposalsProvider);
    final hide = ref.watch(privacyModeProvider);
    final progress = activityProgress(ref);
    final sections = activitySections(activityHistory(ref));
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            MobileTopNav.back(
              title: 'Activity',
              trailing: large
                  ? null
                  : AppButton(
                      variant: AppButtonVariant.secondary,
                      size: AppButtonSize.small,
                      leading: const AppIcon(AppIcons.share, size: 16),
                      onPressed: () => exportHistory(context, ref),
                      child: const Text('Export'),
                    ),
            ),
            Expanded(
              child: MobileTopScrollFade(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
                  children: [
                    if (large) ...[
                      AppButton(
                        expand: true,
                        variant: AppButtonVariant.secondary,
                        leading: const AppIcon(AppIcons.share, size: 20),
                        onPressed: () => exportHistory(context, ref),
                        child: const Text('Export'),
                      ),
                      const SizedBox(height: AppSpacing.s),
                    ],
                    const AppNoticeCards(gap: AppSpacing.s),
                    if (progress.isNotEmpty) ...[
                      InProgressCard(items: progress, hide: hide),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (sections.isEmpty && progress.isNotEmpty)
                      const SizedBox.shrink()
                    else if (sections.isEmpty && proposals.loaded)
                      const _EmptyCard()
                    else if (sections.isEmpty)
                      _MessageCard(
                        text: proposals.error != null
                            ? 'Couldn\'t load activity. Try again in a moment.'
                            : 'Loading activity...',
                        error: proposals.error != null,
                      ),
                    for (final (title, rows) in sections) ...[
                      _SectionCard(
                        title: title,
                        children: [
                          for (final item in rows)
                            ActivityRow(item: item, hideAmount: hide),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    const SetAsideLine(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<(String, List<ActivityItem>)> activitySections(
  List<ActivityItem> items, {
  DateTime? now,
}) {
  final out = <(String, List<ActivityItem>)>[];
  for (final item in items) {
    final pending = item is ReceivedActivity && item.pending;
    final title = sectionTitle(
      pending ? (now ?? DateTime.now()) : item.time,
      now: now,
    );
    if (out.isEmpty || out.last.$1 != title) out.add((title, []));
    out.last.$2.add(item);
  }
  return out;
}

String sectionTitle(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) return 'Earlier';
  final local = timestamp.toLocal();
  final today = now ?? DateTime.now();
  final weekStart = DateTime(
    today.year,
    today.month,
    today.day,
  ).subtract(Duration(days: today.weekday - DateTime.monday));
  if (!local.isBefore(weekStart) &&
      local.isBefore(weekStart.add(const Duration(days: 7)))) {
    return 'This week';
  }
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${months[local.month - 1]} ${local.year}';
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      decoration: BoxDecoration(
        color: colors.background.ground,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 24),
            child: Text(
              title,
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.secondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.s),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.text, this.error = false});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 160,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.background.ground,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Text(
        text,
        style: AppTypography.labelLarge.copyWith(
          color: error ? colors.text.destructive : colors.text.secondary,
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      decoration: BoxDecoration(
        color: colors.background.ground,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Column(
        children: [
          const OnboardingBanner('empty_ledger', aspectRatio: 1080 / 440),
          const SizedBox(height: AppSpacing.md),
          Text(
            'No activity yet',
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
      ),
    );
  }
}
