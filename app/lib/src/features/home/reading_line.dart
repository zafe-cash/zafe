import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../desktop/desktop_kit.dart';

const kPickZcashServer = 'Pick another Zcash server';

typedef StillReading = ({int readTo, int height});

final stillReadingProvider = Provider<StillReading?>((ref) => null);

String readUpTo(StillReading reading) =>
    'Read up to block ${reading.readTo} of ${reading.height}.';

class ReadingLine extends ConsumerWidget {
  const ReadingLine({super.key, this.offersServer = false});
  final bool offersServer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = ref.watch(stillReadingProvider);
    if (reading == null) return const SizedBox.shrink();
    void pick() => context.push('/zcash-server');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        children: [
          Text(
            readUpTo(reading),
            textAlign: TextAlign.center,
            style: isDesktopPlatform
                ? DesktopType.body.copyWith(color: context.desk.muted)
                : AppTypography.bodySmall.copyWith(
                    color: context.colors.text.secondary,
                  ),
          ),
          if (offersServer) ...[
            const SizedBox(height: AppSpacing.xs),
            if (isDesktopPlatform)
              DeskButton(
                label: kPickZcashServer,
                kind: DeskButtonKind.secondary,
                onPressed: pick,
              )
            else
              AppButton(
                expand: true,
                variant: AppButtonVariant.secondary,
                onPressed: pick,
                child: const Text(kPickZcashServer),
              ),
          ],
        ],
      ),
    );
  }
}
