import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';

import '../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../features/send/payment_drafts.dart';
import '../providers/proposals_provider.dart';

enum RelaunchWait {
  sending('After this payment'),
  proposing('After proposing'),
  approving('After approving'),
  cancelling('After cancelling'),
  signers('After the signer change'),
  settingUp('After setup'),
  backup('After the backup'),
  linking('After linking'),
  writing('After your payment'),
  limit('After the limit change'),
  moving('After the server move');

  const RelaunchWait(this.words);

  final String words;
}

class RelaunchGuard extends ChangeNotifier {
  final _underway = <RelaunchWait, int>{};
  bool _writing = false;
  bool _disposed = false;

  bool get isWriting => _writing;

  Iterable<RelaunchWait> get underway => _underway.keys;

  Future<T> hold<T>(RelaunchWait work, Future<T> Function() act) async {
    _underway[work] = (_underway[work] ?? 0) + 1;
    _tell();
    try {
      return await act();
    } finally {
      final left = _underway[work]! - 1;
      left == 0 ? _underway.remove(work) : _underway[work] = left;
      _tell();
    }
  }

  void noteWriting(bool writing) {
    if (writing == _writing) return;
    _writing = writing;
    _tell();
  }

  void _tell() => scheduleMicrotask(() {
    if (!_disposed) notifyListeners();
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final relaunchGuardProvider = Provider<RelaunchGuard>((ref) {
  final guard = RelaunchGuard();
  ref.onDispose(guard.dispose);
  return guard;
});

const _pagesThatHold = {
  '/signers/change': RelaunchWait.signers,
  '/joined': RelaunchWait.signers,
  '/join-words': RelaunchWait.signers,
  '/create': RelaunchWait.settingUp,
  '/join': RelaunchWait.settingUp,
  '/scan-invite': RelaunchWait.settingUp,
  '/setup': RelaunchWait.settingUp,
  '/restore': RelaunchWait.settingUp,
  '/export': RelaunchWait.backup,
  '/link': RelaunchWait.linking,
  '/scan-link': RelaunchWait.linking,
  '/link-check': RelaunchWait.linking,
  '/payment-request': RelaunchWait.writing,
  '/spending-policy/edit': RelaunchWait.limit,
};

RelaunchWait? relaunchWait({
  required bool sending,
  required Iterable<RelaunchWait> underway,
  required Iterable<String> openPages,
  required bool isWriting,
  bool hasDraft = false,
}) {
  if (sending) return RelaunchWait.sending;
  for (final wait in RelaunchWait.values) {
    if (underway.contains(wait)) return wait;
  }
  for (final page in openPages) {
    for (final MapEntry(key: held, value: wait) in _pagesThatHold.entries) {
      if (page == held || page.startsWith('$held/')) return wait;
    }
    if (page == '/send' && isWriting) return RelaunchWait.writing;
  }
  return hasDraft ? RelaunchWait.writing : null;
}

bool losesWriting(Iterable<String> pages, {required bool isWriting}) =>
    pages.any(
      (page) =>
          (page == '/send' && isWriting && !isDesktopPlatform) ||
          page == '/payment-request' ||
          page == '/spending-policy/edit',
    );

List<String> openPages(GoRouter router) {
  final pages = <String>[];
  void add(RouteMatchBase match) {
    if (match is ImperativeRouteMatch) {
      match.matches.matches.forEach(add);
    } else if (match is ShellRouteMatch) {
      match.matches.forEach(add);
    } else {
      pages.add(match.matchedLocation);
    }
  }

  router.routerDelegate.currentConfiguration.matches.forEach(add);
  return pages;
}

RelaunchWait? relaunchWaitNow(
  T Function<T>(ProviderListenable<T> provider) read,
  GoRouter router,
) {
  final guard = read(relaunchGuardProvider);
  return relaunchWait(
    sending: read(proposalsProvider).sends.values.any((s) => s.running),
    underway: guard.underway,
    openPages: openPages(router),
    isWriting: guard.isWriting,
    hasDraft: read(paymentDraftsProvider).isNotEmpty,
  );
}
