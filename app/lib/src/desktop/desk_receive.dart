import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../core/theme/app_theme.dart';
import '../providers/vault_address_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import '../core/config/network_config.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/widgets/action_button.dart' show ActionCancelled;
import '../core/widgets/decimal_amount_input_formatter.dart';
import '../features/home/unapproved_spend.dart' show moneyAtRisk;
import '../features/payments/unapproved_words.dart';
import '../features/receive/replaced_address.dart';
import '../features/signers/change_model.dart' show hasLeft, kSwitchLabel;
import '../features/signers/change_screens.dart'
    show followChange, kNotSwitchedYet;
import '../providers/link_problem_provider.dart';
import '../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../rust/api/members.dart' show MemberChangeInfo;
import '../rust/api/payments.dart' as rust;
import 'desktop_dialog.dart';
import 'desktop_kit.dart';
import 'desk_select.dart';
import 'desk_unlinked.dart'
    show
        canFollow,
        followErrorProvider,
        followLinkedMove,
        kFinishOnPhone,
        kHasNewAddress,
        kSwitchToNew;
import 'desktop_page.dart';
import 'desk_dial.dart' show DeskTone;
import 'desk_document.dart' show DeskNext;
import 'desk_scene.dart' show DeskArtScene, deskIsShort;
import 'keeper.dart';

bool _changedSigners(Object? e) =>
    e is ZafeError &&
    (e.kind == ZafeErrorKind.linkedVaultChanged ||
        e.kind == ZafeErrorKind.linkedVaultPhoneFirst);

class DeskReceive extends ConsumerStatefulWidget {
  const DeskReceive({super.key});

  @override
  ConsumerState<DeskReceive> createState() => _DeskReceiveState();
}

class _DeskReceiveState extends ConsumerState<DeskReceive> {
  final _qr = GlobalKey();
  bool _copied = false;
  String? _saved;
  String? _notSwitched;
  bool _switching = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy(String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _save(String name) async {
    final box =
        _qr.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (box == null) return;
    final image = await box.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return;
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-');
    Uri? where;
    try {
      where = await FilePicker.saveFile(
        fileName: 'Zafe-$safe-address.png',
        bytes: data.buffer.asUint8List(),
        mimeType: 'image/png',
        type: FileType.image,
      );
    } catch (_) {
      if (mounted) setState(() => _saved = 'Not saved');
      return;
    }
    if (mounted && where != null) setState(() => _saved = 'Saved');
  }

  Future<void> _switch(Future<String?> Function() follow) async {
    if (_switching) return;
    setState(() {
      _switching = true;
      _notSwitched = null;
    });
    String? problem;
    try {
      problem = await follow();
    } on ActionCancelled {
      problem = null;
    } catch (e) {
      problem = zafeErrorMessage(e);
    }
    if (mounted) {
      setState(() {
        _switching = false;
        _notSwitched = problem;
      });
    }
  }

  Future<String?> _followHere(MemberChangeInfo change) async =>
      await followChange(context, ref, change) ? null : kNotSwitchedYet;

  bool get _hasLeft {
    final held = changeReplacingAddress(ref);
    return held != null && hasLeft(held, ref.watch(vaultProvider).myKeyHex);
  }

  Future<void> _followPhone() async {
    if (_switching) return;
    setState(() => _switching = true);
    await followLinkedMove(ref);
    if (mounted) setState(() => _switching = false);
  }

  Widget _withoutAddress(Object error) {
    if (!_changedSigners(error)) {
      final unsaved = needsBackup(error);
      return _DeskNoAddress(
        art: unsaved ? 'backup_seal' : 'empty_ledger',
        title: unsaved ? 'Back up your key first' : 'No address right now',
        body: unsaved
            ? 'The vault\'s address shows after that.'
            : zafeErrorMessage(error),
        actions: [
          unsaved
              ? DeskButton(
                  label: 'Back up now',
                  large: true,
                  onPressed: () => context.push('/export'),
                )
              : DeskButton(
                  label: 'Try again',
                  kind: DeskButtonKind.secondary,
                  onPressed: () => ref.invalidate(vaultAddressProvider),
                ),
        ],
      );
    }
    final problem = ref.watch(linkProblemProvider);
    if (_hasLeft) {
      return const _DeskNoAddress(
        art: 'link_window',
        title: 'The vault has moved',
        body: kAskForNewAddress,
      );
    }
    if (!canFollow(problem) && !canFollow(error)) {
      return const _DeskNoAddress(
        art: 'link_window',
        title: 'The vault has moved',
        body: kFinishOnPhone,
      );
    }
    final failed = ref.watch(followErrorProvider);
    return _DeskNoAddress(
      art: 'link_window',
      title: kHasNewAddress,
      body: failed,
      actions: [
        DeskButton(
          label: kSwitchToNew,
          large: true,
          busy: _switching,
          onPressed: () => unawaited(_followPhone()),
        ),
        if (failed != null)
          DeskButton(
            label: 'Link again',
            kind: DeskButtonKind.ghost,
            onPressed: () => context.push('/link'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    ref.listen(
      vaultAddressProvider.select((a) => a.value),
      (_, _) => setState(() {
        _copied = false;
        _saved = null;
        _notSwitched = null;
      }),
    );
    final summary = ref.watch(vaultProvider).summary;
    if (summary == null) return const SizedBox.shrink();
    final found = ref.watch(vaultAddressProvider);
    final address = found.value;
    if (address == null) {
      return DeskPushedPage(
        title: 'Receive',
        child: found.hasError
            ? _withoutAddress(found.error!)
            : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final name = ref.watch(activeVaultNameProvider) ?? summary.name;
    final held = changeReplacingAddress(ref);
    final unsafe = held == null && moneyAtRisk(ref);
    final warned = held != null || unsafe;
    final short = deskIsShort(context);
    final size = !short
        ? 300.0
        : warned
        ? 170.0
        : 230.0;
    return DeskPushedPage(
      title: 'Receive',
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(40, short ? 54 : 66, 40, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                if (unsafe) ...[
                  DeskNext(
                    kUnapprovedReceive,
                    body: kUnapprovedReceiveBody,
                    icon: DeskIcons.warn,
                    tone: DeskTone.danger,
                    lifted: true,
                    onTap: () => context.push('/unapproved'),
                  ),
                  const SizedBox(height: 18),
                ],
                if (held != null) ...[
                  DeskNext(
                    replacedTitle(held),
                    body:
                        _notSwitched ??
                        replacedBody(held, ref.watch(vaultProvider).myKeyHex),
                    icon: DeskIcons.warn,
                    tone: DeskTone.warn,
                    lifted: true,
                    trailing: held.canFollow
                        ? DeskButton(
                            label: kSwitchLabel,
                            busy: _switching,
                            onPressed: () => _switch(() => _followHere(held)),
                          )
                        : null,
                  ),
                  const SizedBox(height: 18),
                ],
                Opacity(
                  opacity: warned ? 0.35 : 1,
                  child: RepaintBoundary(
                    key: _qr,
                    child: Container(
                      width: size,
                      height: size,
                      padding: EdgeInsets.all(short ? 16 : 22),
                      decoration: BoxDecoration(
                        color: d.paper,
                        borderRadius: BorderRadius.circular(26),
                        boxShadow: deskRaisedShadow(d),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Semantics(
                            label: 'QR code of the vault address',
                            child: PrettyQrView.data(
                              data: address,
                              errorCorrectLevel: QrErrorCorrectLevel.H,
                              decoration: PrettyQrDecoration(
                                shape: PrettyQrSquaresSymbol(
                                  color: d.paperInk,
                                  rounding: 0.3,
                                ),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: d.paper,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: ZafeLogoTile(
                              size: size * 0.19,
                              radius: size * 0.053,
                              mark: size * 0.133,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: short ? 16 : 24),
                DeskSelectable(
                  addresses: [address],
                  child: GroupedAddress(
                    address: address,
                    align: TextAlign.center,
                  ),
                ),
                SizedBox(height: short ? 16 : 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    DeskButton(
                      label: _copied ? 'Copied' : 'Copy vault address',
                      leading: _copied ? DeskIcons.check : null,
                      kind: warned
                          ? DeskButtonKind.secondary
                          : DeskButtonKind.primary,
                      onPressed: () => _copy(address),
                    ),
                    if (!warned) ...[
                      DeskButton(
                        label: _saved ?? 'Save QR image',
                        kind: DeskButtonKind.secondary,
                        onPressed: () => _save(name),
                      ),
                      DeskButton(
                        label: 'Request an amount',
                        kind: DeskButtonKind.secondary,
                        onPressed: () => showDeskDialog<void>(
                          context,
                          builder: (_) => const DeskRequest(),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!warned) ...[
                  const SizedBox(height: 16),
                  Text(
                    kAddressIsPublic,
                    textAlign: TextAlign.center,
                    style: DesktopType.body.copyWith(color: d.muted),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeskNoAddress extends StatelessWidget {
  const _DeskNoAddress({
    required this.art,
    required this.title,
    this.body,
    this.actions = const [],
  });

  final String art;
  final String title;
  final String? body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskArtScene(
      art: art,
      maxWidth: 560,
      child: Column(
        children: [
          const SizedBox(height: 28),
          Text(
            title,
            textAlign: TextAlign.center,
            style: DesktopType.wordsTitle.copyWith(color: d.ink),
          ),
          if (body case final body?) ...[
            const SizedBox(height: 10),
            Text(
              body,
              textAlign: TextAlign.center,
              style: DesktopType.lede.copyWith(color: d.inkSecondary),
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}

class DeskRequest extends ConsumerStatefulWidget {
  const DeskRequest({super.key});

  @override
  ConsumerState<DeskRequest> createState() => _DeskRequestState();
}

class _DeskRequestState extends ConsumerState<DeskRequest> {
  final _amount = TextEditingController();
  bool _copied = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  (String?, String?) _link(AsyncValue<String?> found) {
    final zat = rust.parseZec(text: _amount.text);
    if (zat == null || zat == BigInt.zero) return (null, null);
    final address = found.value;
    if (address == null) {
      return (null, found.hasError ? zafeErrorMessage(found.error!) : null);
    }
    try {
      return (
        rust.paymentRequestUri(address: address, amountZat: zat, memo: ''),
        null,
      );
    } catch (e) {
      return (null, zafeErrorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    ref.listen(
      vaultAddressProvider.select((a) => a.value),
      (_, _) => setState(() => _copied = false),
    );
    final held = changeReplacingAddress(ref);
    final (link, problem) = held == null
        ? _link(ref.watch(vaultAddressProvider))
        : (null, replacedTitle(held));
    Widget box(Widget child) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: d.window,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: d.line),
      ),
      child: child,
    );
    return DeskDialog(
      title: 'Request an amount',
      grabFocus: false,
      onEscape: () => Navigator.of(context).pop(),
      content: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            box(
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _amount,
                      autofocus: true,
                      inputFormatters: [
                        DecimalAmountInputFormatter(
                          maxFractionDigits: 8,
                          maxLength: 17,
                        ),
                      ],
                      onChanged: (_) => setState(() => _copied = false),
                      cursorColor: d.brandText,
                      style: DesktopType.askAmount.copyWith(color: d.ink),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: '0',
                        hintStyle: DesktopType.askAmount.copyWith(
                          color: d.line,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    kZcashDefaultCurrencyTicker,
                    style: DesktopType.askTicker.copyWith(color: d.goldText),
                  ),
                ],
              ),
            ),
            if (problem != null) ...[
              const SizedBox(height: 8),
              Text(
                problem,
                style: DesktopType.body.copyWith(color: d.destructiveText),
              ),
            ],
            if (link != null) ...[
              const SizedBox(height: 18),
              Center(
                child: Container(
                  width: 220,
                  height: 220,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: d.paper,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: d.line),
                  ),
                  child: PrettyQrView.data(
                    data: link,
                    errorCorrectLevel: QrErrorCorrectLevel.M,
                    decoration: PrettyQrDecoration(
                      shape: PrettyQrSquaresSymbol(
                        color: d.paperInk,
                        rounding: 0.3,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        DeskButton(
          label: 'Close',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: () => Navigator.of(context).pop(),
        ),
        DeskButton(
          label: _copied ? 'Copied' : 'Copy link',
          leading: _copied ? DeskIcons.check : DeskIcons.copy,
          onPressed: link == null
              ? null
              : () async {
                  await Clipboard.setData(ClipboardData(text: link));
                  if (mounted) setState(() => _copied = true);
                },
        ),
      ],
    );
  }
}
