import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/error_log.dart';

void main() {
  final now = DateTime.utc(2026, 12, 15, 13, 5, 9, 123);

  group('the journal', () {
    late List<String> lines;
    late ActionLog log;

    setUp(() {
      lines = [];
      log = ActionLog(clock: () => now)..writeTo(lines.add);
    });

    Map<String, Object?> only() =>
        jsonDecode(lines.single) as Map<String, Object?>;

    test('a line says when, what and its fields, in that order', () async {
      log.record('pressed', {'place': 'strip', 'count': 2, 'late': false});
      await log.flush();
      expect(
        lines.single,
        '{"timestamp":"2026-12-15T13:05:09.123Z","event":"pressed",'
        '"place":"strip","count":2,"late":false}',
      );
    });

    test('a text of many lines stays one line of the file', () async {
      log.record('pressed', {'text': 'first\nsecond\r\n«третья» 🙂'});
      await log.flush();
      expect(lines.single, isNot(contains('\n')));
      expect(only()['text'], 'first\nsecond\r\n«третья» 🙂');
    });

    test('a very long text is cut, never through a character', () async {
      // The pair of 🙂 stands across the cut.
      final long = '${'a' * (ActionLog.longest - 1)}🙂${'b' * 100}';
      log.record('pressed', {'text': long});
      await log.flush();
      expect(only()['text'], '${'a' * (ActionLog.longest - 1)}…');
    });

    test('what is no word, whole number or yes and no is left out, and '
        'breaks nothing', () async {
      log.record('pressed', {
        'nothing': null,
        'share': double.nan,
        'moment': now,
        'place': 'strip',
      });
      await log.flush();
      expect(only().keys, ['timestamp', 'event', 'place']);
    });

    test('turned off, nothing is taken; what was pressed before is written, '
        'and turned on again it goes on', () async {
      final gate = Completer<void>();
      log
        ..writeTo((line) async {
          await gate.future;
          lines.add(line);
        })
        ..record('first', const {})
        ..record('second', const {})
        ..enabled = false
        ..record('unseen', const {})
        ..enabled = true
        ..record('third', const {});
      gate.complete();
      await log.flush();
      expect(
        [for (final line in lines) (jsonDecode(line) as Map)['event']],
        ['first', 'second', 'third'],
      );
    });

    test('the lines go one at a time, in the order of the presses', () async {
      var writing = 0;
      var delay = 8;
      log.writeTo((line) async {
        expect(++writing, 1);
        // The first is the slowest.
        await Future<void>.delayed(Duration(milliseconds: delay ~/= 2));
        lines.add(line);
        writing--;
      });
      for (var index = 0; index < 5; index++) {
        log.record('pressed', {'index': index});
      }
      await log.flush();
      expect(
        [for (final line in lines) (jsonDecode(line) as Map)['index']],
        [0, 1, 2, 3, 4],
      );
    });

    test('a line that cannot be written is dropped, the next ones go, and '
        'the failure is told once until a line is written', () async {
      final told = <Object>[];
      var broken = true;
      log.writeTo((line) {
        if (broken) throw const FileSystemException('disk full');
        lines.add(line);
      }, onFailure: told.add);
      log
        ..record('a', const {})
        ..record('b', const {});
      await log.flush();
      expect(lines, isEmpty);
      expect(told, hasLength(1));

      broken = false;
      log.record('c', const {});
      await log.flush();
      expect(only()['event'], 'c');

      broken = true;
      log.record('d', const {});
      await log.flush();
      expect(told, hasLength(2));
    });

    test('with nowhere to write it takes nothing', () async {
      final silent = ActionLog(clock: () => now)..record('a', const {});
      await silent.flush();
      silent.writeTo(lines.add);
      await silent.flush();
      expect(lines, isEmpty);
    });

    test('stopped, it writes what it has and nothing more', () async {
      log.record('a', const {});
      await log.stop();
      log.record('b', const {});
      await log.flush();
      expect(only()['event'], 'a');
    });
  });

  group('on the disk', () {
    late Directory root;
    late String folder;

    setUp(() {
      root = Directory.systemTemp.createTempSync('action-log-');
      folder = '${root.path}/Saqlume/actions';
    });

    tearDown(() {
      // A case may have shut the folder.
      Process.runSync('/bin/chmod', ['-R', 'u+rwx', root.path]);
      root.deleteSync(recursive: true);
    });

    File file([int? older]) =>
        File('$folder/actions.jsonl${older == null ? '' : '.$older'}');
    String mode(FileSystemEntity entity) =>
        (entity.statSync().mode & 0x1FF).toRadixString(8);

    test('a line is on the disk once it is written, the folder made and '
        "the owner's alone", () async {
      await ActionLogFiles(folder).append('{"a":1}');
      expect(file().readAsStringSync(), '{"a":1}\n');
      expect(mode(Directory(folder)), '700');
      expect(mode(file()), '600');
    });

    test('another launch goes on with the same file', () async {
      await ActionLogFiles(folder).append('{"a":1}');
      await ActionLogFiles(folder).append('{"a":2}');
      expect(file().readAsStringSync(), '{"a":1}\n{"a":2}\n');
    });

    test('a folder erased while the app runs is made again', () async {
      final files = ActionLogFiles(folder);
      await files.append('{"a":1}');
      Directory(folder).deleteSync(recursive: true);
      await files.append('{"a":2}');
      expect(file().readAsStringSync(), '{"a":2}\n');
      expect(mode(file()), '600');
    });

    test('a line cut short by the end of the app is left alone, the next '
        'one on a line of its own', () async {
      final files = ActionLogFiles(folder);
      await files.append('{"a":1}');
      file().writeAsStringSync('{"a":', mode: FileMode.append);
      await files.append('{"a":2}');
      expect(file().readAsLinesSync(), ['{"a":1}', '{"a":', '{"a":2}']);
    });

    test('a file filled to the brim keeps its last line, and the next one '
        'starts another', () async {
      // Two lines of 10 bytes fill a file of 20.
      final files = ActionLogFiles(folder, longestFile: 20, olderFiles: 2);
      for (final line in ['{"abc":1}', '{"abc":2}', '{"abc":3}']) {
        await files.append(line);
      }
      expect(file(1).readAsStringSync(), '{"abc":1}\n{"abc":2}\n');
      expect(file().readAsStringSync(), '{"abc":3}\n');
      expect(mode(file()), '600');
      expect(mode(file(1)), '600');
    });

    test('five files at most, the oldest lines go', () async {
      final files = ActionLogFiles(folder, longestFile: 20);
      for (var index = 10; index < 30; index++) {
        await files.append('{"abc":$index}'); // 11 bytes: one a file.
      }
      final names = [
        for (final entry in Directory(folder).listSync())
          if (entry.path.contains('.jsonl')) entry.uri.pathSegments.last,
      ]..sort();
      expect(names, [
        'actions.jsonl',
        for (var older = 1; older <= 4; older++) 'actions.jsonl.$older',
      ]);
      expect(file().readAsStringSync(), '{"abc":29}\n');
      expect(file(4).readAsStringSync(), '{"abc":25}\n');
    });

    test('a file of the journal holds 1 MB, so five hold 5', () {
      final files = ActionLogFiles(folder);
      expect(files.longestFile * (files.olderFiles + 1), 5 * 1024 * 1024);
      // The longest a text takes, each character six bytes of JSON.
      expect(ActionLog.longest * 6, lessThan(files.longestFile));
    });

    test('a folder that takes no file drops the line and says why; given '
        'back, the journal goes on', () async {
      final told = <Object>[];
      final log = ActionLog(clock: () => now)
        ..writeTo(ActionLogFiles(folder).append, onFailure: told.add);
      // A file stands where the folder should.
      Directory('${root.path}/Saqlume').createSync();
      File(folder).writeAsStringSync('in the way');
      log.record('a', const {});
      await log.flush();
      expect(told, hasLength(1));

      File(folder).deleteSync();
      log.record('b', const {});
      await log.flush();
      expect(file().readAsLinesSync().single, contains('"b"'));
    });

    test('two copies of the app write whole lines, none lost, over the '
        'turn of a file too', () async {
      final dart = _dart();
      // 200 lines of about 75 bytes each: three files of 8 KB or so.
      final writers = [
        for (final word in ['one', 'two'])
          Process.run(dart, [
            'test/support/action_log_writer.dart',
            folder,
            word,
            '100',
            '8192',
          ]),
      ];
      for (final done in await Future.wait(writers)) {
        expect(done.exitCode, 0, reason: '${done.stderr}');
      }
      final seen = <String, List<int>>{};
      for (final older in [4, 3, 2, 1, null]) {
        final each = file(older);
        if (!each.existsSync()) continue;
        expect(each.lengthSync(), lessThanOrEqualTo(8192));
        for (final line in each.readAsLinesSync()) {
          final record = jsonDecode(line) as Map<String, Object?>;
          (seen[record['word']! as String] ??= []).add(record['index']! as int);
        }
      }
      final all = [for (var index = 0; index < 100; index++) index];
      expect(seen, {'one': all, 'two': all});
      expect(file(1).existsSync(), isTrue, reason: 'a file was turned');
    });

    /// The file «Help → Save Log…» makes of the journals under [root], a
    /// line each, with [actions] for the folder of the actions.
    Future<List<Map<String, Object?>>> sent({String? actions}) async {
      final home = root.path;
      final journal = ErrorLog.open(
        directory: errorLogPath(home),
        home: home,
        helperLogs: () => helperLogPath(home),
        actionLogs: actions ?? actionLogPath(home),
        crashReports: crashReportPath(home),
      );
      journal.log.i('started');
      final target = File('$home/sent.jsonl.gz');
      await journal.saveTo(target);
      await journal.close();
      return [
        for (final line in const LineSplitter().convert(
          utf8.decode(gzip.decode(target.readAsBytesSync())),
        ))
          jsonDecode(line) as Map<String, Object?>,
      ];
    }

    Iterable<Map<String, Object?>> actionsOf(
      List<Map<String, Object?>> lines,
    ) => lines.where((line) => line['source'] == 'actions');

    // «Берёт действия в архив без текстов подсказок и имён сессий» (the
    // requirements of task 356).
    test('«Save Log…» takes the actions, the oldest first, with neither the '
        'words nor the names', () async {
      final folder = actionLogPath(root.path);
      final log = ActionLog()
        ..writeTo(ActionLogFiles(folder, longestFile: 300).append);
      for (var item = 1; item <= 4; item++) {
        log.acted(Act(OwnerAction.itemOpen, item: item));
        log.record('suggestion_pressed', {
          'place': 'strip',
          'session_name': 'secret name',
          'text': 'secret words $item',
        });
      }
      await log.flush();
      expect(File('$folder/actions.jsonl.1').existsSync(), isTrue);

      final lines = await sent();
      expect(jsonEncode(lines), isNot(contains('secret')));
      expect(
        [for (final line in actionsOf(lines)) (line['event'], line['item'])],
        [
          for (var item = 1; item <= 4; item++) ...[
            ('item_open', item),
            ('suggestion_pressed', null),
          ],
        ],
      );
      expect(actionsOf(lines).last.keys, [
        'source',
        'timestamp',
        'event',
        'place',
      ]);
    });

    test('«Save Log…» waits for the press still being written', () async {
      final folder = actionLogPath(root.path);
      addTearDown(() => actionLog.writeTo(null));
      actionLog
        ..writeTo(ActionLogFiles(folder).append)
        ..acted(const Act(OwnerAction.menuPress, what: ActOf.agentVersions));
      expect(actionsOf(await sent()).single['what'], 'agent_versions');
    });

    test('with no actions, or a folder that cannot be read, «Save Log…» is '
        'as it was', () async {
      final none = await sent();
      expect(none, isNotEmpty);
      expect(actionsOf(none), isEmpty);
      final folder = Directory(actionLogPath(root.path))
        ..createSync(recursive: true);
      expect(await sent(), hasLength(greaterThan(none.length)));
      // A folder where the file should be, and a line cut through a letter.
      Directory('${folder.path}/actions.jsonl.1').createSync();
      File('${folder.path}/actions.jsonl').writeAsBytesSync([
        ...utf8.encode(
          '{"timestamp":"2026-12-15T13:05:09.123Z","event":"quit"}\n',
        ),
        ...utf8.encode('{"text":"п').take(10),
      ]);
      expect(actionsOf(await sent()).single['event'], 'quit');
    });
  });
}

/// Flutter's own `dart`, beside the tester this runs in.
String _dart() {
  var folder = File(Platform.resolvedExecutable).parent;
  while (folder.uri.pathSegments.lastWhere((name) => name.isNotEmpty) !=
      'cache') {
    folder = folder.parent;
  }
  return '${folder.path}/dart-sdk/bin/dart';
}
