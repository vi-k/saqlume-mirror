import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A fraction is written with a point in any language of the window: the
/// owner's decision of 2026-09-05 (`docs/conventions.md`), as saqlume is
/// written for programmers. `NumberFormat` given the window's language writes
/// a comma in Russian, «7,5 ГБ», and twice that came back unnoticed: the
/// tracker's analytics (2026-12-12) and the Runs block (task 150). The source
/// cannot tell a fractional `NumberFormat` from a whole one, so the one in
/// `formatDecimal` (`lib/app/formatting.dart`) is the only one there is.
void main() {
  test('only formatDecimal formats a number', () {
    final word = RegExp(r'\bNumberFormat\b');
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final lines = file.readAsLinesSync();
      for (final (index, line) in lines.indexed) {
        final code = line.trimLeft().startsWith('//') ? '' : line;
        if (!word.hasMatch(code)) continue;
        if (file.path == 'lib/app/formatting.dart' &&
            code.contains("NumberFormat(pattern, 'en')")) {
          continue;
        }
        offenders.add('${file.path}:${index + 1}: ${line.trim()}');
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'A fraction is written by formatDecimal (lib/app/formatting.dart), '
          "with a point in any language: the owner's decision "
          '(docs/conventions.md, «Десятичный разделитель — точка»).',
    );
  });
}
