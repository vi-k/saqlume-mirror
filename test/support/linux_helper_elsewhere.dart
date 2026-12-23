import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_host.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';

/// A window on Linux under [home] whose helper was installed with another
/// `XDG_DATA_HOME` (task 456): `NativeControl.linux` until the case ends,
/// with the helper's `saqlume-run` at [runBin].
final class LinuxHelperElsewhere {
  LinuxHelperElsewhere(String home)
    : runBin = '$home/alt/saqlume/bin/saqlume-run' {
    for (final program in [runBin, '$home/bundle/lib/saqlume-helper']) {
      File(program)
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/bin/sh\n');
      Process.runSync('/bin/chmod', ['755', program]);
    }
    host = NativeControl.linux = LinuxHost(
      places: Places.forHome(home),
      environment: {'HOME': home},
      memory: WindowMemoryFile('$home/window.json'),
      windowProgram: '$home/bundle/saqlume',
      run: (_, _) => _status.future,
    );
    addTearDown(() => NativeControl.linux = null);
    _said = jsonEncode({
      'state': 'running',
      'data': '$home/alt/saqlume',
      'logs': '$home/alt-state/saqlume',
    });
  }

  final String runBin;
  late final LinuxHost host;
  late final String _said;
  final _status = Completer<ProcessResult>();

  /// The service's answer to the status asked by the window's start.
  void answer() => _status.complete(ProcessResult(1, 0, _said, ''));
}
