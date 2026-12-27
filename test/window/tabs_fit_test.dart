import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/tabs_fit.dart';

/// How the tabs of a page's own share the room the bar leaves them.
void main() {
  TabWidth tab(double cut, [double kept = 24]) => (cut: cut, kept: kept);

  test("a page's own tabs are cut to one width, the short ones whole", () {
    final tabs = [tab(40), tab(100), tab(60)];
    double width(double? cap) => tabs.fold(
      0,
      (sum, tab) =>
          sum + tab.kept + (cap == null || tab.cut < cap ? tab.cut : cap),
    );
    expect(tabsCap(width(null), tabs), isNull);
    for (final room in [width(null) - 1, 200.0, 150.0, 90.0]) {
      final cap = tabsCap(room, tabs)!;
      expect(width(cap), lessThanOrEqualTo(room));
      expect(width(cap), greaterThan(room - 3), reason: 'no room left');
    }
    expect(tabsCap(10, tabs), 0, reason: 'never under nothing');
  });
}
