import 'dart:typed_data';

import 'md_inline.dart';
import 'md_text.dart';

/// How a markdown text is drawn: its [source] as written, every mark kept,
/// or as [text], the marks gone. See
/// `docs/records/2026-11-10-md-grid-design.md`. A file's [changes] since
/// its last commit are its source with its lines marked (task 27): the
/// grid draws them as [source].
enum MdLook { source, text, changes }

/// What a node of a markdown text is.
enum MdNodeKind { paragraph, heading, code, rule, table }

/// The list marker that starts an item, as written, at [column] of its
/// line (after a quote's `>`s) and at [start] in the source; [task] null
/// unless `[ ]` (false) or `[x]` (true) follows it.
final class MdItemMark {
  const MdItemMark(
    this.marker, {
    required this.column,
    required this.start,
    this.task,
  });

  final String marker;
  final int column;
  final int start;
  final bool? task;
}

/// A picture of a line of pictures ([MdNode.pictures]): its [address] as
/// written, its caption [alt], empty when it has none, and where a
/// Command-click on it leads, [target]: the address of a link around it, or
/// its own. It stands at [start]..[end] of the source.
typedef MdPicture = ({
  String address,
  String alt,
  String target,
  int start,
  int end,
});

/// A block of a markdown text with where it stands in the source: what
/// the text view lays out as one, and what a selection and a copy find
/// their way back to the source by.
final class MdNode {
  const MdNode({
    required this.kind,
    required this.firstLine,
    required this.lineCount,
    required this.start,
    required this.end,
    this.quotes = 0,
    this.item,
    this.indent = 0,
    this.gapBefore = false,
    this.level = 0,
    this.table,
    this.content = const [],
    this.pictures = const [],
  });

  final MdNodeKind kind;

  /// The source lines it takes: from [firstLine], [lineCount] of them.
  final int firstLine, lineCount;

  /// Its source offsets, [end] exclusive and before the last line's break.
  final int start, end;

  /// How deep in quotes it stands: the `>`s before it.
  final int quotes;

  /// The marker of the item it starts, on its first line.
  final MdItemMark? item;

  /// Its hanging indent in columns: the content column of the items it is
  /// in, after a quote's `>`s.
  final int indent;

  /// Whether a blank source line stands before it.
  final bool gapBefore;

  /// A heading's level, 1 to 6; 0 for any other node.
  final int level;

  final MdTable? table;

  /// Per source line, the offsets of its content: after the quote's and the
  /// list's marks and the spaces before it, a heading's words without their
  /// `#`s, a fence's code without the fence's own lines.
  final List<({int start, int end})> content;

  /// The pictures of a source line that holds nothing else, a node of its
  /// own, in a doc read with them ([MdDoc.pictures]); none for any other.
  final List<MdPicture> pictures;
}

/// Which `#N` written in prose is a link, and its address: [target] gives
/// one for a number, or null for a number that stays words. Read where
/// the prose is told from code, links and addresses written bare, so a
/// number in another link is never one, nor in code with other words (task
/// 159: «оставить ссылкой, но выводить только в виде #NNN», and codex's
/// review of it); a code span that is the number whole, `#12` in
/// backticks, is one.
/// Only a number whose `#` stands where [at] takes its offset in the text
/// links, all of them when [at] is null; one written `\#12` is words. Two
/// are equal when their [key]s are: what [target] and [at] know, as a
/// value.
final class MdNumberLinks {
  const MdNumberLinks(
    this.target, {
    required this.key,
    this.at,
    this.together,
    this.routine,
    this.names = const [],
  });

  final String? Function(int number) target;

  /// The address of the routine written `@key`, or null for a word that
  /// names none (task 426). None: no `@` links.
  final String? Function(String key)? routine;

  /// The names a number or a routine's key may stand after, `tez#41`,
  /// `tez #41` and `tez@check-mail`: the link is the name and the number
  /// together (task 527). None: a name is a word like any.
  final List<MdLinkName> names;

  /// Whether a number at this offset of the text may link: the words of
  /// the page's own, not a quote of the owner's (codex's review of task
  /// 159). All of them when null.
  final bool Function(int source)? at;

  /// Whether a project's name at [name] and the number at [number] are of
  /// one piece of the text, and the name may be the number's: not of two
  /// suggestions, a line each of one paragraph (the review of task 622).
  /// Always when null.
  final bool Function(int name, int number)? together;

  /// Another value whenever [target], [at] or [together] may answer
  /// otherwise.
  final Object? key;

  @override
  bool operator ==(Object other) => other is MdNumberLinks && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// A project's name as [MdNumberLinks.names] has it: the project the page's
/// words are written in ([own]), or another.
final class MdLinkName {
  MdLinkName(this.name, {required this.own, required this.target, this.routine})
    : folded = name.toLowerCase();

  final String name;

  /// [name] as it is looked for: letters alike in either case.
  final String folded;

  final bool own;

  /// The address of task [number] of the project, or null when its tracker
  /// has none.
  final String? Function(int number) target;

  /// The address of its routine of [key], or null.
  final String? Function(String key)? routine;
}

/// A markdown text read into [nodes], each knowing its place in [text].
///
/// Blocks are read as [readMarkdown] reads lines, with what the text view
/// needs over it: items nested by their indent, a paragraph's lines and an
/// item's continuation gathered, reference definitions. Code indented by
/// four spaces and headings underlined with `===` or `---` are not read:
/// an agent's indent continues an item, and `---` under a line is a rule.
final class MdDoc {
  MdDoc._(
    this.text,
    this.sourceLines,
    this.lineStarts,
    this.blocks,
    this.nodes,
    this.references,
    this.frames, {
    this.hidesComments = false,
    this.pictures = false,
    this.numbers,
    this.plain = false,
    this.language,
    this.tones,
    this.symbols = false,
    this.looks,
    this.inks,
  });

  /// [text] read, its parts from each of [frames] on drawn in that frame;
  /// its HTML comments left out of [nodes] when [hideComments]
  /// ([hidesComments]); a `#N` in its prose a link as [numbers] gives one;
  /// its lines of pictures nodes of their own with [pictures].
  factory MdDoc.parse(
    String text, {
    List<MdFrame> frames = const [],
    bool hideComments = false,
    bool pictures = false,
    MdNumberLinks? numbers,
  }) => _Reader(
    text,
    hideComments: hideComments,
    pictures: pictures,
    numbers: numbers,
  ).read(List.unmodifiable(frames));

  /// [text] as plain lines, no mark read in them: a text file, drawn in
  /// the [MdLook.source] look line for line as written, a line wider than
  /// the view wrapped. Each line is a node of its own.
  ///
  /// A code file's text has its [language], and its lines are not wrapped
  /// but scrolled sideways together; [tones], one a unit of [text], colour
  /// it once they are cut ([codeTonesAway]). A text file's [looks] are
  /// its ANSI escape codes' ([mdAnsiRead]), the codes gone from [text]; a
  /// markdown file's changes have its [inks].
  factory MdDoc.plain(
    String text, {
    String? language,
    Uint8List? tones,
    bool symbols = false,
    Uint16List? looks,
    Int32List? inks,
  }) {
    final lines = text.isEmpty ? <String>[] : text.split('\n');
    if (text.endsWith('\n') && lines.isNotEmpty) lines.removeLast();
    final starts = <int>[];
    var at = 0;
    for (final line in lines) {
      starts.add(at);
      at += line.length + 1;
    }
    return MdDoc._(
      text,
      List.unmodifiable(lines),
      List.unmodifiable(starts),
      List.unmodifiable([
        for (var i = 0; i < lines.length; i++)
          MdLine(
            line: i,
            text: lines[i],
            kind: MdLineKind.plain,
            spans: [MdSpan(lines[i], MdMark.text)],
          ),
      ]),
      List.unmodifiable([
        for (var i = 0; i < lines.length; i++)
          MdNode(
            kind: MdNodeKind.paragraph,
            firstLine: i,
            lineCount: 1,
            start: starts[i],
            end: starts[i] + lines[i].length,
            content: [(start: starts[i], end: starts[i] + lines[i].length)],
          ),
      ]),
      const {},
      const [],
      plain: true,
      language: language,
      tones: tones != null && tones.length == text.length ? tones : null,
      symbols: symbols,
      looks: looks != null && looks.length == text.length ? looks : null,
      inks: inks != null && inks.length == text.length ? inks : null,
    );
  }

  final String text;

  /// The text's lines, without their breaks.
  final List<String> sourceLines;

  /// The offset of each source line in [text].
  final List<int> lineStarts;

  /// The source line [offset] is on, 0 for the first.
  int lineOf(int offset) {
    var low = 0, high = lineStarts.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (lineStarts[middle] <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The text as [readMarkdown] reads it: what the source view draws.
  final List<MdBlock> blocks;

  final List<MdNode> nodes;

  /// The index of the node that begins at source offset [start]; null when
  /// none does.
  int? nodeFrom(int start) {
    var low = 0, high = nodes.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      final at = nodes[middle].start;
      if (at == start) return middle;
      if (at < start) {
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return null;
  }

  /// `[label]: target` definitions by their label lowercased; their lines
  /// make no node.
  final Map<String, String> references;

  /// Which `#N` in the prose is a link, and to where; none when left null.
  final MdNumberLinks? numbers;

  /// The frames its parts are drawn in, by their starts in order; none for
  /// a file or an answer.
  final List<MdFrame> frames;

  /// Whether the unit at [source] may be any link: not in a frame drawn
  /// without them ([MdFrame.links]), where only a number of [numbers] is.
  bool linksAt(int source) {
    var low = 0, high = frames.length - 1;
    MdFrame? frame;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (frames[middle].start <= source) {
        frame = frames[middle];
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return frame?.links ?? true;
  }

  /// Whether an HTML comment on lines of its own makes no node: a file's
  /// view hides it in the text look and shows it in the source one, as
  /// written. «прячь комментарии в режиме Текст, в Исходнике пусть
  /// остаются» (the owner, task 77, 2026-12-04). A conversation, a
  /// session's words and the tracker's feed keep it: they have no source
  /// look to show it in.
  ///
  /// Such a comment opens with `<!--` first on its line and ends on the
  /// line its `-->` stands on, as CommonMark reads it. It is text when no
  /// `-->` closes it, when words follow the `-->`, when a fence stands in
  /// it or a table runs out of it: none hides what it should not. A text of
  /// comments alone keeps them, for the source look draws a node's lines
  /// and would have none to draw.
  final bool hidesComments;

  /// Whether its pictures are to be shown (task 517), a file's in its tab: a
  /// source line of nothing but pictures is a node of its own
  /// ([MdNode.pictures]), and a picture with no caption is drawn by its
  /// file's name ([MdRun.standIn]).
  final bool pictures;

  /// Whether it was read as plain lines ([MdDoc.plain]).
  final bool plain;

  /// A code file's language, a Prism name: its lines are drawn as code
  /// ([MdDoc.plain]).
  final String? language;

  /// A code file's tones ([CodeTone]), one a unit of [text]; none until
  /// they are cut, or when they are not.
  final Uint8List? tones;

  /// Whether a code file's TLA+ operators are drawn as their symbols
  /// (`tlaSymbols`): its tab's «Symbols».
  final bool symbols;

  /// The number of the look of ANSI escape codes ([mdAnsiLook]) each unit
  /// of a text file's [text] is drawn in; none when it had no code.
  final Uint16List? looks;

  /// The inks ([MdInk]) each unit of [text] is drawn in, read elsewhere
  /// (`mdSourceInks`): the lines of a markdown file and of its commit
  /// together, which make no markdown of their own.
  final Int32List? inks;

  /// What its later readers keep for it: work its width does not change.
  final cache = MdDocCache();
}

/// What a doc's readers keep for it ([MdDoc.cache]): work over the whole
/// doc ([whole]), done once, and a part's, a line's or a node's
/// ([putIfAbsent]), the last [most] used of them. A part's work let go is
/// done again when asked for, the same: dragging the thumb down a log of
/// 140 thousand lines kept every line drawn and grew the window by 800 MB
/// (task 35).
final class MdDocCache {
  /// How many parts' works are kept: a screen's lines and a margin many
  /// times over.
  static const most = 4096;

  final _whole = <Object, Object>{};
  final _parts = <Object, Object>{};

  /// How many works are kept.
  int get length => _whole.length + _parts.length;

  /// The work over the whole doc under [key], made by [make] once and kept
  /// while the doc lives.
  Object whole(Object key, Object Function() make) =>
      _whole.putIfAbsent(key, make);

  /// A part's work under [key], made by [make] when not kept; the one kept
  /// longest unused is let go past [most].
  Object putIfAbsent(Object key, Object Function() make) {
    final kept = _parts.remove(key);
    if (kept != null) return _parts[key] = kept;
    final made = make();
    _parts[key] = made;
    if (_parts.length > most) _parts.remove(_parts.keys.first);
    return made;
  }
}

/// A part of a doc drawn in a frame of its own, from [start] to the next
/// frame's: an entry of a session's conversation, as Claude Code draws its
/// messages (the owner's word of 2026-11-12). Its [mark] stands in the first
/// column of its first line and its lines [lead] columns in; [aside] on the
/// right of its first line, which with the line after it stops before it;
/// every line it draws, blank ones too, on the prompt's ground when
/// [ground]; its text in [ink] too, and each of its [spans] in that span's
/// ink besides. Two frames have a plain line between them, unless the
/// second is [close] under the first. Drawn in the text look; the source
/// look draws none.
/// What a frame's lines stand on ([MdFrame.ground]): nothing, the owner's
/// words' ground, a task's band, or a step's, as «История 2» draws them
/// (the owner, 2026-11-23: «добавь цвета фона. сделай цвета как в Истории
/// 2. это касается задачи, сейчас и промптов. ответы не трогай»).
abstract final class MdGround {
  static const none = 0, said = 1, task = 2, step = 3;
}

final class MdFrame {
  const MdFrame({
    required this.start,
    this.mark,
    this.ink = 0,
    this.markInk = 0,
    this.ground = MdGround.none,
    this.aside,
    this.spans = const [],
    this.close = false,
    this.room = 0,
    this.links = true,
    this.hang = 0,
    this.unsaid = const [],
  });

  /// How far in a frame's lines stand.
  static const lead = 2;

  /// How many columns its first lines stop before its [aside].
  static const beforeAside = 2;

  /// The source offset its parts start at.
  final int start;
  final String? mark;
  final int ink;

  /// What its [mark] wears over its [ink], its words not: a picker
  /// question's `?` in the questions' colour and bold, «знак вопроса от
  /// пикера в Беседе сделать тоже бирюзовым», «и сделай знак вопроса
  /// жирным» (the owner's task 120, 2026-12-05).
  final int markInk;

  /// What its lines stand on, all of its width ([MdGround]).
  final int ground;
  final String? aside;

  /// Source ranges of its text, [start, end), each drawn in its [ink] over
  /// the rest: the question of a picker answer in [MdInk.question].
  final List<({int start, int end, int ink})> spans;

  /// Whether it stands right under the frame before it, with no plain line
  /// between: History's step under its task or the step before it.
  final bool close;

  /// How many blank lines it draws before its words, its [mark] and [aside]
  /// on the first of them, on its [ground]: room for what its owner puts
  /// over the page there, as a tracker entry's pictures, «картинку сделай
  /// наверху, подпись внизу» (the owner, 2026-11-28).
  final int room;

  /// Whether its addresses and paths are links. History's ways to go on
  /// are not: a press on one is the way's, and a link or a path in its
  /// words is drawn as words and opens nothing, «в подсказках не открывать
  /// ссылки и файлы» (the owner's task 66, 2026-12-02). A number that
  /// [MdNumberLinks] takes is a link all the same: «в подсказки надо
  /// вернуть ссылки на задачи» (the owner's task 622, 2026-12-29).
  final bool links;

  /// How many columns further in than a line of its words the lines it
  /// wraps into stand, its line's breaks not: the answers to a question of
  /// permission, a long one's words under its words, past its number, as
  /// the owner's mock of task 195 draws them.
  final int hang;

  /// Source ranges of its text, [start, end), in the order they stand, that
  /// its owner wrote beside its words and nobody said: a held send's count,
  /// a feed's count of replies, the room left for its buttons. A quote
  /// leaves them out (`mdQuoted`, the owner's task 646).
  final List<({int start, int end})> unsaid;

  /// The ink [spans] give the unit at [source], 0 outside them.
  int spanInkAt(int source) {
    var ink = 0;
    for (final span in spans) {
      if (source >= span.start && source < span.end) ink |= span.ink;
    }
    return ink;
  }

  @override
  bool operator ==(Object other) {
    if (other is! MdFrame ||
        other.start != start ||
        other.mark != mark ||
        other.ink != ink ||
        other.markInk != markInk ||
        other.ground != ground ||
        other.aside != aside ||
        other.close != close ||
        other.room != room ||
        other.links != links ||
        other.hang != hang ||
        other.unsaid.length != unsaid.length ||
        other.spans.length != spans.length) {
      return false;
    }
    for (var i = 0; i < unsaid.length; i++) {
      if (other.unsaid[i] != unsaid[i]) return false;
    }
    for (var i = 0; i < spans.length; i++) {
      if (other.spans[i] != spans[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    start,
    mark,
    ink,
    markInk,
    ground,
    aside,
    close,
    room,
    links,
    hang,
    Object.hashAll(unsaid),
    Object.hashAll(spans),
  );

  @override
  String toString() =>
      'MdFrame($start, $mark, $ink'
      '${markInk == 0 ? '' : ', mark ink $markInk'}, $ground, $aside'
      '${close ? ', close' : ''}${room > 0 ? ', room $room' : ''}'
      '${links ? '' : ', no links'}${hang > 0 ? ', hang $hang' : ''}'
      '${unsaid.isEmpty ? '' : ', unsaid $unsaid'}'
      '${spans.isEmpty ? '' : ', $spans'})';
}

final _quote = RegExp(r'^ {0,3}((?:>[ \t]?)+)');
final _item = RegExp(r'^([ \t]*)([-*+]|\d{1,9}[.)])([ \t]+|$)');
final _task = RegExp(r'\[([ xX])\][ \t]');
final _reference = RegExp(
  r'''^ {0,3}\[([^\]]+)\]:\s*(<[^>]*>|\S+)(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*$''',
);
final _headingMarks = RegExp(r'^ {0,3}#{1,6}[ \t]*');
final _commentOpen = RegExp(r'^[ \t]*<!--');
final _closingHashes = RegExp(r'[ \t]+#+[ \t]*$|^#+[ \t]*$');

/// A reference's label as its links and its definition are matched: in one
/// case, a run of blanks as one.
String mdReferenceLabel(String label) =>
    label.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// A paragraph being gathered.
final class _Open {
  _Open({
    required this.firstLine,
    required this.quotes,
    required this.indent,
    required this.gapBefore,
    this.item,
  });

  final int firstLine;
  final int quotes;
  final int indent;
  final bool gapBefore;
  final MdItemMark? item;
  final content = <({int start, int end})>[];
  int lastLine = 0;
}

final class _Reader {
  _Reader(
    this.text, {
    this.hideComments = false,
    this.pictures = false,
    this.numbers,
  }) : lines = text.isEmpty ? <String>[] : text.split('\n') {
    if (text.endsWith('\n') && lines.isNotEmpty) lines.removeLast();
    var at = 0;
    for (final line in lines) {
      starts.add(at);
      at += line.length + 1;
    }
  }

  final MdNumberLinks? numbers;
  final String text;
  final bool hideComments;
  final bool pictures;
  final List<String> lines;
  final starts = <int>[];
  final nodes = <MdNode>[];
  final references = <String, String>{};

  /// The content columns of the items open, the innermost last.
  final lists = <int>[];

  _Open? open;
  var gap = false;

  /// The last line with a comment's close, `-->`, on it; -1 when none has
  /// one, or when comments are not hidden. A comment opened past it is
  /// text, and is not looked for again on each of its lines.
  late final int _lastClose = hideComments || numbers != null
      ? lines.lastIndexWhere((line) => line.contains('-->'))
      : -1;

  /// The text of each HTML comment read as a block, kept on the page:
  /// a task's number in it stays as written, though blank lines in it cut
  /// it into paragraphs the inline reading sees apart (codex's review of
  /// task 159's backlog, finding 6).
  final _comments = <({int start, int end})>[];

  /// Whether a comment was left out of [nodes].
  var _hid = false;

  int _end(int line) => starts[line] + lines[line].length;

  void _close() {
    final paragraph = open;
    if (paragraph == null) return;
    open = null;
    nodes.add(
      MdNode(
        kind: MdNodeKind.paragraph,
        firstLine: paragraph.firstLine,
        lineCount: paragraph.lastLine - paragraph.firstLine + 1,
        start: starts[paragraph.firstLine],
        end: _end(paragraph.lastLine),
        quotes: paragraph.quotes,
        item: paragraph.item,
        indent: paragraph.indent,
        gapBefore: paragraph.gapBefore,
        content: List.unmodifiable(paragraph.content),
      ),
    );
  }

  void _add(MdNode node) {
    _close();
    nodes.add(node);
    gap = false;
  }

  static int _leading(String text) {
    var count = 0;
    while (count < text.length && (text[count] == ' ' || text[count] == '\t')) {
      count++;
    }
    return count;
  }

  /// The column [text] stands at after its first [end] units: a tab goes to
  /// the next fourth one, as in CommonMark.
  static int _column(String text, int end) {
    var column = 0;
    for (var i = 0; i < end; i++) {
      column += text.codeUnitAt(i) == 0x09 ? 4 - column % 4 : 1;
    }
    return column;
  }

  MdDoc read(List<MdFrame> frames, {bool? hidesComments}) {
    final blocks = readMarkdown(text);
    var b = 0;
    while (b < blocks.length) {
      final block = blocks[b];
      if (block is MdTable) {
        lists.clear();
        final last = block.firstLine + block.lineCount - 1;
        _add(
          MdNode(
            kind: MdNodeKind.table,
            firstLine: block.firstLine,
            lineCount: block.lineCount,
            start: starts[block.firstLine],
            end: _end(last),
            gapBefore: gap,
            table: block,
          ),
        );
        b++;
        continue;
      }
      final line = block as MdLine;
      if (line.kind == MdLineKind.plain) {
        if (_commentEnd(blocks, b) case (:final next, :final last)?) {
          if (hideComments) {
            _close();
            _hid = true;
            b = next;
            continue;
          }
          _comments.add((start: starts[line.line], end: _end(last)));
        }
      }
      switch (line.kind) {
        case MdLineKind.fence || MdLineKind.code:
          b = _code(blocks, b);
          continue;
        case MdLineKind.heading:
          lists.clear();
          _heading(line);
        case MdLineKind.rule:
          lists.clear();
          _add(
            MdNode(
              kind: MdNodeKind.rule,
              firstLine: line.line,
              lineCount: 1,
              start: starts[line.line],
              end: _end(line.line),
              gapBefore: gap,
            ),
          );
        case MdLineKind.quote:
          if (_quotedCode(blocks, b) case final next?) {
            b = next;
            continue;
          }
          _prose(line.line);
        case MdLineKind.plain || MdLineKind.list:
          _prose(line.line);
      }
      b++;
    }
    _close();
    // Comments alone: kept, or the source look would draw nothing; the doc
    // still answers for the view that asked to hide them, as kept.
    if (_hid && nodes.isEmpty) {
      return _Reader(
        text,
        pictures: pictures,
        numbers: numbers,
      ).read(frames, hidesComments: true);
    }
    return MdDoc._(
      text,
      List.unmodifiable(lines),
      List.unmodifiable(starts),
      blocks,
      // Once every `[label]: address` is known, wherever it stands.
      List.unmodifiable(pictures ? _pictured() : nodes),
      Map.unmodifiable(references),
      frames,
      hidesComments: hidesComments ?? hideComments,
      pictures: pictures,
      numbers: _numbersOutsideComments(),
    );
  }

  /// [nodes] with each source line of nothing but pictures a node of its own.
  List<MdNode> _pictured() {
    // The first `![` not before what is looked at: found once for all the
    // nodes before it, as looking to the text's end from each line of a long
    // file took seconds.
    var mark = text.indexOf('![');
    bool marked(({int start, int end}) range) {
      if (mark >= 0 && mark < range.start) {
        mark = text.indexOf('![', range.start);
      }
      return mark >= 0 && mark < range.end;
    }

    return [
      for (final node in nodes)
        if ((node.kind == MdNodeKind.paragraph ||
                node.kind == MdNodeKind.heading) &&
            node.content.any(marked))
          ..._cutAtPictures(node)
        else
          node,
    ];
  }

  /// [node], its words and its lines of pictures apart: the words before
  /// them, each such line, the words after. A line whose pictures stand in
  /// an emphasis or a link that reaches past it stays with the words: the
  /// cut would break it.
  List<MdNode> _cutAtPictures(MdNode node) {
    final content = node.content;
    final found = List.generate(content.length, (_) => <MdPicture>[]);
    final words = List.filled(content.length, false);
    var line = 0;
    for (final run in mdProseRuns(
      text,
      node,
      references: references,
      pictures: true,
    )) {
      var at = line;
      for (var i = 0; i < run.text.length; i++) {
        while (run.sources[i] > content[line].end) {
          line++;
        }
        if (i == 0) at = line;
        if (run.picture == null) {
          words[line] = words[line] || run.text[i].trim().isNotEmpty;
        }
      }
      final address = run.picture;
      if (address == null) continue;
      final wrap = run.wraps.lastWhere((wrap) => text[wrap.start] == '!');
      if (run.wraps.any(
        (wrap) => wrap.start < content[at].start || wrap.end > content[at].end,
      )) {
        words[at] = true;
        words[line] = true;
        continue;
      }
      final alt = run.standIn ? '' : run.text;
      final last = found[at].lastOrNull;
      if (last != null && last.start == wrap.start) {
        // A caption in several inks is one picture's.
        found[at].last = (
          address: address,
          alt: last.alt + alt,
          target: last.target,
          start: wrap.start,
          end: wrap.end,
        );
      } else {
        found[at].add((
          address: address,
          alt: alt,
          target: run.target ?? address,
          start: wrap.start,
          end: wrap.end,
        ));
      }
    }
    bool pictured(int i) => found[i].isNotEmpty && !words[i];
    final nodes = <MdNode>[];
    var from = 0;
    while (from < content.length) {
      var to = from + 1;
      if (!pictured(from)) {
        while (to < content.length && !pictured(to)) {
          to++;
        }
      }
      nodes.add(_part(node, from, to, pictured(from) ? found[from] : const []));
      from = to;
    }
    return nodes;
  }

  /// The lines [from]..[to] of [node]'s content as a node, [to] exclusive.
  MdNode _part(MdNode node, int from, int to, List<MdPicture> pictures) {
    var content = node.content;
    if (from > 0 || to < content.length) {
      content = content.sublist(from, to);
      if (to < node.content.length) {
        // The break its last line ends in is the cut now: its `\` is no word.
        final last = content.last;
        var end = last.end;
        while (end > last.start &&
            (text[end - 1] == ' ' || text[end - 1] == '\t')) {
          end--;
        }
        if (mdEndsInBreak(text, last.start, end)) {
          content.last = (start: last.start, end: end - 1);
        }
      }
    }
    final first = node.firstLine + from;
    return MdNode(
      kind: node.kind,
      firstLine: first,
      lineCount: to - from,
      start: starts[first],
      end: _end(node.firstLine + to - 1),
      quotes: node.quotes,
      item: from == 0 ? node.item : null,
      indent: node.indent,
      gapBefore: from == 0 && node.gapBefore,
      level: node.level,
      content: List.unmodifiable(content),
      pictures: List.unmodifiable(pictures),
    );
  }

  /// [numbers] with no link in [_comments]: the same key, so the page's
  /// caches take it for the one they were given.
  MdNumberLinks? _numbersOutsideComments() {
    final given = numbers;
    if (given == null || _comments.isEmpty) return given;
    final comments = List.of(_comments);
    final at = given.at;
    return MdNumberLinks(
      given.target,
      key: given.key,
      routine: given.routine,
      names: given.names,
      at: (source) =>
          (at?.call(source) ?? true) &&
          !comments.any(
            (comment) => comment.start <= source && source < comment.end,
          ),
    );
  }

  /// The block after the HTML comment the plain line at [b] opens, as
  /// [MdDoc.hidesComments] reads one, and the comment's last line; none
  /// when it opens none.
  ({int next, int last})? _commentEnd(List<MdBlock> blocks, int b) {
    final index = (blocks[b] as MdLine).line;
    if (index > _lastClose) return null;
    final open = _commentOpen.matchAsPrefix(lines[index]);
    if (open == null) return null;
    // `<!-->` and `<!--->` close as they open.
    var last = index;
    var close = lines[index].indexOf('-->', open.end - 2);
    while (close < 0 && last < _lastClose) {
      last++;
      close = lines[last].indexOf('-->');
    }
    if (close < 0 || lines[last].substring(close + 3).trim().isNotEmpty) {
      return null;
    }
    var next = b + 1;
    for (; next < blocks.length; next++) {
      switch (blocks[next]) {
        case MdTable(:final firstLine, :final lineCount):
          if (firstLine > last) return (next: next, last: last);
          if (firstLine + lineCount - 1 > last) return null;
        case MdLine(:final line, :final kind):
          if (line > last) return (next: next, last: last);
          if (kind == MdLineKind.fence || kind == MdLineKind.code) return null;
      }
    }
    return (next: next, last: last);
  }

  /// A fence at [b] and its code to the closing fence, or to the end when
  /// none closes it; the index after them.
  int _code(List<MdBlock> blocks, int b) {
    final first = (blocks[b] as MdLine).line;
    final fenceIndent = _leading(lines[first]);
    final fenceColumn = _column(lines[first], fenceIndent);
    while (lists.isNotEmpty && fenceColumn < lists.last) {
      lists.removeLast();
    }
    final indent = lists.isEmpty ? 0 : lists.last;
    var j = b + 1;
    final content = <({int start, int end})>[];
    while (j < blocks.length) {
      final next = blocks[j];
      if (next is! MdLine || next.kind != MdLineKind.code) break;
      final cut = _leading(lines[next.line]).clamp(0, fenceIndent);
      content.add((start: starts[next.line] + cut, end: _end(next.line)));
      j++;
    }
    if (j < blocks.length) {
      final next = blocks[j];
      if (next is MdLine && next.kind == MdLineKind.fence) j++;
    }
    final last = (blocks[j - 1] as MdLine).line;
    _add(
      MdNode(
        kind: MdNodeKind.code,
        firstLine: first,
        lineCount: last - first + 1,
        start: starts[first],
        end: _end(last),
        indent: indent,
        gapBefore: gap,
        content: List.unmodifiable(content),
      ),
    );
    return j;
  }

  /// The code of a fence inside a quote, whose opening line is [b]'s, to its
  /// closing fence or the quote's end; the index after them. Null when the
  /// line opens none.
  int? _quotedCode(List<MdBlock> blocks, int b) {
    final first = (blocks[b] as MdLine).line;
    final (count: quotes, end: lead) = mdQuoteBars(lines[first]);
    if (quotes == 0) return null;
    final opening = lines[first].substring(lead);
    final fence = mdFenceOpened(opening);
    if (fence == null) return null;
    final fenceIndent = _leading(opening);
    final content = <({int start, int end})>[];
    var last = first;
    for (var at = first + 1; at < lines.length; at++) {
      final text = lines[at];
      final bars = mdQuoteBars(text, most: quotes);
      if (bars.count < quotes) break;
      last = at;
      final rest = text.substring(bars.end);
      if (mdFenceCloses(fence, rest)) break;
      final cut = _leading(rest).clamp(0, fenceIndent);
      content.add((start: starts[at] + bars.end + cut, end: _end(at)));
    }
    lists.clear();
    _add(
      MdNode(
        kind: MdNodeKind.code,
        firstLine: first,
        lineCount: last - first + 1,
        start: starts[first],
        end: _end(last),
        quotes: quotes,
        gapBefore: gap,
        content: List.unmodifiable(content),
      ),
    );
    var next = b + 1;
    while (next < blocks.length &&
        switch (blocks[next]) {
          MdLine(:final line) => line <= last,
          MdTable(:final firstLine) => firstLine <= last,
        }) {
      next++;
    }
    return next;
  }

  void _heading(MdLine line) {
    final at = starts[line.line];
    final text = line.text;
    final from = _headingMarks.firstMatch(text)!.end;
    var to = text.length;
    final trailing = _closingHashes.firstMatch(text.substring(from));
    if (trailing != null) to = from + trailing.start;
    while (to > from && (text[to - 1] == ' ' || text[to - 1] == '\t')) {
      to--;
    }
    _add(
      MdNode(
        kind: MdNodeKind.heading,
        firstLine: line.line,
        lineCount: 1,
        start: at,
        end: _end(line.line),
        level: line.level,
        gapBefore: gap,
        content: [(start: at + from, end: at + to)],
      ),
    );
  }

  /// A line of prose: blank, a reference, an item's first line, or a line
  /// of a paragraph.
  void _prose(int index) {
    final text = lines[index];
    final at = starts[index];
    if (text.trim().isEmpty) {
      _close();
      gap = true;
      return;
    }
    var column = 0;
    var quotes = 0;
    if (_quote.matchAsPrefix(text) case final quote?) {
      quotes = '>'.allMatches(quote[1]!).length;
      column = quote.end;
    }
    final rest = text.substring(column);
    // The columns of [rest], counted from its own start.
    final before = _column(text, column);
    int columnAt(int end) => _column(text, column + end) - before;
    if (_item.matchAsPrefix(rest) case final item?) {
      final mark = item[1]!.length;
      final marker = columnAt(mark);
      while (lists.isNotEmpty && lists.last > marker) {
        lists.removeLast();
      }
      var words = item.end;
      var content = columnAt(words);
      final marked = mark + item[2]!.length;
      if (content - columnAt(marked) > 4) {
        words = marked + 1;
        content = columnAt(marked) + 1;
      }
      lists.add(content);
      bool? task;
      if (_task.matchAsPrefix(rest, words) case final box?) {
        task = box[1] != ' ';
        words = box.end;
      }
      _close();
      open = _Open(
        firstLine: index,
        quotes: quotes,
        indent: content,
        gapBefore: gap,
        item: MdItemMark(
          item[2]!,
          column: marker,
          start: at + column + mark,
          task: task,
        ),
      )..content.add((start: at + column + words, end: at + text.length));
      open!.lastLine = index;
      gap = false;
      return;
    }
    final leading = _leading(rest);
    final range = (start: at + column + leading, end: at + text.length);
    final paragraph = open;
    if (paragraph != null &&
        !gap &&
        (quotes == paragraph.quotes || quotes == 0)) {
      paragraph
        ..content.add(range)
        ..lastLine = index;
      return;
    }
    if (paragraph == null && quotes == 0) {
      if (_reference.matchAsPrefix(text) case final definition?) {
        var target = definition[2]!;
        if (target.startsWith('<')) {
          target = target.substring(1, target.length - 1);
        }
        references.putIfAbsent(mdReferenceLabel(definition[1]!), () => target);
        return;
      }
    }
    _close();
    final indented = columnAt(leading);
    while (lists.isNotEmpty && indented < lists.last) {
      lists.removeLast();
    }
    open = _Open(
      firstLine: index,
      quotes: quotes,
      indent: lists.isEmpty ? 0 : lists.last,
      gapBefore: gap,
    )..content.add(range);
    open!.lastLine = index;
    gap = false;
  }
}

/// The source offset where [line] of [text] starts, 1 for the first, as a
/// link like `file.md:12` names it: the last line's start past the end.
int mdLineStart(String text, int line) {
  var start = 0;
  for (var at = 1; at < line; at++) {
    final next = text.indexOf('\n', start);
    if (next < 0 || next + 1 >= text.length) break;
    start = next + 1;
  }
  return start;
}
