import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where [paragraph] of the comment shown in the row of [line] stands on the
/// screen: the comment is one text, a paragraph a line of it.
Rect todoNoteParagraph(WidgetTester tester, int line, String paragraph) {
  final shown = tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.byKey(Key('todo-note-$line')),
      matching: find.byType(RichText),
    ),
  );
  final paragraphs = shown.text.toPlainText().split('\n');
  final index = paragraphs.indexOf(paragraph);
  expect(index, isNonNegative, reason: '«$paragraph» is not a paragraph');
  var at = 0;
  for (final before in paragraphs.take(index)) {
    at += before.length + 1;
  }
  final boxes = shown.getBoxesForSelection(
    TextSelection(baseOffset: at, extentOffset: at + paragraph.length),
  );
  return boxes
      .map((box) => box.toRect())
      .reduce((a, b) => a.expandToInclude(b))
      .shift(shown.localToGlobal(Offset.zero));
}
