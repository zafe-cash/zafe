import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app and the docs give one time for a cancel', () {
    final other = RegExp(
      r'[^.\n]*cancel[^.\n]*(\.[^.\n]*)?(few minutes|a minute(?! or two)|within a minute)',
      caseSensitive: false,
    );
    final told = [
      for (final root in ['lib', '../infra/site/src'])
        for (final file in Directory(root).listSync(recursive: true))
          if (file is File && RegExp(r'\.(dart|astro|ts)$').hasMatch(file.path))
            for (final said in other.allMatches(file.readAsStringSync()))
              '${file.path}: ${said[0]!.trim()}',
    ];
    expect(told, isEmpty);
  });
}
