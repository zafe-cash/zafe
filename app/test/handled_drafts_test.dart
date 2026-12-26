import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/link/handled_drafts.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/link.dart';
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';

class _Api extends FakeApi {
  var drafts = <LinkDraft>[];
  Object? fails;
  final cleared = <(List<int>, BigInt)>[];

  @override
  Future<List<LinkDraft>> crateApiLinkLinkDrafts({
    required List<int> seeds,
    required List<int> material,
    required List<String> readers,
    required bool clean,
  }) async => drafts;

  @override
  Future<void> crateApiLinkClearLinkDraft({
    required List<int> seeds,
    required List<int> material,
    required BigInt cursor,
  }) async {
    cleared.add((material, cursor));
    if (fails case final e?) throw e;
  }
}

LinkDraft _draft(int cursor, {String? id, int minutes = 8}) {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return LinkDraft(
    id: id ?? 'message $cursor',
    readerHex: 'aa',
    cursor: BigInt.from(cursor),
    uri: 'zcash:draft$cursor',
    createdAt: BigInt.from(now + minutes * 60 - 600),
    expiresAt: BigInt.from(now + minutes * 60),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  setUpAll(() => RustLib.initMock(api: api));
  setUp(() async {
    emptyPreferences();
    FakeApi.keptLinks.clear();
    api
      ..drafts = []
      ..fails = null
      ..cleared.clear();
    await LinkRecords.put(
      vaultId,
      LinkRecord(
        reader: 'aa',
        device: LinkDevice.linux,
        at: DateTime(2026, 12, 24),
        state: LinkState.linked,
      ),
    );
  });

  ProviderContainer open() {
    final c = ProviderContainer(
      overrides: vaultOverrides(
        items: const [],
        calls: [],
        notifier: SwitchingVault.new,
      ),
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<List<String>> shown(ProviderContainer c) async {
    await c.read(linkDraftsProvider.notifier).refresh();
    return [for (final d in c.read(linkDraftsProvider)) d.uri];
  }

  test('a request stays gone when the server couldn\'t clear it, also after '
      'a restart, and clearing is tried again', () async {
    final (one, two) = (_draft(1), _draft(2));
    api
      ..drafts = [one, two]
      ..fails = relayDownError;
    final c = open();
    expect(await shown(c), [one.uri, two.uri]);
    await c
        .read(linkDraftsProvider.notifier)
        .clear(
          vaultId,
          id: one.id,
          cursor: one.cursor,
          expiresAt: draftExpiry(one),
        );
    expect(await shown(c), [two.uri]);

    api
      ..fails = null
      ..cleared.clear();
    expect(await shown(open()), [two.uri]);
    expect({for (final (_, cursor) in api.cleared) cursor}, {one.cursor});
    final forNotices = await HandledDrafts.split(vaultId, api.drafts);
    expect([for (final d in forNotices.open) d.uri], [two.uri]);
  });

  test('a new request that got the same place in the inbox shows', () async {
    final c = open();
    final old = _draft(1, minutes: 3);
    await c
        .read(linkDraftsProvider.notifier)
        .clear(
          vaultId,
          id: old.id,
          cursor: old.cursor,
          expiresAt: draftExpiry(old),
        );
    api.drafts = [_draft(1, id: 'another message')];
    expect(await shown(c), hasLength(1));
  });

  test('a handled request the server delivers again under another number stays '
      'gone', () async {
    final c = open();
    final old = _draft(1);
    await c
        .read(linkDraftsProvider.notifier)
        .clear(
          vaultId,
          id: old.id,
          cursor: old.cursor,
          expiresAt: draftExpiry(old),
        );
    api.drafts = [_draft(9, id: old.id)];
    expect(await shown(c), isEmpty);
    expect(
      [for (final (_, cursor) in api.cleared) cursor],
      [old.cursor, BigInt.from(9)],
    );
  });

  test('a request paid from another vault clears where it came from', () async {
    final c = open();
    final vaults = c.read(vaultProvider).vaults;
    final other = vaults.firstWhere((v) => v.id != vaultId);
    final one = _draft(1);
    await c
        .read(linkDraftsProvider.notifier)
        .clear(
          other.id,
          id: one.id,
          cursor: one.cursor,
          expiresAt: draftExpiry(one),
        );
    expect(api.cleared.single.$1, other.material);
    expect((await HandledDrafts.split(vaultId, [one])).handled, isEmpty);
  });
}
