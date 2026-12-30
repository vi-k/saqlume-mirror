import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/shared/whole_commands.dart';
import 'package:saqlume/tracker/tracker_field_line.dart';
import 'package:saqlume/tracker/tracker_fields.dart';
import 'package:saqlume/tracker/tracker_found.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_search.dart';

import '../support/found_words.dart';
import '../support/tracker_workflow_fixture.dart';

// Ahem, the test font, is a square per glyph: pin the size and the spacing.
const _style = TextStyle(fontSize: 12, letterSpacing: 0);

/// What the search of a block found, lit in its rows (task 596).
void main() {
  group('the places of what is typed', () {
    TrackerTypeFieldDecl field(
      String kind, [
      List<String> options = const [],
    ]) => TrackerTypeFieldDecl.fromJson(
      trackerFieldJson('field', kind, options: options),
    )!;
    List<String> cut(String text, List<TrackerFoundPlace> places) => [
      for (final (:start, :end) in places) text.substring(start, end),
    ];

    test('of a title: each, in any case; none for a number', () {
      const title = 'Оплата и повторная оплата';
      expect(cut(title, TrackerSearch(' ОПЛАТ ').inTitle(title)), [
        'Оплат',
        'оплат',
      ]);
      expect(TrackerSearch('').inTitle(title), isEmpty);
      expect(TrackerSearch('12').inTitle('12 months'), isEmpty);
    });

    test('of a number: the row of it alone', () {
      expect(TrackerSearch('#12').isNumber(12), isTrue);
      expect(TrackerSearch('12').isNumber(12), isTrue);
      expect(TrackerSearch('12').isNumber(120), isFalse);
      expect(TrackerSearch('word').isNumber(12), isFalse);
      final issue = TrackerTypeFieldDecl.fromJson({
        'key': 'issue',
        'kind': 'text',
        'links': [
          {'pattern': '#{n}', 'address': 'https://github.example/issues/{n}'},
        ],
      })!;
      expect(
        cut('#12, #120', TrackerSearch('#12').inField(issue, '#12, #120')),
        ['#12'],
      );
    });

    test('of a field: where the search looks, as it is drawn', () {
      List<String> of(String typed, TrackerTypeFieldDecl field, String shown) =>
          cut(shown, TrackerSearch(typed).inField(field, shown));
      expect(of('3367', field('text'), 'TT-3367, TT-33670, !3367'), [
        '3367',
        '3367',
      ]);
      expect(of('#3367', field('text'), 'TT-3367'), isEmpty);
      expect(of('tt-33', field('text'), 'TT-3367'), ['TT-33']);
      expect(of('12', field('choice', ['p12']), 'Prod 12'), isEmpty);
      expect(of('prod', field('choice', ['p12']), 'Prod 12'), ['Prod']);
      expect(
        of('Wed', field('date'), 'Wed 23.12'),
        isEmpty,
        reason: 'a day is searched by as it is written',
      );
      expect(TrackerSearch('soon').inField(field('date'), 'soon', raw: true), [
        (start: 0, end: 4),
      ]);
    });
  });

  Future<void> pump(
    WidgetTester tester,
    String typed,
    Widget child, {
    double width = 240,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: DefaultTextStyle(
            style: _style,
            child: TrackerFound(typed: typed, child: child),
          ),
        ),
      ),
    ),
  );

  testWidgets('a title is lit over its wrap, and typed on', (tester) async {
    const title = TrackerLead(
      number: 7,
      style: _style,
      child: TrackerLeadTitle(text: 'aaaa bbbb cccc dddd eeee', style: _style),
    );
    // 20 glyphs a line, `#7 ` three of them.
    await pump(tester, 'cccc dddd', title);
    expect(foundWords(tester), ['cccc', 'dddd']);
    await pump(tester, 'BB', title);
    expect(foundWords(tester), ['bb', 'bb']);
    await pump(tester, '7', title);
    expect(foundWords(tester), ['#7']);
    await pump(tester, '', title);
    expect(foundWords(tester), isEmpty);
  });

  testWidgets('a command under the first line stays whole, lit where it is', (
    tester,
  ) async {
    const title = 'aaaa bbbb cccc dddd run /skill-creator now';
    await pump(
      tester,
      'creator no',
      const TrackerLeadTitle(text: title, style: _style),
    );
    expect(foundWords(tester), ['creator no']);
    expect(
      tester
          .widgetList<RichText>(find.byType(RichText))
          .last
          .text
          .toPlainText(),
      endsWith(wholeCommands('run /skill-creator now')),
    );
    await pump(
      tester,
      '/skill',
      const TrackerLeadTitle(text: title, style: _style),
    );
    expect(
      [for (final word in foundWords(tester)) withoutJoiners(word)],
      ['/skill'],
    );
  });

  testWidgets('a link lit in part opens its page from each part', (
    tester,
  ) async {
    final field = TrackerTypeFieldDecl.fromJson(
      trackerFieldJson(
        'mr',
        'text',
        links: {'TT-{n}': 'https://j.example/{n}'},
      ),
    )!;
    final pages = <Uri>[];
    await pump(
      tester,
      '3367',
      TrackerFieldLine(
        onAddress: pages.add,
        spans: (linked) => linked(field, 'see TT-3367 3367'),
      ),
      width: 600,
    );
    expect(foundWords(tester), ['3367', '3367']);
    await tester.tapOnText(find.textRange.ofSubstring('TT-'));
    await tester.tapOnText(find.textRange.ofSubstring('3367').first);
    await tester.pump(kDoubleTapTimeout);
    expect(pages, List.filled(2, Uri.parse('https://j.example/3367')));
  });
}
