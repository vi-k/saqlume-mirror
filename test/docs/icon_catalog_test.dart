import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';

/// `docs/icons.md` is the catalog of every icon the app wears. These cases
/// keep it whole: a sign added to the code, or a glyph of Material taken into
/// it, fails here until the catalog names it — and its picture, drawn by
/// `tool/icon_catalog_test.dart`, shows it.
void main() {
  final catalog = File('docs/icons.md').readAsStringSync();
  final picture = File('tool/icon_catalog_test.dart').readAsStringSync();

  test('names every sign of the app\'s own hand', () {
    final missing = [
      for (final sign in AgentSign.values)
        if (!catalog.contains('`${sign.name}`')) sign.name,
    ];
    expect(missing, isEmpty);
  });

  test('names every glyph of Material the app still wears', () {
    final used = <String>{
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final match in RegExp(
            r'\bIcons\.(\w+)',
          ).allMatches(file.readAsStringSync()))
            match.group(1)!,
    };
    final listed = {
      for (final match in RegExp(r'`Icons\.(\w+)`').allMatches(catalog))
        match.group(1)!,
    };
    expect(listed, used, reason: 'docs/icons.md, «Material»');
    expect(
      [
        for (final glyph in used)
          if (!picture.contains('Icons.$glyph')) glyph,
      ],
      isEmpty,
      reason: 'tool/icon_catalog_test.dart, materialGlyphs',
    );
  });

  test('names the drawings and marks that are not signs', () {
    for (final name in [
      'FoldMark',
      'BlockFoldMark',
      'Icicles',
      'MenuSign',
      'PickerCheck',
      '🔴',
      '🟠',
    ]) {
      expect(catalog, contains(name));
    }
  });
}
