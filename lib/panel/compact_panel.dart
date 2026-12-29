import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderParagraph;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show SystemSound, SystemSoundType;
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../app/app_scope.dart';
import '../app/dashboard_section.dart';
import '../app/formatting.dart';
import '../console/busy_question.dart';
import '../console/terminal_row.dart';
import '../core/model/adb_facts.dart';
import '../core/model/agent_session.dart';
import '../core/model/device_lease.dart';
import '../core/model/helper_setting.dart';
import '../core/model/hook_state.dart';
import '../core/model/host_series.dart';
import '../core/model/incident.dart';
import '../core/model/ios_facts.dart';
import '../core/model/load_desk.dart';
import '../core/model/machine_load.dart';
import '../core/model/own_rules.dart';
import '../core/model/project_queue.dart';
import '../core/model/routine_task.dart' show RoutineKind;
import '../core/model/settings.dart';
import '../core/model/snapshot.dart';
import '../core/model/window_values.dart';
import '../core/native/native_control.dart';
import '../l10n/app_localizations.dart';
import '../launch/new_session_rules.dart' show absoluteFolder;
import '../project/commit_pulls.dart';
import '../project/worktree_list.dart' show RepoHost, RepoPages;
import '../shared/charts/chart_cursor.dart';
import '../shared/charts/machine_lanes.dart';
import '../shared/dialogs/busy_dialog.dart';
import '../shared/dialogs/device_shutdown_dialog.dart';
import '../shared/dialogs/load_stop_dialog.dart';
import '../shared/dialogs/queue_remove_dialog.dart';
import '../shared/dialogs/show_session_dialog.dart';
import '../shared/dialogs/stop_dialog.dart';
import '../shared/whole_commands.dart' show CopiedAsWritten;
import '../shared/window_measure.dart';
import '../tracker/tracker_filter.dart' show TrackerShelf;
import '../window/panel_tab.dart';
import '../window/tab_blocks.dart' show lastInTab;
import '../window/window_layout.dart';
import 'block_arrangement.dart';
import 'block_carry.dart';
import 'block_fold.dart';
import 'block_menu.dart';
import 'block_state.dart';
import 'blocks/agent_marks.dart';
import 'blocks/agents_block.dart';
import 'blocks/changes_block.dart';
import 'blocks/chart_block.dart';
import 'blocks/consumers_block.dart';
import 'blocks/device_queues_block.dart';
import 'blocks/devices_block.dart';
import 'blocks/files_block.dart';
import 'blocks/git_block.dart';
import 'blocks/incidents_block.dart';
import 'blocks/load_desk_block.dart';
import 'blocks/machine_block.dart';
import 'blocks/machine_load_block.dart';
import 'blocks/machine_load_rows.dart';
import 'blocks/open_files_block.dart';
import 'blocks/outside_queues_block.dart';
import 'blocks/queues_block.dart';
import 'blocks/tracker_backlog_block.dart';
import 'blocks/tracker_releases_block.dart';
import 'blocks/tracker_routine_block.dart';
import 'blocks/tracker_shelf_block.dart';
import 'blocks/tracker_working_block.dart';
import 'blocks/vendor_mark.dart';
import 'blocks/worktrees_block.dart';
import 'card_beside.dart';
import 'compact_block.dart';
import 'helper_silence_strip.dart';
import 'hover_card.dart';
import 'panel_host.dart';
import 'session_presses.dart';
import 'side_fit.dart';

/// One side of the window: a narrow column of blocks in small type, meant to
/// be read at a glance.
///
/// Drawn twice — the left side with the agents first, the right with the
/// rest — so it takes its blocks from outside, as the window's layout says.
/// It knows nothing about the window: not its size, not its title, not the
/// theme it opens in. What it cannot do itself it asks of a [PanelHost].
/// What the card of a phone says of the controller: see
/// `_CompactPanelState._phoneFacts`.
typedef _PhoneFacts = ({
  Object? live,
  DeviceLease? lease,
  DeviceQueue? queue,
  Same<List<DeviceLeaseJournalEntry>> journal,
  DateTime? now,
});

class CompactPanel extends StatefulWidget {
  const CompactPanel({
    super.key,
    required this.controller,
    required this.host,
    required this.blocks,
    required this.chartRows,
    this.blockMenu,
    this.side = WindowSide.left,
    this.tab,
    this.sources,
    this.carry,
  });

  final AppController controller;
  final PanelHost host;

  /// The blocks this side shows, in order.
  final List<CompactBlockKind> blocks;

  /// The rows of the charts block, shown or not, in the owner's order.
  final List<CompactBlockChoice> chartRows;

  /// The ⋯ of a block on this side, by its kind, with the block's own items
  /// under the rest — the lengths of the processes' list; none for a side
  /// drawn alone in a case. The agents never get one: see `SaqlumeWindow`.
  final Widget Function(CompactBlockKind kind, {List<Widget> extra})? blockMenu;

  /// How a block carried by the mouse is put down on this side; none for a
  /// side drawn alone in a case. A block is carried by the heading its ⋯
  /// stands on, so a side with no [blockMenu] carries none.
  final BlockCarry? carry;

  /// Which side of the window this is, and so which way its cards stand: over
  /// the centre, beside the side's inner edge.
  final WindowSide side;

  /// The tab of the right panel this draws; none on the left.
  final PanelTab? tab;

  /// What the Tasks block shows and changes; without it the block draws
  /// nothing, as in a case that has no window.
  final TrackerBlockSources? sources;

  @override
  State<CompactPanel> createState() => _CompactPanelState();
}

class _CompactPanelState extends State<CompactPanel>
    with SessionPresses<CompactPanel> {
  @override
  AppController get sessionsController => widget.controller;

  @override
  PanelHost get sessionsHost => widget.host;

  @override
  void closeSessionCard() => _closeCard();

  @override
  void initState() {
    super.initState();
    _portal.show();
    widget.controller.addListener(_closeCardOfEndedSession);
    widget.controller.addListener(_keepDevicesFresh);
    widget.host.codeEditors.addListener(_editorsChanged);
    _listenForCheckout();
    _listenForProject();
  }

  @override
  void didUpdateWidget(CompactPanel old) {
    super.didUpdateWidget(old);
    // Another tab of the side, chosen with a key while the pointer rests on
    // the card: its row and its block left with the tab before, so nothing
    // would keep the card true or close it.
    if (old.tab != widget.tab) {
      _under = null;
      _closeCard();
    }
    _listenForCheckout();
    _listenForProject();
    if (old.controller != widget.controller) {
      old.controller.removeListener(_closeCardOfEndedSession);
      old.controller.removeListener(_keepDevicesFresh);
      widget.controller.addListener(_closeCardOfEndedSession);
      widget.controller.addListener(_keepDevicesFresh);
    }
    // A side the devices came to asks as soon as it may.
    _keepDevicesFresh();
    if (old.host.codeEditors != widget.host.codeEditors) {
      old.host.codeEditors.removeListener(_editorsChanged);
      widget.host.codeEditors.addListener(_editorsChanged);
    }
  }

  /// What each block of the side and the side tell each other: see
  /// [SideFit].
  final _fits = <CompactBlockKind, FitSlot>{};

  FitSlot _fit(CompactBlockKind kind) => _fits.putIfAbsent(
    kind,
    () => FitSlot(switch (kind) {
      CompactBlockKind.charts => FitRole.rigid,
      CompactBlockKind.agents => FitRole.greedy,
      _ => FitRole.shared,
    }),
  );

  @override
  void dispose() {
    widget.controller.removeListener(_closeCardOfEndedSession);
    widget.controller.removeListener(_keepDevicesFresh);
    widget.host.codeEditors.removeListener(_editorsChanged);
    _checkoutTold?.removeListener(_followMainBeside);
    _projectTold?.removeListener(_followProject);
    // The waits outlive the pointer by design; they must not outlive the panel.
    _cardBridge?.cancel();
    _wayTimer?.cancel();
    _closing?.cancel();
    _cardDrawn.dispose();
    super.dispose();
  }

  /// An editor came or went, or another was chosen: the </> of a session's
  /// card follows, and its tooltip.
  void _editorsChanged() => setState(() {});

  /// The session the card is about ended, or the pinned program it is about
  /// is no longer pinned and not running: the card closes rather than stand
  /// empty over the centre, and the block it belongs to lets go of its list
  /// unless the pointer is on it. See [_cardSession].
  ///
  /// Not a process that ended: its row stays under the hand, and its card
  /// says that it ended — see [ConsumerHoverCard.ended].
  void _closeCardOfEndedSession() {
    if (!_cardIsAboutNothing) return;
    // Not during a build: a snapshot is not told during one, but a close is a
    // `setState`, and one there would throw.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_cardIsAboutNothing) _closeCard();
      });
      return;
    }
    _closeCard();
  }

  /// Whether what the open card is about has gone from the snapshot.
  bool get _cardIsAboutNothing {
    if (_hoveredAgent != null) return _cardSession == null;
    if (_hoveredTerminal != null) return _cardTerminal == null;
    if (_hoveredPinned case final program?) {
      return !widget.controller.pinnedNotRunning.contains(program);
    }
    return false;
  }

  /// A menu opened from the card closed. It kept the card open while it stood
  /// over the window; now the card stays only if the pointer is on it or on a
  /// row of this side. Which, the pointer's regions say once the frame without
  /// the menu is drawn, and the close waits for them as it does when the
  /// pointer leaves the card: see [_closeSoon].
  void _menuClosed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showingCard) _closeSoon();
    });
  }

  /// When the devices block last asked what is plugged into this Mac.
  ///
  /// Asked at a frame rather than by the controller's clock, and that is the
  /// whole trick: a hidden window is served no frames, so a panel the owner has
  /// shut stops asking by itself. The panel deliberately knows nothing about
  /// its own visibility, and this needs no exception to that.
  ///
  /// One moment for both halves of the block: adb and `usbmuxd` are two
  /// daemons, but they answer one list, and a second clock would only let the
  /// two halves of one row's neighbourhood arrive a second and a half apart.
  DateTime? _adbAskedAt;

  /// Whether an ask waits for its frame: one at a time, so a window hidden
  /// for an hour does not ask twelve hundred times at once when it is shown.
  bool _adbAskComing = false;

  /// Asks the helper about the phones again, at most every three seconds,
  /// while this side shows them: on every word of the controller, which its
  /// own answers are too.
  ///
  /// The panel used to ask from its build, which ran on every word of the
  /// controller; it builds only what changed now, and asks from here.
  void _keepDevicesFresh() {
    if (!widget.blocks.contains(CompactBlockKind.devices)) return;
    // Not before the helper is talking to us. The panel's first frame is drawn
    // while the socket is still being opened, and an ask made there fails with
    // «the helper disconnected» — which the block then showed as «no adb
    // server» for the three seconds until the next ask was allowed. Measured
    // 2026-09-22 while writing the case for the card.
    if (widget.controller.snapshot == null || _adbAskComing) return;
    // Nor while it is gone: the ask fails at once, and its «repeat the
    // action» stood in the banner for good once «Remove saqlume» had taken
    // the helper away (task 114). The connection's return asks again.
    if (!widget.controller.isConnected) return;
    final asked = _adbAskedAt;
    if (asked != null &&
        clock.now().difference(asked) < const Duration(seconds: 3)) {
      return;
    }
    _adbAskComing = true;
    // At the start of a frame, which this asks for: not from inside the
    // controller's notification, which may come during a build, and not at
    // all while the window is served no frames.
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _adbAskComing = false;
      if (!mounted) return;
      _adbAskedAt = clock.now();
      unawaited(widget.controller.refreshAdb());
      unawaited(widget.controller.refreshIos());
    });
  }

  /// The row the card is about, and what to say about it. Held here rather
  /// than in the block because the card is not drawn in the block: it stands in
  /// the window's overlay, beside the side and over the centre, where no block
  /// reaches.
  AgentSession? _hoveredAgent;
  Incident? _hoveredIncident;
  ProcessGroup? _hoveredConsumer;
  AgentVendor? _hoveredHook;
  bool _hoveredRepair = false;
  HookState? _hoveredHookFolder;

  /// A pinned program with nothing of it running, by its name: a line of the
  /// processes block that is not a process.
  String? _hoveredPinned;

  /// A terminal of the window with no agent, by id.
  String? _hoveredTerminal;

  /// A section of the Agents block, by id, and its card as the block draws
  /// it: see [AgentsBlock.onHoverSection].
  String? _hoveredSection;
  WidgetBuilder? _sectionCard;

  /// The boxes the card's row stands in, the smallest — the row's own —
  /// first, each with where the row stands in it. The side lays itself out
  /// anew on every change of a block's size (task 427), and the card goes
  /// with its row: «Ряд сдвинулся — карточка переезжает вместе с ним. Ряд
  /// ушёл из виду, срезанный краем блока, — карточка закрывается». See
  /// [_followRow].
  List<(RenderBox, Offset)> _cardBoxes = const [];

  /// The words the card's row says, in the order it draws them: what tells
  /// it from its neighbours once it is built anew ([_followRow]).
  List<String> _cardWords = const [];

  /// Whether a look at the card's row waits for the end of a frame.
  bool _cardWatched = false;

  /// Which phone, as its row last saw it. Looked up again by name when the card
  /// is drawn, so a card open across an ask shows what the block shows — and
  /// the copy kept here is what answers when the lookup finds nothing, which
  /// the held rows of that block made possible. See [PhoneOnRow].
  PhoneOnRow? _hoveredPhone;

  /// Where that row stood, for the helper that cannot say which process it is.
  int? _hoveredPlace;

  /// The buttons of the row the card is about, as its block handed them over.
  RowCardActions? _cardActions;

  /// The colour of the section that row stands in, and of the one whose
  /// ground it stands on, which the card is drawn on: see
  /// [AgentsBlock.onHover].
  Color? _cardTint;
  Color? _cardGround;

  /// The same room seen between a section of the Agents block and either
  /// edge of the side, by the owner's word of 2026-10-21: «надо сделать и там,
  /// и там, чтобы визуально было 6 pt». At the window's edge it is the
  /// panel's own; at the divider the side runs up to its line, which takes
  /// nothing else from the row. Measured even, the room by the line looked
  /// the wider — «визуально кажется, что справа больше расстояние» — and is
  /// a point less.
  EdgeInsets get _sectionSides {
    const atTheEdge = 6 - (panelSidePadding - agentsSectionReach);
    const atTheDivider = 5 - (panelSidePadding - agentsSectionReach);
    return switch (widget.side) {
      WindowSide.left => const EdgeInsets.only(
        left: atTheEdge,
        right: atTheDivider,
      ),
      WindowSide.right => const EdgeInsets.only(
        left: atTheDivider,
        right: atTheEdge,
      ),
    };
  }

  /// Where the card stands: by the row it describes, beside the side it
  /// belongs to, both in the coordinates of the window's overlay. Taken when
  /// the card opens on a row and left alone while it is open — a card that
  /// slid after its row would run away from the pointer on its way to it.
  Rect _cardRow = Rect.zero;
  Rect _cardSide = Rect.zero;

  /// Where the card's top stood when the pointer came onto it, in the
  /// overlay's coordinates, for as long as the pointer stays there: see
  /// [CardBesideLayout.top].
  double? _cardTop;

  /// The overlay the card is drawn in. Shown for as long as the panel lives;
  /// with no card open it draws nothing.
  final _portal = OverlayPortalController();

  /// The side's list, measured for the edge the card stands beside.
  final _list = GlobalKey();

  /// The card as it stands on screen, for the way the pointer takes to it.
  final _cardKey = GlobalKey();

  /// Waits before the first card opens, so a pointer crossing the list on its
  /// way somewhere else does not light a card on every row it passes.
  Timer? _cardBridge;

  /// The row the pointer is on right now, whether or not the card is about it:
  /// the one the card follows to when the pointer stops on the way.
  _Hovered? _under;

  /// Where the pointer was last seen over this side, in the window's
  /// coordinates. Seen after the rows have said they were entered or left, so
  /// when a row is left this is still the last point on it.
  Offset? _pointer;

  /// Whether the pointer is on the card.
  bool _onCard = false;

  /// Where the pointer left the card's row, while it may be on its way to the
  /// card. The way is the triangle from this point to the card's near edge.
  Offset? _wayFrom;

  /// How long a pointer on the way may stand still, or wander, before the card
  /// stops waiting for it.
  Timer? _wayTimer;

  /// A close that waits for the rest of the pointer's event: leaving the card
  /// and entering a row of this side come one after the other, and the row is
  /// where the card goes then rather than away.
  Timer? _closing;

  void _hoverAgent(
    AgentSession? session,
    Rect row,
    RowCardActions? actions,
    Color? tint,
    Color? ground,
  ) => _hover(
    row: row,
    agent: session,
    actions: actions,
    tint: tint,
    ground: ground,
  );

  void _hoverIncident(Incident? incident, Rect row) =>
      _hover(row: row, incident: incident);

  void _hoverConsumer(
    ProcessGroup? consumer,
    int? place,
    Rect row,
    RowCardActions? actions,
  ) => _hover(row: row, consumer: consumer, place: place, actions: actions);

  void _hoverPinned(String? program, Rect row, RowCardActions? actions) =>
      _hover(row: row, pinned: program, actions: actions);

  void _hoverHook(AgentVendor? vendor, Rect row) =>
      _hover(row: row, hook: vendor);

  void _hoverRepair(bool inside, Rect row) => _hover(row: row, repair: inside);

  void _hoverHookFolder(HookState? folder, Rect row) =>
      _hover(row: row, hookFolder: folder);

  void _hoverPhone(PhoneOnRow? phone, Rect row, RowCardActions? actions) =>
      _hover(row: row, phone: phone, actions: actions);

  void _hoverTerminal(
    TerminalRow? terminal,
    Rect row,
    RowCardActions? actions,
    Color? tint,
  ) => _hover(row: row, terminal: terminal?.id, actions: actions, tint: tint);

  void _hoverSection(
    String? section,
    Rect heading,
    WidgetBuilder? card,
    RowCardActions? actions,
  ) => _hover(
    row: heading,
    section: section,
    sectionCard: card,
    actions: actions,
  );

  void _hover({
    required Rect row,
    AgentSession? agent,
    Incident? incident,
    ProcessGroup? consumer,
    AgentVendor? hook,
    HookState? hookFolder,
    PhoneOnRow? phone,
    int? place,
    bool repair = false,
    String? pinned,
    String? terminal,
    String? section,
    WidgetBuilder? sectionCard,
    RowCardActions? actions,
    Color? tint,
    Color? ground,
  }) {
    final hovered = _Hovered(
      row: row,
      agent: agent,
      incident: incident,
      consumer: consumer,
      hook: hook,
      hookFolder: hookFolder,
      phone: phone,
      place: place,
      repair: repair,
      pinned: pinned,
      terminal: terminal,
      section: section,
      sectionCard: sectionCard,
      actions: actions,
      tint: tint,
      ground: ground,
    );
    // Leaving a row does not close the card at once any more. The card stands
    // beside the side now, with the row's buttons in it, and the pointer has
    // to be let walk to it — across the rows below, when the button it is
    // after is low in the card. Leaving starts that walk; the moves over the
    // side and a short wait decide where it ends.
    if (hovered.isNone) {
      _leaveRow();
    } else {
      _enterRow(hovered);
    }
  }

  /// The pointer left a row. With no card open there is only the first card's
  /// wait to give up; with one open, the pointer may be on its way to it.
  void _leaveRow() {
    _under = null;
    _pressedAgent = null;
    _cardBridge?.cancel();
    if (!_showingCard || _wayFrom != null) return;
    final from = _pointer;
    if (from == null || _cardRect == null) {
      _closeSoon();
      return;
    }
    _wayFrom = from;
    _waitOnTheWay();
  }

  void _enterRow(_Hovered row) {
    if (_pressedAgent case final pressed?) {
      if (row.agent?.id == pressed) {
        _under = row;
        return;
      }
      _pressedAgent = null;
    }
    if (_isTheCardsRow(row)) {
      // The same row again: the pointer coming back to it. The card stays
      // where it stands, and only its buttons are read anew. A block whose
      // buttons changed under a still pointer says so elsewhere, and that
      // knows nothing of where the pointer is: see [_refreshCard].
      setState(() {
        _cardActions = row.actions;
        _cardTint = row.tint;
        _cardGround = row.ground;
        _sectionCard = row.sectionCard;
      });
      if (!_onCard) {
        _under = row;
        _closing?.cancel();
      }
      return;
    }
    _under = row;
    _closing?.cancel();
    // On the way to the card the move that brought the pointer here decides,
    // and it comes with this very event: see [_moved].
    if (_wayFrom != null) return;
    // The first card waits, a quarter of a second at first: a pointer crossing ten rows
    // on its way somewhere else would otherwise light ten cards. Once one is
    // open the next follows the pointer at once — the waiting is for opening,
    // not for reading.
    if (_showingCard) {
      _show(row);
      return;
    }
    _cardBridge?.cancel();
    _cardBridge = Timer(
      WindowValues.now(context).time(WindowNumber.cardWait),
      () => _show(row),
    );
  }

  /// A block says the buttons it handed the open card read differently now —
  /// a press set off from it, a name just copied — and the card is drawn again
  /// with them.
  ///
  /// Only drawn again: the pointer has not moved, so the row it is on, its way
  /// to the card and a close already on its way all stay as they were. Told
  /// through [_enterRow] instead, a card the pointer had just left for the
  /// centre took the row back as the one under the pointer and stayed open
  /// over nothing.
  void _refreshCard() {
    if (!mounted || !_showingCard) return;
    // Not during a build: the card's builder is told, and one marked in the
    // middle of a frame is a frame too late or an exception.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshCard());
      return;
    }
    _cardDrawn.value += 1;
  }

  /// Counts the times a block asked for its card to be drawn again: the card
  /// listens to it beside the controller. See [_refreshCard].
  final _cardDrawn = ValueNotifier<int>(0);

  /// Whether [row] is the one the open card is about.
  bool _isTheCardsRow(_Hovered row) {
    if (!_showingCard) return false;
    if (row.agent case final agent?) return _hoveredAgent?.id == agent.id;
    if (row.incident case final incident?) {
      return _hoveredIncident?.id == incident.id;
    }
    if (row.consumer case final consumer?) {
      final shown = _hoveredConsumer;
      if (shown == null) return false;
      return consumer.lead.identity == null
          ? shown.lead.identity == null && _hoveredPlace == row.place
          : shown.key == consumer.key;
    }
    if (row.hook case final hook?) return _hoveredHook == hook;
    if (row.hookFolder case final folder?) {
      return _hoveredHookFolder?.place == folder.place;
    }
    if (row.phone case final phone?) return _hoveredPhone?.key == phone.key;
    if (row.pinned case final program?) return _hoveredPinned == program;
    if (row.terminal case final id?) return _hoveredTerminal == id;
    if (row.section case final id?) return _hoveredSection == id;
    return row.repair && _hoveredRepair;
  }

  /// Opens the card on [row], or moves it there from another row.
  void _show(_Hovered row) {
    if (!mounted) return;
    // A row with nothing to say in a card opens none, and the card of the row
    // the pointer came from goes as it would over nothing: no card stands
    // empty, lights its row or holds its block's list.
    if (!_hasCard(row)) {
      _closeCard();
      return;
    }
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    final side = _list.currentContext?.findRenderObject();
    setState(() {
      _hoveredAgent = row.agent;
      _hoveredIncident = row.incident;
      _hoveredConsumer = row.consumer;
      _hoveredHook = row.hook;
      _hoveredHookFolder = row.hookFolder;
      _hoveredRepair = row.repair;
      _hoveredPhone = row.phone;
      _hoveredPinned = row.pinned;
      _hoveredTerminal = row.terminal;
      _hoveredSection = row.section;
      _sectionCard = row.sectionCard;
      _hoveredPlace = row.place;
      _cardActions = row.actions;
      _cardTint = row.tint;
      _cardGround = row.ground;
      _cardTop = null;
      _cardBoxes = const [];
      _cardWords = const [];
      if (overlay is RenderBox && side is RenderBox && side.hasSize) {
        _cardRow = _inOverlay(overlay, row.row);
        _cardSide = _inOverlay(
          overlay,
          side.localToGlobal(Offset.zero) & side.size,
        );
        final at = _pointer;
        _cardBoxes = _rowBoxes(
          row.row,
          at != null && row.row.contains(at) ? at : row.row.center,
        );
        _cardWords = switch (_cardBoxes) {
          [(final own, Offset.zero), ...] => _wordsOf(own),
          _ => const [],
        };
      }
    });
    _watchCard();
  }

  /// The boxes under [at] that hold the whole of [row] on screen, the
  /// smallest first — the row's own, where it is among them — each with
  /// where the row stands in it.
  List<(RenderBox, Offset)> _rowBoxes(Rect row, Offset at) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, at, View.of(context).viewId);
    final whole = row.deflate(0.5);
    final boxes = <(RenderBox, Offset, double)>[];
    for (final entry in result.path) {
      final box = entry.target;
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final origin = box.localToGlobal(Offset.zero);
      final rect = origin & box.size;
      if (!rect.contains(whole.topLeft) || !rect.contains(whole.bottomRight)) {
        continue;
      }
      boxes.add((box, row.topLeft - origin, rect.width * rect.height));
    }
    boxes.sort((a, b) => a.$3.compareTo(b.$3));
    return [for (final (box, at, _) in boxes) (box, at)];
  }

  /// The words the paragraphs under [root] say, in the order they are drawn.
  static List<String> _wordsOf(RenderObject root) {
    final words = <String>[];
    void visit(RenderObject next) {
      if (next is RenderParagraph) words.add(next.text.toPlainText());
      next.visitChildren(visit);
    }

    visit(root);
    return words;
  }

  /// The box under [root] standing exactly on [rect], if there is one.
  static RenderBox? _boxOn(RenderBox root, Rect rect) {
    final left = <RenderObject>[root];
    while (left.isNotEmpty) {
      final next = left.removeLast();
      if (next is RenderBox && next.hasSize && next.size == rect.size) {
        final at = next.localToGlobal(Offset.zero);
        if ((at - rect.topLeft).distanceSquared < 0.25) return next;
      }
      next.visitChildren(left.add);
    }
    return null;
  }

  /// The box under [root] as wide as [rect] that says [words], the nearest
  /// to where [rect] stood, if there is one: a row built anew, wherever it
  /// went.
  static RenderBox? _boxSaying(RenderBox root, Rect rect, List<String> words) {
    RenderBox? found;
    var far = double.infinity;
    var area = double.infinity;
    final left = <RenderObject>[root];
    while (left.isNotEmpty) {
      final next = left.removeLast();
      if (next is RenderBox &&
          next.hasSize &&
          (next.size.width - rect.width).abs() < 0.5 &&
          listEquals(_wordsOf(next), words)) {
        final at = next.localToGlobal(Offset.zero);
        final off = (at - rect.topLeft).distanceSquared;
        final its = next.size.width * next.size.height;
        // The least of boxes on one place: the row's own.
        if (off < far || (off == far && its < area)) {
          found = next;
          far = off;
          area = its;
        }
      }
      next.visitChildren(left.add);
    }
    return found;
  }

  void _watchCard() {
    if (_cardWatched) return;
    _cardWatched = true;
    // Looked at once a frame is drawn, and only then: the look schedules no
    // frame of its own.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cardWatched = false;
      _followRow();
    });
  }

  /// After each frame while the card is open: its row moved — its block
  /// moved, a row came in over it, its list ran back to a new end — and the
  /// card goes as far with it; the row went out of the sight of the lists it
  /// stands in, and the card closes, as the card of a row that went does.
  /// The card of a heavy run with the pointer on it does neither.
  void _followRow() {
    if (!mounted || !_showingCard) return;
    final boxes = _cardBoxes;
    final live = boxes.indexWhere((b) => b.$1.attached && b.$1.hasSize);
    if (live < 0) return;
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (overlay is! RenderBox) return;
    var (box, at) = boxes[live];
    if (live > 0) {
      // The row built anew — lit as the card opened on it, moved into
      // another list, its place given to another: it is found again by what
      // it says, nearest to where it stood, in the boxes it stood in; one
      // that says other words now is found where it stood, as a row read by
      // its place is (a helper too old to name a process).
      final stood = box.localToGlobal(Offset.zero) + at & _cardRow.size;
      final words = _cardWords;
      final ups = [
        for (final (up, _) in boxes.skip(live))
          if (up.attached && up.hasSize) up,
      ];
      RenderBox? again;
      var said = false;
      if (words.isNotEmpty) {
        for (final up in ups) {
          again = _boxSaying(up, stood, words);
          if (again != null) break;
        }
        said = again != null;
      }
      if (again == null) {
        for (final up in ups) {
          again = _boxOn(up, stood);
          if (again != null) break;
        }
      }
      if (again == null) {
        _cardBoxes = boxes.sublist(live);
      } else {
        box = again;
        at = said
            ? Offset.zero
            : stood.topLeft - again.localToGlobal(Offset.zero);
        _cardBoxes = [(again, at), ...boxes.skip(live)];
      }
    }
    // The row's own box tells its height as it is now: a row that lost a
    // line is measured without it.
    final size =
        at == Offset.zero &&
            (box, at) == _cardBoxes.first &&
            (box.size.width - _cardRow.width).abs() < 0.5
        ? box.size
        : _cardRow.size;
    final now = box.localToGlobal(Offset.zero) + at & size;
    // Seen through every list it scrolls in, its block's rows the last.
    var seen = now;
    for (RenderObject? up = box; up != null; up = up.parent) {
      if (up is RenderBox && up is RenderAbstractViewport && up.hasSize) {
        seen = seen.intersect(up.localToGlobal(Offset.zero) & up.size);
      }
    }
    // The card of a run stands still under the pointer: its buttons move the
    // row, and the next press has to find them where they were (task 526).
    final held =
        _onCard &&
        (LoadDeskBlock.ownsKey(_hoveredSection) ||
            QueuesBlock.ownsKey(_hoveredSection));
    if (!held && (seen.height <= 0 || seen.width <= 0)) {
      _closeCard();
      return;
    }
    final row = _inOverlay(overlay, now);
    final moved = row.top - _cardRow.top;
    if (row != _cardRow) {
      setState(() {
        _cardRow = row;
        if (_cardTop case final top? when !held) _cardTop = top + moved;
      });
    }
    _watchCard();
  }

  /// Whether [row] has a card at all. A session's card is drawn from the
  /// helper's rows, and a launch the helper has not shown yet, or a held row
  /// whose session ended, is not among them: see [_cardSession].
  bool _hasCard(_Hovered row) {
    final agent = row.agent;
    if (agent == null) return true;
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    return rows.any((session) => session.id == agent.id);
  }

  static Rect _inOverlay(RenderBox overlay, Rect global) =>
      overlay.globalToLocal(global.topLeft) & global.size;

  /// Where the card stands on screen, if it is drawn.
  Rect? get _cardRect {
    final box = _cardKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// The pointer moved over the side. On the way to the card it either keeps
  /// heading for it, and the card waits a little longer, or it does not, and
  /// the card follows it at once.
  void _moved(PointerHoverEvent event) {
    _pointer = event.position;
    final from = _wayFrom;
    if (from == null) return;
    final card = _cardRect;
    if (card != null &&
        headsForCard(from: from, to: event.position, card: card)) {
      _waitOnTheWay();
    } else {
      _follow();
    }
  }

  void _waitOnTheWay() {
    _wayTimer?.cancel();
    _wayTimer = Timer(const Duration(milliseconds: 300), _follow);
  }

  void _endWay() {
    _wayTimer?.cancel();
    _wayTimer = null;
    _wayFrom = null;
  }

  /// The pointer is no longer on its way to the card: the card goes to the row
  /// it is on, or away when it is on none.
  void _follow() {
    _endWay();
    if (!mounted || _onCard) return;
    final under = _under;
    final at = _pointer;
    // The row as it was entered, and the pointer as it was last seen: a row
    // handed over again while the pointer was elsewhere is not where it is.
    if (under != null && at != null && under.row.contains(at)) {
      if (!_isTheCardsRow(under)) _show(under);
      return;
    }
    _letGo();
  }

  /// The pointer left the side, and no row of it is under the pointer any
  /// more — whatever a row that went from under it without a word last said.
  /// Left towards the card, the way goes on and the wait decides; left any
  /// other way — off the window, or into the centre above or below the card —
  /// the card follows at once, as it does for a move off the way over the
  /// side.
  void _leftSide(PointerExitEvent event) {
    _pointer = event.position;
    _under = null;
    _pressedAgent = null;
    if (_onCard) return;
    final from = _wayFrom;
    if (from == null) {
      _closeSoon();
      return;
    }
    final card = _cardRect;
    if (card != null &&
        headsForCard(from: from, to: event.position, card: card)) {
      return;
    }
    _follow();
  }

  void _enteredCard() {
    _onCard = true;
    _endWay();
    _closing?.cancel();
    // The card stays where the pointer found it: one that slid as it grew or
    // shrank would move its buttons from under the hand.
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    final card = _cardRect;
    if (mounted && overlay is RenderBox && card != null) {
      setState(() => _cardTop = overlay.globalToLocal(card.topLeft).dy);
    }
  }

  void _leftCard() {
    _onCard = false;
    if (mounted && _cardTop != null) setState(() => _cardTop = null);
    _closeSoon();
  }

  /// Closes the card once the pointer's event is over, unless a row of this
  /// side took the pointer in it — and holds it still: a row that went from
  /// under the pointer said nothing as it went, and is not where it is.
  void _closeSoon() {
    _closing?.cancel();
    _closing = Timer(Duration.zero, () {
      _closing = null;
      final under = _under;
      final at = _pointer;
      if (under != null && at != null && under.row.contains(at)) return;
      _letGo();
    });
  }

  /// The pointer is neither on the card's row, nor on the card, nor on its way:
  /// the card closes, unless something opened from it still needs it.
  void _letGo() {
    if (!mounted || _onCard) return;
    if (_cardActions?.keepsOpen?.call() ?? false) return;
    _closeCard();
  }

  bool get _showingCard =>
      _hoveredAgent != null ||
      _hoveredIncident != null ||
      _hoveredConsumer != null ||
      _hoveredHook != null ||
      _hoveredHookFolder != null ||
      _hoveredRepair ||
      _hoveredPhone != null ||
      _hoveredPinned != null ||
      _hoveredTerminal != null ||
      _hoveredSection != null;

  /// Closes the card, wherever the pointer is: what it describes is about to
  /// go, or nothing is under the pointer any more.
  void _closeCard() {
    _cardBridge?.cancel();
    _endWay();
    _closing?.cancel();
    // The card's region goes with the card and says nothing as it goes.
    _onCard = false;
    if (!mounted || !_showingCard) return;
    setState(() {
      _cardTop = null;
      _hoveredAgent = null;
      _hoveredIncident = null;
      _hoveredConsumer = null;
      _hoveredHook = null;
      _hoveredHookFolder = null;
      _hoveredRepair = false;
      _hoveredPhone = null;
      _hoveredPinned = null;
      _hoveredTerminal = null;
      _hoveredSection = null;
      _sectionCard = null;
      _hoveredPlace = null;
      _cardActions = null;
      _cardTint = null;
      _cardGround = null;
    });
  }

  /// The session as the newest snapshot has it, so a card open across a tick
  /// shows what the panel shows rather than what it showed when it opened.
  AgentSession? get _cardSession {
    final hovered = _hoveredAgent;
    if (hovered == null) return null;
    for (final session in widget.controller.snapshot?.agentRows ?? const []) {
      if (session.id == hovered.id) return session;
    }
    // The session ended while the card was open. Nothing to say about it any
    // more, and a card left standing over a row that no longer exists is worse
    // than a card that closed itself.
    return null;
  }

  /// The terminal the card is about as the window last said it, and null
  /// once it is closed: the card closes with it.
  TerminalRow? get _cardTerminal {
    final id = _hoveredTerminal;
    if (id == null) return null;
    return widget.controller.terminalRows
        .where((row) => row.id == id)
        .firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    // Over the card as well as the blocks: the card stands in the window's
    // overlay, out of the blocks, and selects of the controller too.
    return AppScope.over(
      widget.controller,
      builder: (context) => ChartCursorScope(
        child: Scaffold(
          body: MouseRegion(
            // Where the pointer came in, too: a row it lands on without a move,
            // when a menu over it closes, is entered with the pointer there.
            onEnter: (event) => _pointer = event.position,
            onHover: _moved,
            onExit: _leftSide,
            child: OverlayPortal(
              controller: _portal,
              overlayChildBuilder: _cardBeside,
              child: Stack(key: _list, children: [_blocks(context)]),
            ),
          ),
        ),
      ),
    );
  }

  /// The card in the window's overlay, beside the side and level with its
  /// row, over whatever the centre shows.
  Widget _cardBeside(BuildContext context) {
    if (!_showingCard) return const SizedBox.shrink();
    return CustomSingleChildLayout(
      delegate: CardBesideLayout(
        row: _cardRow,
        side: _cardSide,
        on: widget.side,
        top: _cardTop,
        fitted: _hoveredSection?.startsWith(blockCardPrefix) ?? false,
      ),
      child: MouseRegion(
        key: _cardKey,
        onEnter: (_) => _enteredCard(),
        onExit: (_) => _leftCard(),
        // The blocks' word that what they handed the card reads otherwise
        // now. What the card says of the controller it selects itself: see
        // [_card].
        child: ListenableBuilder(
          listenable: _cardDrawn,
          builder: (context, _) {
            // Every card's words can be selected with the mouse and copied:
            // the owner's word of 2026-11-05, «сделай во всех карточках
            // тексты выделяемые мышкой». The buttons along the edge stay
            // out of it.
            // Copied as written: without the joiners that keep a command
            // whole as drawn (the owner's task 257).
            final card = SelectionArea(child: CopiedAsWritten(child: _card()));
            final actions = _cardActions;
            if (actions == null) return card;
            return HoverCardButtons(
              // The edge that faces the side: a card right of the left side
              // faces it with its left edge.
              atLeft: widget.side == WindowSide.left,
              // Read when the card is laid out rather than when it is built:
              // the block the buttons come from is built in the same frame,
              // and maybe after the card, from the same snapshot. Its buttons
              // are the ones it has then.
              //
              // What they read is the block's to know, not the card's: they
              // are built again for every word of the controller, as the
              // whole card used to be, and the card's own words are not.
              buttons: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) => LayoutBuilder(
                  builder: (context, _) => switch (actions.build(context)) {
                    final List<Widget> buttons when buttons.isNotEmpty =>
                      CardActions(children: buttons),
                    _ => const SizedBox.shrink(),
                  },
                ),
              ),
              child: card,
            );
          },
        ),
      ),
    );
  }

  /// The card of what the pointer rests on.
  ///
  /// Each selects of the controller what it says and is built from that
  /// alone, as the blocks are: the controller notifies on every word of the
  /// helper, and a card that listened to all of it was built again for each,
  /// whatever it said. What a block hands the card — its buttons, a section's
  /// card — reads what the block knows, and is built again for every word as
  /// before.
  Widget _card() {
    if (_hoveredAgent != null) {
      return AppSelector(
        select: (_) => _sessionCardFacts(),
        builder: (context, facts) {
          final session = facts.session;
          if (session == null) return const SizedBox.shrink();
          final rename = session.renameCommand;
          return AgentHoverCard(
            session: session,
            tint: _cardTint,
            ground: _cardGround,
            now: facts.now,
            commonRoot: facts.commonRoot,
            onTypeRename: rename != null && facts.types
                ? acted(
                    Act(OwnerAction.sessionRename, session: session),
                    () => unawaited(activateSession(session, typing: rename)),
                  )
                : null,
            link: _sessionLink,
            finished: facts.finished,
          );
        },
      );
    }
    if (_hoveredIncident case final incident?) {
      return IncidentHoverCard(incident: incident);
    }
    if (_hoveredHook != null) return const HookHoverCard();
    if (_hoveredHookFolder case final folder?) {
      return HookFolderHoverCard(
        folder: folder,
        home: Platform.environment['HOME'] ?? '',
      );
    }
    if (_hoveredRepair) {
      return AppSelector(
        select: (controller) => hookBridgeFault(controller.hooks),
        builder: (context, fault) => HookRepairHoverCard(bridgeFault: fault),
      );
    }
    if (_hoveredPhone case final phone?) {
      return AppSelector(
        select: (controller) => _phoneFacts(controller, phone),
        builder: (context, facts) => _phoneCard(phone, facts),
      );
    }
    if (_hoveredPinned case final program?) {
      return PinnedProgramHoverCard(program: program);
    }
    if (_hoveredSection != null) {
      // A block's own card, and what it reads is the block's to know: built
      // again for every word of the controller, as the buttons are.
      return ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) =>
            _sectionCard?.call(context) ?? const SizedBox.shrink(),
      );
    }
    if (_hoveredTerminal != null) {
      return AppSelector(
        // The time of the snapshot only as a tick: the card counts how long
        // its command has run by the clock of this machine, as it did when
        // every word of the helper built it again.
        select: (controller) =>
            (terminal: _cardTerminal, tick: controller.snapshot?.capturedAt),
        builder: (context, facts) => switch (facts.terminal) {
          final terminal? => TerminalHoverCard(
            terminal: terminal,
            now: DateTime.now(),
            tint: _cardTint,
          ),
          null => const SizedBox.shrink(),
        },
      );
    }
    if (_hoveredConsumer case final hovered?) {
      return AppSelector(
        select: (controller) => _consumerCardFacts(controller, hovered),
        builder: (context, facts) => ConsumerHoverCard(
          processes: facts.processes.value,
          now: facts.now,
          sessionIsGone: facts.sessionIsGone,
          sessionId: facts.sessionId,
          link: _sessionLink,
        ),
      );
    }
    return const SizedBox.shrink();
  }

  /// What the card of the session with row [id] says of the controller: the
  /// session as the newest snapshot has it ([_cardSession]), the time of that
  /// snapshot, the folder all the sessions' folders are in, whether its name
  /// can be typed into the terminal it runs in, and whether it has finished
  /// ([PanelHost.hasFinished]).
  ({
    AgentSession? session,
    DateTime? now,
    String commonRoot,
    bool types,
    bool finished,
  })
  _sessionCardFacts() {
    final controller = widget.controller;
    final session = _cardSession;
    return (
      session: session,
      now: controller.snapshot?.capturedAt,
      commonRoot: commonDirectoryRoot([
        for (final agent in controller.snapshot?.agentRows ?? const [])
          ?agent.cwd,
      ]),
      types:
          session != null &&
          (typesInConsole(session, controller.consoleTerminals) ||
              typesInTerminal(session, controller.windowTerminals)),
      finished: session != null && widget.host.hasFinished(session),
    );
  }

  /// What the card of the process under the pointer says of the controller:
  /// each of its processes as the newest snapshot has it, or as the row last
  /// saw it once it ended.
  ({
    Same<List<({TopConsumer process, bool ended})>> processes,
    DateTime? now,
    bool sessionIsGone,
    String? sessionId,
  })
  _consumerCardFacts(AppController controller, ProcessGroup hovered) => (
    processes: Same([
      for (final member in hovered.members)
        switch (_liveAgain(member)) {
          // The row is held under the pointer, so a process can end while its
          // card is open — and then the card says so rather than going quiet
          // or, worse, quietly describing whoever the machine put in its
          // place.
          final live? => (process: live, ended: false),
          null => (process: member, ended: true),
        },
    ]),
    now: controller.snapshot?.capturedAt,
    sessionIsGone: _sessionIsGone(
      _sessionOfProcess(hovered.lead)?.id ?? hovered.lead.sessionId,
    ),
    sessionId: _sessionOfProcess(hovered.lead)?.id,
  );

  /// What the card of [phone] says of the controller: the phone as the
  /// newest answer has it — by the name its row goes by, in whichever list
  /// has that name now, null once no list does — its lease and what was done
  /// to it, and for an address, the time of the snapshot.
  ///
  /// By the name rather than the kind the row had: a phone on the network
  /// that drops off is remembered under the very address it was listed by,
  /// and its row, its card with it, goes on under that name. A phone gone
  /// from every list takes its row with it, and the block closes the card
  /// after that frame ([DevicesBlock.onCloseCard]).
  _PhoneFacts _phoneFacts(AppController controller, PhoneOnRow phone) {
    // An iPhone as the newest answer has it, attached or remembered: the row
    // under the pointer follows the phone from one list to the other, and so
    // does its card.
    Object? iphone(String udid) =>
        controller.ios.devices.where((each) => each.udid == udid).firstOrNull ??
        controller.ios.remembered
            .where((each) => each.udid == udid)
            .firstOrNull;
    Object? android(String key) =>
        controller.adb.devices
            .where((each) => each.serial == key)
            .firstOrNull ??
        controller.adb.remembered
            .where((each) => each.address == key)
            .firstOrNull;
    final live = switch (phone) {
      DeviceOnRow() || AddressOnRow() => android(phone.key),
      IosDeviceOnRow(:final device) => iphone(device.udid),
      RememberedIosOnRow(:final remembered) => iphone(remembered.udid),
      SimulatorOnRow(:final simulator) =>
        controller.ios.simulators
            .where((each) => each.udid == simulator.udid)
            .firstOrNull,
      StoppedEmulatorOnRow() || LeasedOnRow() => null,
    };
    // The lease goes by the phone the newest answer has, and by the row's
    // once it has none.
    final identity = switch (live) {
      final AdbDevice device => DeviceOnRow(device).identity,
      final RememberedAdbAddress remembered => AddressOnRow(
        remembered,
      ).identity,
      _ => phone.identity,
    };
    final snapshot = controller.snapshot;
    return (
      live: live,
      lease: snapshot?.deviceLeases[identity],
      queue: snapshot?.deviceQueues[identity],
      journal: Same([
        for (final entry in snapshot?.deviceLeaseJournal ?? const [])
          if (entry.device == identity) entry,
      ]),
      now: live is RememberedAdbAddress ? snapshot?.capturedAt : null,
    );
  }

  /// The card of [phone] from what [_phoneFacts] found of it.
  Widget _phoneCard(PhoneOnRow phone, _PhoneFacts facts) {
    final lease = facts.lease;
    final waiting = facts.queue?.waiting ?? const [];
    final journal = facts.journal.value;
    final live = facts.live;
    // The phone the row went with gone from every list: its row went with it,
    // and the card closes after this frame. Nothing is drawn till then rather
    // than a word of a phone that is not there.
    const gone = SizedBox.shrink();
    switch (phone) {
      // By the name the row goes by, on the cable or the network or only
      // remembered: see [_phoneFacts].
      case DeviceOnRow() || AddressOnRow():
        return switch (live) {
          final AdbDevice device => DeviceHoverCard(
            device: device,
            lease: lease,
            waiting: waiting,
            journal: journal,
            holderLink: _sessionLink,
          ),
          final RememberedAdbAddress remembered => DeviceHoverCard.remembered(
            remembered: remembered,
            now: facts.now ?? DateTime.now().toUtc(),
            lease: lease,
            waiting: waiting,
            journal: journal,
            holderLink: _sessionLink,
          ),
          _ => gone,
        };
      case IosDeviceOnRow() || RememberedIosOnRow():
        return switch (live) {
          final IosDevice live => IosDeviceHoverCard(
            device: live,
            lease: lease,
            waiting: waiting,
            journal: journal,
            holderLink: _sessionLink,
          ),
          final RememberedIosDevice live => IosDeviceHoverCard.remembered(
            remembered: live,
            lease: lease,
            waiting: waiting,
            journal: journal,
            holderLink: _sessionLink,
          ),
          _ => gone,
        };
      // Nothing of it moves while the card is open but the lease, which is
      // looked up anew.
      case StoppedEmulatorOnRow(:final avd):
        return DeviceHoverCard.stopped(
          stoppedAvd: avd,
          lease: lease,
          waiting: waiting,
          journal: journal,
          holderLink: _sessionLink,
        );
      // As CoreSimulator lists it now, booted or shut down under the pointer.
      case SimulatorOnRow():
        return switch (live) {
          final IosSimulator simulator => IosDeviceHoverCard.simulator(
            simulator: simulator,
            lease: lease,
            waiting: waiting,
            journal: journal,
            holderLink: _sessionLink,
          ),
          _ => gone,
        };
      // The lease as the snapshot has it now, and none once it ended.
      case LeasedOnRow(:final identity, :final title, :final off):
        return LeasedDeviceHoverCard(
          device: identity,
          title: title,
          off: off && lease == null,
          lease: lease,
          waiting: waiting,
          journal: journal,
          holderLink: _sessionLink,
        );
    }
  }

  /// The way a card reaches the row of a session it names: the sign of the
  /// session's program ([_programMarkOf]) and the press of its row, as the
  /// agents block presses it. See [sessionNameSpan].
  SessionRowLink get _sessionLink =>
      (markOf: _programMarkOf, open: _openSession);

  /// The sign of the program of the session with row [id] — Claude's spark in
  /// its own colour, OpenAI's knot halfway between the card's text and its
  /// quiet words, as a bright row draws them ([VendorMark]) — and for agy,
  /// which has no sign, the sign its row wears. Null once the panel has no
  /// row for it.
  ///
  /// It stands in a card, and the card is built again only for what it
  /// selects: the mark selects what it is drawn from, the row and whether
  /// the owner muted it, and the card it stands in is built again for those.
  Widget? _programMarkOf(BuildContext context, String id) {
    final session = AppScope.select(
      context,
      (_) => _sessionRow(id)?.unmeasured,
    );
    AppScope.select(
      context,
      (controller) => controller.settings.mutedSessions.contains(id),
    );
    if (session == null) return null;
    if (!VendorMark.draws(session.vendor)) {
      return _signOf(context, id);
    }
    return VendorMark(
      session.vendor,
      color: programMarkColour(Theme.of(context), session.vendor),
    );
  }

  /// Types what the helper told the session holding [device] into that
  /// session, as the owner's prompt, and sends it: a session waiting for the
  /// owner runs no tool, so the guard's note would wait with it. The session
  /// opens as a press on its row opens it; one that is not Saqlume's, or has
  /// no row, is not asked about and keeps the guard's note alone. The owner's
  /// word of 2026-11-06: «давай просто отправлять сообщение промптом от имени
  /// пользователя». See `docs/records/2026-11-06-lease-handover-design.md`.
  ///
  /// The same note waits in the session's box for its next call: the panel
  /// takes it out first and types what came out, and puts it back when the
  /// words never reach the session (task 48 of the tracker). Nothing comes
  /// out when the session's own call took the note meanwhile: it knows, and
  /// nothing is typed.
  Future<void> _tellHolder(String device, Future<LeaseTold?> told) async {
    // The holder as the press found it: the snapshot after the answer has
    // the owner, or the next in line, there.
    final rowId = switch (_leases[device]?.holder) {
      SessionHolder(:final rowId?) => rowId,
      _ => null,
    };
    final answer = await told;
    if (answer == null || rowId == null || !mounted) return;
    final controller = widget.controller;
    // The note is for the process the helper names: its row, not another
    // row of the same conversation (the fifth review of task 179).
    final process = answer.to?.process;
    final session = process == null
        ? controller.agentRows.where((row) => row.id == rowId).firstOrNull
        : controller.agentRows
              .where((row) => process.isRow(row.pid, row.startedAt))
              .firstOrNull;
    // One asleep never took the phone: it is not brought back to hear that
    // it is gone, and reads the note when it wakes (task 480).
    if (session == null || session.unloaded != null) return;
    var typing = answer.notice;
    void Function()? onDropped;
    if (answer.to case (:final vendor, :final sessionId, :final process)) {
      final taken = await controller.takeLeaseNotice(
        device,
        vendor: vendor,
        sessionId: sessionId,
        process: process,
      );
      if (taken == null) return;
      void back() => unawaited(
        controller.takeLeaseNotice(
          device,
          vendor: vendor,
          sessionId: sessionId,
          process: process,
          back: taken,
        ),
      );
      if (!mounted) return back();
      typing = taken;
      onDropped = back;
    }
    await openSession(
      widget.host,
      session,
      consoleTerminals: controller.consoleTerminals,
      windowTerminals: controller.windowTerminals,
      typing: typing,
      send: true,
      onDropped: onDropped,
    );
  }

  /// The phones held, by the phone's own name, as the newest snapshot says.
  Map<String, DeviceLease> get _leases =>
      widget.controller.snapshot?.deviceLeases ?? const {};

  /// The lines for the devices that are not there, by the same name.
  Map<String, DeviceQueue> get _deviceQueues =>
      widget.controller.snapshot?.deviceQueues ?? const {};

  /// Whether the session that claimed a process is still one of the sessions on
  /// screen. The helper is not asked: the panel holds both lists, and the one
  /// about sessions answers this about the other.
  ///
  /// A session that has ended counts as gone even while its row is still there
  /// — the row says so itself, and the card would otherwise send the owner to a
  /// window with nothing in it.
  bool _sessionIsGone(String? sessionId) {
    if (sessionId == null) return false;
    for (final agent in widget.controller.snapshot?.agents ?? const []) {
      if (agent.id == sessionId) return agent.state == AgentSessionState.ended;
    }
    return true;
  }

  /// The process as the newest snapshot has it, found by the pair that names it
  /// — the same rule the session's card follows with its `id`. Nothing when the
  /// machine no longer has it.
  TopConsumer? _liveAgain(TopConsumer hovered) {
    final consumers = widget.controller.topConsumers;
    final identity = hovered.identity;
    if (identity == null) {
      // Nothing to look for: a helper too old to say which process a row is.
      // The block is then holding its list by position, so the position is
      // where the row on the screen comes from too, and reading it here keeps
      // the card saying what the row says.
      final place = _hoveredPlace;
      return place != null && place < consumers.length
          ? consumers[place]
          : hovered;
    }
    for (final consumer in consumers) {
      if (consumer.identity == identity) return consumer;
    }
    return null;
  }

  /// What the owner has folded away, as the newest settings have it.
  ///
  /// Names this build cannot place are left where they are: a fold made in a
  /// later panel is not this one's to draw or to forget.
  Set<PanelFold> get _folded {
    final names = widget.controller.settings.compactFolded.toSet();
    return {
      for (final fold in PanelFold.values)
        if (names.contains(fold.id)) fold,
    };
  }

  /// The fold, sent and forgotten: the panel draws it from the press on, and
  /// a refusal takes it back. The owner's word of 2026-10-30, «сразу делать
  /// то, что ожидаем. и только потом подтверждать (или отвергать)». See
  /// [AppController.setPanelFold].
  void _foldNamed(String name, {required bool folded}) {
    unawaited(widget.controller.setPanelFold(name, folded: folded));
  }

  /// The agents block turned to the other view: one fold stands for it.
  Future<void> _showAgents(AgentsView view) async {
    final to = view == AgentsView.watched;
    if (_folded.contains(PanelFold.agentsNotWatched) == to) return;
    await widget.controller.setPanelFold(
      PanelFold.agentsNotWatched.id,
      folded: to,
    );
  }

  /// The pin, sent and forgotten: the list wears it and moves the row from
  /// the press on, and a refusal takes it back. The owner's word of
  /// 2026-10-30, «сразу делать то, что ожидаем. и только потом подтверждать
  /// (или отвергать)». See [AppController.setProcessPin].
  void _setPin(String programName, {required bool pinned}) {
    unawaited(widget.controller.setProcessPin(programName, pinned: pinned));
  }

  /// The same two-step conversation a session gets, about one process. The card
  /// goes first: what it describes is about to stop existing.
  void _stopProcess(List<TopConsumer> processes) {
    _closeCard();
    unawaited(runProcessesStopFlow(context, widget.controller, processes));
  }

  /// Pauses a run of the load desk or lets it go on (task 152): nothing is
  /// lost by either, so neither asks.
  void _pauseLoadRun(String token, {required bool paused}) =>
      unawaited(widget.controller.pauseLoadRun(token, paused: paused));

  /// Moves a waiting run of the load desk one up or down (task 526).
  void _moveLoadRun(String token, {required bool up}) =>
      unawaited(widget.controller.moveLoadRun(token, up: up));

  /// Stops a run of the load desk, or kills one stopping already, once the
  /// owner says so: the card goes first, as a process's does, so the
  /// question is not drawn under it.
  Future<void> _stopLoadRun(LoadRun run, {required bool kill}) async {
    _closeCard();
    final words = AppLocalizations.of(context)!;
    final desk = widget.controller.loadDesk;
    final row = switch (run.session) {
      final id? => _sessionRow(id),
      null => null,
    };
    final agreed = await askLoadStop(
      context,
      run: run,
      who: switch ((run.routine, row)) {
        (final routine?, _) => '@${routine.key}',
        (_, final row?) => panelLabel(row),
        _ => run.sessionName ?? words.loadRunUnknownSession,
      },
      places: desk?.places ?? 1,
      kill: kill,
      now: clock.now(),
    );
    if (!agreed || !mounted) return;
    await widget.controller.stopLoadRun(run.token, kill: kill);
  }

  /// The same for a command of a project's queue (task 544).
  Future<void> _stopQueued(
    ProjectQueue queue,
    LoadRun run, {
    required bool kill,
  }) async {
    _closeCard();
    final words = AppLocalizations.of(context)!;
    final row = switch (run.session) {
      final id? => _sessionRow(id),
      null => null,
    };
    final agreed = await askLoadStop(
      context,
      run: run,
      who: switch (row) {
        final row? => panelLabel(row),
        null when run.foreign => words.queueForeignSession,
        null => run.sessionName ?? words.queueTerminal,
      },
      places: queue.desk.places,
      kill: kill,
      now: clock.now(),
      ofQueue: true,
    );
    if (!agreed || !mounted) return;
    await widget.controller.queuePresses(queue).stop(run.token, kill: kill);
  }

  /// The runs the load block may have a row for, by their tokens: of the
  /// heavy runs' desk and of the projects' queues.
  Map<String, LoadBlockRun> get _loadRuns {
    void add(
      Map<String, LoadBlockRun> runs,
      LoadDesk? desk,
      ProjectQueue? queue,
    ) {
      for (final run in <LoadRun>[
        ...?desk?.holders,
        ...?desk?.standing,
        ...?desk?.waiting,
      ]) {
        runs[run.token] = (run: run, queue: queue);
      }
    }

    final runs = <String, LoadBlockRun>{};
    add(runs, widget.controller.loadDesk, null);
    for (final queue in [...?widget.controller.projectQueues]) {
      add(runs, queue.desk, queue);
    }
    return runs;
  }

  /// What a session has going now, past the queue too; not a run that waits
  /// or stands. Which device a run is on nothing says.
  List<String> _runsGoing(String session) => [
    for (final LoadBlockRun(:run) in _loadRuns.values)
      if (run case LoadHolder(pausing: false, session: final of?, :final label)
          when of == session)
        label,
    for (final run in [
      ...?widget.controller.loadDesk?.outside.whereType<LoadSessionRun>(),
    ])
      if (run.session == session) run.command.join(' '),
  ];

  bool _loadRunUnderWay(LoadBlockRun run) => switch (run.queue) {
    final queue? =>
      widget.controller.queuePresses(queue).underWay(run.run.token),
    null => widget.controller.loadPressUnderWay(run.run.token),
  };

  LoadContext get _loadSources => LoadContext(
    sessions: _sessionRows(),
    leases: _leases,
    terminals: widget.controller.terminalRows,
    terminalTtys: widget.controller.terminalTtys,
    commands: widget.controller.runs?.sessionsByPid ?? const {},
  );

  /// Stops the processes of a row of the load block, called [name] in the
  /// question, as the block of processes stops its own.
  void _stopLoadGroup(LoadRow row, String name) {
    final group = row.group;
    if (group == null) return;
    _closeCard();
    List<TopConsumer> processesOf(MachineLoadGroup group) => [
      for (final process in group.processes)
        TopConsumer(
          programName: name,
          cpuCores: group.cores,
          origin: ProcessOrigin.owner,
          pid: process.pid,
          startedAt: process.startedAt,
        ),
    ];
    unawaited(
      runProcessesStopFlow(
        context,
        widget.controller,
        processesOf(group),
        row: () => [
          for (final now
              in widget.controller.snapshot?.machineLoad?.groups ??
                  const <MachineLoadGroup>[])
            if (now.key == group.key) ...processesOf(now),
        ],
        claim: row.key,
      ),
    );
  }

  /// Stops the command of a routine's run once the owner says so.
  Future<void> _stopRoutineLoad(LoadRow row, String title) async {
    final group = row.group;
    final project = group?.project;
    final run = group?.run;
    if (project == null || run == null) return;
    _closeCard();
    final agreed = await askRoutineRunStop(context, title: title);
    if (!agreed || !mounted) return;
    widget.controller.nameLoadRow(row.key, title);
    await widget.controller.stopRoutineRun(
      project: project,
      run: run,
      row: row.key,
    );
  }

  /// Turns the simulator or the emulator of a row of the load block off once
  /// the owner says so, and tells the session it was taken from.
  Future<void> _shutDownDevice(LoadRow row, String name) async {
    final device = row.group?.device;
    if (device == null) return;
    _closeCard();
    final controller = widget.controller;
    final agreed = await askDeviceShutDown(
      context,
      controller,
      device: device,
      name: name,
      runsOf: _runsGoing,
      isOn: () =>
          controller.snapshot?.machineLoad?.groups.any(
            (group) => group.device == device,
          ) ??
          false,
    );
    if (agreed == null || !mounted) return;
    controller.nameLoadRow(row.key, name);
    await _tellHolder(
      device,
      controller.shutDownDevice(device, row: row.key, lease: agreed.lease),
    );
  }

  Widget _machineLoadBlock() {
    final controller = widget.controller;
    void onDevice(
      LoadRow row,
      String name,
      Future<LeaseTold?> Function(String device) press,
    ) {
      final device = row.group?.device;
      if (device == null) return;
      controller.nameLoadRow(row.key, name);
      unawaited(_tellHolder(device, press(device)));
    }

    return MachineLoadBlock(
      load: controller.snapshot?.machineLoad,
      sources: _loadSources,
      memory: controller.loadMemory,
      monitored: controller.settings.monitoringEnabled,
      desk: controller.loadDesk,
      runs: _loadRuns,
      bypassing: {
        for (final run in [
          ...?controller.loadDesk?.outside.whereType<LoadSessionRun>(),
        ])
          run.runKey: run,
      },
      shutdowns: controller.snapshot?.deviceShutdowns ?? const {},
      problems: controller.loadRowProblems,
      holdUnderWay: controller.loadPressUnderWay(loadDeskHoldKey),
      runUnderWay: _loadRunUnderWay,
      deviceUnderWay: controller.leasePressUnderWay,
      isStopping: controller.isLoadStopping,
      link: _sessionLink,
      presses: MachineLoadPresses(
        onHold: (held) => unawaited(controller.setLoadHold(held)),
        onStopSession: stopSession,
        onPauseRun: (run, {required paused}) =>
            _pauseLoadRun(run.run.token, paused: paused),
        onStopRun: (run, {required kill}) => unawaited(switch (run.queue) {
          final queue? => _stopQueued(queue, run.run, kill: kill),
          null => _stopLoadRun(run.run, kill: kill),
        }),
        onStopPrograms: _stopLoadGroup,
        onStopRoutine: _stopRoutineLoad,
        onShutDown: _shutDownDevice,
        onDrop: (row, name) {
          final device = row.group?.device;
          if (device == null) return;
          controller.nameLoadRow(row.key, name);
          unawaited(controller.dropDeviceLease(device, row: row.key));
        },
        onSeize: (row, name) => onDevice(
          row,
          name,
          (device) => controller.seizeDeviceLease(device, row: row.key),
        ),
        onHandOver: (row, name, to) => onDevice(
          row,
          name,
          (device) =>
              controller.handOverDeviceLease(device, row: row.key, to: to),
        ),
        onShowTerminal: widget.host.showTerminal,
        onDismissProblem: controller.dismissAdbProblem,
      ),
      onHover: _hoverSection,
      cardFor: _hoveredSection,
      onCardChanged: _refreshCard,
      onCloseCard: _closeCard,
    );
  }

  /// Takes a project's queue away once the owner says so.
  Future<void> _removeQueue(ProjectQueue queue) async {
    _closeCard();
    final agreed = await askQueueRemove(
      context,
      name: queue.name,
      landings: queue.landing != null,
    );
    if (!agreed || !mounted) return;
    await widget.controller.removeQueue(queue);
  }

  /// Has a queue of another program shown no more once the owner says so.
  Future<void> _removeOutside(String name) async {
    _closeCard();
    final agreed = await askQueueRemove(context, name: name, outside: true);
    if (!agreed || !mounted) return;
    await widget.controller.removeOutsideQueue(name);
  }

  /// The side's blocks under a scope of the controller, each built again
  /// only when what it is built from changes ([_dependsOn]).
  ///
  /// Here, around them, only what the side as a whole shows: whether the
  /// helper has said anything, and whether it has gone quiet. The controller
  /// notifies on every word of the helper, and this used to build every
  /// block of the side again for each of them — the processor's reading of
  /// a second ago rebuilt the phones.
  Widget _blocks(BuildContext context) => AppSelector(
    select: (controller) => (
      waiting: controller.snapshot == null,
      heldOff: controller.helperHeldOff,
      unread: controller.registrationUnread,
      stale: controller.isStale,
      silence: controller.helperSilence,
      // For the strip of the silence alone: it is new in every snapshot, and
      // selected always it built the whole side again for each (#615).
      heard: controller.helperSilence == null
          ? null
          : controller.helperLastHeard,
      connected: controller.isConnected,
      // The block that stands only while there is something in it: see
      // [_shows].
      devices: controller.deviceQueuesShown,
      outside: controller.outsideQueuesShown,
      // Whether a tall block has their room to take: see [_offersTall].
      queues: _projectHasQueues(),
    ),
    builder: (context, side) {
      _hasQueues = _projectHasQueues();
      final arranged = [
        for (final kind in widget.blocks)
          if (!_comesAndGoes(kind) || _shows(kind)) kind,
      ];
      _forgetHiddenCard();
      Widget list(Widget? copy) => _blockList(context, arranged, copy, (kind) {
        return BlockFit(
          key: ValueKey(('fit', kind)),
          slot: _fit(kind),
          child: AppSelector(
            key: ValueKey(('depends', kind)),
            select: (controller) => Same(_dependsOn(kind, controller)),
            builder: (context, _) => _openBlock(kind),
          ),
        );
      });
      // Two different silences, and the panel used to keep both of them.
      // Nothing received yet is not «no agents» — see [PanelIsWaiting]. And
      // rows that stopped being refreshed look exactly like rows that are
      // being refreshed and never change, which is how a helper that had
      // died read as a panel that had frozen (2026-09-09). The dimming is
      // the whole of what says so here; the age is the notice over the
      // page in the centre.
      final silence = side.silence;
      final heard = side.heard;
      // Over the rows, not over the dimming: the strip is the one thing in
      // the panel that is current. The rows keep their place — and their
      // scroll — as it comes and goes.
      return Column(
        children: [
          if (silence != null && heard != null)
            HelperSilenceStrip(
              silence: silence,
              lastHeard: heard,
              connected: side.connected,
            ),
          Expanded(
            child: PanelIsWaiting(
              waiting: side.waiting,
              heldOff: side.heldOff,
              unread: side.unread,
              // Source Control and Tracker are about the project of the
              // console in the centre — the Queues are not, with the machine's
              // under the project's — and their blocks leave its name to
              // the console, as the Project's panel beside it did: see
              // [BlockNamesProject].
              child: BlockTab(
                tab: widget.tab,
                child: BlockNamesProject(
                  names:
                      widget.tab != PanelTab.source &&
                      widget.tab != PanelTab.tracker &&
                      widget.tab != PanelTab.routines &&
                      widget.tab != PanelTab.explorer,
                  child: Opacity(
                    opacity: side.stale ? _staleOpacity : 1,
                    child: switch (widget.carry) {
                      final carry? => BlockEndDrop(carry: carry, builder: list),
                      null => list(null),
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  /// Whether the block of [kind] is drawn as its heading alone: with a tall
  /// block on the side, every other one, and as the owner left it otherwise.
  bool _drawnFolded(CompactBlockKind kind) => switch (_tall) {
    null => blockLeftFolded(widget.controller, widget.sources?.window, kind),
    final tall => tall != kind,
  };

  /// The block that has the whole height of the side, but for the headings
  /// of the others: the one the layout names, while it stands here with
  /// something to show and beside another. The name stays otherwise: the
  /// main checkout's files, gone while the session works there, come back
  /// tall.
  CompactBlockKind? get _tall {
    final kind = widget.sources?.window.layout.tallOn(widget.tab);
    return kind != null &&
            widget.blocks.contains(kind) &&
            _shows(kind) &&
            _offersTall
        ? kind
        : null;
  }

  /// Whether a block of the side may be made tall: there is another whose
  /// room it would take, the queues of the project among them. The agents are
  /// none: they take what they need as before.
  bool get _offersTall =>
      widget.sources != null &&
      widget.blocks.where((kind) => _folds(kind) && _shows(kind)).length +
              (_hasQueues ? 1 : 0) >
          1;

  /// Whether the console's project has a queue, and the side shows them.
  bool _projectHasQueues() {
    final shown = widget.sources?.shown;
    if (shown == null || !widget.blocks.contains(CompactBlockKind.queues)) {
      return false;
    }
    final project = shown.queueProject;
    return widget.controller.projectQueues?.any(
          (queue) => queue.project == project,
        ) ??
        false;
  }

  late bool _hasQueues = _projectHasQueues();

  /// What says that another console's project is shown; the queues themselves
  /// come with the controller, which [_blocks] asks.
  Listenable? _projectTold;

  void _listenForProject() {
    _projectTold?.removeListener(_followProject);
    _projectTold = widget.blocks.contains(CompactBlockKind.queues)
        ? widget.sources?.shown
        : null;
    _projectTold?.addListener(_followProject);
  }

  void _followProject() {
    if (!mounted || _projectHasQueues() == _hasQueues) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _followProject());
      return;
    }
    setState(() {});
  }

  /// Whether the block of [kind] draws anything here: the main checkout's
  /// files are none while the session works in that checkout itself, and the
  /// device queues while nobody holds a device — the owner's «Только когда ими
  /// пользуются» (task 547). The runs stand always and say that there are none.
  bool _shows(CompactBlockKind kind) => switch (kind) {
    CompactBlockKind.mainFiles => _mainBeside,
    CompactBlockKind.deviceQueues => widget.controller.deviceQueuesShown,
    CompactBlockKind.outsideQueues => widget.controller.outsideQueuesShown,
    _ => true,
  };

  /// Whether the block of [kind] is left out of the side whole, heading and
  /// all, while it has nothing to show ([_shows]). The main checkout's files
  /// draw nothing themselves instead: they are asked for as they stand there.
  static bool _comesAndGoes(CompactBlockKind kind) =>
      kind == CompactBlockKind.deviceQueues ||
      kind == CompactBlockKind.outsideQueues;

  /// Whether [section] is the card of a row or of the heading of a block left
  /// out now ([_comesAndGoes]).
  bool _ofHiddenBlock(String? section) =>
      section != null &&
      widget.blocks.any(
        (kind) =>
            _comesAndGoes(kind) &&
            !_shows(kind) &&
            (section == '$blockCardPrefix${kind.name}' ||
                switch (kind) {
                  CompactBlockKind.outsideQueues => OutsideQueuesBlock.ownsKey(
                    section,
                  ),
                  _ => DeviceQueuesBlock.ownsKey(section),
                }),
      );

  /// Closes the card of a block that has just gone from the side, and the one
  /// about to open: the block is not there to close it, and a row that leaves
  /// the tree tells the pointer nothing. After the frame: the close is a
  /// `setState`.
  void _forgetHiddenCard() {
    if (!_ofHiddenBlock(_hoveredSection) && !_ofHiddenBlock(_under?.section)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_ofHiddenBlock(_under?.section)) {
        _under = null;
        _cardBridge?.cancel();
      }
      if (_ofHiddenBlock(_hoveredSection)) _closeCard();
    });
  }

  /// What a tab with none of its blocks in sight says: how one comes back when
  /// every block was carried away, and otherwise what will stand here.
  String _emptyTab(AppLocalizations words) =>
      widget.blocks.contains(CompactBlockKind.deviceQueues)
      ? words.tabQueuesIdleDevices
      : words.compactTabEmpty;

  /// Whether the watch of the console's checkout knows a main checkout
  /// beside it ([GitWatch.mainBeside]); yes without a watch to ask.
  bool _mainBeside = true;

  /// What says that the console's checkout may have changed: the watch
  /// itself tells nobody of a new folder.
  Listenable? _checkoutTold;

  void _listenForCheckout() {
    _checkoutTold?.removeListener(_followMainBeside);
    final sources = widget.sources;
    _checkoutTold =
        sources == null || !widget.blocks.contains(CompactBlockKind.mainFiles)
        ? null
        : Listenable.merge([sources.shown, sources.git, widget.controller]);
    _checkoutTold?.addListener(_followMainBeside);
    _mainBeside = _readMainBeside();
  }

  /// Follows the console's checkout as the blocks do, and asks.
  bool _readMainBeside() {
    final sources = widget.sources;
    final git = sources?.git;
    if (sources == null || git == null) return true;
    git.follow(
      gitFolderOf(
        sources.shown,
        widget.controller.agentRows,
        Platform.environment['HOME'] ?? '',
      ),
    );
    return git.mainBeside != null;
  }

  void _followMainBeside() {
    if (!mounted || _readMainBeside() == _mainBeside) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _followMainBeside());
      return;
    }
    setState(() => _mainBeside = !_mainBeside);
  }

  /// The block that is the head of the Agents side: the agents. A block
  /// carried onto them stands under them. The incidents stood over them
  /// until the owner sent them to Health, 2026-11-11: «происшествия из
  /// панели агентов перенеси отдельным блоком в Здоровье».
  static bool _standsFirst(CompactBlockKind kind) =>
      kind == CompactBlockKind.agents;

  /// The block under all the others of its tab: the queues of the project
  /// ([lastInTab]). A block carried onto them stands over them.
  static bool _standsLast(CompactBlockKind kind) => kind == lastInTab;

  /// The blocks of the side, in its height ([SideFit]), and [copy] of a
  /// block carried at its end, where it would go put down below the last.
  ///
  /// With [CompactPanel.carry], every block takes a block carried onto it, and
  /// the agents take one first under them, the project's queues one last over
  /// them, where [copy] stands too.
  Widget _blockList(
    BuildContext context,
    List<CompactBlockKind> arranged,
    Widget? copy,
    Widget Function(CompactBlockKind kind) open,
  ) {
    final words = AppLocalizations.of(context)!;
    final carry = widget.carry;
    final head = [
      for (final kind in arranged)
        if (_standsFirst(kind)) kind,
    ];
    final movable = [
      for (final kind in arranged)
        if (!_standsFirst(kind) && !_standsLast(kind)) kind,
    ];
    final last = [
      for (final kind in arranged)
        if (_standsLast(kind)) kind,
    ];
    final measure = WindowMeasure.of(context);
    final edge = math.max(0.0, blockSideAir - blockGroundAir(measure));
    return SideFit(
      slots: [
        for (final kind
            in carry == null ? arranged : [...head, ...movable, ...last])
          _fit(kind),
      ],
      // The head and two rows at least: the owner's word of 2026-11-09.
      floorRows: 2 * oneRowHeight(measure),
      // Over a first block on its ground and under the last, as much as
      // beside them, its own air counted in: the owner's word of
      // 2026-11-29, «сделай сверху и снизу отступ такой же, как с боков».
      // Six before, as between two blocks; six more under the last, the
      // room a scrolling side ended in. None over the agents, which stand
      // on their own air: «у первого блока в панели излишне большой отступ
      // сверху» (2026-11-09).
      top: arranged.isEmpty || blockIsPinned(arranged.first) ? 0 : edge,
      bottom: edge,
      children: [
        // Without carrying, in the order given: a case may stand the agents
        // anywhere.
        if (carry == null)
          for (final kind in arranged) open(kind)
        else if (head.isNotEmpty)
          BlockDrop(
            key: const ValueKey('block-drop-top'),
            carry: carry,
            kind: null,
            landing: (beside: movable.firstOrNull, before: true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [for (final kind in head) open(kind)],
            ),
          ),
        if (carry != null)
          for (final kind in movable)
            BlockDrop(
              key: ValueKey('block-drop-${kind.name}'),
              carry: carry,
              kind: kind,
              child: open(kind),
            ),
        ?copy,
        if (carry != null)
          for (final kind in last)
            BlockDrop(
              key: ValueKey('block-drop-${kind.name}'),
              carry: carry,
              kind: kind,
              landing: (beside: movable.lastOrNull, before: false),
              copyOver: true,
              child: open(kind),
            ),
        // A tab every block was carried away from would read as broken. The
        // sentence says how one comes back; the Window card it once led to
        // went with the tabs, and no other page puts a block anywhere.
        if (arranged.isEmpty)
          Padding(
            key: const ValueKey('tab-empty'),
            padding: const EdgeInsets.fromLTRB(
              panelSidePadding,
              10,
              panelSidePadding,
              10,
            ),
            child: Text(
              _emptyTab(words),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  /// The session whose row was pressed while the pointer still rests on it.
  /// See [_pressSession].
  String? _pressedAgent;

  /// A press on a session's row. What it opens is where the owner looks next,
  /// and the card would stand over it: the card goes, and stays away while
  /// the pointer rests on the row it pressed. Leaving that row lets it open
  /// as before.
  ///
  /// Pressed again while the pointer still rests on it, the row brings the
  /// card back instead: the session is in front already. See [_showCardOn].
  void _pressSession(AgentSession session) {
    if (_pressedAgent == session.id && _showCardOn(session)) return;
    _pressedAgent = session.id;
    _closeCard();
    unawaited(activateSession(session));
  }

  /// Opens the card on the row of [session] the pointer rests on, and says
  /// whether it did: a press with no pointer over the row has no row to open
  /// it beside. The owner's word of 2026-10-21, «кнопка на активной сессии
  /// - вызов карточки, если она закрыта», and then «зачем кнопка? просто
  /// нажатие на ряд».
  bool _showCardOn(AgentSession session) {
    final row = _under;
    if (row == null || row.agent?.id != session.id) return false;
    _pressedAgent = null;
    _show(row);
    return true;
  }

  /// The sign the row of the session [id] wears, as the agents block draws it
  /// ([sessionMark]); null once the panel has no row for it.
  Widget? _signOf(BuildContext context, String id) {
    final session = _sessionRow(id);
    if (session == null) return null;
    final theme = Theme.of(context);
    final muted = widget.controller.settings.mutedSessions.toSet();
    final still = quietIn(
      theme,
      theme.textTheme.bodySmall,
      null,
      further: true,
    )?.color;
    return sessionMark(
          session,
          theme,
          isMuted: muted.contains(id),
          unseen: isCalling(session, muted: muted),
          still: still,
          mutedAccent: quietIn(theme, theme.textTheme.bodySmall, null)?.color,
        ) ??
        AgentMark(AgentSign.cup, color: still);
  }

  /// Brings up what the row of the session [id] brings up when pressed.
  void _openSession(String id) {
    if (_sessionRow(id) case final session?) {
      unawaited(activateSession(session));
    }
  }

  /// The rows of sessions the agents block shows: the helper's, or before
  /// it says anything Claude Code's own list.
  List<AgentSession> _sessionRows() {
    final rows = widget.controller.agentRows;
    return rows.isNotEmpty ? rows : widget.controller.fallbackRows;
  }

  AgentSession? _sessionRow(String id) =>
      _sessionRows().where((session) => session.id == id).firstOrNull;

  /// The row of the session [process] is of: the one with the id it carries,
  /// or, once that one has left the panel, the one row that goes by the name
  /// it carries.
  ///
  /// The helper files a process under the session whose tree it came out of
  /// and keeps it there after that session's process is gone, while the
  /// conversation can go on in a new one under the same name: Claude Code's
  /// session sent to the background is a new process, and a new id. The
  /// owner saw `saqlume-devices` without its sign on 2026-11-06, «у
  /// saqlume-devices в процессах почему-то нет значка. хотя это claude»: its
  /// shell carried the id of the claude that had left. Two rows of one name
  /// do not say which is meant, and then there is none.
  AgentSession? _sessionOfProcess(TopConsumer process) {
    final id = process.sessionId;
    if (id == null) return null;
    final rows = _sessionRows();
    if (rows.where((session) => session.id == id).firstOrNull
        case final session?) {
      return session;
    }
    final name = process.sessionName;
    if (name == null) return null;
    final named = rows.where((session) => panelLabel(session) == name);
    return named.length == 1 ? named.single : null;
  }

  /// The bin on a terminal's row: one that has run nothing and runs nothing
  /// goes at once; of any other the owner is asked first, as its output
  /// goes with it, and what its shell runs.
  Future<void> _closeTerminal(String id) async {
    final programs = await widget.host
        .busyCommandsOfTerminal(id)
        .onError((_, _) => const <String>[]);
    if (programs.isNotEmpty || widget.host.terminalKeepsOutput(id)) {
      if (!mounted) return;
      final name =
          widget.controller.terminalRows
              .where((row) => row.id == id)
              .firstOrNull
              ?.name ??
          id;
      final close = await confirmCloseTerminal(
        context,
        name: name,
        pairs: programs.isEmpty
            ? const []
            : busyPairs([(agent: name, programs: programs)]),
      );
      if (!close || !mounted) return;
    }
    widget.host.closeTerminal(id);
  }

  /// [build] again each time the window's trackers change; once with none.
  Widget _followingTrackers(WidgetBuilder build) =>
      switch (widget.sources?.tracker) {
        final tracker? => ListenableBuilder(
          listenable: tracker,
          builder: (context, _) => build(context),
        ),
        null => Builder(builder: build),
      };

  /// The folder [folder] whole, as the snapshot writes it with `~`.
  static String? _wholeFolder(String folder) =>
      absoluteFolder(folder, home: Platform.environment['HOME'] ?? '');

  /// Who keeps the repository in [folder] on the web, by its `origin`
  /// (task 41).
  RepoHost? _repoHostOf(String folder) => switch (_wholeFolder(folder)) {
    final path? => _repoPages.of(path)?.host,
    null => null,
  };

  final _repoPages = RepoPages();

  /// Whether the window's trackers know one in [folder] (task 41).
  bool _keepsTracker(String folder) =>
      switch ((widget.sources?.tracker, _wholeFolder(folder))) {
        (final tracker?, final path?) => tracker.hasFolder(path),
        _ => false,
      };

  /// Every chart row the owner turned on, in one block — his word of
  /// 2026-09-22. The rows are its contents: they are arranged in their own card
  /// of the settings, and the block is what he moves and hides.
  ///
  /// One size and no control on the heading, by his word of 2026-11-06: the
  /// smallest look, with every chart as tall as the processor's. See
  /// [PanelChartSize].
  Widget _chartsBlock(HostSeries series, List<Incident> incidents) {
    final words = AppLocalizations.of(context)!;
    final rows = widget.chartRows.where((row) => row.shown).toList();
    if (rows.isEmpty) {
      // Every row turned off, with the block left standing: his own doing, and
      // said in words rather than shown as a heading over nothing.
      return CompactBlock(
        title: words.blockCharts,
        empty: words.compactNoChartRows,
        rows: const [],
      );
    }
    return CompactBlock.body(
      title: words.blockCharts,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final row in rows)
            _chartRow(row.id, row.charts!, series, incidents),
        ],
      ),
    );
  }

  Widget _chartRow(
    String id,
    CompactChartChoice choice,
    HostSeries series,
    List<Incident> incidents,
  ) {
    final left = PanelChartKind.shownNamed(choice.left);
    final right = PanelChartKind.shownNamed(choice.right);
    final kind = CompactBlockKind.values.byName(id);
    if (left == null && right == null) {
      return SizedBox(
        key: ValueKey(kind),
        child: SizedBox(
          key: Key('empty-$id'),
          height: PanelChartSize.compact.emptySlotHeight,
        ),
      );
    }
    if (left != null && left == right) {
      return KeyedSubtree(
        key: ValueKey(kind),
        child: _openChart(
          left,
          series,
          incidents,
          const EdgeInsets.symmetric(vertical: _chartGap),
        ),
      );
    }
    return Row(
      key: ValueKey(kind),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, chart) in [left, right].indexed)
          Expanded(
            child: chart == null
                ? const SizedBox.shrink()
                : _openChart(
                    chart,
                    series,
                    incidents,
                    EdgeInsets.fromLTRB(
                      index == 0 ? 0 : 4,
                      _chartGap,
                      index == 0 ? 4 : 0,
                      _chartGap,
                    ),
                  ),
          ),
      ],
    );
  }

  Widget _openChart(
    PanelChartKind kind,
    HostSeries series,
    List<Incident> incidents,
    EdgeInsets chartPadding,
  ) => _Opens(
    key: ValueKey(kind),
    id: kind.name,
    section: DashboardSection.overview,
    anchor: kind.anchor,
    host: widget.host,
    child: switch (kind) {
      PanelChartKind.processor => ProcessorBlock(
        padding: chartPadding,
        series: series,
        now: widget.controller.chartNow,
        reading: widget.controller.chartReading,
        bands: widget.controller.loadBands,
      ),
      PanelChartKind.memory => MemoryBlock(
        padding: chartPadding,
        series: series,
        now: widget.controller.chartNow,
        reading: widget.controller.chartReading,
        memoryTotalBytes: widget.controller.chartMemoryTotalBytes,
      ),
      PanelChartKind.thermal ||
      PanelChartKind.lid ||
      PanelChartKind.network ||
      PanelChartKind.swap => MachineStateBlock(
        padding: chartPadding,
        kind: switch (kind) {
          PanelChartKind.thermal => MachineChartKind.thermal,
          PanelChartKind.lid => MachineChartKind.lid,
          PanelChartKind.network => MachineChartKind.network,
          _ => MachineChartKind.swap,
        },
        series: series,
        now: widget.controller.chartNow,
        reading: widget.controller.chartReading,
        incidents: incidents,
      ),
    },
  );

  /// The block of [kind], built from the controller as it is now. Built
  /// again when [_dependsOn] of it changes, and with the rest of the side.
  Widget _openBlock(CompactBlockKind kind) {
    final snapshot = widget.controller.snapshot;
    final block = switch (kind) {
      // The hour, not the centre's day: these are read at a glance. Read once
      // for the block, not once per chart: each reading folds the series
      // anew.
      CompactBlockKind.charts => _chartsBlock(
        widget.controller.glanceSeries,
        widget.controller.glanceIncidents,
      ),
      // Before the helper has said anything at all, Claude Code's own list of
      // its background jobs: a name, a folder and a word each, and a press
      // that opens the console. Nothing the helper keeps is offered on them.
      CompactBlockKind.agents when widget.controller.fallbackRows.isNotEmpty =>
        AgentsBlock(
          agents: widget.controller.fallbackRows,
          fallback: true,
          consoleJob: widget.controller.centreConsole.job,
          consoleTty: widget.controller.centreConsole.tty,
          onActivate: _pressSession,
          onNewSession: widget.host.newSession,
          terminals: widget.controller.terminalRows,
          terminalShown: widget.controller.centreTerminal,
          onNewTerminal: widget.host.newTerminal,
          onShowTerminal: widget.host.showTerminal,
          onCloseTerminal: (id) => unawaited(_closeTerminal(id)),
          onNewTerminalBeside: widget.host.newTerminalBeside,
          onNewTerminalIn: widget.host.newTerminalIn,
          onRevealTerminal: widget.host.revealTerminal,
          onRevealFolder: widget.host.revealFolder,
          onOpenInEditor: openSessionFolderInEditor,
          editorName: widget.host.codeEditors.without?.name,
          onHoverTerminal: _hoverTerminal,
          terminalCardFor: _hoveredTerminal,
          onHoverSection: _hoverSection,
          sectionCardFor: _hoveredSection,
          onCardChanged: _refreshCard,
        ),
      // Built again as the trackers change: a folder with a tracker is a
      // project's, and its section has a project's row (task 41).
      CompactBlockKind.agents => _followingTrackers(
        (context) => AgentsBlock(
          // The helper's rows and the window's launches it has not shown yet.
          agents: widget.controller.agentRows,
          muted: widget.controller.settings.mutedSessions.toSet(),
          mutedSince: widget.controller.settings.mutedSince,
          // By name rather than by kind: a folder is folded by a name made of its
          // path, and no list of kinds could name every folder he works in.
          folded: widget.controller.settings.compactFolded.toSet(),
          sections: widget.controller.settings.agentSections,
          pinnedFolders: widget.controller.settings.pinnedFolders.toSet(),
          placements: widget.controller.placements,
          order: widget.controller.settings.sectionOrder,
          colours: widget.controller.settings.sectionColours,
          sectionSides: _sectionSides,
          ownerTerminal: snapshot?.ownerTerminal,
          consoleJob: widget.controller.centreShows.job,
          consoleTty: widget.controller.centreShows.tty,
          consoleRow: widget.controller.centreShows.row,
          hasFinished: widget.host.hasFinished,
          consoleTerminals: widget.controller.consoleTerminals,
          windowTerminals: widget.controller.windowTerminals,
          // The two things the owner does to a row go to the helper.
          onAcknowledge: widget.controller.acknowledgeSession,
          onSetTracking: trackSession,
          onMakeOwn: (session) => unawaited(makeSessionOwn(session)),
          onActivate: _pressSession,
          onHover: _hoverAgent,
          cardFor: _hoveredAgent?.id,
          onShowCard: _showCardOn,
          onMenuClosed: _menuClosed,
          onStop: stopSession,
          onRemove: (session) => unawaited(removeSession(session)),
          onUnload: (session) => unawaited(unloadSession(session)),
          logins: widget.host.shownLogins,
          onWakeUnder: (session, login) =>
              unawaited(wakeSessionUnder(session, login)),
          onFold: _foldNamed,
          onView: (view) => unawaited(_showAgents(view)),
          onMove: (id, section) =>
              unawaited(widget.controller.setSessionSection(id, section)),
          onOrder: (names) =>
              unawaited(widget.controller.setSectionOrder(names)),
          onPinFolder: (folder, {required pinned}) =>
              unawaited(widget.controller.setFolderPin(folder, pinned: pinned)),
          projectShown: widget.controller.centreProject,
          onShowProject: widget.controller.showProject,
          keepsTracker: _keepsTracker,
          repoHostOf: _repoHostOf,
          onColour: (fold, hue, {path}) =>
              widget.controller.setSectionColour(fold, hue?.name, path: path),
          onNewSection: (folder, session) => widget.host.openSection(
            DashboardSection.settings,
            anchor: DashboardAnchor.agentSections,
            folder: folder,
            session: session,
          ),
          onNewSession: widget.host.newSession,
          terminals: widget.controller.terminalRows,
          terminalShown: widget.controller.centreTerminal,
          onNewTerminal: widget.host.newTerminal,
          onShowTerminal: widget.host.showTerminal,
          onCloseTerminal: (id) => unawaited(_closeTerminal(id)),
          onNewTerminalBeside: widget.host.newTerminalBeside,
          onNewTerminalIn: widget.host.newTerminalIn,
          onRevealTerminal: widget.host.revealTerminal,
          onRevealFolder: widget.host.revealFolder,
          onOpenInEditor: openSessionFolderInEditor,
          editorName: widget.host.codeEditors.without?.name,
          onHoverTerminal: _hoverTerminal,
          terminalCardFor: _hoveredTerminal,
          onHoverSection: _hoverSection,
          sectionCardFor: _hoveredSection,
          onCardChanged: _refreshCard,
        ),
      ),
      CompactBlockKind.alerts => IncidentsBlock(
        incidents: snapshot?.incidents ?? const [],
        unshownHooks: widget.controller.unshownHooks,
        hookFolders: widget.controller.hookFoldersOffered,
        home: Platform.environment['HOME'] ?? '',
        hooksNeedRepair: widget.controller.hooksAwaitingRepair.isNotEmpty,
        onHover: _hoverIncident,
        onHoverHook: _hoverHook,
        onHoverRepair: _hoverRepair,
        onHoverHookFolder: _hoverHookFolder,
        onDeclineHookFolder: (folder) {
          _closeCard();
          unawaited(widget.controller.declineHookFolder(folder));
        },
        onRepairHooks: widget.controller.repairHooks,
        onOpenHooks: () => widget.host.openSection(
          DashboardSection.settings,
          anchor: DashboardAnchor.hooks,
        ),
        onOpenIncident: (incident) => widget.host.openSection(
          DashboardSection.alerts,
          incident: incident?.id,
        ),
      ),
      CompactBlockKind.processes => ConsumersBlock(
        onHover: _hoverConsumer,
        onHoverPinned: _hoverPinned,
        cardFor: _hoveredConsumer?.key,
        pinnedCardFor: _hoveredPinned,
        consumers: widget.controller.topConsumers,
        incidents: snapshot?.incidents ?? const [],
        notRunning: widget.controller.pinnedNotRunning,
        hidden: widget.controller.pinnedHidden,
        vendorOf: (consumer) => _sessionOfProcess(consumer)?.vendor,
        rows: widget.controller.settings.compactProcessRows,
        rowsComing: widget.controller.processRowsAsked,
        onSetPin: _setPin,
        onStop: _stopProcess,
      ),
      CompactBlockKind.devices => DevicesBlock(
        facts: widget.controller.adb,
        ios: widget.controller.ios,
        knows: widget.controller.knowsAdb,
        leases: _leases,
        queues: _deviceQueues,
        pinned: widget.controller.settings.pinnedDevices.toSet(),
        problems: widget.controller.adbProblems,
        underWay: widget.controller.adbUnderWay,
        leaseUnderWay: widget.controller.leasePressUnderWay,
        onDismissProblem: widget.controller.dismissAdbProblem,
        onHover: _hoverPhone,
        cardFor: _hoveredPhone?.key,
        onCardChanged: _refreshCard,
        onCloseCard: _closeCard,
        onSwitchToWifi: (serial) =>
            unawaited(widget.controller.connectDeviceOverWifi(serial)),
        onConnectAgain: (address) =>
            unawaited(widget.controller.connectDeviceAtAddress(address)),
        onForget: (address) =>
            unawaited(widget.controller.forgetDeviceAddress(address)),
        onForgetIosDevice: (udid) =>
            unawaited(widget.controller.forgetIosDevice(udid)),
        onPrepareIosDevice: (udid) =>
            unawaited(widget.controller.prepareIosDevice(udid)),
        onPairIosDevice: (udid) =>
            unawaited(widget.controller.pairIosDevice(udid)),
        onDisconnect: (address) =>
            unawaited(widget.controller.disconnectDevice(address)),
        onStartServer: () => unawaited(widget.controller.startAdbServer()),
        onTakeLease: (device, row) =>
            unawaited(widget.controller.setDeviceLease(device, row: row)),
        onDropLease: (device, row) =>
            unawaited(widget.controller.dropDeviceLease(device, row: row)),
        onSeizeLease: (device, row) => unawaited(
          _tellHolder(
            device,
            widget.controller.seizeDeviceLease(device, row: row),
          ),
        ),
        onHandOverLease: (device, row, to) => unawaited(
          _tellHolder(
            device,
            widget.controller.handOverDeviceLease(device, row: row, to: to),
          ),
        ),
        // Linux raises no emulator's window (task 111, requirement 10).
        onShowEmulator: NativeControl.linux != null
            ? null
            : (avd, row) =>
                  unawaited(widget.controller.showEmulator(avd, row: row)),
        onShowSimulator: NativeControl.linux != null
            ? null
            : (udid, row) =>
                  unawaited(widget.controller.showSimulator(udid, row: row)),
        onSetDevicePin: (device, {required pinned}) =>
            unawaited(widget.controller.setDevicePin(device, pinned: pinned)),
      ),
      CompactBlockKind.machineLoad => _machineLoadBlock(),
      CompactBlockKind.loadDesk => LoadDeskBlock(
        desk: widget.controller.loadDesk,
        problems: widget.controller.loadDeskProblems,
        underWay: widget.controller.loadPressUnderWay,
        beat: widget.controller.loadDeskBeat,
        sessionOf: _sessionRow,
        link: _sessionLink,
        home: Platform.environment['HOME'] ?? '',
        onHold: (held) => unawaited(widget.controller.setLoadHold(held)),
        onStop: _stopLoadRun,
        onPause: _pauseLoadRun,
        onMove: _moveLoadRun,
        tasks: widget.controller.routineTasks,
        awayReturn: widget.controller.settings.awayReturn,
        onOpenTask: (project, number) =>
            widget.sources?.links?.pressItem?.call(project, number),
        onDismissProblem: widget.controller.dismissLoadProblem,
        onHover: _hoverSection,
        cardFor: _hoveredSection,
        onCardChanged: _refreshCard,
        onCloseCard: _closeCard,
      ),
      CompactBlockKind.deviceQueues => DeviceQueuesBlock(
        leases: _leases,
        queues: _deviceQueues,
        problems: widget.controller.deviceQueueProblems,
        pressOf: widget.controller.deviceQueuePress,
        leaseUnderWay: widget.controller.leasePressUnderWay,
        sessionOf: _sessionRow,
        link: _sessionLink,
        home: Platform.environment['HOME'] ?? '',
        onDrop: (device) => unawaited(
          widget.controller.dropDeviceLease(
            device,
            row: deviceQueueKey(device),
          ),
        ),
        onSeize: (device) => unawaited(
          _tellHolder(
            device,
            widget.controller.seizeDeviceLease(
              device,
              row: deviceQueueKey(device),
            ),
          ),
        ),
        onHandOver: (device, to) => unawaited(
          _tellHolder(
            device,
            widget.controller.handOverDeviceLease(
              device,
              row: deviceQueueKey(device),
              to: to,
            ),
          ),
        ),
        onDismissProblem: (device) =>
            widget.controller.dismissAdbProblem(deviceQueueKey(device)),
        onHover: _hoverSection,
        cardFor: _hoveredSection,
        onCardChanged: _refreshCard,
        onCloseCard: _closeCard,
      ),
      CompactBlockKind.outsideQueues => OutsideQueuesBlock(
        queues: widget.controller.outsideQueues,
        stateOf: (name) => widget.controller.outside?.of(name),
        proposals: widget.controller.queueProposals,
        problems: widget.controller.queueProblems,
        agents: _sessionRows(),
        sessionOf: _sessionRow,
        link: _sessionLink,
        home: Platform.environment['HOME'] ?? '',
        answered: widget.controller.queueProposalAnswered,
        leaving: widget.controller.queueLeaving,
        onAnswer: (proposal, {required allow}) => unawaited(
          widget.controller.answerQueueProposal(proposal, allow: allow),
        ),
        onRemove: (name) => unawaited(_removeOutside(name)),
        onDismissProblem: widget.controller.dismissQueueProblem,
        armDelay: widget.controller.settings.consentArmDelay,
        onHover: _hoverSection,
        cardFor: _hoveredSection,
        onCardChanged: _refreshCard,
        onCloseCard: _closeCard,
      ),
      CompactBlockKind.queues => switch (widget.sources) {
        final sources? => QueuesBlock(
          shown: sources.shown,
          window: sources.window,
          sectionSides: _sectionSides,
          onShowAll: _tall == null
              ? null
              : () => sources.window.setTall(widget.tab, null),
          queues: widget.controller.projectQueues,
          proposals: widget.controller.queueProposals,
          problems: widget.controller.queueProblems,
          presses: widget.controller.queuePresses,
          beat: widget.controller.loadDeskBeat,
          sessionOf: _sessionRow,
          link: _sessionLink,
          home: Platform.environment['HOME'] ?? '',
          answered: widget.controller.queueProposalAnswered,
          leaving: widget.controller.queueLeaving,
          onAnswer: (proposal, {required allow}) => unawaited(
            widget.controller.answerQueueProposal(proposal, allow: allow),
          ),
          onStop: (queue, run, {required kill}) =>
              unawaited(_stopQueued(queue, run, kill: kill)),
          onAskOutside: widget.controller.outsideQueuesShown
              ? null
              : _askOutside,
          onRemove: (queue) => unawaited(_removeQueue(queue)),
          onDismissProblem: widget.controller.dismissQueueProblem,
          armDelay: widget.controller.settings.consentArmDelay,
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onCloseCard: _closeCard,
        ),
        null => const SizedBox.shrink(),
      },
      CompactBlockKind.trackerBacklog => switch (widget.sources) {
        final sources? => TrackerBacklogBlock(
          shown: sources.shown,
          window: sources.window,
          ignore: sources.ignore,
          links: sources.links,
          tracker: sources.tracker,
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onCloseCard: _closeCard,
        ),
        null => const SizedBox.shrink(),
      },
      // The tasks at work of the tracker of the same project.
      CompactBlockKind.trackerWorking => switch (widget.sources) {
        final sources? => TrackerWorkingBlock(
          shown: sources.shown,
          window: sources.window,
          links: sources.links,
          tracker: sources.tracker,
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onCloseCard: _closeCard,
        ),
        null => const SizedBox.shrink(),
      },
      // The deferred and the closed tasks of the tracker of the same project.
      CompactBlockKind.trackerDeferred ||
      CompactBlockKind.trackerArchive => switch (widget.sources) {
        final sources? => TrackerShelfPanelBlock(
          shelf: kind == CompactBlockKind.trackerDeferred
              ? TrackerShelf.deferred
              : TrackerShelf.archive,
          shown: sources.shown,
          window: sources.window,
          links: sources.links,
          tracker: sources.tracker,
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onCloseCard: _closeCard,
        ),
        null => const SizedBox.shrink(),
      },
      // The routines of the same project, as the helper's summary says them
      // (task 84), a block for each kind (task 522).
      CompactBlockKind.trackerRoutineManual ||
      CompactBlockKind.trackerRoutineOnce ||
      CompactBlockKind.trackerRoutine => switch (widget.sources) {
        final sources? => TrackerRoutineBlock(
          kind: switch (kind) {
            CompactBlockKind.trackerRoutineManual => RoutineKind.manual,
            CompactBlockKind.trackerRoutineOnce => RoutineKind.once,
            _ => RoutineKind.periodic,
          },
          shown: sources.shown,
          tasks: widget.controller.routineTasks,
          awayHold: widget.controller.snapshot?.presence?.hold,
          links: sources.links,
          tracker: sources.tracker,
          window: sources.window,
          terminals: sources.routineTerminals,
          onCloseCard: _closeCard,
        ),
        null => const SizedBox.shrink(),
      },
      // Its closed routines (task 522).
      CompactBlockKind.trackerRoutineArchive => switch (widget.sources) {
        final sources? => TrackerRoutineArchiveBlock(
          shown: sources.shown,
          links: sources.links,
          tracker: sources.tracker,
        ),
        null => const SizedBox.shrink(),
      },
      // The releases of the tracker of the same project.
      CompactBlockKind.trackerReleases => switch (widget.sources) {
        final sources? => TrackerReleasesBlock(
          shown: sources.shown,
          window: sources.window,
          links: sources.links,
          tracker: sources.tracker,
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onCloseCard: _closeCard,
        ),
        null => const SizedBox.shrink(),
      },
      // Following the tasks' project: the book says whose console is shown.
      CompactBlockKind.worktrees => switch (widget.sources) {
        final sources? => WorktreesBlock(
          shown: sources.shown,
          sessions: widget.controller.agentRows,
          home: Platform.environment['HOME'] ?? '',
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onNewTerminalIn: widget.host.newTerminalIn,
          onRevealFolder: widget.host.revealFolder,
          onOpenInEditor: openSessionFolderInEditor,
          editorName: widget.host.codeEditors.without?.name,
          onCloseCard: _closeCard,
          sessionLink: _sessionLink,
          repository: sources.repository,
        ),
        null => const SizedBox.shrink(),
      },
      // The checkout the console's session is in: the book says which
      // console, the helper's row where its session works now.
      CompactBlockKind.git => switch (widget.sources) {
        final sources? => GitBlock(
          shown: sources.shown,
          sessions: widget.controller.agentRows,
          home: Platform.environment['HOME'] ?? '',
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onOpenUrl: (url) => widget.host.openAddress(Uri.parse(url)),
          shared: sources.git,
          pulls: commitPulls,
        ),
        null => const SizedBox.shrink(),
      },
      // The same checkout's changed paths, from the same watch.
      CompactBlockKind.changes => switch (widget.sources) {
        final sources? => ChangesBlock(
          shown: sources.shown,
          sessions: widget.controller.agentRows,
          home: Platform.environment['HOME'] ?? '',
          onHover: _hoverSection,
          cardFor: _hoveredSection,
          onCardChanged: _refreshCard,
          onOpenInEditor: openSessionFolderInEditor,
          links: sources.links,
          shared: sources.git,
          tracker: sources.tracker,
          window: sources.window,
        ),
        null => const SizedBox.shrink(),
      },
      // The same checkout's files as a tree, and the main checkout's
      // beside a worktree.
      // The session's checkout, and the main one beside a worktree.
      CompactBlockKind.files ||
      CompactBlockKind.mainFiles => switch (widget.sources) {
        final sources? => FilesBlock(
          shown: sources.shown,
          sessions: widget.controller.agentRows,
          home: Platform.environment['HOME'] ?? '',
          window: sources.window,
          links: sources.links,
          shared: sources.git,
          main: kind == CompactBlockKind.mainFiles,
        ),
        null => const SizedBox.shrink(),
      },
      // The tabs open beside the console in the centre.
      CompactBlockKind.openFiles => switch (widget.sources) {
        final sources? => OpenFilesBlock(
          shown: sources.shown,
          window: sources.window,
          links: sources.links,
          tracker: sources.tracker,
        ),
        null => const SizedBox.shrink(),
      },
      _ => const SizedBox.shrink(),
    };
    final folds = _folds(kind);
    // The card of a block's heading goes the way a section's card goes,
    // by an id no section of the agents has.
    final card = '$blockCardPrefix${kind.name}';
    final shown = folds
        ? BlockFold(
            folded: _drawnFolded(kind),
            onFold: ({required folded}) => leaveBlockFolded(
              widget.controller,
              widget.sources?.window,
              kind,
              folded: folded,
            ),
            tall: _tall == kind,
            sideTall: _tall != null,
            onTall: _offersTall
                ? ({required tall}) => widget.sources?.window.setTall(
                    widget.tab,
                    tall ? kind : null,
                  )
                : null,
            onHover: (inside, heading, builder) =>
                _hoverSection(inside ? card : null, heading, builder, null),
            cardOpen: _hoveredSection == card,
            onCardChanged: _refreshCard,
            sign: blockSign(kind),
            kind: kind,
            child: block,
          )
        : block;
    return _Opens(
      key: ValueKey(kind),
      id: kind.name,
      // The charts fold by their heading, by the owner's word of
      // 2026-11-09, «по нажатию на заголовок графиков не перемещай в Обзор».
      // Their margins open nothing either; a chart inside still opens its own
      // place in the overview. The incidents too, by his word of 2026-11-12:
      // «по нажатию на заголовок происшествий не переходи в окно
      // с происшествиями - только сворачивай/разворачивай»; their rows and
      // the line saying none open the page.
      section:
          kind == CompactBlockKind.charts || kind == CompactBlockKind.alerts
          ? null
          : kind.section,
      host: widget.host,
      // These stand where they stand: no ⋯ to send them elsewhere, and no
      // heading to carry them by.
      child: switch (blockIsPinned(kind) ? null : widget.blockMenu) {
        null => shown,
        final menu => BlockMenuSlot(
          button: menu(kind, extra: _menuItems(kind)),
          carried: widget.carry == null ? null : kind,
          child: shown,
        ),
      },
    );
  }

  /// What the block of [kind] is built from: every value of the controller
  /// [_openBlock] reads for it, and nothing it does not. The block is built
  /// again when one of them changes, and only then.
  ///
  /// A value read in [_openBlock] and missing here is drawn as it was the
  /// last time something here changed: whatever is added to a block there
  /// is added here in the same change.
  List<Object?> _dependsOn(CompactBlockKind kind, AppController controller) {
    final settings = controller.settings;
    final snapshot = controller.snapshot;
    // What the rows of the tracker and the worktrees are told of the
    // sessions: their rows, which the centre shows, and their signs
    // ([_sessionLink]). Without the measurements, new in nearly every
    // snapshot: none of these blocks shows one.
    List<Object?> sessions() => [
      for (final session in _sessionRows()) session.unmeasured,
      controller.centreConsole,
      controller.centreLaunchRow,
      controller.centreThreadRow,
      controller.centreTerminalTty,
      settings.mutedSessions,
    ];
    return [
      if (_folds(kind)) ...[_drawnFolded(kind), _tall, _offersTall],
      ...switch (kind) {
        CompactBlockKind.charts => [controller.chartsDrawnFrom],
        CompactBlockKind.agents when controller.fallbackRows.isNotEmpty => [
          controller.fallbackRows,
          controller.centreConsole,
          controller.terminalRows,
          controller.centreTerminal,
        ],
        CompactBlockKind.agents => [
          // Without the measurements a snapshot brings anew: a row shows its
          // share of a core in a cell that selects it itself, and the card
          // reads the snapshot.
          for (final session in controller.agentRows) ...[
            session.unmeasured,
            // Whether its row has a cell for it at all ([AgentsBlock]).
            session.cpuCores == null,
            widget.host.hasFinished(session),
          ],
          settings.mutedSessions,
          settings.mutedSince,
          settings.compactFolded,
          settings.agentSections,
          settings.pinnedFolders,
          controller.placements,
          settings.sectionOrder,
          settings.sectionColours,
          snapshot?.ownerTerminal,
          controller.centreConsole,
          controller.centreTerminalTty,
          controller.centreLaunchRow,
          controller.centreThreadRow,
          controller.consoleTerminals,
          controller.windowTerminals,
          controller.terminalRows,
          controller.centreTerminal,
          // The frame «here» on a project's row (task 41).
          controller.centreProject,
        ],
        CompactBlockKind.alerts => [
          snapshot?.incidents,
          controller.unshownHooks,
          controller.hooksAwaitingRepair.isNotEmpty,
          controller.hookFoldersOffered,
        ],
        CompactBlockKind.processes => [
          controller.topConsumers,
          snapshot?.incidents,
          controller.pinnedNotRunning,
          controller.pinnedHidden,
          settings.compactProcessRows,
          controller.processRowsAsked,
          // The sign beside each process: its session's program.
          for (final consumer in controller.topConsumers)
            _sessionOfProcess(consumer)?.vendor,
        ],
        CompactBlockKind.devices => [
          controller.adb,
          controller.ios,
          controller.knowsAdb,
          snapshot?.deviceLeases,
          snapshot?.deviceQueues,
          settings.pinnedDevices,
          controller.adbProblems,
          controller.adbPressesUnderWay,
          snapshot?.deviceShutdowns,
        ],
        // The helper's summary, and the sessions that may wait for the
        // owner; a minute moves an overdue mark.
        CompactBlockKind.trackerRoutineManual ||
        CompactBlockKind.trackerRoutineOnce ||
        CompactBlockKind.trackerRoutine => [
          controller.routineTasks,
          // Why what waits for the owner to be away does not run yet.
          snapshot?.presence?.hold,
          clock.now().minute,
          ...sessions(),
        ],
        CompactBlockKind.machineLoad => [
          snapshot?.machineLoad,
          snapshot?.deviceShutdowns,
          snapshot?.deviceLeases,
          controller.loadDesk,
          controller.projectQueues,
          controller.loadRowProblems,
          controller.adbPressesUnderWay,
          controller.loadPressUnderWay(loadDeskHoldKey),
          for (final run in _loadRuns.values) _loadRunUnderWay(run),
          for (final group in [...?snapshot?.machineLoad?.groups])
            controller.isLoadStopping(group),
          controller.terminalRows,
          controller.terminalTtys,
          settings.monitoringEnabled,
          for (final row in _sessionRows()) (row.id, panelLabel(row), row.tty),
        ],
        CompactBlockKind.loadDesk => [
          controller.loadDesk,
          controller.loadDeskProblems,
          controller.loadDeskBeat,
          controller.loadPressUnderWay(loadDeskHoldKey),
          // Whose run goes lowered, and what a return does to it (task 152).
          controller.routineTasks,
          settings.awayReturn,
          // The name and the sign of each run's session, and whether its
          // stop waits for an answer.
          for (final run in <LoadRun>[
            ...?controller.loadDesk?.holders,
            ...?controller.loadDesk?.standing,
            ...?controller.loadDesk?.waiting,
          ]) ...[
            controller.loadPressUnderWay(run.token),
            if (run.session case final id?)
              if (_sessionRow(id) case final row?)
                (panelLabel(row), row.vendor),
          ],
        ],
        CompactBlockKind.deviceQueues => [
          snapshot?.deviceLeases,
          snapshot?.deviceQueues,
          controller.deviceQueueProblems,
          controller.adbPressesUnderWay,
          snapshot?.deviceShutdowns,
          // The name, the sign and the project of each session's row.
          for (final holder in [
            for (final lease in _leases.values) ...[
              lease.holder,
              for (final waiter in lease.waiting) waiter.holder,
            ],
            for (final queue in _deviceQueues.values)
              for (final waiter in queue.waiting) waiter.holder,
          ])
            if (holder case SessionHolder(rowId: final id?))
              if (_sessionRow(id) case final row?)
                (panelLabel(row), row.vendor, row.project),
        ],
        CompactBlockKind.outsideQueues => [
          controller.outsideQueues,
          for (final queue in controller.outsideQueues) ...[
            controller.outside?.of(queue.name),
            controller.queueLeaving(queueId('', queue.name)),
          ],
          controller.queueProposals,
          controller.queueProblems,
          settings.consentArmDelay,
          for (final proposal in controller.queueProposals)
            controller.queueProposalAnswered(proposal.id),
          // The name, the sign and the project of whichever row sent a job.
          ...sessions(),
          for (final row in _sessionRows())
            (
              row.id,
              row.knownConversationId,
              row.threadId,
              row.project,
              row.cwd,
            ),
        ],
        CompactBlockKind.queues => [
          controller.outsideQueuesShown,
          controller.projectQueues,
          controller.queueProposals,
          controller.queueProblems,
          controller.loadDeskBeat,
          settings.consentArmDelay,
          for (final proposal in controller.queueProposals) ...[
            controller.queueProposalAnswered(proposal.id),
            if (proposal.session case final id?)
              if (_sessionRow(id) case final row?)
                (panelLabel(row), row.vendor),
          ],
          // What waits for an answer, what a press could not do, and the name
          // and the sign of each command's session.
          for (final queue
              in controller.projectQueues ?? const <ProjectQueue>[]) ...[
            controller.queueLeaving(queue.id),
            controller.queuePresses(queue).problems,
            controller.queuePresses(queue).underWay(loadDeskHoldKey),
            for (final run in <LoadRun>[
              ...queue.desk.holders,
              ...queue.desk.waiting,
            ]) ...[
              controller.queuePresses(queue).underWay(run.token),
              if (run.session case final id?)
                if (_sessionRow(id) case final row?)
                  (panelLabel(row), row.vendor),
            ],
          ],
        ],
        CompactBlockKind.trackerBacklog ||
        CompactBlockKind.trackerWorking ||
        CompactBlockKind.trackerReleases ||
        CompactBlockKind.trackerDeferred ||
        CompactBlockKind.trackerArchive ||
        CompactBlockKind.worktrees => sessions(),
        // The folder of the session shown, and no sign of any: the open
        // files, which hear for themselves, ask nothing here.
        CompactBlockKind.git ||
        CompactBlockKind.files ||
        CompactBlockKind.mainFiles => gitFolderRows(controller.agentRows),
        CompactBlockKind.changes => [
          ...gitFolderRows(controller.agentRows),
          for (final session in controller.agentRows) session.changesKey,
        ],
        _ => const [],
      },
    ];
  }

  /// Whether the block of [kind] folds where it stands: every block of the
  /// right panel's tabs, by the owner's word of 2026-11-06, «надо сделать все
  /// блоки в правых панелях сворачиваемыми», and every block carried under
  /// the agents, by his word of 2026-11-09, «да, и слева сделай так же»: a
  /// grey section with its card, as on the right. The agents fold their own
  /// way, by their views and sections, and the project's queues by theirs. The incidents fold as any other
  /// block since they left the agents for Health: «блок можно как и другие
  /// переносить и разворачивать» (the owner, 2026-11-11).
  bool _folds(CompactBlockKind kind) => !blockIsPinned(kind);

  /// What the ⋯ of [kind] offers of the block's own, over the places it
  /// can go to: the lengths of the list of processes, by the owner's word
  /// of 2026-11-09, «в Процессах изменение размера вынеси в меню блока».
  List<Widget> _menuItems(CompactBlockKind kind) => switch (kind) {
    CompactBlockKind.processes => processRowItems(
      context,
      rows: widget.controller.settings.compactProcessRows,
      onRows: (rows) => unawaited(
        widget.controller.changeSetting(HelperSetting.processRows, rows),
      ),
    ),
    CompactBlockKind.outsideQueues => switch (widget.sources) {
      final sources? => [
        ListenableBuilder(
          listenable: sources.shown,
          builder: (context, _) => MenuItemButton(
            key: const Key('outside-ask-more'),
            style: panelMenuItemStyle(Theme.of(context)),
            overflowAxis: inCardOverflow,
            onPressed: acted(
              const Act(OwnerAction.loadPress, what: ActOf.queueShow),
              sources.shown.send == null ? null : _askOutside,
            ),
            child: Text(AppLocalizations.of(context)!.outsideHintMore),
          ),
        ),
      ],
      null => const [],
    },
    _ => const [],
  };

  /// Puts the request for a queue of another program into the prompt of the
  /// session in the centre, for the owner to say which and send (task 610).
  void _askOutside() {
    final send = widget.sources?.shown.send;
    if (send == null) return;
    _closeCard();
    void lost() => unawaited(SystemSound.play(SystemSoundType.alert));
    final words = AppLocalizations.of(context)!;
    if (!send(words.outsideHintPrompt, send: false, onDropped: lost)) lost();
  }
}

/// The air above and below a row of charts inside the block.
///
/// Two rather than six, by the owner's word of 2026-09-22: six blocks of one
/// chart each each kept their own, and the gaps between them added up to a block
/// of the panel spent on air.
const double _chartGap = 2;

/// How far the blocks fade while what they show is no longer being refreshed.
/// Enough to be seen without reading, not so much that the rows stop being
/// legible: the owner still wants to know what the machine was doing when the
/// helper went quiet.
const double _staleOpacity = 0.45;

/// A block that opens its own section in the dashboard when it is clicked.
///
/// The whole block rather than a button in the corner: at this size a block is
/// one thing the owner points at, and a target smaller than the thing it opens
/// would only be harder to hit. The ink is not the block's, though: the
/// heading and each row light up on their own, so a press says what it hit.
/// This outer detector only catches what falls between them — the margins —
/// and shows nothing for it.
class _Opens extends StatelessWidget {
  const _Opens({
    super.key,
    required this.id,
    required this.section,
    this.anchor,
    required this.host,
    required this.child,
  });

  final String id;
  final DashboardSection? section;
  final DashboardAnchor? anchor;
  final PanelHost host;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final target = section;
    if (target == null) return child;
    final open = acted(
      Act(OwnerAction.pageOpen, what: target),
      () => host.openSection(target, anchor: anchor),
    )!;
    return SectionOpener(
      open: open,
      child: GestureDetector(
        key: Key('opens-$id'),
        behavior: HitTestBehavior.translucent,
        onTap: open,
        child: child,
      ),
    );
  }
}

/// One click to the window the work is going on in, through the host: a row
/// of the panel and the consent plaque know the terminal's name and nothing
/// about its windows. Its own terminal when it has one, the terminal it was
/// started from when it has not — see [AgentSession.reachableTty].
///
/// A row with the robot ghost and a job of Claude Code to it opens that
/// conversation in the app's own console instead: no terminal shows it, and
/// `claude attach` can. Point 3 of
/// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
///
/// Nothing else: any other session with no terminal is not asked about, and
/// a window the host could not bring forward is not replaced by the
/// dashboard. A window the owner did not press for is worse than a press
/// that does nothing — his word 2026-09-12.
///
/// Saqlume's terminal shows Saqlume's sessions only, by the owner's words of
/// 2026-10-20: a foreign job no terminal shows opens once [adopt] has asked
/// the owner, beside the mark that makes it Saqlume's, and closes again if
/// the helper refuses that; a job of Saqlume's that another
/// terminal watches opens in the app's console rather than raising that one.
/// See `docs/records/2026-10-20-own-means-our-terminal-design.md`.
///
/// The row of a launch of the window's with no job yet shows its console:
/// it lives on out of sight (task 278).
///
/// A row of a codex conversation no window shows opens it in a new terminal
/// of the window, `codex resume` in its folder: see
/// `docs/records/2026-10-22-codex-background-thread-design.md`. A
/// foreign one asks first, as a foreign job does. So does an own one another
/// program's terminal shows ([resumesInOwnTerminal]), as an own job opens in
/// the app's console.
///
/// A console it opens types [typing] into the session, with no Enter unless
/// [send]: see [typesInConsole]. So does a codex in a terminal of the window:
/// see [typesInTerminal]. [onDropped] is called once if [typing] never
/// reaches the session: the way the press goes types nothing, or what was to
/// type it gives it up.
Future<void> openSession(
  PanelHost host,
  AgentSession session, {
  Set<String>? consoleTerminals,
  Set<String>? windowTerminals,
  AdoptSession? adopt,
  String? typing,
  bool send = false,
  void Function()? onDropped,
}) async {
  var dropped = false;
  void drop() {
    if (typing == null || dropped) return;
    dropped = true;
    onDropped?.call();
  }

  // The answers are the host's business: nothing here acts on them, and the
  // channel must not throw out of a press.
  final job = session.jobId;
  Future<void> console(String job) => host
      .openConsole(job, typing: typing, send: send, onDropped: drop)
      .catchError((Object _) {
        drop();
        return false;
      });
  void resume() {
    drop();
    if ((session.threadId, session.cwd) case (final thread?, final folder?)) {
      host.resumeThread(folder, thread);
    }
  }

  // A launch of the window's with no job and no terminal yet: its console,
  // which lives on out of sight (task 278).
  if (session.state == AgentSessionState.launching &&
      job == null &&
      session.tty == null) {
    drop();
    return host.showLaunch(session.id);
  }
  // A terminal gone to another job's console is no terminal: the row asks as
  // one with none does, and the host opens the row's own job.
  final terminalGone = terminalGoneTo(session, host.showsAnotherJob);
  if (asksBeforeShowing(session, terminalGone: terminalGone)) {
    if (adopt == null) return drop();
    var shown = false;
    // A codex resumed in the window goes on whatever the helper answers: the
    // window marks it once its row comes.
    await adopt(
      session,
      show: () async {
        shown = true;
        if (job != null) return console(job);
        if (session.isThreadRow) return resume();
        drop();
      },
      takeBack: job == null
          ? null
          : () => host.closeConsoleShowing(job).catchError((Object _) => false),
    );
    if (!shown) drop();
  } else if (job != null && opensInOwnConsole(session, consoleTerminals)) {
    await console(job);
  } else if (resumesInOwnTerminal(session, windowTerminals)) {
    resume();
  } else if (session.reachableTty case final tty?) {
    await host
        .activateTerminal(
          tty,
          job: session.jobId,
          typing: typing,
          send: send,
          onDropped: drop,
        )
        .catchError((Object _) {
          drop();
          return false;
        });
  } else if (session.jobId case final job? when hasNoConsole(session)) {
    await console(job);
  } else {
    // A thread row is resumed, and types nothing; any other row opens
    // nothing.
    if (session.isThreadRow) return resume();
    drop();
  }
}

/// Asks the owner whether [session] may become Saqlume's, opens it with
/// [show] once he says yes, and takes it back with [takeBack] if the helper
/// refuses the mark: [adoptSession]. True when it is Saqlume's now.
typedef AdoptSession = Future<bool> Function(
  AgentSession session, {
  Future<void> Function()? show,
  Future<void> Function()? takeBack,
});

/// Whether a press on the row opens the session in the app's console, which
/// can then type into it: the `/rename` of the card is a link there and
/// plain text elsewhere, where a terminal of another program has the session.
/// The owner's word of 2026-10-20: «мы можем сделать это ссылкой, чтобы
/// сразу вставить в терминал?».
bool typesInConsole(AgentSession session, Set<String>? consoleTerminals) =>
    session.jobId != null &&
    (asksBeforeShowing(session) ||
        opensInOwnConsole(session, consoleTerminals) ||
        hasNoConsole(session));

/// Whether a press on the row shows a codex window in a terminal of the
/// app's window, which can then type into it, as [typesInConsole] says of a
/// console: the `/rename` of a codex card is a link there.
bool typesInTerminal(AgentSession session, Set<String>? windowTerminals) =>
    session.vendor == AgentVendor.codex &&
    !session.isThreadRow &&
    !asksBeforeShowing(session) &&
    (windowTerminals?.contains(session.tty) ?? false);

/// A row the pointer came onto, as its block reported it: what it is, where it
/// stands on screen, and the buttons it hands the card.
class _Hovered {
  const _Hovered({
    required this.row,
    this.agent,
    this.incident,
    this.consumer,
    this.hook,
    this.hookFolder,
    this.phone,
    this.place,
    this.repair = false,
    this.pinned,
    this.terminal,
    this.section,
    this.sectionCard,
    this.actions,
    this.tint,
    this.ground,
  });

  final Rect row;
  final AgentSession? agent;
  final Incident? incident;
  final ProcessGroup? consumer;
  final AgentVendor? hook;
  final HookState? hookFolder;
  final PhoneOnRow? phone;
  final int? place;
  final bool repair;

  /// A pinned program with nothing running, by its name.
  final String? pinned;

  /// A terminal of the window with no agent, by id.
  final String? terminal;

  /// A section of the Agents block by id, and its card.
  final String? section;
  final WidgetBuilder? sectionCard;
  final RowCardActions? actions;

  /// The colour of the section an agent's row stands in.
  final Color? tint;

  /// The ground an agent's row stands on: see [AgentsBlock.onHover].
  final Color? ground;

  /// Nothing: the pointer left a row rather than came onto one.
  bool get isNone =>
      agent == null &&
      incident == null &&
      consumer == null &&
      hook == null &&
      hookFolder == null &&
      phone == null &&
      pinned == null &&
      terminal == null &&
      section == null &&
      !repair;
}
