import 'package:flutter/widgets.dart';

class RasterScale extends StatelessWidget {
  const RasterScale({super.key, required this.scale, required this.child});

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(devicePixelRatio: media.devicePixelRatio * scale),
      child: child,
    );
  }
}
