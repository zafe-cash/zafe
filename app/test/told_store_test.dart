import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/notifications/notice_board.dart';
import 'package:zafe/src/notifications/notices.dart';
import 'package:zafe/src/notifications/told_store.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' show ProposalStage;

import 'support/proposals.dart';

class _Board implements NoticeBoard {
  final shown = <int, Notice>{};
  final posts = <String>[];
  bool isBroken = false;

  @override
  Future<void> show(
    String vaultId,
    Notice notice, {
    bool isSilent = false,
  }) async {
    if (isBroken) throw StateError('no permission');
    shown[noticeId(vaultId, notice.item)] = notice;
    posts.add('$vaultId ${isSilent ? 'quiet ' : ''}${notice.locked.title}');
  }

  @override
  Future<Set<int>> showing() async => shown.keys.toSet();

  @override
  Future<void> remove(int id) async => shown.remove(id);
}

void main() {
  late Directory dir;
  late _Board board;
  final before = noticeBoard;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('told');
    noticeBoard = board = _Board();
  });
  tearDown(() {
    noticeBoard = before;
    dir.deleteSync(recursive: true);
  });

  ToldStore store(String vault) => ToldStore(Directory('${dir.path}/$vault'));

  Future<void> check(String vault, VaultFacts facts) =>
      store(vault).change((told) async {
        final plan = planNotices(told, facts, now: DateTime.now());
        return carryOut(vault, plan, told);
      });

  Future<void> see(String vault, VaultFacts facts) =>
      store(vault).change((told) async {
        final plan = planSeen(told, facts, now: DateTime.now());
        return carryOut(vault, plan, told);
      });

  final asks = VaultFacts(proposals: [proposal('p1')]);

  test('two vaults with the same item each tell once', () async {
    await Future.wait([
      for (var i = 0; i < 4; i++)
        for (final v in ['a', 'b']) check(v, asks),
    ]);
    expect(board.posts, hasLength(2));
    expect(board.shown, hasLength(2));
    await see('a', asks);
    expect(board.shown.keys, [noticeId('b', 'p1')]);
  });

  test('a check and the app writing together lose nothing', () async {
    await Future.wait([
      see('a', asks),
      check('a', VaultFacts(received: const [])),
      check('a', asks),
    ]);
    expect(board.posts, isEmpty);
    final told = await store('a').read();
    expect(told!.kinds, {'payments', 'received'});
    expect(File('${dir.path}/a/told.lock').existsSync(), isFalse);
  });

  test('a notification swiped away is not brought back quietly', () async {
    VaultFacts at(ProposalStage stage) => VaultFacts(
      proposals: [proposal('p1', stage: stage, canceller: 'bb')],
    );
    await check('a', asks);
    await check('a', at(ProposalStage.cancelling));
    board.shown.clear();
    await check('a', at(ProposalStage.cancelled));
    expect(board.shown, isEmpty);
  });

  test('a failed notification is told by the next check', () async {
    board.isBroken = true;
    await check('a', asks);
    board.isBroken = false;
    await check('a', asks);
    expect(board.posts, ['a A payment needs your approval']);
  });

  test('a lock left behind by a killed check is taken over', () async {
    Directory('${dir.path}/a').createSync();
    File('${dir.path}/a/told.lock')
      ..createSync()
      ..setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 1)),
      );
    await check('a', asks);
    expect(board.posts, hasLength(1));
  });

  test('a damaged record tells what is open, not history', () async {
    Directory('${dir.path}/a').createSync();
    File('${dir.path}/a/told.json').writeAsStringSync('{');
    await check(
      'a',
      VaultFacts(
        proposals: [
          proposal('p1'),
          proposal('p2', stage: ProposalStage.sent, isMine: true),
        ],
      ),
    );
    expect(board.posts, ['a A payment needs your approval']);
  });
}
