import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../providers/setup_wait.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../onboarding/leave_setup.dart' show openVault;
import 'vault_switcher_sheet.dart';

typedef WaitingVault = ({String id, String name, String line, bool asks});

List<WaitingVault> waitingVaults(WidgetRef ref) {
  final state = ref.watch(vaultProvider);
  final names = ref.watch(vaultNamesProvider);
  return [
    for (final v in state.waitingElsewhere)
      (
        id: v.id,
        name: vaultDisplayName(v, names[v.id]),
        line: (state.waits[v.id] ?? const SetupWait.unknown()).line,
        asks: state.waits[v.id]?.asks ?? false,
      ),
  ]..sort((a, b) => a.asks == b.asks ? 0 : (a.asks ? -1 : 1));
}

class WaitingVaults extends ConsumerWidget {
  const WaitingVaults({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = waitingVaults(ref);
    if (waiting.isEmpty) return const SizedBox.shrink();
    final vaults = ref.watch(vaultProvider).vaults;
    final names = ref.watch(vaultNamesProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.s,
          vertical: AppSpacing.xs,
        ),
        child: Column(
          children: [
            for (final w in waiting)
              VaultRow(
                key: ValueKey('waiting:${w.id}'),
                vault: vaults.firstWhere((v) => v.id == w.id),
                localName: names[w.id],
                onTap: () => openVault(context, ref, w.id),
                trailing: AppIcon(
                  AppIcons.chevronForward,
                  size: 20,
                  color: context.colors.icon.muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
