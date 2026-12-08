import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/security/desktop_secrets.dart'
    show isDesktopOs, isDesktopPlatform;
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
  final link = await showDeskDialog<bool>(
    context,
    builder: (dialog) => DeskVmDialog(
      verdict: check!.verdict,
      onBack: () => Navigator.of(dialog).pop(false),
      onLink: () => Navigator.of(dialog).pop(true),
    ),
  );
  if (link == true && context.mounted) unawaited(context.push('/link'));
  return false;
}

Future<void> deskSeatGate(BuildContext context) async {
  if (!await seatAllowedHere(context)) throw const ActionCancelled();
}

class DeskVmDialog extends StatelessWidget {
  const DeskVmDialog({
    super.key,
    required this.verdict,
    required this.onBack,
    required this.onLink,
  });

  final rust.MachineVerdict verdict;
  final VoidCallback onBack;
  final VoidCallback onLink;

  @override
  Widget build(BuildContext context) {
    final sure = verdict == rust.MachineVerdict.vm;
    return DeskDialog(
      title: sure
          ? 'This is a virtual machine'
          : 'This may be a virtual machine',
      icon: DeskIcons.virtualMachine,
      iconTone: DeskDialogTone.gold,
      body: sure
          ? 'A virtual machine can be rolled back with its memory, so it can\'t '
                'hold a seat. Link it to your phone instead: see the vault and '
                'draft payments here, approve on the phone.'
          : 'Zafe can\'t rule out that this computer is a virtual machine. One '
                'can be rolled back with its memory, so it can\'t hold a seat. '
                'Link it to your phone instead: see the vault and draft payments '
                'here, approve on the phone.',
      onEscape: onBack,
      onEnter: onLink,
      actions: [
        DeskButton(
          label: 'Back',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: onBack,
        ),
        DeskButton(label: 'Link to my phone', onPressed: onLink),
      ],
    );
  }
}
