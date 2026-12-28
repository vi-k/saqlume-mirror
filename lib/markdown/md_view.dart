import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../console/console_link.dart';
import '../console/console_palette.dart';
import '../highlight/code_tones.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/section_colours.dart';
import '../project/watched_file.dart';
import 'md_ansi.dart';
import 'md_diff.dart';
import 'md_doc.dart';
import 'md_grid_view.dart';
import 'md_inline.dart' show MdRange;
import 'md_layout.dart' show mdSourceInks;
import 'md_map.dart';
import 'md_over.dart';
import 'md_pictures.dart';

/// A markdown file, or a plain text file ([plain]), read only, on the
/// console's grid ([MdGridView]), as its [look] says: the source, every
/// mark kept and quiet, tables aligned, a markdown file's lines numbered
/// ([MdGridView.numbered]); or the text, the marks gone, tables in frames.
/// The owner's word of 2026-11-10: «я хочу, чтобы saqlume сам мог
/// открывать md без сторонних инструментов. только чтение». See
/// `docs/records/2026-11-10-md-viewer-design.md` and
/// `docs/records/2026-11-10-md-grid-design.md`.
///
/// The file is read through [document], which follows it as other programs
/// write it, and is never edited from here. When the file is gone, or is
/// not UTF-8, the last text read stays under a bar that says so.
///
/// Links, a selection and its copies, a table's cells and the keys are the
/// grid's: a relative link is read from the file's folder, a bare path from
/// [folder].
class MarkdownView extends StatefulWidget {
  const MarkdownView({
    super.key,
    required this.path,
    required this.document,
    required this.links,
    this.folder,
    this.look = MdLook.text,
    this.base,
    this.plain = false,
    this.language,
    this.symbols = false,
    this.tonesOf = codeTonesAway,
    this.place,
    this.placeLines = 0,
    this.jump,
    this.change,
    this.onPlace,
    this.onChanges,
    this.over,
    this.onLine,
    this.lines,
    this.onDismiss,
  });

  /// The file's absolute path.
  final String path;

  /// The folder of the session the file was opened from: a bare path in
  /// the text is read from it, as the console reads it, and a file outside
  /// it is asked about as there. The file's own folder when none.
  final String? folder;

  /// The file, from `WatchedFiles.hold(path)`.
  final WatchedFile document;

  final ConsoleLinks links;

  /// How the file is drawn; a tab opens as its source.
  final MdLook look;

  /// The file's text in its last commit, which [MdLook.changes] draws it
  /// against ([MdDiff]): the file's lines and the commit's removed ones
  /// among them, each on the ground of what it is, as written — a
  /// markdown file's too, in the colours of its source — numbered as the
  /// file's lines, a code file's in its tones, a log without its escape
  /// codes, on both sides. Found away from the window for a long text;
  /// till it is, and with none, the file is drawn as its source.
  ///
  /// The place told and given, and a line a link names, are the file's
  /// still: each look carries what is at the top into the other.
  final String? base;

  /// Whether the file is plain text, `.txt` or `.log`, and not markdown:
  /// its lines are drawn as written, no mark read in them ([MdDoc.plain]),
  /// in the [MdLook.source] look whatever [look] says. Its ANSI escape
  /// codes are read and not shown: a log is drawn in the colours they set
  /// ([mdAnsiRead]), and copied and found without them. One with none, of
  /// a language its lines hold ([codeLanguageOfText]), as the helper's
  /// journal of JSON, is in that language's tones, its lines wrapped still.
  final bool plain;

  /// A code file's language, a Prism name ([codeLanguageOfPath]): its
  /// [plain] lines in their tones, cut by [tonesOf] away from the window,
  /// and scrolled sideways rather than wrapped. The owner on 2026-11-22:
  /// «1 по умолчанию у нас», a code file's Command-click to a tab.
  final String? language;

  /// Whether a TLA+ file's operators are drawn as their symbols
  /// ([MdDoc.symbols]).
  final bool symbols;

  /// Cuts a code file's tones; none when it does not.
  final Future<Uint8List?> Function(String code, String language) tonesOf;

  /// Where in the text the file opens, and where it is told it is read:
  /// see [MdGridView.place].
  final int? place;

  /// Lines from [place]'s own line to the top, as [onPlace] told them: a
  /// file left in the middle of a tall picture opens there again. In the
  /// text look alone.
  final int placeLines;

  /// The line a link named, 1 for the first, or the heading it named by
  /// its section, `notes.md#раздел` ([mdHeadingNode], task 406), to show at
  /// the top once the text is read; a new [number] goes there again, though
  /// the file is shown already. Where it lands is told to [onPlace]. A
  /// section no heading has leaves the file where it is.
  final ({int? line, String? anchor, int number})? jump;

  /// In [MdLook.changes], which of the file's changes ([MdDiff.changes]) to
  /// show, [changeLead] lines under the top, 0 for the first and -1 for the
  /// last; a new [number] goes there again. It is shown once the changes are
  /// found, and [place] is the place till then (task 452).
  final ({int index, int number})? change;

  /// How many lines stand over a change shown ([change]).
  static const changeLead = 3;

  /// Told the source offset at the top as the text is scrolled, and where
  /// a [jump] went; with it the lines from its own line to the top
  /// ([placeLines]), 0 but in the text look.
  final void Function(int place, int lines)? onPlace;

  /// In [MdLook.changes], told after a frame how many changes the file has
  /// and which one stands at the top, -1 before the first: once they are
  /// found, and as the text is scrolled.
  final void Function(int count, int index)? onChanges;

  /// In [MdLook.changes], what stands over the changes found, at the lines
  /// of their text ([MdGridView.over]). They are of the document and [base]
  /// given last only when [fresh]: those of a long text are found a while
  /// after it.
  final MdOver Function(
    BuildContext context,
    MdDiff diff,
    MdOverSpace space, {
    required bool fresh,
  })?
  over;

  /// In [MdLook.changes], told the line of the changes' text under the
  /// pointer ([MdGridView.onLine]).
  final ValueChanged<int?>? onLine;

  /// Finds and shows the lines of the text drawn.
  final MarkdownLines? lines;

  /// Esc with nothing in the file to let go: no find bar, cells or
  /// selection.
  final VoidCallback? onDismiss;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

/// The lines a [MarkdownView] draws, for the one that lays something over
/// them ([MarkdownView.over]): numbered from 0 in the text drawn, the
/// changes' in [MdLook.changes].
class MarkdownLines {
  _MarkdownViewState? _view;
  MdGridViewState? get _grid => _view?._grid.currentState;

  /// The line at [global], the nearest one above or under them.
  int? near(Offset global) => _grid?.sourceLineNear(global);

  /// Brings [line] into sight ([MdGridViewState.showLine]).
  void show(int line, {int? lead}) => _grid?.showLine(line, lead: lead);

  /// The lines of the text selected, both ends taken in; null with none
  /// selected.
  ({int first, int last})? get selected => _grid?.selectedLines;
}

/// From how long a file's text is read away from the window, a text file's
/// ([mdPlainAway]) and a markdown file's ([mdMarkdownAway]): a shorter one
/// takes it less than a frame.
const mdReadAwayFrom = 256 * 1024;

/// From how long a markdown file's inks for its changes are read away from
/// the window: every line of it is, its code cut into tones.
const _inksAwayFrom = 32 * 1024;

/// [mdSourceInks] in an isolate. On its own, not in the view's state: a
/// closure there holds the state too, which cannot be sent, and the files
/// read away stood with no colour at all.
Future<Int32List> _inksAway(String text) =>
    Isolate.run(() => mdSourceInks(text));

/// What each doc [mdPlainAway] read was read from, its raw text with its
/// ANSI codes, and the language found in its lines: a tab shown again
/// finds its doc by the file's text ([mdPlainKnown]).
final _readFrom = Expando<({String raw, String? held})>();

/// The doc [mdPlainAway] read from [raw] and the language it found, when
/// the grid still keeps it ([mdKeptWhere]); null when it is to be read
/// again. A tab shown again takes it, and its layout with it, rather than
/// reading the file away from the window anew and laying it out from its
/// start (the review of task 302's design).
({MdDoc doc, String? held})? mdPlainKnown(String raw) {
  final doc = mdKeptWhere((doc) => _readFrom[doc]?.raw == raw);
  if (doc == null) return null;
  return (doc: doc, held: _readFrom[doc]!.held);
}

/// A markdown file's [raw] text read away from the window, in an isolate,
/// as its tab reads it ([MdDoc.parse], its HTML comments hidden and its
/// lines of pictures apart), and kept
/// for the grid to find ([mdKeepParsed]). Reading `docs/architecture.md`,
/// 728 KB, its blocks held the window a tenth of a second in the tests'
/// VM, more on a debug build (task 302).
Future<MdDoc> mdMarkdownAway(String raw) async {
  final doc = await Isolate.run(() => _parseMarkdown(raw));
  mdKeepParsed(doc);
  return doc;
}

MdDoc _parseMarkdown(String raw) =>
    MdDoc.parse(raw, hideComments: true, pictures: true);

/// A text file's [raw] text read away from the window, in an isolate: its
/// ANSI escape codes ([mdAnsiRead]), the language its lines hold when it
/// has none ([codeLanguageOfText]) and its doc ([MdDoc.plain]), kept for
/// the grid to find ([mdKeepParsed]). A log of 18 MB held the window half
/// a second reading them (the owner, 2026-11-30: «сделай и разбор при
/// открытии в изоляте»).
Future<({MdDoc doc, String? held})> mdPlainAway(String raw) async {
  final known = mdAnsiKnown();
  final read = await Isolate.run(() => _readPlain(raw, known));
  if (read.doc.looks case final looks?) {
    mdAnsiAdopt(known.length, read.found, looks);
  }
  mdKeepParsed(read.doc);
  _readFrom[read.doc] = (raw: raw, held: read.held);
  return (doc: read.doc, held: read.held);
}

({MdDoc doc, String? held, List<MdAnsiLook> found}) _readPlain(
  String raw,
  List<MdAnsiLook> known,
) {
  mdAnsiLearn(known);
  final read = mdAnsiRead(raw);
  final text = read?.text ?? raw;
  return (
    doc: MdDoc.plain(text, looks: read?.looks),
    held: read == null ? codeLanguageOfText(text) : null,
    found: mdAnsiKnown().sublist(known.length),
  );
}

class _MarkdownViewState extends State<MarkdownView> {
  String _text = '';

  /// The reads of the document asked for and the last one shown, by
  /// number: a read away from the window ([mdPlainAway], [mdMarkdownAway])
  /// shows when no later one has. One goes at a time, the text read last ([_next]) after
  /// it.
  var _asked = 0, _shown = 0;
  String? _next;
  var _away = false;

  /// A text file's looks of its ANSI escape codes, gone from [_text].
  Uint16List? _looks;

  /// The language a text file's lines were found to hold, when its name
  /// tells none ([codeLanguageOfText]).
  String? _held;

  /// A code file's tones and the text they were cut for, and the text
  /// whose are being cut. While a new text's are, the old ones stay on it
  /// up to the first unit that changed.
  Uint8List? _tones;
  String? _toned;
  String? _toning;

  /// The source offset of the line [MarkdownView.jump] named, once gone
  /// there, and which jump that was; the grid is made again for each jump,
  /// since it reads its place only when it is made.
  int? _jumped;
  int? _jumpNumber;

  /// The source range of the line jumped to, lit and let fade.
  MdRange? _flash;
  var _grid = GlobalKey<MdGridViewState>();

  /// Told as the grid scrolls or is laid out again, for its map.
  final _moved = ValueNotifier(0);

  /// The changes drawn in [MdLook.changes], once found, and the base they
  /// were found against, as read: a log's without its escape codes, their
  /// looks apart. The ones found last stay while the next are found.
  MdDiff? _diff;
  Uint16List? _baseLooks;
  String? _baseText;

  /// The base and the text the changes were asked for last, and the
  /// number of the ask: an answer for an older one is dropped.
  String? _askedBase, _askedText;
  var _comparing = 0;

  /// The comparison [_diff] is of.
  var _compared = 0;

  /// Whether [_diff] is of the document's text and [MarkdownView.base].
  bool get _isCompared => _shown == _asked && _compared == _comparing;

  /// Where in the changes' text [MarkdownView.change] went last and which
  /// change that was, the place at the top there as told last, and what
  /// [MarkdownView.onChanges] was told.
  int? _changePlace;
  int _changesTop = 0;

  /// The change gone to, till the text is scrolled from there: near the
  /// file's end it cannot stand at the top, and the top then says of one
  /// before it. [_shownTop] is the top as the grid took it.
  int? _shownChange, _shownTop;
  int? _changeNumber;
  (int, int)? _toldChanges;

  /// The changes the grid was given last, null for the file's own text:
  /// a new [MdDiff] or none carries the place at the top through them.
  MdDiff? _gridDiff;

  /// Tones cut for [MdLook.changes] by text and language, the last few,
  /// and those being cut.
  final _cutTones = <(String, String), Uint8List?>{};
  final _cutting = <(String, String)>{};

  /// The tones and the looks of [_diff]'s text, and what they were joined
  /// of.
  Uint8List? _jointTones;
  Object? _jointTonesOf;
  Uint16List? _jointLooks;
  Object? _jointLooksOf;

  /// The inks of a markdown file's texts as its source ([mdSourceInks]), the
  /// last few, the texts being read for them, and the two of [_diff] joined.
  final _readInks = <String, Int32List>{};
  final _inking = <String>{};
  Int32List? _jointInks;
  Object? _jointInksOf;

  /// A markdown file's pictures (task 517), kept as the grid is made again.
  MdPictureBook? _pictures;

  MdPictureBook? _picturesOf() =>
      widget.plain ? null : MdPictureBook(folder: _folder, links: widget.links);

  @override
  void initState() {
    super.initState();
    _pictures = _picturesOf();
    widget.lines?._view = this;
    widget.document.addListener(_changed);
    _read();
  }

  @override
  void didUpdateWidget(MarkdownView old) {
    super.didUpdateWidget(old);
    if (!identical(old.lines, widget.lines)) {
      if (identical(old.lines?._view, this)) old.lines?._view = null;
      widget.lines?._view = this;
    }
    if (old.path != widget.path ||
        old.plain != widget.plain ||
        !identical(old.links, widget.links)) {
      // The grid, built after this, still listens to the old one till then.
      final was = _pictures;
      WidgetsBinding.instance.addPostFrameCallback((_) => was?.dispose());
      _pictures = _picturesOf();
    }
    if (identical(old.document, widget.document)) {
      _aim();
      _compare();
      if (widget.change != old.change) _aimAtChange();
      return;
    }
    old.document.removeListener(_changed);
    widget.document.addListener(_changed);
    _read();
  }

  @override
  void dispose() {
    if (identical(widget.lines?._view, this)) widget.lines?._view = null;
    widget.document.removeListener(_changed);
    _moved.dispose();
    _pictures?.dispose();
    super.dispose();
  }

  void _changed() => setState(_read);

  /// Takes in the document's text: a file gone or not UTF-8 leaves the
  /// text last read.
  void _read() {
    final document = widget.document;
    if (document.state == WatchedFileState.loading) return;
    _asked++;
    final raw = document.text;
    if (widget.language == null && raw.length >= mdReadAwayFrom) {
      // A text read before, kept with its layout, shows at once.
      if (widget.plain) {
        if (mdPlainKnown(raw) case final known?) {
          _shown = _asked;
          _take(known.doc, known.held);
          return;
        }
      }
      if (widget.plain ||
          mdKnownParsed(
                raw,
                hideComments: true,
                pictures: true,
                symbols: widget.symbols,
              ) ==
              null) {
        _next = raw;
        if (!_away) _readAway();
        return;
      }
    }
    _shown = _asked;
    _readHere(raw);
  }

  /// Reads [raw] in the window: a text file's ANSI codes and the language
  /// its lines hold; a markdown file's doc is read by the grid.
  void _readHere(String raw) {
    final read = widget.plain && widget.language == null
        ? mdAnsiRead(raw)
        : null;
    _text = read?.text ?? raw;
    _looks = read?.looks;
    _held = widget.plain && widget.language == null && read == null
        ? codeLanguageOfText(_text)
        : null;
    _tone();
    _aim();
    _compare();
  }

  /// Takes the text of [doc], read away from the window, and the language
  /// found in its lines.
  void _take(MdDoc doc, String? held) {
    _text = doc.text;
    _looks = doc.looks;
    _held = held;
    _tone();
    _aim();
    _compare();
  }

  /// Reads the texts [_read] left for it away from the window, one at a
  /// time, the last one asked for next. One whose reading fails is read in
  /// the window: the reads after it still show.
  Future<void> _readAway() async {
    _away = true;
    try {
      for (var next = _next; next != null; next = _next) {
        final raw = next;
        _next = null;
        final number = _asked;
        ({MdDoc doc, String? held})? read;
        try {
          read = widget.plain
              ? await mdPlainAway(raw)
              : (doc: await mdMarkdownAway(raw), held: null);
        } catch (error, stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'markdown',
              context: ErrorDescription('reading a file away from the window'),
            ),
          );
        }
        if (!mounted) return;
        if (number <= _shown) continue;
        setState(() {
          _shown = number;
          if (read == null) {
            _readHere(raw);
          } else {
            _take(read.doc, read.held);
          }
        });
      }
    } finally {
      _away = false;
    }
  }

  /// Asks for the text's tones when it is in a language, a code file's or
  /// one its lines hold, and they are not
  /// there or asked for.
  void _tone() {
    final language = widget.language ?? _held;
    final text = _text;
    if (language == null || text == _toned || text == _toning) return;
    final old = _tones, oldText = _toned;
    if (old != null && oldText != null) {
      var same = 0;
      final most = text.length < oldText.length ? text.length : oldText.length;
      while (same < most && text.codeUnitAt(same) == oldText.codeUnitAt(same)) {
        same++;
      }
      _tones = Uint8List(text.length)..setRange(0, same, old);
      _toned = text;
    }
    _toning = text;
    widget.tonesOf(text, language).then((tones) {
      if (!mounted || _toning != text) return;
      setState(() {
        _tones = tones;
        _toned = text;
        _toning = null;
      });
    });
  }

  /// Whether the file's escape codes are read: a text file's, not in a
  /// language.
  bool get _readsAnsi => widget.plain && widget.language == null;

  /// Asks for the file's changes against [MarkdownView.base], in
  /// [MdLook.changes], unless they are asked for this base and text
  /// already: here for a short text, away from the window for a long one.
  void _compare() {
    final base = widget.look == MdLook.changes ? widget.base : null;
    if (base == null || _shown == 0) return;
    final text = _text;
    if (base == _askedBase && text == _askedText) return;
    _askedBase = base;
    _askedText = text;
    final number = ++_comparing;
    final readsAnsi = _readsAnsi;
    if (base.length < mdReadAwayFrom && text.length < mdReadAwayFrom) {
      final read = readsAnsi ? mdAnsiRead(base) : null;
      final baseText = read?.text ?? base;
      _took(number, baseText, read?.looks, MdDiff.of(baseText, text));
      return;
    }
    unawaited(() async {
      var baseText = base;
      Uint16List? looks;
      if (readsAnsi) {
        final read = await mdPlainAway(base);
        baseText = read.doc.text;
        looks = read.doc.looks;
      }
      final diff = await mdDiffAway(baseText, text);
      if (!mounted || number != _comparing) return;
      setState(() => _took(number, baseText, looks, diff));
    }());
  }

  void _took(int number, String baseText, Uint16List? looks, MdDiff diff) {
    _compared = number;
    _baseText = baseText;
    _baseLooks = looks;
    if (_diff case final before?) {
      _changesTop = _topOf(diff, before.fileOf(_changesTop));
    }
    _diff = diff;
    _aimAtChange();
  }

  /// To the change [MarkdownView.change] names, once the changes of the text
  /// shown are found.
  void _aimAtChange() {
    final diff = _diff;
    if (diff == null || widget.look != MdLook.changes) return;
    final change = widget.change;
    if (change != null &&
        change.number != _changeNumber &&
        _askedBase == widget.base) {
      _changeNumber = change.number;
      final lines = diff.changes;
      if (lines.isNotEmpty) {
        final index = change.index < 0 ? lines.length - 1 : change.index;
        final line = lines[index.clamp(0, lines.length - 1)];
        final place = diff.startOf(line - MarkdownView.changeLead);
        _changePlace = place;
        _changesTop = place;
        _shownChange = index.clamp(0, lines.length - 1);
        _shownTop = null;
        _grid = GlobalKey();
      }
    }
    _tellChanges();
  }

  /// Tells [MarkdownView.onChanges] of the change at the top.
  void _tellChanges() {
    final diff = _diff;
    if (diff == null || widget.onChanges == null) return;
    var index = -1;
    if (_shownChange case final shown? when shown < diff.changes.length) {
      index = shown;
    } else {
      final last = diff.lineAt(_changesTop) + MarkdownView.changeLead;
      for (final line in diff.changes) {
        if (line > last) break;
        index++;
      }
    }
    final told = (diff.changes.length, index);
    if (_toldChanges == told) return;
    _toldChanges = told;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _toldChanges == told) {
        widget.onChanges?.call(told.$1, told.$2);
      }
    });
  }

  /// The tones of [text] in [language] for [MdLook.changes]: cut away from
  /// the window when first asked, null till they are.
  Uint8List? _tonesFor(String text, String language) {
    final key = (text, language);
    if (_cutTones.containsKey(key)) return _cutTones[key];
    if (_cutting.add(key)) {
      widget.tonesOf(text, language).then((tones) {
        if (!mounted) return;
        setState(() {
          _cutting.remove(key);
          _cutTones[key] = tones;
          while (_cutTones.length > 4) {
            _cutTones.remove(_cutTones.keys.first);
          }
        });
      });
    }
    return null;
  }

  /// [diff]'s text's tones: of the file and of the base, each cut whole,
  /// so that a comment or a string over lines is right on either side.
  Uint8List? _tonesOfDiff(MdDiff diff, String? language) {
    final baseText = _baseText;
    if (language == null || baseText == null) return null;
    final file = language == (widget.language ?? _held) && _toned == _text
        ? _tones
        : _tonesFor(_text, language);
    final base = _tonesFor(baseText, language);
    if (file == null && base == null) return null;
    final of = (diff, file, base);
    if (_jointTonesOf != of) {
      _jointTonesOf = of;
      _jointTones = diff.joined(file, base, Uint8List.new);
    }
    return _jointTones;
  }

  /// [diff]'s text's looks of a log's escape codes, of the file and of
  /// the base.
  Uint16List? _looksOfDiff(MdDiff diff) {
    final file = _looks, base = _baseLooks;
    if (file == null && base == null) return null;
    final of = (diff, file, base);
    if (_jointLooksOf != of) {
      _jointLooksOf = of;
      _jointLooks = diff.joined(file, base, Uint16List.new);
    }
    return _jointLooks;
  }

  /// The inks of the markdown [text] in the source look: read here for a
  /// short one, away from the window for another, null till they are.
  Int32List? _inksFor(String text) {
    if (_readInks[text] case final known?) return known;
    if (text.length < _inksAwayFrom) return _keepInks(text, mdSourceInks(text));
    if (_inking.add(text)) {
      unawaited(() async {
        final inks = await _inksAway(text);
        if (!mounted) return;
        setState(() {
          _inking.remove(text);
          _keepInks(text, inks);
        });
      }());
    }
    return null;
  }

  Int32List _keepInks(String text, Int32List inks) {
    _readInks[text] = inks;
    while (_readInks.length > 4) {
      _readInks.remove(_readInks.keys.first);
    }
    return inks;
  }

  /// [diff]'s text's inks, a markdown file's: each side read whole, so that
  /// a line is what it is in its own text.
  Int32List? _inksOfDiff(MdDiff diff) {
    final file = _inksFor(_text);
    final base = _inksFor(_baseText!);
    if (file == null && base == null) return null;
    final of = (diff, file, base);
    if (_jointInksOf != of) {
      _jointInksOf = of;
      _jointInks = diff.joined(file, base, Int32List.new);
    }
    return _jointInks;
  }

  /// To the line [MarkdownView.jump] names, once the text is read.
  void _aim() {
    final jump = widget.jump;
    if (jump == null || jump.number == _jumpNumber) return;
    if (widget.document.state == WatchedFileState.loading || _shown == 0) {
      return;
    }
    final line = jump.line ?? _headingLine(jump.anchor);
    if (line == null) {
      _jumpNumber = jump.number;
      return;
    }
    final place = mdLineStart(_text, line);
    final end = _text.indexOf('\n', place);
    _jumpNumber = jump.number;
    _jumped = place;
    _flash = (start: place, end: end < 0 ? _text.length : end);
    _grid = GlobalKey();
    widget.onPlace?.call(place, 0);
  }

  /// The line, 1 for the first, of the heading whose anchor is [section]
  /// in the text, read as the grid reads it, or as it was read last; null
  /// when no heading has it, or the text is plain lines.
  int? _headingLine(String? section) {
    if (section == null || widget.plain) return null;
    final doc =
        mdKeptWhere((doc) => doc.text == _text && !doc.plain) ??
        MdDoc.parse(_text);
    final node = mdHeadingNode(doc, section);
    return node == null ? null : doc.nodes[node].firstLine + 1;
  }

  /// Where the top of the file's text at [file] stands in [diff]'s: the
  /// file's start is the joint text's, the lines removed at its head shown
  /// too (the review of task 27's code, finding 2).
  static int _topOf(MdDiff diff, int file) =>
      file <= 0 ? 0 : diff.jointOf(file);

  /// The grid with the map of the file's changes on its right (the owner at
  /// the trial of task 452: «для диффов нужен minimap, чтобы сразу было
  /// видно, где изменения»); no map where nothing changed.
  Widget _mapped() {
    final grid = _gridView();
    final diff = _gridDiff;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              _moved.value++;
              return false;
            },
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (_) {
                _moved.value++;
                return false;
              },
              child: grid,
            ),
          ),
        ),
        if (diff != null && diff.runs.isNotEmpty)
          MdPageMap(
            name: 'changes-map',
            grid: _grid,
            width: mapWidth,
            moved: _moved,
            page: (height, line) => _changesMap(diff, height, line),
          ),
      ],
    );
  }

  /// How wide the map of the changes is.
  static const mapWidth = 12.0;

  /// The changes on a map of [height]: the whole of the text always, so that
  /// each change is seen at once however long the file is, where History's
  /// map shows a part of a long page. A run of lines removed on its left and
  /// one added on its right, each two points high at the least. A text that
  /// fits its place has them beside its lines.
  MdMapPage? _changesMap(MdDiff diff, double height, double line) {
    final runs = diff.runs;
    final map = _grid.currentState?.map(
      [for (final run in runs) run.start],
      ends: [for (final run in runs) run.next],
    );
    if (map == null || height <= 0) return null;
    final whole = math.max(map.whole, map.view);
    final frame = MdMapFrame(
      whole: whole,
      view: map.view,
      top: map.top,
      height: height,
      scale: height / whole,
    );
    final brightness = Theme.of(context).brightness;
    Paint ink(SectionHue hue) =>
        Paint()..color = sectionHueColour(hue, brightness);
    final added = ink(SectionHue.green), removed = ink(SectionHue.red);
    return (
      frame: frame,
      strokes: (canvas, size) {
        final wide = (size.width - 1) / 2;
        for (final (index, run) in runs.indexed) {
          final at = map.at[index];
          if (at == null) continue;
          final adds = run.kind == MdChange.added;
          final y = frame.mapY(at);
          final high = math.max(2.0, frame.mapY(map.till[index]) - y);
          canvas.drawRect(
            Rect.fromLTWH(
              adds ? size.width - wide : 0,
              math.min(y, size.height - high),
              wide,
              high,
            ),
            adds ? added : removed,
          );
        }
      },
    );
  }

  /// The grid of the file's text, or of its changes in [MdLook.changes]
  /// once they are found.
  Widget _gridView() {
    final diff = widget.look == MdLook.changes && widget.base != null
        ? _diff
        : null;
    final before = _gridDiff;
    _gridDiff = diff;
    // What was at the top of the text drawn before, in the one drawn now:
    // a line removed above it would take the place to another's words
    // (the review of task 27's design, finding 10).
    final moved = before == null && diff == null
        ? null
        : (int source) {
            final file = before == null ? source : before.fileOf(source);
            return diff == null ? file : _topOf(diff, file);
          };
    final place = _jumped ?? widget.place;
    final flash = _flash;
    final onPlace = widget.onPlace;
    if (diff == null) {
      return MdGridView(
        key: _grid,
        text: _text,
        look: widget.plain || widget.look == MdLook.changes
            ? MdLook.source
            : widget.look,
        hideComments: true,
        plain: widget.plain,
        language: widget.language,
        tones: _toned == _text ? _tones : null,
        symbols: widget.symbols,
        looks: _looks,
        links: widget.links,
        folder: widget.folder ?? _folder,
        fileFolder: _folder,
        pictures: _pictures,
        place: place,
        placeLines: _jumped == null && widget.look == MdLook.text
            ? widget.placeLines
            : 0,
        flash: flash,
        onPlace: onPlace == null
            ? null
            : (place) => onPlace(
                place,
                widget.look == MdLook.text
                    ? _grid.currentState?.topLines ?? 0
                    : 0,
              ),
        moved: moved,
        onDismiss: widget.onDismiss,
        accentHeadings: true,
        findable: true,
        pastEnd: true,
        numbered: true,
      );
    }
    // Tones in a language found and markdown's inks wrap their lines as the
    // source does; only a code file's lines run on sideways (the review of
    // task 27's code, finding 5).
    return MdGridView(
      key: _grid,
      text: diff.text,
      look: MdLook.source,
      hideComments: true,
      plain: true,
      language: widget.language,
      tones: _tonesOfDiff(diff, widget.language ?? _held),
      looks: _looksOfDiff(diff),
      inks: widget.plain ? null : _inksOfDiff(diff),
      diff: diff,
      over: switch (widget.over) {
        final over? => (context, space) => over(
          context,
          diff,
          space,
          fresh: _isCompared,
        ),
        null => null,
      },
      onLine: widget.onLine,
      links: widget.links,
      folder: widget.folder ?? _folder,
      fileFolder: _folder,
      place: _changePlace ?? (place == null ? null : _topOf(diff, place)),
      flash: flash == null
          ? null
          : (start: diff.jointOf(flash.start), end: diff.jointOf(flash.end)),
      onPlace: onPlace == null && widget.onChanges == null
          ? null
          : (source) {
              _changesTop = source;
              if (_shownTop == null) {
                _shownTop = source;
              } else if (source != _shownTop) {
                _shownChange = null;
              }
              _tellChanges();
              onPlace?.call(diff.fileOf(source), 0);
            },
      moved: moved,
      onDismiss: widget.onDismiss,
      accentHeadings: true,
      findable: true,
      pastEnd: true,
      numbered: true,
    );
  }

  /// The file's own folder: a relative path in a link is read from it.
  String get _folder {
    final slash = widget.path.lastIndexOf('/');
    return slash <= 0 ? '/' : widget.path.substring(0, slash);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final console = consoleTheme(Theme.of(context).brightness);
    final note = switch (widget.document.state) {
      WatchedFileState.missing => words.markdownFileGone,
      WatchedFileState.notUtf8 => words.markdownNotUtf8,
      _ => null,
    };
    return ColoredBox(
      color: console.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (note != null)
            ColoredBox(
              color: scheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  note,
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
            ),
          Expanded(child: _mapped()),
        ],
      ),
    );
  }
}
