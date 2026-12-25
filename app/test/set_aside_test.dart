import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/proposals/set_aside.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

rust.SetAsideInfo _aside(rust.SetAsideReason reason, [int height = 10]) =>
    rust.SetAsideInfo(height: height, reason: reason);

void main() {
  test('what has nothing to do with the vault is never mentioned', () {
    expect(setAsideLine(const []), isNull);
    expect(
      setAsideLine([
        for (var i = 0; i < 300; i++)
          _aside(rust.SetAsideReason.notForThisVault),
      ]),
      isNull,
    );
  });

  test('the line counts what a person could miss', () {
    expect(
      setAsideLine([
        _aside(rust.SetAsideReason.unreadable),
        _aside(rust.SetAsideReason.notForThisVault),
      ]),
      '1 transaction isn\'t shown',
    );
    expect(
      setAsideLine([
        _aside(rust.SetAsideReason.unreadable),
        _aside(rust.SetAsideReason.shownTooEarly),
      ]),
      '2 transactions aren\'t shown',
    );
  });

  test('one group per reason, newest first', () {
    final groups = setAsideGroups([
      _aside(rust.SetAsideReason.shownTooEarly),
      _aside(rust.SetAsideReason.unreadable, 5),
      _aside(rust.SetAsideReason.unreadable, 9),
    ]);
    expect(groups.map((g) => g.reason), [
      rust.SetAsideReason.unreadable,
      rust.SetAsideReason.shownTooEarly,
    ]);
    expect(groups.first.rows.map((r) => r.height), [9, 5]);
  });

  testWidgets('300 of them stay short and can be read to the end', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/',
      size: const Size(360, 640),
      textScale: 2,
      routes: {
        '/': (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () => showSetAside(context, [
              for (var i = 0; i < 300; i++)
                _aside(rust.SetAsideReason.unreadable, tipHeight - i),
            ]),
            child: const Text('Open'),
          ),
        ),
      },
      overrides: vaultOverrides(items: const [], calls: []),
    );
    await tester.tap(find.text('Open'));
    await settleTaps(tester);
    await tester.scrollUntilVisible(
      find.text('And 280 older.'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('And 280 older.').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
