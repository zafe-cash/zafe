import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/security/desktop_secrets.dart';
import '../features/link/handled_drafts.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/storage/zafe_paths.dart';
import '../core/storage/zafe_secure_store.dart';
import '../features/link/link_records.dart';
import '../notifications/notices.dart' show computerFacts, draftFacts;
import '../notifications/seen.dart';
import '../rust/api/link.dart' as rust_link;
import 'proposals_provider.dart';
import 'vault_provider.dart';

final grantedThisRun = <String>{};

class ComputerRow {
  const ComputerRow({
    required this.reader,
    required this.name,
    required this.linkedDay,
    required this.lastSeenDay,
    required this.unknown,
    this.revoked = false,
    this.beingTold = false,
  });

  ComputerRow.recorded(LinkRecord record, {this.beingTold = false})
    : reader = record.reader,
      name = computerName(record.device),
      linkedDay = record.at,
      lastSeenDay = null,
      unknown = false,
      revoked = false;

  final String reader;
  final String name;
  final DateTime linkedDay;
  final int? lastSeenDay;
  final bool unknown;

  final bool revoked;

  final bool beingTold;

  String detail(DateTime now) {
    final seen = switch (lastSeenDay) {
      final day? => ' · ${seenLabel(day, now)}',
      null => '',
    };
    return revoked
        ? 'Unlinked · not linked from $thisDevice'
        : unknown
        ? 'Not linked from $thisDevice$seen'
        : beingTold
        ? 'Linked ${shortDay(linkedDay)} · not told yet that the vault changed'
        : 'Linked ${shortDay(linkedDay)}$seen';
  }
}

class LinkedComputersState {
  const LinkedComputersState({
    this.rows = const [],
    this.records = const [],
    this.loaded = false,
    this.error,
  });

  final List<ComputerRow> rows;
  final List<LinkRecord> records;
  final bool loaded;
  final Object? error;

  bool get hasUnknown => rows.any((r) => r.unknown && !r.revoked);

  List<ComputerRow> get unknown => [
    for (final r in rows)
      if (r.unknown && !r.revoked) r,
  ];

  List<String> get mine => [
    for (final r in records)
      if (r.linked) r.reader,
  ];

  List<ComputerRow> get shown => loaded
      ? rows
      : [
          for (final r in records)
            if (r.linked) ComputerRow.recorded(r),
        ];

  int get linkedCount => shown.where((r) => !r.revoked).length;

  bool get anyLinked => linkedCount > 0;
}

class LinkedComputersNotifier extends Notifier<LinkedComputersState> {
  bool _loading = false;
  static bool _swept = false;

  @override
  LinkedComputersState build() {
    ref.watch(vaultProvider.select((v) => v.vaultKey));
    final id = ref.read(vaultProvider).activeId;
    _listedAt = null;
    ref.listen(
      proposalsProvider.select((p) => p.refreshedAt),
      (_, _) => unawaited(refresh(force: false)),
    );
    if (ref.read(proposalsProvider).refreshedAt != null) {
      scheduleMicrotask(() => unawaited(refresh(force: false)));
    }
    if (id != null) {
      unawaited(_loadRecords(id));
      if (!_swept) {
        _swept = true;
        unawaited(sweepPendingLinks());
      }
    }
    return const LinkedComputersState();
  }

  Future<void> _loadRecords(String id) async {
    final records = await LinkRecords.read(id);
    if (ref.read(vaultProvider).activeId != id) return;
    state = LinkedComputersState(
      rows: state.rows,
      records: records,
      loaded: state.loaded,
      error: state.error,
    );
  }

  Future<void> sweepPendingLinks() async {
    final vaults = ref.read(vaultProvider).vaults.where((v) => v.ready);
    var done = true;
    for (final v in vaults) {
      try {
        await rust_link.revokePendingLinks(
          stateDir: await (await ZafePaths.get()).stateDir(v.id),
          seeds: v.identity!,
          material: v.material!,
          linked: [
            for (final r in await LinkRecords.read(v.id))
              if (r.linked) r.reader,
          ],
        );
        for (final r in await LinkRecords.read(v.id)) {
          if (!r.linked && !grantedThisRun.contains(r.reader)) {
            await LinkRecords.drop(v.id, r.reader);
          }
        }
      } catch (e) {
        done = false;
        debugPrint('pending links not revoked yet: ${describeError(e)}');
      }
    }
    if (!done) _swept = false;
  }

  void recordInView() {
    final id = ref.read(vaultProvider).activeId;
    if (id == null || !state.loaded) return;
    markSeen(
      ref,
      id,
      computerFacts(
        vaultName: '',
        unknown: [for (final r in state.unknown) r.reader],
      ),
    );
  }

  DateTime? _listedAt;

  static const _listEvery = Duration(minutes: 1);

  Future<void> refresh({bool force = true}) async {
    final vault = ref.read(vaultProvider);
    final id = vault.activeId;
    if (!vault.canSign || id == null || _loading) return;
    final last = _listedAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < _listEvery) {
      return;
    }
    bool isOver() => ref.read(vaultProvider).vaultKey != vault.vaultKey;
    _listedAt = DateTime.now();
    _loading = true;
    try {
      final records = await LinkRecords.read(id);
      final listed = await rust_link.linkedComputers(
        seeds: vault.identity!,
        material: vault.material!,
      );
      if (isOver()) return;
      final byReader = {for (final r in records) r.reader: r};
      final rows = <ComputerRow>[];
      for (final c in listed) {
        final record = byReader[c.readerHex];
        if (record != null && !record.linked) continue;
        if (c.revoked && record != null) continue;
        rows.add(
          ComputerRow(
            reader: c.readerHex,
            name: computerName(record?.device),
            linkedDay: record?.at ?? relayDay(c.grantedDay),
            lastSeenDay: c.lastSeenDay,
            unknown: record == null,
            revoked: c.revoked,
          ),
        );
      }
      final listedReaders = {for (final c in listed) c.readerHex};
      if (await ZafeSecureStore.instance.readMovedFrom(id) != null) {
        rows.addAll([
          for (final r in records)
            if (r.linked && !listedReaders.contains(r.reader))
              ComputerRow.recorded(r, beingTold: true),
        ]);
      }
      if (isOver()) return;
      unawaited(
        ref
            .read(vaultProvider.notifier)
            .retryReadersMoved(id, linked: records.isNotEmpty),
      );
      rows.sort((a, b) {
        if (a.unknown != b.unknown) return a.unknown ? -1 : 1;
        return a.linkedDay.compareTo(b.linkedDay);
      });
      state = LinkedComputersState(rows: rows, records: records, loaded: true);
      recordInView();
    } catch (e) {
      if (isOver()) return;
      state = LinkedComputersState(
        rows: state.rows,
        records: state.records,
        loaded: state.loaded,
        error: e,
      );
    } finally {
      _loading = false;
      if (isOver()) unawaited(refresh());
    }
  }

  Future<void> unlink(String reader) async {
    final vault = ref.read(vaultProvider);
    await ref
        .read(vaultProvider.notifier)
        .unlinkComputer(vault.activeId!, reader);
    await LinkRecords.drop(vault.activeId!, reader);
    state = LinkedComputersState(
      rows: [
        for (final r in state.rows)
          if (r.reader != reader) r,
      ],
      records: [
        for (final r in state.records)
          if (r.reader != reader) r,
      ],
      loaded: state.loaded,
    );
    unawaited(refresh());
  }

  Future<void> markNoticeShown(String reader) async {
    final id = ref.read(vaultProvider).activeId;
    if (id == null) return;
    final record = state.records.where((r) => r.reader == reader).firstOrNull;
    if (record == null) return;
    await LinkRecords.put(id, record.copyWith(noticeShown: true));
    await _loadRecords(id);
  }
}

final linkedComputersProvider =
    NotifierProvider<LinkedComputersNotifier, LinkedComputersState>(
      LinkedComputersNotifier.new,
    );

class LinkDraftsNotifier extends Notifier<List<rust_link.LinkDraft>> {
  bool _loading = false;

  @override
  List<rust_link.LinkDraft> build() {
    ref.watch(vaultProvider.select((v) => v.vaultKey));
    ref.listen(
      proposalsProvider.select((p) => p.refreshedAt),
      (_, _) => unawaited(refresh()),
    );
    if (ref.read(proposalsProvider).refreshedAt != null) {
      scheduleMicrotask(() => unawaited(refresh()));
    }
    return const [];
  }

  Future<void> refresh() async {
    final vault = ref.read(vaultProvider);
    final id = vault.activeId;
    if (!vault.canSign || id == null || _loading) return;
    final mine = [
      for (final r in await LinkRecords.read(id))
        if (r.linked) r.reader,
    ];
    if (mine.isEmpty) {
      if (state.isNotEmpty) state = const [];
      return;
    }
    bool isOver() => ref.read(vaultProvider).vaultKey != vault.vaultKey;
    _loading = true;
    try {
      final drafts = await rust_link.linkDrafts(
        seeds: vault.identity!,
        material: vault.material!,
        readers: mine,
        clean: true,
      );
      final (:open, :handled) = await HandledDrafts.split(id, drafts);
      if (!isOver()) {
        state = open;
        recordInView();
      }
      for (final d in handled) {
        await _acknowledge(vault.identity!, vault.material!, d.cursor);
      }
    } catch (e) {
      debugPrint('drafts: ${describeError(e)}');
    } finally {
      _loading = false;
      if (isOver()) unawaited(refresh());
    }
  }

  void recordInView() {
    final id = ref.read(vaultProvider).activeId;
    if (id == null) return;
    markSeen(
      ref,
      id,
      draftFacts(vaultName: '', hideAmounts: true, drafts: state),
    );
  }

  Future<void> clear(
    String vaultId, {
    required String id,
    required BigInt cursor,
    required DateTime expiresAt,
  }) async {
    final vault = ref.read(vaultProvider);
    if (vault.activeId == vaultId) {
      state = [
        for (final d in state)
          if (d.id != id) d,
      ];
    }
    await HandledDrafts.add(vaultId, id: id, expiresAt: expiresAt);
    final (identity, material) = vault.activeId == vaultId
        ? (vault.identity, vault.material)
        : switch (vault.vaults.where((v) => v.id == vaultId).firstOrNull) {
            final v? => (v.identity, v.material),
            null => (null, null),
          };
    if (identity == null || material == null) return;
    await _acknowledge(identity, material, cursor);
  }

  Future<void> _acknowledge(
    List<int> identity,
    List<int> material,
    BigInt cursor,
  ) async {
    try {
      await rust_link.clearLinkDraft(
        seeds: identity,
        material: material,
        cursor: cursor,
      );
    } catch (e) {
      debugPrint('clearing a draft: ${describeError(e)}');
    }
  }
}

final linkDraftsProvider =
    NotifierProvider<LinkDraftsNotifier, List<rust_link.LinkDraft>>(
      LinkDraftsNotifier.new,
    );

DateTime draftExpiry(rust_link.LinkDraft d) =>
    DateTime.fromMillisecondsSinceEpoch(d.expiresAt.toInt() * 1000);

bool draftLive(rust_link.LinkDraft d, DateTime now) =>
    BigInt.from(now.millisecondsSinceEpoch ~/ 1000) < d.expiresAt;

String draftExpiresIn(rust_link.LinkDraft d, DateTime now) {
  final left = d.expiresAt.toInt() - now.millisecondsSinceEpoch ~/ 1000;
  final minutes = (left / 60).ceil().clamp(1, 10);
  return 'expires in $minutes min';
}
