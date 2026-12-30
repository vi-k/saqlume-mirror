import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_search.dart';

/// The search of the tracker by its fields (task 492), by the table of cases
/// the helper's `TrackerSearchTests` reads too.
void main() {
  final fixture = jsonDecode(
    File('protocol/fixtures/tracker-field-search.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final fields = [
    for (final field in fixture['fields']! as List<Object?>)
      TrackerTypeFieldDecl.fromJson(field! as Map<String, Object?>)!,
  ];

  test('the cases both sides read', () {
    final cases = fixture['cases']! as List<Object?>;
    expect(cases, isNotEmpty);
    for (final one in cases.cast<Map<String, Object?>>()) {
      expect(
        TrackerSearch(one['query']! as String).finds(
          number: one['number']! as int,
          title: one['title']! as String,
          values: trackerFieldValues(one['values']),
          declared: () => fields,
        ),
        one['finds'],
        reason: '$one',
      );
    }
  });

  // Task 638: a session wrote a merge request's address, and the row had no
  // room left for the title.
  test('an address of a declared link is shown as its number', () {
    final shown = fixture['shown']! as List<Object?>;
    expect(shown, isNotEmpty);
    for (final one in shown.cast<Map<String, Object?>>()) {
      final field = fields.firstWhere((field) => field.key == one['key']);
      final value = one['value']! as String;
      final words = trackerFieldShown(
        field,
        trackerFieldReading(field, value)!,
        locale: 'ru',
        today: DateTime(2026, 12, 30),
      );
      expect(words, one['shown'], reason: value);
      expect(
        [for (final link in trackerFieldLinks(field, words)) link.address],
        [for (final link in trackerFieldLinks(field, value)) link.address],
        reason: 'the same pages open: $value',
      );
    }
  });

  test('an address whose number would open another page stays whole', () {
    final field = TrackerTypeFieldDecl.fromJson({
      'key': 'x',
      'kind': 'text',
      'links': [
        {'pattern': '!{n}', 'address': 'https://git.example/a/{n}'},
        {'pattern': '!{n}', 'address': 'https://git.example/b/{n}'},
        {'pattern': 'c{n}', 'address': 'https://git.example/{n}/c/{n}'},
      ],
    })!;
    String shown(String value) => trackerFieldShown(
      field,
      TrackerFieldText(value),
      locale: 'ru',
      today: DateTime(2026, 12, 30),
    );
    expect(shown('https://git.example/a/1'), '!1');
    expect(shown('https://git.example/b/1'), 'https://git.example/b/1');
    expect(shown('https://git.example/7/c/7'), 'c7');
    expect(shown('https://git.example/7/c/8'), 'https://git.example/7/c/8');
  });

  List<String> links(String key, String value) {
    final field = fields.firstWhere((field) => field.key == key);
    return [
      for (final (:start, :end, :address) in trackerFieldLinks(field, value))
        '${value.substring(start, end)} $address',
    ];
  }

  test('the numbers of a value and its whole addresses are links', () {
    const jira = 'https://jira.example/browse';
    const app = 'https://git.example/app/-/merge_requests';
    const api = 'https://git.example/api/-/merge_requests';
    expect(links('tickets', 'TT-3279, TT-3280'), [
      'TT-3279 $jira/TT-3279',
      'TT-3280 $jira/TT-3280',
    ]);
    expect(links('mr', '!2409, api!3362'), [
      '!2409 $app/2409',
      'api!3362 $api/3362',
    ]);
    expect(links('mr', '(!0042).'), ['!0042 $app/0042']);
    expect(links('day', '!12'), isEmpty, reason: 'only text has links');
    expect(links('tickets', 'см. https://t.me/x/12, https://t.me/x/13.'), [
      'https://t.me/x/12 https://t.me/x/12',
      'https://t.me/x/13 https://t.me/x/13',
    ]);
  });

  // The review of task 492, findings 2 and 3.
  test('an address ends before another link and keeps its own brackets', () {
    const app = 'https://git.example/app/-/merge_requests';
    const api = 'https://git.example/api/-/merge_requests';
    expect(links('mr', '$app/2409,api!3362;!7'), [
      '$app/2409 $app/2409',
      'api!3362 $api/3362',
      '!7 $app/7',
    ]);
    expect(links('mr', '$app/1;$app/2'), ['$app/1 $app/1', '$app/2 $app/2']);
    // A comma of its own, and a longer word after one, stay the address's.
    for (final whole in ['$app/1,2', '$app/1,api!3362x', '$app/?a=1;b=2']) {
      expect(links('mr', whole), ['$whole $whole']);
    }

    const foo = 'https://example.org/Foo_(bar)';
    for (final text in [foo, '$foo.', '($foo)', '$foo),', '«$foo»']) {
      expect(links('mr', text), ['$foo $foo'], reason: text);
    }
    expect(links('mr', '(https://example.org/foo)'), [
      'https://example.org/foo https://example.org/foo',
    ]);
  });

  test('a number in a longer word and an address of no page are no links', () {
    for (final value in [
      'TT-3279a',
      'XTT-3279',
      'tt-3279',
      'TT-',
      'ftp://git.example/1',
      'file:///etc/hosts',
      'https://',
      'https:///path',
    ]) {
      expect(links('tickets', value), isEmpty, reason: value);
    }
  });

  test('an address of a file that is no page of the web opens nothing', () {
    final field = TrackerTypeFieldDecl.fromJson({
      'key': 'x',
      'kind': 'text',
      'links': [
        {'pattern': 'A-{n}', 'address': 'file:///etc/{n}'},
        {'pattern': 'B-{n}', 'address': 'https://{n}'},
        {'pattern': 'C', 'address': 'https://git.example/{n}'},
        {'pattern': 'D-{n}'},
        'E',
      ],
    })!;
    expect(field.links.map((link) => link.pattern), ['A-{n}', 'B-{n}']);
    expect(
      trackerFieldLinks(field, 'A-1, C, D-1').map((link) => link.start),
      [],
    );
  });
}
