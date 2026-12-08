import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/zec_amount.dart';
import '../core/platform/sensitive_clipboard.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/security/unlock_gate.dart';
import '../core/theme/app_theme.dart';
import '../features/received/received_row.dart' show receivedStatus;
import '../providers/privacy_mode_provider.dart';
import '../providers/received_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/vault.dart' as rust;
import '../rust/api/linked.dart' as linked_api;
import 'desk_activity_parts.dart' show deskWhen;
import 'desktop_dialog.dart';
import 'desktop_frame.dart';
import 'desktop_kit.dart';
import 'desktop_page.dart';

class DeskReceived extends ConsumerWidget {
  const DeskReceived({super.key, required this.txid});

  final String txid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final received = ref.watch(receivedProvider);
    final r = received.byTxid(txid);
    final crumb = DeskLocation.of(context)?.place.label ?? 'Activity';
    if (r == null) {
      return DeskPushedPage(
        title: crumb,
        child: Center(
          child: received.loaded
              ? Text(
                  'Payment not found',
                  style: DesktopType.section.copyWith(color: d.ink),
                )
              : const CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final hide = ref.watch(privacyModeProvider);
    final status = receivedStatus(r);
    final confirmed = status == 'Confirmed';
    final when = r.blockTimeSecs == 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(r.blockTimeSecs * 1000);
    final facts = [
      if (when != null) deskWhen(when),
      if (r.minedHeight > 0) 'block ${r.minedHeight}',
      if (r.minedHeight > 0)
        '${r.confirmations} confirmation${r.confirmations == 1 ? '' : 's'}',
    ];
    return DeskPushedPage(
      title: crumb,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 66, 40, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Container(
              decoration: BoxDecoration(
                color: d.surface,
                borderRadius: BorderRadius.circular(24),
                boxShadow: deskRaisedShadow(d),
              ),
              clipBehavior: Clip.antiAlias,
              child: SelectionArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(32, 28, 32, 24),
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment.topRight,
                          radius: 1.4,
                          colors: [
                            d.goldGlow.withValues(alpha: 0.16),
                            d.goldGlow.withValues(alpha: 0),
                          ],
                          stops: const [0, 0.55],
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.isCoinbase ? 'Mining reward' : 'Received',
                            style: DesktopType.bodyStrong.copyWith(
                              color: d.goldText,
                            ),
                          ),
                          const SizedBox(height: 10),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Zec(
                              amount: hide
                                  ? fixedPrivacyMask()
                                  : '+${ZecAmount.fromZatoshi(r.amountZat).receipt.amountText}',
                              style: DesktopType.reviewAmount,
                              tickerStyle: DesktopType.reviewTicker,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            facts.join(' · '),
                            style: DesktopType.body.copyWith(color: d.muted),
                          ),
                        ],
                      ),
                    ),
                    if (r.memo.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
                        child: Text(
                          '“${r.memo}”',
                          style: DesktopType.quote.copyWith(color: d.ink),
                        ),
                      ),
                    Container(
                      margin: const EdgeInsets.fromLTRB(32, 0, 32, 24),
                      padding: const EdgeInsets.only(top: 14),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: d.line)),
                      ),
                      child: Column(
                        children: [
                          _Row(
                            label: 'Status',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                DeskIcon(
                                  confirmed ? DeskIcons.check : DeskIcons.clock,
                                  size: 15,
                                  color: confirmed ? d.okText : d.muted,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  status,
                                  style: DesktopType.body.copyWith(
                                    color: confirmed ? d.okText : d.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _Row(
                            label: 'Tx ID',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    r.txid,
                                    textAlign: TextAlign.end,
                                    style: DesktopType.monoShort.copyWith(
                                      color: d.inkSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                CopyLink(text: r.txid),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: DesktopType.body.copyWith(color: context.desk.muted),
          ),
        ),
        Expanded(
          child: Align(alignment: Alignment.centerRight, child: child),
        ),
      ],
    ),
  );
}

Future<void> showDeskViewingKey(BuildContext context) =>
    showDeskDialog<void>(context, builder: (_) => const DeskViewingKey());

class DeskViewingKey extends ConsumerStatefulWidget {
  const DeskViewingKey({super.key});

  @override
  ConsumerState<DeskViewingKey> createState() => _DeskViewingKeyState();
}

class _DeskViewingKeyState extends ConsumerState<DeskViewingKey> {
  String? _key;
  String? _error;
  bool _copied = false;

  static const _veil =
      'uviewtest1qz7m3d0k9x4w2n8p5r6t1y3u7i9o0a2s4d6f8g0h2j4k6l8z1x3c5v7b9n1m3q5w7e9r1t3y5u7i9o1p3a5s7d9f1g3h5j7k9l';

  Future<void> _reveal() async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Show the viewing key',
      action: 'Reveal',
    )) {
      return;
    }
    final vault = ref.read(vaultProvider);
    final material = vault.material;
    final view = vault.view;
    if ((material == null && view == null) || !mounted) return;
    try {
      final key = material != null
          ? rust.vaultViewingKey(material: material)
          : linked_api.linkedViewingKey(view: view!);
      await copySecret(key);
      if (mounted) {
        setState(() {
          _key = key;
          _copied = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = zafeErrorMessage(
            e,
            fallback: 'Couldn\'t read the viewing key.',
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final name = ref.watch(activeVaultNameProvider) ?? 'this vault';
    final key = _key;
    return DeskDialog(
      title: 'Viewing key',
      body:
          'Anyone with it sees every payment of $name, past and future. '
          'It can\'t spend.',
      onEscape: () => Navigator.of(context).pop(),
      content: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: d.window,
                borderRadius: BorderRadius.circular(14),
              ),
              child: key == null
                  ? ExcludeSemantics(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                        child: Text(
                          _veil,
                          style: DesktopType.monoShort.copyWith(
                            color: d.inkSecondary,
                          ),
                        ),
                      ),
                    )
                  : SelectableText(
                      key,
                      style: DesktopType.monoShort.copyWith(color: d.ink),
                    ),
            ),
            if (_error != null) DeskNoteText(_error!, color: d.destructiveText),
            if (_copied) DeskNoteText('Copied', color: d.okText),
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
          label: key == null ? 'Reveal and copy' : 'Copy viewing key',
          onPressed: key == null
              ? () => _reveal()
              : () async {
                  await copySecret(key);
                  if (mounted) setState(() => _copied = true);
                },
        ),
      ],
    );
  }
}

class DeskNoteText extends StatelessWidget {
  const DeskNoteText(this.text, {super.key, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(text, style: DesktopType.body.copyWith(color: color)),
  );
}
