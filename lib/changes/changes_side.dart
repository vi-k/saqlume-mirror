import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../console/console_link.dart' show consoleLinkIsImage;
import '../console/console_palette.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart';
import '../panel/hover_card.dart' show HoverCardSurface;
import '../shared/anchored_card.dart';
import '../shared/window_measure.dart';
import '../tracker/tracker_offers.dart' show trackerRefusalSaid;
import 'changed_file_name.dart';
import 'changes_row.dart';
import 'changes_words.dart';
import 'line_comment_card.dart' show lineCommentPlace;
import 'line_comments_book.dart';
import 'line_comments_send.dart';
import 'task_changes.dart';
import 'task_changes_book.dart';

/// The changes the centre shows, listed (tasks 452 and 453): the parts of the
/// work, the owner's comments not sent and the files of the part chosen. The
/// tab «Changes» of the right panel, there while the centre shows them (task
/// 483); the file chosen is beside it, in `TaskChangesView`, on the same
/// books. See `docs/records/2026-12-25-changes-panel-design.md`.
class ChangesSide extends StatefulWidget {
  const ChangesSide({
    super.key,
    required this.book,
    this.comments,
    required this.stageName,
    this.onTask,
  });

  final TaskChangesBook book;

  /// The owner's comments on the lines (task 382); none in a window without
  /// them.
  final LineCommentsBook? comments;
  final StageNames stageName;

  /// Opens the changes of a task a session held.
  final ValueChanged<int>? onTask;

  @override
  State<ChangesSide> createState() => _ChangesSideState();
}

const _headHeight = 24.0;
const _ruleHeight = 7.0;

/// A row of the list of parts, by [id] where it is of one.
sealed class _PartRow {
  const _PartRow();

  String? get id => null;
  double height(WindowMeasure measure) => ChangesRow.heightOf(measure);
}

final class _PartsHead extends _PartRow {
  const _PartsHead();

  @override
  double height(WindowMeasure measure) => measure(_headHeight);
}

/// Between the wholes of the work and its stretches.
final class _PartsRule extends _PartRow {
  const _PartsRule();

  @override
  double height(WindowMeasure measure) => _ruleHeight;
}

final class _Part extends _PartRow {
  const _Part(
    this.choice, {
    required this.id,
    required this.name,
    this.time,
    required this.count,
    this.lost = false,
    required this.on,
    this.stretch,
  });

  final ChangesChoice choice;
  @override
  final String id;
  final String name;
  final String? time;
  final ChangeCount count;
  final bool lost, on;
  final ChangeStretch? stretch;
}

/// [count] messages in a row without edits, the rows of which follow it
/// while it is [open].
final class _IdleParts extends _PartRow {
  const _IdleParts(this.from, this.count, {required this.open});

  final int from, count;
  final bool open;

  @override
  String get id => 'idle-$from';
}

/// The owner's message whole, beside the row of its stretch.
class _SaidCard extends StatelessWidget {
  const _SaidCard(this.stretch);

  final ChangeStretch stretch;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: HoverCardSurface(
        children: [
          Text(
            words.changesMessageAt(
              formatTimeNear(words, stretch.start.at, now: clock.now()),
            ),
            style: quieted(theme, theme.textTheme.labelSmall),
          ),
          const SizedBox(height: 4),
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              child: Text(
                stretch.saidCut ? '${stretch.said}…' : stretch.said,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChangesSideState extends State<ChangesSide> {
  late final _files = ScrollController(initialScrollOffset: _book.list.filesAt);
  late final _parts = ScrollController(initialScrollOffset: _book.list.partsAt);

  /// The list of the comments to be sent, over the window under their row:
  /// it is wider than the panel, and lies over the file.
  final _sends = OverlayPortalController(debugLabel: 'comments to send');
  final _commentsAt = GlobalKey();

  TaskChangesBook get _book => widget.book;
  bool get _isSession => _book.of is ChangesOfSession;
  ChangesWords get _said =>
      ChangesWords(AppLocalizations.of(context)!, _book, widget.stageName);

  @override
  void initState() {
    super.initState();
    _book.addListener(_moved);
    _files.addListener(_scrolled);
    _parts.addListener(_scrolled);
    if (_book.chosenFile != _book.list.fileSeen) _revealSoon();
  }

  @override
  void didUpdateWidget(ChangesSide old) {
    super.didUpdateWidget(old);
    if (identical(old.book, _book)) return;
    old.book.removeListener(_moved);
    _book.addListener(_moved);
  }

  @override
  void dispose() {
    _book.removeListener(_moved);
    _files.dispose();
    _parts.dispose();
    super.dispose();
  }

  void _scrolled() {
    if (_files.hasClients) _book.list.filesAt = _files.offset;
    if (_parts.hasClients) _book.list.partsAt = _parts.offset;
  }

  void _moved() {
    if (_book.chosenFile != _book.list.fileSeen) _revealSoon();
  }

  void _revealSoon() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());

  Act _act(ActOf what) =>
      Act(OwnerAction.changesPress, what: what, item: _book.number);

  void _choosePart(ChangesChoice choice) {
    if (choice case ChangesStretches(:final first) when heldModifiers().shift) {
      _book.chooseUpTo(first);
    } else {
      _book.choose(choice);
    }
    _book.list.takeKeys();
  }

  void _chooseFile(ChangedFile file) {
    _book
      ..open(file)
      ..list.takeKeys();
    // The space and N and P are for the picture now, whatever had them.
    if (consoleLinkIsImage(file.path)) _book.list.keys.requestFocus();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // The comments tell their own changes: what is kept, deleted or sent
    // moves nothing in the changes.
    listenable: Listenable.merge([_book, widget.comments]),
    builder: (context, _) {
      final theme = Theme.of(context);
      final words = AppLocalizations.of(context)!;
      final changes = _book.changes;
      return Container(
        key: const ValueKey('changes-side'),
        color: panelGround(theme.brightness),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child:
            changes == null ||
                changes.stretches.isEmpty && changes.total == null
            ? _nothing(theme, words, changes)
            : LayoutBuilder(
                builder: (context, constraints) =>
                    _list(theme, words, changes, constraints.maxHeight),
              ),
      );
    },
  );

  /// Nothing to list: why, and what to do of it, is said in the centre.
  Widget _nothing(
    ThemeData theme,
    AppLocalizations words,
    TaskChanges? changes,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
    child: Text(
      changes != null
          ? words.changesEmpty
          : _said.trouble != null
          ? ''
          : words.changesReading,
      key: const ValueKey('changes-side-empty'),
      style: quietIn(theme, theme.textTheme.bodySmall, null),
    ),
  );

  Widget _list(
    ThemeData theme,
    AppLocalizations words,
    TaskChanges changes,
    double height,
  ) {
    final most = height * (_isSession ? 0.5 : 0.45);
    final rows = _partRows(changes);
    _holdParts(rows, most);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: most),
          child: _partsList(theme, words, rows),
        ),
        if (_book.isAwaiting)
          const ChangesAwaiting(height: _ruleHeight)
        else
          Divider(
            key: const ValueKey('changes-parts-rule'),
            height: _ruleHeight,
            thickness: 1,
            color: panelRule(theme),
          ),
        ?_commentsRow(theme, words),
        ?_together(theme, words, changes),
        ..._notes(theme, words, changes),
        Expanded(child: _filesList(theme, words)),
      ],
    );
  }

  /// Whether there are comments to be sent: none once they are sent, deleted
  /// or taken no more.
  bool get _canSend => switch (widget.comments) {
    final comments? => comments.takes && comments.toSend.isNotEmpty,
    null => false,
  };

  void _openSend() {
    if (_sends.isShowing) return _closeSend();
    // Words in an open field go with the rest, as Enter keeps them.
    if (!(widget.comments?.save() ?? true)) return;
    _sends.show();
  }

  void _closeSend() {
    if (!_sends.isShowing) return;
    _sends.hide();
    _book.list.keys.requestFocus();
  }

  /// The list of the comments to be sent, its right edge at the panel's.
  Widget _sending(BuildContext context, OverlayChildLayoutInfo at) {
    final comments = widget.comments;
    if (comments == null || !_canSend) return const SizedBox.shrink();
    final row = MatrixUtils.transformRect(
      at.childPaintTransform,
      Offset.zero & at.childSize,
    );
    return CustomSingleChildLayout(
      delegate: LineCommentsSendLayout(row.bottomRight),
      child: LineCommentsSend(
        book: comments,
        group: _commentsAt,
        onClose: _closeSend,
      ),
    );
  }

  /// Brings the open file's row into sight in the list.
  void _reveal() {
    if (!mounted || !_files.hasClients) return;
    final rows = _fileRows(_book.files ?? const []);
    var top = 0.0;
    for (final row in rows) {
      final height = _heightOf(row, WindowMeasure.of(context));
      if (row case ChangedFile(:final key) when key == _book.chosenFile) {
        _book.list.fileSeen = key;
        final at = _files.position;
        final to = top < at.pixels
            ? top
            : top + height > at.pixels + at.viewportDimension
            ? top + height - at.viewportDimension
            : null;
        if (to != null) {
          _files.jumpTo(to.clamp(at.minScrollExtent, at.maxScrollExtent));
        }
        return;
      }
      top += height;
    }
  }

  /// The rows of the list of parts as it stands: the wholes, the uncommitted,
  /// and under a rule the stretches, a session's the last one first and its
  /// messages without edits folded.
  List<_PartRow> _partRows(TaskChanges changes) {
    final said = _said, words = said.words;
    final chosen = changes.chosen(_book.choice).map((one) => one.from).toSet();
    final wholes = [?changes.total, ...changes.earlier.reversed];
    _Part whole(ChangeStretch of, {required bool goesOn}) {
      final choice = goesOn ? const ChangesWhole() : ChangesWhole(of.from);
      return _Part(
        choice,
        name: said.whole(of),
        count: of.count,
        lost: of.lost,
        id: goesOn ? 'whole' : 'whole-${of.from}',
        on: _book.choice == choice,
      );
    }

    _Part part(ChangeStretch stretch) {
      final (:name, :time) = said.nameOf(changes, stretch);
      return _Part(
        ChangesStretches(stretch.from, stretch.from),
        name: name,
        time: time,
        count: stretch.count,
        lost: stretch.lost,
        id: '${stretch.from}',
        on: chosen.contains(stretch.from),
        stretch: stretch,
      );
    }

    final top = <_PartRow>[
      for (final (index, of) in wholes.indexed) whole(of, goesOn: index == 0),
      if (changes.uncommitted case final count?)
        _Part(
          const ChangesUncommitted(),
          name: words.changesUncommitted,
          count: count,
          id: 'uncommitted',
          on: _book.choice is ChangesUncommitted,
        ),
    ];
    final rows = <_PartRow>[
      const _PartsHead(),
      ...top,
      if (top.isNotEmpty && changes.stretches.isNotEmpty) const _PartsRule(),
    ];
    if (!_isSession) return rows..addAll(changes.stretches.map(part));
    final stretches = changes.stretches.reversed.toList();
    for (var at = 0; at < stretches.length;) {
      var end = at;
      while (end < stretches.length && stretches[end].idle) {
        end++;
      }
      if (end - at < 2) {
        rows.add(part(stretches[at++]));
        continue;
      }
      final run = stretches.sublist(at, end);
      // By its earliest: later ones join it.
      final from = run.last.from;
      final open =
          _book.list.unfolded.contains(from) ||
          run.any((one) => chosen.contains(one.from));
      rows
        ..add(_IdleParts(from, run.length, open: open))
        ..addAll([if (open) ...run.map(part)]);
      at = end;
    }
    return rows;
  }

  void _foldIdle(_IdleParts idle) => setState(() {
    final unfolded = _book.list.unfolded;
    if (!unfolded.remove(idle.from)) unfolded.add(idle.from);
    // The owner's own press moves the rows under it, and nothing holds.
    _partTops = const {};
  });

  /// Where each part's row stood when the list was laid out last.
  var _partTops = const <String, double>{};

  /// Keeps the stretch chosen where it stands on the screen, or else the
  /// first row in sight, as a row comes over it: [most] is as high as the
  /// list may be.
  void _holdParts(List<_PartRow> rows, double most) {
    final was = _partTops, tops = <String, double>{};
    var height = 0.0;
    for (final row in rows) {
      if (row.id case final id?) tops[id] = height;
      height += row.height(WindowMeasure.of(context));
    }
    _partTops = tops;
    if (!_parts.hasClients) return;
    final at = _parts.position;
    bool seen(String id) => switch (was[id]) {
      final top? =>
        tops.containsKey(id) &&
            top + ChangesRow.heightOf(WindowMeasure.of(context)) > at.pixels &&
            top < at.pixels + at.viewportDimension,
      null => false,
    };
    final id =
        rows
            .whereType<_Part>()
            .where((row) => row.on && row.stretch != null && seen(row.id))
            .firstOrNull
            ?.id ??
        (at.pixels > 0 ? was.keys.where(seen).firstOrNull : null);
    if (id == null) return;
    final to = (at.pixels + tops[id]! - was[id]!).clamp(
      0.0,
      math.max(0.0, height - most),
    );
    if (to != at.pixels) at.correctBy(to - at.pixels);
  }

  Widget _partsList(
    ThemeData theme,
    AppLocalizations words,
    List<_PartRow> rows,
  ) => ListView.builder(
    key: const ValueKey('changes-parts'),
    controller: _parts,
    primary: false,
    shrinkWrap: true,
    padding: EdgeInsets.zero,
    itemCount: rows.length,
    itemExtentBuilder: (index, _) => index >= rows.length
        ? null
        : rows[index].height(WindowMeasure.of(context)),
    itemBuilder: (context, index) => switch (rows[index]) {
      _PartsHead() => _head(theme, words.changesParts),
      _PartsRule() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Divider(height: _ruleHeight, color: panelRule(theme)),
      ),
      final _IdleParts idle => _idleRow(theme, words, idle),
      final _Part part => switch (part.stretch) {
        final stretch? when _isSession && stretch.said.isNotEmpty =>
          AnchoredCard(
            key: ValueKey('changes-said-${part.id}'),
            of: stretch.from,
            region: ValueKey('changes-card-${part.id}'),
            beside: true,
            card: (context) => _SaidCard(stretch),
            child: _partRow(theme, words, part),
          ),
        _ => _partRow(theme, words, part),
      },
    },
  );

  Widget _idleRow(ThemeData theme, AppLocalizations words, _IdleParts idle) {
    final quiet = quietIn(theme, theme.textTheme.bodySmall, null);
    return ChangesRow(
      key: ValueKey('changes-${idle.id}'),
      act: _act(ActOf.more),
      onTap: () => _foldIdle(idle),
      child: Row(
        children: [
          Icon(
            idle.open ? Icons.expand_more : Icons.chevron_right,
            size: 14,
            color: quiet?.color,
          ),
          Expanded(
            child: Text(
              words.changesIdle(idle.count),
              style: quiet,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _partRow(ThemeData theme, AppLocalizations words, _Part part) {
    final small = theme.textTheme.bodySmall;
    final quiet = quietIn(theme, small, null);
    final style = part.on
        ? loudIn(theme, small, null)
        : part.count.files == 0
        ? quiet
        : small;
    final tasks = widget.onTask == null
        ? const <int>[]
        : part.stretch?.tasks ?? const [];
    return ChangesRow(
      key: ValueKey('changes-part-${part.id}'),
      act: _act(ActOf.changes),
      chosen: part.on,
      onTap: () => _choosePart(part.choice),
      child: Row(
        children: [
          // The name gives way to its time, which is what tells two alike
          // apart.
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Flexible(
                    child: Text(
                      part.name,
                      style: style,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (part.time case final time?)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth,
                      ),
                      child: Text(
                        ', $time',
                        style: style,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  for (final (index, task) in tasks.indexed)
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: PlainPress(
                          key: ValueKey('changes-task-$task'),
                          act: Act(
                            OwnerAction.itemOpen,
                            place: ActOf.changes,
                            what: ActOf.changes,
                            item: task,
                          ),
                          onPressed: () => widget.onTask?.call(task),
                          child: Text(
                            index == 0 ? words.changesOpenTask(task) : '#$task',
                            style: small?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(part.lost ? '—' : _countSaid(words, part.count), style: quiet),
        ],
      ),
    );
  }

  /// [count] as it stands beside a part.
  static String _countSaid(AppLocalizations words, ChangeCount count) =>
      count.files == 0
      ? words.changesNone
      : [
          '${count.files} ·',
          if (count.added > 0 || count.removed == 0) '+${count.added}',
          if (count.removed > 0) '−${count.removed}',
        ].join(' ');

  /// How many stretches are chosen together; 0 for one part alone, whose row
  /// has its count.
  int _several(TaskChanges changes) =>
      switch (changes.chosen(_book.choice).length) {
        final many when many > 1 => many,
        _ => 0,
      };

  /// How much the stretches chosen together changed, over their files; null
  /// for one part alone.
  Widget? _together(
    ThemeData theme,
    AppLocalizations words,
    TaskChanges changes,
  ) {
    final several = _several(changes);
    if (several == 0) return null;
    final small = theme.textTheme.bodySmall;
    return SizedBox(
      key: const ValueKey('changes-together'),
      height: ChangesRow.heightOf(WindowMeasure.of(context)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                words.changesTogether(several),
                style: small,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_book.count case final count?)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  _countSaid(words, count),
                  style: quietIn(theme, small, null),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// What is to be known of the part shown before its files are read.
  List<Widget> _notes(
    ThemeData theme,
    AppLocalizations words,
    TaskChanges changes,
  ) {
    final said = _said;
    final notes = changes.notesOf(_book.choice);
    return [
      for (final line in [
        ?said.trouble,
        if (!changes.code)
          if (!changes.unnamed)
            words.changesNoCode
          else if (changes.closed)
            words.changesNeverNamed
          else
            words.changesUnnamed,
        if (changes.reviewsOnly) words.changesReviewsOnly,
        if (said.isLost)
          words.changesStretchLost
        else if (notes.shared)
          words.changesShared
        else if (_isSession)
          if (said.folderOf(changes) case final folder?)
            words.changesSessionFolder(lastFolderOf(folder)),
        if (notes.bare) words.changesBare,
        if (notes.joined)
          _isSession ? words.changesSessionJoined : words.changesJoined,
        if (notes.missed)
          words.changesSessionMissed
        else if (changes.late)
          if (_book.choice is ChangesWhole)
            words.changesLateWhole
          else if (changes.chosen(_book.choice).firstOrNull?.from ==
              changes.stretches.firstOrNull?.from)
            words.changesLate,
        if (notes.cut) words.changesCut,
        if (widget.comments case final comments?) ...[
          if (comments.unread)
            _isSession
                ? words.lineCommentsUnreadSession
                : words.lineCommentsUnread,
          if (comments.problem case final problem?)
            trackerRefusalSaid(words, problem),
        ],
      ])
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
          child: Text(
            line,
            style: quietIn(theme, theme.textTheme.bodySmall, null),
          ),
        ),
    ];
  }

  /// How many comments there are, the way from one to the next, and in a
  /// task that takes no more, the ones not sent to be copied; null with
  /// none.
  Widget? _commentsRow(ThemeData theme, AppLocalizations words) {
    final comments = widget.comments;
    if (comments == null) return null;
    final (:open, :due, :unsent) = comments.counts;
    if (open == 0 && unsent == 0) return null;
    final small = theme.textTheme.bodySmall;
    final quiet = quietIn(theme, small, null);
    Widget step({required bool forward}) => Tooltip(
      message: forward ? words.lineCommentsNext : words.lineCommentsPrevious,
      child: ChangesRow(
        key: ValueKey(forward ? 'comments-next' : 'comments-previous'),
        act: _act(forward ? ActOf.findNext : ActOf.findPrevious),
        onTap: () {
          comments.step(forward: forward);
          _book.list.takeKeys();
        },
        child: Icon(
          forward ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
          size: 16,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
    final row = SizedBox(
      key: const ValueKey('comments-row'),
      height: 26,
      child: Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (open > 0)
                            TextSpan(text: words.lineCommentsOpen(open)),
                          for (final (index, said) in [
                            if (due > 0) words.lineCommentsDue(due),
                            // The button beside says them.
                            if (unsent > 0 && (open == 0 || !comments.takes))
                              words.lineCommentsUnsent(unsent),
                          ].indexed)
                            TextSpan(
                              text: open > 0 || index > 0 ? ' · $said' : said,
                              style: quiet,
                            ),
                        ],
                      ),
                      style: small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  step(forward: false),
                  step(forward: true),
                ],
              ),
            ),
            if (comments.known && !comments.takes && unsent > 0)
              ChangesRow(
                key: const ValueKey('comments-copy'),
                act: _act(ActOf.lineComment),
                onTap: () => unawaited(
                  Clipboard.setData(
                    ClipboardData(
                      text: comments.copied(
                        (place) =>
                            '${place.file.replaceFirst('task:', '')}, '
                            '${lineCommentPlace(words, place)}',
                      ),
                    ),
                  ),
                ),
                child: Text(words.lineCommentsCopy, style: small),
              ),
            if (comments.takes && unsent > 0)
              TapRegion(
                key: _commentsAt,
                groupId: _commentsAt,
                child: FilledButton(
                  key: const ValueKey('comments-send-open'),
                  style: lineCommentsButton(
                    theme,
                    height: ChangesRow.heightOf(WindowMeasure.of(context)),
                    across: 8,
                  ),
                  onPressed: acted(_act(ActOf.lineComments), _openSend),
                  child: Text(words.lineCommentsSend(unsent)),
                ),
              ),
          ],
        ),
      ),
    );
    // Gone, the list is not to come back with the next comment.
    if (!_canSend && _sends.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_canSend && _sends.isShowing) _sends.hide();
      });
    }
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _sends,
      overlayChildBuilder: _sending,
      child: row,
    );
  }

  static double _heightOf(Object row, WindowMeasure measure) =>
      row is _Head ? measure(_headHeight) : ChangesRow.heightOf(measure);

  static List<Object> _fileRows(List<ChangedFile> files) {
    final documents = files.where((file) => file.document).toList();
    final own = files.where((file) => !file.document).toList();
    return [
      if (documents.isNotEmpty) ...[
        _Head(documents: true, count: documents.length),
        ...documents,
      ],
      if (own.isNotEmpty) ...[
        _Head(documents: false, count: own.length),
        ...own,
      ],
    ];
  }

  Widget _filesList(ThemeData theme, AppLocalizations words) {
    final files = _book.files;
    if (files == null || files.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
        child: Text(
          // Said over the list already.
          _said.isLost
              ? ''
              : files != null
              ? words.changesEmpty
              : _book.problem == null
              ? words.changesReading
              : '',
          style: quietIn(theme, theme.textTheme.bodySmall, null),
        ),
      );
    }
    final rows = _fileRows(files);
    final commented = widget.comments?.perFile ?? const <String, int>{};
    return ListView.builder(
      key: const ValueKey('changes-files'),
      controller: _files,
      primary: false,
      padding: EdgeInsets.zero,
      itemCount: rows.length,
      itemExtentBuilder: (index, _) => index >= rows.length
          ? null
          : _heightOf(rows[index], WindowMeasure.of(context)),
      itemBuilder: (context, index) => switch (rows[index]) {
        final _Head head => _head(
          theme,
          head.documents
              ? words.changesDocuments(head.count)
              : words.changesFiles(head.count),
        ),
        final ChangedFile file => _fileRow(
          theme,
          words,
          file,
          commented[file.key] ?? 0,
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }

  Widget _head(ThemeData theme, String said) => SizedBox(
    height: WindowMeasure.of(context)(_headHeight),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 2),
      child: Align(
        alignment: Alignment.bottomLeft,
        child: Text(said, style: quieted(theme, theme.textTheme.labelSmall)),
      ),
    ),
  );

  Widget _fileRow(
    ThemeData theme,
    AppLocalizations words,
    ChangedFile file,
    int comments,
  ) {
    final small = theme.textTheme.bodySmall;
    final row = ChangesRow(
      key: ValueKey('changes-file-${file.key}'),
      act: _act(ActOf.file),
      chosen: file.key == _book.chosenFile,
      onTap: () => _chooseFile(file),
      child: Row(
        children: [
          Expanded(child: ChangedFileName(file)),
          if (file.mixed)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Tooltip(
                message: words.changesMixed,
                child: AgentMark(
                  AgentSign.warning,
                  size: 11,
                  color: sectionHueColour(SectionHue.orange, theme.brightness),
                ),
              ),
            ),
          if (comments > 0) _commentsSign(theme, file, comments),
          const SizedBox(width: 6),
          Text.rich(
            TextSpan(
              children: [
                if (file.added > 0)
                  TextSpan(
                    text: '+${file.added}',
                    style: TextStyle(
                      color: dimmedMark(
                        theme,
                        sectionHueColour(SectionHue.green, theme.brightness),
                      ),
                    ),
                  ),
                if (file.removed > 0)
                  TextSpan(
                    text: '${file.added > 0 ? ' ' : ''}−${file.removed}',
                    style: TextStyle(
                      color: dimmedMark(
                        theme,
                        sectionHueColour(SectionHue.red, theme.brightness),
                      ),
                    ),
                  ),
              ],
            ),
            style: small,
          ),
          ChangedFileSign(file),
        ],
      ),
    );
    return Tooltip(message: changedFileHint(words, file), child: row);
  }

  /// How many comments [file] has.
  static Widget _commentsSign(ThemeData theme, ChangedFile file, int count) {
    final blue = sectionHueColour(SectionHue.blue, theme.brightness);
    return Padding(
      key: ValueKey('comments-of-${file.key}'),
      padding: const EdgeInsets.only(left: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.chat_bubble_outline, size: 11, color: blue),
          const SizedBox(width: 2),
          Text(
            '$count',
            style: theme.textTheme.bodySmall?.copyWith(color: blue),
          ),
        ],
      ),
    );
  }
}

/// A heading in the list of files.
final class _Head {
  const _Head({required this.documents, required this.count});

  final bool documents;
  final int count;
}
