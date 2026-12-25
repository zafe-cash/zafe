import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../features/proposals/set_aside.dart';
import '../providers/chain_clock_provider.dart';
import '../rust/api/vault_ops.dart' as rust;
import 'desk_document.dart' show DeskFact;
import 'desk_payment.dart' show DeskTxId;
import 'desktop_dialog.dart';
import 'desktop_kit.dart';

class DeskSetAsideLine extends ConsumerWidget {
  const DeskSetAsideLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(setAsideProvider).value ?? const [];
    final line = setAsideLine(all);
    if (line == null) return const SizedBox.shrink();
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Center(
        child: DeskHover(
          semanticsLabel: line,
          onTap: () => showDeskSetAside(context, all),
          builder: (context, hover) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    line,
                    style: DesktopType.body.copyWith(
                      color: hover ? d.ink : d.inkSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                DeskIcon(DeskIcons.forward, size: 14, color: d.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showDeskSetAside(
  BuildContext context,
  List<rust.SetAsideInfo> all,
) => showDeskDialog<void>(
  context,
  builder: (dialog) {
    void close() => Navigator.of(dialog).pop();
    return DeskDialog(
      title: kNotShownTitle,
      onEscape: close,
      width: 560,
      grabFocus: false,
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(200, MediaQuery.sizeOf(dialog).height - 300),
        ),
        child: DeskScrolls(
          child: Focus(
            autofocus: true,
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: _DeskSetAsideList(all),
            ),
          ),
        ),
      ),
      actions: [
        DeskButton(
          label: 'Close',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: close,
        ),
      ],
    );
  },
);

class _DeskSetAsideList extends ConsumerWidget {
  const _DeskSetAsideList(this.all);

  final List<rust.SetAsideInfo> all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final clock = ref.watch(chainClockProvider);
    final quiet = DesktopType.body.copyWith(color: d.inkSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, group) in setAsideGroups(all).indexed) ...[
          SizedBox(height: i == 0 ? 8 : 24),
          Text(group.why, style: quiet),
          const SizedBox(height: 4),
          for (final aside in group.rows.take(kMostSetAsideRows)) ...[
            DeskFact(
              setAsideWhen(aside, clock).$1,
              setAsideWhen(aside, clock).$2,
            ),
            if (aside.txId case final id?)
              DeskFact('Tx ID', id, child: DeskTxId(txid: id)),
          ],
          if (group.older case final older?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(older, style: quiet),
            ),
        ],
      ],
    );
  }
}
