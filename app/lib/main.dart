import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/app.dart';
import 'src/core/diagnostics/crash_log.dart';
import 'src/core/errors/zafe_error_copy.dart' show describeError;
import 'src/core/network/tor_setting.dart';
import 'src/core/platform/desktop_window.dart';
import 'src/core/platform/instance_lock.dart';
import 'src/core/platform/linux_file_dialogs.dart';
import 'src/core/platform/orientation_policy.dart';
import 'src/core/platform/share_cache.dart';
import 'src/core/security/desktop_secrets.dart';
import 'src/core/storage/zafe_paths.dart';
import 'src/core/storage/zafe_secure_store.dart' show KeysUnreadable;
import 'src/desktop/desk_link.dart' show dropPendingLink;
import 'src/notifications/vault_watch.dart';
import 'src/providers/vault_provider.dart';
import 'src/services/invite_links.dart';
import 'src/rust/api/app.dart';
import 'src/rust/api/tor.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!await holdInstanceLock()) {
    runAlreadyOpen();
    return;
  }
  OrientationPolicy.install();
  useLinuxFileDialogs();
  CrashLog.instance = CrashLog.forDir(
    (await ZafePaths.get()).diagnosticsDir,
    isBackground: false,
  )..install();
  initInviteLinks();
  LicenseRegistry.addLicense(() async* {
    for (final (packages, asset) in const [
      (['Space Grotesk'], 'assets/fonts/licenses/SpaceGrotesk-OFL.txt'),
      (['DM Sans'], 'assets/fonts/licenses/DMSans-OFL.txt'),
      (['JetBrains Mono'], 'assets/fonts/licenses/JetBrainsMono-OFL.txt'),
      (['Phosphor Icons'], 'assets/icons/licenses/Phosphor-MIT.txt'),
      (['ruido'], 'assets/sounds/licenses/ruido-MIT.txt'),
      (['Vizor (chainapsis/vizor-wallet)'], 'NOTICE'),
    ]) {
      yield LicenseEntryWithLineBreaks(
        packages,
        await rootBundle.loadString(asset),
      );
    }
  });
  await RustLib.init();
  await openSealedStore();
  final paths = await ZafePaths.get();
  initStorage(logDir: paths.logDir, vaultsDir: paths.vaultsDir);
  if ((await SharedPreferences.getInstance()).getBool(kUseTorKey) ?? false) {
    torRequest();
  }
  if (isDesktopOs) unawaited(dropPendingLink());
  await initVaultNotifications();
  unawaited(getTemporaryDirectory().then(clearShareCache));
  final VaultBootstrap bootstrap;
  try {
    bootstrap = await VaultBootstrap.load();
  } on KeysUnreadable catch (e, st) {
    await CrashLog.instance?.record('saved-keys', describeError(e.cause), st);
    runKeysUnreadable();
    return;
  }
  await DesktopWindow.instance.start();
  runApp(
    ProviderScope(
      overrides: [vaultBootstrapProvider.overrideWithValue(bootstrap)],
      child: const ZafeApp(),
    ),
  );
}
