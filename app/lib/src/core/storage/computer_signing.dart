import 'dart:io';

import '../../rust/api/signing.dart';
import '../config/network_config.dart';
import 'zafe_paths.dart';

bool get _isComputer =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

bool _ready = false;

Future<void> initComputerSigning() async {
  if (!_isComputer) return;
  initSigning(rootDir: (await ZafePaths.get()).rootDir, appId: kDesktopAppId);
  _ready = true;
  _publishFront();
}

bool _focused = false;
bool _locked = false;

void _publishFront() {
  if (_ready) setWindowShown(shown: _focused && !_locked);
}

void computerWindowFocused(bool focused) {
  _focused = focused;
  _publishFront();
}

void computerLocked(bool locked) {
  _locked = locked;
  _publishFront();
}
