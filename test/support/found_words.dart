import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show mdHighlighter;

/// The pieces of text the search of the tracker's blocks lit, in the order
/// they are drawn; under [of] alone, when given.
List<String> foundWords(WidgetTester tester, {Finder? of}) {
  final texts = find.byType(RichText);
  final found = <String>[];
  final grounds = Brightness.values.map(mdHighlighter).toSet();
  for (final text in tester.widgetList<RichText>(
    of == null
        ? texts
        : find.descendant(of: of, matching: texts, matchRoot: true),
  )) {
    text.text.visitChildren((span) {
      if (span is TextSpan && grounds.contains(span.style?.backgroundColor)) {
        found.add(span.text ?? '');
      }
      return true;
    });
  }
  return found;
}
