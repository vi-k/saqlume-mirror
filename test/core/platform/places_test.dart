import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/build_stamp.dart';
import 'package:saqlume/core/platform/places.dart';

/// Where the window finds what it shares with the helper on each system
/// (task 111, design §2).
void main() {
  test(
    'macOS keeps everything under Application Support, as it always has',
    () {
      final places = Places.of(
        environment: {'HOME': '/Users/a'},
        system: PlacesSystem.macos,
      );
      const data = '/Users/a/Library/Application Support/Saqlume';
      expect(places.data, data);
      expect(places.socket, '$data/run/helper.sock');
      expect(places.mcpServer, '$data/bin/saqlume-mcp');
      expect(places.runBin, '$data/bin/saqlume-run');
      expect(places.helperLogs, '$data/logs');
      expect(places.windowLog, '/Users/a/Library/Logs/Saqlume');
      expect(places.crashReports, '/Users/a/Library/Logs/DiagnosticReports');
      expect(places.actions, '$data/actions');
      expect(places.world, '$data/world');
      expect(places.runs, '$data/runs');
      expect(places.captures, '$data/captures');
      expect(places.trackerPaste, '$data/tracker-paste');
      expect(places.shellRoot, data);
      expect(
        places.shownDataParent('/Users/a'),
        '~/Library/Application Support',
      );
      expect(
        places.versionsScript('/A/Saqlume.app/Contents/MacOS/saqlume'),
        '/A/Saqlume.app/Contents/Resources/agent-versions.sh',
      );
    },
  );

  test('Linux takes the folders the helper wrote into places.json', () {
    final places = Places.of(
      environment: {'HOME': '/home/a', 'XDG_DATA_HOME': '/data'},
      system: PlacesSystem.linux,
      placesJson: jsonEncode({
        'format': 1,
        'logs': '/state/saqlume',
        'socketFolder': '/run/user/1000/saqlume',
        'cache': '/cache/saqlume',
      }),
    );
    expect(places.data, '/data/saqlume');
    expect(places.socket, '/run/user/1000/saqlume/helper.sock');
    expect(places.helperLogs, '/state/saqlume');
    expect(places.mcpServer, '/data/saqlume/bin/saqlume-mcp');
    expect(places.helperProgram, '/data/saqlume/bin/saqlume-helper');
    expect(places.crashReports, isNull);
    expect(
      places.versionsScript('/opt/saqlume/saqlume'),
      '/opt/saqlume/data/agent-versions.sh',
    );
  });

  /// Review of task 456: a case writes `saqlume-run` under a home of its own,
  /// and through the link there the installed helper itself.
  test("another home than the user's own leaves their XDG folders alone", () {
    const environment = {
      'HOME': '/nowhere/a',
      'XDG_DATA_HOME': '/nowhere/data',
      'XDG_STATE_HOME': '/nowhere/state',
    };
    Places under(String home) => Places.forHome(
      home,
      environment: environment,
      system: PlacesSystem.linux,
    );

    final own = under('/nowhere/a');
    expect(own.runBin, '/nowhere/data/saqlume/bin/saqlume-run');
    expect(own.helperLogs, '/nowhere/state/saqlume');

    final other = under('/nowhere/case');
    expect(other.runBin, '/nowhere/case/.local/share/saqlume/bin/saqlume-run');
    expect(other.actions, '/nowhere/case/.local/share/saqlume/actions');
    expect(other.helperLogs, '/nowhere/case/.local/state/saqlume');
    expect(other.windowLog, '/nowhere/case/.local/state/saqlume/window');
  });

  test('Linux without places.json takes the XDG defaults the helper takes', () {
    final places = Places.of(
      environment: {'HOME': '/home/a', 'XDG_STATE_HOME': 'relative'},
      system: PlacesSystem.linux,
      placesJson: '',
      uid: 1000,
    );
    expect(places.data, '/home/a/.local/share/saqlume');
    expect(places.socket, '/run/user/1000/saqlume/helper.sock');
    expect(places.helperLogs, '/home/a/.local/state/saqlume');
    expect(places.windowLog, '/home/a/.local/state/saqlume/window');
    expect(places.shownDataParent('/home/a'), '~/.local/share');

    final runtime = Places.of(
      environment: {'HOME': '/home/a', 'XDG_RUNTIME_DIR': '/run/user/7'},
      system: PlacesSystem.linux,
      placesJson: '',
    );
    expect(runtime.socket, '/run/user/7/saqlume/helper.sock');
  });

  test('a places.json the helper did not write reads as none', () {
    for (final text in [
      'not json',
      '[]',
      jsonEncode({
        'format': 2,
        'logs': '/l',
        'socketFolder': '/s',
        'cache': '/c',
      }),
      jsonEncode({
        'format': 1,
        'logs': 'l',
        'socketFolder': '/s',
        'cache': '/c',
      }),
      jsonEncode({'format': 1, 'logs': '/l', 'socketFolder': '/s'}),
    ]) {
      final places = Places.of(
        environment: {'HOME': '/home/a', 'XDG_RUNTIME_DIR': '/run/user/7'},
        system: PlacesSystem.linux,
        placesJson: text,
      );
      expect(places.socket, '/run/user/7/saqlume/helper.sock', reason: text);
    }
  });

  test('Linux reads places.json from the data folder', () {
    final root = Directory.systemTemp.createTempSync('places');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory('${root.path}/saqlume').createSync();
    File('${root.path}/saqlume/places.json').writeAsStringSync(
      jsonEncode({
        'format': 1,
        'logs': '/state/saqlume',
        'socketFolder': '/sock/saqlume',
        'cache': '/cache/saqlume',
        'window': '/opt/saqlume/saqlume',
      }),
    );
    final places = Places.of(
      environment: {'HOME': '/home/a', 'XDG_DATA_HOME': root.path},
      system: PlacesSystem.linux,
    );
    expect(places.socket, '/sock/saqlume/helper.sock');
  });

  test(
    'a Linux bundle says its moment and version from beside the program',
    () {
      final root = Directory.systemTemp.createTempSync('bundle');
      addTearDown(() => root.deleteSync(recursive: true));
      final program = File('${root.path}/saqlume')..writeAsStringSync('elf');
      Directory('${root.path}/data/flutter_assets').createSync(recursive: true);
      final kernel = File('${root.path}/data/flutter_assets/kernel_blob.bin')
        ..writeAsStringSync('kernel');
      program.setLastModifiedSync(DateTime(2026, 12, 1));
      kernel.setLastModifiedSync(DateTime(2026, 12, 18));
      File('${root.path}/data/flutter_assets/version.json').writeAsStringSync(
        jsonEncode({'app_name': 'saqlume', 'version': '0.6.0'}),
      );

      expect(
        buildMoment(executablePath: program.path, system: PlacesSystem.linux),
        DateTime(2026, 12, 18),
      );
      expect(
        bundleVersion(executablePath: program.path, system: PlacesSystem.linux),
        '0.6.0',
      );
      expect(
        bundleVersion(executablePath: program.path, system: PlacesSystem.macos),
        isNull,
      );
    },
  );
}
