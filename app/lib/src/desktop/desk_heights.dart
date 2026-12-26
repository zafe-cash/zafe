import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/formatting/chain_day.dart' show momentOf;
import '../features/home/reading_line.dart';
import '../providers/proposals_provider.dart';

String deskBlockHeights(BuildContext context) {
  final ref = ProviderScope.containerOf(context, listen: false);
  final server = ref.read(proposalsProvider).serverClock;
  final checked = ref.read(lastFullCheckProvider);
  return [
    if (server != null) ...[
      'Read up to block ${server.readToHeight}',
      'Zcash server\'s newest block ${server.serverHeight}',
      'Expected ${server.height} at most',
    ],
    if (checked != null) 'History last checked in full ${momentOf(checked)}',
  ].join('\n');
}
