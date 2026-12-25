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
import '../features/home/unapproved_spend.dart' show moneyAtRisk, receiveRisk;
import '../features/payments/unapproved_words.dart';
import '../features/receive/address_left_alert.dart';
import '../features/receive/replaced_address.dart';
import '../providers/address_left_provider.dart';
import '../features/signers/change_model.dart' show hasLeft, kSwitchLabel;
import '../features/signers/change_screens.dart'
    show followChange, kNotSwitchedYet;
import '../providers/link_problem_provider.dart';
import '../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../rust/api/members.dart' show MemberChangeInfo;
import '../rust/api/payments.dart' as rust;
import 'desktop_dialog.dart';
import 'desktop_kit.dart';
import 'desk_unlinked.dart' show followErrorProvider;
import 'desktop_page.dart';
import 'desk_dial.dart' show DeskTone;
import 'desk_document.dart' show DeskNext;
import 'desk_scene.dart' show deskIsShort;
import 'keeper.dart';

bool _changedSigners(Object? e) =>
    e is ZafeError && e.kind == ZafeErrorKind.linkedVaultChanged;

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

  String get _noAddressYet {
    final held = changeReplacingAddress(ref);
    return held != null && hasLeft(held, ref.watch(vaultProvider).myKeyHex)
        ? replacedBody(ref, held)
        : kVaultMovedSoon;
  }

  Widget _movedWithoutAddress(bool canSwitch) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 40),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          canSwitch
              ? ref.watch(followErrorProvider) ?? kVaultMovedSwitch
              : _noAddressYet,
          textAlign: TextAlign.center,
          style: DesktopType.body.copyWith(color: context.desk.muted),
        ),
      ],
    ),
  );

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
        child: Center(
          child: _changedSigners(found.error)
              ? _movedWithoutAddress(
                  _changedSigners(ref.watch(linkProblemProvider)),
                )
              : found.hasError
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        zafeErrorMessage(found.error!),
                        textAlign: TextAlign.center,
                        style: DesktopType.body.copyWith(color: d.muted),
                      ),
                      if (needsBackup(found.error)) ...[
                        const SizedBox(height: 18),
                        DeskButton(
                          label: 'Back up now',
                          large: true,
                          onPressed: () => context.push('/export'),
                        ),
                      ] else ...[
                        const SizedBox(height: 18),
                        DeskButton(
                          label: 'Try again',
                          kind: DeskButtonKind.secondary,
                          onPressed: () => ref.invalidate(vaultAddressProvider),
                        ),
                      ],
                    ],
                  ),
                )
              : const CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final name = ref.watch(activeVaultNameProvider) ?? summary.name;
    final held = changeReplacingAddress(ref);
    final isOld = held != null && isOldAddress(held);
    final left = held == null ? ref.watch(addressLeftProvider).value : null;
    final unsafe = moneyAtRisk(ref) && !isOld;
    final hasLeft = left != null;
    final warned = held != null || unsafe || hasLeft;
    final short = deskIsShort(context);
    final size = short ? 230.0 : 300.0;
    return DeskPushedPage(
      title: 'Receive',
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(40, short ? 54 : 66, 40, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                if (left != null) ...[
                  DeskNext(
                    kAddressLeft,
                    body: kAddressLeftBody,
                    icon: DeskIcons.warn,
                    tone: DeskTone.warn,
                    lifted: true,
                    onTap: isUnapproved(ref, left)
                        ? () => context.push('/unapproved')
                        : null,
                  ),
                  if (!unsafe) const SizedBox(height: 18),
                ] else if (unsafe) ...[
                  DeskNext(
                    kUnapprovedReceive,
                    body: receiveRisk(ref),
                    icon: DeskIcons.warn,
                    tone: DeskTone.danger,
                    lifted: true,
                    trailing: DeskButton(
                      label: kSeeWhatToDo,
                      onPressed: () => context.push('/unapproved'),
                    ),
                  ),
                ],
                if (held != null && !unsafe) ...[
                  DeskNext(
                    replacedTitle(held),
                    body: _notSwitched ?? replacedBody(ref, held),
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
                if (!warned) ...[
                  RepaintBoundary(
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
                  SizedBox(height: short ? 16 : 24),
                ],
                if (isOld || (hasLeft && !unsafe)) ...[
                  Text(
                    kOldAddress,
                    style: DesktopType.body.copyWith(color: d.muted),
                  ),
                  const SizedBox(height: 8),
                ],
                if (!unsafe) ...[
                  SelectionArea(
                    child: GroupedAddress(
                      address: address,
                      align: TextAlign.center,
                    ),
                  ),
                  SizedBox(height: short ? 16 : 24),
                ],
                if (!isOld && !unsafe && !hasLeft)
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      DeskButton(
                        label: _copied
                            ? 'Copied'
                            : warned
                            ? kCopyReplaced
                            : 'Copy vault address',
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
                    'Address of $name. Anyone can send to it; only the vault can spend.',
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
    final hasLeft =
        held == null && ref.watch(addressLeftProvider).value != null;
    final (link, problem) = hasLeft
        ? (null, kAddressLeft)
        : moneyAtRisk(ref)
        ? (null, kUnapprovedReceive)
        : held != null
        ? (null, replacedTitle(held))
        : _link(ref.watch(vaultAddressProvider));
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
