import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/rust/api/update.dart';
import 'package:zafe/src/services/desktop_update.dart';

UpdateOffer offer(UpdateMethod method, {bool mandatory = false}) => UpdateOffer(
  version: '0.3.0',
  mandatory: mandatory,
  notes: 'https://github.com/zafe-cash/zafe/releases/tag/desktop-v0.3.0',
  sequence: BigInt.from(7),
  method: method,
);

DesktopUpdate available(UpdateMethod method, {bool mandatory = false}) =>
    DesktopUpdate(
      phase: DesktopUpdatePhase.available,
      offer: offer(method, mandatory: mandatory),
    );

void main() {
  test('checks stay off in tests and builds without a release version', () {
    expect(kDesktopVersion, isEmpty);
    expect(desktopUpdatesActive, isFalse);
  });

  test('no offer, no card; a feed past its expiry says so', () {
    expect(desktopUpdateCard(const DesktopUpdate(), sending: false), isNull);
    expect(desktopStaleCard(const DesktopUpdate()), isNull);
    final stale = desktopStaleCard(
      DesktopUpdate(staleSince: BigInt.from(1772776000)),
    )!;
    expect(stale.title, 'Couldn\'t check for updates');
    expect(stale.memo, startsWith('Since '));
    expect(stale.action, isNull);
    final cached = DesktopUpdate(
      phase: DesktopUpdatePhase.available,
      offer: offer(UpdateMethod.download),
      staleSince: BigInt.from(1772776000),
    );
    expect(desktopStaleCard(cached), isNotNull);
    expect(desktopUpdateCard(cached, sending: false)!.action, 'Download');
  });

  test('the installer waits for a payment being sent', () {
    final idle = desktopUpdateCard(
      available(UpdateMethod.installer),
      sending: false,
    )!;
    expect(idle.title, 'Zafe 0.3.0 is out');
    expect(idle.action, 'Install');
    final sending = desktopUpdateCard(
      available(UpdateMethod.installer),
      sending: true,
    )!;
    expect(sending.action, isNull);
    expect(sending.memo, 'Installs after the payment is sent');
  });

  test('each way to update has its own card', () {
    expect(
      desktopUpdateCard(
        available(UpdateMethod.appImage),
        sending: false,
      )!.action,
      'Update',
    );
    final system = desktopUpdateCard(
      available(UpdateMethod.systemUpdater),
      sending: false,
    )!;
    expect(system.memo, 'Update with your system updater');
    expect(system.action, isNull);
    final download = desktopUpdateCard(
      available(UpdateMethod.download),
      sending: true,
    )!;
    expect(download.action, 'Download');
  });

  test('required updates say so, a replaced AppImage asks for a restart', () {
    final required = available(UpdateMethod.installer, mandatory: true);
    expect(required.mandatory, isTrue);
    expect(
      desktopUpdateCard(required, sending: false)!.title,
      'Update Zafe to 0.3.0',
    );
    final relay = DesktopUpdate(
      phase: DesktopUpdatePhase.available,
      offer: offer(UpdateMethod.download),
      relayRequires: true,
    );
    expect(relay.mandatory, isTrue);
    final ready = available(
      UpdateMethod.appImage,
    ).copyWith(phase: DesktopUpdatePhase.restartReady);
    expect(desktopUpdateCard(ready, sending: false)!.action, 'Restart');
    expect(desktopUpdateCard(ready, sending: true)!.action, isNull);
    final downloaded = available(
      UpdateMethod.installer,
    ).copyWith(phase: DesktopUpdatePhase.installReady);
    expect(desktopUpdateCard(downloaded, sending: false)!.action, 'Install');
    final waiting = desktopUpdateCard(downloaded, sending: true)!;
    expect(waiting.action, isNull);
    expect(waiting.memo, 'Installs after the payment is sent');
  });
}
