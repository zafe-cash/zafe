import 'package:flutter/widgets.dart';

import '../features/payments/payment_page_model.dart' show pastExpiry;
import '../core/formatting/chain_day.dart' show ChainClock;
import '../rust/api/vault_ops.dart' as rust;
import 'desk_dial.dart' show DeskTone;
import 'desktop_kit.dart' show DeskIcons;

bool linkedWaiting(rust.ProposalInfo p, ChainClock? clock) =>
    !pastExpiry(p, clock) &&
    (p.stage == rust.ProposalStage.open ||
        p.stage == rust.ProposalStage.waiting ||
        p.stage == rust.ProposalStage.approved);

String? linkedAside(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.open when p.myVote == rust.MyVote.none =>
    'Approve on your phone',
  rust.ProposalStage.waiting => 'Cancel on your phone',
  rust.ProposalStage.approved => 'Send on your phone',
  _ => null,
};

enum DeskRank { urgent, trouble, dated, later }

class DeskItem {
  const DeskItem({
    required this.key,
    required this.title,
    this.due,
    this.rank = DeskRank.later,
    this.amount,
    this.lines = const [],
    this.detail,
    this.icon = DeskIcons.clock,
    this.tone = DeskTone.calm,
    this.tileKey,
    this.share,
    this.asks = false,
    this.open,
    this.act,
    this.runs,
    this.other,
    this.otherAct,
    this.quietOther = false,
  });

  final String key;
  final String title;
  final int? due;
  final DeskRank rank;
  final String? amount;
  final List<String> lines;
  final String? detail;
  final String icon;
  final DeskTone tone;
  final String? tileKey;
  final double? share;
  final bool asks;
  final VoidCallback? open;
  final String? act;
  final Future<void> Function()? runs;
  final String? other;
  final VoidCallback? otherAct;
  final bool quietOther;

  DeskRank get order =>
      rank == DeskRank.later && due != null ? DeskRank.dated : rank;
}

List<DeskItem> soonestFirst(List<DeskItem> items) {
  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  indexed.sort((a, b) {
    final (i, x) = a;
    final (j, y) = b;
    final rank = x.order.index.compareTo(y.order.index);
    if (rank != 0) return rank;
    final (dx, dy) = (x.due, y.due);
    if (dx != null && dy != null && dx != dy) return dx.compareTo(dy);
    if (x.asks != y.asks) return x.asks ? -1 : 1;
    return i.compareTo(j);
  });
  return [for (final (_, item) in indexed) item];
}

(List<DeskItem>, bool) rowsThatFit(List<DeskItem> rows, int most) =>
    rows.length <= most ? (rows, false) : (rows.take(most - 1).toList(), true);
