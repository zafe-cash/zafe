import 'dart:io';

import '../../rust/api/signing.dart';
import '../config/network_config.dart';
import 'zafe_paths.dart';

bool get _isComputer => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

Future<void> initComputerSigning() async {
  if (!_isComputer) return;
  initSigning(rootDir: (await ZafePaths.get()).rootDir, appId: kDesktopAppId);
}

void computerWindowShown(bool shown) {
  if (_isComputer) setWindowShown(shown: shown);
}
