import 'package:flutter/painting.dart';

class AppDesktopColors {
  const AppDesktopColors({
    required this.window,
    required this.surface,
    required this.surfaceSunk,
    required this.line,
    required this.ink,
    required this.inkSecondary,
    required this.muted,
    required this.brandText,
    required this.goldText,
    required this.goldGlow,
    required this.okText,
    required this.destructiveText,
    required this.scrim,
    required this.glass,
    required this.cardShadowNear,
    required this.cardShadowFar,
    required this.raisedShadowNear,
    required this.raisedShadowFar,
    required this.flyingDot,
    required this.paper,
    required this.paperInk,
    required this.primary,
    required this.destructive,
    required this.hero,
    required this.logo,
    required this.camera,
  });

  final Color window;
  final Color surface;
  final Color surfaceSunk;
  final Color line;
  final Color ink;
  final Color inkSecondary;
  final Color muted;
  final Color brandText;
  final Color goldText;
  final Color goldGlow;
  final Color okText;
  final Color destructiveText;
  final Color scrim;
  final Color glass;
  final Color cardShadowNear;
  final Color cardShadowFar;
  final Color raisedShadowNear;
  final Color raisedShadowFar;
  final Color flyingDot;
  final Color paper;
  final Color paperInk;
  final AppDesktopBrandFill primary;
  final AppDesktopDestructiveFill destructive;
  final AppDesktopHeroColors hero;
  final AppDesktopLogoColors logo;
  final AppDesktopCameraColors camera;

  static const dark = AppDesktopColors(
    window: Color(0xFF0B100F),
    surface: Color(0xFF141A19),
    surfaceSunk: Color(0xFF1B2221),
    line: Color(0xFF252D2C),
    ink: Color(0xFFF1F5F5),
    inkSecondary: Color(0xFFC4CCCB),
    muted: Color(0xFF8C9897),
    brandText: Color(0xFF2FC3B6),
    goldText: Color(0xFFE8B84A),
    goldGlow: Color(0xFFF4B728),
    okText: Color(0xFF5FD39A),
    destructiveText: Color(0xFFE273AC),
    scrim: Color(0x47090E0E),
    glass: Color(0xB8141A19),
    cardShadowNear: Color(0x66000000),
    cardShadowFar: Color(0x40000000),
    raisedShadowNear: Color(0x66000000),
    raisedShadowFar: Color(0x80000000),
    flyingDot: Color(0xFFF1F5F5),
    paper: Color(0xFFFFFFFF),
    paperInk: Color(0xFF0C1211),
    primary: AppDesktopBrandFill.dark,
    destructive: AppDesktopDestructiveFill.dark,
    hero: AppDesktopHeroColors.dark,
    logo: AppDesktopLogoColors.dark,
    camera: AppDesktopCameraColors.dark,
  );

  static const light = AppDesktopColors(
    window: Color(0xFFF1F5F5),
    surface: Color(0xFFFFFFFF),
    surfaceSunk: Color(0xFFE9EFEE),
    line: Color(0xFFDCE3E2),
    ink: Color(0xFF131818),
    inkSecondary: Color(0xFF3C4645),
    muted: Color(0xFF6F7A79),
    brandText: Color(0xFF00736C),
    goldText: Color(0xFF9A6A00),
    goldGlow: Color(0xFFF4B728),
    okText: Color(0xFF1F7A4A),
    destructiveText: Color(0xFFA82571),
    scrim: Color(0x47090E0E),
    glass: Color(0xB8FFFFFF),
    cardShadowNear: Color(0x0F090E0E),
    cardShadowFar: Color(0x0F090E0E),
    raisedShadowNear: Color(0x14090E0E),
    raisedShadowFar: Color(0x29090E0E),
    flyingDot: Color(0xFF131818),
    paper: Color(0xFFFFFFFF),
    paperInk: Color(0xFF0C1211),
    primary: AppDesktopBrandFill.light,
    destructive: AppDesktopDestructiveFill.light,
    hero: AppDesktopHeroColors.light,
    logo: AppDesktopLogoColors.light,
    camera: AppDesktopCameraColors.light,
  );
}

class AppDesktopBrandFill {
  const AppDesktopBrandFill({
    required this.bg,
    required this.bgPressed,
    required this.label,
    required this.labelSoft,
    required this.halo,
  });

  final Color bg;
  final Color bgPressed;
  final Color label;
  final Color labelSoft;
  final Color halo;

  static const dark = AppDesktopBrandFill(
    bg: Color(0xFF2FC3B6),
    bgPressed: Color(0xFF47B9B0),
    label: Color(0xFF04201E),
    labelSoft: Color(0xFF04201E),
    halo: Color(0x662FC3B6),
  );

  static const light = AppDesktopBrandFill(
    bg: Color(0xFF00736C),
    bgPressed: Color(0xFF00605A),
    label: Color(0xFFFFFFFF),
    labelSoft: Color(0xFFFFFFFF),
    halo: Color(0x6600736C),
  );
}

class AppDesktopDestructiveFill {
  const AppDesktopDestructiveFill({
    required this.bg,
    required this.bgPressed,
    required this.label,
  });

  final Color bg;
  final Color bgPressed;
  final Color label;

  static const dark = AppDesktopDestructiveFill(
    bg: Color(0xFFE273AC),
    bgPressed: Color(0xFFEE88BA),
    label: Color(0xFF2A0A1C),
  );

  static const light = AppDesktopDestructiveFill(
    bg: Color(0xFFA82571),
    bgPressed: Color(0xFF892D60),
    label: Color(0xFFFFFFFF),
  );
}

class AppDesktopHeroColors {
  const AppDesktopHeroColors({
    required this.start,
    required this.middle,
    required this.end,
    required this.text,
    required this.labelText,
    required this.fiatText,
    required this.signersText,
    required this.ticker,
    required this.dot,
    required this.chip,
    required this.chipLine,
  });

  final Color start;
  final Color middle;
  final Color end;
  final Color text;
  final Color labelText;
  final Color fiatText;
  final Color signersText;
  final Color ticker;
  final Color dot;
  final Color chip;
  final Color chipLine;

  static const dark = AppDesktopHeroColors(
    start: Color(0xFF004A46),
    middle: Color(0xFF00605A),
    end: Color(0xFF0B6F67),
    text: Color(0xFFEAFBF9),
    labelText: Color(0xFF9EF4EC),
    fiatText: Color(0xFF9EDDD6),
    signersText: Color(0xFFBDEFEA),
    ticker: Color(0xFFF4C96B),
    dot: Color(0xFF9EF4EC),
    chip: Color(0x24FFFFFF),
    chipLine: Color(0x40FFFFFF),
  );

  static const light = AppDesktopHeroColors(
    start: Color(0xFF004A46),
    middle: Color(0xFF00605A),
    end: Color(0xFF0B6F67),
    text: Color(0xFFEAFBF9),
    labelText: Color(0xFF9EF4EC),
    fiatText: Color(0xFF9EDDD6),
    signersText: Color(0xFFBDEFEA),
    ticker: Color(0xFFF4C96B),
    dot: Color(0xFF9EF4EC),
    chip: Color(0x24FFFFFF),
    chipLine: Color(0x40FFFFFF),
  );
}

class AppDesktopLogoColors {
  const AppDesktopLogoColors({
    required this.tile,
    required this.top,
    required this.bottom,
    required this.glint,
    required this.throat,
    required this.shade,
    required this.glow,
  });

  final Color tile;
  final Color top;
  final Color bottom;
  final Color glint;
  final Color throat;
  final Color shade;
  final Color glow;

  static const dark = AppDesktopLogoColors(
    tile: Color(0xFF004A46),
    top: Color(0xFFD9F5F2),
    bottom: Color(0xFF51DDD2),
    glint: Color(0xFF9EF4EC),
    throat: Color(0xFF021A18),
    shade: Color(0x2E062B28),
    glow: Color(0x52004A46),
  );

  static const light = AppDesktopLogoColors(
    tile: Color(0xFF004A46),
    top: Color(0xFFD9F5F2),
    bottom: Color(0xFF51DDD2),
    glint: Color(0xFF9EF4EC),
    throat: Color(0xFF021A18),
    shade: Color(0x2E062B28),
    glow: Color(0x52004A46),
  );
}

class AppDesktopCameraColors {
  const AppDesktopCameraColors({
    required this.card,
    required this.viewTop,
    required this.viewBottom,
    required this.text,
    required this.textMuted,
    required this.button,
    required this.buttonLine,
    required this.frame,
    required this.problem,
  });

  final Color card;
  final Color viewTop;
  final Color viewBottom;
  final Color text;
  final Color textMuted;
  final Color button;
  final Color buttonLine;
  final Color frame;
  final Color problem;

  static const dark = AppDesktopCameraColors(
    card: Color(0xFF0C1211),
    viewTop: Color(0xFF3A4A46),
    viewBottom: Color(0xFF141B1A),
    text: Color(0xFFE6EFEE),
    textMuted: Color(0xFF9DA9A7),
    button: Color(0xFF1B2321),
    buttonLine: Color(0xFF2A3533),
    frame: Color(0xFF51DDD2),
    problem: Color(0xFFE273AC),
  );

  static const light = AppDesktopCameraColors(
    card: Color(0xFF0C1211),
    viewTop: Color(0xFF3A4A46),
    viewBottom: Color(0xFF141B1A),
    text: Color(0xFFE6EFEE),
    textMuted: Color(0xFF9DA9A7),
    button: Color(0xFF1B2321),
    buttonLine: Color(0xFF2A3533),
    frame: Color(0xFF51DDD2),
    problem: Color(0xFFE273AC),
  );
}
