import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/desktop/desk_security_chip.dart';
import 'package:zafe/src/features/home/seat_elsewhere.dart';
import 'package:zafe/src/rust/api/seat.dart';
import 'package:zafe/src/rust/api/signing.dart';

BigInt _secs(DateTime t) => BigInt.from(t.millisecondsSinceEpoch ~/ 1000);

AnchorState _anchor(AnchorKind kind, {MachineVerdict? verdict}) => AnchorState(
  kind: kind,
  reasons: const ['why'],
  oneTap: kind == AnchorKind.tpm,
  failClosed: kind != AnchorKind.tpm,
  machine: verdict == null
      ? null
      : MachineCheck(verdict: verdict, reasons: const []),
);

void main() {
  final now = DateTime(2026, 12, 8, 16, 5);

  test(
    'the seat card says when this device noticed, not when it was signed',
    () {
      final today = seatCopy(
        SeatInfo(
          state: SeatState.elsewhere,
          entryIndex: BigInt.one,
          at: _secs(DateTime(2026, 12, 8, 7, 42)),
          reason: '',
        ),
        'Ops fund',
        now: now,
      );
      expect(today.memo, contains('Ops fund, noticed at 07:42.'));
      final earlier = seatCopy(
        SeatInfo(
          state: SeatState.elsewhere,
          entryIndex: BigInt.one,
          at: _secs(DateTime(2026, 12, 3, 9, 5)),
          reason: '',
        ),
        'Ops fund',
        now: now,
      );
      expect(
        earlier.short,
        'Noticed on 3 Dec at 09:05 · signing paused',
      );
    },
  );

  test(
    'an unreadable journal gets its own wording and the phone says phone',
    () {
      final copy = seatCopy(
        SeatInfo(
          state: SeatState.unchecked,
          entryIndex: BigInt.zero,
          at: BigInt.zero,
          reason: 'unreadable',
        ),
        'Ops fund',
      );
      expect(copy.who, 'This phone can\'t check your seat');
      expect(useThisDeviceLabel, 'Use this phone');
    },
  );

  test('the chip card offers the step only where it can run', () {
    final memory = _anchor(AnchorKind.memory, verdict: MachineVerdict.physical);
    expect(chipView(memory, ChipHost.windows)!.canSecure, isTrue);
    expect(chipView(memory, ChipHost.linux)!.canSecure, isTrue);
    expect(chipView(memory, ChipHost.mac)!.canSecure, isFalse);
    expect(chipView(memory, ChipHost.appImage)!.canSecure, isFalse);
    expect(chipView(_anchor(AnchorKind.tpm), ChipHost.windows)!.state, 'On');
    final vm = chipView(
      _anchor(AnchorKind.unavailable, verdict: MachineVerdict.uncertain),
      ChipHost.windows,
    )!;
    expect(vm.canSecure, isFalse);
    expect(vm.title, 'Maybe a virtual machine');
    expect(chipView(_anchor(AnchorKind.phone), ChipHost.linux), isNull);
  });

  test('the desktop seat labels say computer', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(useThisDeviceLabel, 'Use this computer');
    expect(removeFromThisDeviceLabel, 'Remove from this computer');
    debugDefaultTargetPlatformOverride = null;
  });
}
