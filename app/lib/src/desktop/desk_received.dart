import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/formatting/zec_amount.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/theme/app_theme.dart';
import '../features/received/received_row.dart' show receivedStatus;
import '../providers/privacy_mode_provider.dart';
import '../providers/received_provider.dart';
import 'desk_activity_parts.dart' show deskWhen;
import 'desktop_frame.dart';
import 'desk_select.dart';
import 'desktop_kit.dart';
import 'gradient_fill.dart';
import 'desktop_page.dart';

class DeskReceived extends ConsumerWidget {
  const DeskReceived({super.key, required this.txid});

  final String txid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final received = ref.watch(receivedProvider);
    final r = received.byTxid(txid);
    final crumb = DeskLocation.of(context)?.place?.label ?? 'Activity';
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
              child: DeskSelectable(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(32, 28, 32, 24),
                      decoration: GradientFill(
                        RadialGradient(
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
