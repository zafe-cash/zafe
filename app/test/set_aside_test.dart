import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/proposals/set_aside.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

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
}
