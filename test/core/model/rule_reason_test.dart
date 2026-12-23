import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/rule_catalogue.dart';
import 'package:saqlume/core/model/rule_reason.dart';

void main() {
  /// The sentence table exists twice — Swift for Telegram, Dart for the cards —
  /// and both are held to one file. A reason added on one side and forgotten on
  /// the other fails here rather than reaching the owner as a blank line where a
  /// sentence should be.
  test('every reason is in the fixture and the fixture invents none', () {
    final payload =
        jsonDecode(File('protocol/fixtures/reasons.json').readAsStringSync())
            as Map<String, Object?>;
    final named = (payload['reasons']! as List).cast<String>();

    expect(
      named.toSet(),
      RuleReasonCode.values.map((code) => code.name).toSet(),
      reason: 'a reason was added on one side and forgotten on the other',
    );
  });

  /// The same for what a measurement is of. Three subjects were added on the
  /// helper side and forgotten in the panel's own table, and the owner read the
  /// word for `unknown` where three numbers should have been.
  test('every subject is in the fixture and the fixture invents none', () {
    final payload =
        jsonDecode(
              File('protocol/fixtures/measurement-subjects.json').readAsStringSync(),
            )
            as Map<String, Object?>;
    final named = (payload['subjects']! as List).cast<String>();

    expect(
      named.toSet(),
      RuleMeasurementSubject.values
          .where((subject) => subject != RuleMeasurementSubject.unknown)
          .map((subject) => subject.name)
          .toSet(),
      reason: 'a subject was added on one side and forgotten on the other',
    );
  });

  /// The two the panel asked for last, and the ones the review found still
  /// held by hand on both sides: a unit this build cannot name puts the word for
  /// `unknown` where a number should stand under the disk, and a role it cannot
  /// name drops a line out of the explanation dialog with nothing saying so.
  test('every threshold unit is in the fixture and the fixture invents none', () {
    final payload =
        jsonDecode(
              File('protocol/fixtures/threshold-units.json').readAsStringSync(),
            )
            as Map<String, Object?>;
    final named = (payload['units']! as List).cast<String>();

    expect(
      named.toSet(),
      RuleThresholdUnit.values
          .where((unit) => unit != RuleThresholdUnit.unknown)
          .map((unit) => unit.name)
          .toSet(),
      reason: 'a unit was added on one side and forgotten on the other',
    );
  });

  test('every threshold role is in the fixture and the fixture invents none', () {
    final payload =
        jsonDecode(
              File('protocol/fixtures/threshold-roles.json').readAsStringSync(),
            )
            as Map<String, Object?>;
    final named = (payload['roles']! as List).cast<String>();

    expect(
      named.toSet(),
      RuleThresholdRole.values
          .where((role) => role != RuleThresholdRole.unknown)
          .map((role) => role.name)
          .toSet(),
      reason: 'a role was added on one side and forgotten on the other',
    );
  });

  test('a measurement names its subject by the name on the wire', () {
    final measured = RuleMeasurement.fromJson({
      'subject': 'memoryCompressed',
      'unit': 'bytes',
      'number': 1024,
    });

    expect(measured.subject, RuleMeasurementSubject.memoryCompressed);
  });

  test('a reason from a later build reads as no reason', () {
    expect(RuleReason.fromJson({'code': 'somethingNewer'}), isNull);
    expect(RuleReason.fromJson(null), isNull);
  });

  test('a reason carries the words its sentence quotes', () {
    final reason = RuleReason.fromJson({
      'code': 'stuckProcessHolding',
      'program': 'yes',
      'minutes': 30,
    });

    expect(reason!.code, RuleReasonCode.stuckProcessHolding);
    expect(reason.program, 'yes');
    expect(reason.minutes, 30);
  });

  /// The session an incident is about travels by the name its row goes by, and
  /// an incident written before the helper carried it reads as one without.
  test('a reason reads the session it names, and an older one reads none', () {
    final named = RuleReason.fromJson(<String, Object?>{
      'code': 'agentLoopSuspected',
      'session': 'kj',
    });
    final older = RuleReason.fromJson(<String, Object?>{'code': 'agentLoopSuspected'});

    expect(named?.session, 'kj');
    expect(older?.session, isNull);
  });

  /// Which limit an incident is about and when it resets (task 446).
  test('a reason reads its limit and its reset, and compares by them', () {
    RuleReason read(Object? until) => RuleReason.fromJson(<String, Object?>{
      'code': 'limitLow',
      'program': 'c1',
      'limit': 'seven_day',
      'until': until,
    })!;

    expect(read(1798102800.0).limit, 'seven_day');
    expect(read(1798102800.0).until, DateTime.utc(2026, 12, 24, 9));
    expect(read(1798102800), read(1798102800.0));
    expect(read(1798102800), isNot(read(null)));
  });
}
