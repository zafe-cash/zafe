import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/services/invite_links.dart';

void main() {
  String said({bool readable = true, bool old = false, bool setup = false}) =>
      moveLinkNotForHere(
        isReadable: readable,
        isOldVault: old,
        isSettingUp: setup,
      );

  test('a damaged move link is never called another vault\'s', () {
    expect(
      said(readable: false),
      'This link is incomplete or damaged. Ask for it again.',
    );
    expect(said(), 'This link is for a vault that isn\'t on this phone.');
    expect(said(setup: true), contains('haven\'t finished joining'));
    expect(said(old: true, setup: true), contains('earlier Zafe'));
  });
}
