import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/console_file_menu.dart';
import '../console/console_link.dart';
import '../console/task_files.dart';
import '../core/platform/platform_keys.dart';
import '../highlight/tla_symbols.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../shared/window_measure.dart';
import '../window/edit_menu.dart' show MenuCopyIntent, MenuSelectAllIntent;
import 'md_copy.dart';
import 'md_diff.dart';
import 'md_doc.dart';
import 'md_find.dart';
import 'md_find_bar.dart';
import 'md_glyphs.dart';
import 'md_grid_selection.dart';
import 'md_inline.dart';
import 'md_layout.dart';
import 'md_over.dart';
import 'md_pan.dart';
import 'md_picture_boxes.dart';
import 'md_pictures.dart';
import 'md_text.dart' show MdTable, mdCellRanges, mdSlug;

export '../console/task_files.dart' show MdTaskFolder, taskFoldersWaitLimit;

/// The texts read last, the newest first: a view made again for a text it
/// drew before — History's page when the window comes back to a session, a
/// file's tab when it is shown again — reads it at once. A long
/// conversation took half a second to read and lay out in the window's
/// build: «последнее время стало очень долго происходить переключение на
/// другую сессию» (the owner's TODO.md, 2026-11-15).
final _parsed = <MdDoc>[];

/// The layouts made last, the newest first, as [_parsed].
final _laidOut = <MdLayout>[];

/// How many texts and layouts are kept: a few sessions' pages.
const _kept = 4;

/// Keeps [doc], read away from the window, for [mdParsed] to find: a view
/// made for its text, plain, its looks and none of the rest, reads it at
/// once.
void mdKeepParsed(MdDoc doc) {
  _parsed
    ..remove(doc)
    ..insert(0, doc);
  if (_parsed.length > _kept) _parsed.removeLast();
}

/// The ink bits of a TLA+ operator drawn as its symbol: its glyph is
/// styled without them.
const _symbolInks = MdInk.symbol | MdInk.symbolStart;

/// U+2800, braille's cell with no dot raised, which the grid draws as
/// a space: a console font without it, as JetBrains Mono and Menlo are,
/// falls back to macOS's Apple Braille Outline, which draws the six dots
/// it leaves flat as rings; a blank cell has nothing to draw in any font.
/// A tracker's feed writes it on the lines it leaves blank
/// (`trackerPictureFill`), and the rings showed under the star of an
/// offer's recommended press (task 249).
const _brailleBlank = '⠀';

/// Whether the grid draws a run of a line's cells in one paragraph where
/// that draws what a paragraph a cell does ([MdGlyphs.fitsCell]). Off, each
/// cell's character is drawn alone: for the cases that compare the two.
@visibleForTesting
bool debugMdGridRuns = true;

/// The newest doc kept ([mdKeepParsed], [mdParsed]) that [test] takes,
/// moved to the front; null when none does. Nothing is read.
MdDoc? mdKeptWhere(bool Function(MdDoc doc) test) {
  for (final (index, doc) in _parsed.indexed) {
    if (!test(doc)) continue;
    if (index > 0) _parsed.insert(0, _parsed.removeAt(index));
    return doc;
  }
  return null;
}

/// The doc [mdParsed] gives for the same words when it is kept, without
/// reading [text]; null when it would have to be read. A file's tab shown
/// again takes its doc, and the doc's layout, rather than reading the file
/// away from the window anew (the review of task 302's design).
MdDoc? mdKnownParsed(
  String text, {
  List<MdFrame> frames = const [],
  bool hideComments = false,
  bool pictures = false,
  bool plain = false,
  String? language,
  Uint8List? tones,
  bool symbols = false,
  Uint16List? looks,
  Int32List? inks,
  MdNumberLinks? numbers,
}) => mdKeptWhere(
  (doc) =>
      doc.text == text &&
      doc.numbers == numbers &&
      (plain || doc.hidesComments == hideComments) &&
      (plain || doc.pictures == pictures) &&
      doc.plain == plain &&
      doc.language == language &&
      identical(doc.tones, tones) &&
      doc.symbols == symbols &&
      identical(doc.looks, looks) &&
      identical(doc.inks, inks) &&
      listEquals(doc.frames, frames),
);

/// [text] read with [frames], its HTML comments hidden when
/// [hideComments] and its lines of pictures apart when [pictures], as
/// [MdDoc.parse] reads it, or as plain lines
/// ([MdDoc.plain]) when [plain], a code file's in [language] and [tones],
/// a text file's in its ANSI [looks]; or as it was read last.
MdDoc mdParsed(
  String text, {
  List<MdFrame> frames = const [],
  bool hideComments = false,
  bool pictures = false,
  bool plain = false,
  String? language,
  Uint8List? tones,
  bool symbols = false,
  Uint16List? looks,
  Int32List? inks,
  MdNumberLinks? numbers,
}) {
  final known = mdKnownParsed(
    text,
    frames: frames,
    hideComments: hideComments,
    pictures: pictures,
    plain: plain,
    language: language,
    tones: tones,
    symbols: symbols,
    looks: looks,
    inks: inks,
    numbers: numbers,
  );
  if (known != null) return known;
  final doc = plain
      ? MdDoc.plain(
          text,
          language: language,
          tones: tones,
          symbols: symbols,
          looks: looks,
          inks: inks,
        )
      : MdDoc.parse(
          text,
          frames: frames,
          hideComments: hideComments,
          pictures: pictures,
          numbers: numbers,
        );
  _parsed.insert(0, doc);
  if (_parsed.length > _kept) _parsed.removeLast();
  return doc;
}

/// [doc] laid out [columns] wide, as [MdLayout] lays it, counting
/// [atLeast] lines from the end first, or from the start ([fromStart]), or
/// as it was laid out last.
MdLayout mdLaidOut(
  MdDoc doc, {
  required MdLook look,
  required int columns,
  int? atLeast,
  int startLines = 0,
  bool fromStart = false,
  Map<int, int> rooms = const {},
  Map<int, MdPictureRows> pictureRows = const {},
}) {
  for (final (index, layout) in _laidOut.indexed) {
    if (identical(layout.doc, doc) &&
        layout.look == look &&
        layout.columns == columns &&
        layout.startLines == startLines &&
        layout.fromStart == fromStart &&
        mapEquals(layout.rooms, rooms) &&
        mapEquals(layout.pictureRows, pictureRows)) {
      if (index > 0) _laidOut.insert(0, _laidOut.removeAt(index));
      return layout;
    }
  }
  final layout = MdLayout(
    doc,
    look: look,
    columns: columns,
    atLeast: atLeast,
    startLines: startLines,
    fromStart: fromStart,
    rooms: rooms,
    pictureRows: pictureRows,
  );
  _laidOut.insert(0, layout);
  if (_laidOut.length > _kept) _laidOut.removeLast();
  return layout;
}

/// The column right of [line]'s character at [unit]: where the next one
/// starts, the line's width after its last, as the line is drawn; a wide
/// character takes two. A match's right edge counted one cell after its
/// last column left a wide character's second cell out (the review of
/// task 225).
int _columnAfter(MdScreenLine line, int unit) {
  var after = unit + 1;
  while (after < line.text.length &&
      line.columns[after] == line.columns[unit]) {
    after++;
  }
  return after < line.text.length ? line.columns[after] : line.width;
}

/// A markdown text drawn on the console's grid, read only, as
/// `docs/records/2026-11-10-md-grid-design.md` lays it: every character in
/// its column, only the lines in view drawn. A table wider than the view
/// scrolls sideways on its own, under a sideways wheel, Shift and the
/// wheel, or a trackpad.
///
/// A table's cells are chosen: a press on a row's left frame takes the row;
/// on the top frame, or left of the header, the whole table; on a header cell its column; beside a cell's text the cell; a
/// drag from a cell into another the rectangle between them; with Command
/// held each adds or takes. A press on a cell's text selects text as
/// anywhere else. Cmd-C copies the cells as a table of their own: in frames
/// in the text look ([mdCopyFramed]), as Markdown in the source one;
/// Cmd-Shift-C their words alone ([mdCopyContent]); Cmd-Option-C as
/// Markdown ([mdCopyTable]).
///
/// A Command-click opens what is under it: a link by the address it hides,
/// a `#section` by scrolling to the heading of that anchor, a path the line
/// names ([lineLinkAt]). A relative link is read from [fileFolder]; with
/// none, as a bare path is, from [folder] as the console reads it. In a
/// cell, a click beside a link takes the cell.
///
/// A mouse selects: a press puts a caret, a drag takes the text to where it
/// goes, scrolling when it goes past the top or the bottom; a double click
/// takes a word, a triple one a whole node; Shift and a press take the
/// selection there. One that starts on a message's mark or a quote's bar
/// takes those with the words, one that starts on the words takes them
/// alone ([MdStart]). A press on the [scrollbar] is the bar's alone: it
/// neither selects nor counts as a click. Cmd-C copies the selection as
/// shown ([mdCopyShown]), Cmd-Option-C as its Markdown ([mdCopyMarkdown]),
/// and so does the menu of the right button.
///
/// The view takes the keys when it is shown ([autofocus]) and on a press,
/// unless it hands what it chooses to whoever has them ([chosen]):
/// ↑ and ↓ scroll a step, Page Up, Page Down and Space (Shift-Space back)
/// a page, Home, End, Cmd-↑ and Cmd-↓ to either end; Esc lets the cells
/// or the selection go, or with neither calls [onDismiss].
///
/// A [findable] view finds: ⌘F opens a bar over it ([MdFindBar]) with the
/// words of a selection on one line in it, every match is drawn on a ground
/// of its own ([mdFind]), and the one shown on a stronger one, brought into
/// sight. Return and ⌘G go to the next, Shift-Return and ⇧⌘G to the one
/// before, round past the end; Esc closes the bar, and the match shown stays
/// selected, for ⌘C. The owner's word of 2026-11-19: «нужно добавить поиск
/// по Cmd-F в открытых файлах и в истории». A view that [findsUp] goes the
/// other way: from the bottom up.
class MdGridView extends StatefulWidget {
  const MdGridView({
    super.key,
    required this.text,
    required MdLook look,
    required this.links,
    this.folder,
    this.fileFolder,
    this.taskFolders,
    this.taskFoldersPending,
    this.pageKey,
    this.ownsAddress,
    this.numbers,
    this.commandTaken,
    this.onAddress,
    this.maxHeight,
    this.onBusy,
    this.onDismiss,
    this.autofocus = true,
    this.tapGroup,
    this.place,
    this.placeLines = 0,
    this.flash,
    this.onPlace,
    this.moved,
    this.panLock,
    this.onEnd,
    this.onRoomEnd,
    this.accentHeadings = false,
    this.claudeLinks = false,
    this.frameInks,
    this.followEnd = false,
    this.frames = const [],
    this.startLines = 0,
    this.endLines = 0,
    this.endRoom = 0,
    this.pastEnd = false,
    this.pastEndCover = 0,
    this.swaps = const {},
    this.covered,
    this.coveredDown = 0,
    this.coveredWhole = 0,
    this.coverRides = false,
    this.endHolds = false,
    this.scrollbar = true,
    this.findable = false,
    this.findsUp = false,
    this.onFinding,
    this.chosen,
    this.hideComments = false,
    this.plain = false,
    this.language,
    this.tones,
    this.symbols = false,
    this.looks,
    this.inks,
    this.numbered = false,
    this.diff,
    this.over,
    this.onLine,
    this.pictures,
    this.quoteTo,
  }) : look = look == MdLook.changes ? MdLook.source : look;

  final String text;

  /// Where what is chosen is quoted to, asked as the menu opens and as the
  /// key is pressed (the owner's task 646). Null, or null given: there is no
  /// field to take a quote, and the menu has no «Quote».
  final QuotePlace? Function()? quoteTo;

  /// How the text is drawn: [MdLook.changes] is drawn as the source, its
  /// lines marked by [diff].
  final MdLook look;
  final ConsoleLinks links;

  /// Whether the view opens at its end, and goes on to the new end when
  /// the text grows while it is there: a conversation, its latest message
  /// at the bottom ([ConversationView]).
  final bool followEnd;

  /// The frames the text's parts are drawn in ([MdFrame]): a conversation's
  /// entries; none for a file or an answer.
  final List<MdFrame> frames;

  /// Blank lines over the text, at the top of the scroll, in the text look
  /// ([MdLayout.startLines]): a conversation's page and a task's feed have
  /// one, «наверху сделай оступ в одну строку - и в беседе, и в задаче»
  /// (the owner, 2026-11-29).
  final int startLines;

  /// Blank lines under the text, at the end of the scroll. History had one
  /// so that neither a prompt nor an answer rested on the bottom edge (the
  /// owner's word of 2026-11-12), and none since it scrolls past its end:
  /// «давай не будем вставлять пустую строку в конце» (2026-11-26).
  final int endLines;

  /// How many of [endLines], the last ones, are room the end of the scroll
  /// goes into only as far as the first line under the text stays in
  /// sight: a view too short for all of them stops with that line at its
  /// top. History's page, ten lines under the agent's state: «кнопка
  /// "перейти вниз" переходит в самый низ. но надо сделать так, чтобы при
  /// узком окне состояние и строка над ним не уходили за верхнюю границу»
  /// (the owner, 2026-11-27). A view too short for the lines over the room
  /// themselves goes on to the last of them: what stands there is read to
  /// its end (task 636).
  final int endRoom;

  /// Whether the text scrolls on past its end until its last line stands
  /// at the top, as VS Code's editor does (`editor.scrollBeyondLastLine`):
  /// a file's tab and History's page. «в vscode можно проскроллить так,
  /// что наверху остаётся только одна строка» (the owner, 2026-11-26).
  /// The end key and the view's end ([MdGridViewState.atEnd]) are still
  /// the text's. A view that [maxHeight] made as short as its text does
  /// not scroll past it.
  final bool pastEnd;

  /// How much of the view's top something stands over, in points, when
  /// the text is scrolled past its end ([pastEnd]): there its last line
  /// stops under it rather than going under it. History's header: «из-за
  /// этого весь текст уходит» (the owner, 2026-11-26).
  final double pastEndCover;

  /// Characters drawn in place of the text's own at these offsets, each one
  /// unit for one unit of the same width: a change of them is painted
  /// anew, the text not laid out again. A held send's count, 3, 2, 1:
  /// laid out anew each second, a long page's end jerked (the owner, task
  /// 330's trial: «во время смены счётчика лента дёргается»).
  final Map<int, String> swaps;

  /// Where something standing over the text hides it, in points from the
  /// top left of the text's view, under the find bar while it is open
  /// ([MdGridViewState.textRectOf]): a match found under it is brought
  /// into sight as one out of sight is, and so is the match shown in sight
  /// that it comes over as it moves. History's filters over its page's
  /// top: a match under them showed «1 из 1» with nothing in sight (the
  /// review of the owner's task 225).
  final Rect? covered;

  /// How far down from the top of the text's view something over the whole
  /// of its width hides it, as [covered] does a part of it: the
  /// Conversation's header.
  final double coveredDown;

  /// How far down [coveredDown] goes once it stands whole, the header on
  /// its way in or out being short of it: a match brought out from under it
  /// goes there at once. Brought just under it as it stood, the header grew
  /// after it, and the page crept under it point by point.
  final double coveredWhole;

  /// Whether [covered] and [coveredDown] are others for the reader's own
  /// scroll: the match shown stays where that took it, under them too. The
  /// Conversation's header grows as its page scrolls, and a match brought
  /// out from under it each time threw the page back.
  final bool coverRides;

  /// Whether the view's bottom, not its top, holds the text where it is
  /// when the view's height changes: the History drawer's page goes with
  /// the strip under it, grown or shrunk, and stays at its end. The
  /// owner's word of 2026-11-12: «не верх, а низ является началом для
  /// текста. т.е. и при увеличении, и при уменьшении текст резко идёт за
  /// плашкой».
  final bool endHolds;

  /// Whether the view stands a scrollbar at its side, as Material puts one
  /// on a desktop [Scrollable]. History's page has none: «полосу прокрутки
  /// из беседы можно убрать. её заменяет окно на карте» (the owner,
  /// 2026-11-27).
  final bool scrollbar;

  /// Whether ⌘F finds in the text: a file's tab and History's page do.
  final bool findable;

  /// Whether the search goes from the bottom up, as a conversation is read
  /// back from its last words: the first match is the one nearest the
  /// bottom of what is in sight, the next one above it, and the count goes
  /// from the bottom. The owner on 2026-11-30: «поиска в беседе и задачах
  /// веди снизу вверх. т.е. 1-я найденная в самом низу».
  final bool findsUp;

  /// Told after the frame whenever the find bar opens or closes: for its
  /// holder to stand what it holds over the text under the bar, as
  /// History's pins ([MdFindBar.height]).
  final ValueChanged<bool>? onFinding;

  /// Where what is chosen goes, set: the view takes no keys of its own —
  /// neither as it is shown nor on a press — but its find bar's, and the
  /// keys stay where they are, to copy what it has chosen through [chosen]
  /// ([MdGridChosen.copyOn]). History's page under the agent's console:
  /// «сейчас беседа забирает на себя фокус. но в реальности он нужен
  /// только для того, чтобы скопировать текст» (the owner, 2026-11-27).
  /// Its find bar closed, the keys go back where they came from.
  final MdGridChosen? chosen;

  /// Whether an HTML comment on lines of its own is left out of the text
  /// look ([MdDoc.hidesComments]): a file's view.
  final bool hideComments;

  /// Whether [text] is plain lines, no mark read in them ([MdDoc.plain]):
  /// a text file's tab, drawn in the [MdLook.source] look.
  final bool plain;

  /// A code file's language and tones, when [plain] ([MdDoc.plain]).
  final String? language;
  final Uint8List? tones;

  /// Whether a code file's TLA+ operators are drawn as their symbols
  /// ([MdDoc.symbols]).
  final bool symbols;

  /// A text file's looks of its ANSI escape codes, when [plain]
  /// ([MdDoc.looks]): the codes are gone from [text].
  final Uint16List? looks;

  /// The inks of a markdown file's changes, when [plain] ([MdDoc.inks]).
  final Int32List? inks;

  /// Whether its source lines are numbered in a column on the left in the
  /// [MdLook.source] look ([RenderMdGrid.gutter]): a markdown file's tab.
  /// A code file's are numbered whatever it says. The owner on 2026-12-13:
  /// «в md в режиме исходника показывать номера строк».
  final bool numbered;

  /// A file's changes since its last commit, when [text] is their
  /// [MdDiff.text]: each source line on the ground of what it is, from the
  /// left edge, under the numbers too, and numbered as the file's line it
  /// is, none for a removed one, with a `+` or a `-` by the number
  /// ([RenderMdGrid.gutter]), so that a change is seen without telling red
  /// from green. The lines are numbered whatever [numbered] says.
  final MdDiff? diff;

  /// What stands over the text at its source lines, in the source look, and
  /// the blank lines kept under them for it: asked with the room there is,
  /// each time the view is built or its size changes. What is at the top
  /// stays there as the rooms come and go, and a press on what stands over
  /// the text is not the text's. A view has it, or does not, for good.
  final MdOver Function(BuildContext context, MdOverSpace space)? over;

  /// Told the source line under the pointer, its number and all, 0 for the
  /// first, and null when none is: off the text, and on what stands under a
  /// line ([over]).
  final ValueChanged<int?>? onLine;

  /// Whether headings are in the window theme's green: a file's are, a
  /// session's answer's are not ([MdPaint.accentHeadings]).
  final bool accentHeadings;

  /// Whether links are as Claude Code draws them, blue with no line under
  /// them: a session's are, a file's are not ([MdPaint.claudeLinks]).
  final bool claudeLinks;

  /// The colours of History's frames, when its holder chose them
  /// ([MdPaint.frameInks]).
  final MdFrameInks? frameInks;

  /// The session's folder: bare paths and `.md` questions are read from
  /// it, as the console reads them.
  final String? folder;

  /// A file's own folder, which its relative links are read from; [folder]
  /// when null.
  final String? fileFolder;

  /// More folders a path the line names is read from, in turn: the folders
  /// of the tasks the words are of — those a session holds, a feed's own —
  /// whose files a session names by their names alone. A name alone is
  /// read from them before [folder], a path with folders when it names
  /// nothing from [folder]; either only when it names something inside
  /// the task's folder. A Command-click on what names something in two or
  /// more of them offers a menu, an item a task by its number: the owner,
  /// 2026-12-08, «#86 при нескольких задачах показывай меню выбора». Asked
  /// at a press.
  final List<MdTaskFolder> Function()? taskFolders;

  /// Done once the folders [taskFolders] still waits for are told, null
  /// when it waits for none: the snapshots of the archived tasks a
  /// session held before, laid out by the helper on the first look. A
  /// Command-click or the right button on what [taskFolders] may name, a
  /// code span among it, waits for it, its name by the pointer,
  /// [taskFoldersWaitLimit] at most: the first opened the session's file
  /// of the name, a second the task's (the second review of task 182,
  /// finding 1), and the right button's menu left the task out (the third
  /// review). Asked at a press.
  final Future<void>? Function()? taskFoldersPending;

  /// Whose words the page shows, as its holder tells them apart: History's
  /// conversation. A press still waiting for [taskFoldersPending], or for
  /// a search, is let go when it changes: the folders it then reads are
  /// another's, and a Command-click before `/clear` opened the next
  /// conversation's file of the name, the view being the same (the third
  /// review of task 182, finding 1).
  final Object? pageKey;

  /// The pictures of the file, read and followed (task 517): with it a line
  /// of the text that is pictures alone shows them in the text look, over
  /// their captions. The view tells it which to follow; its holder, who
  /// closes it, keeps it as the view is made again.
  final MdPictureBook? pictures;

  /// Whether a link's address is its owner's to open: a Command-click on
  /// such a link calls [onAddress] with it, and nothing else opens it. As
  /// a tracker's `#12`, whose address names a task's tab.
  final bool Function(String address)? ownsAddress;

  /// Which `#N` in the prose is a link, and to where ([MdNumberLinks]): a
  /// tracker's task by its number. Another value redraws the same text.
  final MdNumberLinks? numbers;

  /// Opens an address [ownsAddress] took.
  final ValueChanged<String>? onAddress;

  /// Whether the view's holder takes a Command-click at a point on the
  /// screen: the view then opens nothing there, takes no table's cell, and
  /// says nothing of it. As History's way to go on, which a Command-click
  /// puts into the prompt.
  final bool Function(Offset global)? commandTaken;

  /// When set, the view is as tall as its lines, up to this; when null, it
  /// fills its place.
  final double? maxHeight;

  /// Told true while a selection, a drag or a menu holds the view, false
  /// when it lets go.
  final ValueChanged<bool>? onBusy;

  /// Esc with nothing to let go.
  final VoidCallback? onDismiss;

  final bool autofocus;

  /// The [TapRegion] group the view is shown in, when it is: its menu's
  /// items join it, so that a press on them is no press outside.
  final Object? tapGroup;

  /// The source offset to show at the top when the view opens: where its
  /// reader left it, from [onPlace].
  final int? place;

  /// Lines from [place]'s own line up to the one to show at the top, when
  /// the reader left a line that draws no source, as a frame's room: from
  /// [MdGridViewState.topLines] as [onPlace] was told.
  final int placeLines;

  /// The source range of a line to light up and let fade: the line a link
  /// named (`file.md:12`), which the view opens at. A new range lights up
  /// again. The owner's question of 2026-11-17: «можем подсвечивать нужную
  /// строку, чтобы подсветка постепенно гасла?».
  final MdRange? flash;

  /// What a sideways gesture over the view holds still, for a scroll view
  /// around it that takes the gestures its own has no way for: its physics
  /// is [MdPanPhysics] with the same one. The same for the view's whole life.
  final MdPanLock? panLock;

  /// Told the source offset at the top whenever the view is scrolled: a
  /// place in the text, which another width or look shows again at the top.
  final ValueChanged<int>? onPlace;

  /// Where a source offset of the text before [text] stands in [text], when
  /// [text] changes: what is at the top stays there, though the text above
  /// it grew or shrank. [ConversationView] writes a sign by a way to go on
  /// as they are now, and the place kept at the same offset went off by
  /// what they changed above it. Left
  /// null, the offset is kept. [onPlace] is told the place in the new text
  /// once it is laid out. What is selected goes the same way.
  final int Function(int source)? moved;

  /// Told whether the view is at its end whenever a scroll changes it,
  /// before [onPlace]: a conversation scrolled up keeps its place
  /// ([ConversationView]); the way down is [onRoomEnd]'s.
  final ValueChanged<bool>? onEnd;

  /// Told, as [onEnd] is and after it, and after a layout that changed it,
  /// whether nothing but the room under the text ([endRoom]) is out of
  /// sight under the view: the way down is
  /// offered only with words under it, «не показывать кнопку "Перейти
  /// вниз" на последних пустых строках» (the owner's task 87). The place
  /// kept and the end followed are still [onEnd]'s: a view scrolled up
  /// into the room comes back where it was left.
  final ValueChanged<bool>? onRoomEnd;

  @override
  State<MdGridView> createState() => MdGridViewState();
}

/// Where in a table a press fell: its [node], the [row] (0 the header and
/// its rule, -1 the top frame), and the [column], null on the left frame or
/// the top one; [text] when on a character of the cell's text.
/// Where a press falls in a table: its row (-1 on the top and bottom
/// frames), its column (null on an upright of the frame), whether on
/// words, and whether on a line across (the top, a rule, the bottom).
typedef _Place = ({int node, int row, int? column, bool text, bool across});

/// A press in a table being followed.
final class _Press {
  _Press(this.at, this.place, {required this.command, required this.before});

  final Offset at;
  final _Place place;
  final bool command;

  /// The cells of its table chosen when it went down.
  final Set<MdCell> before;

  /// Whether it went past the slop.
  bool moved = false;

  /// Whether it went into another cell and chooses cells.
  bool cells = false;

  /// The cell it chose cells up to last: moves inside it choose nothing new.
  MdCell? to;

  /// What a press on the frame chooses as it goes: the rows from an
  /// upright, the columns from a line across; null in a cell, or on a
  /// corner, which takes the whole table.
  Axis? lines;

  /// The row or column it chose up to last.
  int? line;
}

/// A field that takes quotes of a page ([MdGridView.quoteTo]).
final class QuotePlace {
  const QuotePlace(this.take);

  /// Puts a quote, markdown's ([mdQuote]), after what is written there. Null
  /// while it takes none: what is written is a command, and a quote would be
  /// a part of it.
  final void Function(String quote)? take;
}

/// What a view that takes no keys of its own has chosen, for whoever has
/// them to copy ([MdGridView.chosen]): History's page under the console,
/// which keeps them. Its listeners are told when something is chosen where
/// nothing was: what is chosen elsewhere then lets go, as the console's
/// and those over the page do of one another.
final class MdGridChosen extends ChangeNotifier {
  MdGridViewState? _view;

  /// Whether the view has text or cells chosen.
  bool get isChosen => _view?._chosen ?? false;

  /// Lets what the view has chosen go: something chosen elsewhere.
  void letGo() => _view?._letChosenGo();

  /// Command-C while something is chosen, as in the view itself: what is
  /// shown, with Option its Markdown, with Shift the words of the cells
  /// chosen. The key goes no further. Null for any other key, or with
  /// nothing chosen: the keys go their own way then — «если нет выделения
  /// в беседе, то передавать Cmd+C в консоль» (the owner, 2026-11-27).
  KeyEventResult? copyOn(KeyEvent event) => _view?._copyOn(event);

  /// Command-' while something is chosen, as in the view itself: it is
  /// quoted where [MdGridView.quoteTo] says. Null for any other key, with
  /// nothing chosen, or with no field to take a quote.
  KeyEventResult? quoteOn(KeyEvent event) => _view?._quoteOn(event);

  /// «Edit → Copy» while something is chosen: what Command-C takes. False
  /// with nothing chosen.
  bool copy() {
    if (!isChosen) return false;
    _view!._copy(markdown: false);
    return true;
  }

  /// Escape while a menu stands open over the view, the keys elsewhere:
  /// the menu closes, choosing none, and the key goes no further, its
  /// release too. Null for any other key, or with no menu open: the keys
  /// go their own way then. History's page takes no keys, and Escape in
  /// its prompt left the menu standing (the fourth review of task 86,
  /// finding 1).
  KeyEventResult? dismissOn(KeyEvent event) => _view?._dismissOn(event);

  /// Whether «Find Next» has where to go in the view, the keys elsewhere:
  /// matches under its find bar, or, the bar closed, the words it had.
  bool get finds => _view?._finds ?? false;

  /// «Find Next» and «Find Previous» in the view, the keys staying where
  /// they are.
  void findStep({required bool forward}) => _view?._findStep(forward: forward);

  void _told() => notifyListeners();
}

class MdGridViewState extends State<MdGridView> with TickerProviderStateMixin {
  late MdDoc _doc = _parse();

  MdDoc _parse() => mdParsed(
    widget.text,
    frames: widget.frames,
    hideComments: widget.hideComments,
    pictures: widget.pictures != null,
    plain: widget.plain,
    language: widget.language,
    tones: widget.tones,
    symbols: widget.symbols,
    looks: widget.looks,
    inks: widget.inks,
    numbers: widget.numbers,
  );
  MdGlyphs? _glyphs;
  final _focus = FocusNode(debugLabel: 'markdown grid');
  final _scroll = ScrollController();

  /// The fling in flight, told by the view's physics to the grid, which
  /// counts the lines it will go over ([RenderMdGrid._countAhead]).
  final _fling = MdFling();
  late final _flingPhysics = _FlingPhysics(
    _fling,
    parent: MdPanPhysics(_panLock),
  );
  late final _panLock = widget.panLock ?? MdPanLock();

  /// A trackpad's gestures over the sideways nodes.
  late final MdSidewaysPan _pan;

  final _gridKey = GlobalKey();
  final _menu = MenuController();

  /// Looks for a file's name written without its folders in its project,
  /// for a Command-click and the right button ([ConsoleFileMenu]).
  final _seeker = ConsoleFileMenuController();

  /// How far each sideways node is scrolled, by its index.
  var _sideways = <int, double>{};

  MdSelection? _selection;

  /// The cells chosen, of the table that is node [_cellsNode].
  Set<MdCell> _cells = const {};
  int? _cellsNode;
  _Press? _press;

  /// Where a Command-press outside a table went down: let go there, it
  /// opens what is under it.
  Offset? _commandAt;

  /// The mouse's place over the grid, global; null away from it.
  Offset? _hoverAt;

  /// The source range of the link under the mouse, drawn underlined, as
  /// Claude Code underlines its links in the console (2.1.323); with
  /// Command held a hand stands over it, as over the console's. The owner's
  /// words of 2026-11-13: «подчёркивай ссылку под Cmd, как в консоли»,
  /// then, the console underlining with no Command, «как консоль».
  MdRange? _pointed;

  /// Whether Command is held, by [_point]: the hand over [_pointed].
  var _command = false;

  /// Whether a picture is under the mouse: a press opens it.
  var _onPicture = false;

  /// The mouse's last place while it drags a selection, global.
  Offset? _dragAt;

  /// Where the press that selects went down, in the source: a selection
  /// widened to whole tables ([mdWholeTables]) is drawn back from here.
  /// With what it was on ([MdStart]).
  ({int caret, MdStart on})? _anchor;

  /// Presses in a row: two take a word, three a node.
  var _clicks = 0;
  Offset? _clickAt;
  Timer? _clickTimer;

  /// Scrolls while a drag is past the top or the bottom.
  Timer? _edge;

  var _menuOpen = false;

  /// The file or folder of the link the right button went down on, which
  /// its menu offers.
  ConsoleFile? _file;

  /// Each task's file of the name alone the right button went down on,
  /// when two or more tasks the session holds have a file of it
  /// ([TaskFiles.filesInTasks]): the menu offers a task each, and the
  /// file's items under it (proposal 86/3 of task 86's review). Before,
  /// the menu offered the first task's file without a word, as a
  /// Command-click opened it before its own menu.
  List<ConsoleLabelledFile>? _inTasks;
  var _busy = false;

  /// Closes the menu when the window goes to the back.
  late final AppLifecycleListener _away;

  /// What is lit and let fade: [MdGridView.flash], or what [light] was
  /// given since.
  MdRange? _lit;

  /// How lit [_lit] is, 1 to 0, made at the first flash.
  AnimationController? _flashing;
  Animation<double>? _glow;

  /// How long a flash lasts: lit through its first part, then fading.
  static const flashTime = Duration(milliseconds: 2400);

  /// Whether the find bar is open.
  var _finding = false;

  /// What [MdGridView.onFinding] was told last.
  var _findingTold = false;

  /// The words looked for, kept when the bar closes: ⌘G looks for them
  /// again.
  final _query = TextEditingController();
  final _queryFocus = FocusNode(debugLabel: 'markdown find');

  /// The matches of [_query], in the source and in order.
  List<MdRange> _found = const [];

  /// The match shown, in [_found]; null with none.
  int? _current;

  /// The words [_found] was found for: a caret moved in the field finds
  /// nothing new.
  var _searched = '';

  @override
  void initState() {
    super.initState();
    _pan = MdSidewaysPan(
      vsync: this,
      lock: _panLock,
      placeOf: _placeOf,
      slideTo: _slideTo,
    );
    widget.chosen?._view = this;
    widget.pictures?.addListener(_picturesRead);
    _followPictures();
    _scroll.addListener(_scrolled);
    _query.addListener(_queried);
    HardwareKeyboard.instance.addHandler(_keyChanged);
    _away = AppLifecycleListener(onInactive: _menu.close);
    if (widget.followEnd && widget.place == null) _toEnd();
    if (widget.flash case final flash?) {
      _lit = flash;
      _flash();
    }
  }

  /// Lights [range] of the source up and lets it fade, as
  /// [MdGridView.flash] does: an entry History's map took to the top. The
  /// owner, 2026-11-17: «сделай такое же выделение цветом в истории, после
  /// перехода из minimap».
  void light(MdRange range) {
    setState(() => _lit = range);
    _flash();
  }

  /// Brings [range] into sight, as a match found is, and lights it up: an
  /// entry of a tracker task's feed that a quote names.
  void bring(MdRange range) {
    _reveal(range);
    light(range);
  }

  /// Lights [MdGridView.flash] up and lets it fade. A fade is no motion:
  /// it runs its time when the system asks for less motion too.
  void _flash() {
    final flashing = _flashing ??= AnimationController(
      vsync: this,
      duration: flashTime,
      animationBehavior: AnimationBehavior.preserve,
    );
    _glow ??= CurvedAnimation(
      parent: flashing,
      curve: const Interval(0, 0.7, curve: Curves.easeInOut),
    );
    unawaited(flashing.reverse(from: 1));
  }

  /// ⌘F: opens the find bar with the keys in it, the words of a selection
  /// on one line in it; in the bar open, takes its words again.
  /// Opens the find bar, as ⌘F in the grid does: what Command-F in the
  /// console asks of History's page. Nothing where the view does not find.
  void openFind() {
    if (widget.findable) _openFind();
  }

  void _openFind() {
    final selection = _selection;
    final layout = _grid?.mdLayout;
    if (selection != null && !selection.isEmpty && layout != null) {
      // Without a message's mark and a quote's bars: they are not in the
      // text it looks through.
      final words = mdCopyShown(
        layout,
        MdSelection(selection.base, selection.extent),
      );
      if (words.trim().isNotEmpty &&
          !words.contains('\n') &&
          words.length <= 200) {
        _query.text = words;
      }
    }
    _query.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _query.text.length,
    );
    if (!_finding) setState(() => _finding = true);
    if (widget.chosen != null && !_queryFocus.hasFocus) {
      _keysFrom = FocusManager.instance.primaryFocus;
    }
    _queryFocus.requestFocus();
    _search(from: _from);
  }

  /// Where the keys were when the find bar took them, in a view that takes
  /// none of its own ([MdGridView.chosen]): they go back there as it
  /// closes.
  FocusNode? _keysFrom;

  /// The keys back to the text as the find bar closes, or where they came
  /// from in a view that takes none of its own.
  void _keysBack() {
    if (widget.chosen == null) {
      _focus.requestFocus();
      return;
    }
    final from = _keysFrom;
    _keysFrom = null;
    if (from != null && from.context != null && from.canRequestFocus) {
      from.requestFocus();
    }
  }

  /// Where a search starts: at the match shown, else at the selection, else
  /// at the text in view: its top, or its bottom in a view that [findsUp].
  int get _from {
    final current = _current;
    if (current != null && current < _found.length) {
      return _found[current].start;
    }
    final selection = _selection;
    if (selection != null && !selection.isEmpty) return selection.start;
    return _inSight;
  }

  /// Where the text in view starts a search when nothing else does: the
  /// line at its top, or in a view that [MdGridView.findsUp] the last place
  /// in sight.
  int get _inSight {
    final grid = _grid;
    if (!widget.findsUp) return grid?.topSource ?? 0;
    final bottom = grid?.bottomSource;
    return bottom == null ? _doc.text.length : bottom - 1;
  }

  /// The match [from] starts at: the first at it or after it, or in a view
  /// that [MdGridView.findsUp] the last at it or before it.
  int? _foundFrom(List<MdRange> found, int from) =>
      widget.findsUp ? mdFoundUpFrom(found, from) : mdFoundFrom(found, from);

  /// Finds [_query] again, the match shown the one [from] starts at,
  /// brought into sight when [reveal].
  /// The first match is looked for [down] the text, or up it; the way the
  /// view finds ([MdGridView.findsUp]) when it is not said.
  void _search({required int from, bool reveal = true, bool? down}) {
    _searched = _query.text;
    final found = mdFind(_doc, widget.look, _searched);
    final current = switch (down) {
      null => _foundFrom(found, from),
      true => mdFoundFrom(found, from),
      false => mdFoundUpFrom(found, from),
    };
    setState(() {
      _found = found;
      _current = current;
    });
    if (reveal && current != null) _reveal(found[current]);
  }

  /// The words in the bar changed.
  void _queried() {
    if (_finding && _query.text != _searched) _search(from: _from);
  }

  /// Whether [_findStep] does anything. A bar closed on words the text has
  /// none of is not opened to say so again (the owner's word on task 514);
  /// the text may have them since, so it is asked anew.
  bool get _finds =>
      widget.findable &&
      (_finding
          ? _current != null
          : _query.text.isNotEmpty &&
                mdFind(_doc, widget.look, _query.text).isNotEmpty);

  /// ⌘G and ⇧⌘G, Return and Shift-Return in the bar: the next match or the
  /// one before, round past either end; the next is the one above in a
  /// view that [MdGridView.findsUp]. With the bar closed, either opens it on
  /// the words it had, at the match past the one left selected, its own way.
  void _findStep({required bool forward}) {
    if (!_finding) {
      if (!_finds) return;
      setState(() => _finding = true);
      final selection = _selection;
      if (selection == null) {
        _search(from: _from);
        return;
      }
      final down = forward != widget.findsUp;
      _search(from: down ? selection.end : selection.start - 1, down: down);
      return;
    }
    final count = _found.length;
    final current = _current;
    if (count == 0 || current == null) return;
    final down = forward != widget.findsUp;
    final next = (current + (down ? 1 : count - 1)) % count;
    setState(() => _current = next);
    _reveal(_found[next]);
  }

  /// Esc in the bar or over the text with the bar open: the bar closes, its
  /// matches go, the one shown stays selected and the keys come back to the
  /// text.
  void _closeFind() {
    final current = _current;
    final shown = current == null || current >= _found.length
        ? null
        : _found[current];
    setState(() {
      _finding = false;
      _found = const [];
      _current = null;
    });
    if (shown != null) {
      if (_cells.isNotEmpty) _letCellsGo();
      _anchor = null;
      _select(MdSelection(shown.start, shown.end));
    }
    _keysBack();
  }

  /// Brings [range] into sight: its line, a third down the view when it was
  /// out of it; a sideways node slid to it.
  void _reveal(MdRange range) {
    final grid = _grid;
    if (grid == null) return;
    grid.reveal(range.start, end: range.end);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // A match in sight already moves nothing: the menus over the page
      // stay, and a search under way is not taken for one the page left
      // (the fourth review of task 86, finding 3).
      _scrolled(moved: _grid?.takeBroughtMoved() ?? false);
      final grid = _grid;
      final layout = grid?.mdLayout;
      if (grid == null || layout == null) return;
      final places = layout.placesOf(range.start, range.end);
      if (places == null) return;
      final (first: place, :last) = places;
      final line = layout.line(place.line);
      if (!layout.sideways(line.node)) return;
      // All the lines it takes: in a wrapped cell a match goes over to the
      // next one.
      var from = line.columns[place.unit];
      var to = _columnAfter(line, place.unit);
      for (var at = place.line; at <= last.line; at++) {
        final line = layout.line(at);
        for (final (unit, source) in line.sources.indexed) {
          if (source < range.start || source >= range.end) continue;
          from = math.min(from, line.columns[unit]);
          to = math.max(to, _columnAfter(line, unit));
        }
      }
      final cell = grid.cellSize.width;
      final node = layout.sidewaysKey(line.node);
      final shown = _placeOf(node) ?? 0;
      final room = grid.textWidth;
      _pan.stop();
      if (from * cell < shown) {
        _slideTo(node, from * cell);
      } else if (to * cell > shown + room) {
        _slideTo(node, math.min(from * cell, to * cell - room));
      }
    });
  }

  /// Scrolls to the end of the text: now, when it is laid out, as a press
  /// asks, which draws no frame of its own to wait for.
  void toEnd() => _scroll.hasClients ? _scroll.jumpTo(_textEnd) : _toEnd();

  /// Where the scroll stands with the text's last line on the bottom
  /// ([RenderMdGrid.textEnd]), short of the end of a view that scrolls
  /// past it ([MdGridView.pastEnd]).
  double get _textEnd => math.min(
    _grid?.textEnd ?? _scroll.position.maxScrollExtent,
    _scroll.position.maxScrollExtent,
  );

  /// Whether the view is at its end, or not laid out yet.
  bool get atEnd => _atEnd;

  /// Whether nothing but the room under the text ([MdGridView.endRoom]) is
  /// out of sight under the view, or it is not laid out yet
  /// ([MdGridView.onRoomEnd]).
  bool get atRoomEnd => _atRoomEnd;

  /// How tall a line of the text stands, in points; null before it is laid
  /// out.
  double? get linePitch => _grid?.cellSize.height;

  /// How wide a column of the text is, as [linePitch].
  double? get columnPitch => _grid?.cellSize.width;

  /// The source offset under [global], a point on the screen, as a press
  /// there puts the caret; null before the text is laid out.
  int? sourceAt(Offset global) => _caretAt(global);

  /// Where the words of source offsets [from] up to [to] stand across the
  /// line under [global], a point on the screen: from the left of the first
  /// to the right of the last, in points on the screen, the spaces at their
  /// ends left out. Null off the text, or when that line draws none of them.
  ({double left, double right})? wordsAcross(Offset global, int from, int to) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null) return null;
    final index = grid.lineAt(grid.globalToLocal(global));
    if (index == null) return null;
    final line = layout.line(index);
    int? first, last;
    for (var unit = 0; unit < line.text.length; unit++) {
      final source = line.sources[unit];
      if (source < from || source >= to) continue;
      if (line.text[unit].trim().isEmpty) continue;
      first ??= unit;
      last = unit;
    }
    if (first == null || last == null) return null;
    final end = _columnAfter(line, last);
    final cell = grid.cellSize.width;
    final shift = grid.left - grid.sidewaysOf(line.node);
    return (
      left: grid
          .localToGlobal(Offset(shift + line.columns[first] * cell, 0))
          .dx,
      right: grid.localToGlobal(Offset(shift + end * cell, 0)).dx,
    );
  }

  /// Where the words of source offsets [from] up to [to] stand, a line
  /// each of the lines that draw any of them, in their order: the line's
  /// top and bottom in points from the view's top, as [linesBetween] says
  /// them, and from the left of its first word to the right of its last,
  /// in points on the screen, the spaces at their ends left out, as
  /// [wordsAcross] says them. None before the text is laid out, or while
  /// the lines of [from] are not counted yet.
  List<({double top, double bottom, double left, double right})> wordsDown(
    int from,
    int to,
  ) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null ||
        layout == null ||
        !_scroll.hasClients ||
        !layout.countedAt(from)) {
      return const [];
    }
    final pitch = grid.cellSize.height;
    final cell = grid.cellSize.width;
    // The find bar stands over the text, in the view.
    final top = grid.viewTop - (_finding ? MdFindBar.height : 0);
    final found = <({double top, double bottom, double left, double right})>[];
    for (
      var index = layout.lineOfNodeAt(from);
      index < layout.lineCount;
      index++
    ) {
      final line = layout.line(index);
      int? first, last;
      var past = false;
      for (var unit = 0; unit < line.text.length; unit++) {
        final source = line.sources[unit];
        if (source >= to) past = true;
        if (source < from || source >= to) continue;
        if (line.text[unit].trim().isEmpty) continue;
        first ??= unit;
        last = unit;
      }
      if (first == null || last == null) {
        if (past) break;
        continue;
      }
      final shift = grid.left - grid.sidewaysOf(line.node);
      found.add((
        top: index * pitch - top,
        bottom: (index + 1) * pitch - top,
        left: grid
            .localToGlobal(Offset(shift + line.columns[first] * cell, 0))
            .dx,
        right: grid
            .localToGlobal(Offset(shift + _columnAfter(line, last) * cell, 0))
            .dx,
      ));
    }
    return found;
  }

  /// Where the mark of the frame starting at source offset [start] stands
  /// ([MdFrame.mark]), on the first line of its node that draws one: the
  /// line's top and bottom in points from the view's top, as [linesBetween]
  /// says them, and the mark's left and right in points on the screen, as
  /// [wordsDown] says them. Null before the text is laid out, while the
  /// lines of [start] are not counted yet, or with no mark drawn.
  ({double top, double bottom, double left, double right})? markOf(int start) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null ||
        layout == null ||
        !_scroll.hasClients ||
        !layout.countedAt(start)) {
      return null;
    }
    final first = layout.lineOfNodeAt(start);
    if (first >= layout.lineCount) return null;
    final node = layout.line(first).node;
    final pitch = grid.cellSize.height;
    final cell = grid.cellSize.width;
    // The find bar stands over the text, in the view.
    final top = grid.viewTop - (_finding ? MdFindBar.height : 0);
    for (var index = first; index < layout.lineCount; index++) {
      final line = layout.line(index);
      if (line.node != node) break;
      // The mark is what the view adds first on the line, no source's.
      if (line.text.isEmpty ||
          line.sources.first != -1 ||
          line.text[0].trim().isEmpty) {
        continue;
      }
      final shift = grid.left - grid.sidewaysOf(line.node);
      return (
        top: index * pitch - top,
        bottom: (index + 1) * pitch - top,
        left: grid.localToGlobal(Offset(shift + line.columns[0] * cell, 0)).dx,
        right: grid
            .localToGlobal(Offset(shift + _columnAfter(line, 0) * cell, 0))
            .dx,
      );
    }
    return null;
  }

  /// Where the lines from the node at source offset [start] up to the one
  /// at [next] stand in the view, in points from its top, the blank line
  /// before [next] left out; to the end of the text with no [next]. Null
  /// before the text is laid out. For History to light an entry up.
  ({double top, double bottom})? linesBetween(int start, int? next) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null || !_scroll.hasClients) return null;
    final line = grid.cellSize.height;
    // The find bar stands over the text, in the view.
    final top = grid.viewTop - (_finding ? MdFindBar.height : 0);
    final to = next == null ? layout.lineCount : layout.topLineOfNodeAt(next);
    return (
      top: layout.lineOfNodeAt(start) * line - top,
      bottom: to * line - top,
    );
  }

  /// How the view stands over its text, in points: where the line of each
  /// of [sources] is from the text's top, null for one the layout has not
  /// counted yet, where the view's top is, how high the view is and the text
  /// under it. Null before it is laid out. For a map of the text beside it,
  /// as History's.
  ///
  /// With [ends], where the lines of each part of the text that ends at
  /// the node of the source given there end, the blank line before that
  /// node left out, as [linesBetween] says; the text's end for null.
  ({
    List<double?> at,
    List<double> till,
    double top,
    double view,
    double whole,
  })?
  map(List<int> sources, {List<int?> ends = const []}) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null || !_scroll.hasClients) return null;
    final position = _scroll.position;
    if (!position.hasContentDimensions || !position.hasViewportDimension) {
      return null;
    }
    final line = grid.cellSize.height;
    return (
      at: [
        for (final source in sources)
          layout.countedAt(source) ? layout.lineOfNodeAt(source) * line : null,
      ],
      till: [
        for (final end in ends)
          (end == null ? layout.lineCount : layout.topLineOfNodeAt(end)) * line,
      ],
      top: grid.viewTop,
      view: position.viewportDimension,
      whole: _textEnd + grid.risenBy + position.viewportDimension,
    );
  }

  /// Where the text's last line ends in the view, in points down from the
  /// view's top, and the view's cell; null before it is laid out. For what
  /// stands under the text in the lines [MdGridView.endLines] keeps there,
  /// as History's agent state.
  ///
  /// The find bar stands over the text, in the view, as in [linesBetween]:
  /// without it the state stood the bar's height up, over the last lines
  /// of the text, «состояние наложилось на подсказки» (the owner,
  /// 2026-11-30). [top] is where the text's view begins under it: what is
  /// drawn over the page keeps below that.
  ({double top, double bottom, Size cell})? get textBottom {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null || !_scroll.hasClients) return null;
    final position = _scroll.position;
    if (!position.hasPixels) return null;
    final cell = grid.cellSize;
    final bar = _finding ? MdFindBar.height : 0.0;
    return (
      top: bar,
      bottom: layout.lineCount * cell.height - grid.viewTop + bar,
      cell: cell,
    );
  }

  /// [global], a rect on the screen, in points from the top left of the
  /// text's view, under the find bar while it is open, as
  /// [MdGridView.covered] takes it; null before it is laid out.
  Rect? textRectOf(Rect global) {
    final grid = _grid;
    if (grid == null || !grid.attached || !grid.hasSize) return null;
    return global.shift(-grid.localToGlobal(Offset.zero));
  }

  /// Whether the line of [source] is counted, and so [linesBetween] says
  /// where it stands: a text read from its end counts the ones far above
  /// it a little at a time.
  bool counted(int source) => _grid?.mdLayout?.countedAt(source) ?? false;

  /// Counts the text up to [source], for [map] and [linesBetween] to say
  /// where it stands: the lines in sight stay there.
  void count(int source) {
    final layout = _grid?.mdLayout;
    if (layout == null || layout.countedAt(source)) return;
    layout.reachSource(source);
    layout.onGrown?.call();
  }

  /// Scrolls the view's top to [offset] points from the text's top, or as
  /// near as the text's ends let it. [offset] is in the lines the layout has
  /// now ([RenderMdGrid.viewTop]), as [map] and [linesBetween] say them.
  void scrollTo(double offset) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final grid = _grid;
    final risen = grid?.risenBy ?? 0;
    // Lines counted below since then, as a heading a link names far down
    // a file, are past the scroll's end till the next layout too.
    final grown = grid?.grownBy ?? 0;
    final to = offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent + risen + grown,
    );
    // Lines counted above since the last layout: the scroll goes the rest
    // of the way at the next one, and the view's top stands there till
    // then, for the listeners the jump tells.
    final waits = grid != null && (risen > 0 || grown > 0);
    if (waits) grid.goTo(to);
    _scroll.jumpTo(
      (to - risen).clamp(position.minScrollExtent, position.maxScrollExtent),
    );
    // The layout tells no listener, and a jump that stood still told none.
    if (waits) _tellAfterFrame();
  }

  /// Tells [_scrolled] after this frame's layout, which moves the view's
  /// top with no scroll to tell it: once, however many asks the frame has.
  void _tellAfterFrame() {
    if (_toldAfterFrame) return;
    _toldAfterFrame = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _toldAfterFrame = false;
      if (mounted) _scrolled();
    });
  }

  /// Whether [_scrolled] is to be told after this frame ([_tellAfterFrame]).
  bool _toldAfterFrame = false;

  /// The view held still by a pointer down beside it, as the view's own
  /// drag holds it: a fling in flight stops. Null while the view is not
  /// laid out; [onGone] once the hold is let go or overtaken.
  ScrollHoldController? hold(VoidCallback onGone) =>
      _scroll.hasClients ? _scroll.position.hold(onGone) : null;

  /// The view dragged from beside it, as its own drag takes it: one scroll
  /// from start to end, flung on at its end by the view's physics. Null
  /// while the view is not laid out; [onGone] once the drag is over.
  Drag? drag(DragStartDetails details, VoidCallback onGone) =>
      _scroll.hasClients ? _scroll.position.drag(details, onGone) : null;

  /// Whether the view was at its end at the last scroll, for
  /// [MdGridView.onEnd]: one opened with no place is taken to be there, as
  /// [MdGridView.followEnd] takes it.
  late bool _wasAtEnd = widget.place == null;

  /// Whether the view was at its end but for the room at the last scroll,
  /// for [MdGridView.onRoomEnd], taken to be there as [_wasAtEnd] is.
  late bool _wasAtRoomEnd = widget.place == null;

  /// Whether the view is at its end, or not laid out yet.
  bool get _atEnd =>
      !_scroll.hasClients || _scroll.position.pixels >= _textEnd - 1;

  /// Whether the view is at its end but for the room under the text
  /// ([MdGridView.endRoom]), or not laid out yet: nothing but its blank
  /// lines out of sight under the view.
  bool get _atRoomEnd =>
      !_scroll.hasClients ||
      _scroll.position.pixels >=
          math.min(_textEnd, _grid?.roomEnd ?? _textEnd) - 1;

  /// Whether [_roomEndLaidOut] is to be told after this frame.
  bool _roomEndAfterFrame = false;

  /// The grid laid out: the end but for the room ([_atRoomEnd]) is looked
  /// at again after the frame, as a scroll looks at it ([_scrolled]). The
  /// layout moves it with no scroll: the feed opened again where it was
  /// left in its room drew the button, and an entry come under the bottom
  /// drew none (the review of task 87).
  void _laidOut() {
    if (_pictured.isNotEmpty) _lookAroundAfterFrame();
    if (_roomEndAfterFrame) return;
    _roomEndAfterFrame = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _roomEndAfterFrame = false;
      if (!mounted) return;
      final roomEnd = _atRoomEnd;
      if (roomEnd == _wasAtRoomEnd) return;
      _wasAtRoomEnd = roomEnd;
      widget.onRoomEnd?.call(roomEnd);
    });
  }

  /// Whether the next text holds the line at the top ([holdNextText]).
  var _holdsNext = false;

  /// The next text keeps the line at the top though the view follows its end
  /// ([MdGridView.followEnd]): it is the reader who opens or folds words on
  /// the page, and what they pressed stays under the pointer. For a text
  /// given in this frame's build; one that comes later follows the end
  /// again.
  void holdNextText() {
    _holdsNext = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _holdsNext = false);
  }

  /// To the end once the frame has laid the text out.
  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    _scroll.jumpTo(_textEnd);
  });

  /// Lines from the source offset at the top up to the line there: below
  /// zero on a line that draws no source, as a frame's room
  /// ([MdGridView.placeLines]).
  int get topLines => _grid?.topLines ?? 0;

  /// Tells [MdGridView.onPlace] what is at the top now, and, the page
  /// [moved], closes the menus over it ([_movedUnderMenus]).
  void _scrolled({bool moved = true}) {
    _tellLine();
    _lookAround();
    if (moved) _movedUnderMenus();
    final end = _atEnd;
    if (end != _wasAtEnd) {
      _wasAtEnd = end;
      widget.onEnd?.call(end);
    }
    final roomEnd = _atRoomEnd;
    if (roomEnd != _wasAtRoomEnd) {
      _wasAtRoomEnd = roomEnd;
      widget.onRoomEnd?.call(roomEnd);
    }
    final place = _grid?.topSource;
    if (place != null) widget.onPlace?.call(place);
  }

  /// The words under the page moved, up and down or sideways: closes the
  /// menus over it, which would stand over other words than those pressed,
  /// the right button's and those [ConsoleFileMenu] offers
  /// ([ConsoleFileMenuController.scrolled]).
  void _movedUnderMenus() {
    _seeker.scrolled();
    if (_menu.isOpen) {
      afterLayout(() {
        if (mounted && _menu.isOpen) _menu.close();
      });
    }
  }

  @override
  void didUpdateWidget(MdGridView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    if (widget.pageKey != old.pageKey) _seeker.letGo("the page is another's");
    if (!identical(old.chosen, widget.chosen)) {
      if (old.chosen?._view == this) old.chosen!._view = null;
      widget.chosen?._view = this;
    }
    if (!identical(old.pictures, widget.pictures)) {
      old.pictures?.removeListener(_picturesRead);
      widget.pictures?.addListener(_picturesRead);
    }
    if (_finding && !widget.findable) {
      _finding = false;
      _found = const [];
      _current = null;
    }
    if (widget.covered != old.covered ||
        widget.coveredDown != old.coveredDown) {
      // The match shown brought out from under what covers it moves the
      // view in the layout, which tells no scroll: the menus over the page
      // go as at one (found beside the fourth review of task 86).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (_grid?.takeBroughtMoved() ?? false)) _scrolled();
      });
    }
    if (widget.flash case final flash? when flash != old.flash) {
      _lit = flash;
      _flash();
    }
    // What stands under the text grew or shrank: a view at the end stays
    // there, as when the text itself grows.
    if (widget.endLines != old.endLines &&
        widget.followEnd &&
        !_holdsNext &&
        _atEnd) {
      _toEnd();
    }
    if (old.text == widget.text &&
        old.hideComments == widget.hideComments &&
        (old.pictures == null) == (widget.pictures == null) &&
        old.plain == widget.plain &&
        old.language == widget.language &&
        (!identical(old.tones, widget.tones) ||
            old.symbols != widget.symbols ||
            !identical(old.looks, widget.looks) ||
            !identical(old.inks, widget.inks) ||
            old.numbers != widget.numbers) &&
        listEquals(old.frames, widget.frames)) {
      // A code file's tones are cut, or its symbols switched, or a text
      // file's escape codes alone changed, or the numbers that are links:
      // the same lines drawn anew, where they were.
      _doc = _parse();
      // A link come or gone under the pointer that has not moved.
      if (old.numbers != widget.numbers) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _point());
      }
    } else if (old.text != widget.text ||
        old.hideComments != widget.hideComments ||
        (old.pictures == null) != (widget.pictures == null) ||
        old.plain != widget.plain ||
        old.language != widget.language ||
        !listEquals(old.frames, widget.frames)) {
      if (_holdsNext) {
        _grid?.keepTopWhole();
      } else if (widget.followEnd && _atEnd) {
        _toEnd();
      }
      final was = _doc;
      _doc = _parse();
      // The place carried into the new text ([MdGridView.moved]) is another
      // offset: told, it is where the view opens again.
      if (widget.moved != null && old.text != widget.text) _tellAfterFrame();
      _carrySideways(was, moved: old.text != widget.text);
      // A press over the old table would choose cells it no longer has.
      _press = null;
      if (_cells.isNotEmpty) {
        _cells = const {};
        _cellsNode = null;
        _tellBusy();
      }
      if (old.text != widget.text) _carrySelection();
    }
    _followPictures();
    if (_finding &&
        (old.text != widget.text ||
            old.look != widget.look ||
            !listEquals(old.frames, widget.frames))) {
      // A file written again, a conversation grown: the matches follow, and
      // the text stays where the reader has it.
      final current = _current;
      final from = current != null && current < _found.length
          ? _found[current].start
          : _inSight;
      _searched = _query.text;
      _found = mdFind(_doc, widget.look, _searched);
      _current = _foundFrom(_found, from);
    }
  }

  @override
  void dispose() {
    if (widget.chosen case final chosen? when chosen._view == this) {
      chosen._view = null;
    }
    widget.pictures?.removeListener(_picturesRead);
    _picturesSeen.dispose();
    HardwareKeyboard.instance.removeHandler(_keyChanged);
    _away.dispose();
    _clickTimer?.cancel();
    _edge?.cancel();
    _flashing?.dispose();
    _pan.dispose();
    _focus.dispose();
    _query.dispose();
    _queryFocus.dispose();
    _scroll.dispose();
    _glyphs?.dispose();
    super.dispose();
  }

  MdGlyphs _glyphsFor(BuildContext context) {
    final fresh = MdGlyphs(
      MdPaint.of(
        context,
        accentHeadings: widget.accentHeadings,
        claudeLinks: widget.claudeLinks,
        frameInks: widget.frameInks,
      ),
      MediaQuery.textScalerOf(context),
    );
    final kept = _glyphs;
    if (kept != null && kept.same(fresh)) return kept;
    kept?.dispose();
    return _glyphs = fresh;
  }

  RenderMdGrid? get _grid =>
      _gridKey.currentContext?.findRenderObject() as RenderMdGrid?;

  /// Tells [MdGridView.onBusy] when a selection, a drag or the menu starts
  /// or stops holding the view.
  void _tellBusy() {
    final chosen = _chosen;
    if (chosen != _wasChosen) {
      _wasChosen = chosen;
      if (chosen) widget.chosen?._told();
    }
    final busy =
        !(_selection?.isEmpty ?? true) ||
        _cells.isNotEmpty ||
        _dragAt != null ||
        _menuOpen;
    if (busy == _busy) return;
    _busy = busy;
    widget.onBusy?.call(busy);
  }

  /// Whether text or cells were chosen when [_tellBusy] looked last.
  var _wasChosen = false;

  /// Lets the text and the cells chosen go: something chosen elsewhere
  /// ([MdGridChosen.letGo]).
  void _letChosenGo() {
    if (!mounted) return;
    _letCellsGo();
    _anchor = null;
    _select(null);
  }

  /// [MdGridChosen.copyOn].
  KeyEventResult? _copyOn(KeyEvent event) {
    final down = HardwareKeyboard.instance;
    if (!mounted ||
        !_chosen ||
        event.logicalKey != LogicalKeyboardKey.keyC ||
        !primaryHeld(down) ||
        otherHeld(down)) {
      return null;
    }
    if (event is KeyDownEvent) {
      act(
        const Act(OwnerAction.copyPress, by: ActBy.key, what: ActOf.selection),
      );
      if (down.isShiftPressed && _cells.isNotEmpty) {
        _copyContent();
      } else {
        _copy(markdown: down.isAltPressed);
      }
    }
    return KeyEventResult.handled;
  }

  /// Whether the press of Escape closed a menu ([_dismissOn]): its release
  /// goes no further either.
  var _escapeTaken = false;

  KeyEventResult? _dismissOn(KeyEvent event) {
    if (!mounted || event.logicalKey != LogicalKeyboardKey.escape) return null;
    if (event is KeyUpEvent) {
      if (!_escapeTaken) return null;
      _escapeTaken = false;
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent || !_dismissMenus()) return null;
    _escapeTaken = true;
    return KeyEventResult.handled;
  }

  /// Closes the menu open over the page, the right button's or one
  /// [ConsoleFileMenu] offers, choosing none: false with none open.
  bool _dismissMenus() {
    if (_menu.isOpen) {
      _menu.close();
      return true;
    }
    return _seeker.dismiss();
  }

  /// Selects [selection], as a mouse would.
  @visibleForTesting
  void debugSelect(MdSelection? selection) => _select(selection);

  void _select(MdSelection? selection) {
    if (selection == _selection) return;
    setState(() => _selection = selection);
    _tellBusy();
  }

  /// The caret under [global], a point on the screen, the view's edges
  /// holding it in.
  int? _caretAt(Offset global) => _spotAt(global)?.caret;

  /// The caret under [global] ([_caretAt]), and what [global] is on
  /// ([mdStartOn]).
  ({int caret, MdStart on})? _spotAt(Offset global) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null || layout.lineCount == 0) return null;
    final local = grid.globalToLocal(global);
    final cell = grid.cellSize;
    final y = local.dy.clamp(0.0, math.max(0.0, grid.size.height - 1));
    final line = ((y + grid.viewTop) / cell.height).floor().clamp(
      0,
      layout.lineCount - 1,
    );
    final node = layout.line(line).node;
    // A press on a code file's numbers is at the start of what is shown.
    final column =
        (math.max(local.dx, grid.left) - grid.left + grid.sidewaysOf(node)) /
        cell.width;
    return (
      caret: mdCaretAt(layout, line, math.max(0, column)),
      on: mdStartOn(layout.line(line), column),
    );
  }

  /// Where the selection there is goes on from: the press that began it
  /// ([_anchor]), its base when none did; null with neither.
  ({int caret, MdStart on})? get _goesOnFrom => switch (_selection) {
    _ when _anchor != null => _anchor,
    final kept? => (caret: kept.base, on: kept.on),
    null => null,
  };

  /// The text from the press at [from] to [to], starting on what the end
  /// that comes first in the text is on.
  static MdSelection _between(
    ({int caret, MdStart on}) from,
    ({int caret, MdStart on}) to,
  ) => MdSelection(
    from.caret,
    to.caret,
    on: from.caret <= to.caret ? from.on : to.on,
  );

  /// Where [global] falls in a table; null off the tables, and on the line
  /// numbers' column, which a table scrolled sideways goes under.
  _Place? _placeAt(Offset global) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null) return null;
    final local = grid.globalToLocal(global);
    if (local.dx < grid.left) return null;
    final index = grid.lineAt(local);
    if (index == null) return null;
    final line = layout.line(index);
    final table = line.table;
    final spans = table?.columns ?? const <MdTableColumn>[];
    if (table == null || spans.isEmpty) return null;
    final x =
        ((local.dx - grid.left + grid.sidewaysOf(line.node)) /
                grid.cellSize.width)
            .floor();
    if (x < spans.first.start || x > spans.last.end || x >= line.width) {
      return null;
    }
    final across = switch (table.edge) {
      MdTableEdge.top || MdTableEdge.rule || MdTableEdge.bottom => true,
      MdTableEdge.header || MdTableEdge.body => false,
    };
    int? column;
    for (var c = 0; c < spans.length; c++) {
      if (x > spans[c].start && x < spans[c].end) column = c;
    }
    var unit = -1;
    for (var u = 0; u < line.text.length; u++) {
      if (line.columns[u] > x) break;
      unit = u;
    }
    return (
      node: line.node,
      row: table.row,
      column: column,
      text: column != null && !across && unit >= 0 && line.sources[unit] >= 0,
      across: across,
    );
  }

  /// The cells chosen of the table that is [node].
  Set<MdCell> _cellsOf(int node) => _cellsNode == node ? _cells : const {};

  /// [some] added to the cells of [node] chosen, or taken from them when
  /// all of it is there.
  Set<MdCell> _toggled(int node, Set<MdCell> some) {
    final cells = _cellsOf(node);
    return cells.containsAll(some) ? cells.difference(some) : cells.union(some);
  }

  /// Chooses [cells] of the table that is [node], and lets the text go.
  void _choose(int node, Set<MdCell> cells) {
    _dragAt = null;
    _anchor = null;
    _edge?.cancel();
    _edge = null;
    setState(() {
      _cells = cells;
      _cellsNode = cells.isEmpty ? null : node;
      _selection = null;
    });
    _tellBusy();
  }

  void _letCellsGo() {
    if (_cells.isEmpty) return;
    setState(() {
      _cells = const {};
      _cellsNode = null;
    });
    _tellBusy();
  }

  /// A press of the primary button in a table: true when it chose cells or
  /// waits to, and starts no text selection.
  bool _pressTable(PointerDownEvent event) {
    final place = _placeAt(event.position);
    if (place == null) {
      _letCellsGo();
      return false;
    }
    final command = primaryHeld();
    final table = _doc.nodes[place.node].table!;
    final column = place.column;
    // The owner's words of 2026-11-11: a corner or a crossing takes the
    // whole table, an upright its row, a line across its column.
    if (column == null || place.across) {
      final some = switch (column) {
        null when place.across => mdAllCells(table),
        null => mdRowCells(table, place.row),
        _ => mdColumnCells(table, column),
      };
      final before = _cellsOf(place.node);
      _choose(place.node, command ? _toggled(place.node, some) : some);
      // A drag from an upright takes the rows it goes over, one from a line
      // across the columns: the owner's word of 2026-11-11, «хочется иметь
      // возможность выделить сразу несколько строк без Cmd - нажать
      // и провести указатель вниз, как сейчас ячейки».
      final lines = place.across
          ? (column == null ? null : Axis.horizontal)
          : Axis.vertical;
      if (lines != null) {
        _press = _Press(event.position, place, command: command, before: before)
          ..cells = true
          ..lines = lines
          ..line = lines == Axis.vertical ? place.row : column;
      }
      return true;
    }
    _press = _Press(
      event.position,
      place,
      command: command,
      before: _cellsOf(place.node),
    );
    if (command) return true;
    // A header cell is a cell as a row's is: its words select as text
    // (TODO.md, the owner's, «сейчас нельзя выделить текст внутри
    // заголовка»), its blank takes it (their words of 2026-11-11, «сделай
    // выделение в ячейке заголовка точно таким же, как в обычной ячейке»);
    // a line across takes the column.
    if (place.text) {
      _letCellsGo();
      return false;
    }
    _choose(place.node, {(row: place.row, column: column)});
    return true;
  }

  /// The selection goes with its words into a new text ([MdGridView.moved]),
  /// and where a drag of it began: what is copied is what was chosen, though
  /// the text above it grew. One whose words are gone is let go.
  void _carrySelection() {
    final length = widget.text.length;
    final moved = widget.moved;
    int at(int source) => moved?.call(source) ?? source;
    if (_anchor case (:final caret, :final on)?) {
      _anchor = (caret: at(caret).clamp(0, length), on: on);
    }
    final selection = _selection;
    if (selection == null) return;
    final now = MdSelection(
      at(selection.base),
      at(selection.extent),
      on: selection.on,
    );
    final gone = now.isEmpty && !selection.isEmpty;
    _selection = gone || now.end > length ? null : now;
    if (_selection == null) _tellBusy();
  }

  void _down(PointerDownEvent event) {
    _pan.stop();
    if (_overAt(event.position)) {
      // What stands over the text takes its own presses, and the keys.
      if (_menu.isOpen) _menu.close();
      return;
    }
    if (widget.chosen == null && !_focus.hasFocus) {
      _focus.requestFocus();
      // A field that had the keys gives them up after this, as the press is
      // outside it, and to the scope, not to the view: neither Command-C
      // nor Command-' did anything to what the press chose.
      scheduleMicrotask(() {
        if (mounted && !_focus.hasFocus) _focus.requestFocus();
      });
    }
    if (event.kind != PointerDeviceKind.mouse) return;
    // The menu goes at a press anywhere else, as the owner said on
    // 2026-11-11, «при нажатии в любом другом месте закрывай меню»: the
    // grid is its anchor, whose presses the menu counts as its own.
    if (_menu.isOpen) _menu.close();
    final picture = _pictureAt(event.position);
    if (event.buttons & kSecondaryButton != 0) {
      if (picture == null) {
        _pressRight(event.position, event.localPosition);
      } else {
        // The menu its caption has.
        _offerRight(
          _linkTo(picture.target),
          event.position,
          event.localPosition,
        );
      }
      return;
    }
    if (event.buttons & kPrimaryButton == 0) return;
    _press = null;
    _commandAt = null;
    _picturePress = null;
    // The scrollbar's press drags or pages the view; the text does not
    // see it, nor counts it a click (task 35, the owner's word of
    // 2026-12-14: «при перемотке за ползунок почему-то начинает за ним
    // выделяться текст»).
    if (_onScrollbar(event.position)) {
      _clickTimer?.cancel();
      _clicks = 0;
      return;
    }
    if (picture != null) {
      _clickTimer?.cancel();
      _clicks = 0;
      _picturePress = (
        at: event.position,
        picture: picture,
        command: primaryHeld(),
      );
      return;
    }
    if (_pressTable(event)) return;
    if (primaryHeld()) _commandAt = event.position;
    final spot = _spotAt(event.position);
    if (spot == null) return;
    final (:caret, :on) = spot;
    final near = _clickAt != null && (_clickAt! - event.position).distance < 4;
    _clicks = _clickTimer?.isActive == true && near ? _clicks + 1 : 1;
    _clickAt = event.position;
    _clickTimer?.cancel();
    _clickTimer = Timer(const Duration(milliseconds: 400), () => _clicks = 0);
    // A third click on the words of a cell takes the cell: TODO.md, the
    // owner's, «думаю, оно должно выделять ячейку».
    final press = _press;
    if (_clicks >= 3 && press != null && !press.command) {
      _press = null;
      final place = press.place;
      _choose(place.node, {(row: place.row, column: place.column!)});
      return;
    }
    final layout = _grid!.mdLayout!;
    _dragAt = event.position;
    // From the last press too, though it selected nothing and its empty
    // selection went as the button came up.
    final from = HardwareKeyboard.instance.isShiftPressed ? _goesOnFrom : null;
    final around = switch (_clicks) {
      1 => null,
      2 => mdWordAt(layout, caret),
      _ => mdNodeAround(layout, caret),
    };
    if (around != null) {
      _anchor = null;
      _select(MdSelection(around.base, around.extent, on: on));
    } else {
      _anchor = from ?? spot;
      _select(mdWholeTables(layout.doc, _between(from ?? spot, spot)));
    }
    _tellBusy();
  }

  /// The nodes of [_doc] that are lines of pictures, and the text they are
  /// of; none without [MdGridView.pictures].
  List<int> _pictured = const [];
  MdDoc? _picturedOf;

  /// The rows of [_pictured] in sight, and the ones less than a view away:
  /// these alone are drawn, so that a file of two hundred screenshots does
  /// not decode them all. By their numbers among the rows and not by their
  /// nodes: words written into the file above them leave them as they are.
  final _picturesSeen = ValueNotifier<MdPictureRange?>(null);
  MdPictureRange? _picturesNear;

  /// Where the pictures of each node shown stand, as [_over] laid them out.
  Map<int, MdPictureBoxes> _boxes = const {};

  void _picturesRead() => setState(() {});

  /// Has [MdGridView.pictures] follow the text's pictures: in the text look,
  /// which alone shows them.
  void _followPictures() {
    final book = widget.pictures;
    if (!identical(_picturedOf, _doc)) {
      _picturedOf = _doc;
      _pictured = [
        for (final (index, node) in _doc.nodes.indexed)
          if (node.pictures.isNotEmpty) index,
      ];
    }
    book?.show({
      if (widget.look == MdLook.text)
        for (final node in _pictured)
          for (final picture in _doc.nodes[node].pictures) picture.address,
    });
    if (_picturesNear != null || _pictured.isEmpty) return;
    // Before the first layout: the ones about the place it opens at.
    final place = widget.place ?? 0;
    final at = _pictured.indexWhere((node) => _doc.nodes[node].end > place);
    final around = at < 0 ? _pictured.length : at;
    _picturesNear = (first: around - 1, last: around + 2);
  }

  var _looksAround = false;

  void _lookAroundAfterFrame() {
    if (_looksAround) return;
    _looksAround = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _looksAround = false;
      if (mounted) _lookAroundNow();
    });
  }

  /// Takes [_picturesSeen] and [_picturesNear] anew.
  void _lookAround() {
    if (_pictured.isEmpty) return;
    // Told by a scroll in the middle of a layout, not before its end.
    afterLayout(() {
      if (mounted) _lookAroundNow();
    });
  }

  void _lookAroundNow() {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null || !grid.hasSize) return;
    if (layout.pictureRows.isEmpty) return;
    final cell = grid.cellSize.height;
    final top = grid.viewTop, height = grid.size.height;

    /// The rows with a line between [from] and [to], points of the text.
    MdPictureRange? between(double from, double to) {
      int? first, last;
      for (final (number, node) in _pictured.indexed) {
        final rows = layout.pictureRows[node];
        if (rows == null || !layout.counted(node)) continue;
        final start = layout.firstLineOf(node) * cell;
        if (start >= to) break;
        if (start + rows.rows * cell <= from) continue;
        first ??= number;
        last = number;
      }
      return first == null ? null : (first: first, last: last!);
    }

    _picturesSeen.value = between(top, top + height);
    final near = between(top - height, top + 2 * height);
    if (near == null || near == _picturesNear) return;
    setState(() => _picturesNear = near);
  }

  /// Lays the pictures read out in a view of [constraints].
  void _placePictures(BoxConstraints constraints, MdGlyphs glyphs) {
    final book = widget.pictures;
    if (book == null || widget.look != MdLook.text) {
      _boxes = const {};
      return;
    }
    final cell = glyphs.cell;
    final columns = math.max(
      1,
      ((constraints.maxWidth - 2 * RenderMdGrid.inset) / cell.width).floor(),
    );
    final height = constraints.hasBoundedHeight
        ? constraints.maxHeight
        : widget.maxHeight ?? MediaQuery.heightOf(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final boxes = <int, MdPictureBoxes>{};
    for (final index in _pictured) {
      final node = _doc.nodes[index];
      final files = [
        for (final picture in node.pictures) book.of(picture.address),
      ];
      if (files.nonNulls.isEmpty) continue;
      boxes[index] = MdPictureBoxes.of(
        files,
        width: math.max(1, columns - mdPrefixOf(node)) * cell.width,
        height: height,
        cell: cell,
        ratio: ratio,
      );
    }
    _boxes = boxes;
  }

  /// The lines [_boxes] take. The captions go when every picture is shown
  /// and none has one.
  Map<int, MdPictureRows> get _pictureRows => {
    for (final MapEntry(key: node, value: boxes) in _boxes.entries)
      node: (
        rows: boxes.rows,
        words:
            boxes.places.contains(null) ||
            _doc.nodes[node].pictures.any((picture) => picture.alt.isNotEmpty),
      ),
  };

  /// The rows of pictures to draw now: those near and one either side.
  List<MdOverItem> _pictureItems(MdGlyphs glyphs) {
    final near = _picturesNear;
    final book = widget.pictures;
    if (near == null || book == null) return const [];
    return [
      for (
        var number = math.max(0, near.first - 1);
        number <= math.min(near.last + 1, _pictured.length - 1);
        number++
      )
        if (_boxes[_pictured[number]] case final boxes?)
          MdOverItem(
            line: _pictured[number],
            spot: MdOverSpot.picture,
            key: ValueKey(('pictures', number)),
            child: MdPictureRow(
              files: [
                for (final picture in _doc.nodes[_pictured[number]].pictures)
                  book.of(picture.address),
              ],
              captions: [
                for (final picture in _doc.nodes[_pictured[number]].pictures)
                  picture.alt,
              ],
              boxes: boxes,
              line: glyphs.cell.height,
              number: number,
              seen: _picturesSeen,
              onSpoiled: (file) => unawaited(book.spoiled(file)),
            ),
          ),
    ];
  }

  /// The picture shown at [global]; null off one.
  MdPicture? _pictureAt(Offset global) {
    final grid = _grid;
    if (grid == null || _boxes.isEmpty) return null;
    final local = grid.globalToLocal(global);
    if (!(Offset.zero & grid.size).contains(local)) return null;
    final node = grid.nodeAt(local);
    final place = node == null ? null : grid.overRect(node, MdOverSpot.picture);
    if (node == null || place == null) return null;
    final index = _boxes[node]?.hit(local - place.topLeft);
    return index == null ? null : _doc.nodes[node].pictures[index];
  }

  /// Where a press on a picture went down, with Command or without, and
  /// that picture: let go there, it opens the picture, or with Command
  /// where its link leads.
  ({Offset at, MdPicture picture, bool command})? _picturePress;

  /// A press on a picture let go at [at].
  void _upOnPicture(Offset at) {
    final press = _picturePress;
    _picturePress = null;
    if (press == null || (at - press.at).distance > kTouchSlop) return;
    final (at: _, :picture, :command) = press;
    _openLink(_linkTo(command ? picture.target : picture.address), press.at);
  }

  /// Whether [global] is on what stands over the text ([MdGridView.over]).
  bool _overAt(Offset global) {
    final layer = _grid?.parent;
    return layer is RenderMdOver && layer.covers(layer.globalToLocal(global));
  }

  /// The grid as [build] makes it, with what stands over it.
  Widget _over(
    ViewportOffset offset,
    MdGlyphs glyphs,
    Widget Function(MdOver? over, Map<int, MdPictureRows> pictures) grid,
  ) {
    final over = widget.over;
    if (over == null && widget.pictures == null) return grid(null, const {});
    // Off the grid's own keys: Space in a comment's field would scroll it.
    final keys = Focus.maybeOf(context, scopeOk: true, createDependency: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final MdOverSpace space = (
          width: RenderMdGrid.textWidthIn(
            constraints.maxWidth,
            _doc,
            glyphs.cell.width,
            diff: widget.diff != null,
            numbered: widget.numbered,
          ),
          line: glyphs.cell.height,
        );
        _placePictures(constraints, glyphs);
        final what = over?.call(context, space) ?? const MdOver();
        Widget offKeys(Widget child) => Focus(
          parentNode: keys,
          canRequestFocus: false,
          skipTraversal: true,
          child: child,
        );
        return MdOverLayer(
          scroll: offset,
          space: space,
          pixelRatio: MediaQuery.devicePixelRatioOf(context),
          over: MdOver(
            rooms: what.rooms,
            picked: what.picked,
            items: [
              for (final item in what.items)
                MdOverItem(
                  line: item.line,
                  spot: item.spot,
                  key: item.key,
                  child: offKeys(item.child),
                ),
              ..._pictureItems(glyphs),
            ],
            pointed: switch (what.pointed) {
              (:final line, :final child) => (
                line: line,
                child: offKeys(child),
              ),
              null => null,
            },
          ),
          grid: grid(what, _pictureRows),
        );
      },
    );
  }

  /// The source line at [global], 0 for the first, for a drag over the
  /// lines: the nearest one when it is above or under them; null with no
  /// line there is.
  int? sourceLineNear(Offset global) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null || layout.lineCount == 0) return null;
    if (layout.look != MdLook.source) return null;
    final y = grid.globalToLocal(global).dy.clamp(0.0, grid.size.height - 1);
    final line = ((y + grid.viewTop) / grid.cellSize.height).floor();
    return layout.sourceLineOf(line.clamp(0, layout.lineCount - 1));
  }

  /// Brings source line [line] and what is kept under it into sight after
  /// this frame, by as little as it takes: a field opened under the view's
  /// last line stands under the edge otherwise. The line itself first when
  /// both do not fit. With [lead], [lead] lines under the top, wherever it
  /// is: a line gone to.
  void showLine(int line, {int? lead}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final grid = _grid;
      final layout = grid?.mdLayout;
      if (!mounted || grid == null || layout == null) return;
      if (line < 0 || line >= _doc.sourceLines.length) return;
      layout.reachSource(_doc.lineStarts[line]);
      final drawn = layout.linesOfSource(line);
      if (drawn == null) return;
      final cell = grid.cellSize.height;
      final top = drawn.first * cell;
      if (lead != null) {
        scrollTo(top - lead * cell);
        return;
      }
      final bottom = (drawn.last + 1 + (layout.rooms[line] ?? 0)) * cell;
      final to = math.min(
        math.max(grid.viewTop, bottom - grid.size.height),
        top,
      );
      if (to != grid.viewTop) scrollTo(to);
    });
    // Asked for with nothing drawn anew, no frame would come.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The source lines the selection takes a character of, both ends taken
  /// in; null with none.
  ({int first, int last})? get selectedLines {
    final selection = _selection;
    if (selection == null || selection.isEmpty) return null;
    return (
      first: _doc.lineOf(selection.start),
      last: _doc.lineOf(math.max(selection.start, selection.end - 1)),
    );
  }

  int? _lineTold;

  /// Tells [MdGridView.onLine] the line under [_hoverAt] when it changed.
  void _tellLine() {
    if (widget.onLine == null) return;
    final grid = _grid;
    final at = _hoverAt;
    final line = grid == null || at == null
        ? null
        : grid.sourceLineAt(grid.globalToLocal(at));
    if (line == _lineTold) return;
    _lineTold = line;
    widget.onLine!(line);
  }

  /// Whether a press at [global] is the scrollbar's, not the text's: for one
  /// around the view that takes presses on its words.
  bool onScrollbar(Offset global) => _onScrollbar(global);

  /// Whether [global] is on the scrollbar the scroll behavior stands at the
  /// view's side, by the rule its own box keeps presses from the text with
  /// ([ScrollbarPainter.hitTest]: the track, the thumb on it, while the
  /// bar shows). The presses come to [_down] past the gesture arena, round
  /// the whole [Scrollable], the bar's too; asked of the bar itself, the
  /// answer goes with its theme's thickness and margins, and with its
  /// fading out, when it takes no presses either.
  bool _onScrollbar(Offset global) {
    if (!widget.scrollbar) return false;
    final top = context.findRenderObject();
    // The bar's box stands over the grid, under this view's own.
    for (
      RenderObject? box = _grid;
      box != null && box != top;
      box = box.parent
    ) {
      if (box is! RenderCustomPaint) continue;
      final painter = box.foregroundPainter;
      if (painter is! ScrollbarPainter) continue;
      return painter.hitTest(box.globalToLocal(global)) ?? false;
    }
    return false;
  }

  /// A press in a table moved: into another cell it chooses the rectangle
  /// between them; true when it did, or chose before, or when a selection
  /// of words went onto its table's frame, which selects no more of them.
  bool _moveInTable(PointerMoveEvent event) {
    final press = _press;
    if (press == null) return false;
    if ((event.position - press.at).distance > kTouchSlop) press.moved = true;
    if (press.lines case final lines?) {
      _moveLines(press, lines, event.position);
      return true;
    }
    final place = _placeAt(event.position);
    if (place == null || place.node != press.place.node) return press.cells;
    final column = place.column;
    if (column == null || place.across) return press.cells || press.place.text;
    final from = (row: press.place.row, column: press.place.column!);
    final to = (row: place.row, column: column);
    if (!press.cells && to == from) return false;
    if (press.to == to) return true;
    press
      ..cells = true
      ..to = to;
    final rectangle = mdRectangle(from, to);
    _choose(
      place.node,
      press.command ? press.before.union(rectangle) : rectangle,
    );
    return true;
  }

  /// A press on the frame moved: the rows, or the columns, from where it
  /// went down to the one under [global].
  void _moveLines(_Press press, Axis lines, Offset global) {
    final node = press.place.node;
    final to = _lineOfTable(global, node, lines);
    if (to == null || to == press.line) return;
    press.line = to;
    final from = lines == Axis.vertical ? press.place.row : press.place.column!;
    final table = _doc.nodes[node].table!;
    final some = {
      for (var i = math.min(from, to); i <= math.max(from, to); i++)
        ...(lines == Axis.vertical
            ? mdRowCells(table, i)
            : mdColumnCells(table, i)),
    };
    _choose(node, press.command ? press.before.union(some) : some);
  }

  /// The row of the table that is [node] under [global], whatever the
  /// column, or its column whatever the row ([lines]); null off it, and on
  /// a line across or an upright, which part rows or columns.
  int? _lineOfTable(Offset global, int node, Axis lines) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null) return null;
    final local = grid.globalToLocal(global);
    final index = grid.lineAt(local);
    if (index == null) return null;
    final line = layout.line(index);
    final table = line.table;
    if (line.node != node || table == null) return null;
    if (lines == Axis.vertical) {
      return switch (table.edge) {
        MdTableEdge.header || MdTableEdge.body => table.row,
        _ => null,
      };
    }
    // Over the line numbers, the column shown first: not one that went
    // sideways under them.
    final x =
        ((math.max(local.dx, grid.left) - grid.left + grid.sidewaysOf(node)) /
                grid.cellSize.width)
            .floor();
    for (var c = 0; c < table.columns.length; c++) {
      final span = table.columns[c];
      if (x > span.start && x < span.end) return c;
    }
    return null;
  }

  void _move(PointerMoveEvent event) {
    if (_moveInTable(event)) return;
    if (_dragAt == null || _clicks > 1) return;
    _dragAt = event.position;
    _extend();
    final grid = _grid;
    if (grid == null) return;
    final y = grid.globalToLocal(event.position).dy;
    final past = y < 0 || y > grid.size.height;
    if (past && _edge == null) {
      _edge = Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _scrollAtEdge(),
      );
    } else if (!past) {
      _edge?.cancel();
      _edge = null;
    }
  }

  /// A Command-press in a table let go where it went down: on a link it
  /// opens it, elsewhere in a cell adds or takes the cell. Where
  /// [MdGridView.commandTaken] takes it, neither.
  void _upInTable() {
    final press = _press;
    _press = null;
    if (press == null || press.cells || press.moved || !press.command) return;
    if (widget.commandTaken?.call(press.at) ?? false) return;
    final place = press.place;
    final cell = (row: place.row, column: place.column!);
    void take() => _choose(place.node, _toggled(place.node, {cell}));
    if (place.text && _openAt(press.at, inCell: true, orElse: take)) return;
    take();
  }

  void _cancel(PointerCancelEvent event) {
    _press = null;
    _commandAt = null;
    _picturePress = null;
    _up(event);
  }

  /// The session's folder, which bare paths are read from.
  String? get _session => widget.folder ?? widget.fileFolder;

  /// Where a path a line names is read from: the folders of
  /// [MdGridView.taskFolders], then the session's ([TaskFiles]), the rule
  /// the page's header and the console's terminal read by too (task 226).
  TaskFiles get _taskFiles => TaskFiles(
    widget.links,
    session: _session,
    tasks: widget.taskFolders,
    pending: widget.taskFoldersPending,
  );

  /// The folder [text] is read from ([TaskFiles.folderOf]).
  String? _folderOf(String text) => _taskFiles.folderOf(text);

  /// The words of the code span that covers [index] of [line] when they
  /// name something inside one of [MdGridView.taskFolders]: a file
  /// `put_file` laid in a task may have a name with no extension, as
  /// `REVIEWREADME`, which no pattern takes for a path (codex's review of
  /// task 86, finding 2).
  String? _taskCodeAt(String line, int index) {
    final code = codeSpanAt(line, index);
    return code != null && _inTaskFolder(code) ? code : null;
  }

  /// Whether [code], the words of a code span, name something inside one
  /// of [MdGridView.taskFolders] ([_taskCodeAt], [TaskFiles.inTaskFolder]).
  bool _inTaskFolder(String code) => _taskFiles.inTaskFolder(code);

  /// The words of the code span under [global] that are no link
  /// ([_linkAt]) while [MdGridView.taskFolders] still waits for folders
  /// ([MdGridView.taskFoldersPending]), with what it waits for: one of
  /// them may hold a file of that name with no extension ([_taskCodeAt]),
  /// which no pattern takes for a path, and the press waits for them
  /// before it reads the words again (the third review of task 182). Null
  /// off a code span, on a link's address, or when nothing is coming.
  ({String name, Future<void> pending})? _codeComingAt(Offset global) {
    final (line, unit) = _unitAt(global) ?? (null, -1);
    if (line == null || line.sources[unit] < 0) return null;
    final source = line.sources[unit];
    if (!_doc.linksAt(source) || _targetAt(line.node, source) != null) {
      return null;
    }
    final row = _sourceLineOf(source);
    final code = codeSpanAt(
      _doc.sourceLines[row],
      source - _doc.lineStarts[row],
    );
    if (code == null) return null;
    final pending = widget.taskFoldersPending?.call();
    return pending == null ? null : (name: code, pending: pending);
  }

  /// What a press at [global] waits for before it reads [link], what
  /// [_linkAt] found there: the folders still coming a name may be read
  /// from ([_foldersPendingFor]), or, with no link there, those that may
  /// make the code span under it one ([_codeComingAt]); null when it reads
  /// it at once.
  ({String name, Future<void> pending})? _awaitedAt(
    Offset global,
    ({String text, bool anchor, bool own})? link,
  ) {
    if (link == null) return _codeComingAt(global);
    if (link.anchor || link.own) return null;
    final pending = _foldersPendingFor(link.text);
    return pending == null ? null : (name: link.text, pending: pending);
  }

  /// [link], what a press found, or, when it found none, the code span
  /// [name] once it names something inside a task's folder
  /// ([_inTaskFolder]), after the folders [_awaitedAt] waited for.
  ({String text, bool anchor, bool own})? _awaitedLink(
    ({String text, bool anchor, bool own})? link,
    String name,
  ) =>
      link ??
      (_inTaskFolder(name) ? (text: name, anchor: false, own: false) : null);

  /// The right button went down at [global], [local] in the view: the
  /// menu of what a link there names ([_offerRight]). One whose name the
  /// tasks' folders still coming may hold is offered once they are told,
  /// [taskFoldersWaitLimit] at most, as a Command-click waits for them
  /// ([_awaitedAt]): before, the menu left out a task's snapshot not yet
  /// told, and offered the session's file of the name, or no menu for a
  /// name with no extension (the third review of task 182).
  void _pressRight(Offset global, Offset local) {
    final link = _linkAt(global);
    if (_awaitedAt(global, link) case (:final name, :final pending)) {
      final above = _textAbove(global);
      if (_seeker.after(
        pending,
        name: name,
        position: global,
        limit: taskFoldersWaitLimit,
        open: false,
        then: ({required scrolled}) {
          if (!mounted) return;
          if (scrolled) {
            widget.links.journal('right click: no menu: the page scrolled');
            return;
          }
          _offerRight(_awaitedLink(link, name), global, local, above: above);
        },
      )) {
        return;
      }
      widget.links.journal('right click: no menu to wait in');
    }
    _offerRight(link, global, local);
  }

  /// Opens the right button's menu at [local], its «Quote» as the field
  /// takes one now ([MdGridView.quoteTo]): what is written there changes
  /// with no word to the page.
  void _openMenu(Offset local) {
    setState(() => _quotePlace = widget.quoteTo?.call());
    _menu.open(position: local);
  }

  /// See [_openMenu].
  QuotePlace? _quotePlace;

  /// Opens at [local] the right button's menu for [link], what a press at
  /// [global] found: the file of each task a name alone is in
  /// ([_filesInTasks]), the one file it names ([_folderOf]), what a search
  /// of the project finds for it, those in a folder [above] names first,
  /// or else the selection's items; no menu with none of them.
  void _offerRight(
    ({String text, bool anchor, bool own})? link,
    Offset global,
    Offset local, {
    String? above,
  }) {
    final inTasks = link == null ? null : _filesInTasks(link);
    if (inTasks != null) {
      setState(() {
        _file = null;
        _inTasks = inTasks;
      });
      _openMenu(local);
      return;
    }
    final file = link == null || link.anchor || link.own
        ? null
        : widget.links.fileAt(link.text, folder: _folderOf(link.text));
    // A file's name without its folders is looked for in its project.
    if (file == null &&
        link != null &&
        !link.anchor &&
        !link.own &&
        _seeker.offer(
          link.text,
          global,
          folder: _folderOf(link.text),
          above: above ?? _textAbove(global),
          // A search that found nothing: the selection's items, as with no
          // name under the press (the review of task 310, round 1,
          // finding 1).
          orElse: () {
            if (!mounted || !_chosen) return;
            setState(() {
              _file = null;
              _inTasks = null;
            });
            _openMenu(local);
          },
        )) {
      return;
    }
    // With nothing chosen there is nothing to copy: «если ничего
    // не выделено, не показывай меню и пункты копирования».
    if (file == null && !_chosen) return;
    setState(() {
      _file = file;
      _inTasks = null;
    });
    _openMenu(local);
  }

  /// The file of [link] in each task it is in, for the right button's
  /// menu, when it is a name alone two or more tasks have, as a
  /// Command-click offers them ([_openAt]); null otherwise, and the menu
  /// offers the one file [_folderOf] reads it from
  /// ([TaskFiles.filesInTasks]).
  List<ConsoleLabelledFile>? _filesInTasks(
    ({String text, bool anchor, bool own}) link,
  ) => link.anchor || link.own
      ? null
      : _taskFiles.filesInTasks(link.text, press: 'right click');

  /// Opens what is under [global]: a link, or a path its source line names.
  /// [inCell], only a path that names something: else the press takes the
  /// cell. True when it opened something, or beeped for it, or waits for
  /// the tasks' folders still coming ([_awaitedAt]); [orElse] is done
  /// when what it waited for names nothing, on the page as it was, the
  /// press's taking the cell.
  bool _openAt(Offset global, {bool inCell = false, void Function()? orElse}) =>
      _openLink(_linkAt(global, inCell: inCell), global, orElse: orElse);

  /// Opens [link], what a press at [global] found, as [_openAt] says.
  bool _openLink(
    ({String text, bool anchor, bool own})? link,
    Offset global, {
    void Function()? orElse,
  }) {
    if (link != null && link.own) {
      widget.onAddress?.call(link.text);
    } else if (link != null && link.anchor) {
      _scrollToAnchor(link.text.toLowerCase());
    } else if (_awaitedAt(global, link) case (:final name, :final pending)) {
      final above = _textAbove(global);
      final doc = _doc;
      if (!_seeker.after(
        pending,
        name: name,
        position: global,
        limit: taskFoldersWaitLimit,
        then: ({required scrolled}) {
          if (!mounted) return;
          if (_awaitedLink(link, name) case final link?) {
            _openNamed(link.text, global, above: above, scrolled: scrolled);
          } else if (orElse != null && identical(_doc, doc)) {
            orElse();
          } else {
            widget.links.journal('cmd-click: no link');
          }
        },
      )) {
        widget.links.journal('cmd-click: a link, no menu to follow it');
      }
    } else if (link != null) {
      _openNamed(link.text, global, above: _textAbove(global));
    } else {
      return false;
    }
    return true;
  }

  /// Opens [text], a path a line names, as a Command-click at [global]
  /// does ([TaskFiles.openNamed]). [above], the text before it
  /// ([_textAbove]). [scrolled], the page scrolled under the press while
  /// the tasks' folders were awaited.
  void _openNamed(
    String text,
    Offset global, {
    required String above,
    bool scrolled = false,
  }) => _taskFiles.openNamed(
    _seeker,
    text,
    global,
    above: above,
    scrolled: scrolled,
  );

  /// What [_openNamed] waits for before it reads [text]
  /// ([TaskFiles.pendingFor]).
  Future<void>? _foldersPendingFor(String text) => _taskFiles.pendingFor(text);

  /// The page's text before what is under [global], a stretch of it back:
  /// where a conversation named the folder of a file it names after by its
  /// name alone ([consoleFilesNamedAbove]).
  String _textAbove(Offset global) {
    final (line, unit) = _unitAt(global) ?? (null, -1);
    if (line == null) return '';
    final source = line.sources[unit];
    if (source < 0) return '';
    final text = _doc.text;
    final end = source.clamp(0, text.length);
    return text.substring(math.max(0, end - _aboveReach), end);
  }

  /// How far back [_textAbove] reads: a long answer and the prompts before
  /// it, not the whole of a day's conversation.
  static const _aboveReach = 16 * 1024;

  /// The drawn line under [global] and its unit there; null off the text,
  /// and on the line numbers' column, which text scrolled sideways goes
  /// under.
  (MdScreenLine, int)? _unitAt(Offset global) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null || layout == null) return null;
    final local = grid.globalToLocal(global);
    if (local.dx < grid.left) return null;
    final index = grid.lineAt(local);
    if (index == null) return null;
    final line = layout.line(index);
    final x =
        ((local.dx - grid.left + grid.sidewaysOf(line.node)) /
                grid.cellSize.width)
            .floor();
    if (x < 0 || x >= line.width) return null;
    var unit = -1;
    for (var u = 0; u < line.text.length; u++) {
      if (line.columns[u] > x) break;
      unit = u;
    }
    return unit < 0 ? null : (line, unit);
  }

  /// Command went down or up: the link under the mouse is pointed or not.
  bool _keyChanged(KeyEvent event) {
    _point();
    return false;
  }

  void _hover(PointerEvent event) {
    _hoverAt = event.position;
    _point();
    _tellLine();
  }

  void _leave(PointerExitEvent event) {
    _hoverAt = null;
    _point();
    _tellLine();
  }

  /// Takes [_pointed] anew, the link under [_hoverAt], and [_command].
  void _point() {
    final at = _hoverAt;
    final pointed = at == null ? null : _linkRangeAt(at);
    final onPicture = at != null && _pictureAt(at) != null;
    final command = primaryHeld();
    if (!mounted ||
        pointed == _pointed && command == _command && onPicture == _onPicture) {
      return;
    }
    setState(() {
      _pointed = pointed;
      _command = command;
      _onPicture = onPicture;
    });
  }

  /// The source range of the link whose words are under [global]: its own
  /// wrap, `[`…`)`, `<`…`>`, or the address written bare; null off a link.
  MdRange? _linkRangeAt(Offset global) {
    final (line, unit) = _unitAt(global) ?? (null, -1);
    if (line == null || line.inks[unit] & MdInk.link == 0) return null;
    final source = line.sources[unit];
    if (source < 0) return null;
    final text = _doc.text;
    for (final run in _runsAt(line.node, source)) {
      if (run.target == null || !run.sources.contains(source)) continue;
      for (final wrap in run.wraps) {
        if (const {'[', '!', '<'}.contains(text[wrap.start])) return wrap;
      }
      return (start: run.sources.first, end: run.sources.last + 1);
    }
    return null;
  }

  /// What is under [global] for [_openAt]: the slug of a `#section` link
  /// ([anchor]), or what [ConsoleLinks.open] is given, a link's relative
  /// path made whole from the file's folder, or as written on a page of no
  /// file. [inCell], only a path that
  /// names something. In a frame without links ([MdFrame.links]), a task's
  /// number alone.
  ({String text, bool anchor, bool own})? _linkAt(
    Offset global, {
    bool inCell = false,
  }) {
    final (line, unit) = _unitAt(global) ?? (null, -1);
    if (line == null || line.sources[unit] < 0) return null;
    final source = line.sources[unit];
    if (!_doc.linksAt(source)) {
      final number = _numberAt(line.node, source);
      return number == null ? null : _linkTo(number);
    }
    // The source look draws a link's marks too, `[`, `](`, the address and
    // `)`, without the link's ink: every one of them opens it.
    if (_targetAt(line.node, source) case final target?) return _linkTo(target);
    final row = _sourceLineOf(source);
    final words = _doc.sourceLines[row];
    final index = source - _doc.lineStarts[row];
    final text =
        _taskCodeAt(words, index) ??
        lineLinkAt(widget.links, words, index, folder: _session);
    if (text == null) return null;
    if (inCell) {
      final folder = _folderOf(text);
      if (widget.links.target(text, folder: folder) == null &&
          !widget.links.searchable(text, folder: folder)) {
        return null;
      }
    }
    return (text: text, anchor: false, own: false);
  }

  /// The address of the task's number or the routine's key [MdNumberLinks]
  /// made a link at [source], in [node]; null off one.
  String? _numberAt(int node, int source) => _runsAt(node, source)
      .where((run) => run.number && run.sources.contains(source))
      .firstOrNull
      ?.target;

  /// Whether a Command-click at [global], a point on the screen, opens a
  /// task or a routine by its number: the page's holder then leaves the
  /// click to the grid.
  bool numberAt(Offset global) {
    final (line, unit) = _unitAt(global) ?? (null, -1);
    if (line == null || line.sources[unit] < 0) return false;
    return _numberAt(line.node, line.sources[unit]) != null;
  }

  /// The link whose address is [target], as [_linkAt] gives it.
  ({String text, bool anchor, bool own}) _linkTo(String target) {
    if (target.startsWith('#')) {
      return (text: target.substring(1), anchor: true, own: false);
    }
    if (widget.ownsAddress?.call(target) ?? false) {
      return (text: target, anchor: false, own: true);
    }
    // A file's link is its own folder's. A session's page has no file:
    // its link's address is a bare path, read as the console reads one,
    // from the main checkout of a worktree and from the folders of its
    // tasks too ([_folderOf]).
    final base = widget.fileFolder;
    return (
      text: base == null ? target : mdLinkPath(target, folder: base),
      anchor: false,
      own: false,
    );
  }

  /// The source line [source] is in.
  int _sourceLineOf(int source) {
    final starts = _doc.lineStarts;
    var low = 0, high = starts.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (starts[middle] <= source) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The runs of [node] around [source]: a table's, of the cell holding
  /// it; none outside every cell.
  List<MdRun> _runsAt(int node, int source) {
    if (_doc.nodes[node].kind != MdNodeKind.table) return mdRuns(_doc, node);
    final row = _sourceLineOf(source);
    final text = _doc.sourceLines[row];
    final start = _doc.lineStarts[row];
    final at = source - start;
    final range = mdCellRanges(text)
        .where((range) => range.start <= at && at < range.end)
        .firstOrNull;
    if (range == null) return const [];
    return mdInlineRuns(
      text.substring(range.start, range.end),
      [for (var i = range.start; i < range.end; i++) start + i],
      references: _doc.references,
      numbers: _doc.numbers,
      pictures: _doc.pictures,
    );
  }

  /// The address of the link whose text or marks hold [source], in [node].
  /// In the source look a picture's own marks, `![…](a.png)`, lead to it
  /// even in a link, whose address stands there by itself; the text look
  /// has its caption alone, which leads where the link does (task 517).
  String? _targetAt(int node, int source) {
    final runs = _runsAt(node, source);
    final written = widget.look != MdLook.text;
    for (final run in runs) {
      if (run.target == null) continue;
      if (run.sources.contains(source)) {
        return written ? run.picture ?? run.target : run.target;
      }
    }
    // A mark of a link: inside the link's own wrap, the one that opens with
    // `[`, `![` or `<`; an emphasis around the link does not open it. The
    // innermost: a link's wrap is on each run in it, and a picture in it may
    // be of a later one.
    final text = _doc.text;
    MdRange? inner;
    String? target;
    for (final run in runs) {
      if (run.target == null) continue;
      for (final wrap in run.wraps) {
        if (source < wrap.start || source >= wrap.end) continue;
        if (!const {'[', '!', '<'}.contains(text[wrap.start])) continue;
        if (inner != null && wrap.start <= inner.start) continue;
        inner = wrap;
        target = text[wrap.start] == '!' ? run.picture : run.target;
      }
    }
    return target;
  }

  /// Scrolls the heading whose anchor is [slug] to the top, or as near as
  /// the end lets it.
  void _scrollToAnchor(String slug) {
    final layout = _grid?.mdLayout;
    if (layout == null || !_scroll.hasClients) return;
    final n = mdHeadingNode(_doc, slug);
    if (n == null) return;
    // Counted up to the heading first, the lines in sight moved down.
    scrollTo(layout.firstLineOf(n) * _grid!.cellSize.height);
  }

  void _up(PointerEvent event) {
    if (event is PointerUpEvent) {
      _upOnPicture(event.position);
      _upInTable();
      final at = _commandAt;
      _commandAt = null;
      if (at != null &&
          (event.position - at).distance <= kTouchSlop &&
          !(widget.commandTaken?.call(at) ?? false) &&
          !_openAt(at)) {
        widget.links.journal('cmd-click: no link');
      }
    }
    if (_dragAt == null) return;
    _dragAt = null;
    _edge?.cancel();
    _edge = null;
    final selection = _selection;
    if (selection != null && selection.isEmpty) {
      setState(() => _selection = null);
    }
    _tellBusy();
  }

  /// The selection taken to where the drag is.
  void _extend() {
    final at = _dragAt;
    final from = _goesOnFrom;
    if (at == null || _selection == null || from == null) return;
    final spot = _spotAt(at);
    final layout = _grid?.mdLayout;
    if (spot == null || layout == null) return;
    _select(mdWholeTables(layout.doc, _between(from, spot)));
  }

  /// A drag past the view's top or bottom scrolls it, the faster the
  /// farther past it is, and takes the selection along. After the idea of
  /// `selection_autoscroll.dart` of the flutter_md package (MIT).
  void _scrollAtEdge() {
    final grid = _grid;
    final at = _dragAt;
    if (grid == null || at == null || !_scroll.hasClients) return;
    final y = grid.globalToLocal(at).dy;
    final depth = y < 0 ? y : y - grid.size.height;
    if (depth == 0) return;
    final speed = (depth.abs() / 2).clamp(2.0, 40.0) * depth.sign;
    scrollTo(grid.viewTop + speed);
    _extend();
  }

  /// The table whose cells are chosen; null with none.
  MdTable? get _cellsTable {
    final node = _cellsNode;
    return _cells.isEmpty || node == null ? null : _doc.nodes[node].table;
  }

  void _copy({required bool markdown}) {
    if (_cellsTable case final table?) {
      final text = markdown || widget.look == MdLook.source
          ? mdCopyTable(table, _cells)
          : mdCopyFramed(
              table,
              _cells,
              text: (cell) => mdPlain(
                cell,
                references: _doc.references,
                pictures: _doc.pictures,
              ),
            );
      unawaited(Clipboard.setData(ClipboardData(text: text)));
      return;
    }
    final selection = _selection;
    final layout = _grid?.mdLayout;
    if (selection == null || selection.isEmpty || layout == null) return;
    final text = markdown
        ? mdCopyMarkdown(layout, selection)
        : mdCopyShown(layout, selection);
    unawaited(Clipboard.setData(ClipboardData(text: text)));
  }

  /// What is chosen goes as a quote where [MdGridView.quoteTo] says, and is
  /// chosen no more: so the quote is seen taken.
  void _quote() {
    final take = widget.quoteTo?.call()?.take;
    final layout = _grid?.mdLayout;
    if (take == null || !_chosen || layout == null) return;
    final quote = switch (_cellsTable) {
      final table? => mdQuote(mdCopyTable(table, _cells)),
      null => mdQuoted(layout, _selection!),
    };
    if (quote.isEmpty) return;
    _letChosenGo();
    take(quote);
  }

  /// The key whose press quoted, down still: its repeats and its release go
  /// no further, though nothing is chosen any more.
  PhysicalKeyboardKey? _quoteTaken;

  /// [MdGridChosen.quoteOn], and the view's own key.
  KeyEventResult? _quoteOn(KeyEvent event) {
    if (!mounted) return null;
    if (event.physicalKey == _quoteTaken && event is! KeyDownEvent) {
      if (event is KeyUpEvent) _quoteTaken = null;
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent ||
        !isQuoteKey(event) ||
        !_chosen ||
        widget.quoteTo?.call() == null) {
      return null;
    }
    _quoteTaken = event.physicalKey;
    act(
      const Act(OwnerAction.quotePress, by: ActBy.key, what: ActOf.selection),
    );
    _quote();
    return KeyEventResult.handled;
  }

  /// Cmd-Shift-C: the words of the cells chosen alone.
  void _copyContent() {
    final table = _cellsTable;
    if (table == null) return;
    final text = mdCopyContent(table, _cells);
    unawaited(Clipboard.setData(ClipboardData(text: text)));
  }

  /// Cmd-A: the whole text, as the file's view took it before the grid,
  /// its messages with their marks and its quotes with their bars.
  void _selectAll() {
    if (_cells.isNotEmpty) _letCellsGo();
    _anchor = null;
    _select(MdSelection(0, widget.text.length, on: MdStart.marks));
  }

  void _escape() {
    // A menu open over the page goes first: the keys are the page's while
    // it is open, and Escape let the selection go under it (proposal 86/4
    // of task 86's review).
    if (_dismissMenus()) return;
    if (_finding) {
      act(MdFindBar.closedByKey);
      _closeFind();
      return;
    }
    if (_cells.isNotEmpty) {
      _letCellsGo();
      return;
    }
    if (_selection != null) {
      _anchor = null;
      _select(null);
      return;
    }
    widget.onDismiss?.call();
  }

  /// Scrolls by [by] — a step of [_step], or a page when null — or to
  /// either end with [end], down when [down].
  void _scrollBy({required bool down, double? by, bool end = false}) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final step = by ?? position.viewportDimension - _step;
    // End in a text counted down, a file's, finds its end first: the end
    // of the lines counted is not the text's. A text counted from its end,
    // as a conversation, has its end, and its older frames stay waiting
    // (the review of task 302's design).
    final layout = _grid?.mdLayout;
    if (end && down && layout != null && layout.countsDown) layout.countAll();
    // In the lines the layout has now, the lines counted above since the
    // last layout too: Home goes to the top there is, not the first line
    // counted before; End, past the lines counted below.
    final risen = _grid?.risenBy ?? 0;
    final grown = _grid?.grownBy ?? 0;
    final top = _grid?.viewTop ?? position.pixels;
    scrollTo(
      end
          ? (down ? _textEnd + risen + grown : position.minScrollExtent)
          : top + (down ? step : -step),
    );
  }

  /// A step of ↑ and ↓: a few lines, as a browser's.
  static const _step = 40.0;

  /// A wheel turned sideways, or with Shift, over a sideways node scrolls
  /// that node alone.
  void _signal(PointerSignalEvent event) {
    // A wheel, or fingers put on the trackpad to stop what coasts.
    _pan.stop();
    if (event is! PointerScrollEvent) return;
    var by = event.scrollDelta.dx;
    if (by == 0 && HardwareKeyboard.instance.isShiftPressed) {
      by = event.scrollDelta.dy;
    }
    if (by == 0) return;
    final node = _sidewaysAt(event.position);
    if (node == null) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => _slide(node, by),
    );
  }

  void _panStart(PointerPanZoomStartEvent event) => _pan.start(
    event,
    _sidewaysAt(event.position),
    behavior: ScrollConfiguration.of(context),
    context: context,
  );

  int? _sidewaysAt(Offset global) {
    final grid = _grid;
    if (grid == null) return null;
    final node = grid.nodeAt(grid.globalToLocal(global));
    final layout = grid.mdLayout;
    if (node == null || layout == null || !layout.sideways(node)) return null;
    return layout.sidewaysKey(node);
  }

  void _slide(int node, double by) {
    if (_placeOf(node) case final at?) _slideTo(node, at + by);
  }

  /// How far [node], a [MdLayout.sidewaysKey], can be scrolled; null for
  /// one not sideways, or not counted yet, which is not counted for it.
  double? _mostOf(int node) {
    final grid = _grid;
    final layout = grid?.mdLayout;
    if (grid == null ||
        layout == null ||
        !layout.counted(node) ||
        !layout.sideways(node)) {
      return null;
    }
    return math.max(0, grid.widthOf(node) - grid.textWidth);
  }

  /// How far [node] is scrolled, by what it was told and not by what is
  /// drawn: of two steps between two frames the second is counted from the
  /// first.
  double? _placeOf(int node) => switch (_mostOf(node)) {
    final most? => (_sideways[node] ?? 0).clamp(0, most),
    null => null,
  };

  /// Scrolls [node] [to], no further than its ends; whether it stands there.
  bool _slideTo(int node, double to) {
    final most = _mostOf(node);
    if (most == null) return false;
    final place = to.clamp(0.0, most);
    if (place != _placeOf(node)) {
      setState(() => _sideways = {..._sideways, node: place});
      // The words under a menu slid away from it as a scroll takes them (the
      // fourth review of task 86, finding 2).
      _movedUnderMenus();
    }
    return place == to;
  }

  /// Takes the sideways scrolls from the text [was] to the same nodes of the
  /// new one: those of their kind that begin with the same line where it
  /// went, a table with its header. A table written on, or one with an entry
  /// come over it, stays where its reader has it; let go at every new text,
  /// it went back to its start while it was read (task 445).
  void _carrySideways(MdDoc was, {required bool moved}) {
    int? now(int node) {
      if (node >= was.nodes.length) return null;
      final old = was.nodes[node];
      final start = moved ? widget.moved?.call(old.start) : null;
      final found = _doc.nodeFrom(start ?? old.start);
      if (found == null) return null;
      final same = _doc.nodes[found];
      return same.kind == old.kind &&
              _doc.sourceLines[same.firstLine] == was.sourceLines[old.firstLine]
          ? found
          : null;
    }

    _sideways = {
      for (final MapEntry(key: node, value: by) in _sideways.entries)
        ?now(node): by,
    };
    _pan.carry(now);
  }

  /// The keys of the view. Under the menu's anchor: it takes Esc for
  /// itself, open or not.
  Widget _keysOver(Widget child) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
          _scrollBy(down: true, by: _step),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
          _scrollBy(down: false, by: _step),
      const SingleActivator(LogicalKeyboardKey.pageDown): () =>
          _scrollBy(down: true),
      const SingleActivator(LogicalKeyboardKey.pageUp): () =>
          _scrollBy(down: false),
      const SingleActivator(LogicalKeyboardKey.space): () =>
          _scrollBy(down: true),
      const SingleActivator(LogicalKeyboardKey.space, shift: true): () =>
          _scrollBy(down: false),
      const SingleActivator(LogicalKeyboardKey.end): () =>
          _scrollBy(down: true, end: true),
      const SingleActivator(LogicalKeyboardKey.home): () =>
          _scrollBy(down: false, end: true),
      primaryActivator(LogicalKeyboardKey.arrowDown): () =>
          _scrollBy(down: true, end: true),
      primaryActivator(LogicalKeyboardKey.arrowUp): () =>
          _scrollBy(down: false, end: true),
      primaryActivator(LogicalKeyboardKey.keyC): () => _copy(markdown: false),
      primaryActivator(LogicalKeyboardKey.keyC, alt: true): () =>
          _copy(markdown: true),
      primaryActivator(LogicalKeyboardKey.keyC, shift: true): _copyContent,
      primaryActivator(LogicalKeyboardKey.keyA): _selectAll,
      const SingleActivator(LogicalKeyboardKey.escape): _escape,
      if (widget.findable) ...{
        primaryActivator(LogicalKeyboardKey.keyF): () {
          act(const Act(OwnerAction.searchToggle, by: ActBy.key, on: true));
          _openFind();
        },
        primaryActivator(LogicalKeyboardKey.keyG): () {
          act(MdFindBar.steppedByKey(forward: true));
          _findStep(forward: true);
        },
        primaryActivator(LogicalKeyboardKey.keyG, shift: true): () {
          act(MdFindBar.steppedByKey(forward: false));
          _findStep(forward: false);
        },
      },
    },
    child: Actions(
      // «Edit» in the menu bar: what ⌘C, ⌘A, ⌘F, ⌘G and ⇧⌘G do here.
      actions: {
        if (widget.chosen == null) ...{
          MenuCopyIntent: CallbackAction<MenuCopyIntent>(
            onInvoke: (_) {
              if (_chosen) _copy(markdown: false);
              return _chosen;
            },
          ),
          MenuSelectAllIntent: CallbackAction<MenuSelectAllIntent>(
            onInvoke: (_) {
              _selectAll();
              return true;
            },
          ),
        },
        if (widget.findable) ...{
          MenuFindIntent: CallbackAction<MenuFindIntent>(
            onInvoke: (_) => _openFind(),
          ),
          MenuFindStepIntent: CallbackAction<MenuFindStepIntent>(
            onInvoke: (step) => _findStep(forward: step.forward),
          ),
        },
      },
      child: Focus(
        focusNode: _focus,
        autofocus: widget.autofocus && widget.chosen == null,
        canRequestFocus: widget.chosen == null,
        onKeyEvent: (_, event) =>
            (widget.chosen == null ? _quoteOn(event) : null) ??
            KeyEventResult.ignored,
        child: child,
      ),
    ),
  );

  /// Whether cells or text are chosen, which the menu copies.
  bool get _chosen => _cells.isNotEmpty || !(_selection?.isEmpty ?? true);

  /// The right button's menu: the file or folder a link names, as in a
  /// console ([consoleFileMenuItems]), then the selection copied either
  /// way, chosen cells three ways.
  Widget _menuOver(BuildContext context, Widget child) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final item = panelMenuItemStyle(theme);
    final cells = _cells.isNotEmpty;
    final some = _chosen;
    final file = _file;
    final inTasks = _inTasks;
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      onOpen: () {
        _menuOpen = true;
        _tellBusy();
      },
      onClose: () {
        _menuOpen = false;
        _tellBusy();
      },
      menuChildren: WindowSized.all([
        for (final item in [
          if (inTasks != null) ...[
            ...consoleLabelledFileMenus(
              context,
              widget.links,
              inTasks,
              wrap: (entry) =>
                  TapRegion(groupId: widget.tapGroup, child: entry),
            ),
            if (some) panelMenuDivider(theme),
          ],
          if (file != null) ...[
            ...consoleFileMenuItems(context, widget.links, file),
            if (some) panelMenuDivider(theme),
          ],
          if (some)
            MenuItemButton(
              style: item,
              shortcut: primaryActivator(LogicalKeyboardKey.keyC),
              onPressed: acted(
                const Act(OwnerAction.copyPress, what: ActOf.selection),
                () => _copy(markdown: false),
              ),
              child: Text(
                cells ? words.markdownCopyTable : words.markdownCopyText,
              ),
            ),
          if (cells)
            MenuItemButton(
              style: item,
              shortcut: primaryActivator(LogicalKeyboardKey.keyC, shift: true),
              onPressed: acted(
                const Act(OwnerAction.copyPress, what: ActOf.cells),
                _copyContent,
              ),
              child: Text(words.markdownCopyContent),
            ),
          if (some)
            MenuItemButton(
              style: item,
              shortcut: primaryActivator(LogicalKeyboardKey.keyC, alt: true),
              onPressed: acted(
                const Act(OwnerAction.copyPress, what: ActOf.markdown),
                () => _copy(markdown: true),
              ),
              child: Text(words.markdownCopyMarkdown),
            ),
          // Grey where the field takes none now: a command stands in it.
          if (_quotePlace case final place? when some) ...[
            panelMenuDivider(theme),
            MenuItemButton(
              style: item,
              shortcut: primaryActivator(LogicalKeyboardKey.quoteSingle),
              onPressed: place.take == null
                  ? null
                  : acted(
                      const Act(OwnerAction.quotePress, what: ActOf.selection),
                      _quote,
                    ),
              child: Text(words.markdownQuote),
            ),
          ],
        ])
          TapRegion(groupId: widget.tapGroup, child: item),
      ]),
      child: MouseRegion(
        cursor: _onPicture || _pointed != null && _command
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        onEnter: _hover,
        onHover: _hover,
        onExit: _leave,
        child: Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _cancel,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final glyphs = _glyphsFor(context);
    final grid = _menuOver(
      context,
      _keysOver(
        Scrollable(
          controller: _scroll,
          physics: _flingPhysics,
          scrollBehavior: widget.scrollbar
              ? null
              : ScrollConfiguration.of(context).copyWith(scrollbars: false),
          viewportBuilder: (context, offset) => Listener(
            onPointerSignal: _signal,
            onPointerPanZoomStart: _panStart,
            onPointerPanZoomUpdate: _pan.update,
            onPointerPanZoomEnd: _pan.end,
            child: _over(
              offset,
              glyphs,
              (over, pictures) => _Grid(
                key: _gridKey,
                doc: _doc,
                look: widget.look,
                numbered: widget.numbered,
                diff: widget.diff,
                rooms: over?.rooms ?? const {},
                pictureRows: pictures,
                picked: over?.picked,
                offset: offset,
                glyphs: glyphs,
                maxHeight: widget.maxHeight,
                startLines: widget.startLines,
                endLines: widget.endLines,
                endRoom: widget.endRoom,
                pastEnd: widget.pastEnd,
                pastEndCover: widget.pastEndCover,
                swaps: widget.swaps,
                covered: widget.covered,
                coveredDown: widget.coveredDown,
                coveredWhole: widget.coveredWhole,
                coverRides: widget.coverRides,
                endHolds: widget.endHolds,
                startsAtEnd: widget.followEnd && widget.place == null,
                followsEnd: widget.followEnd,
                fling: _fling,
                onLaidOut: _laidOut,
                sideways: _sideways,
                selection: _selection,
                cells: _cells,
                cellsNode: _cellsNode,
                pointed: _pointed,
                flash: _lit,
                glow: _glow,
                place: widget.place,
                placeLines: widget.placeLines,
                moved: widget.moved,
                found: _found,
                foundShown: _current == null || _current! >= _found.length
                    ? null
                    : _found[_current!],
              ),
            ),
          ),
        ),
      ),
    );
    if (_findingTold != _finding && widget.onFinding != null) {
      final finding = _findingTold = _finding;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFinding?.call(finding);
      });
    }
    return ConsoleFileMenu(
      links: widget.links,
      controller: _seeker,
      child: !widget.findable
          ? grid
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_finding)
                  MdFindBar(
                    key: const ValueKey('markdown-find'),
                    query: _query,
                    focus: _queryFocus,
                    count: _found.length,
                    // Counted from the bottom in a view that finds up.
                    current: switch (_current) {
                      final current? when widget.findsUp =>
                        _found.length - 1 - current,
                      final current => current,
                    },
                    upward: widget.findsUp,
                    onNext: () => _findStep(forward: true),
                    onPrevious: () => _findStep(forward: false),
                    onClose: _closeFind,
                  ),
                Flexible(key: const ValueKey('markdown-grid'), child: grid),
              ],
            ),
    );
  }
}

class _Grid extends LeafRenderObjectWidget {
  const _Grid({
    super.key,
    required this.doc,
    required this.look,
    this.numbered = false,
    this.diff,
    this.rooms = const {},
    this.pictureRows = const {},
    this.picked,
    required this.offset,
    required this.glyphs,
    required this.maxHeight,
    required this.startLines,
    required this.endLines,
    required this.endRoom,
    required this.pastEnd,
    required this.pastEndCover,
    required this.swaps,
    this.covered,
    required this.coveredDown,
    required this.coveredWhole,
    required this.coverRides,
    required this.endHolds,
    required this.startsAtEnd,
    required this.followsEnd,
    required this.fling,
    this.onLaidOut,
    required this.sideways,
    required this.selection,
    required this.cells,
    required this.cellsNode,
    this.pointed,
    this.flash,
    this.glow,
    this.place,
    this.placeLines = 0,
    this.moved,
    this.found = const [],
    this.foundShown,
  });

  final MdDoc doc;
  final MdLook look;
  final bool numbered;

  /// A file's changes since its last commit, when its text is its lines
  /// and the removed ones among them: each source line's ground and the
  /// number of the file's line it is.
  final MdDiff? diff;

  /// The blank lines kept under source lines, and the source lines marked
  /// at the left edge ([MdOver]).
  final Map<int, int> rooms;
  final Map<int, MdPictureRows> pictureRows;
  final ({int first, int last})? picked;
  final ViewportOffset offset;
  final MdGlyphs glyphs;
  final double? maxHeight;
  final int startLines;
  final int endLines;
  final int endRoom;
  final bool pastEnd;
  final double pastEndCover;
  final Map<int, String> swaps;
  final Rect? covered;
  final double coveredDown;
  final double coveredWhole;
  final bool coverRides;
  final bool endHolds;
  final Map<int, double> sideways;
  final MdSelection? selection;
  final Set<MdCell> cells;
  final int? cellsNode;
  final MdRange? pointed;
  final MdRange? flash;
  final Animation<double>? glow;

  /// Shown at the top when the grid is made; the grid keeps its place after.
  final int? place;

  /// Lines from [place]'s own line to the top ([MdGridView.placeLines]).
  final int placeLines;

  /// Where the place at the top goes in a new text ([MdGridView.moved]).
  final int Function(int source)? moved;

  final List<MdRange> found;
  final MdRange? foundShown;

  /// Whether the first layout stands the text's end in the view
  /// ([RenderMdGrid.startsAtEnd]).
  final bool startsAtEnd;

  /// Whether a view at its end stays there as its text is laid out anew
  /// ([RenderMdGrid.followsEnd]).
  final bool followsEnd;

  /// The fling in flight ([RenderMdGrid.fling]).
  final MdFling fling;

  /// Told after each layout ([RenderMdGrid.onLaidOut]).
  final VoidCallback? onLaidOut;

  @override
  RenderMdGrid createRenderObject(BuildContext context) => RenderMdGrid(
    doc: doc,
    look: look,
    numbered: numbered,
    diff: diff,
    rooms: rooms,
    pictureRows: pictureRows,
    picked: picked,
    offset: offset,
    glyphs: glyphs,
    maxHeight: maxHeight,
    startLines: startLines,
    endLines: endLines,
    endRoom: endRoom,
    pastEnd: pastEnd,
    pastEndCover: pastEndCover,
    swaps: swaps,
    covered: covered,
    coveredDown: coveredDown,
    endHolds: endHolds,
    startsAtEnd: startsAtEnd,
    followsEnd: followsEnd,
    fling: fling,
    onLaidOut: onLaidOut,
    sideways: sideways,
    selection: selection,
    cells: cells,
    cellsNode: cellsNode,
    pointed: pointed,
    flash: flash,
    glow: glow,
    place: place,
    placeLines: placeLines,
    moved: moved,
    found: found,
    foundShown: foundShown,
  )..coveredWhole = coveredWhole;

  @override
  void updateRenderObject(BuildContext context, RenderMdGrid grid) => grid
    // Before the doc: a new text carries the place at the top by it.
    ..moved = moved
    ..doc = doc
    ..look = look
    ..numbered = numbered
    ..diff = diff
    ..rooms = rooms
    ..pictureRows = pictureRows
    ..picked = picked
    ..offset = offset
    ..glyphs = glyphs
    ..maxHeight = maxHeight
    ..startLines = startLines
    ..endLines = endLines
    ..endRoom = endRoom
    ..pastEnd = pastEnd
    ..pastEndCover = pastEndCover
    ..swaps = swaps
    ..endHolds = endHolds
    ..followsEnd = followsEnd
    ..onLaidOut = onLaidOut
    ..sideways = sideways
    ..selection = selection
    ..cells = cells
    ..cellsNode = cellsNode
    ..pointed = pointed
    ..flash = flash
    ..glow = glow
    ..found = found
    ..foundShown = foundShown
    // After the match shown: what covers it now brings it out.
    ..coverRides = coverRides
    ..coveredWhole = coveredWhole
    ..covered = covered
    ..coveredDown = coveredDown;
}

/// The grid of [MdGridView]: lays its doc out at its width and draws the
/// lines in view, as `RenderTerminal` draws a console.
class RenderMdGrid extends RenderBox
    with RelayoutWhenSystemFontsChangeMixin
    implements MdOverGround {
  RenderMdGrid({
    required this._doc,
    required this._look,
    this._numbered = false,
    this._diff,
    this._rooms = const {},
    this._pictureRows = const {},
    this._picked,
    required this._offset,
    required this._glyphs,
    this._maxHeight,
    this._startLines = 0,
    this._endLines = 0,
    this._endRoom = 0,
    this._pastEnd = false,
    this._pastEndCover = 0,
    this._swaps = const {},
    this._covered,
    this._coveredDown = 0,
    this.endHolds = false,
    this.startsAtEnd = false,
    this.followsEnd = false,
    MdFling? fling,
    this.onLaidOut,
    this._sideways = const {},
    this._selection,
    this._cells = const {},
    this._cellsNode,
    this._pointed,
    this._flash,
    this._glow,
    int? place,
    int placeLines = 0,
    this.moved,
    this._found = const [],
    this._foundShown,
  }) : _fling = fling ?? MdFling(),
       _hold = place,
       _holdLines = place == null ? 0 : placeLines,
       _holdTop = place != null && placeLines == 0;

  /// The space left and right of the text.
  static const inset = 8.0;

  /// The space left and right of this grid's text: [inset], and none on a
  /// page of frames, whose marks stand at the edge as Claude Code's ⏺
  /// does in the console, its text two cells in (the owner's word of
  /// 2026-11-12: «лишний отступ слева. текст теперь в 3-х, а не 2-х
  /// символах от края»).
  double get side => _doc.frames.isEmpty ? inset : 0;

  /// The column of the source line numbers, on the left of its text: a
  /// code file's, a [numbered] markdown file's in the source look, and a
  /// file's changes' ([MdGridView.diff]). As wide as the last number and
  /// two cells after it, four with the changes' sign in the second; none
  /// for other text.
  /// The owner on 2026-11-22: «добавь номера строк в файлах с кодом». It
  /// does not scroll sideways, and no selection takes it.
  double get gutter =>
      _numbersLines ? _gutterOf(_doc, cellSize.width, diff: _diff != null) : 0;

  static double _gutterOf(MdDoc doc, double cell, {required bool diff}) =>
      ('${doc.sourceLines.length}'.length + (diff ? 4 : 2)) * cell;

  /// [textWidth] of a grid of [doc] in the source look, [width] wide, before
  /// it is laid out.
  static double textWidthIn(
    double width,
    MdDoc doc,
    double cell, {
    required bool diff,
    required bool numbered,
  }) {
    final numbers = doc.language != null || diff || numbered && !doc.plain;
    return math.max(
      0,
      width - 2 * inset - (numbers ? _gutterOf(doc, cell, diff: diff) : 0),
    );
  }

  /// A file's changes ([MdGridView.diff]).
  MdDiff? _diff;
  set diff(MdDiff? value) {
    if (value == _diff) return;
    final wide = (value == null) != (_diff == null);
    _diff = value;
    if (wide) {
      _keepTop();
      _layout = null;
      markNeedsLayout();
    } else {
      markNeedsPaint();
    }
  }

  /// Whether [gutter] numbers the source lines.
  bool get _numbersLines =>
      _doc.language != null ||
      _diff != null ||
      (_numbered && _look == MdLook.source && !_doc.plain);

  /// Where the text starts from the left edge: [side] and [gutter].
  double get left => side + gutter;

  /// The source offset the next layout puts at the top: the one there
  /// before a new text, look, width or cell, so the reader stays in the
  /// text, not at a height.
  int? _hold;

  /// Lines from [_hold]'s own line to the one at the top, when that one
  /// draws no source of its own: a frame's room, the pictures of a task's
  /// entry over it, comes back at the top rather than the words under it,
  /// and so does the middle of a tall picture of a file ([topLines]).
  int _holdLines;

  /// How far into the line at the top the view stands, in points, when it is
  /// kept so ([keepTopWhole]).
  double _holdPart = 0;

  /// Whether a [_hold] at the text's start is the top: what the text draws
  /// over its first words, [startLines] or a table's frame, is in sight. So
  /// when the view stood at its top, and when [_hold] is the place the grid
  /// was made with, given without [_holdLines]: a conversation left at the
  /// top came back with its blank line over the top.
  bool _holdTop;

  /// Whether the view follows its end ([followsEnd]) and is there, by the
  /// last layout.
  bool get _followingEnd =>
      followsEnd && _offset.hasPixels && _offset.pixels >= _textEnd - 1;

  /// Whether the next layout keeps the end in place of [_hold]
  /// ([followsEnd]).
  var _holdEnd = false;

  /// Keeps what is at the top for the next layout, or the end where the view
  /// follows it and is there, unless something is kept already.
  void _keepTop() {
    if (_hold != null) return;
    _holdEnd = _followingEnd;
    _holdTop = _offset.hasPixels && viewTop <= 0;
    _holdLines = topLines;
    _hold = topSource;
  }

  /// Keeps what is at the top for the next layout to the point, not to a
  /// whole line: a view at its end stands between two, and what the reader
  /// pressed would move ([MdGridViewState.holdNextText]).
  void keepTopWhole() {
    if (_hold != null) return;
    _keepTop();
    _holdEnd = false;
    _holdPart = math.max(0, viewTop) % cellSize.height;
  }

  /// Lines from [topSource]'s own line to the line at the top: below zero
  /// when the top draws no source, as a frame's room, and past zero when it
  /// is among the lines of a node's pictures, whose source is the first of
  /// them; 0 otherwise.
  int get topLines {
    final layout = _layout;
    final source = topSource;
    if (layout == null || source == null) return 0;
    final top = (viewTop / cellSize.height).floor().clamp(
      0,
      layout.lineCount - 1,
    );
    final lines = top - layout.lineNear(source);
    return layout.line(top).picture ? lines : math.min(0, lines);
  }

  /// The line [lines] from the one of [source], as [topLines] says them, in
  /// a [layout] whose pictures may take more lines or fewer: at most the
  /// last of them.
  int _heldLine(MdLayout layout, int source, int lines) {
    final near = layout.lineNear(source);
    if (lines <= 0) return math.max(0, near + lines);
    final rows = layout.pictureRows[layout.nodeAt(near)]?.rows ?? 1;
    return near + math.min(lines, rows - 1);
  }

  /// Lines the layout counted above since it was laid out last: by a count
  /// between frames ([_countLater]) or for a node asked for ([_grew]). The
  /// lines in sight moved down by them, and the scroll has them only at the
  /// next layout ([performLayout]). Read without them, the top was a line
  /// they moved to, and a new text kept that line at the top: a long
  /// conversation scrolled up went off towards its start, «который раз
  /// вижу, что беседа оказалась где-то далеко от того места, где я был»
  /// (the owner's task 55, 2026-12-01).
  int get _risen {
    final layout = _layout;
    return layout != null && identical(layout, _seen)
        ? layout.linesAbove - _seenAbove
        : 0;
  }

  /// How far the scroll stands short of the lines the layout has now, in
  /// points: the lines counted above since the last layout ([_risen]).
  double get risenBy => _risen * cellSize.height;

  /// Lines a layout counting down counted below since it was laid out last,
  /// by a node asked for (a heading a link names, the end End asks for):
  /// past the end of the scroll till the next layout ([performLayout]).
  int get _grown {
    final layout = _layout;
    return layout != null && identical(layout, _seen) && layout.countsDown
        ? layout.lineCount - _seenLines
        : 0;
  }

  /// The lines counted below since the last layout ([_grown]), in points:
  /// how far past the scroll's end a place among them stands.
  double get grownBy => _grown * cellSize.height;

  /// The view's top in the lines the layout has now, in points down from
  /// its first line: the scroll's, with the lines counted above since the
  /// last layout ([risenBy]). Whatever reads a line at a height reads it
  /// so, and a scroll to a height of these lines goes [risenBy] short. A
  /// scroll waiting for the layout ([goTo]) stands where it goes: a new
  /// text in the same frame keeps that place at the top.
  double get viewTop {
    final goTo = _goTo;
    if (goTo != null && identical(goTo.$1, _layout)) return goTo.$2 + risenBy;
    return _offset.pixels + risenBy;
  }

  /// Takes the view's top to [top], in the lines the layout has now
  /// ([viewTop]), at the next layout. A place in the lines counted above
  /// since the last one ([risenBy]) stands short of the scroll's start: the
  /// scroll has it only then.
  void goTo(double top) {
    _goTo = (_layout, top - risenBy);
    markNeedsLayout();
  }

  /// Where [goTo] takes the view's top at the next layout, for the layout
  /// it was read in: in the scroll's lines, below zero in the lines counted
  /// above since.
  (MdLayout?, double)? _goTo;

  /// The source offset where the line under the bottom of the view
  /// begins, the text's end when its last line is in sight: everything
  /// before it is in sight or above; null before a layout.
  int? get bottomSource {
    final layout = _layout;
    if (layout == null ||
        layout.lineCount == 0 ||
        !_offset.hasPixels ||
        !hasSize) {
      return null;
    }
    final below = ((viewTop + size.height) / cellSize.height).ceil();
    if (below >= layout.lineCount) return _doc.text.length;
    return layout.sourceAtLine(below);
  }

  /// The source offset of the line at the top; null before a layout. The
  /// text's start when nothing is scrolled and the text's first node is
  /// counted: the top in either look, though the text look's first line
  /// draws a later source, past an HTML comment or a reference it hides,
  /// which the source look then shows. A text counted from its end has a
  /// later part at the top until its start is counted.
  int? get topSource {
    final layout = _layout;
    if (layout == null || layout.lineCount == 0 || !_offset.hasPixels) {
      return null;
    }
    final top = viewTop;
    if (top <= 0 && layout.countedAt(0)) return 0;
    final line = (top / cellSize.height).floor();
    return layout.sourceAtLine(line.clamp(0, layout.lineCount - 1));
  }

  /// Where the place at the top goes in a new text ([MdGridView.moved]).
  int Function(int source)? moved;

  MdDoc _doc;
  set doc(MdDoc value) {
    if (identical(value, _doc)) return;
    _keepTop();
    // Kept in the text before: the same words in this one.
    final hold = _hold;
    final moved = this.moved;
    if (hold != null && moved != null && value.text != _doc.text) {
      _hold = moved(hold);
    }
    _doc = value;
    _layout = null;
    markNeedsLayout();
  }

  MdLook _look;
  set look(MdLook value) {
    if (value == _look) return;
    _keepTop();
    _look = value;
    _layout = null;
    markNeedsLayout();
  }

  /// Whether its source lines are numbered in the source look
  /// ([MdGridView.numbered]).
  bool _numbered;
  set numbered(bool value) {
    if (value == _numbered) return;
    _keepTop();
    _numbered = value;
    _layout = null;
    markNeedsLayout();
  }

  ViewportOffset _offset;
  set offset(ViewportOffset value) {
    if (value == _offset) return;
    if (attached) _offset.removeListener(markNeedsPaint);
    _offset = value;
    if (attached) _offset.addListener(markNeedsPaint);
    markNeedsLayout();
  }

  MdGlyphs _glyphs;
  set glyphs(MdGlyphs value) {
    if (identical(value, _glyphs)) return;
    final resized = value.cell != _glyphs.cell;
    if (resized) _keepTop();
    _glyphs = value;
    resized ? markNeedsLayout() : markNeedsPaint();
  }

  double? _maxHeight;
  set maxHeight(double? value) {
    if (value == _maxHeight) return;
    _maxHeight = value;
    markNeedsLayout();
  }

  /// Whether its bottom holds the text as its height changes
  /// ([MdGridView.endHolds]).
  bool endHolds;

  /// Whether its first layout stands the text's end at its bottom, as a
  /// view that follows its end opens ([MdGridView.followEnd]): taken to the
  /// end after that frame, it drew its top first and jumped, «при открытии
  /// страницы всегда есть дёргание» (the owner's word of 2026-11-20 about
  /// the tracker's feed). Read once, at that layout.
  final bool startsAtEnd;

  /// Whether a view at its end is there after a layout made anew as well
  /// ([MdGridView.followEnd]): of other numbers that are links, of another
  /// width. The line at the top kept instead left it a few points over the
  /// end, where it followed the end no more, and all that stands under the
  /// text out of sight in a view lower than that.
  bool followsEnd;

  /// The fling in flight, as the view's physics tells it.
  final MdFling _fling;

  /// Told at the end of each layout, which moves the view's ends with no
  /// scroll to tell it: a text grown or cut, a view sized, a place held
  /// at the first layout ([MdGridViewState.atRoomEnd]).
  VoidCallback? onLaidOut;

  /// Blank lines over the text ([MdGridView.startLines]).
  int _startLines;
  set startLines(int value) {
    if (value == _startLines) return;
    _keepTop();
    _startLines = value;
    _layout = null;
    markNeedsLayout();
  }

  /// The source lines marked at the left edge ([MdOver.picked]).
  ({int first, int last})? _picked;
  set picked(({int first, int last})? value) {
    if (value == _picked) return;
    _picked = value;
    markNeedsPaint();
  }

  /// The lines kept under source lines ([MdOver.rooms]).
  Map<int, int> _rooms;
  set rooms(Map<int, int> value) {
    if (mapEquals(value, _rooms)) return;
    _keepTop();
    _rooms = value;
    _layout = null;
    markNeedsLayout();
  }

  /// The lines kept for the pictures of a node ([MdLayout.pictureRows]).
  Map<int, MdPictureRows> _pictureRows;
  set pictureRows(Map<int, MdPictureRows> value) {
    if (mapEquals(value, _pictureRows)) return;
    _keepTop();
    _pictureRows = value;
    _layout = null;
    markNeedsLayout();
  }

  /// Blank lines under the text ([MdGridView.endLines]).
  int _endLines;
  set endLines(int value) {
    if (value == _endLines) return;
    _endLines = value;
    markNeedsLayout();
  }

  /// The room at the end of [_endLines] ([MdGridView.endRoom]).
  int _endRoom;
  set endRoom(int value) {
    if (value == _endRoom) return;
    _endRoom = value;
    markNeedsLayout();
  }

  /// Whether the text scrolls on until its last line is at the top
  /// ([MdGridView.pastEnd]).
  bool _pastEnd;
  set pastEnd(bool value) {
    if (value == _pastEnd) return;
    _pastEnd = value;
    markNeedsLayout();
  }

  /// What stands over the view's top past the text's end
  /// ([MdGridView.pastEndCover]).
  double _pastEndCover;
  set pastEndCover(double value) {
    if (value == _pastEndCover) return;
    _pastEndCover = value;
    markNeedsLayout();
  }

  /// See [MdGridView.swaps]: painted anew, not laid out.
  Map<int, String> _swaps;
  set swaps(Map<int, String> value) {
    if (mapEquals(value, _swaps)) return;
    _swaps = value;
    markNeedsPaint();
  }

  /// The scroll at which the text's last line, with the lines under it,
  /// rests on the bottom, or the first line under it at the top in a view
  /// too short for them and their room ([MdGridView.endRoom]): the end of
  /// the scroll, unless it goes on past it ([MdGridView.pastEnd]).
  double get textEnd => _textEnd;
  double _textEnd = 0;

  /// The scroll at which the last of the lines under the text before its
  /// room ([MdGridView.endRoom]) rests on the bottom, or the text's last
  /// line with none: from there on the room alone is out of sight under
  /// the view ([MdGridViewState.atRoomEnd]).
  double get roomEnd => _roomEnd;
  double _roomEnd = 0;

  Map<int, double> _sideways;
  set sideways(Map<int, double> value) {
    if (identical(value, _sideways)) return;
    _sideways = value;
    if (hasSize) _settleSideways();
    markNeedsPaint();
  }

  /// [_sideways] as it is drawn at this layout: a node no longer sideways,
  /// after a new width or look, from its start, and the others no further
  /// than their ends. The view keeps what it was told, so a node sideways
  /// again goes back to where it was.
  Map<int, double> _shown = const {};

  void _settleSideways() {
    final layout = _layout;
    if (layout == null || _sideways.isEmpty) {
      _shown = const {};
      return;
    }
    _shown = {
      for (final MapEntry(key: node, value: by) in _sideways.entries)
        // One not counted yet waits for its count: asked now, its table would
        // keep its width without its frame's aside, and count all the text
        // up to it at every entry come.
        if (layout.counted(node) && layout.sideways(node))
          node: math.min(by, math.max(0.0, widthOf(node) - textWidth)),
    };
  }

  MdSelection? _selection;

  /// What is selected, in the source.
  MdSelection? get selection => _selection;
  set selection(MdSelection? value) {
    if (value == _selection) return;
    _selection = value;
    markNeedsPaint();
  }

  Set<MdCell> _cells;

  /// The cells chosen, of the table that is node [cellsNode].
  Set<MdCell> get cells => _cells;
  set cells(Set<MdCell> value) {
    if (identical(value, _cells)) return;
    _cells = value;
    markNeedsPaint();
  }

  int? _cellsNode;
  set cellsNode(int? value) {
    if (value == _cellsNode) return;
    _cellsNode = value;
    markNeedsPaint();
  }

  /// The source range of the link under the mouse with Command held: its
  /// words drawn [MdInk.pointed].
  MdRange? _pointed;
  MdRange? get pointed => _pointed;
  set pointed(MdRange? value) {
    if (value == _pointed) return;
    _pointed = value;
    markNeedsPaint();
  }

  /// The source range whose lines are lit across the width, in
  /// [MdPaint.flash] times [glow]: the line a link named.
  MdRange? _flash;
  MdRange? get flash => _flash;
  set flash(MdRange? value) {
    if (value == _flash) return;
    _flash = value;
    markNeedsPaint();
  }

  /// How lit [flash] is, 1 to 0; nothing is lit without it.
  Animation<double>? _glow;
  set glow(Animation<double>? value) {
    if (value == _glow) return;
    if (attached) _glow?.removeListener(markNeedsPaint);
    _glow = value;
    if (attached) _glow?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  /// The matches of ⌘F, in the source and in order ([mdFind]): drawn on
  /// [MdPaint.found], the one shown, [foundShown], on [MdPaint.foundShown].
  List<MdRange> _found;
  List<MdRange> get found => _found;
  set found(List<MdRange> value) {
    if (identical(value, _found)) return;
    _found = value;
    markNeedsPaint();
  }

  MdRange? _foundShown;
  MdRange? get foundShown => _foundShown;
  set foundShown(MdRange? value) {
    if (value == _foundShown) return;
    _foundShown = value;
    markNeedsPaint();
  }

  /// The source offsets the next layout brings into sight ([reveal]).
  (int, int?)? _reveal;

  /// Where something standing over the view hides its text, in points from
  /// the view's top left ([MdGridView.covered]). Read by [reveal], and
  /// with [foundShown] in sight: another value lays the view out again to
  /// bring that match out from under it, as [reveal] would. What covers it
  /// is told after a layout, at another width too, and the match was
  /// brought into sight by then (the review of task 225, round 3).
  Rect? get covered => _covered;
  Rect? _covered;
  set covered(Rect? value) {
    if (value == _covered) return;
    _covered = value;
    _coverChanged();
  }

  /// How far down the view something over its whole width hides its text
  /// ([MdGridView.coveredDown]), read as [covered] is.
  double get coveredDown => _coveredDown;
  double _coveredDown;
  set coveredDown(double value) {
    if (value == _coveredDown) return;
    _coveredDown = value;
    _coverChanged();
  }

  /// How far down [coveredDown] goes whole ([MdGridView.coveredWhole]).
  double coveredWhole = 0;

  /// Whether the reader's scroll moved what covers the view
  /// ([MdGridView.coverRides]): the match shown is not brought out.
  bool coverRides = false;

  void _coverChanged() {
    if (_foundShown == null || coverRides) return;
    _coverMoved = true;
    markNeedsLayout();
  }

  /// Whether [covered] or [coveredDown] moved with [foundShown] there since
  /// the last layout.
  var _coverMoved = false;

  /// Brings the line of [source] into sight at the next layout, and the
  /// lines after it up to [end] where they fit the view: left where
  /// it is when it is in sight, else a third down the view, or under what
  /// is [covered] ([_revealedFrom]); the lines above counted first
  /// ([MdLayout.reachSource]). Out of sight too where what is [covered]
  /// hides the characters up to [end] on its line, all of a line that
  /// slides sideways ([MdLayout.sideways]).
  void reveal(int source, {int? end}) {
    _reveal = (source, end);
    markNeedsLayout();
  }

  /// Whether a layout since the last ask moved the view itself, with no
  /// scroll to tell it: to bring what [reveal] named into sight, false
  /// where it was in sight already, or the match shown out from under
  /// what [covered] moved over.
  bool takeBroughtMoved() {
    final moved = _broughtMoved;
    _broughtMoved = false;
    return moved;
  }

  var _broughtMoved = false;

  /// Whether [coveredDown] or [covered] hides the characters of source
  /// offsets [start] up to [end] on the line of [layout] [y] points down
  /// the view.
  bool _hides(MdLayout layout, int start, int? end, double y) =>
      // A line just at its edge is clear of it.
      y < coveredDown - 0.5 && y + cellSize.height > 0 ||
      _cornerHides(layout, start, end, y);

  /// Whether the first line of [range] in [layout] is in sight, hidden by
  /// nothing over the view.
  bool _seesClear(MdLayout layout, MdRange range) {
    if (!hasSize || !_offset.hasPixels || !layout.countedAt(range.start)) {
      return false;
    }
    final y = layout.lineNear(range.start) * cellSize.height - _offset.pixels;
    return y + cellSize.height > 0 &&
        y < size.height &&
        !_hides(layout, range.start, range.end, y);
  }

  /// Whether [covered] hides the characters of source offsets [start] up
  /// to [end] on the line of [layout] [y] points down the view: from
  /// [start] to the line's right edge when [end] is on another line or
  /// none, the whole line when it slides sideways, its slide still to come.
  bool _cornerHides(MdLayout layout, int start, int? end, double y) {
    final cover = covered;
    if (cover == null) return false;
    if (y + cellSize.height <= cover.top || y >= cover.bottom) return false;
    final place = layout.placeOf(start);
    if (place == null) return true;
    final line = layout.line(place.line);
    final whole = layout.sideways(line.node);
    final cell = cellSize.width;
    final from = whole ? left : left + line.columns[place.unit] * cell;
    final last = end == null ? null : layout.placeOf(math.max(start, end - 1));
    final to = whole || last == null || last.line != place.line
        ? size.width
        : left + _columnAfter(line, last.unit) * cell;
    return from < cover.right && to > cover.left;
  }

  /// How far down the text the last line of source offsets [start] up to
  /// [end] ends, their first line [top] points down it: a match goes over to
  /// the next line, and one that began on the view's last line was left with
  /// its rest under it (the first review of task 445, finding 3). The first
  /// line's own end where they are taller than the view.
  double _bottomOf(MdLayout layout, int start, int? end, double top) {
    final first = top + cellSize.height;
    if (end == null || end <= start || !layout.countedAt(end - 1)) return first;
    final last = layout.placesOf(start, end)?.last;
    if (last == null) return first;
    final bottom = (last.line + 1) * cellSize.height;
    return bottom - top > size.height ? first : math.max(first, bottom);
  }

  /// Where the view's top stands, up to [most], to bring the line [top]
  /// points down the text, of source offsets [start] up to [end], into
  /// sight ([reveal]): the line a third down the view; just under what is
  /// [covered] where that hides the match there, as the scroll stands
  /// within its ends. A view too low to show the line whole under it shows
  /// it on its bottom, what is covered over its top; a match the text's
  /// ends hold under it stays there. A third down a view two lines high
  /// stood under History's filters (the review of task 225, round 2).
  double _revealedFrom(
    MdLayout layout,
    int start,
    int? end,
    double top,
    double most,
  ) {
    final whole = _bottomOf(layout, start, end, top) - size.height;
    final third = math.max(top - size.height / 3, whole).clamp(0.0, most);
    if (!_hides(layout, start, end, top - third)) return third;
    final grows = math.max(0.0, coveredWhole - coveredDown);
    var under = coveredDown + grows;
    if (covered case final cover?
        when _cornerHides(layout, start, end, top - third) ||
            _cornerHides(layout, start, end, coveredDown)) {
      under = math.max(under, cover.bottom + grows);
    }
    under = math.max(0, math.min(under, size.height - cellSize.height));
    return (top - under).clamp(0.0, most);
  }

  /// How lit the drawn [line] is: [glow] when a character of it stands in
  /// [flash], else 0.
  double flashOf(MdScreenLine line) {
    final flash = _flash;
    final glow = _glow?.value ?? 0;
    if (flash == null || glow <= 0) return 0;
    for (final source in line.sources) {
      if (source >= flash.start && source < flash.end) return glow;
    }
    return 0;
  }

  /// Whether the drawn column [x] of [table]'s line is in a chosen cell or
  /// on a frame of it: the bars beside it, and a line across only where
  /// cells are chosen over and under it — a rule with the cell of the row
  /// over it and of the row under it, the top and the bottom with the
  /// whole column of [rows] body rows. TODO.md, the owner's, 2026-11-11:
  /// «сделай, чтобы при выделении таблиц линии тоже выделялись», then «при
  /// выделении строки и ячейки не выделяй верхнюю и нижнюю рамки», «только
  /// боковые».
  bool _chosenAt(MdTableLine table, int x, {required int rows}) {
    bool chosen(int row, int column) =>
        _cells.contains((row: row, column: column));
    for (var column = 0; column < table.columns.length; column++) {
      final span = table.columns[column];
      if (x < span.start) return false;
      if (x > span.end) continue;
      final lit = switch (table.edge) {
        MdTableEdge.header || MdTableEdge.body => chosen(table.row, column),
        MdTableEdge.rule =>
          chosen(table.row, column) && chosen(table.row + 1, column),
        MdTableEdge.top || MdTableEdge.bottom => [
          for (var row = 0; row <= rows; row++) row,
        ].every((row) => chosen(row, column)),
      };
      if (lit) return true;
    }
    return false;
  }

  MdLayout? _layout;

  /// The doc laid out at the view's width.
  MdLayout? get mdLayout => _layout;

  Size get cellSize => _glyphs.cell;

  /// The styles it draws in.
  MdPaint get mdPaint => _glyphs.paint;

  /// How far [node] is drawn scrolled sideways.
  double sidewaysOf(int node) =>
      _shown[_layout?.sidewaysKey(node) ?? node] ?? 0;

  /// The width text takes inside the insets.
  double get textWidth => math.max(0, size.width - 2 * side - gutter);

  /// The widest of the lines of [node], counted already.
  double widthOf(int node) {
    final layout = _layout;
    if (layout == null) return 0;
    if (layout.doc.language != null) return layout.widest * cellSize.width;
    return layout.widthOf(node) * cellSize.width;
  }

  /// The line under [local], a point in the view.
  int? lineAt(Offset local) {
    final layout = _layout;
    if (layout == null) return null;
    final line = ((local.dy + viewTop) / cellSize.height).floor();
    return line < 0 || line >= layout.lineCount ? null : line;
  }

  @override
  VoidCallback? onMoved;

  @override
  Rect? overRect(int line, MdOverSpot spot) {
    final layout = _layout;
    if (layout == null) return null;
    if (spot == MdOverSpot.picture) return _pictureRect(layout, line);
    if (_look != MdLook.source) return null;
    final cell = cellSize;
    final two = 2 * cell.width;
    Rect at(double x, int drawn, double width) =>
        Rect.fromLTWH(x, drawn * cell.height - viewTop, width, cell.height);
    switch (spot) {
      case MdOverSpot.room:
        final room = layout.roomOf(line);
        return room == null ? null : at(left, room, textWidth);
      case MdOverSpot.margin:
        final drawn = layout.linesOfSource(line);
        return drawn == null ? null : at(left - two, drawn.first, two);
      case MdOverSpot.end:
        final drawn = layout.linesOfSource(line);
        if (drawn == null) return null;
        final last = layout.line(drawn.last);
        final after =
            left + last.width * cell.width - sidewaysOf(last.node) + cell.width;
        return at(
          math.min(math.max(left, after), size.width - side - two),
          drawn.last,
          two,
        );
      case MdOverSpot.picture:
        return null;
    }
  }

  /// The blank lines kept for the pictures of [node], from the left of its
  /// text; null while they are not laid out.
  Rect? _pictureRect(MdLayout layout, int node) {
    final rows = layout.pictureRows[node];
    if (rows == null || !layout.counted(node)) return null;
    final cell = cellSize;
    final before = layout.leftOf(node) * cell.width;
    return Rect.fromLTWH(
      left + before,
      layout.firstLineOf(node) * cell.height - viewTop,
      math.max(0, textWidth - before),
      rows.rows * cell.height,
    );
  }

  /// The source line drawn under [local]; null on the lines kept under one,
  /// off the text, and in the text look.
  int? sourceLineAt(Offset local) {
    final layout = _layout;
    final line = lineAt(local);
    if (layout == null || line == null || _look != MdLook.source) return null;
    return layout.line(line).room ? null : layout.sourceLineOf(line);
  }

  /// The node under [local].
  int? nodeAt(Offset local) {
    final line = lineAt(local);
    return line == null ? null : _layout!.line(line).node;
  }

  List<String> _drawn = const [];

  /// The lines it drew last, as text.
  @visibleForTesting
  List<String> get drawn => _drawn;

  List<String> _numbers = const [];

  /// The line numbers it drew last in [gutter], each as wide as its column.
  @visibleForTesting
  List<String> get numbers => _numbers;

  var _countedAhead = 0;

  /// The lines its last layout counted ahead of the lines in sight
  /// ([_countAhead]).
  @visibleForTesting
  int get countedAhead => _countedAhead;

  @override
  final isRepaintBoundary = true;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _offset.addListener(markNeedsPaint);
    _glow?.addListener(markNeedsPaint);
    // Moved here from elsewhere: the count let go of there goes on.
    if (_layout?.complete == false) _countLater();
  }

  @override
  void detach() {
    _offset.removeListener(markNeedsPaint);
    _glow?.removeListener(markNeedsPaint);
    _counting?.cancel();
    _counting = null;
    super.detach();
  }

  /// The layout laid out last and its [MdLayout.linesAbove] then: what
  /// that has more was counted above the lines in sight.
  MdLayout? _seen;
  var _seenAbove = 0;

  /// The lines [_seen] had at its last layout, for [_grown].
  var _seenLines = 0;

  /// The count of the frames left coming, if one is: let go with the grid
  /// ([detach]), as a view gone leaves nothing to count.
  Timer? _counting;

  /// How long a count of the frames left may take, between frames.
  static const _countFor = Duration(milliseconds: 6);

  /// How far ahead of the lines in sight the lines are counted while some
  /// wait, the view at rest: as far as the fastest fling of a finger goes
  /// in half a second, for a wheel too. A fling in flight has the rest of
  /// its way counted on top of it ([MdFling.way]).
  ///
  /// The edge of the lines counted is the edge of the scroll, and a fling
  /// that reaches it stops there, thrown back, in the middle of the text:
  /// «прокрутка md может резко остановиться посреди», «машина при этом
  /// нагружена. но это не должно влиять» (the owner's task 95). A new text
  /// is counted only up to the line at the top ([_hold]), and a count
  /// between frames ([_countLater]) adds what it has time for: a frame late
  /// on a loaded machine, a fling went past both. A fling on a Mac's
  /// trackpad goes eight times the speed of [kMaxFlingVelocity]
  /// ([BouncingScrollPhysics.maxFlingVelocity]) and more as flicks add up,
  /// so no fixed way is enough: the fling's own way is.
  static const _aheadAtRest = kMaxFlingVelocity / 2;

  /// How far ahead the lines are counted now, on the side the lines wait,
  /// below or ([down] false) above: [_aheadAtRest], and the way left of
  /// the fling in flight when it goes that way. A fling towards an end
  /// already counted, as to the end of a conversation just opened, has
  /// nothing to count on its way.
  double _aheadOn({required bool down}) {
    final offset = _offset;
    final flying = offset is ScrollPosition && offset.isScrollingNotifier.value;
    final way = flying ? _fling.way : 0.0;
    return _aheadAtRest + math.max(0.0, down ? way : -way);
  }

  /// Counts the lines waiting ahead of the lines in sight, the ones above
  /// them or, counting down, below, till [_aheadOn] of them are counted;
  /// whether it counted any.
  bool _countAhead(MdLayout layout) {
    _countedAhead = 0;
    if (layout.complete || !_offset.hasPixels) return false;
    final cell = cellSize.height;
    final count = layout.lineCount;
    final ahead = _aheadOn(down: layout.countsDown);
    if (layout.countsDown) {
      final bottom = _offset.pixels + size.height;
      while (!layout.complete && layout.lineCount * cell - bottom < ahead) {
        layout.countMore(Duration.zero);
      }
    } else {
      final above = layout.linesAbove;
      final top = _offset.pixels;
      while (!layout.complete &&
          top + (layout.linesAbove - above) * cell < ahead) {
        layout.countMore(Duration.zero);
      }
    }
    _countedAhead = layout.lineCount - count;
    return _countedAhead > 0;
  }

  /// Sets [_textEnd] and [_roomEnd] for [layout] in a view of [size]; the
  /// furthest the text scrolls.
  double _measure(MdLayout layout) {
    final cell = cellSize.height;
    final content = (layout.lineCount + _endLines) * cell;
    _textEnd = math.max(0.0, content - size.height);
    _roomEnd = math.max(
      0.0,
      (layout.lineCount + _endLines - _endRoom) * cell - size.height,
    );
    if (_endRoom > 0) {
      // The lines over the room may be taller than the view: down to the
      // last of them all the same.
      _textEnd = math.min(
        _textEnd,
        math.max(layout.lineCount * cell, _roomEnd),
      );
    }
    // A view as short as its text ([maxHeight]) keeps it in place: the
    // text would only slide up inside it.
    return _pastEnd && (_maxHeight == null || content > size.height)
        ? math.max(_textEnd, (layout.lineCount - 1) * cell - _pastEndCover)
        : _textEnd;
  }

  /// Counts the frames above the ones counted, a little at a time, so a
  /// long text shows its end at once and fills in above it; a file in the
  /// source look, its start, and fills in below.
  void _countLater() {
    if (_counting != null) return;
    _counting = Timer(Duration.zero, () {
      _counting = null;
      final layout = _layout;
      if (!attached || layout == null || layout.complete) return;
      layout.countMore(_countFor);
      markNeedsLayout();
    });
  }

  /// A node asked for counted the frames above: laid out again, the lines
  /// in sight stay where they are.
  void _grew() => scheduleMicrotask(() {
    if (attached) markNeedsLayout();
  });

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void systemFontsDidChange() {
    _glyphs.clear();
    super.systemFontsDidChange();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final columns = math.max(
      1,
      ((width - 2 * side - gutter) / cellSize.width).floor(),
    );
    final kept = _layout;
    var shownSeen = false;
    if (kept != null && kept.columns != columns) {
      // The match shown in sight stays there as the lines wrap anew: one
      // near the top went under what covers it with nothing else to tell.
      if (_foundShown case final shown? when _seesClear(kept, shown)) {
        _coverMoved = shownSeen = true;
      }
      _keepTop();
    }
    final rows = constraints.maxHeight.isFinite
        ? (constraints.maxHeight / cellSize.height).ceil()
        : null;
    final layout = _layout = kept != null && kept.columns == columns
        ? kept
        : mdLaidOut(
            _doc,
            look: _look,
            columns: columns,
            startLines: _startLines,
            // Three screens, and a page of a small text whole.
            atLeast: rows == null ? null : math.max(3 * rows, 300),
            fromStart: !startsAtEnd,
            rooms: _look == MdLook.source ? _rooms : const {},
            pictureRows: _look == MdLook.text ? _pictureRows : const {},
          );
    final hold = _hold;
    if (hold != null && layout.doc.text.isNotEmpty && _offset.hasPixels) {
      layout.reachSource(hold);
    }
    final reveal = _reveal;
    _reveal = null;
    if (reveal != null && _offset.hasPixels) layout.reachSource(reveal.$1);
    // The match shown under what [covered] moved over, unless a reveal
    // brings something into sight anyway; one not counted is out of sight.
    final uncovered = _coverMoved && reveal == null ? _foundShown : null;
    _coverMoved = false;
    final grown = identical(layout, _seen) ? layout.linesAbove - _seenAbove : 0;
    if (!identical(layout, _seen)) {
      if (_seen?.onGrown == _grew) _seen?.onGrown = null;
      layout.onGrown = _grew;
    }
    _seen = layout;
    _seenAbove = layout.linesAbove;
    final content = (layout.lineCount + _endLines) * cellSize.height;
    final was = hasSize ? size.height : null;
    final first = !hasSize;
    var height = constraints.maxHeight;
    if (_maxHeight case final most?) {
      height = math.min(math.min(content, most), height);
    } else if (!height.isFinite) {
      height = content;
    }
    size = constraints.constrain(Size(width, height));
    final atEnd = _followingEnd;
    var most = _measure(layout);
    _offset.applyViewportDimension(size.height);
    // Kept over a text not read yet: a file opens empty, then reads.
    if (hold != null && layout.doc.text.isNotEmpty && _offset.hasPixels) {
      _hold = null;
      final nodes = layout.doc.nodes;
      final atStart = _holdTop && nodes.isNotEmpty && hold <= nodes.first.start;
      final line = atStart ? 0 : _heldLine(layout, hold, _holdLines);
      _holdLines = 0;
      _holdTop = false;
      final target = math.min(
        _holdEnd ? _textEnd : line * cellSize.height + _holdPart,
        most,
      );
      _holdEnd = false;
      _holdPart = 0;
      _offset.correctBy(target - _offset.pixels);
    } else if (first && startsAtEnd && _offset.hasPixels) {
      _offset.correctBy(_textEnd.clamp(0.0, most) - _offset.pixels);
    } else if (_offset.hasPixels) {
      // Counted above: what was in sight, and the end, stay.
      var target = _offset.pixels + grown * cellSize.height;
      if (endHolds && was != null && was != size.height) {
        // The line at the bottom stays there: the top moves by what the
        // height did, at once, rather than the scroll running back in. A
        // count above in the same frame no longer takes its place. At the
        // end it is the end that stays, which moves by less where lines
        // under the text are taller than the view: the find bar closed left
        // the view over it.
        target = atEnd
            ? _textEnd
            : (target + was - size.height).clamp(0.0, most);
      }
      if (target != _offset.pixels) _offset.correctBy(target - _offset.pixels);
    }
    final goTo = _goTo;
    _goTo = null;
    if (goTo != null && identical(goTo.$1, layout) && _offset.hasPixels) {
      // The lines counted above since moved the place down with them.
      final target = (goTo.$2 + grown * cellSize.height).clamp(0.0, most);
      _offset.correctBy(target - _offset.pixels);
    }
    if (reveal != null && _offset.hasPixels && layout.lineCount > 0) {
      final (source, end) = reveal;
      final top = layout.lineNear(source) * cellSize.height;
      final seen = _offset.pixels;
      if (top < seen ||
          _bottomOf(layout, source, end, top) > seen + size.height ||
          _hides(layout, source, end, top - seen)) {
        final target = _revealedFrom(layout, source, end, top, most);
        if (target != _offset.pixels) _broughtMoved = true;
        _offset.correctBy(target - _offset.pixels);
      }
    } else if (uncovered != null &&
        _offset.hasPixels &&
        layout.lineCount > 0 &&
        layout.countedAt(uncovered.start)) {
      final (:start, :end) = uncovered;
      final top = layout.lineNear(start) * cellSize.height;
      final seen = _offset.pixels;
      // In sight before the lines wrapped anew, it may have gone up whole:
      // the end was kept, and the lines under it are more.
      final above = top + cellSize.height <= seen;
      if (above
          ? shownSeen
          : top < seen + size.height &&
                _hides(layout, start, end, top - seen)) {
        final target = _revealedFrom(layout, start, end, top, most);
        if (target != _offset.pixels) _broughtMoved = true;
        _offset.correctBy(target - _offset.pixels);
      }
    }
    if (_countAhead(layout)) {
      // Counted above: what is in sight stays, as for a count between
      // frames.
      final above = layout.linesAbove - _seenAbove;
      if (above > 0) _offset.correctBy(above * cellSize.height);
      _seenAbove = layout.linesAbove;
      most = _measure(layout);
    }
    _seenLines = layout.lineCount;
    _offset.applyContentDimensions(0, most);
    _settleSideways();
    onLaidOut?.call();
    onMoved?.call();
    if (!layout.complete) _countLater();
  }

  /// [mdCommonIndents] of the last selection drawn, kept while it and the
  /// layout stand: a long one reads all its lines.
  (MdLayout, MdSelection, Map<int, int>)? _indents;

  Map<int, int> _indentsOf(MdLayout layout, MdSelection selection) {
    final kept = _indents;
    if (kept != null && identical(kept.$1, layout) && kept.$2 == selection) {
      return kept.$3;
    }
    final indents = mdCommonIndents(layout, selection);
    _indents = (layout, selection, indents);
    return indents;
  }

  /// The source line numbers in [gutter], for the lines [first] to
  /// [last]: quiet, from 1, to the right of their column, on the first
  /// line a source line is drawn on; none on the lines it wraps into. A
  /// line of a code file is a line of its source, never wrapped.
  void _paintNumbers(
    Canvas canvas,
    Offset offset,
    MdLayout layout,
    int first,
    int last,
    double top,
  ) {
    final cell = cellSize;
    final digits = '${_doc.sourceLines.length}'.length;
    final numbers = <String>[];
    var source = first < last ? layout.sourceLineOf(first) : first;
    final diff = _diff;
    final strip = <double>[];
    for (var i = first; i < last; i++) {
      final MdScreenLine(:continues, :room) = layout.line(i);
      if (i > first && !continues) source++;
      if (room) {
        numbers.add('');
        continue;
      }
      final y = offset.dy + i * cell.height - top;
      if (_picked case final picked?
          when source >= picked.first && source <= picked.last) {
        strip.add(y);
      }
      if (diff != null && source < diff.kinds.length) {
        final kind = diff.kinds[source];
        // Under the numbers too, and on each line it wraps into: the line
        // is marked from the edge.
        if (kind != MdChange.kept) {
          canvas.drawRect(
            Rect.fromLTWH(offset.dx, y, side + gutter, cell.height),
            Paint()
              ..isAntiAlias = false
              ..color = kind == MdChange.added
                  ? _glyphs.paint.added
                  : _glyphs.paint.removed,
          );
        }
        if (continues) {
          numbers.add(' ' * (digits + 2));
          continue;
        }
        final shown = diff.numbers[source];
        final number = shown > 0 ? '$shown' : '';
        final sign = switch (kind) {
          MdChange.added => '+',
          MdChange.removed => '-',
          MdChange.kept => ' ',
        };
        numbers.add('${number.padLeft(digits)} $sign');
        final x = offset.dx + side + (digits - number.length) * cell.width;
        for (var d = 0; d < number.length; d++) {
          canvas.drawParagraph(
            _glyphs.of(number[d], MdInk.quiet),
            Offset(x + d * cell.width, y),
          );
        }
        if (kind != MdChange.kept) {
          canvas.drawParagraph(
            _glyphs.of(sign, MdInk.quiet),
            Offset(offset.dx + side + (digits + 1) * cell.width, y),
          );
        }
        continue;
      }
      if (continues) {
        numbers.add(' ' * digits);
        continue;
      }
      final number = '${source + 1}';
      numbers.add(number.padLeft(digits));
      final x = offset.dx + side + (digits - number.length) * cell.width;
      for (var d = 0; d < number.length; d++) {
        canvas.drawParagraph(
          _glyphs.of(number[d], MdInk.quiet),
          Offset(x + d * cell.width, y),
        );
      }
    }
    for (final y in strip) {
      canvas.drawRect(
        Rect.fromLTWH(offset.dx, y, _pickedWide, cell.height),
        Paint()
          ..isAntiAlias = false
          ..color = _glyphs.paint.accent,
      );
    }
    _numbers = numbers;
  }

  /// How wide the strip by the lines [_picked] is.
  static const _pickedWide = 3.0;

  /// The strip under a table scrolled sideways, how much of it is in sight
  /// and where: of the owner's three signs that a table goes on past the
  /// edge, «В. Тонкая полоска под таблицей» (2026-12-23, task 445), between
  /// none and the edge fading out. In the lower half of [frame], the line of
  /// its bottom frame, at [top], so the table takes no line for it. It goes
  /// from the table's left frame, not from the view's edge, which an entry's
  /// table stands off («полоса начинается раньше таблицы. сделай, чтобы
  /// начиналась ровно под таблицей», the owner, 2026-12-23), and at the
  /// table's end comes to its right one. It is not dragged.
  void _paintStrip(Canvas canvas, double left, double top, MdScreenLine frame) {
    final whole = widthOf(frame.node);
    final room = textWidth;
    if (whole <= room) return;
    const thick = 4.0;
    // A frame's line goes through the middle of its cell, a point thick.
    double corner(String glyph) =>
        (frame.columns[frame.text.indexOf(glyph)] + 0.5) * cellSize.width;
    final from = corner('└') - 0.5;
    final to = room - (whole - corner('┘')) + 0.5;
    final way = math.max(thick, to - from);
    final width = math.max(thick, way * room / whole);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          left + from + (way - width) * sidewaysOf(frame.node) / (whole - room),
          top + cellSize.height - thick - 1,
          width,
          thick,
        ),
        const Radius.circular(thick / 2),
      ),
      Paint()..color = _glyphs.paint.strip,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final layout = _layout;
    if (layout == null) return;
    final canvas = context.canvas;
    final cell = cellSize;
    final top = viewTop;
    final first = math.max(0, (top / cell.height).floor());
    final last = math.min(
      layout.lineCount,
      ((top + size.height) / cell.height).ceil(),
    );
    final drawn = <String>[];
    canvas
      ..save()
      ..clipRect(offset & size);
    // A code file's text scrolled sideways goes under its numbers' column,
    // not over it.
    final gutter = this.gutter;
    if (gutter > 0) {
      canvas
        ..save()
        ..clipRect(
          Rect.fromLTRB(
            offset.dx + side + gutter,
            offset.dy,
            offset.dx + size.width,
            offset.dy + size.height,
          ),
        );
    }
    // Not smoothed: a cell is a fraction of a pixel wide, and the smoothed
    // edges of two cells' grounds left a seam of the ground between them
    // (the owner's question of 2026-11-11, «почему появились полосы?»).
    final background = Paint()..isAntiAlias = false;
    final selection = _selection;
    final chosen = _glyphs.paint.chosen.backgroundColor;
    var before = selection == null || selection.isEmpty
        ? null
        : mdSourceBefore(layout, first);
    final indents = selection == null || selection.isEmpty
        ? const <int, int>{}
        : _indentsOf(layout, selection);
    // A page of frames lays its lines out in whole cells from the left
    // edge, and what of the width is less than a cell is left on the
    // right; a frame's time takes it, so that it ends at the edge, as the
    // summary's times do: «почему у ответов отступ справа?» (the owner,
    // 2026-11-16).
    final slack = _doc.frames.isEmpty
        ? 0.0
        : math.max(0.0, size.width - 2 * side - layout.columns * cell.width);
    // What of the width is seen: a cell out of it, a line run on sideways
    // past the edge or scrolled under the numbers, is not drawn. A glyph
    // may reach a little past its own width: one a cell out of sight still
    // is.
    final seenLeft = offset.dx + (gutter > 0 ? side + gutter : 0);
    final seenRight = offset.dx + size.width;
    // The cells' grounds along a line, each kind in runs of one colour, a
    // rect a run: a dense log drew a rect a cell (task 35). Drawn at the
    // line's end, kind after kind in this order, the order a cell drew its
    // own grounds in.
    final ansiGrounds = _GroundRuns(background),
        foundGrounds = _GroundRuns(background),
        chosenCells = _GroundRuns(background),
        chosenText = _GroundRuns(background);
    final grounds = [ansiGrounds, foundGrounds, chosenCells, chosenText];
    for (var i = first; i < last; i++) {
      final line = layout.line(i);
      drawn.add(line.text);
      final y = offset.dy + i * cell.height - top;
      final x = offset.dx + left - sidewaysOf(line.node);
      final text = line.text;
      final table = _cells.isNotEmpty && line.node == _cellsNode
          ? line.table
          : null;
      final rows = table == null
          ? 0
          : layout.doc.nodes[line.node].table?.rows.length ?? 0;
      final own = mdOwnUnits(line);
      final taken = selection == null || selection.isEmpty
          ? null
          : mdTaken(layout, i, selection, indents, before);
      if (taken != null) before = taken.before;
      // The grounds first, then the characters: a ground drawn after a
      // character would cut what of it reaches into the next cell. A
      // frame's ground across the whole width, under the inset too.
      if (line.ground != MdGround.none) {
        canvas.drawRect(
          Rect.fromLTWH(offset.dx, y, size.width, cell.height),
          background..color = _glyphs.paint.groundOf(line.ground),
        );
      }
      if (_diff case final diff? when !line.room) {
        final source = layout.sourceLineOf(i);
        final kind = source < diff.kinds.length
            ? diff.kinds[source]
            : MdChange.kept;
        if (kind != MdChange.kept) {
          canvas.drawRect(
            Rect.fromLTWH(offset.dx, y, size.width, cell.height),
            background
              ..color = kind == MdChange.added
                  ? _glyphs.paint.added
                  : _glyphs.paint.removed,
          );
        }
      }
      final lit = flashOf(line);
      if (lit > 0) {
        canvas.drawRect(
          Rect.fromLTWH(offset.dx, y, size.width, cell.height),
          background
            ..color = _glyphs.paint.flash.withValues(
              alpha: _glyphs.paint.flash.a * lit,
            ),
        );
      }
      final glyphs = <(ui.Paragraph, Offset)>[];
      // Characters side by side in one ink, each fitting its cell, drawn in
      // one paragraph: a dense log drew a paragraph a cell, thousands a
      // frame (task 35). Spaces between them join the run; a run of one
      // is drawn as a cell.
      final run = StringBuffer();
      var runInk = 0, runLeft = 0.0, runEnd = 0, runBlanks = 0;
      var runAside = false;
      void endRun() {
        if (run.isEmpty) return;
        final text = run.toString();
        run.clear();
        runBlanks = 0;
        final whole = text.length == 1 ? null : _glyphs.run(text, runInk);
        if (whole != null) {
          glyphs.add((whole, Offset(runLeft, y)));
          return;
        }
        for (var k = 0; k < text.length; k++) {
          final char = text[k];
          if (char == ' ') continue;
          glyphs.add((
            _glyphs.of(char, runInk),
            Offset(runLeft + k * cell.width, y),
          ));
        }
      }

      // The end of the symbol drawn last: its operator's units after it
      // draw nothing of their own.
      var symbolTo = 0;
      var u = 0;
      while (u < text.length) {
        final column = line.columns[u];
        var v = u + 1;
        while (v < text.length && line.columns[v] == column) {
          v++;
        }
        final next = v < text.length ? line.columns[v] : line.width;
        var ink = line.inks[u];
        final pointed = _pointed;
        if (pointed != null && ink & MdInk.link != 0) {
          final source = line.sources[u];
          if (source >= pointed.start && source < pointed.end) {
            ink |= MdInk.pointed;
          }
        }
        // What the view draws after a line's characters, past [own]: a
        // frame's time, moved by [slack] to the edge.
        final aside = u >= own.to && line.sources[u] < 0;
        final left = x + column * cell.width + (aside ? slack : 0);
        final place = Rect.fromLTWH(
          left,
          y,
          (next - column) * cell.width,
          cell.height,
        );
        final seen = place.right > seenLeft && place.left < seenRight;
        // A log's ground of its ANSI escape codes.
        if (seen && ink & MdInk.ansi != 0) {
          final ground = _glyphs.paint.ansiColours(MdInk.ansiOf(ink)).ground;
          if (ground != null) ansiGrounds.add(place, ground);
        }
        if (seen && _found.isNotEmpty) {
          // Any part of a character found lights it: an emoji of joined
          // ones is found by its last too.
          int? at;
          for (var w = u; at == null && w < v; w++) {
            if (line.sources[w] >= 0) at = mdFoundAt(_found, line.sources[w]);
          }
          if (at != null) {
            final shown = _found[at] == _foundShown;
            if (shown) ink |= MdInk.foundShown;
            foundGrounds.add(
              place,
              shown ? _glyphs.paint.foundShown : _glyphs.paint.found,
            );
          }
        }
        if (seen &&
            table != null &&
            chosen != null &&
            _chosenAt(table, column, rows: rows)) {
          chosenCells.add(place, chosen);
        }
        if (taken != null && taken.units[u]) {
          if (seen && chosen != null) {
            chosenText.add(place, chosen);
            // On the selection's ground the words keep their own colour.
            ink &= ~MdInk.foundShown;
          }
        }
        // A TLA+ operator's symbol across its cells, in their middle; the
        // operator's own units drawn as written where its symbol is not
        // whole on the line.
        if (ink & MdInk.symbol != 0) {
          if (u < symbolTo) {
            u = v;
            continue;
          }
          if (ink & MdInk.symbolStart != 0) {
            var w = v;
            while (w < text.length &&
                line.inks[w] & (MdInk.symbol | MdInk.symbolStart) ==
                    MdInk.symbol) {
              w++;
            }
            if (tlaSymbols[text.substring(u, w)] case final symbol?) {
              endRun();
              final glyph = _glyphs.of(symbol, ink & ~_symbolInks);
              final span =
                  ((w < text.length ? line.columns[w] : line.width) - column) *
                  cell.width;
              glyphs.add((
                glyph,
                Offset(left + (span - glyph.longestLine) / 2, y),
              ));
              symbolTo = w;
              u = v;
              continue;
            }
          }
          ink &= ~_symbolInks;
        }
        final source = line.sources[u];
        final glyph =
            (source >= 0 ? _swaps[source] : null) ?? text.substring(u, v);
        final lined =
            _glyphs.paint.strikes(ink) || _glyphs.paint.underlines(ink);
        // A cell joins the run when it is the next of the line's cells,
        // one wide, in its place along the line.
        final joins =
            run.isNotEmpty &&
            column == runEnd &&
            next == column + 1 &&
            aside == runAside;
        if (glyph == ' ' && !lined) {
          // Draws nothing: within a run, a cell of it as wide as its
          // characters'.
          if (joins && _glyphs.fitsCell(' ', runInk)) {
            runBlanks++;
            runEnd = next;
          } else {
            endRun();
          }
          u = v;
          continue;
        }
        if (debugMdGridRuns &&
            !lined &&
            glyph != _brailleBlank &&
            next == column + 1 &&
            _glyphs.fitsCell(glyph, ink)) {
          // Out of sight on either side, as a glyph of its own is.
          if (left - cell.width >= seenRight ||
              left + 2 * cell.width <= seenLeft) {
            endRun();
            u = v;
            continue;
          }
          if (!joins || ink != runInk) {
            endRun();
            runInk = ink;
            runLeft = left;
            runAside = aside;
          }
          for (; runBlanks > 0; runBlanks--) {
            run.write(' ');
          }
          run.write(glyph);
          runEnd = next;
          u = v;
          continue;
        }
        endRun();
        if (glyph != ' ' && glyph != _brailleBlank) {
          glyphs.add((_glyphs.of(glyph, ink), Offset(left, y)));
        } else if (lined) {
          // A line runs on under a space between its words, but Flutter
          // draws none under a space alone: a no-break space takes it, as
          // the console's cells do. A blank braille cell is a space too.
          glyphs.add((_glyphs.of('\u00A0', ink), Offset(left, y)));
        }
        u = v;
      }
      endRun();
      for (final runs in grounds) {
        runs.end(canvas);
      }
      for (final (paragraph, at) in glyphs) {
        if (at.dx - cell.width >= seenRight ||
            at.dx + paragraph.longestLine + cell.width <= seenLeft) {
          continue;
        }
        canvas.drawParagraph(paragraph, at);
      }
      if (_look == MdLook.text &&
          line.table?.edge == MdTableEdge.bottom &&
          layout.sideways(line.node)) {
        _paintStrip(canvas, offset.dx + left, y, line);
      }
    }
    if (gutter > 0) {
      canvas.restore();
      _paintNumbers(canvas, offset, layout, first, last, top);
    } else {
      _numbers = const [];
    }
    canvas.restore();
    // The label is what was drawn, and a scroll lays nothing out: told here
    // of new lines in sight, it is read again after this very paint. With
    // no one to read it, it is not compared even.
    final heard = owner?.semanticsOwner != null && !listEquals(_drawn, drawn);
    _drawn = drawn;
    if (heard) markNeedsSemanticsUpdate();
    _glyphs.letGo();
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..label = _drawn.join('\n')
      ..textDirection = TextDirection.ltr;
  }
}

/// The target of a link written in a file of [folder]: a relative path made
/// whole from the folder, `.` and `..` gone, as Markdown reads it; anything
/// else — an address, a path from `/` or `~` — as written.
String mdLinkPath(String target, {required String folder}) {
  // A file's name and its line, `notes.md:12`, has no scheme: read as the
  // links read one (the review of task 226, round 2).
  if (consoleLinkHasScheme(target)) return target;
  if (target.startsWith('/') || target.startsWith('~')) {
    final mark = target.indexOf(_placeMark);
    return mark < 0
        ? target
        : target.substring(0, mark) + _placeOwnStops(target.substring(mark));
  }
  // The place after the name, `?…#…`, is the address's, not a folder's:
  // `?u=https://x` keeps its `//`, `?p=a/../b` its file (task 406, the
  // review of its design, finding 4).
  final mark = target.indexOf(_placeMark);
  final place = mark < 0 ? '' : _placeOwnStops(target.substring(mark));
  final name = mark < 0 ? target : target.substring(0, mark);
  final parts = <String>[];
  for (final part in '$folder/$name'.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return '/${parts.join('/')}$place';
}

final _placeMark = RegExp('[?#]');

/// [place] with the stops and commas at its end written `%2E` and `%2C`:
/// the link's own, `?d=..`, which a console path loses as a sentence's end
/// (the review of task 406, round 1, finding 3). Encoded, the address is
/// the same: the page's parameters and its section read them back.
String _placeOwnStops(String place) {
  final stops = _placeStops.firstMatch(place);
  if (stops == null) return place;
  final own = place
      .substring(stops.start)
      .replaceAll('.', '%2E')
      .replaceAll(',', '%2C');
  return place.substring(0, stops.start) + own;
}

final _placeStops = RegExp(r'[.,]+$');

/// The node of the first heading of [doc] whose anchor is [section], the
/// part of a link after `#`: its words as [mdSlug] makes them, its `%XX`
/// turned back (an address writes `#%D1%80…` for `#р…`) and any case.
/// Null when no heading has it.
int? mdHeadingNode(MdDoc doc, String section) {
  String decoded;
  try {
    decoded = Uri.decodeComponent(section);
  } on FormatException {
    decoded = section;
  } on ArgumentError {
    decoded = section;
  }
  final slug = decoded.toLowerCase();
  for (var n = 0; n < doc.nodes.length; n++) {
    final node = doc.nodes[n];
    if (node.kind != MdNodeKind.heading) continue;
    if (mdSlug(doc.sourceLines[node.firstLine]) == slug) return n;
  }
  return null;
}

/// The grounds of one kind under a line's cells, a rect a run of cells side
/// by side in one colour: the cells' own rects, joined. Kept till the line
/// ends and drawn then, after the kinds below it ([end]): a run of a kind
/// below may grow past where one of this kind starts, and drawn later
/// would cover it (the review of task 35, round 1).
final class _GroundRuns {
  _GroundRuns(this._paint);

  /// The paint the grounds are drawn with, its colour set for each.
  final Paint _paint;

  /// The runs that ended along the line, to be drawn.
  final _runs = <(Rect, Color)>[];

  Color? _colour;
  var _run = Rect.zero;

  /// [place], a cell's, takes [colour]: the run grows when it ends where
  /// [place] starts, in the same colour, and is kept otherwise.
  void add(Rect place, Color colour) {
    if (colour == _colour &&
        place.top == _run.top &&
        (place.left - _run.right).abs() < 1e-6) {
      _run = Rect.fromLTRB(_run.left, _run.top, place.right, _run.bottom);
      return;
    }
    _close();
    _colour = colour;
    _run = place;
  }

  void _close() {
    final colour = _colour;
    if (colour == null) return;
    _runs.add((_run, colour));
    _colour = null;
  }

  /// Draws the line's runs, and forgets them.
  void end(Canvas canvas) {
    _close();
    for (final (rect, colour) in _runs) {
      canvas.drawRect(rect, _paint..color = colour);
    }
    _runs.clear();
  }
}

/// The fling in flight in a [MdGridView], as its physics tells it.
final class MdFling {
  /// How far the fling goes from where it was last started, with nothing
  /// in its way: down the text above 0, up below; 0 with none, and once a
  /// finger drags the view. Read while the view scrolls.
  double way = 0;
}

/// The physics of the platform, telling [MdFling] how far each fling goes.
///
/// A fling is started anew, at its speed then, each time the scroll's
/// extent changes ([ScrollPosition.applyNewDimensions]): every layout while
/// lines are counted, so the way told shrinks as the fling slows down.
class _FlingPhysics extends ScrollPhysics {
  const _FlingPhysics(this._fling, {super.parent});

  final MdFling _fling;

  @override
  _FlingPhysics applyTo(ScrollPhysics? ancestor) =>
      _FlingPhysics(_fling, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final simulation = super.createBallisticSimulation(position, velocity);
    _fling.way = simulation == null ? 0 : _wayOf(position, velocity);
    return simulation;
  }

  /// A finger drags the view: a fling it caught has no way left. The drag
  /// scrolls, so the way told last would still be read.
  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    _fling.way = 0;
    return super.applyPhysicsToUserOffset(position, offset);
  }

  /// How far a fling at [velocity] goes when no edge is near, down above
  /// 0: the same physics asked with the edges far off, its stop found by
  /// steps.
  double _wayOf(ScrollMetrics position, double velocity) {
    const far = 1e9;
    final free = super.createBallisticSimulation(
      position.copyWith(
        minScrollExtent: position.pixels - far,
        maxScrollExtent: position.pixels + far,
      ),
      velocity,
    );
    if (free == null) return 0;
    const step = 1 / 60;
    var time = 0.0;
    while (!free.isDone(time) && time < 10) {
      time += step;
    }
    return free.x(time) - position.pixels;
  }
}
