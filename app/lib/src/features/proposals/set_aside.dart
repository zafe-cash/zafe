import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting/chain_day.dart';
import '../../core/layout/mobile/app_mobile_sheet.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/endpoints_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;

const kNotShownTitle = 'Not shown';
const kMostSetAsideRows = 20;

const _worthTelling = [
  rust.SetAsideReason.unreadable,
  rust.SetAsideReason.shownTooEarly,
];

class SetAsideGroup {
  const SetAsideGroup(this.reason, this.rows);
  final rust.SetAsideReason reason;
  final List<rust.SetAsideInfo> rows;

  String? get older => rows.length > kMostSetAsideRows
      ? 'And ${rows.length - kMostSetAsideRows} older.'
      : null;

  String get why => switch (reason) {
    rust.SetAsideReason.unreadable =>
      'Zafe can\'t read ${rows.length == 1 ? 'this one' : 'these'} yet. If money came with ${rows.length == 1 ? 'it' : 'them'}, it\'s in the vault and shows once Zafe can.',
    rust.SetAsideReason.shownTooEarly =>
      'The Zcash server shows ${rows.length == 1 ? 'this payment' : 'these payments'} before ${rows.length == 1 ? 'it' : 'they'} could go out, so Zafe doesn\'t count ${rows.length == 1 ? 'it' : 'them'}.',
    rust.SetAsideReason.notForThisVault => '',
  };
}

List<SetAsideGroup> setAsideGroups(List<rust.SetAsideInfo> all) => [
  for (final reason in _worthTelling)
    if ([
          for (final aside in all)
            if (aside.reason == reason) aside,
        ]
        case final rows when rows.isNotEmpty)
      SetAsideGroup(reason, rows..sort((a, b) => b.height.compareTo(a.height))),
];

(String, String) setAsideWhen(rust.SetAsideInfo aside, ChainClock? clock) =>
    clock == null
    ? ('Block', '${aside.height}')
    : (dayOf(clock.at(aside.height)), 'Block ${aside.height}');

String? setAsideLine(List<rust.SetAsideInfo> all) {
  final count = setAsideGroups(all).fold(0, (sum, g) => sum + g.rows.length);
  return switch (count) {
    0 => null,
    1 => '1 transaction isn\'t shown',
    _ => '$count transactions aren\'t shown',
  };
}

final setAsideProvider = FutureProvider.autoDispose<List<rust.SetAsideInfo>>((
  ref,
) async {
  final source = ref.watch(vaultProvider.select((v) => v.source));
  ref.watch(vaultProvider.select((v) => v.balance?.height));
  if (source == null) return const [];
  return rust.setAsideTransactions(
    source: source,
    lightwalletdUrl: ref.watch(
      endpointsProvider.select((e) => e.lightwalletdUrl),
    ),
  );
});

class SetAsideLine extends ConsumerWidget {
  const SetAsideLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(setAsideProvider).value ?? const [];
    final line = setAsideLine(all);
    if (line == null) return const SizedBox.shrink();
    final colors = context.colors;
    return AppTappable(
      onTap: () => showSetAside(context, all),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                line,
                style: AppTypography.bodySmall.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xxs),
            AppIcon(
              AppIcons.chevronForward,
              size: 16,
              color: colors.icon.muted,
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showSetAside(BuildContext context, List<rust.SetAsideInfo> all) =>
    showAppMobileSheet<void>(
      context: context,
      builder: (sheet) => MobileModalScaffold(
        title: kNotShownTitle,
        onClose: () => Navigator.of(sheet).pop(),
        child: SetAsideList(all),
      ),
    );

class SetAsideList extends ConsumerWidget {
  const SetAsideList(this.all, {super.key});
  final List<rust.SetAsideInfo> all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clock = ref.watch(chainClockProvider);
    final quiet = AppTypography.bodyMedium.copyWith(
      color: context.colors.text.secondary,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, group) in setAsideGroups(all).indexed) ...[
          if (i > 0) const SizedBox(height: AppSpacing.md),
          Text(group.why, style: quiet),
          const SizedBox(height: AppSpacing.s),
          for (final aside in group.rows.take(kMostSetAsideRows)) ...[
            DetailRow(
              label: setAsideWhen(aside, clock).$1,
              value: setAsideWhen(aside, clock).$2,
            ),
            if (aside.txId case final id?) TxIdRow(txid: id),
          ],
          if (group.older case final older?) Text(older, style: quiet),
        ],
      ],
    );
  }
}
