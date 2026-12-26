import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/zafe_error_copy.dart' show readUpToBlock;
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/formatting/chain_day.dart' show momentOf;
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../desktop/desktop_kit.dart';
import '../../providers/proposals_provider.dart';

const kPickZcashServer = 'Pick another Zcash server';

typedef StillReading = ({int readTo, int height});

final stillReadingProvider = Provider<StillReading?>((ref) {
  final server = ref.watch(proposalsProvider.select((p) => p.serverClock));
  if (server == null || server.readToHeight >= server.serverHeight) return null;
  return (readTo: server.readToHeight, height: server.serverHeight);
});

String readUpTo(StillReading reading) =>
    readUpToBlock(reading.readTo, reading.height);

final lastFullCheckProvider = Provider<DateTime?>((ref) {
  final unchecked = ref.watch(
    proposalsProvider.select((p) => p.serverClock?.unchecked),
  );
  return unchecked == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(unchecked.sinceSecs.toInt() * 1000);
});

final readingWordsProvider = Provider<String?>((ref) {
  final reading = ref.watch(stillReadingProvider);
  if (reading != null) return readUpTo(reading);
  final checked = ref.watch(lastFullCheckProvider);
  return checked == null
      ? null
      : 'History last checked in full ${momentOf(checked)}.';
});

class PickZcashServer extends StatelessWidget {
  const PickZcashServer({super.key});

  @override
  Widget build(BuildContext context) {
    void pick() => context.push('/zcash-server');
    return isDesktopPlatform
        ? DeskButton(
            label: kPickZcashServer,
            kind: DeskButtonKind.secondary,
            onPressed: pick,
          )
        : AppButton(
            expand: true,
            variant: AppButtonVariant.secondary,
            onPressed: pick,
            child: const Text(kPickZcashServer),
          );
  }
}

class ReadingLine extends ConsumerWidget {
  const ReadingLine({super.key, this.offersServer = false});
  final bool offersServer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = ref.watch(readingWordsProvider);
    if (words == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        children: [
          Text(
            words,
            textAlign: TextAlign.center,
            style: isDesktopPlatform
                ? DesktopType.body.copyWith(color: context.desk.muted)
                : AppTypography.bodySmall.copyWith(
                    color: context.colors.text.secondary,
                  ),
          ),
          if (offersServer) ...[
            const SizedBox(height: AppSpacing.xs),
            const PickZcashServer(),
          ],
        ],
      ),
    );
  }
}
