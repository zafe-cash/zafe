import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/security/desktop_secrets.dart'
    show isDesktopOs, isDesktopPlatform;
import '../core/theme/app_theme.dart';
import '../rust/api/error.dart';
import '../rust/api/signing.dart' as rust;
import 'desktop_dialog.dart';
import 'desktop_frame.dart' show SyncTone;
import 'desktop_kit.dart';

enum ChipHost { windows, linux, mac, appImage }

ChipHost get currentChipHost => Platform.isMacOS
    ? ChipHost.mac
    : Platform.environment.containsKey('APPIMAGE')
    ? ChipHost.appImage
    : Platform.isWindows
    ? ChipHost.windows
    : ChipHost.linux;

final chipHostProvider = Provider<ChipHost>((ref) => currentChipHost);

final anchorStateProvider = FutureProvider<rust.AnchorState?>((ref) async {
  if (!isDesktopPlatform || !isDesktopOs) return null;
  return rust.anchorState();
});

class ChipView {
  const ChipView({
    required this.title,
    required this.detail,
    this.state,
    this.tone = SyncTone.ok,
    this.canSecure = false,
  });

  final String title;
  final String detail;
  final String? state;
  final SyncTone tone;
  final bool canSecure;
}

const _chipTitle = 'Security chip · TPM 2.0';

String _sentence(String reason) {
  final r = reason.trim();
  if (r.isEmpty) return r;
  final s = r[0].toUpperCase() + r.substring(1);
  return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
}

ChipView? chipView(rust.AnchorState s, ChipHost host) {
  final verdict = s.machine?.verdict;
  if (verdict == rust.MachineVerdict.vm ||
      verdict == rust.MachineVerdict.uncertain) {
    return ChipView(
      title: verdict == rust.MachineVerdict.vm
          ? 'Virtual machine'
          : 'Maybe a virtual machine',
      detail: 'It can\'t hold a seat, so it doesn\'t sign',
      state: 'Off',
      tone: SyncTone.warn,
    );
  }
  switch (s.kind) {
    case rust.AnchorKind.phone:
      return null;
    case rust.AnchorKind.tpm:
      return s.oneTap
          ? const ChipView(
              title: _chipTitle,
              detail:
                  'Signing secrets survive sleep; a restored backup can\'t bring one back',
              state: 'On',
            )
          : ChipView(
              title: _chipTitle,
              detail: s.reasons.isEmpty
                  ? 'Not answering, so one-tap is off'
                  : 'Not answering, so one-tap is off: ${s.reasons.first}',
              state: 'Off',
              tone: SyncTone.warn,
            );
    case rust.AnchorKind.memory:
      return switch (host) {
        ChipHost.mac => const ChipView(
          title: 'Signing secrets in memory',
          detail: 'One-tap stops each time this Mac sleeps',
          tone: SyncTone.busy,
        ),
        ChipHost.appImage => const ChipView(
          title: 'Security chip not available in the AppImage',
          detail:
              'One-tap stops each time this computer sleeps. Install the .deb to use the chip',
          tone: SyncTone.busy,
        ),
        ChipHost.windows || ChipHost.linux => const ChipView(
          title: 'Security chip not set up',
          detail: 'One-tap stops each time this computer sleeps',
          tone: SyncTone.warn,
          canSecure: true,
        ),
      };
    case rust.AnchorKind.unavailable:
      return ChipView(
        title: 'Signing is off on this computer',
        detail: s.reasons.isEmpty
            ? 'Zafe can\'t keep signing secrets here'
            : _sentence(s.reasons.first),
        state: 'Off',
        tone: SyncTone.warn,
      );
  }
}

class DeskChipCard extends StatelessWidget {
  const DeskChipCard({super.key, required this.view, this.onSecure});

  final ChipView view;
  final VoidCallback? onSecure;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dot = switch (view.tone) {
      SyncTone.ok => d.okText,
      SyncTone.busy => d.brandText,
      SyncTone.warn => d.goldGlow,
    };
    return Container(
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: deskCardShadow(d),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 3, color: view.canSecure ? d.goldGlow : d.surface),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(15, 16, 20, 16),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: d.surfaceSunk,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: DeskIcon(DeskIcons.chip, color: d.brandText),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            view.title,
                            style: DesktopType.bodyStrong.copyWith(
                              color: d.ink,
                            ),
                          ),
                          Text(
                            view.detail,
                            style: DesktopType.body.copyWith(color: d.muted),
                          ),
                        ],
                      ),
                    ),
                    if (view.canSecure && onSecure != null) ...[
                      const SizedBox(width: 14),
                      DeskButton(
                        label: 'Secure this computer',
                        kind: DeskButtonKind.secondary,
                        onPressed: onSecure,
                      ),
                    ] else if (view.state != null) ...[
                      const SizedBox(width: 14),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: dot,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        view.state!,
                        style: DesktopType.body.copyWith(color: d.ink),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DeskSecurityChip extends ConsumerWidget {
  const DeskSecurityChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(anchorStateProvider).value;
    if (state == null) return const SizedBox.shrink();
    final view = chipView(state, ref.watch(chipHostProvider));
    if (view == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DeskChipCard(
        view: view,
        onSecure: () => unawaited(showSecureThisComputer(context, ref)),
      ),
    );
  }
}

Future<void> showSecureThisComputer(BuildContext context, WidgetRef ref) async {
  final host = ref.read(chipHostProvider);
  final done = await showDeskDialog<bool>(
    context,
    builder: (dialog) => DeskSecureDialog(
      host: host,
      secure: rust.secureThisComputer,
      onClose: (done) => Navigator.of(dialog).pop(done),
    ),
  );
  if (done ?? false) ref.invalidate(anchorStateProvider);
}

class DeskSecureDialog extends StatefulWidget {
  const DeskSecureDialog({
    super.key,
    required this.host,
    required this.secure,
    required this.onClose,
    this.initialError,
  });

  final ChipHost host;
  final Future<rust.SecureOutcome> Function() secure;
  final ValueChanged<bool> onClose;
  final String? initialError;

  @override
  State<DeskSecureDialog> createState() => _DeskSecureDialogState();
}

class _DeskSecureDialogState extends State<DeskSecureDialog> {
  bool _busy = false;
  late String? _error = widget.initialError;

  Future<void> _continue() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final outcome = await widget.secure();
      if (!mounted) return;
      widget.onClose(!outcome.declined);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ZafeError && e.kind == ZafeErrorKind.other
            ? 'Couldn\'t set up the security chip: ${e.message}.'
            : zafeErrorMessage(
                e,
                fallback: 'Couldn\'t set up the security chip. Try again.',
              );
      });
    }
  }

  void _cancel() {
    if (!_busy) widget.onClose(false);
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final asks = widget.host == ChipHost.windows
        ? 'Windows asks for permission once.'
        : 'Your computer asks for an administrator password once.';
    return DeskDialog(
      title: 'Secure this computer',
      icon: DeskIcons.chip,
      body:
          'Zafe keeps a counter in the security chip, so an old backup can\'t '
          'bring back a used signing secret. One-tap then keeps working after sleep.',
      onEscape: _cancel,
      onEnter: () => unawaited(_continue()),
      content: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(asks, style: DesktopType.body.copyWith(color: d.muted)),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: DeskIcon(
                        DeskIcons.warn,
                        size: 14,
                        color: d.destructiveText,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _error!,
                        style: DesktopType.body.copyWith(
                          color: d.destructiveText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        DeskButton(
          label: 'Not now',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: _busy ? null : _cancel,
        ),
        DeskButton(
          label: 'Continue',
          keycap: 'Enter',
          busy: _busy,
          onPressed: _busy ? null : () => unawaited(_continue()),
        ),
      ],
    );
  }
}
