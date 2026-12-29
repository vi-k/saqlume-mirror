import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The words on the screen that have less height than they take: a line that
/// the box round it cuts from above or below. Those cut by their width end in
/// an ellipsis, as the window means them to.
List<String> cutTexts(WidgetTester tester) {
  final cut = <String>[];
  void look(RenderObject object) {
    if (object is RenderParagraph && object.hasSize && object.size.width > 0) {
      final needs = object.getMaxIntrinsicHeight(object.size.width);
      if (needs > object.size.height + 0.5) {
        cut.add(
          '«${object.text.toPlainText()}» needs $needs, has '
          '${object.size.height}',
        );
      }
    }
    object.visitChildrenForSemantics(look);
  }

  look(tester.binding.renderViews.first);
  return cut;
}
