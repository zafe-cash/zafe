import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/diagnostics/crash_log.dart';
import 'package:zafe/src/core/storage/old_vault.dart' show isOldInvite;
import 'package:zafe/src/core/storage/zafe_paths.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/app.dart';
import 'package:zafe/src/rust/api/desktop_store.dart';
import 'package:zafe/src/rust/api/link.dart';
import 'package:zafe/src/rust/api/linked.dart';
import 'package:zafe/src/rust/api/old_vault.dart';
import 'package:zafe/src/rust/api/members.dart' as members_api;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/api/vault_log.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as ops;
import 'package:zafe/src/rust/frb_generated.dart';

import 'fakes.dart';

const kOldPhoneFixture = '../crates/zafe-core/tests/data/old_phone_0131.json';

final String? bridgeLibrary = Platform.environment['ZAFE_BRIDGE_LIB'];

final String? needsBridge = bridgeLibrary == null
    ? 'set ZAFE_BRIDGE_LIB to a host build of rust_lib_zafe'
    : null;

final oldBackupText = base64Url.encode([
  ...ascii.encode('ZAFEBAK'),
  3,
  ...List.filled(76, 0),
]);

const linkedVaultId = 'bb11bb22cc33dd44ee55ff6600778899';
const newVaultId = 'aa11bb22cc33dd44ee55ff6600778899';
final newMaterial = [4, 0, for (var i = 0; i < 30; i++) i];

final _joinedBy = 'ab' * 32;

class OldPhoneApi extends FakeApi {
  final Map<String, String> store = {};
  final List<String> calls = [];
  final List<List<int>> checked = [];
  List<ops.ProposalInfo> proposals = const [];
  List<ops.UnapprovedSpendDetail> unapproved = const [];
  List<ops.MoneyOut> moneyOut = const [];
  Uint8List? updatedMaterial;
  void Function(String key)? afterRead;
  Object? logError;
  String? joinWords;
  Object? overviewError;
  Object? chainError;

  @override
  Future<members_api.JoinStep> crateApiMembersJoinStep({
    required List<int> seeds,
    required String invite,
    required String stateDir,
    required String confirmedWords,
  }) async => members_api.JoinStep(
    peers: [
      members_api.JoinPeer(
        member: _joinedBy,
        isProposer: true,
        words: joinWords,
      ),
    ],
    wordsConfirmed: false,
  );

  @override
  bool crateApiDesktopStoreDesktopStoreIsOpen() => true;

  @override
  Future<void> crateApiDesktopStoreDesktopStoreCreate({
    required String path,
    required String password,
  }) async => store.clear();

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async {
    final value = store[key];
    afterRead?.call(key);
    return value;
  }

  @override
  Future<List<DesktopStoreEntry>>
  crateApiDesktopStoreDesktopStoreReadAll() async => [
    for (final MapEntry(:key, :value) in store.entries)
      DesktopStoreEntry(key: key, value: value),
  ];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async => store[key] = value;

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async => store.remove(key);

  @override
  String crateApiBackupSuggestBackupPassphrase() =>
      'orbit velvet canyon lantern meadow flame harbor quiet sketch tunnel amber violin';

  @override
  void crateApiAppInitStorage({
    required String logDir,
    required String vaultsDir,
  }) {}

  @override
  OldVaultFacts? crateApiOldVaultOldVaultFacts({required List<int> material}) =>
      const OldVaultFacts(name: 'Grants', threshold: 2, members: 3);

  @override
  OldVaultFacts? crateApiOldVaultOldInviteFacts({required String invite}) =>
      const OldVaultFacts(name: 'Treasury', threshold: 2, members: 2);

  @override
  rust.VaultSummary crateApiVaultVaultSummary({required List<int> material}) {
    if (!listEquals(material, newMaterial)) throw StateError('old material');
    return const rust.VaultSummary(
      name: 'New fund',
      vaultId: newVaultId,
      threshold: 2,
      members: [],
      network: 'main',
    );
  }

  @override
  rust.InviteInfo crateApiVaultParseInvite({required String invite}) {
    if (isOldInvite(invite)) throw StateError('old invite');
    return super.crateApiVaultParseInvite(invite: invite);
  }

  @override
  Future<VaultLog> crateApiVaultLogLoadVaultLog({
    required List<int> seeds,
    required List<int> material,
  }) async {
    checked.add(material);
    if (logError case final error?) throw error;
    return VaultLog(
      newerVersionEntries: 0,
      sharedNames: const [],
      backedUp: const [],
      moves: const [],
      updatedMaterial: updatedMaterial,
    );
  }

  @override
  Future<List<ops.UnapprovedSpendDetail>>
  crateApiVaultOpsUnapprovedSpendDetails({
    required ops.VaultSource source,
    required String lightwalletdUrl,
  }) async {
    if (overviewError case final error?) throw error;
    return unapproved;
  }

  @override
  Future<List<String>> crateApiVaultOpsSpentTxids({
    required ops.VaultSource source,
    required String lightwalletdUrl,
  }) async {
    if (overviewError case final error?) throw error;
    return {
      for (final spend in unapproved) spend.txid,
      for (final out in moneyOut) out.txid,
    }.toList();
  }

  @override
  Future<List<ops.MoneyOut>> crateApiVaultOpsMoneyOutOnChain({
    required ops.VaultSource source,
    required String lightwalletdUrl,
  }) async {
    if (chainError case final error?) throw error;
    return moneyOut;
  }

  @override
  Future<List<ops.ProposalInfo>> crateApiVaultOpsListProposals({
    required ops.VaultSource source,
    required String lightwalletdUrl,
  }) async {
    checked.add(source.bytes);
    return proposals;
  }

  @override
  rust.VaultSummary crateApiLinkedLinkedVaultSummary({
    required List<int> view,
  }) => const rust.VaultSummary(
    name: 'Linked fund',
    vaultId: linkedVaultId,
    threshold: 2,
    members: [],
    network: 'main',
  );

  @override
  LinkedVaultInfo crateApiLinkedLinkedVaultInfo({required List<int> view}) =>
      const LinkedVaultInfo(
        ownerHex: 'me',
        relayUrl: 'https://relay.example',
        labelHex: 'aa',
      );

  Object? linkedFails;

  @override
  Future<VaultLog> crateApiLinkedLoadLinkedVaultLog({
    required List<int> seeds,
    required List<int> view,
  }) async {
    if (linkedFails case final e?) throw e;
    return const VaultLog(
      newerVersionEntries: 0,
      sharedNames: [],
      backedUp: [],
      moves: [],
    );
  }

  @override
  void crateApiTorTorSetDormant({required bool dormant}) {}

  @override
  Future<List<LinkedComputer>> crateApiLinkLinkedComputers({
    required List<int> seeds,
    required List<int> material,
  }) async => const [];

  @override
  String crateApiVaultIdentityPublicKey({required List<int> seeds}) => 'me';

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add('${invocation.memberName}');
    return super.noSuchMethod(invocation);
  }
}

class OldPhone {
  OldPhone._(this.support, this._fixture);

  final Directory support;
  final Map<String, dynamic> _fixture;
  final List<String> notified = [];
  final api = OldPhoneApi();

  Map<String, String> get secure =>
      Map<String, String>.from(_fixture['secure'] as Map);

  Map<String, String> get files =>
      Map<String, String>.from(_fixture['files'] as Map);

  String vault(String name) => (_fixture['vaults'] as Map)[name] as String;

  static Future<OldPhone> start() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final phone = OldPhone._(
      Directory.systemTemp.createTempSync('zafe-old-phone'),
      jsonDecode(File(kOldPhoneFixture).readAsStringSync())
          as Map<String, dynamic>,
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => phone.support.path,
    );
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    messenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async {
        if (call.method == 'show') {
          phone.notified.add('${(call.arguments as Map)['title']}');
        }
        return call.method == 'initialize' ? true : null;
      },
    );
    if (bridgeLibrary case final library?) {
      await RustLib.init(externalLibrary: ExternalLibrary.open(library));
    } else {
      RustLib.initMock(api: phone.api);
    }
    return phone;
  }

  Future<void> updatedFrom0131({
    required List<String> vaults,
    String? active,
    bool recovering = false,
    bool alsoNew = false,
    bool alsoLinked = false,
    Map<String, Object> prefs = const {},
  }) async {
    for (final f in support.listSync()) {
      f.deleteSync(recursive: true);
    }
    notified.clear();
    final ids = [for (final name in vaults) vault(name)];
    for (final MapEntry(key: path, value: body) in files.entries) {
      final here = ids.any(path.contains);
      if (!here && !(recovering && path.startsWith('recovery/'))) continue;
      File('${support.path}/$path')
        ..createSync(recursive: true)
        ..writeAsBytesSync(base64Decode(body));
    }
    SharedPreferences.setMockInitialValues({
      if (active != null)
        kActiveVaultKey: active == 'new' ? newVaultId : vault(active),
      ...prefs,
    });
    final paths = await ZafePaths.get();
    CrashLog.instance = CrashLog.forDir(
      paths.diagnosticsDir,
      isBackground: true,
    );
    initStorage(logDir: paths.logDir, vaultsDir: paths.vaultsDir);
    await desktopStoreCreate(
      path: '${support.path}/secrets.bin',
      password: 'four unrelated words here',
    );
    for (final MapEntry(:key, :value) in secure.entries) {
      final here = ids.any(key.contains);
      if (here || (recovering && key.startsWith('zafe_recovery_'))) {
        await desktopStoreWrite(key: key, value: value);
      }
    }
    if (alsoNew) {
      await desktopStoreWrite(
        key: 'zafe_vault_${newVaultId}_identity',
        value: base64Encode(List.filled(96, 5)),
      );
      await desktopStoreWrite(
        key: 'zafe_vault_${newVaultId}_material',
        value: base64Encode(newMaterial),
      );
    }
    if (alsoLinked) {
      for (final field in ['identity', 'view']) {
        await desktopStoreWrite(
          key: 'zafe_vault_${linkedVaultId}_$field',
          value: base64Encode(List.filled(96, 6)),
        );
      }
    }
    await desktopStoreWrite(
      key: 'zafe_vaults',
      value: jsonEncode([
        ...ids,
        if (alsoNew) newVaultId,
        if (alsoLinked) linkedVaultId,
      ]),
    );
  }

  Future<Map<String, String>> kept() async => {
    for (final f in support.listSync(recursive: true).whereType<File>())
      if (files.containsKey(_name(f)))
        _name(f): base64Encode(f.readAsBytesSync()),
    for (final entry in await desktopStoreReadAll())
      if (secure.containsKey(entry.key) && entry.key != 'zafe_vaults')
        'secure:${entry.key}': entry.value,
  };

  String _name(File f) => f.path.substring(support.path.length + 1);

  String diagnostics() => [
    for (final f in support.listSync(recursive: true).whereType<File>())
      if (_name(f).startsWith('diagnostics/')) f.readAsStringSync(),
  ].join('\n');

  Future<ProviderContainer> launch() async => ProviderContainer(
    overrides: [
      vaultBootstrapProvider.overrideWithValue(await VaultBootstrap.load()),
    ],
  );

  void dispose() => support.deleteSync(recursive: true);
}
