import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/security/desktop_secrets.dart'
    show isDesktopOs, isDesktopPlatform;
import '../core/theme/app_theme.dart';
import '../core/widgets/action_button.dart' show ActionCancelled;
import '../rust/api/signing.dart' as rust;
import 'desktop_dialog.dart';
import 'desktop_kit.dart';

final machineCheckProvider = FutureProvider<rust.MachineCheck?>((ref) async {
  if (!isDesktopPlatform || !isDesktopOs) return null;
  return rust.machineCheck();
});

Future<bool> seatAllowedHere(BuildContext context) async {
  if (!isDesktopPlatform) return true;
  final rust.MachineCheck? check;
  try {
    check = await ProviderScope.containerOf(
      context,
      listen: false,
    ).read(machineCheckProvider.future);
  } catch (e) {
    debugPrint('machine check failed: $e');
    return true;
  }
  if (check == null || check.verdict == rust.MachineVerdict.physical) {
    return true;
  }
  if (!context.mounted) return false;
  await showDeskDialog<void>(
    context,
    builder: (dialog) => DeskVmDialog(
      verdict: check!.verdict,
      onBack: () => Navigator.of(dialog).pop(),
    ),
  );
  return false;
}

Future<void> deskSeatGate(BuildContext context) async {
  if (!await seatAllowedHere(context)) throw const ActionCancelled();
}

class DeskVmDialog extends StatelessWidget {
  const DeskVmDialog({super.key, required this.verdict, required this.onBack});

  final rust.MachineVerdict verdict;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final sure = verdict == rust.MachineVerdict.vm;
    return DeskDialog(
      title: sure
          ? 'This is a virtual machine'
          : 'This may be a virtual machine',
      icon: DeskIcons.virtualMachine,
      iconTone: DeskDialogTone.gold,
      body: sure
          ? 'A virtual machine can be rolled back with its memory, so it can\'t '
                'hold a seat. Soon you can link it to your phone: see the vault '
                'and draft payments here, approve on the phone.'
          : 'Zafe can\'t rule out that this computer is a virtual machine. One '
                'can be rolled back with its memory, so it can\'t hold a seat. Soon '
                'you can link it to your phone: see the vault and draft payments '
                'here, approve on the phone.',
      onEscape: onBack,
      actions: [
        DeskButton(
          label: 'Back',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: onBack,
        ),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 6,
          children: [
            Text(
              'Coming soon',
              style: DesktopType.body.copyWith(color: d.muted),
            ),
            const DeskButton(label: 'Link to my phone', onPressed: null),
          ],
        ),
      ],
    );
  }
}
