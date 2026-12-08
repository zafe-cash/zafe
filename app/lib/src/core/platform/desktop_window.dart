import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../../notifications/vault_watch.dart' show checkVaultAndNotify;
import '../../providers/vault_provider.dart' show kActiveVaultKey;
import '../config/network_config.dart';
import '../security/desktop_secrets.dart' show isDesktopOs, rootNavigatorKey;
import '../storage/computer_signing.dart';
import '../widgets/app_confirm.dart';

const kKeepRunningKey = 'zafe_keep_running';

bool get hasDesktopTray => !kIsWeb && (Platform.isWindows || Platform.isLinux);
const kDesktopCheckEvery = Duration(minutes: 2);

enum CloseChoice { hide, quit, ask }

CloseChoice closeChoiceFor({
  required bool isMacOS,
  required bool? keepRunning,
}) {
  if (isMacOS) return CloseChoice.hide;
  return switch (keepRunning) {
    true => CloseChoice.hide,
    false => CloseChoice.quit,
    null => CloseChoice.ask,
  };
}

class DesktopWindow with WindowListener, TrayListener {
  DesktopWindow._();

  static final instance = DesktopWindow._();

  bool _started = false;
  bool _visible = true;
  bool _quitting = false;
  Timer? _checks;

  static bool get _hasTray => hasDesktopTray;

  Future<void> start() async {
    if (!isDesktopOs || _started) return;
    _started = true;
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(940, 560));
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    computerWindowFocused(await windowManager.isFocused());
    if (_hasTray) await _startTray();
    _checks = Timer.periodic(kDesktopCheckEvery, (_) => unawaited(_check()));
  }

  Future<void> _startTray() async {
    try {
      await trayManager.setIcon(
        Platform.isWindows
            ? 'assets/tray/tray_icon.ico'
            : 'assets/tray/tray_icon.png',
      );
      if (Platform.isWindows) await trayManager.setToolTip(kDesktopAppName);
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'open', label: 'Open $kDesktopAppName'),
            MenuItem.separator(),
            MenuItem(key: 'quit', label: 'Quit $kDesktopAppName'),
          ],
        ),
      );
      trayManager.addListener(this);
    } catch (e) {
      debugPrint('tray: unavailable: $e');
    }
  }

  Future<void> _check() async {
    final prefs = await SharedPreferences.getInstance();
    await checkVaultAndNotify(
      skipVaultId: _visible ? prefs.getString(kActiveVaultKey) : null,
    );
  }

  Future<void> show() async {
    _visible = true;
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _hide() async {
    _visible = false;
    computerWindowFocused(false);
    await windowManager.hide();
  }

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    _checks?.cancel();
    if (_hasTray) {
      try {
        await trayManager.destroy();
      } catch (_) {}
    }
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  void onWindowClose() => unawaited(_onClose());

  Future<void> _onClose() async {
    final prefs = await SharedPreferences.getInstance();
    var choice = closeChoiceFor(
      isMacOS: Platform.isMacOS,
      keepRunning: prefs.getBool(kKeepRunningKey),
    );
    if (choice == CloseChoice.ask) {
      final context = rootNavigatorKey.currentContext;
      if (context == null || !context.mounted) {
        await quit();
        return;
      }
      final keep = await showAppConfirm(
        context,
        title: 'Keep $kDesktopAppName running?',
        body:
            'It keeps checking for payments that need you and notifies you. '
            'Open it again from the tray or the app menu.',
        confirmLabel: 'Keep running',
        cancelLabel: 'Quit',
        destructive: false,
      );
      await prefs.setBool(kKeepRunningKey, keep);
      choice = keep ? CloseChoice.hide : CloseChoice.quit;
    }
    if (choice == CloseChoice.hide) {
      await _hide();
    } else {
      await quit();
    }
  }

  @override
  void onWindowFocus() {
    _visible = true;
    computerWindowFocused(true);
  }

  @override
  void onWindowBlur() => computerWindowFocused(false);

  @override
  void onWindowMinimize() => computerWindowFocused(false);

  @override
  void onTrayIconMouseDown() => unawaited(show());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'open':
        unawaited(show());
      case 'quit':
        unawaited(quit());
    }
  }
}
