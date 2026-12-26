import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/signers/safety_words.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/storage/zafe_secure_store.dart';
import '../features/onboarding/leave_setup.dart' show offerUnfinished;
import '../core/theme/app_theme.dart';
import '../features/settings/relay_picker.dart';
import '../features/settings/zcash_server_screen.dart' show endpointHost;
import '../providers/endpoints_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../rust/api/linked.dart' as linked_api;
import 'desk_scene.dart' show deskHasLargeText;
import 'desk_onboarding.dart';
import 'desk_unlinked.dart';
import 'desktop_kit.dart';
import 'gradient_fill.dart';

const kLinkWordsTime = Duration(minutes: 2);

const kNotLinkedNote = 'Not linked. Show a new code and scan again.';

String _pendingJson(Uint8List seeds, String code, Uint8List? pinned) =>
    jsonEncode({
      'seeds': base64Encode(seeds),
      'code': code,
      if (pinned != null) 'pinned': base64Encode(pinned),
    });

bool _offline(Object e) =>
    e is ZafeError &&
    const {
      ZafeErrorKind.network,
      ZafeErrorKind.networkTimeout,
      ZafeErrorKind.tls,
      ZafeErrorKind.torConnecting,
      ZafeErrorKind.torFailed,
    }.contains(e.kind);

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<void> dropPendingLink() async {
  final store = ZafeSecureStore.instance;
  final String? raw;
  try {
    raw = await store.readPendingLink();
  } catch (e) {
    debugPrint('pending link unreadable: $e');
    return;
  }
  if (raw == null) return;
  try {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final pinned = json['pinned'] as String?;
    final seeds = base64Decode(json['seeds'] as String);
    final kept = (await store.readAll()).any(
      (v) => v.identity != null && _same(v.identity!, seeds),
    );
    if (kept) {
      await store.writePendingLink(null);
      return;
    }
    await linked_api.abandonLink(
      seeds: seeds,
      code: json['code'] as String,
      pinned: pinned == null ? null : base64Decode(pinned),
    );
  } catch (e) {
    if (_offline(e)) return;
    debugPrint('dropping a pending link: $e');
  }
  await store.writePendingLink(null);
}

String deskLinkProblem(Object e) {
  if (e is ZafeError) {
    switch (e.kind) {
      case ZafeErrorKind.linkExpired:
        return 'That code expired. Scan the new one.';
      case ZafeErrorKind.relayOutdated:
        return 'This server can\'t link computers yet.';
      default:
        break;
    }
  }
  return zafeErrorMessage(e, fallback: kNotLinkedNote);
}

enum DeskLinkPhase { code, words, waiting }

class DeskLinkView extends StatelessWidget {
  const DeskLinkView({
    super.key,
    required this.phase,
    required this.code,
    required this.host,
    required this.secondsLeft,
    required this.words,
    required this.onBack,
    required this.onChangeServer,
    required this.onMatch,
    required this.onMismatch,
    this.note,
    this.noteIsError = false,
  });

  final DeskLinkPhase phase;
  final String? code;
  final String host;
  final int secondsLeft;
  final List<String> words;
  final VoidCallback onBack;
  final VoidCallback onChangeServer;
  final VoidCallback onMatch;
  final VoidCallback onMismatch;
  final String? note;
  final bool noteIsError;

  @override
  Widget build(BuildContext context) =>
      phase == DeskLinkPhase.code ? _code(context) : _words(context);

  Widget _code(BuildContext context) {
    final d = context.desk;
    final left = secondsLeft < 0 ? 0 : secondsLeft;
    final clock = '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}';
    final steps = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'On your phone',
          style: DesktopType.bodyStrong.copyWith(color: d.ink),
        ),
        const SizedBox(height: 4),
        Text(
          'Signers › Link a computer, then scan this.',
          style: DesktopType.body.copyWith(color: d.inkSecondary),
        ),
        const SizedBox(height: 14),
        Semantics(
          liveRegion: false,
          child: Text(
            code == null ? 'No code yet' : 'Expires in $clock',
            style: DesktopType.body.copyWith(color: d.muted),
          ),
        ),
      ],
    );
    final qr = code == null
        ? Container(
            width: 236,
            height: 236,
            decoration: BoxDecoration(
              color: d.surfaceSunk,
              borderRadius: BorderRadius.circular(22),
            ),
          )
        : DeskQrCard(data: code!, semanticsLabel: 'Link code');
    return DeskSplit(
      art: 'link_window',
      onBack: onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DeskHeading(
            title: 'Link to your phone',
            sub:
                'This computer will see the vault and draft payments. Your '
                'phone approves.',
          ),
          const SizedBox(height: 24),
          LayoutBuilder(
            builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(1);
              if (box.maxWidth - 258 < 170 * scale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [qr, const SizedBox(height: 18), steps],
                );
              }
              return Row(
                children: [
                  qr,
                  const SizedBox(width: 22),
                  Expanded(child: steps),
                ],
              );
            },
          ),
          if (note != null)
            DeskNote(note!, color: noteIsError ? d.destructiveText : null),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Server · $host',
                  style: DesktopType.body.copyWith(color: d.muted),
                ),
              ),
              DeskLink('Change', onTap: onChangeServer),
            ],
          ),
        ],
      ),
    );
  }

  Widget _words(BuildContext context) {
    final d = context.desk;
    final waiting = phase == DeskLinkPhase.waiting;
    final large = deskHasLargeText(context);
    final answer = waiting
        ? Semantics(
            liveRegion: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const DeskPulse(),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Waiting for your phone',
                    style: DesktopType.body.copyWith(color: d.muted),
                  ),
                ),
              ],
            ),
          )
        : Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              DeskButton(
                label: kDontMatch,
                kind: DeskButtonKind.ghost,
                onPressed: onMismatch,
              ),
              DeskButton(
                label: kComparedAndMatch,
                large: true,
                onPressed: onMatch,
              ),
            ],
          );
    return Focus(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          onBack();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: d.window,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: GradientFill(
                  RadialGradient(
                    center: const Alignment(0, -0.08),
                    radius: 0.8,
                    colors: [Color.lerp(d.window, d.brandText, 0.1)!, d.window],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          24,
                          large ? 64 : 80,
                          24,
                          large ? 24 : 40,
                        ),
                        child: Column(
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                'Same words on your phone?',
                                textAlign: TextAlign.center,
                                style: DesktopType.wordsTitle.copyWith(
                                  color: d.ink,
                                ),
                              ),
                            ),
                            SizedBox(height: large ? 24 : 60),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 14,
                              runSpacing: 14,
                              children: [
                                for (var i = 0; i < words.length; i++)
                                  DeskWordCard(
                                    index: i + 1,
                                    word: words[i],
                                    isTight: large,
                                  ),
                              ],
                            ),
                            if (!large) ...[const SizedBox(height: 34), answer],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (large)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                      child: answer,
                    ),
                ],
              ),
            ),
            Positioned(
              left: 30,
              top: 30,
              child: DeskHover(
                semanticsLabel: 'Back',
                onTap: onBack,
                builder: (context, hover) => Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: hover ? d.surface : d.surface.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: d.line),
                  ),
                  alignment: Alignment.center,
                  child: DeskIcon(DeskIcons.back, color: d.ink),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DeskLinkScreen extends ConsumerStatefulWidget {
  const DeskLinkScreen({super.key});

  @override
  ConsumerState<DeskLinkScreen> createState() => _DeskLinkScreenState();
}

class _DeskLinkScreenState extends ConsumerState<DeskLinkScreen> {
  final _store = ZafeSecureStore.instance;
  late String _server;
  linked_api.PendingLinkInfo? _info;
  linked_api.LinkHello? _hello;
  DateTime? _deadline;
  DeskLinkPhase _phase = DeskLinkPhase.code;
  String? _note;
  bool _noteIsError = false;
  bool _pollTrouble = false;
  int _gen = 0;
  Timer? _tick;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _server = ref.read(endpointsProvider).relayUrl;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    unawaited(_start());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _gen++;
    if (!_done) _abandonCurrent();
    super.dispose();
  }

  Future<void> _start() async {
    await dropPendingLink();
    if (mounted) _newCode();
  }

  void _newCode({String? note, bool error = false}) {
    _abandonCurrent();
    _gen++;
    final gen = _gen;
    linked_api.PendingLinkInfo? info;
    String? problem;
    try {
      info = linked_api.newLinkCode(server: _server);
    } catch (e) {
      problem = deskLinkProblem(e);
    }
    setState(() {
      _info = info;
      _hello = null;
      _deadline = null;
      _phase = DeskLinkPhase.code;
      _note = problem ?? note;
      _noteIsError = problem != null || error;
      _pollTrouble = false;
    });
    if (info == null) return;
    unawaited(
      _store.writePendingLink(_pendingJson(info.seeds, info.code, null)),
    );
    unawaited(_pollHello(gen, info));
  }

  Future<void> _pollHello(int gen, linked_api.PendingLinkInfo info) async {
    while (mounted && gen == _gen) {
      try {
        final hello = await linked_api.awaitLinkHello(
          seeds: info.seeds,
          code: info.code,
        );
        if (!mounted || gen != _gen) return;
        if (hello != null) {
          await _store.writePendingLink(
            _pendingJson(info.seeds, info.code, hello.pinned),
          );
          if (!mounted || gen != _gen) {
            unawaited(_abandon(info, hello));
            return;
          }
          setState(() {
            _hello = hello;
            _phase = DeskLinkPhase.words;
            _deadline = DateTime.now().add(kLinkWordsTime);
            _note = null;
          });
          return;
        }
        if (_pollTrouble) {
          setState(() {
            _pollTrouble = false;
            _note = null;
          });
        }
      } catch (e) {
        if (!mounted || gen != _gen) return;
        if (e is ZafeError && e.kind == ZafeErrorKind.linkExpired) {
          _newCode();
          return;
        }
        if (e is ZafeError && e.kind == ZafeErrorKind.linkContested) {
          _newCode(note: deskLinkProblem(e), error: true);
          return;
        }
        setState(() {
          _note = deskLinkProblem(e);
          _noteIsError = true;
          _pollTrouble = true;
        });
        if (e is ZafeError && e.kind == ZafeErrorKind.relayOutdated) return;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  void _onTick() {
    if (!mounted) return;
    final now = DateTime.now();
    final info = _info;
    if (_phase == DeskLinkPhase.code &&
        info != null &&
        now.millisecondsSinceEpoch ~/ 1000 >= info.expiresAt.toInt()) {
      _newCode();
      return;
    }
    final deadline = _deadline;
    if (_phase != DeskLinkPhase.code &&
        deadline != null &&
        now.isAfter(deadline)) {
      _fail('That code expired. Scan the new one.');
      return;
    }
    setState(() {});
  }

  void _match() {
    final info = _info;
    final hello = _hello;
    if (info == null || hello == null) return;
    setState(() => _phase = DeskLinkPhase.waiting);
    unawaited(_pollMaterial(_gen, info, hello));
  }

  Future<void> _pollMaterial(
    int gen,
    linked_api.PendingLinkInfo info,
    linked_api.LinkHello hello,
  ) async {
    while (mounted && gen == _gen) {
      try {
        final view = await linked_api.awaitLinkMaterial(
          seeds: info.seeds,
          code: info.code,
          pinned: hello.pinned,
        );
        if (!mounted || gen != _gen) return;
        if (view != null) {
          await _finish(info, view);
          return;
        }
      } catch (e) {
        if (!mounted || gen != _gen) return;
        if (!_offline(e)) {
          _fail(deskLinkProblem(e));
          return;
        }
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<void> _finish(linked_api.PendingLinkInfo info, Uint8List view) async {
    final String id;
    try {
      final linked = linked_api.linkedVaultSummary(view: view).vaultId;
      await ref
          .read(vaultProvider.notifier)
          .addLinkedVault(vaultId: linked, identity: info.seeds, view: view);
      id = ref.read(vaultProvider).activeId ?? linked;
    } on KeyIsHere {
      _fail('This computer is already a signer of that vault.');
      return;
    } on UnfinishedHere catch (e) {
      _fail('This computer has an unfinished setup of this vault.');
      if (mounted) await offerUnfinished(context, ref, e.vaultId);
      return;
    } catch (e) {
      _fail(deskLinkProblem(e));
      return;
    }
    _done = true;
    _gen++;
    ref.invalidate(proposalsProvider);
    await ref.read(unlinkedDaysProvider.notifier).clear(id);
    await _store.writePendingLink(null);
    if (mounted) context.go('/home');
  }

  void _fail(String note) => _newCode(note: note, error: true);

  void _abandonCurrent() {
    final info = _info;
    if (info != null) unawaited(_abandon(info, _hello));
  }

  Future<void> _abandon(
    linked_api.PendingLinkInfo info,
    linked_api.LinkHello? hello,
  ) async {
    try {
      await linked_api.abandonLink(
        seeds: info.seeds,
        code: info.code,
        pinned: hello?.pinned,
      );
      final stored = await _store.readPendingLink();
      if (stored != null &&
          (jsonDecode(stored) as Map<String, dynamic>)['code'] == info.code) {
        await _store.writePendingLink(null);
      }
    } catch (e) {
      debugPrint('abandoning the link failed: $e');
    }
  }

  void _back() {
    _gen++;
    _abandonCurrent();
    _done = true;
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/home');
    }
  }

  Future<void> _changeServer() async {
    final choice = await showRelayPicker(
      context,
      title: 'Server',
      selectedUrl: _server,
      askToken: false,
    );
    if (choice == null || !mounted || choice.url == _server) return;
    _server = choice.url;
    _newCode();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final left = info == null
        ? 0
        : info.expiresAt.toInt() -
              DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return DeskLinkView(
      phase: _phase,
      code: info?.code,
      host: endpointHost(_server),
      secondsLeft: left,
      words: _hello?.words.split(RegExp(r'\s+')) ?? const [],
      note: _note,
      noteIsError: _noteIsError,
      onBack: _back,
      onChangeServer: () => unawaited(_changeServer()),
      onMatch: _match,
      onMismatch: () => _fail(kNotLinkedNote),
    );
  }
}
