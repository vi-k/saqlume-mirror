import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart' show prefersTextPresentation;

import '../core/model/picker_questions.dart';
import '../core/platform/platform_keys.dart';
import '../markdown/md_doc.dart';
import '../markdown/md_glyphs.dart' show MdPaint, codeToneColour;
import '../markdown/md_grid_view.dart' show MdGridView, mdLinkPath;
import '../markdown/md_inline.dart' show MdInk, mdRuns;
import '../markdown/md_layout.dart';
import '../shared/whole_commands.dart';
import 'console_file_menu.dart';
import 'console_link.dart';
import 'session_words.dart' show HeldTasks;
import 'task_files.dart';

/// A text of the field whose links open as History's do: a Command-click
/// on a link opens it, and on a path written bare, what it names, read
/// from the folders of the tasks [held] and from [folder] ([TaskFiles]).
/// The link under the mouse is underlined, as Claude Code
/// underlines its links in the console (2.1.323), and with Command held a
/// hand stands over it. «в сводке ссылки не работают» (the owner,
/// 2026-11-13), then «как консоль».
final class MarkedLinks extends StatefulWidget {
  const MarkedLinks({
    super.key,
    required this.text,
    required this.links,
    required this.folder,
    this.held,
    this.ownsAddress,
    this.onAddress,
    required this.builder,
  });

  final MarkedWords text;
  final ConsoleLinks links;

  /// The session's folder, which relative paths are read from.
  final String? folder;

  /// The tasks the session holds: a session names a file `put_file` laid
  /// in its task by its name alone, read from their folders before
  /// [folder], as History's page reads it. In the field it was read from
  /// [folder] alone, and the task's `requirements.md` did not open (task
  /// 226).
  final HeldTasks? held;

  /// Whether a link's address is its owner's to open: a Command-click on it
  /// calls [onAddress], as on History's page ([MdGridView.ownsAddress]). A
  /// tracker's `#12`.
  final bool Function(String address)? ownsAddress;

  /// Opens an address [ownsAddress] took.
  final ValueChanged<String>? onAddress;

  /// The text, the link [pointed] at underlined ([markedSpan]).
  final Widget Function(int? pointed) builder;

  @override
  State<MarkedLinks> createState() => _MarkedLinksState();
}

final class _MarkedLinksState extends State<MarkedLinks> {
  final _seeker = ConsoleFileMenuController();

  /// The selection's menu the field shows itself ([_selectionMenu]).
  final _selectionShown = ContextMenuController();

  /// Where the mouse is over the text, globally; null away from it.
  Offset? _hoverAt;

  /// The link under the mouse, by its number.
  int? _pointed;

  /// Whether Command is held: the hand over [_pointed]. The hand is the
  /// selection's cursor, not the spans': a paragraph takes a span whose
  /// cursor alone changed for the same ([TextSpan.compareTo]) and keeps
  /// the old one.
  var _command = false;

  /// Where a press with Command went down, until it comes up.
  Offset? _pressAt;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_keyChanged);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyChanged);
    _selectionShown.remove();
    super.dispose();
  }

  bool _keyChanged(KeyEvent event) {
    _point();
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _selectionShown.isShown) {
      _selectionShown.remove();
      return true;
    }
    return false;
  }

  void _hover(PointerEvent event) {
    _hoverAt = event.position;
    _point();
  }

  /// Takes [_pointed] anew, the link under [_hoverAt], and [_command].
  void _point() {
    final at = _hoverAt;
    final unit = at == null ? null : _unitUnder(at);
    final command = primaryHeld();
    final link = unit == null ? -1 : widget.text.linkOf[unit];
    final pointed = link < 0 ? null : link;
    if ((pointed == _pointed && command == _command) || !mounted) return;
    setState(() {
      _pointed = pointed;
      _command = command;
    });
  }

  /// The unit of [MarkedLinks.text] whose glyph is under [global].
  int? _unitUnder(Offset global) {
    final paragraph = _paragraphIn(context.findRenderObject());
    if (paragraph == null || !paragraph.attached) return null;
    final local = paragraph.globalToLocal(global);
    if (!(Offset.zero & paragraph.size).contains(local)) return null;
    final caret = paragraph.getPositionForOffset(local).offset;
    for (final offset in [caret, caret - 1]) {
      if (offset < 0) continue;
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + 1),
      );
      if (!boxes.any((box) => box.toRect().contains(local))) continue;
      return offset < widget.text.text.length ? offset : null;
    }
    return null;
  }

  /// What the unit under [global] names, as [_open] and [_offer] read it:
  /// [target], its link or a path the line holding it names, as the
  /// console finds one, read by [files]; with none, [codes], the words in
  /// backticks under it, which a task's folder still coming may hold. Null
  /// off the words, or on a section of a page the field does not show.
  ({TaskFiles files, String? target, List<String> codes})? _namedAt(
    Offset global,
  ) {
    final unit = _unitUnder(global);
    if (unit == null) return null;
    final text = widget.text;
    final folder = widget.folder;
    final held = widget.held;
    final files = TaskFiles(
      widget.links,
      session: folder,
      tasks: held == null ? null : () => held.folders,
      pending: held == null ? null : () => held.foldersPending,
    );
    final link = text.linkOf[unit];
    String? target;
    var codes = const <String>[];
    if (link >= 0) {
      final written = text.targets[link];
      // A section of a page the field does not show.
      if (written.startsWith('#')) return null;
      // A task's file is read from its folder, as History's page reads a
      // link's address, once the snapshots still coming are told.
      target = folder == null || files.readsAddress(written)
          ? written
          : mdLinkPath(written, folder: folder);
    } else {
      final words = text.text;
      // What was written: without the joiners that keep a command whole.
      codes = _codeRunsAt(text, unit).map(withoutJoiners).toList();
      target = codes
          .where(
            (run) =>
                widget.links.target(run, folder: folder) != null ||
                files.inTaskFolder(run),
          )
          .firstOrNull;
      if (target == null) {
        final start = unit == 0 ? 0 : words.lastIndexOf('\n', unit - 1) + 1;
        final end = words.indexOf('\n', unit);
        target = lineLinkAt(
          widget.links,
          withoutJoiners(words.substring(start, end < 0 ? words.length : end)),
          withoutJoiners(words.substring(start, unit)).length,
          folder: folder,
        );
      }
    }
    return (files: files, target: target, codes: codes);
  }

  /// The address of the link under [global] that is its owner's to open
  /// ([MarkedLinks.ownsAddress]); null on any other word.
  String? _ownedAt(Offset global) {
    final unit = _unitUnder(global);
    final link = unit == null ? -1 : widget.text.linkOf[unit];
    if (link < 0) return null;
    final written = widget.text.targets[link];
    return widget.ownsAddress?.call(written) ?? false ? written : null;
  }

  /// Opens what the unit under [global] names ([_ownedAt], [_namedAt]).
  void _open(Offset global) {
    if (_ownedAt(global) case final address?) {
      widget.onAddress?.call(address);
      return;
    }
    switch (_namedAt(global)) {
      case null:
        return;
      case (:final files, target: null, :final codes):
        files.followComing(_seeker, codes, global);
      case (:final files, :final target?, codes: _):
        files.follow(_seeker, target, global);
    }
  }

  /// The right button at [global]: the menu of what the unit under it
  /// names ([_namedAt]), as History's page offers it ([TaskFiles.offer]),
  /// a task's file from its folder, a task each for a name two or more of
  /// them have. The field offered no menu of a file (task 310). True when
  /// the press is the menu's.
  bool _offer(Offset global) {
    // No file: its menu is the selection's.
    if (_ownedAt(global) != null) return false;
    final named = _namedAt(global);
    if (named == null) return false;
    final taken = named.files.offer(
      _seeker,
      named.target,
      global,
      codes: named.target == null ? named.codes : const [],
      orElse: () => _selectionMenu(global),
    );
    if (taken) {
      // The selection's menu open goes: it stood beside the file's (the
      // review of task 310, round 1, finding 2).
      context.findAncestorStateOfType<SelectableRegionState>()?.hideToolbar();
      _selectionShown.remove();
    }
    return taken;
  }

  /// The selection's own menu at [global], its items and its look as its
  /// right button opens it: the press the file's menu took named nothing
  /// after all, its search found nothing, and the field showed no menu
  /// at all (the review of task 310, round 1, finding 1). A press outside
  /// it, an item chosen or Escape closes it.
  void _selectionMenu(Offset global) {
    if (!mounted) return;
    final region = context.findAncestorStateOfType<SelectableRegionState>();
    if (region == null) return;
    final items = [
      for (final item in region.contextMenuButtonItems)
        item.copyWith(
          onPressed: () {
            _selectionShown.remove();
            item.onPressed?.call();
          },
        ),
    ];
    if (items.isEmpty) return;
    _selectionShown.show(
      context: context,
      contextMenuBuilder: (context) => AdaptiveTextSelectionToolbar(
        anchors: TextSelectionToolbarAnchors(primaryAnchor: global),
        children: [
          for (final button in AdaptiveTextSelectionToolbar.getAdaptiveButtons(
            context,
            items,
          ))
            TapRegion(
              groupId: _selectionShown,
              onTapOutside: (_) => _selectionShown.remove(),
              child: button,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ConsoleFileMenu(
    links: widget.links,
    controller: _seeker,
    child: MouseRegion(
      opaque: false,
      onEnter: _hover,
      onHover: _hover,
      onExit: (_) {
        _hoverAt = null;
        _point();
      },
      // Inside the region, which takes a press for no one over it.
      child: RawGestureDetector(
        gestures: {
          _MenuPress: GestureRecognizerFactoryWithHandlers<_MenuPress>(
            () => _MenuPress(take: _offer, debugOwner: this),
            (press) => press.take = _offer,
          ),
        },
        child: Listener(
          onPointerDown: (event) {
            final keys = HardwareKeyboard.instance;
            final primary = event.buttons == kPrimaryButton;
            _pressAt = primary && primaryHeld(keys) ? event.position : null;
          },
          onPointerUp: (event) {
            final at = _pressAt;
            _pressAt = null;
            if (at != null && (event.position - at).distance <= kTouchSlop) {
              _open(at);
            }
          },
          onPointerCancel: (_) => _pressAt = null,
          // The text under a selection area stands in a region of its own
          // with the selection's cursor ([Text]), over this one.
          child: DefaultSelectionStyle.merge(
            mouseCursor: _pointed != null && _command
                ? SystemMouseCursors.click
                : null,
            child: widget.builder(_pointed),
          ),
        ),
      ),
    ),
  );
}

/// The right button's press over the words that [take] takes for
/// the file menu ([_MarkedLinksState._offer]), won before the press reaches the
/// selection's own: its menu, Copy and Select All, stood over the file's,
/// and the word under it was chosen. A press [take] leaves goes on to the
/// selection, as before (task 310).
final class _MenuPress extends OneSequenceGestureRecognizer {
  _MenuPress({required this.take, super.debugOwner})
    : super(allowedButtonsFilter: (buttons) => buttons == kSecondaryButton);

  /// Whether the menu took the press at this point on the screen.
  bool Function(Offset global) take;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (!take(event.position)) return;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'file menu press';
}

/// The first paragraph at or under [object].
RenderParagraph? _paragraphIn(RenderObject? object) {
  if (object == null || object is RenderParagraph) {
    return object as RenderParagraph?;
  }
  RenderParagraph? found;
  object.visitChildren((child) => found ??= _paragraphIn(child));
  return found;
}

/// The words in code's ink ([MdInk.code]) around [unit] of [text], without
/// the spaces at their ends, over a line the layout broke them at: what a
/// path in backticks was, its backticks gone; then the words of the line
/// alone. Nothing outside code.
///
/// A path in backticks may hold spaces, as the console's pattern's may not
/// before its first dot (the owner, 2026-11-24). A break the layout made
/// stands for a space, where the words broke; the caller asks the disk.
List<String> _codeRunsAt(MarkedWords text, int unit) {
  final words = text.text;
  final inks = text.inks;
  bool code(int at) =>
      at >= 0 && at < inks.length && inks[at] & MdInk.code != 0;
  bool breakAt(int at) =>
      at >= 0 && at < words.length && words.codeUnitAt(at) == 0x0A;
  if (!code(unit)) return const [];
  var lineStart = unit;
  while (code(lineStart - 1)) {
    lineStart--;
  }
  var lineEnd = unit + 1;
  while (code(lineEnd)) {
    lineEnd++;
  }
  var start = lineStart;
  while (breakAt(start - 1) && code(start - 2)) {
    start -= 2;
    while (code(start - 1)) {
      start--;
    }
  }
  var end = lineEnd;
  while (breakAt(end) && code(end + 1)) {
    end += 2;
    while (code(end)) {
      end++;
    }
  }
  return {
    words.substring(start, end).replaceAll('\n', ' ').trim(),
    words.substring(lineStart, lineEnd).trim(),
  }.where((run) => run.isNotEmpty).toList();
}

/// A text read as markdown: what the file view draws of it, the marks
/// gone, and the ink ([MdInk]) of each of its units. [linkOf] says, for
/// each unit, which of [targets] its link goes to: -1 outside every link.
typedef MarkedWords = ({
  String text,
  List<int> inks,
  List<int> linkOf,
  List<String> targets,
});

/// [source] read as markdown and laid out [columns] wide as the file view
/// lays it out ([MdLayout], [MdLook.text]): the marks gone, a heading's
/// `#`s with them, a quote's `>` a bar, its lines one to a line of text.
/// Blocks a blank line apart stand a paragraph apart.
///
/// Two things unlike a file, both as Claude Code shows the owner's words.
/// A table stays as written: «тогда таблицы тоже не рисуй. пусть будет как
/// в claude» (the owner, 2026-11-11). A line break stays a line break,
/// where a file makes it a space: the owner's message keeps the lines he
/// typed.
///
/// The tasks' numbers and the routines' keys [numbers] knows are links, as
/// on the Conversation's page.
MarkedWords markedWords(String source, int columns, {MdNumberLinks? numbers}) {
  // A picker answer's questions in their own colour: «в истории и сводке
  // в строке после пикера сделай вопрос со стрелкой другим цветом» (the
  // owner, 2026-11-13). Each «question: answer», the pairs a quiet «; »
  // apart, as the helper glues them: «стрелки «→» и тихого « / » между
  // вопросами больше нет» (the owner's task 209, 2026-12-08). A message
  // of lines keeps its ` / ` ([onOneLine]).
  final said = pickerLines(
    unmarkQuestions(pickerColons(source.replaceAll(_lineBreak, '  \n'))),
    lineBreak: _pickerJoint,
  );
  final doc = MdDoc.parse(said.text, numbers: numbers);
  final layout = MdLayout(doc, look: MdLook.text, columns: columns);
  bool asked(int source) => said.questions.any(
    (question) => source >= question.start && source < question.end,
  );
  final joints = [
    for (final question in said.questions.skip(1))
      if (question.start >= _pickerJoint.length &&
          said.text.startsWith(
            _pickerJoint,
            question.start - _pickerJoint.length,
          ))
        question.start - _pickerJoint.length,
  ];
  int markOf(int source) => asked(source)
      ? MdInk.question
      : joints.any(
          (joint) => source >= joint && source < joint + _pickerJoint.length,
        )
      ? MdInk.quiet
      : 0;
  final text = StringBuffer();
  final inks = <int>[];
  final linkOf = <int>[];
  final targets = <String>[];
  // A link by its node and its run there: its number in [targets].
  final places = <(int, int), int>{};
  void add(String words, List<int> wordInks, [List<int>? wordLinks]) {
    if (text.isNotEmpty || inks.isNotEmpty) {
      text.write('\n');
      inks.add(0);
      linkOf.add(-1);
    }
    text.write(words);
    inks.addAll(wordInks);
    linkOf.addAll(wordLinks ?? List.filled(words.length, -1));
  }

  // The link whose words hold [source] in [node], as History finds it.
  int linkAt(int node, int source, int ink) {
    if (ink & MdInk.link == 0 || source < 0) return -1;
    for (final (index, run) in mdRuns(doc, node).indexed) {
      final target = run.target;
      if (target == null || !run.sources.contains(source)) continue;
      return places[(node, index)] ??= (targets..add(target)).length - 1;
    }
    return -1;
  }

  for (var index = 0; index < layout.lineCount; index++) {
    final line = layout.line(index);
    final node = doc.nodes[line.node];
    final own = index - layout.firstLineOf(line.node);
    if (node.kind != MdNodeKind.table || own < 0) {
      add(
        line.text,
        [
          for (var i = 0; i < line.inks.length; i++)
            line.inks[i] | markOf(line.sources[i]),
        ],
        [
          for (var i = 0; i < line.inks.length; i++)
            linkAt(line.node, line.sources[i], line.inks[i]),
        ],
      );
    } else if (own == 0) {
      final written = doc.text
          .substring(node.start, node.end)
          .replaceAll(_beforeBreak, '\n');
      add(written, List.filled(written.length, 0));
    }
  }
  return _wholeCommands((
    text: '$text',
    inks: List.unmodifiable(inks),
    linkOf: List.unmodifiable(linkOf),
    targets: List.unmodifiable(targets),
  ));
}

/// [text] with what keeps each command whole as drawn ([commandMarks]),
/// in the slash's ink and link: the paragraph wraps a command cut short
/// ([onOneLine]) before its slash, never after it (the owner's task 257).
/// What is put in is units of the text, so that the paragraph's offsets
/// stay its units; a copy goes out without them ([CopiedAsWritten]), and so
/// does what a Command-click looks for ([_MarkedLinksState._open]).
MarkedWords _wholeCommands(MarkedWords text) {
  final marks = commandMarks(text.text);
  if (marks.isEmpty) return text;
  final said = StringBuffer();
  final inks = <int>[];
  final linkOf = <int>[];
  var from = 0;
  void keep(int to) {
    said.write(text.text.substring(from, to));
    inks.addAll(text.inks.sublist(from, to));
    linkOf.addAll(text.linkOf.sublist(from, to));
    from = to;
  }

  for (final mark in marks) {
    keep(mark.at);
    said.write(mark.what);
    inks.add(text.inks[mark.slash]);
    linkOf.add(text.linkOf[mark.slash]);
  }
  keep(text.text.length);
  return (
    text: '$said',
    inks: List.unmodifiable(inks),
    linkOf: List.unmodifiable(linkOf),
    targets: text.targets,
  );
}

/// The spaces at a line's end, which the hard breaks above put there.
final _beforeBreak = RegExp(r'[ \t]+\n');

/// The owner's message without the lines Claude Code wraps a pasted text
/// in, `<pasted_content id="…">` and its closing one: «почему я вижу в
/// промпте строку `<pasted_content>`? что это такое?» (the owner,
/// 2026-11-11). The pasted text stays.
String unpasted(String message) => message.replaceAll(_pasteTag, '');

/// A line of a paste's tag alone, its line break with it.
final _pasteTag = RegExp(
  r'^[ \t]*</?pasted_content(?:\s[^>\n]*)?>[ \t]*(?:\n|$)',
  multiLine: true,
);

/// The columns a message is laid out in to be put on one line ([onOneLine]):
/// wider than any line the owner writes, so that only the lines he broke
/// stand apart.
const markedWide = 1 << 14;

/// What stands between two lines put on one ([onOneLine]): «склеивай строки
/// предварительно в одну строку через /» (the owner, 2026-11-28).
const _lineJoint = ' / ';

/// What stands between two questions of a picker answer ([markedWords]), as
/// the helper glues them: «пары разделены «; »» (the owner's task 209).
const _pickerJoint = '; ';

/// [text], laid out [_wide], on one line: its lines and its paragraphs a
/// quiet [_lineJoint] apart, each without the spaces at its ends, a rule's
/// line left out. For the owner's messages cut short: «в многострочных
/// промптах, если они сокращаются - склеивай строки предварительно в одну
/// строку через /» (the owner, 2026-11-28).
MarkedWords onOneLine(MarkedWords text) {
  final words = text.text;
  final said = StringBuffer();
  final inks = <int>[];
  final linkOf = <int>[];
  var start = 0;
  while (start <= words.length) {
    var end = words.indexOf('\n', start);
    if (end < 0) end = words.length;
    var from = start, to = end;
    while (from < to && words[from].trim().isEmpty) {
      from++;
    }
    while (to > from && words[to - 1].trim().isEmpty) {
      to--;
    }
    final line = words.substring(from, to);
    if (line.isNotEmpty && !_ruleOnly.hasMatch(line)) {
      if (said.isNotEmpty) {
        said.write(_lineJoint);
        inks.addAll(List.filled(_lineJoint.length, MdInk.quiet));
        linkOf.addAll(List.filled(_lineJoint.length, -1));
      }
      said.write(line);
      inks.addAll(text.inks.sublist(from, to));
      linkOf.addAll(text.linkOf.sublist(from, to));
    }
    start = end + 1;
  }
  return (
    text: '$said',
    inks: List.unmodifiable(inks),
    linkOf: List.unmodifiable(linkOf),
    targets: text.targets,
  );
}

/// A rule's line, as the layout draws one.
final _ruleOnly = RegExp(r'^─+$');

/// [text] in [style], each piece in its ink as the file view draws it
/// ([MdGlyphs.styleOf]). Its paragraphs stand [paragraphGap] of a line apart:
/// the empty line between them in a type that much of [style]'s size. The
/// words of the link [pointed] at, by its number in [MarkedWords.targets],
/// are underlined: the mouse is over it ([MarkedLinks]).
TextSpan markedSpan(
  MarkedWords text,
  TextStyle style,
  MdPaint paint, {
  int? pointed,
}) {
  final words = text.text;
  final end = words.length;
  bool gapAt(int at) => at + 1 < end && words.startsWith('\n\n', at);
  int inkAt(int unit) =>
      text.inks[unit] |
      (pointed != null &&
              text.linkOf[unit] == pointed &&
              text.inks[unit] & MdInk.link != 0
          ? MdInk.pointed
          : 0);
  final pieces = <InlineSpan>[];
  var at = 0;
  while (at < end) {
    if (gapAt(at)) {
      pieces.addAll(_paragraphGap(style));
      at += 2;
      continue;
    }
    final ink = inkAt(at);
    var next = at + 1;
    while (next < end && inkAt(next) == ink && !gapAt(next)) {
      next++;
    }
    pieces.add(
      TextSpan(
        text: words.substring(at, next),
        style: ink == 0 ? null : _inked(style, ink, paint),
      ),
    );
    at = next;
  }
  return TextSpan(children: pieces);
}

/// The gap between two paragraphs: a line break, and an empty line in a
/// type [paragraphGap] the size of [style]'s, as high as
/// that much of one of its lines.
List<InlineSpan> _paragraphGap(TextStyle style) => [
  const TextSpan(text: '\n'),
  TextSpan(
    text: '\n',
    style: TextStyle(fontSize: (style.fontSize ?? 12) * paragraphGap),
  ),
];

/// [style] in [ink], as the file view's glyphs wear it
/// ([MdGlyphs.styleOf]), the line's own colour where the ink has none.
TextStyle _inked(TextStyle style, int ink, MdPaint paint) {
  var inked = style;
  if (ink & MdInk.heading != 0) {
    inked = inked.copyWith(color: paint.heading.color);
  }
  if (ink & (MdInk.code | MdInk.codeBlock) != 0) {
    inked = inked.copyWith(color: paint.code.color);
  } else if (ink & MdInk.quiet != 0 && ink & MdInk.heading == 0) {
    inked = inked.copyWith(color: paint.marker.color);
  }
  if (codeToneColour(MdInk.toneOf(ink), paint.brightness) case final tone?) {
    inked = inked.copyWith(color: tone);
  }
  // A picker's question in the page's colour, not bold, with the page's
  // colours: «в шапке тоже крась бирюзовым» (the owner's task 100,
  // 2026-12-05); bold in the line's own with none.
  final question = ink & MdInk.question != 0;
  final coloured = question && paint.frameInks != null;
  if (coloured) inked = inked.copyWith(color: paint.question);
  if (paint.claudeLinks &&
      ink & MdInk.link != 0 &&
      ink & (MdInk.code | MdInk.codeBlock) == 0) {
    inked = inked.copyWith(color: paint.link.color);
  }
  final lines = <TextDecoration>[
    ?style.decoration,
    if (paint.underlines(ink)) TextDecoration.underline,
    if (ink & MdInk.strike != 0) TextDecoration.lineThrough,
  ];
  final bold = ink & (MdInk.bold | MdInk.heading) != 0 || question && !coloured;
  return inked.copyWith(
    fontWeight: bold ? paint.bold.fontWeight : null,
    fontVariations: bold ? paint.bold.fontVariations : null,
    fontStyle: ink & (MdInk.italic | MdInk.title) != 0
        ? FontStyle.italic
        : null,
    decoration: lines.isEmpty ? null : TextDecoration.combine(lines),
    // A line under or through a piece in the piece's own colour, not the
    // theme's.
    decorationColor: inked.color,
  );
}

/// [style] for a line's sign [mark]: a symbol Unicode gives both a text and
/// an emoji form in its text form, as History's grid draws it
/// (`styleOfGlyph`) — the answers' ⏺ in Apple Symbols, not Apple Color
/// Emoji's colour square.
TextStyle signStyle(String mark, TextStyle style, MdPaint paint) {
  final runes = mark.runes;
  if (runes.isEmpty || !prefersTextPresentation(runes.first, null)) {
    return style;
  }
  return style.copyWith(
    fontFamilyFallback: paint.font.textPresentationFallback,
  );
}

/// How far apart the paragraphs of [markedSpan] stand, of a line of its
/// type: «исключение: в сводке везде отступы между абзацами в 0.5 от высоты
/// строки» (the owner, 2026-11-16).
const paragraphGap = 0.5;

/// A line break inside a paragraph, read as a hard one.
final _lineBreak = RegExp(r'(?<=\S)[ \t]*\n(?=[ \t]*\S)');
