import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/console_palette.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart';
import '../shared/window_measure.dart';
import '../tracker/tracker_offers.dart' show trackerRefusalSaid;
import 'line_comment_card.dart' show lineCommentInput, lineCommentWhere;
import 'line_comments_book.dart';
import 'line_drafts.dart';
import 'line_place.dart';

/// A button of the comments, no taller than the rows beside it.
ButtonStyle lineCommentsButton(
  ThemeData theme, {
  double height = 26,
  double across = 10,
}) => ButtonStyle(
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: across)),
  minimumSize: WidgetStatePropertyAll(Size(0, height)),
  maximumSize: WidgetStatePropertyAll(Size(double.infinity, height)),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  textStyle: WidgetStatePropertyAll(theme.textTheme.bodySmall),
);

/// Where the list of the comments to be sent lies in the window: its upper
/// right corner at [corner], under the row it is opened from, or as far up as
/// it has to go to be whole. The panel is narrower than it, and it lies over
/// the file.
class LineCommentsSendLayout extends SingleChildLayoutDelegate {
  const LineCommentsSendLayout(this.corner);

  final Offset corner;
  static const _edge = 8.0, _widest = 520.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.max(0.0, math.min(_widest, corner.dx - _edge));
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(0, constraints.maxHeight - 2 * _edge),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    corner.dx - childSize.width,
    math.max(
      _edge,
      math.min(corner.dy, size.height - childSize.height - _edge),
    ),
  );

  @override
  bool shouldRelayout(LineCommentsSendLayout old) => old.corner != corner;
}

/// The owner's comments that go to the session together, before they go
/// (task 382): each with its place and words, to be gone to or deleted, a
/// field for words to all of them, and who reads them.
class LineCommentsSend extends StatefulWidget {
  const LineCommentsSend({
    super.key,
    required this.book,
    required this.group,
    required this.onClose,
  });

  final LineCommentsBook book;

  /// What a press on does not count as one outside it, besides itself.
  final Object group;
  final VoidCallback onClose;

  @override
  State<LineCommentsSend> createState() => _LineCommentsSendState();
}

class _LineCommentsSendState extends State<LineCommentsSend> {
  late final _text = TextEditingController(text: widget.book.drafts.words);
  final _focus = FocusNode(debugLabel: 'words to all the comments');
  final _list = ScrollController();
  final _stages = MenuController();

  /// The stage chosen to return the task to. Chosen, it sends nothing: the
  /// owner took the menu for a way to send («не совсем понятно, что это была
  /// кнопка возврата на этап. причём сразу без подтверждения», 2026-12-23).
  /// The list closed forgets it.
  String? _returning;

  LineCommentsBook get _book => widget.book;

  @override
  void initState() {
    super.initState();
    _text.addListener(_typed);
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    _list.dispose();
    super.dispose();
  }

  void _typed() {
    if (_book.drafts.words == _text.text) return;
    setState(() => _book.drafts.words = _text.text);
  }

  bool get _tooLong => _text.text.trim().length > LineDrafts.longestWords;

  Future<void> _send({String? returning}) async {
    if (await _book.send(returning: returning) && mounted) widget.onClose();
  }

  void _show(LineDraft draft) {
    widget.onClose();
    _book.show(_sentOf(draft)?.id ?? draft.id);
  }

  /// The comment [draft] adds words to.
  ({String id, LinePlace place})? _sentOf(LineDraft draft) =>
      switch (draft.comment) {
        final number? => switch (_book.sent.comment(number)) {
          final sent? => (id: sent.id, place: sent.place),
          null => null,
        },
        null => null,
      };

  void _remove(LineDraft draft) {
    _book.drafts.remove(draft.id);
    if (_book.toSend.isEmpty) widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final small = theme.textTheme.bodySmall!;
    final quiet = quietIn(theme, small, null)!;
    final drafts = _book.toSend;
    final (:to, working: _, :stage, :stages) = _book.reader;
    final returning = stages.where((one) => one.$1 == _returning).firstOrNull;
    final goes =
        drafts.isNotEmpty &&
        !_tooLong &&
        !_book.sending &&
        to != LineCommentsTo.nobody;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      },
      child: TapRegion(
        groupId: widget.group,
        // Its own menu lies outside it.
        onTapOutside: (_) {
          if (!_stages.isOpen) widget.onClose();
        },
        child: Material(
          key: const ValueKey('comments-send'),
          elevation: 8,
          color: panelGround(theme.brightness),
          shape: RoundedRectangleBorder(
            side: BorderSide(color: panelRule(theme)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  words.lineCommentsSendTitle(drafts.length),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Flexible(
                  child: Scrollbar(
                    controller: _list,
                    child: ListView(
                      controller: _list,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        for (final draft in drafts)
                          _row(words, small, quiet, draft),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                _field(theme, words, small, quiet),
                if (_tooLong)
                  _note(
                    words.lineCommentTooLong(
                      LineDrafts.longestWords,
                      _text.text.trim().length,
                    ),
                    theme,
                    small,
                  ),
                if (_book.refused case final error?)
                  _note(trackerRefusalSaid(words, error), theme, small),
                if (stages.isNotEmpty)
                  _after(theme, words, small, stage, stages, returning),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      switch (to) {
                        LineCommentsTo.session => words.lineCommentsLive,
                        LineCommentsTo.next => words.lineCommentsNoSession,
                        LineCommentsTo.noteAtWork =>
                          words.lineCommentsNoteAtWork,
                        LineCommentsTo.noteWhenWritten =>
                          words.lineCommentsNoteWhenWritten,
                        LineCommentsTo.nobody => words.lineCommentsNobody,
                      },
                      key: const ValueKey('comments-send-to'),
                      style: quiet,
                    ),
                    FilledButton(
                      key: const ValueKey('comments-send-now'),
                      style: lineCommentsButton(theme),
                      // Told as the change of the tracker it is.
                      onPressed: goes
                          ? () => unawaited(_send(returning: returning?.$1))
                          : null,
                      child: Text(
                        returning == null
                            ? words.lineCommentsSendNow
                            : words.lineCommentsSendBack,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What becomes of the task at a gate once they are sent, and the menu to
  /// have it returned to a stage.
  Widget _after(
    ThemeData theme,
    AppLocalizations words,
    TextStyle small,
    (String, String)? stage,
    List<(String, String)> stages,
    (String, String)? returning,
  ) {
    void take(String? key) => setState(() => _returning = key);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(
            switch ((returning, stage)) {
              (null, null) => words.lineCommentsStaysAnywhere,
              (null, (_, final name)) => words.lineCommentsStays(name),
              ((final key, final name), final at) =>
                key == at?.$1
                    ? words.lineCommentsBackHere(name)
                    : words.lineCommentsBack(name),
            },
            key: const ValueKey('comments-after'),
            style: returning == null
                ? small
                : small.copyWith(
                    color: sectionHueColour(
                      SectionHue.orange,
                      theme.brightness,
                    ),
                  ),
          ),
          MenuAnchor(
            controller: _stages,
            style: panelMenuStyle(theme),
            menuChildren: WindowSized.all([
              for (final (key, name) in stages)
                MenuItemButton(
                  key: ValueKey('comments-return-$key'),
                  style: panelMenuItemStyle(theme),
                  onPressed: acted(
                    const Act(
                      OwnerAction.changesPress,
                      what: ActOf.lineComment,
                    ),
                    () => take(key),
                  ),
                  child: Text(name),
                ),
            ]),
            child: OutlinedButton(
              key: const ValueKey('comments-return'),
              style: lineCommentsButton(theme),
              onPressed: () =>
                  _stages.isOpen ? _stages.close() : _stages.open(),
              child: Text(words.lineCommentsReturn),
            ),
          ),
          if (returning != null)
            TextButton(
              key: const ValueKey('comments-no-return'),
              style: lineCommentsButton(theme),
              onPressed: acted(
                const Act(
                  OwnerAction.changesPress,
                  what: ActOf.lineComment,
                  on: false,
                ),
                () => take(null),
              ),
              child: Text(words.lineCommentsNoReturn),
            ),
        ],
      ),
    );
  }

  Widget _note(String said, ThemeData theme, TextStyle small) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(
      said,
      key: const ValueKey('comments-send-note'),
      style: small.copyWith(
        color: sectionHueColour(SectionHue.orange, theme.brightness),
      ),
    ),
  );

  Widget _row(
    AppLocalizations words,
    TextStyle small,
    TextStyle quiet,
    LineDraft draft,
  ) {
    final place = draft.place ?? _sentOf(draft)?.place;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: PlainPress(
              key: ValueKey('comments-send-go-${draft.id}'),
              act: const Act(OwnerAction.changesPress, what: ActOf.lineComment),
              onPressed: () => _show(draft),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (place != null)
                    Text(
                      lineCommentWhere(words, place),
                      style: quiet,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  Text(
                    draft.text,
                    style: small,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          Tooltip(
            message: words.lineCommentDelete,
            child: PlainPress(
              key: ValueKey('comments-send-remove-${draft.id}'),
              act: const Act(
                OwnerAction.changesPress,
                what: ActOf.lineComment,
                on: false,
              ),
              onPressed: _book.sending ? null : () => _remove(draft),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 2, 0, 6),
                child: Icon(Icons.close, size: 14, color: quiet.color),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The field of the words to all of them.
  Widget _field(
    ThemeData theme,
    AppLocalizations words,
    TextStyle small,
    TextStyle quiet,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: consoleTheme(theme.brightness).background,
        border: Border.all(color: panelRule(theme)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: lineCommentInput(
        key: const ValueKey('comments-send-words'),
        controller: _text,
        focusNode: _focus,
        style: small,
        hint: words.lineCommentsWords,
        hintStyle: quiet,
        minLines: 1,
        maxLines: 6,
      ),
    );
  }
}
