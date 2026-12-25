import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../core/errors/zafe_error_copy.dart';
import 'notices.dart';

const _channelId = 'vault_activity';
const _channelName = 'Vault activity';

final localNotifications = FlutterLocalNotificationsPlugin();

String notificationPayload(String vaultId, String item) => '$vaultId:$item';

(String, String)? parsePayload(String payload) {
  final i = payload.indexOf(':');
  return i < 0 ? null : (payload.substring(0, i), payload.substring(i + 1));
}

int noticeId(String vaultId, String item) {
  var hash = 0x811c9dc5;
  for (final unit in notificationPayload(vaultId, item).codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

NoticeText shownText(Notice notice, {required bool onLockedScreen}) =>
    onLockedScreen ? notice.locked : notice.full;

abstract class NoticeBoard {
  Future<void> show(String vaultId, Notice notice, {bool isSilent = false});

  Future<Set<int>> showing();

  Future<void> remove(int id);
}

class SystemNoticeBoard implements NoticeBoard {
  const SystemNoticeBoard({this.isLocked = _never, bool? isWindows})
    : _saysWindows = isWindows;

  final bool Function() isLocked;
  final bool? _saysWindows;

  static final _upOnWindows = <int>{};

  bool get _isWindows => _saysWindows ?? Platform.isWindows;

  static bool _never() => false;

  static bool get _isPhone => Platform.isAndroid || Platform.isIOS;

  @override
  Future<void> show(
    String vaultId,
    Notice notice, {
    bool isSilent = false,
  }) async {
    if (_isWindows) {
      if (isSilent) return;
      _upOnWindows.add(noticeId(vaultId, notice.item));
    }
    final text = shownText(notice, onLockedScreen: _isPhone || isLocked());
    await localNotifications.show(
      id: noticeId(vaultId, notice.item),
      title: text.title,
      body: text.body.isEmpty ? null : text.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription:
              'What needs you, what is about to go out, and money received',
          importance: Importance.high,
          priority: Priority.high,
          icon: 'ic_notification',
          color: const Color(0xFF00736C),
          visibility: NotificationVisibility.public,
          onlyAlertOnce: isSilent,
          silent: isSilent,
        ),
        iOS: DarwinNotificationDetails(
          presentSound: !isSilent,
          interruptionLevel: isSilent ? InterruptionLevel.passive : null,
        ),
        macOS: DarwinNotificationDetails(
          presentSound: !isSilent,
          interruptionLevel: isSilent ? InterruptionLevel.passive : null,
        ),
        linux: LinuxNotificationDetails(
          suppressSound: isSilent,
          urgency: isSilent
              ? LinuxNotificationUrgency.low
              : LinuxNotificationUrgency.normal,
        ),
      ),
      payload: notificationPayload(vaultId, notice.item),
    );
  }

  @override
  Future<Set<int>> showing() async {
    if (_isWindows) return {..._upOnWindows};
    try {
      if (Platform.isLinux) {
        return {
          ...?(await localNotifications
                  .resolvePlatformSpecificImplementation<
                    LinuxFlutterLocalNotificationsPlugin
                  >()
                  ?.getSystemIdMap())
              ?.keys,
        };
      }
      return {
        for (final n in await localNotifications.getActiveNotifications())
          ?n.id,
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<void> remove(int id) async {
    if (!_isWindows) return localNotifications.cancel(id: id);
    _upOnWindows.remove(id);
    if (_upOnWindows.isEmpty) await localNotifications.cancelAll();
  }
}

NoticeBoard noticeBoard = const SystemNoticeBoard();

Future<void> removeNotices(String vaultId, Iterable<String> items) async {
  final ids = {for (final item in items) noticeId(vaultId, item)};
  if (ids.isEmpty) return;
  for (final id in ids.intersection(await noticeBoard.showing())) {
    await noticeBoard.remove(id);
  }
}

Future<Told> carryOut(String vaultId, NoticePlan plan, Told? before) async {
  final failed = <String>{};
  for (final notice in plan.post) {
    try {
      await noticeBoard.show(vaultId, notice);
    } catch (e) {
      debugPrint('notification not shown: ${describeError(e)}');
      failed.add(notice.item);
    }
  }
  if (plan.replace.isNotEmpty) {
    final showing = await noticeBoard.showing();
    for (final notice in plan.replace) {
      if (!showing.contains(noticeId(vaultId, notice.item))) continue;
      try {
        await noticeBoard.show(vaultId, notice, isSilent: true);
      } catch (e) {
        debugPrint('notification not replaced: ${describeError(e)}');
      }
    }
  }
  try {
    await removeNotices(vaultId, plan.remove);
  } catch (e) {
    debugPrint('notification not removed: ${describeError(e)}');
  }
  return failed.isEmpty
      ? plan.told
      : plan.told.without(failed, before ?? const Told());
}
