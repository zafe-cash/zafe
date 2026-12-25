import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/layout/mobile/app_mobile_sheet.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/theme/app_theme.dart';
import '../../desktop/desktop_dialog.dart' show showDeskTell;
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../rust/api/vault_ops.dart' as rust;

const kTellThem = 'Tell them';

String tellText(rust.ProposalInfo p, {required String vaultName}) =>
    p.stage == rust.ProposalStage.open
    ? '$vaultName: a payment is waiting for your approval. Open Zafe to see it.'
    : '$vaultName: a payment is being cancelled and needs you. Open Zafe to see it.';

Future<void> showTellSheet(
  BuildContext context,
  String text, {
  String title = kTellThem,
}) => isDesktopPlatform
    ? showDeskTell(context, title: title, text: text)
    : showAppMobileSheet<void>(
        context: context,
        builder: (_) => _TellSheet(text: text, title: title),
      );

class _TellSheet extends StatefulWidget {
  const _TellSheet({required this.text, required this.title});
  final String title;
  final String text;

  @override
  State<_TellSheet> createState() => _TellSheetState();
}

class _TellSheetState extends State<_TellSheet> {
  late final _text = TextEditingController(text: widget.text);
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MobileModalScaffold(
    title: widget.title,
    onClose: () => Navigator.of(context).pop(),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileTextField(
          controller: _text,
          focusNode: _focus,
          hintText: 'Message',
          maxLines: 5,
        ),
        const SizedBox(height: AppSpacing.md),
        ActionButton(
          label: 'Share',
          icon: AppIcons.share,
          resetAfterDone: true,
          onPressed: () async {
            await SharePlus.instance.share(ShareParams(text: _text.text));
          },
          onDone: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}
