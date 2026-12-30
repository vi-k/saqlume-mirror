import 'dart:typed_data';

import '../highlight/code_tones.dart';
import '../highlight/tla_symbols.dart';
import 'md_doc.dart';

/// Ink bits of a drawn character.
abstract final class MdInk {
  static const bold = 1,
      italic = 2,
      strike = 4,
      code = 8,
      link = 16,
      heading = 32,
      quiet = 64,
      codeBlock = 128;

  /// A first-level heading's, drawn as Claude Code draws it in the console:
  /// italic and underlined over the heading's bold.
  static const title = 256;

  /// In the window theme's green, or the tasks' words: what a session
  /// says of its work on its conversation's page, «Задача» (the owner,
  /// 2026-11-12), and «Сейчас» with [step] on it.
  static const accent = 512;

  /// A picker's question: in the owner's answer to it, the question with
  /// its arrow, and its short name over the agent's question. In the
  /// summary field bold in the colour of the words around, «в истории и
  /// сводке в строке после пикера сделай вопрос со стрелкой другим цветом»,
  /// at last «верни обычный цвет промпта, но сделай жирным» (the owner,
  /// 2026-11-13); in a page's grid, the Conversation's, in a colour of its
  /// own and not bold ([MdPaint.question]), «сами названия вопросов,
  /// которые сейчас жирным. жирный можно будет тогда убрать» (the owner's
  /// task 100, 2026-12-04).
  static const question = 1024;

  /// A link under the pointer while Command is held: underlined, as the
  /// console underlines its own then (xterm2's `activeHyperlinkId`), and
  /// opened by the press.
  static const pointed = 2048;

  /// In the colour of the owner's words on their ground
  /// ([MdPaint.frameInks]): History's prompts, as «История 2» draws them.
  static const said = 1 << 16;

  /// With [accent], a step's («Сейчас») colour rather than its task's:
  /// «не пойму, почему Задача и Сейчас одного цвета. сделай "Сейчас" как
  /// сейчас время у Сейчас» (the owner, 2026-11-27).
  static const step = 1 << 17;

  /// A unit of a TLA+ operator drawn as its symbol ([tlaSymbols]), and the
  /// first of them: the grid draws the symbol across the operator's cells,
  /// the text keeps the operator.
  static const symbol = 1 << 18, symbolStart = 1 << 19;

  /// In the console's red: the error an API failure ended a turn on, as
  /// Claude Code wrote it, in History (the owner's task 130, 2026-12-06).
  static const failure = 1 << 20;

  /// In the colour of a session that asks for the owner: the sign of the
  /// question of permission it waits on, in its Conversation (the owner's
  /// task 195).
  static const asking = 1 << 21;

  /// A code block's tone ([CodeTone]) in four bits from [toneShift]: code
  /// by its language (the owner, 2026-11-21: «да, своя на Prism»).
  static const toneShift = 12, tones = 0xF << toneShift;

  /// The tone of [ink].
  static int toneOf(int ink) => (ink & tones) >> toneShift;

  /// A text file's look of ANSI escape codes (`mdAnsiLook`), its number in
  /// sixteen bits from [ansiShift]: a log's colours.
  static const ansiShift = 22, ansi = 0xFFFF << ansiShift;

  /// The number of the ANSI look of [ink].
  static int ansiOf(int ink) => (ink & ansi) >> ansiShift;

  /// In the panels' yellow: another session's entry in a task's feed, its
  /// sign and its words, «маленький квадрат, желтый из палитры, текст тоже
  /// желтым», «желтый из нашей палитры панелей» (the owner's task 252,
  /// 2026-12-10).
  static const otherSession = 1 << 38;

  /// In the panels' lime over a frame's own colour: what the judge found of
  /// an offer, in a task's feed, «текст судьи должен быть виден» (the
  /// owner's task 266, 2026-12-12), «слова судьи сделай лаймовым» (task 337,
  /// 2026-12-14); yellow, as [otherSession], till then.
  static const judge = 1 << 39;

  /// In the match the search shows ([MdPaint.foundShown]), in the colour of
  /// the console's own shown match: the paint adds it, no text carries it.
  static const foundShown = 1 << 40;

  /// Fainter than [quiet]: a way to go on that takes no press now, told from
  /// one chosen before, «мы обычным серым отмечаем ранее нажатые подсказки.
  /// сейчас они не отличаются от заблокированных. может сделать цвет темнее
  /// у заблокированных?» (the owner's task 495, 2026-12-26).
  static const off = 1 << 41;
}

/// A code block's text as drawn, its lines joined by `\n`, with each
/// unit's source offset: a line's `\n` at the end of the line before.
({String text, List<int> sources}) mdCodeText(MdDoc doc, int node) {
  final content = doc.nodes[node].content;
  final text = doc.text;
  final out = StringBuffer();
  final sources = <int>[];
  for (final (i, range) in content.indexed) {
    if (i > 0) {
      out.write('\n');
      sources.add(content[i - 1].end);
    }
    out.write(text.substring(range.start, range.end));
    for (var at = range.start; at < range.end; at++) {
      sources.add(at);
    }
  }
  return (text: '$out', sources: sources);
}

/// The longest code block given tones; a longer one is code's colour, as
/// cutting it would hold the window (`2026-11-21-code-highlight-design.md`).
const mdLongestToned = 64 * 1024;

/// The tones of code block [node]'s text ([mdCodeText]), one a unit,
/// [CodeTone.plain] where the code has none of its own, and where each of
/// its lines starts in it; none when its fence names no
/// language Prism knows or it is longer than [mdLongestToned]. Kept by the
/// doc.
({Uint8List tones, List<int> lineStarts})? mdCodeTones(MdDoc doc, int node) {
  final kept = doc.cache.putIfAbsent((#tones, node), () {
    final grammar = codeGrammar(mdFenceLanguage(doc, node));
    if (grammar == null) return false;
    final code = mdCodeText(doc, node).text;
    if (code.length > mdLongestToned) return false;
    final lineStarts = <int>[];
    var at = 0;
    for (final range in doc.nodes[node].content) {
      lineStarts.add(at);
      at += range.end - range.start + 1;
    }
    final tones = codeTones(code, grammar);
    for (var i = 0; i < tones.length; i++) {
      if (tones[i] == CodeTone.none) tones[i] = CodeTone.plain;
    }
    return (tones: tones, lineStarts: lineStarts);
  });
  return kept is ({Uint8List tones, List<int> lineStarts}) ? kept : null;
}

/// The language code block [node]'s fence names: its info string's first
/// word, `dart` of ```` ```dart title="x" ````; empty when it names none.
String mdFenceLanguage(MdDoc doc, int node) {
  final fence = doc.sourceLines[doc.nodes[node].firstLine].trimLeft();
  var at = 0;
  while (at < fence.length && (fence[at] == '`' || fence[at] == '~')) {
    at++;
  }
  final info = fence.substring(at).trim();
  final end = info.indexOf(RegExp(r'[\s{]'));
  return end < 0 ? info : info.substring(0, end);
}

/// [text] from [from] to [to] as runs of [ink], split where [tones]
/// change: a unit's tone is `tones[toneAt + i - from]`, in [MdInk.tones].
/// [sourceOf] gives each unit's source offset. With [symbols], TLA+'s
/// operators are marked to be drawn as their symbols ([MdInk.symbol]),
/// once the tones tell code from comments.
void mdTonedRuns(
  List<MdRun> runs,
  String text,
  int from,
  int to,
  int ink,
  Uint8List? tones,
  int toneAt,
  int Function(int at) sourceOf, {
  bool symbols = false,
}) {
  int toneOf(int at) => tones == null ? 0 : tones[toneAt + at - from];
  final marks = symbols && tones != null
      ? tlaSymbolMarks(text, from, to, toneOf)
      : null;
  int inkOf(int at) =>
      toneOf(at) << MdInk.toneShift |
      switch (marks?[at - from]) {
        1 => MdInk.symbol | MdInk.symbolStart,
        2 => MdInk.symbol,
        _ => 0,
      };
  var start = from;
  while (start < to) {
    final own = inkOf(start);
    var end = start + 1;
    while (end < to && inkOf(end) == own) {
      end++;
    }
    runs.add(
      MdRun(text.substring(start, end), [
        for (var at = start; at < end; at++) sourceOf(at),
      ], ink: ink | own),
    );
    start = end;
  }
}

/// A source range, [end] exclusive.
typedef MdRange = ({int start, int end});

/// A piece of drawn text: [sources] gives each of its UTF-16 units' source
/// offset; [wraps] the source ranges of the marks around it, innermost
/// first (`**`…`**`, `[`…`)`), for a Markdown copy to widen to.
final class MdRun {
  const MdRun(
    this.text,
    this.sources, {
    this.ink = 0,
    this.target,
    this.picture,
    this.standIn = false,
    this.number = false,
    this.wraps = const [],
  });

  final String text;
  final List<int> sources;
  final int ink;

  /// Where a press leads: a link's address, or an image's with no link
  /// around it.
  final String? target;

  /// The address of the image whose caption this is (task 517).
  final String? picture;

  /// Whether it is not the image's caption but its file's name, for one
  /// with no caption ([mdInlineRuns]): the search does not look in it.
  final bool standIn;

  /// Whether it is a link [MdNumberLinks] made, a task's number or a
  /// routine's key: one in a frame without links too ([MdFrame.links]).
  final bool number;
  final List<MdRange> wraps;

  @override
  String toString() => 'MdRun(${[text, ink, target]})';
}

/// The runs of [node]'s content as the text view draws it: marks gone,
/// soft breaks a space, a hard break (two spaces or `\` at a line's end)
/// a `\n`. Cached by the doc per node: width does not change it. A code
/// node's lines are as written; a table's and a rule's runs are none: a
/// cell is read by [mdInlineRuns].
List<MdRun> mdRuns(MdDoc doc, int node) =>
    doc.cache.putIfAbsent((#runs, node), () => _runsOf(doc, node))
        as List<MdRun>;

List<MdRun> _runsOf(MdDoc doc, int index) {
  final node = doc.nodes[index];
  final text = doc.text;
  switch (node.kind) {
    case MdNodeKind.table || MdNodeKind.rule:
      return const [];
    case MdNodeKind.code:
      final (:text, :sources) = mdCodeText(doc, index);
      if (text.isEmpty) return const [];
      final runs = <MdRun>[];
      mdTonedRuns(
        runs,
        text,
        0,
        text.length,
        MdInk.codeBlock,
        mdCodeTones(doc, index)?.tones,
        0,
        (at) => sources[at],
        symbols: codeHasSymbols(mdFenceLanguage(doc, index)),
      );
      return List.unmodifiable(runs);
    case MdNodeKind.paragraph || MdNodeKind.heading:
      return mdProseRuns(
        text,
        node,
        references: doc.references,
        numbers: doc.numbers,
        pictures: doc.pictures,
      );
  }
}

/// The runs of [node], a paragraph or a heading of [text]: what [mdRuns]
/// keeps, for the reader that has no doc yet.
List<MdRun> mdProseRuns(
  String text,
  MdNode node, {
  required Map<String, String> references,
  MdNumberLinks? numbers,
  bool pictures = false,
}) {
  final out = StringBuffer();
  final sources = <int>[];
  final content = node.content;
  for (final (i, range) in content.indexed) {
    var end = range.end;
    while (end > range.start &&
        (text[end - 1] == ' ' || text[end - 1] == '\t')) {
      end--;
    }
    final last = i == content.length - 1;
    var hard = !last && range.end - end >= 2;
    if (!last && !hard && mdEndsInBreak(text, range.start, end)) {
      hard = true;
      end--;
    }
    out.write(text.substring(range.start, end));
    for (var at = range.start; at < end; at++) {
      sources.add(at);
    }
    if (!last) {
      out.write(hard ? '\n' : ' ');
      sources.add(range.end);
    }
  }
  return List.unmodifiable(
    mdInlineRuns(
      '$out',
      sources,
      references: references,
      numbers: numbers,
      ink: node.kind == MdNodeKind.heading ? MdInk.heading : 0,
      pictures: pictures,
    ),
  );
}

/// Whether the line [start]..[end] of [text], its last blanks left out, ends
/// in the `\` of a hard break: an odd run of them.
bool mdEndsInBreak(String text, int start, int end) {
  var slashes = 0;
  while (end - slashes > start && text[end - slashes - 1] == r'\') {
    slashes++;
  }
  return slashes.isOdd;
}

/// The visible text of a cell's markdown, for copies; [references] and
/// [pictures] as [mdInlineRuns] has them.
String mdPlain(
  String markdown, {
  Map<String, String> references = const {},
  bool pictures = false,
}) => mdInlineRuns(
  markdown,
  List.generate(markdown.length, (i) => i),
  references: references,
  pictures: pictures,
).map((run) => run.text).join();

/// The runs of [text], one line of inline markdown whose soft breaks are
/// already spaces and hard breaks `\n`, each unit's source offset in
/// [sources]; every run's ink holds [ink].
///
/// The rules are CommonMark's and GFM's for emphasis (left and right
/// flanking, the rule of three), code spans, links inline and by
/// [references], images by their alt, autolinks, escapes and `~~`. An
/// address written bare, `https://…`, `http://…` or `www.…`, is a link,
/// as GFM's extended autolinks are and as Claude Code shows it in the
/// console (2.1.323 reads markdown with marked's GFM). One rule more: a
/// `*` run between two digits is no mark, so `2*3*4` stays.
/// Entities and raw HTML stay as written, a tag or a comment whole: no
/// mark and no task's number inside it (task 159).
///
/// With [pictures] an image with no caption is drawn by its file's name, the
/// last part of its address as written ([MdRun.standIn]); without, by
/// nothing (task 517).
List<MdRun> mdInlineRuns(
  String text,
  List<int> sources, {
  Map<String, String> references = const {},
  MdNumberLinks? numbers,
  int ink = 0,
  bool pictures = false,
}) => _Inline(text, sources, references, ink, numbers, pictures).read();

final _punctuation = RegExp(r'[\p{P}\p{S}]', unicode: true);
final _space = RegExp(r'\s', unicode: true);
final _digit = RegExp(r'[0-9]');

/// What may stand before a word and after it without being part of it:
/// brackets, quotes, the stops of a sentence.
final _wordEdges = RegExp(r'''^[(\[<"']+|[)\]>"'.,;:!?]+$''');

/// A file's name: `__init__.py`, `file_*.dart`, `*.md`.
final _fileName = RegExp(r'^[\w*.\-]*\.[A-Za-z0-9]+$');
final _asciiPunctuation = RegExp(r'''[!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~]''');
final _autolink = RegExp(r'<([A-Za-z][A-Za-z0-9+.\-]{1,31}:[^\s<>]*)>');

/// Raw HTML written inline, as CommonMark reads it: an open tag with its
/// attributes, a closing tag, a comment, a processing instruction, a
/// declaration, a CDATA section. The space between a tag's parts is
/// CommonMark's, a space, a tab or a line's end: a no-break space opens
/// no tag (codex's review of task 159's backlog, finding 6).
final _rawHtml = RegExp(
  r'<[A-Za-z][A-Za-z0-9\-]*'
  r'(?:[ \t\r\n]+[A-Za-z_:][A-Za-z0-9_.:\-]*'
  r'(?:[ \t\r\n]*=[ \t\r\n]*(?:[^ \t\r\n"'
  "'"
  r'=<>`]+|'
  "'"
  r"[^']*'"
  r'|"[^"]*"))?)*'
  r'[ \t\r\n]*/?>'
  r'|</[A-Za-z][A-Za-z0-9\-]*[ \t\r\n]*>'
  r'|<!--(?:>|->|[\s\S]*?-->)'
  r'|<\?[\s\S]*?\?>'
  r'|<![A-Za-z][^>]*>'
  r'|<!\[CDATA\[[\s\S]*?\]\]>',
);
final _email = RegExp(
  r'<([A-Za-z0-9.!#$%&'
  "'"
  r'*+/=?^_`{|}~\-]+@[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?'
  r'(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?)*)>',
);

/// An address written bare: after a line's start, a space or `*`, `_`,
/// `~`, `(`, as GFM has it, up to a space or a `<`; [_Inline._bareEnd]
/// takes its end back.
final _bare = RegExp(
  r'(?<=^|[\s*_~(])(https?://|www\.)[^\s<]+',
  caseSensitive: false,
);
final _entityEnd = RegExp(r'&[A-Za-z0-9]+;$');

/// A number written `#N`: no leading zero, nor before a letter or a digit
/// ([MdNumberLinks]). What stands before it, [_numberStarts] or a project's
/// name says ([_Inline._linkOf]).
final _number = RegExp(r'#([1-9][0-9]*)(?![\p{L}\p{N}_])', unicode: true);

/// Where a number may stand with no name joined to it: not inside a word or
/// a path; after a space, a bracket, a quote or a dash alike.
final _numberStarts = RegExp(r'(?<![\p{L}\p{N}_/#&])', unicode: true);

/// Where a project's name may start: not inside a longer word, a path or
/// an address.
final _nameStarts = RegExp(r'(?<![\p{L}\p{N}_/#&@.\-])', unicode: true);

/// A routine's key written `@check-mail` (task 426): not before a letter, a
/// digit, a dash or a slash; a stop after it ends a sentence. A key the
/// tracker does not have is no link ([MdNumberLinks.routine]).
final _routineKey = RegExp(
  r'@([a-z][a-z0-9]*(?:-[a-z0-9]+)*)'
  r'(?![\p{L}\p{N}_@/\-]|\.[\p{L}\p{N}])',
  unicode: true,
);

/// Where a routine's key may stand with no name joined to it: not inside a
/// word, an address of mail or a path.
final _routineStarts = RegExp(r'(?<![\p{L}\p{N}_/@.&+\-])', unicode: true);

/// A mark Claude Code puts in a prompt for a picture or a paste, its number
/// its own, no task's: `[Image #1]`, `[Pasted text #2 +12 lines]`.
final _pastedMark = RegExp(r'\[(?:Image|Pasted text) #\d+[^\]\n]*\]');

/// A code span Claude Code makes a link of: an `http` or `https` address
/// whole, in the characters a URL is written in.
final _codeAddress = RegExp(
  r"^https?://[\w\-.~:/?#[\]@!$&'()*+,;=%]+$",
  caseSensitive: false,
);

/// A piece of the line being read: text with its sources, or a run of
/// delimiters still waiting for its pair.
final class _Piece {
  _Piece(this.text, this.sources);

  String text;
  List<int> sources;
  int ink = 0;
  String? target;
  String? picture;

  /// Whether [target] is an image's own address, which a link around the
  /// image takes the place of.
  bool leadsToPicture = false;
  bool standIn = false;
  final wraps = <MdRange>[];
}

/// A run of `*`, `_` or `~` in [piece]; what is left of it when emphasis
/// is done stays text.
final class _Delimiter {
  _Delimiter(this.piece, this.count, this.char, this.canOpen, this.canClose);

  final int piece;
  final String char;
  final bool canOpen, canClose;
  final int count;
  int left = 0;
  int taken = 0;
  bool active = true;

  /// What is left of the run: [left] units taken from its start by
  /// closings, more from its end by openings.
  int get remaining => count - left - taken;
}

/// A `[` or `![` still waiting for its `]`.
final class _Bracket {
  _Bracket(this.piece, this.at, this.image, this.delimiters);

  final int piece;

  /// Where it stands in the line.
  final int at;
  final bool image;

  /// How many delimiters stood before it.
  final int delimiters;
  bool active = true;
}

/// A link's address, the index after it, and where in the text the name of
/// its picture stands.
typedef _Link = ({String target, int end, ({int start, int end}) name});

final class _Inline {
  _Inline(
    this.text,
    this.sources,
    this.references,
    this.ink,
    this.numbers,
    this.pictures,
  );

  final String text;
  final List<int> sources;
  final Map<String, String> references;
  final int ink;
  final MdNumberLinks? numbers;
  final bool pictures;
  final pieces = <_Piece>[];

  /// The source ranges of raw HTML read ([_angle]), in order.
  final _html = <({int start, int end})>[];
  final delimiters = <_Delimiter>[];
  final brackets = <_Bracket>[];

  /// Literal text at the end; [_runs] joins it to its neighbours.
  void _literal(String chars, List<int> at) => pieces.add(_Piece(chars, at));

  String _at(int i) => i < 0 || i >= text.length ? '\n' : text[i];

  List<MdRun> read() {
    var i = 0;
    while (i < text.length) {
      final char = text[i];
      switch (char) {
        case r'\':
          final next = i + 1 < text.length ? text[i + 1] : '';
          if (_asciiPunctuation.hasMatch(next)) {
            _literal(next, [sources[i + 1]]);
            i += 2;
          } else {
            _literal(char, [sources[i]]);
            i++;
          }
        case '`':
          i = _code(i);
        case '*' || '_' || '~':
          i = _delimiterRun(i);
        case '[':
          pieces.add(_Piece('[', [sources[i]]));
          brackets.add(
            _Bracket(pieces.length - 1, i, false, delimiters.length),
          );
          i++;
        case '!' when i + 1 < text.length && text[i + 1] == '[':
          pieces.add(_Piece('![', [sources[i], sources[i + 1]]));
          brackets.add(_Bracket(pieces.length - 1, i, true, delimiters.length));
          i += 2;
        case ']':
          i = _close(i);
        case '<':
          i = _angle(i);
        default:
          var end = i + 1;
          while (end < text.length && !r'\`*_~[]!<'.contains(text[end])) {
            end++;
          }
          _literal(text.substring(i, end), sources.sublist(i, end));
          i = end;
      }
    }
    _emphasis(0);
    return [
      for (final run in _runs())
        for (final linked in _bareLinks(run, _inHtml))
          if (_codeNumber(linked) case final whole?)
            whole
          else
            ..._numberLinks(linked, numbers, _kept),
    ];
  }

  /// [run] with the addresses written bare in it links ([_bare]); a run
  /// that is a link or code already as it is. A code span that is an
  /// address whole is a link in code's colour, as Claude Code makes one
  /// (2.1.323): «в истории ничего не подчеркивается» (the owner,
  /// 2026-11-13) of `https://pub.dev` in backticks.
  static Iterable<MdRun> _bareLinks(
    MdRun run,
    bool Function(int source) inHtml,
  ) sync* {
    if (run.ink & (MdInk.link | MdInk.code | MdInk.codeBlock) == MdInk.code &&
        _codeAddress.hasMatch(run.text)) {
      yield MdRun(
        run.text,
        run.sources,
        ink: run.ink | MdInk.link,
        target: run.text,
        wraps: run.wraps,
      );
      return;
    }
    if (run.ink & (MdInk.link | MdInk.code | MdInk.codeBlock) != 0) {
      yield run;
      return;
    }
    final text = run.text;
    var from = 0;
    for (final match in _bare.allMatches(text)) {
      if (match.start < from) continue;
      // An address in a comment or an attribute is the HTML's words, as
      // its number is (codex's review of task 159's backlog, finding 5).
      if (inHtml(run.sources[match.start])) continue;
      final address = _bareEnd(match[0]!);
      if (address.length <= match[1]!.length) continue;
      final end = match.start + address.length;
      MdRun piece(int start, int end, {int ink = 0, String? target}) => MdRun(
        text.substring(start, end),
        List.unmodifiable(run.sources.sublist(start, end)),
        ink: run.ink | ink,
        target: target,
        wraps: run.wraps,
      );
      if (match.start > from) yield piece(from, match.start);
      yield piece(
        match.start,
        end,
        ink: MdInk.link,
        target: address.startsWith('www.') ? 'http://$address' : address,
      );
      from = end;
    }
    if (from == 0) {
      yield run;
    } else if (from < text.length) {
      yield MdRun(
        text.substring(from),
        List.unmodifiable(run.sources.sublist(from)),
        ink: run.ink,
        wraps: run.wraps,
      );
    }
  }

  /// The link a code span becomes that is a task's number or a routine's
  /// key whole, alone or with its project's name, as [_numberLinks] reads
  /// one in prose; null for any other run. Drawn as any other such link,
  /// not as code: sessions write their numbers in backticks too, «в TT-3342
  /// номера задач вывелись в Беседу без ссылок» (the owner, 2026-12-26). The
  /// window's alone: to the helper a number in code names no task.
  MdRun? _codeNumber(MdRun run) {
    final numbers = this.numbers;
    if (numbers == null ||
        run.ink & (MdInk.link | MdInk.code) != MdInk.code ||
        !(run.text.contains('#') || run.text.contains('@'))) {
      return null;
    }
    final links = _numberLinks(
      MdRun(
        run.text,
        run.sources,
        ink: run.ink & ~MdInk.code,
        wraps: run.wraps,
      ),
      numbers,
      _kept,
    ).toList();
    return links.length == 1 && links.single.target != null
        ? links.single
        : null;
  }

  /// Whether the unit of the text at [source] stays as written, a task's
  /// number or not: escaped ([_escaped]), in raw HTML, a comment's
  /// `<!--#12-->` or an attribute's `href="#12"` ([_inHtml]), in an
  /// address GFM takes none of ([_inAddress]), or in a mark of a picture or
  /// a paste ([_inPastedMark]).
  bool _kept(int source) =>
      _escaped(source) ||
      _inHtml(source) ||
      _inAddress(source) ||
      _inPastedMark(source);

  /// Whether [source] is in a mark of Claude Code's ([_pastedMark]).
  bool _inPastedMark(int source) {
    if (_pastedMarks.isEmpty) return false;
    final at = _indexOf(source);
    return at != null &&
        _pastedMarks.any((mark) => mark.start <= at && at < mark.end);
  }

  late final _pastedMarks = _pastedMark.allMatches(text).toList();

  /// Whether [source] is in raw HTML read ([_html], in order, apart).
  bool _inHtml(int source) {
    var low = 0;
    var high = _html.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_html[middle].end <= source) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < _html.length && _html[low].start <= source;
  }

  /// Whether the unit at [source] is part of an address: the word it ends,
  /// in the text as written, has one's start, a scheme's `…://` or
  /// `www.`, after the last space, quote, angle bracket, backtick or `]`,
  /// which end an address before it ([_addressBefore]). GFM takes no
  /// address after a `[`, `[https://site.org/?q=#12]`, and its number is
  /// still the address's, not a task's (finding 7 of the delta's review of
  /// task 159). Read in the text, not in a run: a mark inside the address,
  /// `~~old~~?q=#12`, cuts it into runs (codex's review of task 159's
  /// backlog, finding 4).
  bool _inAddress(int source) {
    final at = _indexOf(source);
    return at != null && _addressBefore[at];
  }

  /// For each index of the text, whether an address starts before it in
  /// its word: read once, for a long run of numbers with no space between
  /// them is not walked again for each (codex's review of task 159's
  /// backlog, finding 8).
  late final List<bool> _addressBefore = () {
    final before = List<bool>.filled(text.length, false);
    var seen = false;
    for (var i = 0; i < text.length; i++) {
      before[i] = seen;
      final unit = text[i];
      if (_addressEnds(unit)) {
        seen = false;
      } else if (!seen) {
        seen =
            (unit == ':' &&
                text.startsWith('//', i + 1) &&
                i > 0 &&
                _schemeUnit.hasMatch(text[i - 1])) ||
            (text.length >= i + 4 &&
                text.substring(i, i + 4).toLowerCase() == 'www.' &&
                (i == 0 || !_wwwBefore.hasMatch(text[i - 1])));
      }
    }
    return before;
  }();

  static final _schemeUnit = RegExp(r'[A-Za-z0-9+.\-]');
  static final _wwwBefore = RegExp(r'[\w.]');

  static bool _addressEnds(String unit) =>
      _space.hasMatch(unit) || '<>"\'`]'.contains(unit);

  /// The index of [source] in the text, or null when it is none of its.
  int? _indexOf(int source) {
    var low = 0;
    var high = sources.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (sources[middle] < source) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < sources.length && sources[low] == source ? low : null;
  }

  /// Whether the unit of the text at [source] was written escaped, `\#`:
  /// an odd run of backslashes before it.
  bool _escaped(int source) {
    final low = _indexOf(source);
    if (low == null) return false;
    var slashes = 0;
    while (low - slashes > 0 && text[low - slashes - 1] == r'\') {
      slashes++;
    }
    return slashes.isOdd;
  }

  /// Where the link of the number or the key [match] found in [text] starts
  /// and its address, or null when it stays words. The rule of task 527,
  /// one with the helper's (`TrackerMentions.swift`), both held to
  /// `protocol/fixtures/tracker-mentions.json`: joined to a known name it
  /// is that project's or words; after a name and one space, that
  /// project's when it has the number; otherwise the page's own. A key is
  /// joined to its name alone. [named] says whether a name may start there.
  static (int, String)? _linkOf(
    String text,
    RegExpMatch match,
    MdNumberLinks numbers,
    bool Function(int index) named,
  ) {
    final routine = match.pattern == _routineKey;
    String? address(
      String? Function(int number)? target,
      String? Function(String key)? routineTarget,
    ) => routine
        ? routineTarget?.call(match[1]!)
        // Too long for an int: no address for it.
        : switch (int.tryParse(match[1]!)) {
            final number? => target?.call(number),
            null => null,
          };
    (int, String)? of((int, List<MdLinkName>) found) {
      final (start, names) = found;
      final name =
          names.where((name) => name.own).firstOrNull ??
          (names.length == 1 ? names.single : null);
      final target = address(name?.target, name?.routine);
      return target == null ? null : (start, target);
    }

    if (_nameBefore(text, match.start, numbers.names) case final found?
        when named(found.$1)) {
      return of(found);
    }
    if ((routine ? _routineStarts : _numberStarts).matchAsPrefix(
          text,
          match.start,
        ) ==
        null) {
      return null;
    }
    if (!routine &&
        match.start > 0 &&
        const {' ', '\u00A0', '\n'}.contains(text[match.start - 1])) {
      if (_nameBefore(text, match.start - 1, numbers.names) case final found?
          when named(found.$1)) {
        final link = of(found);
        if (link != null || found.$2.any((name) => name.own)) return link;
      }
    }
    final target = address(numbers.target, numbers.routine);
    return target == null ? null : (match.start, target);
  }

  /// The longest of [names] that ends at [end] of [text] and is a word by
  /// itself there: where it starts, and every project of that name.
  static (int, List<MdLinkName>)? _nameBefore(
    String text,
    int end,
    List<MdLinkName> names,
  ) {
    var length = 0;
    var found = <MdLinkName>[];
    for (final name in names) {
      final size = name.name.length;
      final start = end - size;
      if (size < length ||
          start < 0 ||
          text.substring(start, end).toLowerCase() != name.folded ||
          _nameStarts.matchAsPrefix(text, start) == null) {
        continue;
      }
      if (size > length) found = [];
      length = size;
      found.add(name);
    }
    return found.isEmpty ? null : (end - length, found);
  }

  /// [run] with each `#N` in it that [numbers] gives an address a link to
  /// it, the number alone or with its project's name before it ([_linkOf]),
  /// where [MdNumberLinks.at] takes it and [kept] does not keep it as
  /// written; a run that is a link or code already, and every run without
  /// [numbers], as it is.
  static Iterable<MdRun> _numberLinks(
    MdRun run,
    MdNumberLinks? numbers,
    bool Function(int source) kept,
  ) sync* {
    final routine = numbers?.routine;
    if (numbers == null ||
        run.ink & (MdInk.link | MdInk.code | MdInk.codeBlock) != 0 ||
        !(run.text.contains('#') ||
            routine != null && run.text.contains('@'))) {
      yield run;
      return;
    }
    final text = run.text;
    var from = 0;
    // `#N` and `@key` (task 426), in the order they are written.
    final matches = [
      ..._number.allMatches(text),
      if (routine != null) ..._routineKey.allMatches(text),
    ]..sort((a, b) => a.start.compareTo(b.start));
    for (final match in matches) {
      bool taken(int index) =>
          (numbers.at?.call(run.sources[index]) ?? true) &&
          !kept(run.sources[index]);
      if (!taken(match.start)) continue;
      final link = _linkOf(
        text,
        match,
        numbers,
        (index) =>
            index >= from &&
            taken(index) &&
            (numbers.together?.call(
                  run.sources[index],
                  run.sources[match.start],
                ) ??
                true),
      );
      if (link == null) continue;
      final (start, target) = link;
      if (start > from) {
        yield MdRun(
          text.substring(from, start),
          List.unmodifiable(run.sources.sublist(from, start)),
          ink: run.ink,
          wraps: run.wraps,
        );
      }
      yield MdRun(
        text.substring(start, match.end),
        List.unmodifiable(run.sources.sublist(start, match.end)),
        ink: run.ink | MdInk.link,
        target: target,
        number: true,
        wraps: run.wraps,
      );
      from = match.end;
    }
    if (from == 0) {
      yield run;
    } else if (from < text.length) {
      yield MdRun(
        text.substring(from),
        List.unmodifiable(run.sources.sublist(from)),
        ink: run.ink,
        wraps: run.wraps,
      );
    }
  }

  /// [address] without what GFM leaves after a bare address: the stops and
  /// marks of a sentence, a `)` with no `(` to pair it inside, an entity.
  static String _bareEnd(String address) {
    var end = address;
    while (true) {
      final last = end.isEmpty ? '' : end[end.length - 1];
      if ('?!.,:*_~'.contains(last) && last.isNotEmpty) {
        end = end.substring(0, end.length - 1);
      } else if (last == ')' &&
          ')'.allMatches(end).length > '('.allMatches(end).length) {
        end = end.substring(0, end.length - 1);
      } else if (last == ';' && _entityEnd.hasMatch(end)) {
        end = end.replaceFirst(_entityEnd, '');
      } else {
        return end;
      }
    }
  }

  int _runAt(int at, String char) {
    var end = at;
    while (end < text.length && text[end] == char) {
      end++;
    }
    return end - at;
  }

  /// A code span from the backticks at [at], or the backticks as text when
  /// no run of the same length closes them; the index after.
  int _code(int at) {
    final run = _runAt(at, '`');
    var close = at + run;
    while (close < text.length) {
      if (text[close] != '`') {
        close++;
        continue;
      }
      final length = _runAt(close, '`');
      if (length == run) break;
      close += length;
    }
    if (close >= text.length) {
      _literal(text.substring(at, at + run), sources.sublist(at, at + run));
      return at + run;
    }
    var from = at + run;
    var to = close;
    final inside = text.substring(from, to);
    if (inside.length >= 2 &&
        inside.startsWith(' ') &&
        inside.endsWith(' ') &&
        inside.trim().isNotEmpty) {
      from++;
      to--;
    }
    final piece = _Piece(
      text.substring(from, to).replaceAll('\n', ' '),
      sources.sublist(from, to),
    )..ink = MdInk.code;
    piece.wraps.add((start: sources[at], end: sources[close + run - 1] + 1));
    pieces.add(piece);
    return close + run;
  }

  /// Whether the run [at]..[end] is part of a path, an address or a file's
  /// name, which draw as written, as the design says of a bare path: inside
  /// a word with a `/` (`pkg/__init__.py`, `https://x.io/_a_/`), or
  /// anywhere in a word that is a file's name (`__init__.py`, `*.md`).
  /// Marks around such a word still mark: `**src/a.dart**`.
  bool _inPath(int at, int end) {
    var from = at, to = end;
    while (from > 0 && !_space.hasMatch(text[from - 1])) {
      from--;
    }
    while (to < text.length && !_space.hasMatch(text[to])) {
      to++;
    }
    final word = text.substring(from, to);
    final bare = word.replaceAll(_wordEdges, '');
    if (bare.isEmpty) return false;
    final start = from + word.indexOf(bare);
    if (bare.contains('/')) return at > start && end < start + bare.length;
    return _fileName.hasMatch(bare);
  }

  int _delimiterRun(int at) {
    final char = text[at];
    final run = _runAt(at, char);
    final end = at + run;
    final before = _at(at - 1), after = _at(end);
    final spaceBefore = _space.hasMatch(before),
        spaceAfter = _space.hasMatch(after);
    final markBefore = _punctuation.hasMatch(before),
        markAfter = _punctuation.hasMatch(after);
    final leftFlanking =
        !spaceAfter && (!markAfter || spaceBefore || markBefore);
    final rightFlanking =
        !spaceBefore && (!markBefore || spaceAfter || markAfter);
    var canOpen = leftFlanking, canClose = rightFlanking;
    if (char == '_') {
      canOpen = leftFlanking && (!rightFlanking || markBefore);
      canClose = rightFlanking && (!leftFlanking || markAfter);
    } else if (char == '*' &&
        _digit.hasMatch(before) &&
        _digit.hasMatch(after)) {
      canOpen = canClose = false;
    } else if (char == '~' && run != 2) {
      canOpen = canClose = false;
    }
    if ((char == '*' || char == '_') && _inPath(at, end)) {
      canOpen = canClose = false;
    }
    pieces.add(_Piece(text.substring(at, end), sources.sublist(at, end)));
    if (canOpen || canClose) {
      delimiters.add(
        _Delimiter(pieces.length - 1, run, char, canOpen, canClose),
      );
    }
    return end;
  }

  /// A `]` at [at]: closes the last bracket into a link or an image when
  /// what follows (or the words inside) name one; the index after.
  int _close(int at) {
    if (brackets.isEmpty) {
      _literal(']', [sources[at]]);
      return at + 1;
    }
    final opener = brackets.removeLast();
    if (!opener.active) {
      _literal(']', [sources[at]]);
      return at + 1;
    }
    final link = _inlineLink(at + 1) ?? _referenceLink(opener, at);
    if (link == null) {
      _literal(']', [sources[at]]);
      return at + 1;
    }
    final (:target, :end, :name) = link;
    _emphasis(opener.delimiters);
    final wrap = (start: sources[opener.at], end: sources[end - 1] + 1);
    pieces[opener.piece]
      ..text = ''
      ..sources = const [];
    if (opener.image && pictures) _nameUncaptioned(opener.piece + 1, name);
    for (var p = opener.piece + 1; p < pieces.length; p++) {
      final piece = pieces[p];
      if (piece.target == null || piece.leadsToPicture) {
        piece
          ..target = target
          ..leadsToPicture = opener.image;
      }
      if (opener.image) piece.picture = target;
      piece
        ..ink |= MdInk.link
        ..wraps.add(wrap);
    }
    if (!opener.image) {
      for (final bracket in brackets) {
        if (!bracket.image) bracket.active = false;
      }
    }
    return end;
  }

  /// Puts the [name] of an image's address in the place of its caption,
  /// the pieces from [from] on, when they hold no word.
  void _nameUncaptioned(int from, ({int start, int end}) name) {
    for (var p = from; p < pieces.length; p++) {
      if (pieces[p].text.trim().isNotEmpty) return;
    }
    if (name.start == name.end) return;
    pieces
      ..removeRange(from, pieces.length)
      ..add(
        _Piece(
          text.substring(name.start, name.end),
          sources.sublist(name.start, name.end),
        )..standIn = true,
      );
  }

  /// Where the last part of the address [from]..[to] stands, or the kind of
  /// a `data:` one, `data:image/png`.
  ({int start, int end}) _nameIn(int from, int to) {
    final address = text.substring(from, to);
    if (address.toLowerCase().startsWith('data:')) {
      final kind = address.indexOf(RegExp('[;,]'));
      return (start: from, end: kind < 0 ? to : from + kind);
    }
    var end = address.length;
    while (end > 1 && address[end - 1] == '/') {
      end--;
    }
    final slash = end < 2 ? -1 : address.lastIndexOf('/', end - 1);
    return (start: from + slash + 1, end: from + end);
  }

  /// `(destination "title")` at [at]: the destination, the index after
  /// the `)`, and where the destination's name stands ([_nameIn]).
  _Link? _inlineLink(int at) {
    if (at >= text.length || text[at] != '(') return null;
    var i = _skipSpace(at + 1);
    String destination;
    final ({int start, int end}) name;
    if (i < text.length && text[i] == '<') {
      final close = text.indexOf('>', i + 1);
      if (close < 0) return null;
      destination = text.substring(i + 1, close);
      if (destination.contains('\n') || destination.contains('<')) {
        return null;
      }
      name = _nameIn(i + 1, close);
      i = close + 1;
    } else {
      final from = i;
      var depth = 0;
      while (i < text.length) {
        final char = text[i];
        if (char == r'\' && i + 1 < text.length) {
          i += 2;
          continue;
        }
        if (_space.hasMatch(char)) break;
        if (char == '(') depth++;
        if (char == ')') {
          if (depth == 0) break;
          depth--;
        }
        i++;
      }
      if (depth != 0) return null;
      destination = _unescape(text.substring(from, i));
      name = _nameIn(from, i);
    }
    final beforeTitle = i;
    i = _skipSpace(i);
    if (i < text.length && i > beforeTitle && '"\'('.contains(text[i])) {
      final close = text[i] == '(' ? ')' : text[i];
      var j = i + 1;
      while (j < text.length && text[j] != close) {
        if (text[j] == r'\') j++;
        j++;
      }
      if (j >= text.length) return null;
      i = _skipSpace(j + 1);
    }
    if (i >= text.length || text[i] != ')') return null;
    return (target: destination, end: i + 1, name: name);
  }

  /// `[label]`, `[]` or nothing after the `]` at [at], read by
  /// [references]: the target, the index after, and the label's place, or
  /// that of the words themselves.
  _Link? _referenceLink(_Bracket opener, int at) {
    final words = text.substring(opener.at + (opener.image ? 2 : 1), at);
    if (at + 1 < text.length && text[at + 1] == '[') {
      final close = text.indexOf(']', at + 2);
      if (close >= 0) {
        final label = text.substring(at + 2, close);
        final target =
            references[mdReferenceLabel(label.isEmpty ? words : label)];
        if (target != null) {
          return (
            target: target,
            end: close + 1,
            name: (start: at + 2, end: close),
          );
        }
        if (label.isNotEmpty) return null;
      }
    }
    final target = references[mdReferenceLabel(words)];
    return target == null
        ? null
        : (target: target, end: at + 1, name: (start: at, end: at));
  }

  static String _unescape(String text) => text.replaceAllMapped(
    RegExp(r'''\\([!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~])'''),
    (match) => match[1]!,
  );

  int _skipSpace(int at) {
    var i = at;
    while (i < text.length && _space.hasMatch(text[i])) {
      i++;
    }
    return i;
  }

  /// An autolink at [at], raw HTML as it is written ([_rawHtml]), or the
  /// `<` as text; the index after.
  int _angle(int at) {
    final link =
        _autolink.matchAsPrefix(text, at) ?? _email.matchAsPrefix(text, at);
    if (link == null) {
      if (_rawHtml.matchAsPrefix(text, at) case final html?) {
        _literal(html[0]!, sources.sublist(at, html.end));
        _html.add((start: sources[at], end: sources[html.end - 1] + 1));
        return html.end;
      }
      _literal('<', [sources[at]]);
      return at + 1;
    }
    final address = link[1]!;
    final piece = _Piece(address, sources.sublist(at + 1, link.end - 1))
      ..ink = MdInk.link
      ..target = address.contains(':') ? address : 'mailto:$address';
    piece.wraps.add((start: sources[at], end: sources[link.end - 1] + 1));
    pieces.add(piece);
    return link.end;
  }

  /// Pairs the delimiters from [bottom] up, as CommonMark's "process
  /// emphasis" does, and inks the pieces between each pair.
  void _emphasis(int bottom) {
    final openersBottom = <(String, int, bool), int>{};
    for (var c = bottom; c < delimiters.length; c++) {
      final closer = delimiters[c];
      if (!closer.active || !closer.canClose) continue;
      while (closer.remaining > 0) {
        final key = (closer.char, closer.remaining % 3, closer.canOpen);
        final floor = openersBottom[key] ?? bottom;
        _Delimiter? opener;
        var o = c - 1;
        for (; o >= floor; o--) {
          final candidate = delimiters[o];
          if (!candidate.active ||
              !candidate.canOpen ||
              candidate.char != closer.char ||
              candidate.remaining == 0) {
            continue;
          }
          if (closer.char == '~' && candidate.remaining != closer.remaining) {
            continue;
          }
          final odd =
              (candidate.canClose || closer.canOpen) &&
              (candidate.remaining + closer.remaining) % 3 == 0 &&
              !(candidate.remaining % 3 == 0 && closer.remaining % 3 == 0);
          if (odd) continue;
          opener = candidate;
          break;
        }
        if (opener == null) {
          openersBottom[key] = c;
          if (!closer.canOpen) closer.active = false;
          break;
        }
        final n = closer.char == '~'
            ? 2
            : (opener.remaining >= 2 && closer.remaining >= 2 ? 2 : 1);
        final inkOf = switch ((closer.char, n)) {
          ('~', _) => MdInk.strike,
          (_, 2) => MdInk.bold,
          _ => MdInk.italic,
        };
        final openPiece = pieces[opener.piece];
        final closePiece = pieces[closer.piece];
        final openEnd = opener.count - opener.taken;
        final wrap = (
          start: openPiece.sources[openEnd - n],
          end: closePiece.sources[closer.left + n - 1] + 1,
        );
        opener.taken += n;
        closer.left += n;
        for (var p = opener.piece + 1; p < closer.piece; p++) {
          pieces[p]
            ..ink |= inkOf
            ..wraps.add(wrap);
        }
        for (var d = o + 1; d < c; d++) {
          delimiters[d].active = false;
        }
        if (opener.remaining == 0) opener.active = false;
      }
      if (closer.remaining == 0) closer.active = false;
    }
    for (var d = bottom; d < delimiters.length; d++) {
      final delimiter = delimiters[d];
      final piece = pieces[delimiter.piece];
      final from = delimiter.left, to = delimiter.count - delimiter.taken;
      piece
        ..text = piece.text.substring(from, to)
        ..sources = piece.sources.sublist(from, to);
    }
    delimiters.removeRange(bottom, delimiters.length);
  }

  List<MdRun> _runs() {
    final runs = <MdRun>[];
    final out = StringBuffer();
    final at = <int>[];
    _Piece? kind;
    void flush() {
      final piece = kind;
      if (piece == null || out.isEmpty) return;
      runs.add(
        MdRun(
          '$out',
          List.unmodifiable(at),
          ink: piece.ink | ink,
          target: piece.target,
          picture: piece.picture,
          standIn: piece.standIn,
          wraps: List.unmodifiable(piece.wraps),
        ),
      );
      out.clear();
      at.clear();
    }

    for (final piece in pieces) {
      if (piece.text.isEmpty) continue;
      final previous = kind;
      final same =
          previous != null &&
          previous.ink == piece.ink &&
          previous.target == piece.target &&
          previous.picture == piece.picture &&
          previous.standIn == piece.standIn &&
          _sameWraps(previous.wraps, piece.wraps);
      if (!same) {
        flush();
        kind = piece;
      }
      out.write(piece.text);
      at.addAll(piece.sources);
    }
    flush();
    return runs;
  }

  static bool _sameWraps(List<MdRange> a, List<MdRange> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
