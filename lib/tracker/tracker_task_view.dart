import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:team_logger/team_logger.dart' show Logger;

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../app/formatting.dart' show formatDayWithYear, formatTimeNear;
import '../console/claude_theme.dart' show claudeTheme;
import '../console/console_caret.dart';
import '../console/console_font.dart';
import '../console/console_link.dart' show ConsoleLinks;
import '../console/console_palette.dart';
import '../console/conversation_view.dart' show historyStepWords;
import '../console/drawer_colour.dart';
import '../console/drawer_line.dart';
import '../console/held_plates.dart';
import '../console/prompt_rule.dart';
import '../console/quoting.dart';
import '../console/session_words.dart'
    show ClosedTask, HeldKind, HeldStages, HeldTask, heldTaskWords;
import '../core/model/window_values.dart';
import '../core/native/native_control.dart';
import '../core/platform/places.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdFrame;
import '../markdown/md_glyphs.dart' show timeColour;
import '../markdown/md_grid_view.dart' show QuotePlace;
import '../marks/marked_picture.dart';
import '../marks/marked_words.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart';
import '../panel/blocks/tracker_routine_block.dart'
    show routinePill, routinePillWords, routineStateOf;
import '../panel/compact_block.dart'
    show headingBand, rowActionHeight, tintedOutline;
import '../project/saqlume_folder.dart';
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/cut_line.dart';
import '../shared/picture_intake.dart';
import '../shared/sign_beside.dart';
import '../shared/smaller_image.dart';
import '../shared/undo_apart.dart';
import '../shared/waiting_pictures.dart';
import '../shared/whole_commands.dart' show wholeCommands;
import '../shared/window_measure.dart';
import '../window/edit_menu.dart';
import '../window/file_drop.dart';
import '../window/project_page_layout.dart';
import '../window/window_controller.dart';
import 'tracker_answer.dart' show TrackerAnswerTyped;
import 'tracker_bar.dart';
import 'tracker_book.dart';
import 'tracker_card.dart'
    show trackerOwnersStatusWords, trackerOwnersStatusesFrom;
import 'tracker_comments_first.dart';
import 'tracker_directory.dart' show TrackerDirectory;
import 'tracker_edits.dart';
import 'tracker_epic_tasks.dart';
import 'tracker_feed.dart';
import 'tracker_field_bar.dart';
import 'tracker_field_line.dart' show TrackerFieldLinks;
import 'tracker_filter.dart'
    show TrackerPlacing, TrackerShelf, trackerTaskClosed, trackerUnderWay;
import 'tracker_grid.dart';
import 'tracker_item_block.dart' show trackerItemBlock, trackerItemPaint;
import 'tracker_model.dart';
import 'tracker_numbers.dart' show trackerKnownNumbers;
import 'tracker_offers.dart';
import 'tracker_page.dart'
    show
        trackerPutFile,
        trackerRequestEdit,
        trackerRequestEntry,
        trackerRequestQuote,
        trackerSignOf,
        trackerSplitQuote;
import 'tracker_pill.dart'
    show
        TrackerEpicState,
        TrackerOffersPill,
        TrackerPill,
        trackerEpicPillText,
        trackerEpicState,
        trackerEpicWaits,
        trackerPillWords,
        trackerQuietState,
        trackerReleaseName,
        trackerReleaseTitled;
import 'tracker_release_parts.dart';
import 'tracker_review_bar.dart' show TrackerReviewBar;
import 'tracker_routine_tab.dart';
import 'tracker_routine_words.dart'
    show routineNextWords, routineRunNote, routineTroubles;
import 'tracker_row_entries.dart' show trackerWaitsForOwner;
import 'tracker_row_parts.dart'
    show
        TrackerEpicChoice,
        trackerRoutineColour,
        trackerRoutineSign,
        TrackerModeChoice,
        TrackerTypeMenu,
        TrackerTypeSign,
        trackerCloseAtStage,
        trackerCardTheme,
        trackerCloseUnderWay,
        trackerOpenEpics;
import 'tracker_rows.dart' show TrackerCardsScope;
import 'tracker_search.dart' show trackerArchiveMoment;
import 'tracker_sessions.dart' show trackerHeardLive, trackerRecipient;
import 'tracker_slug.dart';
import 'tracker_stage_actions.dart';
import 'tracker_stage_card.dart' show TrackerStageHover;
import 'tracker_stage_pills.dart' show TrackerStagePills, trackerPlateType;
import 'tracker_type_dialog.dart' show TrackerTypeAccess;
import 'tracker_wait_dialog.dart';

/// The item a tracker tab's [path] shows, as [book] last listed it.
TrackerItem? trackerTabItem(TrackerBook? book, String path) {
  final tab = trackerTabOf(path);
  if (tab == null || book == null) return null;
  return book.list(tab.project)?.itemOf(tab.ref);
}

/// The cell of a tab's heading sign (task 324): as wide as before, as high
/// as the sign, so that it stands in the title's line without raising it.
const trackerHeadingSignCell = Size(16, 13);

/// [sign] beside a tab's heading, on the middle of the figures of its
/// number ([SignBeside]), in a row set on the heading's baseline. Centred in
/// a cell of 19 points, the alarm clock and the kinds' signs stood a point
/// and a half over the figures in the window's face: «во вкладке значок
/// будильник явно не по центру. и у техдолга тоже посмотри» — «не по центру
/// относительно строки заголовка» (the owner, task 324, 2026-12-14).
Widget trackerHeadingSign(ThemeData theme, Widget sign) => SignBeside(
  style: trackerPlateType(theme, 13).copyWith(fontWeight: FontWeight.w700),
  width: trackerHeadingSignCell.width,
  child: sign,
);

/// The item a tracker tab's [path] shows, live as [book] last listed it or
/// else closed, from its project's archive: the tab of a closed task names
/// it and wears its sign as an open one's does (task 324).
TrackerItem? trackerTabAnyItem(TrackerBook? book, String path) {
  final tab = trackerTabOf(path);
  if (tab == null || book == null) return null;
  return trackerTabItem(book, path) ??
      switch (tab.ref) {
        TrackerNumber(:final value) =>
          book.archived(tab.project, value)?.toItem(),
        TrackerRoutineKey(:final value) =>
          book.list(tab.project)?.closedRoutine(value)?.toItem(),
      };
}

/// The name of the stage the item a tracker tab shows stands at, as its
/// project's workflow names it ([trackerStageName]); none before the list
/// is read, before the first stage and for a tab of no item.
String? trackerTabStage(TrackerBook? book, String path) {
  final tab = trackerTabOf(path);
  final item = trackerTabItem(book, path);
  if (tab == null || item == null) return null;
  return trackerStageName(item, book?.list(tab.project)?.workflow);
}

/// What names a tracker tab whole: a task's `#13 Title`, live or archived
/// ([TrackerBook.titleOf]), its important fields between the two
/// ([trackerTabFields], task 599), a release's its name
/// ([trackerReleaseName]), the number alone before either is read; a new
/// item's tab its name in [words].
String trackerTabLabel(AppLocalizations words, TrackerBook? book, String path) {
  if (trackerNewTabOf(path) case final made?) {
    if (made.isEpic) return words.trackerNewEpicTab;
    if (made.routine != null) return words.trackerNewRoutineTab;
    return switch (made.epic) {
      final epic? => words.trackerNewTaskInEpicTab(epic),
      null => words.trackerNewTaskTab,
    };
  }
  if (trackerChangesTabOf(path) case final changes?) {
    return words.changesTab(changes.number);
  }
  if (sessionChangesTabOf(path) case final key?) {
    // `claude-<id>` in the store, `claude <id>` among the sessions.
    return switch (book?.sessions?.name(key.replaceFirst('-', ' '))) {
      final name? => words.changesOfSessionTab(name),
      null => words.changesOfSession,
    };
  }
  final tab = trackerTabOf(path);
  if (tab == null) return path;
  final release = trackerTabAnyItem(book, path);
  if (release != null && release.isRelease) {
    return '${tab.ref.written} ${trackerReleaseName(words, release)}';
  }
  return [
    tab.ref.written,
    ?trackerTabFields(words, book, path),
    ?book?.titleOf(tab.project, tab.ref),
  ].join(' ');
}

/// The values of the important fields of the task or the epic a tracker
/// tab shows, live or archived, a space between, in the order its type or
/// the workflow declares them (task 599), as its row words them; null for
/// a tab of anything else and with no value: «TT-3279 !2409».
String? trackerTabFields(
  AppLocalizations words,
  TrackerBook? book,
  String path,
) {
  final tab = trackerTabOf(path);
  final item = trackerTabAnyItem(book, path);
  if (tab == null || item == null) return null;
  return trackerItemFields(words, book?.list(tab.project)?.workflow, item);
}

/// The values of the important fields of [item], a task or an epic, as its
/// tab and its plates say them after its number ([trackerTabFields]); null
/// with none.
String? trackerItemFields(
  AppLocalizations words,
  TrackerWorkflowRef? workflow,
  TrackerItem item,
) => trackerItemFieldWords(
  words,
  workflow,
  item,
)?.map((each) => each.text).join(' ');

/// [trackerItemFields] by the field, whose numbers open their pages on a
/// plate and in a heading (task 602).
List<TrackerFieldWords>? trackerItemFieldWords(
  AppLocalizations words,
  TrackerWorkflowRef? workflow,
  TrackerItem item,
) {
  final today = clock.now();
  final shown = [
    for (final (:field, :reading) in trackerFieldsWithValues(
      workflow,
      item.type,
      item.fields,
      importantOnly: true,
      epic: item.isEpic,
    ))
      (
        field: reading is TrackerFieldBad ? null : field,
        text: trackerFieldShown(
          field,
          reading,
          locale: words.localeName,
          today: today,
        ),
      ),
  ];
  return shown.isEmpty ? null : shown;
}

/// What a tracker item's tab says on the bar over the centre first, which
/// is never cut (task 238, requirement 7): a task its number, `#13`, an
/// epic `Epic #13`, a release `Release #13`, live or archived, the number
/// alone before either is read; a new item's tab its name
/// ([trackerTabLabel]). «Номер стоит всегда, даже у единственной вкладки».
String trackerTabNumber(
  AppLocalizations words,
  TrackerBook? book,
  String path,
) {
  if (trackerNewTabOf(path) != null || isChangesTab(path)) {
    return trackerTabLabel(words, book, path);
  }
  final tab = trackerTabOf(path);
  if (tab == null) return path;
  final number = tab.ref.number;
  if (number == null) return tab.ref.written;
  final item = trackerTabAnyItem(book, path);
  if (item?.isEpic ?? false) return words.fileTabEpicNumbered(number);
  if (item?.isRelease ?? false) return words.fileTabReleaseNumbered(number);
  return tab.ref.written;
}

/// What the pointer on a tracker item's tab says: its `#13 Title`, its
/// important fields between them ([trackerTabLabel]) and, at one, its
/// stage, `#13 Title · Build` (task 238, «Вид», 5).
String trackerTabTip(AppLocalizations words, TrackerBook? book, String path) {
  final label = trackerTabLabel(words, book, path);
  if (trackerChangesTabOf(path) case (:final project, :final number)?) {
    final title = book?.titleOf(project, TrackerNumber(number));
    return title == null ? label : '$label · $title';
  }
  return switch (trackerTabStage(book, path)) {
    final stage? => '$label · $stage',
    null => label,
  };
}

/// What the top of a session's Conversation draws of the task, epic or
/// release a tracker tab shows, one the session holds (`HeldTask` of the
/// plates, `HeldTaskPlate`): its [kind]; a task's [type]; its [number], the
/// address it is written by, [ref] ([TrackerRef.written]), and its [title],
/// a release's its name ([trackerReleaseName]); its state in its pill's words in small letters, for
/// speech, «принята» on review once the owner accepted its last stage,
/// «ждёт тебя» for an epic at a gate ([trackerEpicPillText]); its [pill],
/// the panel row's without its stage, drawn for a plate
/// ([TrackerHeldPill.onPlate]), and [lineState], the same where a stage
/// stands in a line ([TrackerHeldPill.flush]); whether it is [calling] the owner — a task
/// on review not accepted or stopped at a limit, an epic at a gate
/// ([trackerEpicWaits]) — and whether its state is [plainWork], at work
/// and no more; the [block] of the panel whose colour it wears
/// ([trackerItemBlock]); an epic's [progress] ([TrackerList.epicCount]),
/// none with no task counted; and its
/// [stages], none with no cycle. The «!» of a task that waits gave way to
/// the pill's colours: «„!“ убрать, цвета состояния сделать такими же как
/// в панели, включая фон» (the owner, 2026-12-04, task 82). A task of a
/// state this build does not know has no state and no pill, as its row has
/// none. Why a stage was skipped is the read task's
/// ([TrackerTask.skipReasons]), not the list's, so the stages read the task
/// itself ([TrackerHeldStages]): «подсказка о причине пропуска нужна - если
/// в сводке указана задача, то она открыта. найди выход» (the owner's task
/// 115, 2026-12-05). The pill has no stage, the stages say it: «плашка -
/// вариант 1» (the same day). Null before its list is read and for a tab
/// of no item.
typedef TrackerHeld = ({
  HeldKind kind,
  TrackerTypeKey? type,
  TrackerWorkflowRef? workflow,
  bool routine,
  RoutineKind routineKind,
  int number,
  String ref,
  List<TrackerFieldWords>? fields,
  String title,
  String state,
  Widget Function(Color tint) pill,
  Widget Function(Color tint) lineState,
  bool calling,
  bool plainWork,
  CompactBlockKind? block,
  ({int done, int total})? progress,
  HeldStages? stages,
});

/// What a plate draws of the item the tab [path] shows, live in the list;
/// none for one gone from it.
TrackerHeld? trackerTabHeld(
  AppLocalizations words,
  TrackerBook? book,
  String path,
) {
  final item = trackerTabItem(book, path);
  final tab = trackerTabOf(path);
  if (item == null || tab == null || book == null) return null;
  return trackerItemHeld(words, book, tab.project, item);
}

/// What a plate draws of [item] of [project]. [row], for one closed and
/// gone from the list, is its row of the archive (task 532): its stages are
/// those it went by, whatever the project's workflow says now, and its task
/// is read from the archive. A routine has no status of a task: its state is
/// its run's, as its row in the panel says it by the same summary of the
/// helper's (task 613), what is overdue by [values].
TrackerHeld trackerItemHeld(
  AppLocalizations words,
  TrackerBook book,
  String project,
  TrackerItem item, {
  TrackerArchiveRow? row,
  WindowValues values = const WindowValues(),
}) {
  final path = trackerTabPath(project, item.ref);
  final String state;
  var accepted = false;
  final status = item.status;
  final task = !item.isEpic && !item.isRelease;
  final list = book.list(project);
  final run = switch (item.routineKey) {
    final key? when item.isRoutine => switch (book.routineLive(project, key)) {
      final live? => routineStateOf(book, live, clock.now(), values),
      null => RoutineRowState.idle,
    },
    _ => null,
  };
  if (!task) {
    state = trackerEpicPillText(words, item);
  } else if (run != null) {
    state = routinePillWords(words, run);
  } else if (status == null) {
    state = '';
  } else {
    accepted = trackerAcceptedLast(
      item,
      list?.workflow,
      heardLive: trackerHeardLive(item, book.sessions),
    );
    state = trackerPillWords(
      words,
      status,
      accepted: accepted,
      waits: item.waits,
    );
  }
  final progress = item.isEpic && list != null
      ? list.epicCount(item.number)
      : null;
  Widget pill(Color tint, {bool flush = false}) => switch (run) {
    null => TrackerHeldPill(
      item: item,
      accepted: accepted,
      onPlate: true,
      flush: flush,
      tint: tint,
    ),
    RoutineRowState.idle => const SizedBox.shrink(),
    final run => Builder(
      builder: (context) =>
          routinePill(Theme.of(context), words, run, flush: flush),
    ),
  };
  return (
    kind: item.isRelease
        ? HeldKind.release
        : item.isEpic
        ? HeldKind.epic
        : HeldKind.task,
    type: task ? item.type : null,
    workflow: list?.workflow,
    routine: task && item.isRoutine,
    routineKind: item.routineKind,
    number: item.number,
    ref: item.ref.written,
    fields: trackerItemFieldWords(words, list?.workflow, item),
    title: item.isRelease ? trackerReleaseName(words, item) : item.title,
    state: state.toLowerCase(),
    pill: pill,
    lineState: (tint) => pill(tint, flush: true),
    calling: run != null
        ? run == RoutineRowState.waitingForYou
        : task
        ? status == TrackerStatus.review && !accepted ||
              item.limits?.over != null
        : trackerEpicWaits(item),
    plainWork: task
        ? item.shownStatus == TrackerStatus.working
        : !trackerEpicWaits(item) &&
              trackerEpicState(item) == TrackerEpicState.working,
    block: trackerItemBlock(book, path),
    progress: progress == null || progress.total == 0 ? null : progress,
    stages: switch (row == null ? list?.workflow?.cycleOf(item) : row.cycle) {
      final cycle? when cycle.isNotEmpty => (
        cycle: cycle,
        item: item,
        read: (build) => TrackerHeldStages(
          book: book,
          project: project,
          cycle: cycle,
          item: item,
          archived: row != null,
          builder: build,
          card: true,
        ),
      ),
      _ => null,
    },
  );
}

/// The stages of a held [item] on its plate at the top of the
/// Conversation, as [builder] draws them with why a stage was skipped:
/// the list does not say why, so the task is read once it has a stage
/// skipped, and again when the stages it skipped change. A refused read
/// leaves the stages without the reasons. With [onPointer], as a row of the
/// panel has them, it reads only once the pointer first comes over them:
/// a row is built anew as the list scrolls, and reading every task with a
/// stage skipped would read the lot (task 245). With [card], as the top
/// of the Conversation has them, the stages open the card of a stage
/// (task 322), and the task is read as a card opens instead: then the
/// reasons come with it.
class TrackerHeldStages extends StatefulWidget {
  const TrackerHeldStages({
    super.key,
    required this.book,
    required this.project,
    required this.cycle,
    required this.item,
    required this.builder,
    this.onPointer = false,
    this.card = false,
    this.archived = false,
  });

  /// Whether the item is gone from the list, and read from the archive
  /// ([TrackerBook.archivedTask]).
  final bool archived;

  /// Whether the read waits for the pointer over the stages.
  final bool onPointer;

  /// Whether the stages open the card of a stage ([TrackerStageHover]).
  final bool card;

  final TrackerBook book;
  final String project;
  final List<TrackerStageMark> cycle;
  final TrackerItem item;

  /// The stages drawn, with why each skipped one was, by its key: the
  /// pills, the cells or the stage now (`HeldTaskPlate`).
  final Widget Function(Map<String, String> reasons) builder;

  @override
  State<TrackerHeldStages> createState() => _TrackerHeldStagesState();
}

class _TrackerHeldStagesState extends State<TrackerHeldStages> {
  Map<String, String> _reasons = const {};
  List<String> _readFor = const [];
  int _reads = 0;

  /// Whether the pointer came over the stages once ([TrackerHeldStages.onPointer]).
  bool _pointed = false;

  @override
  void initState() {
    super.initState();
    _readIfSkipped();
  }

  @override
  void didUpdateWidget(TrackerHeldStages old) {
    super.didUpdateWidget(old);
    if (old.item.number != widget.item.number ||
        old.project != widget.project) {
      _reasons = const {};
      _readFor = const [];
    }
    _readIfSkipped();
  }

  void _readIfSkipped() {
    if (widget.card || widget.onPointer && !_pointed) return;
    final skipped = widget.item.skipped;
    // None skipped forgets what was: the same stage skipped again, for
    // another reason, is read again (codex review of task 115, finding 8).
    if (skipped.isEmpty) _readFor = const [];
    if (skipped.isEmpty || listEquals(skipped, _readFor)) return;
    _readFor = skipped;
    unawaited(_read());
  }

  Future<TrackerTask> _task() => widget.archived
      ? widget.book.archivedTask(widget.project, widget.item.ref)
      : widget.book.task(widget.project, widget.item.ref);

  Future<void> _read() async {
    final read = ++_reads;
    final TrackerTask task;
    try {
      task = await _task();
    } on Object {
      return;
    }
    if (!mounted || read != _reads) return;
    setState(() => _reasons = task.skipReasons);
  }

  /// The stamps of what the card of a stage reads: the item's, a task's
  /// epic's, an epic's tasks'. Another one, the next card reads again.
  String _fresh() {
    final item = widget.item;
    return [
      item.stamp,
      for (final other
          in widget.book.list(widget.project)?.items ?? const <TrackerItem>[])
        if (other.number == item.epic ||
            item.isEpic && other.epic == item.number)
          '${other.number}:${other.stamp}',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final drawn = widget.builder(_reasons);
    if (widget.card) {
      return TrackerStageHover(
        cycle: widget.cycle,
        item: widget.item,
        read: _task,
        fresh: _fresh(),
        onRead: (task) => setState(() => _reasons = task.skipReasons),
        reasons: _reasons,
        child: drawn,
      );
    }
    if (!widget.onPointer) return drawn;
    // Kept once pointed at, so that the cells under it keep their place
    // and their tips.
    return MouseRegion(
      onEnter: _pointed
          ? null
          : (_) {
              _pointed = true;
              _readIfSkipped();
            },
      child: drawn,
    );
  }
}

/// The pill of a held [item], as its row in the panel draws it: a task's
/// by its state, «accepted» once the owner [accepted] its last stage; an
/// epic's or a release's as their headings'; with its [stage] after the
/// words, cut first where the line is short. Solid on a coloured plate
/// with [onPlate] ([TrackerPill.onPlate]), as the top of the Conversation
/// stands it (task 237); [flush] where a stage stands in a line
/// ([TrackerPill.flush], task 261). A waiting task's names the tasks it
/// waits on unless [namesWaits] is false: the heading of its tab names
/// them in a row of their own under it (task 261). None for a state this
/// build does not know.
class TrackerHeldPill extends StatelessWidget {
  const TrackerHeldPill({
    super.key,
    required this.item,
    required this.accepted,
    this.stage,
    this.onPlate = false,
    this.flush = false,
    this.namesWaits = true,
    this.tint,
  });

  final TrackerItem item;
  final bool accepted;
  final String? stage;
  final bool onPlate;
  final bool flush;
  final bool namesWaits;

  /// The colour of the plate it stands on: a grey state's pill leans to it
  /// ([trackerQuietState], task 265); the theme's grey with none.
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    if (item.isEpic || item.isRelease) {
      return TrackerPill.epic(
        theme,
        words,
        item,
        stage: stage,
        onPlate: onPlate,
        flush: flush,
        tint: tint,
      );
    }
    return switch (item.shownStatus) {
      final status? => TrackerPill.status(
        theme,
        words,
        status,
        stage: stage,
        accepted: accepted,
        waits: namesWaits ? item.waits : const [],
        onPlate: onPlate,
        flush: flush,
        tint: tint,
      ),
      null => const SizedBox.shrink(),
    };
  }
}

/// The folder of the task a tracker tab shows, and its file, for the
/// editor and the Finder of the tab's menu; null before the list is read.
({String folder, String file})? trackerTabFiles(TrackerBook book, String path) {
  final item = trackerTabItem(book, path);
  final list = switch (trackerTabOf(path)) {
    final tab? => book.list(tab.project),
    null => null,
  };
  if (item == null || list == null) return null;
  final folder = trackerPathOf(list.project, item.folder);
  return (
    folder: folder,
    file:
        '$folder/${item.isRelease
            ? 'release.md'
            : item.isEpic
            ? 'epic.md'
            : 'task.md'}',
  );
}

/// [event] is a bare or a shifted Enter, not one an input method is still
/// composing a word of [field] with: a comment's in a task's tab and what
/// needs doing in a new task's (`TrackerNewView`).
bool trackerIsEnter(KeyEvent event, TextEditingController field) {
  final key = event.logicalKey;
  if (key != LogicalKeyboardKey.enter &&
      key != LogicalKeyboardKey.numpadEnter) {
    return false;
  }
  // A word an input method is still composing is its Enter's.
  final composing = field.value.composing;
  if (composing.isValid && !composing.isCollapsed) return false;
  final keys = HardwareKeyboard.instance;
  return !keys.isMetaPressed && !keys.isAltPressed && !keys.isControlPressed;
}

/// [text] in place of [field]'s selection, or at its end.
///
/// Through [node], the field's own, the words go in as if typed: the field
/// scrolls to show its cursor, which it does not for a value set from
/// outside. «сейчас при добавлении новой строки в "Что надо сделать" поле
/// не скроллится» (the owner, 2026-12-01, task 50).
void trackerInsert(
  TextEditingController field,
  String text, [
  FocusNode? node,
]) {
  final value = field.value;
  final selection = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: value.text.length);
  final typed = TextEditingValue(
    text: value.text.replaceRange(selection.start, selection.end, text),
    selection: TextSelection.collapsed(offset: selection.start + text.length),
  );
  final editable = node?.context?.findAncestorStateOfType<EditableTextState>();
  if (editable != null) {
    editable.userUpdateTextEditingValue(typed, SelectionChangedCause.keyboard);
  } else {
    field.value = typed;
  }
}

/// A field of a tracker tab's heading on [grid], the same editor for a
/// task's title and request ([TrackerTaskView]) and for those of a new task
/// or epic (`TrackerNewView`): [hint] in [hintStyle] while empty, no box
/// around it, the console's cursor ([trackerGridField]). With [maxLines] 1
/// it is one line, [onSubmitted] taking its Enter; with more it grows to
/// them, from [minLines], and scrolls inside past them; with null it fills
/// the height it is given, its words from the top.
Widget trackerHeadingField({
  Key? key,
  required TextEditingController controller,
  required FocusNode focusNode,
  required TrackerGrid grid,
  required TextStyle style,
  required String hint,
  required TextStyle hintStyle,
  required Color ground,
  bool readOnly = false,
  bool autofocus = false,
  int minLines = 1,
  int? maxLines = 1,
  ValueChanged<String>? onSubmitted,
}) {
  final single = maxLines == 1;
  final fills = maxLines == null;
  return trackerGridField(
    key: key,
    controller: controller,
    focusNode: focusNode,
    grid: grid,
    style: style,
    hint: hint,
    hintStyle: hintStyle,
    ground: ground,
    readOnly: readOnly,
    autofocus: autofocus,
    minLines: single || fills ? null : minLines,
    maxLines: maxLines,
    expands: fills,
    textAlignVertical: fills ? TextAlignVertical.top : null,
    keyboardType: single ? null : TextInputType.multiline,
    textInputAction: single ? TextInputAction.done : null,
    onSubmitted: onSubmitted,
  );
}

/// A field of a plate in a tracker tab's heading (task 261), in the
/// window's face: [style], no frame, [hint] in [hintStyle] while empty, a
/// thin cursor in [cursor]. One line, [onSubmitted] taking its Enter; with
/// [wraps] it wraps its words under themselves, still one line of them: a
/// line break pasted is taken out, as a field of one line takes it. With
/// [maxLength] it holds that many characters at most, with no counter.
Widget trackerPlateField({
  Key? key,
  required TextEditingController controller,
  required FocusNode focusNode,
  required TextStyle style,
  required String hint,
  required TextStyle hintStyle,
  required Color cursor,
  bool readOnly = false,
  bool wraps = false,
  int? maxLength,
  ValueChanged<String>? onSubmitted,
}) => TextField(
  key: key,
  controller: controller,
  focusNode: focusNode,
  readOnly: readOnly,
  maxLines: wraps ? null : 1,
  keyboardType: TextInputType.text,
  textInputAction: TextInputAction.done,
  inputFormatters: [
    FilteringTextInputFormatter.singleLineFormatter,
    if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
  ],
  onSubmitted: onSubmitted,
  style: style,
  cursorColor: cursor,
  cursorWidth: 1.5,
  decoration: InputDecoration.collapsed(hintText: hint, hintStyle: hintStyle),
);

/// A field on the console's grid, standing on [ground]: [style] on
/// [grid]'s rows, [hint] in [hintStyle] while empty, no box around it, and
/// the console's steady block for a cursor ([ConsoleCaret]). [key] is the
/// [TextField]'s. With [maintainHintSize] false only an empty field is as
/// high as its hint: one with words is as high as they, though the hint
/// wraps on more lines.
Widget trackerGridField({
  Key? key,
  required TextEditingController controller,
  required FocusNode focusNode,
  required TrackerGrid grid,
  required TextStyle style,
  required String hint,
  required TextStyle hintStyle,
  required Color ground,
  bool readOnly = false,
  bool autofocus = false,
  bool enabled = true,
  int? minLines,
  int? maxLines = 1,
  bool expands = false,
  TextAlignVertical? textAlignVertical,
  TextInputType? keyboardType,
  TextInputAction? textInputAction,
  ValueChanged<String>? onChanged,
  ValueChanged<String>? onSubmitted,
  bool maintainHintSize = true,
}) => ConsoleCaret(
  focusNode: focusNode,
  ground: ground,
  hint: hint,
  hintStyle: hintStyle,
  field: TextField(
    key: key,
    controller: controller,
    focusNode: focusNode,
    readOnly: readOnly,
    autofocus: autofocus,
    enabled: enabled,
    showCursor: false,
    // Not drawn: the room the field keeps past its last letter, a cell for
    // the block to stand in, whether the field is as wide as its words or
    // scrolls them.
    cursorWidth: grid.cell.width,
    minLines: minLines,
    maxLines: maxLines,
    expands: expands,
    textAlignVertical: textAlignVertical,
    keyboardType: keyboardType,
    textInputAction: textInputAction,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    style: style,
    strutStyle: grid.strut,
    decoration: InputDecoration.collapsed(
      hintText: hint,
      hintStyle: hintStyle,
      maintainHintSize: maintainHintSize,
    ),
  ),
);

/// The largest picture a comment takes, as the helper counts it.
const trackerLargestImage = ClipboardImageTooLarge.limit;

/// Where a tab says how its feed lays out and draws: the moments it opens
/// and first shows, each change of its height, each jump to its bottom,
/// and the frames that took long while it was shown. Set by a debug build
/// only; nothing of the task's words or pictures goes into it.
Logger? trackerFeedLog;

/// The largest file a comment takes, as the helper counts it
/// (`TrackerDesk.largestImage`): «файлы в комментарии» (the owner,
/// 2026-11-30, task 44).
const trackerLargestFile = 20 * 1024 * 1024;

/// The files a comment takes at most, as the helper counts them, as many as
/// its pictures.
const trackerMostFiles = trackerMostPictures;

/// Where a pasted picture waits for its comment: beside the helper's own
/// folders, not in the task's, which only the helper writes.
String trackerPasteFolder({Map<String, String>? environment}) =>
    Places.of(environment: environment).trackerPaste;

/// The tabs of the window's files follow their tracker folders as the helper
/// renames them: on each new list, a file under an old folder of its
/// [TrackerList.aliases] goes to the new one, rather than showing a file
/// gone. The files of an item no longer in the list close, its folder gone;
/// the files of one whose folder changed follow it by its number
/// ([followTrackerItems]). An item's own tab closes only once its number is
/// in neither the list nor the archive read whole at the list's version
/// ([closeGoneTrackerTabs]): one gone into the archive keeps its tab. A
/// tracker tab closed leaves its unsent comment on the disk
/// ([TrackerBook.keepDraftsOf]).
///
/// The files of the folders' pictures that drafts have remarks on follow too
/// (task 647): of the comments in [book], and, told by [onFilesMoved], of the
/// prompts.
final class TrackerTabsFollower {
  TrackerTabsFollower({
    required this.book,
    required this.window,
    this.onFilesMoved,
  }) {
    book.addListener(_follow);
    window.addListener(_keepDrafts);
    _follow();
  }

  final TrackerBook book;
  final WindowController window;

  /// Told where the files of a tracker are now: of a path its new one, null
  /// for one that did not move.
  final void Function(String? Function(String path) to)? onFilesMoved;

  /// The list followed of each project.
  final _followed = <String, TrackerList>{};

  void _follow() {
    for (final list in book.lists) {
      final archive = book.archive(list.project);
      final before = _followed[list.project];
      if (before?.revision != list.revision) {
        _followed[list.project] = list;
        if (before != null) {
          followTrackerItems(window, before, list, archive: archive);
        }
        followTrackerRenames(window, list);
        final moved = trackerFilesMoved(before, list);
        if (moved != null) {
          book.moveMarked(moved);
          onFilesMoved?.call(moved);
        }
      }
      // The archive is read by pages after its list: the tab of a number
      // that left the list waits for the last of them.
      closeGoneTrackerTabs(window, list, archive);
    }
  }

  void _keepDrafts() => book.keepDraftsOf(
    (tab) =>
        window.layout.fileTabs.values.any((tabs) => tabs.files.contains(tab)),
  );

  void dispose() {
    book.removeListener(_follow);
    window.removeListener(_keepDrafts);
  }
}

/// Whether routine [key] is gone for good from [list] (task 426): neither
/// live nor in its archive, which the list carries whole.
bool trackerRoutineGone(TrackerList list, String key) =>
    (list.exists || list.hasRoutines) &&
    list.routine(key) == null &&
    list.closedRoutine(key) == null;

/// Whether item [number], which [list] has not, is gone for good: the
/// tracker kept no archive before [list] ([hadArchive] false) nor keeps one
/// now ([TrackerList.archiveVersion] null), or [archive], read whole at the
/// list's version, has no row of it either. While that version is not read
/// whole — read by pages still, or its reading failed — the number may be
/// in it: not gone. Nor is it when the archive the tracker had is no longer
/// read (a helper come back with git gone): the number may have gone into
/// it, and its tab keeps an unsent comment.
bool trackerItemGone(
  TrackerList list,
  TrackerArchiveRows? archive,
  int number, {
  required bool hadArchive,
}) {
  final version = list.archiveVersion;
  if (version == null) return !hadArchive;
  return archive != null &&
      archive.complete &&
      archive.version == version &&
      archive.row(number) == null;
}

/// The tabs of [window] for the items of [before] that [after] has not:
/// their folders' files, closed, and the item's own tab with them once it
/// is gone for good ([trackerItemGone] over [archive]); and the file tabs of
/// an item whose folder [after] says is another, at its new path. An epic
/// removed alone leaves no link where its tasks were: they are followed by
/// number. Nothing for a tracker the helper says is not there: its tabs say
/// so.
void followTrackerItems(
  WindowController window,
  TrackerList before,
  TrackerList after, {
  TrackerArchiveRows? archive,
}) {
  if (!before.exists || !after.exists) return;
  final then = _foldersOf(before);
  // A task's folder before its epic's, which holds it.
  final deepest = then.entries.toList()
    ..sort((a, b) => b.value.length.compareTo(a.value.length));
  final now = _foldersOf(after);
  final present = {for (final item in after.items) item.number};
  final root = '${trackerFolderOf(after.project)}/';
  for (final MapEntry(:key, value: tabs) in window.layout.fileTabs.entries) {
    for (final path in tabs.files) {
      for (final MapEntry(key: number, value: folder) in deepest) {
        final from = '$root$folder';
        final own =
            path == trackerTabPath(after.project, TrackerNumber(number));
        if (!own && path != from && !path.startsWith('$from/')) continue;
        final moved = now[number];
        if (!present.contains(number)) {
          if (!own ||
              trackerItemGone(
                after,
                archive,
                number,
                hadArchive: before.archiveVersion != null,
              )) {
            window.closeFileTab(key, path);
          }
        } else if (!own && moved != null && moved != folder) {
          window.followFileTab(
            key,
            path,
            '$root$moved${path.substring(from.length)}',
          );
        }
        break;
      }
    }
  }
}

/// The folder of each item of [list] by its number, but for the numbers two
/// items go by.
Map<int, String> _foldersOf(TrackerList list) {
  final numbers = <int, String>{};
  final twice = <int>{};
  for (final item in list.items) {
    if (numbers.containsKey(item.number)) twice.add(item.number);
    numbers[item.number] = item.folder;
  }
  return numbers..removeWhere((number, _) => twice.contains(number));
}

/// Where the files of the items whose folders moved from [before] to [after],
/// or that [after]'s aliases name, are now: of a path its new one, null for
/// one that did not move. Null when no folder moved.
String? Function(String path)? trackerFilesMoved(
  TrackerList? before,
  TrackerList after,
) {
  final root = '${trackerFolderOf(after.project)}/';
  final moves = <String, String>{};
  if (before != null && before.exists && after.exists) {
    final now = _foldersOf(after);
    for (final MapEntry(key: number, value: folder) in _foldersOf(
      before,
    ).entries) {
      final to = now[number];
      if (to != null && to != folder) moves[folder] = to;
    }
  }
  for (final MapEntry(key: old, value: now) in after.aliases.entries) {
    moves.putIfAbsent(old, () => now);
  }
  if (moves.isEmpty) return null;
  // A task's folder before its epic's, which holds it.
  final deepest = moves.entries.toList()
    ..sort((a, b) => b.key.length.compareTo(a.key.length));
  return (path) {
    for (final MapEntry(key: old, value: now) in deepest) {
      if (path.startsWith('$root$old/')) {
        return '$root$now${path.substring(root.length + old.length)}';
      }
    }
    return null;
  };
}

/// Closes every tab of [window] of an item of [list]'s project that is in
/// neither [list] nor [archive], read whole at the list's version: a number
/// let out of the archive, or one that left the list while its index was
/// still read. A tracker with no archive closes none here: its numbers
/// leave only by [followTrackerItems].
void closeGoneTrackerTabs(
  WindowController window,
  TrackerList list,
  TrackerArchiveRows? archive,
) {
  if (!list.exists && !list.hasRoutines) return;
  final present = {for (final item in list.items) item.number};
  final gone = <(String, String)>[];
  for (final MapEntry(:key, value: tabs) in window.layout.fileTabs.entries) {
    for (final path in tabs.files) {
      final tab = trackerTabOf(path);
      if (tab == null ||
          tab.project != list.project ||
          path != trackerTabPath(list.project, tab.ref)) {
        continue;
      }
      switch (tab.ref) {
        case TrackerRoutineKey(:final value):
          if (trackerRoutineGone(list, value)) gone.add((key, path));
        case TrackerNumber(value: final number):
          if (!list.exists ||
              list.archiveVersion == null ||
              present.contains(number)) {
            continue;
          }
          // The list names a version: whether there was one before is moot.
          if (trackerItemGone(list, archive, number, hadArchive: true)) {
            gone.add((key, path));
          }
      }
    }
  }
  for (final (key, path) in gone) {
    window.closeFileTab(key, path);
  }
}

/// Every file tab of [window] under an old folder of [list]'s aliases at
/// its new path.
void followTrackerRenames(WindowController window, TrackerList list) {
  if (list.aliases.isEmpty) return;
  final root = '${trackerFolderOf(list.project)}/';
  for (final MapEntry(:key, value: tabs) in window.layout.fileTabs.entries) {
    for (final path in tabs.files) {
      if (!path.startsWith(root)) continue;
      for (final MapEntry(key: old, value: now) in list.aliases.entries) {
        final from = '$root$old';
        if (path != from && !path.startsWith('$from/')) continue;
        window.followFileTab(
          key,
          path,
          '$root$now${path.substring(from.length)}',
        );
        break;
      }
    }
  }
}

/// A tracker task in a tab of the window's centre: its number, title and
/// status, its request, the other files of its folder, its feed with its
/// pictures, and a field for the owner's comment at the bottom.
///
/// The title is changed in place, when Enter is pressed or the field lets
/// the keys go. The request is the feed's first entry: «Edit» takes it into
/// the comment field, and Enter sends it. A task whose header cannot be
/// read, or whose number two folders carry, keeps them as they are, and the
/// second also takes no comment.
///
/// In the comment field Enter sends and Shift-Enter breaks the line.
/// Command-V asks the host for a picture on the clipboard first: one waits
/// under the field until it goes with the comment or its × takes it away;
/// with none the files on the clipboard are taken as a drop takes them,
/// and with none of them the field pastes as any does. A picture larger
/// than the tracker takes is refused under the field.
///
/// The tab reads its task again when the task changes, as the stamp the
/// helper's list gives it says ([TrackerItem.stamp]): a change of the
/// owner's, a session's entry, an edit made in an editor. A change of
/// another task's leaves it be.
///
/// Another tab shown lets the view go without the fields losing the keys:
/// a title changed goes then, and a request changed in the comment field,
/// and a refusal is said by the book ([TrackerBook.noteRefusal]). The
/// comment and its picture, a reply and an edit, wait in the book
/// ([TrackerBook.draft]) and, the tab closed or the app quit, on the disk,
/// till the tab is shown again: nothing goes by itself (the owner's task
/// 209).
///
/// Files dragged from the Finder onto the tab are taken as Command-V takes
/// them: a picture waits under the field, copied beside the pasted ones,
/// another file waits under the field by its name, for the helper to copy
/// it into the folder with the comment, and a folder goes into the words
/// as its path.
///
/// A number the list has not and the archive's index has is shown from
/// the archive ([TrackerBook.archivedTask]), read only, under a banner that
/// says how and when it was closed and brings it back («Reopen») or
/// deletes it from the archive, asked first. A comment left unsent stands
/// under the banner with «Copy» and «Discard». A number in neither, once
/// both are read, is said to be so; while either is read the tab shows
/// what it showed. See «Задача из архива» of
/// `docs/records/2026-11-30-tracker-archive-design.md`.
class TrackerTaskView extends StatefulWidget {
  const TrackerTaskView({
    super.key,
    required this.project,
    required this.ref,
    required this.book,
    required this.links,
    this.onOpenFile,
    this.onOpenTask,
    this.pasteFolder,
    this.epicTalk = false,
    this.onEpicTalk,
    this.tasksPage = const ProjectPageLayout(),
    this.onTasksPage,
    this.steps = const {},
  });

  final String project;

  /// What the tab shows: a task, an epic or a release by its number, a
  /// routine by its key (task 426).
  final TrackerRef ref;

  /// The number of what it shows; 0 for a routine, which has none: the
  /// presses that name a number are not on a routine's tab.
  int get number => ref.number ?? 0;

  /// Whether the owner left the page of an epic on its conversation, not on
  /// its tasks, as the window keeps it for each epic
  /// (`WindowLayout.trackerEpicTalkOf`, task 539); a press on either tab goes
  /// to [onEpicTalk].
  final bool epicTalk;
  final ValueChanged<bool>? onEpicTalk;

  /// How the tasks of an epic stand on its page, the view and the groups
  /// folded: as the page of its project keeps it for its tab «In progress»,
  /// a change of it, [onTasksPage], too.
  final ProjectPageLayout tasksPage;
  final void Function(ProjectPageLayout Function(ProjectPageLayout page))?
  onTasksPage;

  /// What the session of each task of an epic does now, by the task's number
  /// (`trackerSteps`).
  final Map<int, String> steps;

  final TrackerBook book;

  /// A file of the folder or a picture of the feed pressed, by its whole
  /// path: opened beside the console.
  final ValueChanged<String>? onOpenFile;

  /// How the feed's links open: a file's, a folder's, a page's.
  final ConsoleLinks links;

  /// A link to another task pressed in the feed, `#12`: its tab opened.
  final ValueChanged<int>? onOpenTask;

  /// Where a pasted picture waits; [trackerPasteFolder] when null.
  final String? pasteFolder;

  @override
  State<TrackerTaskView> createState() => _TrackerTaskViewState();
}

class _TrackerTaskViewState extends State<TrackerTaskView> {
  /// [TrackerTaskView.links] as links of this tab: what they open is opened
  /// from it.
  late ConsoleLinks _links = widget.links.askedFrom(_tab);

  TrackerTask? _task;

  /// The kind the owner pressed last, shown, its stages too, before the
  /// helper answers (design of task 104, «отклик на нажатие»): a second
  /// press turns it on from there, not from the kind read. Let go once a
  /// read has it or a change of it is refused.
  TrackerTypeKey? _pressedType;

  /// Where the book last said the tab's number is: see [_whereNow].
  var _where = _Where.live;

  /// The app's words, kept for a change sent as the tab goes: a session
  /// hears of the owner's change in them ([TrackerBook.change]).
  AppLocalizations? _words;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _words = AppLocalizations.of(context);
    // A tab under another one (a file opened over the task) comes into
    // sight: the owner looks at it now.
    _lookAt();
  }

  /// What the task was last asked for from, as the list said it
  /// ([_sourceNow]).
  Object? _source;

  /// The owner looks at a task whose wait ended with nobody to hear it:
  /// the panel stops calling them to it (task 135). Only while the tab is
  /// in sight: a page kept under a file opened over it reads its task
  /// again, and nobody looks (the codex review of task 135, finding 3).
  /// Quietly: a refusal leaves the call, and the tab is not about it.
  void _lookAt() {
    final task = _task;
    if (task == null || task.item.woke == null || task.archived) return;
    if (!_writable || !Visibility.of(context)) return;
    if (_lookedAt == task.item.woke) return;
    _lookedAt = task.item.woke;
    unawaited(
      widget.book
          .change(widget.project, TrackerLookedAt(number: task.item.number))
          .catchError((Object _) {}),
    );
  }

  /// The `woke` the tab last told the helper the owner looked at: once.
  String? _lookedAt;

  /// The archive's rows the feed was last drawn with: its numbers are
  /// among those the feed links ([trackerKnownNumbers]).
  TrackerArchiveRows? _archive;

  /// The directory the feed was last drawn with: the names of other
  /// projects its numbers link by (task 527).
  TrackerDirectory? _directory;

  /// Counts the reads, so that only the last one asked is taken.
  var _reads = 0;

  /// Why the last read or change was refused, until one goes through.
  String? _refused;

  /// Whether the last close stayed for an offer the owner chose to fix
  /// here (task 167): said where a refusal is, until a change goes through.
  /// A read keeps it, for the decision itself makes the tab read again.
  var _fixStays = false;

  /// The scroll of the unsent comment's words, pictures and files, of a
  /// periodic task's tasks, of a release's and of the fields a tab only
  /// shows (task 492): each stands a quarter of the tab high at
  /// most ([_quarterOf]). Unbounded, 100 lines unsent or an epic of 80
  /// tasks pushed «Discard» and the feed past the tab's bottom (codex's
  /// review of the archive, 2026-12-01, finding 16).
  final _unsentScroll = ScrollController();
  final _routineTasksScroll = ScrollController();
  final _releaseTasksScroll = ScrollController();
  final _fieldsScroll = ScrollController();

  /// Whole lines of [grid], a quarter of [tab] and two at least; no bound
  /// in a tab of no height.
  static double _quarterOf(TrackerGrid grid, double tab) => tab.isFinite
      ? grid.down(math.max(2, (tab / 4 / grid.cell.height).floor()))
      : double.infinity;

  /// [child], [most] high at most, scrolling in it.
  static Widget _scrolling(
    ScrollController controller,
    double most,
    Widget child,
  ) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: most),
    child: Scrollbar(
      controller: controller,
      child: SingleChildScrollView(controller: controller, child: child),
    ),
  );

  /// The pixels to decode a thumbnail [size] over the field at: see
  /// [TrackerPictureSizes.decodeAt].
  PixelSize? _thumbAt(String path, Size size) =>
      _sizes.decodeAt(path, size, MediaQuery.devicePixelRatioOf(context));

  /// The owner's entry the field edits, while it does: its words are in
  /// the field, its pictures over it ([_kept]), and the draft waits in the
  /// book (the owner's word of 2026-11-20 in TODO.md: «редактировать
  /// комментарий»). [_barText] is the line over the field.
  TrackerEntryName? _editing;

  /// The words [_editing]'s took into the field: what the field holds is
  /// a change only once it differs from them, not from the words the feed
  /// shows now, which another hand may have changed meanwhile (codex review
  /// of task 115, finding 1).
  String _editBase = '';
  List<String> _kept = const [];

  /// The entry the next comment answers (the owner's word of 2026-11-20 in
  /// TODO.md: «ответить на комментарий. в том числе на свой»).
  TrackerEntryName? _replying;
  String _barTitle = '';
  String _barText = '';

  final _title = TextEditingController();
  final _folder = TextEditingController();

  /// The whole heading, which the task's card stands clear of: under its
  /// number and title it would stand over the folder, the stages and the
  /// request, the pointer going down to them resting on the card (the
  /// review of task 115, finding 1).

  /// The field of the task's tags, open from a press on «add tags» or
  /// «edit» after them till Enter sends what it holds; Esc and leaving it
  /// let it go, as they do the folder's name.
  final _tags = TextEditingController();
  late final _tagsFocus = FocusNode(
    debugLabel: 'tracker-task-tags',
    onKeyEvent: _tagsKey,
  )..addListener(_tagsFocusChanged);
  var _tagging = false;

  /// What the tags' field held as it opened: Enter on it untouched sends
  /// nothing, though a new revision brought other tags meanwhile; compared
  /// with those, it would put back the ones it opened with (codex's review
  /// of task 30, 2026-11-30).
  var _tagsOpened = '';

  /// The value of each field of the task's type the tab sent last, by its
  /// key, while edits of it are on their way ([_fieldsGoing] of them), in
  /// the helper's form: shown in its place and expected by the next edit of
  /// it (task 425).
  final _fieldsSent = <String, Object?>{};
  final _fieldsGoing = <String, int>{};

  /// The tag the panel was narrowed to when the tab was last drawn: the tab
  /// marks it among the task's tags.
  Set<String> _tagsShown = const {};
  final _comment = TextEditingController();
  late final _titleFocus = FocusNode(debugLabel: 'tracker-task-title')
    ..addListener(_titleFocusChanged);
  late final _folderFocus = FocusNode(
    debugLabel: 'tracker-task-folder',
    onKeyEvent: _folderKey,
  )..addListener(_folderFocusChanged);

  /// The folder's name is a field on the bar from a press on it till it
  /// lets the keys go ([_openFolder]); else words cut with an ellipsis,
  /// which a field does not draw (the review of task 261, finding 4).
  var _folderEditing = false;
  late final _commentFocus = FocusNode(
    debugLabel: 'tracker-comment',
    onKeyEvent: _commentKey,
  );

  /// The title as the file holds it, as last read or written, and the one
  /// on its way to it: Enter and the keys let go after it do not send the
  /// same words twice, and words refused go again.
  String? _titleHeld;
  String? _titleSending;

  /// The folder's name after its number, as last read, and the one on its
  /// way to the helper: the field stands back on them when let go without
  /// Enter.
  String _folderHeld = '';
  String? _folderSending;

  /// The name the title last changed here gives the folder, offered under
  /// the title until renamed, kept or the title changed again: «при
  /// изменении названия задачи предлагай переименовать папку» (the owner,
  /// 2026-11-28). A title changed elsewhere offers nothing.
  String? _offer;

  /// The pictures pasted into the comment, in the order pasted, waiting
  /// for it; kept in the book with the words as the tab's draft.
  List<String> _pictures = const [];

  /// The files pasted or dropped into the comment, by their own paths,
  /// waiting for it; kept in the book with the words. The window never
  /// deletes them: they are the owner's own.
  List<String> _attachedFiles = const [];

  /// Those of [_pictures] remarks on a place were made on, and those whose
  /// remarks were wiped ([TrackerDraft.marked]); none while an entry is
  /// edited: they wait with the comment.
  List<MarkedPicture> _marked = const [];

  /// Draws the frames anew where the comment has other lines than they show.
  void _drawMarks() {
    if (_marked.isEmpty || _sending) return;
    final words = MarkedWords(text: _comment.text, marked: _marked);
    if (words.isStale) unawaited(widget.book.marks?.refresh(_tab));
  }

  /// The tab's draft changed in the book, and not by this field: a remark
  /// put in, or a frame drawn. The field takes it rather than wipe it with
  /// its next letter. An entry being edited stays: the comment waits in the
  /// book.
  void _draftHeard(Object? by) {
    if (identical(by, this) || !mounted || _editing != null) return;
    final draft = widget.book.draft(_tab);
    // The pictures alone, as a frame is drawn: what an input method composes
    // in the same words goes on.
    if (draft != null && draft.edit == null && draft.text == _comment.text) {
      setState(() {
        _pictures = draft.pictures;
        _marked = draft.marked;
      });
    } else {
      setState(_takeDraft);
    }
    _drawMarks();
  }

  List<String> get _attached => _attachedFiles;

  set _attached(List<String> paths) {
    _attachedFiles = List.unmodifiable(paths);
    _keepDraft();
  }

  /// The names of the files last refused as larger than [trackerLargestFile],
  /// said under the field until the words change or a file goes.
  List<String> _filesTooLarge = const [];
  var _filesTooLargeAt = '';

  /// Files past [trackerMostFiles] were not taken: said under the field
  /// until a file goes or the field is sent or let go.
  var _tooManyFiles = false;

  /// The pictures' sizes, read from their files once, for the feed and the
  /// thumbnails over the field.
  final _sizes = TrackerPictureSizes();

  /// The feed, taken to its bottom when the owner's comment comes.
  final _feed = GlobalKey<TrackerFeedState>();

  List<String> get _pasted => _pictures;

  set _pasted(List<String> paths) {
    _pictures = List.unmodifiable(paths);
    _keepDraft();
  }

  /// The path of this tab, which its draft is kept under.
  String get _tab => trackerTabPath(widget.project, widget.ref);

  /// Keeps what the field holds in the book as the tab's draft, whole: the
  /// comment, the entry it answers, or the entry edited beside the comment
  /// waiting, and the cursor (the owner's task 209).
  void _keepDraft() {
    final book = widget.book;
    final selection = _comment.selection;
    final (from, to) = selection.isValid
        ? (selection.baseOffset, selection.extentOffset)
        : (null, null);
    if (_editing case final editing?) {
      book.putDraft(
        _tab,
        (book.draft(_tab) ?? const TrackerDraft()).withMode(
          edit: TrackerDraftEdit(
            entry: editing,
            base: _editBase,
            kept: _kept,
            title: _barTitle,
            line: _barText,
            text: _comment.text,
            pictures: _pictures,
            files: _attachedFiles,
            selectionBase: from,
            selectionExtent: to,
          ),
        ),
        by: this,
      );
      return;
    }
    book.putDraft(
      _tab,
      by: this,
      TrackerDraft(
        text: _comment.text,
        pictures: _pictures,
        files: _attachedFiles,
        base: from,
        extent: to,
        replying: switch (_replying) {
          final entry? => TrackerDraftReply(entry: entry, line: _barText),
          null => null,
        },
        marked: _marked,
      ),
    );
  }

  /// Puts entry [name]'s words and pictures into the field to be edited;
  /// the draft waits in the book.
  void _startEdit(
    TrackerEntryName name,
    String caption,
    List<String> pictures,
    String title,
  ) {
    if (_readOnly) return;
    _keepDraft();
    setState(() {
      _replying = null;
      _editing = name;
      _kept = pictures;
      _pictures = const [];
      _marked = const [];
      _attachedFiles = const [];
      _filesTooLarge = const [];
      _tooManyFiles = false;
      _tooLarge = false;
      _tooMany = false;
      _unwritten = false;
      _barTitle = title;
      _barText = _firstLine(caption);
    });
    _fill(_editBase = caption);
    _keepDraft();
    _commentFocus.requestFocus();
  }

  /// The field answers entry [name], whose words are [text]: the line over
  /// the field says so by its writer's sign and its first line.
  void _startReply(TrackerEntryName name, String text) {
    if (_readOnly) return;
    if (_editing != null) _stopEdit();
    setState(() {
      _replying = name;
      _barText = _firstLine(text);
    });
    _keepDraft();
    _commentFocus.requestFocus();
  }

  /// [quote], a piece of the feed chosen there, after what the field holds:
  /// the comment, the reply or the entry edited, as the field stands (the
  /// owner's task 646).
  void _quote(String quote) {
    if (_readOnly) return;
    _fill(quotedInto(_comment.text, quote));
    _commentFocus.requestFocus();
  }

  /// [text] whole into the field, the cursor at its end: Command-Z goes back
  /// to what the field held with a cursor in it alone ([UndoApart]).
  void _fill(String text) => _comment.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  /// The field back to the comment: an edit or a reply let go, its draft
  /// with it.
  void _stopEdit() {
    final editing = _editing != null;
    final pasted = _pictures;
    setState(() {
      _editing = null;
      _replying = null;
      _kept = const [];
    });
    if (!editing) return _keepDraft();
    pasted.forEach(deletePicture);
    widget.book.putDraft(_tab, widget.book.draft(_tab)?.withMode(), by: this);
    setState(_takeDraft);
    _drawMarks();
  }

  /// An edit the helper took as [sent], the field written on meanwhile:
  /// what it holds stays, edited still, as a comment's words do, and is a
  /// change from what went (task 362).
  void _editOn(String sent) {
    _editBase = sent;
    _keepDraft();
  }

  /// An edit that went as [sent] after the tab was let go: the draft of
  /// [tab] edits [entry] no more, unless it was written on before the tab
  /// went and is not [asSent]; that waits, as [_editOn] leaves it. Whether
  /// the edit is let go.
  bool _editLeft(
    String tab,
    TrackerEntryName entry, {
    required String sent,
    required bool Function(TrackerDraftEdit edit) asSent,
  }) {
    final book = widget.book;
    final draft = book.draft(tab);
    final edit = draft?.edit;
    if (draft == null ||
        edit == null ||
        edit.entry.entry != entry.entry ||
        edit.entry.at != entry.at) {
      return true;
    }
    final done = asSent(edit);
    book.putDraft(
      tab,
      draft.withMode(
        edit: done ? null : edit.since(sent),
        replying: draft.replying,
      ),
    );
    return done;
  }

  static String _firstLine(String text) => text.trim().split('\n').first.trim();

  /// The draft the book kept for this tab, back in the field: the comment,
  /// the entry it answers, or the entry edited, with the cursor where it
  /// stood.
  void _takeDraft() {
    final draft = widget.book.draft(_tab);
    List<String> pictures(List<String> paths) => List.unmodifiable([
      for (final picture in paths)
        if (File(picture).existsSync()) picture,
    ]);
    List<String> files(List<String> paths) => List.unmodifiable([
      for (final file in paths)
        if (FileSystemEntity.isFileSync(file)) file,
    ]);
    void field(String text, int? base, int? extent) =>
        _comment.value = TextEditingValue(
          text: text,
          selection: base == null || extent == null
              ? TextSelection.collapsed(offset: text.length)
              : TextSelection(baseOffset: base, extentOffset: extent),
        );
    if (draft?.edit case final edit?) {
      _editing = edit.entry;
      _replying = null;
      _editBase = edit.base;
      _kept = edit.kept;
      _barTitle = edit.title;
      _barText = edit.line;
      _pictures = pictures(edit.pictures);
      _marked = const [];
      _attachedFiles = files(edit.files);
      field(edit.text, edit.selectionBase, edit.selectionExtent);
      return;
    }
    _editing = null;
    _kept = const [];
    _replying = draft?.replying?.entry;
    if (draft?.replying case final reply?) _barText = reply.line;
    _pictures = pictures(draft?.pictures ?? const []);
    _marked = draft?.marked ?? const [];
    _attachedFiles = files(draft?.files ?? const []);
    field(draft?.text ?? '', draft?.base, draft?.extent);
  }

  /// The last picture pasted was too large for the tracker: said under the
  /// field until the comment's words change from [_tooLargeAt], or its
  /// picture goes.
  var _tooLargeShown = false;
  bool get _tooLarge => _tooLargeShown;

  /// The offer gone, so are the copies the host kept for it.
  set _tooLarge(bool shown) {
    _tooLargeShown = shown;
    if (shown) return;
    letGoRefusals(_tooLargeSources, _pasteFolder);
    _tooLargeSources = const [];
  }

  var _tooLargeAt = '';

  /// Pictures past [trackerMostPictures] were not taken: said under the
  /// field until a picture goes or the field is sent or let go.
  var _tooMany = false;

  /// A picture pasted or dropped could not be written: said under the
  /// field until a picture goes or the field is sent or let go.
  var _unwritten = false;

  /// How many more pictures the comment takes.
  int get _room =>
      math.max(0, trackerMostPictures - _kept.length - _pasted.length);

  /// What the pictures refused as too large were: a file's path, or null
  /// for the clipboard's. «Make it smaller» makes them smaller ([_shrink]);
  /// [_shrinking] while it does, [_shrinkFailed] when one could not be.
  List<String?> _tooLargeSources = const [];
  var _shrinking = false;
  var _shrinkFailed = false;
  var _sending = false;

  @override
  void initState() {
    super.initState();
    widget.book.addListener(_bookChanged);
    _tagsShown = _shownTags();
    _archive = widget.book.archive(widget.project);
    _directory = widget.book.directory;
    _where = _whereNow();
    _source = _sourceNow(_where);
    _takeDraft();
    _comment.addListener(_commentChanged);
    widget.book.listenDraft(_tab, _draftHeard);
    _drawMarks();
    widget.book.showFocus(_tab, _focused);
    // The tab moved with the comment in hand (task 234): back in it, the
    // cursor where the draft has it.
    if (widget.book.takeRefocus(_tab) == _commentKeys) {
      _epicTab = TrackerEpicTab.talk;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _commentFocus.requestFocus();
      });
    }
    if (_where.reads) unawaited(_read());
    if (trackerFeedLog != null) {
      _opened.start();
      SchedulerBinding.instance.addTimingsCallback(_timed);
    }
  }

  /// Since the tab was made, for [trackerFeedLog].
  final _opened = Stopwatch();

  /// The comment field's name for [TrackerBook.showFocus].
  static const _commentKeys = 'comment';

  /// The field that holds the keys, for the tab moved ([TrackerBook.refocus]).
  String? _focused() => _commentFocus.hasFocus ? _commentKeys : null;

  /// The frames that took long while the tab was shown, to [trackerFeedLog]:
  /// on the UI thread (build, layout, paint) and on the raster thread.
  void _timed(List<FrameTiming> timings) {
    for (final timing in timings) {
      final total = timing.totalSpan.inMicroseconds / 1000;
      if (total < 20) continue;
      trackerFeedLog?.i(
        'slow frame',
        data: {
          'ui_ms': timing.buildDuration.inMicroseconds / 1000,
          'raster_ms': timing.rasterDuration.inMicroseconds / 1000,
          'total_ms': total,
          'since_open_ms': _opened.elapsedMilliseconds,
        },
      );
    }
  }

  void _commentChanged() {
    _keepDraft();
    _drawMarks();
    if (_tooLarge && _comment.text != _tooLargeAt) {
      setState(() => _tooLarge = false);
    }
    if (_filesTooLarge.isNotEmpty && _comment.text != _filesTooLargeAt) {
      setState(() => _filesTooLarge = const []);
    }
  }

  @override
  void didUpdateWidget(TrackerTaskView old) {
    super.didUpdateWidget(old);
    final was = trackerTabPath(old.project, old.ref);
    if (!identical(old.book, widget.book)) {
      old.book.removeListener(_bookChanged);
      widget.book.addListener(_bookChanged);
    }
    if (!identical(old.book, widget.book) || was != _tab) {
      old.book.unlistenDraft(was, _draftHeard);
      widget.book.listenDraft(_tab, _draftHeard);
    }
    _tagsShown = _shownTags();
    if (was != _tab || !identical(old.links, widget.links)) {
      _links = widget.links.askedFrom(_tab);
    }
    if (old.project != widget.project || old.ref != widget.ref) {
      // What the task shown till now left unsent, an edit of its request
      // too, waits for it on the disk: nothing goes by itself (the owner's
      // task 209), where the request edited went (codex review of task
      // 115, finding 3).
      old.book.saveDraft(was);
      _task = null;
      _epicTab = null;
      _pressedType = null;
      _where = _whereNow();
      // The other task's draft stays under its tab.
      _takeDraft();
      _drawMarks();
      _tooLarge = false;
      _tooMany = false;
      _unwritten = false;
      _filesTooLarge = const [];
      _tooManyFiles = false;
      // An offer or a folder name of the other task is not this one's.
      _offer = null;
      _folderHeld = '';
      _folderSending = null;
      _source = _sourceNow(_where);
      if (_where.reads) unawaited(_read());
    }
  }

  @override
  void dispose() {
    widget.book
      ..removeListener(_bookChanged)
      ..unlistenDraft(_tab, _draftHeard);
    // The tab closed before it showed the offers asked of it: no later
    // opening of it goes there (codex review of task 167, round 3, P2-2).
    widget.book.offersShown(_tab);
    // Another tab shown does not take the keys from the fields: the title
    // goes now, before they are gone. What the comment's field holds is
    // the book's draft, and waits on the disk; an edit of the request
    // does not go by itself (the owner's task 209).
    unawaited(_sendTitle());
    widget.book.saveDraft(_tab);
    // No offer stays to make them smaller.
    letGoRefusals(_tooLargeSources, _pasteFolder);
    _title.dispose();
    _folder.dispose();
    _tags.dispose();
    _tagsFocus.dispose();
    _comment.dispose();
    _titleFocus.dispose();
    _folderFocus.dispose();
    widget.book.forgetFocus(_tab, _focused);
    _commentFocus.dispose();
    if (trackerFeedLog != null) {
      SchedulerBinding.instance.removeTimingsCallback(_timed);
    }
    _unsentScroll.dispose();
    _routineTasksScroll.dispose();
    _releaseTasksScroll.dispose();
    _fieldsScroll.dispose();
    super.dispose();
  }

  /// The block whose filter the task's tags go to: the one that holds it
  /// ([TrackerPlacing]), an archived one's with its live epic's or the
  /// Archive's, the Backlog's for one in In progress (tasks 125 and 168).
  TrackerShelf _tagShelf() {
    final list = widget.book.list(widget.project);
    final item = list?.itemOf(widget.ref);
    if (list == null || item == null) {
      if (_where != _Where.archived) return TrackerShelf.backlog;
      final row = widget.book.archive(widget.project)?.row(widget.number);
      if (list == null || row == null) return TrackerShelf.archive;
      return TrackerPlacing.of(list).shelfOfArchived(row) ??
          TrackerShelf.backlog;
    }
    return TrackerPlacing.of(list).shelfOf(item) ?? TrackerShelf.backlog;
  }

  /// The tags ticked in the filter of [_tagShelf]'s block.
  Set<String> _shownTags() =>
      widget.book.tags(widget.project, shelf: _tagShelf());

  /// What the run of a periodic task did when the tab last heard of it.
  Object? _runShown;

  Object? _runNow() => switch (switch (widget.ref) {
    TrackerRoutineKey(:final value) => widget.book.routineLive(
      widget.project,
      value,
    ),
    TrackerNumber() => null,
  }) {
    final live? => (live.run, live.paused, live.pausable, live.lowered),
    null => null,
  };

  void _bookChanged() {
    // An offers pill pressed on a row or a card while the tab is up: drawn
    // again, the feed goes to the offer ([_offersAsked]).
    if (widget.book.offersAsked(_tab) && mounted) setState(_toTalk);
    final tags = _shownTags();
    if (!setEquals(tags, _tagsShown) && mounted) {
      setState(() => _tagsShown = tags);
    }
    // The archive's rows read anew are numbers the feed links: drawn
    // again, not read again.
    final archive = widget.book.archive(widget.project);
    final directory = widget.book.directory;
    if (!identical(archive, _archive) || !identical(directory, _directory)) {
      _directory = directory;
      _archive = archive;
      if (mounted) setState(() {});
    }
    // What a periodic task's run does is in no list and no answer: drawn
    // again, not read again (task 152).
    final live = _runNow();
    if (live != _runShown) {
      _runShown = live;
      if (mounted) setState(() {});
    }
    final where = _whereNow();
    final moved = where != _where;
    if (moved) {
      final wasReadOnly = _readOnly;
      setState(() => _where = where);
      // The fields are closed: what the owner typed in them and did not
      // send stays, as the tab's unsent comment.
      if (!wasReadOnly && _readOnly) _keepUnsent();
    }
    final source = _sourceNow(where);
    if (!moved && (source == null || source == _source)) return;
    _source = source;
    if (where.reads) unawaited(_read());
  }

  /// What the tab's answer is read from, as the book's list says it, at
  /// [where]. A live task's: its stamp ([TrackerItem.stamp]), its folder
  /// (renamed, or moved with its epic's, which keeps its file), whether
  /// another folder has its number, the mode of its epic, which its
  /// answer carries as its own, and an epic's tasks' stamps, for its
  /// answer carries their rows (task 322). An archived one's: the archive's version,
  /// for an archived epic's answer lists its tasks as the archive has them
  /// now, and a row's cycle is filled in later (codex's review of task
  /// 159's backlog, findings 1 and 2). Another one reads the task again; a
  /// change of a neighbour's, which is a new revision too, leaves it be
  /// (task 159). Where the list has no stamp for the number (the task not
  /// in it yet, a helper from before stamps), every new revision is one,
  /// as before. Nil before the list is read.
  Object? _sourceNow(_Where where) {
    final list = widget.book.list(widget.project);
    if (list == null) return null;
    TrackerItem? item(int? number) =>
        list.items.where((item) => item.number == number).firstOrNull;
    final own = item(widget.number);
    if (own != null && own.stamp.isNotEmpty) {
      return (
        own.stamp,
        own.folder,
        own.duplicate,
        item(own.epic)?.mode,
        // An epic's answer carries its tasks' rows (task 322): a round of
        // a task changes the task's stamp, not the epic's.
        own.isEpic
            ? [
                for (final task in list.items)
                  if (task.epic == own.number) '${task.number}:${task.stamp}',
              ].join(' ')
            : null,
      );
    }
    if (where == _Where.archived) return (_Where.archived, list.archiveVersion);
    return list.revision;
  }

  /// Where the tab's number is, as the book last read: in the list, read
  /// as a task ([_Where.live]), and so before the list is read or where
  /// there is no tracker, as the helper says; else among the archive's
  /// rows read ([_Where.archived]). In neither, it is [_Where.waiting]
  /// while the archive the list names is read, and [_Where.nowhere] once
  /// it is read whole, cannot be read, or the list names none.
  _Where _whereNow() {
    final book = widget.book;
    final project = widget.project;
    final number = widget.number;
    final list = book.list(project);
    if (list == null) return _Where.live;
    // A routine's: live or in the routines' archive, which the list holds
    // whole (task 426).
    if (widget.ref case TrackerRoutineKey(:final value)) {
      if (list.routine(value) != null) return _Where.live;
      if (list.closedRoutine(value) != null) return _Where.archived;
      return trackerRoutineGone(list, value) ? _Where.nowhere : _Where.live;
    }
    if (!list.exists) return _Where.live;
    if (list.items.any((item) => item.number == number)) return _Where.live;
    if (book.archived(project, number) != null) return _Where.archived;
    final version = list.archiveVersion;
    final archive = book.archive(project);
    final read =
        archive != null && archive.complete && archive.version == version;
    if (version == null || book.archiveProblem(project) != null || read) {
      return _Where.nowhere;
    }
    return _Where.waiting;
  }

  Future<void> _read() async {
    final read = ++_reads;
    try {
      final book = widget.book;
      final task = _where == _Where.archived
          ? await book.archivedTask(widget.project, widget.ref)
          : await book.task(widget.project, widget.ref);
      if (!mounted || read != _reads) return;
      // Shown first, the tab goes where it was read when it was let go, or
      // to the bottom, the newest entry, when no place was kept; read
      // again, it stays on the entry it shows, or at the bottom when held
      // there.
      final first = _task == null;
      if (trackerFeedLog case final log?) {
        final pictures = task.entries.fold(
          0,
          (sum, entry) => sum + RegExp(r'!\[').allMatches(entry.text).length,
        );
        log.i(
          first ? 'task read' : 'task read again',
          data: {
            'number': widget.number,
            'entries': task.entries.length,
            'pictures': pictures,
            'since_open_ms': _opened.elapsedMilliseconds,
          },
        );
        if (first) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            log.i(
              'first frame of the task',
              data: {'since_open_ms': _opened.elapsedMilliseconds},
            );
          });
        }
      }
      setState(() {
        _task = task;
        _epicTab ??= _epicTabAtFirst(task);
        if (task.item.type == _pressedType) _pressedType = null;
        _refused = null;
        // A field the owner types in keeps his words; one he only stands in
        // takes the new title, or leaving it would send the old one back as
        // his edit (the review of task 669, finding 3).
        final untouched = _title.text.trim() == _titleHeld?.trim();
        final title = _titleHeld = _fieldTitleOf(task.item);
        _folderHeld = trackerSlugOf(task.item.folder);
        if (!_titleFocus.hasFocus) {
          _title.text = title;
        } else if (untouched && _title.text != title) {
          _title.value = TextEditingValue(
            text: title,
            selection: TextSelection.collapsed(offset: title.length),
          );
        }
        if (!_folderFocus.hasFocus && _folderSending == null) {
          _folder.text = _folderHeld;
        }
      });
      _lookAt();
    } on Object catch (error) {
      if (!mounted || read != _reads) return;
      // Not read: the next change of the book reads it again, whatever it
      // is (codex's review of task 159's backlog, finding 3).
      _source = null;
      setState(() => _refused = _said(error));
    }
  }

  /// The tab of an epic's page shown (task 539); none until its record is
  /// read. The window keeps the owner's choice alone
  /// ([TrackerTaskView.onEpicTalk]): what goes to the conversation by itself
  /// leaves it as it is.
  TrackerEpicTab? _epicTab;

  /// The tab the page of the epic [task] opens on: its conversation when the
  /// owner is asked for something there, unless they went from that very
  /// wait to the tasks ([TrackerBook.waitSeen]); else the one they left it
  /// on.
  TrackerEpicTab _epicTabAtFirst(TrackerTask task) =>
      widget.epicTalk ||
          widget.book.offersAsked(_tab) ||
          _waitsHere(task) && !widget.book.waitSeen(_tab, task.item)
      ? TrackerEpicTab.talk
      : TrackerEpicTab.tasks;

  /// Whether the epic [task] waits for the owner, at a gate, with a question
  /// or with a finding to decide.
  bool _waitsHere(TrackerTask task) =>
      !task.archived &&
      (trackerWaitsForOwner(task.item, _workflow) ||
          task.item.waitingOffers.isNotEmpty);

  /// Whether an epic's tasks stand where the feed does.
  bool _onTasks(TrackerTask task) =>
      task.item.isEpic && _epicTab == TrackerEpicTab.tasks;

  /// An epic's page to its conversation, by itself: in [setState].
  void _toTalk() => _epicTab = TrackerEpicTab.talk;

  /// A tab of an epic's page pressed.
  void _pressEpicTab(TrackerTask task, TrackerEpicTab tab) {
    if (tab == TrackerEpicTab.tasks && _waitsHere(task)) {
      widget.book.seeWait(_tab, task.item);
    }
    setState(() => _epicTab = tab);
    widget.onEpicTalk?.call(tab == TrackerEpicTab.talk);
  }

  String _said(Object error) => trackerRefusalSaid(_words, error);

  /// Makes [change]; true when it went through. A refusal is said in the
  /// tab until a change goes through, or by the book when the tab was let
  /// go meanwhile. A close that open offers hold asks for their decisions
  /// first, and goes once each is decided; one to be fixed here keeps the
  /// task, said in the tab as a refusal is (task 167).
  Future<bool> _change(TrackerChange change) async {
    final book = widget.book;
    final project = widget.project;
    // The tab let go while the frames of the comment were drawn.
    if (!mounted) return _changeLeft(book, project, change);
    // Comments on its changes not sent yet are asked about before all.
    final comments = trackerSendCommentsFirst(
      context,
      book: book,
      project: project,
      change: change,
    );
    if (comments != null && (!await comments || !mounted)) return false;
    if (book.list(project) case final list?
        when trackerOffersHolding(list, change).isNotEmpty) {
      final decided = await trackerDecideOffersFirst(
        context,
        book: book,
        project: project,
        change: change,
        openMade: _openMade,
      );
      if (!mounted) return false;
      switch (decided) {
        case TrackerOffersFirst.close:
          break;
        case TrackerOffersFirst.fixing:
          setState(() => _fixStays = true);
          return false;
        case TrackerOffersFirst.left:
          return false;
      }
    }
    try {
      // The session that holds the task hears of it in the app's words.
      await book.change(project, change, words: _words);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _refused = trackerRefusalSaid(_words, error));
      } else {
        book.noteRefusal(project, error);
      }
      return false;
    }
    if (mounted && (_refused != null || _fixStays)) {
      setState(() {
        _refused = null;
        _fixStays = false;
      });
    }
    return true;
  }

  /// [change], the tab gone: a refusal is the book's to say.
  Future<bool> _changeLeft(
    TrackerBook book,
    String project,
    TrackerChange change,
  ) async {
    try {
      await book.change(project, change, words: _words);
      return true;
    } on Object catch (error) {
      book.noteRefusal(project, error);
      return false;
    }
  }

  /// The offers whose decision is on its way, by item and offer: their
  /// words take no second press (task 167).
  final _decidingOffers = <(int, int)>{};

  /// The owner's [decision] on offer [offer] of item [number], from its
  /// card in the feed. A task made of it in this project opens in its tab,
  /// as a link to a task does; one made in another project is said by the
  /// decision on the card. A refusal is said as [_change] says it.
  Future<void> _decideOffer(
    int number,
    int offer,
    TrackerOfferDecision decision,
  ) async {
    if (!_decidingOffers.add((number, offer))) return;
    setState(() {});
    final book = widget.book;
    final project = widget.project;
    final ({int? task, String? project}) made;
    try {
      made = await book.decideOffer(
        project,
        TrackerDecideOffer(number: number, offer: offer, decision: decision),
        words: _words,
      );
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _decidingOffers.remove((number, offer));
          _refused = trackerRefusalSaid(_words, error);
        });
      } else {
        book.noteRefusal(project, error);
      }
      return;
    }
    if (!mounted) return;
    if (_refused != null) setState(() => _refused = null);
    if (made case (task: final task?, :final project)) {
      _openMade(task, project);
    }
  }

  /// The owner's [decision] on edit [edit] of periodic task [task], from
  /// its card in the feed (task 334). Accepting one of the runner, the
  /// command, its place or the script is the owner's Allow: the dialog shows
  /// them as they will be, and the print the helper sent
  /// goes back with it; left, nothing goes. A refusal is said as [_change]
  /// says it.
  Future<void> _decideEdit(
    TrackerTask task,
    TrackerRoutineEdit edit,
    TrackerEditDecision decision,
  ) async {
    final number = task.item.number;
    if (_decidingOffers.contains((number, edit.number))) return;
    String? scriptPrint;
    if (decision == TrackerEditDecision.accept && edit.touchesCommand) {
      final facts = task.editFacts(edit.number);
      if (!await _allowEdit(task, edit, facts) || !mounted) return;
      scriptPrint = facts?.scriptPrint;
    }
    if (!_decidingOffers.add((number, edit.number))) return;
    setState(() {});
    final book = widget.book;
    final project = widget.project;
    Object? refused;
    try {
      await book.change(
        project,
        TrackerDecideEdit(
          ref: task.item.ref,
          edit: edit.number,
          decision: decision,
          base: edit.base,
          scriptPrint: scriptPrint,
        ),
        words: _words,
      );
    } on Object catch (error) {
      refused = error;
    }
    if (!mounted) {
      if (refused != null) book.noteRefusal(project, refused);
      return;
    }
    setState(() {
      _decidingOffers.remove((number, edit.number));
      _refused = refused == null ? null : trackerRefusalSaid(_words, refused);
    });
  }

  /// Asks the owner to allow what [edit] of periodic task [task] runs once
  /// accepted: the command, the one of now above it when the edit changes
  /// it, where it goes, and the script, `run.sh` or the edit's own, marked
  /// against `run.sh` when the edit proposes one. A runner that runs no
  /// command asks nothing.
  Future<bool> _allowEdit(
    TrackerTask task,
    TrackerRoutineEdit edit,
    TrackerEditFacts? facts,
  ) async {
    final routine = task.item.routine;
    final runner = switch (edit.settings['runner']) {
      final change? => RoutineRunner.fromWire(change.now),
      null => routine?.runner,
    };
    if (runner == RoutineRunner.agent) return true;
    final command = edit.settings['command'];
    final place = edit.settings['place'];
    // What lies in the folder and runs once it is accepted, as the helper
    // reads it: the print Allow sends is of this text. A run.sh an agent's
    // task kept shows too (codex review of task 334, round 1, finding 1).
    final proposed = facts?.scriptAfter ?? '';
    final shown = facts?.scriptWas ?? task.script ?? '';
    return trackerAskAllowScript(
      context,
      command: (command == null ? routine?.command : command.now) ?? '',
      commandWas: command == null ? null : command.was ?? '',
      place: place == null
          ? routine?.place ?? RoutinePlace.background
          : RoutinePlace.fromWire(place.now),
      placeWas: place == null ? null : RoutinePlace.fromWire(place.was),
      script: proposed,
      scriptWas: proposed == shown ? null : shown,
    );
  }

  /// The owner's answer to question [question] of item [number], from its
  /// card in the feed: [option] pressed, whose words [said] are, or [said],
  /// their own (task 267). A refusal is said as [_change] says it, the
  /// words typed left where they are.
  Future<void> _answerQuestion(
    int number,
    int question,
    int? option,
    String said,
  ) async {
    if (!_decidingOffers.add((number, question))) return;
    setState(() {});
    final book = widget.book;
    final project = widget.project;
    Object? refused;
    try {
      await book.answerQuestion(
        project,
        TrackerAnswerQuestion(
          number: number,
          offer: question,
          option: option,
          said: said,
        ),
        words: _words,
      );
    } on Object catch (error) {
      refused = error;
    }
    if (!mounted) {
      if (refused != null) book.noteRefusal(project, refused);
      return;
    }
    setState(() {
      _decidingOffers.remove((number, question));
      _refused = refused == null
          ? null
          : trackerRefusalSaid(_words, refused, answering: true);
    });
  }

  /// Shows the first open offer once the feed is up, when an offers pill on
  /// a row or a card asked for it ([TrackerBook.askOffers]); draws nothing.
  Widget? _offersAsked() {
    final book = widget.book;
    final tab = _tab;
    if (!book.offersAsked(tab)) return null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final feed = _feed.currentState;
      if (!mounted || !book.offersAsked(tab)) return;
      if (feed == null || !feed.pageUp) return;
      // The question a card's «Answer first» named, while it waits; else
      // the first that waits (codex review of task 267, finding 5).
      final question = book.questionAsked(tab);
      if ((question != null && feed.goToQuestion(question)) ||
          feed.goToOpenOffer()) {
        book.offersShown(tab);
        return;
      }
      // None in the feed. A page read before the list's offers lags it:
      // the read on its way shows them, and the ask waits for it (codex
      // review of task 167, round 3, P2-1). Read as the list has them, the
      // ask is spent: none open, or their notes are gone, decided in a
      // dialog.
      final listed = book
          .list(widget.project)
          ?.items
          .where((item) => item.number == widget.number)
          .firstOrNull;
      final shown = _task?.item;
      if (listed == null || listed.waitingOffers.isEmpty) {
        book.offersShown(tab);
      } else if (shown != null &&
          listEquals(shown.waitingOffers, listed.waitingOffers)) {
        book.offersShown(tab);
        if (_writable) _toOffers(shown);
      }
    });
    return null;
  }

  /// Opens the tab of the task an offer's «A task for later» made: in this
  /// project with [TrackerTaskView.onOpenTask], in another one, its
  /// [project], where the window shows its items (codex review of task 167,
  /// round 2, P2-6).
  void _openMade(int task, String? project) {
    // Not a press on an item: the window goes to what the press made.
    if (widget.links.followItem case final follow?) {
      follow(project ?? widget.project, TrackerNumber(task));
    } else if (project == null) {
      widget.onOpenTask?.call(task);
    } else {
      widget.links.trackerItem?.call(project, TrackerNumber(task));
    }
  }

  /// Turns the task to [type], shown at once ([_pressedType]); a refusal
  /// shows the kind read again.
  Future<void> _setType(TrackerTypeKey type) async {
    setState(() => _pressedType = type);
    final went = await _change(
      TrackerSetType(number: widget.number, type: type),
    );
    if (!went && mounted && _pressedType == type) {
      setState(() => _pressedType = null);
    }
  }

  /// Makes [changes] one after another, as many as go through: a refusal
  /// stops the rest, said as [_change] says it.
  Future<void> _changeAll(List<TrackerChange> changes) async {
    for (final change in changes) {
      if (!await _change(change)) return;
    }
  }

  /// «New release…» of the task: asks the release's name, makes it and
  /// moves the task into it ([TrackerBook.moveToNewRelease]); a refused
  /// release moves nothing, and the refusal is said as [_change] says it.
  Future<void> _newRelease() async {
    final title = await trackerAskReleaseName(context);
    if (title == null || !mounted || !_releasesWritable) return;
    final book = widget.book;
    final item = _task?.item;
    final list = book.list(widget.project);
    try {
      await book.moveToNewRelease(
        widget.project,
        widget.number,
        title,
        words: _words,
        beside:
            item != null &&
            list != null &&
            trackerNewReleaseAdds(
              item,
              TrackerTaskReleases.of(list, book.archive(widget.project)),
            ),
      );
    } on Object catch (error) {
      if (mounted) {
        setState(() => _refused = _said(error));
      } else {
        book.noteRefusal(widget.project, error);
      }
      return;
    }
    if (mounted && _refused != null) setState(() => _refused = null);
  }

  /// The pill of [task]'s state, as the plate over the
  /// Conversation draws it ([trackerTabHeld]): «верхняя строка задачи в шапке
  /// Беседе и в шапке Задачи должны быть одинаковыми. возьми с Беседы» (the
  /// owner's task 115, 2026-12-05). A press on a task's opens the statuses
  /// the owner may give it, as its card offered them: «во вкладку задачи
  /// добавь все недостающие кнопки из карточки Задачи» (the same day). Only
  /// a deferred task's status word opened them till then, «Into the plan»
  /// first.
  /// The feed to the first open offer, where its decisions are: the offers
  /// pill of the heading pressed (the owner, 2026-12-07: «кнопки нашёл, но
  /// найти их самостоятельно не просто», task 167). Open offers whose
  /// notes are gone from the feed are decided in a dialog.
  void _toOffers(TrackerItem item) {
    // No feed stands on an epic's tasks: the conversation, then the offer
    // once its feed is up ([_offersAsked]).
    if (item.isEpic && _epicTab == TrackerEpicTab.tasks) {
      widget.book.askOffers(_tab);
      return;
    }
    if (_feed.currentState?.goToOpenOffer() ?? false) return;
    unawaited(
      trackerDecideOffersOf(
        context,
        book: widget.book,
        project: widget.project,
        item: item,
        openMade: _openMade,
      ),
    );
  }

  Widget _status(
    ThemeData theme,
    AppLocalizations words,
    TrackerTask task, {
    bool namesWaits = true,
    Color? tint,
  }) {
    // Of the item the page shows, as [trackerTabHeld] makes the plate's
    // of the list's: the page reads its task on its own.
    final item = task.item;
    final workflow = _workflow;
    final epicLike = item.isEpic || item.isRelease;
    final pill = TrackerHeldPill(
      item: item,
      onPlate: true,
      tint: tint,
      namesWaits: namesWaits,
      accepted:
          !epicLike &&
          item.status != null &&
          trackerAcceptedLast(
            item,
            workflow,
            heardLive: trackerHeardLive(item, widget.book.sessions),
          ),
    );
    final status = item.status;
    if (status == null ||
        item.isEpic ||
        item.isRelease ||
        item.duplicate ||
        item.headerBroken ||
        !_writable) {
      return pill;
    }
    final deferred = status == TrackerStatus.deferred;
    return MenuAnchor(
      style: panelMenuStyle(theme),
      menuChildren: WindowSized.all([
        for (final offered in trackerOwnersStatusesFrom(status))
          MenuItemButton(
            key: ValueKey(
              deferred && offered == TrackerStatus.open
                  ? 'tracker-task-plan'
                  : 'tracker-task-status-${offered.name}',
            ),
            style: panelMenuItemStyle(theme),
            onPressed: () => unawaited(_setStatus(item, offered)),
            child: Text(
              deferred && offered == TrackerStatus.open
                  ? words.trackerPutInPlan
                  : trackerOwnersStatusWords(words, status, offered),
            ),
          ),
      ]),
      builder: (context, menu, _) => PlainPress(
        key: const ValueKey('tracker-task-status'),
        act: null,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: pill,
      ),
    );
  }

  /// Sets [status] on [item], as its card does: done off the last stage of
  /// the workflow asks first, and so does closing one a session works on.
  Future<void> _setStatus(TrackerItem item, TrackerStatus status) async {
    // «Waits on…» asks for the tasks first (task 135).
    if (status == TrackerStatus.waiting) {
      final book = widget.book;
      final project = widget.project;
      return trackerAskWaits(context, item, (waits) async {
        try {
          await book.change(
            project,
            TrackerSetWaits(number: item.number, waits: waits),
            words: _words,
          );
        } on Object catch (error) {
          return _said(error);
        }
        return null;
      });
    }
    final closes =
        status == TrackerStatus.done || status == TrackerStatus.dropped;
    final underWay = closes && item.status == TrackerStatus.working;
    if (status == TrackerStatus.done && trackerClosesOffLast(item, _workflow)) {
      final asked = await trackerCloseAtStage(
        context,
        item,
        trackerStageName(item, _workflow) ?? '',
        underWay: underWay,
        lapsing: item.askedQuestions.length,
      );
      if (!asked || !mounted) return;
    } else if (underWay) {
      final asked = await trackerCloseUnderWay(
        context,
        item,
        lapsing: item.askedQuestions.length,
      );
      if (!asked || !mounted) return;
    }
    await _change(TrackerSetStatus(number: item.number, status: status));
  }

  /// The workflow the project's list says; none from a helper from before
  /// the stages.
  TrackerWorkflowRef? get _workflow =>
      widget.book.list(widget.project)?.workflow;

  /// Whether the feed shows the owner's words to the session's console, kept
  /// beside its entries (task 447): the button of the bar. The book keeps
  /// it, as the view goes with every turn to another tab.
  bool get _typedShown => widget.book.wordsShown(_tab);

  /// Whether a comment on [task] goes to a live session: its holder, or its
  /// epic's lead for a task none holds ([trackerRecipient], the rule the
  /// helper delivers by).
  bool _toSession(TrackerTask task) {
    if (task.archived || task.item.isRoutine) return false;
    final list = widget.book.list(widget.project);
    final sessions = widget.book.sessions;
    return list != null &&
        sessions != null &&
        trackerRecipient(list, task.item.number, sessions.live) != null;
  }

  /// Whether the press of «Accept» under the owner's words is on its way
  /// (task 256).
  var _acceptingNear = false;

  /// The presses of «Accept» under the owner's entries of [task]'s feed
  /// that meant to accept a gate ([TrackerTask.nearAccepts], task 256), by
  /// the entry's place: each the change «Accept stage», or «Accept» on
  /// the last stage, of the item it names — the task itself, or in an
  /// epic's feed a task of the epic — makes, while that item still waits
  /// at that gate for the owner. None for an entry whose item does not.
  Map<int, TrackerNearPress> _acceptNears(TrackerTask task) {
    if (task.nearAccepts.isEmpty || !_writable) return const {};
    final list = widget.book.list(widget.project);
    final around = list?.items ?? const <TrackerItem>[];
    final presses = <int, TrackerNearPress>{};
    for (final near in task.nearAccepts) {
      final own = near.item == task.item.number;
      final item = own
          ? task.item
          : around.where((item) => item.number == near.item).firstOrNull;
      if (item == null) continue;
      // A release's press takes the composition the owner sees and its
      // tasks not done, as «Accept» at its gate does (task 290).
      final composition = item.isRelease && list != null
          ? trackerReleaseComposition(
              list,
              item.number,
              widget.book.archive(widget.project),
            )
          : null;
      final actions = trackerStageActions(
        item,
        _workflow,
        heardLive: trackerHeardLive(item, widget.book.sessions),
        composition: composition == null
            ? null
            : [for (final task in composition) task.number],
        unfinished: item.isRelease && list != null
            ? trackerReleaseUnfinished(list, item.number)
            : const [],
        around: around,
      );
      final accepted = actions.accepted;
      if (accepted == null || actions.stage != near.stage) continue;
      final cycle = own ? _cycleOf(task) : _workflow?.cycleOf(item);
      presses[near.entry] = (
        item: near.item,
        stage:
            cycle?.where((stage) => stage.id == near.stage).firstOrNull?.name ??
            near.stage,
        onPressed: () async {
          if (_acceptingNear) return;
          setState(() => _acceptingNear = true);
          try {
            await _change(accepted);
          } finally {
            if (mounted) setState(() => _acceptingNear = false);
          }
        },
      );
    }
    return presses;
  }

  /// The words of [item]'s title field: its title; none for a release with
  /// no name of its own ([trackerReleaseTitled]), whose name is the hint.
  static String _fieldTitleOf(TrackerItem item) =>
      item.isRelease && !trackerReleaseTitled(item) ? '' : item.title;

  /// Whether the tab takes the title of the release it shows: an open one
  /// the helper writes to, with releases on. A closed one keeps the name it
  /// shipped with, and releases off take no edit; its name is text then.
  bool get _titlesRelease {
    final item = _task?.item;
    return item != null &&
        item.isRelease &&
        item.closed == null &&
        (_workflow?.releasesOn ?? false) &&
        _writable;
  }

  /// The line over the comment field with the owner's word on the stage
  /// the task waits at: that it waits, or that it is accepted and waits for
  /// its session, then «Accept» or «Accept stage» and
  /// «Return ▾», the card's buttons ([trackerStageActions]), each press
  /// carrying the stage and the wait of the task the tab shows. None while
  /// there is nothing to press or the tab takes nothing.
  Widget? _stageLine(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerGrid grid,
    _Inks inks,
  ) {
    if (!_writable) return null;
    final item = task.item;
    // A periodic task has no stages: its buttons stand on its bar.
    if (item.isRoutine) return null;
    final list = widget.book.list(widget.project);
    final composition = item.isRelease && list != null
        ? trackerReleaseComposition(
            list,
            item.number,
            widget.book.archive(widget.project),
          )
        : null;
    final actions = trackerStageActions(
      item,
      _workflow,
      heardLive: trackerHeardLive(item, widget.book.sessions),
      composition: composition == null
          ? null
          : [for (final task in composition) task.number],
      unfinished: item.isRelease && list != null
          ? trackerReleaseUnfinished(list, item.number)
          : const [],
      // The owner's words naming none may be its epic's or its tasks' too.
      around: list?.items ?? const [],
    );
    if (actions.isEmpty) return null;
    final brightness = Theme.of(context).brightness;
    final quiet = grid.text.copyWith(
      color: timeColour(brightness, inks.session),
    );
    final key = actions.stage;
    final said = trackerStageGone(task.item, _workflow)
        ? words.trackerStageGone(trackerStageOf(task.item)!)
        // The buttons say what they wait for (task 267).
        : actions.held
        ? null
        : (actions.accept || actions.acceptStage || actions.heldBack) &&
              key != null
        ? words.trackerStageWaits(actions.nameOf(key))
        : actions.acceptedLast
        ? words.trackerStageAcceptedLast
        : null;
    final openComments = task.lineComments.comments
        .where((comment) => !comment.closed)
        .length;
    return _OnGrid(
      grid: grid,
      child: Padding(
        key: const ValueKey('tracker-tab-stage-line'),
        padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
        // The words before the buttons on their line, and what stands over
        // or under the buttons with them (task 170); in a narrow tab the
        // buttons go under the words.
        child: Wrap(
          spacing: grid.across(2),
          children: [
            if (said != null)
              Text(
                said,
                style: quiet,
                strutStyle: grid.strut,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            TrackerStageButtons(
              actions: actions,
              onChange: (change) => unawaited(_change(change)),
              onReturn: (key) => unawaited(_returnToStage(actions, key)),
              onMoves: (changes) => unawaited(_changeAll(changes)),
              // To the question that holds the acceptance (task 267).
              onAsked: actions.held
                  ? () => _feed.currentState?.goToQuestion(actions.asked.first)
                  : null,
              keyPrefix: 'tracker-tab',
              onGrid: true,
            ),
            // They do not hold the acceptance: said beside it (task 382).
            if (openComments > 0 && (actions.accept || actions.acceptStage))
              Text(
                words.lineCommentsOpenNear(openComments),
                key: const ValueKey('tracker-tab-open-comments'),
                style: quiet,
                strutStyle: grid.strut,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }

  /// «Return ▾» to [key] of [actions]: what the comment field holds goes
  /// with it, its pictures and files too, the owner's entry first in the feed, as the design's «Ворота»
  /// has it, and leave the field once it went, as a comment sent does. The
  /// words of an entry being edited, or of a reply, stay theirs.
  Future<void> _returnToStage(TrackerStageActions actions, String key) async {
    if (_remarksCome() case final come? when !await come) return;
    final own = _editing == null && _replying == null && !_sending;
    if (!own || _commentEmpty) {
      await _change(actions.returned(key));
      return;
    }
    await _sendOff(
      (text, images, files) =>
          actions.returned(key, text: text, images: images, files: files),
    );
  }

  /// The remarks on their way into the comment: one sent right after a
  /// remark was added goes with its frame (task 647). Null with none; false
  /// where the press is to do nothing: one before it waits already, or the
  /// field is another task's by then.
  Future<bool>? _remarksCome() {
    if (_waits) return Future.value(false);
    final tab = _tab;
    final coming = _sending ? null : widget.book.marks?.coming(tab);
    if (coming == null) return null;
    _waits = true;
    return coming.then((_) {
      _waits = false;
      return mounted && _tab == tab;
    });
  }

  /// Sending was asked, and a remark is on its way into the comment.
  var _waits = false;

  bool get _commentEmpty =>
      _comment.text.trim().isEmpty && _pasted.isEmpty && _attached.isEmpty;

  bool get _writable {
    final item = _task?.item;
    return item != null && !item.duplicate && !item.headerBroken && !_readOnly;
  }

  /// Whether «Release ▾» takes a press: on a tab that does ([_writable]),
  /// and on the tab of a done task in the archive, read only otherwise
  /// (task 420): its row moves between releases, as a shipped package's
  /// change goes into the release of the next one.
  bool get _releasesWritable {
    if (_writable) return true;
    final task = _task;
    return _where == _Where.archived &&
        task != null &&
        task.archived &&
        task.item.isTask &&
        task.item.status == TrackerStatus.done;
  }

  /// Whether the tab takes nothing: its number is not in the list — on its
  /// way to the archive, there, or in neither — or the task shown is still
  /// the archive's, its number back in the list and not read live yet.
  bool get _readOnly => _where != _Where.live || (_task?.archived ?? false);

  /// What the owner typed and did not send, kept as the tab's comment in
  /// the book as the fields close ([_readOnly]): the comment, an entry
  /// edited, with its pictures pasted and its files waiting, a title or
  /// a request changed, and the tags typed in their open field,
  /// one after another, a blank line apart. The fields go back to the
  /// task's own words; the comment stays, its words in the unsent block
  /// with «Copy» and «Discard», and back in the field when the tab takes
  /// a comment again.
  void _keepUnsent() {
    final draft = widget.book.draft(_tab);
    final editing = _editing != null;
    String typed(TextEditingController field, String? held) {
      final text = field.text.trim();
      return held == null || text == held.trim() ? '' : text;
    }

    // The tags as typed, unless they are the ones the field opened with.
    final tags =
        _tagging &&
            !listEquals(trackerTagsOf(_tags.text), trackerTagsOf(_tagsOpened))
        ? _tags.text.trim()
        : '';
    final words = [
      if (editing) draft?.text ?? '' else _comment.text,
      if (editing) _comment.text.trim(),
      typed(_title, _titleHeld),
      tags,
    ].where((text) => text.trim().isNotEmpty).join('\n\n');
    final pictures = [if (editing) ...?draft?.pictures, ..._pictures];
    final files = [if (editing) ...?draft?.files, ..._attachedFiles];
    final marked = editing ? draft?.marked ?? const <MarkedPicture>[] : _marked;
    setState(() {
      _editing = null;
      _replying = null;
      _kept = const [];
      _offer = null;
      _tooLarge = false;
      _tooMany = false;
      _unwritten = false;
      _pictures = List.unmodifiable(pictures);
      _marked = marked;
      _attachedFiles = List.unmodifiable(files);
      _tagging = false;
      _folderEditing = false;
    });
    _fill(words);
    widget.book.keepDraft(
      _tab,
      text: words,
      pictures: pictures,
      files: files,
      marked: marked,
      by: this,
    );
    _title.text = _titleHeld ?? _title.text;
    _folder.text = _folderHeld;
    // Let go, so that the task read next fills them.
    for (final focus in [_titleFocus, _folderFocus, _tagsFocus]) {
      if (focus.hasFocus) focus.unfocus();
    }
  }

  /// The archive's row of the item shown, while the tab shows it from the
  /// archive or is about to: its task read from there, else the book's
  /// row once the number is there. Null for an item shown live.
  TrackerArchiveRow? get _archivedRow => switch (_task) {
    TrackerTask(archived: true, :final row?) => row,
    _ when _where == _Where.archived => switch (widget.ref) {
      TrackerNumber(:final value) => widget.book.archived(
        widget.project,
        value,
      ),
      TrackerRoutineKey(:final value) =>
        widget.book.list(widget.project)?.closedRoutine(value)?.toRow(),
    },
    _ => null,
  };

  void _titleFocusChanged() {
    if (!_titleFocus.hasFocus) unawaited(_sendTitle());
  }

  /// Sends the title typed: a task's or an epic's as an edit, a release's
  /// as the owner's title of it ([TrackerRetitleRelease]), which the
  /// helper notes in its feed, as its lead's `set_release`.
  Future<void> _sendTitle() async {
    final title = _title.text.trim();
    final release = _task?.item.isRelease ?? false;
    if (!_writable || title.isEmpty || (release && !_titlesRelease)) return;
    if (title == _titleHeld || title == _titleSending) return;
    _titleSending = title;
    final went = await _change(
      release
          ? TrackerRetitleRelease(number: widget.number, title: title)
          : TrackerEdit(ref: widget.ref, title: title),
    );
    _titleSending = null;
    if (!went) return;
    _titleHeld = title;
    final slug = trackerSlug(title);
    final offer = slug.isEmpty || slug == _folderHeld ? null : slug;
    if (mounted && offer != _offer) setState(() => _offer = offer);
  }

  void _folderFocusChanged() {
    if (!_folderFocus.hasFocus) {
      _folder.text = _folderSending ?? _folderHeld;
      _folderEditing = false;
    }
    // Its button turns into a framed field and back (task 261).
    if (mounted) setState(() {});
  }

  /// Opens the field of the folder's name in place of its button, and
  /// gives it the keys once it stands.
  void _openFolder() {
    if (!_writable) return;
    setState(() => _folderEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _folderEditing) _folderFocus.requestFocus();
    });
  }

  /// Esc lets the folder's name go, as it was.
  KeyEventResult _folderKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _folder.text = _folderHeld;
    node.unfocus();
    return KeyEventResult.handled;
  }

  /// Opens the field of the task's tags with them, commas between.
  void _openTags() {
    final item = _task?.item;
    if (item == null || !_writable) return;
    _tags.text = _tagsOpened = item.tags.join(', ');
    setState(() => _tagging = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tagging) _tagsFocus.requestFocus();
    });
  }

  void _tagsFocusChanged() {
    if (!_tagsFocus.hasFocus && _tagging && mounted) {
      setState(() => _tagging = false);
    }
  }

  /// Esc lets the tags go, as they were.
  KeyEventResult _tagsKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    node.unfocus();
    return KeyEventResult.handled;
  }

  /// Sends the tags typed in [text] ([trackerTagsOf]), unless the field
  /// holds what it opened with, and closes the field.
  Future<void> _sendTags(String text) async {
    final item = _task?.item;
    if (mounted) setState(() => _tagging = false);
    if (item == null || !_writable) return;
    final tags = trackerTagsOf(text);
    if (listEquals(tags, trackerTagsOf(_tagsOpened))) return;
    await _change(TrackerSetTags(number: widget.number, tags: tags));
  }

  /// Renames the task's folder to [name] after its number, made a slug as
  /// the helper makes it; nothing for the name it has or for one with
  /// nothing to keep.
  Future<void> _rename(String name) async {
    if (_readOnly) return;
    final slug = trackerSlug(name);
    if (slug.isEmpty || slug == _folderHeld || slug == _folderSending) {
      _folder.text = _folderSending ?? _folderHeld;
      return;
    }
    _folder.text = slug;
    _folderSending = slug;
    final went = await _change(
      TrackerRenameFolder(number: widget.number, slug: slug),
    );
    _folderSending = null;
    if (!mounted) return;
    if (went) {
      _folderHeld = slug;
    } else if (!_folderFocus.hasFocus) {
      _folder.text = _folderHeld;
    }
    if (_offer != null) setState(() => _offer = null);
  }

  /// [text] with LF line ends and without the blank lines and spaces at
  /// its end: the file ends the request with a line break, and the field
  /// does not show it as an empty line under the words, nor send one typed
  /// there.
  static String _requestOf(String text) =>
      text.replaceAll('\r\n', '\n').trimRight();

  /// The request [task]'s field shows: a release's without its
  /// `## Composition`, listed apart ([_releaseTasks]).
  static String _requestBodyOf(TrackerTask task) =>
      task.item.isRelease ? trackerWithoutComposition(task.body) : task.body;

  /// Whether the request of the release shown carries its composition: the
  /// field shows it without, and sending it would drop the list.
  bool get _requestLocked => switch (_task) {
    final task? =>
      task.item.isRelease && trackerShippedComposition(task.body) != null,
    null => false,
  };

  /// The request the feed shows as its first entry: its words, a
  /// release's without its composition; none when it has none and none can
  /// be given it, or when its task is taken or closed: «после того как
  /// задача взята в работу убрать пустое поле», «дописать владелец сможет
  /// коммантрием» (the owner's task 217). One being edited stays.
  String? _requestShown(TrackerTask task) {
    final body = _requestOf(_requestBodyOf(task));
    if (body.isNotEmpty) return body;
    final taken = trackerUnderWay(task.item) || trackerTaskClosed(task.item);
    return !_writable || _requestLocked || (taken && !_editsRequest)
        ? null
        : body;
  }

  /// Whether the field edits the request, which takes words alone: the
  /// helper's change of it copies no picture or file in.
  bool get _editsRequest => _editing?.entry == trackerRequestEntry;

  KeyEventResult _commentKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    // Command-V, Control-V on Linux: files and a picture first.
    if (pastesInField(key, keys)) {
      if (event is KeyDownEvent) {
        // The menu's item writes its own line; the key, taken here, does not
        // reach it.
        act(
          const Act(
            OwnerAction.editCommand,
            by: ActBy.key,
            what: EditCommand.paste,
          ),
        );
        unawaited(_paste());
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape &&
        (_editing != null || _replying != null)) {
      if (event is KeyDownEvent) _stopEdit();
      return KeyEventResult.handled;
    }
    if (!trackerIsEnter(event, _comment)) return KeyEventResult.ignored;
    if (keys.isShiftPressed) {
      trackerInsert(_comment, '\n', node);
    } else if (event is KeyDownEvent) {
      unawaited(_send());
    }
    return KeyEventResult.handled;
  }

  /// How the comment takes pictures: copies in the folder of pastes, as
  /// many as it has room for; a HEIC and a TIFF the helper takes as
  /// pictures too.
  String get _pasteFolder => widget.pasteFolder ?? trackerPasteFolder();

  PictureIntake get _intake => PictureIntake(
    folder: _pasteFolder,
    room: _room,
    isPicture: trackerIsPicture,
  );

  /// Command-V and «Edit → Paste» in the comment: the files the clipboard
  /// holds, all of them, as dropped ones are; else its picture; else the
  /// text, as the field pastes it.
  Future<void> _paste() async {
    // The request takes words alone: Command-V there pastes text.
    if (!_editsRequest) {
      final taken = await _intake.clipboard();
      if (!mounted) {
        taken?.pictures.forEach(deletePicture);
        return;
      }
      if (taken != null) return _took(taken);
    }
    final at = _commentFocus.context;
    if (at == null || !at.mounted) return;
    Actions.maybeInvoke(
      at,
      const PasteTextIntent(SelectionChangedCause.keyboard),
    );
  }

  /// Files dragged from the Finder onto the tab: see [_took]. A task that
  /// takes no comment takes none.
  Future<void> _dropped(List<String> paths) async {
    if (!_writable || _editsRequest) return;
    // They wait in the comment's field, which an epic's tasks do not have.
    setState(_toTalk);
    final taken = await _intake.files(paths);
    if (!mounted) {
      taken.pictures.forEach(deletePicture);
      return;
    }
    _took(taken);
  }

  /// What a paste or a drop gave the comment: a picture waits for it, as a
  /// copy, for the comment to delete its file as it goes
  /// («перетаскивание файла-картинки в поле комментария», the owner's word
  /// of 2026-11-20: «делай»); another file, or a link to one, waits by its
  /// path, for the helper to copy it into the folder («файлы
  /// в комментарии», the owner, 2026-11-30, task 44); a folder, or what is
  /// not there, goes into the words as its path.
  void _took(PicturesTaken taken) {
    final others = <String>[];
    final attached = <String>[];
    final filesTooLarge = <String>[];
    final fileRoom = math.max(0, trackerMostFiles - _attached.length);
    var filesTooMany = false;
    for (final path in taken.others) {
      if (!FileSystemEntity.isFileSync(path)) {
        others.add(path);
      } else if (_attached.contains(path) || attached.contains(path)) {
        // Waiting already: once is enough.
      } else if (File(path).lengthSync() > trackerLargestFile) {
        filesTooLarge.add(path.split('/').last);
      } else if (attached.length >= fileRoom) {
        filesTooMany = true;
      } else {
        attached.add(path);
      }
    }
    if (others.isNotEmpty) trackerInsert(_comment, others.join('\n'));
    final pictures = taken.pictures;
    setState(() {
      if (pictures.isNotEmpty) {
        _tooLarge = false;
        _tooMany = false;
        _unwritten = false;
        _pasted = [..._pasted, ...pictures];
      }
      if (taken.tooLarge.isNotEmpty) _refusedLarge(taken.tooLarge);
      if (pictures.isNotEmpty || taken.tooMany > 0) {
        _tooMany = taken.tooMany > 0;
      }
      if (taken.touchesPictures) _unwritten = taken.unwritten;
      if (attached.isNotEmpty) _attached = [..._attached, ...attached];
      if (attached.isNotEmpty || filesTooLarge.isNotEmpty) {
        _filesTooLarge = List.unmodifiable(filesTooLarge);
        _filesTooLargeAt = _comment.text;
      }
      if (attached.isNotEmpty || filesTooMany) _tooManyFiles = filesTooMany;
    });
    _commentFocus.requestFocus();
  }

  /// Pictures too large, from [sources] (see [_tooLargeSources]), said
  /// under the field with «Make it smaller»; one waiting stays.
  void _refusedLarge(List<String?> sources) {
    letGoRefusals(
      _tooLargeSources.where((source) => !sources.contains(source)),
      _pasteFolder,
    );
    _tooLarge = true;
    _tooLargeAt = _comment.text;
    _tooLargeSources = List.unmodifiable(sources);
    _shrinkFailed = false;
  }

  /// The pictures refused as too large made smaller by the host and waiting
  /// for the comment, as pasted ones do: «можем предлагать уменьшить
  /// картинку?» (the owner's word of 2026-11-20).
  Future<void> _shrink() async {
    final sources = _tooLargeSources;
    if (_shrinking || sources.isEmpty) return;
    setState(() => _shrinking = true);
    final (:made, :failed) = await _intake.shrink(sources);
    if (!mounted) {
      made.forEach(deletePicture);
      return;
    }
    final room = _room;
    made.skip(room).forEach(deletePicture);
    setState(() {
      _shrinking = false;
      if (made.length > room) _tooMany = true;
      if (made.isNotEmpty) _pasted = [..._pasted, ...made.take(room)];
      _tooLarge = failed.isNotEmpty;
      _tooLargeSources = List.unmodifiable(failed);
      _shrinkFailed = failed.isNotEmpty;
    });
    _commentFocus.requestFocus();
  }

  /// [path], one of the pictures waiting for the comment, gone with its
  /// file, and with the lines of the remarks on it: the owner's words under
  /// them stay.
  void _letPictureGo(String path) {
    final left = MarkedWords(
      text: _comment.text,
      images: _pasted,
      marked: _marked,
    ).without(path);
    _marked = left.marked;
    _pasted = left.images;
    if (left.text != _comment.text) _fill(left.text);
    deletePicture(path);
  }

  Future<void> _send() async {
    if (_editing != null) return _saveEdit();
    if (_remarksCome() case final come? when !await come) return;
    if (_sending || _commentEmpty) return;
    final replying = _replying;
    // A reply to the request quotes it here: the helper quotes an entry of
    // the feed by its name, and the request is none.
    final request = replying?.entry == trackerRequestEntry;
    final ref = widget.ref;
    final quote = switch (_task) {
      final task? when request => trackerRequestQuote(_requestBodyOf(task)),
      _ => null,
    };
    await _sendOff(
      (text, images, files) => TrackerComment(
        ref: ref,
        text: quote == null ? text : '$quote$text'.trimRight(),
        images: images,
        files: files,
        reply: request ? null : replying,
      ),
    );
  }

  /// Sends what the comment field holds as the change [made] of it, the
  /// field emptied once it went.
  Future<void> _sendOff(
    TrackerChange Function(String text, List<String> images, List<String> files)
    made,
  ) async {
    final text = _comment.text.trim();
    var pasted = _pasted;
    var marked = _marked;
    final attached = _attached;
    final replying = _replying;
    // Off the field as they go: pictures pasted meanwhile wait for the next
    // comment and take nothing away while the helper copies these.
    setState(() {
      _sending = true;
      _tooLarge = false;
      _tooMany = false;
      _unwritten = false;
      _filesTooLarge = const [];
      _tooManyFiles = false;
      _marked = const [];
      _pasted = const [];
      _attached = const [];
    });
    final book = widget.book;
    final project = widget.project;
    final tab = _tab;
    book.sendingDraft(tab, sending: true);
    // Sent before the frames of its remarks are drawn as the words say, it
    // waits for them, the tab shown or not (task 647).
    MarkRefusal? undrawn;
    final words = MarkedWords(text: text, images: pasted, marked: marked);
    if (book.marks case final marks? when words.isStale) {
      final settled = await marks.settle(words);
      for (final old in pasted) {
        if (!settled.words.images.contains(old)) deletePicture(old);
      }
      pasted = settled.words.images;
      marked = settled.words.marked;
      undrawn = settled.refusal;
    }
    final went = undrawn == null && await _change(made(text, pasted, attached));
    book.sendingDraft(tab, sending: false);
    if (!mounted) {
      if (undrawn != null) book.noteRefusal(project, undrawn);
      return _settleLeft(
        went: went,
        text: text,
        pasted: pasted,
        marked: marked,
        attached: attached,
      );
    }
    // Copied by the helper, their files are done with; refused, they wait
    // again with the words, before any pasted meanwhile.
    if (went) pasted.forEach(deletePicture);
    // What the owner sent is shown as a chat shows it: at the bottom.
    if (went) _feed.currentState?.toEnd();
    setState(() {
      _sending = false;
      if (went && identical(_replying, replying)) _replying = null;
      if (undrawn == MarkRefusal.tooLarge) {
        _tooLarge = true;
        _tooLargeAt = _comment.text;
      } else if (undrawn == MarkRefusal.pictures) {
        _tooMany = true;
      } else if (undrawn != null) {
        _unwritten = true;
      }
      if (!went) _marked = [...marked, ..._marked];
      if (!went) _pasted = [...pasted, ..._pasted];
      if (!went) _attached = [...attached, ..._attached];
      // Words typed while it went stay.
      if (went && _comment.text.trim() == text) _comment.clear();
    });
    _keepDraft();
    if (undrawn == null) _drawMarks();
  }

  /// Whether the edit of entry [named] drops none of the pictures the
  /// entry shows; false when the feed has no such entry.
  bool _keepsAllPictures(TrackerEntryName named) {
    final entries = _task?.entries ?? const <TrackerEntry>[];
    if (named.entry < 0 || named.entry >= entries.length) return false;
    return trackerPictureLink
        .allMatches(entries[named.entry].text)
        .every((link) => _kept.contains(link[1]));
  }

  /// Sends the entry edited: its new words, the pictures it keeps and the
  /// ones pasted. With nothing left it is deleted, once asked.
  Future<void> _saveEdit() async {
    final editing = _editing;
    if (editing == null || _sending) return;
    final text = _comment.text.trim();
    final pasted = _pasted;
    final attached = _attached;
    // The request takes its words as typed, none among them: it is not
    // deleted.
    if (editing.entry == trackerRequestEntry) {
      final body = _requestOf(_comment.text);
      if (_requestLocked || _task == null) return;
      // Left as it was, nothing goes, though the request changed elsewhere.
      if (body == _requestOf(_editBase)) return _stopEdit();
      setState(() => _sending = true);
      final tab = _tab;
      final went = await _change(TrackerEdit(ref: widget.ref, body: body));
      bool asSent(String words) => _requestOf(words) == body;
      if (!mounted) {
        if (went) {
          _editLeft(
            tab,
            editing,
            sent: body,
            asSent: (edit) => asSent(edit.text),
          );
        }
        return;
      }
      setState(() => _sending = false);
      if (went && identical(_editing, editing)) {
        asSent(_comment.text) ? _stopEdit() : _editOn(body);
      }
      return;
    }
    if (text.isEmpty && pasted.isEmpty && attached.isEmpty && _kept.isEmpty) {
      if (await _deleteEntry(editing) && mounted) _stopEdit();
      return;
    }
    // Left as it was, nothing goes, as with the request: a session it was
    // sent to is not told to read it again (codex review of task 447, round
    // 2, finding 3).
    if (text == _editBase.trim() &&
        pasted.isEmpty &&
        attached.isEmpty &&
        _keepsAllPictures(editing)) {
      return _stopEdit();
    }
    setState(() => _sending = true);
    final tab = _tab;
    final keep = _kept;
    // Sent again, the entry has the pictures sent now once more: the copies
    // made of them now go with the words they came with.
    bool asSent(
      String words,
      List<String> kept,
      List<String> pictures,
      List<String> files,
    ) =>
        words.trim() == text &&
        listEquals(kept, keep) &&
        listEquals(pictures, pasted) &&
        listEquals(files, attached);
    final went = await _change(
      TrackerEditEntry(
        ref: widget.ref,
        entry: editing.entry,
        at: editing.at,
        author: editing.author,
        text: text,
        keep: keep,
        images: pasted,
        files: attached,
        sent: _isSent(editing),
      ),
    );
    if (!mounted) {
      if (went &&
          _editLeft(
            tab,
            editing,
            sent: text,
            asSent: (edit) =>
                asSent(edit.text, edit.kept, edit.pictures, edit.files),
          )) {
        pasted.forEach(deletePicture);
      }
      return;
    }
    setState(() => _sending = false);
    if (went && identical(_editing, editing)) {
      asSent(_comment.text, _kept, _pictures, _attachedFiles)
          ? _stopEdit()
          : _editOn(text);
    }
  }

  /// A comment that came back after the tab was let go: its draft in the
  /// book takes what the field would have. Gone, its words leave the draft;
  /// refused, its pictures wait there again, before any pasted meanwhile.
  void _settleLeft({
    required bool went,
    required String text,
    required List<String> pasted,
    required List<MarkedPicture> marked,
    required List<String> attached,
  }) {
    final book = widget.book;
    final tab = _tab;
    final draft = book.draft(tab);
    if (went) {
      pasted.forEach(deletePicture);
      if (draft != null && draft.text.trim() == text) {
        // Answered, the entry it answered is no more the draft's.
        book.putDraft(
          tab,
          draft
              .withComment(
                text: '',
                pictures: draft.pictures,
                files: draft.files,
                marked: draft.marked,
              )
              .withMode(edit: draft.edit),
        );
      }
    } else if (pasted.isNotEmpty || attached.isNotEmpty) {
      book.putDraft(
        tab,
        (draft ?? const TrackerDraft()).withComment(
          text: draft?.text ?? text,
          pictures: [...pasted, ...?draft?.pictures],
          files: [...attached, ...?draft?.files],
          base: draft?.base,
          extent: draft?.extent,
          marked: [...marked, ...?draft?.marked],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Unscaled, as the console lays its cells out: a scaled word would
    // leave the grid ([TrackerGrid]).
    // The tab's height bounds what scrolls over the feed ([_quarterOf]).
    return MediaQuery.withNoTextScaling(
      child: LayoutBuilder(
        builder: (context, box) => _view(context, box.maxHeight),
      ),
    );
  }

  /// Why the helper refused the last change, or that a fix of an offer
  /// stays to be made; none while neither.
  String? _problemSaid(AppLocalizations words) =>
      _refused ?? (_fixStays ? words.trackerOffersFixStays : null);

  Widget _view(BuildContext context, double tab) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final inks = _inksOf(context);
    final task = _task;
    final said = _problemSaid(words);
    final problem = said == null
        ? null
        : Text(
            said,
            key: const ValueKey('tracker-task-problem'),
            style: grid.text.copyWith(color: theme.colorScheme.error),
            strutStyle: grid.strut,
          );
    final lead = grid.across(MdFrame.lead);
    if (_where == _Where.nowhere) {
      return _nowhere(context, words, grid, problem, tab);
    }
    if (task == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (problem != null)
            Padding(
              padding: EdgeInsets.only(left: lead),
              child: problem,
            ),
        ],
      );
    }
    final archived = _archivedRow;
    final readOnly = _readOnly;
    final unsent = readOnly
        ? _unsent(
            context,
            words,
            grid,
            archived == null
                ? words.trackerNowhereUnsent
                : words.trackerArchivedUnsent,
            tab,
          )
        : null;
    // The snapshot is lost: its row alone, which can still be deleted. Its
    // folder is empty: nothing is read from it.
    if (task.lost) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _banner(context, words, grid, archived ?? task.row, lost: true),
          ?unsent,
          if (problem != null)
            Padding(
              padding: EdgeInsets.only(left: lead),
              child: problem,
            ),
        ],
      );
    }
    // The heading and the request stay where they are; under them the feed
    // runs from the oldest entry down to the newest, and the comment field
    // stands at the very bottom, as a chat has them: «чат разверни обратно
    // (новые внизу). но заголовок пусть остаётся на месте … поле ввода в
    // самом низу». The feed's whole column is laid out, so that the entry
    // where the tab was read can be found however far up it stands.
    return FileDrop(
      key: const ValueKey('tracker-task-drop'),
      onDrop: (paths) => unawaited(_dropped(paths)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final feed = TrackerFeed(
            key: _feed,
            task: task,
            project: widget.project,
            links: _links,
            pictures: _sizes,
            spot: widget.book.spot(_tab),
            onSpot: (spot) => widget.book.keepSpot(_tab, spot),
            opened: widget.book.opened(_tab),
            onOpened: (key) =>
                setState(() => widget.book.toggleOpened(_tab, key)),
            unfolded: widget.book.unfolded(_tab),
            onUnfolded: (key) =>
                setState(() => widget.book.toggleUnfolded(_tab, key)),
            numbers: switch (widget.book.list(widget.project)) {
              final list? => trackerKnownNumbers(
                list,
                widget.book.archive(widget.project),
                widget.book.directory,
              ).links,
              null => null,
            },
            directory: widget.book.directory,
            onOpenFile: widget.onOpenFile,
            onOpenTask: widget.onOpenTask,
            onOpenChanges: switch (widget.links.taskChanges) {
              final open? when task.item.isTask => (at) => open(
                widget.project,
                task.item.number,
                at: at,
              ),
              _ => null,
            },
            onOpenComment: switch (widget.links.taskChanges) {
              final open? when task.item.isTask => (id) => open(
                widget.project,
                task.item.number,
                comment: id,
              ),
              _ => null,
            },
            onOpenRoutine: (key) => widget.links.trackerItem?.call(
              widget.project,
              TrackerRoutineKey(key),
            ),
            onOpenElsewhere: (project, item) {
              if (widget.book.knowsProject(project)) {
                widget.links.trackerItem?.call(project, item);
              }
            },
            readOnly: readOnly,
            // Not where its field is closed: a number two items go by.
            quoteTo: readOnly || task.item.duplicate
                ? null
                : () => QuotePlace(_quote),
            // The owner decides an open offer under its card (task
            // 167).
            onDecideOffer: readOnly || !_writable
                ? null
                : (offer, decision) => unawaited(
                    _decideOffer(task.item.number, offer, decision),
                  ),
            // A session's edit of a periodic task is decided under its
            // card (task 334).
            onDecideEdit: readOnly || !_writable
                ? null
                : (edit, decision) =>
                      unawaited(_decideEdit(task, edit, decision)),
            decidingOffers: {
              for (final (number, offer) in _decidingOffers)
                if (number == task.item.number) offer,
            },
            // «Accept» under the owner's words the tracker did not
            // count, a task's in its epic's feed too (task 256).
            // A session's question is answered under its card (task
            // 267).
            onAnswerQuestion: readOnly || !_writable
                ? null
                : (question, option, said) => unawaited(
                    _answerQuestion(task.item.number, question, option, said),
                  ),
            answerTyped: (question) =>
                TrackerAnswerTyped.of(widget.book, _tab, question),
            acceptNear: readOnly ? const {} : _acceptNears(task),
            acceptingNear: _acceptingNear,
            typedShown: _typedShown,
            toSession: _toSession(task),
            request: _requestShown(task),
            requestEdits: _writable && !_requestLocked,
            fileRows: task.files.isEmpty
                ? null
                : (columns) => _fileRows(words, task, grid, columns),
            files: task.files.isEmpty
                ? null
                : (context) => _files(context, words, task, grid),
            onReply: _startReply,
            // The request is edited by its words as the file has
            // them, its pictures' links among them: a change of it
            // takes no pictures.
            onEdit: (name, caption, pictures) =>
                name.entry == trackerRequestEntry
                ? _startEdit(
                    name,
                    _requestOf(_requestBodyOf(task)),
                    const [],
                    words.trackerEditingRequest,
                  )
                : _startEdit(name, caption, pictures, words.trackerEditing),
            onDelete: (name) => unawaited(_deleteEntry(name)),
            onRemovePicture: (name, picture, pictures) =>
                unawaited(_removePicture(name, picture, pictures)),
            stages: task.item.isRoutine
                ? null
                : _workflow?.cycleOf(task.item, type: _pressedType),
          );
          final routine = _routineRuns(context, task, tab);
          // The tasks a routine's runs added give way to the feed: they
          // take half the room under the runs at most, and a low window
          // with a long comment keeps its feed (the review of task 439,
          // round 1, finding 1).
          final placed = switch (routine?.tasks) {
            final tasks? => [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, room) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: room.maxHeight / 2,
                        ),
                        child: tasks,
                      ),
                      ?_offersAsked(),
                      Expanded(
                        key: const ValueKey('tracker-feed'),
                        child: feed,
                      ),
                    ],
                  ),
                ),
              ),
            ],
            null => [
              ?_offersAsked(),
              Expanded(key: const ValueKey('tracker-feed'), child: feed),
            ],
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (archived != null)
                _banner(context, words, grid, archived, lost: false),
              ?unsent,
              _heading(context, words, task, inks, tab),
              if (_onTasks(task))
                Expanded(child: _epicTasks(context, task))
              else ...[
                ?routine?.runs,
                ...placed,
                ?_stageLine(context, words, task, grid, inks),
                if (!readOnly)
                  _commentField(
                    context,
                    words,
                    task,
                    grid,
                    inks,
                    tab: constraints.maxHeight,
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// The banner over an archived item's tab: how and when it was closed,
  /// as [row] says, and «Reopen» and «Delete from archive»; for a snapshot
  /// [lost], that it is lost, and «Delete from archive» alone. Once the
  /// item is live again and its task not yet read, the words alone: the
  /// helper would refuse either. A closed release has the words alone too:
  /// it is what it shipped. A band of the Archive block's colour in the
  /// window's face over the heading, the sign of how it was closed first:
  /// «Архивную шапку открывает полоса … шрифтом окна» (the design of task
  /// 261).
  Widget _banner(
    BuildContext context,
    AppLocalizations words,
    TrackerGrid grid,
    TrackerArchiveRow? row, {
    required bool lost,
  }) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final archive = blockPaint(context, CompactBlockKind.trackerArchive);
    final look = TrackerBarLook.of(theme, archive);
    final said = lost || row == null
        ? words.trackerArchivedLost
        : _closedWords(words, row);
    final acts = _where != _Where.live && !(row?.isRelease ?? false);
    final (sign, colour) = lost || row == null
        ? (AgentSign.warning, theme.colorScheme.error)
        : row.status == TrackerStatus.dropped
        ? (AgentSign.cross, sectionHueColour(SectionHue.red, brightness))
        : (AgentSign.tickRing, sectionHueColour(SectionHue.green, brightness));
    Widget word(String key, String said, VoidCallback onTap) =>
        TrackerBarButton(
          key: ValueKey(key),
          tip: said,
          onTap: onTap,
          children: [Text(said, style: look.value)],
        );
    return Container(
      color: panelGround(brightness),
      padding: EdgeInsets.fromLTRB(
        HeldMeasures.inset.left,
        HeldMeasures.inset.top,
        HeldMeasures.inset.right,
        0,
      ),
      child: Container(
        key: const ValueKey('tracker-archived-banner'),
        constraints: const BoxConstraints(minHeight: 24),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: headingBand(theme, look.colour),
          borderRadius: BorderRadius.circular(heldSectionRadius),
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 2,
          children: [
            // Its words wrap in a narrow tab, the sign before the first
            // line.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: trackerBarHeight),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AgentMark(sign, size: 11, color: colour),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      said,
                      // The colour of a grey state on the block's plate
                      // (task 265): the words lie on the band, where the
                      // quiet words' grey reads too faint.
                      style: look.value.copyWith(
                        color: trackerQuietState(theme, look.colour),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (acts) ...[
              const SizedBox(width: 10),
              if (!lost) ...[
                word(
                  'tracker-archived-reopen',
                  words.trackerArchivedReopen,
                  () => unawaited(_reopen()),
                ),
                const SizedBox(width: 4),
              ],
              word(
                'tracker-archived-forget',
                words.trackerArchivedForget,
                () => unawaited(_forget(row)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Whether «Reopen» was pressed and the helper has not answered yet.
  var _reopening = false;

  /// Brings the item back among the open ones, once while it goes: the
  /// tab is a task's again when the list has its number.
  Future<void> _reopen() async {
    if (_reopening) return;
    _reopening = true;
    try {
      await _change(TrackerReopen(ref: widget.ref));
    } finally {
      _reopening = false;
    }
  }

  /// «Archived · done Nov 30»: how [row] was closed, and the day, its month
  /// a word and its year when it is not this one, when its stamp says it:
  /// «сделана 30 нояб.» (the design of task 261).
  static String _closedWords(AppLocalizations words, TrackerArchiveRow row) {
    final state = row.isRelease
        ? 'release'
        : row.isEpic
        ? 'epic'
        : switch (row.status) {
            TrackerStatus.done => 'done',
            TrackerStatus.dropped => 'dropped',
            _ => 'other',
          };
    final moment = trackerArchiveMoment(row.closed);
    if (moment == null) return words.trackerArchivedBannerUndated(state);
    return words.trackerArchivedBanner(
      state,
      formatDayWithYear(words, moment, now: clock.now()),
    );
  }

  /// Asks the owner, then deletes the item from the archive's index; an
  /// epic whose tasks the index holds asks whether they go with it, and
  /// says how many there are.
  Future<void> _forget(TrackerArchiveRow? row) async {
    final words = AppLocalizations.of(context)!;
    final tasks = (row?.isEpic ?? false) ? _archivedTasks() : 0;
    // Null is no delete; else whether the epic's tasks go with it.
    final withTasks = await showAppDialog<bool>(
      dialog: ActOf.itemDelete,
      context: context,
      builder: (context) => AppDialog(
        title: words.trackerArchivedForgetTitle(widget.ref.written),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(words.stopCancel),
          ),
          if (tasks == 0)
            FilledButton(
              key: const Key('tracker-forget-confirm'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(words.trackerDeleteConfirm),
            )
          else ...[
            TextButton(
              key: const Key('tracker-forget-epic-all'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(words.trackerDeleteEpicAll),
            ),
            FilledButton(
              key: const Key('tracker-forget-epic-only'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(words.trackerDeleteEpicOnly),
            ),
          ],
        ],
        children: [
          Text(
            tasks == 0
                ? words.trackerArchivedForgetBody
                : words.trackerArchivedForgetEpicBody(tasks),
          ),
        ],
      ),
    );
    if (withTasks == null || !mounted) return;
    await _change(TrackerForget(ref: widget.ref, withTasks: withTasks));
  }

  /// How many tasks of the archived epic the archive's index holds: as
  /// the book read it, else as the epic's snapshot came with them.
  int _archivedTasks() {
    final rows = widget.book.archive(widget.project)?.rows;
    if (rows == null) return _task?.tasks.length ?? 0;
    return rows.where((row) => row.epic == widget.number).length;
  }

  /// The comment left unsent in the book, its words, pictures and files,
  /// under [said], with «Copy» and «Discard»; null when there is none. A
  /// file is named as it waited under the field, a press opening it. They
  /// scroll, a quarter of [tab] high at most; the words to press stay under
  /// them.
  Widget? _unsent(
    BuildContext context,
    AppLocalizations words,
    TrackerGrid grid,
    String said,
    double tab,
  ) {
    final draft = widget.book.draft(_tab);
    if (draft == null) return null;
    final theme = Theme.of(context);
    final foreground = consoleTheme(theme.brightness).foreground;
    final thumb = WaitingPictures.thumbOf(grid);
    return Padding(
      key: const ValueKey('tracker-unsent'),
      padding: EdgeInsets.only(
        left: grid.across(MdFrame.lead),
        top: grid.cell.height,
        bottom: grid.cell.height,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            said,
            style: grid.text.copyWith(color: theme.colorScheme.error),
            strutStyle: grid.strut,
          ),
          _scrolling(
            _unsentScroll,
            _quarterOf(grid, tab),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (draft.text.isNotEmpty)
                  Text(
                    // A command in it whole where it wraps (task 257).
                    wholeCommands(draft.text),
                    style: grid.text.copyWith(color: foreground),
                    strutStyle: grid.strut,
                  ),
                if (draft.pictures.isNotEmpty)
                  Wrap(
                    spacing: grid.cell.width,
                    runSpacing: grid.cell.height,
                    children: [
                      for (final path in draft.pictures)
                        SizedBox(
                          width: thumb.width,
                          height: thumb.height,
                          child: Image(
                            image: SmallerFileImage(
                              File(path),
                              smaller: _thumbAt(path, thumb),
                            ),
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stack) =>
                                const SizedBox.shrink(),
                          ),
                        ),
                    ],
                  ),
                if (draft.files.isNotEmpty)
                  Wrap(
                    key: const ValueKey('tracker-unsent-files'),
                    spacing: grid.cell.width,
                    children: [
                      for (final (index, path) in draft.files.indexed)
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: ValueKey('tracker-unsent-file-$index'),
                            onTap: () => widget.onOpenFile?.call(path),
                            child: Text(
                              path.split('/').last,
                              style: grid.text.copyWith(
                                color: claudeTheme(theme.brightness).link,
                              ),
                              strutStyle: grid.strut,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TrackerActionWord(
                key: const ValueKey('tracker-unsent-copy'),
                word: words.trackerUnsentCopy,
                onPressed: acted(
                  const Act(OwnerAction.copyPress, what: ActOf.draft),
                  () => unawaited(
                    Clipboard.setData(ClipboardData(text: draft.text)),
                  ),
                ),
              ),
              SizedBox(width: grid.across(2)),
              TrackerActionWord(
                key: const ValueKey('tracker-unsent-discard'),
                word: words.trackerUnsentDiscard,
                onPressed: acted(
                  const Act(OwnerAction.itemNote, what: ActOf.discard),
                  _discardDraft,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The comment left unsent thrown away, its pictures' files with it; the
  /// files waiting with it are let go, not deleted: they are the owner's
  /// own. The tab is read only: no entry is edited ([_keepUnsent]).
  void _discardDraft() {
    final draft = widget.book.draft(_tab);
    final pictures = {..._pictures, ...?draft?.pictures};
    // No pictures and no files first: the words cleared keep an empty
    // draft, which is none.
    setState(() {
      _pictures = const [];
      _marked = const [];
      _attachedFiles = const [];
    });
    _comment.clear();
    widget.book.keepDraft(_tab, text: '', by: this);
    pictures.forEach(deletePicture);
  }

  /// The tab of a number in neither the list nor the archive, both read:
  /// it says so, and why the archive could not be read when it could not;
  /// a comment left unsent stays with «Copy» and «Discard».
  Widget _nowhere(
    BuildContext context,
    AppLocalizations words,
    TrackerGrid grid,
    Widget? problem,
    double tab,
  ) {
    final theme = Theme.of(context);
    final lead = grid.across(MdFrame.lead);
    final quiet = grid.text.copyWith(
      color: timeColour(
        theme.brightness,
        consoleTheme(theme.brightness).foreground,
      ),
    );
    final archive = widget.book.archiveProblem(widget.project);
    return Column(
      key: const ValueKey('tracker-nowhere'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(left: lead, top: grid.cell.height),
          child: Text(
            words.trackerNowhere(widget.number),
            style: quiet,
            strutStyle: grid.strut,
          ),
        ),
        if (archive != null)
          Padding(
            padding: EdgeInsets.only(left: lead),
            child: Text(
              words.trackerArchiveProblem(trackerRefusalReason(words, archive)),
              style: grid.text.copyWith(color: theme.colorScheme.error),
              strutStyle: grid.strut,
            ),
          ),
        if (problem != null)
          Padding(
            padding: EdgeInsets.only(left: lead),
            child: problem,
          ),
        ?_unsent(context, words, grid, words.trackerNowhereUnsent, tab),
      ],
    );
  }

  /// The tab's colours, as the Conversation draws its own: see [_Inks].
  /// History's and its tasks', fixed ([historyPaint], [tasksPaint]); the
  /// task's own title a tracker task's sky ([trackerTaskPaint]), as a
  /// feature's sign: «как задача в шапке Задачи и как значок фичи» (the
  /// owner's task 115, 2026-12-05), while the tasks went green. The line
  /// under the heading its tab's, as the one over it under the tabs: «цвет
  /// таба влияет на обе разделительные полосы (над шапкой и под шапкой)»
  /// (the same task), the colour of the item's block (task 238,
  /// [trackerItemPaint]).
  _Inks _inksOf(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final history = drawerLineColours(brightness, historyPaint);
    final tasks = drawerLineColours(brightness, tasksPaint);
    return (
      owner: history.line,
      session: consoleTheme(brightness).foreground,
      note: historyStepWords(brightness, tasks.words),
      // The palette's sky as is, a feature's sign's (task 126).
      task: heldTaskWords(brightness),
      rule: trackerItemPaint(
        context,
        widget.book,
        trackerTabPath(widget.project, widget.ref),
      ).colour(brightness),
    );
  }

  /// The task's heading, which stays where it is over the feed, as the
  /// top of the Conversation stands over its page, and drawn as it draws
  /// what a session holds (`TrackerBoard`): in the window's face, off the
  /// console's grid, in the colour of the item's block. A task on a plate
  /// ([_taskPlate]), in its epic's section under the epic's band when it is
  /// in one; an epic or a release a section with its band
  /// ([_sectionPage]), an epic's tabs under it ([TrackerEpicTabs]).
  /// «Выбран В · Полоса» (the owner, 2026-12-11 08:53, task 261). The
  /// request and the files stand in the feed, its first entry (the owner's
  /// task 115, 2026-12-05).
  Widget _heading(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    _Inks inks,
    double tab,
  ) {
    final theme = Theme.of(context);
    final item = task.item;
    final paint = trackerItemPaint(
      context,
      widget.book,
      trackerTabPath(widget.project, item.ref),
    );
    final Widget content;
    if (item.isEpic || item.isRelease) {
      content = _sectionPage(context, words, task, paint, tab);
    } else if (item.isRoutine) {
      // A periodic task has no epic, no stages and no status of a task
      // (task 84).
      content = _routinePlate(context, words, task);
    } else if (_epicOf(item) case final epic?) {
      // Under its epic's band, as the Conversation stands a task under its
      // epic's section: with no button of the views, no tasks listed here
      // («На странице задачи полоса эпика над ней без кнопки», the design
      // of task 261).
      final over = trackerItemPaint(
        context,
        widget.book,
        trackerTabPath(widget.project, epic.ref),
      );
      content = HeldSection(
        sectionKey: const ValueKey('tracker-heading-epic'),
        bandKey: const ValueKey('tracker-heading-epic-band'),
        paint: over,
        // By all of the band, its progress too (task 541).
        onBand: () => widget.onOpenTask?.call(epic.number),
        band: _epicOverBand(context, words, epic, over),
        body: [_taskPlate(context, words, task, over, tab)],
      );
    } else {
      content = _taskPlate(context, words, task, null, tab);
    }
    return Column(
      key: const ValueKey('tracker-heading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          color: panelGround(theme.brightness),
          // An epic's tabs stand on the rule.
          padding: item.isEpic
              ? HeldMeasures.inset.copyWith(bottom: 0)
              : HeldMeasures.inset,
          child: item.isEpic
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    content,
                    TrackerEpicTabs(
                      number: item.number,
                      paint: paint,
                      shown: _epicTab ?? TrackerEpicTab.tasks,
                      waits: _waitsHere(task),
                      view: widget.tasksPage.epicViewIn(
                        WindowValues.of(context),
                        item.number,
                      ),
                      onTab: (tab) => _pressEpicTab(task, tab),
                      onView: (view) => widget.onTasksPage?.call(
                        (page) => page.withEpicView(item.number, view),
                      ),
                    ),
                  ],
                )
              : content,
        ),
        SizedBox(
          key: const ValueKey('tracker-heading-rule'),
          height: DrawerLine.thickness,
          child: ColoredBox(color: inks.rule),
        ),
      ],
    );
  }

  /// A plate narrower than this stands its pills over its title, and its
  /// folder's name in less room (the design of task 261).
  static const _narrowPlate = 420.0;

  /// The epic [item] is in, as the list has it, else as the archive's row
  /// does; none for an epic, a release, a task of none.
  TrackerItem? _epicOf(TrackerItem item) {
    final epic = item.epic;
    if (epic == null || item.isEpic || item.isRelease) return null;
    final live = widget.book
        .list(widget.project)
        ?.items
        .where((other) => other.number == epic && other.isEpic)
        .firstOrNull;
    return live ?? widget.book.archived(widget.project, epic)?.toItem();
  }

  /// The cycle the stages of [task] stand in: an archived task's the one
  /// it went by, as its row keeps it, whatever today's workflow says, none
  /// when that is empty (its snapshot did not read, task 82); a live one's
  /// as the workflow says it for the kind shown.
  List<TrackerStageMark>? _cycleOf(TrackerTask task) {
    final cycle = task.archived
        ? task.row?.cycle
        : _workflow?.cycleOf(task.item, type: _pressedType);
    return cycle == null || cycle.isEmpty ? null : cycle;
  }

  /// The stages of [task] as pills, as the Conversation's full view has
  /// them ([TrackerStagePills]), in [paint] on [plate]; why a stage was
  /// skipped over it. They stood on the console's grid till task 261.
  Widget _stagePills(
    TrackerTask task,
    List<TrackerStageMark> cycle,
    SectionPaint paint,
    Color plate,
  ) {
    final item = task.item;
    return KeyedSubtree(
      key: const ValueKey('tracker-task-stages'),
      // The card of the stage under the pointer, from the task read
      // already (task 322).
      child: TrackerStageHover(
        cycle: cycle,
        item: item,
        task: task,
        child: TrackerStagePills(
          cycle: cycle,
          item: item,
          paint: paint,
          plate: plate,
          keyPrefix: 'tracker-stage',
          reasons: task.skipReasons,
          calling: !item.isEpic && !item.isRelease
              ? item.status == TrackerStatus.review &&
                        !trackerAcceptedLast(
                          item,
                          _workflow,
                          heardLive: trackerHeardLive(
                            item,
                            widget.book.sessions,
                          ),
                        ) ||
                    item.limits?.over != null
              : trackerEpicWaits(item),
        ),
      ),
    );
  }

  /// A task's plate: its kind's sign, its number and title, its pills at
  /// the right ([_titleRow]); under them its stages as pills, what it waits
  /// on ([_waitsRow]), and the bar of its properties ([_bar]); the offer to
  /// rename its folder and the errors of its header under the bar. In its
  /// block's colour; in the section of its [epic], a step in, as a task in
  /// its epic stands in the Conversation ([heldPlatePaint]).
  Widget _taskPlate(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    SectionPaint? epic,
    double tab,
  ) {
    final theme = Theme.of(context);
    final item = task.item;
    final depth = epic == null ? 0 : 1;
    final own = trackerItemPaint(
      context,
      widget.book,
      trackerTabPath(widget.project, item.ref),
    );
    final paint = epic != null && own == epic ? epic.nested : own;
    final look = TrackerBarLook.of(theme, paint, depth: depth);
    final ground = heldPlateGround(theme, look.colour, depth);
    final waits = item.status == TrackerStatus.waiting && item.waits.isNotEmpty;
    final cycle = _cycleOf(task);
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < _narrowPlate;
        return Container(
          key: const ValueKey('tracker-heading-plate'),
          padding: const EdgeInsets.fromLTRB(5, 5, 5, 4),
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(heldSectionRadius),
          ),
          foregroundDecoration: heldPlateLine(look.colour, depth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _titleRow(
                context,
                words,
                task,
                look,
                narrow: narrow,
                waits: waits,
              ),
              if (cycle != null) ...[
                const SizedBox(height: 5),
                Padding(
                  padding: const EdgeInsets.only(left: 20),
                  child: _stagePills(task, cycle, paint, ground),
                ),
              ],
              if (item.reviewRun case final run?
                  when TrackerReviewBar.shows(run)) ...[
                const SizedBox(height: 5),
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: _reviewBar(task, run, look),
                ),
              ],
              if (waits) ...[
                const SizedBox(height: 5),
                Padding(
                  padding: const EdgeInsets.only(left: 20),
                  child: _waitsRow(context, words, item, look, paint, depth),
                ),
              ],
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: _bar(
                  context,
                  words,
                  task,
                  look,
                  narrow: narrow,
                  tab: tab,
                ),
              ),
              for (final row in _underBar(context, words, item, look))
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 4),
                  child: row,
                ),
            ],
          ),
        );
      },
    );
  }

  /// A periodic task's plate (task 84): its sign of repetition, number and
  /// title, which the owner edits in place, its pill at the right; under
  /// them its folder and its bar ([TrackerRoutineBar]): the rule, who runs
  /// it, its limit and next time, and the owner's buttons.
  Widget _routinePlate(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
  ) {
    final theme = Theme.of(context);
    final item = task.item;
    final paint = trackerItemPaint(
      context,
      widget.book,
      trackerTabPath(widget.project, item.ref),
    );
    final look = TrackerBarLook.of(theme, paint);
    final ground = heldPlateGround(theme, look.colour, 0);
    final title = trackerPlateType(
      theme,
      15,
    ).copyWith(color: look.loud, fontWeight: FontWeight.w600, height: 1.25);
    final routine = item.routine;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < _narrowPlate;
        return Container(
          key: const ValueKey('tracker-heading-plate'),
          padding: const EdgeInsets.fromLTRB(5, 5, 5, 4),
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(heldSectionRadius),
          ),
          foregroundDecoration: heldPlateLine(look.colour, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  // Its alarm clock in its colour, where a task's header
                  // wears its kind's sign (task 324).
                  trackerHeadingSign(
                    theme,
                    AgentMark(
                      trackerRoutineSign(item.routineKind),
                      key: const ValueKey('tracker-periodic-sign'),
                      size: 11,
                      color: trackerRoutineColour(theme.brightness),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Row(
                      key: const ValueKey('tracker-heading-name'),
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          item.ref.written,
                          style: trackerPlateType(theme, 13).copyWith(
                            color: look.words,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _titleField(
                            words,
                            item,
                            look,
                            title,
                            wraps: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // A session's edit waits for the owner (task 334): a
                  // press takes the feed to its card.
                  if (item.waitingOffers.isNotEmpty && _writable) ...[
                    TrackerOffersPill(
                      key: const ValueKey('tracker-task-offers-pill'),
                      count: item.waitingOffers.length,
                      onPressed: () => _toOffers(item),
                    ),
                    const SizedBox(width: 4),
                  ],
                  ?_routinePill(theme, words, task),
                ],
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: TrackerBarWrap(
                  key: const ValueKey('tracker-task-bar'),
                  children: [
                    _folderButton(words, item, look, narrow: narrow),
                    if (routine != null) ...[
                      trackerBarSeparator(look.quiet),
                      _routineBar(task, routine, look),
                    ],
                  ],
                ),
              ),
              for (final row in _underBar(context, words, item, look))
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 4),
                  child: row,
                ),
            ],
          ),
        );
      },
    );
  }

  /// A periodic task's pill: its state as its row in the panel has it, a
  /// closed one's status; none for one that only waits for its time.
  Widget? _routinePill(
    ThemeData theme,
    AppLocalizations words,
    TrackerTask task,
  ) {
    final routine = task.item.routine;
    if (routine == null) return null;
    final Widget pill;
    switch (routine.status) {
      case RoutineStatus.done || RoutineStatus.dropped:
        pill = TrackerPill.status(
          theme,
          words,
          routine.status == RoutineStatus.done
              ? TrackerStatus.done
              : TrackerStatus.dropped,
          onPlate: true,
        );
      case _:
        final summary = _routineSummary(task);
        if (summary == null) return null;
        final state = routineStateOf(
          widget.book,
          summary,
          clock.now(),
          WindowValues.of(context),
        );
        if (state == RoutineRowState.idle) return null;
        pill = routinePill(theme, words, state);
    }
    return Padding(
      key: const ValueKey('tracker-heading-state'),
      padding: const EdgeInsets.only(left: 8, top: 2),
      child: pill,
    );
  }

  /// What periodic task [task] is at, its run as the snapshot has it.
  RoutineTaskSummary? _routineSummary(TrackerTask task) => task.routineSummary(
    widget.project,
    live: switch (task.item.routineKey) {
      final key? => widget.book.routineLive(widget.project, key),
      null => null,
    },
  );

  /// Till when a routine on events waits out the least between its runs,
  /// which its file does not say (task 383): what came meanwhile runs then.
  String? _routineGapNote(TrackerRoutine routine, RoutineTaskSummary summary) {
    final next = summary.next;
    return next == null ||
            routine.next != null ||
            summary.status != RoutineStatus.open ||
            summary.phase != null
        ? null
        : routineNextWords(
            AppLocalizations.of(context)!,
            next,
            now: clock.now(),
          );
  }

  /// The bar of periodic task [task]: its buttons while the tab takes
  /// changes and the task is not closed; Run now while no run goes, Pause
  /// while it is open and none goes, Resume while it is paused or its
  /// condition came, Allow while its command was changed past the window;
  /// the pause of its run while its command can stand, the going on while
  /// it does (task 152). A routine of one run has New time while no run
  /// goes, and no Resume once stopped: it needs a moment (task 393).
  Widget _routineBar(
    TrackerTask task,
    TrackerRoutine routine,
    TrackerBarLook look,
  ) {
    final key = task.item.routineKey ?? '';
    final status = routine.status;
    final changes = _writable && !status.isClosed;
    final open = changes && status == RoutineStatus.open;
    final idle = open && routine.run == null;
    final once = routine.once;
    // One run by hand has no time: nothing of it to pause, to let go on or
    // to move (task 522).
    final manual = routine.kind == RoutineKind.manual;
    // Run now runs a paused or stopped one once too (task 393).
    final still = changes && routine.run == null;
    // A run waiting for the owner to be away has not begun: it may be run
    // now (task 152).
    final awaiting = open && routine.phase == RoutinePhase.away;
    final summary = _routineSummary(task);
    final run = changes && (summary?.running ?? false) ? summary?.run : null;
    final stands = summary?.paused;
    // One that waits for a place alone has nothing to let go; it may be kept
    // from going on.
    final kept = stands != null && stands.by.isNotEmpty;
    return TrackerRoutineBar(
      routine: routine,
      runNote: summary == null
          ? null
          : routineRunNote(AppLocalizations.of(context)!, summary) ??
                _routineGapNote(routine, summary),
      onPauseRun: run != null && !kept && (summary?.pausable ?? false)
          ? () => unawaited(_pauseRoutineRun(key, run, paused: true))
          : null,
      onGoOnRun: run != null && kept
          ? () => unawaited(_pauseRoutineRun(key, run, paused: false))
          : null,
      look: look,
      commandChanged: task.commandChanged,
      onSettings: changes ? () => unawaited(_routineSettings(task)) : null,
      // A run going on sets the next run as it ends.
      onNextOnce: idle && !once && !manual
          ? () => unawaited(_routineNext(task))
          : null,
      onOnceAt: still && once ? () => unawaited(_routineOnceAt(task)) : null,
      onRunNow: (still || awaiting) && !task.commandChanged
          ? () => unawaited(_runRoutineNow(key))
          : null,
      onPause: open && !manual
          ? () => unawaited(_change(TrackerRoutinePause(key: key)))
          : null,
      onResume:
          changes &&
              !manual &&
              (status == RoutineStatus.paused ||
                  status == RoutineStatus.stopped && !once)
          ? () => unawaited(_change(TrackerRoutineResume(key: key)))
          : null,
      onAllow: changes ? () => unawaited(_allowRoutine(task, routine)) : null,
      onClose: changes
          ? (closed) => unawaited(
              _change(TrackerRoutineClose(key: key, status: closed)),
            )
          : null,
    );
  }

  /// Allow of periodic task [task]: its settings saved as they are, after
  /// the owner read its script when it has one.
  Future<void> _allowRoutine(TrackerTask task, TrackerRoutine routine) async {
    final settings = RoutineSettingsDraft.of(routine);
    final allowing = await _allowScript(task, settings);
    if (allowing == null || !mounted) return;
    await _change(
      TrackerRoutineSettings(
        key: task.item.routineKey ?? '',
        settings: settings,
        scriptPrint: allowing.print,
      ),
    );
  }

  /// The script of periodic task [task] the owner allows with [settings]:
  /// its print, after they read it when it waits for their Allow; one
  /// already allowed goes as it is. Null print: there is none to allow,
  /// or a runner that runs none. Null: they cancelled.
  Future<({String? print})?> _allowScript(
    TrackerTask task,
    RoutineSettingsDraft settings,
  ) async {
    final script = task.script;
    if (script == null || settings.runner == RoutineRunner.agent) {
      return (print: null);
    }
    // The helper says whether the script as the tab read it is allowed:
    // the owner read it then, and its print goes back as it was.
    if (!task.commandChanged) return (print: task.scriptPrint);
    final allowed = await trackerAskAllowScript(
      context,
      command: settings.command ?? '',
      place: settings.place ?? RoutinePlace.background,
      script: script,
    );
    return allowed ? (print: task.scriptPrint) : null;
  }

  /// The runs of a periodic task over its feed ([TrackerRoutineRuns]), on
  /// the heading's ground, and the tasks they added ([_routineTasks]),
  /// which the tab places to give way to its feed; none for any other
  /// item.
  ({Widget runs, Widget? tasks})? _routineRuns(
    BuildContext context,
    TrackerTask task,
    double tab,
  ) {
    final routine = task.item.routine;
    if (routine == null) return null;
    final theme = Theme.of(context);
    final paint = trackerItemPaint(
      context,
      widget.book,
      trackerTabPath(widget.project, task.item.ref),
    );
    final look = TrackerBarLook.of(theme, paint);
    final sessions = widget.book.sessions;
    final summary = _routineSummary(task);
    final runs = TrackerRoutineRuns(
      runs: task.runs,
      count: routine.runs,
      going:
          routine.phase != null &&
          routine.phase != RoutinePhase.waiting &&
          routine.phase != RoutinePhase.away,
      stands: summary?.paused != null,
      troubles: summary == null || summary.status != RoutineStatus.open
          ? const []
          : routineTroubles(AppLocalizations.of(context)!, summary),
      kind: routine.kind,
      style: trackerPlateType(theme, 12).copyWith(color: look.loud),
      quiet: look.quiet,
      onOpenLog: widget.onOpenFile,
      consoleOf: sessions == null
          ? null
          : (session) {
              if (!sessions.live(session)) return null;
              final row = sessions.rowId(session);
              return row == null
                  ? null
                  : acted(
                      Act(OwnerAction.sessionOpen, row: row),
                      () => sessions.open(row),
                    );
            },
    );
    final tasks = _routineTasks(task, paint, look, tab);
    final ground = panelGround(theme.brightness);
    return (
      runs: Container(
        color: ground,
        padding: HeldMeasures.inset.copyWith(
          top: 4,
          bottom: tasks == null ? 6 : 0,
        ),
        child: runs,
      ),
      tasks: tasks == null
          ? null
          : Container(
              color: ground,
              padding: HeldMeasures.inset.copyWith(top: 6, bottom: 6),
              child: tasks,
            ),
    );
  }

  /// The tasks the runs of periodic task [task] added, under its runs
  /// (task 439): as an epic's in its view of a line, the closed ones as
  /// chips, then the open ones as plates of a line, each by number; a
  /// press opens the task's tab. A few lines high at most, and no more
  /// than a quarter of the [tab] ([_quarterOf]), the rest scrolled: in a
  /// low window the runs, the tasks and a long comment pushed the feed
  /// past the tab's bottom (the review of its design, finding 1). None
  /// when its runs added none.
  Widget? _routineTasks(
    TrackerTask task,
    SectionPaint paint,
    TrackerBarLook look,
    double tab,
  ) {
    final key = task.item.routineKey;
    if (key == null) return null;
    final words = AppLocalizations.of(context)!;
    final list = widget.book.list(widget.project);
    final closed = <ClosedTask>[];
    final open = <HeldKeyed>[];
    final seen = <int>{};
    final now = clock.now();
    // When the run that added [item] began, before its title in its tip:
    // «в описании задачи не хватает времени запуска», «не надо "запуск".
    // пусть только время и поставь его в начале, до текста» (the owner on
    // its trial). The run whose
    // time holds the moment it was made, of those the tab has; else that
    // moment, which falls within its run.
    String? ran(TrackerItem item) {
      final made = DateTime.tryParse(item.created ?? '');
      if (made == null) return null;
      // The run going on, whose start the routine holds, when it was made
      // since; else an ended one, never a run missed, whose line ends when
      // the run catching up begins (the review of task 439, round 1,
      // finding 2).
      final going = task.item.routine?.runStarted;
      final run = going != null && !made.isBefore(going)
          ? going
          : task.runs
                .where(
                  (run) =>
                      run.outcome != RoutineOutcome.missed &&
                      !made.isBefore(run.started) &&
                      !made.isAfter(run.ended.add(const Duration(minutes: 1))),
                )
                .lastOrNull
                ?.started;
      return formatTimeNear(words, run ?? made, now: now);
    }

    ClosedTask closedOf(TrackerItem item) {
      final task = _closedOf(item);
      final said = ran(item);
      return said == null
          ? task
          : (
              project: task.project,
              number: task.number,
              done: task.done,
              title: '$said · ${task.title}',
              open: task.open,
            );
    }

    for (final item in list?.tasksOfRoutine(key) ?? const <TrackerItem>[]) {
      seen.add(item.number);
      if (trackerIsClosedItem(item)) {
        closed.add(closedOf(item));
      } else if (_heldOf(words, item.number, said: ran(item))
          case final held?) {
        open.add((task: held, stages: _stagesKey(item.number)));
      }
    }
    for (final row
        in widget.book.archive(widget.project)?.rows ??
            const <TrackerArchiveRow>[]) {
      if (row.isEpic || row.isRelease || row.routineOrigin != key) continue;
      if (seen.add(row.number)) closed.add(closedOf(row.toItem()));
    }
    if (closed.isEmpty && open.isEmpty) return null;
    closed.sort((a, b) => a.number.compareTo(b.number));
    open.sort((a, b) => a.task.number.compareTo(b.task.number));
    final theme = Theme.of(context);
    final style = trackerPlateType(theme, 12).copyWith(color: look.quiet);
    final lineHeight = (style.fontSize ?? 12) * (style.height ?? 1.4) + 4;
    return Column(
      key: const ValueKey('tracker-periodic-tasks'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          words.trackerRoutineTasks(closed.length + open.length),
          style: style.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Flexible(
          child: _scrolling(
            _routineTasksScroll,
            math.min(
              lineHeight * _routineTaskLines,
              _quarterOf(TrackerGrid.of(ConsoleFont.of(context)), tab),
            ),
            Wrap(
              spacing: HeldMeasures.gap,
              runSpacing: HeldMeasures.gap,
              children: [
                for (final each in closed)
                  HeldClosedChip(
                    each,
                    tint: look.colour,
                    chipKey: ValueKey('tracker-archived-task-${each.number}'),
                  ),
                for (final keyed in open) HeldLinePlate(keyed, on: paint),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// How many lines of runs high the tasks of a periodic task stand at
  /// most ([_routineTasks]).
  static const _routineTaskLines = 4;

  /// The settings' dialog of periodic task [task]; what the owner saved
  /// goes as its change.
  Future<void> _routineSettings(TrackerTask task) async {
    final routine = task.item.routine;
    if (routine == null) return;
    final settings = await trackerAskRoutineSettings(
      context,
      routine,
      choices: widget.book.routineChoices(widget.project),
    );
    if (settings == null || !mounted) return;
    // Settings that keep a script waiting for Allow show it first: a save
    // allows only the script the owner read.
    final allowing = await _allowScript(task, settings);
    if (!mounted) return;
    await _change(
      TrackerRoutineSettings(
        key: task.item.routineKey ?? '',
        settings: settings,
        scriptPrint: allowing?.print,
      ),
    );
  }

  /// The dialog of periodic task [task]'s next run once.
  Future<void> _routineNext(TrackerTask task) async {
    final routine = task.item.routine;
    if (routine == null) return;
    final next = await trackerAskRoutineNext(context, next: routine.next);
    if (next == null || !mounted) return;
    await _change(
      TrackerRoutineNextOnce(
        key: task.item.routineKey ?? '',
        next: next.next,
        reason: next.reason,
      ),
    );
  }

  /// New time of routine of one run [task] (task 393): its moment asked in
  /// a calendar and a clock, then the rule of one run at it. The moment is
  /// the Mac's, as the dialog judged it passed or not by the Mac's clock:
  /// it goes with no zone, the helper's (the review of task 393).
  Future<void> _routineOnceAt(TrackerTask task) async {
    final routine = task.item.routine;
    if (routine == null) return;
    final rule = await trackerAskOnceAt(context, rule: routine.rule);
    if (rule == null || !mounted) return;
    await _change(
      TrackerRoutineOnceAt(key: task.item.routineKey ?? '', rule: rule),
    );
  }

  /// The owner's Run now of periodic task [number]: a refusal is said in
  /// the tab as a change's is.
  /// The bar of the review the app runs of [task] (task 390): its log
  /// opens as a file, its Stop and Try again go to the helper, a refusal
  /// said in the tab. An archived task's only shows.
  Widget _reviewBar(
    TrackerTask task,
    TrackerReviewRun run,
    TrackerBarLook look,
  ) {
    final number = task.item.number;
    final open = widget.onOpenFile;
    final log = task.reviewLog;
    final presses = !task.archived;
    return TrackerReviewBar(
      run: run,
      look: look,
      onLog: log != null && open != null ? () => open(log) : null,
      onStop: presses
          ? () => unawaited(
              _pressed(() => widget.book.stopReview(widget.project, number)),
            )
          : null,
      onAgain: presses
          ? () => unawaited(
              _pressed(() => widget.book.reviewAgain(widget.project, number)),
            )
          : null,
    );
  }

  Future<void> _runRoutineNow(String key) =>
      _pressed(() => widget.book.runRoutine(widget.project, key));

  /// The owner's pause of run [run] of routine [key], or its going on: a
  /// refusal is said in the tab.
  Future<void> _pauseRoutineRun(
    String key,
    String run, {
    required bool paused,
  }) => _pressed(
    () => widget.book.pauseRoutineRun(widget.project, key, run, paused: paused),
  );

  Future<void> _pressed(Future<void> Function() ask) async {
    try {
      await ask();
    } on Object catch (error) {
      if (mounted) setState(() => _refused = trackerRefusalSaid(_words, error));
      return;
    }
    if (mounted && _refused != null) setState(() => _refused = null);
  }

  /// The first line of a task's plate: its kind's sign, its number bold in
  /// its block's words, its title, which the owner edits in place, 15 and
  /// semi-bold; the pills of its open offers and its state at the right,
  /// on no more than [HeldMeasures.stateShare] of the line, or in a line of
  /// their own over the title on a [narrow] plate. A task that [waits] has
  /// its pill say so with no numbers: the row under it names them.
  Widget _titleRow(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerBarLook look, {
    required bool narrow,
    required bool waits,
  }) {
    final theme = Theme.of(context);
    final item = task.item;
    final title = trackerPlateType(
      theme,
      15,
    ).copyWith(color: look.loud, fontWeight: FontWeight.w600, height: 1.25);
    final named = Row(
      key: const ValueKey('tracker-heading-name'),
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '#${item.number}',
          style: trackerPlateType(
            theme,
            13,
          ).copyWith(color: look.words, fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _afterFields(
            words,
            item,
            look.words,
            _titleField(words, item, look, title, wraps: true),
          ),
        ),
      ],
    );
    // A task's mark is the sign of its kind (task 82), turning as its kind
    // is chosen, at once (task 160).
    final sign = trackerHeadingSign(
      theme,
      TrackerTypeSign(
        type: _pressedType ?? item.type,
        workflow: widget.book.list(widget.project)?.workflow,
        keyPrefix: 'tracker-task-type',
        size: 11,
        cell: trackerHeadingSignCell,
      ),
    );
    final pills = _pills(theme, words, task, waits: waits, tint: look.colour);
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerRight, child: pills),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              sign,
              const SizedBox(width: 4),
              Expanded(child: named),
            ],
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The sign on the title's first line, by its baseline; the pills
          // keep to the top.
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                sign,
                const SizedBox(width: 4),
                Expanded(child: named),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * HeldMeasures.stateShare,
              ),
              child: pills,
            ),
          ),
        ],
      ),
    );
  }

  /// The pills at the right of a title: its open offers, which wait for
  /// the owner, a press taking the feed to the first (task 167); then its
  /// state, whose menu sets it ([_status]).
  Widget _pills(
    ThemeData theme,
    AppLocalizations words,
    TrackerTask task, {
    bool waits = false,
    Color? tint,
  }) {
    final item = task.item;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (item.waitingOffers.isNotEmpty && _writable)
          TrackerOffersPill(
            key: const ValueKey('tracker-task-offers-pill'),
            count: trackerToDecide(
              item,
              _workflow,
              heardLive: trackerHeardLive(item, widget.book.sessions),
            ),
            onPressed: () => _toOffers(item),
          ),
        KeyedSubtree(
          key: const ValueKey('tracker-heading-state'),
          child: _status(theme, words, task, namesWaits: !waits, tint: tint),
        ),
      ],
    );
  }

  /// The [title] of [item] with its important fields before it, after its
  /// number, in the number's colour [colour], as on its tab: «мне нужно тоже
  /// самое и внутри вкладок, на плашках задач» (the owner, 2026-12-28, task
  /// 599). They have no more than [_fieldsShare] of the room the two share,
  /// what the number, the state and the progress leave them, so that the
  /// title keeps its own in a narrow heading (the review of task 599, finding
  /// 2); cut, they are whole in a tooltip and in the bar under the heading.
  /// Laid out one way with fields and without, or the first one filled while
  /// the owner edits the title would build its field anew and lose its undo
  /// (the second review of task 599).
  Widget _afterFields(
    AppLocalizations words,
    TrackerItem item,
    Color colour,
    Widget title,
  ) => LayoutBuilder(
    builder: (context, room) => Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        if (trackerItemFieldWords(words, _workflow, item)
            case final fields?) ...[
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room.maxWidth * _fieldsShare),
            child: TrackerFieldLinks(
              onAddress: _openAddress,
              closed: item.closed != null,
              builder: (linked) => CutLine(
                TextSpan(children: heldFields(fields, linked)),
                textKey: const ValueKey('tracker-heading-fields'),
                style: trackerPlateType(
                  Theme.of(context),
                  13,
                ).copyWith(color: colour),
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(child: title),
      ],
    ),
  );

  static const _fieldsShare = 0.4;

  /// Opens the page a number of a field names (task 602).
  void _openAddress(Uri address) => unawaited(_links.open('$address'));

  /// The field of [item]'s title, in [style], with no frame: a task's
  /// [wraps] under itself; an epic's and a release's stand in a band, one
  /// line. A release named by its number alone has its name there, which
  /// it takes as a title while it is open (the final review of releases,
  /// finding 1).
  Widget _titleField(
    AppLocalizations words,
    TrackerItem item,
    TrackerBarLook look,
    TextStyle style, {
    required bool wraps,
  }) {
    final hint = style.copyWith(color: look.quiet);
    if (item.isRelease && !_titlesRelease) {
      return Text(
        trackerReleaseName(words, item),
        key: const ValueKey('tracker-release-name'),
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    return trackerPlateField(
      key: ValueKey(
        item.isRelease ? 'tracker-release-title' : 'tracker-task-title',
      ),
      controller: _title,
      focusNode: _titleFocus,
      readOnly: !_writable,
      style: style,
      hint: item.isRelease
          ? trackerReleaseName(words, item)
          : words.trackerTitleHint,
      hintStyle: hint,
      cursor: look.loud,
      wraps: wraps,
      onSubmitted: (_) => unawaited(_sendTitle()),
    );
  }

  /// «Waits on» and a plate of the line for each task a waiting task waits
  /// on, as the Conversation draws a task in a line: its number and its
  /// stage now, or its state where it has none, a step deeper than the
  /// task's plate at [depth], in [paint]'s colours; one closed since as a
  /// chip of a task closed. A press opens its tab, by its number alone
  /// once neither the list nor the archive has it (task 135). «"Ждёт" —
  /// плашки задач в виде "В строку" Беседы» (the owner's word on the
  /// design of task 261).
  Widget _waitsRow(
    BuildContext context,
    AppLocalizations words,
    TrackerItem item,
    TrackerBarLook look,
    SectionPaint paint,
    int depth,
  ) {
    final theme = Theme.of(context);
    return Row(
      key: const ValueKey('tracker-task-waits'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 19,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AgentMark(AgentSign.hourglass, size: 11, color: look.quiet),
              const SizedBox(width: 3),
              Text(
                words.trackerWaitsOn,
                style: trackerPlateType(
                  theme,
                  trackerBarValueSize,
                ).copyWith(color: look.quiet),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Wrap(
            spacing: HeldMeasures.gap,
            runSpacing: HeldMeasures.gap,
            children: [
              for (final number in item.waits)
                _itemPlate(
                  words,
                  number,
                  look,
                  on: paint,
                  depth: depth + 1,
                  key: ValueKey('tracker-task-waits-$number'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Task [number] of the project as a plate of the line, standing on what
  /// [on] paints [depth] sections in: open, its number and stage now
  /// ([HeldLinePlate]); closed, in the list or the archive, a chip of a task
  /// closed ([HeldClosedChip]); its number alone, framed, while neither has
  /// it. A press opens its tab.
  Widget _itemPlate(
    AppLocalizations words,
    int number,
    TrackerBarLook look, {
    required SectionPaint on,
    required int depth,
    required Key key,
  }) {
    final list = widget.book.list(widget.project);
    final live = list?.items
        .where((other) => other.number == number && !other.isEpic)
        .firstOrNull;
    if (live != null && !trackerIsClosedItem(live)) {
      if (_heldOf(words, number) case final held?) {
        return KeyedSubtree(
          key: key,
          child: HeldLinePlate(
            (task: held, stages: _stagesKey(number)),
            on: on,
            depth: depth,
          ),
        );
      }
    }
    final row = widget.book.archived(widget.project, number);
    final closed = live ?? row?.toItem();
    if (closed != null) {
      return HeldClosedChip(_closedOf(closed), tint: look.colour, chipKey: key);
    }
    // Framed as a plate of the line [depth] sections in, the line over it
    // as theirs, so that it is as high; its number in the plate's quiet
    // words: no block says its colour.
    return Tooltip(
      message: '#$number',
      child: SelectionContainer.disabled(
        child: heldOpening(
          () => widget.onOpenTask?.call(number),
          Container(
            key: key,
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: tintedOutline(look.colour)),
              borderRadius: heldPlateCorners(depth),
            ),
            child: Text(
              '#$number',
              maxLines: 1,
              softWrap: false,
              style: heldTitleStyle(Theme.of(context))
                  .copyWith(color: look.quiet, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
    );
  }

  /// A task closed, [item], as the Conversation's chip draws it.
  ClosedTask _closedOf(TrackerItem item) => (
    project: widget.project,
    number: item.number,
    done: item.status == TrackerStatus.done,
    title: item.title,
    open: () => widget.onOpenTask?.call(item.number),
  );

  /// Task [number] of the project as the Conversation holds it
  /// ([trackerTabHeld]): a press opens its tab. None before the list has
  /// it.
  HeldTask? _heldOf(AppLocalizations words, int number, {String? said}) {
    final held = trackerTabHeld(
      words,
      widget.book,
      trackerTabPath(widget.project, TrackerNumber(number)),
    );
    if (held == null) return null;
    return (
      kind: held.kind,
      type: held.type,
      workflow: held.workflow,
      routine: held.routine,
      routineKind: held.routineKind,
      number: held.number,
      ref: held.ref,
      fields: held.fields,
      title: said == null ? held.title : '$said · ${held.title}',
      state: held.state,
      pill: held.pill,
      lineState: held.lineState,
      calling: held.calling,
      plainWork: held.plainWork,
      block: held.block,
      open: () => widget.onOpenTask?.call(number),
      onAddress: _openAddress,
      stages: held.stages,
      progress: held.progress,
    );
  }

  /// The key the stages of task [number] are read under on its plate: kept
  /// while the tab is, so that a turn of the view does not read the task
  /// again (`HeldKeyed`).
  GlobalKey _stagesKey(int number) => _heldStages[number] ??= GlobalKey();
  final _heldStages = <int, GlobalKey>{};

  /// The bar of properties along the bottom of a plate (task 261): the
  /// folder, the tags, a task's kind, epic, release and «found in», the
  /// mode, in groups a thin line apart that wrap whole, and the buttons of
  /// its card at the right. Each a sign and its value, the value in the
  /// tip, a press opening the same menu or field as before; an archived
  /// item or another's only shows them, with no empty epic or release.
  Widget _bar(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerBarLook look, {
    required bool narrow,
    required double tab,
  }) {
    final item = task.item;
    final closed = task.archived || trackerIsClosedItem(item);
    final ofTask = !item.isEpic && !item.isRelease;
    final groups = <Widget>[
      _folderButton(words, item, look, narrow: narrow),
      if (ofTask) ?_tagsGroup(words, item, look, narrow: narrow),
      if (ofTask) _propertiesGroup(context, words, item, look, narrow: narrow),
      if (!item.isRelease)
        ?_fieldsGroup(context, item, look, narrow: narrow, tab: tab),
      // A release works in no mode: its quiet word «Mode: with me» said
      // nothing one could change.
      if (!closed && _writable && !item.isRelease)
        ?_modeGroup(words, item, look),
      if (ofTask) ?_changesButton(words, task, look),
      ?_wordsButton(words, task, look),
    ];
    return Row(
      key: const ValueKey('tracker-task-bar'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TrackerBarWrap(
            children: [
              for (final (i, group) in groups.indexed) ...[
                if (i > 0) trackerBarSeparator(look.quiet),
                group,
              ],
            ],
          ),
        ),
        // The buttons of its card, but the one that opens this page, which
        // the window's cards of the session's project hand it
        // (`TrackerCardsOf.pageButtons`, the owner's task 115). Made in the
        // theme of a card on the plate ([trackerCardTheme]), as its card
        // in the panel draws them: their signs in the plate's quiet colour,
        // not the theme's grey (task 265).
        Theme(
          data: trackerCardTheme(Theme.of(context), look.colour),
          child: Builder(
            builder: (context) {
              final buttons =
                  TrackerCardsScope.of(context)
                      ?.pageButtons(context, widget.project, widget.number) ??
                  const <Widget>[];
              if (buttons.isEmpty) return const SizedBox.shrink();
              return Row(
                key: const ValueKey('tracker-heading-work'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final button in buttons)
                    SizedBox(
                      height: trackerBarHeight,
                      child: OverflowBox(
                        fit: OverflowBoxFit.deferToChild,
                        minHeight: 0,
                        maxHeight: rowActionHeight,
                        child: button,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// The folder on the bar: its sign and its name, its number fixed and
  /// quiet before the rest, which the owner edits in place: «выведи
  /// название папки и сделай сразу возможность редактирования» (the owner,
  /// 2026-11-28). A press on the name opens a field framed in the block's
  /// words ([_openFolder]), keyed `tracker-task-folder`; the button with
  /// the name is `tracker-task-folder-button`, the name
  /// `tracker-task-folder-name`.
  Widget _folderButton(
    AppLocalizations words,
    TrackerItem item,
    TrackerBarLook look, {
    required bool narrow,
  }) {
    // A routine's folder is its key, its address: it shows, `@check-mail`,
    // and takes no rename (task 426, «Вкладка»).
    if (item.routineKey case final key?) {
      return TrackerBarButton(
        key: const ValueKey('tracker-task-folder-button'),
        tip: words.trackerBarFolderShown(item.folder),
        onTap: null,
        children: [
          AgentMark(AgentSign.folder, size: 12, color: look.quiet),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: narrow ? 130 : 200),
            child: Text(
              '@$key',
              key: const ValueKey('tracker-task-folder-name'),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: look.value.copyWith(color: look.quiet),
            ),
          ),
        ],
      );
    }
    // A task the tab does not change has no field of its folder: its name
    // only shows (the review of task 261, finding 2).
    final editing = _writable && _folderEditing;
    final number = Text(
      '${item.number}-',
      style: look.value.copyWith(color: look.quiet),
    );
    if (editing) {
      final field = trackerPlateField(
        key: const ValueKey('tracker-task-folder'),
        controller: _folder,
        focusNode: _folderFocus,
        style: look.value.copyWith(color: look.loud),
        hint: words.trackerFolderHint,
        hintStyle: look.value.copyWith(color: look.quiet),
        cursor: look.loud,
        onSubmitted: (name) => unawaited(_rename(name)),
      );
      return Container(
        width: narrow ? 160 : 220,
        height: trackerBarHeight,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(
          color: look.field,
          border: Border.all(color: look.words),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            number,
            Expanded(child: field),
          ],
        ),
      );
    }
    // The name follows the field's words: a rename sets them before the
    // task read next brings its folder.
    return ListenableBuilder(
      listenable: _folder,
      builder: (context, _) {
        final name = _named(item.number, _folder.text);
        return TrackerBarButton(
          key: const ValueKey('tracker-task-folder-button'),
          tip: _writable
              ? words.trackerBarFolder(name)
              : words.trackerBarFolderShown(name),
          onTap: _writable ? _openFolder : null,
          children: [
            AgentMark(AgentSign.folder, size: 12, color: look.quiet),
            const SizedBox(width: 4),
            number,
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: narrow ? 130 : 200),
              child: Text(
                _folder.text,
                key: const ValueKey('tracker-task-folder-name'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: look.value.copyWith(color: look.quiet),
              ),
            ),
          ],
        );
      },
    );
  }

  /// A task's tags on the bar after its sign, each a word whose press
  /// narrows the panel to the tasks of it ([TrackerBook.showTag]), framed in
  /// the accent while it does; «+» after them opens the field of the tags
  /// in their place ([_openTags]). None for a task with none that the tab
  /// does not change.
  Widget? _tagsGroup(
    AppLocalizations words,
    TrackerItem item,
    TrackerBarLook look, {
    required bool narrow,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    if (_tagging) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: narrow ? 160 : 220,
            height: trackerBarHeight,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: look.field,
              border: Border.all(color: look.words),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: trackerPlateField(
                key: const ValueKey('tracker-task-tags'),
                controller: _tags,
                focusNode: _tagsFocus,
                style: look.value,
                hint: words.trackerTagsHint,
                hintStyle: look.value.copyWith(color: look.quiet),
                cursor: look.loud,
                onSubmitted: (text) => unawaited(_sendTags(text)),
              ),
            ),
          ),
        ],
      );
    }
    if (item.tags.isEmpty && !_writable) return null;
    final shown = {for (final tag in _tagsShown) tag.toLowerCase()};
    // Two lines of the bar at most, a tag no wider than its folder's name:
    // twenty tags of forty characters took the whole of a tab's heading,
    // the feed left at no height (codex's review of task 30, 2026-11-30).
    // The owner reads them all in the field. «+» stands after the lines
    // they clip, in reach however many there are (review of task 242).
    return Row(
      key: const ValueKey('tracker-task-tag-line'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxHeight: 2 * trackerBarHeight + 2,
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 2,
              clipBehavior: Clip.hardEdge,
              children: [
                AgentMark(AgentSign.tag, size: 11, color: look.quiet),
                const SizedBox(width: 2),
                for (final tag in item.tags)
                  Builder(
                    builder: (context) {
                      final on = shown.contains(tag.toLowerCase());
                      return Tooltip(
                        message: words.trackerBarTag,
                        child: PlainPress(
                          act: const Act(
                            OwnerAction.trackerView,
                            what: ActOf.filterTag,
                          ),
                          onPressed: () => widget.book.pressTag(
                            widget.project,
                            tag,
                            shelf: _tagShelf(),
                          ),
                          child: Container(
                            height: trackerBarHeight,
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: on
                                ? BoxDecoration(
                                    border: Border.all(color: accent),
                                    borderRadius: BorderRadius.circular(4),
                                  )
                                : null,
                            // As wide as its word: centred in the full width, it
                            // would take the line.
                            child: Center(
                              widthFactor: 1,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: narrow ? 130 : 200,
                                ),
                                child: Text(
                                  tag,
                                  key: ValueKey('tracker-task-tag-$tag'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: look.value.copyWith(
                                    color: on ? accent : look.loud,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        if (_writable)
          TrackerBarButton(
            key: const ValueKey('tracker-task-tags-edit'),
            tip: item.tags.isEmpty
                ? words.trackerBarTagsAdd
                : words.trackerBarTagsEdit,
            onTap: _openTags,
            children: [AgentMark(AgentSign.plus, size: 10, color: look.quiet)],
          ),
      ],
    );
  }

  /// The fields of the task's type, or of an epic (task 492), on the bar
  /// after its kind (task 425,
  /// the design's «Карточка и вкладка»), in the order the type declares
  /// them, each a [TrackerBarField]: an empty one its sign and «+» while the
  /// tab takes changes, left out on a tab that only shows. None for a type
  /// of no fields, a routine's, or none to show. A tab that only shows
  /// gives a value with links whole, over several lines, so its fields
  /// stand no higher than a quarter of [tab] and scroll in it, and the
  /// feed keeps its place under them (the review of task 492, finding 5).
  Widget? _fieldsGroup(
    BuildContext context,
    TrackerItem item,
    TrackerBarLook look, {
    required bool narrow,
    required double tab,
  }) {
    if (item.isRoutine) return null;
    final workflow = widget.book.list(widget.project)?.workflow;
    final writable = _writable;
    final shown = <Widget>[
      for (final field
          in (item.isEpic
                  ? workflow?.epicFields
                  : workflow?.fieldsOf(item.type)) ??
              const <TrackerTypeFieldDecl>[])
        if (_fieldReading(field, item) case final reading
            when reading != null || writable)
          TrackerBarField(
            key: ValueKey('tracker-task-field-part-${field.key}'),
            field: field,
            reading: reading,
            look: look,
            narrow: narrow,
            onSet: writable
                ? (value) => unawaited(_setField(field, value))
                : null,
            onWords: writable
                ? (text, opened) => unawaited(
                    _setField(field, text, seen: true, opened: opened),
                  )
                : null,
            onAddress: _openAddress,
            closed: item.closed != null,
          ),
    ];
    if (shown.isEmpty) return null;
    final fields = Wrap(
      key: const ValueKey('tracker-task-fields'),
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 2,
      children: shown,
    );
    if (writable) return fields;
    return _scrolling(
      _fieldsScroll,
      _quarterOf(TrackerGrid.of(ConsoleFont.of(context)), tab),
      fields,
    );
  }

  /// The values of [item]'s fields as the window last read them: the
  /// list's, which the answer of a change carries before the task is read
  /// again, or the task's own for one the list has not (an archived one);
  /// with none of its own, those of its archive row: a helper of before
  /// the review of task 425 (finding 1) gave a closed task's in the row
  /// alone.
  Map<String, String> _fieldValuesOf(TrackerItem item) {
    final listed = widget.book
        .list(widget.project)
        ?.items
        .where(
          (other) => other.number == item.number && other.isEpic == item.isEpic,
        )
        .firstOrNull;
    if (listed != null) return listed.fields;
    if (item.fields.isNotEmpty) return item.fields;
    return _archivedRow?.fields ?? const {};
  }

  /// The value of [field] of [item] the tab shows: the one an edit of it
  /// on its way sends ([_fieldsSent]), else the one read.
  TrackerFieldReading? _fieldReading(
    TrackerTypeFieldDecl field,
    TrackerItem item,
  ) {
    if (_fieldsSent.containsKey(field.key)) {
      return switch (_fieldsSent[field.key]) {
        final List<Object?> keys => TrackerFieldChosen([
          for (final key in keys) '$key',
        ]),
        final String text => trackerFieldReading(field, text),
        _ => null,
      };
    }
    final raw = _fieldValuesOf(item)[field.key];
    return raw == null ? null : trackerFieldReading(field, raw);
  }

  /// [field]'s value of [item] as an edit expects it, the helper's form of
  /// it: the value of an edit of it on its way, which the list does not
  /// have yet (the plan's «Уточнения», «expected окна»: a second tick while
  /// the first goes expects the first's set, review focus 1); else the
  /// one read, a value that does not do as written.
  Object? _fieldExpected(TrackerTypeFieldDecl field, TrackerItem item) {
    if (_fieldsSent.containsKey(field.key)) return _fieldsSent[field.key];
    final raw = _fieldValuesOf(item)[field.key];
    return switch (raw == null ? null : trackerFieldReading(field, raw)) {
      null => null,
      TrackerFieldDay() => raw!.trim(),
      TrackerFieldChosen(:final keys) =>
        field.kind == TrackerFieldKind.choices ? keys : keys.first,
      TrackerFieldText(:final text) => text,
      TrackerFieldBad(:final raw) => raw,
    };
  }

  /// Sets [field] of the task to [value], shown at once
  /// ([_fieldsSent]) and expected over the value the tab showed; the same
  /// value again sends nothing. A text's edit, [seen], expects the words
  /// its field [opened] with, none for an empty one, unless an edit of it
  /// is on its way: a session's value the list brought while the owner
  /// typed is refused, not written over (review of task 425, finding 2).
  /// Once no edit of it is on its way the tab shows the list's again: the
  /// one the answer carried, or, refused, the one the task has, the refusal
  /// said under the bar.
  Future<void> _setField(
    TrackerTypeFieldDecl field,
    Object? value, {
    bool seen = false,
    String? opened,
  }) async {
    final item = _task?.item;
    if (item == null || !_writable) return;
    final key = field.key;
    final expected = seen && !_fieldsSent.containsKey(key)
        ? opened
        : _fieldExpected(field, item);
    if (_sameFieldValue(value, expected)) return;
    setState(() {
      _fieldsSent[key] = value;
      _fieldsGoing.update(key, (going) => going + 1, ifAbsent: () => 1);
    });
    await _change(
      TrackerSetFields(
        number: widget.number,
        fields: {key: value},
        expected: {key: expected},
      ),
    );
    final going = _fieldsGoing.update(key, (going) => going - 1);
    if (going > 0) return;
    _fieldsGoing.remove(key);
    _fieldsSent.remove(key);
    if (mounted) setState(() {});
  }

  static bool _sameFieldValue(Object? a, Object? b) => switch ((a, b)) {
    (final List<Object?> a, final List<Object?> b) => listEquals(a, b),
    _ => a == b,
  };

  /// A task's kind, epic, release and «found in» on the bar, together: they
  /// wrap to the next line as one, and wrap among themselves only when the
  /// line is too narrow for them all. Each opens its menu while the tab
  /// takes changes; else shows what is set, none of an empty one.
  Widget _propertiesGroup(
    BuildContext context,
    AppLocalizations words,
    TrackerItem item,
    TrackerBarLook look, {
    required bool narrow,
  }) {
    final list = widget.book.list(widget.project);
    final closed = trackerIsClosedItem(item);
    final epic = item.epic;
    final epicColour = epic == null
        ? null
        : trackerItemPaint(
            context,
            widget.book,
            trackerTabPath(widget.project, TrackerNumber(epic)),
          ).words(Theme.of(context).brightness);
    final Widget? epicButton;
    if (!closed && _writable && list != null) {
      epicButton = TrackerEpicChoice(
        epic: epic,
        epics: trackerOpenEpics(list),
        keyPrefix: 'tracker-tab',
        bar: look,
        epicColour: epicColour,
        onChoose: (epic) =>
            unawaited(_change(TrackerPlace(number: item.number, epic: epic))),
      );
    } else if (epic != null) {
      final shown = _epicOf(item);
      epicButton = trackerBarEpicButton(
        key: const ValueKey('tracker-tab-epic'),
        look: look,
        epic: epic,
        epicColour: epicColour,
        tip: words.trackerBarEpic(
          shown == null ? '#$epic' : '#$epic ${shown.title}',
        ),
      );
    } else {
      epicButton = null;
    }
    final releases = list == null
        ? null
        : TrackerTaskReleases.of(list, widget.book.archive(widget.project));
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        KeyedSubtree(
          key: const ValueKey('tracker-tab-type-line'),
          child: TrackerTypeMenu(
            type: _pressedType ?? item.type,
            workflow: list?.workflow,
            keyPrefix: 'tracker-tab',
            bar: look,
            onChoose: _writable ? (type) => unawaited(_setType(type)) : null,
            look: _writable && list != null
                ? TrackerTypeAccess.of(widget.book, widget.project)
                : null,
          ),
        ),
        if (epicButton != null)
          KeyedSubtree(
            key: const ValueKey('tracker-tab-epic-line'),
            child: epicButton,
          ),
        if (releases != null && releases.on)
          KeyedSubtree(
            key: const ValueKey('tracker-tab-releases'),
            child: TrackerTaskReleaseButtons(
              task: item,
              releases: releases,
              onChange: (change) => unawaited(_change(change)),
              onNewRelease: () => unawaited(_newRelease()),
              keyPrefix: 'tracker-tab',
              bar: look,
              readOnly: !_releasesWritable,
              foundInReadOnly: !_writable,
              narrow: narrow,
            ),
          ),
      ],
    );
  }

  /// The tab of what the task changed (task 452).
  Widget? _changesButton(
    AppLocalizations words,
    TrackerTask task,
    TrackerBarLook look,
  ) {
    final open = widget.links.taskChanges;
    final number = widget.ref.number;
    if (open == null || number == null || task.item.isRoutine) return null;
    // No session took it: there is nothing it could have changed.
    final taken = task.entries.any(
      (entry) =>
          entry.author == 'note' && entry.text.trim().startsWith('taken by '),
    );
    if (!taken) return null;
    return TrackerBarButton(
      key: const ValueKey('tracker-changes'),
      tip: words.changesButtonTip,
      onTap: acted(
        Act(OwnerAction.itemOpen, what: ActOf.changes, item: number),
        () => open(widget.project, number),
      ),
      children: [
        Text(
          words.changesButton,
          style: look.value.copyWith(color: look.quiet),
        ),
      ],
    );
  }

  /// The button that shows the owner's words to the session's console among
  /// the feed's entries, with their number; none for an item with none (task
  /// 447). An epic's tasks have no feed: there it opens the conversation with
  /// the words in it.
  Widget? _wordsButton(
    AppLocalizations words,
    TrackerTask task,
    TrackerBarLook look,
  ) {
    final count = task.entries.where((entry) => entry.typed).length;
    if (count == 0) return null;
    final noFeed = task.item.isEpic && _epicTab != TrackerEpicTab.talk;
    final shown = _typedShown && !noFeed;
    return TrackerBarButton(
      key: const ValueKey('tracker-owner-words'),
      tip: shown ? words.trackerWordsHideTip : words.trackerWordsShowTip,
      lit: shown,
      onTap: acted(
        Act(OwnerAction.trackerView, what: ActOf.words, on: !shown),
        () {
          setState(() => widget.book.showWords(_tab, shown: !shown));
          if (noFeed) _pressEpicTab(task, TrackerEpicTab.talk);
        },
      ),
      children: [
        Text(
          words.trackerOwnerWords(count),
          style: look.value.copyWith(color: look.quiet),
        ),
      ],
    );
  }

  /// The mode on the bar of an open item the tab changes: two segments
  /// that set it ([TrackerModeChoice]); a task of an epic works in its
  /// epic's, a quiet sign alone with it in the tip. «у закрытой задачи
  /// (выполнена, снята, в архиве) строку режима не показывать» (task 160).
  Widget? _modeGroup(
    AppLocalizations words,
    TrackerItem item,
    TrackerBarLook look,
  ) {
    final Widget mode;
    if (!item.isEpic && !item.isRelease && item.epic != null) {
      final epic = _epicOf(item);
      final of = epic?.mode ?? item.mode;
      mode = Tooltip(
        key: const ValueKey('tracker-tab-mode'),
        message: words.trackerBarEpicMode(of.name),
        child: SizedBox(
          width: trackerBarHeight,
          height: trackerBarHeight,
          child: Center(
            child: AgentMark(
              of == TrackerMode.auto ? AgentSign.robot : AgentSign.person,
              size: 11,
              color: look.quiet,
            ),
          ),
        ),
      );
    } else {
      mode = TrackerModeChoice(
        mode: item.mode,
        keyPrefix: 'tracker-tab',
        bar: look,
        onChoose: _setsMode(item)
            ? (mode) => unawaited(
                _change(TrackerSetMode(number: item.number, mode: mode)),
              )
            : null,
      );
    }
    return Row(
      key: const ValueKey('tracker-heading-mode'),
      mainAxisSize: MainAxisSize.min,
      children: [mode],
    );
  }

  /// Whether the tab sets [item]'s mode: an open task outside an epic, as
  /// its card's ⋯ did (a task of an epic works in the epic's), or an open
  /// epic; neither one two folders carry or whose header does not read.
  bool _setsMode(TrackerItem item) =>
      _writable &&
      !item.isRelease &&
      !item.duplicate &&
      !item.headerBroken &&
      !trackerIsClosedItem(item) &&
      (item.isEpic || item.epic == null);

  /// Under the bar: the offer to rename the folder to the title's slug,
  /// right under the folder it renames (the owner's task 125), «Rename»
  /// and «Keep» after it; why the helper refused the last change, or that
  /// a fix stays to be made ([_problemSaid]), with ⓘ; then the errors of
  /// the header, each with its sign. In red and the window's face, as the
  /// mock has «ниже ошибка шапки красной строкой со значком» (the design of
  /// task 261): the refusal stood in the grid's words under the plate.
  List<Widget> _underBar(
    BuildContext context,
    AppLocalizations words,
    TrackerItem item,
    TrackerBarLook look,
  ) {
    final error = Theme.of(context).colorScheme.error;
    Widget flag(String said, {IconData sign = Icons.error_outline, Key? key}) =>
        Row(
          children: [
            Icon(sign, size: 13, color: error),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                said,
                key: key,
                style: look.value.copyWith(color: error),
              ),
            ),
          ],
        );
    final problem = _problemSaid(words);
    return [
      if (_offer case final offer?
          when !_readOnly && offer != trackerSlugOf(item.folder))
        Row(
          key: const ValueKey('tracker-rename-offer'),
          children: [
            Flexible(
              child: Text(
                words.trackerFolderOffer(
                  _named(item.number, _folderHeld),
                  _named(item.number, offer),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: look.value.copyWith(color: look.quiet),
              ),
            ),
            const SizedBox(width: 8),
            TrackerBarButton(
              key: const ValueKey('tracker-rename-offer-rename'),
              tip: words.trackerActionRename,
              onTap: () => unawaited(_rename(offer)),
              children: [
                Text(
                  words.trackerActionRename,
                  style: look.value.copyWith(color: look.words),
                ),
              ],
            ),
            const SizedBox(width: 4),
            TrackerBarButton(
              key: const ValueKey('tracker-rename-offer-keep'),
              tip: words.trackerActionKeep,
              onTap: () => setState(() => _offer = null),
              children: [Text(words.trackerActionKeep, style: look.value)],
            ),
          ],
        ),
      if (problem != null)
        flag(
          problem,
          sign: Icons.info_outline,
          key: const ValueKey('tracker-task-problem'),
        ),
      if (item.duplicate) flag(words.trackerTwoFolders),
      if (item.headerBroken) flag(words.trackerHeaderBroken),
    ];
  }

  /// The band of the epic a task is in, over the task's plate, a press on
  /// which opens it: its number and title, and its progress, as the
  /// Conversation's section of an epic has them.
  Widget _epicOverBand(
    BuildContext context,
    AppLocalizations words,
    TrackerItem epic,
    SectionPaint paint,
  ) {
    final theme = Theme.of(context);
    final colours = heldSectionColours(theme, paint);
    final style = trackerPlateType(theme, HeldMeasures.bandTitleSize);
    final progress = widget.book.list(widget.project)?.epicCount(epic.number);
    final fields = trackerItemFieldWords(words, _workflow, epic);
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: TrackerFieldLinks(
              onAddress: _openAddress,
              closed: epic.closed != null,
              builder: (linked) => Text.rich(
                TextSpan(
                  children: [
                    // The epic's peak, as its band over the Conversation
                    // has it (task 245).
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: AgentMark(
                          AgentSign.peak,
                          key: const ValueKey('tracker-heading-epic-sign'),
                          size: 11,
                          color: colours.words,
                        ),
                      ),
                    ),
                    TextSpan(
                      text: '#${epic.number}  ',
                      style: style.copyWith(
                        color: colours.words,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (fields != null)
                      TextSpan(
                        style: style.copyWith(color: colours.words),
                        children: [
                          ...heldFields(fields, linked),
                          const TextSpan(text: '  '),
                        ],
                      ),
                    TextSpan(
                      text: epic.title,
                      style: style.copyWith(color: colours.words),
                    ),
                  ],
                ),
                key: const ValueKey('tracker-heading-epic-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        if (progress != null && progress.total > 0) ...[
          const SizedBox(width: 8),
          ...heldProgress(
            theme,
            epic.number,
            progress,
            ground: colours.ground,
            words: colours.words,
          ),
        ],
      ],
    );
  }

  /// An epic's or a release's heading: its section, as the Conversation
  /// draws one, its band 30 high with its number, its title edited in
  /// place, its pills and an epic's progress; under the band its stages and
  /// its bar, then a release's tasks ([_releaseTasks]). An epic's stand on
  /// their own tab ([_epicTasks]).
  Widget _sectionPage(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    SectionPaint paint,
    double tab,
  ) {
    final theme = Theme.of(context);
    final item = task.item;
    final colours = heldSectionColours(theme, paint);
    final look = TrackerBarLook.of(theme, paint);
    final cycle = _cycleOf(task);
    final progress = item.isEpic
        ? widget.book.list(widget.project)?.epicCount(item.number)
        : null;
    final title = trackerPlateType(
      theme,
      15,
    ).copyWith(color: colours.words, fontWeight: FontWeight.w600);
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    return LayoutBuilder(
      builder: (context, constraints) => HeldSection(
        sectionKey: const ValueKey('tracker-heading-section'),
        bandKey: const ValueKey('tracker-heading-band'),
        paint: paint,
        bandHeight: 30,
        bandPadding: const EdgeInsets.only(left: 6, right: 4),
        band: Row(
          children: [
            Expanded(
              child: Row(
                key: const ValueKey('tracker-heading-name'),
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  // An epic's peak before its number, as on its band over
                  // the Conversation (task 245); a release has none.
                  if (item.isEpic) ...[
                    // A line of the number's style high, the peak in its
                    // middle, as the band over a task's tab stands it.
                    Text.rich(
                      TextSpan(
                        children: [
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: AgentMark(
                              AgentSign.peak,
                              key: const ValueKey('tracker-heading-sign'),
                              size: 11,
                              color: colours.words,
                            ),
                          ),
                        ],
                      ),
                      style: trackerPlateType(theme, 13),
                    ),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    '#${item.number}',
                    style: trackerPlateType(theme, 13).copyWith(
                      color: colours.words,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _afterFields(
                      words,
                      item,
                      colours.words,
                      _titleField(words, item, look, title, wraps: false),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * HeldMeasures.stateShare,
              ),
              child: _pills(theme, words, task, tint: colours.colour),
            ),
            if (progress != null && progress.total > 0) ...[
              const SizedBox(width: 8),
              ...heldProgress(
                theme,
                item.number,
                progress,
                ground: colours.ground,
                words: colours.words,
              ),
            ],
          ],
        ),
        body: [
          if (cycle != null) _stagePills(task, cycle, paint, colours.ground),
          _bar(
            context,
            words,
            task,
            look,
            narrow: constraints.maxWidth < _narrowPlate,
            tab: tab,
          ),
          ..._underBar(context, words, item, look),
          if (item.isRelease)
            ?_releaseTasks(context, words, task, grid, tab, look),
        ],
      ),
    );
  }

  /// The tasks of the epic shown, on their tab: as the tab «In progress» of
  /// the project's page has them ([TrackerEpicTasks]).
  Widget _epicTasks(BuildContext context, TrackerTask task) {
    final epic = widget.book.list(widget.project)?.itemOf(widget.ref);
    return ColoredBox(
      color: panelGround(Theme.of(context).brightness),
      child: TrackerEpicTasks(
        book: widget.book,
        project: widget.project,
        epic: epic ?? task.item,
        archived: task.archived ? task.tasks : null,
        paint: trackerItemPaint(context, widget.book, _tab),
        page: widget.tasksPage,
        onPage: (change) => widget.onTasksPage?.call(change),
        onOpen: (number) => widget.onOpenTask?.call(number),
        onAddress: _openAddress,
        steps: widget.steps,
      ),
    );
  }

  /// A folder's name: its number, and [slug] after a dash when it has one.
  static String _named(int number, String slug) =>
      slug.isEmpty ? '$number' : '$number-$slug';

  /// The folder's files, all of them, each a link with a × after it that
  /// deletes it, after the words that say so, a cell apart: «хочу видеть
  /// все файлы в шапке» (the owner, 2026-12-01, task 43). A picture the
  /// request or a comment shows has no ×: the helper refuses to delete it
  /// on its own, and the comment's × takes it away. They stand in the feed
  /// under the request: «полоску с файлами размести под ней» (the owner's
  /// task 115, 2026-12-05).
  Widget _files(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerGrid grid,
  ) {
    final shown = _shownFiles(task);
    final theme = Theme.of(context);
    final label = grid.text.copyWith(
      color: timeColour(
        theme.brightness,
        consoleTheme(theme.brightness).foreground,
      ),
    );
    // As History draws a link, in Claude Code's blue with no line under
    // it: «файлы в шапке показывай, как в беседе. тем же цветом, без
    // подчёркивания» (the owner, 2026-11-29).
    final link = grid.text.copyWith(color: claudeTheme(theme.brightness).link);
    return Wrap(
      key: const ValueKey('tracker-files'),
      spacing: grid.cell.width,
      children: [
        Text(words.trackerFiles, style: label, strutStyle: grid.strut),
        for (final file in task.files)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // A long name wraps and leaves its × in the window
              // (codex review 2026-11-30, finding 8).
              Flexible(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    key: ValueKey('tracker-file-$file'),
                    onTap: () =>
                        widget.onOpenFile?.call('${task.folder}/$file'),
                    child: Text(file, style: link, strutStyle: grid.strut),
                  ),
                ),
              ),
              if (_writable && !shown.contains(file) && _takesName(file))
                Tooltip(
                  message: words.trackerDeleteFile,
                  child: PlainPress(
                    key: ValueKey('tracker-file-delete-$file'),
                    // Asked about first, and the tracker's book writes it down.
                    act: null,
                    onPressed: () => unawaited(_deleteFile(file)),
                    child: Text(' ×', style: label, strutStyle: grid.strut),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  /// The pictures the request or a comment shows, by name. A reply's quote
  /// draws no picture: one only a quote links is shown nowhere, and gets
  /// its × (codex review 2026-11-30, finding 11).
  static Set<String> _shownFiles(TrackerTask task) => {
    for (final entry in task.entries)
      // An edit of the request draws its lines as words, the pictures
      // they name too (codex review of task 155, finding 3).
      if (entry.author != 'note' || trackerRequestEdit(entry.text) == null)
        for (final match in trackerPictureLink.allMatches(
          entry.author == 'note'
              ? entry.text
              : trackerSplitQuote(entry.text).rest,
        ))
          match[1]!,
    for (final match in trackerPictureLink.allMatches(task.body)) match[1]!,
  };

  /// How many lines [_files] takes [columns] cells wide: its words and each
  /// file's name with its ×, a cell apart, as [Wrap] lays them out, a name
  /// wider than the line wrapping in lines of its own, as wide as the line
  /// less its ×: laid out as its [Text] is, not counted by its cells, a name
  /// broken at its hyphens taking more lines (codex review of task 115,
  /// finding 4).
  int _fileRows(
    AppLocalizations words,
    TrackerTask task,
    TrackerGrid grid,
    int columns,
  ) {
    if (task.files.isEmpty) return 0;
    final shown = _shownFiles(task);
    final across = math.max(1, columns);
    var rows = 1;
    var at = trackerCellsOf(words.trackerFiles);
    for (final file in task.files) {
      final cross = _writable && !shown.contains(file) && _takesName(file)
          ? 2
          : 0;
      final cells = trackerCellsOf(file) + cross;
      if (cells > across) {
        final name = TextPainter(
          text: TextSpan(text: file, style: grid.text),
          strutStyle: grid.strut,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: grid.across(math.max(1, across - cross)));
        rows += (at > 0 ? 1 : 0) + name.computeLineMetrics().length - 1;
        name.dispose();
        at = across;
      } else if (at > 0 && at + 1 + cells > across) {
        rows++;
        at = cells;
      } else {
        at += (at > 0 ? 1 : 0) + cells;
      }
    }
    return rows;
  }

  /// The tasks of the release shown, `#12 Title` each, a link that opens
  /// the task's tab, a quarter of [tab] high at most. An open release's as
  /// the list and the archive's rows have them ([trackerReleaseComposition];
  /// its live tasks alone while the archive is read), each with its pill
  /// and stage and, while the tab takes changes and releases are on,
  /// «Take out of the release» and «To release ▾»; a closed release's as
  /// its `## Composition` says it shipped them, links alone. None when it
  /// has none.
  Widget? _releaseTasks(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerGrid grid,
    double tab,
    TrackerBarLook look,
  ) {
    final theme = Theme.of(context);
    final item = task.item;
    final list = widget.book.list(widget.project);
    final closed = task.archived || item.closed != null;
    final List<TrackerReleaseTask> tasks;
    if (closed) {
      tasks = trackerShippedComposition(task.body) ?? const [];
    } else if (list == null) {
      tasks = const [];
    } else {
      tasks =
          trackerReleaseComposition(
            list,
            item.number,
            widget.book.archive(widget.project),
          ) ??
          [
            for (final live in list.tasksOfRelease(item.number))
              (number: live.number, title: live.title),
          ];
    }
    if (tasks.isEmpty) return null;
    final live = <int, TrackerItem>{
      if (!closed && list != null)
        for (final task in list.tasksOfRelease(item.number)) task.number: task,
    };
    final presses =
        !closed &&
        _writable &&
        list != null &&
        (list.workflow?.releasesOn ?? false);
    final others = [
      if (presses)
        for (final release in list.releases())
          if (release.number != item.number) release,
    ];
    // The other releases each task is in (task 420), by name.
    final archive = widget.book.archive(widget.project);
    final named = list == null ? null : TrackerTaskReleases.of(list, archive);
    final rows = {for (final row in archive?.rows ?? const []) row.number: row};
    String? alsoIn(int number) {
      final releases =
          live[number]?.releases ?? rows[number]?.releases ?? const <int>[];
      final other = [
        for (final release in releases)
          if (release != item.number) release,
      ];
      if (other.isEmpty || named == null) return null;
      return words.trackerReleaseAlsoIn(
        [for (final release in other) named.nameOf(words, release)].join(', '),
      );
    }

    // Task 265: on the release's plate, in its quiet colour.
    final label = grid.text.copyWith(color: look.quiet);
    final link = grid.text.copyWith(color: claudeTheme(theme.brightness).link);
    final gap = SizedBox(width: grid.across(2));
    // Its title, what the other releases say, its pill and its presses on one
    // line; the last two under it where the console's font is too large for
    // the line to hold them (task 564).
    Widget row(TrackerReleaseTask member, {required bool narrow}) {
      final number = member.number;
      final shown = live[number];
      final status = shown?.status;
      final said = [
        Flexible(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => widget.onOpenTask?.call(number),
              child: Text(
                '#$number ${member.title}',
                key: ValueKey('tracker-release-task-$number'),
                style: link,
                strutStyle: grid.strut,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        if (alsoIn(number) case final also?) ...[
          gap,
          // Shrinks with the title, so the presses stay whole.
          Flexible(
            child: Text(
              also,
              key: ValueKey('tracker-release-also-$number'),
              style: label,
              strutStyle: grid.strut,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ];
      final acts = [
        if (shown != null && status != null)
          TrackerPill.status(
            theme,
            words,
            status,
            key: ValueKey('tracker-release-pill-$number'),
            tint: look.colour,
            stage: trackerStageName(shown, _workflow),
            waits: shown.waits,
            accepted: trackerAcceptedLast(
              shown,
              _workflow,
              heardLive: trackerHeardLive(shown, widget.book.sessions),
            ),
          ),
        if (presses) ...[
          TrackerActionWord(
            key: ValueKey('tracker-release-take-out-$number'),
            word: words.trackerReleaseTakeOut,
            quiet: look.quiet,
            loud: look.loud,
            onPressed: () => unawaited(
              _change(
                TrackerMoveToRelease(
                  number: number,
                  release: null,
                  from: item.number,
                ),
              ),
            ),
          ),
          if (others.isNotEmpty)
            MenuAnchor(
              style: panelMenuStyle(theme),
              menuChildren: WindowSized.all([
                for (final release in others)
                  MenuItemButton(
                    key: ValueKey(
                      'tracker-release-move-$number-to-${release.number}',
                    ),
                    style: panelMenuItemStyle(theme),
                    onPressed: () => unawaited(
                      _change(
                        TrackerMoveToRelease(
                          number: number,
                          release: release.number,
                          from: item.number,
                        ),
                      ),
                    ),
                    child: Text(trackerReleaseName(words, release)),
                  ),
              ]),
              builder: (context, menu, _) => TrackerActionWord(
                key: ValueKey('tracker-release-move-$number'),
                word: words.trackerReleaseMoveTo,
                quiet: look.quiet,
                loud: look.loud,
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              ),
            ),
        ],
      ];
      if (narrow && acts.isNotEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: said),
            Padding(
              padding: EdgeInsets.only(left: grid.across(2)),
              child: Wrap(spacing: grid.across(2), children: acts),
            ),
          ],
        );
      }
      return Row(
        children: [
          ...said,
          for (final act in acts) ...[gap, act],
        ],
      );
    }

    return Padding(
      key: const ValueKey('tracker-release-tasks'),
      padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(words.trackerReleaseTasks, style: label, strutStyle: grid.strut),
          _scrolling(
            _releaseTasksScroll,
            _quarterOf(grid, tab),
            LayoutBuilder(
              builder: (context, room) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final member in tasks)
                    row(member, narrow: room.maxWidth < grid.across(56)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Asks the owner, then deletes entry [named] of the task's feed with the
  /// pictures only it showed; whether it went.
  Future<bool> _deleteEntry(TrackerEntryName named) async {
    if (_readOnly) return false;
    // A note that a session put a file still there deletes the file, and
    // the file takes its notes along.
    if (_putFileOf(named) case final file?) return _deleteFile(file);
    final words = AppLocalizations.of(context)!;
    final deletes = await _confirm(
      title: words.trackerDeleteCommentTitle,
      body: words.trackerDeleteCommentBody,
    );
    if (!deletes || !mounted) return false;
    return _change(
      TrackerDeleteEntry(
        ref: widget.ref,
        entry: named.entry,
        at: named.at,
        author: named.author,
      ),
    );
  }

  /// Whether the helper takes [name] in a deletion: one line of printable
  /// characters, at most 256 bytes, as `HelperRouteDecoding` checks it; a
  /// name it refuses gets no × (codex review 2026-11-30, finding 13).
  static bool _takesName(String name) =>
      utf8.encode(name).length <= 256 && !_unprintable.hasMatch(name);

  static final _unprintable = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');

  /// The file entry [named] says a session put, when it is such a note and
  /// the file is still in the folder.
  String? _putFileOf(TrackerEntryName named) {
    final task = _task;
    if (task == null || named.author != 'note') return null;
    if (named.entry >= task.entries.length) return null;
    final put = trackerPutFile(task.entries[named.entry].text);
    return put != null && task.files.contains(put.file) ? put.file : null;
  }

  /// Asks the owner, then deletes file [name] of the task's folder, its name
  /// in the heading and the notes of the feed that say a session put it:
  /// «а как удалить файл из задачи?» (the owner, 2026-11-30); whether it
  /// went.
  Future<bool> _deleteFile(String name) async {
    if (_readOnly) return false;
    final words = AppLocalizations.of(context)!;
    // Every tracker keeps its history now: the file stays in it.
    final deletes = await _confirm(
      title: words.trackerDeleteFileTitle(name),
      body: words.trackerDeleteFileBodyKept,
    );
    if (!deletes || !mounted) return false;
    return _change(TrackerDeleteFile(ref: widget.ref, name: name));
  }

  /// Asks the owner, then takes picture [name] out of entry [named], which
  /// shows [pictures]; a picture a session put is its file, deleted.
  Future<void> _removePicture(
    TrackerEntryName named,
    String name,
    List<String> pictures,
  ) async {
    if (_readOnly) return;
    // Only the picture of a note that a session put this file: another
    // note's is not a file to delete (codex review 2026-11-30, finding 9).
    if (named.author == 'note') {
      if (_putFileOf(named) == name) await _deleteFile(name);
      return;
    }
    final words = AppLocalizations.of(context)!;
    final removes = await _confirm(
      title: words.trackerRemoveImageTitle,
      body: words.trackerRemoveImageBody,
    );
    if (!removes || !mounted) return;
    await _change(
      TrackerEditEntry(
        ref: widget.ref,
        entry: named.entry,
        at: named.at,
        author: named.author,
        keep: [
          for (final picture in pictures)
            if (picture != name) picture,
        ],
        sent: _isSent(named),
      ),
    );
  }

  /// Whether the session is to hear that entry [named] changed: one that
  /// waits for its answer ([TrackerEntry.sent]), or one it answered while
  /// the owner was changing it ([TrackerEntry.typed], which the feed lets
  /// nobody change), sent to it again.
  bool _isSent(TrackerEntryName named) {
    final entries = _task?.entries ?? const <TrackerEntry>[];
    if (named.entry < 0 || named.entry >= entries.length) return false;
    final entry = entries[named.entry];
    return (entry.sent || entry.typed) &&
        entry.at == named.at &&
        entry.author == named.author;
  }

  /// Whether the owner says yes to [title]: «Delete» or «Cancel».
  Future<bool> _confirm({required String title, required String body}) async {
    final words = AppLocalizations.of(context)!;
    final yes = await showAppDialog<bool>(
      dialog: ActOf.itemConfirm,
      context: context,
      builder: (context) => AppDialog(
        title: title,
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopCancel),
          ),
          FilledButton(
            key: const Key('tracker-entry-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.trackerDeleteCommentConfirm),
          ),
        ],
        children: [Text(body)],
      ),
    );
    return yes ?? false;
  }

  /// [said], which holds [sign] where it names a writer, with the sign in
  /// [ink], as the feed draws it before an entry: in its text form.
  static InlineSpan _signed(String said, String sign, TextStyle ink) {
    final at = said.indexOf(sign);
    if (at < 0) return TextSpan(text: said);
    return TextSpan(
      children: [
        TextSpan(text: said.substring(0, at)),
        TextSpan(text: sign, style: ink),
        TextSpan(text: said.substring(at + sign.length)),
      ],
    );
  }

  /// The line over the field while it edits an entry or answers one: a
  /// stripe in the column of signs, as a quote has, what it does and the
  /// entry's first line, and a × that lets it go, as Escape does. An entry
  /// answered is named by its writer's sign, in its colour, as a quote
  /// names it.
  Widget _fieldBar(
    BuildContext context,
    AppLocalizations words,
    TrackerGrid grid,
    _Inks inks,
  ) {
    final brightness = Theme.of(context).brightness;
    final accent = consoleAccent(brightness);
    final foreground = consoleTheme(brightness).foreground;
    const stripe = 2.0;
    return Row(
      key: const ValueKey('tracker-field-bar'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: grid.across(MdFrame.lead),
          height: grid.down(2),
          child: Padding(
            padding: EdgeInsets.only(
              left: (grid.cell.width - stripe) / 2,
              right: grid.across(MdFrame.lead) - grid.cell.width / 2 - 1,
            ),
            child: ColoredBox(color: accent),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text.rich(
                switch (_replying) {
                  final replying? when _editing == null => () {
                    final sign = trackerSignOf(replying.author);
                    final ink = switch (sign) {
                      '❯' => inks.owner,
                      '◇' => inks.note,
                      _ => inks.session,
                    };
                    return _signed(
                      words.trackerReplyingTo(sign),
                      sign,
                      grid.sign(grid.text.copyWith(color: ink)),
                    );
                  }(),
                  _ => TextSpan(text: _barTitle),
                },
                key: const ValueKey('tracker-field-bar-title'),
                style: grid.text.copyWith(color: accent),
                strutStyle: grid.strut,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                _barText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: grid.text.copyWith(
                  color: timeColour(brightness, foreground),
                ),
                strutStyle: grid.strut,
              ),
            ],
          ),
        ),
        gridCross(
          grid,
          key: const ValueKey('tracker-field-bar-cancel'),
          tooltip: words.stopCancel,
          colour: foreground,
          onTap: _stopEdit,
        ),
      ],
    );
  }

  /// The comment field, as the console's line of input and History's own
  /// prompt ([PromptFrame]): on the page's ground, between rules in the
  /// owner's colour as the feed has it, ❯ at the edge in its quieter
  /// colour, the words in the console's text, one line to eight. «внизу
  /// сделай поле ввода комментария тоже в стиле Беседы/Консоли» (the owner,
  /// 2026-11-28), and of task 209 «поле комментария во вкладке задачи
  /// выглядит так же, как промпт Беседы». Between the rules, over it, in
  /// the same font, the bar of a reply or an edit, the pictures waiting
  /// and what is said of them.
  Widget _commentField(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerGrid grid,
    _Inks inks, {
    required double tab,
  }) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final foreground = consoleTheme(brightness).foreground;
    final quiet = grid.text.copyWith(color: timeColour(brightness, foreground));
    final error = grid.text.copyWith(color: theme.colorScheme.error);
    final lead = grid.across(MdFrame.lead);
    // Whole rows, a third of the [tab] at most: in a low tab fifteen lines
    // of pictures pushed the field's three past its bottom.
    final thumbsRows = tab.isFinite
        ? math.min(
            WaitingPictures.thumbsRows,
            (tab / 3 / grid.cell.height).floor(),
          )
        : WaitingPictures.thumbsRows;
    final pasted = _pasted;
    final open = !task.item.duplicate;

    // A press on the bar or a picture over the field leaves the field its
    // focus: on a Mac a press outside it took the focus, and Enter after a
    // picture's × sent nothing.
    return TextFieldTapRegion(
      child: PromptFrame(
        key: const ValueKey('tracker-field'),
        grid: grid,
        rule: inks.owner,
        sign: '❯',
        signColour: timeColour(brightness, inks.owner),
        signKey: const ValueKey('tracker-field-mark'),
        over: [
          _OnGrid(
            grid: grid,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_editing != null || _replying != null)
                  _fieldBar(context, words, grid, inks),
                // The pictures waiting stand over the field, as they go out:
                // over the words; an entry edited shows its own first.
                // However many wait, they scroll in two rows and a half: 64
                // of them pushed the feed away and past the tab's bottom.
                if (_kept.isNotEmpty || pasted.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: WaitingPictures(
                      grid: grid,
                      prefix: 'tracker',
                      sizes: _sizes,
                      rows: thumbsRows,
                      removeTip: words.trackerRemoveImage,
                      colour: foreground,
                      quiet: quiet,
                      groups: [
                        (
                          'kept',
                          [
                            for (final name in _kept)
                              (
                                path: '${task.folder}/$name',
                                name: name,
                                onRemove: () {
                                  setState(() {
                                    _kept = [
                                      for (final kept in _kept)
                                        if (kept != name) kept,
                                    ];
                                    _tooMany = false;
                                    _unwritten = false;
                                  });
                                  _keepDraft();
                                },
                              ),
                          ],
                        ),
                        (
                          'pasted',
                          [
                            for (final path in pasted)
                              (
                                path: path,
                                name: path.split('/').last,
                                onRemove: () => setState(() {
                                  _letPictureGo(path);
                                  _tooLarge = false;
                                  _tooMany = false;
                                  _unwritten = false;
                                }),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                // The files waiting, by their names, under the pictures, as
                // their links go out under them; a press opens one, its ×
                // lets it go.
                if (_attached.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(
                      left: lead,
                      bottom: grid.cell.height,
                    ),
                    child: Wrap(
                      key: const ValueKey('tracker-files-waiting'),
                      spacing: grid.cell.width,
                      children: [
                        for (final (index, path) in _attached.indexed)
                          Row(
                            key: ValueKey('tracker-file-waiting-$index'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  onTap: () => widget.onOpenFile?.call(path),
                                  child: Text(
                                    path.split('/').last,
                                    style: grid.text.copyWith(
                                      color: claudeTheme(brightness).link,
                                    ),
                                    strutStyle: grid.strut,
                                  ),
                                ),
                              ),
                              gridCross(
                                grid,
                                key: ValueKey(
                                  'tracker-file-waiting-remove-$index',
                                ),
                                tooltip: words.trackerRemoveWaitingFile,
                                colour: foreground,
                                onTap: acted(
                                  const Act(
                                    OwnerAction.pictureAttach,
                                    on: false,
                                  ),
                                  () => setState(() {
                                    _attached = [
                                      for (final waiting in _attached)
                                        if (waiting != path) waiting,
                                    ];
                                    _filesTooLarge = const [];
                                    _tooManyFiles = false;
                                  }),
                                )!,
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                if (_filesTooLarge.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: Text(
                      words.trackerFileTooLarge(_filesTooLarge.join(', ')),
                      key: const ValueKey('tracker-file-too-large'),
                      style: error,
                      strutStyle: grid.strut,
                    ),
                  ),
                if (_tooManyFiles)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: Text(
                      words.trackerTooManyFiles(trackerMostFiles),
                      key: const ValueKey('tracker-file-too-many'),
                      style: error,
                      strutStyle: grid.strut,
                    ),
                  ),
                if (_tooLarge || _tooMany || _unwritten)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: PictureRefusals(
                      grid: grid,
                      prefix: 'tracker',
                      error: error,
                      quiet: quiet,
                      accent: consoleAccent(brightness),
                      tooLarge: !_tooLarge
                          ? null
                          : _shrinkFailed
                          ? words.trackerImageShrinkFailed
                          : words.trackerImageTooLarge,
                      shrink: words.trackerImageShrink,
                      onShrink: _shrinkFailed || _tooLargeSources.isEmpty
                          ? null
                          : () => unawaited(_shrink()),
                      shrinking: _shrinking,
                      tooMany: _tooMany
                          ? words.trackerTooManyPictures(trackerMostPictures)
                          : null,
                      unwritten: _unwritten ? words.pictureUnwritten : null,
                    ),
                  ),
              ],
            ),
          ),
        ],
        field: _OnGrid(
          grid: grid,
          // «Edit → Paste» pastes as Command-V does: see
          // [MenuPasteIntent].
          child: Actions(
            actions: {
              MenuPasteIntent: CallbackAction<MenuPasteIntent>(
                onInvoke: (_) => unawaited(_paste()),
              ),
            },
            // The comment and each entry edited in its place have steps of
            // their own for Command-Z.
            child: UndoApart(
              of: (widget.project, widget.number, _editing),
              controller: _comment,
              focusNode: _commentFocus,
              child: trackerGridField(
                key: const ValueKey('tracker-comment'),
                controller: _comment,
                focusNode: _commentFocus,
                grid: grid,
                enabled: open,
                minLines: _commentStands,
                maxLines: _commentLines,
                keyboardType: TextInputType.multiline,
                style: grid.text.copyWith(color: foreground),
                hint: _toSession(task)
                    ? words.trackerSessionHint
                    : words.trackerCommentHint,
                hintStyle: quiet,
                ground: consoleTheme(brightness).background,
                maintainHintSize: false,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// How many lines the comment field stands in while it holds fewer: as
  /// high as its words, «растут от одной строки до восьми, как промпт»
  /// (the owner's task 209, 2026-12-10), in place of «в три строки»
  /// (2026-11-30).
  static const _commentStands = 1;

  /// How many lines the comment field grows to before it scrolls inside.
  static const _commentLines = 8;
}

/// Where a tab's number is, as the book last read: see
/// `_TrackerTaskViewState._whereNow`.
enum _Where {
  live,
  archived,
  waiting,
  nowhere;

  /// Whether the tab reads its item: a live one, or from the archive.
  bool get reads => this == live || this == archived;
}

/// The colours of a task's tab, taken where the Conversation and its
/// summary take theirs (`_summaryInks` of the agent's frame): the owner's
/// words in History's line's ([owner]), as the Conversation draws the
/// owner's prompts; a session's in the console's text ([session]); the
/// tracker's own entries and the verdicts in «Сейчас»'s ([note]); the task
/// in the Conversation's task's ([task]); and the line under the heading in
/// History's line's ([rule]), as the plates' over History's page. «ответы
/// агента как в истории через большую точку теми же цветами. мои промпты -
/// как в Беседе. комментарии трекера - как "Сейчас"» (the owner,
/// 2026-11-28).
typedef _Inks = ({
  Color owner,
  Color session,
  Color note,
  Color task,
  Color rule,
});

/// [child] in the whole columns of the grid its width holds, what is left
/// of a cell at its right, as a console leaves it.
class _OnGrid extends StatelessWidget {
  const _OnGrid({required this.grid, required this.child});

  final TrackerGrid grid;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (!box.hasBoundedWidth) return child;
      final rest = box.maxWidth - grid.across(grid.columns(box.maxWidth));
      return Padding(
        padding: EdgeInsets.only(right: math.max(0, rest)),
        child: child,
      );
    },
  );
}
