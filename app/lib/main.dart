import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/app.dart';
import 'src/core/diagnostics/crash_log.dart';
import 'src/core/network/tor_setting.dart';
import 'src/core/platform/desktop_window.dart';
import 'src/core/platform/instance_lock.dart';
import 'src/core/platform/orientation_policy.dart';
import 'src/core/platform/share_cache.dart';
import 'src/core/security/desktop_secrets.dart';
import 'src/core/storage/computer_signing.dart';
import 'src/core/storage/zafe_paths.dart';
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
  initLogCache(dir: (await ZafePaths.get()).logDir);
  await initComputerSigning();
  const seatWait = int.fromEnvironment(
    'ZAFE_SEAT_MOVE_WAIT_SECS',
    defaultValue: -1,
  );
  if (kDebugMode && seatWait >= 0) {
    debugSeatMoveWait(secs: BigInt.from(seatWait));
  }
  if ((await SharedPreferences.getInstance()).getBool(kUseTorKey) ?? false) {
    torRequest();
  }
  if (isDesktopOs) unawaited(dropPendingLink());
  await initVaultNotifications();
  unawaited(getTemporaryDirectory().then(clearShareCache));
  final bootstrap = await VaultBootstrap.load();
  await DesktopWindow.instance.start();
  runApp(
    ProviderScope(
      overrides: [vaultBootstrapProvider.overrideWithValue(bootstrap)],
      child: const ZafeApp(),
    ),
  );
}
