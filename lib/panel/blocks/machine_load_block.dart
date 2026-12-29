import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../app/load_memory.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/device_lease.dart';
import '../../core/model/load_desk.dart';
import '../../core/model/machine_load.dart';
import '../../core/model/own_rules.dart';
import '../../core/model/project_queue.dart';
import '../../core/model/protocol_values.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/window_measure.dart';
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show panelLabel;
import 'lease_presses.dart';
import 'load_desk_rows.dart';
import 'machine_load_rows.dart';
import 'names_apart.dart';
import 'session_sections.dart' show sessionNameColour;

/// A run the block may have a row for: of the heavy runs' desk, or of a
/// project's [queue].
typedef LoadBlockRun = ({LoadRun run, ProjectQueue? queue});

/// What the owner may do from the block. Null where the window wired none:
/// the card then has no such button.
@immutable
final class MachineLoadPresses {
  const MachineLoadPresses({
    this.onHold,
    this.onStopSession,
    this.onPauseRun,
    this.onStopRun,
    this.onStopPrograms,
    this.onStopRoutine,
    this.onShutDown,
    this.onDrop,
    this.onSeize,
    this.onHandOver,
    this.onShowTerminal,
    this.onDismissProblem,
  });

  /// Holds the queue of the heavy runs, or lets it go.
  final void Function(bool held)? onHold;
  final void Function(AgentSession session)? onStopSession;
  final void Function(LoadBlockRun run, {required bool paused})? onPauseRun;
  final void Function(LoadBlockRun run, {required bool kill})? onStopRun;

  /// Stops the processes of a row, called [name] in the question.
  final void Function(LoadRow row, String name)? onStopPrograms;
  final void Function(LoadRow row, String title)? onStopRoutine;

  /// Turns the device of a row off; [name] is what it is called, «simulator
  /// iPhone 17».
  final void Function(LoadRow row, String name)? onShutDown;
  final void Function(LoadRow row, String name)? onDrop;
  final void Function(LoadRow row, String name)? onSeize;
  final void Function(LoadRow row, String name, HandoverTarget to)? onHandOver;
  final void Function(String terminal)? onShowTerminal;
  final void Function(String key)? onDismissProblem;
}

/// Everything in saqlume that loads this machine, in one place (task 606): a
/// row for each session with its runs, its programs and the simulators it
/// holds, then what is nobody's, saqlume itself, and what is outside in one
/// sum. The numbers of the rows add up to the heading's.
///
/// The rows keep their places while the pointer is on the block or a card of
/// it is open, as those of the processes block do, and their numbers go on.
class MachineLoadBlock extends StatefulWidget {
  const MachineLoadBlock({
    super.key,
    required this.load,
    required this.sources,
    required this.memory,
    this.monitored = true,
    this.desk,
    this.runs = const {},
    this.bypassing = const {},
    this.shutdowns = const {},
    this.problems = const {},
    this.holdUnderWay = false,
    this.runUnderWay,
    this.deviceUnderWay,
    this.isStopping,
    this.link,
    this.presses = const MachineLoadPresses(),
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  /// Null from a helper that does not count it, and before its first word.
  final MachineLoad? load;
  final LoadContext sources;
  final LoadMemory memory;

  /// Whether the helper looks at the machine at all.
  final bool monitored;

  /// The heavy runs' desk, for the hold in the heading.
  final LoadDesk? desk;

  /// The runs by their tokens, and those past the queue by their keys.
  final Map<String, LoadBlockRun> runs;
  final Map<String, LoadSessionRun> bypassing;

  /// The devices being turned off, and those that did not turn off.
  final Map<String, bool> shutdowns;

  /// What a press on a row could not do, by its key, with the name it went by.
  final Map<String, ({String name, String said})> problems;
  final bool holdUnderWay;
  final bool Function(LoadBlockRun run)? runUnderWay;
  final bool Function(String device)? deviceUnderWay;

  /// Whether a stop of the group was confirmed and it is not gone yet.
  final bool Function(MachineLoadGroup group)? isStopping;

  /// The way to a session's row; its `open` is a press on the row here too.
  final SessionRowLink? link;
  final MachineLoadPresses presses;

  /// The panel's card beside a row, as `LoadDeskBlock.onHover`.
  final void Function(
    String? key,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;
  final String? cardFor;
  final VoidCallback? onCardChanged;

  /// Closes the panel's card, as `LoadDeskBlock.onCloseCard` says.
  final VoidCallback? onCloseCard;

  /// Whether [key] is the key of a row of this block.
  static bool ownsKey(String? key) => key?.startsWith(loadRowPrefix) ?? false;

  bool get cardOpen => ownsKey(cardFor);

  @override
  State<MachineLoadBlock> createState() => _MachineLoadBlockState();
}

class _MachineLoadBlockState extends State<MachineLoadBlock> {
  /// The rows as they stood when the pointer came; nothing while it is away.
  List<LoadRow>? _held;
  bool _pointerInside = false;

  /// The rows drawn last, those folded away too, by their keys: the open card
  /// reads its row here and closes once it is not among them.
  final _drawn = <String, LoadRow>{};
  bool _cardLookPending = false;

  /// What each device row is called, by its key: two of one name are told
  /// apart, as in the block of devices.
  var _deviceNames = const <String, String>{};

  @override
  void didUpdateWidget(MachineLoadBlock old) {
    super.didUpdateWidget(old);
    // The card reads the load and the presses as it builds.
    if (widget.cardOpen) widget.onCardChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final load = widget.load;
    if (load == null || !widget.monitored) {
      _held = null;
      _drawn.clear();
      if (widget.cardOpen) _lookAtCard();
      final note = !widget.monitored
          ? words.monitoringOff
          : PanelIsWaiting.of(context)
          ? null
          : words.machineLoadOldHelper;
      return CompactBlock(
        title: words.blockMachineLoad,
        titleAction: _hold(context),
        empty: '',
        framed: false,
        rows: [
          if (note != null)
            CompactRow(
              key: const ValueKey('load-note'),
              label: note,
              dimmed: true,
              wraps: true,
            ),
        ],
      );
    }
    if (!_pointerInside && !widget.cardOpen) _held = null;
    final fresh = loadRows(
      load,
      context: widget.sources,
      memory: widget.memory,
      now: clock.now(),
    );
    final rows = switch (_held) {
      final held? => holdLoadRows(held, fresh),
      null => fresh,
    };
    _drawn.clear();
    void gather(List<LoadRow> rows) {
      for (final row in rows) {
        _drawn[row.key] = row;
        gather(row.parts);
      }
    }

    gather(rows);
    _deviceNames = namesApart([
      for (final row in _drawn.values)
        if (_isDevice(row))
          (
            key: row.key,
            name: _plainDeviceName(words, row),
            identity: _deviceIdentity(row) ?? _plainDeviceName(words, row),
          ),
    ]);
    if (widget.cardOpen && !_drawn.containsKey(widget.cardFor)) _lookAtCard();
    return MouseRegion(
      onEnter: (_) {
        _pointerInside = true;
        if (_held != null) return;
        setState(() => _held = rows);
      },
      onExit: (_) {
        if (!mounted) return;
        _pointerInside = false;
        // The way to the card of a row, and the card, are not leaving.
        if (widget.cardOpen) return;
        setState(() {});
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final heading = _heading(context, words, load, box.maxWidth);
          return CompactBlock(
            title: words.blockMachineLoad,
            titleEnd: heading.end,
            titleEndHint: heading.hint,
            titleAction: _hold(context),
            empty: '',
            framed: _held != null,
            rows: [
              if (load.cores != null)
                CompactRow(
                  key: const ValueKey('load-bar'),
                  label: '',
                  markColumn: false,
                  labelField: (_) => _LoadBar(load),
                ),
              for (final MapEntry(key: key, value: problem)
                  in widget.problems.entries)
                if (!_drawn.containsKey(key)) _problem(key, problem),
              ..._entries(
                context,
                words,
                rows,
                memory: box.maxWidth >= WindowMeasure.of(context)(_memoryFrom),
              ),
            ],
          );
        },
      ),
    );
  }

  /// The least width of the block with the column of the memory in it: under
  /// it the names need the room, and the cards say the memory.
  static const double _memoryFrom = 280;

  /// As wide as «412 MB» and the air before it.
  static const double _memoryColumn = 58;

  void _lookAtCard() {
    if (_cardLookPending) return;
    _cardLookPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cardLookPending = false;
      if (!mounted) return;
      if (widget.cardOpen && !_drawn.containsKey(widget.cardFor)) {
        widget.onCloseCard?.call();
      }
    });
  }

  /// The hold of the heavy runs' queue: the same button as over them.
  Widget? _hold(BuildContext context) {
    final desk = widget.desk;
    if (desk == null) return null;
    final rows = LoadDeskRows(
      LoadDeskView(
        desk: desk,
        underWay: (key) => key == loadDeskHoldKey && widget.holdUnderWay,
        onHold: widget.presses.onHold,
      ),
    );
    final button = rows.holdButton(context, of: loadRowPrefix);
    final held = rows.heldSign(context, short: true);
    if (held == null) return button;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [held, const SizedBox(width: 4), ?button],
    );
  }

  /// What stands after the block's name: all of it, then without the wholes,
  /// then the cores alone, whichever there is room for.
  ({String end, String hint}) _heading(
    BuildContext context,
    AppLocalizations words,
    MachineLoad load,
    double width,
  ) {
    final cores = load.cores;
    if (cores == null) {
      return (
        end: words.machineLoadCounting,
        hint: words.machineLoadCountingHint,
      );
    }
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall;
    double wide(String text) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final busy = loadCores(context, cores);
    final used = formatBytes(words, load.memoryBytes);
    final total = formatBytes(words, load.memoryTotalBytes);
    final room =
        width -
        wide(words.blockMachineLoad) -
        WindowMeasure.of(context)(_signs);
    final ways = [
      words.machineLoadTitle(
        busy,
        load.cpus,
        _wholeOf(load.memoryBytes, load.memoryTotalBytes),
        _wholeOf(load.memoryTotalBytes, load.memoryTotalBytes, words: words),
      ),
      words.machineLoadTitleShort(busy, used),
      words.machineLoadCores(busy),
    ];
    return (
      end: ways.firstWhere((way) => wide(way) <= room, orElse: () => ways.last),
      hint: words.machineLoadHint(
        load.cpus,
        busy,
        total,
        used,
        loadCores(context, load.ownCores ?? 0),
        formatBytes(words, load.ownMemoryBytes),
      ),
    );
  }

  /// What of the heading the signs, the menu and the air between them take.
  static const double _signs = 96;

  /// [bytes] in the unit of [total], whole once there are ten of them; with
  /// the unit when [words] are given.
  static String _wholeOf(int bytes, int total, {AppLocalizations? words}) {
    var scale = total.toDouble();
    var divisor = 1.0;
    var unit = 0;
    while (scale >= 1024 && unit < 4) {
      scale /= 1024;
      divisor *= 1024;
      unit += 1;
    }
    final number = formatDecimal(bytes / divisor, digits: scale >= 10 ? 0 : 1);
    return words == null
        ? number
        : '$number\u00a0${words.bytePrefixes.split(' ')[unit]}';
  }

  List<CompactEntry> _entries(
    BuildContext context,
    AppLocalizations words,
    List<LoadRow> rows, {
    required bool memory,
  }) {
    final entries = <CompactEntry>[];
    void add(LoadRow row, int nesting, {bool startsGroup = false}) {
      entries.add(
        _row(
          context,
          words,
          row,
          nesting: nesting,
          startsGroup: startsGroup,
          memory: memory,
          allQuiet: !rows.any((row) => row.kind == LoadRowKind.session),
        ),
      );
      if (widget.problems[row.key] case final problem?) {
        entries.add(_problem(row.key, problem));
      } else if (_isDevice(row) &&
          (widget.shutdowns[row.group?.device] ?? false)) {
        entries.add(
          CompactRow(
            key: ValueKey('${row.key}/failed'),
            label: words.machineLoadShutDownFailed(_deviceName(words, row)),
            failure: true,
            wraps: true,
            nesting: nesting,
          ),
        );
      }
      if (row.parts.isEmpty || !widget.memory.isOpen(row.key)) return;
      for (final part in row.parts) {
        add(part, nesting + 1);
      }
    }

    bool ofSessions(LoadRow row) =>
        row.kind == LoadRowKind.session || row.kind == LoadRowKind.quiet;
    for (final (index, row) in rows.indexed) {
      add(
        row,
        0,
        startsGroup:
            index > 0 &&
            (row.kind == LoadRowKind.outside ||
                !ofSessions(row) && ofSessions(rows[index - 1])),
      );
    }
    return entries;
  }

  static bool _isDevice(LoadRow row) => row.kind == LoadRowKind.device;

  CompactRow _problem(String key, ({String name, String said}) problem) {
    return CompactRow(
      key: ValueKey('$key/problem'),
      label: [
        if (!_drawn.containsKey(key) && problem.name.isNotEmpty) problem.name,
        problem.said,
      ].join(': '),
      failure: true,
      wraps: true,
      trailing: switch (widget.presses.onDismissProblem) {
        final dismiss? => RowAction.sign(
          key: Key('load-problem-dismiss-$key'),
          sign: AgentMark(
            AgentSign.cross,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          tooltip: AppLocalizations.of(context)!.rowActionDismiss,
          act: const Act(OwnerAction.devicePress, what: ActOf.dismiss),
          onPressed: () => dismiss(key),
        ),
        null => null,
      },
    );
  }

  bool _shuttingDown(LoadRow row) =>
      _isDevice(row) && widget.shutdowns[row.group?.device] == false;

  bool _stopping(LoadRow row) => switch (row.group) {
    final group? => widget.isStopping?.call(group) ?? false,
    null => false,
  };

  CompactRow _row(
    BuildContext context,
    AppLocalizations words,
    LoadRow row, {
    required int nesting,
    required bool startsGroup,
    required bool memory,
    required bool allQuiet,
  }) {
    final theme = Theme.of(context);
    final session = row.kind == LoadRowKind.session ? row.session : null;
    final folds = row.parts.isNotEmpty;
    void turn() => setState(() => widget.memory.turn(row.key));
    final link = widget.link;
    final count = switch (row.kind) {
      LoadRowKind.program ||
      LoadRowKind.leftProgram => row.group?.processes.length ?? 0,
      _ => 0,
    };
    return CompactRow(
      key: ValueKey(row.key),
      label: _label(words, row, allQuiet: allQuiet),
      labelColour: session == null || row.gone
          ? null
          : sessionNameColour(context, session.id),
      count: count > 1 ? '×$count' : null,
      nesting: nesting,
      dimmed:
          row.gone ||
          row.kind == LoadRowKind.quiet ||
          row.kind == LoadRowKind.outside,
      startsGroup: startsGroup,
      lit: widget.cardFor == row.key,
      mark: folds
          ? PlainPress(
              key: Key('load-fold-${row.key}'),
              act: Act(
                OwnerAction.blockFold,
                what: ActOf.section,
                on: widget.memory.isOpen(row.key),
              ),
              onPressed: turn,
              child: FoldMark(
                folded: !widget.memory.isOpen(row.key),
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          : null,
      trailing: _numbers(context, words, row, memory: memory),
      onTap: switch ((session, link)) {
        (final session?, final link?) when !row.gone => acted(
          Act(OwnerAction.sessionOpen, session: session),
          () => link.open(session.id),
        ),
        _ when folds => turn,
        _ => null,
      },
      onHover: (inside, rect) => widget.onHover?.call(
        inside ? row.key : null,
        rect,
        inside ? (context) => _card(context, row.key) : null,
        inside ? RowCardActions((context) => _actions(context, row.key)) : null,
      ),
    );
  }

  Widget _numbers(
    BuildContext context,
    AppLocalizations words,
    LoadRow row, {
    required bool memory,
  }) {
    final theme = Theme.of(context);
    final quiet = quieted(theme, theme.textTheme.bodySmall);
    final said = row.gone
        ? '—'
        : _shuttingDown(row)
        ? words.machineLoadShuttingDown
        : _stopping(row)
        ? words.machineLoadStopping
        : null;
    if (said != null) return Text(said, maxLines: 1, style: quiet);
    final bytes = row.bytes;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _coresSaid(context, row),
          maxLines: 1,
          style:
              row.kind == LoadRowKind.quiet || row.kind == LoadRowKind.outside
              ? quiet
              : theme.textTheme.bodySmall,
        ),
        if (memory)
          SizedBox(
            width: WindowMeasure.of(context)(_memoryColumn),
            child: Text(
              bytes == null ? '—' : formatBytes(words, bytes),
              maxLines: 1,
              textAlign: TextAlign.right,
              style: quiet,
            ),
          ),
      ],
    );
  }

  String _coresSaid(BuildContext context, LoadRow row) => switch (row.cores) {
    final cores? => loadCores(context, cores),
    null when widget.load?.cores == null => '…',
    null => '—',
  };

  /// What a device is called with its kind, «simulator iPhone 17», and by its
  /// identity too where another one shown goes by the same name.
  String _deviceName(AppLocalizations words, LoadRow row) =>
      _deviceNames[row.key] ?? _plainDeviceName(words, row);

  /// The start of a simulator's UDID, enough to find it in the block of
  /// devices: the whole of it would push the numbers off the row.
  static String? _deviceIdentity(LoadRow row) => switch (row.group) {
    MachineLoadGroup(isSimulator: true, :final device?) =>
      device.split('-').first,
    final group => group?.device,
  };

  static String _plainDeviceName(AppLocalizations words, LoadRow row) {
    final group = row.group;
    final isSimulator = group?.isSimulator ?? false;
    final name =
        row.lease?.title ??
        group?.title ??
        (isSimulator ? null : group?.device?.replaceAll('_', ' '));
    return switch (name) {
      final name? when isSimulator => words.machineLoadSimulator(name),
      final name? => words.machineLoadEmulator(name),
      null when isSimulator => words.machineLoadSimulatorUnnamed,
      null => words.machineLoadEmulatorUnnamed,
    };
  }

  String _label(AppLocalizations words, LoadRow row, {bool allQuiet = false}) {
    final group = row.group;
    switch (row.kind) {
      case LoadRowKind.session:
        return switch (row.session) {
          final session? => panelLabel(session),
          null => group?.sessionName ?? words.loadRunUnknownSession,
        };
      case LoadRowKind.rest:
        return words.machineLoadRest;
      case LoadRowKind.run:
        return switch (widget.runs[group?.token]?.run.label) {
          final name? => words.machineLoadRun(name),
          null => words.machineLoadRunUnnamed,
        };
      case LoadRowKind.bypass:
        return words.machineLoadBypass(_bypassName(words, row));
      case LoadRowKind.program || LoadRowKind.leftProgram:
        return _programName(words, row);
      case LoadRowKind.command:
        return words.machineLoadCommand;
      case LoadRowKind.device:
        final name = _deviceName(words, row);
        // Under its session it says no holder: the row over it does.
        if (row.session != null) return name;
        return switch (row.lease?.holder) {
          null => words.machineLoadNobodys(name),
          OwnerHolder() => words.machineLoadYours(name),
          final SessionHolder holder => words.machineLoadHeldBy(
            name,
            leaseHolderName(words, holder),
          ),
        };
      case LoadRowKind.simulatorService:
        return words.machineLoadSimulatorService;
      case LoadRowKind.routine:
        return words.machineLoadRoutine(_routineTitle(row));
      case LoadRowKind.terminal:
        return words.machineLoadTerminal(row.terminal?.name ?? '');
      case LoadRowKind.buildDaemon:
        return _programName(words, row);
      case LoadRowKind.leftovers:
        return words.machineLoadLeft;
      case LoadRowKind.saqlume:
        return 'saqlume';
      case LoadRowKind.app:
        return words.machineLoadApp;
      case LoadRowKind.console:
        return words.machineLoadConsole;
      case LoadRowKind.agents:
        return words.machineLoadAgents(switch (enumFromWireName(
          group?.name ?? '',
          AgentVendor.values,
        )) {
          final vendor? => vendorLabel(words, vendor),
          null => group?.name ?? '',
        });
      case LoadRowKind.quiet:
        return allQuiet
            ? words.machineLoadAllQuiet(row.parts.length)
            : words.machineLoadQuiet(row.parts.length);
      case LoadRowKind.outside:
        return words.machineLoadOutside;
    }
  }

  static String _routineTitle(LoadRow row) =>
      row.group?.title ?? row.group?.run ?? '';

  static String _programName(AppLocalizations words, LoadRow row) =>
      switch ((row.kind, row.group?.name)) {
        (LoadRowKind.buildDaemon, 'gradle') => words.processGradleDaemon,
        (LoadRowKind.buildDaemon, 'kotlin') => words.processKotlinDaemon,
        (_, final name) => name ?? '',
      };

  String _bypassName(AppLocalizations words, LoadRow row) =>
      switch (widget.bypassing[row.group?.runKey]?.command) {
        [final program, ...] => program.split('/').last,
        _ => words.machineLoadRunUnnamed,
      };

  /// The card of the row [key] as the block draws it now.
  Widget _card(BuildContext context, String key) {
    final words = AppLocalizations.of(context)!;
    final row = _drawn[key];
    if (row == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final session = row.kind == LoadRowKind.session ? row.session : null;
    final title = _isDevice(row) ? _deviceName(words, row) : _label(words, row);
    final group = row.group;
    final bytes = row.bytes;
    final cores = row.cores;
    final facts = <String>[
      if (row.gone)
        words.machineLoadCardGone
      else if (cores != null && bytes != null)
        words.machineLoadNumbers(
          loadCores(context, cores),
          formatBytes(words, bytes),
        )
      else if (bytes != null)
        formatBytes(words, bytes)
      else if (cores != null)
        words.machineLoadCores(loadCores(context, cores)),
      if (!row.gone)
        ...switch (row.kind) {
          LoadRowKind.session => [
            if (row.parts.firstOrNull case final most?)
              if ((most.cores ?? 0) > 0)
                words.machineLoadMostOf(_label(words, most)),
            if (session != null && !stopsWithItsTree(session))
              words.machineLoadCardEndedInAgents,
          ],
          LoadRowKind.rest => [words.machineLoadCardRest],
          LoadRowKind.run => [
            if (widget.runs[group?.token] case final run?)
              if (run.queue?.desk ?? widget.desk case final desk?)
                loadRunStanding(
                  words,
                  run.run,
                  places: desk.places,
                  now: clock.now(),
                ),
          ],
          LoadRowKind.program => const [],
          LoadRowKind.bypass => [words.machineLoadCardBypass],
          LoadRowKind.command => [words.machineLoadCardCommand],
          LoadRowKind.device => [
            if (group?.device == null)
              words.machineLoadCardUnknownDevice
            else if (row.lease == null)
              words.machineLoadCardNobodys,
          ],
          LoadRowKind.simulatorService => [
            words.machineLoadCardSimulatorService,
          ],
          LoadRowKind.routine || LoadRowKind.terminal => const [],
          LoadRowKind.buildDaemon => [words.processBuildDaemonFact],
          LoadRowKind.leftovers => [words.machineLoadCardLeft],
          LoadRowKind.leftProgram => [
            if (group?.sessionName case final name?)
              words.machineLoadCardLeftBy(name),
          ],
          LoadRowKind.saqlume ||
          LoadRowKind.app => [words.processNeverStoppedSaqlume],
          LoadRowKind.console => [words.processNeverStoppedTerminal],
          LoadRowKind.agents => [words.processNeverStoppedService],
          LoadRowKind.quiet => [words.machineLoadCardQuiet],
          LoadRowKind.outside => [
            words.machineLoadCardOutside,
            if (bytes == null) words.machineLoadCardOutsideUnknown,
          ],
        },
    ];
    final command = switch (row.kind) {
      LoadRowKind.run => widget.runs[group?.token]?.run.command,
      LoadRowKind.bypass => widget.bypassing[group?.runKey]?.command,
      _ => null,
    };
    return HoverCardSurface(
      children: [
        Text(
          title.isEmpty
              ? title
              : session == null
              ? '${title[0].toUpperCase()}${title.substring(1)}'
              : title,
          style: theme.textTheme.titleSmall?.copyWith(
            color: session == null
                ? null
                : sessionNameColour(context, session.id),
          ),
        ),
        if (command != null)
          Text(
            command.join(' '),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: cardPathStyle(theme),
          ),
        for (final fact in facts)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(fact, style: style),
          ),
        if (row.lease case final lease? when _isDevice(row) && !row.gone)
          LeaseFacts(lease, link: widget.link),
      ],
    );
  }

  List<Widget> _actions(BuildContext context, String key) {
    final row = _drawn[key];
    if (row == null || row.gone || _stopping(row)) return const [];
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final presses = widget.presses;
    final group = row.group;
    Widget power(String name, String tip, Act act, VoidCallback? onPressed) =>
        RowAction.sign(
          key: Key('load-$name-$key'),
          sign: AgentMark(AgentSign.power, color: theme.colorScheme.error),
          tooltip: tip,
          act: act,
          onPressed: onPressed,
        );
    switch (row.kind) {
      case LoadRowKind.session:
        final session = row.session;
        final stop = presses.onStopSession;
        if (session == null || stop == null || !stopsWithItsTree(session)) {
          return const [];
        }
        return [
          power(
            'stop-session',
            words.rowActionStopSession,
            Act(OwnerAction.sessionStop, session: session),
            () => stop(session),
          ),
        ];
      case LoadRowKind.run:
        final run = widget.runs[group?.token];
        final desk = run?.queue?.desk ?? widget.desk;
        // One that waits runs nothing: it has no press, and its card says its
        // place in the queue.
        if (run == null || desk == null || run.run is LoadWaiter) {
          return const [];
        }
        final pause = presses.onPauseRun;
        final stop = presses.onStopRun;
        return LoadDeskRows(
          LoadDeskView(
            desk: desk,
            queue: run.queue?.id,
            underWay: (_) => widget.runUnderWay?.call(run) ?? false,
            onPause: pause == null || run.queue != null
                ? null
                : (_, {required paused}) => pause(run, paused: paused),
            onStop: stop == null
                ? null
                : (_, {required kill}) => stop(run, kill: kill),
          ),
        ).cardPresses(context, run.run);
      case LoadRowKind.program ||
          LoadRowKind.bypass ||
          LoadRowKind.leftProgram ||
          LoadRowKind.buildDaemon:
        final stop = presses.onStopPrograms;
        if (stop == null || group == null || group.processes.isEmpty) {
          return const [];
        }
        final name = row.kind == LoadRowKind.bypass
            ? _bypassName(words, row)
            : _programName(words, row);
        return [
          power(
            'stop',
            group.processes.length > 1
                ? words.rowActionStopProcesses
                : words.rowActionStopProcess,
            const Act(OwnerAction.processPress, what: ActOf.stop),
            () => stop(row, name),
          ),
        ];
      case LoadRowKind.routine:
        final stop = presses.onStopRoutine;
        if (stop == null || group?.project == null || group?.run == null) {
          return const [];
        }
        return [
          power(
            'stop-routine',
            words.rowActionStopRoutineRun,
            const Act(OwnerAction.loadPress, what: ActOf.stop),
            () => stop(row, _routineTitle(row)),
          ),
        ];
      case LoadRowKind.device:
        final device = group?.device;
        if (device == null) return const [];
        final busy =
            _shuttingDown(row) ||
            (widget.deviceUnderWay?.call(device) ?? false);
        final drop = presses.onDrop;
        final seize = presses.onSeize;
        final handOver = presses.onHandOver;
        final off = presses.onShutDown;
        final name = _deviceName(words, row);
        return [
          if (row.lease case final lease?)
            ...leasePresses(
              context,
              lease,
              press: (act) => busy ? null : act,
              onDrop: drop == null ? null : () => drop(row, name),
              onSeize: seize == null ? null : () => seize(row, name),
              onHandOver: handOver == null
                  ? null
                  : (to) => handOver(row, name, to),
            ),
          if (off != null)
            power(
              'shut-down',
              words.rowActionShutDownDevice,
              const Act(OwnerAction.devicePress, what: ActOf.shutDown),
              busy ? null : () => off(row, name),
            ),
        ];
      case LoadRowKind.terminal:
        final show = presses.onShowTerminal;
        final terminal = row.terminal;
        if (show == null || terminal == null) return const [];
        return [
          RowAction.sign(
            key: Key('load-terminal-$key'),
            sign: AgentMark(
              AgentSign.shell,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            tooltip: words.rowActionShowTerminal,
            act: Act(OwnerAction.terminalOpen, row: terminal.id),
            onPressed: () => show(terminal.id),
          ),
        ];
      case LoadRowKind.rest ||
          LoadRowKind.command ||
          LoadRowKind.simulatorService ||
          LoadRowKind.leftovers ||
          LoadRowKind.saqlume ||
          LoadRowKind.app ||
          LoadRowKind.console ||
          LoadRowKind.agents ||
          LoadRowKind.quiet ||
          LoadRowKind.outside:
        return const [];
    }
  }
}

/// The machine's cores in one line: saqlume's, the others', the free.
class _LoadBar extends StatelessWidget {
  const _LoadBar(this.load);

  final MachineLoad load;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cpus = load.cpus.toDouble();
    final busy = (load.cores ?? 0).clamp(0.0, cpus);
    final own = (load.ownCores ?? 0).clamp(0.0, busy);
    final others = theme.colorScheme.onSurfaceVariant;
    final parts = [
      (
        own,
        theme.brightness == Brightness.dark
            ? const Color(0xFFD9A441)
            : const Color(0xFFB9801C),
      ),
      (busy - own, others.withValues(alpha: 0.6)),
      (cpus - busy, others.withValues(alpha: 0.18)),
    ];
    String said(double cores) => loadCores(context, cores);
    final height = WindowMeasure.of(context)(6);
    final label = words.machineLoadBarLabel(
      said(own),
      said(busy - own),
      said(cpus - busy),
    );
    return Tooltip(
      message: label,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              for (final (cores, colour) in parts)
                if ((cores * 100).round() case final flex when flex > 0)
                  Expanded(
                    flex: flex,
                    child: ColoredBox(
                      color: colour,
                      child: const SizedBox.expand(),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
