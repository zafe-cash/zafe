import 'package:flutter/widgets.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../theme/app_theme.dart';
import 'dot_qr_shape.dart';

const kQrQuietZone = PrettyQrQuietZone.modules(4);

const _ink = Color(0xFF0C0C0C);

const _mostWithSpareErrorCorrection = 106;

int scanQrLevel(String data) => data.length > _mostWithSpareErrorCorrection
    ? QrErrorCorrectLevel.L
    : QrErrorCorrectLevel.M;

class ScanQr extends StatelessWidget {
  const ScanQr({
    super.key,
    required this.data,
    required this.size,
    required this.semanticsLabel,
    this.radius = AppRadii.large,
  });

  final String data;
  final double size;
  final String semanticsLabel;
  final double radius;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticsLabel,
    image: true,
    child: ExcludeSemantics(
      child: Container(
        constraints: BoxConstraints(maxWidth: size),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: context.colors.surface.qrCode,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: AspectRatio(
          aspectRatio: 1,
          child: PrettyQrView.data(
            data: data,
            errorCorrectLevel: scanQrLevel(data),
            decoration: const PrettyQrDecoration(
              shape: DotQrShape(color: _ink),
              quietZone: kQrQuietZone,
            ),
          ),
        ),
      ),
    ),
  );
}
