import 'package:material_ui/material_ui.dart' show BuildContext;

import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/blocks/section_colours.dart' show SectionPaint;
import 'tracker_book.dart';
import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_task_view.dart' show trackerTabItem;

/// The block of the panel whose colour the tracker's item whose tab is
/// [path] wears: the one it stands in, by the rule that lays the items out
/// in the blocks ([TrackerPlacing]): In progress, the Backlog,
/// the Deferred, the Releases or the Archive. A task under way
/// stands in In progress, apart from its epic too. A task closed, in the
/// list still or archived, wears the Archive's at once, though the panel
/// stands it under its live epic as well: «закрытая задача цвета архива,
/// полоса эпика остаётся его цвета» (the owner, task 360). A new item's
/// draft stands where the item will: a task of an epic with its epic, a
/// routine in the block of its kind ([routineBlockOf]), any other in the
/// Backlog. Null for an item
/// [book] has read nothing of.
///
/// Task 238, requirement 12: «Цвет вкладки и её текста — цвет блока
/// панели, в котором стоит пункт... держит его сессия или нет».
CompactBlockKind? trackerItemBlock(TrackerBook? book, String path) {
  if (book == null) return null;
  if (trackerNewTabOf(path) case final made?) {
    // A new routine stands where it will (task 323).
    if (made.routine case final kind?) {
      // A draft of a build whose form chose any rule is of its rule's kind.
      final draft = book.newDraft(path)?.routine;
      return routineBlockOf(draft == null ? kind : RoutineKind.of(draft.rule));
    }
    if (made.epic case final epic?) {
      final block = trackerItemBlock(
        book,
        trackerTabPath(made.project, TrackerNumber(epic)),
      );
      if (block != null) return block;
    }
    return CompactBlockKind.trackerBacklog;
  }
  // What a task changed wears its task's colour (task 452).
  if (trackerChangesTabOf(path) case (:final project, :final number)?) {
    return trackerItemBlock(
      book,
      trackerTabPath(project, TrackerNumber(number)),
    );
  }
  final tab = trackerTabOf(path);
  if (tab == null) return null;
  final list = book.list(tab.project);
  if (trackerTabItem(book, path) case final item? when list != null) {
    if (item.isRelease) return CompactBlockKind.trackerReleases;
    if (item.isRoutine) return routineBlockOf(item.routineKind);
    if (item.isEpic) return _blockOf(trackerEpicShelf(item));
    // Before its place: a closed task of an epic in In progress stands there
    // with it.
    if (trackerTaskClosed(item)) return CompactBlockKind.trackerArchive;
    final placing = TrackerPlacing.of(list);
    if (placing.atWork(item)) return CompactBlockKind.trackerWorking;
    return _blockOf(placing.shelfOf(item));
  }
  final number = tab.ref.number;
  // A closed routine stands in the routines' archive (task 522).
  if (number == null) {
    return list?.closedRoutine(tab.ref.key!) == null
        ? null
        : CompactBlockKind.trackerRoutineArchive;
  }
  final row = book.archived(tab.project, number);
  if (row == null) return null;
  if (row.isRelease) return CompactBlockKind.trackerReleases;
  return CompactBlockKind.trackerArchive;
}

/// The paint of the tab of the tracker's item [path] and of the lines its
/// page draws: its block's ([trackerItemBlock], [blockPaint]), grey with no
/// colour chosen for it or no block known.
SectionPaint trackerItemPaint(
  BuildContext context,
  TrackerBook? book,
  String path,
) => blockPaint(context, trackerItemBlock(book, path));

CompactBlockKind _blockOf(TrackerShelf? shelf) => switch (shelf) {
  null || TrackerShelf.working => CompactBlockKind.trackerWorking,
  TrackerShelf.backlog => CompactBlockKind.trackerBacklog,
  TrackerShelf.deferred => CompactBlockKind.trackerDeferred,
  TrackerShelf.archive => CompactBlockKind.trackerArchive,
};

/// The block a routine that starts as [kind] stands in (task 522).
CompactBlockKind routineBlockOf(RoutineKind kind) => switch (kind) {
  RoutineKind.manual => CompactBlockKind.trackerRoutineManual,
  RoutineKind.once => CompactBlockKind.trackerRoutineOnce,
  RoutineKind.event => CompactBlockKind.trackerRoutineEvent,
  RoutineKind.periodic => CompactBlockKind.trackerRoutine,
};
