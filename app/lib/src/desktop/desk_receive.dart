import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../core/theme/app_theme.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import '../core/config/network_config.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/widgets/decimal_amount_input_formatter.dart';
import '../rust/api/proposals.dart' as rust;
import '../features/old_vault/old_vault_words.dart';
import 'desktop_dialog.dart';
import 'desktop_kit.dart';
import 'desktop_page.dart';
import 'keeper.dart';

class DeskReceive extends ConsumerStatefulWidget {
  const DeskReceive({super.key});

  @override
  ConsumerState<DeskReceive> createState() => _DeskReceiveState();
}

class _DeskReceiveState extends ConsumerState<DeskReceive> {
  final _qr = GlobalKey();
  bool _copied = false;
  String? _saved;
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

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final summary = ref.watch(vaultProvider).summary;
    if (summary == null) return const SizedBox.shrink();
    final address = summary.address;
    final name = ref.watch(activeVaultNameProvider) ?? summary.name;
    return DeskPushedPage(
      title: 'Receive',
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 46, 40, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                const DeskOldAddress(),
                const SizedBox(height: 24),
                RepaintBoundary(
                  key: _qr,
                  child: Container(
                    width: 300,
                    height: 300,
                    padding: const EdgeInsets.all(22),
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
                          child: const ZafeLogoTile(
                            size: 58,
                            radius: 16,
                            mark: 40,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SelectionArea(
                  child: GroupedAddress(
                    address: address,
                    align: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    DeskButton(
                      label: _copied ? 'Copied' : 'Copy vault address',
                      leading: _copied ? DeskIcons.check : null,
                      kind: DeskButtonKind.ghost,
                      onPressed: () => _copy(address),
                    ),
                    DeskButton(
                      label: _saved ?? 'Save QR image',
                      kind: DeskButtonKind.ghost,
                      onPressed: () => _save(name),
                    ),
                    DeskButton(
                      label: 'Request an amount',
                      kind: DeskButtonKind.ghost,
                      onPressed: () => showDeskDialog<void>(
                        context,
                        builder: (_) => DeskRequest(address: address),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Shielded address of $name. Anyone can send to it; only the vault can spend.',
                  textAlign: TextAlign.center,
                  style: DesktopType.body.copyWith(color: d.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DeskOldAddress extends StatelessWidget {
  const DeskOldAddress({super.key});

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: DeskIcon(DeskIcons.warn, size: 16, color: d.goldText),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kOldVaultReceiveTitle,
                  style: DesktopType.bodyMedium.copyWith(color: d.ink),
                ),
                const SizedBox(height: 4),
                Text(
                  kOldVaultReceiveWhy,
                  style: DesktopType.body.copyWith(color: d.inkSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class DeskRequest extends StatefulWidget {
  const DeskRequest({super.key, required this.address});

  final String address;

  @override
  State<DeskRequest> createState() => _DeskRequestState();
}

class _DeskRequestState extends State<DeskRequest> {
  final _amount = TextEditingController();
  final _memo = TextEditingController();
  bool _copied = false;

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    super.dispose();
  }

  (String?, String?) _link() {
    final zat = rust.parseZec(text: _amount.text);
    if (zat == null || zat == BigInt.zero) return (null, null);
    try {
      return (
        rust.paymentRequestUri(
          address: widget.address,
          amountZat: zat,
          memo: _memo.text,
        ),
        null,
      );
    } catch (e) {
      return (null, zafeErrorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final (link, problem) = _link();
    InputDecoration field(String hint) => InputDecoration(
      isCollapsed: true,
      border: InputBorder.none,
      hintText: hint,
      hintStyle: DesktopType.lede.copyWith(color: d.muted),
    );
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
            const SizedBox(height: 10),
            box(
              TextField(
                controller: _memo,
                onChanged: (_) => setState(() => _copied = false),
                cursorColor: d.brandText,
                style: DesktopType.lede.copyWith(color: d.ink),
                decoration: field('Add short encrypted message'),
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
