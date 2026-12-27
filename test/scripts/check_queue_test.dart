@Tags(['macos'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `take_check_slot` of `scripts/check_queue.sh` takes the run's place
/// through the load desk of Saqlume's helper when its wrapper is there, and
/// through the file queue's perl holder when it is not, or when the wrapper
/// says the run is none of the desk's (task 148). These cases stand a
/// made-up `saqlume-run` where SAQLUME_RUN_BIN points: a holder that writes
/// its waiting lines and its answer as FAKE_ANSWER says, and writes down
/// how it was started. The file queue is a folder of the case's own; one
/// case asks the real wrapper, built, with no helper to ask.
void main() {
  final script = File('scripts/check_queue.sh').absolute.path;
  final realRun = File('native/.build/debug/saqlume-run').absolute.path;
  late Directory root;
  late String queue;
  late String fake;
  late String said;
  late String log;
  late String places;
  late int cpus;
  late int memoryMB;

  // The holder: place, outside or none (it ends with no answer). A place
  // is held until USR1, or until its owner is gone; INT, TERM and HUP pass.
  const fakeSource = r'''#!/bin/bash
trap '' INT TERM HUP
if [[ "$1" == --places ]]; then
  # One older than the question knows no such option.
  [[ -s "$PLACES" ]] || { echo "unknown option --places" >&2; exit 2; }
  cat "$PLACES"
  exit 0
fi
if [[ "$1" == --memory-share ]]; then
  [[ -n "$MEMORY_SHARE" ]] || { echo "unknown option --memory-share" >&2; exit 2; }
  echo "$MEMORY_SHARE"
  exit 0
fi
log=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --owner) owner="$2"; shift ;;
    --ready) ready="$2"; shift ;;
    --notes) notes="$2"; shift ;;
    --log) log="$2"; shift ;;
    --label) label="$2"; shift ;;
    --command) command="$2"; shift ;;
  esac
  shift
done
printf 'pid %s\nparent %s\nowner %s\nlog %s\nlabel %s\ncommand %s\n' \
  "$$" "$PPID" "$owner" "$log" "$label" "$command" >"$SAID"
[[ -n "$PLACES_LATER" ]] && echo "$PLACES_LATER" >"$PLACES"
echo "saqlume-run: waiting for a place: taken by A" >>"$notes"
sleep 0.3
echo "saqlume-run: still waiting, 1 min so far" >>"$notes"
answer() { printf "$1" >"$ready.tmp"; mv "$ready.tmp" "$ready"; }
case "$FAKE_ANSWER" in
  place)
    trap 'echo released >>"$SAID"; exit 0' USR1
    answer '2\ntoken-1\n3\n4096\n'
    while kill -0 "$owner" 2>/dev/null; do sleep 0.1; done ;;
  outside) answer 'outside not_own\n' ;;
  none) exit 3 ;;
esac
''';

  // A run as check.sh takes it up: its place, what it was told, and what is
  // left once it lets the place go.
  const run =
      r'source "$1"; take_check_slot "the label" "$2" "the command"; '
      r'echo "slot=${CHECK_SLOT} cpus=${CHECK_SLOT_CPUS} '
      r'memory=${CHECK_SLOT_MEMORY_MB} place=${SAQLUME_RUN_PLACE:-} owner=$$"; '
      r'holder="${CHECK_SLOT_HOLDER}"; release_check_slot; '
      r'echo "after place=${SAQLUME_RUN_PLACE:-}"; '
      r'if [[ -n "${holder}" ]] && kill -0 "${holder}" 2>/dev/null; '
      r'then echo "holder alive"; else echo "holder gone"; fi';

  setUpAll(() async {
    final cores = await Process.run('sysctl', ['-n', 'hw.ncpu']);
    final memory = await Process.run('sysctl', ['-n', 'hw.memsize']);
    final perPlace = int.parse((cores.stdout as String).trim()) ~/ 2;
    cpus = perPlace < 1 ? 1 : perPlace;
    memoryMB = int.parse((memory.stdout as String).trim()) ~/ 2 ~/ 2 ~/ 1048576;
  });

  setUp(() async {
    root = Directory.systemTemp.createTempSync('check-queue-');
    addTearDown(() => root.deleteSync(recursive: true));
    queue = '${root.path}/queue';
    said = '${root.path}/said';
    log = '${root.path}/log';
    places = '${root.path}/places';
    fake = '${root.path}/saqlume-run';
    File(fake).writeAsStringSync(fakeSource);
    await Process.run('chmod', ['+x', fake]);
  });

  Map<String, String> environment(Map<String, String> more) => {
    'CHECK_QUEUE_DIR': queue,
    // The desk's folder is the case's, so its wrapper is asked.
    'SAQLUME_LOAD_PLACES_DIR': queue,
    'SAQLUME_RUN_BIN': fake,
    'CHECK_SLOTS': '',
    'SAQLUME_RUN_STATE': '',
    'SAQLUME_RUN_PLACE': '',
    'SAQLUME_RUN_CPUS': '',
    'SAQLUME_RUN_MEMORY_MB': '',
    'SAID': said,
    'PLACES': places,
    'PLACES_LATER': '',
    'MEMORY_SHARE': '',
    ...more,
  };

  Future<String> take(
    Map<String, String> more, {
    List<String> before = const [],
    void Function(String said)? heard,
  }) async {
    final process = await Process.start(
      before.isEmpty ? '/bin/bash' : before.first,
      [
        ...before.skip(1),
        if (before.isNotEmpty) '/bin/bash',
        '-c',
        run,
        'check.sh',
        script,
        log,
      ],
      environment: environment(more),
    );
    addTearDown(process.kill);
    final said = StringBuffer();
    final (_, errors, code) = await (
      process.stdout.transform(utf8.decoder).forEach((part) {
        said.write(part);
        heard?.call('$said');
      }),
      process.stderr.transform(utf8.decoder).join(),
      process.exitCode,
    ).wait.timeout(const Duration(seconds: 60));
    expect(code, 0, reason: '$said$errors');

    return '$said';
  }

  Map<String, String> holder() => {
    for (final line in File(said).readAsLinesSync())
      if (line.indexOf(' ') case final space when space > 0)
        line.substring(0, space): line.substring(space + 1),
  };

  void tookTheFileQueue(String output) {
    expect(output, contains('check slot 1 of 2 taken after '));
    expect(output, contains('slot=1 cpus=$cpus memory=$memoryMB place= '));
    expect(output, contains('holder gone'));
    expect(File('$queue/1').readAsStringSync(), 'the label\n');
  }

  test('a place of the desk: its share and token, let go on USR1', () async {
    final output = await take({'FAKE_ANSWER': 'place'});
    // The waiting lines as the holder wrote them, then the place.
    final waiting = output.indexOf(
      'saqlume-run: waiting for a place: taken by A\n',
    );
    final still = output.indexOf('saqlume-run: still waiting, 1 min so far\n');
    final taken = output.indexOf(
      RegExp(
        r'check slot 2 taken through the load desk after 0m0\ds, '
        r'share: 3 cpus, 4096 MB',
      ),
    );
    expect([waiting, still, taken], everyElement(greaterThanOrEqualTo(0)));
    expect(waiting < still && still < taken, isTrue, reason: output);
    expect(output, contains('slot=2 cpus=3 memory=4096 place=token-1 '));
    // The holder was the run's child, which a holder's owner must be.
    final owner = RegExp(r'owner=(\d+)').firstMatch(output)![1];
    final started = holder();
    expect(started['parent'], owner);
    expect(started['owner'], owner);
    expect(started['log'], log);
    expect(started['label'], 'the label');
    expect(started['command'], 'the command');
    // Let go on USR1, and the place no longer exported.
    expect(File(said).readAsLinesSync().last, 'released');
    expect(output, contains('holder gone'));
    expect(output, contains('after place=\n'));
    final logged = File(log).readAsStringSync();
    expect(logged, contains('saqlume-run: still waiting, 1 min so far\n'));
    expect(logged, contains('check slot 2 taken through the load desk'));
    // Nothing of the holder's left in the queue's folder, and no file locked.
    expect(Directory(queue).listSync(), isEmpty);
  });

  test('outside the desk: the file queue', () async {
    final output = await take({'FAKE_ANSWER': 'outside'});
    expect(
      output,
      contains('not through the load desk (outside not_own): file queue\n'),
    );
    tookTheFileQueue(output);
  });

  test('a holder that ends with no answer: the file queue', () async {
    final output = await take({'FAKE_ANSWER': 'none'});
    expect(output, contains('saqlume-run: still waiting, 1 min so far\n'));
    expect(
      output,
      contains(
        'not through the load desk (saqlume-run ended with code 3 '
        'and no answer): file queue\n',
      ),
    );
    tookTheFileQueue(output);
  });

  // The files of runs that go now, as another holder's; closed at the end.
  Future<Process> holding(List<int> files) async {
    Directory(queue).createSync(recursive: true);
    final process = await Process.start('perl', [
      '-e',
      r'use Fcntl qw(:flock O_RDWR O_CREAT); $| = 1; my @held; '
          r'for (@ARGV[1..$#ARGV]) { sysopen(my $f, "$ARGV[0]/$_", '
          r'O_RDWR | O_CREAT) or die; flock($f, LOCK_EX | LOCK_NB) or die; '
          r'syswrite($f, "run $_\n"); push @held, $f } '
          r'print "held\n"; <STDIN>;',
      queue,
      for (final file in files) '$file',
    ]);
    addTearDown(process.kill);
    await process.stdout.first;

    return process;
  }

  test('the places are as many as the setting says', () async {
    File(places).writeAsStringSync('4\n');
    await holding([1, 2]);
    final output = await take({'FAKE_ANSWER': 'outside'});
    expect(output, contains('check slot 3 of 4 taken after '));
    final share = cpus * 2 ~/ 4 < 1 ? 1 : cpus * 2 ~/ 4;
    expect(output, contains('slot=3 cpus=$share memory=${memoryMB ~/ 2} '));
  });

  test('the part of the memory is the one the owner set', () async {
    // Of the desk's queue only: a check of another one asks nobody.
    final said = await take({'FAKE_ANSWER': 'outside', 'MEMORY_SHARE': '75'});
    final memory = RegExp(r'memory=(\d+) ').firstMatch(said)![1]!;
    expect(int.parse(memory), closeTo(memoryMB * 1.5, 2));
    for (final odd in ['', '0', '100', 'half']) {
      final output = await take({
        'FAKE_ANSWER': 'outside',
        'MEMORY_SHARE': odd,
      });
      final memory = RegExp(r'memory=(\d+) ').firstMatch(output)![1]!;
      expect(int.parse(memory), closeTo(memoryMB, 1), reason: '"$odd"');
    }
  });

  test('fewer places while the desk was asked: the new number', () async {
    File(places).writeAsStringSync('3\n');
    final other = await holding([1]);
    const waits = 'waiting for a check slot: all 1 are taken by\n  run 1\n';
    // Let go once the run says it waits, not after a time: on a busy Mac it
    // came to the queue later than that and found the place free.
    final output = await take(
      {'FAKE_ANSWER': 'none', 'PLACES_LATER': '1'},
      heard: (said) {
        if (said.contains(waits)) other.kill();
      },
    );
    expect(output, contains(waits));
    expect(output, contains('check slot 1 of 1 taken after '));
  });

  test('CHECK_SLOTS outranks the setting', () async {
    File(places).writeAsStringSync('4\n');
    final output = await take({'FAKE_ANSWER': 'outside', 'CHECK_SLOTS': '3'});
    expect(output, contains('check slot 1 of 3 taken after '));
  });

  test('a run past the last place counts, and a change is heard', () async {
    // Two places since a moment ago, and runs in files 2 and 3: file 1 is
    // free, a place is not.
    File(places).writeAsStringSync('2\n');
    await holding([2, 3]);
    const waits =
        'waiting for a check slot: all 2 are taken by\n  run 2\n  run 3\n';
    // The number changes once the run says it waits, not after a time: on a
    // busy Mac it came to the queue later than that and never waited.
    final output = await take(
      {'FAKE_ANSWER': 'outside'},
      heard: (said) {
        if (said.contains(waits)) File(places).writeAsStringSync('3\n');
      },
    );
    expect(output, contains(waits));
    expect(output, contains('check slot 1 of 3 taken after '));
    expect(
      Directory(queue).listSync().map((file) => file.uri.pathSegments.last),
      unorderedEquals(['1', '2', '3']),
    );
  });

  test('inside a place: none taken, the place\'s share', () async {
    final output = await take({
      'FAKE_ANSWER': 'place',
      'SAQLUME_RUN_PLACE': 'outer',
      'SAQLUME_RUN_CPUS': '5',
      'SAQLUME_RUN_MEMORY_MB': '1234',
    });
    expect(
      output,
      contains(
        'inside a place of the load desk: no check slot of its own, '
        'share: 5 cpus, 1234 MB\n',
      ),
    );
    expect(output, contains('slot= cpus=5 memory=1234 place=outer '));
    // Still the outer run's, which let nothing go.
    expect(output, contains('after place=outer\n'));
    expect(File(said).existsSync(), isFalse);
    expect(Directory(queue).existsSync(), isFalse);
  });

  test('no wrapper: the file queue', () async {
    final output = await take({
      'FAKE_ANSWER': 'place',
      'SAQLUME_RUN_BIN': '${root.path}/no-such-run',
    });
    expect(output, isNot(contains('load desk')));
    tookTheFileQueue(output);
    expect(File(said).existsSync(), isFalse);
  });

  test('the wrapper the helper publishes is asked by default', () async {
    final published = File(
      '${root.path}/home/Library/Application Support/Saqlume/bin/saqlume-run',
    )..createSync(recursive: true);
    File(fake).copySync(published.path);
    await Process.run('chmod', ['+x', published.path]);
    final output = await take(
      {'FAKE_ANSWER': 'place', 'HOME': '${root.path}/home'},
      before: ['env', '-u', 'SAQLUME_RUN_BIN'],
    );
    expect(output, contains('slot=2 cpus=3 memory=4096 place=token-1 '));
  });

  // On Linux the helper publishes it under XDG_DATA_HOME (task 110); a
  // `uname` that says Linux stands in for the system.
  for (final xdg in [true, false]) {
    test('on Linux the wrapper is under '
        '${xdg ? 'XDG_DATA_HOME' : '~/.local/share'}', () async {
      final system = Directory('${root.path}/linux-bin')..createSync();
      final uname = File('${system.path}/uname')
        ..writeAsStringSync('#!/bin/sh\necho Linux\n');
      await Process.run('chmod', ['+x', uname.path]);
      final data = xdg
          ? '${root.path}/share'
          : '${root.path}/home/.local/share';
      final published = File('$data/saqlume/bin/saqlume-run')
        ..createSync(recursive: true);
      File(fake).copySync(published.path);
      await Process.run('chmod', ['+x', published.path]);
      final output = await take(
        {
          'FAKE_ANSWER': 'place',
          'HOME': '${root.path}/home',
          if (xdg) 'XDG_DATA_HOME': data else 'XDG_DATA_HOME': 'relative/x',
          'PATH': '${system.path}:${Platform.environment['PATH']}',
        },
        before: ['env', '-u', 'SAQLUME_RUN_BIN'],
      );
      expect(output, contains('slot=2 cpus=3 memory=4096 place=token-1 '));
    });
  }

  test('a queue in a folder of its own is none of the desk\'s', () async {
    final output = await take({
      'FAKE_ANSWER': 'place',
      'SAQLUME_LOAD_PLACES_DIR': '${root.path}/desk',
    });
    expect(output, isNot(contains('load desk')));
    tookTheFileQueue(output);
    expect(File(said).existsSync(), isFalse);
  });

  test('the real wrapper with no helper: the file queue', () async {
    if (!File(realRun).existsSync()) {
      markTestSkipped(
        'needs $realRun: cd native && swift build --product saqlume-run',
      );

      return;
    }
    final output = await take({
      'SAQLUME_RUN_BIN': realRun,
      // No socket there: no helper to ask.
      'CFFIXED_USER_HOME': '${root.path}/home',
      // Under check.sh the binary is the one swift test built with coverage,
      // which would leave default.profraw in the copy's root.
      'LLVM_PROFILE_FILE': '${root.path}/saqlume-run-%p.profraw',
    });
    expect(
      output,
      matches(RegExp(r'not through the load desk \(unqueued .+\): file queue')),
    );
    tookTheFileQueue(output);
  });
}
