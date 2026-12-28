import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/console_link.dart';
import '../console/console_palette.dart';
import '../core/platform/platform_keys.dart';
import '../highlight/code_tones.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdLook;
import '../markdown/md_view.dart';
import '../panel/compact_block.dart';
import 'changed_file_name.dart';
import 'changes_row.dart';
import 'changes_words.dart';
import 'line_comments_book.dart';
import 'line_comments_pane.dart';
import 'picture_change.dart';
import 'picture_view.dart';
import 'task_changes.dart';
import 'task_changes_book.dart';

/// What a task changed (task 452), or a session (task 453): the open file
/// with its lines added and removed, as [MarkdownView] draws a file's
/// changes, over the whole centre. The parts of the work and the files stand
/// in the right panel, in `ChangesSide`, on the same books (task 483). See
/// `docs/records/2026-12-25-changes-panel-design.md`.
class TaskChangesView extends StatefulWidget {
  const TaskChangesView({
    super.key,
    required this.book,
    this.comments,
    required this.links,
    required this.stageName,
    this.listed = const AlwaysStoppedAnimation(true),
    this.onSpot,
    this.pictureView = const AlwaysStoppedAnimation(PictureView.diff),
    this.onPictureView,
    this.tonesOf = codeTonesAway,
  });

  final TaskChangesBook book;

  /// The owner's comments on the lines (task 382); none in a window without
  /// them.
  final LineCommentsBook? comments;
  final ConsoleLinks links;
  final StageNames stageName;

  /// Whether the owner sees the list beside the file. While they do not, the
  /// file's head says the part of the work it is of, and what keeps it from
  /// being read anew stands under it.
  final ValueListenable<bool> listed;

  /// Told where the tab is as that changes ([TaskChangesBook.spot]).
  final ValueChanged<ChangesSpot>? onSpot;

  /// How a changed picture is shown, and what the owner chose instead.
  final ValueListenable<PictureView> pictureView;
  final ValueChanged<PictureView>? onPictureView;

  /// See [MarkdownView.tonesOf].
  final Future<Uint8List?> Function(String code, String language) tonesOf;

  /// How much of the head the name of the part may take.
  static const partShare = 0.4;

  @override
  State<TaskChangesView> createState() => _TaskChangesViewState();
}

class _TaskChangesViewState extends State<TaskChangesView> {
  final _pane = GlobalKey<LineCommentsPaneState>();
  String? _told;

  TaskChangesBook get _book => widget.book;
  FocusNode get _keys => _book.list.keys;
  bool get _isSession => _book.of is ChangesOfSession;

  @override
  void initState() {
    super.initState();
    _book
      ..addListener(_moved)
      ..attend();
    widget.comments?.attend();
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
    super.dispose();
  }

  void _moved() {
    final spot = _book.spot;
    if (spot.written != _told) {
      _told = spot.written;
      widget.onSpot?.call(spot);
    }
    _keepKeys();
  }

  /// Leaves the keys here as the text that had them goes and what comes has
  /// none to take them: a file that is no text, or is too large. Another text
  /// takes them itself.
  void _keepKeys() {
    final hadByText = _keys.hasFocus && !_keys.hasPrimaryFocus;
    if (!hadByText || _book.shown?.document != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _book.list.takeKeys();
    });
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

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _keys,
    onKeyEvent: _key,
    child: ListenableBuilder(
      listenable: Listenable.merge([_book, widget.comments, widget.listed]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final words = AppLocalizations.of(context)!;
        final said = ChangesWords(words, _book, widget.stageName);
        final changes = _book.changes;
        return Material(
          color: consoleTheme(theme.brightness).background,
          child: changes == null
              ? _Said(
                  said.trouble ?? words.changesReading,
                  onRetry: _book.problem == null || said.isOld
                      ? null
                      : _book.retry,
                )
              : changes.stretches.isEmpty && changes.total == null
              ? _Said(_nothing(words, changes))
              : _file(theme, words, said, changes),
        );
      },
    ),
  );

  /// Why there are no changes at all.
  String _nothing(AppLocalizations words, TaskChanges changes) => _isSession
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
      : words.changesNotTaken;

  Widget _file(
    ThemeData theme,
    AppLocalizations words,
    ChangesWords said,
    TaskChanges changes,
  ) {
    final shown = _book.shown;
    final listed = widget.listed.value;
    final trouble = said.trouble;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shown != null || !listed)
          _head(theme, words, shown, listed ? null : said.choice(changes)),
        // The list says both where it is seen.
        if (!listed && trouble != null && shown != null)
          _band(theme, trouble, const ValueKey('changes-trouble')),
        if (_book.gone && shown != null)
          _band(theme, words.changesGone, const ValueKey('changes-gone')),
        Expanded(
          child: shown == null
              ? _Said(
                  said.isLost
                      ? words.changesStretchLost
                      : _book.files?.isEmpty ?? false
                      ? words.changesEmpty
                      : trouble ?? words.changesReading,
                )
              : switch (widget.comments) {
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

  /// A line under the head that is to be read before the file.
  Widget _band(ThemeData theme, String said, Key key) => ColoredBox(
    key: key,
    color: theme.colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        said,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSecondaryContainer,
        ),
      ),
    ),
  );

  /// The file's name, where in its edits the reader is, and the ways on;
  /// before them the [part] of the work it is of, where no list says it.
  Widget _head(
    ThemeData theme,
    AppLocalizations words,
    ShownChange? shown,
    String? part,
  ) {
    final small = theme.textTheme.bodySmall;
    final quiet = quietIn(theme, small, null);
    final head = Container(
      height: 26,
      color: panelGround(theme.brightness),
      padding: const EdgeInsets.only(left: 8, right: 2),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            if (part != null) ...[
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * TaskChangesView.partShare,
                ),
                child: Tooltip(
                  message: part,
                  waitDuration: const Duration(milliseconds: 700),
                  child: Text(
                    part,
                    key: const ValueKey('changes-of-part'),
                    style: quiet,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            if (shown != null) ..._fileHead(theme, words, shown, quiet),
          ],
        ),
      ),
    );
    if (part == null || !_book.isAwaiting) return head;
    // Over the head's edge, as the list has it over its rule: nothing moves
    // as it comes and goes.
    return Stack(
      children: [
        head,
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ChangesAwaiting(height: 2),
        ),
      ],
    );
  }

  List<Widget> _fileHead(
    ThemeData theme,
    AppLocalizations words,
    ShownChange shown,
    TextStyle? quiet,
  ) {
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

    return [
      Expanded(
        child: Row(
          children: [
            Flexible(
              child: Tooltip(
                message: changedFileHint(words, file),
                waitDuration: const Duration(milliseconds: 700),
                child: ChangedFileName(
                  file,
                  key: const ValueKey('changes-path'),
                ),
              ),
            ),
            ChangedFileSign(file),
          ],
        ),
      ),
      const SizedBox(width: 8),
      Text(said, key: const ValueKey('changes-at'), style: quiet),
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
    ];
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
      onPlace: (place, _) {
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
