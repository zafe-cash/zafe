import 'dart:io';

import 'package:flutter/material.dart';

import '../config/network_config.dart';
import '../security/desktop_secrets.dart' show isDesktopPlatform;
import '../storage/zafe_paths.dart';
import '../theme/app_theme.dart';
import '../theme/app_theme_host.dart';
import '../theme/material_theme.dart';

RandomAccessFile? _held;

Future<bool> holdInstanceLock() async {
  if (!isDesktopPlatform) return true;
  if (_held != null) return true;
  final dir = (await ZafePaths.get()).dbDir;
  await Directory(dir).create(recursive: true);
  final file = await File(
    '$dir${Platform.pathSeparator}instance.lock',
  ).open(mode: FileMode.append);
  try {
    await file.lock(FileLock.exclusive);
  } on FileSystemException {
    await file.close();
    return false;
  }
  _held = file;
  return true;
}

void runAlreadyOpen() => runApp(
  AppThemeHost(
    themeMode: ThemeMode.system,
    child: MaterialApp(
      title: kDesktopAppName,
      debugShowCheckedModeBanner: false,
      theme: buildMaterialLightTheme(),
      darkTheme: buildMaterialDarkTheme(),
      home: const _AlreadyOpen(),
    ),
  ),
);

class _AlreadyOpen extends StatelessWidget {
  const _AlreadyOpen();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$kDesktopAppName is already open',
                textAlign: TextAlign.center,
                style: AppTypography.title.copyWith(color: colors.text.accent),
              ),
              const SizedBox(height: AppSpacing.s),
              Text(
                'Use the window that is already open.',
                textAlign: TextAlign.center,
                style: AppTypography.bodyMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextButton(
                onPressed: () => exit(0),
                child: Text(
                  'Close',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
