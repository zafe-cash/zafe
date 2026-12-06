import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/desktop_nav.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/layout/mobile/app_mobile_shell.dart';
import '../../core/security/app_lock.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/layout/mobile/app_mobile_tab_bar.dart';
import '../../core/widgets/app_icon.dart';
import '../../providers/device_lock_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../backup/backup_prompt_screen.dart' show backupStatusProvider;
import 'desktop_detail_pane.dart';

class VaultShell extends ConsumerWidget {
  const VaultShell({required this.shell, super.key});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(vaultProvider).myKeyHex;
    final proposals = ref.watch(proposalsProvider);
    final moves = proposals.seatMoves;
    final signers =
        moves.any((m) => m.oldKeyHex != me && !m.approvals.contains(me)) ||
        proposals.myPendingSeat(me) != null ||
        ref.watch(backupStatusProvider).value == false;
    final items = [
      const AppMobileTabItem(iconName: AppIcons.home, label: 'Home'),
      const AppMobileTabItem(iconName: AppIcons.history, label: 'Activity'),
      AppMobileTabItem(
        iconName: AppIcons.users,
        label: 'Signers',
        badge: signers,
      ),
      const AppMobileTabItem(iconName: AppIcons.cog, label: 'Settings'),
    ];
    void select(int i) =>
        shell.goBranch(i, initialLocation: i == shell.currentIndex);
    final arrangement = windowArrangement(context);
    if (isDesktopPlatform && arrangement != WindowArrangement.compact) {
      final lockable = ref.watch(appLockDelayProvider) != AppLockDelay.off;
      final split =
          arrangement == WindowArrangement.expanded && shell.currentIndex < 2;
      return DesktopNavShell(
        arrangement: arrangement,
        items: items,
        currentIndex: shell.currentIndex,
        onSelect: select,
        onLock: lockable
            ? () => ref.read(appLockedProvider.notifier).lock()
            : null,
        body: split
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: kListPaneWidth,
                    child: ListPaneScope(child: shell),
                  ),
                  const Expanded(child: DesktopDetailPane()),
                ],
              )
            : shell,
      );
    }
    return AppMobileShell(
      body: shell,
      tabBar: AppMobileTabBar(
        items: items,
        currentIndex: shell.currentIndex,
        onSelect: select,
      ),
    );
  }
}
