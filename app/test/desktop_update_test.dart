import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/update.dart';
import 'package:zafe/src/services/desktop_update.dart';
import 'package:zafe/src/services/relaunch_guard.dart';

import 'support/update_ops.dart';

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const VaultState();
}

class _Proposals extends ProposalsNotifier {
  @override
  ProposalsState build() => const ProposalsState();

  void say(Object? error) => state = ProposalsState(error: error);
}

RelaunchWait? _free() => null;

Future<(ProviderContainer, FakeUpdateOps)> _start([
  void Function(FakeUpdateOps ops)? prepare,
]) async {
  final ops = FakeUpdateOps();
  prepare?.call(ops);
  final container = ProviderContainer(
    overrides: [
      updateOpsProvider.overrideWithValue(ops),
      vaultProvider.overrideWith(_Vault.new),
      proposalsProvider.overrideWith(_Proposals.new),
    ],
  );
  addTearDown(container.dispose);
  container.listen(desktopUpdateProvider, (_, _) {});
  await settle();
  return (container, ops);
}

extension on ProviderContainer {
  DesktopUpdate get update => read(desktopUpdateProvider);
  DesktopUpdateNotifier get updates => read(desktopUpdateProvider.notifier);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('checks stay off in tests and builds without a release version', () {
    expect(kDesktopVersion, isEmpty);
    expect(desktopUpdatesActive, isFalse);
  });

  test('a new version is downloaded in the background and never applied by '
      'itself', () async {
    final (c, ops) = await _start((o) => o.offers('0.3.0'));
    expect(c.update.isReady, isTrue);
    expect(c.update.ready!.version, '0.3.0');
    expect(ops.stages, 1);
    for (var i = 0; i < 10; i++) {
      ops.clock = ops.clock.add(const Duration(hours: 7));
      await c.updates.tick();
    }
    expect(ops.checks, 11);
    expect(ops.stages, 1);
    expect(ops.applies, 0);
    expect(ops.opened, isEmpty);
    expect(ops.quits, 0);
  });

  test('the click opens the new version, then quits', () async {
    final (c, ops) = await _start((o) => o.offers('0.3.0'));
    await c.updates.relaunch(_free);
    expect(ops.opened, ['/apps/zafe.AppImage']);
    expect(ops.quits, 1);
    expect(c.update.isRelaunching, isTrue);
  });

  test('a click does nothing while something is under way', () async {
    final (c, ops) = await _start((o) => o.offers('0.3.0'));
    await c.updates.relaunch(() => RelaunchWait.approving);
    expect(ops.applies, 0);
    var asked = 0;
    await c.updates.relaunch(() => asked++ == 0 ? null : RelaunchWait.sending);
    expect(ops.applies, 1);
    expect(ops.opened, isEmpty);
    expect(ops.quits, 0);
    expect(c.update.isReady, isTrue);
    expect(c.update.isRelaunching, isFalse);
  });

  test('two clicks apply once', () async {
    final (c, ops) = await _start((o) => o.offers('0.3.0'));
    await Future.wait([c.updates.relaunch(_free), c.updates.relaunch(_free)]);
    expect(ops.applies, 1);
  });

  group('Windows', () {
    void installer(FakeUpdateOps o) =>
        o.offers('0.3.0', method: UpdateMethod.installer);

    test('a refused prompt brings the line back', () async {
      final (c, ops) = await _start((o) {
        installer(o);
        o.outcome = ApplyOutcome.declined;
      });
      await c.updates.relaunch(_free);
      expect(ops.quits, 0);
      expect(c.update.isReady, isTrue);
      expect(c.update.isRelaunching, isFalse);
      expect(c.update.relaunchError, isNull);
    });

    test('Zafe quits once the helper has started', () async {
      final (c, ops) = await _start((o) {
        installer(o);
        o.outcome = ApplyOutcome.installing;
      });
      await c.updates.relaunch(_free);
      expect(ops.quits, 1);
      expect(ops.opened, isEmpty);
    });

    test('no answer at the click keeps the line and says so', () async {
      final (c, ops) = await _start((o) {
        installer(o);
        o.applyError = StateError('offline');
      });
      await c.updates.relaunch(_free);
      expect(ops.quits, 0);
      expect(c.update.isReady, isTrue);
      expect(c.update.relaunchError, 'Couldn\'t update. Try again.');
    });

    test('a newer version at the click replaces the staged one', () async {
      final (c, ops) = await _start((o) {
        installer(o);
        o.outcome = ApplyOutcome.stageAgain;
      });
      ops.offers('0.4.0', method: UpdateMethod.installer);
      await c.updates.relaunch(_free);
      await settle();
      expect(ops.quits, 0);
      expect(c.update.ready!.version, '0.4.0');
      expect(ops.stages, 2);
    });

    test('a newer version replaces the staged one by itself too', () async {
      final (c, ops) = await _start(installer);
      ops.offers('0.4.0', method: UpdateMethod.installer);
      ops.clock = ops.clock.add(const Duration(hours: 6));
      await c.updates.tick();
      expect(c.update.ready!.version, '0.4.0');
    });

    test('an expired feed takes the line away and says since when', () async {
      final (c, ops) = await _start(installer);
      ops.staleSince = BigInt.from(1772776000);
      ops.clock = ops.clock.add(const Duration(hours: 6));
      await c.updates.tick();
      expect(c.update.isReady, isFalse);
      expect(ops.stages, 1);
      expect(
        updateWords(c.update).status,
        startsWith('Couldn\'t check for updates since '),
      );
    });
  });

  test('a replaced AppImage stays ready whatever the feed says next', () async {
    final (c, ops) = await _start((o) => o.offers('0.3.0'));
    ops.offer = null;
    ops.clock = ops.clock.add(const Duration(hours: 6));
    await c.updates.tick();
    expect(c.update.isReady, isTrue);
  });

  test('a failed download is tried again quietly, later each time', () async {
    final (c, ops) = await _start((o) {
      o.offers('0.3.0');
      o.stageError = StateError('connection reset');
    });
    expect(c.update.isReady, isFalse);
    expect(ops.stages, 1);
    await c.updates.tick();
    expect(ops.stages, 1);
    ops.clock = ops.clock.add(const Duration(minutes: 1));
    await c.updates.tick();
    expect(ops.stages, 2);
    ops.clock = ops.clock.add(const Duration(minutes: 1));
    await c.updates.tick();
    expect(ops.stages, 2);
    ops.clock = ops.clock.add(const Duration(minutes: 4));
    ops.stageError = null;
    await c.updates.tick();
    expect(c.update.isReady, isTrue);
  });

  test('a full disk is said and not tried every minute', () async {
    final (c, ops) = await _start((o) {
      o.offers('0.3.0');
      o.stageError = const ZafeError(
        kind: ZafeErrorKind.diskFull,
        message: '',
        endpoint: ZafeEndpoint.none,
      );
    });
    expect(updateWords(c.update).status, contains('enough disk space'));
    ops.clock = ops.clock.add(const Duration(hours: 1));
    await c.updates.tick();
    expect(ops.stages, 1);
  });

  test('a metered connection waits, a click or a required update '
      'does not', () async {
    final (c, ops) = await _start((o) {
      o.offers('0.3.0');
      o.metered = true;
    });
    expect(ops.stages, 0);
    expect(updateWords(c.update).label, 'Download now');
    ops.clock = ops.clock.add(kMeteredWait);
    await c.updates.tick();
    expect(ops.stages, 0);
    await c.updates.check(byHand: true);
    expect(c.update.isReady, isTrue);

    final (required, _) = await _start((o) {
      o.offers('0.3.0', mandatory: true);
      o.metered = true;
    });
    expect(required.update.isReady, isTrue);
  });

  test('a clock set back or a long sleep never stops the checks', () async {
    final (c, ops) = await _start();
    expect(ops.checks, 1);
    ops.clock = ops.clock.subtract(const Duration(days: 400));
    await c.updates.tick();
    expect(ops.checks, 2);
    await c.updates.tick();
    expect(ops.checks, 2);
    ops.clock = ops.clock.add(const Duration(days: 30));
    await c.updates.tick();
    expect(ops.checks, 3);
  });

  test('a failed check says since when, across restarts', () async {
    final (_, first) = await _start();
    expect(first.checks, 1);
    final (c, _) = await _start((o) => o.checkError = StateError('offline'));
    expect(
      updateWords(c.update).status,
      startsWith('Couldn\'t check for updates since '),
    );
  });

  test('a sequence once seen is never forgotten', () async {
    final (c, ops) = await _start((o) => o.offers('0.3.0'));
    ops.clock = ops.clock.add(const Duration(hours: 6));
    await c.updates.tick();
    expect(ops.seen, [BigInt.zero, BigInt.from(7)]);
  });

  test(
    'the system updater put a newer version under the running one',
    () async {
      final (c, ops) = await _start(
        (o) => o.offers('0.3.0', method: UpdateMethod.systemUpdater),
      );
      expect(c.update.isReady, isFalse);
      expect(ops.stages, 0);
      expect(
        updateWords(c.update).status,
        'Zafe 0.3.0 is out. Update with your system updater.',
      );
      ops.release = const InstalledRelease(
        version: '0.3.0',
        program: '/opt/zafe/zafe',
      );
      await c.updates.tick();
      expect(c.update.isReady, isTrue);
      await c.updates.relaunch(_free);
      expect(ops.applies, 0);
      expect(ops.opened, ['/opt/zafe/zafe']);
    },
  );

  test('a removed package takes the line away', () async {
    final (c, ops) = await _start(
      (o) => o.release = const InstalledRelease(
        version: '0.3.0',
        program: '/opt/zafe/zafe',
      ),
    );
    expect(c.update.isReady, isTrue);
    ops.release = null;
    await c.updates.relaunch(_free);
    expect(ops.quits, 0);
    expect(c.update.isReady, isFalse);
  });

  test('a server that needs a newer Zafe makes the update required', () async {
    final (c, ops) = await _start();
    ops.offers('0.3.0');
    (c.read(proposalsProvider.notifier) as _Proposals).say(
      const ZafeError(
        kind: ZafeErrorKind.updateRequired,
        message: '',
        endpoint: ZafeEndpoint.relay,
      ),
    );
    await settle();
    expect(c.update.relayRequires, isTrue);
    expect(c.update.mandatory, isTrue);
    expect(c.update.isReady, isTrue);
  });

  test('without a feed key nothing is checked or said', () async {
    final (c, ops) = await _start((o) => o.hasKey = false);
    expect(ops.checks, 0);
    expect(c.update.checksUpdates, isFalse);
  });

  test('Settings says each state in plain words', () {
    UpdateWords words(UpdateMethod method, {UpdateTrouble? trouble}) =>
        updateWords(
          DesktopUpdate(
            phase: DesktopUpdatePhase.available,
            offer: updateOffer('0.3.0', method: method),
            trouble: trouble,
          ),
        );
    expect(updateWords(const DesktopUpdate()), (
      status: null,
      label: 'Check for updates',
      act: UpdateAct.check,
    ));
    expect(
      updateWords(DesktopUpdate(checkedAt: DateTime(2026, 12, 25))).status,
      'Up to date',
    );
    expect(
      updateWords(const DesktopUpdate(isChecking: true)).status,
      'Checking...',
    );
    expect(
      updateWords(
        DesktopUpdate(
          phase: DesktopUpdatePhase.working,
          offer: updateOffer('0.3.0'),
        ),
      ),
      (status: 'Downloading Zafe 0.3.0...', label: null, act: UpdateAct.check),
    );
    expect(words(UpdateMethod.download).act, UpdateAct.download);
    final readOnly = words(UpdateMethod.readOnly);
    expect(readOnly.status, contains('can\'t replace its AppImage'));
    expect(readOnly.act, UpdateAct.download);
    expect(
      words(UpdateMethod.appImage, trouble: UpdateTrouble.interrupted).label,
      'Try again',
    );
  });
}
