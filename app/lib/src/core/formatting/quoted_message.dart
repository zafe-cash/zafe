final _breaks = RegExp(r'\s+');
final _doubleQuotes = RegExp('["\u201C-\u201F\u2033\u2036\uFF02]');

String? quotedMessage(String? message) {
  final line = (message ?? '')
      .replaceAll(_breaks, ' ')
      .replaceAll(_doubleQuotes, "'")
      .trim();
  return line.isEmpty ? null : '"$line"';
}

String withMessage(String to, String? message) =>
    [to, ?quotedMessage(message)].join(' · ');
