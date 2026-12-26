import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/formatting/zec_amount.dart';
import '../core/privacy/amount_display.dart';
import '../core/storage/zafe_secure_store.dart';
import '../core/theme/app_theme.dart';
import '../features/vaults/vault_emblem.dart';
import '../features/vaults/vault_switcher_sheet.dart'
    show readableSummary, vaultDisplayName, waitingLine;
import '../providers/privacy_mode_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import 'desktop_kit.dart';

class VaultMenu extends ConsumerWidget {
  const VaultMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final state = ref.watch(vaultProvider);
    final names = ref.watch(vaultNamesProvider);
    final router = GoRouter.of(context);
    void close() => Navigator.of(context).pop();
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final v in state.vaults)
                    _VaultItem(
                      vault: v,
                      name: vaultDisplayName(v, names[v.id]),
                      current: v.id == state.activeId,
                      onTap: () async {
                        close();
                        if (v.id == state.activeId) return;
                        await ref.read(vaultProvider.notifier).switchTo(v.id);
                        router.go(ref.read(vaultProvider).landing);
                      },
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Container(height: 1, color: d.line),
          ),
          _MenuRow(
            icon: DeskIcons.plus,
            label: 'Add vault',
            onTap: () {
              close();
              ref.read(vaultProvider.notifier).beginAddVault();
              router.go('/welcome');
            },
          ),
          _MenuRow(
            icon: DeskIcons.settings,
            label: 'Manage vaults',
            onTap: () {
              close();
              router.push('/vaults');
            },
          ),
        ],
      ),
    );
  }
}

class _VaultItem extends ConsumerWidget {
  const _VaultItem({
    required this.vault,
    required this.name,
    required this.current,
    required this.onTap,
  });

  final StoredVault vault;
  final String name;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final state = ref.watch(vaultProvider);
    final balance = state.balances[vault.id]?.totalZat;
    final summary = readableSummary(vault);
    final waitsFor = waitingLine(vault, state);
    final asks = waitsFor != null && (state.waits[vault.id]?.asks ?? false);
    final detail = [
      ?waitsFor,
      if (summary != null) '${summary.threshold} of ${summary.members.length}',
      if (balance != null)
        amountWithTicker(
          ZecAmount.fromZatoshi(balance).balance.amountText,
          hide: ref.watch(privacyModeProvider),
        ),
    ].join(' · ');
    return DeskHover(
      semanticsLabel: name,
      onTap: onTap,
      builder: (context, hover) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: hover || current ? d.window : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            VaultEmblem(vaultId: vault.id, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: DesktopType.bodyMedium.copyWith(color: d.ink),
                  ),
                  if (detail.isNotEmpty)
                    Text(
                      detail,
                      style: DesktopType.body.copyWith(
                        color: asks ? d.brandText : d.muted,
                      ),
                    ),
                ],
              ),
            ),
            if (current)
              DeskIcon(DeskIcons.check, size: 16, color: d.brandText),
          ],
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: label,
      onTap: onTap,
      builder: (context, hover) => Container(
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: hover ? d.window : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            DeskIcon(icon, size: 16, color: d.inkSecondary),
            const SizedBox(width: 10),
            Text(label, style: DesktopType.bodyMedium.copyWith(color: d.ink)),
          ],
        ),
      ),
    );
  }
}
