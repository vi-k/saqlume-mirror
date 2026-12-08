import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/host_series.dart';
import 'package:saqlume/core/model/incident.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/shared/charts/machine_lanes.dart';
import 'package:saqlume/shared/charts/state_points.dart';

import '../support/snapshot_fixtures.dart';

void main() {
  final start = DateTime.utc(2026, 9, 9);
  DateTime at(int seconds) => start.add(Duration(seconds: seconds));
  HostSeries series(List<(int, bool?)> values) => HostSeries(
    bucketSeconds: 60,
    buckets: [
      for (final (seconds, online) in values)
        HostSeriesBucket.fromJson(
          hostSeriesBucketJson(
            start: at(seconds).toIso8601String(),
            hasNameService: online,
          ),
        ),
    ],
  );
  List<(int, int?)> values(List<StatePoint> points) => [
    for (final point in points)
      (point.at.difference(start).inSeconds, point.step),
  ];
  Incident incident(int from, int? to, {bool critical = false}) => Incident(
    id: '$from-$to',
    ruleId: 'swap_growth',
    severityName: critical ? 'critical' : 'warning',
    status: to == null ? IncidentStatus.active : IncidentStatus.recovered,
    message: '',
    openedMessage: '',
    openedAt: at(from),
    closedAt: to == null ? null : at(to),
  );

  test('old network data is unknown and malformed data is rejected', () {
    expect(
      HostSample.fromJson(hostSampleJson()..remove('has_name_service'))
          .hasNameService,
      isNull,
    );
    expect(
      HostSeriesBucket.fromJson(
        hostSeriesBucketJson()..remove('has_name_service'),
      ).hasNameService,
      isNull,
    );
    expect(
      () =>
          HostSample.fromJson(hostSampleJson()..['has_name_service'] = 'true'),
      throwsException,
    );
    expect(
      () => HostSeriesBucket.fromJson(
        hostSeriesBucketJson()..['has_name_service'] = 1,
      ),
      throwsException,
    );
  });

  test('network aggregation retains outages and incomplete observations', () {
    for (final (input, expected) in <(List<bool?>, bool?)>[
      ([], null),
      ([true, true], true),
      ([true, null], null),
      ([null, false, true], false),
      ([false, null], false),
    ]) {
      expect(aggregateNameService(input), expected, reason: '$input');
    }
    final sample = HostSample.fromJson(hostSampleJson(hasNameService: false));
    expect(HostSeriesBucket.ofSample(sample).hasNameService, isFalse);
  });

  test('unknown network samples and missing intervals break the line', () {
    final points = sampledStatePoints(
      series: series([(0, true), (60, null), (120, false), (300, true)]),
      now: at(330),
      stepOf: networkStep,
    );
    expect(values(points), [
      (0, 1),
      (60, 1),
      (60, null),
      (120, 0),
      (180, 0),
      (180, null),
      (300, 1),
      (330, 1),
      (330, null),
    ]);
  });

  test('swap keeps short exact transitions and uses the worst overlap', () {
    final points = incidentStatePoints(
      series: series([(0, true), (60, true)]),
      now: at(120),
      ruleId: 'swap_growth',
      incidents: [
        incident(11, 40),
        incident(21, 23, critical: true),
        incident(90, null),
      ],
    );
    expect(values(points), [
      (0, 0),
      (11, 1),
      (21, 2),
      (23, 1),
      (40, 0),
      (90, 1),
      (120, 1),
      (120, null),
    ]);
  });

  test('swap clips open incidents to observations and preserves gaps', () {
    final points = incidentStatePoints(
      series: series([(0, true), (180, true)]),
      now: at(240),
      ruleId: 'swap_growth',
      incidents: [incident(-10, 210, critical: true)],
    );
    expect(values(points), [
      (0, 2),
      (60, 2),
      (60, null),
      (180, 2),
      (210, 0),
      (240, 0),
      (240, null),
    ]);
  });

  test('legacy machine choices are replaced by the new default rows', () {
    final rows = arrangedRows(const [
      CompactBlockChoice(id: 'memory', shown: true),
      CompactBlockChoice(id: 'machine', shown: false),
      CompactBlockChoice(id: 'agents', shown: true),
    ]);
    expect(rows.map((r) => r.id), isNot(contains('machine')));
    expect(rows.singleWhere((r) => r.id == 'charts3').toJson(), {
      'id': 'charts3',
      'shown': true,
      'charts': {'left': 'lid', 'right': 'thermal'},
    });
    expect(
      arrangedChartRows(rows).where((r) => r.shown).map((r) => r.id),
      contains('charts3'),
    );
  });
}
