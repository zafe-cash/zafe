import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/vault_provider.dart';
import '../signers/join_change_screen.dart';
import 'setup_screen.dart';

class SetupOfOpenVault extends ConsumerWidget {
  const SetupOfOpenVault({super.key, this.after = false});

  final bool after;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (id, isJoining) = ref.watch(
      vaultProvider.select((v) => (v.activeId, v.isJoiningChange)),
    );
    if (id == null) return const SizedBox.shrink();
    return isJoining || after
        ? JoinChangeScreen(key: ValueKey(id), after: after)
        : SetupScreen(key: ValueKey(id), vaultId: id);
  }
}
