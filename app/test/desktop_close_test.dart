import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/platform/desktop_window.dart';

void main() {
  test('closing the window hides on macOS and asks once elsewhere', () {
    expect(
      closeChoiceFor(isMacOS: true, keepRunning: null),
      CloseChoice.hide,
    );
    expect(
      closeChoiceFor(isMacOS: true, keepRunning: false),
      CloseChoice.hide,
    );
    expect(
      closeChoiceFor(isMacOS: false, keepRunning: null),
      CloseChoice.ask,
    );
    expect(
      closeChoiceFor(isMacOS: false, keepRunning: true),
      CloseChoice.hide,
    );
    expect(
      closeChoiceFor(isMacOS: false, keepRunning: false),
      CloseChoice.quit,
    );
  });
}
