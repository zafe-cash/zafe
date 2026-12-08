import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config/network_config.dart';
import '../core/errors/sync_failure.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/platform/desktop_window.dart';
import '../core/security/desktop_secrets.dart' show isDesktopOs;
import '../features/signers/keep_seat.dart' show dayOf;
import '../providers/device_lock_provider.dart' show appLockedProvider;
import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/update.dart' as rust;
import 'app_update.dart' show kUpdateCheckInterval;

const kDesktopVersion = String.fromEnvironment('ZAFE_VERSION');

const kDesktopUpdateSequenceKey = 'zafe_desktop_update_sequence';

bool get desktopUpdatesActive =>
    isDesktopOs &&
    kDesktopVersion.isNotEmpty &&
    (kZafeNetwork == 'main' || kZafeNetwork == 'test');

enum DesktopUpdatePhase { idle, available, working, installReady, restartReady }

class DesktopUpdate {
  const DesktopUpdate({
    this.phase = DesktopUpdatePhase.idle,
    this.offer,
    this.error,
    this.relayRequires = false,
    this.installer,
    this.staleSince,
  });

  final DesktopUpdatePhase phase;
  final rust.UpdateOffer? offer;
  final String? error;
  final bool relayRequires;
  final rust.DownloadedInstaller? installer;
  final BigInt? staleSince;

  bool get mandatory => (offer?.mandatory ?? false) || relayRequires;

  DesktopUpdate copyWith({
    DesktopUpdatePhase? phase,
    rust.UpdateOffer? offer,
    String? error,
    bool clearError = false,
    bool? relayRequires,
    rust.DownloadedInstaller? installer,
  }) => DesktopUpdate(
    phase: phase ?? this.phase,
    offer: offer ?? this.offer,
    error: clearError ? null : (error ?? this.error),
    relayRequires: relayRequires ?? this.relayRequires,
    installer: installer ?? this.installer,
    staleSince: staleSince,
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

DesktopUpdateCard? desktopStaleCard(DesktopUpdate update) {
  final since = dayOf(update.staleSince);
  if (since == null) return null;
  return DesktopUpdateCard(
    title: 'Couldn\'t check for updates',
    memo: 'Since $since',
  );
}

DesktopUpdateCard? desktopUpdateCard(
  DesktopUpdate update, {
  required bool sending,
}) {
  final offer = update.offer;
  if (offer == null) return null;
  final title = update.mandatory
      ? 'Update Zafe to ${offer.version}'
      : 'Zafe ${offer.version} is out';
  if (update.phase == DesktopUpdatePhase.restartReady) {
    return DesktopUpdateCard(
      title: 'Update ready',
      memo: sending
          ? 'Restarts after the payment is sent'
          : 'Restart Zafe to finish updating',
      action: sending ? null : 'Restart',
    );
  }
  if (update.phase == DesktopUpdatePhase.installReady) {
    return DesktopUpdateCard(
      title: title,
      memo:
          update.error ??
          (sending
              ? 'Installs after the payment is sent'
              : 'Windows asks to allow the installer, then Zafe restarts'),
      action: sending ? null : 'Install',
    );
  }
  if (update.phase == DesktopUpdatePhase.working) {
    return DesktopUpdateCard(title: title, memo: 'Downloading...');
  }
  final waits =
      update.error ?? (sending ? 'Installs after the payment is sent' : null);
  return switch (offer.method) {
    rust.UpdateMethod.installer => DesktopUpdateCard(
      title: title,
      memo: waits ?? 'Windows asks to allow the installer, then Zafe restarts',
      action: sending ? null : 'Install',
    ),
    rust.UpdateMethod.appImage => DesktopUpdateCard(
      title: title,
      memo: waits ?? 'Replaces this AppImage, then Zafe restarts',
      action: sending ? null : 'Update',
    ),
    rust.UpdateMethod.systemUpdater => DesktopUpdateCard(
      title: title,
      memo: 'Update with your system updater',
    ),
    rust.UpdateMethod.download => DesktopUpdateCard(
      title: title,
      memo: 'Download the new version',
      action: 'Download',
    ),
  };
}

class DesktopUpdateNotifier extends Notifier<DesktopUpdate> {
  DateTime? _checkedAt;
  bool _checking = false;
  bool? _enabled;
  bool _startWhenIdle = false;

  @override
  DesktopUpdate build() {
    if (!desktopUpdatesActive) return const DesktopUpdate();
    final timer = Timer.periodic(
      kUpdateCheckInterval,
      (_) => unawaited(check()),
    );
    ref.onDispose(timer.cancel);
    ref.listen(appLockedProvider, (_, locked) {
      if (!locked) unawaited(check());
    });
    ref.listen(vaultProvider.select((v) => v.syncError), (_, _) => _relay());
    ref.listen(proposalsProvider.select((p) => p.error), (_, _) => _relay());
    ref.listen(
      proposalsProvider.select((p) => p.sends.values.any((s) => s.running)),
      (_, sending) {
        if (!sending &&
            _startWhenIdle &&
            state.phase == DesktopUpdatePhase.installReady) {
          _startWhenIdle = false;
          unawaited(_startInstaller());
        }
      },
    );
    Future.microtask(check);
    return const DesktopUpdate();
  }

  bool get _sending =>
      ref.read(proposalsProvider).sends.values.any((s) => s.running);

  void _relay() {
    final failure = homeSyncFailure(
      syncError: ref.read(vaultProvider).syncError,
      relayError: ref.read(proposalsProvider).error,
    );
    final requires = failure?.kind == SyncFailureKind.updateRequired;
    if (requires == state.relayRequires) return;
    state = state.copyWith(relayRequires: requires);
    if (requires) unawaited(check(force: true));
  }

  Future<int> _seenSequence() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(kDesktopUpdateSequenceKey) ?? 0;
  }

  Future<void> check({bool force = false}) async {
    if (!desktopUpdatesActive || _checking) return;
    if (ref.read(appLockedProvider)) return;
    if (state.phase == DesktopUpdatePhase.working ||
        state.phase == DesktopUpdatePhase.installReady ||
        state.phase == DesktopUpdatePhase.restartReady) {
      return;
    }
    final now = DateTime.now();
    if (!force &&
        _checkedAt != null &&
        now.difference(_checkedAt!) < kUpdateCheckInterval) {
      return;
    }
    _checking = true;
    _checkedAt = now;
    try {
      _enabled ??= await rust.updateChecksEnabled();
      if (_enabled != true) return;
      final seen = await _seenSequence();
      final result = await rust.checkUpdate(
        network: kZafeNetwork,
        currentVersion: kDesktopVersion,
        seenSequence: BigInt.from(seen),
      );
      final sequence = result.sequence.toInt();
      if (sequence > seen) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(kDesktopUpdateSequenceKey, sequence);
      }
      final offer = result.offer;
      state = DesktopUpdate(
        phase: offer == null
            ? DesktopUpdatePhase.idle
            : DesktopUpdatePhase.available,
        offer: offer,
        relayRequires: state.relayRequires,
        staleSince: result.staleSince,
      );
    } catch (e) {
      debugPrint('desktop update check: ${describeError(e)}');
    } finally {
      _checking = false;
    }
  }

  Future<void> act() async {
    final offer = state.offer;
    if (offer == null || state.phase == DesktopUpdatePhase.working) return;
    if (state.phase == DesktopUpdatePhase.restartReady) return restart();
    if (state.phase == DesktopUpdatePhase.installReady) {
      return _startInstaller();
    }
    switch (offer.method) {
      case rust.UpdateMethod.download:
        await openDownload();
      case rust.UpdateMethod.systemUpdater:
        return;
      case rust.UpdateMethod.installer || rust.UpdateMethod.appImage:
        await _install(offer);
    }
  }

  Future<void> openDownload() async {
    final notes = state.offer?.notes;
    if (notes == null) return;
    final uri = Uri.tryParse(notes);
    if (uri == null || uri.scheme != 'https') return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _install(rust.UpdateOffer offer) async {
    if (_sending) return;
    state = state.copyWith(phase: DesktopUpdatePhase.working, clearError: true);
    try {
      final seen = BigInt.from(await _seenSequence());
      if (offer.method == rust.UpdateMethod.installer) {
        final installer = await rust.downloadInstaller(
          network: kZafeNetwork,
          currentVersion: kDesktopVersion,
          seenSequence: seen,
        );
        state = state.copyWith(
          phase: DesktopUpdatePhase.installReady,
          installer: installer,
        );
        await _startInstaller();
      } else {
        await rust.replaceAppImage(
          network: kZafeNetwork,
          currentVersion: kDesktopVersion,
          seenSequence: seen,
        );
        state = state.copyWith(phase: DesktopUpdatePhase.restartReady);
      }
    } catch (e) {
      state = state.copyWith(
        phase: DesktopUpdatePhase.available,
        error: zafeErrorMessage(
          e,
          fallback: 'The update didn\'t finish. Try again.',
        ),
      );
    }
  }

  Future<void> _startInstaller() async {
    final installer = state.installer;
    if (installer == null) return;
    if (_sending) {
      _startWhenIdle = true;
      return;
    }
    try {
      final started = await rust.startInstaller(
        path: installer.path,
        sha256: installer.sha256,
      );
      if (started) {
        await DesktopWindow.instance.quit();
      } else {
        state = state.copyWith(
          error: 'Windows didn\'t allow the installer. Try again.',
        );
      }
    } catch (e) {
      state = DesktopUpdate(
        phase: DesktopUpdatePhase.available,
        offer: state.offer,
        relayRequires: state.relayRequires,
        error: zafeErrorMessage(
          e,
          fallback: 'The installer didn\'t start. Try again.',
        ),
      );
    }
  }

  Future<void> restart() async {
    if (_sending) return;
    final image = Platform.environment['APPIMAGE'];
    if (image == null || image.isEmpty) return;
    await Process.start('/bin/sh', [
      '-c',
      'while kill -0 "\$1" 2>/dev/null; do sleep 0.2; done; exec "\$0"',
      image,
      '$pid',
    ], mode: ProcessStartMode.detached);
    await DesktopWindow.instance.quit();
  }
}

final desktopUpdateProvider =
    NotifierProvider<DesktopUpdateNotifier, DesktopUpdate>(
      DesktopUpdateNotifier.new,
    );
