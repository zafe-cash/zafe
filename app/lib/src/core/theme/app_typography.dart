library;

import 'package:flutter/widgets.dart';

const kTabularFigures = [FontFeature.tabularFigures()];

const _hero = TextStyle(
  fontFamily: 'Space Grotesk',
  fontWeight: FontWeight.w500,
  fontSize: 44,
  height: 48 / 44,
  letterSpacing: -0.88,
  fontFeatures: kTabularFigures,
);

const _heroTicker = TextStyle(
  fontFamily: 'Space Grotesk',
  fontWeight: FontWeight.w500,
  fontSize: 22,
  height: 28 / 22,
  letterSpacing: 0,
);

const _title = TextStyle(
  fontFamily: 'Space Grotesk',
  fontWeight: FontWeight.w500,
  fontSize: 28,
  height: 34 / 28,
  letterSpacing: -0.28,
  fontFeatures: kTabularFigures,
);

const _heading = TextStyle(
  fontFamily: 'Space Grotesk',
  fontWeight: FontWeight.w500,
  fontSize: 22,
  height: 28 / 22,
  letterSpacing: 0,
);

const _amount = TextStyle(
  fontFamily: 'Space Grotesk',
  fontWeight: FontWeight.w500,
  fontSize: 18,
  height: 24 / 18,
  letterSpacing: 0,
  fontFeatures: kTabularFigures,
);

const _amountTicker = TextStyle(
  fontFamily: 'Space Grotesk',
  fontWeight: FontWeight.w500,
  fontSize: 14,
  height: 24 / 14,
  letterSpacing: 0,
);

const _mono = TextStyle(
  fontFamily: 'JetBrains Mono',
  fontWeight: FontWeight.w400,
  fontSize: 14,
  height: 20 / 14,
  letterSpacing: 0,
);

abstract final class AppTypography {
  static const hero = _hero;

  static const heroTicker = _heroTicker;

  static const title = _title;

  static const heading = _heading;

  static const amount = _amount;

  static const amountTicker = _amountTicker;

  static const mono = _mono;

  static const displayLarge = _hero;

  static const displayMedium = _hero;

  static const displaySmall = _title;

  static const headlineLarge = _title;

  static const headlineMedium = _title;

  static const headlineSmall = TextStyle(
    fontFamily: 'DM Sans',
    fontWeight: FontWeight.w500,
    fontSize: 18,
    height: 24 / 18,
    letterSpacing: -0.18,
  );

  static const bodyLarge = headlineSmall;

  static const bodyMedium = TextStyle(
    fontFamily: 'DM Sans',
    fontWeight: FontWeight.w400,
    fontSize: 16,
    height: 24 / 16,
    letterSpacing: 0,
  );

  static const bodyMediumStrong = TextStyle(
    fontFamily: 'DM Sans',
    fontWeight: FontWeight.w500,
    fontSize: 16,
    height: 24 / 16,
    letterSpacing: 0,
  );

  static const bodySmall = TextStyle(
    fontFamily: 'DM Sans',
    fontWeight: FontWeight.w400,
    fontSize: 14,
    height: 20 / 14,
    letterSpacing: 0,
  );

  static const bodyExtraSmall = bodySmall;

  static const labelLarge = TextStyle(
    fontFamily: 'DM Sans',
    fontWeight: FontWeight.w500,
    fontSize: 16,
    height: 20 / 16,
    letterSpacing: 0,
  );

  static const labelMedium = TextStyle(
    fontFamily: 'DM Sans',
    fontWeight: FontWeight.w500,
    fontSize: 14,
    height: 20 / 14,
    letterSpacing: 0,
  );

  static const labelSmall = labelMedium;

  static const labelFigures = TextStyle(
    fontFamily: 'DM Sans',
    fontWeight: FontWeight.w500,
    fontSize: 14,
    height: 20 / 14,
    letterSpacing: 0,
    fontFeatures: kTabularFigures,
  );

  static const codeMedium = _mono;

  static const codeSmall = _mono;
}

TextStyle _grotesk(
  double size, {
  FontWeight weight = FontWeight.w500,
  double? height,
  double tracking = 0,
  bool figures = false,
}) => TextStyle(
  fontFamily: 'Space Grotesk',
  fontWeight: weight,
  fontSize: size,
  height: height,
  letterSpacing: size * tracking,
  fontFeatures: figures ? kTabularFigures : null,
);

TextStyle _sans(double size, {FontWeight weight = FontWeight.w400}) =>
    TextStyle(
      fontFamily: 'DM Sans',
      fontWeight: weight,
      fontSize: size,
      height: 1.45,
      letterSpacing: 0,
    );

abstract final class DesktopType {
  static final balance = _grotesk(
    64,
    height: 1,
    tracking: -0.025,
    figures: true,
  );
  static final balanceTicker = _grotesk(40, height: 1, tracking: 0.02);
  static final reviewAmount = _grotesk(
    52,
    height: 1,
    tracking: -0.025,
    figures: true,
  );
  static final reviewTicker = _grotesk(32, height: 1, tracking: 0.02);
  static final composerAmount = _grotesk(
    46,
    height: 1,
    tracking: -0.02,
    figures: true,
  );
  static final composerTicker = _grotesk(24, height: 1, tracking: 0.02);
  static final sentAmount = _grotesk(
    44,
    height: 1,
    tracking: -0.02,
    figures: true,
  );
  static final sentTicker = _grotesk(27, height: 1, tracking: 0.02);
  static final ruleAmount = _grotesk(40, height: 1, figures: true);
  static final askAmount = _grotesk(
    34,
    height: 1,
    tracking: -0.02,
    figures: true,
  );
  static final askTicker = _grotesk(21, height: 1, tracking: 0.02);
  static final rowAmount = _grotesk(17, height: 1.3, figures: true);
  static final rowTicker = _grotesk(14, height: 1.3, tracking: 0.02);
  static final welcomeTitle = _grotesk(
    40,
    weight: FontWeight.w600,
    height: 1.05,
    tracking: -0.02,
  );
  static final wordsTitle = _grotesk(
    30,
    weight: FontWeight.w600,
    height: 1.1,
    tracking: -0.01,
  );
  static final pageTitle = _grotesk(
    26,
    weight: FontWeight.w600,
    height: 1.1,
    tracking: -0.01,
  );
  static final word = _grotesk(28, weight: FontWeight.w600, height: 1.2);
  static final wordLarge = _grotesk(40, weight: FontWeight.w600, height: 1.2);
  static final lockTitle = _grotesk(22, weight: FontWeight.w600, height: 1.2);
  static final dialogTitle = _grotesk(
    20,
    weight: FontWeight.w600,
    height: 1.25,
  );
  static final cameraTitle = _grotesk(18, weight: FontWeight.w600, height: 1.3);
  static final section = _grotesk(16, weight: FontWeight.w600, height: 1.3);
  static final vaultName = _grotesk(15, weight: FontWeight.w600, height: 1.3);
  static final day = _grotesk(14, weight: FontWeight.w600, height: 1.3);
  static final step = _grotesk(14, weight: FontWeight.w600, height: 1);
  static final body = _sans(14);
  static final bodyMedium = _sans(14, weight: FontWeight.w500);
  static final bodyStrong = _sans(14, weight: FontWeight.w600);
  static final lede = _sans(15);
  static final quote = _sans(16, weight: FontWeight.w500);
  static final button = _sans(14, weight: FontWeight.w600);
  static final buttonLarge = _sans(15, weight: FontWeight.w600);
  static final keycap = _sans(14, weight: FontWeight.w500);
  static const mono = TextStyle(
    fontFamily: 'JetBrains Mono',
    fontWeight: FontWeight.w400,
    fontSize: 14,
    height: 1.65,
    letterSpacing: -0.14,
    wordSpacing: 4.9,
  );
  static const monoStrong = TextStyle(
    fontFamily: 'JetBrains Mono',
    fontWeight: FontWeight.w500,
    fontSize: 14,
    height: 1.65,
    letterSpacing: -0.14,
    wordSpacing: 4.9,
  );
  static const monoShort = TextStyle(
    fontFamily: 'JetBrains Mono',
    fontWeight: FontWeight.w400,
    fontSize: 14,
    height: 1.45,
    letterSpacing: -0.14,
  );
  static const password = TextStyle(
    fontFamily: 'JetBrains Mono',
    fontWeight: FontWeight.w500,
    fontSize: 18,
    height: 1.2,
    letterSpacing: 5.4,
  );
}
