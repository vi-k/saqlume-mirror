import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/highlight/code_tones.dart';
import 'package:saqlume/highlight/tla_symbols.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';

import '../markdown/md_grid_helpers.dart';

void main() {
  /// The operators [code] in [language] draws as symbols, as written.
  List<String> marked(String code, {String language = 'tla'}) {
    final tones = codeTones(code, codeGrammar(language)!);
    final marks = tlaSymbolMarks(code, 0, code.length, (at) => tones[at]);
    final found = <String>[];
    for (var at = 0; at < marks.length; at++) {
      if (marks[at] != 1) continue;
      var end = at + 1;
      while (end < marks.length && marks[end] == 2) {
        end++;
      }
      found.add(code.substring(at, end));
    }
    return found;
  }

  test('code\'s operators are symbols, a comment\'s and a string\'s not', () {
    expect(
      marked(
        '---- MODULE M ----\n'
        r'Init == /\ x \in S /\ ~(y # 1) \* a /\ b'
        '\n'
        r'Next == \E s \in S : x\intersect y = "/\\" \/ <<>> = <<s>>'
        '\n'
        r'Spec == []<>P /\ \A n \in Nat : n <= 1 => n >= 0 <=> TRUE'
        '\n'
        '(* x /\\ y *) z == \\o17 ~> w |-> v -> u\n'
        '====',
      ),
      [
        '==', r'/\', r'\in', r'/\', '~', '#', //
        '==', r'\E', r'\in', r'\intersect', r'\/', '<<', '>>', '<<', '>>',
        '==', '[]', '<>', r'/\', r'\A', r'\in', '<=', '=>', '>=', '<=>',
        '==', '~>', '|->', '->',
      ],
      reason: 'a rule is no ==, \\o17 a number, a comment and a string kept',
    );
    expect(marked(r'x \inside y'), isEmpty);
    expect(codeHasSymbols('tla'), isTrue);
    expect(codeHasSymbols('PlusCal'), isTrue);
    expect(codeHasSymbols('tlc'), isTrue, reason: 'a .cfg beside a .tla');
    expect(
      marked(
        'CONSTANTS\n'
        '  N = 3 \\* N <- 3\n'
        '  Procs <- Two\n'
        '  Name = "a <- b"\n'
        'INVARIANT TypeOK\n',
        language: 'tlc',
      ),
      ['<-'],
      reason: 'a substitution, not a comment\'s nor a string\'s',
    );
    expect(codeHasSymbols('dafny'), isFalse);
    expect(codeHasSymbols(null), isFalse);
    for (final symbol in tlaSymbols.values) {
      expect(symbol.length, lessThanOrEqualTo(2), reason: symbol);
    }
  });

  test('a TLA+ file keeps its text, its operators inked to be symbols', () {
    const code = r'Init == x \in S /\ y';
    final tones = codeTones(code, codeGrammar('tla')!);
    MdScreenLine line({required bool symbols}) => MdLayout(
      MdDoc.plain(code, language: 'tla', tones: tones, symbols: symbols),
      look: MdLook.source,
      columns: 80,
    ).line(0);

    final drawn = line(symbols: true);
    expect(drawn.text, code);
    expect(drawn.columns, [for (var i = 0; i < code.length; i++) i]);
    String inked(int bit) => [
      for (var u = 0; u < code.length; u++)
        drawn.inks[u] & bit != 0 ? code[u] : ' ',
    ].join();
    expect(inked(MdInk.symbol), r'     ==   \in   /\  ');
    expect(inked(MdInk.symbolStart), r'     =    \     /   ');
    expect(
      line(symbols: false).inks.any((ink) => ink & MdInk.symbol != 0),
      isFalse,
    );
    final layout = MdLayout(
      MdDoc.plain(code, language: 'tla', tones: tones, symbols: true),
      look: MdLook.source,
      columns: 80,
    );
    expect(
      mdCopyShown(layout, const MdSelection(0, code.length)),
      code,
      reason: 'a copy is the operators',
    );
  });

  test('a TLA+ block is in symbols as text, as written in its source', () {
    const text = '```tla\nx == y /\\ z\n```\n\n```dart\nx == y;\n```';
    for (final look in MdLook.values) {
      final layout = MdLayout(MdDoc.parse(text), look: look, columns: 80);
      final lines = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)];
      bool symbols(String code) {
        final line = lines.firstWhere((line) => line.text.contains(code));
        return line.inks.any((ink) => ink & MdInk.symbol != 0);
      }

      expect(symbols('x == y /'), look == MdLook.text, reason: '$look');
      expect(symbols('x == y;'), isFalse, reason: '$look');
    }
  });

  testWidgets('the grid draws an operator\'s symbol mid its cells', (
    tester,
  ) async {
    final links = ConsoleLinks(
      opener: _Opener(),
      home: '/tmp',
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
    const code = r'a /\ b \in c';
    final tones = codeTones(code, codeGrammar('tla')!);
    tester.view
      ..physicalSize = const Size(600, 200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<List<(ui.Paragraph, Offset)>> glyphs({required bool symbols}) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: MdGridView(
              text: code,
              look: MdLook.source,
              links: links,
              plain: true,
              language: 'tla',
              tones: tones,
              symbols: symbols,
            ),
          ),
        ),
      );
      await tester.pump();
      final drawn = <(ui.Paragraph, Offset)>[];
      expect(
        mdGridUnder(tester, find.byType(MdGridView)),
        paints..everything((method, arguments) {
          if (method == #drawParagraph) {
            drawn.add((arguments[0]! as ui.Paragraph, arguments[1]! as Offset));
          }
          return true;
        }),
      );
      // The line's own, not its number in the gutter on the left.
      return [
        for (final glyph in drawn)
          if (glyph.$2.dx >= drawn.first.$2.dx) glyph,
      ];
    }

    // As written, the line's characters are one run in one paragraph
    // (task 35); its operators' symbols are drawn each on its own.
    final written = await glyphs(symbols: false);
    final render = mdGridUnder(tester, find.byType(MdGridView));
    final cell = render.cellSize;
    expect(written, hasLength(1), reason: r'a /\ b \in c');
    expect(
      written.single.$1.maxIntrinsicWidth,
      moreOrLessEquals(code.length * cell.width),
    );
    final drawn = await glyphs(symbols: true);
    expect(drawn, hasLength(5), reason: 'a∧b∈c');
    double middleOf((ui.Paragraph, Offset) glyph) =>
        (glyph.$2.dx + glyph.$1.longestLine / 2 - drawn.first.$2.dx) /
        cell.width;
    expect(middleOf(drawn[1]), closeTo(3, 0.01), reason: '/\\ in cells 2, 3');
    expect(middleOf(drawn[3]), closeTo(8.5, 0.01), reason: '\\in in 7 to 9');
  });
}

final class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}
