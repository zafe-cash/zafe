import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/layout/desktop_nav.dart';

void main() {
  test('arrangement follows the window width divided by the text scale', () {
    expect(arrangementFor(400, 1), WindowArrangement.compact);
    expect(arrangementFor(719, 1), WindowArrangement.compact);
    expect(arrangementFor(720, 1), WindowArrangement.medium);
    expect(arrangementFor(1079, 1), WindowArrangement.medium);
    expect(arrangementFor(1080, 1), WindowArrangement.expanded);
    expect(arrangementFor(1280, 2), WindowArrangement.compact);
    expect(arrangementFor(1600, 2), WindowArrangement.medium);
  });
}
