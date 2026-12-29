import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart' show formatTimeNear;
import '../console/held_plates.dart';
import '../console/held_view.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import 'tracker_book.dart';
import 'tracker_done.dart';
import 'tracker_epic_tasks.dart';
import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_row_entries.dart';

/// What the board shows of the tracker of one project: [places], the epics
/// with their tasks and the tasks of none, and [done], what stands at the
/// foot as of a moment. [folds] of its epics; [steps], what the session of
/// an item does now (`trackerSteps`); [onOpen] shows an item.
typedef TrackerBoardPart = ({
  String project,
  TrackerList list,
  List<TrackerWorkingPlace> places,
  List<TrackerDone> Function(DateTime now) done,
  TrackerPlateFolds folds,
  Map<int, String> steps,
  ValueChanged<TrackerItem> onOpen,
});

/// Whether what is done has its row «Done» over it, for [kept] of it: with a
/// term always, as the row says it; else only under something [parts] have
/// in progress, which it sets apart: «если у сессии только выполненные
/// задачи, то пусть не будет строки "Выполненные"» (the owner, 2026-12-27,
/// task 581). With no row what is done is shown, folded before or not:
/// nothing would open it.
bool trackerDoneHasRow(
  List<TrackerBoardPart> parts, {
  required Duration? kept,
}) => kept != null || parts.any((part) => part.places.isNotEmpty);

/// The tasks and epics in progress on their plates, what is done at the
/// foot: one widget for the tab «In progress» of a project's page
/// (`TrackerWorkingView`), of all the project's, and for the top of a
/// session's Conversation (`SessionWordsField`), of the session's: «и "В
/// работе" и в Беседе должен быть один виджет. настраивая в будущем в одном
/// месте, он должен меняться в другом» (the owner, 2026-12-26, task 567).
/// The two give what stands on it, how long what is done stays, and where the
/// view and the folds are kept, and nothing of how it looks.
///
/// [lazy], it is a sliver of the page's list, which builds the plates that
/// show; over the Conversation's prompt, a box.
class TrackerBoard extends StatefulWidget {
  const TrackerBoard({
    super.key,
    required this.book,
    required this.parts,
    required this.view,
    required this.doneKept,
    required this.doneFolded,
    required this.onDoneFold,
    required this.onAddress,
    this.none,
    this.padding = EdgeInsets.zero,
    this.lazy = false,
  });

  final TrackerBook book;

  /// By project: a session may hold tasks of several.
  final List<TrackerBoardPart> parts;

  /// How every plate stands, turned by one button in the bar of tabs.
  final HeldView view;

  /// How long what is done stands at the foot, said in its heading; null for
  /// all of it, as a session's: «в Беседе выполненные сразу раскрыты
  /// и безграничны по времени» (the owner, 2026-12-26, task 567).
  final Duration? doneKept;

  /// Whether «Done» at the foot is folded, while it has its row
  /// ([trackerDoneHasRow]), and a press on that.
  final bool doneFolded;
  final ValueChanged<bool> onDoneFold;

  /// Opens the page a number of an item's important fields names, on its
  /// plate (task 602).
  final ValueChanged<Uri> onAddress;

  /// What stands over the foot with nothing in progress; nothing when null.
  final Widget? none;

  /// The room round what stands here; none with nothing.
  final EdgeInsets padding;

  /// Whether it is a sliver, not a box.
  final bool lazy;

  @override
  State<TrackerBoard> createState() => _TrackerBoardState();
}

class _TrackerBoardState extends State<TrackerBoard> {
  /// The key each item's stages are read under, by project and folder: kept
  /// while it stands here, so that a turn of the view does not read it
  /// again.
  final _stages = <String, Map<String, GlobalKey>>{};

  /// When what is done reads otherwise ([trackerDoneTurns]).
  DateTime? _turnsAt;
  Timer? _turn;

  @override
  void dispose() {
    _turn?.cancel();
    super.dispose();
  }

  void _turnAt(DateTime? at, DateTime now) {
    if (at == _turnsAt && (_turn?.isActive ?? at == null)) return;
    _turnsAt = at;
    _turn?.cancel();
    _turn = at == null
        ? null
        : Timer(at.difference(now), () {
            if (mounted) setState(() {});
          });
  }

  @override
  Widget build(BuildContext context) {
    final now = clock.now();
    final parts = widget.parts;
    _stages.removeWhere(
      (project, _) => !parts.any((part) => part.project == project),
    );
    final drawn = [
      for (final part in parts)
        (
          part: part,
          plates: TrackerPlates(
            context,
            book: widget.book,
            project: part.project,
            list: part.list,
            view: widget.view,
            folds: part.folds,
            onOpen: part.onOpen,
            onAddress: widget.onAddress,
            steps: part.steps,
            stages: _stages[part.project] ??= {},
          ),
        ),
    ];
    final done = [
      for (final (:part, :plates) in drawn)
        for (final each in part.done(now)) (plates: plates, done: each),
    ]..sort((a, b) => TrackerDone.earliestFirst(a.done, b.done));
    _turnAt(
      trackerDoneTurns(
        [for (final each in done) each.done],
        now,
        kept: widget.doneKept,
      ),
      now,
    );
    final rows = [
      if (parts.every((part) => part.places.isEmpty)) ?widget.none,
      ..._places(drawn),
      ..._done(context, done, now, [
        for (final (part: _, :plates) in drawn)
          ?plates.archiveProblem(named: drawn.length > 1),
      ]),
    ];
    for (final (part: _, :plates) in drawn) {
      plates.settle();
    }
    if (widget.lazy) {
      return SliverPadding(
        padding: rows.isEmpty ? EdgeInsets.zero : widget.padding,
        sliver: SliverMainAxisGroup(slivers: _slivers(rows)),
      );
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(padding: widget.padding, child: _spaced(rows));
  }

  /// What is in progress, by number: an epic and a release in its section,
  /// and the tasks between two of them as the view lays them, in the line one
  /// after another.
  List<Widget> _places(
    List<({TrackerBoardPart part, TrackerPlates plates})> drawn,
  ) {
    final rows = <Widget>[];
    var tasks = <Widget>[];
    void lay() {
      rows.addAll(drawn.first.plates.laid(tasks));
      tasks = [];
    }

    for (final (:part, :plates) in drawn) {
      for (final place in [...part.places]..sort(_byNumber)) {
        if (place.item.isEpic || place.item.isRelease) {
          lay();
          rows.add(_section(plates, place));
        } else {
          tasks.add(
            plates.plate(place.item, block: plates.blockOf(place.item)),
          );
        }
      }
    }
    if (tasks.isNotEmpty) lay();
    return rows;
  }

  static int _byNumber(TrackerWorkingPlace a, TrackerWorkingPlace b) {
    final byNumber = a.item.number.compareTo(b.item.number);
    return byNumber != 0 ? byNumber : a.item.folder.compareTo(b.item.folder);
  }

  /// The room over the row [index] of [rows]: a little wider than between an
  /// epic's tasks, and wider yet round an epic.
  static double _over(List<Widget> rows, int index) => index == 0
      ? 0
      : rows[index] is HeldItemSection || rows[index - 1] is HeldItemSection
      ? 8
      : 6;

  /// [rows] as slivers: an epic with its tasks one of its own, the rows
  /// between two of them in one list.
  static List<Widget> _slivers(List<Widget> rows) {
    final slivers = <Widget>[];
    var boxes = <Widget>[];
    var over = <double>[];
    void lay() {
      if (boxes.isNotEmpty) slivers.add(heldRowsSliver(boxes, over: over));
      boxes = [];
      over = [];
    }

    for (final (index, row) in rows.indexed) {
      final room = _over(rows, index);
      if (row is HeldItemSection && row.isSliver) {
        lay();
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.only(top: room),
            sliver: row,
          ),
        );
      } else {
        boxes.add(row);
        over.add(room);
      }
    }
    lay();
    return slivers;
  }

  /// [rows] one under another ([_over]).
  Widget _spaced(List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (index, row) in rows.indexed) ...[
        if (index > 0) SizedBox(height: _over(rows, index)),
        row,
      ],
    ],
  );

  /// An epic with its tasks by group, or a release.
  Widget _section(TrackerPlates plates, TrackerWorkingPlace place) {
    final item = place.item;
    final block = plates.blockOf(item);
    final paint = blockPaint(context, block);
    return HeldItemSection(
      plates.held(item, block: block),
      paint: paint,
      view: widget.view,
      lazy: widget.lazy,
      beside: plates.beside(item),
      step: item.isEpic ? plates.steps[item.number] : null,
      rows: item.isEpic
          ? plates.epicTasks(item, place.entries, paint)
          : const [],
    );
  }

  /// What is done at the foot, under its row when it has one, and why an
  /// archive could not be read whole, when it could not.
  List<Widget> _done(
    BuildContext context,
    List<({TrackerPlates plates, TrackerDone done})> done,
    DateTime now,
    List<Widget> problems,
  ) {
    final words = AppLocalizations.of(context)!;
    final hasRow = trackerDoneHasRow(widget.parts, kept: widget.doneKept);
    final folded = hasRow && widget.doneFolded;
    return [
      if (hasRow && done.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: done.first.plates.fold(
            switch (widget.doneKept) {
              null => words.trackerClosedFold(done.length),
              final kept => words.projectPageDone(kept.inHours, done.length),
            },
            Theme.of(context).colorScheme.onSurfaceVariant,
            key: const ValueKey('tracker-working-fold-done'),
            folded: folded,
            act: Act(
              OwnerAction.blockFold,
              what: TrackerEpicGroup.closed,
              on: !folded,
            ),
            onPressed: () => widget.onDoneFold(!folded),
          ),
        ),
      ...problems,
      if (!folded && done.isNotEmpty)
        ...done.first.plates.laid([
          for (final (:plates, done: each) in done)
            each.item.isEpic && widget.view != HeldView.line
                ? _doneEpic(plates, each, now)
                : plates.donePlate(each, at: _when(words, each, now)),
        ]),
    ];
  }

  static String? _when(
    AppLocalizations words,
    TrackerDone done,
    DateTime now,
  ) => switch (done.closed) {
    final closed? => formatTimeNear(words, closed, now: now),
    null => null,
  };

  /// An epic closed: its section with no task, which are in its tab.
  Widget _doneEpic(TrackerPlates plates, TrackerDone done, DateTime now) {
    const block = CompactBlockKind.trackerArchive;
    final paint = blockPaint(context, block);
    return HeldItemSection(
      plates.held(done.item, block: block, row: done.row),
      paint: paint,
      view: widget.view,
      stagesShown: false,
      beside: [
        if (_when(plates.words, done, now) case final at?)
          plates.closedAt(
            done,
            at,
            heldSectionColours(plates.theme, paint).words,
          ),
      ],
    );
  }
}
