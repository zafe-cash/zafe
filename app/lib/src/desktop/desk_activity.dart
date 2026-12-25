import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/app_theme.dart';
import '../features/proposals/activity_feed.dart';
import '../features/proposals/activity_screen.dart' show exportHistory;
import '../features/proposals/proposal_status.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/chain_clock_provider.dart';
import '../providers/received_provider.dart';
import '../providers/sent_before_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/vault_ops.dart' show PastKind;
import 'desk_activity_parts.dart';
import 'desk_home.dart' show DeskEmpty;
import 'desktop_kit.dart';
import 'desktop_page.dart';

enum DeskFilter { all, needsYou, sent, received }

final deskFilterProvider = NotifierProvider<_FilterNotifier, DeskFilter>(
  _FilterNotifier.new,
);

class _FilterNotifier extends Notifier<DeskFilter> {
  @override
  DeskFilter build() => DeskFilter.all;

  void set(DeskFilter f) => state = f;
}

bool _keep(ActivityItem item, DeskFilter f, int? height) => switch (f) {
  DeskFilter.all => true,
  DeskFilter.needsYou =>
    item is ProposalActivity &&
        !item.proposal.isAtTheOldAddress &&
        needsMyAction(item.proposal, height: height),
  DeskFilter.sent =>
    item is UnloggedActivity ||
        item is ProposalActivity && proposalSent(item.proposal) ||
        item is PastPaymentActivity && item.past.kind == PastKind.paid,
  DeskFilter.received => item is ReceivedActivity,
};

class DeskActivity extends ConsumerWidget {
  const DeskActivity({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final proposals = ref.watch(proposalsProvider);
    final received = ref.watch(receivedProvider);
    final hide = ref.watch(privacyModeProvider);
    final vault = ref.watch(vaultProvider);
    final height = vault.balance?.height;
    final filter = ref.watch(deskFilterProvider);
    final vaultName =
        ref.watch(activeVaultNameProvider) ??
        vault.summary?.name ??
        'The vault';
    final all = mergeActivity(
      proposals.items,
      received.items,
      before: activityBefore(
        ref.watch(sentBeforeProvider),
        proposals.items,
        clock: ref.watch(chainClockProvider),
      ),
      moves: [
        for (final m in proposals.relayMoves)
          RelayMovedActivity(vaultName: vaultName, record: m),
      ],
    );
    final shown = [
      for (final i in all)
        if (_keep(i, filter, height)) i,
    ];
    final days = deskDays(shown);
    final funded = (vault.balance?.totalZat ?? BigInt.zero) > BigInt.zero;
    return DeskPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Activity',
                  style: DesktopType.pageTitle.copyWith(color: d.ink),
                ),
              ),
              Wrap(
                spacing: 10,
                runSpacing: 12,
                children: [
                  DeskSegmented<DeskFilter>(
                    value: filter,
                    onChanged: ref.read(deskFilterProvider.notifier).set,
                    options: const [
                      (DeskFilter.all, 'All'),
                      (DeskFilter.needsYou, 'Needs you'),
                      (DeskFilter.sent, 'Sent'),
                      (DeskFilter.received, 'Received'),
                    ],
                  ),
                  DeskButton(
                    label: 'Export',
                    kind: DeskButtonKind.secondary,
                    height: 36,
                    onPressed: () => exportHistory(context, ref),
                  ),
                ],
              ),
            ],
          ),
          if (all.isEmpty) ...[
            const SizedBox(height: 26),
            DeskEmpty(
              loading: !proposals.loaded,
              failed: proposals.error != null,
              funded: funded,
            ),
          ] else if (shown.isEmpty) ...[
            const SizedBox(height: 26),
            DeskCard(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: [
                  Text(
                    'No activity yet',
                    style: DesktopType.section.copyWith(color: d.ink),
                  ),
                  const SizedBox(height: 12),
                  DeskButton(
                    label: 'All',
                    kind: DeskButtonKind.secondary,
                    onPressed: () => ref
                        .read(deskFilterProvider.notifier)
                        .set(DeskFilter.all),
                  ),
                ],
              ),
            ),
          ],
          for (final (title, items) in days) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 26, 6, 10),
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: DesktopType.day.copyWith(color: d.muted),
                ),
              ),
            ),
            DeskFeed(items: items, hide: hide, height: height),
          ],
        ],
      ),
    );
  }
}

class DeskSegmented<T> extends StatelessWidget {
  const DeskSegmented({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: d.surfaceSunk,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (v, label) in options)
            Semantics(
              selected: v == value,
              child: DeskHover(
                semanticsLabel: label,
                onTap: () => onChanged(v),
                builder: (context, hover) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  decoration: BoxDecoration(
                    color: v == value ? d.surface : null,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: v == value ? deskCardShadow(d) : null,
                  ),
                  child: Text(
                    label,
                    style: DesktopType.bodyMedium.copyWith(
                      color: v == value || hover ? d.ink : d.inkSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
