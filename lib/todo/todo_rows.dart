import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart';
import '../window/window_controller.dart';
import '../window/window_layout.dart';
import 'todo_book.dart';
import 'todo_marks.dart';
import 'todo_merge.dart';
import 'todo_pane.dart';
import 'todo_row_parts.dart';
import 'todo_text.dart';

/// The tasks of [document] as rows, their words whole and their comment, if
/// any, under them, as the panel's To Do block and the To Do by the console
/// both show them.
///
/// The file's `#` headings are small captions over their own tasks, and nothing
/// else of the file is shown. A box ticks or opens its task in the document,
/// which every view of the file follows. A press going down on a task's words
/// turns them, at once and with no splash, into a field holding them, of as
/// many lines as they wrap to: Enter or the keys going elsewhere put the new
/// words in the file, Escape leaves it as it was, and Enter on no words takes
/// the task away; so does the × of the row under the pointer. Words left as
/// they were leave the line as it was. A comment stands small and quiet under
/// the words, a paragraph a line, a little apart; a press going down on it
/// opens a field of as many lines, at once and with no splash: Shift-Enter
/// there is a new paragraph, Enter or the keys going elsewhere put the comment
/// in the file ([noteTodo]), Escape leaves it as it was, and no comment takes
/// it away. The words and the comment are one text: Shift-Enter in the words'
/// field cuts them at the caret, the words after it going first in the comment,
/// and opens the comment's field at its start; Backspace at the start of that
/// field joins its first paragraph to the words ([reworkTodo]), Up on its first
/// line goes to the last line of the words, and Down on the last line of the
/// words goes to the first of the comment, made when there is none, the caret
/// across from where it stood. A press on the words or a comment puts the caret
/// where it lands, a second pointer going down meanwhile opens nothing, and
/// neither field moves the rows as it opens. The bubble beside the × of the row
/// under the pointer opens an empty comment's field, and stands only while the
/// task has no comment: the owner's word of 2026-10-30, «показывай кнопку
/// комментария только, когда комментария ещё нет». A comment the app does not
/// edit ([TodoItem.noteFixed]) takes no press, and one field is open at a time. Tab, Shift-Tab, Enter,
/// Escape and the arrows never take the keys out of the rows. The done tasks
/// stand folded under «Done (N)» ([WindowLayout.todoDoneOpen]), and the last
/// row is «New task», whose Enter adds a task at the end of the file, on
/// [newFocus] when given.
///
/// Only a document that is [TodoReady] is edited. In a [TodoConflict] the rows
/// stay and take no press, and with [conflictLine] a line under them says where
/// to choose; without it the choice stands over the rows ([TodoConflictBar]).
/// The task a field was opened on found no more at its line with its words,
/// ticked under a folded «Done», or the document in a conflict, the field
/// closes and nothing is written; so does the comment's field once its comment
/// changed outside. The pending edit is written when the keys leave the rows.
///
/// A press is the task's its pointer went down on: a field it takes the keys
/// from writes before the press comes up, and the lines that write moves do not
/// hand the press to another task.
class TodoRows extends StatefulWidget {
  const TodoRows({
    super.key,
    required this.document,
    required this.window,
    this.newFocus,
    this.conflictLine = true,
    this.onSend,
    this.sessions,
  });

  /// A document [TodoReady] or in a [TodoConflict].
  final TodoDocument document;

  /// Whether the done tasks are folded, for every view of the window.
  final WindowController window;

  /// The node of «New task»; the rows' own when null.
  final FocusNode? newFocus;

  final bool conflictLine;

  /// Takes a task to the session's console, its words after the file it is
  /// from ([AppLocalizations.todoSentTask]) and its comment below: the
  /// owner's word of 2026-10-30, «нужна кнопка переноса задачи в консоль
  /// сессии», and of what it types, «нужна какая-то приписка, чтобы агент
  /// понял, что это задача». The task stays as it was. No button on the tabs
  /// when null.
  ///
  /// A Command-click only puts the task into the prompt, a new line after
  /// it, for the next one to join: «в ToDo при нажатии на треугольник при
  /// нажатой Cmd отправлять без Enter» (the owner's TODO.md, 2026-11-15),
  /// «без Enter, но с переводом строки, чтобы потом вставить следующую
  /// задачу» (the owner, the same day).
  final TodoSend? onSend;

  /// The sessions a task goes to by [onSend] and went to before: the panel's
  /// to tell. A task taken to one wears its sign at the right of its row
  /// until it is ticked, by the owner's word of 2026-11-03, «придумай способ
  /// помечать задачу ToDo после отправки агенту», and the plan he took the
  /// same day: the sign the session's row wears, its name and the time under
  /// the pointer, and a press that brings its console up. The mark is the
  /// window's ([WindowLayout.todoSent]), not the file's. Without them a task
  /// sent wears the sign of a send.
  final TodoSessions? sessions;

  @override
  State<TodoRows> createState() => _TodoRowsState();
}

/// What [TodoRows] is told of the sessions of the panel ([TodoRows.sessions]).
class TodoSessions {
  const TodoSessions({
    required this.shown,
    required this.markOf,
    required this.open,
  });

  /// The row of the session the centre shows, as the panel has it now: its
  /// id and its name; null when it has none for it.
  final ({String id, String name})? Function() shown;

  /// The sign the row of the session [id] wears now; null once the panel has
  /// no row for it.
  final Widget? Function(BuildContext context, String id) markOf;

  /// Brings up what the row of the session [id] brings up when pressed.
  final void Function(String id) open;
}

class _TodoRowsState extends State<TodoRows> {
  /// Around all the rows: the keys stay here once a field they were in
  /// closes.
  final _home = FocusNode(debugLabel: 'todo rows', skipTraversal: true);

  final _newTask = TextEditingController();
  FocusNode? _ownNewFocus;

  /// Whether a new task is being typed: from its first letter until it is
  /// added, dropped or the keys leave it. Meanwhile «New task» stands where
  /// its task will go ([addTodoOnTop]) and «No tasks» is gone: the owner's
  /// word of 2026-11-12, «когда я начинаю писать новую задачу, сразу должна
  /// пропадать надпись "Задач нет" и пункт сразу перемещаться вниз на своё
  /// место. и таком режиме оставаться, пока я не выйду из редактирования
  /// задачи (сохраню или отменю)».
  var _newTyped = false;

  /// Around «New task», so that it keeps its state, the keys and the text
  /// input among them, as it moves between the top of the rows and the
  /// place of its task.
  final _newFieldKey = GlobalKey(debugLabel: 'todo new task field');

  /// The words of the task being edited, in a field of their own.
  final _words = TextEditingController();
  final _wordsFocus = FocusNode(debugLabel: 'todo words');

  /// The task the words' field was opened on, as it was read then.
  TodoItem? _editing;

  /// Whether the words' field had the keys since it was opened: losing them
  /// then puts the words in the file.
  var _wordsHeld = false;

  /// Whether the words' field keeps the caret it was opened with when it
  /// takes the keys, rather than selecting all, as a field of one line on
  /// the desktop does.
  var _wordsCaretKept = false;

  /// The task a pointer last went down on, its line and words as its row
  /// was built then, followed through every change of the text since
  /// ([_followPress]). A field, of these rows or of another view of the
  /// file, writes as the pointer goes down elsewhere, before the press comes
  /// up, and the lines below its task move: the press is the task's it went
  /// down on, not the one built at that line since, or no longer found there.
  /// [place] is its row's, which takes the press when it comes up.
  ({int place, int line, String text})? _press;

  /// The text [_press]'s line is a line of.
  String? _pressSeen;

  /// The marks of tasks sent ([WindowLayout.todoSent]) [_marks] last
  /// placed, the text it placed them in, and where they went.
  TodoMarks? _marksKept;
  String? _marksText;
  TodoMarks? _marksPlaced;

  /// The pointer the press of [_press] is down with: another going down
  /// meanwhile does not take it.
  int? _pressPointer;

  /// Around the open field, words' or comment's, so that it keeps its state
  /// and its text input when its task's place among the tasks changes, a
  /// task come or gone above its line, and its row is another's.
  final _wordsFieldKey = GlobalKey(debugLabel: 'todo words field');
  final _noteFieldKey = GlobalKey(debugLabel: 'todo note field');

  /// The comment of the task being edited, in a field of its own of as
  /// many lines as it has. Only one field is open, this one or the words'.
  final _note = TodoNoteController();
  final _noteFocus = FocusNode(debugLabel: 'todo note');

  /// The task the comment's field was opened on, as it was read then.
  TodoItem? _noting;

  /// The text the task of the field open, words' or comment's, was read
  /// from or last followed through ([_followEdited]).
  String? _fieldSeen;

  /// The project whose «Done» was read last ([WindowLayout.blocksPlace]).
  late String _projectSeen = widget.window.layout.blocksPlace;

  /// Whether the comment's field had the keys since it was opened: losing
  /// them then puts the comment in the file.
  var _noteHeld = false;

  /// The place among the tasks of the one under the pointer, which shows
  /// its tab ([_tab]).
  int? _hovered;

  /// Where the pointer was last seen over the rows, for the way to a tab to
  /// start from ([_leftRow]).
  Offset? _pointerAt;

  /// How near the tab the pointer came on its way to it from the row with
  /// the tab, if it is on one: the tab stands over the row above, and the way
  /// to it crosses that row. While no move takes the pointer further from the
  /// tab ([todoNearer]), the tab stays with its row, as a card waits for the
  /// pointer on its way: the owner's word of 2026-11-06, «при попытке попасть
  /// указателем на ручку, мышка переходит кратковременно на верхний ряд.
  /// можем избежать этого, как сейчас с карточкой?».
  ///
  /// Not the card's triangle: a tab sixteen points tall far at the right end
  /// of the row makes that a strip a few points tall, which a hand going up
  /// before it goes right leaves at once. His word on it: «иногда
  /// переключается, иногда нет. логику не увидел».
  double? _wayLeft;

  /// The place of the row the pointer is over on its way, which takes the
  /// tab once the way ends ([_follow]); none over no row.
  int? _wayOver;

  /// The place of the row the pointer left the tab of, on its way back to
  /// that row over the row above; none on the way to the tab. The way back
  /// is kept as the way there is: the owner's word of 2026-11-06, «сделай,
  /// чтобы и обратно можно было переходить без перескока на соседнюю».
  int? _wayBack;
  Timer? _wayTimer;

  /// Each row by its place among the tasks, and the tab ([_tab]) of the
  /// row with it, [_downAt] or [_hovered]: the tab stands over the rows,
  /// where it takes the presses over the row above. An anchor of its own to
  /// each row, as an anchor handed from row to row loses its row's size.
  final _anchors = <int, TodoRowAnchor>{};

  TodoRowAnchor _anchorAt(int place) =>
      _anchors.putIfAbsent(place, TodoRowAnchor.new);

  /// The place among the tasks of the one whose × a pointer is down on: the
  /// × stays while the press lasts, though a field's write slid its row
  /// from under the pointer.
  int? _downAt;

  /// Where on the screen the press of [_press] went down.
  Offset? _pressAt;

  /// The task the grip on its tab ([_grip]) is down on, read from the text
  /// once the field open wrote; null once the press comes up.
  TodoItem? _gripped;

  /// The task its grip carries, while it does, and the lines of the tasks
  /// it may be put before or after ([todoSiblings]), itself among them.
  TodoItem? _carrying;
  Set<int> _among = const {};

  /// How wide the row of the task carried and its tab stood as the carrying
  /// started ([_carried]).
  ({double row, double tab})? _carryWidths;

  /// Whether the tab of the row under the pointer stands in the first line
  /// of its words, at its right end, rather than over it ([_fitsInline]),
  /// and whether it did on the task carried when the carrying started.
  bool _tabInline = false;
  bool _carryInline = false;

  /// The tab with the grip ([_tab]): what the grip carries hangs under the
  /// pointer as the row and its tab stood ([_carryAnchor]).
  final _tabKey = GlobalKey(debugLabel: 'todo tab');

  /// Whether the task carried is nested under none and may be put first in
  /// a section by dropping it on its heading ([moveTodoInto]).
  var _carryIntoSections = false;

  /// The heading being renamed, in a field of its own, as it was read then
  /// and found again since ([_headingNear]).
  TodoHeading? _naming;
  final _headingWords = TextEditingController();
  final _headingFocus = FocusNode(debugLabel: 'todo heading');
  final _headingFieldKey = GlobalKey(debugLabel: 'todo heading field');

  /// Whether the heading's field had the keys since it was opened: losing
  /// them then puts the words in the file.
  var _headingHeld = false;

  /// The section whose «+» opened a field for a task to add last among its
  /// own ([addTodoIn]), found again since ([_headingNear]).
  TodoHeading? _addingTo;
  final _sectionTask = TextEditingController();
  final _sectionTaskFocus = FocusNode(debugLabel: 'todo section task');
  var _sectionTaskHeld = false;

  /// «New section».
  final _newSection = TextEditingController();
  final _newSectionFocus = FocusNode(debugLabel: 'new-section');

  /// The line of the heading under the pointer, which shows its buttons.
  int? _captionHovered;

  /// The line of the heading whose × has its menu open ([_sectionRemove]):
  /// the row keeps its buttons while the pointer is over the menu, or the ×
  /// would go from under it and take the menu with it.
  int? _sectionMenuFor;

  /// The heading whose grip a pointer is down on, and where its row stood
  /// on the screen then: what the grip carries hangs under the pointer as
  /// the row stood.
  TodoHeading? _grippedSection;
  RenderBox? _grippedRow;

  /// The section its grip carries, while it does, and the lines of the
  /// headings it may be put before or after ([todoSectionSiblings]), its own
  /// among them.
  TodoHeading? _carryingSection;
  Set<int> _sectionsAmong = const {};
  double? _sectionCarryWidth;

  /// How far down what a grip carries its middle stands, the middle of the
  /// first line of a task's words under its tab or of a heading's row: what
  /// the rows it is over aim by, and from the pointer down to it, [_aimShift],
  /// where the drag looks for them. The owner's word of 2026-11-01, «копия
  /// встаёт под разделом B, когда я его уже проехал ... может причина в том,
  /// что сейчас задачи имеют этот выступ для кнопок»: the tab over the words
  /// put the pointer a row higher than what is carried.
  double _aimDepth = todoTabHeight / 2;
  Offset _aimShift = Offset.zero;

  /// The text as an undo or a redo that could not be made left it; its
  /// note ([_history]) stands while the text is still that.
  String? _refusedAt;

  /// Where on the screen the press of a × that just took a task away went
  /// down, for [kDoubleTapTimeout]: a press near it meanwhile is the second
  /// click of a double one, and lands on nothing in the rows ([TodoSwallow]),
  /// whichever row a field's write and the removal slid under it.
  Offset? _removedNear;
  Timer? _removedNearEnds;

  /// What the rows read of the window's layout: the file's folds and sent
  /// tasks, whether «Done» is open, and the project it is open in. The rows
  /// follow it and nothing else of the window, which changes on every drag of
  /// a divider.
  late ValueListenable<Object?> _layoutPart = _watchLayout();

  ValueListenable<Object?> _watchLayout() {
    final path = widget.document.path;
    return widget.window.watch(
      (layout) => (
        layout.todoFolded[path],
        layout.todoDoneOpen,
        layout.todoSent[path],
        layout.blocksPlace,
      ),
    );
  }

  FocusNode get _newFocus =>
      widget.newFocus ?? (_ownNewFocus ??= FocusNode(debugLabel: 'new-task'));

  @override
  void initState() {
    super.initState();
    widget.document.addListener(_followEdited);
    _layoutPart.addListener(_followEdited);
    _wordsFocus.addListener(_wordsFocusChanged);
    _noteFocus.addListener(_noteFocusChanged);
    _headingFocus.addListener(_headingFocusChanged);
    _sectionTaskFocus.addListener(_sectionTaskFocusChanged);
    _newTask.addListener(_newTaskChanged);
  }

  /// A new task is being typed once «New task» holds a letter, and stays so
  /// while the field keeps the keys, emptied or not; see [_newTyped].
  void _newTaskChanged() {
    final typed = _newTask.text.isNotEmpty || (_newTyped && _newFocus.hasFocus);
    if (typed != _newTyped) setState(() => _newTyped = typed);
  }

  /// The new task added or dropped: «New task» goes back over the rows.
  void _newTaskEnded() {
    if (_newTyped) setState(() => _newTyped = false);
  }

  /// [words] typed into «New task» go into [document] as a task, last
  /// before its first section ([addTodoOnTop]), once the edit in hand is
  /// through: the field let go of, the rows gone
  /// or the file switched. The owner's word of 2026-11-01, «черновик не надо
  /// делать - сохраняй сразу при выходе».
  static void _appendLater(TodoDocument document, String words) {
    if (words.trim().isEmpty) return;
    scheduleMicrotask(() {
      if (document.state is! TodoReady) return;
      if (addTodoOnTop(document.text, words) case (:final text, line: _)) {
        document.edit(text);
      }
    });
  }

  @override
  void didUpdateWidget(TodoRows old) {
    super.didUpdateWidget(old);
    if (!identical(old.window, widget.window) ||
        old.document.path != widget.document.path) {
      _layoutPart.removeListener(_followEdited);
      _layoutPart = _watchLayout()..addListener(_followEdited);
    }
    if (identical(old.document, widget.document)) return;
    old.document.removeListener(_followEdited);
    widget.document.addListener(_followEdited);
    // Words typed for one file go to it, as when the rows go, and never to
    // the next; a file moved to TODO.md hands them on to it (movedTo).
    if (_editing case final item?) {
      if (_wordsFocus.hasFocus) _home.requestFocus();
      _renameLater(old.document, item, _words.text);
    }
    if (_noting case final item?) {
      if (_noteFocus.hasFocus) _home.requestFocus();
      _noteLater(old.document, item, _note.text);
    }
    if (_naming case final heading?) {
      if (_headingFocus.hasFocus) _home.requestFocus();
      _nameLater(old.document, heading, _headingWords.text);
    }
    if (_addingTo case final heading?) {
      if (_sectionTaskFocus.hasFocus) _home.requestFocus();
      _addLater(old.document, heading, _sectionTask.text);
    }
    _naming = null;
    _headingHeld = false;
    _addingTo = null;
    _sectionTaskHeld = false;
    _sectionTask.clear();
    _captionHovered = null;
    _grippedSection = null;
    _grippedRow = null;
    _carryingSection = null;
    _sectionsAmong = const {};
    _sectionCarryWidth = null;
    _carryIntoSections = false;
    _editing = null;
    _wordsHeld = false;
    _noting = null;
    _noteHeld = false;
    _press = null;
    _pressSeen = null;
    _pressPointer = null;
    _pressAt = null;
    _downAt = null;
    _hovered = null;
    _endWay();
    _gripped = null;
    _carrying = null;
    _among = const {};
    _carryWidths = null;
    _refusedAt = null;
    // The file moved to TODO.md: the task being typed is the next one's.
    if (identical(old.document.movedTo, widget.document)) return;
    if (_newTask.text.isEmpty) return;
    // Another file: what was typed goes to the file it was typed for.
    _appendLater(old.document, _newTask.text);
    // The field is built in this very frame; it is cleared after it.
    final document = widget.document;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(widget.document, document)) _newTask.clear();
    });
  }

  @override
  void dispose() {
    _removedNearEnds?.cancel();
    _wayTimer?.cancel();
    widget.document.removeListener(_followEdited);
    _layoutPart.removeListener(_followEdited);
    _wordsFocus.removeListener(_wordsFocusChanged);
    _noteFocus.removeListener(_noteFocusChanged);
    _headingFocus.removeListener(_headingFocusChanged);
    _sectionTaskFocus.removeListener(_sectionTaskFocusChanged);
    // The rows going is the keys going: the words still go to the file, and
    // so do the comment, a heading's words, a section's new task and the
    // new task.
    _appendLater(widget.document, _newTask.text);
    if (_editing case final item?) {
      _renameLater(widget.document, item, _words.text);
    }
    if (_noting case final item?) {
      _noteLater(widget.document, item, _note.text);
    }
    if (_naming case final heading?) {
      _nameLater(widget.document, heading, _headingWords.text);
    }
    if (_addingTo case final heading?) {
      _addLater(widget.document, heading, _sectionTask.text);
    }
    _headingWords.dispose();
    _headingFocus.dispose();
    _sectionTask.dispose();
    _sectionTaskFocus.dispose();
    _newSection.dispose();
    _newSectionFocus.dispose();
    _home.dispose();
    _newTask.dispose();
    _ownNewFocus?.dispose();
    _words.dispose();
    _wordsFocus.dispose();
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  /// The field closes, writing nothing, once its row is no longer built:
  /// the task is no longer at its line with its words, the document can no
  /// longer be edited, or the task is done, from outside or under a fold
  /// just closed, while the done tasks are folded. The keys it had stay in
  /// the rows: a field gone from the tree with them would leave them to
  /// whatever had them before, a terminal beside the rows.
  ///
  /// The comment's field closes too once the comment is no longer the one
  /// it was opened on, or is one the app does not edit: the comment written
  /// outside stays, as the words written outside do.
  ///
  /// A task moved, lines come or gone above it, is no longer the one at its
  /// line, though one of the same words came there: the words typed would
  /// go to that one.
  ///
  /// The one field that writes as it closes is of a done task when the centre
  /// goes to a project whose «Done» is folded: the window tells the place
  /// before these rows get that project's file, and nobody folded anything
  /// over the words.
  void _followEdited() {
    _followPress();
    _followMarks();
    final project = widget.window.layout.blocksPlace;
    final left = project != _projectSeen;
    _projectSeen = project;
    final seen = _fieldSeen;
    final text = widget.document.text;
    _fieldSeen = text;
    bool moved(TodoItem item) =>
        seen != null &&
        seen != text &&
        todoLineAfter(seen, text, item.line) != item.line;
    if (_editing case final item?
        when moved(item) || _stillShown(item) == null) {
      if (left && !moved(item)) {
        _renameLater(widget.document, item, _words.text);
      }
      _close();
    }
    if (_noting case final item?) {
      final again = _stillShown(item);
      if (again == null ||
          moved(item) ||
          again.note != item.note ||
          again.noteFixed) {
        if (left && again == null && !moved(item)) {
          _noteLater(widget.document, item, _note.text);
        }
        _closeNote();
      }
    }
    // A heading's fields follow it as the lines over it move, and close once
    // it is gone or the file can no longer be edited.
    if (_naming case final heading?) {
      final again = _headingNear(heading);
      if (again == null) {
        _closeHeading();
      } else {
        _naming = again;
      }
    }
    if (_addingTo case final heading?) {
      final again = _headingNear(heading);
      if (again == null) {
        _closeSectionTask();
      } else {
        _addingTo = again;
      }
    }
  }

  /// [built] found in the text now, if it can be edited: the heading of its
  /// level and words nearest to its line. A field's write moves the lines
  /// under it, and takes no heading away but its own.
  TodoHeading? _headingNear(TodoHeading built) {
    final document = widget.document;
    if (document.state is! TodoReady) return null;
    TodoHeading? near;
    for (final heading in todoHeadings(document.text)) {
      if (heading.level != built.level || heading.text != built.text) continue;
      if (near == null ||
          (heading.line - built.line).abs() < (near.line - built.line).abs()) {
        near = heading;
      }
    }
    return near;
  }

  void _headingFocusChanged() {
    if (_headingFocus.hasFocus) {
      _headingHeld = true;
      return;
    }
    if (!_headingHeld) return;
    _headingHeld = false;
    _commitHeading();
  }

  void _sectionTaskFocusChanged() {
    if (_sectionTaskFocus.hasFocus) {
      _sectionTaskHeld = true;
      return;
    }
    if (!_sectionTaskHeld) return;
    _sectionTaskHeld = false;
    _addInSection(stay: false);
  }

  /// Every field open puts what it holds in the file: the words, the
  /// comment, a heading's words and a section's new task.
  void _commitAll() {
    _commit();
    _commitNote();
    _commitHeading();
    _addInSection(stay: false);
  }

  /// [_press] through a change of the text, whoever made it: its task's line
  /// where the lines above it moved, or none once its line went
  /// ([todoLineAfter]). The edit tells the listeners before the field that
  /// made it goes on, so its own write is followed here too.
  void _followPress() {
    final press = _press;
    final seen = _pressSeen;
    final text = widget.document.text;
    if (press == null || seen == null || seen == text) return;
    _pressSeen = text;
    final line = press.line < 0 ? null : todoLineAfter(seen, text, press.line);
    _press = (place: press.place, line: line ?? -1, text: press.text);
  }

  /// The marks of tasks sent ([WindowLayout.todoSent]) placed in the text
  /// now ([followTodoMarks]), from the text they were placed in last: the
  /// text of the moment before, or of a view of the file closed long ago.
  TodoMarks? get _marks {
    final kept = widget.window.layout.todoSent[widget.document.path];
    final text = widget.document.text;
    if (kept == null) return null;
    if (!identical(kept, _marksKept) || text != _marksText) {
      _marksKept = kept;
      _marksText = text;
      _marksPlaced = followTodoMarks(kept, text);
    }
    return _marksPlaced;
  }

  /// The marks of tasks sent through a change of the text, wherever it
  /// came from, kept where they went ([_marks]) with the text they are
  /// placed in now, though none of them moved: the next change is read
  /// against the text of the moment before it. Kept with the text they were
  /// sent in, a task written below the one sent since then made its
  /// deletion a run replaced at the mark's line by that task, and the mark
  /// went to it (the owner, 2026-11-09: «я удалил задачу, выделенную
  /// зеленым … и зеленый цвет перешёл на следующую задачу. я отменил - цвет
  /// не вернулся»).
  void _followMarks() {
    final document = widget.document;
    if (document.state is! TodoReady) return;
    final kept = widget.window.layout.todoSent[document.path];
    final placed = _marks;
    if (kept == null || placed == null) return;
    if (placed.text == kept.text && listEquals(placed.marks, kept.marks)) {
      return;
    }
    widget.window.setTodoSent(document.path, placed);
  }

  /// The mark of [item] sent, if it was.
  TodoSent? _sentOf(TodoItem item) {
    for (final mark in _marks?.marks ?? const <TodoSent>[]) {
      if (mark.line == item.line) return mark;
    }
    return null;
  }

  /// [item] taken to the session by [send], and marked as taken to the
  /// session the centre shows. The marks of words no longer in the file go.
  void _send(TodoSend send, AppLocalizations words, TodoItem item) {
    final now = !primaryHeld();
    act(Act(OwnerAction.todoPress, what: ActOf.toSession, on: now));
    final typed = _sent(words, item);
    final window = widget.window;
    final path = widget.document.path;
    final at = clock.now();
    var dropped = false;
    void unmark() {
      dropped = true;
      final kept = window.layout.todoSent[path];
      if (kept == null) return;
      final marks = [
        for (final mark in kept.marks)
          if (mark.at != at || mark.words != item.text) mark,
      ];
      if (marks.length == kept.marks.length) return;
      window.setTodoSent(path, TodoMarks(text: kept.text, marks: marks));
    }

    if (!send(now ? typed : '$typed\n', send: now, onDropped: unmark)) {
      // A codex with a list on its screen, not its composer: nothing went,
      // and the row says nothing went.
      unawaited(SystemSound.play(SystemSoundType.alert));
      return;
    }
    // Dropped as it was taken: no mark of a send that never went.
    if (dropped) return;
    final text = widget.document.text;
    final tasks = todoItems(text);
    final task =
        tasks
            .where((t) => t.line == item.line && t.text == item.text)
            .firstOrNull ??
        tasks.where((t) => t.text == item.text).firstOrNull;
    final shown = widget.sessions?.shown();
    widget.window.setTodoSent(
      path,
      TodoMarks(
        text: text,
        marks: [
          for (final mark in _marks?.marks ?? const <TodoSent>[])
            if (mark.line case final line? when line != task?.line) mark,
          TodoSent(
            words: item.text,
            line: task?.line,
            session: shown?.id,
            name: shown?.name,
            at: at,
          ),
        ],
      ),
    );
  }

  /// The sign at the right of [item]'s row, sent as [sent] says
  /// ([TodoRows.sessions]): the sign its session's row wears, which a press
  /// brings up; the robot that ended for one the panel no longer has, and
  /// the sign of a send for none.
  Widget _sentMark(
    BuildContext context,
    AppLocalizations words,
    TodoItem item,
    TodoSent sent,
  ) {
    final theme = Theme.of(context);
    final sessions = widget.sessions;
    final id = sent.session;
    final live = id == null ? null : sessions?.markOf(context, id);
    final at = sent.at.toLocal();
    final today = clock.now();
    final time =
        at.year == today.year && at.month == today.month && at.day == today.day
        ? formatClockTime(words, at)
        : formatDayAndTime(words, at);
    final name = sent.name;
    final tooltip = name == null
        ? words.todoSentAt(time)
        : live == null
        ? words.todoSentGone(name, time)
        : words.todoSentTo(name, time);
    final still = quieted(theme, theme.textTheme.bodySmall)?.color;
    final sign = SizedBox.square(
      dimension: todoSentSize,
      child: FittedBox(
        child:
            live ??
            AgentMark(
              id == null ? AgentSign.play : AgentSign.ended,
              color: still,
            ),
      ),
    );
    const size = Size(todoMarkWidth, rowActionHeight);
    return Padding(
      key: ValueKey('todo-sent-${item.line}'),
      padding: const EdgeInsets.only(left: todoMarkGap),
      child: live == null || sessions == null
          ? SizedBox.fromSize(
              size: size,
              child: Tooltip(
                message: tooltip,
                waitDuration: buttonTooltipWait,
                child: Center(child: sign),
              ),
            )
          // Lit under the pointer as the buttons of the tab are.
          : HoverGround(
              child: SmallButton(
                size: size,
                tooltip: tooltip,
                act: Act(OwnerAction.sessionOpen, row: id),
                onPressed: () => sessions.open(id!),
                child: Center(child: sign),
              ),
            ),
    );
  }

  void _pressOn(TodoItem built, int place) {
    _press = (place: place, line: built.line, text: built.text);
    _pressSeen = widget.document.text;
  }

  /// A press on the words of [built]'s heading: its field, with them and
  /// the keys, the caret at [caret], or at their end. The fields open put
  /// what they hold in the file first.
  void _startHeading(TodoHeading built, {int? caret}) {
    if (widget.document.state is! TodoReady) return;
    _commitAll();
    final heading = _headingNear(built);
    if (heading == null) return;
    setState(() {
      _naming = heading;
      _headingHeld = false;
      _headingWords.value = TextEditingValue(
        text: heading.text,
        selection: TextSelection.collapsed(
          offset: caret == null
              ? heading.text.length
              : min(caret, heading.text.length),
        ),
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_naming, heading)) _headingFocus.requestFocus();
    });
  }

  /// The heading's words go to the file, by Enter or the keys going
  /// elsewhere; no words take the heading away and leave its tasks to the
  /// section above ([removeHeading]). Words left as they were leave the
  /// file alone. A folded section stays folded under its new words.
  void _commitHeading() {
    final heading = _naming;
    if (heading == null) return;
    final words = _headingWords.text;
    _closeHeading();
    _name(widget.document, heading, words, window: widget.window);
  }

  /// [heading] of [document] given [words]; with [window], its fold follows
  /// it.
  static void _name(
    TodoDocument document,
    TodoHeading heading,
    String words, {
    WindowController? window,
  }) {
    if (document.state is! TodoReady || words == heading.text) return;
    final before = document.text;
    document.edit(renameHeading(before, heading, words));
    if (document.text == before || window == null) return;
    final file = document.path;
    if (!(window.layout.todoFolded[file]?.contains(heading.text) ?? false)) {
      return;
    }
    window.setTodoFolded(file, heading.text, folded: false);
    if (words.trim().isEmpty) return;
    // Renamed, the heading stands at its line still.
    final renamed = todoHeadings(document.text)
        .where((h) => h.line == heading.line)
        .firstOrNull;
    if (renamed != null) window.setTodoFolded(file, renamed.text, folded: true);
  }

  /// [_name] once the tree is no longer being built or torn down.
  static void _nameLater(
    TodoDocument document,
    TodoHeading heading,
    String words,
  ) => scheduleMicrotask(() => _name(document, heading, words));

  /// The heading's field goes; the keys it had stay in the rows.
  void _closeHeading() {
    if (_naming == null) return;
    final held = _headingFocus.hasFocus;
    setState(() {
      _naming = null;
      _headingHeld = false;
    });
    if (held) _home.requestFocus();
  }

  /// Opens the folded sections [line] of the text stands in.
  void _openSectionsOf(int line) {
    final path = widget.document.path;
    final folded = widget.window.layout.todoFolded[path];
    if (folded == null) return;
    for (final heading in todoHeadings(widget.document.text)) {
      if (heading.line < line &&
          line < heading.end &&
          folded.contains(heading.text)) {
        widget.window.setTodoFolded(path, heading.text, folded: false);
      }
    }
  }

  /// The «+» of [built]'s heading: a field for a task under the section's
  /// own, the section opened if it was folded. The fields open put what they
  /// hold in the file first.
  void _openSectionTask(TodoHeading built) {
    if (widget.document.state is! TodoReady) return;
    _commitAll();
    final heading = _headingNear(built);
    if (heading == null) return;
    widget.window.setTodoFolded(
      widget.document.path,
      heading.text,
      folded: false,
    );
    setState(() {
      _addingTo = heading;
      _sectionTaskHeld = false;
      _sectionTask.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_addingTo, heading)) {
        _sectionTaskFocus.requestFocus();
      }
    });
  }

  /// What is typed for the section goes last among its own tasks: by
  /// Enter, which keeps the field for the next one, or, the field closing,
  /// by the keys going elsewhere.
  void _addInSection({required bool stay}) {
    final heading = _addingTo;
    if (heading == null) return;
    final words = _sectionTask.text;
    if (!stay) _closeSectionTask();
    if (_add(widget.document, heading, words) == null) return;
    if (stay) _sectionTask.clear();
  }

  /// [words] added to [document] in [heading]'s section; the line of the
  /// task added, or null if none was.
  static int? _add(TodoDocument document, TodoHeading heading, String words) {
    if (document.state is! TodoReady) return null;
    final added = addTodoIn(document.text, heading, words);
    if (added == null) return null;
    document.edit(added.text);
    return added.line;
  }

  /// [_add] once the tree is no longer being built or torn down.
  static void _addLater(
    TodoDocument document,
    TodoHeading heading,
    String words,
  ) => scheduleMicrotask(() => _add(document, heading, words));

  /// The section's field goes, with what it holds; the keys it had stay in
  /// the rows.
  void _closeSectionTask() {
    if (_addingTo == null) return;
    final held = _sectionTaskFocus.hasFocus;
    setState(() {
      _addingTo = null;
      _sectionTaskHeld = false;
    });
    _sectionTask.clear();
    if (held) _home.requestFocus();
  }

  /// [item], as a field was opened on it, found again if it still has its
  /// row.
  TodoItem? _stillShown(TodoItem item) {
    final document = widget.document;
    final again = document.state is TodoReady
        ? todoItemAgain(document.text, item)
        : null;
    if (again == null) return null;
    return !again.done || widget.window.layout.todoDoneOpen ? again : null;
  }

  void _wordsFocusChanged() {
    if (_wordsFocus.hasFocus) {
      _wordsHeld = true;
      return;
    }
    if (!_wordsHeld) return;
    _wordsHeld = false;
    _commit();
  }

  void _noteFocusChanged() {
    if (_noteFocus.hasFocus) {
      _noteHeld = true;
      return;
    }
    if (!_noteHeld) return;
    _noteHeld = false;
    _commitNote();
  }

  /// A press on [built]'s words: the field, with them and the keys, the
  /// caret at [caret], where the press went down, or at their end. The
  /// field open, words' or comment's, puts what it has in the file first.
  void _start(TodoItem built, int place, {int? caret}) {
    if (widget.document.state is! TodoReady) return;
    _commitAll();
    final item = _pressed(built, place);
    if (item == null) return;
    _openWords(
      item,
      caret: caret == null ? null : min(caret, item.text.length),
    );
  }

  /// The words' field of [item], read from the text now, with its words
  /// and the keys, the caret at [caret], or at their end; with [x], on
  /// their last line at that place across the screen, once laid out.
  void _openWords(TodoItem item, {int? caret, double? x}) {
    _fieldSeen = widget.document.text;
    setState(() {
      _editing = item;
      _wordsHeld = false;
      _wordsCaretKept = caret != null;
      _words.value = TextEditingValue(
        text: item.text,
        selection: TextSelection.collapsed(offset: caret ?? item.text.length),
      );
    });
    // After the frame that builds the field.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_editing, item)) return;
      final at = x == null ? null : _offsetAtX(_wordsFocus, x, last: true);
      if (at != null) _words.selection = TextSelection.collapsed(offset: at);
      _wordsFocus.requestFocus();
    });
  }

  /// The words go to the file, and no words take the task away, whether by
  /// Enter or by the keys going elsewhere: the owner's word of 2026-10-30,
  /// on words emptied and a press outside, «текст возвращается». Undo brings
  /// the task back. Only where [emptyStays] do no words leave it as it is.
  void _commit({bool emptyStays = false}) {
    final item = _editing;
    if (item == null) return;
    final words = _words.text;
    _close();
    final document = widget.document;
    if (document.state is! TodoReady) return;
    final before = document.text;
    if (words.trim().isEmpty) {
      if (emptyStays) return;
      act(const Act(OwnerAction.todoPress, what: ActOf.remove));
      document.edit(removeTodo(before, item));
      _followWrite(item, words: null);
    } else if (_rename(document, item, words)) {
      act(const Act(OwnerAction.todoPress, what: ActOf.edit));
      _followWrite(item, words: _oneLine(words));
    }
  }

  /// [item] given [words], unless they are the words it was opened on: a
  /// field left as it was does not touch the file. Returns whether the file
  /// was given them.
  static bool _rename(TodoDocument document, TodoItem item, String words) {
    if (document.state is! TodoReady || words.trim().isEmpty) return false;
    if (words == item.text) return false;
    final text = document.text;
    document.edit(renameTodo(text, item, words));
    return document.text != text;
  }

  /// [_rename] once the tree is no longer being built or torn down.
  static void _renameLater(
    TodoDocument document,
    TodoItem item,
    String words,
  ) => scheduleMicrotask(() => _rename(document, item, words));

  /// [words] as [renameTodo] writes them.
  static String _oneLine(String words) => words
      .split(RegExp(r'[ \t\r\n]+'))
      .where((word) => word.isNotEmpty)
      .join(' ');

  /// Shift-Enter in the words, the words and the comment one text: the
  /// words are cut at the caret, over what is selected. Those before it stay
  /// the words, and those after it go first in the comment, a paragraph of
  /// their own; both go to the file, and the comment's field opens with the
  /// caret at its start. With no words before the caret nothing is cut, and
  /// with none after it the field opens on a new first paragraph. No words at
  /// all take the task away, as Enter does, and a comment the app does not
  /// edit leaves the words written whole.
  void _split() {
    final item = _editing;
    if (item == null) return;
    final value = _words.value;
    final text = value.text;
    if (text.trim().isEmpty) return _commit();
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: text.length);
    final head = text.substring(0, selection.start);
    final cut = head.trim().isNotEmpty;
    final words = cut ? head : text;
    final moved = cut ? _oneLine(text.substring(selection.end)) : '';
    final document = widget.document;
    final found = _stillShown(item);
    if (found == null || found.noteFixed) return _commit();
    _close();
    final note = [
      if (moved.isNotEmpty || found.note.isNotEmpty) moved,
      if (found.note.isNotEmpty) found.note,
    ].join('\n');
    final before = document.text;
    document.edit(reworkTodo(before, found, words: words, note: note));
    final to = _oneLine(words);
    _followWrite(item, words: to);
    final again = _taskAt(item.line, to);
    if (again != null) _openNote(again, text: note, caret: 0);
  }

  /// Backspace at the start of the comment's field, the words and the
  /// comment one text: the comment's first paragraph goes to the end of the
  /// words, a space before it, and the rest stays the comment. Both go to the
  /// file, and the words' field opens with the caret where the paragraph
  /// begins.
  void _join() {
    final item = _noting;
    if (item == null) return;
    final note = _note.text;
    final end = note.indexOf('\n');
    final first = _oneLine(end < 0 ? note : note.substring(0, end));
    final rest = end < 0 ? '' : note.substring(end + 1);
    final document = widget.document;
    final found = _stillShown(item);
    _closeNote();
    if (found == null) return;
    final words = first.isEmpty ? found.text : '${found.text} $first';
    final before = document.text;
    document.edit(reworkTodo(before, found, words: words, note: rest));
    _followWrite(item, words: words);
    final again = _taskAt(item.line, words);
    if (again == null) return;
    _openWords(again, caret: found.text.length + (first.isEmpty ? 0 : 1));
  }

  /// Down on the last line of the words, the words and the comment one
  /// text: the words go to the file as when the keys go elsewhere, and the
  /// comment's field opens, empty when the task has none, with the caret on
  /// its first line under where it stood, or at that line's end.
  void _down() {
    final item = _editing;
    if (item == null) return;
    final words = _words.text;
    final x = _caretX(_wordsFocus, _words.selection);
    final to = words.trim().isEmpty || words == item.text
        ? item.text
        : _oneLine(words);
    _commit(emptyStays: true);
    final again = _taskAt(item.line, to);
    if (again == null || _stillShown(again) == null) return;
    _openNote(again, caret: 0, x: x);
  }

  /// Up on the first line of the comment's field, the words and the
  /// comment one text: the comment goes to the file, and the words' field
  /// opens with the caret on their last line over where it stood, or at
  /// their end.
  void _up() {
    final item = _noting;
    if (item == null) return;
    final x = _caretX(_noteFocus, _note.selection);
    _commitNote();
    final again = _stillShown(item);
    if (again == null) return;
    _openWords(again, caret: again.text.length, x: x);
  }

  /// The field that [focus] is the keys of, as laid out.
  static RenderEditable? _editable(FocusNode focus) => focus.context
      ?.findAncestorStateOfType<EditableTextState>()
      ?.renderEditable;

  /// Where across the screen the caret at [selection] stands in the field
  /// [focus] is the keys of; the field may not have been given the
  /// selection yet.
  static double? _caretX(FocusNode focus, TextSelection selection) {
    final editable = _editable(focus);
    if (editable == null || !selection.isValid) return null;
    final caret = editable.getLocalRectForCaret(selection.extent);
    return editable.localToGlobal(caret.topLeft).dx;
  }

  /// The place in the field [focus] is the keys of at [x] across the screen
  /// on its first line, or on its [last].
  static int? _offsetAtX(FocusNode focus, double x, {required bool last}) {
    final editable = _editable(focus);
    if (editable == null || !editable.hasSize) return null;
    final y = last
        ? editable.size.height - editable.preferredLineHeight / 2
        : editable.preferredLineHeight / 2;
    final local = editable.globalToLocal(Offset(x, 0));
    return editable
        .getPositionForPoint(editable.localToGlobal(Offset(local.dx, y)))
        .offset;
  }

  /// Whether the caret of the words' field stands on their last line as
  /// laid out, nothing selected.
  bool _wordsOnLastLine() {
    final selection = _words.selection;
    if (!selection.isCollapsed || selection.baseOffset < 0) return false;
    final editable = _editable(_wordsFocus);
    if (editable == null) return true;
    final end = editable.getLocalRectForCaret(
      TextPosition(offset: _words.text.length),
    );
    final caret = editable.getLocalRectForCaret(selection.extent);
    return end.top - caret.top < editable.preferredLineHeight / 2;
  }

  /// Whether the caret of the comment's field stands at its very start,
  /// nothing selected.
  bool _noteAtStart() {
    final selection = _note.selection;
    return selection.isCollapsed && selection.baseOffset == 0;
  }

  /// Whether the caret of the comment's field stands on its first line as
  /// laid out, nothing selected: a paragraph wider than the field goes on
  /// on the lines under it.
  bool _noteOnFirstLine() {
    final selection = _note.selection;
    if (!selection.isCollapsed || selection.baseOffset < 0) return false;
    final editable = _editable(_noteFocus);
    if (editable == null) return selection.baseOffset == 0;
    final first = editable.getLocalRectForCaret(const TextPosition(offset: 0));
    final caret = editable.getLocalRectForCaret(selection.extent);
    return caret.top - first.top < editable.preferredLineHeight / 2;
  }

  /// The task at [line] of the text now, if its words are [words].
  TodoItem? _taskAt(int line, String words) {
    for (final item in todoItems(widget.document.text)) {
      if (item.line == line) return item.text == words ? item : null;
    }
    return null;
  }

  /// A press on [built]'s comment: its field, unless the app does not edit
  /// it. The field open before, the words' or another comment's, puts what
  /// it holds in the file first.
  ///
  /// [caret] is where in the comment the press landed, the caret's place
  /// in the field; it is at the end without one.
  void _startNote(TodoItem built, int place, {int? caret}) {
    if (widget.document.state is! TodoReady) return;
    _commitAll();
    final item = _pressed(built, place);
    if (item == null) return;
    _openNote(item, caret: caret == null ? null : min(caret, item.note.length));
  }

  /// The comment's field of [item], read from the text now, with the
  /// comment, or [text] that reads as it, and the keys, the caret at
  /// [caret], or at the end; with [x], on its first line at that place
  /// across the screen, once laid out.
  void _openNote(TodoItem item, {String? text, int? caret, double? x}) {
    if (item.noteFixed) return;
    final note = text ?? item.note;
    _fieldSeen = widget.document.text;
    setState(() {
      _noting = item;
      _noteHeld = false;
      _note.value = TextEditingValue(
        text: note,
        selection: TextSelection.collapsed(offset: caret ?? note.length),
      );
    });
    // After the frame that builds the field.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_noting, item)) return;
      final at = x == null ? null : _offsetAtX(_noteFocus, x, last: false);
      if (at != null) _note.selection = TextSelection.collapsed(offset: at);
      _noteFocus.requestFocus();
    });
  }

  /// [event] down on the row of [built], at [place], before a field it
  /// takes the keys from writes. While one pointer is down, another going
  /// down leaves its press alone.
  void _pressDown(TodoItem built, int place, PointerDownEvent event) {
    if (_pressPointer != null && _pressPointer != event.pointer) return;
    _pressPointer = event.pointer;
    _pressAt = event.position;
    _pressOn(built, place);
    _downAt = _hovered == place ? place : null;
  }

  /// Whether another pointer than [event]'s is down on the rows: a press
  /// going down meanwhile opens nothing.
  bool _otherPressDown(PointerDownEvent event) =>
      _pressPointer != null && _pressPointer != event.pointer;

  /// [pointer] up or gone: once the press has done what it does, the × of
  /// its row is the pointer's again.
  void _pressUp(int pointer) {
    if (pointer != _pressPointer) return;
    _pressPointer = null;
    scheduleMicrotask(() {
      if (mounted && _downAt != null) setState(() => _downAt = null);
    });
  }

  /// The task a press that comes up now on the row at [place] went down on
  /// ([_press]), found in the text now: null if another task or none stands
  /// there. [built] is the task of that row, for a press that went down on
  /// none, or on another row.
  TodoItem? _pressed(TodoItem built, int place) {
    final kept = _press;
    _press = null;
    final press = kept != null && kept.place == place
        ? kept
        : (place: place, line: built.line, text: built.text);
    return _taskAt(press.line, press.text);
  }

  /// [_press] after a field wrote [written]: the task itself, if the press
  /// is on it, took [words], or went with none. The lines below it
  /// [_followPress] moved already.
  void _followWrite(TodoItem written, {required String? words}) {
    final press = _press;
    if (press == null) return;
    if (press.line == written.line && press.text == written.text) {
      // The task written took its new words, or, taken away, is found no
      // more.
      _press = words == null
          ? (place: press.place, line: -1, text: press.text)
          : (place: press.place, line: press.line, text: words);
    }
  }

  /// The comment goes to the file: no comment takes it away.
  void _commitNote() {
    final item = _noting;
    if (item == null) return;
    final note = _note.text;
    _closeNote();
    _writeNote(widget.document, item, note);
    _followWrite(item, words: item.text);
  }

  /// [item] given the comment [note], unless it reads as the one it was
  /// opened on: a field left as it was does not touch the file.
  static void _writeNote(TodoDocument document, TodoItem item, String note) {
    if (document.state is! TodoReady) return;
    if (_paragraphs(note) == _paragraphs(item.note)) return;
    document.edit(noteTodo(document.text, item, note));
  }

  /// [_writeNote] once the tree is no longer being built or torn down.
  static void _noteLater(TodoDocument document, TodoItem item, String note) =>
      scheduleMicrotask(() => _writeNote(document, item, note));

  /// [note] as [noteTodo] writes it and [TodoItem.note] reads it back: a
  /// paragraph a line, its words a space apart.
  static String _paragraphs(String note) => note
      .split('\n')
      .map(_oneLine)
      .where((paragraph) => paragraph.isNotEmpty)
      .join('\n');

  /// The comment's field goes; the keys it had stay in the rows.
  void _closeNote() {
    if (_noting == null) return;
    final held = _noteFocus.hasFocus;
    setState(() {
      _noting = null;
      _noteHeld = false;
    });
    if (held) _home.requestFocus();
  }

  /// The field goes; the keys it had stay in the rows.
  void _close() {
    if (_editing == null) return;
    final held = _wordsFocus.hasFocus;
    setState(() {
      _editing = null;
      _wordsHeld = false;
    });
    if (held) _home.requestFocus();
  }

  /// The × of [built]'s row: the task the press went down on goes, and a
  /// second click of a double one lands on nothing ([_removedNear]).
  void _remove(TodoItem built, int place) {
    final document = widget.document;
    if (document.state is! TodoReady) return;
    final at = _press?.place == place ? _pressAt : null;
    final item = _pressed(built, place);
    if (item == null) return;
    act(const Act(OwnerAction.todoPress, what: ActOf.remove));
    final text = document.text;
    document.edit(removeTodo(text, item));
    if (document.text == text) return;
    if (at != null) {
      _removedNear = at;
      _removedNearEnds?.cancel();
      // A frame once it is over: the row under a pointer held still shows
      // its × again ([_tabbed]) and takes presses.
      _removedNearEnds = Timer(kDoubleTapTimeout, () {
        if (mounted) setState(() => _removedNear = null);
      });
    }
    // The hover stays: the row that came to the place under a pointer held
    // still is the same region to the mouse, which tells it of no entry.
    setState(() => _downAt = null);
  }

  /// Whether a press at [position] on the screen is the second click of a
  /// double one on a × that took a task away.
  bool _swallows(Offset position) {
    final near = _removedNear;
    // A double click stays put; kDoubleTapSlop's 100 points would swallow a
    // quick press on a neighbouring row.
    return near != null && (position - near).distance <= kTouchSlop;
  }

  /// The box of [built]'s row: the task the press went down on ([_pressed])
  /// toggled if it is still there, and nothing done if another task or none
  /// stands at its line now. The box of the task being edited takes its
  /// words, or its comment, first.
  void _toggle(TodoItem built, int place) {
    if (_editing?.line == built.line) _commit();
    if (_noting?.line == built.line) _commitNote();
    final document = widget.document;
    if (document.state is! TodoReady) return;
    final item = _pressed(built, place);
    if (item == null) return;
    act(Act(OwnerAction.todoPress, what: ActOf.tick, on: !item.done));
    document.edit(toggleTodo(document.text, item));
  }

  /// Whether the keys are in a field of the rows, which moves the caret by
  /// the arrows.
  bool get _inField =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  /// Tab and Shift-Tab do nothing anywhere in the rows: from a field, the
  /// rows' own node or a row they would take the keys to a terminal beside.
  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: todoTabKeys,
    child: Actions(
      actions: {TodoStayIntent: DoNothingAction()},
      child: Focus(
        focusNode: _home,
        onFocusChange: (focused) {
          if (!focused) unawaited(widget.document.flush());
        },
        // The arrows on the rows' own node, or on a button of the rows
        // (undo, redo, «Done»), would move the keys to whatever lies that
        // way, a terminal or the console; in a field they move the caret,
        // and come here only once the field passed them up.
        onKeyEvent: (node, event) =>
            todoArrowKeys.contains(event.logicalKey) && !_inField
            ? KeyEventResult.handled
            : KeyEventResult.ignored,
        child: TodoSwallow(
          swallows: _swallows,
          child: ListenableBuilder(
            listenable: Listenable.merge([widget.document, _layoutPart]),
            builder: _rows,
          ),
        ),
      ),
    ),
  );

  Widget _rows(BuildContext context, Widget? _) {
    final words = AppLocalizations.of(context)!;
    final document = widget.document;
    final ready = document.state is TodoReady;
    final text = document.text;
    final items = todoItems(text);
    final headings = todoHeadings(text);
    final open = [
      for (final item in items)
        if (!item.done) item,
    ];
    final done = [
      for (final item in items)
        if (item.done) item,
    ];
    final doneOpen = widget.window.layout.todoDoneOpen;
    final places = {
      for (final (place, item) in items.indexed) item.line: place,
    };
    List<Widget> rows(List<TodoItem> items, {required String section}) {
      TodoHeading? last;
      return [
        for (final item in items) ...[
          if (_headingOf(item, headings) case final heading?
              when !identical(heading, last))
            _caption(
              context,
              last = heading,
              section: section,
              depth: _depthOf(heading, headings),
            ),
          _row(context, words, item, place: places[item.line]!, ready: ready),
        ],
      ];
    }

    // Every heading over the open tasks, those with none too, so that a new
    // section is seen; a folded one hides what its section holds, the
    // headings under it with it, and says how many open tasks that is.
    final folded = {...?widget.window.layout.todoFolded[document.path]};
    final adding = _addingTo;
    final addBefore = adding == null
        ? null
        : headings
                  .where((heading) => heading.line > adding.line)
                  .firstOrNull
                  ?.line ??
              adding.end;
    final entries = [
      for (final heading in headings) (line: heading.line, heading: heading),
      for (final item in open) (line: item.line, heading: null),
    ]..sort((a, b) => a.line.compareTo(b.line));
    final byLine = {for (final item in open) item.line: item};
    // The lines of the open rows and captions shown, a folded section's
    // left out.
    final visible = <int>[];
    var foldedUntil = -1;
    for (final entry in entries) {
      if (entry.line < foldedUntil) continue;
      visible.add(entry.line);
      if (entry.heading case final heading?
          when folded.contains(heading.text)) {
        foldedUntil = heading.end;
      }
    }
    // The last row shown of each section the one carried may stand after,
    // which takes it there too: the owner's words of 2026-10-31, «хочу
    // перенести раздел A ниже раздела B, а значит ниже задачи 2 и туда
    // бросить».
    final closing = <int, TodoHeading>{};
    TodoHeading? lastSection;
    if (_carryingSection case final carried?) {
      for (final heading in headings) {
        if (heading.line == carried.line ||
            !_sectionsAmong.contains(heading.line)) {
          continue;
        }
        final last = visible.lastWhere(
          (line) => line > heading.line && line < heading.end,
          orElse: () => -1,
        );
        if (last >= 0) closing[last] = heading;
        if (visible.isNotEmpty &&
            visible.last >= heading.line &&
            visible.last < heading.end) {
          lastSection = heading;
        }
      }
    }
    // The task the one carried goes after under the last row shown: the
    // last of its level, when nothing of another level or section is shown
    // after it.
    TodoItem? lastTask;
    if (_carrying case final carried?) {
      final last = open.lastWhere(
        (item) => _among.contains(item.line),
        orElse: () => carried,
      );
      final after = visible.where((line) => line > last.line);
      if (last.line != carried.line &&
          visible.contains(last.line) &&
          after.every((line) => (byLine[line]?.indent ?? -1) > last.indent)) {
        lastTask = last;
      }
    }
    // Under a task of the level carried with the tasks nested under it shown,
    // what is carried would go after those, so that the last of them takes
    // it there and the task itself only before it: the copy stands only
    // where what is carried would, the owner's word of 2026-11-01, «если
    // раздел или задачу нельзя положить в это место, то его/её копия и не
    // должна там появляться».
    final closingTask = <int, TodoItem>{};
    if (_carrying != null) {
      for (final sibling in open) {
        if (!_among.contains(sibling.line)) continue;
        var last = -1;
        for (final line in visible.where((line) => line > sibling.line)) {
          if ((byLine[line]?.indent ?? -1) <= sibling.indent) break;
          last = line;
        }
        if (last >= 0) closingTask[last] = sibling;
      }
    }
    final parents = {for (final sibling in closingTask.values) sibling.line};
    Widget newField() =>
        KeyedSubtree(key: _newFieldKey, child: _field(context, words));
    // The line a new task being typed goes to, «New task» standing there
    // over what is at it now; null while none is typed.
    final newAt = ready && _newTyped
        ? addTodoOnTop(widget.document.text, 'x')?.line
        : null;
    List<Widget> openRows() {
      final shown = <Widget>[];
      var hiddenUntil = -1;
      var added = adding == null;
      void addField() {
        added = true;
        if (hiddenUntil <= adding!.line) {
          shown.add(_sectionTaskField(context, words));
        }
      }

      var newPlaced = newAt == null;
      for (final entry in entries) {
        if (!newPlaced && entry.line >= newAt!) {
          newPlaced = true;
          shown.add(newField());
        }
        if (!added && entry.line >= addBefore!) addField();
        if (entry.line < hiddenUntil) continue;
        if (entry.heading case final heading?) {
          final isFolded = folded.contains(heading.text);
          shown.add(
            _section(
              context,
              words,
              heading,
              depth: _depthOf(heading, headings),
              folded: isFolded,
              count: open
                  .where((i) => i.line > heading.line && i.line < heading.end)
                  .length,
              ready: ready,
              closes: closing[heading.line],
              filled: visible.any(
                (line) => line > heading.line && line < heading.end,
              ),
            ),
          );
          if (isFolded) hiddenUntil = heading.end;
        } else {
          final item = byLine[entry.line]!;
          shown.add(
            _row(
              context,
              words,
              item,
              place: places[item.line]!,
              ready: ready,
              closes: closing[item.line],
              closesTask: closingTask[item.line],
              parent: parents.contains(item.line),
            ),
          );
        }
      }
      if (!added) addField();
      if (!newPlaced) shown.add(newField());
      return shown;
    }

    _anchors.removeWhere((place, _) => place >= items.length);
    final shown = [...open, if (doneOpen) ...done];
    final tabbed = ready
        ? shown.where((item) => _tabbed(item, places[item.line]!)).firstOrNull
        : null;
    _tabInline =
        tabbed != null && _fitsInline(context, tabbed, places[tabbed.line]!);
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _history(context, words),
        // Over the rows, its task going last before the first section: the
        // owner's word of 2026-11-10, «сейчас в ToDo новая задача уходит к
        // последнему разделу. потом её приходится перемещать», and his
        // choice, «последней перед первым разделом». It stood under the open
        // tasks and over «Done» before, «"Новая задача" у нас стоит под
        // "Сделано". Переделай» (2026-10-30).
        if (ready) ...[
          if (newAt == null) newField(),
        ] else if (widget.conflictLine)
          TodoNote(words.todoBlockConflict),
        if (items.isEmpty && newAt == null) TodoNote(words.todoBlockNoTasks),
        ...openRows(),
        // «New section» under the open tasks, where the next one comes, and
        // over «Done». It takes what is carried after the last row shown, as
        // that row does, from the room under it: the owner's word of
        // 2026-11-01, «если я переношу раздел между задачей 2 и "Новый
        // раздел", то зеленую черту не вижу».
        if (ready)
          TodoDrop<_CarriedSection>(
            takes: lastSection != null,
            side: true,
            previewBefore: true,
            preview: _placedSection,
            depth: _aimDepth,
            fits: ({required after}) =>
                lastSection != null && _sectionFits(lastSection, after: true),
            onDrop: ({required after}) =>
                _dropSection(lastSection!, after: true),
            child: TodoDrop<_CarriedTask>(
              takes: lastTask != null,
              side: true,
              previewBefore: true,
              depth: _aimDepth,
              preview: (context) => Padding(
                padding: EdgeInsets.only(
                  left: lastTask == null ? 0 : _nesting(lastTask),
                ),
                child: _placedTask(context),
              ),
              fits: ({required after}) =>
                  lastTask != null && _fits(lastTask, after: true),
              onDrop: ({required after}) => _drop(lastTask!, after: true),
              child: _newSectionField(context, words),
            ),
          ),
        if (done.isNotEmpty) ...[
          // A gap and a rule between what is still to do and what is done,
          // in the colour of the rule in the panel's menus, Sleep's among
          // them: the owner's word of 2026-10-30, «над "Сделано" сейчас нет
          // отступа. сделай отступ и разделительную черту. цвет - как в меню
          // Сон».
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Divider(
              key: const ValueKey('todo-done-rule'),
              height: 9,
              thickness: 1,
              color: panelRule(Theme.of(context)),
            ),
          ),
          todoDoneFold(
            context,
            words.todoBlockDone(done.length),
            open: doneOpen,
            onToggle: () => widget.window.setTodoDoneOpen(!doneOpen),
          ),
          if (doneOpen) ...rows(done, section: 'done-heading'),
        ],
      ],
    );
    // The rows first whether the tab stands or not, so that they keep their
    // state, a press down on them among it, as it comes and goes.
    final theme = Theme.of(context);
    final withTab = TodoTabbed(
      anchor: tabbed == null ? null : _anchorAt(places[tabbed.line]!),
      inline: _tabInline,
      // Faded with the row it rings while that row is carried.
      outline: tabbed == null
          ? null
          : _carrying?.line == tabbed.line
          ? _outline(theme)
                .withValues(alpha: _outline(theme).a * todoCarriedFade)
          : _outline(theme),
      children: [
        column,
        if (tabbed != null) _tab(context, words, tabbed, places[tabbed.line]!),
      ],
    );
    // Every move over the rows, which a row's own region is not told of
    // between rows and over the headings.
    return MouseRegion(
      opaque: false,
      onHover: (event) => _movedOver(event.position),
      onExit: (_) {
        _pointerAt = null;
        _follow();
      },
      child: withTab,
    );
  }

  /// The pointer came over the row at [place], at [position]. On its way to
  /// a tab, the row is only noted, to take the tab once the way ends.
  void _enteredRow(int place, Offset position) {
    if (_wayLeft != null) {
      _wayOver = place;
      _movedOver(position);
      return;
    }
    setState(() => _hovered = place);
  }

  /// The pointer left the row at [place], to [position]: from the row with
  /// the tab, towards the tab, it is on its way there, and the tab stays.
  void _leftRow(int place, Offset position) {
    if (_wayOver == place) _wayOver = null;
    if (_hovered != place || _wayLeft != null) return;
    final tab = _tabRect;
    if (!_tabInline && tab != null) {
      final left = todoApart(tab, _pointerAt ?? position);
      final now = todoApart(tab, position);
      if (todoNearer(now, left)) {
        _wayLeft = min(left, now);
        _waitOnTheWay();
        return;
      }
    }
    setState(() => _hovered = null);
  }

  /// The pointer moved to [position] over the rows. On its way to the tab it
  /// either keeps heading for it, and the tab waits a little longer, or it
  /// does not, and the tab goes to the row it is over at once.
  void _movedOver(Offset position) {
    _pointerAt = position;
    final left = _wayLeft;
    if (left == null) return;
    final back = _wayBack;
    final target = back == null ? _tabRect : _rowRect(back);
    final now = target == null ? null : todoApart(target, position);
    // Back on its row, the way is over.
    if (back != null && now == 0) {
      _follow();
      return;
    }
    if (now != null && todoNearer(now, left)) {
      _wayLeft = min(left, now);
      _waitOnTheWay();
    } else {
      _follow();
    }
  }

  /// As long as a card waits for the pointer on its way to it
  /// (`CompactPanel`).
  void _waitOnTheWay() {
    _wayTimer?.cancel();
    _wayTimer = Timer(const Duration(milliseconds: 300), _follow);
  }

  void _endWay() {
    _wayTimer?.cancel();
    _wayTimer = null;
    _wayLeft = null;
    _wayOver = null;
    _wayBack = null;
  }

  /// The pointer is no longer on its way to the tab: the tab goes to the row
  /// it is over, or away when it is over none.
  void _follow() {
    if (_wayLeft == null) return;
    final over = _wayOver;
    _endWay();
    if (mounted) setState(() => _hovered = over);
  }

  /// The pointer left the tab of the row at [place], to [position]: back
  /// towards that row, it is on its way there, and the tab stays.
  void _leftTab(int place, Offset position) {
    if (_hovered != place || _wayLeft != null) return;
    final row = _rowRect(place);
    if (!_tabInline && row != null) {
      final left = todoApart(row, _pointerAt ?? position);
      final now = todoApart(row, position);
      if (now > 0 && todoNearer(now, left)) {
        _wayLeft = min(left, now);
        _wayBack = place;
        _waitOnTheWay();
        return;
      }
    }
    setState(() => _hovered = null);
  }

  /// Where the row at [place] stands on the screen, if it is drawn.
  Rect? _rowRect(int place) {
    final box = _anchors[place]?.box;
    if (box == null || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Where the tab stands on the screen, if it is drawn.
  Rect? get _tabRect {
    final box = _tabKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Whether [item], at [place], shows its tab: under the pointer, or a
  /// press down on it, and no field open on it.
  bool _tabbed(TodoItem item, int place) =>
      // Not the rows a section is carried over: the owner's word of
      // 2026-11-01, «при переносе раздела зачем-то выделяются задачи».
      _carryingSection == null &&
      // Not while a second click of the × would be taken for a double one.
      _removedNear == null &&
      (_downAt ?? _hovered) == place &&
      _editing?.line != item.line &&
      _noting?.line != item.line;

  /// The buttons of [item], at [place], over the right end of its words, on a
  /// tab of the ground its row is lit with: the owner's word of 2026-10-30,
  /// «пусть будут кнопки выше заголовка справа». The words keep their width,
  /// and wrap as they did, under the pointer or not.
  Widget _tab(
    BuildContext context,
    AppLocalizations words,
    TodoItem item,
    int place,
  ) {
    final theme = Theme.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() {
        _endWay();
        _hovered = place;
      }),
      onExit: (event) => _leftTab(place, event.position),
      child: Listener(
        onPointerDown: (event) => _pressDown(item, place, event),
        onPointerUp: (event) => _pressUp(event.pointer),
        onPointerCancel: (event) => _pressUp(event.pointer),
        child: Opacity(
          opacity: _carrying?.line == item.line ? todoCarriedFade : 1,
          child: Container(
            key: _tabKey,
            height: todoTabHeight,
            padding: const EdgeInsets.symmetric(horizontal: todoTabPadding),
            // In the line, it stands on the ground of its row.
            decoration: _tabInline ? null : todoTabGround(_lit(theme)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _grip(context, words, item, place),
                if (widget.onSend case final send?)
                  HoverGround(
                    child: BlockAction.sign(
                      sign: AgentMark(
                        AgentSign.play,
                        key: ValueKey('todo-send-${item.line}'),
                        size: 10,
                        color: _quiet(theme),
                      ),
                      tooltip: (keysAreLinux
                          ? words.todoSendTaskLinux
                          : words.todoSendTask),
                      act: null,
                      onPressed: () => _send(send, words, item),
                    ),
                  ),
                if (item.note.isEmpty)
                  HoverGround(
                    child: BlockAction.sign(
                      sign: AgentMark(
                        AgentSign.comment,
                        key: ValueKey('todo-comment-${item.line}'),
                        size: 10,
                        color: _quiet(theme),
                      ),
                      tooltip: words.todoNoteTask,
                      act: const Act(OwnerAction.todoPress, what: ActOf.note),
                      onPressed: () => _startNote(item, place),
                    ),
                  ),
                HoverGround(
                  child: BlockAction.sign(
                    sign: AgentMark(
                      AgentSign.cross,
                      key: ValueKey('todo-remove-${item.line}'),
                      size: 10,
                      color: _quiet(theme),
                    ),
                    tooltip: words.todoRemoveTask,
                    act: null,
                    onPressed: () => _remove(item, place),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What [TodoRows.onSend] is given for [item]: where it is from and its
  /// words on one line, and under it the comment's paragraphs, a blank line
  /// apart, by the owner's word of 2026-10-30: «Задача из TODO.md: слова
  /// задачи», then «абзац комментария».
  String _sent(AppLocalizations words, TodoItem item) => [
    '${words.todoSentTask(todoBaseName(widget.document.path))} ${item.text}',
    if (item.note.isNotEmpty) ...item.note.split('\n'),
  ].join('\n\n');

  /// The handle [item], at [place], is carried up and down by, its comment
  /// and the tasks nested under it with it, to stand before or after a task
  /// of its level ([todoSiblings]): the owner's word of 2026-10-30, «добавь
  /// изменение порядка задач». The open hand over it, and the closed one
  /// from the press until it comes up, as over a section's heading on the
  /// panel.
  Widget _grip(
    BuildContext context,
    AppLocalizations words,
    TodoItem item,
    int place,
  ) {
    final theme = Theme.of(context);
    final sign = _gripSign(theme, key: ValueKey('todo-grip-${item.line}'));
    // The button is followed by the pointer's own events, which come here
    // wherever the pointer goes once it went down on the grip.
    return Listener(
      onPointerDown: (event) {
        if (event.buttons != kPrimaryButton || _otherPressDown(event)) return;
        // Heard before the tab ([_pressDown]), as on the words: the press is
        // this row's before a field writes and moves the lines.
        _pressOn(item, place);
        _commitAll();
        setState(() => _gripped = _pressed(item, place));
      },
      onPointerUp: (_) => setState(() => _gripped = null),
      onPointerCancel: (_) => setState(() => _gripped = null),
      child: Draggable<_CarriedTask>(
        data: const _CarriedTask(),
        axis: Axis.vertical,
        affinity: Axis.vertical,
        dragAnchorStrategy: (_, _, position) => _carryAnchor(place, position),
        feedbackOffset: _aimShift,
        // What is carried is under the pointer the whole way and says what it
        // is over, passing everything else on to the rows below it.
        ignoringFeedbackPointer: false,
        onDragStarted: () => _carryStart(place),
        onDragEnd: (_) => _carryEnd(),
        feedback: MouseRegion(
          cursor: SystemMouseCursors.grabbing,
          opaque: false,
          hitTestBehavior: HitTestBehavior.translucent,
          child: IgnorePointer(
            // Built once the carrying started and took the widths.
            child: Builder(
              builder: (context) => Opacity(
                opacity: todoCarriedAloftFade,
                child: _carried(context, item, place),
              ),
            ),
          ),
        ),
        child: MouseRegion(
          cursor: _gripped != null
              ? SystemMouseCursors.grabbing
              : SystemMouseCursors.grab,
          onHover: (event) => _aim(
            depth: (_tabInline ? 0 : todoTabHeight) + rowActionHeight / 2,
            held: _carryAnchor(place, event.position),
          ),
          child: Tooltip(
            message: (keysAreLinux
                ? words.todoMoveTaskLinux
                : words.todoMoveTask),
            waitDuration: const Duration(milliseconds: 600),
            child: sign,
          ),
        ),
      ),
    );
  }

  /// The grip's dots, two rows of three as on the strips of the To Do and
  /// the terminal ([StripGrip]), a dot apart, in the room and the colour of
  /// the signs beside it on the tab ([BlockAction.sign]).
  static Widget _gripSign(ThemeData theme, {Key? key}) => SizedBox(
    key: key,
    width: 18,
    height: 14,
    child: Center(
      child: StripGrip(colour: _quiet(theme), dots: 3, across: 2, down: 2),
    ),
  );

  /// Where the pointer at [position] holds what the grip of the task at
  /// [place] carries ([_carried]): where it holds the tab, so that the row
  /// and its tab hang under it as they stood.
  /// What is carried aims by its point [depth] down, the pointer [held]
  /// where it would hold it ([_aimDepth]). Taken while the pointer is over
  /// the grip, before its press: the drag takes its shift from the grip as
  /// it was built when the press went down.
  void _aim({required double depth, required Offset held}) {
    final shift = Offset(0, depth - held.dy);
    if (depth == _aimDepth && shift == _aimShift) return;
    setState(() {
      _aimDepth = depth;
      _aimShift = shift;
    });
  }

  Offset _carryAnchor(int place, Offset position) {
    final tab = _tabKey.currentContext?.findRenderObject() as RenderBox?;
    final row = _anchorAt(place).size;
    if (tab == null || !tab.hasSize || row == null) return Offset.zero;
    // The tab over the row stands at the top of what is carried, in the
    // line a little under it.
    final down = _tabInline ? todoInlineTabDrop : 0.0;
    return position -
        tab.localToGlobal(Offset(tab.size.width - row.width, -down));
  }

  /// Whether the buttons of [item], at [place], fit in the first line of its
  /// words, at the right end of its row, clear of the words: the owner's
  /// word of 2026-11-01, «вычислять, поместятся ли у задач кнопки в самой
  /// строке, чтобы переносить кнопки наверх только для тех задач, где они
  /// не помещаются». Measured as the row stood when last laid out, in the
  /// words' own style; a row not laid out yet keeps its tab over it.
  bool _fitsInline(BuildContext context, TodoItem item, int place) {
    final row = _anchorAt(place).size?.width;
    if (row == null) return false;
    final before = todoMarkWidth + todoMarkGap;
    final room = row - before - todoCaretRoom;
    if (room <= 0) return false;
    final painter = TextPainter(
      text: TextSpan(
        text: item.text,
        style: todoWordsStyle(
          Theme.of(context),
          done: item.done,
          taken: _sentOf(item) != null,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: room);
    final lines = painter.computeLineMetrics();
    final first = lines.isEmpty ? 0.0 : lines.first.width;
    painter.dispose();
    return row - before - first >= _tabWidth(item) + todoTabClearance;
  }

  /// How wide the tab of [item] stands ([_tab]): its grip, its signs and the
  /// room at its ends.
  double _tabWidth(TodoItem item) {
    final signs =
        2 + (widget.onSend != null ? 1 : 0) + (item.note.isEmpty ? 1 : 0);
    return 2 * todoTabPadding + signs * todoSignWidth;
  }

  /// What the grip carries of [item], at [place]: its words and box in their
  /// row, lit, as wide as the row stood, and over its right end the tab, as
  /// wide as it stood, with the grip where it was.
  Widget _carried(BuildContext context, TodoItem item, int place) {
    final theme = Theme.of(context);
    final widths = _carryWidths;
    return Material(
      type: MaterialType.transparency,
      child: CustomPaint(
        foregroundPainter: TodoLitOutlinePainter(
          colour: _outline(theme),
          inline: _carryInline,
          tabWidth: widths?.tab,
        ),
        child: SizedBox(
          width: widths?.row,
          child: _carryInline
              ? Stack(
                  children: [
                    _carriedRow(context, item, tabbed: false),
                    Positioned(
                      top: todoInlineTabDrop,
                      right: 0,
                      child: Container(
                        width: widths?.tab,
                        height: todoTabHeight,
                        padding: const EdgeInsets.symmetric(
                          horizontal: todoTabPadding,
                        ),
                        alignment: Alignment.centerLeft,
                        child: _gripSign(theme),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      width: widths?.tab,
                      height: todoTabHeight,
                      padding: const EdgeInsets.symmetric(
                        horizontal: todoTabPadding,
                      ),
                      alignment: Alignment.centerLeft,
                      decoration: todoTabGround(_lit(theme)),
                      child: _gripSign(theme),
                    ),
                    _carriedRow(context, item, tabbed: true),
                  ],
                ),
        ),
      ),
    );
  }

  /// The words and box of [item] in their row, lit, as the grip carries
  /// them under the tab, when [tabbed], or as they would stand where they
  /// are put down ([TodoDrop.preview]).
  Widget _carriedRow(
    BuildContext context,
    TodoItem item, {
    required bool tabbed,
  }) {
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _lit(theme),
        borderRadius: tabbed
            ? const BorderRadius.only(
                topLeft: Radius.circular(todoTabRadius),
                bottomLeft: Radius.circular(todoTabRadius),
                bottomRight: Radius.circular(todoTabRadius),
              )
            : BorderRadius.circular(todoTabRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: todoMarkWidth,
              height: rowActionHeight,
              child: TodoBox(done: item.done, colour: _quiet(theme)),
            ),
            const SizedBox(width: todoMarkGap),
            Expanded(
              child: Padding(
                padding: _wordsPadding(context, plain),
                child: Text(
                  item.text,
                  style: todoWordsStyle(
                    theme,
                    done: item.done,
                    taken: _sentOf(item) != null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The task carried as it would stand where it is put down, nested as
  /// deep as it stands now; nothing while none is carried.
  Widget _placedTask(BuildContext context) {
    final carried = _carrying;
    if (carried == null) return const SizedBox.shrink();
    return Material(
      type: MaterialType.transparency,
      child: _carriedRow(context, carried, tabbed: false),
    );
  }

  /// The heading of the section carried as it would stand where it is put
  /// down; nothing while none is carried.
  Widget _placedSection(BuildContext context) {
    final carried = _carryingSection;
    if (carried == null) return const SizedBox.shrink();
    return _carriedSection(context, carried, placed: true);
  }

  /// The carrying starts: the task the grip at [place] went down on is
  /// carried, among the tasks of its level, as wide as its row and tab stand.
  void _carryStart(int place) {
    final item = _gripped;
    final row = _anchorAt(place).size;
    final tab = _tabKey.currentContext?.size;
    setState(() {
      _carrying = item;
      _carryInline = _tabInline;
      _carryWidths = row == null || tab == null
          ? null
          : (row: row.width, tab: tab.width);
      _among = {
        if (item != null)
          for (final sibling in todoSiblings(widget.document.text, item))
            sibling.line,
      };
      _carryIntoSections =
          item != null && todoTopLevel(widget.document.text, item);
    });
  }

  void _carryEnd() {
    setState(() {
      _carrying = null;
      _among = const {};
      _carryWidths = null;
      _carryIntoSections = false;
    });
  }

  /// The file with what was carried put in its place, [text]; none where
  /// it cannot go.
  void _letGo(String? text, {ActOf what = ActOf.move}) {
    if (text == null) return;
    act(Act(OwnerAction.todoPress, by: ActBy.drag, what: what));
    widget.document.edit(text);
  }

  /// The task carried put first in [heading]'s section ([moveTodoInto]).
  void _dropInto(TodoHeading heading) {
    final carried = _carrying;
    final document = widget.document;
    if (carried == null || document.state is! TodoReady) return;
    final moved = moveTodoInto(document.text, carried, heading);
    _letGo(moved?.text);
  }

  /// The task carried put right over [heading], last in the section over it
  /// or in none ([moveTodoOver]): the owner's word of 2026-10-31, «задача
  /// не переносится выше раздела».
  void _dropOver(TodoHeading heading) {
    final carried = _carrying;
    final document = widget.document;
    if (carried == null || document.state is! TodoReady) return;
    final moved = moveTodoOver(document.text, carried, heading);
    _letGo(moved?.text);
  }

  /// The carrying of a section starts: it is carried among those of its
  /// level ([todoSectionSiblings]), as wide as its row stood.
  void _sectionCarryStart() {
    final heading = _grippedSection;
    setState(() {
      _carryingSection = heading;
      _sectionCarryWidth = _grippedRow?.hasSize ?? false
          ? _grippedRow!.size.width
          : null;
      _sectionsAmong = {
        if (heading != null)
          for (final sibling in todoSectionSiblings(
            widget.document.text,
            heading,
          ))
            sibling.line,
      };
    });
  }

  void _sectionCarryEnd() {
    setState(() {
      _carryingSection = null;
      _grippedSection = null;
      _grippedRow = null;
      _sectionsAmong = const {};
      _sectionCarryWidth = null;
    });
  }

  /// Whether the section carried would move put before [target]'s, or
  /// [after] it.
  bool _sectionFits(TodoHeading target, {required bool after}) {
    final carried = _carryingSection;
    return carried != null &&
        moveSection(widget.document.text, carried, target, after: after) !=
            null;
  }

  /// Whether the task carried would move put before [target], or [after]
  /// it.
  bool _fits(TodoItem target, {required bool after}) {
    final carried = _carrying;
    return carried != null &&
        moveTodo(widget.document.text, carried, target, after: after) != null;
  }

  /// Whether the task carried would move put first in [heading]'s section,
  /// [after] the heading, or right over it.
  bool _fitsAt(TodoHeading heading, {required bool after}) {
    final carried = _carrying;
    if (carried == null) return false;
    final text = widget.document.text;
    return (after
            ? moveTodoInto(text, carried, heading)
            : moveTodoOver(text, carried, heading)) !=
        null;
  }

  /// The section carried put before [target]'s, or [after] it.
  void _dropSection(TodoHeading target, {required bool after}) {
    final carried = _carryingSection;
    final document = widget.document;
    if (carried == null || document.state is! TodoReady) return;
    final moved = moveSection(document.text, carried, target, after: after);
    _letGo(moved?.text, what: ActOf.todoSection);
  }

  /// The task carried put before [target], or [after] it and what is nested
  /// under it.
  void _drop(TodoItem target, {required bool after}) {
    final carried = _carrying;
    final document = widget.document;
    if (carried == null || document.state is! TodoReady) return;
    final moved = moveTodo(document.text, carried, target, after: after);
    _letGo(moved?.text);
  }

  /// ⌥↑ or ⌥↓ in a field: its task changes places with the one of its level
  /// ([todoSiblings]) before it, [up], or after it, its comment and the
  /// tasks nested under it with it. The field stays open on it, with what it
  /// holds; at the first or the last of its level nothing moves.
  void _shift({required bool up}) {
    final document = widget.document;
    final item = _editing ?? _noting;
    if (item == null || document.state is! TodoReady) return;
    final text = document.text;
    final siblings = todoSiblings(text, item);
    final at = siblings.indexWhere((sibling) => sibling.line == item.line);
    final to = at + (up ? -1 : 1);
    if (at < 0 || to < 0 || to >= siblings.length) return;
    final moved = moveTodo(text, item, siblings[to], after: !up);
    if (moved == null) return;
    final again = todoItems(moved.text)
        .firstWhere((found) => found.line == moved.line);
    // Before the write, so that the field follows its task rather than
    // closing on the line it left ([_followEdited]).
    setState(() {
      if (_editing != null) {
        _editing = again;
      } else {
        _noting = again;
      }
    });
    _fieldSeen = moved.text;
    document.edit(moved.text);
  }

  /// The ground of the row with the tab, and of the tab: opaque, as the tab
  /// stands over the row above. The ground of a section of the Agents block
  /// in one of their colours, [_hue]: the owner's word of 2026-11-06,
  /// «сделай фон и контур зелёным, таким как у разделов в агентах», and then
  /// «цвет фона должен быть как цвет фона зеленого раздела».
  static Color _lit(ThemeData theme) => tintedGround(theme, _hue(theme));

  /// The colour of the sections the lit row takes its ground, line and quiet
  /// signs from: grey, after a green the owner saw and liked, by his word of
  /// 2026-11-06, «отлично! но теперь сделай серым. но ровно по тому же
  /// принципу: из серого раздела».
  static Color _hue(ThemeData theme) =>
      sectionHueColour(SectionHue.grey, theme.brightness);

  /// The line round a lit row and its tab, and round a lit heading: the band
  /// of the heading of a section in [_hue], by the owner's word of
  /// 2026-11-06, «цвет контура можно взять таким, как цвет фона заголовка
  /// зеленого раздела».
  /// The ground alone ran the tab into the words of the row above it, the
  /// owner's word of 2026-11-06, «при наведении добавить контур, а не только
  /// фон - сейчас ручка с кнопками сливается с текстом предыдущей задачи».
  static Color _outline(ThemeData theme) => tintedBand(theme, _hue(theme));

  /// The signs on a lit row's tab and a lit heading, and the grips, in the
  /// quiet colour of the words of a section in [_hue]: the owner's word of
  /// 2026-11-06, «серый цвет кнопок должен стать таким же, как тихий цвет
  /// зеленого раздела».
  static Color _quiet(ThemeData theme) =>
      quietIn(theme, theme.textTheme.labelSmall, _hue(theme))?.color ??
      theme.colorScheme.onSurfaceVariant;

  /// The last heading above [item], if any.
  static TodoHeading? _headingOf(TodoItem item, List<TodoHeading> headings) {
    TodoHeading? found;
    for (final heading in headings) {
      if (heading.line > item.line) break;
      found = heading;
    }
    return found;
  }

  /// «No tasks», and for a file whose list items have no boxes the button
  /// that gives them one, as the pane's question does: a file taken here is
  /// not asked about.
  /// Undo and redo of the changes to the file ([TodoDocument.undo]), at the
  /// top left of the rows: the owner's words of 2026-10-30, «нужна отмена
  /// действий» and «я вижу, что это будут отдельные кнопки, например,
  /// в верхнем левом углу». Their row is also the room over the first task
  /// for its tab, «надо только первой задаче дать место для них». Under
  /// them, why the last press did nothing, while the text stays as it left
  /// it.
  Widget _history(BuildContext context, AppLocalizations words) {
    final document = widget.document;
    final theme = Theme.of(context);
    // The sign as a button in a card wears it, its size and its colour, by
    // the owner's word of 2026-10-30, «сделай как в карточках»: larger than
    // the signs on a tab, «кнопки отмены сделай покрупнее», and the 16
    // points of the first try «слишком большие».
    Widget action(
      String key,
      AgentSign sign,
      String tooltip, {
      required ActOf what,
      required bool can,
      required bool Function() step,
    }) => Opacity(
      opacity: can ? 1 : todoCarriedFade,
      child: IgnorePointer(
        ignoring: !can,
        child: Tooltip(
          message: tooltip,
          waitDuration: const Duration(milliseconds: 600),
          child: HoverGround(
            child: InkWell(
              key: ValueKey(key),
              borderRadius: BorderRadius.circular(todoTabRadius),
              onTap: () => _turn(what, step),
              child: SizedBox(
                width: _historyHeight + 2,
                height: _historyHeight,
                child: Center(
                  child: AgentMark(
                    sign,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: _historyHeight,
          child: Row(
            children: [
              action(
                'todo-undo',
                AgentSign.undo,
                words.todoUndo,
                what: ActOf.undo,
                // An open field may hold typing that its press puts in the
                // file first, to be taken back ([_turn]).
                can:
                    document.canUndo ||
                    (document.state is TodoReady &&
                        (_editing != null ||
                            _noting != null ||
                            _naming != null ||
                            _addingTo != null)),
                step: document.undo,
              ),
              action(
                'todo-redo',
                AgentSign.redo,
                words.todoRedo,
                what: ActOf.redo,
                can: document.canRedo,
                step: document.redo,
              ),
            ],
          ),
        ),
        if (_refusedAt case final text? when text == document.text)
          TodoNote(words.todoUndoRefused),
      ],
    );
  }

  /// A press on undo or redo: what is typed in a field goes into the file
  /// first, so that the press takes back the typing, as the last change.
  void _turn(ActOf what, bool Function() step) {
    _commitAll();
    act(Act(OwnerAction.todoPress, what: what));
    final done = step();
    setState(() => _refusedAt = done ? null : widget.document.text);
  }

  /// A heading over its tasks; [section] tells the one over the open tasks
  /// from the one over the done.
  Widget _caption(
    BuildContext context,
    TodoHeading heading, {
    required String section,
    int depth = 0,
  }) {
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('todo-$section-${heading.line}'),
      padding: EdgeInsets.only(
        left: depth * todoNestingStep + todoMarkWidth + todoMarkGap,
        top: 2,
      ),
      child: Text(
        heading.text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: todoHeadingStyle(theme),
      ),
    );
  }

  /// [heading] over the open tasks, a section of the file: the owner's word
  /// of 2026-10-31, «сделать разделы». The fold sign before it folds the
  /// section, which then says how many open tasks it holds; a press on its
  /// words opens their field at once, as a task's words do. Under the
  /// pointer it shows the grip that carries the section among those of its
  /// level and the «+» that adds a task to it. A task carried and nested
  /// under none is put first in the section by a drop on its lower half, and
  /// right over the heading, last in what stands over it, by one on its
  /// upper half.
  Widget _section(
    BuildContext context,
    AppLocalizations words,
    TodoHeading heading, {
    required int depth,
    required bool folded,
    required int count,
    required bool ready,
    TodoHeading? closes,
    bool filled = false,
  }) {
    final theme = Theme.of(context);
    final style = todoHeadingStyle(theme);
    final naming = ready && _naming?.line == heading.line;
    final carried = _carryingSection?.line == heading.line;
    // The grip stays while its section is carried: a draggable gone from
    // the tree is not told its carrying ended.
    final hovered =
        ready &&
        !naming &&
        (carried ||
            _sectionMenuFor == heading.line ||
            (_captionHovered == heading.line &&
                _wayLeft == null &&
                _carrying == null &&
                _carryingSection == null));
    final file = widget.document.path;
    return MouseRegion(
      key: ValueKey('todo-heading-${heading.line}'),
      onEnter: (_) => setState(() => _captionHovered = heading.line),
      onExit: (_) => setState(() {
        if (_captionHovered == heading.line) _captionHovered = null;
      }),
      // The last row shown of the section of [closes] takes the section
      // carried after that one.
      child: Padding(
        padding: EdgeInsets.only(left: depth * todoNestingStep),
        child: TodoDrop<_CarriedSection>(
          takes:
              !carried &&
              ready &&
              (closes != null || _sectionsAmong.contains(heading.line)),
          // A section with rows shown under its heading is gone after from
          // its last row ([closes]), not from the heading.
          side: closes != null
              ? true
              : filled
              ? false
              : null,
          preview: _placedSection,
          depth: _aimDepth,
          fits: ({required after}) =>
              _sectionFits(closes ?? heading, after: after),
          onDrop: ({required after}) =>
              _dropSection(closes ?? heading, after: after),
          child: TodoDrop<_CarriedTask>(
            takes: ready && _carryIntoSections,
            preview: _placedTask,
            depth: _aimDepth,
            fits: ({required after}) => _fitsAt(heading, after: after),
            onDrop: ({required after}) =>
                after ? _dropInto(heading) : _dropOver(heading),
            child: Opacity(
              opacity: carried ? todoCarriedFade : 1,
              child: Builder(
                builder: (rowContext) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: hovered ? _lit(theme) : null,
                    border: hovered ? Border.all(color: _outline(theme)) : null,
                    borderRadius: BorderRadius.circular(todoTabRadius),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: todoMarkWidth,
                          height: rowActionHeight,
                          child: PlainPress(
                            key: ValueKey('todo-fold-${heading.line}'),
                            act: Act(
                              OwnerAction.blockFold,
                              what: ActOf.todoSection,
                              on: !folded,
                            ),
                            onPressed: () => widget.window.setTodoFolded(
                              file,
                              heading.text,
                              folded: !folded,
                            ),
                            child: Center(
                              child: FoldMark(
                                folded: folded,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: todoMarkGap),
                        Expanded(
                          child: naming
                              ? KeyedSubtree(
                                  key: _headingFieldKey,
                                  child: _headingField(context, style),
                                )
                              : Builder(
                                  builder: (context) => Listener(
                                    behavior: HitTestBehavior.opaque,
                                    onPointerDown: ready
                                        ? (event) {
                                            if (event.buttons !=
                                                    kPrimaryButton ||
                                                _otherPressDown(event)) {
                                              return;
                                            }
                                            _startHeading(
                                              heading,
                                              caret: todoTextOffsetAt(
                                                context,
                                                event.position,
                                              ),
                                            );
                                          }
                                        : null,
                                    child: Padding(
                                      key: ValueKey(
                                        'todo-heading-words-${heading.line}',
                                      ),
                                      padding: _wordsPadding(context, style),
                                      child: Text(
                                        folded
                                            ? '${heading.text} ($count)'
                                            : heading.text,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: style,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                        if (hovered) ...[
                          _sectionGrip(context, words, heading, rowContext),
                          HoverGround(
                            child: BlockAction.sign(
                              sign: AgentMark(
                                AgentSign.plus,
                                key: ValueKey(
                                  'todo-section-add-${heading.line}',
                                ),
                                color: _quiet(theme),
                                size: 10,
                              ),
                              tooltip: words.todoSectionAdd,
                              act: const Act(
                                OwnerAction.todoPress,
                                what: ActOf.newTask,
                              ),
                              onPressed: () => _openSectionTask(heading),
                            ),
                          ),
                          HoverGround(
                            child: _sectionRemove(context, words, heading),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The × of [heading]'s row. A section with nothing under its heading goes
  /// at once; one with anything under it asks whether the heading goes
  /// alone, what stood under it staying for the section above
  /// ([removeHeading]), or the section with all of it ([removeSection]): the
  /// owner's word of 2026-11-01, «сейчас нет кнопки удаления раздела. но
  /// нужен выбор: удалить только заголовок раздела или весь раздел
  /// с задачами». The undo button takes either back.
  Widget _sectionRemove(
    BuildContext context,
    AppLocalizations words,
    TodoHeading heading,
  ) {
    final sign = AgentMark(
      AgentSign.cross,
      key: ValueKey('todo-section-remove-${heading.line}'),
      size: 10,
      color: _quiet(Theme.of(context)),
    );
    if (!todoSectionHolds(widget.document.text, heading)) {
      return BlockAction.sign(
        sign: sign,
        tooltip: words.todoSectionRemove,
        act: const Act(
          OwnerAction.todoPress,
          what: ActOf.removeSection,
          on: true,
        ),
        onPressed: () => _removeSection(heading, whole: true),
      );
    }
    final theme = Theme.of(context);
    final item = panelMenuItemStyle(theme);
    return MenuAnchor(
      style: panelMenuStyle(theme),
      onOpen: () => setState(() => _sectionMenuFor = heading.line),
      onClose: () => _sectionMenuClosed(heading.line),
      menuChildren: [
        MenuItemButton(
          key: ValueKey('todo-section-remove-heading-${heading.line}'),
          style: item,
          onPressed: acted(
            const Act(
              OwnerAction.todoPress,
              what: ActOf.removeSection,
              on: false,
            ),
            () => _removeSection(heading, whole: false),
          ),
          child: Text(words.todoSectionRemoveHeading),
        ),
        MenuItemButton(
          key: ValueKey('todo-section-remove-all-${heading.line}'),
          style: item,
          onPressed: acted(
            const Act(
              OwnerAction.todoPress,
              what: ActOf.removeSection,
              on: true,
            ),
            () => _removeSection(heading, whole: true),
          ),
          child: Text(words.todoSectionRemoveAll),
        ),
      ],
      builder: (context, menu, _) => BlockAction.sign(
        sign: sign,
        tooltip: words.todoSectionRemove,
        act: null,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }

  /// The menu of the × of the heading at [line] closed: its row lets its
  /// buttons go with the pointer again. A menu closes as its anchor goes
  /// too, while the rows are built, and the rows are then told a frame on.
  void _sectionMenuClosed(int line) {
    if (_sectionMenuFor != line) return;
    _sectionMenuFor = null;
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  /// [built]'s heading taken out of the file, with all its section if
  /// [whole], or alone, what stood under it staying for the section above.
  /// The fields open put what they hold in the file first, and a heading
  /// that goes leaves no fold behind for one of its words to come.
  void _removeSection(TodoHeading built, {required bool whole}) {
    final document = widget.document;
    if (document.state is! TodoReady) return;
    _commitAll();
    final heading = _headingNear(built);
    if (heading == null) return;
    final before = document.text;
    final gone = whole
        ? [
            for (final under in todoHeadings(before))
              if (under.line >= heading.line && under.line < heading.end) under,
          ]
        : [heading];
    document.edit(
      whole ? removeSection(before, heading) : removeHeading(before, heading),
    );
    if (document.text == before) return;
    final file = document.path;
    final folded = widget.window.layout.todoFolded[file] ?? const <String>[];
    for (final under in gone) {
      if (folded.contains(under.text)) {
        widget.window.setTodoFolded(file, under.text, folded: false);
      }
    }
    setState(() {
      _captionHovered = null;
      _sectionMenuFor = null;
    });
  }

  /// The handle [heading]'s section is carried up and down by, with the
  /// headings under it, to stand before or after a section of its level
  /// ([todoSectionSiblings]). [row] is the context of the heading's row,
  /// which what is carried stands as wide as.
  Widget _sectionGrip(
    BuildContext context,
    AppLocalizations words,
    TodoHeading heading,
    BuildContext row,
  ) {
    final theme = Theme.of(context);
    return Listener(
      onPointerDown: (event) {
        if (event.buttons != kPrimaryButton || _otherPressDown(event)) return;
        _commitAll();
        _grippedRow = row.findRenderObject() as RenderBox?;
        _grippedSection = _headingNear(heading);
      },
      child: Draggable<_CarriedSection>(
        data: const _CarriedSection(),
        axis: Axis.vertical,
        affinity: Axis.vertical,
        dragAnchorStrategy: (_, _, position) {
          final box = _grippedRow;
          return box == null || !box.attached
              ? Offset.zero
              : box.globalToLocal(position);
        },
        feedbackOffset: _aimShift,
        ignoringFeedbackPointer: false,
        onDragStarted: _sectionCarryStart,
        onDragEnd: (_) => _sectionCarryEnd(),
        feedback: MouseRegion(
          cursor: SystemMouseCursors.grabbing,
          opaque: false,
          hitTestBehavior: HitTestBehavior.translucent,
          child: IgnorePointer(
            child: Builder(
              builder: (context) => Opacity(
                opacity: todoCarriedAloftFade,
                child: _carriedSection(context, heading),
              ),
            ),
          ),
        ),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          onHover: (event) {
            final box = row.findRenderObject() as RenderBox?;
            if (box == null || !box.hasSize) return;
            _aim(
              depth: box.size.height / 2,
              held: box.globalToLocal(event.position),
            );
          },
          child: Tooltip(
            message: words.todoSectionMove,
            waitDuration: const Duration(milliseconds: 600),
            child: _gripSign(
              theme,
              key: ValueKey('todo-section-grip-${heading.line}'),
            ),
          ),
        ),
      ),
    );
  }

  /// What the grip of [heading] carries: its row, lit, as wide as it stood,
  /// or as wide as where it would stand when [placed] ([TodoDrop.preview]).
  Widget _carriedSection(
    BuildContext context,
    TodoHeading heading, {
    bool placed = false,
  }) {
    final theme = Theme.of(context);
    final style = todoHeadingStyle(theme);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: placed ? null : _sectionCarryWidth,
        padding: const EdgeInsets.only(top: 2),
        decoration: BoxDecoration(
          color: _lit(theme),
          border: placed ? null : Border.all(color: _outline(theme)),
          borderRadius: BorderRadius.circular(todoTabRadius),
        ),
        child: Row(
          children: [
            SizedBox(
              width: todoMarkWidth,
              height: rowActionHeight,
              child: Center(
                child: FoldMark(
                  folded: false,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: todoMarkGap),
            Expanded(
              child: Text(
                heading.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            _gripSign(theme),
          ],
        ),
      ),
    );
  }

  /// The words of the heading being renamed, where they stood: Enter or the
  /// keys going elsewhere put them in the file, Escape leaves them as they
  /// were.
  Widget _headingField(BuildContext context, TextStyle? style) => Shortcuts(
    shortcuts: todoNewKeys,
    child: Actions(
      actions: {
        TodoCommitIntent: TodoWhenNotComposing<TodoCommitIntent>(
          _headingWords,
          _commitHeading,
        ),
        TodoCancelIntent: TodoWhenNotComposing<TodoCancelIntent>(
          _headingWords,
          () => _closeHeading(),
        ),
      },
      child: Padding(
        padding: _wordsPadding(context, style).copyWith(right: 0),
        child: TextField(
          key: const ValueKey('todo-heading-edit'),
          controller: _headingWords,
          focusNode: _headingFocus,
          selectAllOnFocus: false,
          style: style,
          cursorWidth: todoCursorWidth,
          maxLines: 1,
          keyboardType: TextInputType.text,
          inputFormatters: [
            FilteringTextInputFormatter.deny(
              RegExp(r'[\r\n]+'),
              replacementString: ' ',
            ),
          ],
          scrollPadding: EdgeInsets.zero,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration.collapsed(hintText: null),
        ),
      ),
    ),
  );

  /// The task to add to the section of [_addingTo], under its own tasks:
  /// Enter adds it and keeps the field for the next one; Escape closes it,
  /// and the keys going elsewhere add what it holds and close it.
  Widget _sectionTaskField(BuildContext context, AppLocalizations words) =>
      _entry(
        context,
        key: const ValueKey('todo-section-new'),
        controller: _sectionTask,
        focus: _sectionTaskFocus,
        hint: words.todoBlockNew,
        box: true,
        onCommit: () => _addInSection(stay: true),
        onCancel: _closeSectionTask,
      );

  /// «New section»: Enter puts a heading of the words at the end of the
  /// file ([appendSection]) and keeps the field for the next one; Escape
  /// drops them.
  Widget _newSectionField(BuildContext context, AppLocalizations words) {
    final document = widget.document;
    return _entry(
      context,
      key: const ValueKey('todo-new-section'),
      controller: _newSection,
      focus: _newSectionFocus,
      hint: words.todoSectionNew,
      box: false,
      onCommit: () {
        if (document.state is! TodoReady) return;
        final text = document.text;
        document.edit(appendSection(text, _newSection.text));
        if (document.text != text) _newSection.clear();
      },
      onCancel: () {
        _newSection.clear();
        if (_newSectionFocus.hasFocus) _home.requestFocus();
      },
    );
  }

  /// A field of one line for words to come: a task's, with its box from the
  /// first letter, when [box], or a heading's, quiet as headings are.
  Widget _entry(
    BuildContext context, {
    required Key key,
    required TextEditingController controller,
    required FocusNode focus,
    required String hint,
    required bool box,
    required VoidCallback onCommit,
    required VoidCallback onCancel,
  }) {
    final theme = Theme.of(context);
    final style = box ? theme.textTheme.bodySmall : todoHeadingStyle(theme);
    final room = _wordsPadding(context, style);
    return Shortcuts(
      shortcuts: todoNewKeys,
      child: Actions(
        actions: {
          TodoCommitIntent: TodoWhenNotComposing<TodoCommitIntent>(
            controller,
            onCommit,
          ),
          TodoCancelIntent: TodoWhenNotComposing<TodoCancelIntent>(
            controller,
            () => onCancel(),
          ),
        },
        child: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: todoMarkWidth,
                height: rowActionHeight,
                child: box
                    ? ListenableBuilder(
                        listenable: controller,
                        builder: (context, _) => controller.text.isEmpty
                            ? const SizedBox.shrink()
                            : const TodoBox(done: false),
                      )
                    : null,
              ),
              const SizedBox(width: todoMarkGap),
              Expanded(
                child: TextField(
                  key: key,
                  controller: controller,
                  focusNode: focus,
                  style: style,
                  maxLines: null,
                  keyboardType: TextInputType.text,
                  inputFormatters: [
                    FilteringTextInputFormatter.deny(
                      RegExp(r'[\r\n]+'),
                      replacementString: ' ',
                    ),
                  ],
                  textInputAction: TextInputAction.done,
                  onEditingComplete: onCommit,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.only(
                      top: room.top,
                      bottom: room.bottom,
                    ),
                    hintText: hint,
                    hintStyle: quieted(theme, style),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The row of [item], the task at [place] among the tasks of the file.
  Widget _row(
    BuildContext context,
    AppLocalizations words,
    TodoItem item, {
    required int place,
    required bool ready,
    TodoHeading? closes,
    TodoItem? closesTask,
    bool parent = false,
  }) {
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final style = todoWordsStyle(
      theme,
      done: item.done,
      taken: _sentOf(item) != null,
    );
    final editing = ready && _editing?.line == item.line;
    final noting = ready && _noting?.line == item.line;
    final tabbed = ready && _tabbed(item, place);
    final carried = _carrying?.line == item.line;
    // Keyed by its place among the tasks, which a field's write leaves as it
    // was while it moves the lines: a press already down on the row stays
    // with it. The keys by line stand under what takes the presses, so that
    // a new line does not build those again.
    return MouseRegion(
      key: ValueKey('todo-row-$place'),
      onEnter: (event) => _enteredRow(place, event.position),
      onExit: (event) => _leftRow(place, event.position),
      child: Listener(
        onPointerDown: (event) => _pressDown(item, place, event),
        onPointerUp: (event) => _pressUp(event.pointer),
        onPointerCancel: (event) => _pressUp(event.pointer),
        child: Padding(
          padding: EdgeInsets.only(left: _nesting(item)),
          child: TodoDrop<_CarriedSection>(
            // The last row shown of the section of [closes] takes the
            // section carried after that one.
            takes: closes != null && ready,
            side: true,
            preview: _placedSection,
            depth: _aimDepth,
            fits: ({required after}) =>
                closes != null && _sectionFits(closes, after: true),
            onDrop: ({required after}) => _dropSection(closes!, after: true),
            child: TodoDrop<_CarriedTask>(
              // The last task shown nested under one of the level carried
              // ([closesTask]) takes it after that one; that one, the
              // [parent], only before it.
              takes:
                  !carried &&
                  ready &&
                  (closesTask != null || _among.contains(item.line)),
              side: closesTask != null
                  ? true
                  : parent
                  ? false
                  : null,
              // Out to the left as far as the one it goes after stands.
              preview: (context) => LayoutBuilder(
                builder: (context, room) {
                  final out = closesTask == null
                      ? 0.0
                      : _nesting(item) - _nesting(closesTask);
                  return OverflowBox(
                    alignment: Alignment.centerRight,
                    fit: OverflowBoxFit.deferToChild,
                    minWidth: room.maxWidth + out,
                    maxWidth: room.maxWidth + out,
                    child: _placedTask(context),
                  );
                },
              ),
              depth: _aimDepth,
              fits: ({required after}) =>
                  _fits(closesTask ?? item, after: closesTask != null || after),
              onDrop: ({required after}) =>
                  _drop(closesTask ?? item, after: closesTask != null || after),
              child: Opacity(
                opacity: carried ? todoCarriedFade : 1,
                child: _sentBeside(
                  context,
                  words,
                  item,
                  child: TodoLit(
                    anchor: _anchorAt(place),
                    lit: tabbed,
                    inline: tabbed && _tabInline,
                    colour: _lit(theme),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: todoMarkWidth,
                                height: rowActionHeight,
                                child: TodoBox(
                                  markKey: ValueKey('todo-box-${item.line}'),
                                  done: item.done,
                                  // In the quiet colour of the signs on its
                                  // tab, while lit: the owner's word of
                                  // 2026-11-06, «можем ли поменять и цвет
                                  // чекбокса?».
                                  colour: tabbed ? _quiet(theme) : null,
                                  onPressed: ready
                                      ? () => _toggle(item, place)
                                      : null,
                                ),
                              ),
                              const SizedBox(width: todoMarkGap),
                              Expanded(
                                child: editing
                                    ? KeyedSubtree(
                                        key: _wordsFieldKey,
                                        child: _wordsField(context, plain),
                                      )
                                    : Builder(
                                        // At once as the press goes down, with no
                                        // splash, as the comment: the owner's word of
                                        // 2026-10-30, «пусть заголовок открывается сразу
                                        // как в комментарии».
                                        builder: (context) => Listener(
                                          behavior: HitTestBehavior.opaque,
                                          onPointerDown: ready
                                              ? (event) {
                                                  if (event.buttons !=
                                                          kPrimaryButton ||
                                                      _otherPressDown(event)) {
                                                    return;
                                                  }
                                                  // Heard before the row ([_pressDown]):
                                                  // the press is this row's before a
                                                  // field writes and moves the lines.
                                                  _press = (
                                                    place: place,
                                                    line: item.line,
                                                    text: item.text,
                                                  );
                                                  _start(
                                                    item,
                                                    place,
                                                    caret: todoTextOffsetAt(
                                                      context,
                                                      event.position,
                                                    ),
                                                  );
                                                }
                                              : null,
                                          child: Padding(
                                            key: ValueKey(
                                              'todo-item-${item.line}',
                                            ),
                                            padding: _wordsPadding(
                                              context,
                                              plain,
                                            ),
                                            child: Text(
                                              item.text,
                                              style: style,
                                            ),
                                          ),
                                        ),
                                      ),
                              ),
                            ],
                          ),
                          if (noting)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: todoMarkWidth + todoMarkGap,
                                top: todoParagraphGap,
                              ),
                              child: KeyedSubtree(
                                key: _noteFieldKey,
                                child: _noteField(context, words),
                              ),
                            )
                          else if (item.note.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: todoMarkWidth + todoMarkGap,
                                top: todoParagraphGap,
                              ),
                              child: TodoNoteField(
                                markKey: ValueKey('todo-note-${item.line}'),
                                note: item.note,
                                style: _noteStyle(theme),
                                onPressed: ready && !item.noteFixed
                                    ? (at, event) {
                                        if (_otherPressDown(event)) return;
                                        // The comment hears the press go down before
                                        // the row does ([_pressDown]), and opens at
                                        // once: the press is this row's before a field
                                        // writes and moves the lines.
                                        _press = (
                                          place: place,
                                          line: item.line,
                                          text: item.text,
                                        );
                                        _startNote(item, place, caret: at);
                                      }
                                    : null,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// [child], the row of [item], and at its right the sign of the session
  /// it was taken to ([_sentMark]), outside the ground it is lit on: the
  /// tab over the row's right end leaves it where a press finds it. Not on
  /// a task ticked.
  Widget _sentBeside(
    BuildContext context,
    AppLocalizations words,
    TodoItem item, {
    required Widget child,
  }) {
    final sent = item.done ? null : _sentOf(item);
    if (sent == null) return child;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: child),
        _sentMark(context, words, item, sent),
      ],
    );
  }

  /// A comment: small and quiet, whether its task is open or done. Shown, it
  /// stands a paragraph a line, a little apart and a little under the words
  /// ([todoParagraphGap]).
  static TextStyle? _noteStyle(ThemeData theme) => theme.textTheme.bodySmall
      ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

  /// The comment of the task being edited: Shift-Enter is a new line, a
  /// paragraph of the comment, Enter puts it in the file, Escape leaves it
  /// as it was, Backspace at its start joins its first paragraph to the
  /// words ([_join]) and Up on its first line goes to the words ([_up]). Tab
  /// is the rows' ([todoTabKeys]).
  Widget _noteField(BuildContext context, AppLocalizations words) {
    final theme = Theme.of(context);
    return Shortcuts(
      shortcuts: todoNoteKeys,
      child: Actions(
        actions: {
          TodoCommitIntent: TodoWhenNotComposing<TodoCommitIntent>(
            _note,
            _commitNote,
          ),
          TodoNewLineIntent: TodoWhenNotComposing<TodoNewLineIntent>(
            _note,
            _newLine,
          ),
          TodoJoinIntent: TodoWhen<TodoJoinIntent>(_note, _noteAtStart, _join),
          TodoUpIntent: TodoWhen<TodoUpIntent>(_note, _noteOnFirstLine, _up),
          TodoEarlierIntent: TodoWhenNotComposing<TodoEarlierIntent>(
            _note,
            () => _shift(up: true),
          ),
          TodoLaterIntent: TodoWhenNotComposing<TodoLaterIntent>(
            _note,
            () => _shift(up: false),
          ),
          TodoCancelIntent: TodoWhenNotComposing<TodoCancelIntent>(
            _note,
            () => _closeNote(),
          ),
        },
        child: TextField(
          key: const ValueKey('todo-note-edit'),
          controller: _note,
          focusNode: _noteFocus,
          style: _noteStyle(theme),
          // The paragraphs' room ([todoNoteSpan]) is in the height of their
          // first letters, which a forced strut would take back.
          strutStyle: StrutStyle.disabled,
          cursorWidth: todoCursorWidth,
          scrollPadding: EdgeInsets.zero,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          decoration: InputDecoration.collapsed(
            hintText: words.todoNoteHint,
            hintStyle: quieted(theme, _noteStyle(theme)),
          ),
        ),
      ),
    );
  }

  /// A line feed at the caret of the comment's field, over what is selected.
  void _newLine() {
    final value = _note.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _note.value = value.copyWith(
      text: value.text.replaceRange(selection.start, selection.end, '\n'),
      selection: TextSelection.collapsed(offset: selection.start + 1),
      composing: TextRange.empty,
    );
  }

  /// The words in their row, whole, a line under another when they are
  /// wider than it: the first line in the middle of the row's height, and
  /// short of the edge by the room the field keeps for its caret
  /// ([todoCaretRoom]), so that the field wraps them where they were wrapped.
  static EdgeInsets _wordsPadding(BuildContext context, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: ' ', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final room = max(0.0, (rowActionHeight - painter.height) / 2);
    painter.dispose();
    return EdgeInsets.only(top: room, bottom: room, right: todoCaretRoom);
  }

  /// The words of the task being edited, where they stood in their row, of
  /// as many lines ([_wordsPadding]). Neither field scrolls the rows to keep
  /// room around itself, as a field taking the keys does: the rows would
  /// jump under the press.
  Widget _wordsField(BuildContext context, TextStyle? style) => Shortcuts(
    shortcuts: todoWordsKeys,
    child: Actions(
      actions: {
        TodoCommitIntent: TodoWhenNotComposing<TodoCommitIntent>(
          _words,
          () => _commit(),
        ),
        TodoNoteIntent: TodoWhenNotComposing<TodoNoteIntent>(_words, _split),
        TodoDownIntent: TodoWhen<TodoDownIntent>(
          _words,
          () => !(_editing?.noteFixed ?? true) && _wordsOnLastLine(),
          _down,
        ),
        TodoEarlierIntent: TodoWhenNotComposing<TodoEarlierIntent>(
          _words,
          () => _shift(up: true),
        ),
        TodoLaterIntent: TodoWhenNotComposing<TodoLaterIntent>(
          _words,
          () => _shift(up: false),
        ),
        TodoCancelIntent: TodoWhenNotComposing<TodoCancelIntent>(
          _words,
          () => _close(),
        ),
      },
      child: Padding(
        padding: _wordsPadding(context, style).copyWith(right: 0),
        child: TextField(
          key: const ValueKey('todo-edit'),
          controller: _words,
          focusNode: _wordsFocus,
          selectAllOnFocus: _wordsCaretKept ? false : null,
          style: style,
          cursorWidth: todoCursorWidth,
          maxLines: null,
          keyboardType: TextInputType.text,
          // The words are a line of the file: one pasted on many lines
          // comes in as one.
          inputFormatters: [
            FilteringTextInputFormatter.deny(
              RegExp(r'[\r\n]+'),
              replacementString: ' ',
            ),
          ],
          scrollPadding: EdgeInsets.zero,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _commit(),
          decoration: const InputDecoration.collapsed(hintText: null),
        ),
      ),
    ),
  );

  /// How many sections [heading] stands in, three at most, as tasks nest:
  /// a step for each, a level skipped in the file making none.
  static int _depthOf(TodoHeading heading, List<TodoHeading> headings) =>
      headings
          .where(
            (outer) => outer.line < heading.line && heading.line < outer.end,
          )
          .length
          .clamp(0, 3);

  /// A step for each two spaces before the marker, three at most: the
  /// block is narrow.
  static double _nesting(TodoItem item) =>
      (item.indent ~/ 2).clamp(0, 3) * todoNestingStep;

  /// «New task»: Enter adds what is typed, and the field keeps the keys for
  /// the next one; Escape drops it, and the keys stay in the rows. What the
  /// document did not take, its file gone meanwhile, stays in the field;
  /// spaces alone are no task, and Enter clears them. The task goes last
  /// before the first section of the file ([addTodoOnTop]), and the folded
  /// sections it lands in open, so that it stays in sight, as the «+» of a
  /// section opens its own.
  /// Long words wrap onto more lines, as a task's own field wraps them.
  Widget _field(BuildContext context, AppLocalizations words) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final document = widget.document;
    void add() {
      if (_newTask.text.trim().isEmpty) {
        _newTask.clear();
        return _newTaskEnded();
      }
      if (document.state is! TodoReady) return;
      final text = document.text;
      final added = addTodoOnTop(text, _newTask.text);
      if (added == null) return;
      document.edit(added.text);
      if (document.text == text) return;
      _newTask.clear();
      _newTaskEnded();
      _openSectionsOf(added.line);
    }

    // Its first line as high as a task's, so that the box beside it stands
    // where a task's would.
    final room = _wordsPadding(context, style);
    return Shortcuts(
      shortcuts: todoNewKeys,
      child: Actions(
        actions: {
          TodoCommitIntent: TodoWhenNotComposing<TodoCommitIntent>(
            _newTask,
            add,
          ),
          TodoCancelIntent: TodoWhenNotComposing<TodoCancelIntent>(
            _newTask,
            () {
              _newTask.clear();
              _newTaskEnded();
              if (_newFocus.hasFocus) _home.requestFocus();
            },
          ),
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The box of the task it will be, from its first letter: the
              // owner's word of 2026-10-30, «пусть у новой задачи сразу
              // появляется метка, если есть хотя бы один символ».
              SizedBox(
                width: todoMarkWidth,
                height: rowActionHeight,
                child: ListenableBuilder(
                  listenable: _newTask,
                  builder: (context, _) => _newTask.text.isEmpty
                      ? const SizedBox.shrink()
                      : const TodoBox(
                          markKey: ValueKey('todo-new-box'),
                          done: false,
                        ),
                ),
              ),
              const SizedBox(width: todoMarkGap),
              Expanded(
                // The keys leaving the field add the task: the owner's word
                // of 2026-11-01, «записал новую задачу, ткнул в другом месте,
                // но … она так и осталась висеть несохранённой», and «черновик
                // не надо делать - сохраняй сразу при выходе».
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (focused) {
                    if (!focused && mounted) add();
                  },
                  child: TextField(
                    key: const ValueKey('todo-new'),
                    controller: _newTask,
                    focusNode: _newFocus,
                    style: style,
                    maxLines: null,
                    keyboardType: TextInputType.text,
                    // A task is a line of the file: one pasted on many lines
                    // comes in as one.
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(
                        RegExp(r'[\r\n]+'),
                        replacementString: ' ',
                      ),
                    ],
                    textInputAction: TextInputAction.done,
                    onEditingComplete: add,
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.only(
                        top: room.top,
                        bottom: room.bottom,
                      ),
                      hintText: words.todoBlockNew,
                      hintStyle: quieted(theme, style),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The choice of a [TodoConflict] over the rows: «Take the file» drops the
/// owner's pending edit, «Keep mine» writes it over the file's.
///
/// The buttons stand under the words, at the end, and go under each other
/// where a narrow panel has no room for both in one line.
class TodoConflictBar extends StatelessWidget {
  const TodoConflictBar({super.key, required this.document});

  final TodoDocument document;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(words.todoConflict, style: theme.textTheme.bodySmall),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: acted(
                    const Act(OwnerAction.todoPress, what: ActOf.takeOutside),
                    document.takeOutside,
                  ),
                  child: Text(words.todoTakeOutside),
                ),
                TextButton(
                  onPressed: acted(
                    const Act(OwnerAction.todoPress, what: ActOf.keepMine),
                    document.keepMine,
                  ),
                  child: Text(words.todoKeepMine),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One line of small print where the words of the rows start.
class TodoNote extends StatelessWidget {
  const TodoNote(this.says, {super.key});

  final String says;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      left: todoMarkWidth + todoMarkGap,
      bottom: 2,
    ),
    child: Text(says, style: Theme.of(context).textTheme.bodySmall),
  );
}

/// What the grip of a task carries ([TodoRows]); the task is the rows' to
/// know.
final class _CarriedTask {
  const _CarriedTask();
}

/// What the grip of a section's heading carries; the section is the rows'
/// to know.
final class _CarriedSection {
  const _CarriedSection();
}

/// How tall the row of undo and redo stands over the rows ([_history]), and
/// how tall its buttons are; taller than a tab, which it has room for.
const double _historyHeight = 20;
