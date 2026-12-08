import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/security/desktop_secrets.dart'
    show isDesktopPlatform, yourDevice;
import '../../desktop/desk_scan.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../../core/config/relay_presets.dart';
import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../rust/api/proposals.dart' as rust_proposals;
import '../../rust/api/repair.dart' as rust_repair;
import '../../rust/api/link.dart' as rust_link;
import '../link/link_records.dart' show kLinkCodeElsewhere, kLinkScanRejected;
import '../../rust/api/vault.dart' as rust;
import '../onboarding/invite_link.dart';

class ScanInviteScreen extends StatelessWidget {
  const ScanInviteScreen({super.key});

  @override
  Widget build(BuildContext context) => QrScanScreen(
    title: 'Scan invite',
    rejected:
        'That QR code isn\'t a Zafe invite. Scan the one on the vault creator\'s '
        'setup screen.',
    accept: (raw) {
      final invite = extractInvite(raw);
      if (invite == null) return null;
      try {
        rust.parseInvite(invite: invite);
        return invite;
      } catch (_) {
        return null;
      }
    },
  );
}

class ScanRecoveryScreen extends StatelessWidget {
  const ScanRecoveryScreen({super.key});

  @override
  Widget build(BuildContext context) => QrScanScreen(
    title: 'Scan recovery code',
    rejected:
        'That QR code isn\'t a Zafe recovery code. Scan the one on the "Recover your '
        'seat" screen.',
    accept: (raw) {
      try {
        rust_repair.parseRecoveryCode(code: raw);
        return raw.trim();
      } catch (_) {
        return null;
      }
    },
  );
}

class ScanRelayScreen extends StatelessWidget {
  const ScanRelayScreen({super.key});

  @override
  Widget build(BuildContext context) => QrScanScreen(
    title: 'Scan server',
    rejected: 'That QR code isn\'t a server address.',
    accept: (raw) => parseRelayInput(raw).url == null ? null : raw.trim(),
  );
}

class ScanSeatLinkScreen extends StatelessWidget {
  const ScanSeatLinkScreen({super.key});

  @override
  Widget build(BuildContext context) => QrScanScreen(
    title: 'Scan vault link',
    rejected:
        'That QR code isn\'t a vault link. Scan the one on your co-signer\'s '
        '"Replace a lost device" screen.',
    accept: (raw) {
      try {
        rust_repair.parseSeatLink(text: raw);
        return raw.trim();
      } catch (_) {
        return null;
      }
    },
  );
}

class ScannedRecipient {
  const ScannedRecipient({required this.raw, required this.request});
  final String raw;
  final rust_proposals.ScannedRequest request;

  bool get hasAmount => request.payments.any((p) => p.amountZat > BigInt.zero);
}

class ScanRecipientScreen extends StatefulWidget {
  const ScanRecipientScreen({super.key, required this.network});
  final String network;

  @override
  State<ScanRecipientScreen> createState() => _ScanRecipientScreenState();
}

class _ScanRecipientScreenState extends State<ScanRecipientScreen> {
  String? _problem;

  @override
  Widget build(BuildContext context) => QrScanScreen(
    title: 'Scan recipient',
    rejected: _problem ?? 'That QR code isn\'t a Zcash address.',
    accept: (raw) {
      final request = rust_proposals.parsePaymentRequest(
        networkName: widget.network,
        text: raw,
      );
      if (request.problem.isEmpty) {
        return ScannedRecipient(raw: raw.trim(), request: request);
      }
      if (_problem != request.problem) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _problem = request.problem);
        });
      }
      return null;
    },
  );
}

class QrScanScreen extends StatelessWidget {
  const QrScanScreen({
    super.key,
    required this.title,
    this.prompt = '',
    required this.rejected,
    required this.accept,
    this.linkCodes = false,
  });
  final String title;
  final String prompt;
  final String rejected;

  final Object? Function(String raw) accept;

  final bool linkCodes;

  bool _elsewhere(String raw) => !linkCodes && rust_link.isLinkCode(text: raw);

  Object? _accept(String raw) => _elsewhere(raw) ? null : accept(raw);

  String _rejectedFor(String raw) =>
      _elsewhere(raw) ? kLinkCodeElsewhere : rejected;

  @override
  Widget build(BuildContext context) => isDesktopPlatform
      ? DeskScan(title: title, rejected: rejected, accept: _accept)
      : _PhoneQrScan(
          title: title,
          prompt: prompt,
          rejectedFor: _rejectedFor,
          accept: _accept,
        );
}

class ScanLinkScreen extends StatelessWidget {
  const ScanLinkScreen({super.key});

  @override
  Widget build(BuildContext context) => QrScanScreen(
    title: 'Link a computer',
    prompt: 'Scan the code on your computer',
    rejected: kLinkScanRejected,
    linkCodes: true,
    accept: (raw) => rust_link.isLinkCode(text: raw) ? raw.trim() : null,
  );
}

class _PhoneQrScan extends StatefulWidget {
  const _PhoneQrScan({
    required this.title,
    required this.prompt,
    required this.rejectedFor,
    required this.accept,
  });
  final String title;
  final String prompt;
  final String Function(String raw) rejectedFor;

  final Object? Function(String raw) accept;

  @override
  State<_PhoneQrScan> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<_PhoneQrScan>
    with WidgetsBindingObserver {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _done = false;
  bool _rejected = false;
  String _rejectedText = '';
  bool _noCodeInImage = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_start());
      case AppLifecycleState.inactive:
        if (_controller.value.isRunning) unawaited(_controller.stop());
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        break;
    }
  }

  Future<void> _start() async {
    if (_done) return;
    try {
      await _controller.start();
    } catch (_) {}
  }

  Future<void> _chooseImage() async {
    final picked = await FilePicker.pickFile(type: FileType.image);
    final path = picked?.path;
    if (path == null || !mounted) return;
    BarcodeCapture? capture;
    try {
      capture = await _controller.analyzeImage(
        path,
        formats: const [BarcodeFormat.qrCode],
      );
    } catch (_) {
      capture = null;
    }
    if (!mounted) return;
    if (capture == null || capture.barcodes.isEmpty) {
      setState(() => _noCodeInImage = true);
      return;
    }
    _noCodeInImage = false;
    _onDetect(capture);
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final code in capture.barcodes) {
      final raw = code.rawValue;
      if (raw == null) continue;
      final value = widget.accept(raw);
      if (value != null) {
        _done = true;
        unawaited(HapticFeedback.selectionClick());
        context.pop(value);
        return;
      }
    }
    final seen = capture.barcodes.map((c) => c.rawValue).nonNulls.firstOrNull;
    if (seen != null) {
      final text = widget.rejectedFor(seen);
      if (!_rejected || text != _rejectedText) {
        setState(() {
          _rejected = true;
          _rejectedText = text;
        });
      }
    }
  }

  final _cameraKey = GlobalKey();

  Widget _layout(BuildContext context, BoxConstraints box) {
    final colors = context.colors;
    final camera = KeyedSubtree(
      key: _cameraKey,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.xLarge),
        child: ColoredBox(
          color: const Color(0xFF0C0C0C),
          child: MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) =>
                _ScannerError(error: error, onRetry: _start),
            overlayBuilder: (_, _) => const _Frame(),
          ),
        ),
      ),
    );
    final controls = [
      Text(
        _noCodeInImage
            ? 'No QR code found in that image. Choose a clearer one.'
            : _rejected
            ? _rejectedText
            : widget.prompt,
        textAlign: TextAlign.center,
        style: AppTypography.bodyMedium.copyWith(
          color: _rejected || _noCodeInImage
              ? colors.text.destructive
              : colors.text.secondary,
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      AppButton(
        expand: true,
        variant: AppButtonVariant.secondary,
        leading: const AppIcon(AppIcons.importWallet, size: 20),
        onPressed: _chooseImage,
        child: const Text('Choose image'),
      ),
    ];
    if (box.maxHeight >= 400) {
      return Column(
        children: [
          Expanded(child: camera),
          const SizedBox(height: AppSpacing.md),
          ...controls,
        ],
      );
    }
    if (box.maxWidth >= 480) {
      return Row(
        children: [
          Expanded(child: camera),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: controls,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return SingleChildScrollView(
      child: Column(
        children: [
          SizedBox(height: math.max(200, box.maxHeight * 0.75), child: camera),
          const SizedBox(height: AppSpacing.md),
          ...controls,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            MobileTopNav.back(
              title: widget.title,
              onBack: () => context.pop(),
              trailing: _TorchButton(controller: _controller),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: LayoutBuilder(builder: _layout),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => Center(
        child: SizedBox.square(
          dimension: box.biggest.shortestSide * 0.7,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.large),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.85),
                width: 3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.controller});
  final MobileScannerController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: controller,
      builder: (context, state, _) {
        final torch = state.torchState;
        if (torch == TorchState.unavailable || !state.isRunning) {
          return const SizedBox.shrink();
        }
        final on = torch == TorchState.on;
        return IconButton(
          tooltip: on ? 'Turn off flashlight' : 'Turn on flashlight',
          onPressed: () => unawaited(controller.toggleTorch()),
          icon: Icon(
            on ? Icons.flashlight_off_rounded : Icons.flashlight_on_rounded,
            color: context.colors.text.primary,
          ),
        );
      },
    );
  }
}

class _ScannerError extends StatelessWidget {
  const _ScannerError({required this.error, required this.onRetry});
  final MobileScannerException error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    const light = Color(0xFFE8ECF2);
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              denied ? AppIcons.cameraDenied : AppIcons.warningCircle,
              size: 40,
              color: light,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              denied ? 'Camera access is off' : 'The camera didn\'t start',
              textAlign: TextAlign.center,
              style: AppTypography.bodyLarge.copyWith(
                color: light,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              denied
                  ? 'Allow camera access in $yourDevice\'s settings, or go back and paste it instead.'
                  : 'Try again, or go back and paste it instead.',
              textAlign: TextAlign.center,
              style: AppTypography.bodySmall.copyWith(
                color: light.withValues(alpha: 0.75),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (denied)
              AppButton(
                onPressed: () => unawaited(openAppSettings()),
                leading: const AppIcon(AppIcons.cog, size: 20),
                child: const Text('Open settings'),
              ),
            const SizedBox(height: AppSpacing.xs),
            AppButton(
              variant: AppButtonVariant.secondary,
              onPressed: () => unawaited(onRetry()),
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
