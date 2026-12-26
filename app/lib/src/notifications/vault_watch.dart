import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../core/config/network_config.dart';
import '../core/diagnostics/crash_log.dart';
import '../core/errors/zafe_error_copy.dart';
import '../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../core/network/tor_setting.dart';
import '../core/formatting/chain_day.dart';
import '../core/storage/join_invite.dart';
import '../core/storage/stored_invite.dart';
import '../core/storage/member_names.dart';
import '../core/storage/next_backup.dart';
import '../core/storage/vault_name.dart';
import '../core/storage/vault_summaries.dart';
import '../core/storage/zafe_paths.dart';
import '../core/storage/zafe_secure_store.dart';
import '../providers/privacy_mode_provider.dart' show kPrivacyModeKey;
import '../providers/vault_provider.dart' show kActiveVaultKey, kUnnamedVault;
import '../core/config/endpoints.dart';
import '../rust/api/app.dart' show initStorage;
import '../rust/api/link.dart' as rust_link;
import '../rust/api/linked.dart' as rust_linked;
import '../rust/api/members.dart' as rust_members;
import '../features/link/handled_drafts.dart';
import '../features/link/link_records.dart';
import '../rust/api/tor.dart';
import '../rust/api/vault.dart' as rust_vault;
import '../rust/api/vault_log.dart' as rust_log;
import '../rust/api/vault_ops.dart' as rust;
import '../rust/frb_generated.dart';
import '../providers/second_server.dart';
import '../providers/setup_step.dart';
import '../providers/vault_reads.dart';
import 'check_lock.dart';
import 'actionable.dart';
import 'failed_checks.dart';
import 'notice_board.dart';
import 'notices.dart';
import 'told_store.dart';

const kVaultCheckTask = 'zafe.vault_check';
const kLinkNoticeTask = 'zafe.link_notice';
final notificationTaps = ValueNotifier<String?>(null);

@pragma('vm:entry-point')
void workmanagerDispatcher() {
  Workmanager().executeTask((task, input) async {
    if (task == kLinkNoticeTask) {
      await notifyLinkedComputer(input);
      return true;
    }
    await checkVaultAndNotify();
    return true;
  });
}

@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  await checkVaultAndNotify();
}

Future<void> _initNotifications() async {
  await localNotifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_notification'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      macOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      linux: LinuxInitializationSettings(defaultActionName: 'Open'),
      windows: WindowsInitializationSettings(
        appName: kDesktopAppName,
        appUserModelId: kDesktopAppId,
        guid: kWindowsNotificationGuid,
      ),
    ),
    onDidReceiveNotificationResponse: (r) {
      if (r.payload != null) notificationTaps.value = r.payload;
    },
  );
}

Future<void> initVaultNotifications() async {
  try {
    await _initNotifications();
  } catch (e) {
    debugPrint('notifications: init failed: ${describeError(e)}');
    return;
  }
  final NotificationAppLaunchDetails? launch;
  try {
    launch = await localNotifications.getNotificationAppLaunchDetails();
  } on UnimplementedError {
    return;
  }
  if (launch?.didNotificationLaunchApp ?? false) {
    notificationTaps.value = launch!.notificationResponse?.payload;
  }
  if (Platform.isWindows) await localNotifications.cancelAll();
}

Future<bool> notificationsEnabled() async =>
    await localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.areNotificationsEnabled() ??
    true;

Future<bool> requestNotifications() async {
  await localNotifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.requestNotificationsPermission();
  return notificationsEnabled();
}

Future<void> startVaultWatch({bool askPermission = true}) async {
  if (askPermission) await requestNotifications();
  if (Platform.isMacOS) {
    await localNotifications
        .resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);
  }
  if (Platform.isAndroid) {
    await Workmanager().initialize(workmanagerDispatcher);
    await Workmanager().registerPeriodicTask(
      'zafe-vault-check',
      kVaultCheckTask,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }
  if (Platform.isAndroid || Platform.isIOS) {
    await _registerPush(askPermission: askPermission);
  }
}

Future<void> scheduleSoonCheck() async {
  if (!Platform.isAndroid) return;
  await Workmanager().registerOneOffTask(
    'zafe-vault-check-soon',
    kVaultCheckTask,
    initialDelay: const Duration(minutes: 1),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );
}

Future<void> scheduleLinkNotice({
  required String vaultId,
  required String reader,
  required Duration delay,
}) async {
  if (!Platform.isAndroid) return;
  try {
    await Workmanager().initialize(workmanagerDispatcher);
    await Workmanager().registerOneOffTask(
      'zafe-link-notice-$reader',
      kLinkNoticeTask,
      initialDelay: delay,
      inputData: {'vault': vaultId, 'reader': reader},
      existingWorkPolicy: ExistingWorkPolicy.replace,
    );
  } catch (e) {
    debugPrint('link notice not scheduled: ${describeError(e)}');
  }
}

Future<void> notifyLinkedComputer(Map<String, dynamic>? input) async {
  final vaultId = input?['vault'];
  final reader = input?['reader'];
  if (vaultId is! String || reader is! String) return;
  try {
    WidgetsFlutterBinding.ensureInitialized();
    await _ensureRust();
    await _initNotifications();
    if (!await notificationsEnabled()) return;
    final record = (await LinkRecords.read(
      vaultId,
    )).where((r) => r.reader == reader && r.linked).firstOrNull;
    if (record == null || record.noticeShown) return;
    final stored = await ZafeSecureStore.instance.read(vaultId);
    final material = stored.material;
    if (material == null) return;
    final vaultName = VaultName.display(
      rust_vault.vaultSummary(material: material).name,
      await VaultName.read(vaultId),
    );
    await noticeBoard.show(
      vaultId,
      linkedComputerNotice(
        vaultName: vaultName,
        computer: computerName(record.device),
        when: linkedWhen(record.at, DateTime.now()),
      ),
    );
    await LinkRecords.put(vaultId, record.copyWith(noticeShown: true));
  } catch (e, st) {
    await _logBackgroundError('link notice', e, st);
  }
}

Future<void> _checkLinks(
  StoredVault v,
  String vaultName,
  bool hideAmounts,
) async {
  final records = await LinkRecords.read(v.id);
  final listed = await rust_link.linkedComputers(
    seeds: v.identity!,
    material: v.material!,
  );
  final known = {for (final r in records) r.reader};
  await tellVault(
    v.id,
    computerFacts(
      vaultName: vaultName,
      unknown: [
        for (final c in listed)
          if (!known.contains(c.readerHex) && !c.revoked) c.readerHex,
      ],
    ),
  );
  final mine = [
    for (final r in records)
      if (r.linked) r.reader,
  ];
  if (mine.isEmpty) return;
  final drafts = await rust_link.linkDrafts(
    seeds: v.identity!,
    material: v.material!,
    readers: mine,
    clean: false,
  );
  await tellVault(
    v.id,
    draftFacts(
      vaultName: vaultName,
      hideAmounts: hideAmounts,
      drafts: (await HandledDrafts.split(v.id, drafts)).open,
    ),
  );
}

bool _listeningInForeground = false;

Future<void> _registerPush({bool askPermission = true}) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    debugPrint('push: Firebase not configured; relying on background checks');
    return;
  }
  final messaging = FirebaseMessaging.instance;
  FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
  if (!_listeningInForeground) {
    _listeningInForeground = true;
    FirebaseMessaging.onMessage.listen((_) async {
      final prefs = await SharedPreferences.getInstance();
      await checkVaultAndNotify(skipVaultId: prefs.getString(kActiveVaultKey));
    });
  }
  if (askPermission) await messaging.requestPermission();
  await _registerInstallation(messaging);
}

bool _listeningForRegistration = false;

Future<void> _registerInstallation(FirebaseMessaging messaging) async {
  if (!_listeningForRegistration) {
    _listeningForRegistration = true;
    messaging.onRegistered.listen((fid) => unawaited(_registerToken(fid)));
  }
  await messaging.register();
}

const _pushTokenKey = 'zafe_push_token';

String get _pushPlatform => Platform.isIOS ? 'apns' : 'fcm-fid';

Future<void> registerChangeRooms(
  String vaultId, {
  required List<int> seeds,
  required rust.VaultSource source,
  required String lightwalletdUrl,
  required List<rust_members.MemberChangeInfo> changes,
}) async {
  final rooms = [
    for (final c in changes)
      if (c.joining > 0 &&
          !c.isPutAway &&
          c.stage == rust_members.MemberChangeStage.waitingForJoiners)
        c.id,
  ];
  if (rooms.isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  final token = prefs.getString(_pushTokenKey);
  if (token == null) return;
  final key = pushRoomsKey(vaultId);
  final done = prefs.getStringList(key) ?? const <String>[];
  final now = <String>[];
  for (final id in rooms) {
    final mark = '$id:$token';
    if (!done.contains(mark)) {
      final invite = await rust_members.memberChangeInvite(
        source: source,
        lightwalletdUrl: lightwalletdUrl,
        changeId: id,
      );
      if (invite == null) continue;
      try {
        await rust_vault.registerPush(
          seeds: seeds,
          invite: invite,
          platform: _pushPlatform,
          token: token,
        );
      } catch (e) {
        debugPrint('push: room not registered: ${describeError(e)}');
        continue;
      }
    }
    now.add(mark);
  }
  await prefs.setStringList(key, now);
}

Future<void> _registerToken(String token) async {
  final platform = _pushPlatform;
  await (await SharedPreferences.getInstance()).setString(_pushTokenKey, token);
  var registered = 0;
  for (final v in await ZafeSecureStore.instance.readAll()) {
    if (v.identity == null || (v.material == null && v.invite == null)) {
      continue;
    }
    try {
      await rust_vault.registerPush(
        seeds: v.identity!,
        material: v.material,
        invite: v.invite,
        platform: platform,
        token: token,
      );
      registered++;
    } catch (e) {
      debugPrint('push: register failed: ${describeError(e)}');
    }
  }
  debugPrint('push: registered $platform for $registered vault(s)');
}

Future<void> reregisterPush() async {
  try {
    if (Firebase.apps.isEmpty) return;
    await _registerInstallation(FirebaseMessaging.instance);
  } catch (e) {
    debugPrint('push: re-register failed: ${describeError(e)}');
  }
}

Future<ToldStore> _toldStore(String vaultId) async =>
    ToldStore(Directory((await ZafePaths.get()).vaultDir(vaultId)));

Future<FailedChecks> _failedChecks(String vaultId) async =>
    FailedChecks(Directory((await ZafePaths.get()).vaultDir(vaultId)));

Future<void> recordHistoryRead(
  String vaultId, {
  required List<String>? spent,
  bool isNews = true,
}) async {
  try {
    final hadFailed = await (await _failedChecks(vaultId)).worked();
    if (!hadFailed && !isNews) return;
    await tellVault(
      vaultId,
      VaultFacts(
        others: {
          NoticeKind.unchecked: const [],
          if (spent != null) NoticeKind.left: knownToHaveLeft(spent),
        },
      ),
    );
  } catch (e) {
    debugPrint('history read not recorded: ${describeError(e)}');
  }
}

Future<void> recordSeen(String vaultId, VaultFacts facts) async {
  try {
    await (await _toldStore(vaultId)).change((before) async {
      final plan = planSeen(before, facts, now: DateTime.now());
      return carryOut(vaultId, plan, before);
    });
  } catch (e) {
    debugPrint('seen not recorded: ${describeError(e)}');
  }
}

Future<void> forgetNotices(String vaultId) async {
  try {
    final told = await (await _toldStore(vaultId)).read();
    if (told != null) await removeNotices(vaultId, told.items.keys);
  } catch (e) {
    debugPrint('notifications not removed: ${describeError(e)}');
  }
}

Future<void> tellVault(String vaultId, VaultFacts facts) async =>
    (await _toldStore(vaultId)).change((before) async {
      final plan = planNotices(before, facts, now: DateTime.now());
      debugPrint('vault check: ${plan.post.length} notification(s)');
      return carryOut(vaultId, plan, before);
    });

bool _rustReady = false;

Future<void> _ensureRust() async {
  if (_rustReady) return;
  try {
    await RustLib.init();
  } catch (_) {}
  final paths = await ZafePaths.get();
  initStorage(logDir: paths.logDir, vaultsDir: paths.vaultsDir);
  _rustReady = true;
}

Future<void> checkVaultAndNotify({
  String? skipVaultId,
  DateTime Function() now = DateTime.now,
}) async {
  await installBackgroundCrashLog();
  final dir = Directory((await ZafePaths.get()).notificationsDir);
  await CheckLock(dir).run(skipVaultId, (skip) async {
    try {
      await _check(skip, now);
    } catch (e, st) {
      await _logBackgroundError('check', e, st);
    }
  });
}

Future<void> installBackgroundCrashLog() async {
  if (CrashLog.instance != null) return;
  try {
    WidgetsFlutterBinding.ensureInitialized();
    CrashLog.instance = CrashLog.forDir(
      (await ZafePaths.get()).diagnosticsDir,
      isBackground: true,
    )..install();
  } catch (_) {}
}

const _noConnection = {
  ZafeErrorKind.network,
  ZafeErrorKind.networkTimeout,
  ZafeErrorKind.tls,
  ZafeErrorKind.torConnecting,
  ZafeErrorKind.torFailed,
};

const _chainReadTimeout = Duration(minutes: 1);

Future<void> _logBackgroundError(
  String source,
  Object error,
  StackTrace stack,
) async {
  debugPrint('vault check $source failed: ${describeError(error)}');
  if (error is ZafeError &&
      const {
        ZafeErrorKind.network,
        ZafeErrorKind.networkTimeout,
        ZafeErrorKind.torConnecting,
        ZafeErrorKind.unlinked,
        ZafeErrorKind.notLinkedHere,
        ZafeErrorKind.linkedVaultMoved,
        ZafeErrorKind.linkedVaultChanged,
        ZafeErrorKind.linkedVaultPhoneFirst,
      }.contains(error.kind)) {
    return;
  }
  await CrashLog.instance?.record('background-$source', error, stack);
}

Future<void> _check(String? skipVaultId, DateTime Function() now) async {
  WidgetsFlutterBinding.ensureInitialized();
  await _ensureRust();
  await _initNotifications();
  final vaults = await ZafeSecureStore.instance.readAll();
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  if (!await ensureTorForBackground(
    useTor: prefs.getBool(kUseTorKey) ?? false,
    request: torRequest,
    enable: () async => torConnectionOf(
      await torEnable(
        torDir: (await ZafePaths.get()).torDir,
        timeoutSecs: kBackgroundTorTimeoutSecs,
      ),
    ),
    onError: (e) =>
        debugPrint('vault check: Tor did not connect: ${describeError(e)}'),
  )) {
    debugPrint('vault check: skipped, Tor is not connected');
    return;
  }
  final hideAmounts = prefs.getBool(kPrivacyModeKey) ?? false;
  for (final v in vaults) {
    if (v.id == skipVaultId) continue;
    if (v.ready || v.linked) {
      await _checkVault(v, hideAmounts, prefs, now);
    } else if (v.identity != null && v.invite != null) {
      await (isJoinInvite(v.invite) ? _checkJoin : _checkSetup)(v);
    }
  }
}

Future<void> _checkSetup(StoredVault v) async {
  try {
    final name = nameInInvite(v.invite) ?? kUnnamedVault;
    if ((await JoinWords.read(v.id)).isNotEmpty) {
      final keys = await stepKeys(v);
      if (keys?.material != null) {
        await VaultSummaries.write(v.id, actionable: 1);
        await tellVault(v.id, madeFacts(vaultName: name));
      }
      return;
    }
    final p = await stepSetup(
      vaultId: v.id,
      seeds: v.identity!,
      invite: v.invite!,
    );
    await VaultSummaries.write(
      v.id,
      actionable: p.safetyNumber == null ? 0 : 1,
    );
    await tellVault(
      v.id,
      setupFacts(vaultName: name, hasWords: p.safetyNumber != null),
    );
  } catch (e, st) {
    await _logBackgroundError('setup', e, st);
  }
}

Future<void> _checkJoin(StoredVault v) async {
  try {
    final invite = v.invite!.trim();
    final confirmed = await JoinWords.read(v.id);
    final step = await rust_members.joinStep(
      seeds: v.identity!,
      invite: invite,
      stateDir: await (await ZafePaths.get()).stateDir(v.id),
      confirmedWords: confirmed,
    );
    await sayMyName(v.id, seeds: v.identity!, invite: invite, step: step);
    final asks =
        step.material != null ||
        confirmed.isEmpty &&
            step.peers.any((p) => p.isProposer && p.words != null);
    await VaultSummaries.write(v.id, actionable: asks ? 1 : 0);
    await tellVault(
      v.id,
      joinFacts(
        vaultName: nameInInvite(invite) ?? kUnnamedVault,
        step: step,
        isConfirmed: confirmed.isNotEmpty,
      ),
    );
  } catch (e, st) {
    await _logBackgroundError('join', e, st);
  }
}

Future<bool> _isSignerNow(
  StoredVault v, {
  required rust.VaultSource source,
  required String vaultName,
  required String lightwalletdUrl,
}) async {
  try {
    if (await SeatInEffect.read(v.id)) return true;
    final seat = await readSeat(
      source: source,
      seeds: v.identity!,
      invite: v.invite!,
      lightwalletdUrl: lightwalletdUrl,
    );
    if (seat.isIn) await tellVault(v.id, seatFacts(vaultName: vaultName));
    return seat.isIn;
  } catch (e) {
    debugPrint('seat read failed: ${describeError(e)}');
    return false;
  }
}

Future<void> _checkVault(
  StoredVault v,
  bool hideAmounts,
  SharedPreferences prefs,
  DateTime Function() now,
) async {
  try {
    final seeds = v.identity!;
    final material = v.material;
    final view = v.linked ? v.view : null;
    final source = rust.VaultSource(
      kind: view == null
          ? rust.VaultSourceKind.member
          : rust.VaultSourceKind.linked,
      seeds: seeds,
      bytes: view ?? material!,
    );
    final lightwalletdUrl = ZafeEndpoints.fromPrefs(prefs).lightwalletdUrl;
    final summary = view == null
        ? rust_vault.vaultSummary(material: material!)
        : rust_linked.linkedVaultSummary(view: view);
    rust.Balance? balance;
    try {
      balance = await rust.vaultBalance(
        source: source,
        lightwalletdUrl: lightwalletdUrl,
      );
      await VaultSummaries.write(
        v.id,
        balanceZat: balance.totalZat,
        syncedAt: DateTime.now(),
      );
    } catch (_) {}
    final vaultName = VaultName.display(
      summary.name,
      await VaultName.read(v.id),
    );
    final isJoiner = isJoinInvite(v.invite);
    final isSigner =
        !isJoiner ||
        await _isSignerNow(
          v,
          source: source,
          vaultName: vaultName,
          lightwalletdUrl: lightwalletdUrl,
        );
    List<rust.ReceivedInfo>? received;
    int? seatSince;
    try {
      if (isSigner) {
        if (isJoiner) {
          seatSince = await rust.seatSinceHeight(
            source: source,
            lightwalletdUrl: lightwalletdUrl,
          );
        }
        received = await rust.receivedPayments(
          source: source,
          lightwalletdUrl: lightwalletdUrl,
        );
      }
    } catch (_) {}
    List<rust.UnapprovedSpendDetail>? unapproved;
    try {
      unapproved = await rust.unapprovedSpendDetails(
        source: source,
        lightwalletdUrl: lightwalletdUrl,
      );
    } catch (_) {}
    List<String>? spent;
    try {
      if (isSigner) {
        spent = await rust.spentTxids(
          source: source,
          lightwalletdUrl: lightwalletdUrl,
        );
      }
    } catch (_) {}
    final rust_log.VaultLog log;
    final List<rust.ProposalInfo> proposals;
    var hasLog = false;
    try {
      log = view == null
          ? await rust_log.loadVaultLog(seeds: seeds, material: material!)
          : await rust_linked.loadLinkedVaultLog(seeds: seeds, view: view);
      hasLog = true;
      proposals = await rust.listProposals(
        source: source,
        lightwalletdUrl: lightwalletdUrl,
      );
    } catch (e) {
      var left = spent == null ? null : knownToHaveLeft(spent);
      var isOnline = hasLog || balance != null || unapproved != null;
      final fromCopy = hasLog ? null : unapproved;
      if (fromCopy != null && spent != null) {
        final unknown = {for (final spend in fromCopy) spend.txid};
        left = [
          ...knownToHaveLeft([
            for (final txid in spent)
              if (!unknown.contains(txid)) txid,
          ]),
          ...leftUnchecked(
            [
              for (final spend in fromCopy)
                rust.MoneyOut(txid: spend.txid, leftZat: spend.leftZat),
            ],
            vaultName: vaultName,
            hideAmounts: hideAmounts,
          ),
        ];
      } else if (isSigner && unapproved == null) {
        try {
          final out = await rust
              .moneyOutOnChain(source: source, lightwalletdUrl: lightwalletdUrl)
              .timeout(_chainReadTimeout);
          isOnline = true;
          left = leftUnchecked(
            out,
            vaultName: vaultName,
            hideAmounts: hideAmounts,
          );
        } catch (e) {
          debugPrint('money out not read: ${describeError(e)}');
        }
      }
      if (e is ZafeError && !_noConnection.contains(e.kind)) isOnline = true;
      final isLong =
          isOnline && await (await _failedChecks(v.id)).failed(now());
      await tellVault(
        v.id,
        VaultFacts(
          vaultName: vaultName,
          hideAmounts: hideAmounts,
          isLinked: view != null,
          received: received,
          unapproved: hasLog ? unapproved : null,
          clock: ChainClock.of(balance),
          seatSince: seatSince,
          others: {
            NoticeKind.left: ?left,
            if (isLong) NoticeKind.unchecked: [cannotCheck(vaultName)],
          },
        ),
      );
      rethrow;
    }
    await recordHistoryRead(v.id, spent: spent);
    rust.PolicyInfo? policy;
    try {
      policy = await rust.vaultPolicy(
        source: source,
        lightwalletdUrl: lightwalletdUrl,
      );
    } catch (e) {
      debugPrint('policy read failed: ${describeError(e)}');
    }
    List<rust_members.MemberChangeInfo>? changes;
    try {
      changes = await rust_members.memberChanges(
        source: source,
        lightwalletdUrl: lightwalletdUrl,
      );
    } catch (e) {
      debugPrint('member changes read failed: ${describeError(e)}');
    }
    final me = view == null
        ? rust_vault.identityPublicKey(seeds: seeds)
        : rust_linked.linkedVaultInfo(view: view).ownerHex;
    await VaultSummaries.write(
      v.id,
      actionable: actionableCount(
        proposals,
        height: balance?.height,
        me: me,
        policy: policy,
        changes: changes ?? const [],
        phoneOf: view == null ? null : me,
      ),
    );

    final names = SignerNames(
      shared: {for (final n in log.sharedNames) n.keyHex: n.name},
      local: await MemberNames.read(v.id),
    );
    final clock = ChainClock.of(balance);
    await tellVault(
      v.id,
      VaultFacts(
        proposals: proposals,
        policy: policy,
        changes: changes,
        savedBackups: await NextBackup.savedAmong(
          v.id,
          waitingForBackup(changes ?? const []),
        ),
        received: received,
        unapproved: unapproved,
        clock: clock,
        me: me,
        names: names,
        vaultName: vaultName,
        hideAmounts: hideAmounts,
        seatSince: seatSince,
        isLinked: view != null,
      ),
    );
    try {
      await tellVault(
        v.id,
        VaultFacts(
          late: await rust_members.lateCoins(
            source: source,
            lightwalletdUrl: lightwalletdUrl,
          ),
          vaultName: vaultName,
          hideAmounts: hideAmounts,
          isLinked: view != null,
        ),
      );
    } catch (e) {
      debugPrint('late coins read failed: ${describeError(e)}');
    }
    await askASecondServer(
      source,
      lightwalletdUrl: lightwalletdUrl,
    ).timeout(_chainReadTimeout, onTimeout: () => false);
    if (view != null) return;
    try {
      await registerChangeRooms(
        v.id,
        seeds: seeds,
        source: source,
        lightwalletdUrl: lightwalletdUrl,
        changes: changes ?? const [],
      );
    } catch (e) {
      debugPrint('push: room not registered: ${describeError(e)}');
    }
    try {
      await _checkLinks(v, vaultName, hideAmounts);
    } catch (e) {
      debugPrint('link check failed: ${describeError(e)}');
    }
  } catch (e, st) {
    if (e is ZafeError && e.kind == ZafeErrorKind.unlinked) {
      await VaultSummaries.write(v.id, actionable: 0);
    }
    await _logBackgroundError('vault', e, st);
  }
}
