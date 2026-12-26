import 'package:flutter/foundation.dart' show listEquals;

import '../features/onboarding/setup_words.dart' show namesList;

enum SetupStage { unknown, waiting, words, gone, ready }

class SetupWait {
  const SetupWait({
    this.stage = SetupStage.waiting,
    this.missing = const [],
    this.wrong = const [],
    this.joined,
  });

  const SetupWait.unknown() : this(stage: SetupStage.unknown);

  final SetupStage stage;
  final List<String> missing;
  final List<String> wrong;
  final (int, int)? joined;

  bool get asks => stage == SetupStage.words || stage == SetupStage.ready;

  String get line => switch (stage) {
    SetupStage.unknown => 'Setting up',
    SetupStage.words => 'Compare safety words',
    SetupStage.gone => 'No longer on the server',
    SetupStage.ready => 'Ready. Back up your key.',
    SetupStage.waiting when wrong.isNotEmpty =>
      'Wrong vault from ${namesList(wrong)}',
    SetupStage.waiting when missing.length > 2 =>
      'Waiting for ${missing.length} signers',
    SetupStage.waiting when missing.isNotEmpty =>
      'Waiting for ${namesList(missing)}',
    SetupStage.waiting => switch (joined) {
      (final now, final all) => '$now of $all joined',
      null => 'Waiting for the signers',
    },
  };

  bool isSameAs(SetupWait other) =>
      stage == other.stage &&
      joined == other.joined &&
      listEquals(missing, other.missing) &&
      listEquals(wrong, other.wrong);
}
