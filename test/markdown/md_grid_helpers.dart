import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

/// The grid drawn under [finder].
RenderMdGrid mdGridUnder(WidgetTester tester, Finder finder) {
  RenderMdGrid? found;
  void visit(RenderObject object) {
    if (found != null) return;
    if (object is RenderMdGrid) {
      found = object;
      return;
    }
    object.visitChildren(visit);
  }

  visit(tester.renderObject(finder));
  return found ?? (throw StateError('No markdown grid under $finder'));
}

/// The lines the grid under [finder] drew last, as text.
List<String> mdGridDrawn(WidgetTester tester, Finder finder) =>
    mdGridUnder(tester, finder).drawn;
