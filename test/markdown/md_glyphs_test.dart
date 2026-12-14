import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_font.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/markdown/md_glyphs.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';

void main() {
  MdGlyphs glyphs(Brightness brightness) =>
      MdGlyphs(MdPaint(brightness), TextScaler.noScaling);

  // The blue `dark-daltonized` draws code in, the base of Saqlume's theme of
  // Claude Code (the owner's word of 2026-11-13): a heading, its `#` too, and
  // code, its backticks too.
  const blue = Color(0xFF99CCFF);

  // The theme's `inactive`, rgb(110,110,110) (the owner's word of 2026-11-13).
  const grey = Color(0xFF6E6E6E);

  test('a dark grid draws headings and code in the blue of the theme', () {
    final dark = glyphs(Brightness.dark);
    addTearDown(dark.dispose);
    final text = consoleTheme(Brightness.dark).foreground;
    for (final ink in [MdInk.code, MdInk.codeBlock]) {
      expect(dark.styleOf(ink).color, blue, reason: '$ink');
      expect(dark.styleOf(ink).backgroundColor, isNull, reason: '$ink');
    }
    expect(dark.styleOf(MdInk.code | MdInk.quiet).color, blue, reason: '`');
    expect(
      dark.styleOf(MdInk.heading | MdInk.bold | MdInk.quiet).color,
      blue,
      reason: '#',
    );
    // Bold has no colour of its own (the owner's words of 2026-11-11:
    // «убери зеленый у жирного»).
    expect(dark.styleOf(MdInk.bold).color, text);
    expect(dark.styleOf(MdInk.bold).fontWeight, FontWeight.bold);
    expect(dark.styleOf(MdInk.bold | MdInk.code).color, blue);
    expect(dark.styleOf(MdInk.bold | MdInk.italic).color, text);
    expect(dark.styleOf(MdInk.bold | MdInk.quiet).color, grey);
    final heading = dark.styleOf(MdInk.heading | MdInk.bold);
    expect(heading.color, blue);
    expect(heading.fontWeight, FontWeight.bold);
    expect(heading.fontStyle, isNot(FontStyle.italic));
    expect(heading.decoration, isNot(TextDecoration.underline));
    final title = dark.styleOf(MdInk.heading | MdInk.bold | MdInk.title);
    expect(title.color, blue);
    expect(title.fontStyle, FontStyle.italic);
    expect(title.decoration, TextDecoration.underline);
    expect(dark.styleOf(MdInk.quiet).color, grey);
    final link = dark.styleOf(MdInk.link);
    expect(link.color, text);
    expect(link.decoration, TextDecoration.underline);
    expect(dark.styleOf(0).color, text);
    expect(
      dark.paint.chosen.backgroundColor,
      consoleTheme(Brightness.dark).selection,
    );
  });

  // «посмотри, как в claude выводятся ссылки. сделай также в истории
  // и сводке» (the owner, 2026-11-13): Claude Code 2.1.323 draws a link in
  // the terminal's blue, `blueBright` on a dark base and `blue` on a light
  // one, with no line under it.
  test("a session's links are Claude Code's blue, with no line under", () {
    for (final (brightness, blue) in [
      (Brightness.dark, const Color(0xFF3B8EEA)),
      (Brightness.light, const Color(0xFF0451A5)),
    ]) {
      final session = MdGlyphs(
        MdPaint(brightness, claudeLinks: true),
        TextScaler.noScaling,
      );
      addTearDown(session.dispose);
      final link = session.styleOf(MdInk.link);
      expect(link.color, blue, reason: '$brightness');
      expect(
        link.decoration,
        isNot(TextDecoration.underline),
        reason: '$brightness',
      );
      expect(session.styleOf(MdInk.link | MdInk.bold).color, blue);
      // Under the mouse with Command held, as the console's.
      final pointed = session.styleOf(MdInk.link | MdInk.pointed);
      expect(pointed.color, blue);
      expect(pointed.decoration, TextDecoration.underline);
      expect(
        session.styleOf(MdInk.link | MdInk.strike).decoration,
        TextDecoration.lineThrough,
      );
      // A link in code keeps code's colour, as Claude Code's does.
      expect(
        session.styleOf(MdInk.link | MdInk.code).color,
        session.paint.code.color,
      );
      expect(
        session.styleOf(MdInk.heading | MdInk.bold | MdInk.title).decoration,
        TextDecoration.underline,
      );
      final file = glyphs(brightness);
      addTearDown(file.dispose);
      expect(file.same(session), isFalse);
      expect(file.styleOf(MdInk.link).decoration, TextDecoration.underline);
    }
  });

  // TODO.md, the owner's, «верни зеленый заголовкам», and their word of
  // 2026-11-11 after it, «в файле только!».
  test("a file's headings, their `#` too, are in the window theme's green", () {
    for (final (brightness, green) in [
      (Brightness.dark, const Color(0xFF3FC57E)),
      (Brightness.light, const Color(0xFF276A49)),
    ]) {
      final file = MdGlyphs(
        MdPaint(brightness, accentHeadings: true),
        TextScaler.noScaling,
      );
      addTearDown(file.dispose);
      expect(file.styleOf(MdInk.heading | MdInk.bold).color, green);
      expect(
        file.styleOf(MdInk.heading | MdInk.bold | MdInk.quiet).color,
        green,
        reason: '#',
      );
      expect(
        file.styleOf(MdInk.code).color,
        glyphs(brightness).paint.code.color,
      );
      expect(file.same(glyphs(brightness)), isFalse, reason: 'not kept');
    }
  });

  // «сами названия вопросов, которые сейчас жирным. жирный можно будет
  // тогда убрать. предложи цвет» (the owner's task 100, 2026-12-04).
  test("a picker's question is in the questions' colour, not bold, over the "
      "owner's words too", () {
    for (final brightness in Brightness.values) {
      const question = Color(0xFFAA00AA), asking = Color(0xFFEECC00);
      final file = MdGlyphs(
        MdPaint(
          brightness,
          frameInks: (
            said: const Color(0xFFEE8800),
            saidGround: const Color(0xFF101010),
            task: const Color(0xFF0088EE),
            taskGround: const Color(0xFF101010),
            step: const Color(0xFF0066AA),
            stepGround: const Color(0xFF101010),
            question: question,
            asking: asking,
          ),
        ),
        TextScaler.noScaling,
      );
      addTearDown(file.dispose);
      // The sign of a question of permission, in a session's asking
      // colour (the owner's task 195).
      expect(file.styleOf(MdInk.asking | MdInk.bold).color, asking);
      for (final ink in [MdInk.question, MdInk.question | MdInk.said]) {
        expect(file.styleOf(ink).color, question);
        expect(file.styleOf(ink).fontWeight, isNot(file.paint.bold.fontWeight));
      }
      expect(file.styleOf(MdInk.said).color, const Color(0xFFEE8800));
      // A picker question's `?`, bold besides (the owner's task 120).
      final sign = file.styleOf(MdInk.question | MdInk.bold);
      expect(sign.color, question);
      expect(sign.fontWeight, file.paint.bold.fontWeight);
      expect(sign.fontVariations, file.paint.bold.fontVariations);

      // With no frames' colours, the words'.
      final plain = glyphs(brightness);
      addTearDown(plain.dispose);
      expect(plain.styleOf(MdInk.question).color, plain.paint.base.color);
    }
  });

  // `light-daltonized`'s blue and grey.
  test('a light grid takes the light blue of the theme', () {
    final light = glyphs(Brightness.light);
    addTearDown(light.dispose);
    expect(light.styleOf(MdInk.code).color, const Color(0xFF3366FF));
    expect(light.styleOf(MdInk.quiet).color, const Color(0xFF666666));
    expect(
      light.styleOf(MdInk.heading | MdInk.bold).color,
      const Color(0xFF3366FF),
    );
    expect(
      light.styleOf(MdInk.code | MdInk.quiet).color,
      const Color(0xFF3366FF),
    );
    expect(
      light.styleOf(MdInk.bold).color,
      consoleTheme(Brightness.light).foreground,
    );
    expect(light.styleOf(0).color, consoleTheme(Brightness.light).foreground);
  });

  testWidgets('the grid is drawn in the console font chosen in Settings', (
    tester,
  ) async {
    late MdPaint paint;
    await tester.pumpWidget(
      MaterialApp(
        home: ConsoleFont(
          style: consoleTextStyleFor('JetBrains Mono'),
          child: Builder(
            builder: (context) {
              paint = MdPaint.of(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(paint.base.fontFamily, 'JetBrains Mono');
    expect(paint.base.fontSize, consoleTextStyleFor('JetBrains Mono').fontSize);
  });

  // The owner's word of 2026-11-12, «у меня в консоли другая точка»: the
  // answer's ⏺ is drawn as the console draws it, as text in Apple Symbols,
  // not as Apple Color Emoji's colour square.
  test('a symbol with an emoji form is drawn as text, as the console does', () {
    final dark = glyphs(Brightness.dark);
    addTearDown(dark.dispose);
    final fonts = dark.styleOfGlyph('⏺', 0).fontFamilyFallback!;
    expect(
      fonts.indexOf('Apple Symbols'),
      lessThan(fonts.indexOf('Apple Color Emoji')),
    );
    expect(dark.styleOfGlyph('⏺', MdInk.quiet).color, grey);
    // A letter, and a symbol whose own form is the emoji, as they were.
    for (final glyph in ['a', '⭐', '⏺\u{FE0F}']) {
      expect(
        dark.styleOfGlyph(glyph, 0).fontFamilyFallback,
        dark.styleOf(0).fontFamilyFallback,
        reason: glyph,
      );
    }
  });

  // The owner's word of 2026-11-12: «цвет сделаем зеленым цветом
  // приложения» — of the session's task and what it does now.
  test("the accent is the window theme's green", () {
    for (final brightness in Brightness.values) {
      final drawn = glyphs(brightness);
      addTearDown(drawn.dispose);
      expect(drawn.styleOf(MdInk.accent).color, consoleAccent(brightness));
    }
  });

  test('the grid is drawn in the chosen weight, bold three steps over it', () {
    final glyphs = MdGlyphs(
      MdPaint(
        Brightness.dark,
        font: consoleTextStyle.copyWith(fontWeight: FontWeight.w300),
      ),
      TextScaler.noScaling,
    );

    expect(glyphs.styleOf(0).fontWeight, FontWeight.w300);
    expect(glyphs.styleOf(MdInk.bold).fontWeight, FontWeight.w600);
    expect(glyphs.styleOf(MdInk.heading).fontWeight, FontWeight.w600);
    // A variable font takes the weight from its axis.
    expect(glyphs.styleOf(0).fontVariations, [FontVariation.weight(300)]);
    expect(glyphs.styleOf(MdInk.bold).fontVariations, [
      FontVariation.weight(600),
    ]);
    expect(glyphs.styleOf(MdInk.heading).fontVariations, [
      FontVariation.weight(600),
    ]);
  });

  test("the judge's words are in the panels' lime, in either theme, "
      'over bold and quiet ink too', () {
    // Task 337: «слова судьи сделай лаймовым», «судья остаётся лаймовым»
    // (the owner, 2026-12-14); task 266 had them yellow.
    for (final (brightness, lime) in [
      (Brightness.light, const Color(0xFF527523)),
      (Brightness.dark, const Color(0xFF8DC63F)),
    ]) {
      final each = glyphs(brightness);
      addTearDown(each.dispose);
      for (final ink in [
        MdInk.judge,
        MdInk.judge | MdInk.bold,
        MdInk.judge | MdInk.quiet,
      ]) {
        expect(each.styleOf(ink).color, lime, reason: '$brightness $ink');
      }
      expect(each.styleOf(0).color, isNot(lime), reason: '$brightness');
      // Another session's words keep the panels' yellow.
      expect(
        each.styleOf(MdInk.otherSession).color,
        sectionHueColour(SectionHue.yellow, brightness),
        reason: '$brightness',
      );
    }
  });
}
