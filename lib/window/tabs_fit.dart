import 'dart:math' as math;

/// A tab's width on the bar over the centre, in points: [cut] the part of
/// its words «…» may shorten, [kept] the rest: its padding and its close.
typedef TabWidth = ({double cut, double kept});

/// The parts of the strip right of the console's and the Conversation's
/// tabs, in their order. Every tab of each stands on its own, and the strip
/// scrolls where they do not fit: the tracker's items since task 238,
/// «Каждая задача и каждый эпик — своя вкладка», the files since task 577,
/// «чтобы файлы во вкладках не группировались, пусть уезжают за край».
enum TabsGroup {
  /// The epics the session holds or leads.
  epics,

  /// The other items the session holds: tasks and releases.
  tasks,

  /// The other items open: on a project's page, beside a console, a task
  /// done, a new item's draft.
  items,

  /// The files.
  files,
}

/// The widest the words of the [tabs] stand, in whole points, for them all to
/// fit in [room], the longest cut to one width; null where they fit whole.
/// For the tabs of a page's own, a project's, which do not scroll (task 532).
double? tabsCap(double room, List<TabWidth> tabs) {
  var left = room;
  for (final tab in tabs) {
    left -= tab.kept;
  }
  final cuts = [for (final tab in tabs) tab.cut]..sort();
  if (cuts.fold(0.0, (sum, cut) => sum + cut) <= left) return null;
  // The shortest stand whole while each fits its even share of what is left.
  for (final (index, cut) in cuts.indexed) {
    final share = left / (cuts.length - index);
    if (cut > share) return math.max(0, share.floorToDouble());
    left -= cut;
  }
  return null;
}
