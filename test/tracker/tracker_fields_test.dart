import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:saqlume/tracker/tracker_model.dart';

import '../support/tracker_workflow_fixture.dart';

/// `protocol/fixtures/tracker-type-fields.json`, which the helper's
/// `TrackerTypeFieldTests` reads too.
final Map<String, Object?> _fixture = jsonDecode(
  File('protocol/fixtures/tracker-type-fields.json').readAsStringSync(),
) as Map<String, Object?>;

/// A field of [kind] with [options] as a line of the fixture's readings
/// gives them.
TrackerTypeFieldDecl _declOf(Map<String, Object?> line) =>
    TrackerTypeFieldDecl.fromJson({
      'key': 'field',
      'name': 'Field',
      'kind': line['kind'],
      'options': line['options'] ?? const <Object?>[],
    })!;

/// The fields of «Пост» as the fixture's summary declares them.
List<TrackerTypeFieldDecl> _postFields() => [
  for (final field in _fixture['summary_fields']! as List<Object?>)
    TrackerTypeFieldDecl.fromJson(field! as Map<String, Object?>)!,
];

TrackerTypeFieldDecl _post(String key) =>
    _postFields().firstWhere((field) => field.key == key);

/// A task of [type], or none, with the field [values] its header has.
TrackerItem _task(
  int number, {
  String? type,
  Map<String, Object?> values = const {},
  bool isEpic = false,
}) => TrackerItem.fromJson({
  'number': number,
  'folder': '$number-task',
  'is_epic': isEpic,
  'title': 'Task',
  'status': isEpic ? null : 'open',
  'type': type,
  'fields': values,
});

/// A project's summary of [types], the feature's cycle as its task's.
TrackerWorkflowRef _workflow(
  List<Map<String, Object?>> types, {
  Object? defaultType,
}) => TrackerWorkflowRef.fromJson({
  'origin': 'project',
  'cycles': {
    'task': [
      {'id': 'build', 'name': 'Build'},
    ],
    'epic': <Object?>[],
  },
  'types': types,
  'default_type': defaultType ?? types.first['key'],
});

void main() {
  setUpAll(initializeDateFormatting);

  test('the fixture reads as the helper reads', () {
    final lines = _fixture['readings']! as List<Object?>;
    expect(lines, isNotEmpty);
    for (final line in lines.cast<Map<String, Object?>>()) {
      final decl = _declOf(line);
      final raw = line['raw']! as String;
      final reading = trackerFieldReading(decl, raw);
      final reason = '${line['kind']} "$raw"';
      switch (line) {
        case {'problem': final String problem}:
          expect(reading, TrackerFieldBad(raw, problem), reason: reason);
        case {'value': final List<Object?> keys}:
          expect(
            reading,
            TrackerFieldChosen(keys.cast<String>()),
            reason: reason,
          );
        case {'value': final String value}:
          expect(
            switch (reading) {
              TrackerFieldDay(:final year, :final month, :final day) =>
                '$year-${'$month'.padLeft(2, '0')}-${'$day'.padLeft(2, '0')}',
              TrackerFieldChosen(:final keys) => keys.single,
              TrackerFieldText(:final text) => text,
              _ => reading,
            },
            value,
            reason: reason,
          );
          expect(reading, switch (decl.kind) {
            TrackerFieldKind.date => isA<TrackerFieldDay>(),
            TrackerFieldKind.choice => isA<TrackerFieldChosen>(),
            TrackerFieldKind.choices => isA<TrackerFieldChosen>(),
            TrackerFieldKind.text => isA<TrackerFieldText>(),
          }, reason: reason);
        default:
          fail('a reading of no value nor problem: $line');
      }
    }
  });

  test('an empty value reads as none', () {
    for (final field in _postFields()) {
      expect(trackerFieldReading(field, ''), isNull, reason: field.key);
      expect(trackerFieldReading(field, '  '), isNull, reason: field.key);
    }
    expect(
      trackerFieldReading(_post('channels'), 'ru, '),
      const TrackerFieldBad('ru, ', 'not_an_option'),
    );
    expect(
      trackerFieldReading(_post('time'), 'a\tb'),
      const TrackerFieldBad('a\tb', 'not_one_line'),
    );
  });

  test('summary fields read', () {
    final fields = _postFields();
    expect(fields.map((field) => field.key), [
      'day',
      'time',
      'linkedin-day',
      'channels',
      'links',
    ]);
    final day = fields.first;
    expect(day.name, 'День выхода');
    expect(day.kind, TrackerFieldKind.date);
    expect(day.important, isTrue);
    expect(day.owner, isFalse);
    expect(day.hint, 'День, когда пост выходит в Telegram.');
    expect(day.options, isEmpty);
    final channels = fields[3];
    expect(channels.kind, TrackerFieldKind.choices);
    expect(channels.important, isTrue);
    expect(channels.options, [
      (key: 'ru', name: 'ru'),
      (key: 'en', name: 'en'),
      (key: 'linkedin', name: 'LinkedIn'),
    ]);
    expect(fields[1].important, isFalse);

    // As a type of the summary carries them; a type of a helper of before
    // has none, a field of a kind this build does not know is left out.
    final workflow = _workflow([
      trackerTypeJson(
        'post',
        fields: [
          ...(_fixture['summary_fields']! as List<Object?>)
              .cast<Map<String, Object?>>(),
          trackerFieldJson('size', 'number'),
          {'key': 'Bad!', 'name': 'x', 'kind': 'text'},
        ],
      ),
      trackerTypeJson('feature'),
    ]);
    expect(
      workflow.type(TrackerTypeKey.fromWire('post')!)!.fields.map((f) => f.key),
      ['day', 'time', 'linkedin-day', 'channels', 'links'],
    );
    expect(workflow.type(TrackerTypeKey.feature)!.fields, isEmpty);
    expect(
      TrackerTypeFieldDecl.fromJson({'key': 'day', 'kind': 'date'})!.name,
      'day',
      reason: 'a field of no name is named by its key',
    );
  });

  test('item and archive fields read', () {
    final item = _task(
      2,
      type: 'post',
      values: _fixture['item_fields']! as Map<String, Object?>,
    );
    expect(item.fields, {'day': '2026-12-23', 'channels': 'ru, en'});
    final row = TrackerArchiveRow.fromJson(
      jsonDecode(_fixture['archive_row']! as String) as Map<String, Object?>,
    );
    expect(row.fields, {'channels': 'ru, en', 'day': '2026-12-21'});
    expect(row.toItem().fields, row.fields);
    expect(
      trackerFieldReading(_post('channels'), item.fields['channels']!),
      const TrackerFieldChosen(['ru', 'en']),
    );
    expect(
      TrackerItem.fromJson({
        'number': 3,
        'folder': '3-x',
        'fields': {'day': '2026-12-23', 'odd': 4},
      }).fields,
      {'day': '2026-12-23'},
      reason: 'a value that is no string is left out',
    );
  });

  test('a day shows weekday and date', () {
    final day = _post('day');
    final today = DateTime(2026, 12, 22, 9);
    String shown(String raw, String locale) => trackerFieldShown(
      day,
      trackerFieldReading(day, raw)!,
      locale: locale,
      today: today,
    );

    expect(shown('2026-12-23', 'ru'), 'ср 23.12');
    expect(shown('2026-12-23', 'en'), 'Wed 23.12');
    expect(shown('2027-01-02', 'ru'), 'сб 02.01.2027');
    expect(shown('2025-12-31', 'en'), 'Wed 31.12.2025');

    final channels = _post('channels');
    expect(
      trackerFieldShown(
        channels,
        trackerFieldReading(channels, 'linkedin, ru')!,
        locale: 'ru',
        today: today,
      ),
      'ru, LinkedIn',
    );
    expect(
      trackerFieldShown(
        _post('time'),
        trackerFieldReading(_post('time'), '10:00')!,
        locale: 'ru',
        today: today,
      ),
      '10:00',
    );
    expect(
      trackerFieldShown(
        day,
        trackerFieldReading(day, '23.12')!,
        locale: 'ru',
        today: today,
      ),
      '23.12',
      reason: 'a value that does not do shows as written',
    );
  });

  test('periods split the days', () {
    final day = _post('day');
    final today = DateTime(2026, 12, 23, 12);
    TrackerDatePeriod period(String? raw, [DateTime? at]) => trackerDatePeriod(
      raw == null ? null : trackerFieldReading(day, raw),
      at ?? today,
    );

    expect(period('2026-12-22'), TrackerDatePeriod.before);
    expect(period('2025-12-31'), TrackerDatePeriod.before);
    expect(period('2026-12-23'), TrackerDatePeriod.today);
    expect(period('2026-12-24'), TrackerDatePeriod.week);
    expect(period('2026-12-30'), TrackerDatePeriod.week);
    expect(period('2026-12-31'), TrackerDatePeriod.later);
    expect(period('2027-01-01'), TrackerDatePeriod.later);
    expect(period(null), TrackerDatePeriod.none);
    expect(period('2026-02-30'), TrackerDatePeriod.none);
    expect(
      trackerDatePeriod(const TrackerFieldText('2026-12-23'), today),
      TrackerDatePeriod.none,
    );

    // Today on the edge of the day: the day the machine says, not midnight
    // of UTC.
    expect(
      period('2026-12-23', DateTime(2026, 12, 23, 23, 30)),
      TrackerDatePeriod.today,
    );
    expect(
      period('2026-12-23', DateTime(2026, 12, 24, 0, 10)),
      TrackerDatePeriod.before,
    );
    expect(
      period('2026-12-31', DateTime(2026, 12, 24, 0, 10)),
      TrackerDatePeriod.week,
    );
    // Across the end of a month and a year.
    expect(
      period('2027-01-07', DateTime(2026, 12, 31)),
      TrackerDatePeriod.week,
    );
    expect(
      period('2027-01-08', DateTime(2026, 12, 31)),
      TrackerDatePeriod.later,
    );
    expect(period('2024-03-07', DateTime(2024, 2, 29)), TrackerDatePeriod.week);
  });

  test('one key is one date field across types', () {
    final workflow = _workflow([
      trackerTypeJson(
        'post',
        fields: [
          trackerFieldJson('day', 'date', name: 'День выхода'),
          trackerFieldJson('time', 'text', name: 'Час'),
          trackerFieldJson('linkedin-day', 'date', name: 'День LinkedIn'),
        ],
      ),
      trackerTypeJson(
        'news',
        fields: [
          trackerFieldJson('due', 'date', name: 'Срок'),
          trackerFieldJson('day', 'date', name: 'День'),
        ],
      ),
      trackerTypeJson(
        'note',
        fields: [trackerFieldJson('day', 'text', name: 'День словами')],
      ),
      trackerTypeJson('feature'),
    ]);
    final dates = TrackerDateFields.of(workflow);
    final news = TrackerTypeKey.fromWire('news');
    final post = TrackerTypeKey.fromWire('post');
    final note = TrackerTypeKey.fromWire('note');

    // In the project's order of types, whatever the order of the block's.
    expect(dates.inBlock([news, post, news]), [
      (key: 'day', name: 'День выхода'),
      (key: 'linkedin-day', name: 'День LinkedIn'),
      (key: 'due', name: 'Срок'),
    ]);
    expect(dates.inBlock([news]), [
      (key: 'due', name: 'Срок'),
      (key: 'day', name: 'День'),
    ]);
    expect(dates.inBlock([note, TrackerTypeKey.feature]), isEmpty);
    expect(TrackerDateFields.of(null).inBlock([post]), isEmpty);

    // A field chosen keeps its name while no task of the block has it (task
    // 448); a text of the key is no date of it.
    expect(dates.nameOf('day'), 'День выхода');
    expect(dates.nameOf('due'), 'Срок');
    expect(dates.nameOf('time'), isNull, reason: 'a text');
    expect(dates.nameOf('gone'), isNull);
    expect(TrackerDateFields.of(null).nameOf('day'), isNull);

    expect(
      dates.dayOf(_task(1, type: 'news', values: {'day': '2026-12-24'}), 'day'),
      const TrackerFieldDay(2026, 12, 24),
    );
    // A field of text under the key is no date; a bad day is none.
    expect(
      dates.dayOf(_task(2, type: 'note', values: {'day': '2026-12-24'}), 'day'),
      isNull,
    );
    expect(
      dates.dayOf(_task(3, type: 'post', values: {'day': '24.12'}), 'day'),
      isNull,
    );
    expect(
      dates.dayOf(_task(4, type: 'post', values: {'due': '2026-12-24'}), 'due'),
      isNull,
      reason: 'a value of a field its type has not stays unseen',
    );
    final row = TrackerArchiveRow.fromJson(
      jsonDecode(_fixture['archive_row']! as String) as Map<String, Object?>,
    );
    expect(
      dates.dayOfArchived(row, 'day'),
      const TrackerFieldDay(2026, 12, 21),
    );
  });

  test('an untyped task takes its default types fields', () {
    // A project of posts alone: a task of no type goes by the post.
    final posts = _workflow([
      trackerTypeJson(
        'post',
        fields: [trackerFieldJson('day', 'date', name: 'День выхода')],
      ),
    ]);
    expect(posts.typeOfTask(null), TrackerTypeKey.fromWire('post'));
    expect(posts.fieldsOf(null).map((field) => field.key), ['day']);
    final dates = TrackerDateFields.of(posts);
    expect(
      dates.dayOf(_task(1, values: {'day': '2026-12-23'}), 'day'),
      const TrackerFieldDay(2026, 12, 23),
    );
    expect(dates.inBlock([null]), [(key: 'day', name: 'День выхода')]);

    // With the feature offered, a task of no type is a feature's.
    final both = _workflow([
      trackerTypeJson('feature'),
      trackerTypeJson('post', fields: [trackerFieldJson('day', 'date')]),
    ]);
    expect(both.typeOfTask(null), TrackerTypeKey.feature);
    expect(both.fieldsOf(null), isEmpty);
    expect(both.typeOfTask(TrackerTypeKey.fromWire('post')), isNotNull);
    expect(both.fieldsOf(TrackerTypeKey.fromWire('post')), hasLength(1));
    expect(both.fieldsOf(TrackerTypeKey.fromWire('gone')), isEmpty);

    // An epic has no fields.
    expect(
      dates.dayOf(_task(5, isEpic: true, values: {'day': '2026-12-23'}), 'day'),
      isNull,
    );
  });
}
