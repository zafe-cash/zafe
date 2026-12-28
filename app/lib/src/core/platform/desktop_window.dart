import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../../notifications/notice_board.dart';
import '../../notifications/seen.dart' show isLookingProvider;
import '../../notifications/vault_watch.dart'
    show checkVaultAndNotify, notificationTaps;
import '../../providers/device_lock_provider.dart' show appLockedProvider;
import '../../providers/vault_provider.dart'
    show kActiveVaultKey, vaultProvider;
import '../config/network_config.dart';
import '../../desktop/desktop_lock.dart' show kNeedsYouNow;
import '../storage/vault_summaries.dart';
import '../security/desktop_secrets.dart' show isDesktopOs, rootNavigatorKey;
import '../widgets/app_confirm.dart';

const kDockDot = '\u2022';
const kKeepRunningKey = 'zafe_keep_running';

bool get hasDesktopTray => !kIsWeb && (Platform.isWindows || Platform.isLinux);
const kDesktopCheckEvery = Duration(minutes: 2);

String quitBody({required bool canSign}) => canSign
    ? 'If you quit, this computer won\'t tell you about payments, and won\'t '
          'help send or cancel them until you open it. Running, it stays in '
          'the tray.'
    : 'If you quit, this computer won\'t tell you about payments until you '
          'open it. Your phone still can. Running, it stays in the tray.';

enum CloseChoice { hide, quit, ask }

CloseChoice closeChoiceFor({
  required bool isMacOS,
  required bool? keepRunning,
  required bool isLocked,
}) {
  if (isMacOS) return CloseChoice.hide;
  return switch (keepRunning) {
    true => CloseChoice.hide,
    false => CloseChoice.quit,
    null => isLocked ? CloseChoice.quit : CloseChoice.ask,
  };
}

class DesktopWindow with WindowListener, TrayListener {
  DesktopWindow._();

  static final instance = DesktopWindow._();

  bool _started = false;
  bool _quitting = false;
  Timer? _checks;
  bool? _dot;

  static bool get _hasTray => hasDesktopTray;

  Future<void> start() async {
    if (!isDesktopOs || _started) return;
    _started = true;
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(940, 560));
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    notificationTaps.addListener(_onNotificationTap);
    if (_hasTray) await _startTray();
    VaultSummaries.changes.addListener(_onSummaries);
    unawaited(_showDot());
    _checks = Timer.periodic(kDesktopCheckEvery, (_) => unawaited(check()));
  }

  Future<void> _startTray() async {
    try {
      await _setTrayIcon(false);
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

  Future<void> _setTrayIcon(bool withDot) async {
    final name = withDot ? 'tray_icon_dot' : 'tray_icon';
    await trayManager.setIcon(
      'assets/tray/$name.${Platform.isWindows ? 'ico' : 'png'}',
    );
    if (Platform.isWindows) {
      await trayManager.setToolTip(
        withDot ? '$kDesktopAppName: $kNeedsYouNow' : kDesktopAppName,
      );
    }
  }

  void _onSummaries() => unawaited(_showDot());

  Future<void> _showDot() async {
    try {
      final needsYou = await VaultSummaries.anyWaitingHere();
      if (_quitting || needsYou == _dot) return;
      _dot = needsYou;
      if (_hasTray) await _setTrayIcon(needsYou);
      if (Platform.isMacOS) {
        await windowManager.setBadgeLabel(needsYou ? kDockDot : '');
      }
    } catch (e) {
      debugPrint('dot: not shown: $e');
    }
  }

  ProviderContainer? get _app {
    final context = rootNavigatorKey.currentContext;
    return context == null
        ? null
        : ProviderScope.containerOf(context, listen: false);
  }

  bool _isLocked() => _app?.read(appLockedProvider) ?? true;

  Future<bool> _isLooking() async {
    if (!(_app?.read(isLookingProvider)() ?? false)) return false;
    try {
      return await windowManager.isFocused();
    } catch (e) {
      debugPrint('window: focus unknown: $e');
      return false;
    }
  }

  Future<void> check() async {
    noticeBoard = SystemNoticeBoard(isLocked: _isLocked);
    final prefs = await SharedPreferences.getInstance();
    await checkVaultAndNotify(
      skipVaultId: await _isLooking() ? prefs.getString(kActiveVaultKey) : null,
    );
    await _showDot();
  }

  void _onNotificationTap() {
    if (notificationTaps.value != null) unawaited(show());
  }

  Future<void> show() async {
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    _checks?.cancel();
    VaultSummaries.changes.removeListener(_onSummaries);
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
      isLocked: _isLocked(),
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
        body: quitBody(
          canSign:
              _app?.read(vaultProvider).vaults.any((v) => !v.linked) ?? true,
        ),
        confirmLabel: 'Keep running',
        cancelLabel: 'Quit',
        destructive: false,
      );
      await prefs.setBool(kKeepRunningKey, keep);
      choice = keep ? CloseChoice.hide : CloseChoice.quit;
    }
    if (choice == CloseChoice.hide) {
      await windowManager.hide();
    } else {
      await quit();
    }
  }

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
