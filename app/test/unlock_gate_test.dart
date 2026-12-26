import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/security/unlock_gate.dart';

import 'support/fakes.dart';

void main() {
  setUpAll(mockBridge);

  for (final (name, switches, allowed) in const [
    ('an unlock for one vault is no unlock for another', true, false),
    ('an unlock counts while the same vault stays open', false, true),
  ]) {
    testWidgets(name, (tester) async {
      final hold = Completer<void>();
      final vault = SwitchingVault();
      late BuildContext context;
      late WidgetRef ref;
      await tester.pumpWidget(
        ProviderScope(
          overrides: vaultOverrides(
            items: const [],
            calls: [],
            notifier: () => vault,
            holdUnlock: hold,
          ),
          child: Consumer(
            builder: (c, r, _) {
              context = c;
              ref = r;
              return const SizedBox();
            },
          ),
        ),
      );
      bool? answer;
      unawaited(
        confirmUnlock(
          context,
          ref,
          reason: 'Change the limit',
        ).then((yes) => answer = yes),
      );
      await tester.pump();
      if (switches) vault.show(TwoVaultsState(open: 'other'));
      hold.complete();
      await tester.pump();
      expect(answer, allowed);
    });
  }
}
