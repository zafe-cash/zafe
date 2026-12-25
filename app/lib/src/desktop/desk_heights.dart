import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';

String deskBlockHeights(BuildContext context) {
  final ref = ProviderScope.containerOf(context, listen: false);
  final synced = ref.read(vaultProvider).balance?.height;
  final server = ref.read(proposalsProvider).serverClock;
  return [
    if (synced != null) 'Synced to block $synced',
    if (server != null) ...[
      'Zcash server\'s newest block ${server.serverHeight}',
      'Expected ${server.height} at most',
    ],
  ].join('\n');
}
