import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart';

import '../app/action_log.dart';
import '../core/model/agent_session.dart';
import '../core/model/shortcut.dart';
import '../core/model/window_values.dart';
import '../core/native/native_control.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../launch/new_session_rules.dart' show absoluteFolder;
import '../markdown/md_grid_view.dart' show MdGridChosen;
import '../shared/picture_intake.dart';
import '../window/edit_menu.dart';
import '../window/shown_project.dart';
import 'agent_frame.dart';
import 'bottom_memory.dart';
import 'chosen_ways.dart';
import 'console_conductor.dart';
import 'console_file_drop.dart';
import 'console_file_menu.dart';
import 'console_font.dart';
import 'console_keys.dart';
import 'console_link.dart';
import 'console_metrics.dart';
import 'console_over.dart';
import 'console_palette.dart';
import 'console_session.dart';
import 'console_table_cells.dart';
import 'conversation_prompt.dart'
    show conversationPromptDrafts, wayBackToPrompt;
import 'field_choice.dart';
import 'held_sends.dart';
import 'history_slot.dart';
import 'pasted_paths.dart';
import 'picker_card.dart' show PickerCard;
import 'project_history.dart';
import 'prompt_pictures.dart';
import 'task_files.dart';
import 'words_selection.dart';

/// One console in the centre: xterm2's view of its terminal, or the line in
/// its place when its viewer left by itself or never started. A launch that
/// failed keeps its terminal, with a line under it.
///
/// The theme is the app's, one constant per brightness: TerminalView tells
/// a program that asked (`?2031h`) of a change of theme by itself, and only
/// when the theme is another object. A console hidden while the brightness
/// changed hears of it when Claude Code asks again, which it does with every
/// focus it is given.
///
/// Round a console with a job stands its [AgentFrame]: the project's
/// terminal under it.
final class ConsoleView extends StatefulWidget {
  const ConsoleView({
    super.key,
    required this.console,
    required this.conductor,
    required this.links,
    required this.bottoms,
    this.beside = const [],
    required this.shownProject,
    this.onCloseLaunch,
    this.session,
    this.takesKeys = false,
    this.onPut,
  });

  final ConsoleSession console;

  /// The agent's row, whose words about its work stand under it
  /// ([AgentFrame.session]).
  final AgentSession? session;
  final ConsoleConductor conductor;
  final ConsoleLinks links;
  final BottomMemory bottoms;

  /// The bottoms of the window's other sessions, by the ids [BottomMemory]
  /// keeps them by: where a drag of this one's strip shows their lines.
  /// Only those the owner watches and that are not unloaded: «выгруженные
  /// и неотслеживаемые не учитывай» (the owner, 2026-12-02).
  final Iterable<String> beside;

  /// The window's task files, one document each: told the console's project,
  /// and how a task is sent to it.
  final ShownProject shownProject;

  /// «Закрыть» under a failed launch: the centre's to say where it goes.
  final VoidCallback? onCloseLaunch;

  /// Whether the console takes the keys once it is up, whatever had them
  /// in the window before: the centre's console in place of one that had
  /// them. Its autofocus alone takes them only where nothing else in the
  /// window ever had them.
  final bool takesKeys;

  /// Called once words were put into the session's prompt for the owner to
  /// finish: whatever is open over the session gives way to it (task 610).
  final VoidCallback? onPut;

  @override
  State<ConsoleView> createState() => _ConsoleViewState();
}

final class _ConsoleViewState extends State<ConsoleView> {
  late var _keys = _keysOf(widget.console);
  late var _cells = _cellsOf(widget.console);

  /// The words chosen over History's page, in the plates
  /// ([SessionWordsField]) or in its header (`ConversationPins`):
  /// Command-C copies them, and a selection here lets them go, as one there
  /// lets this one go.
  late final _words = WordsSelection(onChosen: _wordsChosen);

  /// What History's page over the console has chosen ([HistorySlot.chosen]):
  /// it takes no keys, so Command-C here copies it, and else goes its own
  /// way. «сейчас беседа забирает на себя фокус. но в реальности он нужен
  /// только для того, чтобы скопировать текст. можем мы убрать фокус
  /// с беседы, но при этом оставить возможность выделять и копировать
  /// текст в беседе и сводке через Cmd+C? если нет выделения в беседе, то
  /// передавать Cmd+C в консоль?» (the owner, 2026-11-27). Chosen there, the
  /// console's and the field's let go, as either chosen lets it go.
  MdGridChosen? _page;

  /// Takes [page] as the page over the console, from the drawer's slot.
  void _pageIs(MdGridChosen? page) {
    if (identical(page, _page)) return;
    _page?.removeListener(_pageChosen);
    _page = page?..addListener(_pageChosen);
  }

  /// The fields of History's with a choice, if nothing was chosen since.
  final _field = FieldChosen();

  void _pageChosen() {
    _letOwnGo();
    _words.letGo();
    _field.letGo();
  }

  void _wordsChosen() {
    _letOwnGo();
    _page?.letGo();
    _field.letGo();
  }

  final _consoleFocus = FocusNode(debugLabel: 'console');

  /// The selection's colour of the theme last drawn, which chosen cells are
  /// painted in.
  Color? _selection;

  /// The menu of the right button on a link to a file.
  final _fileMenu = ConsoleFileMenuController();

  /// The console's folder and its project, read off the disk once per
  /// folder.
  (String, String)? _projectOf;

  /// The terminal's own way out to the pty, the one xterm2's keys take.
  /// Option-Command-R opens the conversation's folder, as in a terminal: the
  /// owner's word of 2026-10-22, «надо добавить ⌥⌘R и консоли сессии, раз
  /// кнопка всё равно есть в карточке».
  ConsoleKeyRouter _keysOf(ConsoleSession console) => ConsoleKeyRouter(
    kitty: () => console.terminal.kittyKeyboardMode != 0,
    send: (bytes) => console.terminal.onOutput?.call(bytes),
    paste: () => unawaited(_paste(console)),
    reveal: () => unawaited(
      widget.links.reveal(console.folder ?? console.launch?.folder),
    ),
    revealKeys: () => WindowValues.now(context).keys(WindowAction.revealFolder),
    finds: true,
    chosen: () => console.controller.selection != null,
    commandC: (event) => tellCommandC(console.terminal, event),
    readsCsiU: true,
  );

  /// Cells of the tables the agent drew, chosen as in the Markdown view
  /// ([ConsoleTableCells]); a Command-press on a link is the link's, and so
  /// is one on a run of the terminal's colour while the tasks' snapshots
  /// are coming: it may name a task's file with no extension, and the
  /// press waits for them ([TaskFiles.followComing]; the review of task
  /// 226, round 2, finding 2).
  ConsoleTableCells _cellsOf(ConsoleSession console) => ConsoleTableCells(
    terminal: console.terminal,
    controller: console.controller,
    color: () => _selection ?? const Color(0x00000000),
    isLink: (cell) {
      final terminal = console.terminal;
      if (terminal.hyperlinkAt(cell) != null) return true;
      final files = consoleTaskFiles(context, widget.links, console.folder);
      return plainLinkText(
                widget.links,
                terminal,
                cell,
                folder: console.folder,
                files: files,
              ) !=
              null ||
          (files.pending?.call() != null &&
              _styledRunsUnder(terminal, cell).isNotEmpty);
    },
    onChoose: () {
      _words.letGo();
      _page?.letGo();
    },
  );

  /// The field's words chosen: the console's cells and words let go.
  void _letOwnGo() {
    widget.console.controller.clearSelection();
    _cells.letGo();
  }

  /// The console's words chosen: the field's let go.
  void _ownChosen() {
    if (widget.console.controller.selection == null) return;
    _words.letGo();
    _page?.letGo();
  }

  /// Cmd-C, Cmd-Shift-C and Cmd-Option-C on chosen cells copy them, as in
  /// the Markdown view; with none chosen the keys go their way.
  KeyEventResult _keyed(FocusNode node, KeyEvent event) {
    if (_words.copyOn(event) case final copied?) return copied;
    if (_page?.copyOn(event) case final copied?) return copied;
    if (_page?.quoteOn(event) case final quoted?) return quoted;
    final down = HardwareKeyboard.instance;
    final ConsoleCopy? how = switch (event.logicalKey) {
      LogicalKeyboardKey.keyC
          when event is! KeyUpEvent && consoleCommandHeld(down) =>
        down.isAltPressed
            ? ConsoleCopy.markdown
            // Linux: Shift is part of Control-Shift, and the words have
            // no key of their own there.
            : down.isShiftPressed && !consolePastesWithControlShift
            ? ConsoleCopy.words
            : ConsoleCopy.table,
      _ => null,
    };
    final text = how == null ? null : _cells.copy(how);
    if (text == null) return _keys.onKeyEvent(node, event);
    if (event is KeyDownEvent) {
      unawaited(Clipboard.setData(ClipboardData(text: text)));
    }
    return KeyEventResult.handled;
  }

  /// «Edit → Copy»: what Command-C copies here ([_keyed]), but for the
  /// console's own words, which are xterm2's to copy; false for them.
  bool _copyChosen() {
    if (_words.copy() || (_page?.copy() ?? false)) return true;
    final cells = _cells.copy(ConsoleCopy.table);
    if (cells == null) return _keys.copyFromMenu();
    unawaited(Clipboard.setData(ClipboardData(text: cells)));
    return true;
  }

  /// Command-V: the clipboard's files as Terminal pastes them, their paths
  /// ([pastedPaths]); else its text as xterm2 pastes it; else its picture,
  /// as the path of the window's own copy ([_pictureCopy]); and Control-V
  /// where there is no copy: the agent reads the clipboard itself on that
  /// key.
  Future<void> _paste(ConsoleSession console) async {
    // The keys pressed meanwhile go after it ([ConsoleSession.holdForPaste]).
    final release = console.holdForPaste();
    void Function()? paste;
    try {
      paste = await _pasteOf(console);
    } finally {
      release(paste);
    }
  }

  /// What Command-V puts into [console], once the clipboard is read: null
  /// for nothing.
  Future<void Function()?> _pasteOf(ConsoleSession console) async {
    final files = await const NativeControl().clipboardFiles();
    String? text;
    if (files != null && files.isNotEmpty) {
      text = pastedPaths(files);
    } else {
      try {
        text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      } on PlatformException {
        return null;
      }
    }
    if (!mounted || !identical(console, widget.console)) return null;
    if (text == null || text.isEmpty) {
      final copy = await _pictureCopy(console);
      if (!mounted || !identical(console, widget.console)) {
        if (copy != null) deletePicture(copy);
        return null;
      }
      // A question came in the prompt's place meanwhile: a path would be
      // typed into it.
      if (copy != null && !console.promptStands) {
        deletePicture(copy);
      } else if (copy != null) {
        text = pastedPaths([copy]);
      }
    }
    if (text == null || text.isEmpty) {
      // As the key itself would go: under kitty's protocol too.
      return () => console.terminal
        ..keyInput(TerminalKey.keyV, ctrl: true)
        ..keyInput(
          TerminalKey.keyV,
          ctrl: true,
          type: TerminalKeyEventType.release,
        );
    }
    final pasted = text;
    return () {
      console.terminal.paste(pasted);
      console.controller.clearSelection();
    };
  }

  /// The clipboard's picture written to a file of the window's own, as
  /// History's prompt keeps its ([promptPasteFolder]): the file as it was
  /// copied, with the density of the screen it was taken on, which Claude
  /// Code drops from a picture it reads from the clipboard itself, and a
  /// feed then draws a Retina snapshot twice its size (task 401). Null
  /// where Claude Code's prompt does not stand, with no picture, one too
  /// large or not written, or of a kind Claude Code takes no path of.
  Future<String?> _pictureCopy(ConsoleSession console) async {
    if (!console.promptStands) return null;
    final drafts = widget.conductor.promptDrafts;
    final folder = promptPasteFolder(drafts);
    promptPicturesIn(folder).sweepOnce(conversationPromptDrafts, drafts);
    final picture = await const NativeControl().clipboardImageToFile(folder);
    if (picture is! ClipboardImageFile) return null;
    if (pictureKinds.contains(pictureKindOf(picture.path))) return picture.path;
    deletePicture(picture.path);
    return null;
  }

  @override
  void initState() {
    super.initState();
    widget.console.addListener(_showProject);
    widget.console.controller.addListener(_ownChosen);
    // The book's listeners are told after the frame, not while it is built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showProject());
    if (widget.takesKeys) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _consoleFocus.hasFocus) return;
        if (PickerCard.holdsKeys()) return;
        _consoleFocus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(ConsoleView old) {
    super.didUpdateWidget(old);
    if (!identical(old.console, widget.console)) {
      _keys = _keysOf(widget.console);
      _cells.dispose();
      _cells = _cellsOf(widget.console);
      old.console.removeListener(_showProject);
      widget.console.addListener(_showProject);
      old.console.controller.removeListener(_ownChosen);
      widget.console.controller.addListener(_ownChosen);
      _projectOf = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showProject());
    } else if (old.session?.cwd != widget.session?.cwd) {
      // The row came, or moved: its folder stands in for one not heard yet.
      WidgetsBinding.instance.addPostFrameCallback((_) => _showProject());
    }
  }

  @override
  void dispose() {
    if (_offeredFor case final was?) {
      chosenWays.withdrawPrompt(was, _bind);
    }
    widget.console.removeListener(_showProject);
    widget.console.controller.removeListener(_ownChosen);
    _pageIs(null);
    _cells.dispose();
    _consoleFocus.dispose();
    super.dispose();
  }

  /// The project of the console's folder; null while the folder is not
  /// known yet. Until the console hears its folder, its session's row's:
  /// a console opened the first time has none for seconds, and the tracker's
  /// blocks stood empty meanwhile. «при первом нажатии на задачу в блоке "В
  /// работе" блок пустеет… через несколько секунд появляются другие задачи»
  /// (the owner, task 125).
  String? _project() {
    final folder =
        widget.console.folder ??
        widget.console.launch?.folder ??
        absoluteFolder(widget.session?.cwd, home: widget.links.home);
    if (folder == null) return null;
    if (_projectOf case (final known, final project) when known == folder) {
      return project;
    }
    final project = projectOf(folder);
    _projectOf = (folder, project);
    return project;
  }

  /// Tells the panel which project's console is shown, and where its tasks
  /// go: none until the console has a job and its project is known, as for
  /// a launch.
  void _showProject() {
    if (!mounted) return;
    final console = widget.console;
    final project = console.job == null ? null : _project();
    widget.shownProject.show(
      project,
      folder: console.folder ?? console.launch?.folder,
      job: console.job,
      send: _sendTask,
    );
  }

  /// A task from the Tracker tab, pasted into the console and
  /// sent ([TrackerRows.onSend]), or with [send] false only put into its prompt
  /// after the ones put there before, as the session's suggestions gather:
  /// into the Conversation's, when it is open over the console
  /// ([ChosenWays.putWords]).
  ///
  /// Sent, it is always taken: the console types it once its agent is quiet,
  /// or says it never did ([onDropped]). Only put in, it is not taken while
  /// something sent before it has not gone, which it would replace, or go
  /// with unfinished (the review of task 610's design); a session coming up
  /// keeps them all in turn ([ConsoleSession.queues]).
  bool _sendTask(
    String text, {
    required bool send,
    void Function()? onDropped,
  }) {
    final console = widget.console;
    final turn = pressTurn();
    final holds = _holdsAt(turn, send: send);
    if (!send) {
      if (widget.session case final session?) {
        switch (chosenWays.putWords(session.id, text)) {
          case WordsPut.taken:
            widget.onPut?.call();
            return true;
          case WordsPut.refused:
            return false;
          case WordsPut.noPrompt:
        }
      }
      // Kept for a question, what was sent goes back once a draft stands in
      // the line ([ConsoleSession.holdsUnsent]).
      if (!console.queues &&
          (console.sendWaits ||
              console.holdsUnsent ||
              (holds?.call() ?? false))) {
        return false;
      }
    }
    console.type(
      text,
      send: send,
      after: !send,
      onDropped: onDropped,
      turn: turn,
      holds: holds,
    );
    if (!send) {
      console.ownerPut();
      _consoleFocus.requestFocus();
      widget.onPut?.call();
    }
    return true;
  }

  /// Whether the session shown now is in the owner's compaction, asked
  /// later: Claude Code drops what is typed meanwhile.
  bool Function()? _compacts() => switch (widget.session?.id) {
    final session? => () => heldSends.compactingNow(session),
    null => null,
  };

  /// [_compacts], or whether a prompt of its Conversation pressed before
  /// [turn] is held yet: what waits for the session to come up goes after
  /// it (the review of task 572, round 1, finding 3). What is only put in,
  /// with no [send], after every one held: standing in the line, it would
  /// have the prompt given next refused (round 2, finding 4).
  bool Function()? _holdsAt(int turn, {bool send = true}) =>
      switch (widget.session?.id) {
        final session? =>
          () =>
              heldSends.compactingNow(session) ||
              heldSends.heldBefore(session, send ? turn : null),
        null => null,
      };

  /// The session whose prompts History's own field hands this console
  /// ([chosenWays]).
  String? _offeredFor;

  void _offer() {
    final id = widget.session?.id;
    if (id == _offeredFor) return;
    if (_offeredFor case final was?) {
      chosenWays.withdrawPrompt(was, _bind);
    }
    _offeredFor = id;
    if (id != null) {
      chosenWays.offerPrompt(
        id,
        _bind,
        busy: _bindBusy,
        asks: _bindAsks,
        untyped: _bindUntyped,
        takeBack: ({after}) => widget.console.takeBack(after: after),
      );
    }
  }

  /// A prompt written in History's own field over the whole console, sent
  /// as the owner's: typed once the agent is quiet, as a task from the
  /// tracker is ([ConsoleSession.type]), [onDropped] told if it never is. Not while
  /// another text waits, whose place it would take. The keys stay in the
  /// field.
  ///
  /// Bound to the console shown as it is asked ([BindPrompt]): a prompt
  /// held a few seconds goes to it after this view went (task 258).
  /// Whether the console shown as it is asked still types a prompt
  /// ([BindBusy]).
  bool Function() _bindBusy() {
    final console = widget.console;
    return () => console.typingWaits;
  }

  /// Whether the console shown as it is asked has not typed a prompt given
  /// it yet, one it keeps for a question too ([ChosenWays.bindUntyped]).
  bool Function() _bindUntyped() {
    final console = widget.console;
    return () => console.typingWaits || console.holdsWords;
  }

  /// Whether the console shown as it is asked has a question where its
  /// input line was ([BindAsks]).
  bool Function() _bindAsks() {
    final console = widget.console;
    return () => console.asksInstead;
  }

  TakePrompt _bind() {
    final console = widget.console;
    final holds = _compacts();
    // One pressed while the session comes up waits its turn, though it is
    // up by the time the prompt is given (task 572).
    final queued = console.queues;
    return (text, {required images, required onDropped, onTakenBack, turn}) {
      if (console.typingWaits && !queued && !console.queues) return false;
      // Kept while Claude Code asks a question in its input line's place,
      // and typed once it goes, and the compaction the owner chose in it
      // ended (task 411).
      console.typeOnceAnswered(
        text,
        images: images,
        onDropped: onDropped,
        onTakenBack: onTakenBack,
        holds: holds,
        queued: queued,
        turn: turn,
      );
      return true;
    };
  }

  /// One of the session's suggestions on the strip, sent as a task from To
  /// Do is, or with [send] false put into its prompt for the owner to
  /// finish, «чтобы дописал» (2026-11-12). Chosen of the list [list] says,
  /// the window's own under an error ([AgentFrame.onSuggestion]), of the
  /// session's latest with none. The keys go to the console
  /// either way. Ways pressed before the console took the one before join
  /// it ([ConsoleSession.type]'s `after`): the owner gathers a few into one
  /// message.
  void _suggest(String text, {required bool send, Object? list}) {
    final session = widget.session;
    if (session != null) {
      if (chosenWays.stripSending(session.id)) return;
      wayPressed(session, text, send: send, place: WayPlace.strip, list: list);
    }
    final console = widget.console;
    // While the session comes up it waits its turn, the strip taking the
    // next, and comes back into the Conversation's prompt if it never goes
    // (task 572). Of a session up it goes or not as ever.
    final waits = console.queues;
    final turn = pressTurn();
    void back({required bool refused}) {
      if (session == null) return;
      chosenWays.put(session.id, [
        (list: list ?? session.summary?.suggestionsAt, way: text.trim()),
      ]);
      wayBackToPrompt(
        session,
        text,
        refused: refused,
        asks: refused && console.asksInstead,
      );
    }

    console.type(
      text,
      send: send,
      after: true,
      onDropped: waits ? () => back(refused: true) : null,
      onTakenBack: waits ? () => back(refused: false) : null,
      turn: turn,
      holds: _holdsAt(turn, send: send),
    );
    if (session != null && send && !waits) {
      chosenWays.stripSent(session.id, () => console.typingWaits);
    }
    _consoleFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    _offer();
    // Read, not depended on: the drawer's slot is built anew with each of
    // its frames, and its page's choice is the drawer's for good.
    _pageIs(context.getInheritedWidgetOfExactType<HistorySlot>()?.chosen);
    final theme = consoleTheme(Theme.of(context).brightness);
    final words = AppLocalizations.of(context)!;
    final console = widget.console;
    return ListenableBuilder(
      listenable: console,
      builder: (context, _) => _copies(
        AgentFrame(
          owner: console,
          job: console.job,
          folder: console.folder ?? console.launch?.folder,
          bottomOf: () => widget.conductor.bottomOf(console),
          existingBottom: () => widget.conductor.existingBottomOf(console),
          mainFocus: _consoleFocus,
          conductor: widget.conductor,
          links: widget.links,
          bottoms: widget.bottoms,
          beside: widget.beside,
          session: widget.session,
          words: _words,
          onSuggestion: _suggest,
          child: _console(context, theme, words),
        ),
      ),
    );
  }

  /// Round [frame]: keys out of the console in it — History's own prompt
  /// over the whole agent — copy with Command-C what the plates, the
  /// header or the page has chosen, as the console's do ([_keyed]); a choice in a field
  /// of History's lets theirs go ([FieldChose]).
  Widget _copies(Widget frame) => NotificationListener<FieldChose>(
    onNotification: (told) {
      if (told.cameWith) {
        final page = _page?.isChosen ?? false;
        _field.come(told, elsewhere: page || _words.text.isNotEmpty);
        return true;
      }
      _letOwnGo();
      _words.letGo();
      _page?.letGo();
      _field.take(told);
      return true;
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) =>
          _words.copyOn(event) ??
          _page?.copyOn(event) ??
          _page?.quoteOn(event) ??
          KeyEventResult.ignored,
      child: Actions(
        actions: {
          MenuCopyIntent: CallbackAction<MenuCopyIntent>(
            onInvoke: (_) => _words.copy() || (_page?.copy() ?? false),
          ),
        },
        child: frame,
      ),
    ),
  );

  Widget _console(
    BuildContext context,
    TerminalTheme theme,
    AppLocalizations words,
  ) => switch (widget.console.state) {
    final ConsoleState state && (ConsoleClosed() || ConsoleFailed()) =>
      _Placeholder(
        theme: theme,
        says: consoleOverLine(words, state)!.says,
        action: consoleOverLine(words, state)!.again,
        onPressed: _reconnect,
      ),
    // The reason is `claude`'s own words, and they stay where it wrote
    // them: the line under them says only how it ended.
    final ConsoleLaunchFailed failed => Column(
      children: [
        Expanded(child: _terminal(context, theme)),
        _LaunchBar(
          theme: theme,
          says: launchFailureLine(words, failed),
          again: words.consoleTryAgain,
          close: words.launchClose,
          onAgain: _reconnect,
          onClose: widget.onCloseLaunch,
        ),
      ],
    ),
    // As a failed launch: why it failed is `claude attach`'s own words,
    // over the line. «Ещё раз» attaches again, «Закрыть» goes to «Overview»
    // as an ended viewer does.
    final ConsoleAttachFailed failed => Column(
      children: [
        Expanded(child: _terminal(context, theme)),
        _LaunchBar(
          theme: theme,
          says: consoleOverLine(words, failed)!.says,
          again: consoleOverLine(words, failed)!.again,
          close: words.launchClose,
          onAgain: _reconnect,
          onClose: () => widget.conductor.dismiss(widget.console),
        ),
      ],
    ),
    // A launch that goes on may wait on claude's own question, or on
    // nothing at all: «Закрыть» ends it, and a job it started all the same
    // stays Saqlume's (task 289).
    ConsoleStarting() || ConsoleLive()
        when widget.console.isLaunching && !widget.console.isCancelled =>
      Column(
        children: [
          Expanded(child: _terminal(context, theme)),
          _LaunchBar(
            key: const Key('console-launching'),
            theme: theme,
            says: words.launchGoing,
            close: words.launchClose,
            closeKey: const Key('console-launching-close'),
            onClose: () {
              widget.conductor.closeLaunch(widget.console);
              widget.onCloseLaunch?.call();
            },
          ),
        ],
      ),
    ConsoleStarting() || ConsoleLive() => _terminal(context, theme),
  };

  Widget _terminal(BuildContext context, TerminalTheme theme) {
    final console = widget.console;
    _selection = theme.selection;
    // Claude Code draws on the alternate screen, which keeps no scrollback:
    // a scroller would only take room from the columns. Material puts one on
    // every desktop Scrollable, TerminalView's among them.
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      // «Edit → Paste» pastes as Command-V does: see [MenuPasteIntent].
      child: Actions(
        actions: {
          MenuPasteIntent: CallbackAction<MenuPasteIntent>(
            onInvoke: (_) => unawaited(_paste(console)),
          ),
          MenuCopyIntent: CallbackAction<MenuCopyIntent>(
            onInvoke: (_) => _copyChosen(),
          ),
        },
        child: _WholeRows(
          background: theme.background,
          child: ConsoleFileDrop(
            folder: () => console.folder,
            onPaste: (text) {
              console.terminal.paste(text);
              _consoleFocus.requestFocus();
            },
            child: ConsoleFileMenu(
              links: widget.links,
              controller: _fileMenu,
              child: WordsLetGoOnDrag(
                selection: _words,
                alsoLetGo: () => _page?.letGo(),
                child: TerminalView(
                  console.terminal,
                  controller: console.controller,
                  theme: theme,
                  textStyle: ConsoleFont.of(context),
                  focusNode: _consoleFocus,
                  autofocus: true,
                  // The text field of the system, as in the probe the owner typed
                  // Russian into: keys the field does not take go to onKeyEvent.
                  hardwareKeyboardOnly: false,
                  onKeyEvent: _keyed,
                  press: _cells,
                  onHyperlinkTap: (uri) => openConsoleHyperlink(
                    widget.links,
                    uri,
                    folder: console.folder,
                    files: consoleTaskFiles(
                      context,
                      widget.links,
                      console.folder,
                    ),
                  ),
                  onTapUp: (details, cell) => _tapped(
                    console.terminal,
                    cell,
                    folder: console.folder,
                    position: details.globalPosition,
                  ),
                  onContextPress: (cell, position) => offerConsoleLink(
                    widget.links,
                    console.terminal,
                    cell,
                    folder: console.folder,
                    menu: _fileMenu,
                    position: position,
                    files: consoleTaskFiles(
                      context,
                      widget.links,
                      console.folder,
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

  void _tapped(
    Terminal terminal,
    CellOffset cell, {
    required String? folder,
    required Offset position,
  }) => openPlainLink(
    widget.links,
    terminal,
    cell,
    folder: folder,
    menu: _fileMenu,
    position: position,
    files: consoleTaskFiles(context, widget.links, folder),
  );

  void _reconnect() => widget.conductor.reconnect(widget.console);
}

/// The console as high as its whole rows, at the bottom of its room: the
/// part of a row left over goes over the first line, not between the last
/// one and the field under the console. «мы можем вычислить высоту консоли
/// с полным кол-вом строк, чтобы избежать лишнего пробела между последней
/// строкой и сводкой?» (the owner, 2026-11-09).
final class _WholeRows extends StatelessWidget {
  const _WholeRows({required this.background, required this.child});

  final Color background;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: background,
    child: LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) return child;
        final room = constraints.maxHeight;
        final row = consoleCell(style: ConsoleFont.of(context)).height;
        final rows = math.max(1, room ~/ row);
        // A hair over the rows, so that the view's own division does not
        // come out a row short by rounding.
        final height = math.min(room, rows * row + 0.01);
        return Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(height: height, child: child),
        );
      },
    ),
  );
}

/// The rule a path the words of the session in [context]'s console name is
/// read by ([TaskFiles]): from the folders of the tasks it holds, as
/// History hands them down ([HistorySlot.held]), and from [folder], the
/// session's. Read at a press, not depended on. A session names a file
/// `put_file` laid in its task by its name alone, and in the console's
/// terminal it was read from the session's folder alone (task 226).
TaskFiles consoleTaskFiles(
  BuildContext context,
  ConsoleLinks links,
  String? folder,
) {
  final held = context.getInheritedWidgetOfExactType<HistorySlot>()?.held;
  return TaskFiles(
    links,
    session: folder,
    tasks: held == null ? null : () => held.folders,
    pending: held == null ? null : () => held.foldersPending,
  );
}

/// A Command-click on a path in plain text, which xterm2 does not take for
/// a link: the terminal finds it in the line under the pointer. An OSC 8
/// link under it went to onHyperlinkTap already. With [menu], a file's
/// name without its folders is looked for in its project, and several
/// found are offered at the global [position], those in a folder the lines
/// above name first ([consoleTextAbove]). A press that opens nothing says
/// so in the journal.
///
/// [files], the folders of the tasks the session holds, which a name is
/// read from as History's page reads it ([TaskFiles.follow]); [folder]
/// alone without them. Its session is [folder].
void openPlainLink(
  ConsoleLinks links,
  Terminal terminal,
  CellOffset cell, {
  required String? folder,
  ConsoleFileMenuController? menu,
  Offset position = Offset.zero,
  TaskFiles? files,
}) {
  if (!primaryHeld()) return;
  final read = files ?? TaskFiles(links, session: folder);
  final address = terminal.hyperlinkAt(cell);
  // An OSC 8 link went to onHyperlinkTap, unless the tasks' folders read
  // its address ([openConsoleHyperlink]).
  if (address != null && !read.readsAddress(address)) return;
  final text =
      address ??
      plainLinkText(links, terminal, cell, folder: folder, files: files);
  if (text == null) {
    if (menu == null ||
        !read.followComing(
          menu,
          _styledRunsUnder(terminal, cell),
          position,
          above: consoleTextAbove(terminal, cell),
        )) {
      links.journal('cmd-click: no link');
    }
    return;
  }
  if (menu == null) {
    unawaited(links.open(text, folder: read.folderOf(text)));
  } else {
    read.follow(menu, text, position, above: consoleTextAbove(terminal, cell));
  }
}

/// A Command-click on an OSC 8 link whose address is [uri]: opened from
/// [folder], unless the folders of the tasks of [files] read it
/// ([TaskFiles.readsAddress]): then [openPlainLink] opens it, as a path a
/// line names, with a menu where it is the press's. Claude Code writes
/// `[plan](requirements.md)` as an OSC 8 link, and the terminal opened
/// `requirements.md` from the session's folder (the review of task 226,
/// round 1, finding 1).
void openConsoleHyperlink(
  ConsoleLinks links,
  String uri, {
  required String? folder,
  TaskFiles? files,
}) {
  if (files?.readsAddress(uri) ?? false) return;
  unawaited(links.open(uri, folder: folder));
}

/// The right button on [cell], at the global [position]: [menu] offers
/// what a Command-click there opens ([openPlainLink]), read as History's
/// page offers it ([TaskFiles.offer]): a name alone from the folders of
/// the tasks of [files] before [folder], the session's, a task each when
/// two or more of them have it. The menu offered the session's file of
/// the name or the project's, never the task's (task 310). An OSC 8
/// link's address the tasks do not read ([TaskFiles.readsAddress]) is
/// read from [folder], as before. True when the press is the menu's, and
/// the program hears nothing of it.
bool offerConsoleLink(
  ConsoleLinks links,
  Terminal terminal,
  CellOffset cell, {
  required String? folder,
  required ConsoleFileMenuController menu,
  required Offset position,
  TaskFiles? files,
}) {
  final read = files ?? TaskFiles(links, session: folder);
  final above = consoleTextAbove(terminal, cell);
  final address = terminal.hyperlinkAt(cell);
  if (address != null && !read.readsAddress(address)) {
    return menu.offer(address, position, folder: folder, above: above);
  }
  final text =
      address ??
      plainLinkText(links, terminal, cell, folder: folder, files: read);
  return read.offer(
    menu,
    text,
    position,
    above: above,
    codes: text == null ? _styledRunsUnder(terminal, cell) : const [],
  );
}

/// The runs in a look of their own around [cell] ([_styledRunsAt]), a
/// path in backticks as Claude Code colours it.
List<String> _styledRunsUnder(Terminal terminal, CellOffset cell) {
  final around = _linesAround(terminal, cell, _hardWrapReach);
  return _styledRunsAt(around.lines, around.styles, around.row, around.index);
}

/// The lines over [cell], as their program wrote them, and its own line up
/// to it: where a conversation named the folder of a file it names after
/// by its name alone ([consoleFilesNamedAbove]). [reach] lines back at most.
String consoleTextAbove(Terminal terminal, CellOffset cell, {int reach = 80}) {
  final here = _lineAt(terminal, cell);
  final lines = <String>[
    here.text.substring(0, here.index.clamp(0, here.text.length)),
  ];
  var first = here.first;
  while (lines.length <= reach && first > 0) {
    final line = _rowsOf(terminal, first - 1);
    lines.insert(0, line.text);
    first = line.first;
  }
  return lines.join('\n');
}

/// The link at [cell] a Command-click would open: the address of an OSC 8
/// link, or the text of one the terminal finds in the line.
String? consoleLinkTextAt(
  ConsoleLinks links,
  Terminal terminal,
  CellOffset cell, {
  required String? folder,
}) =>
    terminal.hyperlinkAt(cell) ??
    plainLinkText(links, terminal, cell, folder: folder);

/// How many lines above and below the clicked one a name broken by its
/// program is looked for in: three lines of a narrow console.
const _hardWrapReach = 2;

/// What a Command-click on [cell] opens, as text: the text in its look
/// around it that names a file or folder ([_styledRunsAt]), a path in
/// backticks as Claude Code colours it; else the web address the program
/// broke at the edge ([brokenAddressAt]); else a path with spaces in it that
/// names something ([spacedPathAt]); else the link in its line, or the
/// longest of it cut at a space ([spaceCutsAt]), when it names something;
/// else the longest the program broke over its lines that names a file
/// ([hardWrappedLinksAt]); else a word with a slash that names something
/// ([slashWordAt]), a folder as `docs/`; else the link of the line, for the
/// no; else a file's name without its folders ([bareNameWordAt]); nothing
/// when there is no link at all.
///
/// The line's own link comes before a joined one: in a listing `docs/` over
/// `handoff.md` is a folder and a file, not one path.
///
/// A run in its look names something too when it names something inside
/// the folder of one of the tasks of [files] ([TaskFiles.inTaskFolder]):
/// a task's file may have a name with no extension, as `REVIEWREADME`.
String? plainLinkText(
  ConsoleLinks links,
  Terminal terminal,
  CellOffset cell, {
  required String? folder,
  TaskFiles? files,
}) {
  final around = _linesAround(terminal, cell, _hardWrapReach);
  final line = around.lines[around.row];
  for (final run in _styledRunsAt(
    around.lines,
    around.styles,
    around.row,
    around.index,
  )) {
    if ((links.target(run, folder: folder)?.isScheme('file') ?? false) ||
        (files?.inTaskFolder(run) ?? false)) {
      return run;
    }
  }
  final broken = _brokenAddressAt(
    terminal,
    cell,
    around.index,
    onDisk: (word) =>
        links.target(word, folder: folder)?.isScheme('file') ?? false,
  );
  if (broken != null) return broken;
  final spaced = spacedPathAt(links, line, around.index, folder: folder);
  if (spaced != null) return spaced;
  final found = implicitLinkAt(line, around.index);
  final link = found?.text;
  if (found != null) {
    for (final cut in spaceCutsAt(found.text, around.index - found.start)) {
      if (links.target(cut, folder: folder) != null) return cut;
    }
  }
  for (final joined in hardWrappedLinksAt(
    around.lines,
    around.row,
    around.index,
    reach: _hardWrapReach,
  )) {
    // An address is never asked of the disk, and a joined one is a guess.
    if (links.target(joined, folder: folder)?.isScheme('file') ?? false) {
      return joined;
    }
  }
  final word = slashWordAt(line, around.index);
  if (word != null && links.target(word, folder: folder) != null) return word;
  return link ?? bareNameWordAt(links, line, around.index, folder: folder);
}

/// [brokenAddressAt] of the terminal's own rows.
String? _brokenAddressAt(
  Terminal terminal,
  CellOffset cell,
  int index, {
  required bool Function(String word) onDisk,
}) {
  final rows = terminal.buffer.lines;
  return brokenAddressAt(
    (offset) {
      final y = cell.y + offset;
      if (y < 0 || y >= rows.length) return null;
      final line = _rowsOf(terminal, y);
      return line.first == line.last ? line.text : null;
    },
    index,
    width: terminal.viewWidth,
    onDisk: onDisk,
  );
}

/// The line [cell] is in ([_lineAt]) and up to [reach] lines above and below
/// it, as the program wrote them; [row] is the cell's among them and [index]
/// the UTF-16 index of its character in it.
({List<String> lines, List<List<_Look?>> styles, int row, int index})
_linesAround(Terminal terminal, CellOffset cell, int reach) {
  final rows = terminal.buffer.lines;
  final here = _lineAt(terminal, cell);
  final above = <String>[];
  final aboveStyles = <List<_Look?>>[];
  var first = here.first;
  while (above.length < reach && first > 0) {
    final line = _rowsOf(terminal, first - 1);
    above.insert(0, line.text);
    aboveStyles.insert(0, line.styles);
    first = line.first;
  }
  final below = <String>[];
  final belowStyles = <List<_Look?>>[];
  var last = here.last;
  while (below.length < reach && last + 1 < rows.length) {
    final line = _rowsOf(terminal, last + 1);
    below.add(line.text);
    belowStyles.add(line.styles);
    last = line.last;
  }
  return (
    lines: [...above, here.text, ...below],
    styles: [...aboveStyles, here.styles, ...belowStyles],
    row: above.length,
    index: here.index,
  );
}

/// The line [cell] is in, as the program wrote it — the row under it joined
/// with the rows wrapped from it and onto it — the UTF-16 index of the
/// cell's character in it, and the first and last of its rows. A cell
/// nothing was written to reads as a space, and the second cell of a wide
/// character as the character itself.
({String text, int index, int first, int last, List<_Look?> styles}) _lineAt(
  Terminal terminal,
  CellOffset cell,
) => _rowsOf(terminal, cell.y, cell: cell);

/// The line row [y] is in, as [_lineAt] reads it, and the index of [cell]
/// in it when it is given and in the line; 0 otherwise. [styles] holds the
/// look of the cell each UTF-16 unit of the text came from, null for a cell
/// nothing was written to.
({String text, int index, int first, int last, List<_Look?> styles}) _rowsOf(
  Terminal terminal,
  int y, {
  CellOffset? cell,
}) {
  final lines = terminal.buffer.lines;
  var first = y;
  while (first > 0 && lines[first].isWrapped) {
    first--;
  }
  var last = y;
  while (last + 1 < lines.length && lines[last + 1].isWrapped) {
    last++;
  }
  final text = StringBuffer();
  final styles = <_Look?>[];
  var index = 0;
  var start = 0;
  for (var row = first; row <= last; row++) {
    final line = lines[row];
    for (var column = 0; column < line.length; column++) {
      final codePoint = line.getCodePoint(column);
      final secondHalf =
          codePoint == 0 && column > 0 && line.getWidth(column - 1) == 2;
      if (!secondHalf) start = text.length;
      if (row == cell?.y && column == cell?.x) index = start;
      if (secondHalf) continue;
      if (codePoint == 0) {
        text.write(' ');
        styles.add(null);
        continue;
      }
      text.writeCharCode(codePoint);
      final combining = line.getCombiningCharacters(column);
      if (combining != null) text.write(combining);
      final look = (
        line.getForeground(column),
        line.getBackground(column),
        line.getAttributes(column) & CellAttr.visualMask,
      );
      while (styles.length < text.length) {
        styles.add(look);
      }
    }
  }
  return (
    text: text.toString(),
    index: index,
    first: first,
    last: last,
    styles: styles,
  );
}

/// How a cell is drawn: its foreground, its background and its attributes,
/// as the program set them.
typedef _Look = (int foreground, int background, int attributes);

/// The look of text a program wrote without setting one.
const _Look _plainLook = (0, 0, 0);

/// The text in the look of the clicked character around it, when its
/// program set one: what a Command-click there may name, longest first.
///
/// Claude Code writes a path in backticks without them, in the colour of
/// code, and the pattern does not take one with spaces in it:
/// `deck/local/Нужны ли программисты, если есть ИИ.html` did not open,
/// though the console showed it whole in its colour (the owner,
/// 2026-11-24). The run goes on over a line the program broke itself when
/// it reaches the line's end and the next line starts in the same look, and
/// is tried joined at the break by a space, where such a program breaks,
/// and without one. What is kept may name nothing: the caller asks the
/// disk.
List<String> _styledRunsAt(
  List<String> lines,
  List<List<_Look?>> styles,
  int row,
  int index,
) {
  final here = styles[row];
  if (index < 0 || index >= here.length) return const [];
  final look = here[index];
  if (look == null || look == _plainLook || lines[row][index] == ' ') {
    return const [];
  }
  // A space between two characters in the look is the run's, whatever its
  // own: a program may let the colour go between words.
  bool same(int y, int at) =>
      styles[y][at] == look ||
      (lines[y][at] == ' ' &&
          at > 0 &&
          at + 1 < styles[y].length &&
          styles[y][at - 1] == look &&
          styles[y][at + 1] == look);
  bool blank(int y, int from, int to) =>
      lines[y].substring(from, to).trim().isEmpty;
  var start = index;
  while (start > 0 && same(row, start - 1)) {
    start--;
  }
  var end = index + 1;
  while (end < here.length && same(row, end)) {
    end++;
  }
  final pieces = [lines[row].substring(start, end).trim()];
  // Up: the run starts its line, and the line above ends in the same look.
  var top = row;
  var topStart = start;
  while (top > 0 && blank(top, 0, topStart)) {
    final above = lines[top - 1].trimRight().length - 1;
    if (above < 0 || !same(top - 1, above)) break;
    top--;
    topStart = above;
    while (topStart > 0 && same(top, topStart - 1)) {
      topStart--;
    }
    pieces.insert(0, lines[top].substring(topStart, above + 1).trim());
  }
  // Down: the run ends its line, and the line below starts in the same look.
  var bottom = row;
  var bottomEnd = end;
  while (bottom + 1 < lines.length &&
      blank(bottom, bottomEnd, lines[bottom].length)) {
    final next = lines[bottom + 1];
    final below = next.length - next.trimLeft().length;
    if (below >= next.length || !same(bottom + 1, below)) break;
    bottom++;
    bottomEnd = below + 1;
    while (bottomEnd < next.length && same(bottom, bottomEnd)) {
      bottomEnd++;
    }
    pieces.add(next.substring(below, bottomEnd).trim());
  }
  if (pieces.length == 1) return pieces;
  return [
    pieces.join(' '),
    pieces.join(),
    lines[row].substring(start, end).trim(),
  ];
}

/// The line under a failed launch: the code `claude --bg` exited with, the
/// signal that ended it, or neither when the exit could not be read.
String launchFailureLine(AppLocalizations words, ConsoleLaunchFailed failed) =>
    switch (failed) {
      ConsoleLaunchFailed(:final code?) => words.launchFailedCode(code),
      ConsoleLaunchFailed(:final signal?) => words.launchFailedSignal(signal),
      _ => words.launchFailed,
    };

/// Under the output of a failed launch: how it ended, a new launch in the
/// same place, and the way back to the page it came from.
/// The line under a launch: how it went, «Ещё раз» when there is [again],
/// and «Закрыть».
final class _LaunchBar extends StatelessWidget {
  const _LaunchBar({
    super.key,
    required this.theme,
    required this.says,
    this.again,
    required this.close,
    this.onAgain,
    required this.onClose,
    this.closeKey = const Key('console-launch-close'),
  });

  final TerminalTheme theme;
  final String says;
  final String? again;
  final String close;
  final VoidCallback? onAgain;
  final VoidCallback? onClose;
  final Key closeKey;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: theme.background,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(says, style: TextStyle(color: theme.foreground)),
          ),
          if (again case final again?) ...[
            FilledButton(
              key: const Key('console-launch-again'),
              onPressed: acted(
                const Act(OwnerAction.consolePress, what: ActOf.again),
                onAgain,
              ),
              child: Text(again),
            ),
            const SizedBox(width: 8),
          ],
          OutlinedButton(
            key: closeKey,
            onPressed: acted(
              const Act(OwnerAction.consolePress, what: ActOf.close),
              onClose,
            ),
            child: Text(close),
          ),
        ],
      ),
    ),
  );
}

/// What stands in a console's place when it has no viewer: why, and the
/// button that starts a new one on the same conversation.
final class _Placeholder extends StatelessWidget {
  const _Placeholder({
    required this.theme,
    required this.says,
    required this.action,
    required this.onPressed,
  });

  final TerminalTheme theme;
  final String says;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: theme.background,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              says,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.foreground),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: acted(
                const Act(OwnerAction.consolePress, what: ActOf.again),
                onPressed,
              ),
              child: Text(action),
            ),
          ],
        ),
      ),
    ),
  );
}
