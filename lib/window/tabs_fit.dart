import 'dart:math' as math;

/// A tab's width on the bar over the centre, in points: [cut] the part of
/// its words «…» may shorten, [kept] the rest: its padding, its close, a
/// task's stage, a group's name and count.
typedef TabWidth = ({double cut, double kept});

/// The parts of the bar right of the console's and the Conversation's tabs,
/// in their order, each of which can stand as one tab of its own.
enum TabsGroup {
  /// The epics the session leads: each a tab of its own, never grouped.
  /// «с другими задачами она не объединяется» (the owner, task 134).
  epics,

  /// The tasks of the epic the session leads: one tab always, pinned, right
  /// after the epic's. «задачи эпика идут отдельной вкладкой-группой» (task
  /// 134).
  epicTasks,

  /// The tracker's tasks the session holds, other than those two.
  tasks,

  /// The tracker's tasks done or dropped that the session holds no longer.
  done,

  /// The pages of the tracker's tasks and epics open with a close: grouped
  /// apart from the files, «файлы гоуппируй отдельной вкладкой, задачи
  /// отдельной» (the owner, task 125).
  pages,

  /// The files.
  files,
}

/// How the tabs of the bar share its width with no scrolling: «табы
/// вкладок всегда должны быть видны. при необходимости - обрезать текст.
/// перемотка не нужна» (the owner's task 74, 2026-12-03). See
/// `docs/records/2026-12-03-console-and-conversation-tabs-design.md`.
///
/// Each tab stands its own width while they all fit, three tasks held and
/// more as one tab whatever the room: «если задач три и больше (или они не
/// помещаются), тоже объединять в одну вкладку». With no room the files go
/// into one tab, then the pages, then the done, then the tasks held, a part
/// of two tabs at least; past that the longest words are cut to one width
/// till all fits,
/// no tab under [least].
final class TabsFit {
  const TabsFit({this.grouped = const {}, this.cap});

  /// The parts standing as one tab each.
  final Set<TabsGroup> grouped;

  /// The widest the words a tab may cut stand, in points; null where all
  /// stand whole.
  final double? cap;

  /// The narrowest a tab is cut to, in points.
  static const least = 56.0;

  /// The widest the cut words of [tab] stand, in points; null for whole.
  double? widest(TabWidth tab) => switch (cap) {
    final cap? => math.max(cap, least - tab.kept),
    null => null,
  };

  /// How wide [tab] stands, in points.
  double widthOf(TabWidth tab) =>
      tab.kept + math.min(tab.cut, widest(tab) ?? double.infinity);

  /// Fits [tabs] of each part in [room], a part going into its one tab of
  /// [groups] when there is one for it.
  static TabsFit of({
    required double room,
    required Map<TabsGroup, List<TabWidth>> tabs,
    required Map<TabsGroup, TabWidth> groups,
    Set<TabsGroup> always = const {},
  }) {
    int count(TabsGroup part) => tabs[part]?.length ?? 0;
    bool joins(TabsGroup part, int least) =>
        groups.containsKey(part) && count(part) >= least;
    List<TabWidth> standing(Set<TabsGroup> grouped) => [
      for (final part in TabsGroup.values)
        if (grouped.contains(part)) groups[part]! else ...?tabs[part],
    ];
    double total(Set<TabsGroup> grouped, double? cap) {
      final fit = TabsFit(grouped: grouped, cap: cap);
      return standing(grouped).fold(0, (sum, tab) => sum + fit.widthOf(tab));
    }

    final grouped = {
      if (joins(TabsGroup.tasks, 3)) TabsGroup.tasks,
      for (final part in always)
        if (groups.containsKey(part)) part,
    };
    if (total(grouped, null) <= room) return TabsFit(grouped: grouped);
    for (final part in [
      TabsGroup.files,
      TabsGroup.pages,
      TabsGroup.done,
      TabsGroup.tasks,
    ]) {
      if (grouped.contains(part) || !joins(part, 2)) continue;
      grouped.add(part);
      if (total(grouped, null) <= room) return TabsFit(grouped: grouped);
    }
    // The widest whole point at which all fits, cut no deeper than needed.
    final widest = standing(grouped).fold(0.0, (most, tab) {
      return math.max(most, tab.cut);
    });
    var fits = 0;
    var over = widest.ceil();
    while (over - fits > 1) {
      final middle = (fits + over) ~/ 2;
      if (total(grouped, middle.toDouble()) <= room) {
        fits = middle;
      } else {
        over = middle;
      }
    }
    return TabsFit(grouped: grouped, cap: fits.toDouble());
  }
}
