import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../rust/api/desktop_store.dart' as rust;
import '../../rust/api/error.dart';
import '../config/network_config.dart';
import '../layout/app_column.dart';
import '../layout/mobile/zafe_screen.dart';
import '../storage/zafe_paths.dart';
import '../theme/app_theme.dart';
import '../theme/app_theme_host.dart';
import '../theme/material_theme.dart';
import '../widgets/action_button.dart';
import '../widgets/app_button.dart';
import '../widgets/mobile_text_field.dart';
import 'device_auth.dart';

bool get isDesktopOs =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

bool get isDesktopPlatform =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS => true,
      _ => false,
    };

String get thisDevice => isDesktopPlatform ? 'this computer' : 'this phone';

String get thisDeviceTitle =>
    isDesktopPlatform ? 'This computer' : 'This phone';

String get theDevice => isDesktopPlatform ? 'the computer' : 'the phone';

bool get usesSealedStore => !kIsWeb && (Platform.isWindows || Platform.isLinux);

Future<String> sealedStorePath() async =>
    '${(await ZafePaths.get()).dbDir}${Platform.pathSeparator}secrets.bin';

Future<void> openSealedStore() async {
  if (!usesSealedStore || rust.desktopStoreIsOpen()) return;
  final path = await sealedStorePath();
  final opened = Completer<void>();
  runApp(
    _SealedStoreApp(
      path: path,
      create: !rust.desktopStoreExists(path: path),
      onOpen: opened.complete,
    ),
  );
  await opened.future;
}

Future<bool> checkSealedStorePassword(String password) =>
    rust.desktopStoreCheckPassword(password: password);

class _SealedStoreApp extends StatelessWidget {
  const _SealedStoreApp({
    required this.path,
    required this.create,
    required this.onOpen,
  });

  final String path;
  final bool create;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => AppThemeHost(
    themeMode: ThemeMode.system,
    child: MaterialApp(
      title: kDesktopAppName,
      debugShowCheckedModeBanner: false,
      theme: buildMaterialLightTheme(),
      darkTheme: buildMaterialDarkTheme(),
      builder: (context, child) => AppColumn(child: child!),
      home: create
          ? ProtectComputerScreen(path: path, onOpen: onOpen)
          : UnlockComputerScreen(path: path, onOpen: onOpen),
    ),
  );
}

class ProtectComputerScreen extends StatefulWidget {
  const ProtectComputerScreen({
    super.key,
    required this.path,
    required this.onOpen,
  });

  final String path;
  final VoidCallback onOpen;

  @override
  State<ProtectComputerScreen> createState() => _ProtectComputerScreenState();
}

class _ProtectComputerScreenState extends State<ProtectComputerScreen> {
  final _password = TextEditingController();
  final _again = TextEditingController();
  final _passwordFocus = FocusNode();
  final _againFocus = FocusNode();
  bool _show = false;

  int get _min => rust.desktopStoreMinPasswordChars();

  bool get _ready =>
      _password.text.characters.length >= _min && _again.text == _password.text;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    _passwordFocus.dispose();
    _againFocus.dispose();
    super.dispose();
  }

  bool _creating = false;

  Future<void> _create() async {
    await rust.desktopStoreCreate(path: widget.path, password: _password.text);
    widget.onOpen();
  }

  Future<void> _submit() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      await _create();
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mismatch =
        _again.text.isNotEmpty && !_password.text.startsWith(_again.text);
    return ZafeScreen(
      title: 'Protect Zafe on this computer',
      showBack: false,
      bottom: ActionButton(
        label: 'Set password',
        busyLabel: 'Protecting...',
        enabled: _ready,
        onPressed: _create,
      ),
      children: [
        _Label('Password'),
        MobileTextField(
          secret: true,
          obscure: !_show,
          controller: _password,
          focusNode: _passwordFocus,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _againFocus.requestFocus(),
          trailing: _ShowToggle(
            shown: _show,
            onTap: () => setState(() => _show = !_show),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        _Label('Again'),
        MobileTextField(
          secret: true,
          obscure: !_show,
          controller: _again,
          focusNode: _againFocus,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_ready) unawaited(_submit());
          },
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          mismatch ? 'The passwords differ.' : 'At least $_min characters.',
          style: AppTypography.labelLarge.copyWith(
            color: mismatch ? colors.text.destructive : colors.text.muted,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'Zafe asks for it when it opens and before you approve. If you '
          'forget it, restore from your backup or ask your co-signers to move '
          'your seat.',
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
      ],
    );
  }
}

class UnlockComputerScreen extends StatefulWidget {
  const UnlockComputerScreen({
    super.key,
    required this.path,
    required this.onOpen,
  });

  final String path;
  final VoidCallback onOpen;

  @override
  State<UnlockComputerScreen> createState() => _UnlockComputerScreenState();
}

class _UnlockComputerScreenState extends State<UnlockComputerScreen> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  final _waits = PasswordWaits();
  bool _show = false;
  bool _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_busy || _password.text.isEmpty) return;
    final wait = _waits.remaining();
    if (wait > Duration.zero) {
      setState(
        () => _problem = 'Wait ${wait.inSeconds + 1} s, then try again.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await rust.desktopStoreUnlock(
        path: widget.path,
        password: _password.text,
      );
      widget.onOpen();
    } on ZafeError catch (e) {
      if (e.kind == ZafeErrorKind.wrongPassword) {
        _waits.failed();
        _password.clear();
        setState(() => _problem = 'Wrong password');
      } else {
        setState(() => _problem = e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ZafeScreen(
      title: 'Unlock $kDesktopAppName',
      showBack: false,
      bottom: ActionButton(
        label: 'Unlock',
        busyLabel: 'Unlocking...',
        enabled: _password.text.isNotEmpty && !_busy,
        onPressed: _unlock,
      ),
      children: [
        _Label('Password'),
        MobileTextField(
          secret: true,
          obscure: !_show,
          controller: _password,
          focusNode: _focus,
          enabled: !_busy,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => unawaited(_unlock()),
          trailing: _ShowToggle(
            shown: _show,
            onTap: () => setState(() => _show = !_show),
          ),
        ),
        if (_problem != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            _problem!,
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.destructive,
            ),
          ),
        ],
      ],
    );
  }
}

class PasswordWaits {
  PasswordWaits({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  int _failures = 0;
  DateTime? _until;

  static const freeTries = 5;

  void failed() {
    _failures++;
    if (_failures < freeTries) return;
    final seconds = 5 << (_failures - freeTries).clamp(0, 10);
    _until = _now().add(Duration(seconds: seconds));
  }

  Duration remaining() {
    final until = _until;
    if (until == null) return Duration.zero;
    final left = until.difference(_now());
    return left.isNegative ? Duration.zero : left;
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Text(
      text,
      style: AppTypography.labelLarge.copyWith(
        color: context.colors.text.secondary,
      ),
    ),
  );
}

class _ShowToggle extends StatefulWidget {
  const _ShowToggle({required this.shown, required this.onTap});

  final bool shown;
  final VoidCallback onTap;

  @override
  State<_ShowToggle> createState() => _ShowToggleState();
}

class _ShowToggleState extends State<_ShowToggle> {
  final _focus = FocusNode(skipTraversal: true);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextButton(
    focusNode: _focus,
    onPressed: widget.onTap,
    child: Text(
      widget.shown ? 'Hide' : 'Show',
      style: AppTypography.labelLarge.copyWith(
        color: context.colors.text.accent,
      ),
    ),
  );
}

final rootNavigatorKey = GlobalKey<NavigatorState>();

class PasswordAuthenticator implements DeviceAuthenticator {
  @override
  Future<bool> hasScreenLock() async => true;

  @override
  Future<bool> authenticate(String reason) async {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return false;
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: context.colors.background.neutralScrim,
      builder: (dialog) => _PasswordConfirm(reason: reason),
    );
    return ok ?? false;
  }
}

class _PasswordConfirm extends StatefulWidget {
  const _PasswordConfirm({required this.reason});

  final String reason;

  @override
  State<_PasswordConfirm> createState() => _PasswordConfirmState();
}

class _PasswordConfirmState extends State<_PasswordConfirm> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy || _password.text.isEmpty) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final ok = await checkSealedStorePassword(_password.text);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    _password.clear();
    setState(() {
      _busy = false;
      _problem = 'Wrong password';
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Dialog(
      backgroundColor: colors.background.base,
      surfaceTintColor: const Color(0x00000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xLarge),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm,
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.reason,
                style: AppTypography.bodyLarge.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.text.accent,
                ),
              ),
              const SizedBox(height: AppSpacing.s),
              MobileTextField(
                secret: true,
                obscure: true,
                controller: _password,
                focusNode: _focus,
                enabled: !_busy,
                hintText: 'Password',
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_confirm()),
              ),
              if (_problem != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _problem!,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.destructive,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              AppButton(
                expand: true,
                onPressed: _busy || _password.text.isEmpty
                    ? null
                    : () => unawaited(_confirm()),
                child: const Text('Confirm'),
              ),
              const SizedBox(height: AppSpacing.xs),
              AppButton(
                expand: true,
                variant: AppButtonVariant.ghost,
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
