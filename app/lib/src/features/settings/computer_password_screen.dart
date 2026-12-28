import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../desktop/desk_group.dart';
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/security/desktop_secrets.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../rust/api/desktop_store.dart' as rust;
import '../../rust/api/error.dart';

class ComputerPasswordScreen extends StatefulWidget {
  const ComputerPasswordScreen({super.key});

  @override
  State<ComputerPasswordScreen> createState() => _ComputerPasswordScreenState();
}

class _ComputerPasswordScreenState extends State<ComputerPasswordScreen> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  final _deskChange = GlobalKey<DeskActionButtonState>();
  final _oldFocus = FocusNode();
  final _newFocus = FocusNode();
  final _againFocus = FocusNode();

  String? get _problem => _new.text.isEmpty
      ? kChoosePassword
      : rust.desktopStorePasswordProblem(password: _new.text);

  bool get _ready =>
      _old.text.isNotEmpty && _problem == null && _again.text == _new.text;

  @override
  void dispose() {
    for (final c in [_old, _new, _again]) {
      c.dispose();
    }
    for (final f in [_oldFocus, _newFocus, _againFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _change() async {
    try {
      await rust.desktopStoreChangePassword(
        oldPassword: _old.text,
        newPassword: _new.text,
      );
    } on ZafeError catch (e) {
      if (e.kind == ZafeErrorKind.wrongPassword) {
        _old.clear();
        _oldFocus.requestFocus();
      }
      rethrow;
    }
    if (mounted) context.pop();
  }

  Widget _field(
    String label,
    TextEditingController controller,
    FocusNode focus, {
    FocusNode? next,
  }) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          MobileTextField(
            secret: true,
            obscure: true,
            controller: controller,
            focusNode: focus,
            textInputAction: next == null ? null : TextInputAction.next,
            onChanged: (_) => setState(() {}),
            onSubmitted: next == null ? null : (_) => next.requestFocus(),
          ),
        ],
      ),
    );
  }

  Widget _desk(bool mismatch) {
    final d = context.desk;
    Widget field(
      String label,
      TextEditingController controller,
      FocusNode focus, {
      FocusNode? next,
      bool autofocus = false,
      bool invalid = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DeskLabel(label),
        DeskInput(
          controller: controller,
          focusNode: focus,
          obscure: true,
          autofocus: autofocus,
          invalid: invalid,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => next == null
              ? _deskChange.currentState?.run()
              : next.requestFocus(),
        ),
      ],
    );
    return DeskColumnPage(
      title: 'Password',
      children: [
        DeskNarrow(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              field(
                'Current password',
                _old,
                _oldFocus,
                next: _newFocus,
                autofocus: true,
              ),
              field('New password', _new, _newFocus, next: _againFocus),
              field('Again', _again, _againFocus, invalid: mismatch),
              DeskNote(
                mismatch ? 'The passwords differ.' : _problem ?? 'Strong.',
                color: mismatch ? d.destructiveText : null,
              ),
              const SizedBox(height: 22),
              DeskActionButton(
                key: _deskChange,
                alignStart: true,
                label: 'Change password',
                busyLabel: 'Changing...',
                large: true,
                enabled: _ready,
                onPressed: _change,
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mismatch =
        _again.text.isNotEmpty && !_new.text.startsWith(_again.text);
    if (isDesktopPlatform) return _desk(mismatch);
    return ZafeScreen(
      title: 'Password',
      bottom: ActionButton(
        label: 'Change password',
        busyLabel: 'Changing...',
        enabled: _ready,
        onPressed: _change,
      ),
      children: [
        _field('Current password', _old, _oldFocus, next: _newFocus),
        _field('New password', _new, _newFocus, next: _againFocus),
        _field('Again', _again, _againFocus),
        Text(
          mismatch ? 'The passwords differ.' : _problem ?? 'Strong.',
          style: AppTypography.labelLarge.copyWith(
            color: mismatch ? colors.text.destructive : colors.text.muted,
          ),
        ),
      ],
    );
  }
}
