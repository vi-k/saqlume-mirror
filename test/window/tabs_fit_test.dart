import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/tabs_fit.dart';

/// How the tabs of the bar share its width: the files go into one tab
/// where they do not fit, the tracker's items never (task 238: «Задачи в
/// группу не собираются никогда»), their part scrolling instead.
void main() {
  TabWidth tab(double cut, [double kept = 24]) => (cut: cut, kept: kept);
  List<TabWidth> many(int count, double cut, [double kept = 24]) => [
    for (var i = 0; i < count; i++) tab(cut, kept),
  ];
  final filesGroup = tab(0, 60);
  double filesWidth(TabsFit fit, List<TabWidth> files) =>
      fit.grouped.contains(TabsGroup.files)
      ? fit.widthOf(filesGroup)
      : files.fold(0, (sum, one) => sum + fit.widthOf(one));

  test('tabs that fit stand each its own width, whole', () {
    final tabs = {
      TabsGroup.epics: many(1, 60),
      TabsGroup.tasks: many(2, 100),
      TabsGroup.items: many(1, 100),
      TabsGroup.files: many(3, 50, 38),
    };
    final fit = TabsFit.of(room: 1000, tabs: tabs, filesGroup: filesGroup);
    expect(fit.grouped, isEmpty);
    expect(fit.cap, isNull);
    expect(fit.widest(tab(100)), isNull);
    expect(fit.widthOf(tab(100)), 124);
  });

  // Task 238, requirement 5: no group of tasks, however many.
  test('the tracker\'s items never go into a group, room or not', () {
    for (final room in [2000.0, 300.0, 40.0]) {
      final fit = TabsFit.of(
        room: room,
        tabs: {
          TabsGroup.epics: many(2, 60),
          TabsGroup.tasks: many(5, 40),
          TabsGroup.items: many(4, 40),
        },
        filesGroup: filesGroup,
      );
      expect(fit.grouped, isEmpty, reason: 'room $room');
      expect(fit.cap, isNull, reason: 'room $room: nothing is cut');
    }
  });

  // Task 238, «Вид», 4: «Сначала в группу «Файлы N» уходят файлы, затем
  // прокручиваются вкладки пунктов».
  test('with no room the files go together, and the items scroll', () {
    final files = many(4, 100, 38);
    final tabs = {TabsGroup.tasks: many(5, 40), TabsGroup.files: files};
    // 320 + 552 = 872 whole.
    final fit = TabsFit.of(room: 600, tabs: tabs, filesGroup: filesGroup);
    expect(fit.grouped, {TabsGroup.files});
    expect(fit.cap, isNull);
    // Narrower than the items: they scroll, the group stays whole.
    final narrow = TabsFit.of(room: 200, tabs: tabs, filesGroup: filesGroup);
    expect(narrow.grouped, {TabsGroup.files});
    expect(narrow.cap, isNull);
  });

  test('one file goes into no group', () {
    final tabs = {
      TabsGroup.tasks: many(1, 300),
      TabsGroup.files: many(1, 100, 38),
    };
    final fit = TabsFit.of(room: 400, tabs: tabs, filesGroup: filesGroup);
    expect(fit.grouped, isEmpty);
    expect(fit.cap, isNull, reason: 'the task scrolls, the file stands');
  });

  test('files that fit in no room past the items are cut, the items '
      'never', () {
    final files = [tab(40, 38), tab(300, 38)];
    // Room for the files alone: the long name at one width.
    final fit = TabsFit.of(
      room: 300,
      tabs: {TabsGroup.files: files},
      filesGroup: null,
    );
    expect(fit.grouped, isEmpty, reason: 'no group to go into');
    final cap = fit.cap!;
    expect(fit.widest(tab(300, 38)), cap);
    expect(fit.widthOf(tab(40, 38)), 78, reason: 'short words stand whole');
    expect(filesWidth(fit, files), lessThanOrEqualTo(300));
    expect(filesWidth(fit, files), greaterThan(298), reason: 'no room left');
    // Items before them keep the narrowest tab's room to scroll in.
    final beside = TabsFit.of(
      room: 300,
      tabs: {TabsGroup.tasks: many(3, 40), TabsGroup.files: files},
      filesGroup: null,
    );
    expect(filesWidth(beside, files), lessThanOrEqualTo(300 - TabsFit.least));
  });

  test('a file is cut to no less than 56 points, whatever room is left', () {
    final tabs = {
      TabsGroup.files: [tab(300), tab(300)],
    };
    final fit = TabsFit.of(room: 60, tabs: tabs, filesGroup: null);
    expect(fit.widthOf(tab(300)), TabsFit.least);
    expect(fit.widthOf(tab(300, 38)), TabsFit.least);
    expect(fit.widthOf(tab(10)), 34, reason: 'one narrower whole stays so');
  });

  test("a page's own tabs are cut to one width, the short ones whole", () {
    final tabs = [tab(40), tab(100), tab(60)];
    double width(double? cap) => tabs.fold(
      0,
      (sum, tab) =>
          sum + tab.kept + (cap == null || tab.cut < cap ? tab.cut : cap),
    );
    expect(TabsFit.capOf(width(null), tabs), isNull);
    for (final room in [width(null) - 1, 200.0, 150.0, 90.0]) {
      final cap = TabsFit.capOf(room, tabs)!;
      expect(width(cap), lessThanOrEqualTo(room));
      expect(width(cap), greaterThan(room - 3), reason: 'no room left');
    }
    expect(TabsFit.capOf(10, tabs), 0, reason: 'never under nothing');
  });
}
