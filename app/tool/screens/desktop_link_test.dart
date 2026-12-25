import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/core/errors/zafe_error_copy.dart' show kFinishOnPhone;
import 'package:zafe/src/core/config/endpoints.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/theme/material_theme.dart';
import 'package:zafe/src/desktop/desk_home.dart' show DeskHome;
import 'package:zafe/src/desktop/desk_link.dart';
import 'package:zafe/src/desktop/desk_send_to_phone.dart';
import 'package:zafe/src/desktop/desk_unlinked.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/desktop/desktop_page.dart';
import 'package:zafe/src/desktop/desktop_routes.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/features/proposals/left_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/features/settings/settings_screen.dart';
import 'package:zafe/src/features/signers/change_model.dart' show kSwitchLabel;
import 'package:zafe/src/features/signers/signers_screen.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/member_names_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/sent_before_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust_ops;
import 'package:zafe/src/rust/api/members.dart' as members;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/api/vault.dart' as rust;

import '../../test/support/fakes.dart'
    show FakeSentBefore, change, emptyPreferences, mockBridge;
import '../../test/support/payments.dart' show sentBeforeTheChange;
import 'desktop_render_test.dart' show loadDesktopFonts;
import 'desktop_cases.dart' show previewSizes;

const _owner =
    'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const _bob = '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const _cara =
    'c84d1e0f9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b9c8d7e6f5a4be8d7';
const _addr =
    'u1k3v8m2qa9xw4tzl0pd7hn3cr5ye2jf6g8suv0m4x7nq2w9e5rt3yp8kd6ls1ah4zc7vb0nm2qj5wx8ef3gt6ry9uk4dp7hs0la2zv5cn8bm1qm4ex7rt0yu3ip6od9fs2gh5jk8lz4kd8sw2m9xf6d8s0a';
const _height = 3600000;
const _code =
    'zafe-link-v1:9f2c4a1e7b3d5c6f8a0b2d4e6f8a1c3e5b7d9f0a2c4e6a8b0d2f4a6c8e0b2d4f'
    '6c696e75782d68747470733a2f2f72656c61792e7a6166652e63617368';

rust.ProposalInfo _p(
  String id, {
  rust.ProposalStage stage = rust.ProposalStage.open,
  String author = _bob,
  List<String> approvals = const [_bob],
  rust.MyVote myVote = rust.MyVote.none,
  int expiryHeight = _height + 6 * 1152,
  String? txid,
}) => rust.ProposalInfo(
  id: id,
  author: author,
  isMine: author == _owner,
  payments: [
    rust.PaymentInfo(
      address: _addr,
      amountZat: BigInt.from(1250000000),
      memo: 'Grant: Q4 audit milestone',
    ),
  ],
  totalZat: BigInt.from(1250000000),
  stage: stage,
  approvals: approvals,
  rejections: const [],
  myVote: myVote,
  threshold: 2,
  rejectionThreshold: 2,
  createdAt: BigInt.from(1796000000),
  txid: txid,
  expiryHeight: expiryHeight,
  sendsAtHeight: null,
  holdsZat: BigInt.zero,
  steps: const [],
  cancelSigners: const [],
  sentAnyway: false,
  oneMemberCancels: false,
  competesWith: const [],
  nobodyAskedToCancel: false,
);

final _proposals = [
  _p('open'),
  _p(
    'mine',
    author: _owner,
    approvals: const [_owner],
    myVote: rust.MyVote.approved,
  ),
  _p(
    'ready',
    stage: rust.ProposalStage.approved,
    approvals: const [_bob, _owner],
    myVote: rust.MyVote.approved,
    author: _owner,
  ),
  _p(
    'collect',
    stage: rust.ProposalStage.approved,
    approvals: const [_bob, _cara],
    myVote: rust.MyVote.approved,
  ),
  _p('repropose', author: _owner, myVote: rust.MyVote.approved),
  _p('expired', expiryHeight: _height - 10),
  _p('cancelled', stage: rust.ProposalStage.cancelled, author: _owner),
  _p(
    'sent',
    stage: rust.ProposalStage.sent,
    approvals: const [_bob, _owner],
    myVote: rust.MyVote.approved,
    txid: '9f2c4a1e7b3d5c6f8a0b2d4e6f8a1c3e5b7d9f0a2c4e6a8b0d2f4a6c8e0b2d4f',
  ),
];

rust.Balance get _balance => rust.Balance(
  height: _height,
  tipTimeSecs: BigInt.zero,
  spendableZat: BigInt.from(4237485000),
  heldZat: BigInt.zero,
  totalZat: BigInt.from(4237485000),
);

class _State extends VaultState {
  const _State({required this.linked});

  final bool linked;

  @override
  String? get activeId => 'v';

  @override
  Uint8List? get identity => Uint8List(32);

  @override
  Uint8List? get material => linked ? null : Uint8List(32);

  @override
  Uint8List? get view => linked ? Uint8List(32) : null;

  @override
  rust.VaultSummary? get summary => const rust.VaultSummary(
    vaultId: 'v',
    name: 'Ops fund',
    network: 'test',
    threshold: 2,
    members: [_owner, _bob, _cara],
    birthdayHeight: 2,
  );

  @override
  String? get myKeyHex => _owner;

  @override
  rust.Balance? get balance => _balance;
}

class _Vault extends VaultNotifier {
  _Vault(this.linked);
  final bool linked;

  @override
  VaultState build() => _State(linked: linked);
}

class _Proposals extends ProposalsNotifier {
  _Proposals([this.items = const [], this.error]);
  final List<rust.ProposalInfo> items;
  final Object? error;

  @override
  ProposalsState build() =>
      ProposalsState(items: items, loaded: true, error: error);

  @override
  Future<void> refresh() async {}
}

class _Received extends ReceivedNotifier {
  @override
  ReceivedState build() => const ReceivedState(loaded: true);
}

class _Privacy extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

class _Endpoints extends EndpointsNotifier {
  @override
  ZafeEndpoints build() => const ZafeEndpoints(
    relayUrl: 'https://relay.zafe.cash',
    lightwalletdUrl: 'https://zec.rocks:443',
  );
}

class _Unlinked extends UnlinkedDays {
  _Unlinked(this.days);
  final Map<String, DateTime> days;

  @override
  Map<String, DateTime> build() => days;

  @override
  Future<void> mark(String vaultId) async {
    if (!state.containsKey(vaultId)) {
      state = {...state, vaultId: DateTime(2026, 12, 9)};
    }
  }
}

List<Override> _base({
  required bool linked,
  List<rust.ProposalInfo> items = const [],
  Object? relayError,
  Map<String, DateTime> unlinked = const {},
  rust.SentBefore before = const rust.SentBefore(payments: [], unlogged: []),
}) => [
  sentBeforeProvider.overrideWith(() => FakeSentBefore(before)),
  vaultProvider.overrideWith(() => _Vault(linked)),
  proposalsProvider.overrideWith(() => _Proposals(items, relayError)),
  receivedProvider.overrideWith(_Received.new),
  privacyModeProvider.overrideWith(_Privacy.new),
  signerNamesProvider.overrideWithValue(SignerNames.none),
  endpointsProvider.overrideWith(_Endpoints.new),
  unlinkedDaysProvider.overrideWith(() => _Unlinked(unlinked)),
];

GoRouter _router(String at) => GoRouter(
  initialLocation: at,
  routes: desktopRoutes([
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => shell,
      branches: [
        for (final (path, screen) in const [
          ('/home', DeskHome()),
          ('/activity', ActivityScreen()),
          ('/signers', SignersScreen()),
          ('/settings', SettingsScreen()),
        ])
          StatefulShellBranch(
            routes: [GoRoute(path: path, builder: (_, _) => screen)],
          ),
      ],
    ),
    GoRoute(
      path: '/proposal/:id',
      builder: (_, s) => ProposalScreen(id: s.pathParameters['id']!),
    ),
    GoRoute(
      path: '/left/:txid',
      pageBuilder: (_, s) => DeskRoutePage(
        child: DeskLegacyPage(
          child: LeftScreen(txid: s.pathParameters['txid']!),
        ),
      ),
    ),
    GoRoute(path: '/send', builder: (_, _) => const SendScreen()),
    GoRoute(path: '/status', builder: (_, _) => const SyncStatusScreen()),
    GoRoute(path: '/receive', builder: (_, _) => const ReceiveScreen()),
  ]),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _save(WidgetTester tester, GlobalKey boundary, File file) async {
  final image =
      await (boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage();
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  file.writeAsBytesSync(bytes!.buffer.asUint8List());
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required Key key,
  required List<Override> overrides,
  required AppThemeData theme,
  required double scale,
  required GlobalKey boundary,
  GoRouter? router,
  Widget Function()? child,
}) => tester.pumpWidget(
  ProviderScope(
    key: key,
    overrides: overrides,
    child: router != null
        ? MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: theme == AppThemeData.dark
                ? buildMaterialDarkTheme()
                : buildMaterialLightTheme(),
            routerConfig: router,
            builder: (context, app) => RepaintBoundary(
              key: boundary,
              child: AppTheme(
                data: theme,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    disableAnimations: true,
                  ),
                  child: app!,
                ),
              ),
            ),
          )
        : MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme == AppThemeData.dark
                ? buildMaterialDarkTheme()
                : buildMaterialLightTheme(),
            builder: (context, app) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: app!,
            ),
            home: RepaintBoundary(
              key: boundary,
              child: AppTheme(data: theme, child: child!()),
            ),
          ),
  ),
);

const _memberOnly = {
  'Approve',
  'Approve and send',
  'Approved',
  'Decline',
  'Send now',
  'Propose payment',
  'Propose again',
  'Cancel payment',
  'Back up',
  'Back up now',
  'Move to another server',
  'See the move',
  'Move',
  'Open the cancellation',
  'Move funds back to the vault',
  'Restore vault on the server',
  'Follow the server instead',
  'Review payment',
  'New payment',
  'Approve the change',
  'Approve the new signer',
  'Compare safety words',
  'Tell them',
  'Take back',
  'Show invite',
  'Ask to cancel the change',
  'Add a signer',
  'Link a computer',
};

Set<String> _texts(WidgetTester tester) => {
  for (final r in tester.widgetList<RichText>(find.byType(RichText)))
    r.text.toPlainText().trim(),
};

Widget _overScrim(Widget dialog) => Builder(
  builder: (context) => Stack(
    children: [
      Positioned.fill(child: ColoredBox(color: context.desk.window)),
      Positioned.fill(child: ColoredBox(color: context.desk.scrim)),
      Center(
        child: Padding(padding: const EdgeInsets.all(24), child: dialog),
      ),
    ],
  ),
);

const _changedSigners = ZafeError(
  kind: ZafeErrorKind.linkedVaultChanged,
  message: '',
  endpoint: ZafeEndpoint.relay,
);

const _phoneFirst = ZafeError(
  kind: ZafeErrorKind.linkedVaultPhoneFirst,
  message: '',
  endpoint: ZafeEndpoint.relay,
);

class _Address extends VaultAddressNotifier {
  _Address(this.moved, {required this.phoneTold});
  final bool moved;
  final bool phoneTold;

  @override
  AsyncValue<String?> build() => moved
      ? AsyncError(phoneTold ? _changedSigners : _phoneFirst, StackTrace.empty)
      : const AsyncData(_addr);
}

class _Changes extends MemberChangesNotifier {
  _Changes(this.changes);
  final List<members.MemberChangeInfo> changes;

  @override
  MemberChangesState build() =>
      MemberChangesState(changes: changes, loaded: true);

  @override
  Future<void> refresh() async {}

  @override
  void refreshSoon() {}
}

void main() {
  testWidgets('linked computer: frames 30 to 34 and view mode', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    debugDisableShadows = false;
    mockBridge();
    emptyPreferences();
    await tester.runAsync(loadDesktopFonts);
    final out = Directory(
      Platform.environment['DESKTOP_PREVIEW_OUT'] ?? 'build/desktop_preview',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    final only = Platform.environment['DESKTOP_ONLY'];
    bool want(String n) => only == null || n.startsWith(only);
    final problems = <String>[];
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    void collect(String name) {
      for (final e in errors) {
        problems.add('$name: ${e.exceptionAsString().split('\n').first}');
      }
      errors.clear();
    }

    DeskLinkView link(
      DeskLinkPhase phase, {
      String? note,
      bool error = false,
    }) => DeskLinkView(
      phase: phase,
      code: _code,
      host: 'relay.zafe.cash',
      secondsLeft: 118,
      words: const ['lamp', 'river', 'onion', 'quiz'],
      note: note,
      noteIsError: error,
      onBack: () {},
      onChangeServer: () {},
      onMatch: () {},
      onMismatch: () {},
    );
    DeskSendToPhoneView draft(DeskDraftPhase phase, {String? error}) =>
        DeskSendToPhoneView(
          phase: phase,
          payments: [
            rust_ops.PaymentInput(
              address: _addr,
              amountZat: BigInt.from(1250000000),
              memo: '',
            ),
          ],
          uri: 'zcash:$_addr?amount=12.5',
          error: error,
          onShowCode: () {},
          onSendAgain: () {},
          onDone: () {},
        );
    final frames = <String, Widget Function()>{
      'link-30-code': () => link(DeskLinkPhase.code),
      'link-30-mismatch': () =>
          link(DeskLinkPhase.code, note: kNotLinkedNote, error: true),
      'link-31-words': () => link(DeskLinkPhase.words),
      'link-31-waiting': () => link(DeskLinkPhase.waiting),
      'link-33-waiting': () => _overScrim(draft(DeskDraftPhase.waiting)),
      'link-33-missed': () => _overScrim(draft(DeskDraftPhase.missed)),
      'link-33-failed': () => _overScrim(
        draft(
          DeskDraftPhase.failed,
          error:
              'Can\'t reach the vault server. Check your connection and '
              'try again.',
        ),
      ),
      'link-33-code': () => _overScrim(draft(DeskDraftPhase.code)),
      'link-34-unlinked': () => DeskUnlinkedView(
        vaultName: 'Ops fund',
        on: DateTime(2026, 12, 9),
        onLinkAgain: () {},
        onRemove: () {},
      ),
    };
    for (final MapEntry(key: name, value: build) in frames.entries) {
      if (!want(name)) continue;
      for (final (size, scale, tag) in previewSizes) {
        for (final (theme, data) in [
          ('light', AppThemeData.light),
          ('dark', AppThemeData.dark),
        ]) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          final boundary = GlobalKey();
          await _pumpApp(
            tester,
            key: ValueKey('$name$tag$theme'),
            overrides: _base(linked: true),
            theme: data,
            scale: scale,
            boundary: boundary,
            child: build,
          );
          await _settle(tester);
          collect('$name$tag-$theme');
          await _save(
            tester,
            boundary,
            File('${out.path}/$name$tag-$theme.png'),
          );
        }
      }
    }

    final routes = [
      '/home',
      '/activity',
      '/signers',
      '/settings',
      '/send',
      '/status',
      '/receive',
      for (final p in _proposals) '/proposal/${p.id}',
    ];
    final seen = <String, Set<String>>{};
    for (final linked in [true, false]) {
      for (final at in routes) {
        final name =
            'link-32${linked ? '' : '-member'}${at.replaceAll('/', '-')}';
        if (!want(name) && !want('sweep')) continue;
        final shots = linked && (at == '/home' || at == '/send');
        for (final (size, scale, tag) in [
          previewSizes.first,
          if (shots) ...previewSizes.skip(1),
        ]) {
          for (final (theme, data) in [
            ('light', AppThemeData.light),
            if (shots) ('dark', AppThemeData.dark),
          ]) {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            final boundary = GlobalKey();
            await _pumpApp(
              tester,
              key: ValueKey('$name$tag$theme'),
              overrides: _base(linked: linked, items: _proposals),
              theme: data,
              scale: scale,
              boundary: boundary,
              router: _router(at),
            );
            await _settle(tester);
            collect('$name$tag-$theme');
            seen.putIfAbsent(name, () => {}).addAll(_texts(tester));
            if (shots) {
              await _save(
                tester,
                boundary,
                File('${out.path}/$name$tag-$theme.png'),
              );
            }
          }
        }
      }
    }
    for (final MapEntry(key: name, value: texts) in seen.entries) {
      final bad = texts.intersection(_memberOnly);
      if (name.contains('-member')) continue;
      if (bad.isNotEmpty) problems.add('$name shows ${bad.join(', ')}');
    }
    if (seen.isNotEmpty) {
      final memberLabels = {
        for (final e in seen.entries)
          if (e.key.contains('-member')) ...e.value.intersection(_memberOnly),
      };
      for (final must in ['New payment', 'Add a signer', 'Link a computer']) {
        if (!memberLabels.contains(must)) {
          problems.add('the member control never showed $must');
        }
      }
      final home = seen['link-32-home'] ?? const {};
      for (final must in [
        'Approve on your phone',
        'Draft a payment',
        'Linked to your phone',
      ]) {
        if (!home.contains(must)) problems.add('linked Home lacks $must');
      }
      if (!(seen['link-32-send'] ?? const {}).contains('Send to phone')) {
        problems.add('the linked composer lacks Send to phone');
      }
    }

    for (final linked in [true, false]) {
      for (final (at, must) in [
        ('/activity', 'Moved to a new address'),
        ('/home', 'Moved to a new address'),
        ('/proposal/paid', 'Audit'),
        ('/proposal/move', 'Moved to a new address'),
        ('/proposal/stopped', 'Venue deposit'),
        ('/left/gone', 'Before a signer change'),
      ]) {
        final name =
            'before${linked ? '' : '-member'}${at.replaceAll('/', '-')}';
        if (!want(name)) continue;
        for (final (size, scale, tag) in previewSizes) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          final boundary = GlobalKey();
          await _pumpApp(
            tester,
            key: ValueKey('$name$tag'),
            overrides: _base(
              linked: linked,
              items: _proposals,
              before: sentBeforeTheChange,
            ),
            theme: AppThemeData.light,
            scale: scale,
            boundary: boundary,
            router: _router(at),
          );
          await _settle(tester);
          collect('$name$tag');
          if (tag.isEmpty && !_texts(tester).any((t) => t.contains(must))) {
            problems.add('$name lacks $must');
          }
          await _save(tester, boundary, File('${out.path}/$name$tag.png'));
        }
      }
    }

    for (final linked in [true, false]) {
      for (final (state, stage, canFollow, must) in [
        (
          'replaced',
          members.MemberChangeStage.waiting,
          false,
          'This address is being replaced',
        ),
        (
          'soon',
          members.MemberChangeStage.done,
          false,
          linked ? kFinishOnPhone : 'in a few minutes',
        ),
        ('switch', members.MemberChangeStage.done, true, kSwitchLabel),
      ]) {
        final name = 'receive${linked ? '-linked' : ''}-$state';
        if (!want(name)) continue;
        final moved = linked && stage == members.MemberChangeStage.done;
        for (final (size, scale, tag) in previewSizes) {
          for (final (theme, data) in [
            ('light', AppThemeData.light),
            ('dark', AppThemeData.dark),
          ]) {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            final boundary = GlobalKey();
            await _pumpApp(
              tester,
              key: ValueKey('$name$tag$theme'),
              overrides: [
                ..._base(
                  linked: linked,
                  items: _proposals,
                  relayError: moved && canFollow ? _changedSigners : null,
                ),
                vaultAddressProvider.overrideWith(
                  () => _Address(moved, phoneTold: canFollow),
                ),
                memberChangesProvider.overrideWith(
                  () => _Changes([
                    change('c1', stage: stage, canFollow: canFollow && !linked),
                  ]),
                ),
              ],
              theme: data,
              scale: scale,
              boundary: boundary,
              router: _router('/receive'),
            );
            await _settle(tester);
            collect('$name$tag-$theme');
            if (!_texts(tester).any((t) => t.contains(must))) {
              problems.add('$name$tag lacks $must');
            }
            await _save(
              tester,
              boundary,
              File('${out.path}/$name$tag-$theme.png'),
            );
          }
        }
      }
    }

    for (final (name, overrides) in [
      (
        'link-34-from-error',
        _base(
          linked: true,
          items: _proposals,
          relayError: const ZafeError(
            kind: ZafeErrorKind.unlinked,
            message: 'revoked',
            endpoint: ZafeEndpoint.relay,
          ),
        ),
      ),
      (
        'link-32-moved',
        _base(
          linked: true,
          items: _proposals,
          relayError: const ZafeError(
            kind: ZafeErrorKind.linkedVaultMoved,
            message: 'moved',
            endpoint: ZafeEndpoint.relay,
          ),
        ),
      ),
      (
        'link-34-frame',
        _base(linked: true, unlinked: {'v': DateTime(2026, 12, 9)}),
      ),
      (
        'link-32-not-here',
        _base(
          linked: true,
          items: _proposals,
          relayError: const ZafeError(
            kind: ZafeErrorKind.notLinkedHere,
            message: '403',
            endpoint: ZafeEndpoint.relay,
          ),
        ),
      ),
    ]) {
      if (!want(name) && !want('sweep')) continue;
      for (final (theme, data) in [
        ('light', AppThemeData.light),
        ('dark', AppThemeData.dark),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        final boundary = GlobalKey();
        await _pumpApp(
          tester,
          key: ValueKey('$name$theme'),
          overrides: overrides,
          theme: data,
          scale: 1,
          boundary: boundary,
          router: _router('/home'),
        );
        await _settle(tester);
        collect('$name-$theme');
        final texts = _texts(tester);
        if (name.startsWith('link-34') && !texts.contains('Link again')) {
          problems.add('$name: no Unlinked screen');
        }
        if (name == 'link-32-not-here' &&
            !texts.any((t) => t.startsWith('Not linked on this server'))) {
          problems.add('$name: no Not linked strip');
        }
        if (name == 'link-32-moved' &&
            !texts.any((t) => t.startsWith('This vault moved servers'))) {
          problems.add('$name: no moved strip');
        }
        if (name.startsWith('link-32') &&
            texts.contains('Server not answering')) {
          problems.add('$name: reads as Server not answering');
        }
        await _save(tester, boundary, File('${out.path}/$name-$theme.png'));
      }
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    FlutterError.onError = previous;
    debugDefaultTargetPlatformOverride = null;
    debugDisableShadows = true;
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
