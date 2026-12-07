import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../core/theme/app_theme.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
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
                      onPressed: () => _copy(address),
                    ),
                    DeskButton(
                      label: _saved ?? 'Save QR image',
                      kind: DeskButtonKind.secondary,
                      onPressed: () => _save(name),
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
