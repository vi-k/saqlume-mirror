import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart';

import '../app/formatting.dart';
import '../core/model/agent_session.dart';
import '../core/model/shortcut.dart';
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_grid_view.dart' show MdGridChosen;
import '../window/edit_menu.dart' show MenuCopyIntent;
import 'agent_frame.dart';
import 'bottom_memory.dart';
import 'bottom_terminal.dart';
import 'chosen_ways.dart';
import 'console_conductor.dart';
import 'console_file_drop.dart';
import 'console_file_menu.dart';
import 'console_font.dart';
import 'console_keys.dart';
import 'console_link.dart';
import 'console_metrics.dart' show consoleCell;
import 'console_palette.dart';
import 'console_view.dart'
    show
        consoleTaskFiles,
        offerConsoleLink,
        openConsoleHyperlink,
        openPlainLink;
import 'field_choice.dart';
import 'history_hints.dart';
import 'history_list.dart';
import 'history_slot.dart';
import 'picker_card.dart' show PickerCard;
import 'project_history.dart';
import 'sent_prompts.dart';
import 'shell_place.dart' show ShellKind, shellKindOf;
import 'shell_terminal.dart';
import 'words_selection.dart';

/// A terminal of the window with no agent in the centre: its shell's screen
/// from edge to edge, or the line in its place when the shell did not start.
///
/// The shell starts after the first frame that sized it, in the folder the
/// terminal keeps. One that exits closes the terminal, which is the
/// conductor's to do: this view only goes with it. Keys go as in a console,
/// Shift-Return at the prompt being Return. Command-Up at the prompt opens
/// the history of the project the shell stands in now, as in a bottom
/// terminal.
///
/// While codex is in it ([codex]) its [AgentFrame] stands round it, as round
/// a console: the project's terminal under it, codex having what Claude Code
/// has. Codex gone, the terminal under it stays while its shell runs a
/// command ([ConsoleConductor.bottomOutlivesCodex]).
final class ShellView extends StatefulWidget {
  const ShellView({
    super.key,
    required this.terminal,
    required this.links,
    required this.codex,
    required this.conductor,
    required this.bottoms,
    this.beside = const [],
    this.session,
    this.takesKeys = false,
  });

  final ShellTerminal terminal;

  /// The agent's row, whose words about its work stand under it
  /// ([AgentFrame.session]).
  final AgentSession? session;
  final ConsoleLinks links;

  /// Whether codex is in it now: see `runsCodex` of the centre.
  final bool codex;

  final ConsoleConductor conductor;
  final BottomMemory bottoms;

  /// The bottoms of the window's other sessions, by the ids [BottomMemory]
  /// keeps them by: where a drag of this one's strip shows their lines.
  /// Only those the owner watches and that are not unloaded: «выгруженные
  /// и неотслеживаемые не учитывай» (the owner, 2026-12-02).
  final Iterable<String> beside;

  /// Whether the terminal takes the keys once it is up, whatever had them
  /// in the window before, as a console's: the centre's terminal in place
  /// of one that had them.
  final bool takesKeys;

  @override
  State<ShellView> createState() => _ShellViewState();
}

final class _ShellViewState extends State<ShellView> {
  final _focus = FocusNode(debugLabel: 'terminal');

  /// The words chosen over History's page ([SessionWordsField]),
  /// as a console's ([WordsSelection]).
  late final _words = WordsSelection(
    onChosen: () {
      widget.terminal.shell.controller.clearSelection();
      _page?.letGo();
      _field.letGo();
    },
  );

  /// The fields of History's with a choice, if nothing was chosen since.
  final _field = FieldChosen();

  /// What History's page over the terminal has chosen
  /// ([HistorySlot.chosen]), copied with Command-C here as a console of
  /// Claude Code copies it: «почини и то, что в бэклог ушло» (the owner,
  /// 2026-12-03). Chosen there, the shell's and the field's let go, as
  /// either chosen lets it go.
  MdGridChosen? _page;

  /// Takes [page] as the page over the terminal, from the drawer's slot.
  void _pageIs(MdGridChosen? page) {
    if (identical(page, _page)) return;
    _page?.removeListener(_pageChosen);
    _page = page?..addListener(_pageChosen);
  }

  void _pageChosen() {
    widget.terminal.shell.controller.clearSelection();
    _words.letGo();
    _field.letGo();
  }

  /// The shell's words chosen: the field's and the page's let go.
  void _ownChosen() {
    if (widget.terminal.shell.controller.selection == null) return;
    _words.letGo();
    _page?.letGo();
  }

  /// The menu of the right button on a link to a file.
  final _fileMenu = ConsoleFileMenuController();
  late var _keys = _keysOf(widget.terminal.shell);

  /// The project's history over the terminal, while it is shown.
  ({String project, List<HistoryEntry> entries, bool up})? _history;
  final _historyList = GlobalKey<HistoryListState>();

  /// The shell's input, the list's filter under Command-Up.
  final _input = ValueNotifier('');

  /// The keys whose press the list took under Command-Up: their release is
  /// the list's too, after it closed on them.
  final _listPressed = <PhysicalKeyboardKey>{};

  ConsoleKeyRouter _keysOf(BottomTerminal shell) => ConsoleKeyRouter(
    kitty: () => shell.terminal.kittyKeyboardMode != 0,
    send: (bytes) => shell.terminal.onOutput?.call(bytes),
    // Another shell keeps no book: Command-Up opens nothing there.
    search: shellKindOf(shell.shell) == ShellKind.other ? null : _searchByKey,
    atPrompt: () => shell.atPrompt,
    reveal: () => unawaited(widget.links.reveal(shell.standsIn)),
    revealKeys: () => WindowValues.now(context).keys(WindowAction.revealFolder),
    // The terminal codex runs in has its History over it; a shell with no
    // agent has none to ask, and the key is the menu bar's.
    finds: true,
    chosen: () => shell.controller.selection != null,
    commandC: (event) => tellCommandC(shell.terminal, event),
  );

  @override
  void initState() {
    super.initState();
    widget.terminal.shell.terminal.addListener(_followShell);
    widget.terminal.shell.controller.addListener(_ownChosen);
    widget.terminal.takeKeys = _takeKeys;
    _startAfterFrame();
    if (widget.takesKeys) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _focus.hasFocus || PickerCard.holdsKeys()) return;
        _focus.requestFocus();
      });
    }
  }

  void _takeKeys() => _focus.requestFocus();

  @override
  void didUpdateWidget(ShellView old) {
    super.didUpdateWidget(old);
    if (!identical(old.terminal, widget.terminal)) {
      old.terminal.shell.terminal.removeListener(_followShell);
      if (_history != null) old.terminal.shell.followInput(false);
      _history = null;
      widget.terminal.shell.terminal.addListener(_followShell);
      old.terminal.shell.controller.removeListener(_ownChosen);
      widget.terminal.shell.controller.addListener(_ownChosen);
      if (old.terminal.takeKeys == _takeKeys) old.terminal.takeKeys = null;
      widget.terminal.takeKeys = _takeKeys;
      _keys = _keysOf(widget.terminal.shell);
      _startAfterFrame();
    }
    // Codex's prompts sent before its row had a thread go with it to the
    // thread's place, whether or not History is open, and the one waiting
    // for its Return with them. The same terminal under another row is the
    // same codex: a thread's row giving way to its process's (the fifth
    // review of 2026-12-06).
    if ((old.session, widget.session) case (final was?, final now?)
        when widget.codex &&
            (was.id == now.id || identical(old.terminal, widget.terminal))) {
      final (from, to) = (sentKeyOf(was), sentKeyOf(now));
      if (from == sentKeyOfRow(was)) {
        sentPrompts.move(from, to);
        if (widget.terminal.taskNote case final _Sent note
            when note.key == from) {
          note.key = to;
        }
      } else if (from != to) {
        // Another thread before the Return: the words waiting in the
        // composer go to the one shown now (the fourth review of
        // 2026-12-06).
        if (widget.terminal.taskNote case final _Sent note
            when note.key == from && widget.terminal.taskWaits) {
          note.moveTo(to);
        }
      }
    }
  }

  @override
  void dispose() {
    if (_offeredFor case final was?) {
      chosenWays.withdrawPrompt(was, _bind);
    }
    widget.terminal.shell.terminal.removeListener(_followShell);
    widget.terminal.shell.controller.removeListener(_ownChosen);
    if (widget.terminal.takeKeys == _takeKeys) widget.terminal.takeKeys = null;
    _pageIs(null);
    if (_history != null) widget.terminal.shell.followInput(false);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// After every change of the screen: the list under Command-Up follows
  /// the input and goes when there is none.
  void _followShell() {
    if (!mounted || _history == null) return;
    switch (widget.terminal.shell.input) {
      case final input?:
        _input.value = input;
      case null:
        _closeHistory();
    }
  }

  /// Command-Up or Command-Down from the router: at the prompt the list opens
  /// by the cursor, on the arrow's side where it fits, the book of the folder
  /// the shell stands in now; elsewhere it is the menu bar's. Open, the list
  /// takes it as ↑ or ↓.
  bool _searchByKey(bool up) {
    final shell = widget.terminal.shell;
    final input = shell.input;
    if (input == null) return false;
    final folder = widget.terminal.folder;
    final project = projectOf(folder);
    _input.value = input;
    setState(
      () => _history = (
        project: project.substring(project.lastIndexOf('/') + 1),
        entries: historyFrom(
          shell.history.read(folder),
          folder,
          home: shell.home,
        ),
        up: up,
      ),
    );
    // fish's screen holds its suggestion after the line: it is asked.
    shell.followInput(true);
    return true;
  }

  void _closeHistory() {
    if (_history == null) return;
    widget.terminal.shell.followInput(false);
    setState(() => _history = null);
    _focus.requestFocus();
  }

  /// [command] in the line's place: the list is only open while the shell
  /// is at its prompt.
  void _chosen(String command) {
    _closeHistory();
    final shell = widget.terminal.shell;
    if (shell.atPrompt) shell.replaceInput(command);
  }

  /// ↑, ↓, Return and Escape are the list's while Command-Up shows it, the
  /// rest the router's.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (_words.copyOn(event) case final copied?) return copied;
    if (_page?.copyOn(event) case final copied?) return copied;
    if (_page?.quoteOn(event) case final quoted?) return quoted;
    if (event is KeyUpEvent && _listPressed.remove(event.physicalKey)) {
      return KeyEventResult.handled;
    }
    if (_history != null) {
      final list = _historyList.currentState;
      if (list != null && list.takeKey(event) == KeyEventResult.handled) {
        if (event is KeyDownEvent) _listPressed.add(event.physicalKey);
        return KeyEventResult.handled;
      }
    }
    return _keys.onKeyEvent(node, event);
  }

  /// After the frame that lays the terminal out at its grid: its shell
  /// starts. A terminal shown in the centre is one the owner is in, and one
  /// asleep since the window's start wakes with it.
  void _startAfterFrame() {
    final terminal = widget.terminal;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(terminal, widget.terminal)) return;
      if (terminal.shell.state is BottomIdle) _start();
    });
  }

  void _start() {
    final shell = widget.terminal.shell;
    final words = AppLocalizations.of(context)!;
    unawaited(
      shell.start(
        folder: widget.terminal.startsIn,
        columns: shell.terminal.viewWidth,
        rows: shell.terminal.viewHeight,
        hints: historyHints(
          words,
          WindowValues.now(context),
          own: (
            empty: words.terminalHistoryHint,
            kept: words.terminalHistoryKeptHint,
          ),
        ),
        restored: (kept, {required thisRun}) => thisRun
            ? words.terminalKeptThisRun(formatDayAndTime(words, kept))
            : words.terminalRestored(formatDayAndTime(words, kept)),
      ),
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    _offer();
    // Read, not depended on, as a console reads it ([ConsoleView]).
    _pageIs(context.getInheritedWidgetOfExactType<HistorySlot>()?.chosen);
    final theme = consoleTheme(Theme.of(context).brightness);
    final words = AppLocalizations.of(context)!;
    final terminal = widget.terminal;
    final shell = terminal.shell;
    return ListenableBuilder(
      listenable: shell,
      builder: (context, _) => _copies(
        AgentFrame(
          owner: terminal,
          job: widget.codex || widget.conductor.bottomOutlivesCodex(terminal)
              ? terminal.id
              : null,
          folder: terminal.folder,
          bottomOf: () => widget.conductor.terminalBottomOf(terminal),
          existingBottom: () =>
              widget.conductor.existingTerminalBottomOf(terminal),
          mainFocus: _focus,
          conductor: widget.conductor,
          links: widget.links,
          bottoms: widget.bottoms,
          beside: widget.beside,
          session: widget.session,
          words: _words,
          onSuggestion: widget.codex ? _suggest : null,
          child: _shellOf(theme, words),
        ),
      ),
    );
  }

  /// Round [frame]: keys out of the shell in it — History's own prompt
  /// over the whole agent — copy with Command-C what the plates, the
  /// header or the page has chosen, as the shell's do ([_key]); a choice in a field of
  /// History's lets theirs go ([FieldChose]).
  Widget _copies(Widget frame) => NotificationListener<FieldChose>(
    onNotification: (told) {
      if (told.cameWith) {
        final page = _page?.isChosen ?? false;
        _field.come(told, elsewhere: page || _words.text.isNotEmpty);
        return true;
      }
      widget.terminal.shell.controller.clearSelection();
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

  /// The session whose prompts History's own field hands this terminal
  /// ([chosenWays]): codex's alone.
  String? _offeredFor;

  void _offer() {
    final id = widget.codex ? widget.session?.id : null;
    if (id == _offeredFor) return;
    if (_offeredFor case final was?) {
      chosenWays.withdrawPrompt(was, _bind);
    }
    _offeredFor = id;
    if (id != null) chosenWays.offerPrompt(id, _bind, busy: _bindBusy);
  }

  /// A prompt written in History's own field over the whole terminal, sent
  /// to codex's composer as a task is ([ShellTerminal.sendTask]): pasted
  /// at once or refused. Pasted, it can still be dropped before its Return
  /// (the terminal closed, the window quit, a list of codex's over the
  /// composer too long): [onDropped] gives it back to the field, its
  /// pictures with it (the review of task 282, finding 2). The keys stay in
  /// the field.
  ///
  /// Bound to the terminal and session shown as it is asked
  /// ([BindPrompt]): a prompt held a few seconds goes to that terminal
  /// after this view went (task 258).
  /// Whether the terminal shown as it is asked still holds pasted words for
  /// their Return ([BindBusy]): another pasted now goes with them as one.
  bool Function() _bindBusy() {
    final terminal = widget.terminal;
    return () => terminal.taskWaits;
  }

  TakePrompt _bind() {
    final terminal = widget.terminal;
    final session = widget.codex ? widget.session : null;
    // Codex's composer keeps none for later: each goes as it comes.
    return (text, {required images, required onDropped, onTakenBack, turn}) =>
        _sendTo(terminal, session, text, images: images, onDropped: onDropped);
  }

  /// [text] sent to codex's composer ([ShellTerminal.sendTask]) and, once
  /// taken, told [sentPrompts]: History shows it before codex's hook
  /// brings it (the owner's task 99). Codex sends with it what stood in its
  /// composer, and the hook brings that too: what still waits for its
  /// Return ([ShellTerminal.taskText]), whoever pasted it, goes with it as
  /// one, and History's prompt of it is said again as the whole.
  bool _send(
    String text, {
    List<String> images = const [],
    void Function()? onDropped,
  }) => _sendTo(
    widget.terminal,
    widget.codex ? widget.session : null,
    text,
    images: images,
    onDropped: onDropped,
  );

  /// [_send] to [terminal], told [sentPrompts] under codex's [session]'s
  /// key, none told with none.
  static bool _sendTo(
    ShellTerminal terminal,
    AgentSession? session,
    String text, {
    List<String> images = const [],
    void Function()? onDropped,
  }) {
    // The answers to a question of codex's go by themselves: it goes right
    // after their Return (the review of task 518, finding 1).
    if (terminal.taskAlone && showsCodexComposer(terminal.shell.terminal)) {
      terminal.afterTask((open) {
        final went =
            open &&
            _sendTo(
              terminal,
              session,
              text,
              images: images,
              onDropped: onDropped,
            );
        if (!went) onDropped?.call();
      });
      return true;
    }
    final key = switch (session) {
      final session? => sentKeyOf(session),
      null => null,
    };
    // Told under another thread, the words waiting go with this one to the
    // thread shown now: the Return sends them there.
    if (terminal.taskNote case final _Sent note when note.key != key) {
      note.unsend();
      terminal.taskNote = null;
    }
    // What was told of the words waiting is told the whole by the terminal
    // ([TaskNote.grew]).
    final joins = terminal.taskWaits && terminal.taskNote != null;
    if (!terminal.sendTask(text, images: images, onDropped: onDropped)) {
      return false;
    }
    if (key != null && !joins) {
      terminal.taskNote = _Sent(key)
        ..grew(
          terminal.taskText,
          images: terminal.taskImages,
          pictures: terminal.taskPictures,
        );
    }
    return true;
  }

  /// One of codex's suggestions on the strip, sent
  /// ([ShellTerminal.sendTask]) or with [send] false only put into its
  /// composer ([ShellTerminal.putTask]), as in a console, chosen of the
  /// list [list] says; the keys go to the terminal.
  void _suggest(String text, {required bool send, Object? list}) {
    final session = widget.session;
    if (session != null) {
      if (chosenWays.stripSending(session.id)) return;
      wayPressed(session, text, send: send, place: WayPlace.strip, list: list);
    }
    final terminal = widget.terminal;
    if (send ? _send(text) : terminal.putTask(text)) {
      if (session != null && send) {
        chosenWays.stripSent(session.id, () => terminal.taskWaits);
      }
      _focus.requestFocus();
    }
  }

  /// The shell's screen, or the line in its place when it did not start.
  Widget _shellOf(TerminalTheme theme, AppLocalizations words) {
    final shell = widget.terminal.shell;
    return switch (shell.state) {
      BottomFailed() => BottomFailedLine(
        theme: theme,
        says: words.bottomTerminalFailed(shell.shell),
        again: words.consoleTryAgain,
        onAgain: _start,
      ),
      _ => LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            _terminalView(theme),
            if (_history case final history?) ...[
              // A press anywhere else lets the list go.
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('history-outside'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeHistory,
                ),
              ),
              _placedHistory(history, constraints.biggest),
            ],
          ],
        ),
      ),
    };
  }

  /// How high the list may grow, room allowing, and its distance from the
  /// edges: as over a bottom terminal.
  static const _historyHeight = 320.0;
  static const _historyMargin = 8.0;

  /// The list by its anchor in [area], the row of the shell's cursor.
  Widget _placedHistory(
    ({String project, List<HistoryEntry> entries, bool up}) history,
    Size area,
  ) {
    final terminal = widget.terminal.shell.terminal;
    final font = ConsoleFont.of(context);
    final row = consoleCell(style: font).height;
    final anchor = Rect.fromLTWH(
      0,
      terminal.buffer.cursorY * row,
      area.width,
      row,
    );
    final text = HistoryList.sizeFor(
      entries: history.entries,
      project: history.project,
      words: AppLocalizations.of(context)!,
      now: DateTime.now(),
      base: Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
      font: font,
      textScaler: MediaQuery.textScalerOf(context),
    );
    final placed = placeHistory(
      anchor: anchor,
      area: area,
      wanted: Size(text.width, math.min(text.height, _historyHeight)),
      up: history.up,
      least: HistoryList.leastHeight(font),
      margin: _historyMargin,
    );
    return Positioned.fromRect(
      rect: placed.rect,
      child: HistoryList(
        key: _historyList,
        project: history.project,
        entries: history.entries,
        filter: _input,
        upward: placed.upward,
        canPasteLines: terminal.bracketedPasteMode,
        onChoose: _chosen,
        onClose: _closeHistory,
      ),
    );
  }

  Widget _terminalView(TerminalTheme theme) {
    final shell = widget.terminal.shell;
    final folder = widget.terminal.folder;
    return Actions(
      actions: {
        MenuCopyIntent: CallbackAction<MenuCopyIntent>(
          onInvoke: (_) =>
              _words.copy() || (_page?.copy() ?? false) || _keys.copyFromMenu(),
        ),
      },
      child: ConsoleFileDrop(
        folder: () => widget.terminal.folder,
        onPaste: (text) {
          shell.terminal.paste(text);
          _focus.requestFocus();
        },
        child: ConsoleFileMenu(
          links: widget.links,
          controller: _fileMenu,
          child: WordsLetGoOnDrag(
            selection: _words,
            alsoLetGo: () => _page?.letGo(),
            child: TerminalView(
              key: const Key('shell-terminal'),
              shell.terminal,
              controller: shell.controller,
              theme: theme,
              textStyle: ConsoleFont.of(context),
              focusNode: _focus,
              autofocus: true,
              hardwareKeyboardOnly: false,
              onKeyEvent: _key,
              onHyperlinkTap: (uri) => openConsoleHyperlink(
                widget.links,
                uri,
                folder: widget.terminal.folder,
                files: consoleTaskFiles(
                  context,
                  widget.links,
                  widget.terminal.folder,
                ),
              ),
              onTapUp: (details, cell) => openPlainLink(
                widget.links,
                shell.terminal,
                cell,
                folder: widget.terminal.folder,
                menu: _fileMenu,
                position: details.globalPosition,
                files: consoleTaskFiles(
                  context,
                  widget.links,
                  widget.terminal.folder,
                ),
              ),
              onContextPress: (cell, position) => offerConsoleLink(
                widget.links,
                shell.terminal,
                cell,
                folder: folder,
                menu: _fileMenu,
                position: position,
                files: consoleTaskFiles(context, widget.links, folder),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A prompt sent to codex as [sentPrompts] keeps it, under [key], till its
/// Return: told the whole each time more is pasted after it
/// ([ShellTerminal.taskNote]).
final class _Sent implements TaskNote {
  _Sent(this.key);

  /// Where it is kept: the row's place until the row has a thread.
  String key;
  SentPrompt? _sent;

  @override
  void grew(String whole, {int images = 0, List<String> pictures = const []}) {
    unsend();
    _sent = sentPrompts.add(
      key,
      withImageLabels(whole, images),
      images: images,
      pictures: pictures,
    );
  }

  @override
  void unsent() => unsend();

  void unsend() {
    if (_sent case final sent?) sentPrompts.drop(key, sent);
    _sent = null;
  }

  /// Kept under [to] from now on, what it told taken there.
  void moveTo(String to) {
    final (text, images) = (_sent?.text, _sent?.images ?? 0);
    final pictures = _sent?.entry.pictures ?? const <String>[];
    unsend();
    key = to;
    if (text != null) {
      _sent = sentPrompts.add(to, text, images: images, pictures: pictures);
    }
  }
}
