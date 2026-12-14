import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';

import '../../app/formatting.dart';
import '../../console/project_files.dart' show checkoutOf;
import '../../console/project_history.dart' show projectOf;
import '../../core/model/agent_session.dart';
import '../../core/model/load_desk.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/sign_beside.dart';
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markMoving, panelLabel;
import 'session_sections.dart' show sessionNameColour;
import 'vendor_mark.dart';

/// The memory a place's share gives, as the heading's hint and the card say
/// it: the number and its unit never on two lines.
String loadShareMemory(AppLocalizations words, LoadShare share) =>
    formatBytes(words, share.memoryMb * 1048576).replaceAll(' ', '\u00a0');

/// How a place's number is drawn in the mark column of the runs block.
enum LoadPlaceKind {
  /// A run holds the place and runs: solid green.
  running,

  /// A run is given the place and has not locked it yet: a green outline.
  taking,

  /// The owner stopped the run, and its wrapper has not exited: solid red.
  stopping,

  /// A run outside the queue holds the place, or a run is gone under the
  /// pointer: a quiet outline.
  outside,

  /// Not a place but a run's number in the queue: quiet, with no plate.
  queue,
}

/// A place's number in a small plate, or a waiting run's in the queue: the
/// mark column of the runs block. Drawn here rather than as a sign: a number
/// is words, and its plate says what holds the place.
class LoadPlaceMark extends StatelessWidget {
  const LoadPlaceMark(this.number, {super.key, required this.kind});

  final int number;
  final LoadPlaceKind kind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ground = theme.brightness;
    final quiet = quieted(theme, theme.textTheme.bodySmall)!.color!;
    final (Color? fill, Color? line, Color ink) = switch (kind) {
      LoadPlaceKind.running => (markMoving(ground), null, Colors.white),
      LoadPlaceKind.taking => (null, markMoving(ground), markMoving(ground)),
      LoadPlaceKind.stopping => (
        theme.colorScheme.error,
        null,
        theme.colorScheme.onError,
      ),
      LoadPlaceKind.outside => (null, quiet, quiet),
      LoadPlaceKind.queue => (null, null, quiet),
    };
    return Center(
      child: Container(
        width: 13,
        height: 13,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill,
          border: line == null ? null : Border.all(color: line),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          '$number',
          style: TextStyle(
            fontSize: 9,
            height: 1,
            fontWeight: FontWeight.w600,
            color: ink,
          ),
        ),
      ),
    );
  }
}

/// The group a row stood under when the block began holding still.
enum _Group { waiting, outside }

/// The heavy runs the helper's load desk hands places to (task 151): who
/// holds a place, who waits for one, what holds a place outside the queue,
/// and the owner's hand on it — the hold in the heading, the stop on a
/// holder's row and card.
///
/// It holds its rows still while the pointer is on it or on the card of one
/// of its rows, as the devices block does: a row stands in its cell and says
/// what the newest desk says of it; one gone is quiet where it was, and one
/// come waits at the end. A run keeps its key ([loadRunKey]) waiting and
/// holding, so a waiter given a place stays in its cell and shows its place.
class LoadDeskBlock extends StatefulWidget {
  const LoadDeskBlock({
    super.key,
    required this.desk,
    this.problems = const {},
    this.underWay,
    this.beat = 0,
    this.sessionOf,
    this.link,
    this.home = '',
    this.onHold,
    this.onStop,
    this.onDismissProblem,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
  });

  /// The desk as the screen shows it, the owner's presses laid over it; null
  /// when the helper keeps none.
  final LoadDesk? desk;

  /// What the presses could not do, by key: `hold`, or a run's token.
  final Map<String, String> problems;

  /// Whether the press of a key waits for its answer.
  final bool Function(String key)? underWay;

  /// Moves while runs hold or wait, so the block is drawn again and their
  /// time with it, with no new desk (R14).
  final int beat;

  /// The panel's row of the session with that id, if it has one: its name
  /// and the sign of its program.
  final AgentSession? Function(String id)? sessionOf;

  /// The way a card reaches a session's row; its `open` is a press on the
  /// row too.
  final SessionRowLink? link;

  /// The owner's home, written `~` on a card.
  final String home;

  /// Holds the queue, or lets it go.
  final void Function(bool held)? onHold;

  /// Stops a holder's run, or kills one stopping already.
  final void Function(LoadHolder holder, {required bool kill})? onStop;

  final void Function(String key)? onDismissProblem;

  /// The panel's card beside a row: the row's key while the pointer is on
  /// it, null as it leaves.
  final void Function(
    String? key,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The key of the row whose card is open, if the panel's open card is one
  /// of this block's.
  final String? cardFor;

  /// The desk moved while a card of this block is open: draw it again.
  final VoidCallback? onCardChanged;

  /// Whether [key] is the key of a row of this block.
  static bool ownsKey(String? key) =>
      key != null && (key.startsWith('run:') || key.startsWith('outside:'));

  bool get cardOpen => ownsKey(cardFor);

  @override
  State<LoadDeskBlock> createState() => _LoadDeskBlockState();
}

class _LoadDeskBlockState extends State<LoadDeskBlock> {
  /// The rows as they stood when the pointer came over the block, each with
  /// the line it stood under, and nothing while the pointer is away.
  List<({String key, _Group? group})>? _held;

  bool _pointerInside = false;

  /// The last word of each row the block drew: a row gone under the pointer,
  /// or under its open card, is drawn from it.
  final Map<String, LoadDeskRow> _seen = {};

  /// The project and the checkout of each folder runs were started in, as
  /// git leaves them: read once per folder.
  final Map<String, ({String project, String? copy})> _where = {};

  @override
  void didUpdateWidget(LoadDeskBlock old) {
    super.didUpdateWidget(old);
    // The card reads the desk as it builds: drawn again when what it reads
    // moved, and only then — a card drawn again draws nothing new otherwise.
    if (widget.cardOpen &&
        (old.desk != widget.desk ||
            old.beat != widget.beat ||
            !mapEquals(old.problems, widget.problems))) {
      widget.onCardChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final desk = widget.desk;
    if (desk == null) {
      _held = null;
      return CompactBlock(
        title: words.blockLoadDesk,
        empty: '',
        // One line in the narrowest panel; the whole sentence over it.
        rows: [
          CompactRow(
            key: const ValueKey('load-no-desk'),
            label: words.loadDeskNoDeskShort,
            hint: words.loadDeskNoDesk,
            dimmed: true,
          ),
        ],
      );
    }
    if (!_pointerInside && !widget.cardOpen) _held = null;
    final shown = _shown(desk);
    if (_held == null && !widget.cardOpen) {
      final keys = {for (final entry in shown) entry.row.key};
      _seen.removeWhere((key, _) => !keys.contains(key));
    }
    final rows = _rows(context, words, desk, shown);
    final heading = (
      // «Free» only for an idle desk the owner does not hold: beside
      // «held» the count says the same in fewer words, and the longer one
      // was never measured there.
      end: desk.taken == 0 && desk.waiting.isEmpty && !desk.held
          ? words.loadDeskFree(desk.free, desk.places)
          : words.loadDeskTaken(desk.taken, desk.places) +
                (desk.waiting.isEmpty
                    ? ''
                    : words.loadDeskWaiting(desk.waiting.length)),
      hint: switch (desk.share) {
        final share? => words.loadDeskShareHint(
          desk.places,
          share.cpus,
          loadShareMemory(words, share),
        ),
        null => null,
      },
      action: _holdAction(context, words, desk),
    );
    return MouseRegion(
      onEnter: (_) {
        _pointerInside = true;
        setState(
          () => _held ??= [
            for (final entry in shown) (key: entry.row.key, group: entry.group),
          ],
        );
      },
      onExit: (_) {
        if (!mounted) return;
        _pointerInside = false;
        if (widget.cardOpen) return;
        setState(() {});
      },
      child: rows.isEmpty
          ? CompactBlock.body(
              title: words.blockLoadDesk,
              titleEnd: heading.end,
              titleEndHint: heading.hint,
              titleAction: heading.action,
              body: const SizedBox.shrink(),
            )
          : CompactBlock(
              title: words.blockLoadDesk,
              titleEnd: heading.end,
              titleEndHint: heading.hint,
              titleAction: heading.action,
              framed: _held != null,
              empty: '',
              rows: rows,
            ),
    );
  }

  /// The rows to draw, in order: each with whether the desk still has it
  /// and the line it stands under.
  List<({LoadDeskRow row, bool alive, _Group? group})> _shown(LoadDesk desk) {
    final holders = [...desk.holders]
      ..sort((a, b) => a.place.compareTo(b.place));
    final waiting = [...desk.waiting]
      ..sort((a, b) => a.position.compareTo(b.position));
    final sorted = <({LoadDeskRow row, _Group? group})>[
      for (final holder in holders) (row: holder, group: null),
      for (final (index, waiter) in waiting.indexed)
        (row: waiter, group: index == 0 ? _Group.waiting : null),
      for (final (index, row) in desk.outside.indexed)
        (row: row, group: index == 0 ? _Group.outside : null),
    ];
    final now = {for (final entry in sorted) entry.row.key: entry.row};
    _seen.addAll(now);
    final held = _held;
    if (held == null) {
      return [
        for (final entry in sorted)
          (row: entry.row, alive: true, group: entry.group),
      ];
    }
    final heldKeys = {for (final cell in held) cell.key};
    return [
      for (final cell in held)
        if (now[cell.key] ?? _seen[cell.key] case final row?)
          (row: row, alive: now.containsKey(cell.key), group: cell.group),
      for (final entry in sorted)
        if (!heldKeys.contains(entry.row.key))
          (row: entry.row, alive: true, group: null),
    ];
  }

  List<CompactEntry> _rows(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    List<({LoadDeskRow row, bool alive, _Group? group})> shown,
  ) {
    final theme = Theme.of(context);
    final drawn = {for (final entry in shown) entry.row.key};
    final problems = widget.problems;
    return [
      if (!desk.files)
        CompactRow(
          key: const ValueKey('load-no-files'),
          label: words.loadDeskNoFiles,
          wraps: true,
          dimmed: true,
          mark: AgentMark(
            AgentSign.info,
            size: 12,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      if (problems[loadDeskHoldKey] case final said?)
        _problem(context, loadDeskHoldKey, said),
      // A run's sentence whose row the block does not draw: it ended.
      for (final MapEntry(:key, :value) in problems.entries)
        if (key != loadDeskHoldKey && !drawn.contains(loadRunKey(key)))
          _problem(context, key, value),
      for (final entry in shown) ...[
        _row(context, words, desk, entry.row, entry.alive, entry.group),
        if (entry.row case LoadRun(:final token) when problems[token] != null)
          _problem(context, token, problems[token]!),
      ],
    ];
  }

  CompactRow _problem(BuildContext context, String key, String said) =>
      CompactRow(
        key: ValueKey('load-problem-$key'),
        label: said,
        failure: true,
        wraps: true,
        trailing: switch (widget.onDismissProblem) {
          final dismiss? => RowAction.sign(
            key: Key('load-problem-dismiss-$key'),
            sign: AgentMark(
              AgentSign.cross,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            tooltip: AppLocalizations.of(context)!.rowActionDismiss,
            onPressed: () => dismiss(key),
          ),
          null => null,
        },
      );

  CompactRow _row(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    LoadDeskRow row,
    bool alive,
    _Group? group,
  ) {
    final groupLabel = switch (group) {
      _Group.waiting => words.loadDeskWaitingGroup,
      _Group.outside => words.loadDeskOutsideGroup,
      null => null,
    };
    final key = row.key;
    final hover = widget.onHover == null
        ? null
        : (bool inside, Rect rect) => widget.onHover!(
            inside ? key : null,
            rect,
            inside ? (context) => _card(context, key) : null,
            inside ? _actions(key) : null,
          );
    return switch (row) {
      LoadRun() => _runRow(
        context,
        words,
        desk,
        row,
        alive: alive,
        groupLabel: groupLabel,
        onHover: hover,
      ),
      LoadTakenPlace(:final place, :final label) => CompactRow(
        key: ValueKey(key),
        mark: LoadPlaceMark(place, kind: LoadPlaceKind.outside),
        label: label ?? words.loadOutsideUnlabelled,
        dimmed: true,
        startsGroup: groupLabel != null,
        groupLabel: groupLabel,
        lit: widget.cardFor == key,
        onHover: hover,
      ),
    };
  }

  CompactRow _runRow(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    LoadRun run, {
    required bool alive,
    required String? groupLabel,
    required void Function(bool inside, Rect rect)? onHover,
  }) {
    final theme = Theme.of(context);
    final quiet = quieted(theme, theme.textTheme.bodySmall);
    final now = clock.now();
    final known = _sessionRow(run);
    final name = _name(words, run);
    final (mark, said, sayStyle) = switch (run) {
      LoadHolder(:final place, :final heldSince, :final stopping) => (
        LoadPlaceMark(
          place,
          kind: !alive
              ? LoadPlaceKind.outside
              : stopping
              ? LoadPlaceKind.stopping
              : heldSince == null
              ? LoadPlaceKind.taking
              : LoadPlaceKind.running,
        ),
        !alive
            ? words.loadRunEnded
            : stopping
            ? words.loadRunStopping
            : heldSince == null
            ? words.loadRunTaking
            : formatDuration(words, now.difference(heldSince)),
        alive && stopping
            ? quiet?.copyWith(color: theme.colorScheme.error)
            : quiet,
      ),
      LoadWaiter(:final position, :final since) => (
        LoadPlaceMark(position, kind: LoadPlaceKind.queue),
        alive
            ? formatDuration(words, now.difference(since))
            : words.loadRunLeft,
        quiet,
      ),
    };
    final key = run.key;
    final waitsForHold =
        alive && run is LoadWaiter && desk.held && desk.free > 0;
    final button = alive && run is LoadHolder
        ? _stopButton(context, words, run, inCard: false)
        : null;
    return CompactRow(
      key: ValueKey(key),
      mark: mark,
      lead: name,
      leadIsSession: true,
      leadColour: run.session == null && run.sessionName == null
          ? quiet?.color
          : sessionNameColour(context, run.session),
      nameMark: switch (known) {
        final row? when VendorMark.draws(row.vendor) => VendorMark(
          row.vendor,
          color: alive
              ? programMarkColour(theme, row.vendor)
              : quietIn(
                  theme,
                  theme.textTheme.bodySmall,
                  null,
                  further: true,
                )!.color!,
          size:
              VendorMark.sideOf(row.vendor) *
              VendorMark.scaleBeside(
                smaller(theme, theme.textTheme.bodySmall)?.fontSize,
              ),
        ),
        _ => null,
      },
      label: _what(words, run),
      dimmed: !alive,
      startsGroup: groupLabel != null,
      groupLabel: groupLabel,
      lit: widget.cardFor == key,
      onTap: switch ((known, widget.link)) {
        (final row?, final link?) => () => link.open(row.id),
        _ => null,
      },
      onHover: onHover,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (waitsForHold) ...[
            Tooltip(
              key: Key('load-waits-for-hold-${run.token}'),
              message: words.loadRunWaitsForHold,
              waitDuration: buttonTooltipWait,
              child: SignBeside(
                style: quiet,
                child: AgentMark(
                  AgentSign.pause,
                  size: 9,
                  color: headingByTheOwner(theme.brightness),
                ),
              ),
            ),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              said,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: sayStyle,
            ),
          ),
          ?button,
        ],
      ),
    );
  }

  /// The stop of a holder, or the turning of its press under way.
  Widget? _stopButton(
    BuildContext context,
    AppLocalizations words,
    LoadHolder holder, {
    required bool inCard,
  }) {
    final stop = widget.onStop;
    if (stop == null) return null;
    if (widget.underWay?.call(holder.token) ?? false) {
      return inCard ? null : _turning(context, holder.token);
    }
    return RowAction.sign(
      key: Key(
        inCard ? 'load-card-stop-${holder.token}' : 'load-stop-${holder.token}',
      ),
      sign: AgentMark(
        AgentSign.power,
        color: Theme.of(context).colorScheme.error,
      ),
      tooltip: holder.stopping
          ? words.rowActionKillRun
          : words.rowActionStopRun,
      onPressed: () => stop(holder, kill: holder.stopping),
    );
  }

  /// The hold in the heading: «held» under its hint while the owner holds
  /// the queue, and the button that holds it or lets it go.
  Widget? _holdAction(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
  ) {
    final theme = Theme.of(context);
    final owner = headingByTheOwner(theme.brightness);
    // The heading's size, as the count beside it.
    final style = theme.textTheme.labelSmall?.copyWith(color: owner);
    final hold = widget.onHold;
    final busy = widget.underWay?.call(loadDeskHoldKey) ?? false;
    final Widget? button = hold == null
        ? null
        : busy
        ? SizedBox.fromSize(
            key: const Key('load-busy-hold'),
            size: BlockAction.size,
            child: Center(child: _spinner(theme)),
          )
        : BlockAction.sign(
            key: const Key('load-hold'),
            sign: AgentMark(
              desk.held ? AgentSign.play : AgentSign.pause,
              size: 12,
            ),
            tooltip: desk.held
                ? words.rowActionReleaseQueue
                : words.rowActionHoldQueue,
            onPressed: () => hold(!desk.held),
          );
    if (!desk.held) return button;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: words.loadDeskHeldHint,
          waitDuration: buttonTooltipWait,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SignBeside(
                style: style,
                child: AgentMark(AgentSign.pause, size: 10, color: owner),
              ),
              const SizedBox(width: 3),
              Text(words.loadDeskHeld, maxLines: 1, style: style),
            ],
          ),
        ),
        const SizedBox(width: 4),
        ?button,
      ],
    );
  }

  Widget _turning(BuildContext context, String key) => SizedBox(
    key: Key('load-busy-$key'),
    width: 22,
    height: rowActionHeight,
    child: Center(child: _spinner(Theme.of(context))),
  );

  Widget _spinner(ThemeData theme) => SizedBox(
    width: 10,
    height: 10,
    child: CircularProgressIndicator(
      strokeWidth: 1.5,
      color: quieted(theme, theme.textTheme.bodySmall)?.color,
    ),
  );

  AgentSession? _sessionRow(LoadRun run) => switch (run.session) {
    final id? => widget.sessionOf?.call(id),
    null => null,
  };

  /// The session's name as the window calls it: its row's, the helper's when
  /// the panel has no row, or that it is not known.
  String _name(AppLocalizations words, LoadRun run) =>
      switch (_sessionRow(run)) {
        final row? => panelLabel(row),
        null => run.sessionName ?? words.loadRunUnknownSession,
      };

  /// «label · command · project · copy»: the command only when it is not the
  /// label, which it is for a run started without one.
  String _what(AppLocalizations words, LoadRun run) {
    final command = run.command.join(' ');
    final what = command == run.label ? run.label : '${run.label} · $command';
    final (:project, :copy) = _whereOf(run.cwd);
    return words.loadRunWhat(
      what,
      copy == null ? project : words.loadRunWhere(project, copy),
    );
  }

  /// The project of [cwd] by git, whichever worktree or subfolder of it the
  /// run was started in, and the worktree's name when it is not the main
  /// checkout.
  ({String project, String? copy}) _whereOf(String cwd) => _where.putIfAbsent(
    cwd,
    () {
      final project = projectOf(cwd);
      final checkout = checkoutOf(
        cwd,
        exists: (path) =>
            FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
      );
      return (
        project: _base(project),
        copy: checkout == null || checkout == project ? null : _base(checkout),
      );
    },
  );

  static String _base(String path) {
    final trimmed = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    return trimmed.substring(trimmed.lastIndexOf('/') + 1);
  }

  /// The row of [key] as the newest desk has it, or as it was last seen.
  ({LoadDeskRow row, bool alive})? _rowOf(String key) {
    final desk = widget.desk;
    final rows = <LoadDeskRow>[
      ...?desk?.holders,
      ...?desk?.waiting,
      ...?desk?.outside,
    ];
    for (final row in rows) {
      if (row.key == key) return (row: row, alive: true);
    }
    return switch (_seen[key]) {
      final row? => (row: row, alive: false),
      null => null,
    };
  }

  Widget _card(BuildContext context, String key) {
    final words = AppLocalizations.of(context)!;
    final found = _rowOf(key);
    final desk = widget.desk;
    if (found == null || desk == null) return const SizedBox.shrink();
    final row = found.row;
    return LoadRunHoverCard(
      row: row,
      alive: found.alive,
      places: desk.places,
      share: desk.share,
      waitsForHold: desk.held && desk.free > 0,
      who: switch (row) {
        LoadRun() => _name(words, row),
        LoadOutsideRow() => null,
      },
      session: switch (row) {
        LoadRun() => _sessionRow(row)?.id,
        LoadOutsideRow() => null,
      },
      link: widget.link,
      home: widget.home,
      now: clock.now(),
    );
  }

  /// The stop along the card's edge, read as the card builds: the desk moves
  /// while it is open.
  RowCardActions _actions(String key) => RowCardActions((context) {
    final found = _rowOf(key);
    if (found == null || !found.alive) return const [];
    return switch (found.row) {
      final LoadHolder holder => [
        ?_stopButton(
          context,
          AppLocalizations.of(context)!,
          holder,
          inCard: true,
        ),
      ],
      LoadWaiter() || LoadTakenPlace() => const [],
    };
  });
}
