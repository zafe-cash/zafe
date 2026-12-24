import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/animated_keyed_column.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';

enum StepState { done, current, failed }

class TimelineStep {
  const TimelineStep(this.state, this.title, [this.detail]);
  final StepState state;
  final String title;
  final String? detail;
}

class ProposalTimeline extends StatelessWidget {
  const ProposalTimeline({super.key, required this.steps});
  final List<TimelineStep> steps;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget node(TimelineStep s) => SizedBox(
      width: 20,
      height: 20,
      child: switch (s.state) {
        StepState.done => Container(
          decoration: BoxDecoration(
            color: s.title == 'Sent'
                ? colors.icon.value
                : colors.background.brandStrong,
            shape: BoxShape.circle,
          ),
          child: Center(
            child: AppIcon(
              AppIcons.check,
              size: 12,
              color: colors.text.inverse,
            ),
          ),
        ),
        StepState.current when s.title == 'Sending' => AppLoadingIcon(
          size: 20,
          color: colors.icon.brand,
        ),
        StepState.current => Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: colors.icon.brand, width: 2),
          ),
        ),
        StepState.failed => Container(
          decoration: BoxDecoration(
            color: colors.background.destructiveAlpha,
            shape: BoxShape.circle,
          ),
          child: Center(
            child: AppIcon(
              AppIcons.cross,
              size: 12,
              color: colors.icon.destructive,
            ),
          ),
        ),
      },
    );
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: AnimatedKeyedColumn(
        children: [
          for (var i = 0; i < steps.length; i++)
            IntrinsicHeight(
              key: ValueKey('${steps[i].state}:${steps[i].title}'),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    children: [
                      node(steps[i]),
                      if (i < steps.length - 1)
                        Expanded(
                          child: Container(
                            width: 2,
                            margin: const EdgeInsets.symmetric(vertical: 2),
                            color: steps[i + 1].state == StepState.done
                                ? colors.background.brandStrong.withValues(
                                    alpha: 0.5,
                                  )
                                : colors.border.regular,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: i < steps.length - 1 ? AppSpacing.sm : 0,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            steps[i].title,
                            style: AppTypography.labelLarge.copyWith(
                              color: steps[i].state == StepState.failed
                                  ? colors.text.destructive
                                  : colors.text.accent,
                              fontWeight: steps[i].state == StepState.current
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                          if (steps[i].detail != null)
                            Text(
                              steps[i].detail!,
                              style: AppTypography.bodySmall.copyWith(
                                color: colors.text.secondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
