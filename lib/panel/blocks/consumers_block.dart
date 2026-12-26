import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/incident.dart';
import '../../core/model/settings.dart';
import '../../core/model/snapshot.dart';
import '../../l10n/app_localizations.dart';
import '../compact_block.dart';
import 'agent_marks.dart';
import 'session_sections.dart' show sessionNameColour;
import 'vendor_mark.dart';

/// How long the owner can make the list of processes: five, seven or ten, by
/// his word of 2026-09-22.
///
/// Five is the glance — «who is eating the machine» is answered at the top of
/// the list, and the rows under it are paid for in room the blocks below give
/// up. Seven is what the block had before he shortened it, and ten is for when
/// he is looking for something rather than glancing; fifteen and twenty came
/// with the switch, by the owner's word of 2026-11-11: «в меню процессов
/// сделать один пункт "Показывать процессов:", а на следующей строке сделать
/// переключатель: 5/7/10/15/20». Steps rather than a number he types: this is
/// a panel, and a press is the whole interaction it affords. Offered in the
/// block's ⋯ — see `processRowItems`.
///
/// The longest of these is what the helper composes every cycle whatever length
/// is asked for — `LiveHelperDaemon.readyConsumerCount` — so that a press is
/// answered with the rows rather than with a wait for the next cycle. A longer
/// step added here without that side knowing would wait for one.
const processRowChoices = [5, 7, 10, 15, 20];

/// The processes one row of the list stands for: one, or every process of one
/// program in one session — the owner's word of 2026-11-06, «давай объединим
/// в процессах одинаковые процессы одной сессии. будем писать x3, а в
/// карточке отдельно по каждой». Eight `node` of one session told apart by
/// pid were eight rows saying the same name after the same session, and the
/// rows below them went off the list.
///
/// A process no session claimed stays a row of its own: two `node` of nobody's
/// may be two programs that happen to share a name, and nothing on the row
/// would say which.
class ProcessGroup {
  const ProcessGroup(this.members) : assert(members.length > 0);

  /// The processes, in the list's order: the busiest first.
  final List<TopConsumer> members;

  /// The process that speaks for the row: its name, its session and its pin
  /// are every member's.
  TopConsumer get lead => members.first;

  /// See [ConsumersBlock.rowKey].
  String get key => ConsumersBlock.rowKey(lead);
}

/// Who is using the machine right now.
///
/// The question the owner could not answer by hand: a daemon sat at half a core
/// for hours and nothing on screen named a single process. Here it is named
/// without opening anything.
class ConsumersBlock extends StatefulWidget {
  const ConsumersBlock({
    super.key,
    required this.consumers,
    this.incidents = const [],
    this.notRunning = const [],
    this.hidden = 0,
    this.vendorOf,
    this.rows = defaultCompactProcessRows,
    this.rowsComing = false,
    this.onHover,
    this.onSetPin,
    this.onStop,
    this.onHoverPinned,
    this.cardFor,
    this.pinnedCardFor,
  });

  final List<TopConsumer> consumers;

  /// The row whose card the panel has open, by [rowKey], and nothing while no
  /// card of this block's process rows is open. The pointer can be on the card
  /// rather than on the row, and the row is still the one it is about: it
  /// stays lit, and the list stays held.
  ///
  /// Not the row the pointer last came onto. On its way to a button low in the
  /// card the pointer crosses the rows under the card's own, and the card does
  /// not follow it there.
  final String? cardFor;

  /// The pinned program with nothing running whose card the panel has open.
  /// Its own rather than a [cardFor]: that line is not a process, and a name
  /// is not a row of the machine's.
  final String? pinnedCardFor;

  /// Whether the panel's card is open on one of this block's rows.
  bool get cardOpen => cardFor != null || pinnedCardFor != null;

  /// What tells one row from another for the sake of its card: two processes
  /// of one program are two rows and one name, and the card belongs to the row
  /// under the pointer rather than to both.
  ///
  /// Unless they are of one session: those are one row, `node ×3` — see
  /// [ProcessGroup] and [TopConsumer.rowKey].
  static String rowKey(TopConsumer consumer) => consumer.rowKey;

  /// Pinned programs with nothing of that name running, and how many pinned
  /// processes did not fit the room the list has. Both come from the helper,
  /// which is the only side that sees every process there is.
  final List<String> notRunning;
  final int hidden;

  /// The program the session of a process runs in, while the panel has a row
  /// for it: a process of a session wears its mark, as the session's row
  /// does. The owner's word of 2026-10-24: «можем процессам из сессий
  /// добавлять значок claude и codex?».
  final AgentVendor? Function(TopConsumer consumer)? vendorOf;

  /// How long the list he asked for is — not how long it turned out to be.
  ///
  /// Read to know when the list being held under the pointer is no longer
  /// the list he wants. The rows come from the helper, which is the only side
  /// that sees every process; this is the number it was asked for.
  final int rows;

  /// Whether the list of [rows] is still on its way from the helper: shown
  /// from the press on, its rows come with the helper's answer. The list
  /// under the pointer meanwhile is not the one he asked for, so it is not
  /// held — and the one that arrives is held then.
  final bool rowsComing;

  /// The owner pins a program to the top of the list, or lets it go.
  final void Function(String programName, {required bool pinned})? onSetPin;

  /// The owner asks to stop one process. Offered on his own processes only:
  /// another user's the helper cannot signal at all — it runs without root, and
  /// the kernel answers `EPERM`. A button that cannot keep its promise does not
  /// appear.
  final void Function(List<TopConsumer> processes)? onStop;

  /// The pointer came over this row, or left every row.
  ///
  /// The row itself rather than its place: the list holds still while the
  /// pointer is over it, so the row under the pointer is the row that was there
  /// when it stopped, and it can be handed over as itself.
  ///
  /// The place goes with it for the one case that has nothing better — a helper
  /// too old to say which process a row is. There the block holds the list by
  /// position and the card reads the same position, so the two still agree.
  ///
  /// [RowCardActions] are the row's buttons for the panel's card, when the row
  /// hands them over.
  ///
  /// The processes as the row holds them: one, or the several of one session
  /// it counts — see [ProcessGroup].
  final void Function(
    ProcessGroup? processes,
    int? place,
    Rect row,
    RowCardActions? actions,
  )?
  onHover;

  /// The pointer came over the line of a pinned program with nothing running,
  /// or left it. [RowCardActions] are the line's button for the panel's card:
  /// the pin that put it in the list, and the way back out.
  final void Function(String? program, Rect row, RowCardActions? actions)?
  onHoverPinned;

  /// What is open right now, so a process a rule is complaining about is marked
  /// where the owner is already looking. Without it the panel says «something is
  /// wrong» in one block and «here is who is busy» in another, and leaves him to
  /// join the two by reading.
  final List<Incident> incidents;

  @override
  State<ConsumersBlock> createState() => _ConsumersBlockState();
}

class _ConsumersBlockState extends State<ConsumersBlock> {
  /// The rows as they stood when the pointer came over the block — and nothing
  /// while the pointer is away.
  ///
  /// The list is sorted by load and rebuilt every five seconds, and a process
  /// may end at any moment: the row the owner was reading used to slide away or
  /// vanish under his hand, and the card that answered about it started
  /// answering about somebody else. So while the pointer is here, no row comes,
  /// goes or changes place.
  ///
  /// What does not freeze is the numbers. Each held row still takes its load and
  /// its memory from the newest snapshot, because a still number under a live
  /// heading is a lie, and this project has already had to unpick one. Nor a
  /// program he pinned or let go himself — see [_asked].
  ({List<TopConsumer> rows, List<String> notRunning, int hidden})? _held;

  /// Whether the pointer is on the block at all, which is not the same question
  /// as whether anything is being held.
  ///
  /// The two part company for one moment: the owner presses the control in the
  /// heading, and the list he is holding is no longer the list he asked for. The
  /// hold is let go there and taken again on the list that answers him — and
  /// both of those happen with the pointer still here, so something has to
  /// remember that it is.
  bool _pointerInside = false;

  /// The programs he pinned or let go while the list was held, each with which
  /// of the two he asked for.
  ///
  /// The hold keeps the list still for his eye, and his own press is the one
  /// thing it must not keep still: he asked for the program to go up among the
  /// pinned or back among the rest, so he is ready for its rows to leave from
  /// under the pointer — his word, 2026-09-27. They move once the list wears
  /// the pin, which is at the press (`AppController.topConsumers`), see
  /// [_answered], and nothing else in the list moves with them.
  final _asked = <String, bool>{};

  /// The programs whose rows moved on his press while the list is held, each
  /// with the pin they moved for. If the list stops wearing it — the helper
  /// refused — they move back to where the list has them, as they moved.
  final _movedFor = <String, bool>{};

  @override
  void didUpdateWidget(ConsumersBlock old) {
    super.didUpdateWidget(old);
    // The card the list was held for closed with the pointer elsewhere: the
    // hold ends as it would have when the pointer left — in [build], which
    // follows this by construction. See [_settleHold].
    if (old.cardOpen && !widget.cardOpen && !_pointerInside) return;
    // The pointer on the card of a row is the hand still on that row: the list
    // is held for it, and a pin he presses in the card moves its rows here as
    // one pressed on the row did.
    if (!_pointerInside && !widget.cardOpen) return;
    if (widget.rows != old.rows) {
      // He asked for a different list, so the one under his pointer is not the
      // one he wants to look at. No `setState`: a rebuild follows this by
      // construction.
      _held = null;
      _asked.clear();
      _movedFor.clear();
      return;
    }
    // The list he asked for has arrived. Hold it the way it would have been held
    // had he come to the block now, rather than leaving it live under a pointer
    // that never left.
    if (widget.rowsComing) return;
    if (_held == null &&
        (old.rowsComing || !identical(widget.consumers, old.consumers))) {
      _held = _standing();
    }
    final held = _held;
    if (held == null || (_asked.isEmpty && _movedFor.isEmpty)) return;
    final answered = {
      for (final MapEntry(key: program, value: pinned) in _asked.entries)
        if (_answered(program, pinned: pinned)) program,
      for (final MapEntry(key: program, value: pinned) in _movedFor.entries)
        if (!_answered(program, pinned: pinned)) program,
    };
    if (answered.isEmpty) return;
    var rows = held.rows;
    for (final program in answered) {
      final pinned = _asked.remove(program);
      if (pinned == null) {
        _movedFor.remove(program);
      } else {
        _movedFor[program] = pinned;
      }
      rows = _movedToItsPlace(rows, program);
    }
    _held = (
      rows: rows,
      // A pin let go on a program that is not running takes its line away with
      // it; every other line stays as the hold found it.
      notRunning: [
        for (final program in held.notRunning)
          if (!answered.contains(program) ||
              widget.notRunning.contains(program))
            program,
        for (final program in widget.notRunning)
          if (answered.contains(program) && !held.notRunning.contains(program))
            program,
      ],
      hidden: widget.hidden,
    );
  }

  /// Whether the list wears a pin: every row of the program wears the pin he
  /// asked for. The controller lays it on from the press, in the order the
  /// helper will give it, and the helper composes the list again on a pin
  /// rather than waiting for the next measurement — so the rows can move on
  /// it.
  bool _answered(String program, {required bool pinned}) {
    final rowsSayIt = !widget.consumers.any(
      (consumer) =>
          consumer.programName == program && consumer.pinned != pinned,
    );
    final lineSaysIt = pinned || !widget.notRunning.contains(program);
    return rowsSayIt && lineSaysIt;
  }

  /// The held rows with those of [program] taken out and stood where the new
  /// list has them; every other row stays where the hold keeps it. Where among
  /// the held rows is [placeAmongHeld]'s to say.
  ///
  /// The list keeps its length. A pin can bring more rows of the program than
  /// were showing, and the rows that makes room for leave from the bottom — the
  /// ones the new list no longer has; a pin let go can take the program off
  /// the list altogether, and the next of the new list fills its room.
  List<TopConsumer> _movedToItsPlace(List<TopConsumer> held, String program) {
    // Without identities the hold goes by place, and a place has no program
    // to move.
    if (held.any((consumer) => consumer.identity == null)) return held;
    final fresh = widget.consumers;
    bool ofProgram(TopConsumer consumer) => consumer.programName == program;
    bool inFresh(TopConsumer consumer) =>
        fresh.any((next) => next.identity == consumer.identity);
    final rank = {
      for (final (index, consumer) in fresh.indexed) ?consumer.identity: index,
    };
    final kept = [
      for (final consumer in held)
        if (!ofProgram(consumer)) consumer,
    ];
    final first = fresh.indexWhere(ofProgram);
    final at = first < 0
        ? kept.length
        : placeAmongHeld(kept, first, (consumer) => rank[consumer.identity]);
    final moved = [
      ...kept.take(at),
      for (final consumer in fresh)
        if (ofProgram(consumer)) consumer,
      ...kept.skip(at),
    ];
    while (moved.length > held.length) {
      final pushedOut = moved.lastIndexWhere((consumer) => !inFresh(consumer));
      if (pushedOut < 0) break;
      moved.removeAt(pushedOut);
    }
    for (final next in fresh) {
      if (moved.length >= held.length) break;
      if (!moved.any((consumer) => consumer.identity == next.identity)) {
        moved.add(next);
      }
    }
    return moved;
  }

  /// The press on a pin, remembered while the list is held so that the answer
  /// can move the rows. See [_asked].
  void _setPin(String program, {required bool pinned}) {
    if (_held != null) {
      _asked[program] = pinned;
    }
    widget.onSetPin!(program, pinned: pinned);
  }

  /// The rows exactly as the block is drawing them, for the hold to keep: the
  /// processes of a row one after another, in the row's place.
  ({List<TopConsumer> rows, List<String> notRunning, int hidden})
  _standing() => (
    rows: [
      for (final row in _drawn())
        for (final member in row.members) member.consumer,
    ],
    // Held with the rest of the list: a pinned program that ends while the
    // pointer is here would otherwise move from a row to a name under it, which
    // is the composition changing under the hand.
    notRunning: widget.notRunning,
    hidden: widget.hidden,
  );

  /// The rows to draw, and whether each is still running.
  ///
  /// A held row is matched to the newest snapshot by identity — the pid and the
  /// moment it started — so it keeps its place while its numbers move. One that
  /// the machine no longer has keeps its place too, and says it has ended rather
  /// than disappearing out from under the pointer.
  List<({TopConsumer consumer, bool alive})> _rows() {
    final fresh = widget.consumers;
    final held = _held;
    if (held == null) {
      return [for (final consumer in fresh) (consumer: consumer, alive: true)];
    }
    final byIdentity = {
      for (final consumer in fresh) ?consumer.identity: consumer,
    };
    return [
      for (final (place, consumer) in held.rows.indexed)
        _merged(consumer, place, byIdentity, fresh),
    ];
  }

  ({TopConsumer consumer, bool alive}) _merged(
    TopConsumer held,
    int place,
    Map<String, TopConsumer> byIdentity,
    List<TopConsumer> fresh,
  ) {
    if (held.identity case final identity?) {
      final live = byIdentity[identity];
      return (consumer: live ?? held, alive: live != null);
    }
    // A helper too old to say which process a row is leaves nothing to match by,
    // so the place is all there is — which is what this block read before it had
    // anything better. The list still holds its length and its order; only the
    // claim that a row is the same row is weaker.
    return place < fresh.length
        ? (consumer: fresh[place], alive: true)
        : (consumer: held, alive: false);
  }

  /// The rows as the block draws them: [_rows] with the processes of one
  /// program in one session gathered into one row, in the place of the
  /// busiest of them — see [ProcessGroup].
  ///
  /// A live list is then ordered by what each row holds together, within the
  /// group of rows it stands in: three `node` at a third of a core each are a
  /// core, and that is what the row says at its edge. A held list keeps its
  /// order — no row changes place under the pointer.
  List<_DrawnRow> _drawn() {
    final drawn = <_DrawnRow>[];
    final byKey = <String, _DrawnRow>{};
    for (final row in _rows()) {
      final consumer = row.consumer;
      // Without an identity a row is held by its place, and a place is one
      // process: nothing gathers there.
      if (consumer.sessionId == null || consumer.identity == null) {
        drawn.add(_DrawnRow([row]));
        continue;
      }
      final key = ConsumersBlock.rowKey(consumer);
      if (byKey[key] case final gathered?) {
        gathered.members.add(row);
        continue;
      }
      final next = _DrawnRow([row]);
      byKey[key] = next;
      drawn.add(next);
    }
    if (_held != null || drawn.every((row) => row.members.length == 1)) {
      return drawn;
    }
    final places = {for (final (place, row) in drawn.indexed) row: place};
    return drawn..sort((a, b) {
      final group = a.lead.group.index.compareTo(b.lead.group.index);
      if (group != 0) return group;
      final load = b.cpuCores.compareTo(a.cpuCores);
      return load != 0 ? load : places[a]!.compareTo(places[b]!);
    });
  }

  /// The buttons a process row hands its card, and nothing when the block was
  /// given nothing to do to a process.
  ///
  /// By [ConsumersBlock.rowKey] rather than by the row as it is now: the card
  /// is open for a while, the list can move under it meanwhile — a pin pressed
  /// in it moves the very row — and a press in it is for this row and no
  /// other.
  RowCardActions? _handedOver(_DrawnRow row) {
    if (widget.onSetPin == null && widget.onStop == null) return null;
    final key = ConsumersBlock.rowKey(row.lead);
    return RowCardActions((context) => _cardActions(context, key));
  }

  /// The buttons of the row [key] as the block draws it now — pinned or not,
  /// running or ended — rather than as it was when the pointer came onto it:
  /// the card stays open across snapshots and presses, and the pin he pressed
  /// is answered by the other one.
  ///
  /// The stop is for the row's processes still running, all of them the
  /// owner's: the card of `node ×3` stops the three — the owner's word of
  /// 2026-11-06, «давай кнопку остановки у собранного ряда». One among them
  /// the helper never stops leaves the row without a stop: the helper would
  /// refuse it whole, and the card says why instead (task 535).
  List<Widget> _cardActions(BuildContext context, String key) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final drawn = _drawn()
        .where((row) => ConsumersBlock.rowKey(row.lead) == key)
        .firstOrNull;
    if (drawn == null) return const [];
    final consumer = drawn.lead;
    final running = [
      for (final member in drawn.members)
        if (member.alive) member.consumer,
    ];
    final stoppable =
        running.isNotEmpty &&
        running.every(
          (process) =>
              process.origin == ProcessOrigin.owner &&
              process.identity != null &&
              process.stopProtection == null,
        );
    return [
      if (widget.onSetPin != null)
        RowAction.sign(
          key: Key('row-pin-${consumer.programName}'),
          sign: AgentMark(
            consumer.pinned ? AgentSign.pinned : AgentSign.pin,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          tooltip: consumer.pinned ? words.rowActionUnpin : words.rowActionPin,
          act: Act(
            OwnerAction.processPress,
            what: ActOf.pin,
            on: !consumer.pinned,
          ),
          onPressed: () =>
              _setPin(consumer.programName, pinned: !consumer.pinned),
        ),
      if (widget.onStop != null && stoppable)
        // The power sign the button that stops a session wears: stopping is
        // the same act on either row.
        RowAction.sign(
          key: Key('row-kill-${consumer.pid}'),
          sign: AgentMark(AgentSign.power, color: theme.colorScheme.error),
          tooltip: running.length == 1
              ? words.rowActionStopProcess
              : words.rowActionStopProcesses,
          act: const Act(OwnerAction.processPress, what: ActOf.stop),
          onPressed: () => widget.onStop!(running),
        ),
    ];
  }

  /// The button the line of a pinned program with nothing running hands its
  /// card: the pin that put it there, to let go. Nothing once the line is no
  /// longer drawn — the press was answered, and the card is about to close.
  RowCardActions? _pinnedHandedOver(String program) {
    if (widget.onSetPin == null) return null;
    return RowCardActions((context) {
      if (!(_held?.notRunning ?? widget.notRunning).contains(program)) {
        return const [];
      }
      return [
        RowAction.sign(
          key: Key('row-pin-$program'),
          sign: AgentMark(
            AgentSign.pinned,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          tooltip: AppLocalizations.of(context)!.rowActionUnpin,
          act: const Act(OwnerAction.processPress, what: ActOf.pin, on: false),
          onPressed: () => _setPin(program, pinned: false),
        ),
      ];
    });
  }

  /// The programs an open incident names, each with the worst severity said
  /// about it. A rule says what it is about in its reason, and the program is
  /// the one part of it that matches a process by name.
  Map<String, IncidentSeverity> get _complainedAbout {
    final worst = <String, IncidentSeverity>{};
    for (final incident in widget.incidents) {
      final program = incident.reason?.program;
      if (program == null) continue;
      if (worst[program]?.isCritical ?? false) continue;
      worst[program] = incident.severity;
    }
    return worst;
  }

  /// The session named before [consumer]'s own name in its row, if any.
  static String? _sessionOf(TopConsumer consumer) =>
      consumer.isDetachedDaemon ? null : consumer.sessionName;

  /// The words on the line over [group], for the groups whose line has any.
  static String? _lineOver(AppLocalizations words, ConsumerGroup group) =>
      switch (group) {
        ConsumerGroup.pinned || ConsumerGroup.busy => null,
        ConsumerGroup.buildDaemons => words.processBuildDaemons,
        ConsumerGroup.orphans => words.processOrphans,
      };

  /// The program the session [consumer] is of runs in, when it is on the
  /// panel and has a mark to wear.
  AgentVendor? _vendorOf(TopConsumer consumer) {
    final vendor = widget.vendorOf?.call(consumer);
    return vendor != null && VendorMark.draws(vendor) ? vendor : null;
  }

  /// The mark's colour as the session's row has it while it is not the
  /// owner's own: Claude's spark in its own colour, OpenAI's knot halfway
  /// from the name's colour to the quiet one, and both quiet once the process
  /// has ended.
  static Color _vendorColour(
    ThemeData theme,
    AgentVendor vendor, {
    required bool dimmed,
  }) {
    final style = theme.textTheme.bodySmall;
    if (dimmed) return quietIn(theme, style, null, further: true)!.color!;
    if (vendor == AgentVendor.claude) return claudeColour;
    return Color.lerp(
      style?.color ?? theme.colorScheme.onSurface,
      quieted(theme, style)!.color,
      0.5,
    )!;
  }

  /// Lets the list go once neither the pointer nor the card of a row keeps
  /// it.
  void _settleHold() {
    if (_held == null || _pointerInside || widget.cardOpen) return;
    _held = null;
    _asked.clear();
    _movedFor.clear();
  }

  @override
  Widget build(BuildContext context) {
    _settleHold();
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final rows = _drawn();
    final complainedAbout = _complainedAbout;
    final anyLit = rows.any(
      (row) => complainedAbout.containsKey(row.lead.programName),
    );
    return MouseRegion(
      // With `setState`, unlike the block of sessions, which holds only its
      // order and so has nothing to redraw. Here the holding has a mark — the
      // frame — and a mark that waited for the next snapshot would appear up to
      // five seconds after the thing it marks. One rebuild of one block per
      // crossing is what that costs.
      //
      // A list already held stays as it is: the pointer comes back from the
      // card that kept it.
      onEnter: (_) {
        _pointerInside = true;
        // A list still on its way is held when it comes.
        if (_held != null || widget.rowsComing) return;
        setState(() => _held = _standing());
      },
      onExit: (_) {
        // Leaving can be the block going away, and a state that is gone has
        // nothing to catch up.
        if (!mounted) return;
        _pointerInside = false;
        // Nor is the way to the card of a row, or the card, leaving: the list
        // is held while the card is open, and let go when it closes — see
        // [didUpdateWidget].
        if (widget.cardOpen) return;
        // Let go in [build]: see [_settleHold].
        setState(() {});
      },
      child: CompactBlock(
        title: words.blockProcesses,
        empty: words.compactNothingWorthNaming,
        framed: _held != null,
        rows: [
          // Keyed by the process when the wire says which one it is: two copies
          // of one program are one name and two identities, and a key made of
          // the name alone was two siblings under one key, which is a crash.
          // Without identity there is nothing to make a key from, and the row
          // falls back to standing where it stands.
          for (final (place, row) in rows.indexed)
            CompactRow(
              //
              // A row of several processes is keyed by what gathers them, the
              // session and the program — see [ProcessGroup].
              key: switch (row.lead.identity) {
                null => null,
                final identity when row.members.length == 1 => ValueKey(
                  identity,
                ),
                _ => ValueKey(ConsumersBlock.rowKey(row.lead)),
              },
              label: processNameOf(words, row.lead),
              // How many processes the row stands for, as an incident counts
              // them, set low and small beside the name: `node ×3`.
              count: row.members.length > 1 ? '×${row.members.length}' : null,
              // The session first and in yellow, `skills: grep`: whose work a
              // process is tells eight `node` apart, and a card has to be
              // opened one row at a time. The owner's words of 2026-10-19 —
              // «у процессов сразу в названии пиши сессию, если она известна
              // или можно вычислить» and «сделай название сессии жёлтым. оно
              // важнее, чем название процесса». A build daemon the session let
              // go is not its any more, and stands by its own name alone: the
              // owner's word of 2026-12-26, «если демон уже не привязан
              // к сессии, то можно не добавлять в имя её название». The card
              // still says which session started it.
              lead: _sessionOf(row.lead),
              leadIsSession: true,
              leadColour: sessionNameColour(context, row.lead.sessionId),
              // The sign of the session's program beside its name, as every
              // card names a session, rather than in the column of marks.
              nameMark: switch (_vendorOf(row.lead)) {
                final vendor? when _sessionOf(row.lead) != null => VendorMark(
                  vendor,
                  color: _vendorColour(theme, vendor, dimmed: !row.alive),
                  // As small as the session's name it stands beside.
                  size:
                      VendorMark.sideOf(vendor) *
                      VendorMark.scaleBeside(
                        smaller(theme, theme.textTheme.bodySmall)?.fontSize,
                      ),
                ),
                _ => null,
              },
              // A process that ended under the pointer is not news the owner
              // asked for, so it does not shout: the name quiets and the number
              // it no longer has becomes a dash.
              dimmed: !row.alive,
              // The line under the pinned rows: it stands above the first row
              // that had to earn its place, so the two kinds of row are told
              // apart without a heading, which at this width costs as much room
              // as the rows it would introduce. The orphans the helper puts
              // last — processes their session's tree let go of, which launchd
              // (on Linux the user's systemd) has and nobody waits for — are a
              // group of their own, under a line that names them, at the top
              // of the block as well: the rows no longer say it. The owner's
              // word of 2026-11-09, «также
              // перенести название на разделитель у процесс-сирот, а слово
              // "сирота" из процесса убрать». The build daemons a session let
              // go stand above them under a line of their own: other builds
              // still come to those (task 524).
              startsGroup: place == 0
                  ? _lineOver(words, row.lead.group) != null
                  : rows[place - 1].lead.group != row.lead.group,
              groupLabel: _lineOver(words, row.lead.group),
              // The light of an incident, in a column every row keeps while
              // any row has one, so the names line up. The light is the one
              // the bot and the incidents block use, so the process and the
              // incident about it are joined by eye. The program's sign stood
              // in this column from 2026-10-26 («в процессах сделай одну
              // обязательную колонку») and went beside the session's name on
              // 2026-11-06, «значок claude/codex пусть будет рядом с именем,
              // а не отдельной колонкой»: with nothing else in it, the column
              // is there only while a light is.
              markColumn: anyLit,
              mark: switch (complainedAbout[row.lead.programName]) {
                // The mark's key is the program too, and for the same reason it
                // may repeat — but these are not siblings: each stands inside its
                // own row.
                final severity? => severityMarkWidget(
                  severity,
                  key: Key('alerted-${row.lead.programName}'),
                ),
                null => null,
              },
              // The buttons are the card's, beside the side, and the row says
              // under the pointer what it says without it. They stood on the
              // row until 2026-10-19, in place of the number.
              trailing: Text(
                row.alive ? formatCoreShare(row.cpuCores) : '—',
                style: quieted(theme, theme.textTheme.bodySmall),
              ),
              lit: widget.cardFor == ConsumersBlock.rowKey(row.lead),
              onHover: (inside, bounds) => widget.onHover?.call(
                inside ? row.group : null,
                inside ? place : null,
                bounds,
                inside ? _handedOver(row) : null,
              ),
            ),
          // Pinned and not running: the pin is not a row of the machine's, so
          // it says so rather than quietly showing nothing. It keeps the pin
          // that put it here, which is also the way back out — in its card.
          for (final program in _held?.notRunning ?? widget.notRunning)
            CompactRow(
              key: ValueKey('pinned-absent-$program'),
              label: program,
              dimmed: true,
              startsGroup: false,
              trailing: Text(
                '—',
                style: quieted(theme, theme.textTheme.bodySmall),
              ),
              lit: widget.pinnedCardFor == program,
              onHover: (inside, bounds) => widget.onHoverPinned?.call(
                inside ? program : null,
                bounds,
                inside ? _pinnedHandedOver(program) : null,
              ),
            ),
          // A list cut short says so: a pin that showed three of nine processes
          // and nothing about the six would read as a pin that lost them.
          if ((_held?.hidden ?? widget.hidden) case final hidden
              when hidden > 0)
            CompactRow(
              key: const ValueKey('pinned-hidden'),
              label: words.andMore('$hidden'),
              dimmed: true,
            ),
        ],
      ),
    );
  }
}

/// A row as the block draws it: its processes, each as the newest snapshot has
/// it and whether it is still running. See [_ConsumersBlockState._drawn].
class _DrawnRow {
  _DrawnRow(this.members);

  final List<({TopConsumer consumer, bool alive})> members;

  TopConsumer get lead => members.first.consumer;

  /// Whether any of its processes is still running: a row ends when the last
  /// of them does.
  bool get alive => members.any((member) => member.alive);

  /// What its running processes hold together.
  double get cpuCores => members.fold(
    0,
    (sum, member) => member.alive ? sum + member.consumer.cpuCores : sum,
  );

  ProcessGroup get group =>
      ProcessGroup([for (final member in members) member.consumer]);
}
