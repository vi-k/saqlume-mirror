import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../console/console_link.dart';
import '../console/console_palette.dart';
import '../core/ipc/helper_client.dart' show HelperProtocolException;
import '../core/platform/platform_keys.dart';
import '../highlight/code_tones.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdLook;
import '../markdown/md_view.dart';
import '../panel/block_menu.dart' show panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/files_block.dart' show GitSign;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart';
import '../panel/hover_card.dart' show HoverCardSurface;
import '../shared/anchored_card.dart';
import '../shared/side_divider.dart';
import '../tracker/tracker_offers.dart' show trackerRefusalSaid;
import 'changes_row.dart';
import 'line_comment_card.dart' show lineCommentPlace;
import 'line_comments_book.dart';
import 'line_comments_pane.dart';
import 'line_comments_send.dart';
import 'picture_change.dart';
import 'picture_view.dart';
import 'task_changes.dart';
import 'task_changes_book.dart';

/// The name of the stage of the tracker [key] is, for a stretch's name.
typedef StageNames = String Function(String key);

/// What [stretch] is called: by the boundary it begins with, and the first
/// one, which begins with the task's taking, by the boundary it goes up to.
/// [time] stands after the name where the name alone could be of several.
({String name, String? time}) changeStretchName(
  AppLocalizations words,
  ChangeStretch stretch, {
  required bool first,
  required StageNames stageName,
}) {
  String kindOf(ChangePoint point) =>
      point.stage == 'design' ? 'design' : 'code';
  String at(String name, ChangePoint point) => switch (point.stage) {
    final stage? => '$name · ${stageName(stage)}',
    null => name,
  };
  final start = stretch.start;
  final time = formatTimeNear(words, start.at, now: clock.now());
  return switch (start.edge) {
    ChangeEdge.review => (
      name: words.changesAfterReview(kindOf(start), start.round ?? 1),
      time: null,
    ),
    ChangeEdge.rework => (
      name: at(
        start.packet != null
            ? words.changesAfterComments
            : start.returned
            ? words.changesAfterReturn
            : words.changesAfterAsk,
        start,
      ),
      time: time,
    ),
    _ when !first => (name: words.changesAgain, time: time),
    _ => (
      name: switch (stretch.end) {
        null => words.changesSinceStart,
        final end => switch (end.edge) {
          ChangeEdge.review => words.changesUntilReview(kindOf(end)),
          ChangeEdge.rework when end.packet != null =>
            words.changesUntilComments,
          ChangeEdge.rework => words.changesUntilRework,
          _ => words.changesUntilEnd,
        },
      },
      time: null,
    ),
  };
}

/// What [stretch] of a session's work is called (task 453): by the owner's
/// message it begins with, its first words, or by the tasks the session held.
({String name, String? time}) changeSessionStretchName(
  AppLocalizations words,
  ChangeStretch stretch,
) {
  // As much as a row could ever show.
  final said = stretch.said.characters
      .take(300)
      .string
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final name = stretch.tasks.isNotEmpty
      ? stretch.tasks.map((task) => '#$task').join(', ')
      : stretch.comments > 0
      ? words.lineCommentsPacket(stretch.comments)
      : said.isEmpty
      ? words.changesMessageBare
      : said;
  return (
    name: switch (stretch.folder) {
      final folder? when stretch.continued => '${_lastOf(folder)} · $name',
      _ => name,
    },
    time: formatTimeNear(words, stretch.start.at, now: clock.now()),
  );
}

/// The last name of the path [folder].
String _lastOf(String folder) =>
    folder.split('/').where((part) => part.isNotEmpty).lastOrNull ?? folder;

/// The tab of what a task changed (task 452), or a session (task 453): on the
/// left the parts of its work and the files of the part chosen, on the right the open file with
/// its lines added and removed, as [MarkdownView] draws a file's changes.
/// In less than [narrow] points the left side folds into two menus over the
/// file. See `docs/records/2026-12-23-task-changes-design.md`.
class TaskChangesView extends StatefulWidget {
  const TaskChangesView({
    super.key,
    required this.book,
    this.comments,
    required this.links,
    required this.stageName,
    this.onSpot,
    this.side = const AlwaysStoppedAnimation(320),
    this.onSide,
    this.onSideEnd,
    this.pictureView = const AlwaysStoppedAnimation(PictureView.diff),
    this.onPictureView,
    this.onTask,
    this.tonesOf = codeTonesAway,
  });

  final TaskChangesBook book;

  /// The owner's comments on the lines (task 382); none in a tab without
  /// them.
  final LineCommentsBook? comments;
  final ConsoleLinks links;
  final StageNames stageName;

  /// Told where the tab is as that changes ([TaskChangesBook.spot]).
  final ValueChanged<ChangesSpot>? onSpot;

  /// How wide the side is, as far as [fileMinimum] lets it.
  final ValueListenable<double> side;

  /// The width a drag of the side's edge brought it to, and the drag's end.
  final ValueChanged<double>? onSide;
  final VoidCallback? onSideEnd;

  /// How a changed picture is shown, and what the owner chose instead.
  final ValueListenable<PictureView> pictureView;
  final ValueChanged<PictureView>? onPictureView;

  /// Opens the changes of a task a session held.
  final ValueChanged<int>? onTask;

  /// See [MarkdownView.tonesOf].
  final Future<Uint8List?> Function(String code, String language) tonesOf;

  /// Under this width the side folds.
  static const narrow = 720.0;

  /// The room the open file keeps beside the side.
  static const fileMinimum = 360.0;

  @override
  State<TaskChangesView> createState() => _TaskChangesViewState();
}

const _rowHeight = ChangesRow.height;
const _headHeight = 24.0;
const _ruleHeight = 7.0;

/// A row of the list of parts, by [id] where it is of one.
sealed class _PartRow {
  const _PartRow();

  String? get id => null;
  double get height => _rowHeight;
}

final class _PartsHead extends _PartRow {
  const _PartsHead();

  @override
  double get height => _headHeight;
}

/// Between the wholes of the work and its stretches.
final class _PartsRule extends _PartRow {
  const _PartsRule();

  @override
  double get height => _ruleHeight;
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

class _TaskChangesViewState extends State<TaskChangesView> {
  final _files = ScrollController();

  /// The tab's own place for the keys: a picture has no text to hold them,
  /// and this one stays whichever layout and file is on.
  final _keys = FocusNode(debugLabel: 'task changes', skipTraversal: true);
  final _pane = GlobalKey<LineCommentsPaneState>();
  final _partsMenu = MenuController(), _filesMenu = MenuController();

  /// The tab and its row of comments: the list of those to be sent opens
  /// under the row.
  final _tab = GlobalKey(), _commentsAt = GlobalKey();

  /// How far down the tab that list lies; null while it is closed.
  double? _sendsAt;
  String? _seenFile;
  String? _told;

  TaskChangesBook get _book => widget.book;
  bool get _isSession => _book.of is ChangesOfSession;

  @override
  void initState() {
    super.initState();
    _book
      ..addListener(_moved)
      ..attend();
    widget.comments?.attend();
    _seenFile = _book.chosenFile;
    _told = _book.spot.written;
  }

  @override
  void didUpdateWidget(TaskChangesView old) {
    super.didUpdateWidget(old);
    if (!identical(old.comments, widget.comments)) {
      old.comments?.leave();
      widget.comments?.attend();
    }
    if (identical(old.book, _book)) return;
    old.book
      ..removeListener(_moved)
      ..leave();
    _book
      ..addListener(_moved)
      ..attend();
  }

  @override
  void dispose() {
    _book
      ..removeListener(_moved)
      ..leave();
    widget.comments?.leave();
    _files.dispose();
    _parts.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _moved() {
    if (_book.chosenFile != _seenFile) {
      _seenFile = _book.chosenFile;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
    final spot = _book.spot;
    if (spot.written != _told) {
      _told = spot.written;
      widget.onSpot?.call(spot);
    }
  }

  /// Brings the open file's row into sight in the list.
  void _reveal() {
    if (!mounted || !_files.hasClients) return;
    final rows = _fileRows(_book.files ?? const []);
    var top = 0.0;
    for (final row in rows) {
      final height = _heightOf(row);
      if (row case ChangedFile(:final key) when key == _book.chosenFile) {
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

  /// The owner opened a picture: the space and N and P are for it now. One
  /// that came by itself leaves the keys where the owner types.
  void _keysToPicture() {
    final file = _book.files
        ?.where((file) => file.key == _book.chosenFile)
        .firstOrNull;
    if (file != null && consoleLinkIsImage(file.path)) _keys.requestFocus();
  }

  /// N and P go to the next edit and the one before, whatever layout is on,
  /// the space shows the other side of a picture, and C opens a comment's
  /// field; not while a field is typed in.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final turns =
        event.physicalKey == PhysicalKeyboardKey.space &&
        _book.shown?.picture != null &&
        widget.pictureView.value.turns;
    final forward = switch (event.physicalKey) {
      PhysicalKeyboardKey.keyN => true,
      PhysicalKeyboardKey.keyP => false,
      _ => null,
    };
    final writes =
        event.physicalKey == PhysicalKeyboardKey.keyC &&
        (widget.comments?.adds ?? false);
    final held = heldModifiers();
    if ((forward == null && !turns && !writes) ||
        held.control ||
        held.alt ||
        held.meta ||
        held.shift) {
      return KeyEventResult.ignored;
    }
    final typed = FocusManager.instance.primaryFocus?.context;
    if (typed?.findAncestorStateOfType<EditableTextState>() != null) {
      return KeyEventResult.ignored;
    }
    if (writes) {
      if (event is KeyDownEvent && (_pane.currentState?.write() ?? false)) {
        act(_act(ActOf.lineComment, by: ActBy.key));
      }
    } else if (forward == null) {
      // Held, it would flicker.
      if (event is KeyDownEvent) {
        act(_act(ActOf.pictureSide, by: ActBy.key));
        _book.stand.turn();
      }
    } else if (_book.canStep(forward: forward)) {
      act(_stepAct(forward, by: ActBy.key));
      _step(forward: forward);
    }
    return KeyEventResult.handled;
  }

  void _step({required bool forward}) {
    _book.step(forward: forward);
    _keysToPicture();
  }

  Act _act(ActOf what, {ActBy? by}) =>
      Act(OwnerAction.changesPress, by: by, what: what, item: _book.number);

  Act _stepAct(bool forward, {ActBy? by}) => Act(
    OwnerAction.changesPress,
    by: by,
    what: forward ? ActOf.findNext : ActOf.findPrevious,
    item: _book.number,
  );

  void _choosePart(ChangesChoice choice) {
    if (choice case ChangesStretches(:final first) when heldModifiers().shift) {
      _book.chooseUpTo(first);
    } else {
      _book.choose(choice);
    }
    _partsMenu.close();
  }

  void _chooseFile(ChangedFile file) {
    _book.open(file);
    _filesMenu.close();
    _keysToPicture();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _keys,
    onKeyEvent: _key,
    child: ListenableBuilder(
      listenable: Listenable.merge([_book, widget.comments]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final words = AppLocalizations.of(context)!;
        final changes = _book.changes;
        final Widget child;
        if (changes == null) {
          child = _Said(
            _trouble(words) ?? words.changesReading,
            onRetry: _book.problem == null || _old ? null : _book.retry,
          );
        } else if (changes.stretches.isEmpty && changes.total == null) {
          child = _Said(
            _isSession
                ? _book.wasForgotten
                      ? words.changesSessionForgotten
                      : changes.code
                      ? changes.missed
                            ? words.changesSessionNotTaken
                            : words.changesSessionNone
                      : words.changesSessionNoCode
                : changes.old
                ? words.changesNothingOld
                : changes.lost
                ? words.changesLost
                : words.changesNotTaken,
          );
        } else {
          child = LayoutBuilder(
            builder: (context, constraints) =>
                constraints.maxWidth < TaskChangesView.narrow
                ? _folded(context, theme, words, changes)
                : ValueListenableBuilder(
                    valueListenable: widget.side,
                    builder: (context, side, _) => _wide(
                      context,
                      theme,
                      words,
                      changes,
                      side,
                      constraints.maxWidth - TaskChangesView.fileMinimum,
                    ),
                  ),
          );
        }
        final comments = widget.comments;
        // Sent, deleted, or taken no more.
        if (comments == null || !comments.takes || comments.toSend.isEmpty) {
          _sendsAt = null;
        }
        return Material(
          key: _tab,
          color: consoleTheme(theme.brightness).background,
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              if (_sendsAt case final top? when comments != null)
                CustomSingleChildLayout(
                  delegate: LineCommentsSendLayout(top),
                  child: LineCommentsSend(
                    book: comments,
                    group: _commentsAt,
                    onClose: _closeSend,
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  void _openSend() {
    final tab = _tab.currentContext?.findRenderObject();
    final row = _commentsAt.currentContext?.findRenderObject();
    if (_sendsAt != null) return _closeSend();
    if (tab is! RenderBox || row is! RenderBox) return;
    // Words in an open field go with the rest, as Enter keeps them.
    if (!(widget.comments?.save() ?? true)) return;
    setState(
      () => _sendsAt = row
          .localToGlobal(Offset(0, row.size.height), ancestor: tab)
          .dy,
    );
  }

  void _closeSend() {
    if (_sendsAt == null) return;
    setState(() => _sendsAt = null);
    _keys.requestFocus();
  }

  /// The helper does not know the question.
  bool get _old => switch (_book.problem) {
    HelperProtocolException(code: 'unknown_request') => true,
    // One that keeps those of tasks alone refuses to be asked of a session.
    HelperProtocolException(code: 'invalid_request') => _isSession,
    _ => false,
  };

  /// Git no longer has what the part chosen is told by.
  bool get _isLost => _book.changes?.isLost(_book.choice) ?? false;

  /// Why nothing new is read, or null.
  String? _trouble(AppLocalizations words) {
    if (!_book.connected) return words.changesNoHelper;
    if (_old) {
      return _isSession
          ? words.changesOldHelperSession
          : words.changesOldHelper;
    }
    return switch (_book.problem) {
      null => null,
      HelperProtocolException(:final message) => words.changesProblem(message),
      final other => words.changesProblem('$other'),
    };
  }

  /// What is shown is of before: the helper works out the changes as they
  /// are.
  bool get _isAwaiting => _book.isKept && _book.problem == null;

  /// The rule under the parts while [_isAwaiting], as high as it is without.
  Widget _awaitingRule(AppLocalizations words, double height) => SizedBox(
    key: const ValueKey('changes-awaiting'),
    height: height,
    child: Center(
      child: LinearProgressIndicator(
        minHeight: math.min(height, 2),
        semanticsLabel: words.changesReading,
      ),
    ),
  );

  Widget _wide(
    BuildContext context,
    ThemeData theme,
    AppLocalizations words,
    TaskChanges changes,
    double chosen,
    double most,
  ) {
    final side = math.min(chosen, most);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('changes-side'),
          width: side,
          color: panelGround(theme.brightness),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                () {
                  final most =
                      constraints.maxHeight * (_isSession ? 0.5 : 0.45);
                  final rows = _partRows(words, changes);
                  _holdParts(rows, most);
                  return ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: most),
                    child: _partsList(theme, words, rows, controller: _parts),
                  );
                }(),
                if (_isAwaiting)
                  _awaitingRule(words, _ruleHeight)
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
            ),
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: panelRule(theme)),
        Expanded(child: _file(context, theme, words)),
      ],
    );
    if (widget.onSide == null) return row;
    return Stack(
      fit: StackFit.expand,
      children: [
        row,
        // Over the side's own padding: the line stands at its right edge.
        Positioned(
          left: side - 4,
          width: 5,
          top: 0,
          bottom: 0,
          child: SideDivider(
            key: const ValueKey('changes-divider'),
            width: side,
            widensRightward: true,
            onResize: (width) => widget.onSide!(math.min(width, most)),
            onEnd: () {
              act(
                const Act(
                  OwnerAction.panelResize,
                  by: ActBy.drag,
                  what: ActOf.changes,
                ),
              );
              widget.onSideEnd?.call();
            },
          ),
        ),
      ],
    );
  }

  Widget _folded(
    BuildContext context,
    ThemeData theme,
    AppLocalizations words,
    TaskChanges changes,
  ) {
    final small = theme.textTheme.bodySmall;
    final file = _book.shown?.file;
    Widget menu({
      required Key key,
      required MenuController controller,
      required String said,
      required String? count,
      required ActOf what,
      required double? height,
      required Widget Function() list,
    }) => LayoutBuilder(
      builder: (context, constraints) => MenuAnchor(
        controller: controller,
        style: panelMenuStyle(theme),
        menuChildren: [
          // Its size said: a menu asks its list for one, which a list that
          // scrolls does not know.
          SizedBox(
            width: constraints.maxWidth - 16,
            height: height == null ? null : math.min(height, 420),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: list(),
            ),
          ),
        ],
        child: ChangesRow(
          key: key,
          act: _act(what),
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  said,
                  style: loudIn(theme, small, null),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (count != null)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text(count, style: quietIn(theme, small, null)),
                ),
              Icon(
                Icons.expand_more,
                size: 14,
                color: quietIn(theme, small, null)?.color,
              ),
            ],
          ),
        ),
      ),
    );
    final files = _book.files;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(
          color: panelGround(theme.brightness),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 3, 4, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                menu(
                  key: const ValueKey('changes-parts-menu'),
                  controller: _partsMenu,
                  said: _choiceSaid(words, changes),
                  count: switch (_book.count) {
                    final count? when _several(changes) > 0 => _countSaid(
                      words,
                      count,
                    ),
                    _ => null,
                  },
                  what: ActOf.menu,
                  height: _partsHeight(_partRows(words, changes)),
                  list: () =>
                      _partsList(theme, words, _partRows(words, changes)),
                ),
                menu(
                  key: const ValueKey('changes-files-menu'),
                  controller: _filesMenu,
                  said: file == null
                      ? files == null
                            ? words.changesReading
                            : words.changesEmpty
                      : file.path.substring(file.path.lastIndexOf('/') + 1),
                  count: files == null ? null : '${files.length}',
                  what: ActOf.files,
                  height: files == null || files.isEmpty
                      ? null
                      : _fileRows(files)
                            .fold(0, (sum, row) => sum! + _heightOf(row)),
                  list: () => _filesList(theme, words, inMenu: true),
                ),
                ?_commentsRow(theme, words),
                ..._notes(theme, words, changes),
              ],
            ),
          ),
        ),
        if (_isAwaiting)
          _awaitingRule(words, 1)
        else
          Divider(height: 1, thickness: 1, color: panelRule(theme)),
        Expanded(child: _file(context, theme, words)),
      ],
    );
  }

  /// The part chosen in words: its name, or the first and the last of
  /// several.
  String _choiceSaid(AppLocalizations words, TaskChanges changes) {
    String said(ChangeStretch stretch) {
      final (:name, :time) = _nameOf(words, changes, stretch);
      return time == null ? name : '$name, $time';
    }

    return switch (_book.choice) {
      ChangesUncommitted() => words.changesUncommitted,
      ChangesStretches() => switch (changes.chosen(_book.choice)) {
        [] => _wholeSaid(words, null),
        [final one] => said(one),
        [final first, ..., final last] => '${said(first)} — ${said(last)}',
      },
      final ChangesWhole whole => _wholeSaid(words, changes.wholeOf(whole)),
      ChangesNear() => _wholeSaid(words, null),
    };
  }

  /// The whole of the work, [of] a copy where a session's stands in several.
  String _wholeSaid(AppLocalizations words, ChangeStretch? of) => !_isSession
      ? words.changesWhole
      : switch (of?.folder) {
          final folder? => '${words.changesWholeSession} · ${_lastOf(folder)}',
          null => words.changesWholeSession,
        };

  ({String name, String? time}) _nameOf(
    AppLocalizations words,
    TaskChanges changes,
    ChangeStretch stretch,
  ) => _isSession
      ? changeSessionStretchName(words, stretch)
      : changeStretchName(
          words,
          stretch,
          first: identical(stretch, changes.stretches.firstOrNull),
          stageName: widget.stageName,
        );

  /// The rows of the list of parts as it stands: the wholes, the uncommitted,
  /// and under a rule the stretches, a session's the last one first and its
  /// messages without edits folded.
  List<_PartRow> _partRows(AppLocalizations words, TaskChanges changes) {
    final chosen = changes.chosen(_book.choice).map((one) => one.from).toSet();
    final wholes = [?changes.total, ...changes.earlier.reversed];
    _Part whole(ChangeStretch of, {required bool goesOn}) {
      final choice = goesOn ? const ChangesWhole() : ChangesWhole(of.from);
      return _Part(
        choice,
        name: _wholeSaid(words, of),
        count: of.count,
        lost: of.lost,
        id: goesOn ? 'whole' : 'whole-${of.from}',
        on: _book.choice == choice,
      );
    }

    _Part part(ChangeStretch stretch) {
      final (:name, :time) = _nameOf(words, changes, stretch);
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
          _unfolded.contains(from) ||
          run.any((one) => chosen.contains(one.from));
      rows
        ..add(_IdleParts(from, run.length, open: open))
        ..addAll([if (open) ...run.map(part)]);
      at = end;
    }
    return rows;
  }

  /// The runs of messages without edits unfolded, by their earliest.
  final _unfolded = <int>{};

  void _foldIdle(_IdleParts idle) => setState(() {
    if (!_unfolded.remove(idle.from)) _unfolded.add(idle.from);
    // The owner's own press moves the rows under it, and nothing holds.
    _partTops = const {};
  });

  final _parts = ScrollController();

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
      height += row.height;
    }
    _partTops = tops;
    if (!_parts.hasClients) return;
    final at = _parts.position;
    bool seen(String id) => switch (was[id]) {
      final top? =>
        tops.containsKey(id) &&
            top + _rowHeight > at.pixels &&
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

  static double _partsHeight(List<_PartRow> rows) =>
      rows.fold(0, (height, row) => height + row.height);

  Widget _partsList(
    ThemeData theme,
    AppLocalizations words,
    List<_PartRow> rows, {
    ScrollController? controller,
  }) => ListView.builder(
    key: const ValueKey('changes-parts'),
    controller: controller,
    primary: false,
    shrinkWrap: true,
    padding: EdgeInsets.zero,
    itemCount: rows.length,
    itemExtentBuilder: (index, _) =>
        index >= rows.length ? null : rows[index].height,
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
      height: _rowHeight,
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
    final notes = changes.notesOf(_book.choice);
    return [
      for (final said in [
        ?_trouble(words),
        if (!changes.code) words.changesNoCode,
        if (changes.reviewsOnly) words.changesReviewsOnly,
        if (_isLost)
          words.changesStretchLost
        else if (notes.shared)
          words.changesShared
        else if (_isSession)
          if (_folderOf(changes) case final folder?)
            words.changesSessionFolder(_lastOf(folder)),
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
            said,
            style: quietIn(theme, theme.textTheme.bodySmall, null),
          ),
        ),
    ];
  }

  /// The copy the part shown is of.
  String? _folderOf(TaskChanges changes) => switch (_book.choice) {
    final ChangesWhole whole => changes.wholeOf(whole)?.folder ?? changes.copy,
    ChangesStretches() =>
      changes.chosen(_book.choice).firstOrNull?.folder ?? changes.copy,
    _ => changes.copy,
  };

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
      waitDuration: const Duration(milliseconds: 500),
      child: ChangesRow(
        key: ValueKey(forward ? 'comments-next' : 'comments-previous'),
        act: _stepAct(forward),
        onTap: () => comments.step(forward: forward),
        child: Icon(
          forward ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
          size: 16,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
    return SizedBox(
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
                    height: _rowHeight,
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
  }

  static double _heightOf(Object row) =>
      row is _Head ? _headHeight : _rowHeight;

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

  Widget _filesList(
    ThemeData theme,
    AppLocalizations words, {
    bool inMenu = false,
  }) {
    final files = _book.files;
    if (files == null || files.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
        child: Text(
          // Said over the list already.
          _isLost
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
      controller: inMenu ? null : _files,
      primary: false,
      padding: EdgeInsets.zero,
      itemCount: rows.length,
      itemExtentBuilder: (index, _) =>
          index >= rows.length ? null : _heightOf(rows[index]),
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
    height: _headHeight,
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
    final quiet = quietIn(theme, small, null);
    final loud = loudIn(theme, small, null);
    final cut = file.path.lastIndexOf('/');
    final row = ChangesRow(
      key: ValueKey('changes-file-${file.key}'),
      act: _act(ActOf.file),
      chosen: file.key == _book.chosenFile,
      onTap: () => _chooseFile(file),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: file.path.substring(cut + 1),
                    style: loud?.copyWith(color: _signColour(theme, file)),
                  ),
                  if (cut > 0)
                    TextSpan(
                      text: '  ${file.path.substring(0, cut)}',
                      style: quiet,
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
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
                      color: _dim(
                        theme,
                        sectionHueColour(SectionHue.green, theme.brightness),
                      ),
                    ),
                  ),
                if (file.removed > 0)
                  TextSpan(
                    text: '${file.added > 0 ? ' ' : ''}−${file.removed}',
                    style: TextStyle(
                      color: _dim(
                        theme,
                        sectionHueColour(SectionHue.red, theme.brightness),
                      ),
                    ),
                  ),
              ],
            ),
            style: small,
          ),
          _sign(theme, file),
        ],
      ),
    );
    return Tooltip(
      message: [
        file.path,
        if (file.change != FileChange.modified)
          words.changesFileIs(file.change.name),
        if (file.oldPath case final old?) words.changesRenamed(old),
      ].join('\n'),
      waitDuration: const Duration(milliseconds: 700),
      child: row,
    );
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

  /// What became of [file] by the letter and the colour the tree of files
  /// and VS Code give it (the owner at the trial of task 452: «давай как в
  /// vscode буквами и цветом»; a word took the room of its name).
  static GitSign _signOf(ChangedFile file) => switch (file.change) {
    FileChange.added => GitSign.added,
    FileChange.deleted => GitSign.deleted,
    FileChange.renamed => GitSign.renamed,
    FileChange.modified => GitSign.modified,
  };

  /// [_signOf]'s colour; a deleted file's, which the tree leaves quiet, is
  /// the red of its lines. Dimmed: here every file wears one, where in the
  /// tree a few do («цвета файлов давай сделаем менее яркими», the owner at
  /// the trial of task 452).
  static Color _signColour(ThemeData theme, ChangedFile file) => _dim(
    theme,
    _signOf(file).colour(theme) ??
        sectionHueColour(SectionHue.red, theme.brightness),
  );

  /// [colour] on its way to the grey of the folders' names.
  static Color _dim(ThemeData theme, Color colour) => Color.lerp(
    colour,
    quietIn(theme, theme.textTheme.bodySmall, null)?.color ?? colour,
    0.45,
  )!;

  Widget _sign(ThemeData theme, ChangedFile file) => SizedBox(
    width: 18,
    child: Text(
      _signOf(file).letter,
      key: ValueKey('changes-sign-${file.key}'),
      textAlign: TextAlign.right,
      style: theme.textTheme.bodySmall?.copyWith(
        color: _signColour(theme, file),
      ),
    ),
  );

  Widget _file(BuildContext context, ThemeData theme, AppLocalizations words) {
    final shown = _book.shown;
    final files = _book.files;
    if (shown == null) {
      return _Said(
        _isLost
            ? words.changesStretchLost
            : files != null && files.isEmpty
            ? words.changesEmpty
            : _trouble(words) ?? words.changesReading,
      );
    }
    final small = theme.textTheme.bodySmall;
    final file = shown.file;
    final at = _book.at;
    final document = shown.document;
    final said = document == null
        ? ''
        : at.count == 0
        ? (shown.base == document.text ? words.changesSameLines : '')
        : at.index < 0
        ? words.changesSteps(at.count)
        : words.changesStep(at.index + 1, at.count);
    Widget step({required bool forward}) {
      final can = _book.canStep(forward: forward);
      return Tooltip(
        message: forward ? words.changesNext : words.changesPrevious,
        waitDuration: const Duration(milliseconds: 500),
        child: ChangesRow(
          key: ValueKey(forward ? 'changes-next' : 'changes-previous'),
          act: _stepAct(forward),
          onTap: can ? () => _step(forward: forward) : null,
          child: Icon(
            forward ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
            size: 16,
            color: can
                ? theme.colorScheme.onSurface
                : theme.colorScheme.onSurface.withValues(alpha: 0.35),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 26,
          color: panelGround(theme.brightness),
          padding: const EdgeInsets.only(left: 8, right: 2),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        file.path,
                        key: const ValueKey('changes-path'),
                        style: loudIn(
                          theme,
                          small,
                          null,
                        )?.copyWith(color: _signColour(theme, file)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _sign(theme, file),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                said,
                key: const ValueKey('changes-at'),
                style: quietIn(theme, small, null),
              ),
              const SizedBox(width: 2),
              if (widget.comments case final comments? when comments.adds)
                Tooltip(
                  message: words.lineCommentFile,
                  waitDuration: const Duration(milliseconds: 500),
                  child: ChangesRow(
                    key: const ValueKey('comments-on-file'),
                    act: _act(ActOf.lineComment),
                    onTap: comments.writeOnFile,
                    child: Icon(
                      Icons.add_comment_outlined,
                      size: 13,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              step(forward: false),
              step(forward: true),
            ],
          ),
        ),
        if (_book.gone)
          ColoredBox(
            color: theme.colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                words.changesGone,
                style: small?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ),
        Expanded(
          child: switch (widget.comments) {
            null => _content(words, shown, null),
            final comments => LineCommentsPane(
              key: _pane,
              book: comments,
              shown: shown,
              onDone: _keys.requestFocus,
              builder: (context, laid) => _content(words, shown, laid),
            ),
          },
        ),
      ],
    );
  }

  /// The open file's picture, or its lines with [laid] over them.
  Widget _content(
    AppLocalizations words,
    ShownChange shown,
    LineCommentsLaid? laid,
  ) {
    final file = shown.file;
    final document = shown.document;
    if (shown.picture case final picture?) {
      return ValueListenableBuilder(
        key: ValueKey(file.key),
        valueListenable: widget.pictureView,
        builder: (context, view, _) => PictureChangeView(
          picture: picture,
          stand: _book.stand,
          view: view,
          onView: widget.onPictureView,
          onTouched: _keys.requestFocus,
          actOf: _act,
        ),
      );
    }
    if (document == null) {
      return _Said(switch (shown.gap) {
        ChangeGap.binary => words.changesBinary,
        ChangeGap.large => words.changesLarge,
        _ => words.changesUnread,
      });
    }
    final markdown = consoleLinkIsMarkdown(file.path);
    return MarkdownView(
      key: ValueKey(file.key),
      path: document.path,
      document: document,
      links: widget.links,
      look: MdLook.changes,
      base: shown.base,
      plain: !markdown,
      language: markdown
          ? null
          : consoleLinkIsPage(file.path)
          ? 'markup'
          : codeLanguageOfPath(file.path),
      tonesOf: widget.tonesOf,
      place: _book.spot.place,
      change: _book.change,
      onPlace: (place) {
        _book.placed(place);
        widget.onSpot?.call(_book.spot);
      },
      onChanges: _book.changesSeen,
      over: laid?.over,
      onLine: laid?.onLine,
      lines: laid?.lines,
    );
  }
}

/// A heading in the list of files.
final class _Head {
  const _Head({required this.documents, required this.count});

  final bool documents;
  final int count;
}

/// A line in place of what is not there.
class _Said extends StatelessWidget {
  const _Said(this.said, {this.onRetry});

  final String said;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              said,
              key: const ValueKey('changes-said'),
              textAlign: TextAlign.center,
              style: quietIn(theme, theme.textTheme.bodyMedium, null),
            ),
            if (onRetry != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton(
                  onPressed: acted(
                    const Act(OwnerAction.changesPress, what: ActOf.again),
                    onRetry,
                  ),
                  child: Text(AppLocalizations.of(context)!.changesRetry),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
