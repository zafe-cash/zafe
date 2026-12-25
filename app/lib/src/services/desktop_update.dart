import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config/network_config.dart';
import '../core/errors/sync_failure.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/day_label.dart';
import '../core/platform/desktop_window.dart';
import '../core/security/desktop_secrets.dart' show isDesktopOs;
import '../core/storage/zafe_paths.dart';
import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/error.dart';
import '../rust/api/update.dart' as rust;
import 'app_update.dart' show kUpdateCheckInterval;
import 'relaunch_guard.dart';

const kDesktopVersion = String.fromEnvironment('ZAFE_VERSION');

const kDesktopUpdateSequenceKey = 'zafe_desktop_update_sequence';
const kDesktopUpdateCheckedKey = 'zafe_desktop_update_checked';

const kUpdateTick = Duration(minutes: 1);
const kMeteredWait = Duration(minutes: 30);
const _tryAgainAfter = [
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(hours: 1),
];

bool get desktopUpdatesActive =>
    isDesktopOs &&
    kDesktopVersion.isNotEmpty &&
    (kZafeNetwork == 'main' || kZafeNetwork == 'test');

class UpdateOps {
  const UpdateOps();

  bool get active => desktopUpdatesActive;

  DateTime now() => DateTime.now();

  Future<bool> enabled() => rust.updateChecksEnabled();

  Future<rust.UpdateCheck> check(BigInt seen) => rust.checkUpdate(
    network: kZafeNetwork,
    currentVersion: kDesktopVersion,
    seenSequence: seen,
  );

  Future<rust.StagedUpdate> stage(BigInt seen) async => rust.stageUpdate(
    network: kZafeNetwork,
    currentVersion: kDesktopVersion,
    seenSequence: seen,
    dataDir: (await ZafePaths.get()).dbDir,
  );

  Future<void> tidy() async =>
      rust.tidyUpdates(dataDir: (await ZafePaths.get()).dbDir);

  Future<rust.InstalledRelease?> installed() => rust.installedRelease(
    network: kZafeNetwork,
    currentVersion: kDesktopVersion,
  );

  Future<bool?> isMetered() => rust.connectionIsMetered();

  Future<rust.AppliedUpdate> apply(BigInt seen, String sha256) async =>
      rust.applyUpdate(
        network: kZafeNetwork,
        currentVersion: kDesktopVersion,
        seenSequence: seen,
        dataDir: (await ZafePaths.get()).dbDir,
        sha256: sha256,
      );

  Future<void> openWhenClosed(String program) => openAfter(program, pid);

  Future<void> quit() => DesktopWindow.instance.quit();
}

const _openAfterExit = r'''
while { read -r stat < "/proc/$1/stat"; } 2>/dev/null; do
  case "${stat##*) }" in Z*|X*) break ;; esac
  sleep 0.1
done
sleep 0.3
exec "$0"
''';

Future<Process> openAfter(String program, int closing) {
  const inherited = ['APPIMAGE', 'APPDIR', 'ARGV0', 'OWD'];
  return Process.start(
    '/bin/sh',
    ['-c', _openAfterExit, program, '$closing'],
    mode: ProcessStartMode.detached,
    workingDirectory: '/',
    includeParentEnvironment: false,
    environment: {...Platform.environment}
      ..removeWhere((name, _) => inherited.contains(name)),
  );
}

final updateOpsProvider = Provider<UpdateOps>((ref) => const UpdateOps());

enum DesktopUpdatePhase { idle, available, working, ready }

enum UpdateTrouble { unchecked, metered, noSpace, interrupted }

class ReadyUpdate {
  const ReadyUpdate({
    required this.version,
    this.sha256,
    this.isInPlace = false,
  });

  final String version;
  final String? sha256;
  final bool isInPlace;

  bool get isInstalled => sha256 == null;
}

class DesktopUpdate {
  const DesktopUpdate({
    this.phase = DesktopUpdatePhase.idle,
    this.offer,
    this.ready,
    this.relayRequires = false,
    this.staleSince,
    this.checkedAt,
    this.trouble,
    this.isChecking = false,
    this.isRelaunching = false,
    this.relaunchError,
    this.checksUpdates = false,
  });

  final DesktopUpdatePhase phase;
  final rust.UpdateOffer? offer;
  final ReadyUpdate? ready;
  final bool relayRequires;
  final BigInt? staleSince;
  final DateTime? checkedAt;
  final UpdateTrouble? trouble;
  final bool isChecking;
  final bool isRelaunching;
  final String? relaunchError;
  final bool checksUpdates;

  bool get mandatory =>
      (offer?.mandatory ?? false) ||
      (relayRequires && (offer != null || ready != null));

  bool get isReady => phase == DesktopUpdatePhase.ready && ready != null;

  DesktopUpdate copyWith({
    DesktopUpdatePhase? phase,
    rust.UpdateOffer? Function()? offer,
    ReadyUpdate? Function()? ready,
    bool? relayRequires,
    BigInt? Function()? staleSince,
    DateTime? checkedAt,
    UpdateTrouble? Function()? trouble,
    bool? isChecking,
    bool? isRelaunching,
    String? Function()? relaunchError,
    bool? checksUpdates,
  }) => DesktopUpdate(
    phase: phase ?? this.phase,
    offer: offer == null ? this.offer : offer(),
    ready: ready == null ? this.ready : ready(),
    relayRequires: relayRequires ?? this.relayRequires,
    staleSince: staleSince == null ? this.staleSince : staleSince(),
    checkedAt: checkedAt ?? this.checkedAt,
    trouble: trouble == null ? this.trouble : trouble(),
    isChecking: isChecking ?? this.isChecking,
    isRelaunching: isRelaunching ?? this.isRelaunching,
    relaunchError: relaunchError == null ? this.relaunchError : relaunchError(),
    checksUpdates: checksUpdates ?? this.checksUpdates,
  );
}

class DesktopUpdateCard {
  const DesktopUpdateCard({
    required this.title,
    required this.memo,
    this.action,
  });

  final String title;
  final String memo;
  final String? action;
}

DesktopUpdateCard? desktopStaleCard(DesktopUpdate update) => null;

DesktopUpdateCard? desktopUpdateCard(
  DesktopUpdate update, {
  required bool sending,
}) => null;

bool updateNeedsHand(rust.UpdateOffer? offer) => switch (offer?.method) {
  rust.UpdateMethod.systemUpdater ||
  rust.UpdateMethod.download ||
  rust.UpdateMethod.readOnly => true,
  _ => false,
};

enum UpdateAct { check, relaunch, download }

const kRelaunchToUpdate = 'Relaunch to update';
const kCheckForUpdates = 'Check for updates';

typedef UpdateWords = ({String? status, String? label, UpdateAct act});

UpdateWords updateWords(DesktopUpdate update) {
  const check = (label: kCheckForUpdates, act: UpdateAct.check);
  const none = (label: null, act: UpdateAct.check);
  UpdateWords say(
    String? status, [
    ({String? label, UpdateAct act}) next = check,
  ]) => (status: status, label: next.label, act: next.act);

  final unchecked = switch (update) {
    DesktopUpdate(:final staleSince?) =>
      'Couldn\'t check for updates since ${dayOf(staleSince)}',
    DesktopUpdate(trouble: UpdateTrouble.unchecked, :final checkedAt?) =>
      'Couldn\'t check for updates since ${dayOf(_seconds(checkedAt))}',
    DesktopUpdate(trouble: UpdateTrouble.unchecked) =>
      'Couldn\'t check for updates',
    _ => null,
  };
  if (update.isReady) {
    return say('Zafe ${update.ready!.version} is ready', (
      label: kRelaunchToUpdate,
      act: UpdateAct.relaunch,
    ));
  }
  final offer = update.offer;
  if (update.phase == DesktopUpdatePhase.working && offer != null) {
    return say('Downloading Zafe ${offer.version}...', none);
  }
  if (update.isChecking) return say('Checking...', none);
  if (unchecked != null) return say(unchecked);
  if (offer != null) {
    final out = 'Zafe ${offer.version} is out.';
    const download = (label: 'Download', act: UpdateAct.download);
    const again = (label: 'Try again', act: UpdateAct.check);
    return switch (offer.method) {
      rust.UpdateMethod.systemUpdater => say(
        '$out Update with your system updater.',
      ),
      rust.UpdateMethod.download => say(out, download),
      rust.UpdateMethod.readOnly => say(
        '$out Zafe can\'t replace its AppImage in this folder.',
        download,
      ),
      _ => switch (update.trouble) {
        UpdateTrouble.metered => say(
          '$out It waits for a connection that isn\'t metered.',
          (label: 'Download now', act: UpdateAct.check),
        ),
        UpdateTrouble.noSpace => say(
          '$out There isn\'t enough disk space to download it.',
          again,
        ),
        _ => say('$out The download goes on later.', again),
      },
    };
  }
  return say(update.checkedAt == null ? null : 'Up to date');
}

BigInt _seconds(DateTime at) =>
    BigInt.from(at.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond);

class DesktopUpdateNotifier extends Notifier<DesktopUpdate> {
  DateTime? _triedAt;
  Duration _nextTry = kUpdateCheckInterval;
  int _failures = 0;
  bool _busy = false;
  bool? _enabled;
  Future<void>? _ticking;

  UpdateOps get _ops => ref.read(updateOpsProvider);

  @override
  DesktopUpdate build() {
    if (!ref.watch(updateOpsProvider).active) return const DesktopUpdate();
    final timer = Timer.periodic(kUpdateTick, (_) => unawaited(tick()));
    ref.onDispose(timer.cancel);
    ref.listen(vaultProvider.select((v) => v.syncError), (_, _) => _relay());
    ref.listen(proposalsProvider.select((p) => p.error), (_, _) => _relay());
    Future.microtask(_begin);
    return const DesktopUpdate();
  }

  Future<void> _begin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final checked = prefs.getInt(kDesktopUpdateCheckedKey);
      if (!ref.mounted) return;
      if (checked != null) {
        state = state.copyWith(
          checkedAt: DateTime.fromMillisecondsSinceEpoch(checked),
        );
      }
    } catch (e) {
      debugPrint('desktop update: ${describeError(e)}');
    }
    await tick();
  }

  Future<void> tick() => _ticking ??= _tick().whenComplete(() {
    _ticking = null;
  });

  Future<void> _tick() async {
    if (!ref.mounted || state.isRelaunching) return;
    await _seeInstalled();
    if (ref.mounted && _isDue) await check();
  }

  bool get _isDue {
    final tried = _triedAt;
    if (tried == null) return true;
    final since = _ops.now().difference(tried);
    return since.isNegative || since >= _nextTry;
  }

  void _relay() {
    final failure = homeSyncFailure(
      syncError: ref.read(vaultProvider).syncError,
      relayError: ref.read(proposalsProvider).error,
    );
    final requires = failure?.kind == SyncFailureKind.updateRequired;
    if (requires == state.relayRequires) return;
    state = state.copyWith(relayRequires: requires);
    if (requires) unawaited(check());
  }

  Future<BigInt> _seen() async {
    final prefs = await SharedPreferences.getInstance();
    return BigInt.from(prefs.getInt(kDesktopUpdateSequenceKey) ?? 0);
  }

  Future<void> _remember(BigInt sequence) async {
    final prefs = await SharedPreferences.getInstance();
    if (BigInt.from(prefs.getInt(kDesktopUpdateSequenceKey) ?? 0) < sequence) {
      await prefs.setInt(kDesktopUpdateSequenceKey, sequence.toInt());
    }
  }

  Future<void> _seeInstalled() async {
    try {
      final release = await _ops.installed();
      if (!ref.mounted || state.isRelaunching) return;
      if (release != null) {
        if (state.ready?.version == release.version) return;
        state = state.copyWith(
          phase: DesktopUpdatePhase.ready,
          ready: () => ReadyUpdate(version: release.version, isInPlace: true),
          relaunchError: () => null,
        );
      } else if (state.ready?.isInstalled ?? false) {
        _forgetReady();
      }
    } catch (e) {
      debugPrint('installed version: ${describeError(e)}');
    }
  }

  void _forgetReady() => state = state.copyWith(
    phase: state.offer == null
        ? DesktopUpdatePhase.idle
        : DesktopUpdatePhase.available,
    ready: () => null,
    relaunchError: () => null,
  );

  void _tryAgain(Duration after) {
    _triedAt = _ops.now();
    _nextTry = after;
  }

  void _failed(UpdateTrouble trouble) {
    final step = _failures < _tryAgainAfter.length
        ? _failures
        : _tryAgainAfter.length - 1;
    _failures++;
    _tryAgain(
      trouble == UpdateTrouble.noSpace
          ? kUpdateCheckInterval
          : _tryAgainAfter[step],
    );
    state = state.copyWith(trouble: () => trouble);
  }

  Future<void> check({bool byHand = false}) async {
    if (!_ops.active || _busy || state.isRelaunching) return;
    _busy = true;
    try {
      _enabled ??= await _ops.enabled();
      if (_enabled != true) {
        _tryAgain(kUpdateCheckInterval);
        return;
      }
      state = state.copyWith(checksUpdates: true, isChecking: true);
      if (!await _look()) return;
      await _stage(byHand: byHand);
    } finally {
      _busy = false;
      if (ref.mounted) state = state.copyWith(isChecking: false);
    }
  }

  Future<bool> _look() async {
    try {
      final result = await _ops.check(await _seen());
      await _remember(result.sequence);
      if (!ref.mounted) return false;
      final now = _ops.now();
      final offer = result.offer;
      final keepsReady =
          state.isReady &&
          (state.ready!.isInPlace ||
              result.staleSince == null &&
                  offer?.version == state.ready!.version);
      state = state.copyWith(
        phase: keepsReady
            ? DesktopUpdatePhase.ready
            : offer == null
            ? DesktopUpdatePhase.idle
            : DesktopUpdatePhase.available,
        offer: () => offer,
        ready: keepsReady ? null : () => null,
        staleSince: () => result.staleSince,
        checkedAt: result.staleSince == null ? now : null,
        trouble: () => null,
        isChecking: false,
      );
      _tryAgain(kUpdateCheckInterval);
      if (result.staleSince == null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          kDesktopUpdateCheckedKey,
          now.millisecondsSinceEpoch,
        );
      }
      if (offer == null) await _ops.tidy();
      return ref.mounted;
    } catch (e) {
      debugPrint('desktop update check: ${describeError(e)}');
      if (ref.mounted) _failed(UpdateTrouble.unchecked);
      return false;
    }
  }

  Future<void> _stage({required bool byHand}) async {
    final offer = state.offer;
    if (offer == null || state.staleSince != null) {
      _failures = 0;
      return;
    }
    if (updateNeedsHand(offer)) {
      _failures = 0;
      return;
    }
    if (state.isReady && state.ready!.version == offer.version) {
      _failures = 0;
      return;
    }
    try {
      if (!byHand && !state.mandatory && await _ops.isMetered() == true) {
        if (!ref.mounted) return;
        _tryAgain(kMeteredWait);
        state = state.copyWith(trouble: () => UpdateTrouble.metered);
        return;
      }
      if (!ref.mounted) return;
      if (!state.isReady) {
        state = state.copyWith(phase: DesktopUpdatePhase.working);
      }
      final staged = await _ops.stage(await _seen());
      await _remember(staged.sequence);
      if (!ref.mounted) return;
      _failures = 0;
      state = state.copyWith(
        phase: DesktopUpdatePhase.ready,
        ready: () => ReadyUpdate(
          version: staged.version,
          sha256: staged.sha256,
          isInPlace: offer.method == rust.UpdateMethod.appImage,
        ),
        trouble: () => null,
        relaunchError: () => null,
      );
    } catch (e) {
      debugPrint('desktop update download: ${describeError(e)}');
      if (!ref.mounted) return;
      if (!state.isReady) {
        state = state.copyWith(phase: DesktopUpdatePhase.available);
      }
      _failed(
        e is ZafeError && e.kind == ZafeErrorKind.diskFull
            ? UpdateTrouble.noSpace
            : UpdateTrouble.interrupted,
      );
    }
  }

  Future<void> act() => check(byHand: true);

  Future<void> openDownload() async {
    final notes = state.offer?.notes;
    if (notes == null) return;
    final uri = Uri.tryParse(notes);
    if (uri == null || uri.scheme != 'https') return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> relaunch(RelaunchWait? Function() waits) async {
    final ready = state.ready;
    if (!state.isReady ||
        ready == null ||
        state.isRelaunching ||
        waits() != null) {
      return;
    }
    state = state.copyWith(isRelaunching: true, relaunchError: () => null);
    var closes = false;
    String? error;
    try {
      closes = ready.isInstalled
          ? await _openInstalled(waits)
          : await _apply(ready.sha256!, waits);
    } catch (e) {
      debugPrint('relaunch to update: ${describeError(e)}');
      error = 'Couldn\'t update. Try again.';
    }
    if (closes || !ref.mounted) return;
    state = state.copyWith(isRelaunching: false, relaunchError: () => error);
    if (!state.isReady) unawaited(check(byHand: true));
  }

  Future<bool> _openInstalled(RelaunchWait? Function() waits) async {
    final release = await _ops.installed();
    if (release == null) {
      if (ref.mounted) _forgetReady();
      return false;
    }
    return _open(release.program, waits);
  }

  Future<bool> _apply(String sha256, RelaunchWait? Function() waits) async {
    final applied = await _ops.apply(await _seen(), sha256);
    switch (applied.outcome) {
      case rust.ApplyOutcome.relaunch:
        return _open(applied.program!, waits);
      case rust.ApplyOutcome.installing:
        await _ops.quit();
        return true;
      case rust.ApplyOutcome.declined:
        return false;
      case rust.ApplyOutcome.stageAgain:
        if (ref.mounted) _forgetReady();
        return false;
    }
  }

  Future<bool> _open(String program, RelaunchWait? Function() waits) async {
    if (waits() != null) return false;
    await _ops.openWhenClosed(program);
    await _ops.quit();
    return true;
  }
}

final desktopUpdateProvider =
    NotifierProvider<DesktopUpdateNotifier, DesktopUpdate>(
      DesktopUpdateNotifier.new,
    );
