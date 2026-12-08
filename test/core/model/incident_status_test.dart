import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/incident.dart';

void main() {
  /// The status vocabulary exists twice — Swift writes it, the panel reads it —
  /// and both are held to one file. A status added on one side and forgotten on
  /// the other reaches the owner as a card that reads like a recovery that never
  /// happened.
  /// The same for how loud it is, and for the same reason: it was the last
  /// vocabulary the panel carried as a bare string, compared against the
  /// literal `critical` in six places.
  test('every severity is in the fixture and the fixture invents none', () {
    final payload =
        jsonDecode(File('protocol/fixtures/severities.json').readAsStringSync())
            as Map<String, Object?>;
    final named = (payload['severities']! as List).cast<String>();

    expect(
      named.toSet(),
      IncidentSeverity.values
          .where((severity) => severity != IncidentSeverity.unknown)
          .map((severity) => severity.name)
          .toSet(),
      reason: 'a severity was added on one side and forgotten on the other',
    );
  });

  /// The stretch an incident covers starts where the helper says the trouble
  /// began. A helper that predates the field says nothing, and the panel dates
  /// the incident by its opening rather than by nothing.
  test('the moment the trouble began is read, and defaults to the opening', () {
    final incident = Incident.fromJson(
      _incidentJson(heldSince: '2026-08-24T08:00:00.000Z'),
    );
    expect(incident.heldSince, DateTime.utc(2026, 8, 24, 8));
    expect(incident.troubleSince, DateTime.utc(2026, 8, 24, 8));

    final older = Incident.fromJson(_incidentJson());
    expect(older.heldSince, isNull);
    expect(older.troubleSince, DateTime.utc(2026, 8, 24, 8, 30));
  });

  /// A word from a later build is kept as it was written and is not the loud
  /// one: the red light is a claim, and ignorance is not grounds for making
  /// it.
  test('a severity this build cannot name is kept, and is not critical', () {
    final incident = Incident.fromJson(_incidentJson(severity: 'emergency'));

    expect(incident.severityName, 'emergency');
    expect(incident.severity, IncidentSeverity.unknown);
    expect(incident.severity.isCritical, isFalse);
  });

  /// «Closed at» is either a moment or absent. A helper that predates the field
  /// and an incident still open both say nothing — but something that is not a
  /// moment says neither, and reading it as absence made a closed incident look
  /// open and its age a lie.
  test('a closing moment that is not one is refused, not read as still open', () {
    expect(
      () => Incident.fromJson(_incidentJson(closedAt: 1699999999)),
      throwsFormatException,
    );
    expect(
      Incident.fromJson(_incidentJson(closedAt: null)).closedAt,
      isNull,
    );
    expect(
      Incident.fromJson(
        _incidentJson(closedAt: '2026-08-24T09:00:00.000Z'),
      ).closedAt,
      DateTime.utc(2026, 8, 24, 9),
    );
  });

  test('every status is in the fixture and the fixture invents none', () {
    final payload =
        jsonDecode(
              File('protocol/fixtures/incident-statuses.json').readAsStringSync(),
            )
            as Map<String, Object?>;
    final named = (payload['statuses']! as List).cast<String>();

    expect(
      named.toSet(),
      IncidentStatus.values
          .where((status) => status != IncidentStatus.unknown)
          .map((status) => status.name)
          .toSet(),
      reason: 'a status was added on one side and forgotten on the other',
    );
  });

  /// A status from a later build reads as unknown rather than failing the page:
  /// the card then shows what it always showed, which is the sentence.
  test('a status this build has no case for reads as unknown', () {
    expect(IncidentStatus.fromWire('invented'), IncidentStatus.unknown);
    expect(IncidentStatus.fromWire(null), IncidentStatus.unknown);
  });
}

Map<String, Object?> _incidentJson({
  String severity = 'warning',
  Object? closedAt,
  Object? heldSince,
}) => {
  'id': 'incident-1',
  'rule_id': 'host_cpu_sustained',
  'severity': severity,
  'status': 'active',
  'message': 'The machine is busy.',
  'opened_at': '2026-08-24T08:30:00.000Z',
  'held_since': ?heldSince,
  'closed_at': ?closedAt,
};
