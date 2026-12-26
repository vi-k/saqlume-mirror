import 'dart:math' as math;

/// A tab's width on the bar over the centre, in points: [cut] the part of
/// its words «…» may shorten, [kept] the rest: its padding, its close, a
/// group's name and count.
typedef TabWidth = ({double cut, double kept});

/// The parts of the bar right of the console's and the Conversation's tabs,
/// in their order. The tracker's items, the first three, stand each as a
/// tab of its own always, whole, their part scrolling where they do not
/// fit: task 238, «Каждая задача и каждый эпик — своя вкладка... Задачи в
/// группу не собираются никогда». The files alone go into one tab.
enum TabsGroup {
  /// The epics the session holds or leads.
  epics,

  /// The other items the session holds: tasks and releases.
  tasks,

  /// The other items open: on an item's page, beside a console, a task
  /// done, a new item's draft.
  items,

  /// The files.
  files,
}

/// How the tabs of the bar share its width: the tracker's items each its
/// own tab, whole, never grouped and never cut, scrolling where they do
/// not fit (task 238, «Вид», 3 and 4); the files each its own tab while
/// all fits, then, of two and more, one tab, «Файлы N», at the bar's right.
/// Files that still do not fit in the room the items leave them, past the
/// narrowest tab's ([least]) for the items to scroll in, are cut, the
/// longest words to one width, no tab under [least]. See
/// `docs/records/2026-12-09-tracker-tabs-redo-design.md`; the files' group
/// is task 74's, «предлагаю при нехватке места объединять их отдельной
/// вкладкой файлы».
final class TabsFit {
  const TabsFit({this.grouped = const {}, this.cap});

  /// The parts standing as one tab each: none or the files.
  final Set<TabsGroup> grouped;

  /// The widest the words a file's tab may cut stand, in points; null where
  /// all stand whole.
  final double? cap;

  /// The narrowest a tab is cut to, in points, and the least room the
  /// items keep to scroll in.
  static const least = 56.0;

  /// The widest the cut words of the file's [tab] stand, in points; null
  /// for whole.
  double? widest(TabWidth tab) => switch (cap) {
    final cap? => math.max(cap, least - tab.kept),
    null => null,
  };

  /// How wide the file's [tab] stands, in points.
  double widthOf(TabWidth tab) =>
      tab.kept + math.min(tab.cut, widest(tab) ?? double.infinity);

  /// The widest the words of the [tabs] stand, in whole points, for them all
  /// to fit in [room], the longest cut to one width; null where they fit
  /// whole. For the tabs of a page's own, a project's, which never go into
  /// a group (task 532).
  static double? capOf(double room, List<TabWidth> tabs) {
    var left = room;
    for (final tab in tabs) {
      left -= tab.kept;
    }
    final cuts = [for (final tab in tabs) tab.cut]..sort();
    if (cuts.fold(0.0, (sum, cut) => sum + cut) <= left) return null;
    // The shortest stand whole while each fits its even share of what is
    // left.
    for (final (index, cut) in cuts.indexed) {
      final share = left / (cuts.length - index);
      if (cut > share) return math.max(0, share.floorToDouble());
      left -= cut;
    }
    return null;
  }

  /// Fits [tabs] of each part in [room], the files going into
  /// [filesGroup] when there is one and they are two at least.
  static TabsFit of({
    required double room,
    required Map<TabsGroup, List<TabWidth>> tabs,
    required TabWidth? filesGroup,
  }) {
    double whole(TabWidth tab) => tab.kept + tab.cut;
    final items = [
      for (final part in [TabsGroup.epics, TabsGroup.tasks, TabsGroup.items])
        ...?tabs[part],
    ].fold(0.0, (sum, tab) => sum + whole(tab));
    final files = tabs[TabsGroup.files] ?? const <TabWidth>[];
    double total(Set<TabsGroup> grouped, double? cap) {
      final fit = TabsFit(grouped: grouped, cap: cap);
      return grouped.contains(TabsGroup.files)
          ? fit.widthOf(filesGroup!)
          : files.fold(0, (sum, tab) => sum + fit.widthOf(tab));
    }

    if (files.isEmpty || items + total(const {}, null) <= room) {
      return const TabsFit();
    }
    final grouped = {
      if (filesGroup != null && files.length >= 2) TabsGroup.files,
    };
    final filesRoom = room - math.min(items, least);
    if (total(grouped, null) <= filesRoom) return TabsFit(grouped: grouped);
    // The widest whole point at which the files fit, cut no deeper than
    // needed.
    final widest = [
      if (grouped.contains(TabsGroup.files)) filesGroup! else ...files,
    ].fold(0.0, (most, tab) => math.max(most, tab.cut));
    var fits = 0;
    var over = widest.ceil();
    while (over - fits > 1) {
      final middle = (fits + over) ~/ 2;
      if (total(grouped, middle.toDouble()) <= filesRoom) {
        fits = middle;
      } else {
        over = middle;
      }
    }
    return TabsFit(grouped: grouped, cap: fits.toDouble());
  }
}
