import 'dart:convert';
import 'dart:math';

import '../../core/storage/zafe_secure_store.dart';
import '../../rust/api/link.dart' as rust_link;

enum LinkState { pending, linked }

class LinkRecord {
  const LinkRecord({
    required this.reader,
    required this.device,
    required this.at,
    required this.state,
    this.noticeAt,
    this.noticeShown = false,
  });

  final String reader;
  final rust_link.LinkDevice device;
  final DateTime at;
  final LinkState state;

  final DateTime? noticeAt;
  final bool noticeShown;

  bool get linked => state == LinkState.linked;

  LinkRecord copyWith({
    LinkState? state,
    DateTime? at,
    DateTime? noticeAt,
    bool? noticeShown,
  }) => LinkRecord(
    reader: reader,
    device: device,
    at: at ?? this.at,
    state: state ?? this.state,
    noticeAt: noticeAt ?? this.noticeAt,
    noticeShown: noticeShown ?? this.noticeShown,
  );

  Map<String, Object?> toJson() => {
    'reader': reader,
    'device': device.name,
    'at': at.millisecondsSinceEpoch,
    'state': state.name,
    'noticeAt': noticeAt?.millisecondsSinceEpoch,
    'noticeShown': noticeShown,
  };

  static LinkRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final reader = raw['reader'];
    final at = raw['at'];
    if (reader is! String || at is! int) return null;
    final notice = raw['noticeAt'];
    return LinkRecord(
      reader: reader,
      device: rust_link.LinkDevice.values.firstWhere(
        (d) => d.name == raw['device'],
        orElse: () => rust_link.LinkDevice.other,
      ),
      at: DateTime.fromMillisecondsSinceEpoch(at),
      state: raw['state'] == LinkState.linked.name
          ? LinkState.linked
          : LinkState.pending,
      noticeAt: notice is int
          ? DateTime.fromMillisecondsSinceEpoch(notice)
          : null,
      noticeShown: raw['noticeShown'] == true,
    );
  }
}

abstract final class LinkRecords {
  static Future<List<LinkRecord>> read(String vaultId) async {
    final raw = await ZafeSecureStore.instance.readLinks(vaultId);
    if (raw == null || raw.isEmpty) return const [];
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    return [for (final r in decoded) ?LinkRecord.fromJson(r)];
  }

  static Future<void> write(String vaultId, List<LinkRecord> records) =>
      ZafeSecureStore.instance.writeLinks(
        vaultId,
        jsonEncode([for (final r in records) r.toJson()]),
      );

  static Future<void> put(String vaultId, LinkRecord record) async {
    final rest = (await read(
      vaultId,
    )).where((r) => r.reader != record.reader).toList();
    await write(vaultId, [...rest, record]);
  }

  static Future<void> drop(String vaultId, String reader) async {
    final all = await read(vaultId);
    await write(vaultId, [
      for (final r in all)
        if (r.reader != reader) r,
    ]);
  }
}

final _random = Random.secure();

DateTime linkNoticeTime(DateTime linkedAt) =>
    linkedAt.add(Duration(minutes: 60 + _random.nextInt(121)));

String computerName(rust_link.LinkDevice? device) => switch (device) {
  rust_link.LinkDevice.windows => 'Windows computer',
  rust_link.LinkDevice.mac => 'Mac',
  rust_link.LinkDevice.linux => 'Linux computer',
  rust_link.LinkDevice.other || null => 'Computer',
};

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String shortDay(DateTime at) => '${_months[at.month - 1]}\u00a0${at.day}';

DateTime relayDay(int day) =>
    DateTime.fromMillisecondsSinceEpoch(day * 86400000, isUtc: true);

int relayToday(DateTime now) => now.toUtc().millisecondsSinceEpoch ~/ 86400000;

String seenLabel(int lastSeenDay, DateTime now) =>
    lastSeenDay >= relayToday(now)
    ? 'seen today'
    : 'seen ${shortDay(relayDay(lastSeenDay))}';

String clockTime(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

String linkedWhen(DateTime at, DateTime now) {
  final sameDay =
      at.year == now.year && at.month == now.month && at.day == now.day;
  return sameDay
      ? 'today ${clockTime(at)}'
      : '${shortDay(at)} ${clockTime(at)}';
}

const kLinkCodeElsewhere = 'Open Signers › Link a computer to scan this.';

const kLinkScanRejected =
    'That isn\'t a link code. Scan the one Zafe shows on your computer.';

const kDraftPrefix = 'draft:';

const kLinkedComputersPayload = 'linked-computers';
