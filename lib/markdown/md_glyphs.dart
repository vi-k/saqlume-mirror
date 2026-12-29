import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart';

import '../console/claude_theme.dart';
import '../console/console_font.dart';
import '../console/console_palette.dart';
import '../highlight/code_tones.dart';
import '../panel/blocks/section_colours.dart' show SectionHue, sectionHueColour;
import 'md_ansi.dart';
import 'md_doc.dart' show MdGround;
import 'md_inline.dart';

/// The styles of the markdown grid, in the console's colours: its text and
/// its selection, and what is quiet in the `inactive` grey of Saqlume's
/// theme of Claude Code ([claudeTheme]), the one its sessions wear. Headings
/// and code, with no ground under it, are in the blue that theme draws code
/// in (the owner's word of 2026-11-13), their marks too: a heading's `#`,
/// code's backticks. A file's headings, [accentHeadings],
/// are in [consoleAccent], the window theme's green (TODO.md, the owner's,
/// «верни зеленый заголовкам», and their word after it, «в файле
/// только!»). Bold has no colour of its own (the owner's word of
/// 2026-11-11: «убери зеленый у жирного»). A session's links,
/// [claudeLinks], are as Claude Code draws them in the console
/// ([ClaudeTheme.link]): «посмотри, как в claude выводятся ссылки. сделай
/// также в истории и сводке» (the owner, 2026-11-13); a file's are
/// underlined in the colour of their words.
/// The colours of History's frames: the owner's words and their ground,
/// a task's words and band, a step's words and ground, and a picker's
/// question ([MdInk.question]), and a session's asking for the owner
/// ([MdInk.asking]).
typedef MdFrameInks = ({
  Color said,
  Color saidGround,
  Color task,
  Color taskGround,
  Color step,
  Color stepGround,
  Color question,
  Color asking,
});

/// A highlighter's yellow, the console's bright one, half through on the
/// light ground and a third on the dark: a line lit ([MdPaint.flash]), and
/// what the search of the tracker's blocks found in a row (`TrackerFound`).
Color mdHighlighter(Brightness brightness) =>
    consoleTheme(Brightness.dark).brightYellow
        .withValues(alpha: brightness == Brightness.light ? 0.5 : 0.3);

/// How far a time is from its words towards the console's ground: as far
/// as an answer's time, in [ClaudeTheme.inactive], is from the console's
/// text. «разница между цветом текста и цветом времени должна быть как
/// сейчас разница в Ответе» (the owner, 2026-11-27).
double timeQuieting(Brightness brightness) {
  double grey(Color c) => (c.r + c.g + c.b) / 3;
  final theme = consoleTheme(brightness);
  final words = grey(theme.foreground);
  final apart = words - grey(theme.background);
  if (apart == 0) return 0;
  return ((words - grey(claudeTheme(brightness).inactive)) / apart).clamp(
    0.0,
    1.0,
  );
}

/// [words]' time: [timeQuieting] of the way to the console's ground.
Color timeColour(Brightness brightness, Color words) => Color.lerp(
  words,
  consoleTheme(brightness).background,
  timeQuieting(brightness),
)!;

final class MdPaint {
  MdPaint(
    this.brightness, {
    this.font = consoleTextStyle,
    this.accentHeadings = false,
    this.claudeLinks = false,
    this.frameInks,
  }) : base = font.toTextStyle(color: consoleTheme(brightness).foreground),
       accent = frameInks?.task ?? consoleAccent(brightness);

  /// The paint under [context]: its theme's brightness, the console font
  /// chosen in Settings.
  MdPaint.of(
    BuildContext context, {
    bool accentHeadings = false,
    bool claudeLinks = false,
    MdFrameInks? frameInks,
  }) : this(
         Theme.of(context).brightness,
         font: ConsoleFont.of(context),
         accentHeadings: accentHeadings,
         claudeLinks: claudeLinks,
         frameInks: frameInks,
       );

  final Brightness brightness;

  /// Whether headings are in the window theme's green, as a file's are.
  final bool accentHeadings;

  /// Whether links are in Claude Code's blue with no line under them, as a
  /// session's are, rather than underlined in their words' colour.
  final bool claudeLinks;

  /// The console's style the grid follows: its family and its weight.
  final TerminalStyle font;
  final TextStyle base;

  /// Bold in the console's family: its weight, and the same on a variable
  /// font's axis, as `TerminalStyle.toTextStyle` sets it.
  late final bold = font.toTextStyle(bold: true);

  late final heading = base.copyWith(
    color: accentHeadings ? consoleAccent(brightness) : code.color,
    fontWeight: bold.fontWeight,
    fontVariations: bold.fontVariations,
  );

  late final marker = TextStyle(color: claudeTheme(brightness).inactive);

  late final code = TextStyle(color: claudeTheme(brightness).code);

  /// A link's style under [claudeLinks].
  late final link = TextStyle(color: claudeTheme(brightness).link);

  /// Whether [ink] is drawn with a line under it: a link's only when it is
  /// not [claudeLinks], or when it is [MdInk.pointed].
  bool underlines(int ink) =>
      ink & (MdInk.title | MdInk.pointed) != 0 ||
      (ink & MdInk.link != 0 && !claudeLinks) ||
      _ansiFlags(ink) & MdAnsiFlag.underline != 0;

  /// Whether [ink] is drawn struck through.
  bool strikes(int ink) =>
      ink & MdInk.strike != 0 || _ansiFlags(ink) & MdAnsiFlag.strike != 0;

  static int _ansiFlags(int ink) =>
      ink & MdInk.ansi == 0 ? 0 : mdAnsiLook(MdInk.ansiOf(ink)).flags;

  /// The colour of the words and of the ground of ANSI look [number]
  /// ([mdAnsiLook]), each none for the console's own: as the console
  /// draws them (xterm2's `painter.dart`), bold's first eight colours
  /// bright when the console's are, a dim one's darker, an inverse one's
  /// swapped.
  ({Color? words, Color? ground}) ansiColours(
    int number,
  ) => _ansi[number] ??= () {
    final look = mdAnsiLook(number);
    final theme = consoleTheme(brightness);
    Color? colour(int value, {bool bright = false}) {
      if (value == MdAnsiColour.none) return null;
      if (value >= MdAnsiColour.rgb) {
        return Color(0xFF000000 | value & 0xFFFFFF);
      }
      final index = bright && value < 8 && font.drawBoldTextWithBrightColors
          ? value + 8
          : value;
      return Color(0xFF000000 | consolePaletteColour(theme, index));
    }

    final flags = look.flags;
    var words = colour(look.foreground, bright: flags & MdAnsiFlag.bold != 0);
    if (flags & MdAnsiFlag.dim != 0) {
      final full = words ?? theme.foreground;
      words = full.withValues(
        red: full.r * _dimming,
        green: full.g * _dimming,
        blue: full.b * _dimming,
      );
    }
    var ground = colour(look.background);
    if (flags & MdAnsiFlag.inverse != 0) {
      (words, ground) = (ground ?? theme.background, words ?? theme.foreground);
    }
    if (flags & MdAnsiFlag.invisible != 0) words = const Color(0x00000000);
    return (words: words, ground: ground);
  }();

  final _ansi = <int, ({Color? words, Color? ground})>{};

  /// How much of its colour a dim unit keeps: xterm2's `_dimColorFactor`.
  static const _dimming = 0.66;

  late final chosen = TextStyle(
    backgroundColor: consoleTheme(brightness).selection,
  );

  /// The ground of a frame that has one ([MdFrame.ground]): the owner's
  /// words', as the summary field draws them.
  late final ground = promptGround(brightness);

  /// The colours of History's frames, when its holder chose them.
  final MdFrameInks? frameInks;

  /// The colour of [MdInk.accent]: the window theme's green (the owner's
  /// word of 2026-11-12: «цвет сделаем зеленым цветом приложения»), or a
  /// task's words ([frameInks]).
  final Color accent;

  /// The colour of [MdInk.said]: the owner's words.
  late final said = frameInks?.said ?? consoleTheme(brightness).foreground;

  /// The colour of [MdInk.question]: a picker's question, the owner's
  /// words' with no [frameInks].
  late final question = frameInks?.question ?? said;

  /// The colour of [MdInk.failure]: the console's red, as Claude Code
  /// draws an error there.
  late final failure = consoleTheme(brightness).red;

  /// The colour of [MdInk.asking]: a session's asking for the owner, as
  /// [frameInks] say it; the owner's words' with none.
  late final asking = frameInks?.asking ?? said;

  /// The colour of [MdInk.otherSession]: the yellow of the panels' palette,
  /// «желтый из нашей палитры панелей» (the owner's task 252, 2026-12-10).
  late final otherSession = sectionHueColour(SectionHue.yellow, brightness);

  /// The colour of [MdInk.judge], the judge's words in a feed: the lime of
  /// the panels' palette, as the tracker's `trackerJudgeColour` elsewhere —
  /// «слова судьи сделай лаймовым», «судья остаётся лаймовым» (the owner's
  /// task 337, 2026-12-14). They shared [otherSession]'s yellow till then.
  late final judge = sectionHueColour(SectionHue.lime, brightness);

  /// The colour of [MdInk.step] over [MdInk.accent]: a step's words.
  late final step = frameInks?.step ?? accent;

  /// The colour of the ground [ground] ([MdGround]) stands for.
  Color groundOf(int ground) => switch (ground) {
    MdGround.task => frameInks?.taskGround ?? this.ground,
    MdGround.step => frameInks?.stepGround ?? this.ground,
    _ => frameInks?.saidGround ?? this.ground,
  };

  /// The strip under a table scrolled sideways.
  late final strip =
      (brightness == Brightness.dark ? Colors.white : Colors.black).withValues(
        alpha: 0.35,
      );

  /// What a lit line is lit with at its brightest ([RenderMdGrid.flash]):
  /// a highlighter's yellow ([mdHighlighter]). The window's green was lost
  /// among History's tasks and steps, which are drawn in it: «сделай цвет
  /// зажигания - жёлтый. зеленый сечас теряется среди сводки» (the owner,
  /// 2026-11-18).
  late final flash = mdHighlighter(brightness);

  /// The ground of a line added since the file's last commit
  /// ([MdDiffMarks]): VS Code's `diffEditor.insertedLineBackground`, as
  /// the console's colours are VS Code's.
  final added = const Color(0x339BB955);

  /// The ground of a line removed since the file's last commit: VS Code's
  /// `diffEditor.removedLineBackground`.
  final removed = const Color(0x33FF0000);

  /// The ground of a match of ⌘F ([RenderMdGrid.found]): VS Code's
  /// `editor.findMatchHighlightBackground`, as the console's colours are
  /// VS Code's.
  final found = const Color(0x55EA5C00);

  /// The ground of the match shown: VS Code's `editor.findMatchBackground`
  /// of its dark and its light theme.
  late final foundShown = brightness == Brightness.light
      ? const Color(0xFFA8AC94)
      : const Color(0xFF9E6A03);

  /// The words of the match shown: black, as the console's, whatever their
  /// own colour, which its ground could hide.
  late final foundShownWords = consoleTheme(brightness).searchHitForeground;
}

/// The cell of the grid and the characters drawn in it: each character
/// laid out once per ink and kept, the last used [keep] of them, as the
/// console keeps its own (`packages/xterm2/lib/src/ui/paragraph_cache.dart`).
final class MdGlyphs {
  MdGlyphs(this.paint, this.scaler) : cell = _cellOf(paint.base, scaler);

  final MdPaint paint;
  final TextScaler scaler;

  /// One character's place: the console's, measured as xterm measures it.
  final Size cell;

  static const keep = 4096;

  /// The cell [paint] draws its characters in, scaled by [scaler], as a
  /// grid of it lays them: for what stands beside the grid in its columns.
  static Size cellFor(MdPaint paint, TextScaler scaler) =>
      _cellOf(paint.base, scaler);

  final _kept = <(String, int), ui.Paragraph>{};
  final _styles = <int, TextStyle>{};

  static Size _cellOf(TextStyle style, TextScaler scaler) {
    const probe = 'mmmmmmmmmm';
    final builder = ui.ParagraphBuilder(style.getParagraphStyle())
      ..pushStyle(style.getTextStyle(textScaler: scaler))
      ..addText(probe);
    final paragraph = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    final size = Size(
      paragraph.maxIntrinsicWidth / probe.length,
      paragraph.height,
    );
    paragraph.dispose();
    return size;
  }

  /// Whether [other] draws as this does.
  bool same(MdGlyphs other) =>
      other.scaler == scaler &&
      other.paint.base == paint.base &&
      other.paint.brightness == paint.brightness &&
      other.paint.accentHeadings == paint.accentHeadings &&
      other.paint.claudeLinks == paint.claudeLinks &&
      other.paint.frameInks == paint.frameInks;

  /// [text], one character, laid out in [ink].
  ui.Paragraph of(String text, int ink) {
    final key = (text, ink);
    final kept = _kept.remove(key);
    if (kept != null) return _kept[key] = kept;
    final style = styleOfGlyph(text, ink);
    final builder = ui.ParagraphBuilder(style.getParagraphStyle())
      ..pushStyle(style.getTextStyle(textScaler: scaler))
      ..addText(text);
    final paragraph = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    _kept[key] = paragraph;
    if (_kept.length > keep) _spent.add(_kept.remove(_kept.keys.first)!);
    return paragraph;
  }

  /// Whether [glyph] in [ink] may be drawn in one paragraph with its
  /// neighbours on the line ([run]) and land where a paragraph of its own
  /// puts it: one UTF-16 unit, in [ink]'s own style (no symbol fonts), its
  /// advance the cell's width and its line the cell's height, its baseline
  /// that of the cell's `m`. Measured once per character and ink, as
  /// [of] lays it out: a character of a fallback font of another advance
  /// or another ascent, a combining mark of none, a wide one, do not fit.
  /// Nor does one written right to left, or a mark of the way: a paragraph
  /// would put its letters in their order on screen, not the text's, and a
  /// selection and a match take the text's columns (the review of task 35,
  /// round 1).
  bool fitsCell(String glyph, int ink) => _fits[(glyph, ink)] ??= () {
    if (_fits.length > 16 * keep) _fits.clear();
    if (glyph.length != 1 || _turns(glyph.codeUnitAt(0))) return false;
    if (!identical(styleOfGlyph(glyph, ink), styleOf(ink))) return false;
    final probe = of('m', ink);
    final (height, baseline) = (probe.height, probe.alphabeticBaseline);
    final own = of(glyph, ink);
    return (own.maxIntrinsicWidth - cell.width).abs() <= _fitSlack &&
        own.height == height &&
        own.alphabeticBaseline == baseline;
  }();

  /// How far a character's advance may be from the cell's width and still
  /// fit it: float rounding of the same advance, measured alone and as a
  /// tenth of ten.
  static const _fitSlack = 1e-4;

  /// Whether [unit], one UTF-16 unit, is of a script written right to left
  /// — Hebrew, Arabic, Syriac, Thaana, N'Ko and their kin, their forms of
  /// presentation — or a mark that sets the way of the text around it.
  /// Such letters beyond the Basic Multilingual Plane are two units and
  /// never fit a cell.
  static bool _turns(int unit) =>
      (unit >= 0x0590 && unit <= 0x08FF) ||
      (unit >= 0xFB1D && unit <= 0xFDFF) ||
      (unit >= 0xFE70 && unit <= 0xFEFF) ||
      unit == 0x200E ||
      unit == 0x200F ||
      (unit >= 0x202A && unit <= 0x202E) ||
      (unit >= 0x2066 && unit <= 0x2069);

  /// [text], a run of characters each [fitsCell] in [ink], laid out in one
  /// paragraph and kept, the last used [keep] of them; none when it is not
  /// as wide as its cells, and its characters are to be drawn one by one.
  ui.Paragraph? run(String text, int ink) {
    final key = (text, ink);
    if (_runs.containsKey(key)) {
      final kept = _runs.remove(key);
      return _runs[key] = kept;
    }
    final style = styleOf(ink);
    final builder = ui.ParagraphBuilder(style.getParagraphStyle())
      ..pushStyle(style.getTextStyle(textScaler: scaler))
      ..addText(text);
    final laid = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    final wide =
        (laid.maxIntrinsicWidth - text.length * cell.width).abs() <=
        _fitSlack * text.length;
    if (!wide) laid.dispose();
    final paragraph = wide ? laid : null;
    _runs[key] = paragraph;
    if (_runs.length > keep) {
      if (_runs.remove(_runs.keys.first) case final spent?) _spent.add(spent);
    }
    return paragraph;
  }

  final _runs = <(String, int), ui.Paragraph?>{};

  /// The paragraphs [of] and [run] no longer keep, not yet let go: a paint
  /// may still hold them, laid out earlier on its line than the ones that
  /// pushed them out, and draws them after (the codex review of task 35,
  /// round 2). [letGo] lets them go once the paint is done.
  final _spent = <ui.Paragraph>[];

  /// Lets go the paragraphs no longer kept: for the end of a paint.
  void letGo() {
    for (final paragraph in _spent) {
      paragraph.dispose();
    }
    _spent.clear();
  }

  final _fits = <(String, int), bool>{};

  /// The text style of [glyph] in [ink]: [styleOf] it, a symbol Unicode
  /// gives both a text and an emoji form in its text form, as the console
  /// draws it (`prefersTextPresentation`, xterm2's F5), unless more is
  /// joined to it — the answer's ⏺
  /// in Apple Symbols, not Apple Color Emoji's colour square (the owner's
  /// word of 2026-11-12: «у меня в консоли другая точка»).
  TextStyle styleOfGlyph(String glyph, int ink) {
    final style = styleOf(ink);
    final runes = glyph.runes;
    if (runes.isEmpty) return style;
    final rest = glyph.substring(String.fromCharCode(runes.first).length);
    if (rest.contains('\u200D') ||
        !prefersTextPresentation(runes.first, rest.isEmpty ? null : rest)) {
      return style;
    }
    return style.copyWith(
      fontFamilyFallback: paint.font.textPresentationFallback,
    );
  }

  /// The text style of [ink] over the console's.
  TextStyle styleOf(int ink) => _styles[ink] ??= () {
    var style = paint.base;
    if (ink & MdInk.heading != 0) style = paint.heading;
    if (ink & (MdInk.code | MdInk.codeBlock) != 0) {
      style = style.copyWith(color: paint.code.color);
    }
    // A code block's tone, or a code file's, whose other text is the
    // console's.
    if (codeToneColour(MdInk.toneOf(ink), paint.brightness) case final c?) {
      style = style.copyWith(color: c);
    }
    if (ink & MdInk.quiet != 0 &&
        ink & (MdInk.heading | MdInk.code | MdInk.codeBlock) == 0) {
      style = style.copyWith(color: paint.marker.color);
    }
    // A frame's words in their colour; its time quieter, as an answer's is
    // ([timeColour]). The owner's words' was only a little quieter while
    // they stood on a band of their own: «сделай в беседе вид промптов как
    // в сводке» (the owner, 2026-11-27).
    final framed = switch (ink) {
      _ when ink & MdInk.step != 0 => paint.step,
      _ when ink & MdInk.accent != 0 => paint.accent,
      _ when ink & MdInk.said != 0 => paint.said,
      _ when ink & MdInk.otherSession != 0 => paint.otherSession,
      _ => null,
    };
    // Code keeps its tones in the owner's words, as in the summary; not in
    // quiet ones, which did not get there yet.
    final tone = MdInk.toneOf(ink);
    final toned =
        ink & MdInk.said != 0 &&
        ink & MdInk.quiet == 0 &&
        tone != CodeTone.none;
    if (framed != null && !toned) {
      style = style.copyWith(
        color: ink & MdInk.quiet != 0
            ? timeColour(paint.brightness, framed)
            : framed,
      );
    }
    // A picker's question in a colour of its own, not bold: «сами названия
    // вопросов, которые сейчас жирным. жирный можно будет тогда убрать»
    // (the owner's task 100, 2026-12-04).
    if (ink & MdInk.question != 0) {
      style = style.copyWith(color: paint.question);
    }
    // A link in code keeps code's colour, as Claude Code's does.
    if (paint.claudeLinks &&
        ink & MdInk.link != 0 &&
        ink & (MdInk.code | MdInk.codeBlock) == 0) {
      style = style.copyWith(color: paint.link.color);
    }
    // The error is red whole, its links too: underlined, they still read as
    // links (the codex review of task 130, 2026-12-06).
    if (ink & MdInk.failure != 0) {
      style = style.copyWith(color: paint.failure);
    }
    if (ink & MdInk.asking != 0) {
      style = style.copyWith(color: paint.asking);
    }
    if (ink & MdInk.judge != 0) {
      style = style.copyWith(color: paint.judge);
    }
    // As far again from the quiet towards the ground as a time is from its
    // words.
    if (ink & MdInk.off != 0) {
      style = style.copyWith(
        color: timeColour(paint.brightness, paint.marker.color!),
      );
    }
    // A log's colours and the rest of its ANSI escape codes' look.
    final ansi = MdInk.ansiOf(ink);
    final ansiFlags = mdAnsiLook(ansi).flags;
    if (ansi != 0) {
      if (paint.ansiColours(ansi).words case final words?) {
        style = style.copyWith(color: words);
      }
    }
    if (ink & MdInk.foundShown != 0) {
      style = style.copyWith(color: paint.foundShownWords);
    }
    final lines = <TextDecoration>[
      if (paint.underlines(ink)) TextDecoration.underline,
      if (paint.strikes(ink)) TextDecoration.lineThrough,
    ];
    final bold = ink & MdInk.bold != 0 || ansiFlags & MdAnsiFlag.bold != 0;
    return style.copyWith(
      fontWeight: bold ? paint.bold.fontWeight : null,
      fontVariations: bold ? paint.bold.fontVariations : null,
      fontStyle:
          ink & (MdInk.italic | MdInk.title) != 0 ||
              ansiFlags & MdAnsiFlag.italic != 0
          ? FontStyle.italic
          : null,
      decoration: lines.isEmpty ? null : TextDecoration.combine(lines),
    );
  }();

  void clear() {
    for (final paragraph in _kept.values) {
      paragraph.dispose();
    }
    _kept.clear();
    for (final paragraph in _runs.values) {
      paragraph?.dispose();
    }
    _runs.clear();
    _fits.clear();
    letGo();
  }

  void dispose() => clear();
}

/// The colour of code in [tone] ([CodeTone]): the console's own ANSI
/// colour Claude Code draws the same thing in, in the code of its answers
/// (measured 2026-12-15 on 2.1.347), so that code reads here as in the
/// console; none for [CodeTone.none]. Its blue is a link's
/// ([ClaudeTheme.link]): bright on the dark, plain on the light.
Color? codeToneColour(int tone, Brightness brightness) {
  final console = consoleTheme(brightness);
  return switch (tone) {
    CodeTone.comment || CodeTone.number || CodeTone.inserted => console.green,
    CodeTone.keyword => claudeTheme(brightness).link,
    CodeTone.string || CodeTone.deleted => console.red,
    CodeTone.type => console.cyan,
    CodeTone.function => console.yellow,
    CodeTone.meta => console.brightBlack,
    CodeTone.plain => console.foreground,
    _ => null,
  };
}
