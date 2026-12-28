import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/platform/desktop_window.dart';

void main() {
  test('closing the window hides on macOS and asks once elsewhere', () {
    expect(
      closeChoiceFor(isMacOS: true, keepRunning: null, isLocked: false),
      CloseChoice.hide,
    );
    expect(
      closeChoiceFor(isMacOS: true, keepRunning: false, isLocked: false),
      CloseChoice.hide,
    );
    expect(
      closeChoiceFor(isMacOS: false, keepRunning: null, isLocked: false),
      CloseChoice.ask,
    );
    expect(
      closeChoiceFor(isMacOS: false, keepRunning: true, isLocked: false),
      CloseChoice.hide,
    );
    expect(
      closeChoiceFor(isMacOS: false, keepRunning: false, isLocked: false),
      CloseChoice.quit,
    );
  });

  test('closing a locked window never asks, since the lock covers it', () {
    CloseChoice locked(bool? keepRunning) => closeChoiceFor(
      isMacOS: false,
      keepRunning: keepRunning,
      isLocked: true,
    );
    expect(locked(null), CloseChoice.quit);
    expect(locked(true), CloseChoice.hide);
    expect(locked(false), CloseChoice.quit);
  });
}
