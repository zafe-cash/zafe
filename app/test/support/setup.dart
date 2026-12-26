import 'dart:typed_data';

import 'package:zafe/src/rust/api/vault.dart' as rust;

import 'fakes.dart';
import 'payments.dart';

class SetupState extends FakeVaultState {
  SetupState(this.progress);
  final rust.SetupProgress progress;

  @override
  Uint8List? get material => null;

  @override
  String? get invite => 'zafe-invite-v4:abc';

  @override
  rust.VaultSummary? get summary => null;

  @override
  rust.SetupProgress? get membership => progress;
}

class SetupVault extends FakeVault {
  SetupVault(rust.SetupProgress progress) : super(SetupState(progress));

  @override
  Future<rust.SetupProgress> setupStep() async => fake.membership!;

  @override
  Future<void> renewInvite() async {}
}

rust.SetupProgress setupProgress({
  bool isCreator = true,
  List<String> members = const [me],
  bool sealed = false,
  String? words,
  List<String> waitingFor = const [],
}) => rust.SetupProgress(
  members: members,
  sealed: sealed,
  isCreator: isCreator,
  safetyNumber: words,
  waitingFor: waitingFor,
);
