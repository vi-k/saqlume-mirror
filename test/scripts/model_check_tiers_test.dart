@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/model_check_toy.dart';

/// The tracker's mutants on real TLC, the two tiers of worlds and the check
/// queue a run of `tool/tla/model_check.sh` stands in. The toy model is
/// `test/support/model_check_toy.dart`.
void main() {
  setUpToyModel();

  test(
    'the tracker\'s mutants run at once, TLC with its heap',
    () async {
      // Real TLC on two quick mutants of the real model, in a repository of
      // their own; only where Java and TLC's jar are.
      final tool = Directory('tool').absolute.path;
      final jar = File('$tool/lease_model/build/tla2tools.jar');
      final java = (await Process.run('which', [
        'java',
      ])).stdout.toString().trim();
      if (!jar.existsSync() || java.isEmpty) {
        markTestSkipped('needs Java and $jar');
        return;
      }
      final copy = await Process.run('rsync', [
        '-a',
        '--exclude',
        'build/',
        '$tool/tracker_model',
        '$tool/tla',
        '${root.path}/tool/',
      ]);
      expect(copy.exitCode, 0, reason: '${copy.stderr}');
      // The queue the run stands in, where the library looks for it.
      File('scripts/check_queue.sh').copySync(
        (File(
          '${root.path}/scripts/check_queue.sh',
        )..createSync(recursive: true)).path,
      );
      jar.copySync(
        (File(
          '${root.path}/tool/lease_model/build/tla2tools.jar',
        )..createSync(recursive: true)).path,
      );
      final bin = Directory('${root.path}/.java')..createSync();
      File('${bin.path}/java').writeAsStringSync(
        '#!/bin/bash\n'
        'echo "\$*" >>"${root.path}/.java-args"\n'
        'for a in "\$@"; do\n'
        '  [[ "\$a" == -Djava.io.tmpdir=* ]] && echo "\${a#*=}" >>"${root.path}/.java-tmp"\n'
        'done\n'
        'if [[ "\$*" == *tlc2.TLC* ]]; then\n'
        '  echo start >>"${root.path}/.java-order"\n'
        '  for i in \$(seq 200); do\n'
        '    [[ \$(grep -c start "${root.path}/.java-order") -ge 2 ]] && break\n'
        '    sleep 0.1\n'
        '  done\n'
        '  "$java" "\$@"\n'
        '  code=\$?\n'
        '  echo end >>"${root.path}/.java-order"\n'
        '  exit \$code\n'
        'fi\n'
        'exec "$java" "\$@"\n',
      );
      await Process.run('chmod', ['+x', '${bin.path}/java']);
      final result = await Process.run(
        'bash',
        [
          '${root.path}/tool/tracker_model/check.sh',
          'mutants',
          'waits-cycle-allowed',
          'accept-gives-no-word',
        ],
        environment: {
          // The machine as room for two shares says, whatever it is.
          'PATH':
              '${bin.path}:${root.path}/.bin:${Platform.environment['PATH']}',
          'FAKE_CORES': '14',
          'FAKE_MEMORY': '38654705664',
          'MODEL_MEMINFO': '${root.path}/.meminfo',
          'MODEL_JOBS': '2',
          '_JAVA_OPTIONS': '',
          'JAVA_TOOL_OPTIONS': '',
          'JDK_JAVA_OPTIONS': '',
          // A queue of the case's own, which the run stands in.
          'CHECK_QUEUE_DIR': '${root.path}/.queue',
          'CHECK_QUEUE_OUTER': '',
          'CHECK_SLOTS': '',
          'CHECK_SLOT_CPUS': '',
          'CHECK_SLOT_MEMORY_MB': '',
          ...noLoadDesk,
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines.first, startsWith('check slot 1 of 2 taken after '));
      expect(lines.skip(1), [
        "TLC's share of the machine: 7 workers, heap 9216m",
        'mutant waits-cycle-allowed: NoWaitCycle violated',
        'mutant accept-gives-no-word: AcceptOnTheLastStage violated',
        'all mutants caught',
      ]);
      final runs = File('${root.path}/.java-args')
          .readAsLinesSync()
          .where((line) => line.contains('tlc2.TLC'));
      expect(runs, hasLength(2));
      // The place's heap, split between the two at once.
      expect(runs, everyElement(contains('-Xmx4608m ')));
      // A java.io.tmpdir of its own for each TLC, as java was given it.
      final temps = File('${root.path}/.java-tmp').readAsLinesSync();
      expect(temps, hasLength(runs.length));
      expect(temps.toSet(), hasLength(2));
      // Both started before either ended.
      expect(File('${root.path}/.java-order').readAsLinesSync().take(2), [
        'start',
        'start',
      ]);
    },
    // Real TLC on a machine other sessions load: three minutes were too
    // few at a load of 60.
    timeout: const Timeout(Duration(minutes: 10)),
  );

  group('two tiers', () {
    const tiers = {'TIERS': '1'};

    Future<ProcessResult> run(List<String> words) => Process.run(
      'bash',
      ['$model/check.sh', ...words],
      environment: {...base, ...tiers},
    );

    test('no word runs the fast tier and says what it left', () async {
      final result = await run([]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines.where((line) => line.startsWith('ran ')), [
        'ran fixed',
        'ran other',
      ]);
      expect(
        lines,
        contains(
          'fast level; left to the full level (check.sh full): mutants/flip',
        ),
      );
      expect(lines.last, 'all checks passed');
    });

    test('fast is the same as no word', () async {
      final result = await run(['fast']);
      expect(
        (result.stdout as String)
            .split('\n')
            .where((l) => l.startsWith('ran ')),
        ['ran fixed', 'ran other'],
      );
    });

    test(
      'full runs the full tier, and what fast passed is not run again',
      () async {
        expect((await run([])).exitCode, 0);
        final result = await run(['full']);
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        final lines = (result.stdout as String).trim().split('\n');
        expect(lines.where((line) => line.startsWith('ran ')), [
          'ran mutants/flip',
        ]);
        expect(lines, contains(startsWith('fixed: passed before')));
        expect(lines, contains(startsWith('other: passed before')));
        expect(lines, contains('full level'));
        expect(lines, isNot(contains(startsWith('fast level'))));
      },
    );

    test('worlds named run as they are, and leave nothing to say', () async {
      final result = await run(['other']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final lines = (result.stdout as String).trim().split('\n');
      expect(lines.where((line) => line.startsWith('ran ')), ['ran other']);
      expect(lines, isNot(contains(contains('level'))));
    });

    test('fast and full stand alone', () async {
      for (final words in [
        ['fast', 'fixed'],
        ['full', 'fixed'],
        [''],
        ['fixed', 'fast'],
        ['fixed', 'full'],
        ['fixed', ''],
      ]) {
        final result = await run(words);
        expect(result.exitCode, 2, reason: '$words');
        expect(result.stdout, isNot(contains('ran ')), reason: '$words');
      }
    });

    test('a model whose tiers are the same says so', () async {
      final result = await Process.run('bash', [
        '-c',
        r'source "$1"; MODEL_TIER=fast; FAST_WORLDS=(a b); FULL_WORLDS=(a b); '
            r'model_tier_say',
        'bash',
        '${root.path}/tla/model_check.sh',
      ]);
      expect(result.stdout, 'fast level, the same worlds as the full one\n');
    });

    group('the scripts of the tracker and the lease', () {
      // Their scripts as they are, over a library whose runs of worlds and
      // mutants only say what they were given: no TLC.
      late String tool;

      setUp(() async {
        tool = '${root.path}/tool';
        final copy = await Process.run('rsync', [
          '-a',
          '--exclude',
          'build/',
          '${Directory('tool').absolute.path}/tracker_model',
          '${Directory('tool').absolute.path}/lease_model',
          '${Directory('tool').absolute.path}/tla',
          '$tool/',
        ]);
        expect(copy.exitCode, 0, reason: '${copy.stderr}');
        File('$tool/tla/model_check.sh').writeAsStringSync(
          '\n'
          'model_setup() { model_begin "\$@"; }\n'
          'model_run_worlds() {\n'
          '  echo "worlds: \$*"\n'
          '  MODEL_FAILED=()\n'
          '  ((\${STUB_WORLDS:-0})) && MODEL_FAILED=(\$1)\n'
          '  return "\${STUB_WORLDS:-0}"\n'
          '}\n'
          'model_run_worlds_jobs() {\n'
          '  echo "mutants: \$#"\n'
          '  return "\${STUB_MUTANTS:-0}"\n'
          '}\n',
          mode: FileMode.append,
        );
      });

      Future<ProcessResult> run(
        String model,
        List<String> words, [
        Map<String, String> environment = const {},
      ]) => Process.run(
        'bash',
        ['$tool/${model}_model/check.sh', ...words],
        environment: {...base, ...environment},
      );

      // The worlds each tier runs, whole: the tracker's default before task
      // 144 was its fast tier with the stages worlds; the lease's, its fast
      // tier. Task 179 adds resume_before to the tracker's fast tier and
      // resume to its full one. Task 143 puts the small worlds of the stages
      // model in the fast tier; its whole worlds run by name only. Task 269
      // adds limits_findings, the limits with the results of review. Task
      // 250 adds ring_before and shared_before to the fast tier and the
      // holder worlds of task 179 and asleep of task 277 to the full one.
      // Task 354 adds stages_t_back to the small worlds.
      const trackerFast =
          'worlds: claude claude_restart codex codex_rules codex_restart '
          'codex_forgetful before resume_before ring_before shared_before '
          'stages_l stages_l_trial '
          'stages_l_gone stages_t stages_t_trial stages_t_back stages_e '
          'stages_broken stages_selfclose stages_earlyword releases '
          'releases_broken waits offers limits limits_findings';
      const leaseFast =
          'worlds: no_restart restart coverage patient late writes_fail '
          'lost_drop lost_take lost_rekey forgetful two_callers traces';

      List<String> linesOf(ProcessResult result) => (result.stdout as String)
          .trim()
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .toList();

      test(
        'the tracker: fast leaves the long worlds and the mutants',
        () async {
          final result = await run('tracker', []);
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
          final lines = linesOf(result);
          expect(lines.first, trackerFast);
          expect(lines, isNot(contains(startsWith('mutants: '))));
          expect(lines.sublist(1), [
            'fast level; left to the full level (check.sh full): '
                'resume holder holder_ring holder_shared asleep mutants',
            'all checks passed',
          ]);
        },
      );

      test(
        'the tracker: full runs them, the mutants after the worlds',
        () async {
          final mutants = Directory('$tool/tracker_model/mutants')
              .listSync()
              .where((entry) => entry.path.endsWith('.mutant'))
              .length;
          final result = await run('tracker', ['full']);
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
          final lines = linesOf(result);
          expect(
            lines.first,
            '$trackerFast resume holder holder_ring holder_shared asleep',
          );
          expect(lines.sublist(1), [
            'full level',
            'all checks passed',
            'mutants: $mutants',
            'all mutants caught',
          ]);
        },
      );

      test(
        'the tracker: full fails when its mutants or its worlds do',
        () async {
          final mutants = await run('tracker', ['full'], {'STUB_MUTANTS': '1'});
          expect(mutants.exitCode, 1);
          expect(mutants.stdout, isNot(contains('all mutants caught')));
          final worlds = await run('tracker', ['full'], {'STUB_WORLDS': '1'});
          expect(worlds.exitCode, 1);
          expect(worlds.stdout, isNot(contains('all checks passed')));
          // The tier is said whether the worlds passed or not.
          expect(linesOf(worlds), contains('full level'));
        },
      );

      test('the tracker: mutants alone run as before', () async {
        final result = await run('tracker', ['mutants']);
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(linesOf(result).first, startsWith('mutants: '));
        expect(result.stdout, isNot(contains('worlds: ')));
      });

      test('the lease: full adds the wide worlds, wide names them', () async {
        final fast = await run('lease', []);
        expect(linesOf(fast).first, leaseFast);
        expect(
          fast.stdout,
          contains(
            'fast level; left to the full level (check.sh full): '
            'wide_phones wide_procs wide_time',
          ),
        );
        final full = await run('lease', ['full']);
        expect(
          linesOf(full).first,
          '$leaseFast wide_phones wide_procs wide_time',
        );
        final failed = await run('lease', ['full'], {'STUB_WORLDS': '1'});
        expect(failed.exitCode, 1);
        expect(linesOf(failed), contains('full level'));
        final wide = await run('lease', ['wide']);
        expect(linesOf(wide).first, 'worlds: wide_phones wide_procs wide_time');
      });
    });
  });

  group('the check queue', () {
    // The real library, whose queue is scripts/check_queue.sh, over a queue
    // folder of the case's own; the machine and Java as base fakes them.
    late Map<String, String> queue;
    const gib = 1024 * 1024 * 1024;

    setUp(() {
      queue = {
        ...base,
        'CHECK_QUEUE_DIR': '${root.path}/.queue',
        'CHECK_QUEUE_OUTER': '',
        'CHECK_SLOTS': '',
        'CHECK_SLOT_CPUS': '',
        'CHECK_SLOT_MEMORY_MB': '',
        'FAKE_CORES': '14',
        'FAKE_MEMORY': '${36 * gib}',
      };
    });

    // A run as model_setup takes it up, saying its share and its priority;
    // its holder's pid goes to HOLDER, and it holds its place until the file
    // RELEASE stands.
    const script =
        // Under set -u, as the models' scripts run.
        r'set -u; source "$1"; shift; model_begin "$PWD" "$@"; model_queue; '
        r'echo "share $MODEL_WORKERS $MODEL_TLC_HEAP"; '
        r'echo "nice $(ps -o nice= -p $$ | tr -d " ")"; '
        r'[[ -n "${HOLDER:-}" ]] && echo "${CHECK_SLOT_HOLDER:-}" >"${HOLDER}"; '
        r'while [[ -n "${RELEASE:-}" && ! -f "${RELEASE}" ]]; do sleep 0.1; done';

    Future<ProcessResult> take(
      Map<String, String> environment, [
      List<String> words = const [],
    ]) => Process.run(
      'bash',
      ['-c', script, 'check.sh', library, ...words],
      workingDirectory: model,
      environment: {...queue, ...environment},
    );

    Future<Process> hold(Map<String, String> environment) async {
      final process = await Process.start(
        'bash',
        ['-c', script, 'check.sh', library],
        workingDirectory: model,
        environment: {...queue, ...environment},
      );
      addTearDown(process.kill);
      // Read to its end: a stream let go of mid-way leaves the run writing
      // into a pipe nobody reads.
      final said = StringBuffer();
      process.stdout
          .transform(const SystemEncoding().decoder)
          .listen(said.write);
      await until(
        "the run's nice",
        () => said.toString().contains('\nnice ') ? true : null,
      );
      expect(said.toString(), contains('taken after'));

      return process;
    }

    int waited(String output) =>
        int.parse(RegExp(r'taken after \d+m(\d+)s').firstMatch(output)![1]!);

    // A run that waits for the only place, and what it has said so far.
    Future<(Process, StringBuffer)> waiting() async {
      final process = await Process.start(
        'bash',
        ['-c', script, 'check.sh', library],
        workingDirectory: model,
        environment: {...queue, 'CHECK_SLOTS': '1'},
      );
      addTearDown(process.kill);
      final said = StringBuffer();
      process.stdout
          .transform(const SystemEncoding().decoder)
          .listen(said.write);
      await until(
        'a wait for a check slot',
        () =>
            said.toString().contains('waiting for a check slot') ? true : null,
      );

      return (process, said);
    }

    test('a run takes a place, holds it to its end, and lets it go', () async {
      final release = '${root.path}/.release';
      final first = await hold({'CHECK_SLOTS': '1', 'RELEASE': release});
      final (second, said) = await waiting();
      File(release).createSync();
      expect(await first.exitCode, 0);
      expect(await second.exitCode, 0);
      expect(waited(said.toString()), greaterThanOrEqualTo(2));
      final third = await take({'CHECK_SLOTS': '1'});
      // A place held for good keeps the third waiting without end; a free
      // one is taken in a fraction of a second when the Mac is idle, and in
      // two and more under a full check's load (task 254).
      expect(waited(third.stdout as String), lessThan(10));
      expect(
        File('${root.path}/.queue/1').readAsStringSync(),
        startsWith('model toy_model fast, '),
      );
    });

    test('a TERM to the run\'s group leaves its place to the run', () async {
      final release = '${root.path}/.release';
      final holder = '${root.path}/.holder';
      final first = await hold({
        'CHECK_SLOTS': '1',
        'RELEASE': release,
        'HOLDER': holder,
      });
      await until('the holder', () => File(holder).existsSync() ? true : null);
      final pid = File(holder).readAsStringSync().trim();
      for (final signal in ['-TERM', '-INT', '-HUP']) {
        await Process.run('kill', [signal, pid]);
      }
      // Still the run's: another waits for it.
      final (second, said) = await waiting();
      File(release).createSync();
      expect(await first.exitCode, 0);
      expect(await second.exitCode, 0);
      expect(waited(said.toString()), greaterThanOrEqualTo(2));
    });

    test(
      'a run killed before its holder looks leaves no place taken',
      () async {
        // A perl that says it started and waits for the gate: the run is
        // killed between the two.
        final slow = Directory('${root.path}/.slow')..createSync();
        final started = File('${slow.path}/started');
        final gate = File('${slow.path}/gate');
        final perl = (await Process.run('which', [
          'perl',
        ])).stdout.toString().trim();
        File('${slow.path}/perl').writeAsStringSync(
          '#!/bin/bash\necho \$\$ >"${started.path}.tmp"\n'
          'mv "${started.path}.tmp" "${started.path}"\n'
          'while [[ ! -f "${gate.path}" ]]; do sleep 0.1; done\n'
          'exec "$perl" "\$@"\n',
        );
        await Process.run('chmod', ['+x', '${slow.path}/perl']);
        final killed = await Process.start(
          'bash',
          ['-c', script, 'check.sh', library],
          workingDirectory: model,
          environment: {
            ...queue,
            'CHECK_SLOTS': '1',
            'PATH': '${slow.path}:${queue['PATH']}',
          },
        );
        await until('a holder', () => started.existsSync() ? true : null);
        final holder = started.readAsStringSync().trim();
        addTearDown(() => Process.run('kill', ['-KILL', holder]));
        killed.kill(ProcessSignal.sigkill);
        await killed.exitCode;
        gate.createSync();
        // The orphan holder goes by itself, without a place.
        await until(
          'end of the orphan holder',
          () async => (await Process.run('kill', ['-0', holder])).exitCode != 0
              ? true
              : null,
        );
        // A place left taken keeps the next run waiting without end; under
        // a full check's load a free one takes seconds (task 254).
        final next = await take({'CHECK_SLOTS': '1'}).timeout(patience);
        expect(waited(next.stdout as String), lessThan(10));
      },
    );

    test('a run in a subshell takes its place and holds it', () async {
      // The holder's owner is the shell that takes the place: in a subshell
      // $$ names its parent, and in a background command BASHPID its child.
      final result = await Process.run(
        'bash',
        [
          '-c',
          r'source "$1"; model_begin "$PWD"; '
              r'(model_queue >/dev/null; echo "slot ${CHECK_SLOT:-none}"; '
              r'sleep 2; kill -0 "${CHECK_SLOT_HOLDER}" && echo held)',
          'check.sh',
          library,
        ],
        workingDirectory: model,
        environment: {...queue, 'CHECK_SLOTS': '1'},
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('slot 1\n'));
      expect(result.stdout, isNot(contains('unavailable')));
      // Its holder still holds it two seconds on.
      expect(result.stdout, contains('held'));
    });

    test('two subshells of one run take one place in turn', () async {
      // A perl that says each holder's ready file and owner: two subshells
      // share the run's \$\$, and their holders must not share a file.
      final said = Directory('${root.path}/.said')..createSync();
      final perl = (await Process.run('which', [
        'perl',
      ])).stdout.toString().trim();
      File('${said.path}/perl').writeAsStringSync(
        '#!/bin/bash\necho "\$7 \$5" >>"${said.path}/holders"\n'
        'exec "$perl" "\$@"\n',
      );
      await Process.run('chmod', ['+x', '${said.path}/perl']);
      final result = await Process.run(
        'bash',
        [
          '-c',
          r'source "$1"; model_begin "$PWD"; '
              r'for name in A B; do (MODEL_NAME=$name; model_queue >/dev/null; '
              r'echo "$name $(head -1 "${CHECK_QUEUE_DIR}/${CHECK_SLOT}")"; '
              r'sleep 1) & done; wait',
          'check.sh',
          library,
        ],
        workingDirectory: model,
        environment: {
          ...queue,
          'CHECK_SLOTS': '1',
          'PATH': '${said.path}:${queue['PATH']}',
        },
      ).timeout(patience);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, matches(RegExp(r'^A model A ', multiLine: true)));
      expect(result.stdout, matches(RegExp(r'^B model B ', multiLine: true)));
      final holders = File('${said.path}/holders').readAsLinesSync();
      expect(holders, hasLength(2));
      for (final holder in holders) {
        final [owner, ready] = holder.split(' ');
        expect(ready, endsWith('/ready.$owner'));
      }
      expect(holders[0].split(' ')[0], isNot(holders[1].split(' ')[0]));
    });

    test('a run without HOME takes its place', () async {
      final result = await Process.run(
        'env',
        ['-u', 'HOME', 'bash', '-c', script, 'check.sh', library],
        workingDirectory: model,
        environment: queue,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('check slot 1 of 2 taken'));
    });

    test('a run inside a check takes no place of its own', () async {
      await hold({'CHECK_SLOTS': '1', 'RELEASE': '${root.path}/.never'});
      final inside = await take({'CHECK_SLOTS': '1', 'CHECK_QUEUE_OUTER': '1'})
          .timeout(patience);
      expect(inside.stdout, contains("inside a check's slot"));
      expect(inside.stdout, isNot(contains('check slot')));
      expect(inside.stdout, contains('share 14 18432m'));
    });

    test('a run inside a check has the share of the check', () async {
      // As scripts/check.sh: a place of four, and a model inside it, which
      // knows no number of places.
      final result = await Process.run(
        'bash',
        [
          '-c',
          r'source "$3"; take_check_slot outer; unset CHECK_SLOTS; '
              r'export CHECK_QUEUE_OUTER=1; bash -c "$1" check.sh "$2"',
          'outer.sh',
          script,
          library,
          File('scripts/check_queue.sh').absolute.path,
        ],
        workingDirectory: model,
        environment: {...queue, 'CHECK_SLOTS': '4'},
      );
      expect(result.stdout, contains('check slot 1 of 4 taken'));
      // The memory is the real machine's there: only its share is told.
      final share = RegExp(
        r'^share (\d+) (\d+)m$',
        multiLine: true,
      ).firstMatch(result.stdout as String);
      expect(share, isNotNull, reason: '${result.stdout}${result.stderr}');
      expect(share![1], '3');
    });

    test('--no-queue goes past it, and TLC takes every core', () async {
      final result = await take({}, ['--no-queue']);
      expect(result.stdout, contains('check queue off (--no-queue)'));
      expect(result.stdout, contains('share auto \n'));
      expect(Directory('${root.path}/.queue').existsSync(), isFalse);
    });

    test('a share is the cores and half the memory over the places', () async {
      Future<String> share(Map<String, String> environment) async {
        final result = await take(environment);
        expect(result.exitCode, 0, reason: '${result.stderr}');

        return RegExp(
          r'^share (.*)$',
          multiLine: true,
        ).firstMatch(result.stdout as String)![1]!;
      }

      expect(await share({}), '7 9216m');
      expect(await share({'CHECK_SLOTS': '3'}), '4 6144m');
      expect(await share({'CHECK_SLOTS': '20'}), '1 921m');
      expect(await share({'CHECK_SLOTS': 'two'}), '7 9216m');
      // A machine that does not say: every core, Java's own heap.
      expect(await share({'FAKE_CORES': '', 'FAKE_MEMORY': ''}), 'auto ');
      // Java refusing the heap keeps its own.
      expect(await share({'FAKE_JAVA_REFUSE': '1'}), '7 ');
      // A heap Java keeps over -Xmx is TLC's, and no share is named.
      final outranked = {
        '_JAVA_OPTIONS': '-XX:Max"Hea"pSize=2147483648',
        'FAKE_JAVA_HEAP': '${2 * gib}',
      };
      expect(await share(outranked), '7 ');
      expect(
        (await take(outranked)).stdout,
        contains('Java keeps a heap of 2048m, its options outrank -Xmx'),
      );
      // Rounded to Java's alignment, it is the share: 585m kept as 592m.
      final seven = {
        'CHECK_SLOTS': '7',
        'FAKE_MEMORY': '${8 * gib}',
        'FAKE_JAVA_ALIGN': '${8 * 1024 * 1024}',
      };
      expect(await share(seven), '2 585m');
      // A Java that does not say keeps the share, and the run says so.
      expect(await share({'FAKE_JAVA_NOFLAGS': '1'}), '7 9216m');
      expect(
        (await take({'FAKE_JAVA_NOFLAGS': '1'})).stdout,
        contains('heap 9216m asked (Java does not say the heap it keeps)'),
      );
    });

    test('the real Java says what heap it keeps', () async {
      // The real java before the fake one; the machine still as faked. A
      // launcher with no JDK behind it, as macOS has, is no Java.
      final which = await Process.run('which', ['java']);
      final java = which.stdout.toString().trim();
      final flags = which.exitCode == 0 && java.isNotEmpty
          ? await Process.run(java, ['-XX:+PrintFlagsFinal', '-version'])
          : null;
      if (flags == null ||
          flags.exitCode != 0 ||
          !(flags.stdout as String).contains(' MaxHeapSize ')) {
        markTestSkipped('no Java that names its heap');

        return;
      }
      final real = Directory('${root.path}/.java')..createSync();
      await Process.run('ln', ['-s', java, '${real.path}/java']);
      Future<String> share(
        String options, [
        Map<String, String> environment = const {},
      ]) async {
        final result = await take({
          'PATH': '${real.path}:${queue['PATH']}',
          '_JAVA_OPTIONS': options,
          ...environment,
        });
        expect(result.exitCode, 0, reason: '${result.stderr}');

        return RegExp(
          r'^share (.*)$',
          multiLine: true,
        ).firstMatch(result.stdout as String)![1]!;
      }

      // -Xmx outranks the ergonomics: the share stands.
      expect(await share('-XX:MaxRAMPercentage=35.0'), '7 9216m');
      // A heap _JAVA_OPTIONS sets, in any spelling Java reads, is TLC's.
      expect(await share('-Xmx2048m'), '7 ');
      expect(await share('-XX:Max"Hea"pSize=2147483648'), '7 ');
      // Java's alignment is no setting: 585m, kept as 592m, is the share.
      expect(
        await share('', {'CHECK_SLOTS': '7', 'FAKE_MEMORY': '${8 * gib}'}),
        '2 585m',
      );
    });

    test('a run goes below the window, at nice 10', () async {
      final result = await take({});
      expect(result.stdout, contains('nice 10\n'));
    });

    test('mutants at once share the place, not the machine', () async {
      Future<String> jobs(Map<String, String> environment) async {
        final result = await Process.run(
          'bash',
          [
            '-c',
            r'source "$1"; model_begin "$PWD"; model_queue >/dev/null; '
                r'_model_jobs 100; echo "$MODEL_JOBS_NOW $MODEL_HEAP"',
            'check.sh',
            library,
          ],
          workingDirectory: model,
          environment: {...queue, ...environment},
        );
        expect(result.exitCode, 0, reason: '${result.stderr}');

        return (result.stdout as String).trim();
      }

      expect(await jobs({}), '6 1536m');
      expect(await jobs({'CHECK_SLOTS': '3'}), '4 1536m');
      expect(await jobs({'MODEL_JOBS': '2'}), '2 4608m');
      // One at a time, each in the place's heap.
      expect(await jobs({'JAVA_TOOL_OPTIONS': '-Xms64m'}), '1 9216m');
      // A heap Java keeps of its options, in a spelling no list knows: one
      // at a time, in that heap.
      expect(
        await jobs({
          '_JAVA_OPTIONS': '-XX:Max"Hea"pSize=4294967296',
          'FAKE_JAVA_HEAP': '${4 * gib}',
        }),
        '1',
      );
    });

    test('every TLC of the models takes the share', () {
      final folders = Directory('tool')
          .listSync()
          .whereType<Directory>()
          .where((folder) => folder.path.endsWith('_model'));
      expect(folders, hasLength(8));
      // The script of each, and the files the tracker's checks its worlds
      // with (task 244).
      final scripts = [
        for (final folder in folders)
          ...folder.listSync().whereType<File>().where(
            (file) => file.path.endsWith('.sh'),
          ),
      ];
      expect(
        scripts.map((file) => file.path.split('/').last),
        containsAll(['check_world.sh', 'check_mutant.sh']),
      );
      for (final script in scripts) {
        final lines = script.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.contains('java -XX:+UseParallelGC')) {
            expect(
              '$line ${lines[i + 1]}',
              matches(RegExp('MODEL_TLC_HEAP|MODEL_HEAP')),
              reason: '${script.path}:${i + 1}',
            );
          }
          for (final match in RegExp(r'-workers (\S+)').allMatches(line)) {
            expect(
              match[1],
              anyOf('1', r'"${MODEL_WORKERS}"', r'"${workers}"'),
              reason: '${script.path}:${i + 1}',
            );
          }
          for (final match in RegExp(r'\bworkers=(\S+)').allMatches(line)) {
            expect(
              match[1],
              anyOf('1', r'"${MODEL_WORKERS}"'),
              reason: '${script.path}:${i + 1}',
            );
          }
        }
      }
    });

    test('a check lowers itself, and its models take no place', () {
      final check = File('scripts/check.sh').readAsStringSync();
      final renice = check.indexOf(r'renice 10 -p $$');
      final outer = check.indexOf('export CHECK_QUEUE_OUTER=1');
      final take = check.indexOf('take_check_slot "');
      expect(renice, greaterThan(0));
      expect(outer, greaterThan(0));
      expect(take, greaterThan(outer));
      expect(take, greaterThan(renice));
    });
  });
}
