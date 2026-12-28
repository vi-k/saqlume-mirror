import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/model/agent_session.dart';
import '../../core/model/load_desk.dart';
import '../../core/model/load_pause.dart';
import '../../core/model/routine_task.dart';
import '../../l10n/app_localizations.dart';
import '../../tracker/tracker_model.dart' show TrackerRef;
import '../compact_block.dart';
import '../hover_card.dart';
import 'load_desk_rows.dart';

/// The heavy runs the helper's load desk hands places to (task 151): who
/// holds a place, who waits for one, what holds a place outside the queue,
/// and the owner's hand on it — the hold in the heading, the stop on a
/// holder's row and card.
///
/// Its rows are the newest desk, under the pointer too: a run that comes
/// stands in its place at once, and one that goes is gone at once — the
/// owner's word of 2026-12-14, «блоку прогонов не особо нужна заморозка».
/// What stays with a row is its card: a run keeps its key ([loadRunKey])
/// waiting and holding, the card is about the row of that key ([cardFor]) and
/// its stop is read by it, and the card closes once the row is gone
/// ([onCloseCard]), rather than show or stop another run.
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
    this.onPause,
    this.onMove,
    this.tasks = const [],
    this.awayReturn = AwayReturn.lower,
    this.onOpenTask,
    this.onDismissProblem,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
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

  /// Stops the run of a holder or one that stands, or kills one stopping
  /// already.
  final void Function(LoadRun run, {required bool kill})? onStop;

  /// Pauses a run by its token, or lets one that stands go on (task 152).
  final void Function(String token, {required bool paused})? onPause;

  /// Moves a waiting run by its token one up in the queue, or one down (task
  /// 526).
  final void Function(String token, {required bool up})? onMove;

  /// The periodic tasks as the helper sums them up: whether the run of one
  /// goes lowered, and what it does once the owner is back.
  final List<RoutineTaskSummary> tasks;

  /// What the settings say of a run once the owner is back; a task's own word
  /// goes before it.
  final AwayReturn awayReturn;

  /// Opens the tab of a periodic task, by its project and number: a press
  /// on the row of its run (task 152).
  /// Opens the tab of a routine whose run a row is.
  final void Function(String project, TrackerRef routine)? onOpenTask;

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

  /// Closes the panel's card: the row of [cardFor] went from the block. Called
  /// after the frame that drew the block without it, never during a build. A
  /// row that leaves the tree tells the pointer nothing as it goes, and the
  /// card would stand over the row that took its place.
  final VoidCallback? onCloseCard;

  /// Whether [key] is the key of a row of this block.
  static bool ownsKey(String? key) =>
      key != null &&
      (key.startsWith('run:') ||
          key.startsWith('outside:') ||
          key.startsWith('session_run:'));

  bool get cardOpen => ownsKey(cardFor);

  @override
  State<LoadDeskBlock> createState() => _LoadDeskBlockState();
}

class _LoadDeskBlockState extends State<LoadDeskBlock> {
  /// The keys of the rows the block drew last: the open card closes once its
  /// row is not among them. See [LoadDeskBlock.onCloseCard].
  Set<String> _drawn = const {};

  /// Whether a look at the open card's row waits for the end of the frame.
  bool _cardLookPending = false;

  /// Null while the helper keeps no desk.
  LoadDeskRows? _desk;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  void _follow() {
    final desk = widget.desk;
    if (desk == null) {
      _desk = null;
      return;
    }
    final view = LoadDeskView(
      desk: desk,
      problems: widget.problems,
      underWay: widget.underWay,
      sessionOf: widget.sessionOf,
      link: widget.link,
      home: widget.home,
      onHold: widget.onHold,
      onStop: widget.onStop,
      onPause: widget.onPause,
      onMove: widget.onMove,
      tasks: widget.tasks,
      awayReturn: widget.awayReturn,
      onOpenTask: widget.onOpenTask,
      onDismissProblem: widget.onDismissProblem,
      onHover: widget.onHover,
      cardFor: widget.cardFor,
    );
    switch (_desk) {
      case final rows?:
        rows.view = view;
      case null:
        _desk = LoadDeskRows(view);
    }
  }

  @override
  void didUpdateWidget(LoadDeskBlock old) {
    super.didUpdateWidget(old);
    _follow();
    // The card reads the desk as it builds: drawn again when what it reads
    // moved, and only then — a card drawn again draws nothing new otherwise.
    if (widget.cardOpen &&
        (old.desk != widget.desk ||
            old.beat != widget.beat ||
            old.awayReturn != widget.awayReturn ||
            !listEquals(old.tasks, widget.tasks) ||
            !mapEquals(old.problems, widget.problems))) {
      widget.onCardChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final desk = widget.desk;
    final drawnRows = _desk;
    if (desk == null || drawnRows == null) {
      _drawn = const {};
      if (widget.cardOpen) _lookAtCard();
      // Nothing heard yet is not a helper that keeps no desk.
      if (PanelIsWaiting.of(context)) {
        return CompactBlock(
          title: words.blockLoadDesk,
          empty: '',
          rows: const [],
        );
      }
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
    _drawn = drawnRows.keys;
    if (widget.cardOpen && !_drawn.contains(widget.cardFor)) _lookAtCard();
    final rows = drawnRows.entries(context);
    final bypassing = desk.bypassing;
    final hints = [
      if (desk.share case final share?)
        words.loadDeskShareHint(
          desk.places,
          share.cpus,
          loadShareMemory(words, share),
        ),
      if (bypassing > 0) words.loadDeskBypassingHint(bypassing),
    ];
    final heading = (
      // «Free» only for an idle desk the owner does not hold: beside
      // «held» the count says the same in fewer words, and the longer one
      // was never measured there. The runs past the queue are counted
      // whole after it: the block's name is cut instead (task 150).
      end:
          (desk.taken == 0 &&
                  desk.waiting.isEmpty &&
                  desk.standing.isEmpty &&
                  !desk.held
              ? words.loadDeskFree(desk.free, desk.places)
              : (desk.extra > 0
                        ? words.loadDeskTakenExtra(
                            desk.taken,
                            desk.places,
                            desk.extra,
                          )
                        : words.loadDeskTaken(desk.taken, desk.places)) +
                    (desk.waiting.isEmpty
                        ? ''
                        : words.loadDeskWaiting(desk.waiting.length))) +
          (bypassing == 0 ? '' : words.loadDeskBypassing(bypassing)),
      hint: hints.isEmpty ? null : hints.join('\n'),
      action: _holdAction(context, drawnRows),
    );
    return CompactBlock(
      title: words.blockLoadDesk,
      titleEnd: heading.end,
      titleEndHint: heading.hint,
      titleAction: heading.action,
      // A heading alone read as a folded block (the owner, 2026-12-28).
      empty: words.loadDeskNone,
      rows: rows,
    );
  }

  /// Closes the open card once the frame is drawn, if its row is still not
  /// among the rows drawn: the panel's close is a `setState`, and one during
  /// this build would throw.
  void _lookAtCard() {
    if (_cardLookPending) return;
    _cardLookPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cardLookPending = false;
      if (!mounted) return;
      if (widget.cardOpen && !_drawn.contains(widget.cardFor)) {
        widget.onCloseCard?.call();
      }
    });
  }

  /// The hold in the heading: «held» under its hint while the owner holds
  /// the queue, and the button that holds it or lets it go.
  static Widget? _holdAction(BuildContext context, LoadDeskRows rows) {
    final button = rows.holdButton(context);
    final held = rows.heldSign(context);
    if (held == null) return button;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [held, const SizedBox(width: 4), ?button],
    );
  }
}
