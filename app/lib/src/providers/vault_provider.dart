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
import 'tor_provider.dart';
import '../core/storage/vault_summaries.dart';
import '../core/storage/my_name.dart';
import '../core/storage/old_vault.dart';
import '../core/storage/zafe_paths.dart';
import '../core/storage/join_invite.dart';
import '../core/storage/zafe_secure_store.dart';
import '../features/link/link_records.dart' show LinkRecords;
import '../notifications/notices.dart' show madeFacts, setupFacts;
import '../notifications/seen.dart';
import '../notifications/vault_watch.dart' show forgetNotices, tellVault;
import '../rust/api/vault.dart' as rust;
import '../rust/api/linked.dart' as linked_api;
import '../rust/api/link.dart' as link_api;
import '../rust/api/vault_ops.dart' as ops;
import '../core/security/app_lock.dart';
import '../services/relaunch_guard.dart';
import 'device_lock_provider.dart' show kAppLockKey;
import 'endpoints_provider.dart';
import 'last_seen_provider.dart';
import 'payment_sounds_provider.dart' show kPaymentSoundsKey;
import 'privacy_mode_provider.dart' show kPrivacyModeKey;
import 'server_failover_provider.dart';
import 'setup_step.dart';
import 'theme_mode_provider.dart' show kThemeModeKey, themeModeFromName;

const kActiveVaultKey = 'zafe_active_vault';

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
    final vaults = await store.readAll();
    final shown = vaults.where((v) => !v.isAside);
    final saved = prefs.getString(kActiveVaultKey);
    final activeId = shown.any((v) => v.id == saved)
        ? saved
        : (shown.where((v) => v.usable).firstOrNull ?? shown.firstOrNull)?.id;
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

enum SetupLeft { gone, mayExist, finished, kept }

typedef UnlinkedAll = ({int left, bool isListed});

class VaultState {
  const VaultState({
    this.vaults = const [],
    this.aside = const [],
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

  final List<StoredVault> aside;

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
  OldVault? get old => active?.old;

  String get landing => hasVault
      ? '/home'
      : old != null
      ? '/old-vault'
      : isSettingUp
      ? '/setup'
      : '/welcome';

  bool get isAdding => returnTo != null;

  String? get vaultKey => switch (activeId) {
    final id? => _keyOf(id, material ?? view, () => summary),
    null => null,
  };

  bool get isJoiningChange =>
      invite != null && invite!.trim().startsWith('zafe-join-v');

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
    vaults: stored == null ? vaults : _shown(stored),
    aside: stored == null ? aside : _aside(stored),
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

List<StoredVault> _shown(List<StoredVault> stored) => [
  for (final v in stored)
    if (!v.isAside) v,
];

List<StoredVault> _aside(List<StoredVault> stored) => [
  for (final v in stored)
    if (v.isAside) v,
];

const _syncTimeout = Duration(minutes: 6);

const _slowSync = Duration(seconds: 45);

class VaultNotifier extends Notifier<VaultState> {
  final _store = ZafeSecureStore.instance;

  ZafeEndpoints get _endpoints => ref.read(endpointsProvider);

  @override
  VaultState build() {
    final boot = ref.watch(vaultBootstrapProvider);
    return VaultState(
      vaults: _shown(boot.vaults),
      aside: _aside(boot.vaults),
      activeId: boot.activeId,
    );
  }

  final _keysTurn = <String, Future<void>>{};

  Future<rust.KeysProgress?> _keysStep(String id) {
    final before = _keysTurn[id] ?? Future.value();
    final step = before.then((_) async {
      final v = await _store.read(id);
      final step = await stepKeys(v);
      if (step?.material case final material?) await _keepKeys(v, material);
      return step;
    });
    _keysTurn[id] = step.then((_) {}, onError: (_) {});
    return step;
  }

  Future<void> _keepKeys(StoredVault v, List<int> material) =>
      _inMaterialTurn(() async {
        await _store.writeMaterial(v.id, material);
        await _store.forgetSetupCreateToken(v.id);
        await _store.setAside(v.id, isAside: false);
        await JoinWords.write(v.id, null);
        await rust.forgetSetup(
          stateDir: await (await ZafePaths.get()).stateDir(v.id),
        );
        if (state.activeId != v.id) {
          state = state.copyWith(stored: await _store.readAll());
        }
      });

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
    final prefs = await SharedPreferences.getInstance();
    final id = state.activeId;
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

  Future<void> _materialTurn = Future.value();

  Future<void> _inMaterialTurn(Future<void> Function() act) {
    final done = _materialTurn.then((_) => act());
    _materialTurn = done.catchError((_) {});
    return done;
  }

  Uint8List? _materialOf(String id) =>
      state.vaults.where((v) => v.id == id).firstOrNull?.material;

  Future<bool> replaceMaterial(
    String id,
    List<int> material, {
    List<int>? madeFrom,
  }) async {
    var isReplaced = true;
    await _inMaterialTurn(() async {
      final old = _materialOf(id);
      if (madeFrom != null) {
        final now = (await _store.read(id)).material;
        isReplaced = listEquals(now, madeFrom);
      }
      if (isReplaced) {
        if (old != null && await _store.readMovedFrom(id) == null) {
          await _store.writeMovedFrom(id, old);
        }
        await _store.writeMaterial(id, material);
      }
      _show(id, await _store.readAll());
    });
    if (isReplaced) unawaited(retryReadersMoved(id));
    return isReplaced;
  }

  Future<void> _forgetMovedFrom(String id, Uint8List? toldOf) =>
      _inMaterialTurn(() async {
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
    await _store.addLinked(id: id, identity: identity, view: view);
    _show(id, await _store.readAll());
  }

  Future<void> switchTo(String id) async {
    if (id == state.activeId && !state.isAdding) return;
    state = state.copyWith(clearReturnTo: true);
    await _reload(activeId: id);
    unawaited(sync());
  }

  Future<void> showVault(String id) async {
    if (state.aside.any((v) => v.id == id)) {
      await _store.setAside(id, isAside: false);
    }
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
    final info = rust.parseInvite(invite: invite);
    return info.creatorHex == rust.identityPublicKey(seeds: seeds)
        ? info
        : null;
  }

  bool isSetup(String id) {
    final v = _vaultOf(id);
    return v != null &&
        v.identity != null &&
        v.invite != null &&
        !v.usable &&
        v.old == null &&
        !isJoinInvite(v.invite);
  }

  Future<bool> isSetupThatMayExist(String id) async =>
      isSetup(id) && await vaultMayExist(id);

  Future<SetupLeft> abandonSetup(String id) async =>
      (await cancelSetup(id, startAgain: false)).left;

  Future<({bool creator, bool deleted, SetupLeft left})> cancelSetup(
    String id, {
    bool startAgain = true,
  }) async {
    final v = _vaultOf(id);
    if (v == null || v.old != null) {
      return (creator: false, deleted: true, left: SetupLeft.gone);
    }
    final info = _createdHere(v);
    final creator = info != null;
    _leaving.add(id);
    try {
      final words = await JoinWords.read(id);
      await JoinWords.write(id, null);
      await _keysTurn[id];
      if (await _whyKept(id) case final why?) {
        if (why == SetupLeft.mayExist) await JoinWords.write(id, words);
        return (creator: creator, deleted: false, left: why);
      }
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
      await removeVault(id);
      return (creator: creator, deleted: deleted, left: SetupLeft.gone);
    } finally {
      _leaving.remove(id);
    }
  }

  Future<SetupLeft?> _whyKept(String id) async {
    if ((await _store.read(id)).material != null) return SetupLeft.finished;
    return await vaultMayExist(id) ? SetupLeft.mayExist : null;
  }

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

  Future<SetupLeft> setSetupAside(String id) async {
    _leaving.add(id);
    try {
      try {
        final last = await _keysStep(id).timeout(_lastLook);
        if (last?.material != null) return SetupLeft.finished;
      } catch (e) {
        debugPrint('last look at the setup: ${describeError(e)}');
      }
      if ((await _store.read(id)).material != null) return SetupLeft.finished;
      await _store.setAside(id, isAside: true);
      if (state.activeId != id) {
        state = state.copyWith(stored: await _store.readAll());
        return SetupLeft.kept;
      }
      final rest = state.vaults.where((v) => v.id != id);
      final next =
          (rest.where((v) => v.usable).firstOrNull ?? rest.firstOrNull)?.id;
      state = state.copyWith(clearReturnTo: true);
      await _reload(activeId: next, clearActive: next == null);
      if (next != null) unawaited(sync());
      return SetupLeft.kept;
    } finally {
      _leaving.remove(id);
    }
  }

  Future<void> lookForFinished() async {
    final waiting = [
      for (final v in [...state.vaults, ...state.aside])
        if (!v.usable && v.old == null && v.id != state.activeId) v,
    ];
    if (waiting.isEmpty) return;
    for (final v in waiting) {
      try {
        final step = await _keysStep(v.id);
        if (step?.material == null) continue;
        await tellVault(
          v.id,
          madeFacts(vaultName: rust.parseInvite(invite: v.invite!).name),
        );
      } catch (e) {
        debugPrint('an unfinished setup: ${describeError(e)}');
      }
    }
  }

  Future<void> joinVault(String invite, {String myName = ''}) =>
      ref.read(relaunchGuardProvider).hold(RelaunchWait.settingUp, () async {
        final trimmed = invite.trim();
        final vaultId = rust.parseInvite(invite: trimmed).vaultId;
        if (vaultWithId(state.vaults, vaultId) case final here?) {
          await switchTo(here.id);
          return;
        }
        if (state.aside.any((v) => v.id == vaultId)) {
          await showVault(vaultId);
          return;
        }
        final id = rust.generateIdentity();
        await rust.joinVault(
          networkName: kZafeNetwork,
          seeds: id.seeds,
          invite: trimmed,
        );
        await _store.add(id: vaultId, identity: id.seeds, invite: trimmed);
        await MyName.setPending(vaultId, myName);
        state = state.copyWith(clearReturnTo: true);
        await _reload(activeId: vaultId);
      });

  Future<void> joinChange(String invite, {String myName = ''}) =>
      ref.read(relaunchGuardProvider).hold(RelaunchWait.settingUp, () async {
        final trimmed = invite.trim();
        final vaultId = members_api.readJoinInvite(invite: trimmed).vaultId;
        if (vaultWithId(state.vaults, vaultId) case final here?) {
          await switchTo(here.id);
          return;
        }
        final id = rust.generateIdentity();
        await _store.add(id: vaultId, identity: id.seeds, invite: trimmed);
        await MyName.setPending(vaultId, myName);
        state = state.copyWith(clearReturnTo: true);
        await _reload(activeId: vaultId);
      });

  Future<void> addLinkedVault({
    required String vaultId,
    required List<int> identity,
    required List<int> view,
  }) => ref.read(relaunchGuardProvider).hold(RelaunchWait.linking, () async {
    final here = vaultWithId(state.vaults, vaultId);
    if (here != null && here.ready) {
      throw StateError('this computer is already a member of this vault');
    }
    final id = here != null && here.linked ? here.id : vaultId;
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
    if (vaultWithId(state.vaults, vaultId) != null) {
      throw StateError('already on this device');
    }
    await _store.add(id: vaultId, identity: identity, invite: invite);
    await _store.writeMaterial(vaultId, material);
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

  Future<void> removeOldVault(String id) async {
    final old = state.vaults.where((v) => v.id == id).firstOrNull?.old;
    if (old == null) return;
    final paths = await ZafePaths.get();
    if (old.kind == OldVaultKind.recovery) {
      await _store.removeOldRecovery();
      await paths.deleteOldRecovery();
    } else {
      await _store.remove(id);
      await forgetVaultPrefs(id);
      await paths.deleteOldVault(id);
    }
    await _afterRemoval(id);
  }

  Future<void> removeVault(String id, {bool leaveComputers = false}) async {
    if (state.vaults.any((v) => v.id == id && v.old != null)) return;
    final linkedVault = state.vaults
        .where((v) => v.id == id && v.linked)
        .firstOrNull;
    final linkedView = linkedVault?.view;
    if (linkedView != null) {
      final seeds = linkedVault?.identity;
      if (seeds != null) {
        try {
          await linked_api
              .unlinkThisComputer(seeds: seeds, view: linkedView)
              .timeout(const Duration(seconds: 20));
        } catch (e) {
          debugPrint('unlinking before removing failed: ${describeError(e)}');
        }
      }
      try {
        await linked_api.forgetLinkedVault(view: linkedView);
      } catch (e) {
        debugPrint('forgetting the linked vault failed: ${describeError(e)}');
      }
    }
    if (!leaveComputers) await unlinkEveryComputer(id);
    await forgetNotices(id);
    await JoinWords.write(id, null);
    final others = [
      for (final v in [...state.vaults, ...state.aside])
        if (v.id != id) v,
    ];
    final ids = {
      for (final v in state.vaults)
        if (v.id == id) ..._readableIds(v),
    };
    await _store.remove(id);
    ref.read(lastSeenProvider.notifier).forget(id);
    await forgetVaultPrefs(id);
    await (await ZafePaths.get()).deleteVault(
      id,
      ids: ids,
      homes: {for (final v in others) v.id},
      stillUsed: idsStillUsed(others),
    );
    await _afterRemoval(id);
  }

  Future<void> _afterRemoval(String id) async {
    final rest = state.vaults.where((v) => v.id != id).toList();
    final next = state.activeId == id
        ? (rest.where((v) => v.usable).firstOrNull ?? rest.firstOrNull)?.id
        : state.activeId;
    state = state.copyWith(
      balances: {...state.balances}..remove(id),
      syncedAt: {...state.syncedAt}..remove(id),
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
}
