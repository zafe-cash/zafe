import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/layout/mobile/seen_gate.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import '../features/signers/change_model.dart' show SeatTone;
import 'desktop_kit.dart';

class DeskSeat {
  const DeskSeat({
    required this.name,
    required this.label,
    this.keyHex,
    this.tone = SeatTone.plain,
    this.leaves = false,
    this.note,
    this.waits = false,
  });

  final String? keyHex;
  final String name;
  final String label;
  final SeatTone tone;
  final bool leaves;
  final String? note;
  final bool waits;

  Color ink(AppDesktopColors d) => switch (tone) {
    SeatTone.plain => d.muted,
    SeatTone.joins => d.okText,
    SeatTone.unknown => d.goldText,
  };
}

class DeskSeats extends StatelessWidget {
  const DeskSeats({
    super.key,
    required this.staying,
    this.leaving = const [],
    this.joining = const [],
    this.swaps = true,
    this.alignment = WrapAlignment.center,
  });

  final List<DeskSeat> staying;
  final List<DeskSeat> leaving;
  final List<DeskSeat> joining;
  final bool swaps;
  final WrapAlignment alignment;

  static const _most = 5;

  static bool isCrowd(int seats) => seats > _most;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final crowd = isCrowd(staying.length + leaving.length + joining.length);
    return Wrap(
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.start,
      spacing: 4,
      runSpacing: 12,
      children: [
        if (crowd && staying.isNotEmpty)
          _Crowd(staying)
        else
          for (final seat in staying) _Seat(seat),
        for (final seat in leaving) _Seat(seat),
        if (swaps && joining.isNotEmpty && leaving.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 17),
            child: DeskIcon(DeskIcons.forward, size: 22, color: d.goldText),
          ),
        for (final seat in joining) _Seat(seat),
      ],
    );
  }
}

double _seatWidth(BuildContext context) =>
    118 * math.min(MediaQuery.textScalerOf(context).scale(10) / 10, 1.7);

class _Seat extends StatelessWidget {
  const _Seat(this.seat);

  final DeskSeat seat;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return MustSee(
      what: (seat.keyHex, seat.label),
      child: SizedBox(
        width: _seatWidth(context),
        child: Column(
          children: [
            _Face(seat, size: 56),
            const SizedBox(height: 8),
            Text(
              seat.name,
              textAlign: TextAlign.center,
              style: DesktopType.bodyStrong.copyWith(color: d.ink),
            ),
            Text(
              seat.label,
              textAlign: TextAlign.center,
              style: DesktopType.body.copyWith(color: seat.ink(d)),
            ),
            if (seat.note case final note?)
              Text(
                note,
                textAlign: TextAlign.center,
                style: DesktopType.body.copyWith(
                  color: seat.waits ? d.muted : d.okText,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Face extends StatelessWidget {
  const _Face(this.seat, {required this.size});

  final DeskSeat seat;
  final double size;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final radius = BorderRadius.circular(size * 0.28);
    final key = seat.keyHex;
    final tile = key == null
        ? Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: d.surface,
              borderRadius: radius,
              border: Border.all(color: d.brandText, width: 1.5),
            ),
            alignment: Alignment.center,
            child: DeskIcon(DeskIcons.plus, color: d.brandText),
          )
        : SignerTile(keyHex: key, size: size);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: deskCardShadow(d),
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          color: seat.leaves ? d.window.withValues(alpha: 0.45) : null,
          border: Border.all(
            color: switch (seat.tone) {
              _ when seat.leaves => d.muted,
              SeatTone.joins => d.brandText,
              SeatTone.unknown => d.goldText,
              SeatTone.plain => d.line,
            },
            width: seat.tone == SeatTone.plain && !seat.leaves ? 1 : 1.5,
          ),
        ),
        child: tile,
      ),
    );
  }
}

class _Crowd extends StatelessWidget {
  const _Crowd(this.seats);

  final List<DeskSeat> seats;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    const size = 56.0;
    const step = 26.0;
    final shown = seats.take(8).toList();
    final width = size + step * (shown.length - 1);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        children: [
          SizedBox(
            width: width,
            height: size,
            child: Stack(
              children: [
                for (final (i, seat) in shown.indexed)
                  Positioned(
                    left: i * step,
                    child: _Face(seat, size: size),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${seats.length} signers',
            style: DesktopType.bodyStrong.copyWith(color: d.ink),
          ),
          Text(
            seats.length == 1 ? 'Stays' : 'Stay',
            style: DesktopType.body.copyWith(color: d.muted),
          ),
        ],
      ),
    );
  }
}

class DeskSeatList extends StatelessWidget {
  const DeskSeatList({super.key, required this.title, required this.seats});

  final String title;
  final List<DeskSeat> seats;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth / scale > 560 ? 2 : 1;
        const gap = 28.0;
        final width = (box.maxWidth - 44 - gap * (columns - 1)) / columns;
        return DeskCard(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: DesktopType.section.copyWith(color: d.ink)),
              const SizedBox(height: 6),
              Wrap(
                spacing: gap,
                children: [
                  for (final seat in seats)
                    SizedBox(
                      width: width,
                      child: MustSee(
                        what: (seat.keyHex, seat.label),
                        child: _SeatLine(seat),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SeatLine extends StatelessWidget {
  const _SeatLine(this.seat);

  final DeskSeat seat;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          _Face(seat, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              seat.name,
              style: DesktopType.bodyMedium.copyWith(color: d.ink),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            seat.note ?? seat.label,
            style: DesktopType.body.copyWith(
              color: seat.note == null
                  ? seat.ink(d)
                  : seat.waits
                  ? d.muted
                  : d.okText,
            ),
          ),
        ],
      ),
    );
  }
}
