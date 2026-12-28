import 'package:go_router/go_router.dart';
import 'package:flutter/widgets.dart';

import 'desktop_frame.dart';

final desktopShellKey = GlobalKey<NavigatorState>();

const _framed = [
  '/receive',
  '/received',
  '/left',
  '/unapproved',
  '/send',
  '/spending-policy',
  '/signers/change',
  '/join-words',
  '/proposal',
  '/payment-request',
  '/replace-signer',
  '/computer-password',
  '/diagnostics',
  '/licenses',
  '/status',
  '/vault-server',
  '/vaults',
  '/vault-protection',
  '/zcash-server',
  '/pick-server',
  '/linked-computers',
  '/link-check',
];

bool _isFramed(RouteBase r) =>
    r is StatefulShellRoute ||
    (r is GoRoute &&
        _framed.any((p) => r.path == p || r.path.startsWith('$p/')));

List<RouteBase> desktopRoutes(List<RouteBase> routes) => [
  for (final r in routes)
    if (!_isFramed(r)) r,
  ShellRoute(
    navigatorKey: desktopShellKey,
    builder: (_, _, child) => DesktopFrame(child: child),
    routes: [
      for (final r in routes)
        if (_isFramed(r)) r,
    ],
  ),
];
