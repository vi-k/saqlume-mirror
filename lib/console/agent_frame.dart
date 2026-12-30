import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;
import 'package:xterm2/xterm.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../core/model/agent_session.dart';
import '../core/model/shortcut.dart';
import '../core/model/window_values.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/section_colours.dart' show SectionPaint;
import '../panel/blocks/session_sections.dart' show SessionSectionsScope;
import '../shared/window_measure.dart' show WindowMeasure;
import '../window/edit_menu.dart' show MenuCopyIntent;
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
    show consoleLinkTextAt, consoleTextAbove, openPlainLink;
import 'conversation_view.dart'
    show WindowWays, latestWaysSpent, windowWaysList;
import 'drawer_colour.dart';
import 'drawer_line.dart';
import 'drawer_menu.dart';
import 'header_line.dart';
import 'held_plates.dart' show HeldMeasures;
import 'history_hints.dart';
import 'history_list.dart';
import 'history_slot.dart';
import 'other_copy.dart';
import 'project_history.dart';
import 'sent_prompts.dart' show sentKeyOf, sentPrompts;
import 'session_words.dart';
import 'shell_place.dart' show ShellKind;
import 'words_selection.dart';

/// What stands round an agent in the centre — Claude Code's console, or
/// codex in a terminal of the window — its [child]: the project's terminal
/// under it. With no [job] the child stands alone: a launch has none yet,
/// and a terminal with no codex in it is no agent's. The project's tracker
/// stands in the right panel's tab, not here: the owner's word of
/// 2026-11-06.
///
/// Under the agent is its strip and, open, the project's terminal: the
/// owner's shell in the agent's folder, on a ground darker than the
/// agent's. A press on the strip opens or closes it, a drag sizes it; ⌘J
/// and «View → Terminal» open, focus and hide it, as [bottomStep] says,
/// through [ConsoleConductor.bottomToggle]. How it was left is in [bottoms],
/// by job.
///
/// The project's history comes over the centre two ways: the strip's button
/// shows it by the strip with a field of its own, and Command-Up at the
/// shell's prompt by the cursor's row, narrowed by what is typed there while
/// the letters go on to the shell. A choice takes the line's place and is
/// never run; one made on a closed terminal opens it and waits for its
/// prompt.
final class AgentFrame extends StatefulWidget {
  const AgentFrame({
    super.key,
    required this.owner,
    required this.job,
    required this.folder,
    required this.bottomOf,
    required this.existingBottom,
    required this.mainFocus,
    required this.conductor,
    required this.links,
    required this.bottoms,
    required this.child,
    this.beside = const [],
    this.session,
    this.words,
    this.onSuggestion,
  });

  /// Whose frame it is, the console or the terminal: another one is taken
  /// from its start.
  final Object owner;

  /// Its key in [bottoms]: the console's job, or the terminal's id while
  /// codex is in it.
  final String? job;

  /// Where the agent works: where its terminal's shell starts. Null while it
  /// is not known yet.
  final String? folder;

  /// The agent's bottom terminal, made now if it has none.
  final BottomTerminal Function() bottomOf;

  /// The agent's bottom terminal if it was ever asked for.
  final BottomTerminal? Function() existingBottom;

  /// Where the keys go back to when the terminal lets them go.
  final FocusNode mainFocus;

  final ConsoleConductor conductor;
  final ConsoleLinks links;
  final BottomMemory bottoms;

  /// The bottoms of the window's other sessions, by the ids [BottomMemory]
  /// keeps them by: where a drag of this one's strip shows their lines.
  /// Only those the owner watches and that are not unloaded: «выгруженные
  /// и неотслеживаемые не учитывай» (the owner, 2026-12-02).
  final Iterable<String> beside;

  /// The agent's own view.
  final Widget child;

  /// The agent's row, whose tasks of the tracker stand over its
  /// Conversation ([SessionWordsField]); none while the helper has not named
  /// it. Its name and state stand in the window's status bar, under the
  /// whole window.
  final AgentSession? session;

  /// Where the words chosen over its Conversation's page go: in [session]'s
  /// field and in the page's header ([WordsSelectionScope]).
  final WordsSelection? words;

  /// Sends one of [session]'s suggestions to the agent, or puts it into its
  /// prompt for the owner to finish, from the terminal's strip;
  /// `list` says which list it is chosen of ([ChosenWays.choose]): the
  /// window's own under an error ([windowWaysList]), or the session's
  /// latest.
  final void Function(String text, {required bool send, Object? list})?
  onSuggestion;

  @override
  State<AgentFrame> createState() => _AgentFrameState();
}

final class _AgentFrameState extends State<AgentFrame> {
  /// The agent's view keeps its state, and the keys, when the frame comes
  /// and goes round it.
  final _main = GlobalKey(debugLabel: 'agent');

  /// The plates over History's page keep their state as its tab comes and
  /// goes.
  final _field = GlobalKey(debugLabel: 'plates field');

  /// The most of History's height the plates over it take till the owner
  /// drags the line under them: higher, it scrolls, and the page keeps the
  /// rest (the first review of task 182, finding 5).
  static const _headerShare = 0.5;

  /// The rows of the page plates the owner made high leave it at the least
  /// ([HistoryColumn.leastPage]).
  static const _leastPageRows = 5;

  /// The scroll of the plates over History's page: what of them is in
  /// sight, and how high they are whole.
  final _plates = ScrollController();

  /// Their room as last laid out.
  final _headerRoom = HeaderRoom();

  /// The line under the plates while it is dragged: where it stood, from
  /// History's top, how high the plates are whole, the most they took
  /// before, where it stands in the other sessions
  /// ([HistorySlot.headersBeside]), and how far below it the line under the
  /// pointer is.
  ({double from, double whole, int before, List<int> beside, double below})?
  _headerDrag;

  /// How far down the pointer has gone in it.
  double _headerMoved = 0;

  final _bottomFocus = FocusNode(debugLabel: 'bottom terminal');

  /// The menu of the right button on a link to a file in the terminal.
  final _fileMenu = ConsoleFileMenuController();

  /// The agent's bottom terminal once it was asked for, here or before.
  BottomTerminal? _bottom;
  ConsoleKeyRouter? _bottomKeys;
  BottomState? _bottomWas;

  /// The shell was hung up for a new one: its exit opens the terminal again
  /// rather than closing it.
  var _restarting = false;

  /// The share the strip is dragged to, down to none while a drag closes
  /// it; what it ends at is remembered when the drag ends.
  double? _dragged;

  /// The share and the openness the drag began with.
  var _dragFrom = 0.0;
  var _dragFromOpen = false;

  /// The farthest the pointer has gone from where the drag began.
  double _dragWent = 0;

  /// The copies whose line the owner hid with its ×: hidden until the
  /// session or the shell moves to another.
  OtherCopy? _hiddenCopy;

  /// The line over the shell when it stands in another copy of the
  /// session's repository than the session works in ([otherCopyOf]), and
  /// the owner did not hide it.
  OtherCopy? _shownCopy(BottomTerminal? bottom) {
    if (bottom == null || bottom.state is! BottomLive) return null;
    final copy = otherCopyOf(
      session: widget.folder,
      shell: bottom.standsIn,
      exists: _exists,
      read: _read,
    );
    return copy == _hiddenCopy ? null : copy;
  }

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

  static String? _read(String path) {
    try {
      return File(path).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  /// The project's history over the centre, while it is shown.
  _HistoryShown? _history;
  final _historyList = GlobalKey<HistoryListState>();

  /// The shell's input, the list's filter under Command-Up.
  final _input = ValueNotifier('');

  /// The keys whose press the list took under Command-Up: their release is
  /// the list's too, after it closed on them.
  final _listPressed = <PhysicalKeyboardKey>{};

  @override
  void initState() {
    super.initState();
    widget.conductor
      ..bottomToggle = _toggleBottom
      ..bottomShow = _showBottom
      ..focusShown = _focusMain;
    _attachBottom();
  }

  @override
  void didUpdateWidget(AgentFrame old) {
    super.didUpdateWidget(old);
    final another = !identical(old.owner, widget.owner);
    if (!another && old.job == widget.job) return;
    // The terminal goes with codex: the keys go back to it.
    if (widget.job == null && _bottomFocus.hasFocus) {
      widget.mainFocus.requestFocus();
    }
    _detachBottom();
    _attachBottom();
  }

  @override
  void dispose() {
    // Another view may have taken it already: the centre's next agent is
    // built before this one is gone.
    if (widget.conductor.bottomToggle == _toggleBottom) {
      widget.conductor.bottomToggle = null;
    }
    if (widget.conductor.bottomShow == _showBottom) {
      widget.conductor.bottomShow = null;
    }
    if (widget.conductor.focusShown == _focusMain) {
      widget.conductor.focusShown = null;
    }
    _detachBottom();
    _input.dispose();
    _plates.dispose();
    _bottomFocus.dispose();
    super.dispose();
  }

  /// The bottom terminal the agent has, made now when its job's is
  /// remembered open: shown at once, it starts after the frame that sized it.
  void _attachBottom() {
    if (widget.job == null) return;
    _bottom = widget.existingBottom();
    if (_bottom == null && _isOpen()) _bottom = widget.bottomOf();
    final bottom = _bottom;
    if (bottom == null) return;
    _listen(bottom);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(bottom, _bottom) || !_isOpen()) return;
      // Its shell exited while another agent was shown: opening is
      // starting a new one, as the button would.
      if (bottom.state is BottomIdle) _start(bottom);
    });
  }

  void _detachBottom() {
    _bottom?.removeListener(_bottomChanged);
    _bottom?.terminal.removeListener(_followShell);
    if (_history != null) _bottom?.followInput(false);
    _bottom = null;
    _bottomKeys = null;
    _history = null;
  }

  BottomTerminal _bottomOrNew() {
    if (_bottom case final bottom?) return bottom;
    final bottom = _bottom = widget.bottomOf();
    _listen(bottom);
    return bottom;
  }

  void _listen(BottomTerminal bottom) {
    _bottomWas = bottom.state;
    _bottomKeys = ConsoleKeyRouter(
      kitty: () => bottom.terminal.kittyKeyboardMode != 0,
      send: (bytes) => bottom.terminal.onOutput?.call(bytes),
      // Another shell keeps no book: Command-Up opens nothing there.
      search: widget.conductor.shellKind == ShellKind.other
          ? null
          : _searchByKey,
      atPrompt: () => bottom.atPrompt,
      reveal: () => unawaited(widget.links.reveal(bottom.standsIn)),
      revealKeys: () =>
          WindowValues.now(context).keys(WindowAction.revealFolder),
      chosen: () => bottom.controller.selection != null,
      commandC: (event) => tellCommandC(bottom.terminal, event),
    );
    bottom.addListener(_bottomChanged);
    bottom.terminal.addListener(_followShell);
  }

  /// A shell that exits closes the area, and the keys go back to the agent.
  void _bottomChanged() {
    final now = _bottom!.state;
    final was = _bottomWas;
    _bottomWas = now;
    if (was is BottomLive && now is BottomIdle) {
      final job = widget.job;
      if (_restarting && job != null) {
        _restarting = false;
        _openBottom(job);
      } else {
        _restarting = false;
        if (job != null) widget.bottoms.remember(job, open: false);
        if (_bottomFocus.hasFocus) widget.mainFocus.requestFocus();
      }
    }
    _followShell();
    setState(() {});
  }

  /// After every change of the shell or its screen: the list under
  /// Command-Up follows the input and goes when there is none.
  void _followShell() {
    final bottom = _bottom;
    if (bottom == null || !mounted || _history == null) return;
    switch (bottom.input) {
      case final input?:
        _input.value = input;
      case null:
        _closeHistory();
    }
  }

  _HistoryShown _historyOf(String folder, {required bool up}) {
    final project = projectOf(folder);
    return (
      project: project.substring(project.lastIndexOf('/') + 1),
      entries: historyFrom(
        widget.conductor.history.read(folder),
        folder,
        home: widget.conductor.home,
      ),
      up: up,
    );
  }

  /// Command-Up or Command-Down from the router: at the prompt the list opens
  /// by the cursor, on the arrow's side where it fits; elsewhere it is the
  /// menu bar's. Open, the list takes it as ↑ or ↓.
  bool _searchByKey(bool up) {
    final bottom = _bottom;
    final folder = bottom?.folder;
    final input = bottom?.input;
    if (folder == null || input == null) return false;
    _input.value = input;
    setState(() => _history = _historyOf(folder, up: up));
    // fish's screen holds its suggestion after the line: it is asked.
    bottom!.followInput(true);
    return true;
  }

  void _closeHistory() {
    if (_history == null) return;
    _bottom?.followInput(false);
    setState(() => _history = null);
    (_isOpen() && _bottom != null ? _bottomFocus : widget.mainFocus)
        .requestFocus();
  }

  /// [command] in the line's place: the list is only open while the shell
  /// is at its prompt.
  void _chosen(String command) {
    _closeHistory();
    final bottom = _bottom;
    if (bottom != null && bottom.atPrompt) bottom.replaceInput(command);
  }

  /// The bottom terminal's keys: ↑, ↓, Return and Escape are the list's
  /// while Command-Up shows it, the rest the router's.
  KeyEventResult _bottomKey(FocusNode node, KeyEvent event) {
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
    return _bottomKeys!.onKeyEvent(node, event);
  }

  /// Copies what is chosen in the shell, as xterm2 does on Command-C: the
  /// page and the plates over it keep their choice beside it, and «Edit →
  /// Copy» went up to theirs (the review of task 488). False with nothing
  /// chosen there.
  bool _copyBottomChosen(BottomTerminal bottom) {
    final keys = _bottomFocus.context;
    if (keys == null || bottom.controller.selection == null) return false;
    Actions.invoke(keys, CopySelectionTextIntent.copy);
    return true;
  }

  bool _isOpen() => switch (widget.job) {
    final job? => widget.bottoms.of(job).open,
    null => false,
  };

  /// ⌘J and «View → Terminal»: the spec's table, [bottomStep]. The line of
  /// a shell that did not start takes no keys, so it counts as having them:
  /// ⌘J hides it, and the next opens with a new try.
  void _toggleBottom() {
    final job = widget.job;
    if (job == null) return;
    final focused = _bottomFocus.hasFocus || _bottom?.state is BottomFailed;
    final step = bottomStep(open: _isOpen(), focused: focused);
    act(
      Act(
        OwnerAction.bottomTerminalToggle,
        by: ActBy.menu,
        on: step != BottomStep.hide,
      ),
    );
    switch (step) {
      case BottomStep.openAndFocus:
        _openBottom(job);
      case BottomStep.focus:
        _bottomFocus.requestFocus();
      case BottomStep.hide:
        _hideBottom(job);
    }
  }

  /// [ConsoleConductor.bottomShow]: open, with the keys, whatever it was.
  void _showBottom() {
    final job = widget.job;
    if (job == null) return;
    _isOpen() ? _bottomFocus.requestFocus() : _openBottom(job);
  }

  /// A press on the strip: open closes, closed opens with the keys.
  void _pressStrip(String job) {
    final open = _isOpen();
    act(Act(OwnerAction.bottomTerminalToggle, on: !open));
    open ? _hideBottom(job) : _openBottom(job);
  }

  void _openBottom(String job) {
    final bottom = _bottomOrNew();
    widget.bottoms.remember(job, open: true);
    // After the frame that lays the terminal out at its grid.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isOpen()) return;
      if (bottom.state case BottomIdle() || BottomFailed()) _start(bottom);
      _bottomFocus.requestFocus();
    });
  }

  void _hideBottom(String job) {
    widget.bottoms.remember(job, open: false);
    // A list over a terminal gone would float over the agent.
    _closeHistory();
    widget.mainFocus.requestFocus();
  }

  /// A drag of the strip let go [moved] points from where it began: never
  /// gone [_pressSlop] from there a press; gone and back, nothing, the strip
  /// left where it was: «если я веду границу и отпускаю в том же месте, где
  /// она была, то это работает как кнопка и окно открывается на полную»
  /// (the owner, 2026-12-02); left lower than three rows of the terminal,
  /// closed with its share kept for the next open; else open at the share it
  /// was left at.
  void _dropStrip(String job, double below, double moved) {
    final dragged = _dragged;
    setState(() => _dragged = null);
    if (dragged == null) return;
    if (_dragWent < _pressSlop) return _pressStrip(job);
    if (moved.abs() < _pressSlop) return;
    act(
      const Act(
        OwnerAction.panelResize,
        by: ActBy.drag,
        what: ActOf.bottomTerminal,
      ),
    );
    if (dragged * below <
        consoleCell(style: ConsoleFont.of(context)).height * 3) {
      if (_dragFromOpen) _hideBottom(job);
      return;
    }
    final share = dragged.clamp(
      BottomMemory.leastShare,
      BottomMemory.mostShare,
    );
    widget.bottoms.remember(
      job,
      share: share,
      // The rows it showed as it was let go: «терминал тоже переведи
      // на строки» (the owner, 2026-12-02).
      lines: switch ((_wholeRows(share * below) / _row).floor()) {
        final lines when lines > 0 => lines,
        _ => null,
      },
    );
    if (!_dragFromOpen) _openBottom(job);
  }

  static const _pressSlop = 4.0;

  /// In the agent's folder; not known yet, the bottom terminal asks its
  /// job's. Above its first prompt, the screen its job kept, under a line
  /// saying when.
  void _start(BottomTerminal bottom) {
    final words = AppLocalizations.of(context)!;
    unawaited(
      bottom.start(
        folder: widget.folder,
        columns: bottom.terminal.viewWidth,
        rows: bottom.terminal.viewHeight,
        hints: historyHints(
          words,
          WindowValues.now(context),
          own: (
            empty: words.bottomHistoryHint,
            kept: words.bottomHistoryKeptHint,
          ),
        ),
        restored: (kept, {required thisRun}) => thisRun
            ? words.terminalKeptThisRun(formatDayAndTime(words, kept))
            : words.terminalRestored(formatDayAndTime(words, kept)),
      ),
    );
  }

  /// The keys back to the agent, for the window: see
  /// [ConsoleConductor.focusShown].
  void _focusMain() => widget.mainFocus.requestFocus();

  @override
  Widget build(BuildContext context) =>
      WordsSelectionScope(selection: widget.words, child: _framed(context));

  Widget _framed(BuildContext context) {
    final main = KeyedSubtree(key: _main, child: widget.child);
    final job = widget.job;
    if (job == null) {
      return HistoryUnder(child: main);
    }
    final words = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: widget.bottoms,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) =>
            _withBottom(context, words, job, main, constraints),
      ),
    );
  }

  /// The agent, the session's line of state, the strip, and the bottom
  /// terminal under it when open: the terminal takes its rows, or its
  /// share, of the height under the strip ([BottomPlace.shareIn]).
  /// While the strip is dragged, the terminal is as high as the drag says,
  /// open or not.
  Widget _withBottom(
    BuildContext context,
    AppLocalizations words,
    String job,
    Widget main,
    BoxConstraints constraints,
  ) {
    final brightness = Theme.of(context).brightness;
    final place = widget.bottoms.of(job);
    final bottom = _bottom;
    final open = place.open && bottom != null;
    final height = constraints.hasBoundedHeight ? constraints.maxHeight : 0.0;
    final session = widget.session;
    // Each strip a row of the console's, so that History under it
    // keeps its rows: «все символы в истории и своде должны быть
    // на своих местах синхронно с консолью» (the owner, 2026-11-26).
    final strip = _row;
    final below = math.max(0.0, height - strip);
    final dragged = _dragged;
    final share = dragged ?? place.shareIn(below, strip);
    final shown = dragged != null ? dragged > 0 : open;
    final terminalHeight = shown ? _wholeRows(share * below) : 0.0;
    final copy = shown ? _shownCopy(bottom) : null;

    final bottomColours = bottomTheme(brightness);
    final history = _history;
    // The plates of the tasks the session holds stand at the top of
    // History's tab and nowhere else. What the agent says of its work stood
    // there under them till task 614. The window sets History round every
    // agent's frame ([HistoryDrawer]): with none, as in a test of the frame
    // alone, there are no plates.
    final slot = HistorySlot.maybeOf(context);
    // History over the whole agent, its tab shown: «беседу сделать
    // отдельной вкладкой наравне с Консолью» (the owner's task 74,
    // 2026-12-03). It stood under the console as a drawer too, over
    // the terminal, until «убери Беседу из Консоли» (the owner,
    // 2026-12-04): its line, its handle on the terminal's strip, its page
    // there and the guides of its drag went with it.
    final full = slot != null && slot.full;
    final fullPage = full ? slot.page : null;
    if (!full) _headerDrag = null;
    // The suggestions in the handles' type on the terminal's strip while
    // History's tab is not shown, and its header with it: «если сводка
    // свернута, показывай подсказки на самой строке, где стоит ручка
    // сводки. шрифт такой же как у ручки» (the owner, 2026-11-13).
    final ways = slot == null ? null : _stripWays(session, slot.windowWays);
    final suggest = widget.onSuggestion;
    final suggestions = switch (ways) {
      // Quiet as History's once chosen, in either place: the list is the
      // one History keys them by ([chosenWays]). The session's spent as
      // History's by a prompt the window sent after them ([sentPrompts]).
      final ways? => ListenableBuilder(
        listenable: Listenable.merge([chosenWays, sentPrompts]),
        builder: (context, _) => SessionSuggestions(
          ways.ways,
          key: const ValueKey('strip-suggestions'),
          recommended: ways.recommended,
          drafts: ways.drafts,
          quiet: chosenWays.of(session!.id, list: ways.list),
          // Spent too while what was pressed here is not typed yet, a
          // command that spends no list by itself ([_spendsWays]).
          spent:
              chosenWays.stripSending(session.id) ||
              (ways.spent ??
                  latestWaysSpent(
                    session.summary?.suggestionsAt,
                    sent: [
                      for (final each in sentPrompts.of(sentKeyOf(session)))
                        each.entry,
                    ],
                    working: agentAtWork(session),
                  )),
          // Not the handle's bold: «подсказки на полосе сделай не
          // жирными» (the owner, 2026-11-13).
          style: DrawerLine.wordStyle.copyWith(
            fontWeight: FontWeight.w400,
            color: consoleTheme(brightness).foreground,
          ),
          inLine: true,
          height: DrawerLine.handleHeight,
          onPressed: suggest == null
              ? null
              : (text, {required send}) =>
                    suggest(text, send: send, list: ways.list),
        ),
      ),
      _ => null,
    };
    // Keyed alike in either place: the field keeps its state as History's
    // tab comes and goes. Higher than the room it is given — the tasks a
    // session closed wrap into many lines — it scrolls there, its lines
    // wrapped as they are, and leaves the rest to what stands with it (the
    // first review of task 182, finding 5: 122 closed tasks in a centre of
    // 480 × 360 pushed the Conversation out).
    Widget field(HistorySlot slot) => KeyedSubtree(
      key: _field,
      child: SingleChildScrollView(
        key: const ValueKey('session-words-scroll'),
        controller: _plates,
        // On a layer of its own, which a scroll moves as it is: an epic's
        // plates in it were all drawn again at each step.
        child: RepaintBoundary(
          child: SessionWordsField(
            key: const ValueKey('session-words-field'),
            selection: widget.words,
            held: slot.held,
          ),
        ),
      ),
    );
    // In History, over its page, the line between them in the tasks'
    // colour, under the plates' last row and not on it: «у Сводки линия
    // раздедительная находится над символами или внутри? если внутри, то
    // перенеси над» (the owner, 2026-11-27). Its filters hang from the line
    // over the page ([HistorySlot.page]): «и убери освободившуюся строку
    // в шапке Беседы» (the owner's task 225, 2026-12-08). They stood on it
    // in a row of their own at the header's foot from «вкладки Фильтров
    // перенеси в шапку отдельной строкой» (task 74, 2026-12-04) till then,
    // on the terminal's strip under the page before.
    // The line is dragged to give the plates more or less of History's
    // height (task 629). All of it is the plates' to the pointer
    // ([HistorySlot.header]): a drag leaves History's prompt its keys.
    Widget ruledField(HistorySlot slot, {required bool none}) {
      final rule = fullPage == null ? null : slot.rule;
      // Under the plates alone: with none the page starts at the top,
      // and the header stuck over it has a line of its own
      // ([ConversationPins]): «сводка пусть отделяется полосой от
      // шапки, где эпик и задача» (the owner, 2026-12-29).
      final ruled = !none && rule != null;
      final whole = Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(child: field(slot)),
              if (ruled)
                SizedBox(
                  key: const ValueKey('history-summary-rule'),
                  height: DrawerLine.thickness,
                  child: ColoredBox(color: rule),
                ),
            ],
          ),
          if (ruled && slot.onHeaderLines != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: HeaderLineGrip.reach,
              child: HeaderLineGrip(
                key: const ValueKey('history-header-grip'),
                hold: _headerHold,
              ),
            ),
        ],
      );
      return slot.header?.call(whole) ?? whole;
    }

    // History's ground under the terminal's strip while its tab is shown:
    // «фон строки под линией пусть всегда будет фона истории (а не
    // сводки)» (the owner, 2026-11-27), its filters on it till they went
    // into its header, and over its page since ([ruledField]).
    final terminalGround = full
        ? slot.ground
        : consoleTheme(brightness).background;
    final agent = Stack(
      children: [
        Column(
          children: [Expanded(key: const ValueKey('agent-main'), child: main)],
        ),
        // Over the whole agent, the console unseen under it as high as it
        // was: its terminal is not sized for a look at History. The plates
        // at its top; the page, and its map, up to them, its top line
        // cut: «беседа при полном окне не достигает верхней
        // границы, если остаётся меньше символа. доводи до конца, пусть
        // верхняя строка будет обрезанной. но карту справа выровняй по
        // верхей границе» (the owner, 2026-11-27). It stood in whole rows
        // of the console's till then, at the bottom.
        if (full)
          Positioned.fill(
            child: HistoryOver(
              ground: slot.ground,
              child: ListenableSelector(
                listenable: slot.held ?? kAlwaysDismissedAnimation,
                selector: (_) => slot.held?.said.isEmpty ?? true,
                builder: (context, _, none, _) => LayoutBuilder(
                  builder: (context, constraints) {
                    final height = constraints.maxHeight;
                    final row = _row;
                    // Its line gone from under the pointer, with the last
                    // plate, tells no end of its drag.
                    if (none) _headerDrag = null;
                    final lines = none ? null : slot.headerLines;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        CustomMultiChildLayout(
                          delegate: HistoryColumn(
                            limit:
                                _draggedHeader ??
                                (lines == null ? null : lines * row),
                            share: _headerShare,
                            least: _leastHeader,
                            leastPage: _leastPageRows * row,
                            line: DrawerLine.thickness,
                            room: _headerRoom,
                          ),
                          children: [
                            LayoutId(
                              id: HistoryPart.page,
                              // The line under its summary is dragged
                              // as the plates' is, while they are there.
                              child: HeaderLineScope(
                                hold:
                                    none ||
                                        session == null ||
                                        slot.onHeaderLines == null
                                    ? null
                                    : _headerHold,
                                child: fullPage ?? const SizedBox.shrink(),
                              ),
                            ),
                            LayoutId(
                              id: HistoryPart.foot,
                              child: slot.footIn(height),
                            ),
                            LayoutId(
                              id: HistoryPart.header,
                              child: session == null
                                  ? const SizedBox.shrink()
                                  : ruledField(slot, none: none),
                            ),
                          ],
                        ),
                        // Where the owner left the line in the other
                        // sessions: «и также с полосой-подсказкой» (task
                        // 629), as the terminal's strip shows theirs. As
                        // far down as the line dragged is under the plates':
                        // «сдвинь подсказки к нижней полосе» (the owner,
                        // 2026-12-30). Brought to one, it gives the plates
                        // the height they have there.
                        if (_headerDrag case final drag?)
                          if (slot.rule case final rule?)
                            ...drawerGuides(
                              [
                                for (final other in drag.beside)
                                  height -
                                      _inHeaderRoom(other * row) -
                                      DrawerLine.thickness -
                                      drag.below,
                              ],
                              name: 'header',
                              colour: rule,
                            ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
    // The column stays the stack's first child, the list or none after it:
    // the terminals keep their state and their keys while it comes and goes.
    return Stack(
      children: [
        _column(
          words,
          job,
          agent,
          brightness: brightness,
          place: place,
          bottom: bottom,
          open: open,
          below: below,
          share: share,
          shown: shown,
          bottomColours: bottomColours,
          session: session,
          ground: terminalGround,
          copy: copy,
          // Nothing along it on History's tab: its filters stood there, «на
          // строке ручки», as far from the left edge as the handles from
          // the right, till «вкладки Фильтров перенеси в шапку отдельной
          // строкой» (the owner's task 74, 2026-12-04) took them into its
          // header ([ruledField]).
          along: full ? null : suggestions,
        ),
        // Where the other sessions' terminals stand, while its strip is
        // dragged: «при изменении размера Беседы и Терминала, показывать
        // полупрозрачные линии, где в других сессиях стоит граница Беседы
        // или Терминала» (the owner's task 40, 2026-11-30).
        if (dragged != null)
          ...drawerGuides(
            [
              for (final other in _placesBeside(job))
                _wholeRows(other.shareIn(below, strip) * below),
            ],
            name: 'bottom',
            colour: _stripColours(brightness).line,
          ),
        if (history != null) ...[
          // A press anywhere else lets the list go.
          Positioned.fill(
            child: GestureDetector(
              key: const Key('history-outside'),
              behavior: HitTestBehavior.opaque,
              onTap: _closeHistory,
            ),
          ),
          _placedHistory(
            history,
            // The terminal is the whole width, at the bottom.
            area: constraints.biggest,
            // The shell's own rows start under the line of another copy.
            terminalHeight: copy == null
                ? terminalHeight
                : terminalHeight - OtherCopyLine.height,
          ),
        ],
      ],
    );
  }

  /// The least of the plates over History's page: one in a line, an epic's
  /// band the higher of them, with the air round it.
  double get _leastHeader =>
      WindowMeasure.of(context)(HeldMeasures.bandHeight) +
      HeldMeasures.inset.top * 2;

  /// As much of [height] as the plates can take now, one plate at least.
  double _inHeaderRoom(double height) => math.min(
    math.max(height, _leastHeader),
    _headerRoom.most ?? double.infinity,
  );

  /// The rows of the console's the dragged line gives the plates; none
  /// while it is not dragged, or has not gone [_pressSlop] yet.
  int? get _headerLinesNow {
    final drag = _headerDrag;
    if (drag == null || _headerMoved.abs() < _pressSlop) return null;
    final row = _row;
    final least = (_leastHeader / row).ceil();
    final most = math.max(least, _inHeaderRoom(double.infinity) ~/ row);
    return ((drag.from + _headerMoved) / row).round().clamp(least, most);
  }

  /// The most the plates take while their line is dragged, in whole rows,
  /// but where that would send the line the other way from the pointer: it
  /// may stand between two of them.
  double? get _draggedHeader {
    final drag = _headerDrag;
    final lines = _headerLinesNow;
    if (drag == null || lines == null) return null;
    return _headerMoved > 0
        ? math.max(drag.from, lines * _row)
        : math.min(drag.from, lines * _row);
  }

  /// What either line of History's header does as it is dragged.
  late final HeaderLineHold _headerHold = (
    onStart: _startHeader,
    onMove: _moveHeader,
    onEnd: _dropHeader,
    onCancel: _cancelHeader,
    onReset: _resetHeader,
  );

  /// History round the frame, asked for out of a build.
  HistorySlot? get _slotNow =>
      context.getInheritedWidgetOfExactType<HistorySlot>();

  void _moveHeader(double moved) => setState(() => _headerMoved = moved);

  /// The line dragged is gone, with its page or the plates.
  void _cancelHeader() {
    if (mounted && _headerDrag != null) setState(() => _headerDrag = null);
  }

  /// The drag begins at the line in sight, not at the height kept: the
  /// plates may be fewer, and the line would stand till the pointer had
  /// come up to them. The plates' line, though the summary's is dragged:
  /// the two go together.
  void _startHeader({double below = 0}) {
    final slot = _slotNow;
    final shared = _headerRoom.shared;
    if (slot == null || shared == null || !_plates.hasClients) return;
    final ScrollPosition(:viewportDimension, :maxScrollExtent) =
        _plates.position;
    setState(() {
      _headerMoved = 0;
      _headerDrag = (
        from: viewportDimension,
        whole: viewportDimension + maxScrollExtent,
        before: slot.headerLines ?? shared ~/ _row,
        beside: [...?slot.headersBeside?.call()],
        below: below,
      );
    });
  }

  /// The line let go [moved] points from where it stood: what it gives the
  /// plates is kept. Not where the drag changed nothing in sight: gone up
  /// with the plates whole still, or down with them whole already, or no
  /// further than they could go before. The height kept, more than the few
  /// plates of now take, would come down to them.
  void _dropHeader(double moved) {
    _headerMoved = moved;
    final drag = _headerDrag;
    final lines = _headerLinesNow;
    setState(() => _headerDrag = null);
    if (drag == null || lines == null) return;
    final same = moved > 0
        ? drag.from >= drag.whole || lines <= drag.before
        : lines * _row >= drag.whole;
    if (same) return;
    act(const Act(OwnerAction.panelResize, by: ActBy.drag, what: ActOf.tasks));
    _slotNow?.onHeaderLines?.call(lines);
  }

  /// The plates as high as they need again, from two presses on their line.
  void _resetHeader() {
    final slot = _slotNow;
    if (slot == null || slot.headerLines == null) return;
    act(const Act(OwnerAction.panelResize, what: ActOf.tasks));
    slot.onHeaderLines?.call(null);
  }

  /// Where the bottom terminals of the sessions [beside] but [job]'s
  /// stand: where their strips' lines are, or, closed, where they open.
  /// «показывай линии и у закрытых: где они откроются» (the owner,
  /// 2026-12-02).
  Iterable<BottomPlace> _placesBeside(String job) => [
    for (final other in {...widget.beside}..remove(job))
      widget.bottoms.of(other),
  ];

  /// The ways to go on the terminal's strip offers for [session], the list
  /// they are chosen of ([ChosenWays.of]), and whether they are spent: the
  /// window's own under the error its last turn ended on, [window]
  /// ([HistorySlot.windowWays]), as History's page has them, by its rule
  /// (`windowWaysLast`): none once the session gave its own after the
  /// error, the window sent a prompt after it, and spent while the agent
  /// is at work. Else the session's, of its latest list
  /// (`SessionSummary.suggestionsAt`), their `spent` none: spent by
  /// [latestWaysSpent] as the strip is built, the prompts sent as they are
  /// then.
  static ({
    List<String> ways,
    List<String> recommended,
    List<String> drafts,
    Object? list,
    bool? spent,
  })?
  _stripWays(AgentSession? session, WindowWays? window) {
    final summary = session?.summary;
    if (session == null) return null;
    if (window != null) {
      return (
        ways: window.ways,
        recommended: window.recommended,
        drafts: const [],
        list: windowWaysList(window.at),
        spent: window.spent,
      );
    }
    if (summary == null || summary.suggestions.isEmpty) return null;
    return (
      ways: summary.suggestions,
      recommended: summary.recommended,
      drafts: summary.drafts,
      list: summary.suggestionsAt,
      spent: null,
    );
  }

  /// [height] down to the bottom terminal's whole rows, the part of a row
  /// left going to the agent over it: «можешь выравнить высоту терминала по
  /// высоте строк?» (the owner, 2026-11-09). A hair over, so that the view's
  /// own division does not come out a row short by rounding. Under a row,
  /// as it is.
  /// A row of the console's.
  double get _row => consoleCell(style: ConsoleFont.of(context)).height;

  double _wholeRows(double height) {
    final row = _row;
    final rows = height ~/ row;
    if (rows == 0) return height;
    return math.min(height, rows * row + 0.01);
  }

  /// How high the list may grow, room allowing: a dozen commands and its
  /// edges.
  static const _historyHeight = 320.0;

  /// The list's distance from the edges of the terminals: the owner's word
  /// of 2026-10-21, «чтобы был отступ от краёв терминала».
  static const _historyMargin = 8.0;

  /// The list by its anchor in [area], the row of the bottom terminal's
  /// cursor.
  Widget _placedHistory(
    _HistoryShown history, {
    required Size area,
    required double terminalHeight,
  }) {
    final bottom = _bottom;
    if (bottom == null) return const SizedBox.shrink();
    final font = ConsoleFont.of(context);
    final row = consoleCell(style: font).height;
    final anchor = Rect.fromLTWH(
      0,
      area.height - terminalHeight + bottom.terminal.buffer.cursorY * row,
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
        canPasteLines: bottom.terminal.bracketedPasteMode,
        onChoose: _chosen,
        onClose: _closeHistory,
      ),
    );
  }

  /// The agent, the line of [session]'s state, then the
  /// terminal's strip and the terminal. A drag of the terminal's strip by [below]
  /// points moves its share by one.
  Widget _column(
    AppLocalizations words,
    String job,
    Widget main, {
    required Brightness brightness,
    required BottomPlace place,
    required BottomTerminal? bottom,
    required bool open,
    required double below,
    required double share,
    required bool shown,
    required TerminalTheme bottomColours,
    required AgentSession? session,
    required Color ground,
    OtherCopy? copy,
    Widget? along,
  }) {
    final strip = _stripColours(brightness);
    return Column(
      children: [
        Expanded(child: main),
        // A thin line with its handle on the right, standing in room of its
        // own over the line on the console's ground, as History's hangs
        // from its own: «сделай то же самое с плашкой нижнего терминала…
        // но здесь ручка пусть не наезжает сверху на консоль и сводку -
        // выдели для неё пространство», then «ручку терминала вправо» (the
        // owner, 2026-11-12). Taken hold of in all its height: nothing is
        // under it. Its ground is the console's, History's while its tab is
        // shown ([terminalGround]).
        ColoredBox(
          key: const ValueKey('bottom-strip-ground'),
          color: ground,
          child: DrawerLine(
            key: const Key('bottom-strip'),
            name: 'bottom',
            colours: strip,
            label: words.bottomStrip,
            // Its close at the handle's right end while it is open, as
            // History's: «добавь её терминалу тоже. в свернутом виде её
            // не показывай» (the owner, 2026-11-28).
            buttons: [
              if (open)
                (
                  key: 'close',
                  icon: Icons.close,
                  tip: withKeys(
                    words.drawerCloseTerminal,
                    WindowValues.of(context).keys(WindowAction.terminal),
                  ),
                  onPressed: () => _pressStrip(job),
                ),
            ],
            end: DrawerHandleEnd.right,
            reach: DrawerLine.height,
            tall: _row,
            // Shown, its shadow on what stands over it: «терминалу и сводке
            // добавь тень» (the owner's TODO.md, 2026-11-13).
            shadow: shown,
            along: along,
            menu: _menu(
              DrawerKind.terminal,
              actions: () => _terminalActions(job),
            ),
            onPressed: () => _pressStrip(job),
            onDragStart: () => setState(() {
              _dragWent = 0;
              _dragFromOpen = open;
              _dragFrom = open ? place.shareIn(below, _row) : 0;
              _dragged = _dragFrom;
            }),
            onDrag: (moved) {
              _dragWent = math.max(_dragWent, moved.abs());
              if (below <= 0) return;
              setState(() {
                _dragged = (_dragFrom - moved / below).clamp(
                  0.0,
                  BottomMemory.mostShare,
                );
              });
            },
            onDragEnd: (moved) => _dropStrip(job, below, moved),
          ),
        ),
        if (shown)
          SizedBox(
            height: _wholeRows(share * below),
            // Its far edge, along the bottom: «после раскрытии пусть будет
            // вторая линия, ограничивающая с обратной стороны» (the owner,
            // 2026-11-12).
            child: Stack(
              children: [
                Positioned.fill(
                  child: switch (bottom?.state) {
                    null => ColoredBox(color: bottomColours.background),
                    BottomFailed() => BottomFailedLine(
                      theme: bottomColours,
                      says: words.bottomTerminalFailed(bottom!.shell),
                      again: words.consoleTryAgain,
                      onAgain: () => _start(bottom),
                    ),
                    _ when copy != null => Column(
                      children: [
                        OtherCopyLine(
                          theme: bottomColours,
                          says: words.bottomOtherCopy(
                            _copyName(words, copy.session, copy.sessionIsMain),
                            _copyName(words, copy.shell, copy.shellIsMain),
                          ),
                          go: words.bottomOtherCopyGo,
                          hide: words.bottomOtherCopyHide,
                          onGo: () =>
                              bottom!.runAtPrompt('cd ${shellWord(copy.to)}'),
                          onHide: () => setState(() => _hiddenCopy = copy),
                        ),
                        Expanded(
                          child: _bottomTerminal(bottom!, bottomColours),
                        ),
                      ],
                    ),
                    _ => _bottomTerminal(bottom!, bottomColours),
                  },
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: DrawerEdge(
                    key: const Key('bottom-edge'),
                    colours: strip,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// The strip's colours: those of the Agents block's section of terminals,
  /// the handle the very band of its heading in the panel
  /// ([drawerLineColours] with no ground of its own): «цвет ручки терминала
  /// чуть ярче», «а сейчас цвет фона ручки не такой как фон раздела
  /// терминалов?» (the owner, 2026-11-13). Over the terminal's ground it
  /// was darker than the panel's.
  ///
  /// Or the colour the owner chose from the handle's menu
  /// ([DrawerColoursScope]).
  DrawerLineColours _stripColours(Brightness brightness) =>
      drawerLineColours(brightness, _paint(DrawerKind.terminal));

  /// The paint [kind] wears: the owner's choice from its menu, or its own
  /// default.
  SectionPaint _paint(DrawerKind kind) =>
      drawerPaint(context, kind, byDefault: _defaultPaint(kind));

  SectionPaint _defaultPaint(DrawerKind kind) => switch (kind) {
    DrawerKind.terminal => SessionSectionsScope.terminalsOf(context),
    // The tabs' over the centre, which no drawer here wears.
    DrawerKind.consoleTab => consolePaint,
    DrawerKind.historyTab => historyPaint,
  };

  /// The menu of [kind]'s handle on the right button, [actions] over its
  /// colours.
  DrawerMenuBuilder? _menu(
    DrawerKind kind, {
    List<DrawerAction> Function()? actions,
  }) => drawerMenuOf(
    context,
    kind,
    byDefault: _defaultPaint(kind),
    actions: actions,
  );

  /// The terminal's handle's items over its colours: its press and
  /// the folder its shell stands in shown in Finder, each with the shortcut
  /// in force, and a new shell for the live one. «добавь пункты как рекомендуешь» (the owner,
  /// 2026-11-13), of these.
  List<DrawerAction> _terminalActions(String job) {
    final words = AppLocalizations.of(context)!;
    final values = WindowValues.now(context);
    final bottom = _bottom;
    return [
      (
        key: 'toggle',
        label: _isOpen() ? words.drawerCloseTerminal : words.drawerOpenTerminal,
        shortcut: values.keys(WindowAction.terminal)?.activator,
        on: null,
        onPressed: () => _pressStrip(job),
      ),
      (
        key: 'reveal',
        label: (keysAreLinux
            ? words.drawerRevealFolderLinux
            : words.drawerRevealFolder),
        shortcut: values.keys(WindowAction.revealFolder)?.activator,
        on: null,
        onPressed: acted(
          const Act(OwnerAction.folderReveal, place: ActOf.bottomTerminal),
          () =>
              unawaited(widget.links.reveal(bottom?.standsIn ?? widget.folder)),
        ),
      ),
      (
        key: 'restart',
        label: words.drawerRestartShell,
        shortcut: null,
        on: null,
        onPressed: acted(
          const Act(
            OwnerAction.consolePress,
            place: ActOf.bottomTerminal,
            what: ActOf.restart,
          ),
          bottom != null && bottom.state is BottomLive
              ? () => _restartShell(bottom)
              : null,
        ),
      ),
    ];
  }

  /// A new shell for [bottom]'s live one: it is hung up, and once it has
  /// gone the terminal opens again as a press would open it.
  void _restartShell(BottomTerminal bottom) {
    _restarting = true;
    unawaited(bottom.hangUp());
  }

  static String _copyName(AppLocalizations words, String copy, bool main) {
    final name = OtherCopy.nameOf(copy);
    return main ? words.bottomCopyMain(name) : words.bottomCopyWorktree(name);
  }

  /// The shell's view: a terminal of the ordinary screen, with a scroller.
  Widget _bottomTerminal(BottomTerminal bottom, TerminalTheme theme) =>
      ConsoleFileDrop(
        folder: () => bottom.folder,
        onPaste: (text) {
          bottom.terminal.paste(text);
          _bottomFocus.requestFocus();
        },
        child: ConsoleFileMenu(
          links: widget.links,
          controller: _fileMenu,
          child: Actions(
            actions: {
              MenuCopyIntent: CallbackAction<MenuCopyIntent>(
                onInvoke: (_) =>
                    (_bottomKeys?.copyFromMenu() ?? false) ||
                    _copyBottomChosen(bottom),
              ),
            },
            child: TerminalView(
              key: const Key('bottom-terminal'),
              bottom.terminal,
              controller: bottom.controller,
              theme: theme,
              textStyle: ConsoleFont.of(context),
              focusNode: _bottomFocus,
              hardwareKeyboardOnly: false,
              onKeyEvent: _bottomKey,
              onHyperlinkTap: (uri) =>
                  unawaited(widget.links.open(uri, folder: bottom.folder)),
              onTapUp: (details, cell) => openPlainLink(
                widget.links,
                bottom.terminal,
                cell,
                folder: bottom.folder,
                menu: _fileMenu,
                position: details.globalPosition,
              ),
              onContextPress: (cell, position) => _fileMenu.offer(
                consoleLinkTextAt(
                  widget.links,
                  bottom.terminal,
                  cell,
                  folder: bottom.folder,
                ),
                position,
                folder: bottom.folder,
                above: consoleTextAbove(bottom.terminal, cell),
              ),
            ),
          ),
        ),
      );
}

/// The project's history as shown by Command-Up: the name of the project's
/// folder, and its book as it was read on opening.
typedef _HistoryShown = ({String project, List<HistoryEntry> entries, bool up});

/// In the bottom terminal's place when its shell did not start: which shell,
/// and a new try.
final class BottomFailedLine extends StatelessWidget {
  const BottomFailedLine({
    super.key,
    required this.theme,
    required this.says,
    required this.again,
    required this.onAgain,
  });

  final TerminalTheme theme;
  final String says;
  final String again;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: theme.background,
    child: Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(says, style: TextStyle(color: theme.foreground)),
          ),
          const SizedBox(width: 12),
          FilledButton(
            key: const Key('bottom-again'),
            onPressed: acted(
              const Act(
                OwnerAction.consolePress,
                place: ActOf.bottomTerminal,
                what: ActOf.again,
              ),
              onAgain,
            ),
            child: Text(again),
          ),
        ],
      ),
    ),
  );
}

/// Over the bottom terminal while its shell stands in another copy of the
/// session's repository than the session works in: where each is, «Go
/// there», which types `cd` at the shell's prompt, and × to hide it until
/// one of them moves again. The owner chose it on 2026-11-13 from four
/// ways: a line in the shell's output, a mark on the strip's handle, the
/// line alone, and this.
final class OtherCopyLine extends StatelessWidget {
  const OtherCopyLine({
    super.key,
    required this.theme,
    required this.says,
    required this.go,
    required this.hide,
    required this.onGo,
    required this.onHide,
  });

  /// One line, so that the shell under it keeps the rest in whole rows.
  static const height = 28.0;

  final TerminalTheme theme;
  final String says;
  final String go;
  final String hide;
  final VoidCallback onGo;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final style = DrawerLine.wordStyle.copyWith(
      fontWeight: FontWeight.w400,
      color: theme.foreground,
    );
    return ColoredBox(
      key: const Key('other-copy'),
      color: Color.alphaBlend(
        theme.yellow.withValues(alpha: 0.18),
        theme.background,
      ),
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.only(left: 10, right: 2),
          child: Row(
            children: [
              Icon(Icons.warning_amber_rounded, size: 15, color: theme.yellow),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  says,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                key: const Key('other-copy-go'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: style.copyWith(fontWeight: FontWeight.w600),
                ),
                onPressed: acted(
                  const Act(OwnerAction.consolePress, what: ActOf.otherCopy),
                  onGo,
                ),
                child: Text(go),
              ),
              Semantics(
                label: hide,
                button: true,
                child: IconButton(
                  key: const Key('other-copy-hide'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 14,
                  color: theme.foreground,
                  onPressed: acted(
                    const Act(
                      OwnerAction.consolePress,
                      what: ActOf.otherCopy,
                      on: false,
                    ),
                    onHide,
                  ),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
