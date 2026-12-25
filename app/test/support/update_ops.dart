import 'package:zafe/src/rust/api/update.dart';
import 'package:zafe/src/services/desktop_update.dart';

UpdateOffer updateOffer(
  String version, {
  UpdateMethod method = UpdateMethod.appImage,
  bool mandatory = false,
}) => UpdateOffer(
  version: version,
  mandatory: mandatory,
  notes: 'https://github.com/zafe-cash/zafe/releases/tag/desktop-v$version',
  sequence: BigInt.from(7),
  method: method,
);

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class FakeUpdateOps implements UpdateOps {
  DateTime clock = DateTime(2026, 12, 25, 12);
  UpdateOffer? offer;
  BigInt? staleSince;
  Object? checkError;
  Object? stageError;
  Object? applyError;
  bool? metered;
  bool hasKey = true;
  InstalledRelease? release;
  ApplyOutcome outcome = ApplyOutcome.relaunch;

  int checks = 0;
  int stages = 0;
  int applies = 0;
  int quits = 0;
  final seen = <BigInt>[];
  final opened = <String>[];

  void offers(
    String version, {
    UpdateMethod method = UpdateMethod.appImage,
    bool mandatory = false,
  }) => offer = updateOffer(version, method: method, mandatory: mandatory);

  @override
  bool get active => true;

  @override
  DateTime now() => clock;

  @override
  Future<bool> enabled() async => hasKey;

  @override
  Future<UpdateCheck> check(BigInt sequence) async {
    checks++;
    seen.add(sequence);
    if (checkError case final error?) throw error;
    return UpdateCheck(
      sequence: BigInt.from(7),
      staleSince: staleSince,
      offer: offer,
    );
  }

  @override
  Future<StagedUpdate> stage(BigInt sequence) async {
    stages++;
    if (stageError case final error?) throw error;
    return StagedUpdate(
      version: offer!.version,
      sequence: BigInt.from(7),
      sha256: '${offer!.version}-sha256',
    );
  }

  @override
  Future<void> tidy() async {}

  @override
  Future<InstalledRelease?> installed() async => release;

  @override
  Future<bool?> isMetered() async => metered;

  @override
  Future<AppliedUpdate> apply(BigInt sequence, String sha256) async {
    applies++;
    if (applyError case final error?) throw error;
    return AppliedUpdate(
      outcome: outcome,
      program: outcome == ApplyOutcome.relaunch ? '/apps/zafe.AppImage' : null,
    );
  }

  @override
  Future<void> openWhenClosed(String program) async => opened.add(program);

  @override
  Future<void> quit() async => quits++;
}
