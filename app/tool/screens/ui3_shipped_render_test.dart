import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/core/layout/app_column.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/vault_shell.dart';
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/features/settings/settings_screen.dart';
import 'package:zafe/src/features/settings/vault_protection_screen.dart';
import 'package:zafe/src/features/signers/signers_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'ui3_kit.dart';

GoRouter appRouter(String at) => GoRouter(
  initialLocation: at,
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => AppColumn(child: VaultShell(shell: shell)),
      branches: [
        for (final (path, screen) in const [
          ('/home', HomeScreen()),
          ('/activity', ActivityScreen()),
          ('/signers', SignersScreen()),
          ('/settings', SettingsScreen()),
        ])
          StatefulShellBranch(
            routes: [GoRoute(path: path, builder: (_, _) => screen)],
          ),
      ],
    ),
    GoRoute(
      path: '/proposal/:id',
      builder: (_, s) => ProposalScreen(id: s.pathParameters['id']!),
    ),
    GoRoute(path: '/send', builder: (_, _) => const SendScreen()),
    GoRoute(path: '/receive', builder: (_, _) => const ReceiveScreen()),
    GoRoute(path: '/create', builder: (_, _) => const CreateVaultScreen()),
    GoRoute(path: '/join', builder: (_, _) => const JoinVaultScreen()),
    GoRoute(
      path: '/vault-protection',
      builder: (_, _) => const VaultProtectionScreen(),
    ),
  ],
);

final _waiting = payment(
  'w',
  80,
  memo: 'Q1 grants',
  stage: rust.ProposalStage.waiting,
  approvals: const [maya, me],
  myVote: rust.MyVote.approved,
  sendsAtHeight: tipHeight + 6912,
  expiryHeight: tipHeight + 6912 * 2,
  oneMemberCancels: true,
);

final _open = payment('o', 12.5, memo: 'Audit', approvals: const [maya]);

void main() {
  testWidgets('shipped screens, pumped as they ship', (tester) async {
    final problems = await renderShots(tester, [
      Shot(
        'activity',
        baseOverrides(items: [_open, _waiting]),
        route: () => appRouter('/activity'),
      ),
      Shot('signers', baseOverrides(), route: () => appRouter('/signers')),
      Shot('settings', baseOverrides(), route: () => appRouter('/settings')),
      Shot(
        'waiting',
        baseOverrides(items: [_waiting], waits: true),
        route: () => appRouter('/proposal/w'),
      ),
      Shot(
        'request',
        baseOverrides(items: [_open]),
        route: () => appRouter('/proposal/o'),
      ),
      Shot('send', baseOverrides(), route: () => appRouter('/send')),
      Shot('receive', baseOverrides(), route: () => appRouter('/receive')),
      Shot('create', baseOverrides(), route: () => appRouter('/create')),
      Shot('join', baseOverrides(), route: () => appRouter('/join')),
      Shot(
        'protection',
        baseOverrides(),
        route: () => appRouter('/vault-protection'),
      ),
    ], folder: 'shipped');
    stdout.writeln(problems.join('\n'));
  });
}
