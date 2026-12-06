import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../security/desktop_secrets.dart' show isDesktopPlatform;
import 'desktop_nav.dart';

sealed class DesktopDetail {
  const DesktopDetail();
}

class ProposalDetail extends DesktopDetail {
  const ProposalDetail(this.id);
  final String id;

  @override
  bool operator ==(Object other) => other is ProposalDetail && other.id == id;

  @override
  int get hashCode => Object.hash('proposal', id);
}

class ReceivedDetail extends DesktopDetail {
  const ReceivedDetail(this.txid);
  final String txid;

  @override
  bool operator ==(Object other) =>
      other is ReceivedDetail && other.txid == txid;

  @override
  int get hashCode => Object.hash('received', txid);
}

class DesktopDetailNotifier extends Notifier<DesktopDetail?> {
  @override
  DesktopDetail? build() => null;

  void show(DesktopDetail? detail) => state = detail;
}

final desktopDetailProvider =
    NotifierProvider<DesktopDetailNotifier, DesktopDetail?>(
      DesktopDetailNotifier.new,
    );

class DetailPaneScope extends InheritedWidget {
  const DetailPaneScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DetailPaneScope>() != null;

  @override
  bool updateShouldNotify(DetailPaneScope oldWidget) => false;
}

class ListPaneScope extends InheritedWidget {
  const ListPaneScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ListPaneScope>() != null;

  @override
  bool updateShouldNotify(ListPaneScope oldWidget) => false;
}

bool showsDetailPane(BuildContext context) =>
    isDesktopPlatform &&
    windowArrangement(context) == WindowArrangement.expanded;

bool _intoPane(BuildContext context) =>
    DetailPaneScope.of(context) || ListPaneScope.of(context);

void _show(BuildContext context, DesktopDetail detail) =>
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(desktopDetailProvider.notifier).show(detail);

void openProposal(BuildContext context, String id, {bool replace = false}) {
  if (_intoPane(context)) {
    _show(context, ProposalDetail(id));
  } else if (replace) {
    context.pushReplacement('/proposal/$id');
  } else {
    context.push('/proposal/$id');
  }
}

void openReceived(BuildContext context, String txid) {
  if (_intoPane(context)) {
    _show(context, ReceivedDetail(txid));
  } else {
    context.push('/received/$txid');
  }
}
