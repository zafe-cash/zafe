import '../rust/api/members.dart' as members_api;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/async/coalesced_run.dart';
import '../core/config/endpoints.dart';
import '../core/config/network_config.dart';
import '../core/diagnostics/crash_log.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/network/tor_setting.dart' show kUseTorKey;
import '../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import 'server_down_provider.dart';
import 'tor_provider.dart';
import '../core/storage/vault_summaries.dart';
import '../core/storage/my_name.dart';
import '../core/storage/payment_tries.dart';
import '../core/storage/zafe_paths.dart';
import '../core/storage/join_invite.dart';
import '../core/storage/member_names.dart';
import '../core/storage/stored_invite.dart';
import '../core/formatting/member_label.dart';
import '../core/storage/zafe_secure_store.dart';
import '../features/link/handled_drafts.dart' show handledDraftsKey;
import '../features/link/link_records.dart' show LinkRecords;
import '../notifications/notices.dart'
    show VaultFacts, joinFacts, madeFacts, setupFacts;
import '../notifications/seen.dart';
import '../notifications/vault_watch.dart'
    show forgetNotices, reregisterPush, tellVault;
import '../rust/api/vault.dart' as rust;
import '../rust/api/linked.dart' as linked_api;
import '../rust/api/link.dart' as link_api;
import '../rust/api/vault_ops.dart' as ops;
import '../core/security/app_lock.dart';
import '../core/security/desktop_secrets.dart' show thisDevice;
import '../services/relaunch_guard.dart';
import 'device_lock_provider.dart' show kAppLockKey;
import 'endpoints_provider.dart';
import 'last_seen_provider.dart';
import 'payment_sounds_provider.dart' show kPaymentSoundsKey;
import 'privacy_mode_provider.dart' show kPrivacyModeKey;
import 'server_failover_provider.dart';
import 'setup_step.dart';
import 'setup_wait.dart';
import 'app_notices_provider.dart';
import 'vault_reads.dart' show sayMyName;
import 'theme_mode_provider.dart' show kThemeModeKey, themeModeFromName;

const kActiveVaultKey = 'zafe_active_vault';
const kLastUsedVaultKey = 'zafe_last_used_vault';

String? vaultToOpen(
  List<StoredVault> vaults, {
  required String? saved,
  required String? lastUsed,
}) {
  StoredVault? withId(String? id) =>
      vaults.where((v) => v.id == id).firstOrNull;
  final before = withId(saved);
  final isWaiting = before != null && !before.usable;
  if (before != null && !isWaiting) return before.id;
  final last = withId(lastUsed);
  if (last != null && last.usable) return last.id;
  return (vaults.where((v) => v.usable).firstOrNull ??
          before ??
          vaults.firstOrNull)
      ?.id;
}

class VaultBootstrap {
  const VaultBootstrap({
    this.vaults = const [],
    this.activeId,
    this.privacyMode = false,
    this.themeMode = ThemeMode.system,
    this.appLock = AppLockDelay.standard,
    this.endpoints = ZafeEndpoints.defaults,
    this.useTor = false,
    this.paymentSounds = true,
  });
  final List<StoredVault> vaults;
  final String? activeId;
  final bool privacyMode;
  final ThemeMode themeMode;
  final AppLockDelay appLock;
  final ZafeEndpoints endpoints;

  final bool useTor;

  final bool paymentSounds;

  static Future<VaultBootstrap> load() async {
    final store = ZafeSecureStore.instance;
    final prefs = await SharedPreferences.getInstance();
    final List<StoredVault> vaults;
    try {
      vaults = await store.readAll();
    } catch (e, st) {
      Error.throwWithStackTrace(KeysUnreadable(e), st);
    }
    final saved = prefs.getString(kActiveVaultKey);
    final activeId = vaultToOpen(
      vaults,
      saved: saved,
      lastUsed: prefs.getString(kLastUsedVaultKey),
    );
    if (activeId != null && activeId != saved) {
      await prefs.setString(kActiveVaultKey, activeId);
    }
    return VaultBootstrap(
      vaults: vaults,
      activeId: activeId,
      privacyMode: prefs.getBool(kPrivacyModeKey) ?? false,
      themeMode: themeModeFromName(prefs.getString(kThemeModeKey)),
      appLock: AppLockDelay.fromName(prefs.getString(kAppLockKey)),
      endpoints: ZafeEndpoints.fromPrefs(prefs),
      useTor: prefs.getBool(kUseTorKey) ?? false,
      paymentSounds: prefs.getBool(kPaymentSoundsKey) ?? true,
    );
  }
}

final vaultBootstrapProvider = Provider<VaultBootstrap>(
  (ref) => const VaultBootstrap(),
);

final _vaultKeys = Expando<String>();

String _keyOf(
  String id,
  Uint8List? bytes,
  rust.VaultSummary? Function() summary,
) {
  if (bytes == null) return id;
  if (_vaultKeys[bytes] case final known?) return known;
  String? now;
  try {
    now = summary()?.vaultId;
  } catch (_) {}
  return _vaultKeys[bytes] = now == null || now == id ? id : '$id/$now';
}

String? vaultKeyIn(List<StoredVault> vaults, String id) {
  final v = vaults.where((v) => v.id == id).firstOrNull;
  return v == null
      ? null
      : _keyOf(id, v.material ?? v.view, () => storedSummary(v));
}

class KeysWait {
  const KeysWait({
    required this.vaultId,
    this.waitingFor = const [],
    this.wrong = const [],
    this.mayExist = false,
    this.isGone = false,
    this.problem,
  });

  final String vaultId;
  final List<String> waitingFor;
  final List<String> wrong;
  final bool mayExist;
  final bool isGone;
  final Object? problem;
}

const kUnnamedVault = 'Vault';
const kManageVaults = 'Manage vaults';

AppNotice alreadyHereNotice(String name) => AppNotice(
  id: 'already-here',
  title: '"$name" is already on $thisDevice',
  body:
      'This invite is for a new signer. If you were replaced and invited back, '
      'remove the vault in Manage vaults, then open the invite again.',
);

enum SetupLeft { gone, mayExist, finished, unsaved, unchecked, changed }

class UnfinishedHere implements Exception {
  const UnfinishedHere(this.vaultId);
  final String vaultId;

  @override
  String toString() => 'this device has an unfinished setup of this vault';
}

typedef UnlinkedAll = ({int left, bool isListed});

class VaultState {
  const VaultState({
    this.vaults = const [],
    this.lastUsedId,
    this.waits = const {},
    this.keysWait,
    this.activeId,
    this.returnTo,
    this.membership,
    this.balances = const {},
    this.syncing = false,
    this.syncError,
    this.syncedAt = const {},
    this.firstSync = false,
  });

  final List<StoredVault> vaults;

  final String? lastUsedId;

  final Map<String, SetupWait> waits;

  final KeysWait? keysWait;

  final String? activeId;

  final String? returnTo;

  final rust.SetupProgress? membership;

  final Map<String, ops.Balance> balances;
  final bool syncing;

  final Object? syncError;

  final Map<String, DateTime> syncedAt;

  final bool firstSync;

  StoredVault? get active {
    for (final v in vaults) {
      if (v.id == activeId) return v;
    }
    return null;
  }

  Uint8List? get identity => active?.identity;
  String? get invite => active?.invite;
  Uint8List? get material => active?.material;

  Uint8List? get view => active?.linked ?? false ? active!.view : null;

  bool get isLinked => view != null;

  ops.VaultSource? get source => material != null
      ? ops.VaultSource(
          kind: ops.VaultSourceKind.member,
          seeds: identity!,
          bytes: material!,
        )
      : view != null
      ? ops.VaultSource(
          kind: ops.VaultSourceKind.linked,
          seeds: identity!,
          bytes: view!,
        )
      : null;

  bool get canSign => material != null;
  ops.Balance? get balance => activeId == null ? null : balances[activeId];

  bool get hasVault => material != null || view != null;
  bool get isSettingUp => !hasVault && invite != null;

  String get landing => hasVault
      ? '/home'
      : isSettingUp
      ? '/setup'
      : '/welcome';

  bool get isAdding => returnTo != null;

  StoredVault? get wayBack {
    final others = vaults.where((v) => v.id != activeId);
    return others.where((v) => v.usable && v.id == lastUsedId).firstOrNull ??
        others.where((v) => v.usable).firstOrNull;
  }

  List<StoredVault> get waitingElsewhere => [
    for (final v in vaults)
      if (v.id != activeId &&
          (!v.usable || waits[v.id]?.stage == SetupStage.ready))
        v,
  ];

  String? get vaultKey => switch (activeId) {
    final id? => _keyOf(id, material ?? view, () => summary),
    null => null,
  };

  bool get isJoiningChange => isJoinInvite(invite);

  rust.InviteInfo? get inviteInfo => invite == null || isJoiningChange
      ? null
      : rust.parseInvite(invite: invite!);
  rust.VaultSummary? get summary => material != null
      ? rust.vaultSummary(material: material!)
      : view != null
      ? linked_api.linkedVaultSummary(view: view!)
      : null;
  String? get myKeyHex => view != null
      ? linked_api.linkedVaultInfo(view: view!).ownerHex
      : identity == null
      ? null
      : rust.identityPublicKey(seeds: identity!);

  VaultState copyWith({
    List<StoredVault>? stored,
    String? lastUsedId,
    Map<String, SetupWait>? waits,
    KeysWait? keysWait,
    bool clearKeysWait = false,
    String? activeId,
    bool clearActive = false,
    String? returnTo,
    bool clearReturnTo = false,
    rust.SetupProgress? membership,
    bool clearMembership = false,
    Map<String, ops.Balance>? balances,
    bool? syncing,
    Object? syncError,
    bool clearSyncError = false,
    Map<String, DateTime>? syncedAt,
    bool? firstSync,
  }) => VaultState(
    vaults: stored ?? vaults,
    lastUsedId: lastUsedId ?? this.lastUsedId,
    waits: waits ?? this.waits,
    keysWait: clearKeysWait ? null : (keysWait ?? this.keysWait),
    activeId: clearActive ? null : (activeId ?? this.activeId),
    returnTo: clearReturnTo ? null : (returnTo ?? this.returnTo),
    membership: clearMembership ? null : (membership ?? this.membership),
    balances: balances ?? this.balances,
    syncing: syncing ?? this.syncing,
    syncError: clearSyncError ? null : (syncError ?? this.syncError),
    syncedAt: syncedAt ?? this.syncedAt,
    firstSync: firstSync ?? this.firstSync,
  );
}

const _syncTimeout = Duration(minutes: 6);

const _slowSync = Duration(seconds: 45);

class VaultNotifier extends Notifier<VaultState> {
  final _store = ZafeSecureStore.instance;

  ZafeEndpoints get _endpoints => ref.read(endpointsProvider);

  @override
  VaultState build() {
    final boot = ref.watch(vaultBootstrapProvider);
    return VaultState(
      vaults: boot.vaults,
      activeId: boot.activeId,
      lastUsedId: boot.activeId,
    );
  }

  final _keysTurn = <String, Future<void>>{};

  final _deleted = <String>{};

  Future<T> _inKeysTurn<T>(String id, Future<T> Function() act) {
    final done = (_keysTurn[id] ?? Future.value()).then((_) => act());
    _keysTurn[id] = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<rust.KeysProgress?> _keysStep(String id) => _inKeysTurn(id, () async {
    final v = await _store.read(id);
    final step = await stepKeys(v);
    if (step?.material case final material?) await _keepKeys(v, material);
    return step;
  });

  Future<void> _keepKeys(StoredVault v, List<int> material) async {
    if (_deleted.contains(v.id)) return;
    _store.expectMaterial(v.id);
    await _store.change((keys) async {
      if (_deleted.contains(v.id)) return;
      final isKept = await keys.writeMaterial(
        v.id,
        material,
        over: null,
        identity: v.identity,
      );
      if (!isKept) return;
      await _store.forgetSetupCreateToken(v.id);
      await JoinWords.write(v.id, null);
      await rust.forgetSetup(
        stateDir: await (await ZafePaths.get()).stateDir(v.id),
      );
      if (state.activeId != v.id) {
        state = state.copyWith(stored: await _store.readAll());
      }
    });
  }

  Future<void> _note(String id, SetupWait wait) async {
    final v = _vaultOf(id);
    final before = state.waits[id];
    if (v == null || (before?.isSameAs(wait) ?? false)) return;
    state = state.copyWith(waits: {...state.waits, id: wait});
    if (v.usable && !wait.asks) return;
    await VaultSummaries.write(id, actionable: wait.asks ? 1 : 0);
  }

  Future<SetupWait> _waitOf(
    String id, {
    List<String> missing = const [],
    List<String> wrong = const [],
  }) async {
    final names = SignerNames(local: await MemberNames.read(id));
    List<String> labels(List<String> keys) => [
      for (final key in keys) memberLabel(key, names: names),
    ];
    return SetupWait(missing: labels(missing), wrong: labels(wrong));
  }

  Future<SetupWait> _waitBeforeWords(
    StoredVault v,
    rust.SetupProgress progress,
  ) async {
    if (progress.safetyNumber != null) {
      return const SetupWait(stage: SetupStage.words);
    }
    if (progress.sealed) return _waitOf(v.id, missing: progress.waitingFor);
    return SetupWait(
      joined: (
        progress.members.length,
        rust.parseInvite(invite: v.invite!).members,
      ),
    );
  }

  Future<void> _reload({String? activeId, bool clearActive = false}) async {
    final vaults = await _store.readAll();
    state = state.copyWith(
      stored: vaults,
      activeId: activeId,
      clearActive: clearActive,
      clearMembership: true,
      clearKeysWait: true,
      clearSyncError: true,
    );
    final id = state.activeId;
    final isUsed = state.active?.usable ?? false;
    if (isUsed) {
      state = state.copyWith(
        lastUsedId: id,
        waits: {...state.waits}..remove(id),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    if (isUsed) await prefs.setString(kLastUsedVaultKey, id!);
    id == null
        ? await prefs.remove(kActiveVaultKey)
        : await prefs.setString(kActiveVaultKey, id);
  }

  void _show(String id, List<StoredVault> vaults) {
    if (vaultKeyIn(vaults, id) == vaultKeyIn(state.vaults, id)) {
      state = state.copyWith(stored: vaults);
      return;
    }
    _dirty = true;
    state = state.copyWith(
      stored: vaults,
      balances: {...state.balances}..remove(id),
      syncedAt: {...state.syncedAt}..remove(id),
      clearSyncError: true,
    );
  }

  Uint8List? _materialOf(String id) =>
      state.vaults.where((v) => v.id == id).firstOrNull?.material;

  Future<bool> replaceMaterial(
    String id,
    List<int> material, {
    required List<int>? madeFrom,
  }) async {
    final isReplaced = await _store.change((keys) async {
      if (_deleted.contains(id)) return false;
      final old = (await keys.read(id)).material;
      final isNews = listEquals(old, madeFrom);
      if (isNews && old != null && await _store.readMovedFrom(id) == null) {
        await _store.writeMovedFrom(id, old);
      }
      final isWritten =
          isNews && await keys.writeMaterial(id, material, over: madeFrom);
      _show(id, await keys.readAll());
      return isWritten;
    });
    if (isReplaced) unawaited(retryReadersMoved(id));
    return isReplaced;
  }

  Future<void> _forgetMovedFrom(String id, Uint8List? toldOf) =>
      _store.change((_) async {
        if (listEquals(_materialOf(id), toldOf)) {
          await _store.writeMovedFrom(id, null);
        }
      });

  Future<void> retryReadersMoved(String id, {bool linked = true}) async {
    final from = await _store.readMovedFrom(id);
    if (from == null) return;
    final v = state.vaults.where((v) => v.id == id).firstOrNull;
    final seeds = v?.identity;
    final material = v?.material;
    if (seeds == null || material == null || !linked) {
      await _forgetMovedFrom(id, material);
      return;
    }
    try {
      await link_api.notifyReadersMoved(
        stateDir: await (await ZafePaths.get()).stateDir(id),
        seeds: seeds,
        oldMaterial: from,
        newMaterial: material,
      );
      await _forgetMovedFrom(id, material);
    } catch (e) {
      debugPrint(
        'linked computers not told of the move yet: ${describeError(e)}',
      );
    }
  }

  Future<void> unlinkComputer(String id, String reader) async {
    final vault = state.vaults.where((v) => v.id == id).firstOrNull;
    final seeds = vault?.identity;
    final material = vault?.material;
    if (seeds == null || material == null) return;
    final stateDir = await (await ZafePaths.get()).stateDir(id);
    Future<void> unlinkFrom(Uint8List material) => link_api.unlinkComputer(
      stateDir: stateDir,
      seeds: seeds,
      material: material,
      readerHex: reader,
    );
    final before = await _store.readMovedFrom(id);
    await unlinkFrom(material);
    if (before == null) return;
    try {
      await unlinkFrom(before);
    } catch (e) {
      debugPrint('unlinking where the vault was: ${describeError(e)}');
    }
  }

  Future<UnlinkedAll> unlinkEveryComputer(
    String id, {
    Duration limit = const Duration(seconds: 20),
  }) async {
    final vault = state.vaults.where((v) => v.id == id).firstOrNull;
    final seeds = vault?.identity;
    final material = vault?.material;
    if (seeds == null || material == null) return (left: 0, isListed: true);
    var isOver = false;
    var isListed = false;
    final left = {
      for (final r in await LinkRecords.read(id))
        if (r.linked) r.reader,
    };

    Future<void> each() async {
      for (final record in await LinkRecords.read(id)) {
        if (isOver) return;
        try {
          await unlinkComputer(id, record.reader);
          if (isOver) return;
          await LinkRecords.drop(id, record.reader);
          left.remove(record.reader);
        } catch (e) {
          debugPrint('unlinking a computer failed: ${describeError(e)}');
        }
      }
      if (isOver) return;
      final listed = await link_api.linkedComputers(
        seeds: seeds,
        material: material,
      );
      if (isOver) return;
      final unknown = [
        for (final c in listed)
          if (!c.revoked && !left.contains(c.readerHex)) c.readerHex,
      ];
      left.addAll(unknown);
      isListed = true;
      for (final reader in unknown) {
        if (isOver) return;
        try {
          await unlinkComputer(id, reader);
          left.remove(reader);
        } catch (e) {
          debugPrint('unlinking an unknown computer: ${describeError(e)}');
        }
      }
    }

    try {
      await each().timeout(limit);
    } catch (e) {
      debugPrint('not every computer unlinked: ${describeError(e)}');
    } finally {
      isOver = true;
    }
    return (left: left.length, isListed: isListed);
  }

  Future<void> replaceView(String id, List<int> view) async {
    final identity = state.vaults
        .where((v) => v.id == id)
        .firstOrNull
        ?.identity;
    if (identity == null) return;
    await _store.change((keys) async {
      final now = await keys.read(id);
      if (!now.linked || !listEquals(now.identity, identity)) return;
      await keys.addLinked(id: id, identity: identity, view: view);
      _show(id, await keys.readAll());
    });
  }

  Future<void> switchTo(String id) async {
    if (id == state.activeId && !state.isAdding) return;
    state = state.copyWith(clearReturnTo: true);
    await _reload(activeId: id);
    unawaited(sync());
  }

  String get landing => state.landing;

  Future<void> showVault(String id) async {
    state = state.copyWith(clearReturnTo: true);
    await _reload(activeId: id);
    if (state.hasVault) unawaited(sync());
  }

  void beginAddVault() {
    final current = state.activeId;
    if (current == null) return;
    state = state.copyWith(
      returnTo: current,
      clearActive: true,
      clearMembership: true,
    );
  }

  Future<void> cancelAddVault() async {
    final back = state.returnTo;
    if (back == null) return;
    state = state.copyWith(clearReturnTo: true);
    await _reload(activeId: back);
  }

  Future<void> createVault({
    required String name,
    required int threshold,
    required int members,
    int expiryDays = 7,
    String myName = '',
    String? relayUrl,
    String? createToken,
    rust.SpendingPolicy? policy,
  }) => ref.read(relaunchGuardProvider).hold(RelaunchWait.settingUp, () async {
    final id = rust.generateIdentity();
    final token = createToken?.trim();
    final invite = await rust.createVault(
      relayUrl: relayUrl ?? _endpoints.relayUrl,
      seeds: id.seeds,
      name: name,
      terms: rust.VaultTerms(
        networkName: kZafeNetwork,
        threshold: threshold,
        members: members,
        expiryDays: expiryDays,
        policy: policy,
      ),
      createToken: token == null || token.isEmpty ? null : token,
    );
    final vaultId = rust.parseInvite(invite: invite).vaultId;
    await _store.add(
      id: vaultId,
      identity: id.seeds,
      invite: invite,
      createToken: token == null || token.isEmpty ? null : token,
    );
    await MyName.setPending(vaultId, myName);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(expiryDaysKey(vaultId), expiryDays);
    state = state.copyWith(clearReturnTo: true);
    await _reload(activeId: vaultId);
  });

  Future<void> renewInvite() async {
    final seeds = state.identity, invite = state.invite;
    if (seeds == null || invite == null) return;
    final creator =
        state.inviteInfo?.creatorHex == rust.identityPublicKey(seeds: seeds);
    if (!creator || (state.membership?.sealed ?? false)) return;
    try {
      await rust.renewInvite(seeds: seeds, invite: invite);
    } catch (e) {
      debugPrint('renewing the invite failed: $e');
    }
  }

  StoredVault? _vaultOf(String id) =>
      state.vaults.where((v) => v.id == id).firstOrNull;

  rust.InviteInfo? _createdHere(StoredVault v) {
    final seeds = v.identity, invite = v.invite;
    if (seeds == null || invite == null || isJoinInvite(invite)) return null;
    try {
      final info = rust.parseInvite(invite: invite);
      return info.creatorHex == rust.identityPublicKey(seeds: seeds)
          ? info
          : null;
    } catch (_) {
      return null;
    }
  }

  bool createdSetup(String id) {
    final v = _vaultOf(id);
    return v != null && !v.usable && _createdHere(v) != null;
  }

  bool isSetup(String id) {
    final v = _vaultOf(id);
    return v != null &&
        v.identity != null &&
        v.invite != null &&
        !v.usable &&
        !isJoinInvite(v.invite);
  }

  rust.InviteInfo? setupTerms(String id) {
    final v = _vaultOf(id);
    if (v == null || !isSetup(id)) return null;
    try {
      return rust.parseInvite(invite: v.invite!);
    } catch (_) {
      return null;
    }
  }

  bool isUnsaved(String id) => _store.awaitsMaterial(id);

  Future<KeyStage?> keyStage(String id) =>
      _store.change((keys) => keys.stageOf(id));

  Future<SetupLeft> abandonSetup(String id) async =>
      (await cancelSetup(id, startAgain: false)).left;

  Future<({bool creator, bool deleted, SetupLeft left})> cancelSetup(
    String id, {
    bool startAgain = true,
  }) async {
    final v = _vaultOf(id);
    if (v == null) {
      return (creator: false, deleted: true, left: SetupLeft.gone);
    }
    final info = _createdHere(v);
    final creator = info != null;
    _leaving.add(id);
    try {
      if (await _whyKept(id) != null) {
        await _keysTurn[id];
        return (creator: creator, deleted: false, left: (await _whyKept(id))!);
      }
      final words = await JoinWords.read(id);
      SetupLeft? left;
      try {
        await JoinWords.write(id, null);
        await _keysTurn[id];
        left = await _whyKept(id);
        if (left != null) return (creator: creator, deleted: false, left: left);
        var deleted = true;
        if (info != null) {
          if (startAgain) await _prefillFrom(id, info);
          try {
            deleted = await rust.cancelSetup(
              seeds: v.identity!,
              invite: v.invite!,
            );
          } catch (_) {
            deleted = false;
          }
        }
        left = await removeVault(
          id,
          told: ToldOfKey(KeyStage.unfinished, identity: v.identity),
        );
        return (creator: creator, deleted: deleted, left: left);
      } finally {
        if (left != SetupLeft.gone && left != SetupLeft.finished) {
          await JoinWords.write(id, words);
        }
      }
    } finally {
      _leaving.remove(id);
    }
  }

  Future<SetupLeft?> _whyKept(String id) async => switch (await keyStage(id)) {
    KeyStage.finished => SetupLeft.finished,
    KeyStage.unsaved => SetupLeft.unsaved,
    KeyStage.mayExist => SetupLeft.mayExist,
    KeyStage.unfinished || KeyStage.linked || null => null,
  };

  Future<void> _prefillFrom(String id, rust.InviteInfo info) async {
    final prefs = await SharedPreferences.getInstance();
    ref
        .read(createPrefillProvider.notifier)
        .set(
          CreatePrefill(
            name: info.name,
            threshold: info.threshold,
            members: info.members,
            expiryDays: prefs.getInt(expiryDaysKey(id)) ?? 7,
            relayUrl: info.relayUrl,
            createToken: await _store.setupCreateToken(id),
            policy: info.policy,
          ),
        );
  }

  static const _lastLook = Duration(seconds: 20);

  Future<SetupLeft> deleteSetup(String id, {bool unchecked = false}) async {
    final identity = _vaultOf(id)?.identity;
    _leaving.add(id);
    try {
      if (!unchecked && !await _isLookedAt(id)) {
        final why = await _whyKept(id);
        return why == null || why == SetupLeft.mayExist
            ? SetupLeft.unchecked
            : why;
      }
      return await removeVault(
        id,
        told: ToldOfKey(KeyStage.mayExist, identity: identity),
      );
    } finally {
      _leaving.remove(id);
    }
  }

  Future<bool> _isLookedAt(String id) async {
    try {
      final step = await _keysStep(id).timeout(_lastLook);
      return step != null || (await _store.read(id)).usable;
    } catch (e) {
      debugPrint('last look at the setup: ${describeError(e)}');
      return e is ZafeError &&
          (e.kind == ZafeErrorKind.vaultNotOnRelay ||
              e.kind == ZafeErrorKind.verification);
    }
  }

  bool _looking = false;

  Future<void> lookAtWaiting() async {
    if (_looking) return;
    _looking = true;
    try {
      for (final v in state.vaults) {
        if (v.usable || v.id == state.activeId) continue;
        try {
          isJoinInvite(v.invite) ? await _lookAtJoin(v) : await _lookAtSetup(v);
        } catch (e) {
          if (e is ZafeError && e.kind == ZafeErrorKind.vaultNotOnRelay) {
            await _note(v.id, const SetupWait(stage: SetupStage.gone));
          }
          debugPrint('an unfinished setup: ${describeError(e)}');
        }
      }
    } finally {
      _looking = false;
    }
  }

  void _tell(String id, VaultFacts facts) => unawaited(
    tellVault(id, facts).then<void>(
      (_) {},
      onError: (Object e) => debugPrint('telling: ${describeError(e)}'),
    ),
  );

  bool _isElsewhere(String id) =>
      state.activeId != id && _vaultOf(id) != null && !_leaving.contains(id);

  Future<void> _lookAtSetup(StoredVault v) async {
    final name = nameInInvite(v.invite) ?? kUnnamedVault;
    if (!await hasConfirmedWords(v.id)) {
      final progress = await stepSetup(
        vaultId: v.id,
        seeds: v.identity!,
        invite: v.invite!,
      );
      if (!_isElsewhere(v.id) || await hasConfirmedWords(v.id)) return;
      await _note(v.id, await _waitBeforeWords(v, progress));
      _tell(
        v.id,
        setupFacts(vaultName: name, hasWords: progress.safetyNumber != null),
      );
      return;
    }
    final step = await _keysStep(v.id);
    if (step == null || !_isElsewhere(v.id)) return;
    if (step.material == null) {
      await _note(
        v.id,
        await _waitOf(v.id, missing: step.waitingFor, wrong: step.wrong),
      );
      return;
    }
    await _note(v.id, const SetupWait(stage: SetupStage.ready));
    _tell(v.id, madeFacts(vaultName: name));
  }

  Future<void> _lookAtJoin(StoredVault v) async {
    final words = await JoinWords.read(v.id);
    final members_api.JoinStep step;
    try {
      step = await joinStep(v.id, words, isOpen: false);
    } on ZafeError catch (e) {
      if (e.kind == ZafeErrorKind.verification && words.isNotEmpty) {
        await JoinWords.write(v.id, null);
      }
      rethrow;
    }
    if (!_isElsewhere(v.id)) return;
    _tell(
      v.id,
      joinFacts(
        vaultName: nameInInvite(v.invite) ?? kUnnamedVault,
        step: step,
        isConfirmed: words.isNotEmpty,
      ),
    );
  }

  Future<members_api.JoinStep> joinStep(
    String id,
    String confirmedWords, {
    bool isOpen = true,
  }) => _inKeysTurn(id, () async {
    final v = state.vaults.firstWhere((v) => v.id == id);
    final invite = v.invite!.trim();
    final step = await members_api.joinStep(
      seeds: v.identity!,
      invite: invite,
      stateDir: await (await ZafePaths.get()).stateDir(id),
      confirmedWords: confirmedWords,
    );
    if (_deleted.contains(id)) return step;
    unawaited(sayMyName(id, seeds: v.identity!, invite: invite, step: step));
    if (isOpen) {
      markSeen(
        ref,
        id,
        joinFacts(
          vaultName: '',
          step: step,
          isConfirmed: confirmedWords.isNotEmpty,
        ),
      );
    }
    if (confirmedWords.isNotEmpty) await JoinWords.write(id, confirmedWords);
    if (step.material case final material? when v.material == null) {
      await _store.writeNote(joinPendingKey(id), '1');
      await VaultSummaries.write(id, backedUp: false);
      await replaceMaterial(id, material, madeFrom: null);
      await JoinWords.write(id, null);
      unawaited(reregisterPush());
    }
    final asks =
        confirmedWords.isEmpty &&
        step.peers.any((p) => p.isProposer && p.words != null);
    if (!v.usable && (step.material == null || !isOpen)) {
      await _note(
        id,
        SetupWait(
          stage: step.material != null
              ? SetupStage.ready
              : asks
              ? SetupStage.words
              : SetupStage.waiting,
        ),
      );
    }
    return step;
  });

  Future<void> joinVault(String invite, {String myName = ''}) =>
      ref.read(relaunchGuardProvider).hold(RelaunchWait.settingUp, () async {
        final trimmed = invite.trim();
        final vaultId = rust.parseInvite(invite: trimmed).vaultId;
        if (vaultWithId(state.vaults, vaultId) case final here?) {
          await switchTo(here.id);
          return;
        }
        final id = rust.generateIdentity();
        await rust.joinVault(
          networkName: kZafeNetwork,
          seeds: id.seeds,
          invite: trimmed,
        );
        _deleted.remove(vaultId);
        await _store.add(id: vaultId, identity: id.seeds, invite: trimmed);
        await MyName.setPending(vaultId, myName);
        state = state.copyWith(clearReturnTo: true);
        await _reload(activeId: vaultId);
      });

  Future<void> joinChange(String invite, {String myName = ''}) =>
      ref.read(relaunchGuardProvider).hold(RelaunchWait.settingUp, () async {
        final trimmed = invite.trim();
        final info = members_api.readJoinInvite(invite: trimmed);
        final vaultId = info.vaultId;
        if (vaultWithId(state.vaults, vaultId) case final here?) {
          await switchTo(here.id);
          if (here.usable) {
            ref
                .read(appNoticesProvider.notifier)
                .show(alreadyHereNotice(info.name));
          }
          return;
        }
        final id = rust.generateIdentity();
        _deleted.remove(vaultId);
        await _store.add(id: vaultId, identity: id.seeds, invite: trimmed);
        await MyName.setPending(vaultId, myName);
        state = state.copyWith(clearReturnTo: true);
        await _reload(activeId: vaultId);
      });

  void _refuseUnfinished(StoredVault? here) {
    if (here != null && !here.usable) {
      throw UnfinishedHere(here.id);
    }
  }

  Future<void> addLinkedVault({
    required String vaultId,
    required List<int> identity,
    required List<int> view,
  }) => ref.read(relaunchGuardProvider).hold(RelaunchWait.linking, () async {
    final here = vaultWithId(state.vaults, vaultId);
    if (here != null && here.ready) throw KeyIsHere(here.id);
    _refuseUnfinished(here);
    final id = here != null && here.linked ? here.id : vaultId;
    _deleted.remove(id);
    await _store.addLinked(id: id, identity: identity, view: view);
    state = state.copyWith(clearReturnTo: true);
    await _reload(activeId: id);
    unawaited(sync());
  });

  Future<void> addRestoredVault({
    required String vaultId,
    required List<int> identity,
    required List<int> material,
    required String invite,
  }) => ref.read(relaunchGuardProvider).hold(RelaunchWait.settingUp, () async {
    final here = vaultWithId(state.vaults, vaultId);
    _refuseUnfinished(here);
    if (here != null) throw KeyIsHere(here.id);
    _deleted.remove(vaultId);
    await _store.add(
      id: vaultId,
      identity: identity,
      invite: invite,
      material: material,
    );
    state = state.copyWith(clearReturnTo: true);
    await _reload(activeId: vaultId);
    unawaited(sync());
  });

  Future<rust.SetupProgress> setupStep() async {
    final id = state.activeId!;
    final progress = await stepSetup(
      vaultId: id,
      seeds: state.identity!,
      invite: state.invite!,
    );
    if (state.activeId != id) return progress;
    state = state.copyWith(membership: progress);
    markSeen(
      ref,
      id,
      setupFacts(vaultName: '', hasWords: progress.safetyNumber != null),
    );
    if (state.active case final v? when !await hasConfirmedWords(id)) {
      await _note(id, await _waitBeforeWords(v, progress));
    }
    return progress;
  }

  final _leaving = <String>{};

  Future<bool> hasConfirmedWords(String id) async =>
      (await JoinWords.read(id)).isNotEmpty;

  final _making = <String, int>{};

  Future<bool> _finishKeys(String id) async {
    final run = _making[id] = (_making[id] ?? 0) + 1;
    bool isOn() =>
        state.activeId == id && _making[id] == run && !_leaving.contains(id);
    while (isOn()) {
      try {
        final step = await _keysStep(id);
        if (step == null) return (await _store.read(id)).usable;
        if (step.material != null) return true;
        if (state.activeId == id) {
          state = state.copyWith(
            keysWait: KeysWait(
              vaultId: id,
              waitingFor: step.waitingFor,
              wrong: step.wrong,
              mayExist: step.vaultMayExist,
            ),
          );
          await _note(
            id,
            await _waitOf(id, missing: step.waitingFor, wrong: step.wrong),
          );
        }
      } on ZafeError catch (e) {
        final mayExist = await _whyKept(id) != null;
        if (!mayExist && !_passes(e.kind)) {
          await JoinWords.write(id, null);
          rethrow;
        }
        final before = state.keysWait;
        if (state.activeId == id) {
          state = state.copyWith(
            keysWait: KeysWait(
              vaultId: id,
              waitingFor: before?.waitingFor ?? const [],
              wrong: before?.wrong ?? const [],
              mayExist: mayExist,
              isGone: e.kind == ZafeErrorKind.vaultNotOnRelay,
              problem: e,
            ),
          );
        }
      }
      await Future<void>.delayed(_keysPoll);
    }
    return false;
  }

  static const _keysPoll = Duration(seconds: 2);

  static bool _passes(ZafeErrorKind kind) => switch (kind) {
    ZafeErrorKind.network ||
    ZafeErrorKind.networkTimeout ||
    ZafeErrorKind.notReady ||
    ZafeErrorKind.serverBusy ||
    ZafeErrorKind.torConnecting => true,
    _ => false,
  };

  Future<bool> makeVault(String id) async {
    final words = state.activeId == id ? state.membership?.safetyNumber : null;
    if (words != null) await JoinWords.write(id, words);
    if (!await _finishKeys(id)) return false;
    if (state.activeId != id) {
      state = state.copyWith(stored: await _store.readAll());
      return false;
    }
    await _reload(activeId: id);
    unawaited(sync());
    return true;
  }

  Future<SetupLeft> removeVault(
    String id, {
    required ToldOfKey told,
    bool leaveComputers = false,
  }) async {
    final linkedView = _vaultOf(id)?.view;
    final before = await keyStage(id);
    final isStillSo = before == null || told.stage.covers(before);
    if (isStillSo && told.stage == KeyStage.linked && linkedView != null) {
      final seeds = _vaultOf(id)?.identity;
      if (seeds != null) {
        try {
          await linked_api
              .unlinkThisComputer(seeds: seeds, view: linkedView)
              .timeout(const Duration(seconds: 20));
        } catch (e) {
          debugPrint('unlinking before removing failed: ${describeError(e)}');
        }
      }
    }
    if (isStillSo && told.stage == KeyStage.finished && !leaveComputers) {
      await unlinkEveryComputer(id);
    }
    late StoredVault had;
    var kept = await _store.change((keys) async {
      had = await keys.read(id);
      final kept = await keys.remove(id, told: told);
      if (kept == null) _deleted.add(id);
      return kept;
    });
    if (kept == KeyStage.unsaved) kept = await keyStage(id);
    if (kept != null) {
      return switch (kept) {
        KeyStage.finished when told.stage != KeyStage.finished =>
          SetupLeft.finished,
        KeyStage.unsaved => SetupLeft.unsaved,
        KeyStage.mayExist when told.stage == KeyStage.unfinished =>
          SetupLeft.mayExist,
        _ => SetupLeft.changed,
      };
    }
    final others = [
      for (final v in state.vaults)
        if (v.id != id) v,
    ];
    final ids = _readableIds(had);
    try {
      if (had.view case final view?) {
        try {
          await linked_api.forgetLinkedVault(view: view);
        } catch (e) {
          debugPrint('forgetting the linked vault: ${describeError(e)}');
        }
      }
      await forgetNotices(id);
      await JoinWords.write(id, null);
      ref.read(lastSeenProvider.notifier).forget(id);
      await forgetVaultPrefs(id);
      await forgetServerDown(ids);
      await (await ZafePaths.get()).deleteVault(
        id,
        ids: ids,
        homes: {for (final v in others) v.id},
        stillUsed: idsStillUsed(others),
      );
    } finally {
      await _afterRemoval(id);
    }
    return SetupLeft.gone;
  }

  Future<void> _afterRemoval(String id) async {
    final rest = state.vaults.where((v) => v.id != id).toList();
    final next = state.activeId == id
        ? (rest.where((v) => v.usable).firstOrNull ?? rest.firstOrNull)?.id
        : state.activeId;
    state = state.copyWith(
      balances: {...state.balances}..remove(id),
      syncedAt: {...state.syncedAt}..remove(id),
      waits: {...state.waits}..remove(id),
      clearReturnTo: true,
    );
    await _reload(activeId: next, clearActive: next == null);
    if (next != null) unawaited(sync());
  }

  bool _dirty = true;

  void markDirty() => _dirty = true;

  final _syncRun = CoalescedRun();

  Future<void> sync({bool force = true}) =>
      _syncRun.run(force, (f) => _syncOnce(force: f));

  Future<void> _syncOnce({required bool force}) async {
    final source = state.source;
    final vaultId = state.activeId;
    if (source == null || vaultId == null || state.syncing) return;
    final key = vaultKeyIn(state.vaults, vaultId);
    bool isOver() {
      if (vaultKeyIn(state.vaults, vaultId) == key) return false;
      _dirty = true;
      state = state.copyWith(syncing: false, firstSync: false);
      _syncRun.again();
      return true;
    }

    final last = state.balances[vaultId];
    if (!force && !_dirty && last != null && state.syncError == null) {
      try {
        final tip = await rust.chainTip(
          lightwalletdUrl: _endpoints.lightwalletdUrl,
        );
        if (tip == last.height) return;
      } catch (_) {}
    }
    _dirty = false;
    final seen =
        state.syncedAt.containsKey(vaultId) ||
        (await VaultSummaries.read(vaultId)).syncedAt != null;
    state = state.copyWith(syncing: true, firstSync: !seen);
    if (seen && ref.read(lastSeenProvider)?.vaultKey != key) {
      await _showLastSeen(vaultId, source);
    }
    final watch = Stopwatch()..start();
    try {
      final balance = await ops
          .vaultBalance(
            source: source,
            lightwalletdUrl: _endpoints.lightwalletdUrl,
          )
          .timeout(_syncTimeout);
      if (isOver()) return;
      if (watch.elapsed >= _slowSync) {
        unawaited(
          CrashLog.instance?.record(
                'slow-sync',
                'took ${watch.elapsed.inSeconds}s',
              ) ??
              Future<void>.value(),
        );
      }
      final now = DateTime.now();
      state = state.copyWith(
        balances: {...state.balances, vaultId: balance},
        syncing: false,
        firstSync: false,
        clearSyncError: true,
        syncedAt: {...state.syncedAt, vaultId: now},
      );
      unawaited(
        VaultSummaries.write(
          vaultId,
          balanceZat: balance.totalZat,
          syncedAt: now,
        ),
      );
    } catch (e) {
      if (isOver()) return;
      _dirty = true;
      debugPrint('sync failed: ${describeError(e)}');
      if (e is TimeoutException || watch.elapsed >= _slowSync) {
        unawaited(
          CrashLog.instance?.record(
                'sync',
                'failed after ${watch.elapsed.inSeconds}s: ${describeError(e)}',
              ) ??
              Future<void>.value(),
        );
      }
      final signedId = _signedId();
      if (signedId != null) {
        unawaited(
          ref.read(serverDownProvider.notifier).compareWithZcash(signedId),
        );
      }
      final switched = await ref
          .read(serverFailoverProvider.notifier)
          .afterSyncFailure(e);
      state = state.copyWith(syncing: false, firstSync: false, syncError: e);
      if (switched) {
        _syncRun.again();
      } else if (_retryOverTor(e)) {
        _torRetryAt = DateTime.now();
        await Future<void>.delayed(const Duration(seconds: 4));
        _syncRun.again();
      }
    }
  }

  String? _signedId() {
    try {
      return state.summary?.vaultId;
    } catch (_) {
      return null;
    }
  }

  Future<void> _showLastSeen(String vaultId, ops.VaultSource source) async {
    final key = state.vaultKey;
    if (key == null) return;
    try {
      final stored = await ops.lastSeen(source: source);
      if (stored == null || state.vaultKey != key) return;
      final secs = stored.atSecs;
      final at = secs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(secs.toInt() * 1000);
      ref.read(lastSeenProvider.notifier).show(key, stored);
      if (state.balances.containsKey(vaultId)) return;
      state = state.copyWith(
        balances: {...state.balances, vaultId: stored.balance},
        syncedAt: at == null ? null : {...state.syncedAt, vaultId: at},
      );
    } catch (e) {
      debugPrint('last seen state unavailable: ${describeError(e)}');
    }
  }

  DateTime? _torRetryAt;

  bool _retryOverTor(Object e) {
    if (!ref.read(torProvider).enabled) return false;
    if (e is! ZafeError ||
        !const {
          ZafeErrorKind.network,
          ZafeErrorKind.networkTimeout,
        }.contains(e.kind)) {
      return false;
    }
    final last = _torRetryAt;
    return last == null ||
        DateTime.now().difference(last) > const Duration(minutes: 1);
  }
}

class CreatePrefill {
  const CreatePrefill({
    required this.name,
    required this.threshold,
    required this.members,
    required this.expiryDays,
    this.relayUrl,
    this.createToken,
    this.policy,
  });

  final rust.SpendingPolicy? policy;
  final String name;
  final int threshold;
  final int members;
  final int expiryDays;

  final String? relayUrl;
  final String? createToken;
}

class CreatePrefillNotifier extends Notifier<CreatePrefill?> {
  @override
  CreatePrefill? build() => null;

  void set(CreatePrefill? value) => state = value;
}

final createPrefillProvider =
    NotifierProvider<CreatePrefillNotifier, CreatePrefill?>(
      CreatePrefillNotifier.new,
    );

final vaultProvider = NotifierProvider<VaultNotifier, VaultState>(
  VaultNotifier.new,
);

rust.VaultSummary? storedSummary(StoredVault v) => v.material != null
    ? rust.vaultSummary(material: v.material!)
    : v.view != null
    ? linked_api.linkedVaultSummary(view: v.view!)
    : null;

rust.HeldIds? heldIds(StoredVault v) => v.material != null
    ? rust.heldVaultIds(material: v.material!)
    : v.view != null
    ? linked_api.linkedVaultIds(view: v.view!)
    : null;

Set<String> vaultIdsOf(StoredVault v) {
  final held = heldIds(v);
  return {
    v.id,
    if (held != null) ...{held.current, ...held.earlier, ?held.next},
  };
}

bool _holds(StoredVault v, String vaultId) {
  if (v.id == vaultId) return true;
  try {
    return vaultIdsOf(v).contains(vaultId);
  } catch (_) {
    return false;
  }
}

StoredVault? vaultWithId(List<StoredVault> vaults, String vaultId) =>
    vaults.where((v) => _holds(v, vaultId)).firstOrNull;

List<String> everyVaultId(List<StoredVault> vaults) => [
  for (final v in vaults) ...{v.id, ..._readableIds(v)},
];

Set<String> _readableIds(StoredVault v) {
  try {
    return vaultIdsOf(v);
  } catch (_) {
    return {v.id};
  }
}

Set<String>? idsStillUsed(List<StoredVault> vaults) {
  try {
    return {for (final v in vaults) ...vaultIdsOf(v)};
  } catch (_) {
    return null;
  }
}

final canSignProvider = Provider<bool>(
  (ref) => ref.watch(vaultProvider.select((v) => v.canSign)),
);

Future<void> forgetVaultPrefs(String vaultId) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(seenCancelsKey(vaultId));
  await prefs.remove(pushRoomsKey(vaultId));
  await prefs.remove(wordsDifferKey(vaultId));
  await prefs.remove(lastLookKey(vaultId));
  await prefs.remove(quietSilenceKey(vaultId));
  await prefs.remove(haveVaultKey(vaultId));
  await prefs.remove(handledDraftsKey(vaultId));
  PaymentTries.forget(vaultId);
}
