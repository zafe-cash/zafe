import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/config/network_config.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../desktop/keeper.dart' show ZafeMark;

class Receipt {
  const Receipt({
    required this.sent,
    required this.amountZat,
    required this.txid,
    this.to,
    this.recipients = 1,
    this.at,
    this.block,
  });

  final bool sent;
  final BigInt amountZat;
  final String txid;
  final String? to;
  final int recipients;
  final DateTime? at;
  final int? block;

  String get amountText {
    final pretty = ZecAmount.fromZatoshi(amountZat).receipt;
    return '${pretty.amountText} ${pretty.denomText}'.trim();
  }
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String receiptDate(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[t.month - 1]} ${t.day}, ${t.year}, ${two(t.hour)}:${two(t.minute)}';
}

String txidLines(String txid) => txid.length == 64
    ? '${txid.substring(0, 32)}\n${txid.substring(32)}'
    : txid;

String shortAddress(String a) =>
    a.length <= 24 ? a : '${a.substring(0, 12)}…${a.substring(a.length - 8)}';

String receiptText(Receipt r) {
  final lines = <String>[
    kZafeNetwork == 'main' ? 'Zafe receipt' : 'Zafe receipt (testnet)',
    '${r.sent ? 'Sent' : 'Received'} ${r.amountText}',
    if (r.sent && r.recipients > 1) 'To: ${r.recipients} recipients',
    if (r.sent && r.recipients == 1 && r.to != null) 'To: ${r.to}',
    if (r.at != null) 'Date: ${receiptDate(r.at!)}',
    if (r.block != null) 'Block: ${r.block}',
    'Transaction: ${r.txid}',
  ];
  return lines.join('\n');
}

class ReceiptCard extends StatelessWidget {
  const ReceiptCard({super.key, required this.receipt});

  final Receipt receipt;

  static const width = 384.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final r = receipt;
    final label = AppTypography.bodyMedium.copyWith(
      color: colors.text.secondary,
    );
    final value = AppTypography.bodyMedium.copyWith(color: colors.text.accent);
    Widget row(String name, String text, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: label),
          const SizedBox(height: 2),
          Text(text, style: style ?? value),
        ],
      ),
    );
    return Material(
      color: colors.background.window,
      child: Container(
        width: width,
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const ZafeMark(size: 28),
                const SizedBox(width: AppSpacing.xs),
                Text(
                  'Zafe',
                  style: AppTypography.heading.copyWith(
                    color: colors.text.accent,
                  ),
                ),
                const Spacer(),
                if (kZafeNetwork != 'main')
                  Text(
                    'Testnet',
                    style: AppTypography.labelMedium.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.base),
            Text(r.sent ? 'Sent' : 'Received', style: label),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${r.sent ? '' : '+'}${r.amountText}',
              style: AppTypography.title.copyWith(color: colors.text.accent),
            ),
            const SizedBox(height: AppSpacing.md),
            if (r.sent && r.recipients > 1)
              row('To', '${r.recipients} recipients')
            else if (r.sent && r.to != null)
              row(
                'To',
                shortAddress(r.to!),
                style: AppTypography.mono.copyWith(color: colors.text.accent),
              ),
            if (r.at != null) row('Date', receiptDate(r.at!)),
            if (r.block != null) row('Block', '${r.block}'),
            row(
              'Transaction',
              txidLines(r.txid),
              style: AppTypography.mono.copyWith(color: colors.text.accent),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('Zcash payment · zafe.cash', style: label),
          ],
        ),
      ),
    );
  }
}

Future<Uint8List> renderReceiptPng(
  BuildContext context,
  Receipt receipt, {
  double pixelRatio = 3,
}) async {
  const size = Size(ReceiptCard.width, 4000);
  final boundary = RenderRepaintBoundary();
  final view = View.of(context);
  final renderView = RenderView(
    view: view,
    child: RenderPositionedBox(alignment: Alignment.topLeft, child: boundary),
    configuration: ViewConfiguration(
      logicalConstraints: BoxConstraints.tight(size),
      physicalConstraints: BoxConstraints.tight(size * pixelRatio),
      devicePixelRatio: pixelRatio,
    ),
  );
  final pipeline = PipelineOwner()..rootNode = renderView;
  renderView.prepareInitialFrame();
  final build = BuildOwner(focusManager: FocusManager());
  final theme = AppTheme.of(context);
  final child = InheritedTheme.captureAll(
    context,
    AppTheme(
      data: theme,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ReceiptCard(receipt: receipt),
        ),
      ),
    ),
  );
  final root = RenderObjectToWidgetAdapter<RenderBox>(
    container: boundary,
    child: child,
  ).attachToRenderTree(build);
  build.buildScope(root);
  build.finalizeTree();
  pipeline.flushLayout();
  pipeline.flushCompositingBits();
  pipeline.flushPaint();
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<void> shareReceipt(BuildContext context, Receipt receipt) async {
  final text = receiptText(receipt);
  final origin = shareOrigin(context);
  XFile? file;
  try {
    final png = await renderReceiptPng(context, receipt);
    final dir = await getTemporaryDirectory();
    for (final old in dir.listSync().whereType<File>()) {
      if (old.uri.pathSegments.last.startsWith('zafe-receipt-')) {
        await old.delete();
      }
    }
    final path = '${dir.path}/zafe-receipt-${receipt.txid.substring(0, 8)}.png';
    await File(path).writeAsBytes(png, flush: true);
    file = XFile(path, mimeType: 'image/png');
  } catch (_) {
    file = null;
  }
  try {
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        files: file == null ? null : [file],
        sharePositionOrigin: origin,
      ),
    );
  } finally {
    if (file != null) {
      unawaited(File(file.path).delete().then<void>((_) {}, onError: (_) {}));
    }
  }
}

Rect? shareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

class ShareReceiptButton extends StatelessWidget {
  const ShareReceiptButton({super.key, required this.receipt});

  final Receipt Function() receipt;

  @override
  Widget build(BuildContext context) => AppButton(
    expand: true,
    variant: AppButtonVariant.secondary,
    leading: const AppIcon(AppIcons.share, size: 20),
    onPressed: () => shareReceipt(context, receipt()),
    child: const Text('Share receipt'),
  );
}
