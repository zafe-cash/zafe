import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/onboarding/leave_setup.dart';
import 'package:zafe/src/features/onboarding/setup_words.dart';

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/fakes.dart';

void main() {
  testWidgets('that the key stays is read without scrolling', (tester) async {
    await tester.runAsync(loadFonts);
    await pumpRoute(
      tester,
      location: '/',
      size: const Size(360, 640),
      textScale: 2,
      routes: {
        '/': (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () => askSetAside(context, 'Family savings'),
            child: const Text('Open'),
          ),
        ),
      },
      overrides: vaultOverrides(items: const [], calls: []),
    );
    await tester.tap(find.text('Open'));
    await settleTaps(tester);
    final body = find.text(kSetAsideBody);
    final words = tester.renderObject<RenderParagraph>(
      find.descendant(of: body, matching: find.byType(RichText)),
    );
    final line = words
        .getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: kSetAsideBody.indexOf('.') + 1,
          ),
        )
        .last;
    final view = tester.getRect(
      find.ancestor(of: body, matching: find.byType(SingleChildScrollView)),
    );
    expect(kSetAsideBody, startsWith('Your key stays on'));
    expect(
      words.localToGlobal(Offset(0, line.bottom)).dy,
      lessThanOrEqualTo(view.bottom),
    );
  });
}
