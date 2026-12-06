import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/detail_pane.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/proposals_provider.dart';
import '../proposals/proposal_screen.dart';
import '../received/received_screen.dart';

class DesktopDetailPane extends ConsumerWidget {
  const DesktopDetailPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final chosen = ref.watch(desktopDetailProvider);
    final items = ref.watch(proposalsProvider).items;
    final detail =
        chosen ?? (items.isEmpty ? null : ProposalDetail(items.first.id));
    final Widget body = switch (detail) {
      ProposalDetail(:final id) => ProposalScreen(key: ValueKey(id), id: id),
      ReceivedDetail(:final txid) => ReceivedScreen(
        key: ValueKey(txid),
        txid: txid,
      ),
      null => Center(
        child: Text(
          'Payments show here.',
          style: AppTypography.bodyMedium.copyWith(color: colors.text.muted),
        ),
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.background.window,
        border: Border(left: BorderSide(color: colors.macosUtility.thinBorder)),
      ),
      child: DetailPaneScope(child: body),
    );
  }
}
