import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/device_lock_provider.dart';
import '../../providers/vault_provider.dart';
import '../layout/app_column.dart';
import '../theme/app_theme.dart';
import '../widgets/app_button.dart';
import '../widgets/app_icon.dart';
import '../widgets/mobile_text_field.dart';
import '../../desktop/desktop_lock.dart';
import 'app_lock.dart';
import 'desktop_secrets.dart';
import 'device_auth.dart';

class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({
    super.key,
    required this.child,
    this.usesPassword,
    this.now = DateTime.now,
  });
  final Widget child;
  final DateTime Function() now;
  final bool? usesPassword;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  DateTime? _awaySince;
  bool _awayDuringPrompt = false;

  bool _prompting = false;
  String? _message;

  bool get _usesPassword => widget.usesPassword ?? usesSealedStore;

  bool _covered = false;

  bool? _topResumed;
  late DateTime _lastInput;
  Timer? _idleTimer;

  void _touched([Object? _]) {
    if (!_isIdleTooLong()) _lastInput = widget.now();
    _checkIdle();
  }

  void _promptPassed() => _lastInput = widget.now();

  bool _onKey(KeyEvent _) {
    _touched();
    return false;
  }

  bool _isIdleTooLong([Duration? idle]) =>
      mounted &&
      !ref.read(appLockedProvider) &&
      lockWhenIdle(
        delay: ref.read(appLockDelayProvider),
        hasVaults: ref.read(vaultProvider).vaults.isNotEmpty,
        idle: idle ?? widget.now().difference(_lastInput),
      );

  void _checkIdle() {
    if (_isIdleTooLong() && !DeviceAuth.prompting) _lock();
  }

  static const _power = MethodChannel('xyz.zafe/power');

  Future<void> _onPowerCall(MethodCall call) async {
    if (call.method == 'sleep' && _isIdleTooLong(const Duration(days: 1))) {
      _lock();
    }
  }

  AppLifecycleState _state = AppLifecycleState.resumed;

  static const _privacy = MethodChannel('xyz.zafe/privacy');

  void _cover(bool covered) {
    if (covered != _covered && mounted) setState(() => _covered = covered);
  }

  void _updateCover() => _cover(
    !isDesktopPlatform &&
        privacyCoverFor(
              _state,
              prompting: DeviceAuth.prompting,
              topResumed: _topResumed,
            ) ==
            CoverMode.now,
  );

  Future<void> _onPrivacyCall(MethodCall call) async {
    if (call.method != 'topResumed') return;
    _topResumed = call.arguments as bool?;
    _updateCover();
  }

  Future<void> _readTopResumed() async {
    final bool? topResumed;
    try {
      topResumed = await _privacy.invokeMethod<bool>('isTopResumed');
    } on MissingPluginException {
      _updateCover();
      return;
    } on PlatformException {
      _updateCover();
      return;
    }
    _topResumed = topResumed;
    _updateCover();
  }

  @override
  void initState() {
    super.initState();
    _lastInput = widget.now();
    WidgetsBinding.instance.addObserver(this);
    _privacy.setMethodCallHandler(_onPrivacyCall);
    unawaited(_readTopResumed());
    if (isDesktopPlatform) {
      HardwareKeyboard.instance.addHandler(_onKey);
      DeviceAuth.passed.addListener(_promptPassed);
      _power.setMethodCallHandler(_onPowerCall);
      _idleTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) => _checkIdle(),
      );
    }
    if (ref.read(appLockedProvider) && !_usesPassword) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _askOnceInFront());
    }
  }

  void _askOnceInFront() {
    switch (WidgetsBinding.instance.lifecycleState) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _awaySince ??= DateTime.now();
      default:
        unawaited(_unlock());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _privacy.setMethodCallHandler(null);
    _idleTimer?.cancel();
    if (_idleTimer != null) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      DeviceAuth.passed.removeListener(_promptPassed);
      _power.setMethodCallHandler(null);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _state = state;
    _updateCover();
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        if (_awaySince == null) {
          _awaySince = DateTime.now();
          _awayDuringPrompt = DeviceAuth.prompting;
        }
      case AppLifecycleState.resumed:
        final since = _awaySince;
        _awaySince = null;
        if (since == null) return;
        final lock = lockOnResume(
          delay: ref.read(appLockDelayProvider),
          hasVaults: ref.read(vaultProvider).vaults.isNotEmpty,
          away: DateTime.now().difference(since),
          duringPrompt: _awayDuringPrompt,
        );
        if (lock) _lock();
        if (ref.read(appLockedProvider) &&
            !_awayDuringPrompt &&
            !_usesPassword) {
          unawaited(_unlock());
        }
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  void _lock() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _message = null);
    ref.read(appLockedProvider.notifier).lock();
  }

  Future<void> _unlock() async {
    if (_prompting || !mounted) return;
    setState(() {
      _prompting = true;
      _message = null;
    });
    final outcome = await ref
        .read(deviceAuthProvider)
        .unlock(required: true, reason: 'Unlock Zafe');
    if (!mounted) return;
    setState(() {
      _prompting = false;
      _message = switch (outcome) {
        UnlockOutcome.unlocked ||
        UnlockOutcome.notRequired ||
        UnlockOutcome.noScreenLock => null,
        UnlockOutcome.cancelled => null,
        UnlockOutcome.lockedOut => 'Too many attempts. Try again later',
        UnlockOutcome.failed => 'Couldn\'t confirm it\'s you',
      };
    });
    if (outcome.allowed) ref.read(appLockedProvider.notifier).unlock();
  }

  Future<bool> _unlockWithPassword(String password) async {
    final ok = await checkSealedStorePassword(password);
    if (ok && mounted) ref.read(appLockedProvider.notifier).unlock();
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    final locked = ref.watch(appLockedProvider);
    final gate = Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: locked,
          child: ExcludeSemantics(
            excluding: locked,
            child: IgnorePointer(ignoring: locked, child: widget.child),
          ),
        ),
        if (_covered && !locked) const PrivacyCover(),
        if (locked && isDesktopPlatform)
          DeskLockScreen(
            busy: _prompting,
            message: _message,
            check: _usesPassword
                ? (password) async => (
                    await checkSealedStorePassword(password)
                        ? UnlockResult.ok
                        : UnlockResult.wrong,
                    null,
                  )
                : null,
            onUnlock: _usesPassword
                ? () => ref.read(appLockedProvider.notifier).unlock()
                : () => unawaited(_unlock()),
          )
        else if (locked)
          LockScreen(
            busy: _prompting,
            message: _message,
            onUnlock: () => unawaited(_unlock()),
            checkPassword: _usesPassword ? _unlockWithPassword : null,
          ),
      ],
    );
    if (!isDesktopPlatform) return gate;
    return Listener(
      onPointerDown: _touched,
      onPointerHover: _touched,
      onPointerSignal: _touched,
      child: gate,
    );
  }
}

class PrivacyCover extends StatelessWidget {
  const PrivacyCover({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ColoredBox(
      color: colors.background.window,
      child: Center(child: _LockTile(colors: colors)),
    );
  }
}

class _LockTile extends StatelessWidget {
  const _LockTile({required this.colors});
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Container(
    width: 72,
    height: 72,
    decoration: BoxDecoration(
      color: colors.background.brandSubtle,
      borderRadius: BorderRadius.circular(AppRadii.large),
    ),
    alignment: Alignment.center,
    child: AppIcon(AppIcons.lock, size: 32, color: colors.icon.brand),
  );
}

class LockScreen extends StatelessWidget {
  const LockScreen({
    super.key,
    required this.onUnlock,
    this.busy = false,
    this.message,
    this.checkPassword,
  });

  final VoidCallback onUnlock;
  final bool busy;

  final String? message;

  final Future<bool> Function(String password)? checkPassword;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final check = checkPassword;
    return Material(
      color: colors.background.window,
      child: AppColumn(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Spacer(),
                        Center(child: _LockTile(colors: colors)),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          'Zafe is locked',
                          textAlign: TextAlign.center,
                          style: AppTypography.title.copyWith(
                            color: colors.text.accent,
                          ),
                        ),
                        if (message != null) ...[
                          const SizedBox(height: AppSpacing.s),
                          Text(
                            message!,
                            textAlign: TextAlign.center,
                            style: AppTypography.bodyMedium.copyWith(
                              color: colors.text.destructive,
                            ),
                          ),
                        ],
                        const Spacer(),
                        if (check != null)
                          _PasswordUnlock(check: check)
                        else
                          AppButton(
                            expand: true,
                            leading: const AppIcon(AppIcons.unlock, size: 20),
                            onPressed: busy ? null : onUnlock,
                            child: const Text('Unlock'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PasswordUnlock extends StatefulWidget {
  const _PasswordUnlock({required this.check});

  final Future<bool> Function(String password) check;

  @override
  State<_PasswordUnlock> createState() => _PasswordUnlockState();
}

class _PasswordUnlockState extends State<_PasswordUnlock> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  final _waits = PasswordWaits();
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

  Future<void> _submit() async {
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
    final ok = await widget.check(_password.text);
    if (!mounted) return;
    if (!ok) _waits.failed();
    _password.clear();
    setState(() {
      _busy = false;
      _problem = ok ? null : 'Wrong password';
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileTextField(
          secret: true,
          obscure: true,
          controller: _password,
          focusNode: _focus,
          enabled: !_busy,
          hintText: 'Password',
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => unawaited(_submit()),
        ),
        if (_problem != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            _problem!,
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.destructive,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.s),
        AppButton(
          expand: true,
          leading: const AppIcon(AppIcons.unlock, size: 20),
          onPressed: _busy || _password.text.isEmpty
              ? null
              : () => unawaited(_submit()),
          child: const Text('Unlock'),
        ),
      ],
    );
  }
}
