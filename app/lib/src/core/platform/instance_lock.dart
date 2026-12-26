import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../config/network_config.dart';
import '../security/desktop_secrets.dart'
    show isDesktopOs, isDesktopPlatform, thisDevice;
import '../storage/zafe_paths.dart';
import '../theme/app_theme.dart';
import '../theme/app_theme_host.dart';
import '../theme/material_theme.dart';

RandomAccessFile? _held;

Future<bool> holdInstanceLock() async {
  if (!isDesktopOs) return true;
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

void runAlreadyOpen() => _runNotice(
  '$kDesktopAppName is already open',
  'Use the window that is already open.',
);

const kKeysUnreadable = 'Can\'t open your saved keys';

String get keysUnreadableLine =>
    'Your keys may still be here. Close Zafe and open it again. If this page '
    'stays, restart $thisDevice.\n\n'
    '${isDesktopPlatform ? 'If restarting doesn\'t help, restore your backup on another device.' : 'Without a backup of every vault, don\'t reinstall Zafe: that deletes the keys stored here.\n\nIf restarting doesn\'t help and you have the backups, reinstall Zafe and restore them.'}';

void runKeysUnreadable() => _runNotice(kKeysUnreadable, keysUnreadableLine);

void _runNotice(String title, String line) => runApp(
  AppThemeHost(
    themeMode: ThemeMode.system,
    child: MaterialApp(
      title: kDesktopAppName,
      debugShowCheckedModeBanner: false,
      theme: buildMaterialLightTheme(),
      darkTheme: buildMaterialDarkTheme(),
      home: StartNotice(title: title, line: line),
    ),
  ),
);

class StartNotice extends StatelessWidget {
  const StartNotice({super.key, required this.title, required this.line});
  final String title;
  final String line;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: Center(
        child: SingleChildScrollView(
          padding:
              MediaQuery.paddingOf(context) +
              const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: AppTypography.title.copyWith(color: colors.text.accent),
              ),
              const SizedBox(height: AppSpacing.s),
              Text(
                line,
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
