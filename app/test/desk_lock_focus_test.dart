import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/security/app_lock_gate.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';

import 'support/desktop.dart';
import 'support/fakes.dart';

void main() {
  setUpAll(mockBridge);

  for (final (name, page) in [
    ('a page with nothing to type', const Text('Page')),
    (
      'a page being typed in',
      const Material(child: TextField(autofocus: true)),
    ),
  ]) {
    testWidgets(
      'a lock over $name takes the password at once, also after a click beside the field',
      (tester) async {
        onLinux();
        final container = ProviderContainer(
          overrides: vaultOverrides(items: const [], calls: []),
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: page,
              builder: (context, child) => AppTheme(
                data: AppThemeData.light,
                child: AppLockGate(child: child!),
              ),
            ),
          ),
        );
        await tester.pump();
        container.read(appLockedProvider.notifier).unlock();
        await settleDesk(tester);
        for (var i = 0; i < 2; i++) {
          FocusManager.instance.primaryFocus?.unfocus();
          container.read(appLockedProvider.notifier).lock();
          await settleDesk(tester);
          final field = tester.widget<EditableText>(
            find.descendant(
              of: find.bySemanticsLabel('Password'),
              matching: find.byType(EditableText),
            ),
          );
          expect(field.focusNode.hasPrimaryFocus, isTrue, reason: 'lock $i');
          await tester.tapAt(const Offset(20, 20));
          await settleDesk(tester);
          expect(field.focusNode.hasPrimaryFocus, isTrue, reason: 'click $i');
          container.read(appLockedProvider.notifier).unlock();
          await settleDesk(tester);
        }
        await tester.pumpWidget(const SizedBox());
        offLinux();
      },
    );
  }
}
