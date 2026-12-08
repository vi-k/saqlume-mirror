import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the simulation does not import Flutter', () {
    final files = Directory('lib/world/sim')
        .listSync(recursive: true)
        .whereType<File>()
        .toList();
    expect(files.map((f) => f.path), contains(contains('/land/')));
    for (final f in files) {
      expect(
        f.readAsStringSync(),
        isNot(contains('package:flutter')),
        reason: f.path,
      );
    }
  });
}
