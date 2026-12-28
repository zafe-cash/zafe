import 'desktop/desk_licenses.dart';
import 'desktop/desk_group.dart';
import 'core/platform/secure_screen.dart';
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPage;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/layout/app_column.dart';
import 'core/security/app_lock_gate.dart';
import 'core/theme/app_theme_host.dart';
import 'core/theme/material_theme.dart';
import 'features/backup/backup_prompt_screen.dart';
import 'features/backup/export_screen.dart';
import 'features/backup/no_backup_screen.dart';
import 'features/backup/restore_screen.dart';
import 'features/home/home_screen.dart';
import 'features/home/unapproved_spend.dart';
import 'features/home/vault_shell.dart';
import 'features/signers/signers_screen.dart';
import 'features/onboarding/create_vault_screen.dart';
import 'features/onboarding/join_vault_screen.dart';
import 'core/config/network_config.dart';
import 'features/scan/qr_scan_screen.dart';
import 'features/onboarding/setup_of_open_vault.dart';
import 'features/onboarding/welcome_screen.dart';
import 'features/proposals/activity_screen.dart';
import 'features/proposals/proposal_screen.dart';
import 'features/proposals/sending_screen.dart';
import 'features/receive/receive_screen.dart';
import 'features/relay_move/relay_move_screen.dart';
import 'features/proposals/left_screen.dart';
import 'features/received/received_screen.dart';
import 'features/send/payment_link.dart';
import 'features/send/payment_request_screen.dart';
import 'features/send/send_screen.dart';
import 'features/settings/relay_picker.dart';
import 'features/home/sync_status_screen.dart';
import 'features/settings/diagnostics_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/settings/vault_server_screen.dart';
import 'features/settings/zcash_server_screen.dart';
import 'features/policy/spending_policy_screen.dart';
import 'features/signers/change_screens.dart';
import 'features/signers/join_change_screen.dart';
import 'features/settings/vault_protection_screen.dart';
import 'providers/device_lock_provider.dart';
import 'providers/tor_provider.dart';
import 'providers/linked_computers_provider.dart';
import 'providers/member_changes_provider.dart';
import 'providers/proposals_provider.dart';
import 'providers/received_provider.dart';
import 'providers/unapproved_spends_provider.dart';
import 'providers/unfinished_setups_provider.dart';
import 'providers/server_failover_provider.dart';
import 'providers/theme_mode_provider.dart';
import 'notifications/notice_board.dart' show parsePayload;
import 'notifications/notice_route.dart';
import 'notifications/vault_watch.dart';
import 'features/vaults/manage_vaults_screen.dart';
import 'providers/app_notices_provider.dart';
import 'providers/vault_provider.dart';
import 'features/settings/computer_password_screen.dart';
import 'core/security/desktop_secrets.dart';
import 'desktop/desktop_page.dart';
import 'desktop/desk_link.dart';
import 'desktop/desktop_routes.dart';
import 'services/app_update.dart';
import 'services/desktop_update.dart';
import 'services/relaunch_guard.dart'
    show losesWriting, openPages, relaunchGuardProvider;
import 'core/widgets/app_confirm.dart';
import 'services/invite_links.dart';
import 'features/relay_move/move_link.dart';
import 'features/relay_move/move_link_screens.dart';
import 'features/link/link_screens.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final initial = ref.read(vaultProvider).landing;

  Page<void> page(Widget child, {bool desk = false}) => isDesktopPlatform
      ? DeskRoutePage(child: desk ? child : DeskLegacyPage(child: child))
      : CupertinoPage(child: AppColumn(child: child));

  late final GoRouter router;
  Future<void> openTapped() async {
    final payload = notificationTaps.value;
    final ids = payload == null ? null : parsePayload(payload);
    if (ids == null) return;
    notificationTaps.value = null;
    final (vaultId, item) = ids;
    final vaults = ref.read(vaultProvider);
    if (item == kSetupItem) {
      if (!vaults.vaults.any((v) => v.id == vaultId)) return;
      await ref.read(vaultProvider.notifier).showVault(vaultId);
      router.go(ref.read(vaultProvider).landing);
      return;
    }
    if (!vaults.vaults.any((v) => v.id == vaultId && v.ready)) return;
    if (vaults.activeId != vaultId || vaults.isAdding) {
      await ref.read(vaultProvider.notifier).switchTo(vaultId);
      router.go('/home');
    }
    final route = routeOfNotice(item);
    if (route.tab case final tab?) router.go(tab);
    if (route.page case final page?) router.push(page);
  }

  void onTap() => unawaited(openTapped());
  notificationTaps.addListener(onTap);
  ref.onDispose(() => notificationTaps.removeListener(onTap));
  WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(openTapped()));

  Future<bool> maySetAsideWriting({
    required String title,
    required String confirmLabel,
  }) async {
    final context = rootNavigatorKey.currentContext;
    final loses = losesWriting(
      openPages(router),
      isWriting: ref.read(relaunchGuardProvider).isWriting,
    );
    if (!loses || context == null || !context.mounted) return true;
    return showAppConfirm(
      context,
      title: title,
      body: 'What you\'re writing here is lost.',
      confirmLabel: confirmLabel,
      cancelLabel: 'Keep writing',
    );
  }

  void openMoveLink() {
    final link = moveLinks.value;
    if (link == null) return;
    if (ref.read(appLockedProvider)) return;
    final vaults = ref.read(vaultProvider);
    if (vaults.isSettingUp) return;
    if (ref.read(proposalsProvider).sends.values.any((s) => s.running)) return;
    final here = router.routerDelegate.currentConfiguration.uri.path;
    if (here == '/backup-prompt') return;
    moveLinks.value = null;
    final info = readMoveLink(link);
    if (moveLinkProblem(vaults, info) case final problem?) {
      ref
          .read(appNoticesProvider.notifier)
          .show(AppNotice(id: 'move-link', title: 'Move link', body: problem));
      return;
    }
    final target = vaultWithId(vaults.vaults, info!.vaultId)!;
    unawaited(() async {
      if (vaults.activeId != target.id || vaults.isAdding) {
        if (!await maySetAsideWriting(
          title: 'Open the move link?',
          confirmLabel: 'Open link',
        )) {
          return;
        }
        await ref.read(vaultProvider.notifier).switchTo(target.id);
        router.go('/home');
      }
      router.push(followMovePath(info.link));
    }());
  }

  moveLinks.addListener(openMoveLink);
  ref.onDispose(() => moveLinks.removeListener(openMoveLink));
  WidgetsBinding.instance.addPostFrameCallback((_) {
    void retry() => scheduleMicrotask(openMoveLink);
    router.routerDelegate.addListener(retry);
    ref.onDispose(() => router.routerDelegate.removeListener(retry));
    openMoveLink();
  });

  void openInviteLink() {
    final invite = inviteLinks.value;
    if (invite == null) return;
    if (ref.read(appLockedProvider)) return;
    final vaults = ref.read(vaultProvider);
    if (vaults.isSettingUp) return;
    if (ref.read(proposalsProvider).sends.values.any((s) => s.running)) return;
    final here = router.routerDelegate.currentConfiguration.uri.path;
    if (here == '/backup-prompt') return;
    inviteLinks.value = null;
    unawaited(() async {
      if (!await maySetAsideWriting(
        title: 'Open the invite?',
        confirmLabel: 'Open invite',
      )) {
        return;
      }
      if (ref.read(vaultProvider).activeId != null) {
        ref.read(vaultProvider.notifier).beginAddVault();
      }
      router.go('/welcome');
      router.push(
        Uri(path: '/join', queryParameters: {'invite': invite}).toString(),
      );
    }());
  }

  inviteLinks.addListener(openInviteLink);
  ref.onDispose(() => inviteLinks.removeListener(openInviteLink));
  WidgetsBinding.instance.addPostFrameCallback((_) {
    void retry() => scheduleMicrotask(openInviteLink);
    router.routerDelegate.addListener(retry);
    ref.onDispose(() => router.routerDelegate.removeListener(retry));
    openInviteLink();
  });

  void openPaymentLink() {
    final link = paymentLinks.value;
    if (link == null) return;
    void tell(String title, String body) => ref
        .read(appNoticesProvider.notifier)
        .show(AppNotice(id: 'payment-link', title: title, body: body));

    if (paymentLinkExpired(link, DateTime.now())) {
      paymentLinks.value = null;
      tell('Payment link expired', kPaymentLinkExpiredMessage);
      return;
    }
    if (ref.read(appLockedProvider)) return;
    final vaults = ref.read(vaultProvider);
    if (!vaults.vaults.any((v) => v.ready)) {
      paymentLinks.value = null;
      tell('No vault yet', kPaymentLinkNoVaultMessage);
      return;
    }
    if (vaults.isSettingUp && (vaults.membership?.sealed ?? false)) return;
    final here = router.routerDelegate.currentConfiguration.uri.path;
    if (here == '/backup-prompt') return;
    paymentLinks.value = null;
    here == '/payment-request'
        ? router.pushReplacement('/payment-request', extra: link)
        : router.push('/payment-request', extra: link);
  }

  paymentLinks.addListener(openPaymentLink);
  ref.onDispose(() => paymentLinks.removeListener(openPaymentLink));
  ref.listen(appLockedProvider, (_, locked) {
    if (!locked) {
      ref.read(proposalsProvider.notifier).recordInView();
      unawaited(ref.read(memberChangesProvider.notifier).recordInView());
      ref.read(receivedProvider.notifier).recordInView();
      ref.read(unapprovedSpendsProvider.notifier).recordInView();
      ref.read(linkedComputersProvider.notifier).recordInView();
      ref.read(linkDraftsProvider.notifier).recordInView();
    }
    scheduleMicrotask(openPaymentLink);
    scheduleMicrotask(openInviteLink);
    scheduleMicrotask(openMoveLink);
  });
  ref.listen(serverFailoverProvider, (_, moved) {
    if (moved == null) return;
    ref
        .read(appNoticesProvider.notifier)
        .show(
          AppNotice(
            id: 'server-failover',
            title: 'Zcash server switched',
            body: moved.message,
          ),
        );
  });
  WidgetsBinding.instance.addPostFrameCallback((_) {
    void retry() => scheduleMicrotask(openPaymentLink);
    router.routerDelegate.addListener(retry);
    ref.onDispose(() => router.routerDelegate.removeListener(retry));
    openPaymentLink();
  });

  const serverRoutes = ['/pick-server', '/zcash-server'];
  final routes = <RouteBase>[
    if (isDesktopPlatform)
      GoRoute(
        path: '/link',
        pageBuilder: (_, _) => page(const DeskLinkScreen(), desk: true),
      ),
    GoRoute(
      path: '/welcome',
      pageBuilder: (_, _) => isDesktopPlatform
          ? DeskRoutePage(child: const WelcomeScreen())
          : const CupertinoPage(child: WelcomeScreen()),
    ),
    GoRoute(
      path: '/create',
      pageBuilder: (_, _) => page(const CreateVaultScreen(), desk: true),
    ),
    GoRoute(
      path: '/join',
      pageBuilder: (_, state) => page(
        SecureScreen(
          child: JoinVaultScreen(
            initialInvite: state.uri.queryParameters['invite'],
          ),
        ),
        desk: true,
      ),
    ),
    GoRoute(
      path: '/scan-invite',
      pageBuilder: (_, _) =>
          page(const SecureScreen(child: ScanInviteScreen()), desk: true),
    ),
    GoRoute(
      path: '/scan-relay',
      pageBuilder: (_, _) => page(const ScanRelayScreen(), desk: true),
    ),
    GoRoute(
      path: '/zcash-server',
      pageBuilder: (_, _) => page(const ZcashServerScreen(), desk: true),
    ),
    GoRoute(
      path: '/pick-server',
      pageBuilder: (_, state) {
        final args = state.extra as RelayPickerArgs?;
        return page(
          args == null
              ? const RelayPickerScreen(title: 'Server', initialUrl: '')
              : RelayPickerScreen(
                  title: args.title,
                  initialUrl: args.selectedUrl,
                  currentUrl: args.currentUrl,
                  initialToken: args.token,
                  askToken: args.askToken,
                  confirmLabel: args.confirmLabel,
                ),
          desk: true,
        );
      },
    ),
    GoRoute(
      path: '/scan-link',
      pageBuilder: (_, _) => page(const ScanLinkScreen(), desk: true),
    ),
    GoRoute(
      path: '/linked-computers',
      pageBuilder: (_, _) => page(const LinkedComputersScreen(), desk: true),
    ),
    GoRoute(
      path: '/link-check',
      pageBuilder: (_, state) => switch (state.extra) {
        final String code => page(
          SecureScreen(child: LinkCheckScreen(code: code)),
          desk: true,
        ),
        _ => page(
          isDesktopPlatform
              ? const DeskNothingHere(
                  title: 'Link a computer',
                  body: 'This code is no longer open. Show a new one.',
                )
              : const SizedBox.shrink(),
          desk: true,
        ),
      },
    ),
    GoRoute(
      path: '/scan-recipient',
      pageBuilder: (_, _) =>
          page(const ScanRecipientScreen(network: kZafeNetwork), desk: true),
    ),
    GoRoute(
      path: '/setup',
      pageBuilder: (_, _) =>
          page(const SecureScreen(child: SetupOfOpenVault()), desk: true),
    ),
    GoRoute(
      path: '/joined',
      pageBuilder: (_, _) => page(const JoinedScreen(), desk: true),
    ),
    GoRoute(
      path: '/join-words',
      pageBuilder: (_, _) => page(
        const SecureScreen(child: SetupOfOpenVault(after: true)),
        desk: true,
      ),
    ),
    GoRoute(
      path: '/signers/change',
      pageBuilder: (_, state) => page(
        ChangePlanScreen(
          leaving: [?state.uri.queryParameters['leave']],
          joining: int.tryParse(state.uri.queryParameters['join'] ?? '') ?? 0,
          samePerson: state.uri.queryParameters['phone'] == '1',
        ),
        desk: true,
      ),
    ),
    GoRoute(
      path: '/signers/change/:id',
      pageBuilder: (_, state) =>
          page(ChangeScreen(id: state.pathParameters['id']!), desk: true),
      routes: [
        GoRoute(
          path: 'invite',
          pageBuilder: (_, state) => page(
            SecureScreen(
              child: ChangeInviteScreen(
                id: state.pathParameters['id']!,
                fresh: state.uri.queryParameters['new'] == '1',
                samePerson: state.uri.queryParameters['phone'] == '1',
                leaving: state.uri.queryParameters['leave'],
              ),
            ),
            desk: true,
          ),
        ),
        GoRoute(
          path: 'words/:joiner',
          pageBuilder: (_, state) => page(
            SecureScreen(
              child: ChangeWordsScreen(
                id: state.pathParameters['id']!,
                joiner: state.pathParameters['joiner']!,
              ),
            ),
            desk: true,
          ),
        ),
      ],
    ),
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => isDesktopPlatform
          ? shell
          : AppColumn(child: VaultShell(shell: shell)),
      branches: [
        for (final (path, screen) in const [
          ('/home', HomeScreen()),
          ('/activity', ActivityScreen()),
          ('/signers', SignersScreen()),
          ('/settings', SettingsScreen()),
        ])
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: path,
                pageBuilder: (_, _) => NoTransitionPage(child: screen),
              ),
            ],
          ),
      ],
    ),
    GoRoute(
      path: '/receive',
      pageBuilder: (_, _) => page(const ReceiveScreen(), desk: true),
    ),
    GoRoute(
      path: '/unapproved',
      pageBuilder: (_, _) => page(const UnapprovedScreen(), desk: true),
    ),
    GoRoute(
      path: '/left/:txid',
      pageBuilder: (_, state) =>
          page(LeftScreen(txid: state.pathParameters['txid']!), desk: true),
    ),
    GoRoute(
      path: '/received/:txid',
      pageBuilder: (_, state) =>
          page(ReceivedScreen(txid: state.pathParameters['txid']!), desk: true),
    ),
    GoRoute(
      path: '/export',
      pageBuilder: (_, state) => page(
        SecureScreen(
          child: ExportScreen(
            thenHome: state.uri.queryParameters['then'] == 'home',
          ),
        ),
        desk: true,
      ),
    ),
    GoRoute(
      path: '/backup-prompt',
      pageBuilder: (_, _) => page(const BackupPromptScreen(), desk: true),
    ),
    GoRoute(
      path: '/restore',
      pageBuilder: (_, _) =>
          page(const SecureScreen(child: RestoreScreen()), desk: true),
    ),
    GoRoute(
      path: '/no-backup',
      pageBuilder: (_, _) => page(const NoBackupScreen(), desk: true),
    ),
    GoRoute(
      path: '/computer-password',
      pageBuilder: (_, _) => page(const ComputerPasswordScreen(), desk: true),
    ),
    GoRoute(
      path: '/diagnostics',
      pageBuilder: (_, _) => page(const DiagnosticsScreen(), desk: true),
    ),
    if (isDesktopPlatform)
      GoRoute(
        path: '/licenses',
        pageBuilder: (_, _) => page(const DeskLicenses(), desk: true),
      ),
    GoRoute(
      path: '/status',
      pageBuilder: (_, _) => page(const SyncStatusScreen(), desk: true),
    ),
    GoRoute(
      path: '/vault-server',
      pageBuilder: (_, _) => page(const VaultServerScreen(), desk: true),
      routes: [
        GoRoute(
          path: 'follow',
          pageBuilder: (_, state) => page(
            FollowMoveScreen(link: state.uri.queryParameters['link'] ?? ''),
            desk: true,
          ),
        ),
        GoRoute(
          path: 'link',
          pageBuilder: (_, _) => page(const EnterMoveLinkScreen(), desk: true),
          routes: [
            GoRoute(
              path: 'scan',
              pageBuilder: (_, _) => page(const ScanMoveScreen(), desk: true),
            ),
          ],
        ),
        GoRoute(
          path: 'moved',
          pageBuilder: (_, _) => page(const VaultMovedScreen(), desk: true),
        ),
      ],
    ),
    GoRoute(
      path: '/vaults',
      pageBuilder: (_, _) => page(const ManageVaultsScreen(), desk: true),
    ),
    GoRoute(
      path: '/vault-protection',
      pageBuilder: (_, _) => page(const VaultProtectionScreen(), desk: true),
    ),
    GoRoute(
      path: '/spending-policy',
      pageBuilder: (_, _) => page(const SpendingPolicyScreen(), desk: true),
      routes: [
        GoRoute(
          path: 'edit',
          pageBuilder: (_, state) => page(
            PolicyEditorScreen(
              turnOff: state.uri.queryParameters['off'] == '1',
            ),
            desk: true,
          ),
        ),
        GoRoute(
          path: 'change/:id',
          pageBuilder: (_, state) => page(
            PolicyChangeScreen(id: state.pathParameters['id']!),
            desk: true,
          ),
        ),
      ],
    ),
    GoRoute(
      path: '/payment-request',
      pageBuilder: (_, state) => switch (state.extra) {
        final PendingPaymentLink link => page(
          PaymentRequestScreen(link: link),
          desk: true,
        ),
        _ => page(
          isDesktopPlatform
              ? const DeskNothingHere(
                  title: 'Payment request',
                  body: 'This request is no longer open. Open its link again.',
                )
              : const SizedBox.shrink(),
          desk: true,
        ),
      },
    ),
    GoRoute(
      path: '/send',
      pageBuilder: (_, state) =>
          page(SendScreen(prefill: state.extra as SendPrefill?), desk: true),
    ),
    GoRoute(
      path: '/proposal/:id',
      pageBuilder: (_, state) => page(
        ProposalScreen(
          id: state.pathParameters['id']!,
          asksCancel: state.uri.queryParameters['cancel'] == '1',
          reconsiders: state.uri.queryParameters['approve'] == '1',
          wasProposedBefore: state.uri.queryParameters['again'] == '1',
        ),
        desk: true,
      ),
      routes: [
        GoRoute(
          path: 'send',
          parentNavigatorKey: isDesktopPlatform ? rootNavigatorKey : null,
          pageBuilder: (_, state) =>
              page(SendingScreen(id: state.pathParameters['id']!), desk: true),
        ),
      ],
    ),
  ];
  return router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initial,
    overridePlatformDefaultLocation: true,
    redirect: (context, state) {
      final vault = ref.read(vaultProvider);
      final loc = state.matchedLocation;
      final inVault = const [
        '/home',
        '/receive',
        '/send',
        '/proposal',
        '/settings',
        '/signers',
        '/vault-protection',
        '/spending-policy',
        '/joined',
        '/join-words',
        '/vaults',
        '/export',
        '/activity',
        '/unapproved',
        '/left',
        '/backup-prompt',
        '/scan-recipient',
        '/scan-link',
        '/linked-computers',
        '/link-check',
        '/vault-server',
        '/status',
        '/diagnostics',
        '/licenses',
        '/computer-password',
      ].any(loc.startsWith);
      if (loc == '/payment-request' || loc == '/link') return null;
      if (vault.hasVault &&
          !vault.canSign &&
          (const [
                '/export',
                '/backup-prompt',
                '/vault-server',
                '/spending-policy/edit',
              ].any(loc.startsWith) ||
              loc == '/signers/change' ||
              loc.contains(RegExp(r'^/signers/change/[^/]+/')) ||
              (loc.startsWith('/proposal/') && loc.endsWith('/send')))) {
        return '/home';
      }
      if (loc == '/vaults' && !vault.hasVault && vault.vaults.isNotEmpty) {
        return null;
      }
      if (loc == '/scan-relay' || serverRoutes.any(loc.startsWith)) {
        return null;
      }
      if (vault.hasVault && !inVault) return '/home';
      if (!vault.hasVault && inVault) return vault.landing;
      return null;
    },
    routes: isDesktopPlatform ? desktopRoutes(routes) : routes,
  );
});

class ZafeApp extends ConsumerWidget {
  const ZafeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    ref.watch(torLifecycleProvider);
    ref.watch(unfinishedSetupsProvider);
    ref.watch(appUpdateProvider);
    ref.watch(desktopUpdateProvider);
    return AppThemeHost(
      themeMode: themeMode,
      child: MaterialApp.router(
        title: kPhoneAppName,
        debugShowCheckedModeBanner: false,
        theme: buildMaterialLightTheme(),
        darkTheme: buildMaterialDarkTheme(),
        themeMode: themeMode,
        routerConfig: ref.watch(appRouterProvider),
        builder: (context, child) => AppLockGate(child: child!),
      ),
    );
  }
}
