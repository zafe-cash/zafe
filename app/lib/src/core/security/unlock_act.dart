class UnlockAct {
  const UnlockAct({
    required this.title,
    this.amount,
    this.address,
    this.payees = const [],
    this.facts = const [],
    this.line,
  });

  final String title;
  final String? amount;
  final String? address;
  final List<(String, String)> payees;
  final List<(String, String)> facts;
  final String? line;

  String get spoken => [
    title,
    ?amount,
    if (address case final to?) 'To $to',
    for (final (label, value) in facts) '$label: $value',
    ?line,
  ].join('. ');
}
