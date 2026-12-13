import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../console/console_link.dart';
import '../console/console_palette.dart';
import '../highlight/code_tones.dart';
import '../l10n/app_localizations.dart';
import '../todo/todo_book.dart';
import 'md_ansi.dart';
import 'md_doc.dart';
import 'md_grid_view.dart';
import 'md_inline.dart' show MdRange;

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
    this.plain = false,
    this.language,
    this.symbols = false,
    this.tonesOf = codeTonesAway,
    this.place,
    this.jump,
    this.onPlace,
    this.onDismiss,
  });

  /// The file's absolute path.
  final String path;

  /// The folder of the session the file was opened from: a bare path in
  /// the text is read from it, as the console reads it, and a file outside
  /// it is asked about as there. The file's own folder when none.
  final String? folder;

  /// The file, from `TodoBook.open(path)`; never edited.
  final TodoDocument document;

  final ConsoleLinks links;

  /// How the file is drawn; a tab opens as its source.
  final MdLook look;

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

  /// The line a link named, 1 for the first, to show at the top once the
  /// text is read; a new [number] goes there again, though the file is
  /// shown already. Where it lands is told to [onPlace].
  final ({int line, int number})? jump;

  /// Told the source offset at the top as the text is scrolled, and where
  /// a [jump] went.
  final ValueChanged<int>? onPlace;

  /// Esc with nothing in the file to let go: no find bar, cells or
  /// selection.
  final VoidCallback? onDismiss;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

/// From how long a text file's text is read away from the window
/// ([mdPlainAway]): a shorter one takes it less than a frame.
const mdReadAwayFrom = 256 * 1024;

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
  /// number: a read away from the window ([mdPlainAway]) shows when no
  /// later one has. One goes at a time, the text read last ([_next]) after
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
  var _grid = 0;

  @override
  void initState() {
    super.initState();
    widget.document.addListener(_changed);
    _read();
  }

  @override
  void didUpdateWidget(MarkdownView old) {
    super.didUpdateWidget(old);
    if (identical(old.document, widget.document)) {
      _aim();
      return;
    }
    old.document.removeListener(_changed);
    widget.document.addListener(_changed);
    _read();
  }

  @override
  void dispose() {
    widget.document.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(_read);

  /// Takes in the document's text: a file gone or not UTF-8 leaves the
  /// text last read.
  void _read() {
    final document = widget.document;
    if (document.state is TodoLoading) return;
    _asked++;
    if (widget.plain &&
        widget.language == null &&
        document.text.length >= mdReadAwayFrom) {
      _next = document.text;
      if (!_away) _readAway();
      return;
    }
    _shown = _asked;
    final read = widget.plain && widget.language == null
        ? mdAnsiRead(document.text)
        : null;
    _text = read?.text ?? document.text;
    _looks = read?.looks;
    _held = widget.plain && widget.language == null && read == null
        ? codeLanguageOfText(_text)
        : null;
    _tone();
    _aim();
  }

  /// Reads the texts [_read] left for it away from the window, one at a
  /// time, the last one asked for next.
  Future<void> _readAway() async {
    _away = true;
    for (var raw = _next; raw != null; raw = _next) {
      _next = null;
      final number = _asked;
      final read = await mdPlainAway(raw);
      if (!mounted) return;
      if (number <= _shown) continue;
      setState(() {
        _shown = number;
        _text = read.doc.text;
        _looks = read.doc.looks;
        _held = read.held;
        _tone();
        _aim();
      });
    }
    _away = false;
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

  /// To the line [MarkdownView.jump] names, once the text is read.
  void _aim() {
    final jump = widget.jump;
    if (jump == null || jump.number == _jumpNumber) return;
    if (widget.document.state is TodoLoading || _shown == 0) return;
    final place = mdLineStart(_text, jump.line);
    final end = _text.indexOf('\n', place);
    _jumpNumber = jump.number;
    _jumped = place;
    _flash = (start: place, end: end < 0 ? _text.length : end);
    _grid++;
    widget.onPlace?.call(place);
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
      TodoMissing() => words.markdownFileGone,
      TodoNotUtf8() => words.markdownNotUtf8,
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
          Expanded(
            child: MdGridView(
              key: ValueKey(_grid),
              text: _text,
              look: widget.plain ? MdLook.source : widget.look,
              hideComments: true,
              plain: widget.plain,
              language: widget.language,
              tones: _toned == _text ? _tones : null,
              symbols: widget.symbols,
              looks: _looks,
              links: widget.links,
              folder: widget.folder ?? _folder,
              fileFolder: _folder,
              place: _jumped ?? widget.place,
              flash: _flash,
              onPlace: widget.onPlace,
              onDismiss: widget.onDismiss,
              accentHeadings: true,
              findable: true,
              pastEnd: true,
              numbered: true,
            ),
          ),
        ],
      ),
    );
  }
}
