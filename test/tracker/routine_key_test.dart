import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/routine_key.dart';

/// The key rules exist twice — the helper checks and derives keys, the window
/// checks and fills the dialog's key field — and both are held to
/// `protocol/fixtures/routine-keys.json`.
void main() {
  final table = jsonDecode(
    File('protocol/fixtures/routine-keys.json').readAsStringSync(),
  ) as Map<String, Object?>;

  test('the bounds and reserved words are the fixture\'s', () {
    expect(table['shortest'], routineKeyShortest);
    expect(table['longest'], routineKeyLongest);
    expect(
      (table['reserved']! as List).cast<String>().toSet(),
      routineKeyReserved,
    );
  });

  test('valid keys are taken', () {
    for (final text in (table['valid']! as List).cast<String>()) {
      expect(routineKeyProblem(text), isNull, reason: text);
    }
  });

  test('bad keys are refused as bad', () {
    for (final text in (table['bad']! as List).cast<String>()) {
      expect(routineKeyProblem(text), RoutineKeyProblem.bad, reason: text);
    }
  });

  test('reserved words are refused as reserved', () {
    for (final text in routineKeyReserved) {
      expect(routineKeyProblem(text), RoutineKeyProblem.reserved, reason: text);
    }
  });

  test('the stem of a title fills the key field', () {
    for (final row in (table['stems']! as List).cast<Map<String, Object?>>()) {
      expect(
        routineKeyStem(row['title']! as String),
        row['stem'],
        reason: '$row',
      );
    }
  });
}
