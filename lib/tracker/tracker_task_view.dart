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

import '../app/app_dialog.dart';
import '../app/formatting.dart' show formatDate;
import '../console/claude_theme.dart' show claudeTheme;
import '../console/console_caret.dart';
import '../console/console_font.dart';
import '../console/console_link.dart' show ConsoleLinks;
import '../console/console_palette.dart';
import '../console/conversation_view.dart' show historyStepWords;
import '../console/drawer_colour.dart';
import '../console/drawer_line.dart';
import '../console/held_header.dart' show HeldHeader;
import '../console/prompt_rule.dart';
import '../console/session_words.dart' show HeldKind, HeldStages, heldTaskWords;
import '../core/ipc/helper_client.dart';
import '../core/native/native_control.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdFrame;
import '../markdown/md_glyphs.dart' show timeColour;
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart' show rowActionHeight;
import '../window/edit_menu.dart';
import '../window/file_drop.dart';
import '../window/window_controller.dart';
import 'tracker_book.dart';
import 'tracker_card.dart'
    show
        trackerIsClosedItem,
        trackerOwnersStatusWords,
        trackerOwnersStatusesFrom;
import 'tracker_feed.dart';
import 'tracker_filter.dart' show TrackerPlacing, TrackerShelf;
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
        trackerReleaseName,
        trackerReleaseTitled;
import 'tracker_release_parts.dart';
import 'tracker_row_parts.dart'
    show
        TrackerEpicChoice,
        TrackerModeChoice,
        TrackerTags,
        TrackerTypeMenu,
        TrackerTypeSign,
        trackerCloseAtStage,
        trackerCloseUnderWay,
        trackerOpenEpics;
import 'tracker_rows.dart' show TrackerCardsScope;
import 'tracker_search.dart' show trackerArchiveMoment;
import 'tracker_sessions.dart' show trackerHeardLive;
import 'tracker_slug.dart';
import 'tracker_stage_actions.dart';
import 'tracker_stage_strip.dart';
import 'tracker_wait_dialog.dart';

/// The item a tracker tab's [path] shows, as [book] last listed it.
TrackerItem? trackerTabItem(TrackerBook? book, String path) {
  final tab = trackerTabOf(path);
  if (tab == null || book == null) return null;
  return book
      .list(tab.project)
      ?.items
      .where((item) => item.number == tab.number)
      .firstOrNull;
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

/// What a tracker tab says on the bar: a task's `#13 Title`, live or
/// archived ([TrackerBook.titleOf]), a release's its name
/// ([trackerReleaseName]), the number alone before either is read; a new
/// item's tab its name in [words].
String trackerTabLabel(AppLocalizations words, TrackerBook? book, String path) {
  if (trackerNewTabOf(path) case final made?) {
    if (made.isEpic) return words.trackerNewEpicTab;
    return switch (made.epic) {
      final epic? => words.trackerNewTaskInEpicTab(epic),
      null => words.trackerNewTaskTab,
    };
  }
  final tab = trackerTabOf(path);
  if (tab == null) return path;
  final release = switch (trackerTabItem(book, path)) {
    final item? => item,
    null => book?.archived(tab.project, tab.number)?.toItem(),
  };
  if (release != null && release.isRelease) {
    return '#${tab.number} ${trackerReleaseName(words, release)}';
  }
  final title = book?.titleOf(tab.project, tab.number);
  return title == null ? '#${tab.number}' : '#${tab.number} $title';
}

/// What a tracker item's tab says on the bar over the centre (task 238,
/// requirement 7): a task its number, `#13`, an epic `Epic #13`, a release
/// `Release #13`, live or archived, the number alone before either is
/// read; a new item's tab its name ([trackerTabLabel]). «На табе только
/// номер... Номер стоит всегда, даже у единственной вкладки».
String trackerTabShortLabel(
  AppLocalizations words,
  TrackerBook? book,
  String path,
) {
  if (trackerNewTabOf(path) != null) return trackerTabLabel(words, book, path);
  final tab = trackerTabOf(path);
  if (tab == null) return path;
  final item = switch (trackerTabItem(book, path)) {
    final item? => item,
    null => book?.archived(tab.project, tab.number)?.toItem(),
  };
  if (item?.isEpic ?? false) return words.fileTabEpicNumbered(tab.number);
  if (item?.isRelease ?? false) return words.fileTabReleaseNumbered(tab.number);
  return '#${tab.number}';
}

/// What the pointer on a tracker item's tab says: its `#13 Title`
/// ([trackerTabLabel]) and, at one, its stage, `#13 Title · Build` (task
/// 238, «Вид», 5).
String trackerTabTip(AppLocalizations words, TrackerBook? book, String path) {
  final label = trackerTabLabel(words, book, path);
  return switch (trackerTabStage(book, path)) {
    final stage? => '$label · $stage',
    null => label,
  };
}

/// What the top of a session's Conversation draws of the task, epic or
/// release a tracker tab shows, one the session holds (`HeldTask` of the
/// summary, `HeldHeader`): its [kind]; a task's [type], and whether a press
/// [turns] it — a task the tab could change, not an epic, a release, a
/// duplicate or a task whose header is broken; its [number] and [title],
/// a release's its name ([trackerReleaseName]); its tab's words
/// ([trackerTabLabel]); its state in its pill's words in small letters, for
/// speech, «принята» on review once the owner accepted its last stage,
/// «ждёт тебя» for an epic at a gate ([trackerEpicPillText]); its [pill],
/// the panel row's without its stage, drawn for a plate
/// ([TrackerHeldPill.onPlate]); whether it is [calling] the owner — a task
/// on review not accepted or stopped at a limit, an epic at a gate
/// ([trackerEpicWaits]) — and whether its state is [plainWork], at work
/// and no more; the [block] of the panel it stands in
/// ([trackerItemBlock]); an epic's [progress] ([TrackerList.epicCount]),
/// none with no task counted; the epic a task is [within]; and its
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
({
  HeldKind kind,
  TrackerTaskType? type,
  bool turns,
  int number,
  String title,
  String label,
  String state,
  Widget pill,
  bool calling,
  bool plainWork,
  CompactBlockKind? block,
  ({int done, int total})? progress,
  ({String project, int number})? within,
  HeldStages? stages,
})?
trackerTabHeld(AppLocalizations words, TrackerBook? book, String path) {
  final item = trackerTabItem(book, path);
  final tab = trackerTabOf(path);
  if (item == null || tab == null || book == null) return null;
  final String state;
  var accepted = false;
  final status = item.status;
  final task = !item.isEpic && !item.isRelease;
  final list = book.list(tab.project);
  if (!task) {
    state = trackerEpicPillText(words, item);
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
  return (
    kind: item.isRelease
        ? HeldKind.release
        : item.isEpic
        ? HeldKind.epic
        : HeldKind.task,
    type: task ? item.type : null,
    turns: task && !item.duplicate && !item.headerBroken,
    number: item.number,
    title: item.isRelease ? trackerReleaseName(words, item) : item.title,
    label: trackerTabLabel(words, book, path),
    state: state.toLowerCase(),
    pill: TrackerHeldPill(item: item, accepted: accepted, onPlate: true),
    calling: task
        ? status == TrackerStatus.review && !accepted ||
              item.limits?.over != null
        : trackerEpicWaits(item),
    plainWork: task
        ? item.shownStatus == TrackerStatus.working
        : !trackerEpicWaits(item) &&
              trackerEpicState(item) == TrackerEpicState.working,
    block: trackerItemBlock(book, path),
    progress: progress == null || progress.total == 0 ? null : progress,
    within: switch (item.epic) {
      final epic? when task => (project: tab.project, number: epic),
      _ => null,
    },
    stages: switch (list?.workflow?.cycleOf(item)) {
      final cycle? when cycle.isNotEmpty => (
        cycle: cycle,
        item: item,
        read: (build) => TrackerHeldStages(
          book: book,
          project: tab.project,
          cycle: cycle,
          item: item,
          builder: build,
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
/// leaves the stages without the reasons.
class TrackerHeldStages extends StatefulWidget {
  const TrackerHeldStages({
    super.key,
    required this.book,
    required this.project,
    required this.cycle,
    required this.item,
    required this.builder,
  });

  final TrackerBook book;
  final String project;
  final List<TrackerStageMark> cycle;
  final TrackerItem item;

  /// The stages drawn, with why each skipped one was, by its key: the
  /// pills, the cells or the stage now (`HeldHeader`).
  final Widget Function(Map<String, String> reasons) builder;

  @override
  State<TrackerHeldStages> createState() => _TrackerHeldStagesState();
}

class _TrackerHeldStagesState extends State<TrackerHeldStages> {
  Map<String, String> _reasons = const {};
  List<String> _readFor = const [];
  int _reads = 0;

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
    final skipped = widget.item.skipped;
    // None skipped forgets what was: the same stage skipped again, for
    // another reason, is read again (codex review of task 115, finding 8).
    if (skipped.isEmpty) _readFor = const [];
    if (skipped.isEmpty || listEquals(skipped, _readFor)) return;
    _readFor = skipped;
    unawaited(_read());
  }

  Future<void> _read() async {
    final read = ++_reads;
    final TrackerTask task;
    try {
      task = await widget.book.task(widget.project, widget.item.number);
    } on Object {
      return;
    }
    if (!mounted || read != _reads) return;
    setState(() => _reasons = task.skipReasons);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_reasons);
}

/// The pill of a held [item], as its row in the panel draws it: a task's
/// by its state, «accepted» once the owner [accepted] its last stage; an
/// epic's or a release's as their headings'; with its [stage] after the
/// words, cut first where the line is short. Solid on a coloured plate
/// with [onPlate] ([TrackerPill.onPlate]), as the top of the Conversation
/// stands it (task 237). None for a state this build does not know.
class TrackerHeldPill extends StatelessWidget {
  const TrackerHeldPill({
    super.key,
    required this.item,
    required this.accepted,
    this.stage,
    this.onPlate = false,
  });

  final TrackerItem item;
  final bool accepted;
  final String? stage;
  final bool onPlate;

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
      );
    }
    return switch (item.shownStatus) {
      final status? => TrackerPill.status(
        theme,
        words,
        status,
        stage: stage,
        accepted: accepted,
        waits: item.waits,
        onPlate: onPlate,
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
  final folder = '${list.project}/.tracker/${item.folder}';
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

/// The pictures a comment takes at most, its own kept and new together, as
/// the helper counts them (`mostCommentPictures`): past it the helper read
/// no request at all (the owner's word of 2026-11-20: «подними до 64
/// и пусть окно само говорит про предел»).
const trackerMostPictures = 64;

/// The largest file a comment takes, as the helper counts it
/// (`TrackerDesk.largestImage`): «файлы в комментарии» (the owner,
/// 2026-11-30, task 44).
const trackerLargestFile = 20 * 1024 * 1024;

/// The files a comment takes at most, as the helper counts them, as many as
/// its pictures.
const trackerMostFiles = trackerMostPictures;

/// Where a pasted picture waits for its comment: beside the helper's own
/// folders, not in the task's, which only the helper writes.
String trackerPasteFolder({Map<String, String>? environment}) {
  final home = (environment ?? Platform.environment)['HOME'] ?? '';
  return '$home/Library/Application Support/Saqlume/tracker-paste';
}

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
final class TrackerTabsFollower {
  TrackerTabsFollower({required this.book, required this.window}) {
    book.addListener(_follow);
    window.addListener(_keepDrafts);
    _follow();
  }

  final TrackerBook book;
  final WindowController window;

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
  Map<int, String> folders(TrackerList list) {
    final numbers = <int, String>{};
    final twice = <int>{};
    for (final item in list.items) {
      if (numbers.containsKey(item.number)) twice.add(item.number);
      numbers[item.number] = item.folder;
    }
    return numbers..removeWhere((number, _) => twice.contains(number));
  }

  final then = folders(before);
  // A task's folder before its epic's, which holds it.
  final deepest = then.entries.toList()
    ..sort((a, b) => b.value.length.compareTo(a.value.length));
  final now = folders(after);
  final present = {for (final item in after.items) item.number};
  final root = '${after.project}/.tracker/';
  for (final MapEntry(:key, value: tabs) in window.layout.fileTabs.entries) {
    for (final path in tabs.files) {
      for (final MapEntry(key: number, value: folder) in deepest) {
        final from = '$root$folder';
        final own = path == trackerTabPath(after.project, number);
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
          window.renameFileTab(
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
  if (!list.exists || list.archiveVersion == null) return;
  final present = {for (final item in list.items) item.number};
  final gone = <(String, String)>[];
  for (final MapEntry(:key, value: tabs) in window.layout.fileTabs.entries) {
    for (final path in tabs.files) {
      final tab = trackerTabOf(path);
      if (tab == null || path != trackerTabPath(list.project, tab.number)) {
        continue;
      }
      if (present.contains(tab.number)) continue;
      // The list names a version: whether there was one before is moot.
      if (trackerItemGone(list, archive, tab.number, hadArchive: true)) {
        gone.add((key, path));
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
  final root = '${list.project}/.tracker/';
  for (final MapEntry(:key, value: tabs) in window.layout.fileTabs.entries) {
    for (final path in tabs.files) {
      if (!path.startsWith(root)) continue;
      for (final MapEntry(key: old, value: now) in list.aliases.entries) {
        final from = '$root$old';
        if (path != from && !path.startsWith('$from/')) continue;
        window.renameFileTab(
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
    required this.number,
    required this.book,
    required this.links,
    this.onOpenFile,
    this.onOpenTask,
    this.pasteFolder,
  });

  final String project;
  final int number;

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
  TrackerTask? _task;

  /// The kind the owner pressed last, shown, its stages too, before the
  /// helper answers (design of task 104, «отклик на нажатие»): a second
  /// press turns it on from there, not from the kind read. Let go once a
  /// read has it or a change of it is refused.
  TrackerTaskType? _pressedType;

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

  /// Counts the reads, so that only the last one asked is taken.
  var _reads = 0;

  /// Why the last read or change was refused, until one goes through.
  String? _refused;

  /// Whether the last close stayed for an offer the owner chose to fix
  /// here (task 167): said where a refusal is, until a change goes through.
  /// A read keeps it, for the decision itself makes the tab read again.
  var _fixStays = false;

  /// How many rows of the grid a picture waiting over the field stands
  /// high as its thumbnail, half as wide again to a cell; and how high
  /// their rows stand at most before they scroll: two thumbnails and a
  /// half, with the lines between, and no more than a third of the tab.
  static const _thumbRows = 5;
  static const _thumbsRows = 15;
  final _thumbScroll = ScrollController();

  /// The scroll of the unsent comment's words, pictures and files, and of
  /// an archived epic's tasks: each stands a quarter of the tab high at
  /// most ([_quarterOf]). Unbounded, 100 lines unsent or an epic of 80
  /// tasks pushed «Discard» and the feed past the tab's bottom (codex's
  /// review of the archive, 2026-12-01, finding 16).
  final _unsentScroll = ScrollController();
  final _epicTasksScroll = ScrollController();
  final _releaseTasksScroll = ScrollController();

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

  /// A thumbnail over the field on [grid]: see [_thumbRows].
  static Size _thumbOf(TrackerGrid grid) => Size(
    grid.across((grid.down(_thumbRows) * 1.5 / grid.cell.width).round()),
    grid.down(_thumbRows),
  );

  /// The pixels to decode a thumbnail [size] over the field at: see
  /// [TrackerPictureSizes.decodeAt].
  ({int width, int height})? _thumbAt(String path, Size size) =>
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

  /// The tag To Do was narrowed to when the tab was last drawn: the tab
  /// marks it among the task's tags.
  Set<String> _tagsShown = const {};
  final _comment = TextEditingController();
  late final _titleFocus = FocusNode(debugLabel: 'tracker-task-title')
    ..addListener(_titleFocusChanged);
  late final _folderFocus = FocusNode(
    debugLabel: 'tracker-task-folder',
    onKeyEvent: _folderKey,
  )..addListener(_folderFocusChanged);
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
    final more = paths.length > _pictures.length;
    _pictures = List.unmodifiable(paths);
    _keepDraft();
    // Pictures pasted go at the end: the thumbnails scroll down to them
    // («при вставке картинок поле с картинками сейчас не скроллится вниз»,
    // the owner's word of 2026-11-20).
    if (more) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _thumbScroll.hasClients) {
          _thumbScroll.jumpTo(_thumbScroll.position.maxScrollExtent);
        }
      });
    }
  }

  /// The path of this tab, which its draft is kept under.
  String get _tab => trackerTabPath(widget.project, widget.number);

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
      );
      return;
    }
    book.putDraft(
      _tab,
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
      _attachedFiles = const [];
      _filesTooLarge = const [];
      _tooManyFiles = false;
      _tooLarge = false;
      _tooMany = false;
      _barTitle = title;
      _barText = _firstLine(caption);
    });
    _comment.text = _editBase = caption;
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
    pasted.forEach(_delete);
    widget.book.putDraft(_tab, widget.book.draft(_tab)?.withMode());
    setState(_takeDraft);
  }

  /// An edit sent after the tab was let go, and gone: the draft of [tab]
  /// edits [entry] no more.
  void _editLeft(String tab, TrackerEntryName entry) {
    final book = widget.book;
    final draft = book.draft(tab);
    final edited = draft?.edit?.entry;
    if (draft == null ||
        edited == null ||
        edited.entry != entry.entry ||
        edited.at != entry.at) {
      return;
    }
    book.putDraft(tab, draft.withMode(replying: draft.replying));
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
              ? const TextSelection.collapsed(offset: -1)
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
      _attachedFiles = files(edit.files);
      field(edit.text, edit.selectionBase, edit.selectionExtent);
      return;
    }
    _editing = null;
    _kept = const [];
    _replying = draft?.replying?.entry;
    if (draft?.replying case final reply?) _barText = reply.line;
    _pictures = pictures(draft?.pictures ?? const []);
    _attachedFiles = files(draft?.files ?? const []);
    field(draft?.text ?? '', draft?.base, draft?.extent);
  }

  /// The last picture pasted was too large for the tracker: said under the
  /// field until the comment's words change from [_tooLargeAt], or its
  /// picture goes.
  var _tooLarge = false;
  var _tooLargeAt = '';

  /// Pictures past [trackerMostPictures] were not taken: said under the
  /// field until a picture goes or the field is sent or let go.
  var _tooMany = false;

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
    _where = _whereNow();
    _source = _sourceNow(_where);
    _takeDraft();
    _comment.addListener(_commentChanged);
    if (_where.reads) unawaited(_read());
    if (trackerFeedLog != null) {
      _opened.start();
      SchedulerBinding.instance.addTimingsCallback(_timed);
    }
  }

  /// Since the tab was made, for [trackerFeedLog].
  final _opened = Stopwatch();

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
    if (!identical(old.book, widget.book)) {
      old.book.removeListener(_bookChanged);
      widget.book.addListener(_bookChanged);
    }
    _tagsShown = _shownTags();
    if (old.project != widget.project || old.number != widget.number) {
      // What the task shown till now left unsent, an edit of its request
      // too, waits for it on the disk: nothing goes by itself (the owner's
      // task 209), where the request edited went (codex review of task
      // 115, finding 3).
      old.book.saveDraft(trackerTabPath(old.project, old.number));
      _task = null;
      _pressedType = null;
      _where = _whereNow();
      // The other task's draft stays under its tab.
      _takeDraft();
      _tooLarge = false;
      _tooMany = false;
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
    widget.book.removeListener(_bookChanged);
    // The tab closed before it showed the offers asked of it: no later
    // opening of it goes there (codex review of task 167, round 3, P2-2).
    widget.book.offersShown(_tab);
    // Another tab shown does not take the keys from the fields: the title
    // goes now, before they are gone. What the comment's field holds is
    // the book's draft, and waits on the disk; an edit of the request
    // does not go by itself (the owner's task 209).
    unawaited(_sendTitle());
    widget.book.saveDraft(_tab);
    _title.dispose();
    _folder.dispose();
    _tags.dispose();
    _tagsFocus.dispose();
    _comment.dispose();
    _titleFocus.dispose();
    _folderFocus.dispose();
    _commentFocus.dispose();
    if (trackerFeedLog != null) {
      SchedulerBinding.instance.removeTimingsCallback(_timed);
    }
    _thumbScroll.dispose();
    _unsentScroll.dispose();
    _epicTasksScroll.dispose();
    _releaseTasksScroll.dispose();
    super.dispose();
  }

  /// The block whose filter the task's tags go to: the one that holds it
  /// ([TrackerPlacing]), an archived one's with its live epic's or the
  /// Archive's, the Backlog's for one in In progress (tasks 125 and 168).
  TrackerShelf _tagShelf() {
    final list = widget.book.list(widget.project);
    final item = list?.items
        .where((item) => item.number == widget.number)
        .firstOrNull;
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

  void _bookChanged() {
    // An offers pill pressed on a row or a card while the tab is up: drawn
    // again, the feed goes to the offer ([_offersAsked]).
    if (widget.book.offersAsked(_tab) && mounted) setState(() {});
    final tags = _shownTags();
    if (!setEquals(tags, _tagsShown) && mounted) {
      setState(() => _tagsShown = tags);
    }
    // The archive's rows read anew are numbers the feed links: drawn
    // again, not read again.
    final archive = widget.book.archive(widget.project);
    if (!identical(archive, _archive)) {
      _archive = archive;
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
  /// another folder has its number, and the mode of its epic, which its
  /// answer carries as its own. An archived one's: the archive's version,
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
      return (own.stamp, own.folder, own.duplicate, item(own.epic)?.mode);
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
    if (list == null || !list.exists) return _Where.live;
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
          ? await book.archivedTask(widget.project, widget.number)
          : await book.task(widget.project, widget.number);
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
        if (task.item.type == _pressedType) _pressedType = null;
        _refused = null;
        _titleHeld = _fieldTitleOf(task.item);
        _folderHeld = trackerSlugOf(task.item.folder);
        // A field the owner types in keeps his words.
        if (!_titleFocus.hasFocus) _title.text = _titleHeld!;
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

  static String _said(Object error) => switch (error) {
    HelperProtocolException(:final message) => message,
    _ => '$error',
  };

  /// Makes [change]; true when it went through. A refusal is said in the
  /// tab until a change goes through, or by the book when the tab was let
  /// go meanwhile. A close that open offers hold asks for their decisions
  /// first, and goes once each is decided; one to be fixed here keeps the
  /// task, said in the tab as a refusal is (task 167).
  Future<bool> _change(TrackerChange change) async {
    final book = widget.book;
    final project = widget.project;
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
      if (feed.goToOpenOffer()) {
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
      if (listed == null || listed.openOffers.isEmpty) {
        book.offersShown(tab);
      } else if (shown != null &&
          listEquals(shown.openOffers, listed.openOffers)) {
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
    if (project == null) {
      widget.onOpenTask?.call(task);
    } else {
      widget.links.trackerItem?.call(project, task);
    }
  }

  /// Turns the task to [type], shown at once ([_pressedType]); a refusal
  /// shows the kind read again.
  Future<void> _setType(TrackerTaskType type) async {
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
    if (title == null || !mounted || !_writable) return;
    final book = widget.book;
    try {
      await book.moveToNewRelease(
        widget.project,
        widget.number,
        title,
        words: _words,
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

  /// The pill of [task]'s state, as the summary's line over the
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

  Widget _status(ThemeData theme, AppLocalizations words, TrackerTask task) {
    // Of the item the page shows, as [trackerTabHeld] makes the summary's
    // of the list's: the page reads its task on its own.
    final item = task.item;
    final workflow = _workflow;
    final epicLike = item.isEpic || item.isRelease;
    final pill = TrackerHeldPill(
      item: item,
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
      menuChildren: [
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
      ],
      builder: (context, menu, _) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const ValueKey('tracker-task-status'),
          behavior: HitTestBehavior.opaque,
          onTap: () => menu.isOpen ? menu.close() : menu.open(),
          child: pill,
        ),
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
      );
      if (!asked || !mounted) return;
    } else if (underWay) {
      if (!await trackerCloseUnderWay(context, item) || !mounted) return;
    }
    await _change(TrackerSetStatus(number: item.number, status: status));
  }

  /// The workflow the project's list says; none from a helper from before
  /// the stages.
  TrackerWorkflowRef? get _workflow =>
      widget.book.list(widget.project)?.workflow;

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
        : (actions.accept || actions.acceptStage || actions.heldBack) &&
              key != null
        ? words.trackerStageWaits(actions.nameOf(key))
        : actions.acceptedLast
        ? words.trackerStageAcceptedLast
        : null;
    return _OnGrid(
      grid: grid,
      child: Padding(
        key: const ValueKey('tracker-tab-stage-line'),
        padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
        child: Row(
          // The buttons may bring a second line under them (task 170):
          // the words before them stay on the first.
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (said != null) ...[
              Flexible(
                child: Text(
                  said,
                  style: quiet,
                  strutStyle: grid.strut,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: grid.across(2)),
            ],
            TrackerStageButtons(
              actions: actions,
              onChange: (change) => unawaited(_change(change)),
              onReturn: (key) => unawaited(_returnToStage(actions, key)),
              onMoves: (changes) => unawaited(_changeAll(changes)),
              keyPrefix: 'tracker-tab',
              onGrid: true,
            ),
          ],
        ),
      ),
    );
  }

  /// «Return ▾» to [key] of [actions]: the words in the comment field go
  /// with it, the owner's entry first in the feed, as the design's «Ворота»
  /// has it, and leave the field once it went, as a comment sent does. The
  /// words of an entry being edited, or of a reply, stay theirs.
  Future<void> _returnToStage(TrackerStageActions actions, String key) async {
    final own = _editing == null && _replying == null;
    final text = own ? _comment.text.trim() : '';
    final went = await _change(actions.returned(key, text: text));
    if (!mounted || !went || text.isEmpty) return;
    // Words typed while it went stay.
    if (_comment.text.trim() == text) _comment.clear();
    _feed.currentState?.toEnd();
  }

  bool get _writable {
    final item = _task?.item;
    return item != null && !item.duplicate && !item.headerBroken && !_readOnly;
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
    setState(() {
      _editing = null;
      _replying = null;
      _kept = const [];
      _offer = null;
      _tooLarge = false;
      _tooMany = false;
      _pictures = List.unmodifiable(pictures);
      _attachedFiles = List.unmodifiable(files);
      _tagging = false;
    });
    _comment.text = words;
    widget.book.keepDraft(_tab, text: words, pictures: pictures, files: files);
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
    _ when _where == _Where.archived => widget.book.archived(
      widget.project,
      widget.number,
    ),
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
          : TrackerEdit(number: widget.number, title: title),
    );
    _titleSending = null;
    if (!went) return;
    _titleHeld = title;
    final slug = trackerSlug(title);
    final offer = slug.isEmpty || slug == _folderHeld ? null : slug;
    if (mounted && offer != _offer) setState(() => _offer = offer);
  }

  void _folderFocusChanged() {
    if (!_folderFocus.hasFocus) _folder.text = _folderSending ?? _folderHeld;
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
  /// be given it.
  String? _requestShown(TrackerTask task) {
    final body = _requestOf(_requestBodyOf(task));
    return body.isEmpty && (!_writable || _requestLocked) ? null : body;
  }

  /// Whether the field edits the request, which takes words alone: the
  /// helper's change of it copies no picture or file in.
  bool get _editsRequest => _editing?.entry == trackerRequestEntry;

  KeyEventResult _commentKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyV &&
        keys.isMetaPressed &&
        !keys.isShiftPressed &&
        !keys.isAltPressed &&
        !keys.isControlPressed) {
      if (event is KeyDownEvent) unawaited(_paste());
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

  /// Command-V and «Edit → Paste» in the comment: a picture, else the files'
  /// paths, else the text, as the field pastes it.
  Future<void> _paste() async {
    // The request takes words alone: Command-V there pastes text.
    if (_editsRequest) {
      final at = _commentFocus.context;
      if (at == null || !at.mounted) return;
      Actions.maybeInvoke(
        at,
        const PasteTextIntent(SelectionChangedCause.keyboard),
      );
      return;
    }
    const native = NativeControl();
    final found = await native.clipboardImageToFile(
      widget.pasteFolder ?? trackerPasteFolder(),
    );
    if (!mounted) {
      if (found case ClipboardImageFile(:final path)) _delete(path);
      return;
    }
    switch (found) {
      case ClipboardImageFile(:final path):
        final file = File(path);
        if (_room == 0) {
          _delete(path);
          setState(() => _tooMany = true);
          return;
        }
        if (!file.existsSync() || file.lengthSync() <= trackerLargestImage) {
          // Beside those waiting: a comment takes several.
          setState(() {
            _tooLarge = false;
            _tooMany = false;
            _pasted = [..._pasted, path];
          });
          return;
        }
        _delete(path);
        setState(() => _refusedLarge(const [null]));
        return;
      case ClipboardImageTooLarge():
        setState(() => _refusedLarge(const [null]));
        return;
      case null:
        break;
    }
    final files = await native.clipboardFiles();
    if (!mounted) return;
    if (files != null && files.isNotEmpty) {
      await _dropped(files);
      return;
    }
    final at = _commentFocus.context;
    if (at == null || !at.mounted) return;
    Actions.maybeInvoke(
      at,
      const PasteTextIntent(SelectionChangedCause.keyboard),
    );
  }

  /// Files dragged from the Finder onto the tab, and files on the
  /// clipboard at Command-V: a picture waits for the comment, as a copy
  /// beside the pasted ones, for the comment to delete its file as it
  /// deletes theirs («перетаскивание файла-картинки в поле комментария»,
  /// the owner's word of 2026-11-20: «делай»); another file, or a link to
  /// one, waits by its path, for the helper to copy it into the folder
  /// («файлы в комментарии», the owner, 2026-11-30, task 44); a folder, or
  /// what is not there, goes into the words as its path. A task that takes
  /// no comment takes none.
  Future<void> _dropped(List<String> paths) async {
    if (!_writable || _editsRequest) return;
    final folder = widget.pasteFolder ?? trackerPasteFolder();
    final pictures = <String>[];
    final others = <String>[];
    final tooLarge = <String>[];
    final room = _room;
    var tooMany = 0;
    final attached = <String>[];
    final filesTooLarge = <String>[];
    final fileRoom = math.max(0, trackerMostFiles - _attached.length);
    var filesTooMany = false;
    for (final path in paths) {
      final file = File(path);
      if (!trackerIsPicture(path) || !file.existsSync()) {
        if (!FileSystemEntity.isFileSync(path)) {
          others.add(path);
        } else if (_attached.contains(path) || attached.contains(path)) {
          // Waiting already: once is enough.
        } else if (file.lengthSync() > trackerLargestFile) {
          filesTooLarge.add(path.split('/').last);
        } else if (attached.length >= fileRoom) {
          filesTooMany = true;
        } else {
          attached.add(path);
        }
        continue;
      }
      if (file.lengthSync() > trackerLargestImage) {
        tooLarge.add(path);
        continue;
      }
      if (pictures.length >= room) {
        tooMany++;
        continue;
      }
      final kind = path.substring(path.lastIndexOf('.') + 1).toLowerCase();
      try {
        await Directory(folder).create(recursive: true);
        final copy =
            '$folder/drop-${clock.now().microsecondsSinceEpoch}'
            '-${pictures.length}.$kind';
        await file.copy(copy);
        pictures.add(copy);
      } on FileSystemException {
        others.add(path);
      }
    }
    if (!mounted) {
      pictures.forEach(_delete);
      return;
    }
    if (others.isNotEmpty) trackerInsert(_comment, others.join('\n'));
    setState(() {
      if (pictures.isNotEmpty) {
        _tooLarge = false;
        _tooMany = false;
        _pasted = [..._pasted, ...pictures];
      }
      if (tooLarge.isNotEmpty) _refusedLarge(tooLarge);
      if (pictures.isNotEmpty || tooMany > 0) _tooMany = tooMany > 0;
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
    const native = NativeControl();
    final folder = widget.pasteFolder ?? trackerPasteFolder();
    final made = <String>[];
    final failed = <String?>[];
    for (final source in sources) {
      final path = await native.shrinkPictureToFile(folder, source: source);
      if (path == null) {
        failed.add(source);
      } else {
        made.add(path);
      }
    }
    if (!mounted) {
      made.forEach(_delete);
      return;
    }
    final room = _room;
    for (final extra in made.skip(room)) {
      _delete(extra);
    }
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
  /// file.
  void _letPictureGo(String path) {
    _pasted = [
      for (final waiting in _pasted)
        if (waiting != path) waiting,
    ];
    _delete(path);
  }

  static void _delete(String path) {
    try {
      File(path).deleteSync();
    } on FileSystemException {
      // Gone already: nothing waits on it.
    }
  }

  Future<void> _send() async {
    if (_editing != null) return _saveEdit();
    final text = _comment.text.trim();
    final pasted = _pasted;
    final attached = _attached;
    final replying = _replying;
    if (_sending || (text.isEmpty && pasted.isEmpty && attached.isEmpty)) {
      return;
    }
    // Off the field as they go: pictures pasted meanwhile wait for the next
    // comment and take nothing away while the helper copies these.
    setState(() {
      _sending = true;
      _tooLarge = false;
      _tooMany = false;
      _filesTooLarge = const [];
      _tooManyFiles = false;
      _pasted = const [];
      _attached = const [];
    });
    final book = widget.book;
    final tab = _tab;
    book.sendingDraft(tab, sending: true);
    // A reply to the request quotes it here: the helper quotes an entry of
    // the feed by its name, and the request is none.
    final request = replying?.entry == trackerRequestEntry;
    final went = await _change(
      TrackerComment(
        number: widget.number,
        text: switch (_task) {
          final task? when request =>
            '${trackerRequestQuote(_requestBodyOf(task))}$text'.trimRight(),
          _ => text,
        },
        images: pasted,
        files: attached,
        reply: request ? null : replying,
      ),
    );
    book.sendingDraft(tab, sending: false);
    if (!mounted) {
      return _settleLeft(
        went: went,
        text: text,
        pasted: pasted,
        attached: attached,
      );
    }
    // Copied by the helper, their files are done with; refused, they wait
    // again with the words, before any pasted meanwhile.
    if (went) pasted.forEach(_delete);
    // What the owner sent is shown as a chat shows it: at the bottom.
    if (went) _feed.currentState?.toEnd();
    setState(() {
      _sending = false;
      if (went && identical(_replying, replying)) _replying = null;
      if (!went) _pasted = [...pasted, ..._pasted];
      if (!went) _attached = [...attached, ..._attached];
      // Words typed while it went stay.
      if (went && _comment.text.trim() == text) _comment.clear();
    });
    _keepDraft();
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
      final went = await _change(
        TrackerEdit(number: widget.number, body: body),
      );
      if (!mounted) {
        if (went) _editLeft(tab, editing);
        return;
      }
      setState(() => _sending = false);
      if (went && identical(_editing, editing)) _stopEdit();
      return;
    }
    if (text.isEmpty && pasted.isEmpty && attached.isEmpty && _kept.isEmpty) {
      if (await _deleteEntry(editing) && mounted) _stopEdit();
      return;
    }
    setState(() => _sending = true);
    final tab = _tab;
    final went = await _change(
      TrackerEditEntry(
        number: widget.number,
        entry: editing.entry,
        at: editing.at,
        author: editing.author,
        text: text,
        keep: _kept,
        images: pasted,
        files: attached,
      ),
    );
    if (!mounted) {
      if (went) {
        pasted.forEach(_delete);
        _editLeft(tab, editing);
      }
      return;
    }
    setState(() => _sending = false);
    if (went && identical(_editing, editing)) _stopEdit();
  }

  /// A comment that came back after the tab was let go: its draft in the
  /// book takes what the field would have. Gone, its words leave the draft;
  /// refused, its pictures wait there again, before any pasted meanwhile.
  void _settleLeft({
    required bool went,
    required String text,
    required List<String> pasted,
    required List<String> attached,
  }) {
    final book = widget.book;
    final tab = _tab;
    final draft = book.draft(tab);
    if (went) {
      pasted.forEach(_delete);
      if (draft != null && draft.text.trim() == text) {
        // Answered, the entry it answered is no more the draft's.
        book.putDraft(
          tab,
          draft
              .withComment(
                text: '',
                pictures: draft.pictures,
                files: draft.files,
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

  Widget _view(BuildContext context, double tab) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final inks = _inksOf(context);
    final task = _task;
    final said = _refused ?? (_fixStays ? words.trackerOffersFixStays : null);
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
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (archived != null)
              _banner(context, words, grid, archived, lost: false),
            ?unsent,
            _heading(context, words, task, grid, inks, problem, tab),
            ?_offersAsked(),
            Expanded(
              key: const ValueKey('tracker-feed'),
              child: TrackerFeed(
                key: _feed,
                task: task,
                project: widget.project,
                links: widget.links,
                pictures: _sizes,
                spot: widget.book.spot(_tab),
                onSpot: (spot) => widget.book.keepSpot(_tab, spot),
                numbers: switch (widget.book.list(widget.project)) {
                  final list? => trackerKnownNumbers(
                    list,
                    widget.book.archive(widget.project),
                  ).links,
                  null => null,
                },
                onOpenFile: widget.onOpenFile,
                onOpenTask: widget.onOpenTask,
                readOnly: readOnly,
                // The owner decides an open offer under its card (task
                // 167).
                onDecideOffer: readOnly || !_writable
                    ? null
                    : (offer, decision) => unawaited(
                        _decideOffer(task.item.number, offer, decision),
                      ),
                decidingOffers: {
                  for (final (number, offer) in _decidingOffers)
                    if (number == task.item.number) offer,
                },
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
                        words.todoTrackerEditingRequest,
                      )
                    : _startEdit(
                        name,
                        caption,
                        pictures,
                        words.todoTrackerEditing,
                      ),
                onDelete: (name) => unawaited(_deleteEntry(name)),
                onRemovePicture: (name, picture, pictures) =>
                    unawaited(_removePicture(name, picture, pictures)),
                stages: _workflow?.cycleOf(task.item, type: _pressedType),
              ),
            ),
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
        ),
      ),
    );
  }

  /// The banner over an archived item's tab: how and when it was closed,
  /// as [row] says, and «Reopen» and «Delete from archive»; for a snapshot
  /// [lost], that it is lost, and «Delete from archive» alone. Once the
  /// item is live again and its task not yet read, the words alone: the
  /// helper would refuse either. A closed release has the words alone too:
  /// it is what it shipped.
  Widget _banner(
    BuildContext context,
    AppLocalizations words,
    TrackerGrid grid,
    TrackerArchiveRow? row, {
    required bool lost,
  }) {
    final brightness = Theme.of(context).brightness;
    final accent = grid.text.copyWith(color: consoleAccent(brightness));
    final said = lost || row == null
        ? words.trackerArchivedLost
        : _closedWords(words, row);
    final gap = SizedBox(width: grid.across(2));
    final acts = _where != _Where.live && !(row?.isRelease ?? false);
    return ColoredBox(
      key: const ValueKey('tracker-archived-banner'),
      color: promptGround(brightness),
      child: _OnGrid(
        grid: grid,
        child: Padding(
          padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(said, style: accent, strutStyle: grid.strut),
              if (acts) ...[
                gap,
                if (!lost) ...[
                  TrackerActionWord(
                    key: const ValueKey('tracker-archived-reopen'),
                    word: words.trackerArchivedReopen,
                    onPressed: () => unawaited(_reopen()),
                  ),
                  gap,
                ],
                TrackerActionWord(
                  key: const ValueKey('tracker-archived-forget'),
                  word: words.trackerArchivedForget,
                  onPressed: () => unawaited(_forget(row)),
                ),
              ],
            ],
          ),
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
      await _change(TrackerReopen(number: widget.number));
    } finally {
      _reopening = false;
    }
  }

  /// «Archived · done 30.11.2026»: how [row] was closed, and the day in the
  /// locale's figures when its stamp says it.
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
    return words.trackerArchivedBanner(state, formatDate(words, moment));
  }

  /// Asks the owner, then deletes the item from the archive's index; an
  /// epic whose tasks the index holds asks whether they go with it, and
  /// says how many there are.
  Future<void> _forget(TrackerArchiveRow? row) async {
    final words = AppLocalizations.of(context)!;
    final tasks = (row?.isEpic ?? false) ? _archivedTasks() : 0;
    // Null is no delete; else whether the epic's tasks go with it.
    final withTasks = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: words.trackerArchivedForgetTitle(widget.number),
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
              child: Text(words.todoTrackerDeleteConfirm),
            )
          else ...[
            TextButton(
              key: const Key('tracker-forget-epic-all'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(words.todoTrackerDeleteEpicAll),
            ),
            FilledButton(
              key: const Key('tracker-forget-epic-only'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(words.todoTrackerDeleteEpicOnly),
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
    await _change(TrackerForget(number: widget.number, withTasks: withTasks));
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
    final thumb = _thumbOf(grid);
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
                    draft.text,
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
                          child: Image.file(
                            File(path),
                            cacheWidth: _thumbAt(path, thumb)?.width,
                            cacheHeight: _thumbAt(path, thumb)?.height,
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
                onPressed: () => unawaited(
                  Clipboard.setData(ClipboardData(text: draft.text)),
                ),
              ),
              SizedBox(width: grid.across(2)),
              TrackerActionWord(
                key: const ValueKey('tracker-unsent-discard'),
                word: words.trackerUnsentDiscard,
                onPressed: _discardDraft,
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
      _attachedFiles = const [];
    });
    _comment.clear();
    widget.book.keepDraft(_tab, text: '');
    pictures.forEach(_delete);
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
              words.trackerArchiveProblem(archive),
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
        trackerTabPath(widget.project, widget.number),
      ).colour(brightness),
    );
  }

  /// The task's heading, which stays where it is over the feed, as the
  /// summary stands over the Conversation's page: on the side panels'
  /// ground, with History's line under it. `◆ #N` and the title bold in the
  /// summary's task's colour, the flags and the status after them; under
  /// them the request, plain, then the folder's other files and a refusal.
  /// «название и описание задачи шапкой, которую видно (как сводка в
  /// Беседе). только название задачи с номером - жирным, а описание
  /// обычным (ромбик только у названия)» (the owner, 2026-11-28). Both
  /// fields are changed in place, as before; the request grows to six
  /// lines and scrolls inside past them, rather than push the feed away.
  /// «Waits on #10 Title, #12 Title» under a waiting task's title: each task
  /// a link that opens its tab, by its number alone once the list no
  /// longer has it (task 135).
  Widget _waitsLine(
    ThemeData theme,
    AppLocalizations words,
    TrackerItem item,
    TrackerGrid grid,
    TextStyle quiet,
  ) {
    final link = grid.text.copyWith(color: claudeTheme(theme.brightness).link);
    final list = widget.book.list(widget.project);
    return Wrap(
      key: const ValueKey('tracker-task-waits'),
      spacing: grid.cell.width,
      children: [
        Text(words.trackerWaitsOn, style: quiet, strutStyle: grid.strut),
        for (final (place, number) in item.waits.indexed)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => widget.onOpenTask?.call(number),
              child: Text(
                [
                      '#$number',
                      ?list?.items
                          .where(
                            (other) => other.number == number && !other.isEpic,
                          )
                          .firstOrNull
                          ?.title,
                    ].join(' ') +
                    (place < item.waits.length - 1 ? ',' : ''),
                key: ValueKey('tracker-task-waits-$number'),
                style: link,
                strutStyle: grid.strut,
              ),
            ),
          ),
      ],
    );
  }

  Widget _heading(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerGrid grid,
    _Inks inks,
    Widget? problem,
    double tab,
  ) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final item = task.item;
    final lead = grid.across(MdFrame.lead);
    // Of the summary's weight: «верхняя строка задачи в шапке Беседе и в шапке
    // Задачи должны быть одинаковыми. возьми с Беседы» (the owner's task 115,
    // 2026-12-05).
    final title = grid.text.copyWith(color: inks.task);
    final quiet = grid.text.copyWith(color: timeColour(brightness, inks.task));
    final flag = grid.text.copyWith(color: theme.colorScheme.error);
    final hint = grid.text.copyWith(
      color: timeColour(brightness, inks.session),
    );
    Widget line(String text, TextStyle style, {Key? key}) => Text(
      text,
      key: key,
      style: style,
      strutStyle: grid.strut,
      maxLines: 1,
      softWrap: false,
    );
    // Air before each of the flags and the status, as History's time
    // stands off its line.
    final aside = SizedBox(width: grid.across(MdFrame.beforeAside));
    final folderField = trackerGridField(
      key: const ValueKey('tracker-task-folder'),
      controller: _folder,
      focusNode: _folderFocus,
      grid: grid,
      readOnly: !_writable,
      style: quiet,
      hint: words.trackerFolderHint,
      hintStyle: hint,
      ground: panelGround(brightness),
      textInputAction: TextInputAction.done,
      onSubmitted: (name) => unawaited(_rename(name)),
    );
    return Column(
      key: const ValueKey('tracker-heading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ColoredBox(
          color: panelGround(brightness),
          child: _OnGrid(
            grid: grid,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // The line the summary over the Conversation draws of the
                // task: its kind's sign, its number and title, the panel's
                // pill of its state at the right (task 115).
                LayoutBuilder(
                  builder: (context, constraints) => Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // A task's mark is the sign of its kind (task 82),
                      // turning as «Type ▾» is chosen, at once (task 160);
                      // an epic and a release have none, as in the summary:
                      // their diamond stood here till task 115.
                      SizedBox(
                        width: lead,
                        child: item.isEpic || item.isRelease
                            ? null
                            : Align(
                                alignment: Alignment.topLeft,
                                child: TrackerTypeSign(
                                  type: _pressedType ?? item.type,
                                  keyPrefix: 'tracker-task-type',
                                  size: grid.headingSign,
                                  cell: Size(grid.cell.width, grid.cell.height),
                                ),
                              ),
                      ),
                      Expanded(
                        child: Row(
                          key: const ValueKey('tracker-heading-name'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            line('#${item.number}', title),
                            SizedBox(width: grid.cell.width),
                            // An open release takes its title here, as an
                            // epic: one made by mistake is named by the
                            // owner too (the final review of releases,
                            // finding 1).
                            Expanded(
                              child: item.isRelease && !_titlesRelease
                                  ? line(
                                      trackerReleaseName(words, item),
                                      title,
                                      key: const ValueKey(
                                        'tracker-release-name',
                                      ),
                                    )
                                  : item.isRelease
                                  ? trackerHeadingField(
                                      key: const ValueKey(
                                        'tracker-release-title',
                                      ),
                                      controller: _title,
                                      focusNode: _titleFocus,
                                      grid: grid,
                                      style: title,
                                      hint: trackerReleaseName(words, item),
                                      hintStyle: hint,
                                      ground: panelGround(brightness),
                                      onSubmitted: (_) =>
                                          unawaited(_sendTitle()),
                                    )
                                  : trackerHeadingField(
                                      key: const ValueKey('tracker-task-title'),
                                      controller: _title,
                                      focusNode: _titleFocus,
                                      grid: grid,
                                      readOnly: !_writable,
                                      style: title,
                                      hint: words.todoTrackerTitleHint,
                                      hintStyle: hint,
                                      ground: panelGround(brightness),
                                      onSubmitted: (_) =>
                                          unawaited(_sendTitle()),
                                    ),
                            ),
                          ],
                        ),
                      ),
                      if (item.duplicate) ...[
                        aside,
                        line(words.todoTrackerTwoFolders, flag),
                      ],
                      if (item.headerBroken) ...[
                        aside,
                        line(words.todoTrackerHeaderBroken, flag),
                      ],
                      // Its open offers wait for the owner: a press takes the
                      // feed to the first (task 167). A place of its own, the
                      // title giving way, as the status's share stays its
                      // (codex review of task 167, round 3, P2-3).
                      if (item.openOffers.isNotEmpty && _writable)
                        Padding(
                          padding: EdgeInsets.only(
                            left: grid.across(MdFrame.beforeAside),
                          ),
                          child: SizedBox(
                            height: grid.cell.height,
                            child: Center(
                              child: TrackerOffersPill(
                                key: const ValueKey('tracker-task-offers-pill'),
                                item: item,
                                onPressed: () => _toOffers(item),
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.only(
                          left: grid.across(MdFrame.beforeAside),
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth:
                                constraints.maxWidth * HeldHeader.stateShare,
                          ),
                          child: SizedBox(
                            key: const ValueKey('tracker-heading-state'),
                            height: grid.cell.height,
                            child: Align(
                              alignment: Alignment.centerRight,
                              widthFactor: 1,
                              child: _status(theme, words, task),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // An archived task's stages are the cycle it went by, as its
                // row keeps them, whatever today's workflow says; an empty
                // one (its snapshot did not read) draws nothing (task 82).
                // Right under the title, in its sky, as the summary over the
                // Conversation has them: «давай во вкладке Задачи также:
                // этапы перемести к названию и сделай небесным цветом,
                // а плашке - только состояние» (the owner's task 115,
                // 2026-12-05). They stood under the work line, in the
                // console's colour, till then.
                if ((task.archived
                        ? task.row?.cycle
                        : _workflow?.cycleOf(item, type: _pressedType))
                    case final cycle? when !task.archived || cycle.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: TrackerStageStrip(
                      cycle: cycle,
                      item: item,
                      reasons: task.skipReasons,
                      colour: inks.task,
                    ),
                  ),
                // What a waiting task waits on, each a link to its tab
                // (task 135).
                if (item.status == TrackerStatus.waiting &&
                    item.waits.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: _waitsLine(theme, words, item, grid, quiet),
                  ),
                // «выведи название папки и сделай сразу возможность
                // редактирования» (the owner, 2026-11-28).
                // A task's tags after it, on its line: a line of their own
                // would take one from the feed under every task.
                Padding(
                  padding: EdgeInsets.only(left: lead),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      line('${item.number}-', quiet),
                      if (item.isEpic || item.isRelease)
                        Expanded(child: folderField)
                      else ...[
                        Flexible(child: IntrinsicWidth(child: folderField)),
                        SizedBox(width: grid.across(2)),
                        Expanded(
                          child: _tagLine(words, item, grid, quiet, hint),
                        ),
                      ],
                    ],
                  ),
                ),
                // Right under the folder it renames: «строка переименования
                // папки … далеко от названия папки - перенеси её сразу под
                // название папки» (the owner's task 125).
                if (_offer case final offer?
                    when !_readOnly && offer != trackerSlugOf(item.folder))
                  Padding(
                    key: const ValueKey('tracker-rename-offer'),
                    padding: EdgeInsets.only(left: lead),
                    child: Row(
                      children: [
                        Flexible(
                          child: line(
                            words.trackerFolderOffer(
                              _named(item.number, _folderHeld),
                              _named(item.number, offer),
                            ),
                            quiet,
                          ),
                        ),
                        SizedBox(width: grid.across(2)),
                        TrackerActionWord(
                          key: const ValueKey('tracker-rename-offer-rename'),
                          word: words.trackerActionRename,
                          onPressed: () => unawaited(_rename(offer)),
                        ),
                        SizedBox(width: grid.across(2)),
                        TrackerActionWord(
                          key: const ValueKey('tracker-rename-offer-keep'),
                          word: words.trackerActionKeep,
                          onPressed: () => setState(() => _offer = null),
                        ),
                      ],
                    ),
                  ),
                ?_taskType(item, grid),
                ?_taskEpic(item, grid),
                ?_taskReleases(item, grid),
                ?_workLine(
                  context,
                  item,
                  grid,
                  lead,
                  closed: task.archived || trackerIsClosedItem(item),
                ),
                // The request and the files stand in the feed, its first
                // entry: «из шапки задачи вынеси текст "Что надо сделать"
                // в ленту задачи в виде первого авторского комментария …
                // таким образом шапка станет меньше, а "Что надо сделать"
                // будет скроллиться вместе с лентой» (the owner's task
                // 115, 2026-12-05).
                if (task.archived && item.isEpic && task.tasks.isNotEmpty)
                  _epicTasks(context, words, task, grid, tab),
                if (item.isRelease)
                  ?_releaseTasks(context, words, task, grid, tab),
                if (problem != null)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: problem,
                  ),
              ],
            ),
          ),
        ),
        SizedBox(
          key: const ValueKey('tracker-heading-rule'),
          height: DrawerLine.thickness,
          child: ColoredBox(color: inks.rule),
        ),
      ],
    );
  }

  /// The line of [item]'s mode of work and the buttons of its card, but
  /// the one that opens this page, which the window's cards of the session's
  /// project hand it (`TrackerCardsOf.pageButtons`): «во вкладку задачи
  /// добавь все недостающие кнопки из карточки Задачи. покажи режим работы»
  /// (the owner's task 115, 2026-12-05), the card over its title gone. An
  /// item of another project, or one gone to the archive, has the mode
  /// alone. Each button a cell's line high, its own a little past it.
  ///
  /// A [closed] item, done, dropped or in the archive, has no mode, its
  /// buttons alone, and no line without them: «у закрытой задачи
  /// (выполнена, снята, в архиве) строку режима не показывать» (task 160).
  Widget? _workLine(
    BuildContext context,
    TrackerItem item,
    TrackerGrid grid,
    double lead, {
    required bool closed,
  }) {
    final buttons =
        TrackerCardsScope.of(context)
            ?.pageButtons(context, widget.project, widget.number) ??
        const <Widget>[];
    if (closed && buttons.isEmpty) return null;
    return Padding(
      key: const ValueKey('tracker-heading-work'),
      padding: EdgeInsets.only(left: lead),
      child: SizedBox(
        height: grid.cell.height,
        child: Row(
          children: [
            if (!closed)
              KeyedSubtree(
                key: const ValueKey('tracker-heading-mode'),
                child: TrackerModeChoice(
                  mode: item.mode,
                  keyPrefix: 'tracker-tab',
                  onChoose: _setsMode(item)
                      ? (mode) => unawaited(
                          _change(
                            TrackerSetMode(number: item.number, mode: mode),
                          ),
                        )
                      : null,
                ),
              ),
            if (!closed && buttons.isNotEmpty) SizedBox(width: grid.across(2)),
            for (final button in buttons)
              SizedBox(
                height: grid.cell.height,
                // As wide as the button, a line of the grid high.
                child: OverflowBox(
                  fit: OverflowBoxFit.deferToChild,
                  minHeight: 0,
                  maxHeight: rowActionHeight,
                  child: button,
                ),
              ),
          ],
        ),
      ),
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

  /// The task's tags after its folder's name, each `#tag`, a press on one
  /// narrowing To Do to the tasks of it ([TrackerBook.showTag]), then «edit»,
  /// or «add tags» alone when it has none; the field of the tags in their
  /// place while it is open ([_openTags]).
  Widget _tagLine(
    AppLocalizations words,
    TrackerItem item,
    TrackerGrid grid,
    TextStyle quiet,
    TextStyle hint,
  ) {
    if (_tagging) {
      return trackerGridField(
        key: const ValueKey('tracker-task-tags'),
        controller: _tags,
        focusNode: _tagsFocus,
        grid: grid,
        style: quiet,
        hint: words.trackerTagsHint,
        hintStyle: hint,
        ground: panelGround(Theme.of(context).brightness),
        textInputAction: TextInputAction.done,
        onSubmitted: (text) => unawaited(_sendTags(text)),
      );
    }
    if (item.tags.isEmpty && !_writable) return const SizedBox.shrink();
    return KeyedSubtree(
      key: const ValueKey('tracker-task-tag-line'),
      child: Row(
        // As wide as its words: the kind follows them (task 76).
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.tags.isNotEmpty)
            Flexible(
              child: TrackerTags(
                tags: item.tags,
                style: quiet,
                strutStyle: grid.strut,
                spacing: grid.cell.width,
                colour: quiet.color ?? hint.color!,
                shownColour: Theme.of(context).colorScheme.primary,
                shown: _tagsShown,
                lines: 2,
                onTag: (tag) => widget.book.pressTag(
                  widget.project,
                  tag,
                  shelf: _tagShelf(),
                ),
                keyOf: (tag) => ValueKey('tracker-task-tag-$tag'),
              ),
            ),
          if (_writable) ...[
            if (item.tags.isNotEmpty) SizedBox(width: grid.across(2)),
            TrackerActionWord(
              key: const ValueKey('tracker-task-tags-edit'),
              word: item.tags.isEmpty
                  ? words.trackerTagsAdd
                  : words.trackerActionEdit,
              onPressed: _openTags,
            ),
          ],
        ],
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
        Text(words.todoTrackerFiles, style: label, strutStyle: grid.strut),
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
                  message: words.todoTrackerDeleteFile,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      key: ValueKey('tracker-file-delete-$file'),
                      onTap: () => unawaited(_deleteFile(file)),
                      child: Text(' ×', style: label, strutStyle: grid.strut),
                    ),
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
    var at = trackerCellsOf(words.todoTrackerFiles);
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

  /// «Type: … ▾» of the task shown, on its own line over its epic's: «тип
  /// отдельной строкой над эпиком» (task 160). Its kind in words with no
  /// menu while the tab takes nothing; none for an epic or a release.
  Widget? _taskType(TrackerItem item, TrackerGrid grid) {
    if (item.isEpic || item.isRelease) return null;
    return Padding(
      key: const ValueKey('tracker-tab-type-line'),
      padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
      child: Align(
        alignment: Alignment.centerLeft,
        // «Тип задачи меняется выпадающим списком … На месте поля —
        // название типа текстом» (task 160).
        child: TrackerTypeMenu(
          type: _pressedType ?? item.type,
          keyPrefix: 'tracker-tab',
          onChoose: _writable ? (type) => unawaited(_setType(type)) : null,
        ),
      ),
    );
  }

  /// «Epic: … ▾» of the live task shown, on its own line under its kind's
  /// ([TrackerEpicChoice], task 82); none for an epic, a release, a closed
  /// task, or while the tab takes nothing.
  Widget? _taskEpic(TrackerItem item, TrackerGrid grid) {
    final list = widget.book.list(widget.project);
    if (item.isEpic ||
        item.isRelease ||
        trackerIsClosedItem(item) ||
        !_writable ||
        list == null) {
      return null;
    }
    return Padding(
      key: const ValueKey('tracker-tab-epic-line'),
      padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TrackerEpicChoice(
          epic: item.epic,
          epics: trackerOpenEpics(list),
          keyPrefix: 'tracker-tab',
          onGrid: true,
          onChoose: (epic) =>
              unawaited(_change(TrackerPlace(number: item.number, epic: epic))),
        ),
      ),
    );
  }

  /// «Release: … ▾» and «Found in release ▾» of the task shown, on its
  /// own line under its folder ([TrackerTaskReleaseButtons]); none for an
  /// epic or a release, with releases off, or while the tab takes nothing.
  Widget? _taskReleases(TrackerItem item, TrackerGrid grid) {
    final list = widget.book.list(widget.project);
    if (item.isEpic || item.isRelease || !_writable || list == null) {
      return null;
    }
    final releases = TrackerTaskReleases.of(
      list,
      widget.book.archive(widget.project),
    );
    if (!releases.on) return null;
    return Padding(
      key: const ValueKey('tracker-tab-releases'),
      padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TrackerTaskReleaseButtons(
          task: item,
          releases: releases,
          onChange: (change) => unawaited(_change(change)),
          onNewRelease: () => unawaited(_newRelease()),
          keyPrefix: 'tracker-tab',
          onGrid: true,
        ),
      ),
    );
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
    final label = grid.text.copyWith(
      color: timeColour(
        theme.brightness,
        consoleTheme(theme.brightness).foreground,
      ),
    );
    final link = grid.text.copyWith(color: claudeTheme(theme.brightness).link);
    final gap = SizedBox(width: grid.across(2));
    Widget row(TrackerReleaseTask member) {
      final number = member.number;
      final shown = live[number];
      final status = shown?.status;
      return Row(
        children: [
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
          if (shown != null && status != null) ...[
            gap,
            TrackerPill.status(
              theme,
              words,
              status,
              key: ValueKey('tracker-release-pill-$number'),
              stage: trackerStageName(shown, _workflow),
              waits: shown.waits,
              accepted: trackerAcceptedLast(
                shown,
                _workflow,
                heardLive: trackerHeardLive(shown, widget.book.sessions),
              ),
            ),
          ],
          if (presses) ...[
            gap,
            TrackerActionWord(
              key: ValueKey('tracker-release-take-out-$number'),
              word: words.trackerReleaseTakeOut,
              onPressed: () => unawaited(
                _change(TrackerMoveToRelease(number: number, release: null)),
              ),
            ),
            if (others.isNotEmpty) ...[
              gap,
              MenuAnchor(
                style: panelMenuStyle(theme),
                menuChildren: [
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
                          ),
                        ),
                      ),
                      child: Text(trackerReleaseName(words, release)),
                    ),
                ],
                builder: (context, menu, _) => TrackerActionWord(
                  key: ValueKey('tracker-release-move-$number'),
                  word: words.trackerReleaseMoveTo,
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                ),
              ),
            ],
          ],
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
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [for (final member in tasks) row(member)],
            ),
          ),
        ],
      ),
    );
  }

  /// The tasks of an archived epic, as the archive's index holds them:
  /// `#12 Title` each, a link that opens the task's tab. They scroll, a
  /// quarter of [tab] high at most.
  Widget _epicTasks(
    BuildContext context,
    AppLocalizations words,
    TrackerTask task,
    TrackerGrid grid,
    double tab,
  ) {
    final theme = Theme.of(context);
    final label = grid.text.copyWith(
      color: timeColour(
        theme.brightness,
        consoleTheme(theme.brightness).foreground,
      ),
    );
    final link = grid.text.copyWith(color: claudeTheme(theme.brightness).link);
    return Padding(
      key: const ValueKey('tracker-archived-tasks'),
      padding: EdgeInsets.only(left: grid.across(MdFrame.lead)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            words.trackerArchivedEpicTasks,
            style: label,
            strutStyle: grid.strut,
          ),
          _scrolling(
            _epicTasksScroll,
            _quarterOf(grid, tab),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final row in task.tasks)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      key: ValueKey('tracker-archived-task-${row.number}'),
                      onTap: () => widget.onOpenTask?.call(row.number),
                      child: Text(
                        '#${row.number} ${row.title}',
                        style: link,
                        strutStyle: grid.strut,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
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
      title: words.todoTrackerDeleteCommentTitle,
      body: words.todoTrackerDeleteCommentBody,
    );
    if (!deletes || !mounted) return false;
    return _change(
      TrackerDeleteEntry(
        number: widget.number,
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
      title: words.todoTrackerDeleteFileTitle(name),
      body: words.todoTrackerDeleteFileBodyKept,
    );
    if (!deletes || !mounted) return false;
    return _change(TrackerDeleteFile(number: widget.number, name: name));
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
      title: words.todoTrackerRemoveImageTitle,
      body: words.todoTrackerRemoveImageBody,
    );
    if (!removes || !mounted) return;
    await _change(
      TrackerEditEntry(
        number: widget.number,
        entry: named.entry,
        at: named.at,
        author: named.author,
        keep: [
          for (final picture in pictures)
            if (picture != name) picture,
        ],
      ),
    );
  }

  /// Whether the owner says yes to [title]: «Delete» or «Cancel».
  Future<bool> _confirm({required String title, required String body}) async {
    final words = AppLocalizations.of(context)!;
    final yes = await showDialog<bool>(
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
            child: Text(words.todoTrackerDeleteCommentConfirm),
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
                      words.todoTrackerReplyingTo(sign),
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
        _cross(
          grid,
          key: const ValueKey('tracker-field-bar-cancel'),
          tooltip: words.stopCancel,
          colour: foreground,
          onTap: _stopEdit,
        ),
      ],
    );
  }

  /// A × in two cells of the grid, its sign in the middle of the first.
  static Widget _cross(
    TrackerGrid grid, {
    required Key key,
    required String tooltip,
    required Color colour,
    required VoidCallback onTap,
  }) => Tooltip(
    message: tooltip,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: grid.across(2),
          height: grid.cell.height,
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: grid.cell.width,
              child: Center(
                child: AgentMark(
                  AgentSign.cross,
                  size: grid.cell.width,
                  color: colour,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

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
    final thumb = _thumbOf(grid);
    // Whole rows, a third of the [tab] at most: in a low tab fifteen lines
    // of pictures pushed the field's three past its bottom.
    final thumbsRows = tab.isFinite
        ? math.min(_thumbsRows, (tab / 3 / grid.cell.height).floor())
        : _thumbsRows;
    final pasted = _pasted;
    final open = !task.item.duplicate;

    // A picture waiting, as a thumbnail, its × in the cells after it.
    Widget waiting({
      required Key key,
      required Key remove,
      required String path,
      required String name,
      required VoidCallback onRemove,
    }) => Row(
      key: key,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: thumb.width,
          height: thumb.height,
          child: Image.file(
            File(path),
            cacheWidth: _thumbAt(path, thumb)?.width,
            cacheHeight: _thumbAt(path, thumb)?.height,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) =>
                Text(name, style: quiet, strutStyle: grid.strut),
          ),
        ),
        _cross(
          grid,
          key: remove,
          tooltip: words.todoTrackerRemoveImage,
          colour: foreground,
          onTap: onRemove,
        ),
      ],
    );

    // The thumbnails of [paths], a cell apart across and a line down, a
    // blank line under them.
    Widget thumbs(Key key, List<Widget> children) => Padding(
      padding: EdgeInsets.only(bottom: grid.cell.height),
      child: Wrap(
        key: key,
        spacing: grid.cell.width,
        runSpacing: grid.cell.height,
        children: children,
      ),
    );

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
                    child: ConstrainedBox(
                      key: const ValueKey('tracker-thumbs'),
                      constraints: BoxConstraints(
                        maxHeight: grid.down(thumbsRows),
                      ),
                      child: Scrollbar(
                        controller: _thumbScroll,
                        child: SingleChildScrollView(
                          controller: _thumbScroll,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_kept.isNotEmpty)
                                thumbs(const ValueKey('tracker-kept'), [
                                  for (final (index, name) in _kept.indexed)
                                    waiting(
                                      key: ValueKey('tracker-kept-$index'),
                                      remove: ValueKey(
                                        'tracker-kept-remove-$index',
                                      ),
                                      path: '${task.folder}/$name',
                                      name: name,
                                      onRemove: () {
                                        setState(() {
                                          _kept = [
                                            for (final kept in _kept)
                                              if (kept != name) kept,
                                          ];
                                          _tooMany = false;
                                        });
                                        _keepDraft();
                                      },
                                    ),
                                ]),
                              if (pasted.isNotEmpty)
                                thumbs(const ValueKey('tracker-pasted'), [
                                  for (final (index, path) in pasted.indexed)
                                    waiting(
                                      key: ValueKey('tracker-pasted-$index'),
                                      remove: ValueKey(
                                        'tracker-pasted-remove-$index',
                                      ),
                                      path: path,
                                      name: path.split('/').last,
                                      onRemove: () => setState(() {
                                        _letPictureGo(path);
                                        _tooLarge = false;
                                        _tooMany = false;
                                      }),
                                    ),
                                ]),
                            ],
                          ),
                        ),
                      ),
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
                              _cross(
                                grid,
                                key: ValueKey(
                                  'tracker-file-waiting-remove-$index',
                                ),
                                tooltip: words.todoTrackerRemoveWaitingFile,
                                colour: foreground,
                                onTap: () => setState(() {
                                  _attached = [
                                    for (final waiting in _attached)
                                      if (waiting != path) waiting,
                                  ];
                                  _filesTooLarge = const [];
                                  _tooManyFiles = false;
                                }),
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
                      words.todoTrackerFileTooLarge(_filesTooLarge.join(', ')),
                      key: const ValueKey('tracker-file-too-large'),
                      style: error,
                      strutStyle: grid.strut,
                    ),
                  ),
                if (_tooManyFiles)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: Text(
                      words.todoTrackerTooManyFiles(trackerMostFiles),
                      key: const ValueKey('tracker-file-too-many'),
                      style: error,
                      strutStyle: grid.strut,
                    ),
                  ),
                if (_tooLarge)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: Wrap(
                      spacing: grid.cell.width,
                      children: [
                        Text(
                          _shrinkFailed
                              ? words.todoTrackerImageShrinkFailed
                              : words.todoTrackerImageTooLarge,
                          key: const ValueKey('tracker-image-too-large'),
                          style: error,
                          strutStyle: grid.strut,
                        ),
                        if (!_shrinkFailed && _tooLargeSources.isNotEmpty)
                          MouseRegion(
                            cursor: _shrinking
                                ? MouseCursor.defer
                                : SystemMouseCursors.click,
                            child: GestureDetector(
                              key: const ValueKey('tracker-image-shrink'),
                              onTap: _shrinking
                                  ? null
                                  : () => unawaited(_shrink()),
                              child: Text(
                                words.todoTrackerImageShrink,
                                style: grid.text.copyWith(
                                  color: _shrinking
                                      ? quiet.color
                                      : consoleAccent(brightness),
                                  decoration: TextDecoration.underline,
                                ),
                                strutStyle: grid.strut,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_tooMany)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: Text(
                      words.todoTrackerTooManyPictures(trackerMostPictures),
                      key: const ValueKey('tracker-image-too-many'),
                      style: error,
                      strutStyle: grid.strut,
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
              hint: words.todoTrackerCommentHint,
              hintStyle: quiet,
              ground: consoleTheme(brightness).background,
              maintainHintSize: false,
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
/// in the summary's task's ([task]); and the line under the heading in
/// History's line's ([rule]), as the summary's over History's page. «ответы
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
