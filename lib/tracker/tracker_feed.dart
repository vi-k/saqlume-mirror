/// A task's feed on the Conversation's page: «вообще во всём сделай
/// оформление как в Беседе» (the owner, 2026-11-28). Its text is
/// [trackerPage]'s; over the page stand what the text cannot hold: the
/// pictures in the room at an entry's top, the tick of an entry a session
/// read, and the words of what can be done with the entry under the
/// pointer, in the blank line under it. The design is
/// `docs/records/2026-11-28-task-page-design.md`.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../changes/task_changes.dart' show ChangesNear;
import '../console/console_font.dart';
import '../console/console_link.dart' show ConsoleLinks;
import '../console/console_palette.dart';
import '../console/conversation_view.dart'
    show
        ConversationToEnd,
        conversationInks,
        conversationLitAlpha,
        conversationPageInks;
import '../console/drawer_colour.dart';
import '../console/drawer_line.dart';
import '../console/quoting.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart';
import '../markdown/md_glyphs.dart';
import '../markdown/md_grid_view.dart';
import '../panel/blocks/agent_marks.dart';
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/button_shape.dart';
import '../shared/entry_pictures.dart';
import '../shared/smaller_image.dart' show PixelSize;
import 'tracker_answer.dart';
import 'tracker_book.dart' show TrackerSpot;
import 'tracker_directory.dart';
import 'tracker_edits.dart';
import 'tracker_folds.dart';
import 'tracker_grid.dart';
import 'tracker_image_scale.dart';
import 'tracker_model.dart';
import 'tracker_mosaic.dart';
import 'tracker_numbers.dart';
import 'tracker_offers.dart'
    show
        trackerOfferPressSpan,
        trackerOfferPressTip,
        trackerOfferPresses,
        trackerOfferTipped;
import 'tracker_page.dart';
import 'tracker_questions.dart' show trackerQuestionPresses;

/// The pictures' sizes, read from their files once: their pixels per
/// point, and their own size in points.
final class TrackerPictureSizes {
  final _scales = <String, double>{};
  final _points = <String, Size>{};

  double scaleOf(String path) =>
      _scales.putIfAbsent(path, () => trackerImageScale(File(path)));

  /// The picture's own size in points, by its pixels and the density its
  /// file names; null while its size does not read.
  Size? pointsOf(String path) {
    if (_points[path] case final size?) return size;
    final pixels = trackerImagePixels(File(path));
    if (pixels == null) return null;
    return _points[path] = pixels / scaleOf(path);
  }

  /// The pixels to decode the picture at [path] at to stand in [box], in
  /// points, on a screen of [ratio] pixels to a point: across and down,
  /// as filling the box ([cover]) or standing in it; null to decode it
  /// whole, as when it is no larger or its size does not read.
  ///
  /// A screenshot decoded whole is 17 MB for a tile of a hundred points:
  /// a feed of 325 of them was «очень медленно» (the owner's word of
  /// 2026-11-20), the image cache holding a few and decoding the rest
  /// again on every build.
  PixelSize? decodeAt(
    String path,
    Size box,
    double ratio, {
    bool cover = false,
  }) {
    final points = pointsOf(path);
    if (points == null || box.isEmpty) return null;
    final pixels = points * scaleOf(path);
    final across = box.width * ratio / pixels.width;
    final down = box.height * ratio / pixels.height;
    final scale = cover ? math.max(across, down) : math.min(across, down);
    if (scale >= 1) return null;
    return (
      width: math.max(1, (pixels.width * scale).ceil()),
      height: math.max(1, (pixels.height * scale).ceil()),
    );
  }
}

/// «Accept» under the owner's words that meant to accept the gate [stage]
/// item [item] waits at (task 256): [stage] the stage's name, the press
/// [onPressed] the same as «Accept stage» of that item.
typedef TrackerNearPress = ({int item, String stage, VoidCallback onPressed});

/// The feed of [task] on a page of its own, as the Conversation draws a
/// session's ([trackerPage]). It opens at [spot], or at its newest entry,
/// and says where it is read as it scrolls ([onSpot]). A link to a task,
/// `#12` as [numbers] makes it, opens that task's tab ([onOpenTask]); a
/// picture opens beside the console ([onOpenFile]).
class TrackerFeed extends StatefulWidget {
  const TrackerFeed({
    super.key,
    required this.task,
    required this.project,
    required this.links,
    required this.pictures,
    required this.onReply,
    required this.onEdit,
    required this.onDelete,
    required this.onRemovePicture,
    this.spot,
    this.onSpot,
    this.opened = const {},
    this.onOpened,
    this.unfolded = const {},
    this.onUnfolded,
    this.numbers,
    this.directory,
    this.onOpenFile,
    this.onOpenTask,
    this.onOpenRoutine,
    this.onOpenElsewhere,
    this.onOpenChanges,
    this.onOpenComment,
    this.readOnly = false,
    this.stages,
    this.request,
    this.requestEdits = false,
    this.fileRows,
    this.files,
    this.onDecideOffer,
    this.onDecideEdit,
    this.decidingOffers = const {},
    this.onAnswerQuestion,
    this.answerTyped,
    this.acceptNear = const {},
    this.acceptingNear = false,
    this.typedShown = false,
    this.toSession = false,
    this.quoteTo,
  });

  final TrackerTask task;

  /// The owner's press on an open offer of the feed (task 167): «Make a
  /// task», «Fix it here» or «Drop» under its card. None, and the card
  /// offers none.
  final void Function(int offer, TrackerOfferDecision decision)? onDecideOffer;

  /// The owner's press on a session's edit of a periodic task that waits
  /// (task 334): «Accept» or «Reject» under its card. None, and the card
  /// offers none.
  final void Function(TrackerRoutineEdit edit, TrackerEditDecision decision)?
  onDecideEdit;

  /// The owner's answer to a session's question of the feed (task 267): an
  /// option pressed, or words of their own typed under its card, which
  /// [answerTyped] keeps. Either none, and the card takes none.
  final void Function(int question, int? option, String said)? onAnswerQuestion;
  final TrackerAnswerTyped Function(int question)? answerTyped;

  /// The offers and edits whose decision is on its way, and the questions
  /// whose answer is: their words stay, quiet, and take no second press.
  final Set<int> decidingOffers;

  /// The owner's presses of «Accept» under their entries that meant to
  /// accept a gate, and that the tracker did not count
  /// ([TrackerTask.nearAccepts], task 256), by the entry's place: each the
  /// same as «Accept stage» of the item it names. An entry with none
  /// offers nothing.
  final Map<int, TrackerNearPress> acceptNear;

  /// Whether that press is on its way: «Accept» stays, quiet, and takes no
  /// second press.
  final bool acceptingNear;

  /// Whether the owner's words to the session's console are shown among the
  /// entries, and whether a comment goes to a live session now, as
  /// [trackerPage] says both (task 447).
  final bool typedShown;
  final bool toSession;

  /// The task's request as the feed shows it first, the owner's first
  /// entry: answered as an entry is, changed while [requestEdits], never
  /// deleted ([trackerPage]). None, it has no frame.
  final String? request;
  final bool requestEdits;

  /// How many lines the folder's [files] take, [columns] wide, and the
  /// strip of them the feed puts there, under the request: «полоску
  /// с файлами размести под ней» (the owner's task 115, 2026-12-05).
  final int Function(int columns)? fileRows;
  final WidgetBuilder? files;

  /// Where a piece of the feed is quoted to, the comment's field under it
  /// ([MdGridView.quoteTo]); none without one.
  final QuotePlace? Function()? quoteTo;

  /// The stages of the task's cycle, whose names its service entries say
  /// ([trackerNoted]); none, they say the stages' keys.
  final List<TrackerStageMark>? stages;

  /// Whether the feed offers nothing to be done with its entries: its
  /// item is archived or on its way there ([trackerPage]).
  final bool readOnly;

  /// The project's folder, which a bare path in the feed is read from.
  final String project;
  final ConsoleLinks links;
  final TrackerPictureSizes pictures;

  /// An entry answered: its name and the first of its words, or «Picture».
  final void Function(TrackerEntryName name, String words) onReply;

  /// The owner's entry to be changed: its words and its pictures.
  final void Function(
    TrackerEntryName name,
    String caption,
    List<String> pictures,
  )
  onEdit;

  /// An entry to be deleted, once the owner is asked.
  final ValueChanged<TrackerEntryName> onDelete;

  /// A picture to be taken out of an entry showing [pictures], once asked.
  final void Function(
    TrackerEntryName name,
    String picture,
    List<String> pictures,
  )
  onRemovePicture;

  final TrackerSpot? spot;
  final ValueChanged<TrackerSpot>? onSpot;

  /// The rows of service entries and the short cards that are open
  /// ([trackerPage]), and a click on one, which opens it or folds it again
  /// (task 449): kept by the feed's owner, as [spot] is.
  final Set<TrackerFoldKey> opened;
  final ValueChanged<TrackerFoldKey>? onOpened;

  /// The entries whose answers are listed under them, by when and by whom
  /// they were written: one deleted above leaves the others theirs. The
  /// line of one's answers pressed goes to [onUnfolded].
  final Set<TrackerFoldKey> unfolded;
  final ValueChanged<TrackerFoldKey>? onUnfolded;

  /// Which `#N` in the feed's words is a link to a task, read by the
  /// page's Markdown: another value draws the same page anew, where it
  /// was ([MdGridView.numbers]).
  final MdNumberLinks? numbers;

  /// The other projects, whose tasks the service entries link by their
  /// path (task 527).
  final TrackerDirectory? directory;
  final ValueChanged<String>? onOpenFile;
  final ValueChanged<int>? onOpenTask;

  /// Opens the tab of the routine whose `@key` was pressed (task 426).
  final ValueChanged<String>? onOpenRoutine;

  /// Opens an item of another project, whose name stood before its number:
  /// `tez#41` (task 527).
  final void Function(String project, TrackerRef item)? onOpenElsewhere;

  /// Opens what the task changed after an entry of a round of review or of
  /// the owner's return (task 452); none, those entries offer nothing.
  final ValueChanged<ChangesNear>? onOpenChanges;

  /// Opens a comment on the task's changes by its id (task 382); null, and
  /// its place is words like any.
  final ValueChanged<String>? onOpenComment;

  /// The blank lines under the feed's last entry, the first of them its
  /// actions': «внизу 5 пустых строк, как в Беседе» (the owner,
  /// 2026-11-28).
  static const endLines = 5;

  /// How wide a mosaic of an entry's pictures stands at most, and how far
  /// apart its tiles: «между картинками обязательно расстояние в 1pt».
  static const mosaicWidth = EntryPictureLayout.mosaicWidth;
  static const tileGap = EntryPictureLayout.tileGap;

  /// How high a picture or a mosaic stands at most: [mosaicHeight], and
  /// in a low feed its height less four lines (the owner's words of
  /// 2026-11-20: «вертикальная картинка не должна быть больше высоты всего
  /// пространства чата (за минусом двух строк текста)», then «верни предел
  /// в 480 точек для высоты»).
  static const mosaicHeight = EntryPictureLayout.mosaicHeight;

  @override
  State<TrackerFeed> createState() => TrackerFeedState();
}

class TrackerFeedState extends State<TrackerFeed> {
  final _grid = GlobalKey<MdGridViewState>();
  final _box = GlobalKey();

  /// Counts the page's scrolls and layouts: what stands over it follows.
  final _moved = ValueNotifier(0);

  /// The pointer over the page, on the screen; null off it.
  final _hover = ValueNotifier<Offset?>(null);

  /// Whether the primary button drags over the page: a drag selects, and
  /// no entry's actions show meanwhile.
  final _pressing = ValueNotifier(false);

  /// Whether the pointer is on words a click takes: a quote, a count of
  /// replies, a reply's line.
  final _onPressable = ValueNotifier(false);

  final _atEnd = ValueNotifier(true);

  /// The indices of the entries [TrackerFeed.unfolded] names in the task
  /// shown.
  Set<int> get _unfoldedIndices => {
    if (widget.unfolded.contains(_keyOf(trackerRequestEntry)))
      trackerRequestEntry,
    for (final (index, entry) in widget.task.entries.indexed)
      if (widget.unfolded.contains((entry.at, entry.author))) index,
  };

  /// Entry [index] by when and by whom it was written, the request by its
  /// name.
  (String, String) _keyOf(int index) {
    if (index == trackerRequestEntry) return ('', trackerRequestAuthor);
    final entry = widget.task.entries[index];
    return (entry.at, entry.author);
  }

  /// Where a plain click went down, until it moves or lets go.
  Offset? _from;

  /// Where the primary button went down, until it lets go: moved past a
  /// tap's slop from there, it drags a selection.
  Offset? _downAt;

  /// The page as last made, and of what.
  TrackerPage? _page;
  Object? _pageOf;

  /// The page before [_page]: what the grid has at the top is found on the
  /// new one by it, though entries above came or went (task 447).
  TrackerPage? _was;

  /// The cell of the page's grid, and its columns, as last laid out.
  Size _cell = Size.zero;
  int _columns = 0;

  /// How high the feed stands, as last laid out.
  double _height = 0;

  /// How the entries' pictures are laid out ([EntryPictures]), their
  /// mosaics kept.
  late final _layout = EntryPictureLayout(widget.pictures);

  /// How high a picture or a mosaic stands at most, in lines.
  int get _tallest => _layout.tallest;

  /// The source offset the page opens at, from [TrackerFeed.spot]: taken
  /// once, as the page is first made.
  int? _opensAt;

  /// Lines up from [_opensAt] to the top, from [TrackerFeed.spot].
  int _opensLines = 0;
  var _opened = false;

  /// The page dragged by a trackpad's pan over a picture.
  Drag? _panning;

  @override
  void dispose() {
    _moved.dispose();
    _hover.dispose();
    _pressing.dispose();
    _onPressable.dispose();
    _atEnd.dispose();
    super.dispose();
  }

  /// Takes the feed to its bottom now: the owner's comment sent, shown as
  /// a chat shows it. Its task may come before or after; at the bottom,
  /// the page follows its end to the comment either way.
  void toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _grid.currentState?.toEnd();
  });

  /// Takes the feed to entry [index], lit up: a quote or a reply pressed.
  /// [trackerRequestEntry] is the request.
  void goTo(int index) {
    final page = _page;
    final grid = _grid.currentState;
    final frame = page?.entry(index)?.frame;
    if (page == null || grid == null || frame == null) return;
    grid.bring((start: page.frames[frame].start, end: page.endOf(frame)));
  }

  /// Takes the feed to question [number], lit up, its answers under it:
  /// false when the page has it not waiting, or is not up yet.
  bool goToQuestion(int number) =>
      _goToCard((entry) => entry.question?.number == number);

  /// Whether the page is up: [goToOpenOffer] on it says whether it has an
  /// open offer or a question.
  bool get pageUp => _page != null && _grid.currentState != null;

  /// Takes the feed to its first open offer, question or edit, lit up, its
  /// decisions under it (tasks 167, 267 and 334); false when the page has
  /// none, or is not up yet.
  bool goToOpenOffer() => _goToCard(
    (entry) => entry.offerOpen || entry.question != null || entry.edit != null,
  );

  bool _goToCard(bool Function(TrackerPageEntry entry) wanted) {
    final first = _page?.entries.where(wanted).firstOrNull;
    if (first == null || _grid.currentState == null) return false;
    goTo(first.index);
    // [goTo] brings the entry's first line into sight; its decisions stand
    // on its last (codex review of task 167, round 3, P1).
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _bringWhole(first.frame),
    );
    return true;
  }

  /// Frame [frame] in sight once the feed went to it, its last line, where
  /// an offer's decisions stand, among it: the whole frame when it fits the
  /// view, a third of the room left over it; else its last line at the
  /// view's bottom.
  void _bringWhole(int frame) {
    if (!mounted) return;
    final page = _page;
    final grid = _grid.currentState;
    final map = grid?.map(const []);
    if (page == null || grid == null || map == null) return;
    if (frame >= page.frames.length) return;
    final span = _spanOf(page, frame);
    if (span == null) return;
    final room = map.view;
    if (span.top >= 0 && span.bottom <= room) return;
    final height = span.bottom - span.top;
    final shift = height <= room
        ? span.top - (room - height) / 3
        : span.bottom - room;
    grid.scrollTo(map.top + shift);
  }

  /// The page as last made. For the tests to read.
  @visibleForTesting
  TrackerPage? get page => _page;

  /// Where the words of the entry or the row of [place]
  /// ([TrackerPage.named]) stand on the screen, under its pictures' room,
  /// from the column of the words to the page's right; null while it is not
  /// laid out. For the tests to point at.
  @visibleForTesting
  Rect? wordsOf(int place) {
    final page = _page;
    final pitch = _grid.currentState?.linePitch;
    final box = _box.currentContext?.findRenderObject();
    if (page == null || pitch == null || box is! RenderBox || !box.hasSize) {
      return null;
    }
    final entry = page.named(place);
    if (entry == null) return null;
    final span = _spanOf(page, entry.frame);
    if (span == null) return null;
    final top = span.top + page.frames[entry.frame].room * pitch;
    return Rect.fromLTRB(
      MdFrame.lead * _cell.width,
      top,
      box.size.width,
      math.max(top, span.bottom),
    ).shift(box.localToGlobal(Offset.zero));
  }

  /// How many lines the pictures at [paths] stand in, [columns] wide.
  int _rowsOf(List<String> paths, int columns) =>
      _layout.rowsOf(paths, columns);

  /// What [TrackerFeed.opened] holds, as one value to tell pages apart by.
  String get _openedOf =>
      [for (final (at, text) in widget.opened) '$at $text'].join('\n');

  TrackerPage _pageFor(AppLocalizations words) {
    final unfolded = _unfoldedIndices;
    final now = DateTime.now();
    final fileRows = widget.fileRows?.call(_columns - MdFrame.lead) ?? 0;
    final of = (
      widget.request,
      widget.requestEdits,
      fileRows,
      widget.task,
      words,
      _columns,
      _cell,
      _tallest,
      unfolded.join(','),
      DateTime(now.year, now.month, now.day),
      widget.readOnly,
      widget.stages,
      widget.acceptNear.keys.join(','),
      widget.typedShown,
      widget.toSession,
      _openedOf,
      widget.directory,
    );
    if (_page case final page? when of == _pageOf) return page;
    _pageOf = of;
    _was = _page;
    return _page = trackerPage(
      widget.task,
      words: words,
      columns: _columns,
      pictureRows: _rowsOf,
      when: (at) => trackerWhen(words, at),
      unfolded: unfolded,
      readOnly: widget.readOnly,
      request: widget.request,
      requestEdits: widget.requestEdits,
      fileRows: fileRows,
      acceptNear: widget.acceptNear.keys.toSet(),
      typedShown: widget.typedShown,
      toSession: widget.toSession,
      opened: widget.opened,
      directory: widget.directory,
      stageName: switch (widget.stages) {
        final stages? => (
          key,
        ) => stages.where((stage) => stage.id == key).firstOrNull?.name,
        null => null,
      },
    );
  }

  /// The source offset [spot] names on [page]: into its entry as far as it
  /// says; none for the bottom. Its entry counts the frames before the
  /// first entry's under 0: the request's and the files'.
  static int? _placeOf(TrackerPage page, TrackerSpot? spot) {
    final entry = spot?.entry;
    if (spot == null || entry == null || entry >= page.count) return null;
    return page.sourceOf(entry, spot.offset.round());
  }

  /// Where [source] of the page before stands on the one shown.
  int _moveTo(int source) => switch ((_was, _page)) {
    (final was?, final page?) => was.sourceOn(page, source),
    _ => source,
  };

  /// The entry whose frame holds source offset [source].
  static int? _entryAt(TrackerPage page, int source) {
    var index = -1;
    for (final (at, frame) in page.frames.indexed) {
      if (frame.start > source) break;
      index = at;
    }
    return index < 0 ? null : index;
  }

  /// Where entry [index] of [page] stands in the view, in points from its
  /// top; null before it is laid out, or when it is not counted yet.
  ({double top, double bottom})? _spanOf(TrackerPage page, int index) {
    final grid = _grid.currentState;
    if (grid == null) return null;
    final frames = page.frames;
    final span = grid.linesBetween(
      frames[index].start,
      index + 1 < frames.length ? frames[index + 1].start : null,
    );
    if (span == null || index == 0) return span;
    // A frame the layout has not counted yet says the text's first line.
    final first = grid.linesBetween(frames.first.start, frames.first.start);
    return first != null && span.top <= first.top ? null : span;
  }

  /// The point [global] in the page's box.
  Offset? _local(Offset global) {
    final box = _box.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.globalToLocal(global) : null;
  }

  /// The frame under [global] with the blank line under it, its actions':
  /// its index and where it stands.
  ({int index, double top, double bottom})? _entryNear(Offset global) {
    final page = _page;
    final grid = _grid.currentState;
    final pitch = grid?.linePitch;
    final local = _local(global);
    if (page == null || grid == null || pitch == null || local == null) {
      return null;
    }
    final source = grid.sourceAt(global);
    final at = source == null ? null : _entryAt(page, source);
    if (at == null) return null;
    for (final index in [at, at - 1, at + 1]) {
      if (index < 0 || index >= page.frames.length) continue;
      final span = _spanOf(page, index);
      if (span == null) continue;
      if (local.dy >= span.top && local.dy < span.bottom + pitch) {
        return (index: index, top: span.top, bottom: span.bottom);
      }
    }
    return null;
  }

  /// What a click at [global] takes: the entry a quote names, the replies
  /// to fold or unfold, a reply to go to, a row or a card to open.
  _FeedPress? _pressAt(Offset global) {
    final page = _page;
    final grid = _grid.currentState;
    final pitch = grid?.linePitch;
    final near = _entryNear(global);
    final local = _local(global);
    if (page == null || grid == null || pitch == null || near == null) {
      return null;
    }
    final entry = page.entryOfFrame(near.index);
    if (entry == null) return null;
    // Over its words, not its pictures' room nor the line under it.
    final words = near.top + page.frames[entry.frame].room * pitch;
    if (local == null || local.dy < words || local.dy >= near.bottom) {
      return null;
    }
    final source = grid.sourceAt(global);
    if (source == null) return null;
    bool inside(({int start, int end})? range) =>
        range != null && source >= range.start && source < range.end;
    if (inside(entry.quote) && entry.quoted != null) {
      return _GoTo(entry.quoted!);
    }
    if (inside(entry.repliesMark)) {
      return _FoldReplies(entry.index);
    }
    for (final line in entry.replyLines) {
      if (inside((start: line.start, end: line.end))) {
        return _GoTo(line.reply);
      }
    }
    if (widget.onOpenComment != null) {
      for (final line in entry.comments) {
        if (inside((start: line.start, end: line.end))) {
          return _OpenComment(line.id);
        }
      }
    }
    // The whole line: right of its last word the caret stands at the end.
    if (entry.opens case final opens?
        when widget.onOpened != null &&
            source >= opens.start &&
            source <= opens.end) {
      return _Open(opens.key);
    }
    return null;
  }

  bool _plain(PointerDownEvent event) {
    final keys = HardwareKeyboard.instance;
    return event.kind == PointerDeviceKind.mouse &&
        event.buttons == kPrimaryMouseButton &&
        !keys.isMetaPressed &&
        !keys.isShiftPressed &&
        !keys.isControlPressed &&
        !keys.isAltPressed;
  }

  bool _farFrom(Offset from, Offset to) =>
      (to - from).distance >
      computeHitSlop(
        PointerDeviceKind.mouse,
        MediaQuery.maybeGestureSettingsOf(context),
      );

  void _down(PointerDownEvent event) {
    _downAt = event.buttons & kPrimaryMouseButton != 0 ? event.position : null;
    // The scrollbar's press drags or pages the feed, and opens nothing.
    final bar = _grid.currentState?.onScrollbar(event.position) ?? false;
    _from = _plain(event) && !bar ? event.position : null;
  }

  // Only a drag hides the actions: a press on one of their words must find
  // it still there as the button lets go.
  void _move(PointerMoveEvent event) {
    final at = _downAt;
    if (at == null || !_farFrom(at, event.position)) return;
    _pressing.value = true;
    _from = null;
  }

  void _up(PointerUpEvent event) {
    _pressing.value = false;
    _downAt = null;
    final from = _from;
    _from = null;
    if (from == null || _farFrom(from, event.position)) return;
    switch (_pressAt(from)) {
      case null:
        return;
      case _Open(:final key):
        _grid.currentState?.holdNextText();
        widget.onOpened?.call(key);
      case _FoldReplies(:final index):
        _grid.currentState?.holdNextText();
        widget.onUnfolded?.call(_keyOf(index));
      case _GoTo(:final index):
        goTo(index);
      case _OpenComment(:final id):
        act(
          Act(
            OwnerAction.itemOpen,
            place: ActOf.item,
            what: ActOf.lineComment,
            item: widget.task.item.number,
          ),
        );
        widget.onOpenComment?.call(id);
    }
  }

  void _hovered(PointerHoverEvent event) {
    _hover.value = event.position;
    final bar = _grid.currentState?.onScrollbar(event.position) ?? false;
    _onPressable.value = !bar && _pressAt(event.position) != null;
  }

  void _placed(int source) {
    _moved.value++;
    final page = _page;
    final grid = _grid.currentState;
    if (page == null || grid == null) return;
    if (grid.atEnd) {
      widget.onSpot?.call((entry: page.count, offset: 0, lines: 0));
      return;
    }
    final index = _entryAt(page, source);
    if (index == null) return;
    widget.onSpot?.call((
      entry: page.placeOfFrame(index),
      offset: (source - page.frames[index].start).toDouble(),
      lines: grid.topLines,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final inks = conversationInks(
      brightness,
      history: drawerLineColours(brightness, historyPaint),
      tasks: drawerLineColours(brightness, tasksPaint),
    );
    _cell = MdGlyphs.cellFor(
      MdPaint.of(context, frameInks: inks),
      MediaQuery.textScalerOf(context),
    );
    return ColoredBox(
      color: console.background,
      child: LayoutBuilder(
        builder: (context, box) {
          _columns = math.max(1, (box.maxWidth / _cell.width).floor());
          _height = box.maxHeight;
          _layout
            ..sizes = widget.pictures
            ..cell = _cell
            ..tallest = EntryPictureLayout.tallestIn(box.maxHeight, _cell);
          final page = _pageFor(words);
          if (!_opened) {
            _opened = true;
            _opensAt = _placeOf(page, widget.spot);
            _opensLines = widget.spot?.lines ?? 0;
            _atEnd.value = _opensAt == null;
          }
          return Stack(
            children: [
              Positioned.fill(child: _pressed(context, page, inks)),
              ValueListenableBuilder(
                valueListenable: _moved,
                builder: (context, _, _) {
                  final top = _grid.currentState?.map(const [])?.top ?? 0;
                  if (top <= 4) return const SizedBox.shrink();
                  return Positioned(
                    left: 0,
                    right: 0,
                    top: _cell.height,
                    child: Center(
                      child: ConversationToEnd(
                        key: const ValueKey('tracker-to-top'),
                        label: words.trackerToTop,
                        onPressed: acted(
                          const Act(
                            OwnerAction.trackerView,
                            what: ActOf.feedStart,
                          ),
                          () => _grid.currentState?.scrollTo(0),
                        )!,
                      ),
                    ),
                  );
                },
              ),
              ValueListenableBuilder(
                valueListenable: _atEnd,
                builder: (context, atEnd, _) => atEnd
                    ? const SizedBox.shrink()
                    : Positioned(
                        left: 0,
                        right: 0,
                        bottom: 8,
                        child: Center(
                          child: ConversationToEnd(
                            key: const ValueKey('tracker-to-end'),
                            label: words.conversationToEnd,
                            onPressed: acted(
                              const Act(
                                OwnerAction.trackerView,
                                what: ActOf.feedEnd,
                              ),
                              () => _grid.currentState?.toEnd(),
                            )!,
                          ),
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _pressed(BuildContext context, TrackerPage page, MdFrameInks inks) =>
      MouseRegion(
        onHover: _hovered,
        onExit: (_) {
          _hover.value = null;
          _onPressable.value = false;
        },
        child: Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: (_) {
            _pressing.value = false;
            _downAt = null;
            _from = null;
          },
          child: Stack(
            key: _box,
            children: [
              NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  _moved.value++;
                  return false;
                },
                child: _gridOf(page, inks),
              ),
              Positioned.fill(
                child: ValueListenableBuilder(
                  valueListenable: _onPressable,
                  builder: (context, on, _) => MouseRegion(
                    opaque: false,
                    hitTestBehavior: HitTestBehavior.translucent,
                    cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
                  ),
                ),
              ),
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: _moved,
                  builder: (context, _) => _over(context, page),
                ),
              ),
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: Listenable.merge([_moved, _hover, _pressing]),
                  builder: (context, _) => _actions(context, page),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _gridOf(TrackerPage page, MdFrameInks inks) => MdGridView(
    key: _grid,
    text: page.text,
    frames: page.frames,
    numbers: widget.numbers,
    quoteTo: widget.quoteTo,
    look: MdLook.text,
    claudeLinks: true,
    frameInks: conversationPageInks(inks, Theme.of(context).brightness),
    links: widget.links,
    // A bare path is the project's, as a session writes it; a link to
    // a file, the task's folder's. A file's name alone, as a session
    // names one `put_file` laid in the task, is read from the task's
    // folder before the project's (task 86).
    folder: widget.project,
    fileFolder: widget.task.folder,
    taskFolders: () => [
      if (widget.task.folder.isNotEmpty)
        (number: widget.task.item.number, folder: widget.task.folder),
    ],
    ownsAddress: (address) => trackerItemOfAddress(address) != null,
    onAddress: (address) => switch (trackerItemOfAddress(address)) {
      (:final item, project: final project?) => widget.onOpenElsewhere?.call(
        project,
        item,
      ),
      (item: TrackerNumber(value: final number), project: null) =>
        widget.onOpenTask?.call(number),
      (item: TrackerRoutineKey(value: final key), project: null) =>
        widget.onOpenRoutine?.call(key),
      null => null,
    },
    autofocus: false,
    followEnd: true,
    endHolds: true,
    // A blank line over the first entry, as the Conversation's.
    startLines: 1,
    endLines: TrackerFeed.endLines,
    endRoom: TrackerFeed.endLines - 1,
    // The task's feed alone, not the Conversation, whose map shows where
    // it stands: «в задачу (только в задачу) добавь полосу прокрутки»
    // (the owner, 2026-11-29).
    scrollbar: true,
    findable: true,
    // Read back from the last words: «поиска в беседе и задачах веди снизу
    // вверх. т.е. 1-я найденная в самом низу» (the owner, 2026-11-30).
    findsUp: true,
    place: _opensAt,
    placeLines: _opensLines,
    // The way down with words under the page alone, not its blank lines
    // (the owner's task 87).
    onRoomEnd: (atEnd) => _atEnd.value = atEnd,
    onPlace: _placed,
    moved: _moveTo,
  );

  /// [child], standing over the page, passing the wheel and the trackpad
  /// on to it: a picture under the pointer took them, and the feed did not
  /// scroll over it.
  Widget _passing(Widget child) => Listener(
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (event) {
        final grid = _grid.currentState;
        final top = grid?.map(const [])?.top;
        if (grid == null || top == null || event is! PointerScrollEvent) {
          return;
        }
        grid.scrollTo(top + event.scrollDelta.dy);
      });
    },
    onPointerPanZoomStart: (event) {
      _panning?.cancel();
      _panning = _grid.currentState?.drag(
        DragStartDetails(globalPosition: event.position, kind: event.kind),
        () => _panning = null,
      );
    },
    onPointerPanZoomUpdate: (event) => _panning?.update(
      DragUpdateDetails(
        globalPosition: event.position,
        delta: Offset(0, event.panDelta.dy),
        primaryDelta: event.panDelta.dy,
      ),
    ),
    onPointerPanZoomEnd: (_) {
      _panning?.end(DragEndDetails(primaryVelocity: 0));
      _panning = null;
    },
    child: child,
  );

  /// The pictures and the ticks of the entries in sight.
  Widget _over(BuildContext context, TrackerPage page) {
    final grid = _grid.currentState;
    final pitch = grid?.linePitch;
    final height = _height;
    if (grid == null || pitch == null) return const SizedBox.shrink();
    final brightness = Theme.of(context).brightness;
    final children = <Widget>[];
    // The folder's files, under the request.
    if ((page.files, widget.files) case (final files?, final strip?)) {
      final span = _spanOf(page, files.frame);
      if (span != null && span.bottom >= 0 && span.top <= height) {
        children.add(
          Positioned(
            key: const ValueKey('tracker-feed-files'),
            left: MdFrame.lead * _cell.width,
            top: span.top,
            width: (_columns - MdFrame.lead) * _cell.width,
            height: files.rows * pitch,
            child: _passing(
              Align(alignment: Alignment.topLeft, child: strip(context)),
            ),
          ),
        );
      }
    }
    final decide = widget.onDecideOffer;
    final answer = widget.onAnswerQuestion;
    final typedOf = widget.answerTyped;
    for (final entry in [?page.request, ...page.entries]) {
      final offer = entry.offerOpen && decide != null ? entry.offer : null;
      final near = entry.acceptNear ? widget.acceptNear[entry.index] : null;
      final question = answer != null && typedOf != null
          ? entry.question
          : null;
      final decideEdit = widget.onDecideEdit;
      final edit = decideEdit != null ? entry.edit : null;
      if (entry.pictures.isEmpty &&
          !entry.read &&
          offer == null &&
          question == null &&
          edit == null &&
          near == null) {
        continue;
      }
      final span = _spanOf(page, entry.frame);
      if (span == null || span.bottom < 0 || span.top > height) continue;
      // «Accept» under the owner's words the tracker did not count as
      // acceptance, on the blank last line of their frame, where an open
      // offer's decisions stand (task 256); under words in an epic's feed
      // for one of its tasks, with the task's number.
      if (near != null) {
        final words = AppLocalizations.of(context)!;
        children.add(
          Positioned(
            left: MdFrame.lead * _cell.width,
            top: span.bottom - pitch,
            height: pitch,
            child: _passing(
              TrackerActionWord(
                key: ValueKey(
                  'tracker-accept-near-${near.item}-${entry.index}',
                ),
                word: near.item == widget.task.item.number
                    ? words.trackerAcceptNear(near.stage)
                    : words.trackerAcceptNearOf(near.stage, near.item),
                onPressed: widget.acceptingNear ? null : near.onPressed,
              ),
            ),
          ),
        );
      }
      // An open offer's decisions, on the blank last lines of its card
      // (task 167), each on its cells, the next line taking one that would
      // pass the edge ([trackerOfferPresses]); the one its session
      // recommends after a star, its reason on hover (task 185).
      if (offer != null && decide != null) {
        final deciding = widget.decidingOffers.contains(offer);
        final words = AppLocalizations.of(context)!;
        final advice = entry.offerAdvice;
        final laid = trackerOfferPresses(
          words,
          advice,
          _columns - MdFrame.lead,
        );
        children.add(
          Positioned(
            left: MdFrame.lead * _cell.width,
            top: span.bottom - laid.lines * pitch,
            width: (_columns - MdFrame.lead) * _cell.width,
            height: laid.lines * pitch,
            child: _passing(
              Stack(
                key: ValueKey('tracker-offer-actions-$offer'),
                children: [
                  for (final press in laid.presses)
                    Positioned(
                      left: press.column * _cell.width,
                      top: press.line * pitch,
                      height: pitch,
                      child: trackerOfferTipped(
                        trackerOfferPressTip(words, press.decision, advice),
                        TrackerActionWord(
                          key: ValueKey(
                            'tracker-offer-${press.decision.name}-$offer',
                          ),
                          word: press.label,
                          judged: advice?.judged ?? false,
                          onPressed: deciding
                              ? null
                              : () => decide(offer, press.decision),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      }
      // An edit's presses, on the blank last lines of its card, as an
      // offer's (task 334): «Reject» alone under a stale one.
      if (edit != null && decideEdit != null) {
        final deciding = widget.decidingOffers.contains(edit.number);
        final words = AppLocalizations.of(context)!;
        final laid = trackerEditPresses(
          words,
          edit,
          stale: entry.editStale,
          columns: _columns - MdFrame.lead,
        );
        children.add(
          Positioned(
            left: MdFrame.lead * _cell.width,
            top: span.bottom - laid.lines * pitch,
            width: (_columns - MdFrame.lead) * _cell.width,
            height: laid.lines * pitch,
            child: _passing(
              Stack(
                key: ValueKey('tracker-edit-actions-${edit.number}'),
                children: [
                  for (final press in laid.presses)
                    Positioned(
                      left: press.column * _cell.width,
                      top: press.line * pitch,
                      height: pitch,
                      child: trackerOfferTipped(
                        trackerEditPressTip(words, press.press, edit),
                        TrackerActionWord(
                          key: ValueKey(
                            'tracker-edit-${press.press.name}-'
                            '${edit.number}',
                          ),
                          word: press.label,
                          judged: edit.verdict != null,
                          onPressed: deciding
                              ? null
                              : () => decideEdit(edit, press.press.decision!),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      }
      // A question's answers and the field for the owner's own, on the
      // blank last lines of its card (task 267).
      if (question != null && answer != null && typedOf != null) {
        final columns = _columns - MdFrame.lead;
        final lines = trackerQuestionPresses(question, columns).lines;
        children.add(
          Positioned(
            key: ValueKey('tracker-question-${question.number}'),
            left: MdFrame.lead * _cell.width,
            top: span.bottom - lines * pitch,
            width: columns * _cell.width,
            height: lines * pitch,
            child: _passing(
              TrackerQuestionAnswers(
                number: question.number,
                question: question,
                columns: columns,
                typed: typedOf(question.number),
                answering: widget.decidingOffers.contains(question.number),
                onAnswer: (option, said) =>
                    answer(question.number, option, said),
                onPut: () => _bringWhole(entry.frame),
              ),
            ),
          ),
        );
      }
      if (entry.pictures.isEmpty && !entry.read) continue;
      if (entry.read) {
        children.add(
          Positioned(
            left: (_columns - 1) * _cell.width,
            top: span.top,
            width: _cell.width,
            height: pitch,
            child: IgnorePointer(
              child: Center(
                child: AgentMark(
                  AgentSign.tick,
                  key: ValueKey('tracker-read-${entry.index}'),
                  size: _cell.width,
                  color: consoleAccent(brightness),
                ),
              ),
            ),
          ),
        );
      }
      if (entry.pictures.isNotEmpty) {
        final aside = page.frames[entry.frame].aside ?? '';
        final columns = trackerPictureColumns(_columns, aside);
        children.add(
          Positioned(
            left: MdFrame.lead * _cell.width,
            top: span.top,
            width: columns * _cell.width,
            height: entry.pictureRows * pitch,
            child: Align(
              alignment: Alignment.topLeft,
              child: _passing(_pictures(context, entry, columns)),
            ),
          ),
        );
      }
    }
    return Stack(clipBehavior: Clip.hardEdge, children: children);
  }

  /// The name the helper knows entry [entry] by; the request's, the
  /// window's own.
  TrackerEntryName _nameOf(TrackerPageEntry entry) {
    if (entry.index == trackerRequestEntry) return trackerRequestName;
    final of = widget.task.entries[entry.index];
    return TrackerEntryName(entry: entry.index, at: of.at, author: of.author);
  }

  /// The pictures of [entry], [columns] wide: one alone in whole cells, more
  /// as tiles a point apart ([trackerMosaicOnGrid]). A click opens one; its
  /// × under the pointer takes it out of the entry, once asked.
  Widget _pictures(BuildContext context, TrackerPageEntry entry, int columns) {
    final words = AppLocalizations.of(context)!;
    final style = ConsoleFont.of(
      context,
    ).toTextStyle(color: consoleTheme(Theme.of(context).brightness).foreground);
    final folder = widget.task.folder;
    // An archived item's pictures take nothing, a duplicate's or a broken
    // header's neither.
    final removes = entry.canDelete;
    String tip() =>
        entry.note ? words.trackerDeleteFile : words.trackerRemoveImage;
    void remove(int at) => widget.onRemovePicture(
      _nameOf(entry),
      entry.pictures[at],
      entry.pictures,
    );
    return EntryPictures(
      paths: [for (final name in entry.pictures) '$folder/$name'],
      names: entry.pictures,
      columns: columns,
      layout: _layout,
      keys: 'tracker',
      id: entry.index,
      onOpen: widget.onOpenFile,
      pressed: !removes
          ? null
          : (opened, at) => _UnderPointer(
              picture: opened,
              over: Tooltip(
                // A note's picture is a file a session put: its × deletes it.
                message: tip(),
                child: PlainPress(
                  key: ValueKey(
                    'tracker-image-remove-${entry.index}-${entry.pictures[at]}',
                  ),
                  act: null,
                  onPressed: () => remove(at),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: smallButtonCorners,
                    ),
                    child: const Padding(
                      padding: EdgeInsets.all(5),
                      child: AgentMark(
                        AgentSign.cross,
                        size: 8,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
      // Its size does not read: its name stands in its place, and its ×
      // after the name, as the heading has it, not over it («крестик ...
      // очень плохо расположен», the owner, 2026-12-01, task 43).
      named: !removes
          ? null
          : (opened, at) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: opened),
                Tooltip(
                  message: tip(),
                  child: PlainPress(
                    key: ValueKey(
                      'tracker-image-remove-${entry.index}-${entry.pictures[at]}',
                    ),
                    act: null,
                    onPressed: () => remove(at),
                    child: Text(' ×', style: style),
                  ),
                ),
              ],
            ),
    );
  }

  /// The words of what can be done with the entry under the pointer, in
  /// the blank line under it, in the column of its words: «показывать
  /// кнопки при наведении в пустой строке под ответом или промптом» (the
  /// owner, 2026-11-28). None while a drag selects.
  Widget _actions(BuildContext context, TrackerPage page) {
    final at = _hover.value;
    if (at == null || _pressing.value) return const SizedBox.shrink();
    final near = _entryNear(at);
    final pitch = _grid.currentState?.linePitch;
    if (near == null || pitch == null) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final entry = page.entryOfFrame(near.index);
    if (entry == null) return const SizedBox.shrink();
    final name = _nameOf(entry);
    final changes = widget.onOpenChanges;
    // A row of folded notes stands at an entry, and is none.
    final after =
        changes == null ||
            entry.fold != null ||
            entry.index == trackerRequestEntry
        ? null
        : trackerChangesAfter(widget.task.entries[entry.index]);
    final actions = [
      if (after != null)
        (
          key: 'changes',
          word: words.changesOfEntry,
          press: acted(
            Act(
              OwnerAction.itemOpen,
              place: ActOf.item,
              what: ActOf.changes,
              item: widget.task.item.number,
            ),
            () => changes!(after),
          )!,
        ),
      if (entry.canReply)
        (
          key: 'reply',
          word: words.trackerActionReply,
          press: () => widget.onReply(
            name,
            entry.caption.isEmpty && entry.pictures.isNotEmpty
                ? words.trackerPicture
                : withoutQuotes(entry.caption),
          ),
        ),
      if (entry.canEdit)
        (
          key: 'edit',
          word: words.trackerActionEdit,
          press: () => widget.onEdit(name, entry.caption, entry.pictures),
        ),
      if (entry.canDelete)
        (
          key: 'delete',
          word: words.trackerActionDelete,
          press: () => widget.onDelete(name),
        ),
    ];
    // A feed read only offers nothing.
    if (actions.isEmpty) return const SizedBox.shrink();
    return Stack(
      children: [
        Positioned(
          left: MdFrame.lead * _cell.width,
          top: near.bottom,
          height: pitch,
          child: _passing(
            Row(
              key: ValueKey('tracker-actions-${entry.index}'),
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, action) in actions.indexed) ...[
                  if (i > 0) SizedBox(width: 2 * _cell.width),
                  TrackerActionWord(
                    key: ValueKey(
                      'tracker-action-${action.key}-${entry.index}',
                    ),
                    word: action.word,
                    onPressed: action.press,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The ground of what the pointer or the keys are on: a word that does
/// what it says ([TrackerActionWord]) under the pointer or with the keys,
/// and the item the keys stand on in a picker's card (`PickerRow`), «такой
/// же фон, как у кнопки Submit на вкладке Submit» (the owner's task 209,
/// 2026-12-10). One for both, so that they do not part.
Color trackerLitGround(Brightness brightness) =>
    consoleTheme(brightness).foreground.withValues(alpha: conversationLitAlpha);

/// A word on the console's grid that does what it says when pressed, as
/// a way to go on on the Conversation's page: in History's colour quieted,
/// lit by a ground and its words bright under the pointer. «давай придумаем вариант более
/// подходящий по стилю консольному виду» (the owner, 2026-11-28); grey and
/// green under the pointer at first, «серые кнопки под ответами и
/// промптами не видно. нужен цвет», «кнопки под ответами и промптами
/// сделай идентичными подсказкам, т.е. выделяй при наведении фоном, а не
/// зеленым», «и сделай их все приглушёнными» (2026-11-29). With no
/// [onPressed] it stays quiet under the pointer and does nothing.
///
/// [lit] lights it as the pointer does: the keys are on it, as on a
/// picker's «Submit». Not [enabled], it is quieter still, lit by neither,
/// and does nothing: a picker's «Submit» while a question has no answer.
class TrackerActionWord extends StatefulWidget {
  const TrackerActionWord({
    super.key,
    required this.word,
    required this.onPressed,
    this.lit = false,
    this.enabled = true,
    this.quiet,
    this.loud,
    this.judged = false,
    this.lines = 1,
  });

  final String word;

  /// Whether the star it opens with is the judge's, in its colour (task
  /// 266).
  final bool judged;

  /// How many lines [word] takes, broken where it is to break: an answer
  /// to a session's question does not fit one (task 267).
  final int lines;
  final VoidCallback? onPressed;
  final bool lit;
  final bool enabled;

  /// Its colour, and its colour under the pointer, on a plate: the plate's
  /// quiet and loud words, as on a release's tab (task 265); the feed's time
  /// colour and the line's words with none.
  final Color? quiet;
  final Color? loud;

  @override
  State<TrackerActionWord> createState() => _ActionWordState();
}

class _ActionWordState extends State<TrackerActionWord> {
  var _on = false;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final line = drawerLineColours(brightness, historyPaint).line;
    final pressable = widget.enabled && widget.onPressed != null;
    // Bright again under the pointer: «при наведении на кнопку меняй
    // не только фон, но и возвращай яркость тексту» (the owner,
    // 2026-11-29).
    final on = (_on || widget.lit) && pressable;
    final colour = !widget.enabled
        ? timeColour(
            brightness,
            timeColour(brightness, consoleTheme(brightness).foreground),
          )
        : on
        ? widget.loud ?? line
        : widget.quiet ?? timeColour(brightness, line);
    return MouseRegion(
      cursor: pressable ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _on = true),
      onExit: (_) => setState(() => _on = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: pressable ? widget.onPressed : null,
        child: ColoredBox(
          color: on ? trackerLitGround(brightness) : const Color(0x00000000),
          child: Text.rich(
            trackerOfferPressSpan(
              widget.word,
              judged: widget.judged && widget.enabled,
              brightness: brightness,
            ),
            style: grid.text.copyWith(color: colour),
            strutStyle: grid.strut,
            maxLines: widget.lines,
            softWrap: false,
          ),
        ),
      ),
    );
  }
}

/// [picture] with [over] at its top right while the pointer is on it. Only
/// this picture is built again when the pointer comes and goes, and [over]
/// keeps its place in the layout, painted and pressed or not.
class _UnderPointer extends StatefulWidget {
  const _UnderPointer({required this.picture, required this.over});

  final Widget picture;
  final Widget over;

  @override
  State<_UnderPointer> createState() => _UnderPointerState();
}

class _UnderPointerState extends State<_UnderPointer> {
  var _on = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _on = true),
    onExit: (_) => setState(() => _on = false),
    child: Stack(
      children: [
        widget.picture,
        Positioned(
          top: 4,
          right: 4,
          child: Visibility(
            visible: _on,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: widget.over,
          ),
        ),
      ],
    ),
  );
}

/// What a click on the feed's page takes.
sealed class _FeedPress {
  const _FeedPress();
}

/// To entry [index], the one a quote names or a reply.
final class _GoTo extends _FeedPress {
  const _GoTo(this.index);
  final int index;
}

/// The replies of entry [index] listed under it, or no more.
final class _FoldReplies extends _FeedPress {
  const _FoldReplies(this.index);
  final int index;
}

/// The row or the card [key] opened or folded.
final class _Open extends _FeedPress {
  const _Open(this.key);
  final TrackerFoldKey key;
}

/// The comment on the task's changes [id], in their tab.
final class _OpenComment extends _FeedPress {
  const _OpenComment(this.id);
  final String id;
}
