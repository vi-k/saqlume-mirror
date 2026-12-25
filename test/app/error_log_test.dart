import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/error_log.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_host.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';
import 'package:team_logger/team_logger_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const home = '/Users/ann';
  late Directory root;
  late ErrorLog journal;

  setUp(() {
    root = Directory.systemTemp.createTempSync('error-log-');
    journal = ErrorLog.open(
      directory: '${root.path}/logs',
      home: home,
      meta: {'version': '0.4.1'},
    );
  });

  tearDown(() async {
    await journal.close().onError((_, _) {});
    root.deleteSync(recursive: true);
  });

  /// Every line of every kept session, read back from the gzipped file the
  /// user would send.
  Future<List<Map<String, Object?>>> sent() async {
    final target = File('${root.path}/sent.jsonl.gz');
    await journal.saveTo(target);
    final text = utf8.decode(gzip.decode(target.readAsBytesSync()));
    return [
      for (final line in const LineSplitter().convert(text))
        if (line.isNotEmpty) jsonDecode(line) as Map<String, Object?>,
    ];
  }

  List<Map<String, Object?>> records(List<Map<String, Object?>> lines) => [
    for (final line in lines)
      if (!line.containsKey(':meta')) line,
  ];

  test(
    'a Flutter error goes in with its stack, the home folder as ~',
    () async {
      journal.recordFlutterError(
        FlutterErrorDetails(
          exception: const FileSystemException(
            'Cannot open file',
            '$home/.claude/projects/x.jsonl',
          ),
          stack: StackTrace.fromString(
            '#0 open (file://$home/development/a.dart:1:2)',
          ),
          library: 'widgets library',
          context: ErrorDescription('while building Console'),
        ),
      );
      final lines = await sent();
      expect(lines.first[':meta'], containsPair('version', '0.4.1'));
      final [record] = records(lines);
      final text = jsonEncode(record);
      expect(text, isNot(contains(home)));
      expect(text, contains('~/.claude/projects/x.jsonl'));
      expect(text, contains('file://~/development/a.dart:1:2'));
      expect(text, contains('widgets library'));
      expect(text, contains('while building Console'));
    },
  );

  test('the errors Flutter and Dart report reach the journal and then go '
      'where they went before', () async {
    final flutterBefore = FlutterError.onError;
    final dispatcher = PlatformDispatcher.instance;
    final uncaughtBefore = dispatcher.onError;
    addTearDown(() {
      FlutterError.onError = flutterBefore;
      dispatcher.onError = uncaughtBefore;
    });
    final presented = <FlutterErrorDetails>[];
    final handled = <Object>[];
    FlutterError.onError = presented.add;
    dispatcher.onError = (error, _) {
      handled.add(error);
      return true;
    };
    journal.catchErrors();
    final details = FlutterErrorDetails(exception: StateError('red'));
    FlutterError.reportError(details);
    expect(dispatcher.onError!(StateError('uncaught'), StackTrace.empty), true);
    expect(presented, [details]);
    expect(handled, hasLength(1));
    final text = jsonEncode(records(await sent()));
    expect(text, contains('Bad state: red'));
    expect(text, contains('Bad state: uncaught'));
  });

  test('the helper is written as it comes and goes, once per change', () async {
    final states = StreamController<HelperConnectionState>();
    final followed = journal.followHelper(
      states.stream,
      version: () => '0.4.1',
    );
    states
      ..add(HelperConnectionState.reconnecting)
      ..add(HelperConnectionState.reconnecting)
      ..add(HelperConnectionState.connected);
    await pumpEventQueue();
    await followed.cancel();
    await states.close();
    final messages = [
      for (final record in records(await sent())) record['message'],
    ];
    expect(messages, hasLength(2));
    expect(messages.first, contains('helper lost'));
    expect(messages.last, contains('helper connected'));
    expect(records(await sent()).last['data'], {'version': '0.4.1'});
  });

  test('the host saves the journal through its channel', () async {
    journal
      ..serve()
      ..log.i('started');
    final target = '${root.path}/asked.jsonl.gz';
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final reply = await messenger.handlePlatformMessage(
      ErrorLog.channel.name,
      ErrorLog.channel.codec.encodeMethodCall(
        MethodCall('saveLog', {'path': target}),
      ),
      null,
    );
    expect(ErrorLog.channel.codec.decodeEnvelope(reply!), isNull);
    final text = utf8.decode(gzip.decode(File(target).readAsBytesSync()));
    expect(text, contains('started'));
    addTearDown(() => ErrorLog.channel.setMethodCallHandler(null));
  });

  // Task 511: they stayed in the system's journal, and the file a user sent
  // said nothing of them.
  test("the host's own errors go in beside the window's", () async {
    journal.serve();
    addTearDown(() => ErrorLog.channel.setMethodCallHandler(null));
    Future<Object?> tell(Object? line) async {
      final reply = await TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            ErrorLog.channel.name,
            ErrorLog.channel.codec.encodeMethodCall(
              MethodCall('hostError', line),
            ),
            null,
          );
      return ErrorLog.channel.codec.decodeEnvelope(reply!);
    }

    expect(
      await tell({
        'message': 'The helper could not be registered.',
        'at': '2026-12-25T18:00:00Z',
        'category': 'native_control',
        'error': 'SMAppServiceErrorDomain 1',
      }),
      isTrue,
    );
    expect(await tell('no line'), isFalse);
    expect(await tell({'at': 'no message'}), isFalse);

    final [record] = records(await sent());
    expect(jsonEncode(record), contains('The helper could not be registered.'));
    expect(jsonEncode(record), contains('host'));
    expect(record['level'], LogLevels.error);
    expect(record['data'], {
      'at': '2026-12-25T18:00:00Z',
      'category': 'native_control',
      'error': 'SMAppServiceErrorDomain 1',
    });
  });

  group('the file the user sends', () {
    late ErrorLog full;
    late Directory helperLogs;
    late Directory crashes;
    final now = DateTime(2026, 11, 16, 12);

    setUp(() {
      helperLogs = Directory('${root.path}/helper')..createSync();
      crashes = Directory('${root.path}/crashes')..createSync();
      full = ErrorLog.open(
        directory: '${root.path}/full',
        home: home,
        helperLogs: () => helperLogs.path,
        crashReports: crashes.path,
        clock: () => now,
      );
    });

    tearDown(() => full.close().onError((_, _) {}));

    Future<List<Map<String, Object?>>> sentFull() async {
      final target = File('${root.path}/full.jsonl.gz');
      await full.saveTo(target);
      final text = utf8.decode(gzip.decode(target.readAsBytesSync()));
      return [
        for (final line in const LineSplitter().convert(text))
          if (line.isNotEmpty) jsonDecode(line) as Map<String, Object?>,
      ];
    }

    /// Task 456: known only once the service was asked, after the journal
    /// was opened, and with the helper answering or not.
    test('takes the helper\'s journal from where its service names it', () async {
      final linux = NativeControl.linux = LinuxHost(
        places: Places.forHome(root.path),
        environment: {'HOME': root.path},
        memory: WindowMemoryFile('${root.path}/window.json'),
      );
      addTearDown(() => NativeControl.linux = null);
      final journal = ErrorLog.open(
        directory: '${root.path}/theirs',
        home: home,
        helperLogs: () => helperLogPath(root.path),
      );
      addTearDown(() => journal.close().onError((_, _) {}));
      linux.helperFolders = HelperFolders(
        data: '${root.path}/alt/saqlume',
        logs: helperLogs.path,
      );
      File('${helperLogs.path}/saqlume.log').writeAsStringSync(
        '${jsonEncode({'timestamp': '2026-12-23', 'level': 'error', 'event': 'theirs', 'component': 'ipc'})}\n',
      );
      final target = File('${root.path}/theirs.jsonl.gz');
      await journal.saveTo(target);
      expect(
        utf8.decode(gzip.decode(target.readAsBytesSync())),
        contains('"event":"theirs"'),
      );
    });

    test(
      'carries the helper\'s journal, oldest first, after the window\'s',
      () async {
        String line(String event, String at) => jsonEncode({
          'timestamp': at,
          'level': 'error',
          'event': event,
          'component': 'ipc',
        });
        File('${helperLogs.path}/saqlume.log.2')
            .writeAsStringSync('${line('first', '2026-11-14')}\n');
        File('${helperLogs.path}/saqlume.log.1')
            .writeAsStringSync('${line('second', '2026-11-15')}\n');
        File('${helperLogs.path}/saqlume.log')
            .writeAsStringSync('${line('third', '2026-11-16')}\nnot json\n');
        full.log.i('started');

        final lines = await sentFull();
        final helper = [
          for (final line in lines)
            if (line['source'] == 'helper') line['event'],
        ];
        expect(helper, ['first', 'second', 'third']);
        final window = lines.indexWhere((line) => line['message'] == 'started');
        final first = lines.indexWhere((line) => line['source'] == 'helper');
        expect(window, lessThan(first));
      },
    );

    test('a helper line keeps numbers and its own words, not the user\'s', () async {
      File('${helperLogs.path}/saqlume.log').writeAsStringSync(
        '${jsonEncode({'timestamp': '2026-11-16T10:00:00Z', 'level': 'error', 'event': 'runtime.operation.failed', 'operation': 'take_device', 'reason': 'no_such_device', 'duration_ms': 12, 'answered': false, 'cwd_basename': 'secret-project', 'title': 'fix the login', 'status': '$home/x'})}\n',
      );

      final [line] = [
        for (final line in await sentFull())
          if (line['source'] == 'helper') line,
      ];
      expect(line, {
        'source': 'helper',
        'timestamp': '2026-11-16T10:00:00Z',
        'level': 'error',
        'event': 'runtime.operation.failed',
        'operation': 'take_device',
        'reason': 'no_such_device',
        'duration_ms': 12,
        'answered': false,
      });
    });

    test('carries the week\'s crash reports of saqlume\'s programs, '
        'the home folder as ~', () async {
      File report(String name, DateTime modified, String text) =>
          File('${crashes.path}/$name')
            ..writeAsStringSync(text)
            ..setLastModifiedSync(modified);
      report(
        'SaqlumeHelper-2026-11-15-101010.ips',
        now.subtract(const Duration(days: 1)),
        '{"procPath":"$home/Applications/saqlume.app"}',
      );
      report(
        'saqlume-2026-11-16-090000.ips',
        now.subtract(const Duration(hours: 3)),
        'app crashed',
      );
      report(
        'saqlume-2026-11-01-090000.ips',
        now.subtract(const Duration(days: 15)),
        'too old',
      );
      report(
        'Safari-2026-11-16-090000.ips',
        now.subtract(const Duration(hours: 1)),
        'not ours',
      );

      final crashLines = [
        for (final line in await sentFull())
          if (line['source'] == 'crash') line,
      ];
      expect(
        [for (final line in crashLines) line['name']],
        [
          'saqlume-2026-11-16-090000.ips',
          'SaqlumeHelper-2026-11-15-101010.ips',
        ],
      );
      expect(
        crashLines.last['text'],
        '{"procPath":"~/Applications/saqlume.app"}',
      );
    });

    test('folders that are not there add nothing', () async {
      helperLogs.deleteSync(recursive: true);
      crashes.deleteSync(recursive: true);
      full.log.i('started');
      final lines = await sentFull();
      expect(lines.where((line) => line.containsKey('source')), isEmpty);
      expect(lines.any((line) => line['message'] == 'started'), isTrue);
    });
  });

  group('privateTo', () {
    final private = privateTo(home);
    Log written(Object message, {Object? data, Object? error}) {
      Log? caught;
      Logger('t')
        ..level = LogLevels.all
        ..publisher = _Caught((log) => caught = log)
        ..transformer = private
        ..i(message, data: data, error: error);
      return caught!;
    }

    test('the home folder reads ~, a neighbour of the same start does not', () {
      expect(written('$home/a and $home').message, '~/a and ~');
      expect(written('/Users/annie/a').message, '/Users/annie/a');
      expect(written('$home.backup').message, '$home.backup');
    });

    test('the words of the data and the error are made private too', () {
      final log = written(
        'x',
        data: {
          'place': '$home/b',
          'places': ['$home/c'],
        },
        error: '$home/d',
      );
      expect(log.data, {
        'place': '~/b',
        'places': ['~/c'],
      });
      expect(log.error, '~/d');
    });

    test('a long message is cut', () {
      final message = written('x' * (ErrorLog.longest + 10)).message;
      expect(message, hasLength(ErrorLog.longest + 1));
      expect(message, endsWith('…'));
    });

    test('a journal with no home leaves the words as they are', () {
      Log? caught;
      Logger('t')
        ..level = LogLevels.all
        ..publisher = _Caught((log) => caught = log)
        ..transformer = privateTo('')
        ..i('/Users/ann/a');
      expect(caught!.message, '/Users/ann/a');
    });
  });
}

final class _Caught implements CustomLogPublisher<Log> {
  _Caught(this.caught);

  final void Function(Log log) caught;

  @override
  void publish(Log log) => caught(log);
}
