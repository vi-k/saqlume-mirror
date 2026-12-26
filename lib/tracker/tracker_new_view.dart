import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../console/console_font.dart';
import '../console/console_palette.dart';
import '../console/drawer_colour.dart' show historyPaint;
import '../console/drawer_line.dart';
import '../console/prompt_rule.dart';
import '../console/session_words.dart' show heldTaskWords;
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdFrame;
import '../markdown/md_glyphs.dart' show timeColour;
import '../panel/blocks/agent_marks.dart';
import 'routine_key.dart';
import 'tracker_book.dart';
import 'tracker_feed.dart' show TrackerActionWord;
import 'tracker_grid.dart';
import 'tracker_item_block.dart' show trackerItemPaint;
import 'tracker_model.dart';
import 'tracker_offers.dart' show TrackerSeveralRefusals, trackerRefusalSaid;
import 'tracker_pill.dart' show TrackerPill;
import 'tracker_release_parts.dart';
import 'tracker_routine_tab.dart';
import 'tracker_row_parts.dart'
    show
        TrackerEpicChoice,
        trackerRoutineColour,
        trackerRoutineSign,
        TrackerTags,
        TrackerTypeMenu,
        TrackerTypeSign,
        trackerOpenEpics;
import 'tracker_slug.dart';
import 'tracker_task_view.dart'
    show trackerGridField, trackerHeadingField, trackerInsert, trackerIsEnter;

/// Whether the tab [path] closes without a word: it is no new item's, or
/// it holds no words ([TrackerBook.hasNewDraftText]) and «Create» is not
/// under way. Otherwise the window asks [trackerNewTabMayClose].
bool trackerNewTabClosesAtOnce(TrackerBook book, String path) =>
    !book.sendingDraftOf(path) && !book.hasNewDraftText(path);

/// Whether the tab [path] of a new task or epic may close: at once when it
/// holds no words ([TrackerBook.hasNewDraftText]), otherwise once the owner
/// answers «Discard» to «Discard the draft?», its draft then dropped. While
/// «Create» is under way it stays, without asking: the item is made
/// whatever the answer, and the tab becomes its tab. Any other tab may
/// close.
Future<bool> trackerNewTabMayClose(
  BuildContext context,
  TrackerBook book,
  String path,
) async {
  if (book.sendingDraftOf(path)) return false;
  if (!book.hasNewDraftText(path)) return true;
  final words = AppLocalizations.of(context)!;
  final yes = await showAppDialog<bool>(
    dialog: ActOf.draftDiscard,
    context: context,
    builder: (context) => AppDialog(
      title: words.trackerNewDiscardAsk,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('tracker-new-discard'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.trackerUnsentDiscard),
        ),
      ],
      children: [Text(words.trackerNewDiscardBody)],
    ),
  );
  if (yes != true) return false;
  book.dropNewDraft(path);
  return true;
}

/// A new task or epic written in a tab of the window's centre before it is
/// made, in a heading as a task's tab has (`TrackerTaskView`): a task's
/// sign of its kind and the title, its pill at the edge; the name of its
/// folder after the number, which follows the title till the owner writes
/// one, and, for a task, its tags, then its «Type ▾», «Epic ▾» and
/// «Release ▾», a line each. Under the tab's line, on the feed's ground, what needs
/// doing as a task's feed shows its request, three lines and more, and a
/// line lower «Create». «Create» waits for a title, and for the helper
/// while it makes the item; the number it answers goes to [onMade], for the
/// tab to become the item's, and the draft goes. A refusal, or an answer
/// lost, is said under «Create», and the draft stays.
///
/// Return in any field presses «Create», or with no title goes to it;
/// Shift-Return breaks a line of what needs doing. Tab goes from the title
/// to the folder's name, then to what needs doing. «Задача заводится по
/// Enter в любом поле или кнопкой «Завести». Cmd-Enter убрать» (task 160);
/// «окно новой задачи должно быть похоже на окно задачи» (the owner,
/// 2026-12-01, task 50).
///
/// What is written is kept by [book] ([TrackerBook.newDraft]) as it is
/// typed, not by the view, which is let go whenever another tab is shown.
/// See «Новая задача во вкладке» of
/// `docs/records/2026-11-30-tracker-archive-design.md` and
/// `docs/records/2026-12-02-new-task-window-design.md`.
class TrackerNewView extends StatefulWidget {
  const TrackerNewView({
    super.key,
    required this.book,
    required this.path,
    required this.onMade,
  });

  final TrackerBook book;

  /// The tab's path ([trackerNewTabPath]): the project, the draft, and the
  /// epic the task goes into, or that it is an epic.
  final String path;

  /// The number the new task or epic got.
  /// What the new item is named by: its number, a routine's key (task
  /// 426).
  final void Function(TrackerRef made) onMade;

  @override
  State<TrackerNewView> createState() => _TrackerNewViewState();
}

class _TrackerNewViewState extends State<TrackerNewView> {
  late final _made = trackerNewTabOf(widget.path)!;

  final _title = TextEditingController();
  final _folder = TextEditingController();
  final _body = TextEditingController();
  final _tags = TextEditingController();
  final _titleFocus = FocusNode(debugLabel: 'tracker-new-title');
  late final _folderFocus = FocusNode(debugLabel: 'tracker-new-folder')
    ..addListener(_folderFocusChanged);
  late final _bodyFocus = FocusNode(
    debugLabel: 'tracker-new-body',
    onKeyEvent: _bodyKey,
  );
  late final _tagsFocus = FocusNode(
    debugLabel: 'tracker-new-tags',
    onKeyEvent: _tagsKey,
  )..addListener(_tagsFocusChanged);

  /// Whether the folder's name follows the title: till the owner writes
  /// one of their own, and again once they empty it.
  var _follows = true;

  /// The tags as last let go of their field, comma between them, and
  /// whether the field is open.
  var _tagsText = '';
  var _tagging = false;

  /// A task's kind and whether it is put off from the start (task 76). No
  /// kind till the owner chooses one: the task is then of its project's
  /// default type ([trackerDefaultType]), as the list says it once read
  /// (task 424).
  TrackerTypeKey? _type;

  /// The kind the task is made of: the one chosen while its project offers
  /// it, else the project's default. A type taken away under the draft is
  /// no choice any more: the helper would refuse the task (task 534). Till
  /// the list is read the choice stands.
  TrackerTypeKey? get _kind {
    final list = widget.book.list(_made.project);
    final chosen = _type;
    if (chosen != null && (list?.workflow?.offered.contains(chosen) ?? true)) {
      return chosen;
    }
    return trackerDefaultType(list);
  }

  var _deferred = false;

  /// A task's epic, none outside epics, its tab's till another is chosen;
  /// its release, none for the next; and the release it was found in
  /// (task 160).
  late int? _epic = _made.epic;
  int? _release;
  int? _foundIn;

  /// The release chosen while it is open in [list]: one closed meanwhile
  /// is no choice any more, and the form shows the next one in its place,
  /// whose menu takes a press (task 420, review 1, finding 5).
  int? _openRelease(TrackerList? list) => switch (_release) {
    final number?
        when list?.releases().any((r) => r.number == number) ?? false =>
      number,
    _ => null,
  };

  /// Why the last «Create» was refused, until the next.
  String? _refused;

  /// A periodic task's settings (task 84), in the tab of a new periodic
  /// task alone: that tab is opened by the + of the Periodic block, and a
  /// task's tab has no choice of «Task | Periodic» (task 323: «в окне
  /// создания задачи выбор нет между одной и другой»).
  RoutineSettingsForm? _routine;

  /// The app's words, kept for the item made after the tab was let go: a
  /// session hears of a task added to its epic in them
  /// ([TrackerBook.change]).
  AppLocalizations? _words;

  @override
  void initState() {
    super.initState();
    final draft = widget.book.newDraft(widget.path);
    _title.text = draft?.title ?? '';
    _body.text = draft?.body ?? '';
    _tagsText = draft?.tags ?? '';
    _type = draft?.type;
    _deferred = draft?.deferred ?? false;
    if (draft != null) {
      _epic = draft.epic;
      _release = draft.release;
      _foundIn = draft.foundIn;
    }
    if (_made.routine case final made?) {
      _routine = switch (draft?.routine) {
        final routine? => RoutineSettingsForm.ofText(routine),
        null => RoutineSettingsForm(made: made),
      }..changes.addListener(_typed);
    }
    _follows = draft?.folder == null;
    _folder.text = draft?.folder ?? _stem(_title.text);
    _title.addListener(_titleChanged);
    _folder.addListener(_typed);
    _body.addListener(_typed);
    _tags.addListener(_typed);
    widget.book.addListener(_bookChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _words = AppLocalizations.of(context);
  }

  @override
  void dispose() {
    widget.book.removeListener(_bookChanged);
    _routine
      ?..changes.removeListener(_typed)
      ..dispose();
    _title.dispose();
    _folder.dispose();
    _body.dispose();
    _tags.dispose();
    _titleFocus.dispose();
    _folderFocus.dispose();
    _bodyFocus.dispose();
    _tagsFocus.dispose();
    super.dispose();
  }

  /// The folder's name follows the title while it may: «при вводе
  /// названия мы уже можем показывать имя папки без номера».
  void _titleChanged() {
    if (_follows) {
      final slug = _stem(_title.text);
      if (_folder.text != slug) _folder.text = slug;
    }
    _typed();
  }

  /// What the owner typed in the folder's name: their own, unless it is
  /// emptied or is the title's. The field tells it after its listeners,
  /// [_typed] among them: the draft is kept again.
  ///
  /// A routine's key emptied stays the owner's, empty: Create waits for one
  /// (the first review of task 426, finding 12).
  void _folderTyped(String text) {
    _follows =
        (text.isEmpty && _made.routine == null) || text == _stem(_title.text);
    _typed();
  }

  /// The folder's name let go stands as the slug the helper would make of
  /// it; with nothing left of it, the title's again. A routine's key stays
  /// as typed: one not of the grammar is said so, not made one ([_keyRefusal],
  /// task 426).
  void _settleFolder() {
    if (_follows || _made.routine != null) return;
    final slug = trackerSlug(_folder.text);
    _follows = slug.isEmpty || slug == _stem(_title.text);
    _folder.text = _follows ? _stem(_title.text) : slug;
  }

  /// The folder's name of [title]: a routine's key starts at the first
  /// letter (task 426, `routineKeyStem`).
  String _stem(String title) =>
      _made.routine != null ? routineKeyStem(title) : trackerSlug(title);

  /// The routine's key the field holds: the title's while it follows it,
  /// else as the owner typed it.
  String get _routineKey =>
      _follows ? routineKeyStem(_title.text) : _folder.text.trim();

  /// What is wrong with the routine's key, as the helper's refusal names
  /// it: not a key, a word saqlume keeps, or one a routine of the list has,
  /// open or closed (task 426, Т10). The helper asks again; null for none,
  /// and for an item that is no routine.
  String? get _keyRefusal {
    if (_routine == null) return null;
    final key = _routineKey;
    // None yet is not said: Create waits for one ([_canCreate]).
    if (key.isEmpty) return null;
    switch (routineKeyProblem(key)) {
      case RoutineKeyProblem.bad:
        return 'tracker_routine_bad_key';
      case RoutineKeyProblem.reserved:
        return 'tracker_routine_key_reserved';
      case null:
    }
    // A key the tasks of a routine forgotten still name is taken too: they
    // would read as the new one's (Т2): the open tasks and the closed ones
    // read so far; the helper asks of them all.
    final list = widget.book.list(_made.project);
    final taken =
        list != null &&
        (list.routine(key) != null ||
            list.closedRoutine(key) != null ||
            list.tasksOfRoutine(key).isNotEmpty ||
            (widget.book.archive(_made.project)?.rows ?? const []).any(
              (row) => row.routineOrigin == key,
            ));
    return taken ? 'tracker_routine_key_taken' : null;
  }

  void _folderFocusChanged() {
    if (!_folderFocus.hasFocus) _settleFolder();
  }

  /// The words into the book as they change; «Create» follows the title.
  void _typed() {
    widget.book.keepNewDraft(
      widget.path,
      title: _title.text,
      body: _body.text,
      folder: _follows ? null : _folder.text,
      // Typed in their open field, the tags are kept as they are: the tab
      // may be let go before the field is.
      tags: _tagging ? _tags.text : _tagsText,
      type: _type,
      deferred: _deferred,
      epic: _epic,
      release: _release,
      foundIn: _foundIn,
      routine: _routine?.text,
    );
    setState(() {});
  }

  void _openTags() {
    if (_sending) return;
    _tags.text = _tagsText;
    setState(() => _tagging = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tagging) _tagsFocus.requestFocus();
    });
  }

  /// The tags typed stand on the line, made a list as the helper makes
  /// one; the field closes.
  void _keepTags() {
    if (!_tagging) return;
    _tagsText = trackerTagsOf(_tags.text).join(', ');
    _tagging = false;
    _typed();
  }

  /// Leaving the field keeps what it holds: nothing is sent before
  /// «Create».
  void _tagsFocusChanged() {
    if (!_tagsFocus.hasFocus && mounted) _keepTags();
  }

  /// Esc lets the tags go, as they were.
  KeyEventResult _tagsKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _tags.text = _tagsText;
    node.unfocus();
    return KeyEventResult.handled;
  }

  /// Return in what needs doing presses «Create», Shift-Return breaks its
  /// line, as a comment's field in a task's tab sends and breaks.
  KeyEventResult _bodyKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !trackerIsEnter(event, _body)) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      if (!_sending) trackerInsert(_body, '\n', node);
    } else if (event is KeyDownEvent) {
      _submit();
    }
    return KeyEventResult.handled;
  }

  /// Return in a field: «Create», or the title while there is none.
  void _submit() {
    if (_sending) return;
    if (_title.text.trim().isEmpty) {
      _titleFocus.requestFocus();
      return;
    }
    unawaited(_create());
  }

  /// The item may be made by the view of another showing of the tab,
  /// whose answer the book tells.
  void _bookChanged() => setState(() {});

  /// Whether the item is being made, by this view or one before it.
  bool get _sending => widget.book.sendingDraftOf(widget.path);

  bool get _canCreate =>
      !_sending &&
      !_typeless &&
      _title.text.trim().isNotEmpty &&
      (_routine == null || _routineKey.isNotEmpty) &&
      _keyRefusal == null;

  /// A task of a project that offers no type of task (task 424): none is
  /// made, and the tab says which file to mend in place of «Create». An
  /// epic and a periodic task have no type.
  bool get _typeless => !_made.isEpic && _routine == null && _kind == null;

  Future<void> _create() async {
    if (!_canCreate) return;
    // What the view was given is kept before the first await: the view may
    // be let go while the helper makes the item, and the item made still
    // takes the draft's tab.
    final book = widget.book;
    final path = widget.path;
    final onMade = widget.onMade;
    final words = _words;
    final made = _made;
    final title = _title.text.trim();
    final typed = _body.text.trim();
    final body = typed.isEmpty ? null : typed;
    final own = _follows ? '' : trackerSlug(_folder.text);
    final slug = own.isEmpty ? null : own;
    final tags = trackerTagsOf(_tagging ? _tags.text : _tagsText);
    final routine = _routine;
    if (routine != null && words != null) {
      if (routine.problem(words) case final problem?) {
        setState(() => _refused = problem);
        return;
      }
    }
    if (routine != null) {
      final key = _routineKey;
      book.sendingDraft(path, sending: true);
      setState(() => _refused = null);
      final String routineKey;
      try {
        routineKey = await book.addRoutine(
          made.project,
          TrackerAddRoutine(
            key: key,
            title: title,
            body: body,
            settings: routine.draft(),
          ),
          words: words,
        );
      } on Object catch (error) {
        book.sendingDraft(path, sending: false);
        if (mounted) {
          setState(() => _refused = trackerRefusalSaid(words, error));
        } else {
          book.noteRefusal(made.project, error);
        }
        return;
      }
      book
        ..sendingDraft(path, sending: false)
        ..dropNewDraft(path);
      onMade(TrackerRoutineKey(routineKey));
      return;
    }
    final TrackerChange change = made.isEpic
        ? TrackerAddEpic(title: title, body: body, slug: slug)
        : TrackerAddTask(
            epic: _epic,
            title: title,
            body: body,
            slug: slug,
            tags: tags,
            type: _kind,
            deferred: _deferred,
          );
    final release = made.isEpic ? null : _openRelease(book.list(made.project));
    final foundIn = made.isEpic ? null : _foundIn;
    book.sendingDraft(path, sending: true);
    setState(() => _refused = null);
    final int number;
    try {
      number = await book.add(made.project, change, words: words);
    } on Object catch (error) {
      // Not sending before the refusal is told: a view shown again
      // meanwhile hears of both at once.
      book.sendingDraft(path, sending: false);
      if (mounted) {
        setState(() => _refused = trackerRefusalSaid(words, error));
      } else {
        book.noteRefusal(made.project, error);
      }
      return;
    }
    // The helper makes a task in no release: it goes into the one chosen,
    // and is told the one it was found in, once it has its number. Each is
    // its own: a release closed meanwhile refuses the move, not the release
    // it was found in. The task is made whatever they answer, and the tab
    // becomes its tab: a refusal is said in the tracker
    // ([TrackerBook.noteRefusal]), once both are answered, for a change
    // made clears the one said before it.
    final refusals = <Object>[];
    for (final then in [
      if (release != null)
        TrackerMoveToRelease(number: number, release: release),
      if (foundIn != null) TrackerSetFoundIn(number: number, release: foundIn),
    ]) {
      try {
        // A part of the press that made the task.
        await book.change(made.project, then, words: words, pressed: false);
      } on Object catch (error) {
        refusals.add(error);
      }
    }
    if (refusals.isNotEmpty) {
      book.noteRefusal(made.project, TrackerSeveralRefusals(refusals));
    }
    book
      ..sendingDraft(path, sending: false)
      ..dropNewDraft(path);
    onMade(TrackerNumber(number));
  }

  /// How many lines what needs doing stands in while it holds fewer: as
  /// high as its words, «растут от одной строки до восьми, как промпт»
  /// (the owner's task 209, 2026-12-10), in place of «три строки минимум»
  /// (2026-12-01).
  static const _bodyLines = 1;

  /// How many lines it grows to before it scrolls inside, as the prompt.
  static const _bodyMost = 8;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    // The line under the heading its tab's: «Нижняя разделительная полоса
    // небесная, как в Задаче, а не оранжевая» (task 160), the colour of the
    // block the item will stand in (task 238, [trackerItemPaint]).
    final rule = trackerItemPaint(
      context,
      widget.book,
      widget.path,
    ).colour(brightness);
    final foreground = consoleTheme(brightness).foreground;
    final ink = heldTaskWords(brightness);
    final title = grid.bold.copyWith(color: ink);
    final quiet = grid.text.copyWith(color: timeColour(brightness, ink));
    // The owner's words as a task's feed draws its request: in History's
    // line's colour (`conversationInks`) on the side panels' ground.
    final owner = drawerLineColours(brightness, historyPaint).line;
    final said = grid.text.copyWith(color: owner);
    final hint = grid.text.copyWith(color: timeColour(brightness, foreground));
    final ground = panelGround(brightness);
    final lead = grid.across(MdFrame.lead);
    final sending = _sending;
    final folder = trackerGridField(
      key: const ValueKey('tracker-new-folder'),
      controller: _folder,
      focusNode: _folderFocus,
      grid: grid,
      readOnly: sending,
      style: quiet,
      hint: _routine != null
          ? words.trackerRoutineKeyHint
          : words.trackerFolderHint,
      hintStyle: hint,
      ground: ground,
      textInputAction: TextInputAction.done,
      onChanged: _folderTyped,
      onSubmitted: (_) {
        _settleFolder();
        _submit();
      },
    );
    // As a task's heading stands over its feed: on the side panels'
    // ground, the tab's line under it, what needs doing on the feed's.
    final heading = ColoredBox(
      key: const ValueKey('tracker-new-heading'),
      color: ground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A task's mark is the sign of its kind, as its tab
              // has it, turning as «Type ▾» is chosen; an epic has
              // none, as an epic's tab: «Вместо ромбика — значок
              // типа задачи» (task 160).
              SizedBox(
                width: lead,
                child: _made.isEpic
                    ? null
                    : _routine != null
                    ? Align(
                        alignment: Alignment.topLeft,
                        child: SizedBox(
                          width: grid.cell.width,
                          height: grid.cell.height,
                          child: Center(
                            // A periodic task's sign in its colour, where a
                            // task's form has its kind (task 324): the
                            // rule's chosen kind's (task 393).
                            child: ListenableBuilder(
                              listenable: _routine!,
                              builder: (context, _) => AgentMark(
                                trackerRoutineSign(
                                  _routine?.kind ?? RoutineKind.periodic,
                                ),
                                key: const ValueKey(
                                  'tracker-new-periodic-sign',
                                ),
                                size: grid.headingSign,
                                color: trackerRoutineColour(
                                  Theme.of(context).brightness,
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : Align(
                        alignment: Alignment.topLeft,
                        child: TrackerTypeSign(
                          type: _kind,
                          workflow: widget.book.list(_made.project)?.workflow,
                          keyPrefix: 'tracker-new-sign',
                          size: grid.headingSign,
                          cell: Size(grid.cell.width, grid.cell.height),
                        ),
                      ),
              ),
              Expanded(
                child: trackerHeadingField(
                  key: const ValueKey('tracker-new-title'),
                  controller: _title,
                  focusNode: _titleFocus,
                  grid: grid,
                  readOnly: sending,
                  // A tab of a new item is opened to write in it.
                  autofocus: _title.text.isEmpty,
                  style: title,
                  hint: words.todoTrackerTitleHint,
                  hintStyle: hint,
                  ground: ground,
                  onSubmitted: (_) => _submit(),
                ),
              ),
              // «ОТКРЫТА» or «ОТЛОЖЕНА» where a task's page has its
              // pill; a press turns it (task 125). An epic is not
              // put off.
              if (!_made.isEpic && _routine == null) ...[
                SizedBox(width: grid.across(2)),
                SizedBox(
                  // On the title's line: the pill in the middle of
                  // its row.
                  height: grid.down(1),
                  child: Center(
                    child: Tooltip(
                      message: words.trackerNewStatusTip(
                        _deferred ? 'deferred' : 'open',
                      ),
                      child: MouseRegion(
                        cursor: sending
                            ? MouseCursor.defer
                            : SystemMouseCursors.click,
                        child: GestureDetector(
                          key: const ValueKey('tracker-new-status'),
                          onTap: sending
                              ? null
                              : () {
                                  _deferred = !_deferred;
                                  _typed();
                                },
                          child: TrackerPill.status(
                            theme,
                            words,
                            _deferred
                                ? TrackerStatus.deferred
                                : TrackerStatus.open,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          Padding(
            padding: EdgeInsets.only(left: lead),
            child: _made.isEpic
                ? folder
                : _routine != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      folder,
                      // An empty key is no key yet: «Create» waits, the
                      // field says nothing till it is typed.
                      if (_keyRefusal case final code?
                          when _routineKey.isNotEmpty)
                        Text(
                          words.trackerRoutineRefused(code),
                          key: const ValueKey('tracker-new-key-problem'),
                          style: grid.text.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                          strutStyle: grid.strut,
                        ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(child: IntrinsicWidth(child: folder)),
                      SizedBox(width: grid.across(2)),
                      Expanded(child: _tagLine(words, grid, quiet, hint)),
                    ],
                  ),
          ),
          if (_routine case final routine?)
            Padding(
              padding: EdgeInsets.fromLTRB(lead, 0, lead, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: RoutineSettingsFields(
                    form: routine,
                    choices: widget.book.routineChoices(_made.project),
                    enabled: !sending,
                  ),
                ),
              ),
            )
          else if (!_made.isEpic) ...[
            _typeLine(lead),
            ?_epicLine(grid, lead),
            ?_releaseLine(grid, lead),
          ],
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A periodic task's settings take a scroll of their own past half
        // the tab: what needs doing and «Create» stay in sight.
        if (_routine != null)
          Flexible(child: SingleChildScrollView(child: heading))
        else
          heading,
        SizedBox(
          key: const ValueKey('tracker-new-rule'),
          height: DrawerLine.thickness,
          child: ColoredBox(color: rule),
        ),
        // Under the line, the feed's ground, and on it what needs doing
        // as History's own prompt stands ([PromptFrame]): between rules in
        // the owner's colour, ❯ at the edge, the words in the owner's
        // colour. «Поле «Что надо сделать» стоит под разделительной полосой
        // и выглядит как промпт» (task 160); its upper rule stands where
        // the blank line over it stood (task 209).
        Expanded(
          child: ColoredBox(
            key: const ValueKey('tracker-new-under'),
            color: consoleTheme(brightness).background,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  // Whole lines, a line to eight as the tab has room for
                  // them between the rules, then it scrolls inside.
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final room = box.hasBoundedHeight
                          ? (box.maxHeight / grid.cell.height + 1e-6).floor() -
                                2
                          : _bodyMost;
                      final most = math.max(2, math.min(_bodyMost, room));
                      return PromptFrame(
                        key: const ValueKey('tracker-new-prompt'),
                        grid: grid,
                        rule: owner,
                        sign: '❯',
                        signColour: timeColour(brightness, owner),
                        signKey: const ValueKey('tracker-new-mark'),
                        yields: true,
                        keys: _bodyFocus,
                        field: trackerGridField(
                          key: const ValueKey('tracker-new-body'),
                          controller: _body,
                          focusNode: _bodyFocus,
                          grid: grid,
                          readOnly: sending,
                          minLines: _bodyLines,
                          maxLines: most,
                          keyboardType: TextInputType.multiline,
                          style: said,
                          hint: words.trackerNewBodyHint,
                          hintStyle: hint,
                          ground: consoleTheme(brightness).background,
                          maintainHintSize: false,
                        ),
                      );
                    },
                  ),
                ),
                // «кнопку "Завести" … с отступом … в 1 строку» (the
                // owner, 2026-12-01): the lower rule is that line now;
                // Return presses it.
                Padding(
                  padding: EdgeInsets.only(left: lead),
                  child: _typeless
                      ? Text(
                          words.trackerNewNoType,
                          key: const ValueKey('tracker-new-no-type'),
                          style: grid.text.copyWith(
                            color: theme.colorScheme.error,
                          ),
                          strutStyle: grid.strut,
                        )
                      : Row(
                          children: [
                            TrackerActionWord(
                              key: const ValueKey('tracker-new-create'),
                              word: words.trackerNewCreate,
                              onPressed: _canCreate
                                  ? () => unawaited(_create())
                                  : null,
                            ),
                            SizedBox(width: grid.across(2)),
                            Text('↩', style: hint, strutStyle: grid.strut),
                          ],
                        ),
                ),
                if (_refused case final refused?)
                  Padding(
                    padding: EdgeInsets.only(left: lead),
                    child: Text(
                      refused,
                      key: const ValueKey('tracker-new-problem'),
                      style: grid.text.copyWith(color: theme.colorScheme.error),
                      strutStyle: grid.strut,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// «Type: … ▾» of the task, on its own line over its epic's, as a task's
  /// tab has it: «тип отдельной строкой над эпиком» (task 160).
  Widget _typeLine(double lead) => Padding(
    key: const ValueKey('tracker-new-type-line'),
    padding: EdgeInsets.only(left: lead),
    child: Align(
      alignment: Alignment.centerLeft,
      child: TrackerTypeMenu(
        type: _kind,
        workflow: widget.book.list(_made.project)?.workflow,
        keyPrefix: 'tracker-new',
        onChoose: _sending
            ? null
            : (type) {
                _type = type;
                _typed();
              },
      ),
    ),
  );

  /// «Epic: … ▾» of the task, on its own line under its kind's, as a
  /// task's tab has it ([TrackerEpicChoice]): the epic it is made in.
  /// «Есть выбор эпика и выпуска, как в Задаче» (task 160). None till the
  /// list is read.
  Widget? _epicLine(TrackerGrid grid, double lead) {
    final list = widget.book.list(_made.project);
    if (list == null) return null;
    return Padding(
      padding: EdgeInsets.only(left: lead),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TrackerEpicChoice(
          epic: _epic,
          epics: trackerOpenEpics(list),
          keyPrefix: 'tracker-new',
          onGrid: true,
          onChoose: (epic) {
            if (_sending) return;
            _epic = epic;
            _typed();
          },
        ),
      ),
    );
  }

  /// «Release: … ▾» and «Found in release ▾» of the task, on their own
  /// line under its folder, as a task's tab has them
  /// ([TrackerTaskReleaseButtons]): what the task goes into once made. No
  /// «New release…»: it would make a release before the task. None with
  /// releases off, or till the list is read.
  Widget? _releaseLine(TrackerGrid grid, double lead) {
    final list = widget.book.list(_made.project);
    if (list == null) return null;
    final releases = TrackerTaskReleases.of(
      list,
      widget.book.archive(_made.project),
    );
    if (!releases.on) return null;
    return Padding(
      padding: EdgeInsets.only(left: lead),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TrackerTaskReleaseButtons(
          // The task as it will be made: in no epic's way, open or put off,
          // in the release chosen.
          task: TrackerItem(
            number: 0,
            folder: '',
            isEpic: false,
            epic: _epic,
            title: _title.text,
            status: _deferred ? TrackerStatus.deferred : TrackerStatus.open,
            order: 0,
            created: null,
            closed: null,
            entries: 0,
            images: 0,
            headerBroken: false,
            duplicate: false,
            release: _openRelease(list),
            foundIn: _foundIn,
          ),
          releases: releases,
          onChange: (change) {
            if (_sending) return;
            switch (change) {
              case TrackerMoveToRelease(:final release):
                _release = release is int ? release : null;
              case TrackerSetFoundIn(:final release):
                _foundIn = release;
              default:
                return;
            }
            _typed();
          },
          onNewRelease: null,
          keyPrefix: 'tracker-new',
          onGrid: true,
          // The draft keeps one release (task 420, Д44).
          adding: false,
        ),
      ),
    );
  }

  /// The tags after the folder's name, as a task's stand ([TrackerTags]),
  /// then «edit», or «add tags» alone while there are none; their field in
  /// their place while it is open. Tags come «сразу при создании» (the
  /// owner, 2026-12-01), on a press, as a task's: the owner's choice of
  /// 2026-12-02.
  Widget _tagLine(
    AppLocalizations words,
    TrackerGrid grid,
    TextStyle quiet,
    TextStyle hint,
  ) {
    if (_tagging) {
      return trackerGridField(
        key: const ValueKey('tracker-new-tags'),
        controller: _tags,
        focusNode: _tagsFocus,
        grid: grid,
        readOnly: _sending,
        style: quiet,
        hint: words.trackerTagsHint,
        hintStyle: hint,
        ground: panelGround(Theme.of(context).brightness),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) {
          _keepTags();
          _submit();
        },
      );
    }
    final tags = trackerTagsOf(_tagsText);
    return KeyedSubtree(
      key: const ValueKey('tracker-new-tag-line'),
      child: Row(
        // As wide as its words: the kind follows them (task 76).
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tags.isNotEmpty) ...[
            Flexible(
              child: TrackerTags(
                tags: tags,
                style: quiet,
                strutStyle: grid.strut,
                spacing: grid.cell.width,
                colour: quiet.color ?? hint.color!,
                shownColour: Theme.of(context).colorScheme.primary,
                keyOf: (tag) => ValueKey('tracker-new-tag-$tag'),
              ),
            ),
            SizedBox(width: grid.across(2)),
          ],
          TrackerActionWord(
            key: const ValueKey('tracker-new-tags-edit'),
            word: tags.isEmpty ? words.trackerTagsAdd : words.trackerActionEdit,
            onPressed: _sending ? null : _openTags,
          ),
        ],
      ),
    );
  }
}
