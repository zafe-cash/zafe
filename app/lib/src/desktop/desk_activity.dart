import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/formatting/chain_day.dart' show momentOf;
import '../core/theme/app_theme.dart';
import '../core/widgets/app_icon.dart' show AppIcons;
import '../features/home/home_model.dart' show ProgressItem, policyAsks;
import '../features/home/needs_you.dart' show asksNow;
import '../features/proposals/activity_feed.dart';
import '../features/proposals/activity_screen.dart';
import '../features/proposals/proposal_status.dart';
import '../features/signers/change_model.dart' show changeCard;
import '../features/signers/change_screens.dart' show changeInputOf;
import '../providers/app_notices_provider.dart';
import '../providers/chain_clock_provider.dart' show nowProvider;
import '../providers/last_look_provider.dart';
import '../providers/member_changes_provider.dart';
import '../providers/quiet_changes_provider.dart';
import '../providers/member_names_provider.dart';
import '../providers/policy_provider.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/members.dart' show MemberChangeStage;
import '../rust/api/vault_ops.dart' show PastKind;
import 'desk_activity_parts.dart';
import 'desk_ask.dart';
import 'desk_dial.dart' show DeskTone;
import 'desk_document.dart' show DeskNext, DeskTitle;
import 'desk_set_aside.dart';
import 'desk_waiting.dart' show linkedAside;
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

String _nothing(DeskFilter f) => switch (f) {
  DeskFilter.all => 'No activity yet',
  DeskFilter.needsYou => 'Nothing needs you',
  DeskFilter.sent => 'Nothing sent yet',
  DeskFilter.received => 'Nothing received yet',
};

bool _inHistory(ActivityItem item, DeskFilter f) => switch (f) {
  DeskFilter.all => true,
  DeskFilter.needsYou => false,
  DeskFilter.sent =>
    item is UnloggedActivity ||
        item is ProposalActivity && proposalSent(item.proposal) ||
        item is PastPaymentActivity && item.past.kind == PastKind.paid,
  DeskFilter.received => item is ReceivedActivity,
};

class DeskWaitingItem {
  const DeskWaitingItem(this.item, {this.asks = false, this.sending = false});

  final ProgressItem item;
  final bool asks;
  final bool sending;
}

List<DeskWaitingItem> deskWaiting(WidgetRef ref) {
  final vault = ref.watch(vaultProvider);
  final proposals = ref.watch(proposalsProvider);
  final quiet = ref.watch(quietChangesProvider);
  final names = ref.watch(signerNamesProvider);
  final asks = <DeskWaitingItem>[];
  final waits = <DeskWaitingItem>[];
  for (final item in activityProgress(ref)) {
    final id = item.proposalId;
    final p = id == null ? null : proposals.byId(id);
    final mine = item.key.startsWith(kAskKey);
    final aside = p == null || vault.canSign ? null : linkedAside(p);
    (mine ? asks : waits).add(
      DeskWaitingItem(
        aside == null
            ? item
            : ProgressItem(
                key: item.key,
                title: item.title,
                detail: '${item.detail} · $aside',
                ring: item.ring,
                icon: item.icon,
                amountZat: item.amountZat,
                proposalId: id,
              ),
        asks: mine,
        sending: p != null && proposalSent(p),
      ),
    );
  }
  for (final ask in policyAsks(
    ref.watch(policyProvider).value,
    me: vault.myKeyHex,
    names: names,
  )) {
    asks.add(
      DeskWaitingItem(
        ProgressItem(
          key: 'limit:${ask.change.id}',
          title: ask.who,
          detail: vault.canSign
              ? ask.detail
              : '${ask.detail} · Approve on your phone',
          icon: AppIcons.editFilled,
          route: '/spending-policy/change/${ask.change.id}',
        ),
        asks: true,
      ),
    );
  }
  for (final c in ref.watch(memberChangesProvider).changes) {
    final card = changeCard(changeInputOf(ref, c));
    if (card == null || c.stage == MemberChangeStage.done) continue;
    final mine = asksNow(card, quiet);
    (mine ? asks : waits).add(
      DeskWaitingItem(
        ProgressItem(
          key: 'change:${c.id}',
          title: card.detail,
          detail: card.title,
          icon: AppIcons.users,
          route: '/signers/change/${c.id}',
        ),
        asks: mine,
      ),
    );
  }
  return [...asks, ...waits];
}

class DeskActivity extends ConsumerWidget {
  const DeskActivity({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final proposals = ref.watch(proposalsProvider);
    final hide = ref.watch(privacyModeProvider);
    final vault = ref.watch(vaultProvider);
    final filter = ref.watch(deskFilterProvider);
    final history = activityHistory(ref);
    final every = deskWaiting(ref);
    final waiting = [
      for (final w in every)
        if (switch (filter) {
          DeskFilter.all => true,
          DeskFilter.needsYou => w.asks,
          DeskFilter.sent => w.sending,
          DeskFilter.received => false,
        })
          w,
    ];
    final shown = [
      for (final i in history)
        if (_inHistory(i, filter)) i,
    ];
    final last = filter == DeskFilter.all
        ? ref.watch(lastLookProvider).value
        : null;
    final fresh = last == null
        ? const <ActivityItem>[]
        : [
            for (final i in shown)
              if (isSince(i, last)) i,
          ];
    final days = [
      if (fresh.isNotEmpty) ('Since you looked, ${momentOf(last!)}', fresh),
      ...deskDays([
        for (final i in shown)
          if (!fresh.contains(i)) i,
      ], now: ref.watch(nowProvider)()),
    ];
    final funded = (vault.balance?.totalZat ?? BigInt.zero) > BigInt.zero;
    final nothing = history.isEmpty && every.isEmpty;
    return DeskPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            children: [
              DeskTitle(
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
          for (final notice in ref.watch(appNoticesProvider)) ...[
            const SizedBox(height: 14),
            DeskNext(
              notice.title,
              body: notice.body,
              icon: DeskIcons.warn,
              tone: DeskTone.warn,
              lifted: true,
              trailing: DeskButton(
                label: 'OK',
                kind: DeskButtonKind.ghost,
                onPressed: () =>
                    ref.read(appNoticesProvider.notifier).dismiss(notice.id),
              ),
            ),
          ],
          if (nothing) ...[
            const SizedBox(height: 26),
            DeskEmpty(
              loading: !proposals.loaded,
              failed: proposals.error != null,
              funded: funded,
            ),
          ] else if (shown.isEmpty && waiting.isEmpty) ...[
            const SizedBox(height: 26),
            DeskCard(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: [
                  Text(
                    _nothing(filter),
                    style: DesktopType.section.copyWith(color: d.ink),
                  ),
                  const SizedBox(height: 12),
                  DeskButton(
                    label: 'See all activity',
                    kind: DeskButtonKind.secondary,
                    onPressed: () => ref
                        .read(deskFilterProvider.notifier)
                        .set(DeskFilter.all),
                  ),
                ],
              ),
            ),
          ],
          if (waiting.isNotEmpty) ...[
            DeskDay(
              filter == DeskFilter.needsYou ? 'Needs you' : 'In progress',
            ),
            DeskCard(
              child: Column(
                children: [
                  for (final w in waiting)
                    DeskWaitingRow(
                      key: ValueKey(w.item.key),
                      item: w.item,
                      asks: w.asks,
                      hide: hide,
                    ),
                ],
              ),
            ),
          ],
          for (final (title, items) in days) ...[
            DeskDay(title),
            DeskFeed(items: items, hide: hide),
          ],
          const DeskSetAsideLine(),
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
