import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/tabs_fit.dart';

/// «табы вкладок всегда должны быть видны. при необходимости - обрезать
/// текст. перемотка не нужна» (the owner's task 74, 2026-12-03).
void main() {
  TabWidth tab(double cut, [double kept = 24]) => (cut: cut, kept: kept);
  List<TabWidth> many(int count, double cut, [double kept = 24]) => [
    for (var i = 0; i < count; i++) tab(cut, kept),
  ];
  final groups = {
    TabsGroup.tasks: tab(0, 70),
    TabsGroup.done: tab(0, 90),
    TabsGroup.files: tab(0, 60),
  };
  double width(TabsFit fit, Map<TabsGroup, List<TabWidth>> tabs) => [
    for (final part in TabsGroup.values)
      if (fit.grouped.contains(part))
        fit.widthOf(groups[part]!)
      else
        for (final one in tabs[part] ?? const <TabWidth>[]) fit.widthOf(one),
  ].fold(0, (a, b) => a + b);

  test('tabs that fit stand each its own width, whole', () {
    final tabs = {
      TabsGroup.tasks: many(2, 100),
      TabsGroup.done: many(1, 100),
      TabsGroup.files: many(3, 50, 38),
    };
    final fit = TabsFit.of(room: 1000, tabs: tabs, groups: groups);
    expect(fit.grouped, isEmpty);
    expect(fit.cap, isNull);
    expect(fit.widest(tab(100)), isNull);
    expect(fit.widthOf(tab(100)), 124);
  });

  // «если задач три и больше (или они не помещаются), тоже объединять в
  // одну вкладку».
  test('three tasks held and more stand as one tab, room or not', () {
    final fit = TabsFit.of(
      room: 2000,
      tabs: {TabsGroup.tasks: many(3, 40)},
      groups: groups,
    );
    expect(fit.grouped, {TabsGroup.tasks});
    expect(fit.cap, isNull);
  });

  // «на файлы места остаётся мало, поэтому предлагаю при нехватке места
  // объединять их отдельной вкладкой файлы».
  test('with no room the files go together first, then the done, then the '
      'tasks', () {
    final tabs = {
      TabsGroup.tasks: many(2, 100),
      TabsGroup.done: many(2, 100, 38),
      TabsGroup.files: many(4, 100, 38),
    };
    // 248 + 276 + 552 = 1076 whole.
    var fit = TabsFit.of(room: 600, tabs: tabs, groups: groups);
    expect(fit.grouped, {TabsGroup.files});
    expect(fit.cap, isNull);
    expect(width(fit, tabs), lessThanOrEqualTo(600));

    fit = TabsFit.of(room: 400, tabs: tabs, groups: groups);
    expect(fit.grouped, {TabsGroup.files, TabsGroup.done});
    expect(fit.cap, isNull);

    fit = TabsFit.of(room: 240, tabs: tabs, groups: groups);
    expect(fit.grouped, {TabsGroup.files, TabsGroup.done, TabsGroup.tasks});
    expect(fit.cap, isNull);
  });

  test('a part of one tab goes into no group', () {
    final tabs = {
      TabsGroup.tasks: many(1, 300),
      TabsGroup.done: many(1, 300, 38),
      TabsGroup.files: many(1, 300, 38),
    };
    final fit = TabsFit.of(room: 600, tabs: tabs, groups: groups);
    expect(fit.grouped, isEmpty);
    expect(fit.cap, isNotNull);
  });

  test('past the groups the longest words are cut to one width till all '
      'fits, the short ones whole', () {
    final tabs = {
      TabsGroup.tasks: [tab(40), tab(300)],
      TabsGroup.files: [tab(200, 38)],
    };
    // 64 + 324 + 238 = 626 whole, in 400: the long two at one width.
    final fit = TabsFit.of(room: 400, tabs: tabs, groups: const {});
    expect(fit.grouped, isEmpty, reason: 'no group to go into');
    final cap = fit.cap!;
    expect(fit.widest(tab(300)), cap);
    expect(fit.widthOf(tab(40)), 64, reason: 'short words stand whole');
    expect(width(fit, tabs), lessThanOrEqualTo(400));
    expect(width(fit, tabs), greaterThan(398), reason: 'no room left over');
  });

  test('a tab is cut to no less than 56 points, whatever room is left', () {
    final tabs = {
      TabsGroup.tasks: [tab(300), tab(300)],
    };
    final fit = TabsFit.of(room: 60, tabs: tabs, groups: const {});
    expect(fit.widthOf(tab(300)), TabsFit.least);
    expect(fit.widthOf(tab(300, 38)), TabsFit.least);
    expect(fit.widthOf(tab(10)), 34, reason: 'one narrower whole stays so');
  });
}
