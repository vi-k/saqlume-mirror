import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/host_series.dart';

import '../../support/snapshot_fixtures.dart';

/// Compressed memory rides the bucket beside the memory in use — and a helper
/// from before the field sends nothing, which reads as nothing rather than as
/// nought.
void main() {
  test('shared screen vocabulary survives sample and history decoding', () {
    final rows = jsonDecode(
      File('protocol/fixtures/lid-display-states.json').readAsStringSync(),
    ) as List;
    for (final row in rows.cast<Map<String, dynamic>>()) {
      final sample = HostSample.fromJson({
        ...hostSampleJson(),
        'lid_display_state': row['wire'],
      });
      final history = HostSeriesBucket.fromJson({
        ...hostSeriesBucketJson(),
        'lid_display_state': row['wire'],
      });
      for (final bucket in [history, HostSeriesBucket.ofSample(sample)]) {
        expect(bucket.lidDisplayState?.lidClosed, row['lid_closed']);
        expect(bucket.lidDisplayState?.screenOn, row['screen_on']);
      }
    }
    expect(
      HostSeriesBucket.fromJson(hostSeriesBucketJson()).lidDisplayState,
      isNull,
    );
  });

  /// Linux without thermal zones sends no reading (task 109): the sample
  /// and the history both keep it as such, and a fold takes any reading
  /// over it.
  test('a sample and a bucket without a thermal reading keep it so', () {
    final sample = HostSample.fromJson({
      ...hostSampleJson(),
      'thermal_state': 'unknown',
    });
    expect(sample.thermalState, ThermalLevel.unknown);
    expect(
      HostSeriesBucket.ofSample(sample).thermalState,
      ThermalLevel.unknown,
    );
    final bucket = HostSeriesBucket.fromJson({
      ...hostSeriesBucketJson(),
      'thermal_state': 'unknown',
    });
    expect(bucket.thermalState, ThermalLevel.unknown);
    expect(ThermalLevel.unknown.index, lessThan(ThermalLevel.nominal.index));
  });

  test('a bucket carries compressed memory when the helper sends it', () {
    final bucket = HostSeriesBucket.fromJson(
      hostSeriesBucketJson(
        memoryCompressedBytesAverage: 3000,
        memoryCompressedBytesPeak: 4000,
      ),
    );

    expect(bucket.memoryCompressedBytesAverage, 3000);
    expect(bucket.memoryCompressedBytesPeak, 4000);
  });

  test('a bucket from an older helper has no compressed memory', () {
    final bucket = HostSeriesBucket.fromJson(
      hostSeriesBucketJson(
        memoryCompressedBytesAverage: null,
        memoryCompressedBytesPeak: null,
      ),
    );

    expect(bucket.memoryCompressedBytesAverage, isNull);
    expect(bucket.memoryCompressedBytesPeak, isNull);
  });

  /// The colour of the memory chart, so a bucket without it is drawn calm
  /// rather than left to guess.
  test('a bucket carries the worst pressure of its stretch', () {
    final pressed = HostSeriesBucket.fromJson(
      hostSeriesBucketJson(memoryPressure: 'critical'),
    );
    expect(pressed.memoryPressure, MemoryPressureLevel.critical);

    final older = HostSeriesBucket.fromJson(hostSeriesBucketJson());
    expect(older.memoryPressure, MemoryPressureLevel.unknown);

    final invented = HostSeriesBucket.fromJson(
      hostSeriesBucketJson(memoryPressure: 'invented'),
    );
    expect(
      invented.memoryPressure,
      MemoryPressureLevel.unknown,
      reason: 'a word this build has never seen is not a level to guess at',
    );
  });

  test('a live sample seen as a bucket brings its compressed memory', () {
    final sample = HostSample.fromJson(
      hostSampleJson(memoryCompressedBytes: 2500),
    );

    final bucket = HostSeriesBucket.ofSample(sample);

    expect(bucket.memoryCompressedBytesAverage, 2500);
    expect(bucket.memoryCompressedBytesPeak, 2500);
  });
}
