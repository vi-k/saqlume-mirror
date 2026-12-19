import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/platform/linux_processes.dart';

/// The processes of the window's consoles on Linux, read from `/proc`
/// (task 111): a folder laid out like it stands in.
void main() {
  late Directory proc;
  const window = 100;
  // pts/3: major 136, minor 3.
  const pts3 = (136 << 8) | 3;

  void process(
    int pid, {
    required int ppid,
    String name = 'zsh',
    int? pgrp,
    int tty = pts3,
    int tpgid = -1,
    List<String>? argv,
    String? cwd,
  }) {
    final folder = Directory('${proc.path}/$pid')..createSync();
    File('${folder.path}/stat').writeAsStringSync(
      '$pid ($name) S $ppid ${pgrp ?? pid} ${pgrp ?? pid} $tty $tpgid 4194304 0 0',
    );
    if (argv != null) {
      File('${folder.path}/cmdline')
          .writeAsStringSync('${argv.join('\u0000')}\u0000');
    }
    if (cwd != null) Link('${folder.path}/cwd').createSync(cwd);
  }

  setUp(() => proc = Directory.systemTemp.createTempSync('proc'));
  tearDown(() => proc.deleteSync(recursive: true));

  LinuxProcesses processes() =>
      LinuxProcesses(procRoot: proc.path, selfPid: window);

  test('a terminal is named as the helper names it', () {
    expect(LinuxProcesses.terminalName(pts3), 'pts/3');
    expect(LinuxProcesses.terminalName((137 << 8) | 4), 'pts/260');
    expect(LinuxProcesses.terminalName((136 << 8) | (1 << 20)), 'pts/256');
    expect(LinuxProcesses.terminalName(0), isNull);
    expect(LinuxProcesses.terminalName((4 << 8) | 1), isNull, reason: 'tty1');
    process(200, ppid: 1);
    expect(processes().terminalOf(200), 'pts/3');
    expect(processes().terminalOf(999), isNull);
  });

  test('a name with spaces and a parenthesis reads whole', () {
    final stat = ProcessStat.parse('7 (tmux: server) x) S 1 7 7 0 -1 0');
    expect(stat?.name, 'tmux: server) x');
    expect(stat?.ppid, 1);
    expect(stat?.tty, 0);
  });

  test(
    'the shell at its prompt runs nothing; in the foreground it runs its child',
    () {
      process(200, ppid: window, tpgid: 200);
      process(201, ppid: 200, name: 'gitstatusd', pgrp: 201);
      expect(processes().shellChildren(200), isEmpty);

      Directory('${proc.path}/200').deleteSync(recursive: true);
      process(200, ppid: window, tpgid: 202);
      process(202, ppid: 200, name: 'make', pgrp: 202);
      expect(processes().shellChildren(200), ['make']);
    },
  );

  test('a foreground group none of the children leads names its leader', () {
    process(200, ppid: window, tpgid: 300);
    process(300, ppid: 1, name: 'less', pgrp: 300);
    expect(processes().shellChildren(200), ['less']);
  });

  test('a shell without a terminal names all its children', () {
    process(200, ppid: window, tty: 0);
    process(201, ppid: 200, name: 'sleep', pgrp: 201);
    expect(processes().shellChildren(200), ['sleep']);
  });

  test('a process this window did not start says nothing', () {
    process(200, ppid: 1, argv: ['claude', 'attach'], cwd: '/home/a');
    expect(processes().shellChildren(200), isNull);
    expect(processes().shellFolder(200), isNull);
    expect(processes().viewerWord(200), isNull);
  });

  test('the folder and the word of a viewer the window started', () {
    process(
      200,
      ppid: window,
      argv: ['claude', 'attach', '0123abcd'],
      cwd: '/home/a/p',
    );
    expect(processes().shellFolder(200), '/home/a/p');
    expect(processes().viewerWord(200), 'attach');
    process(201, ppid: window, argv: ['claude'], cwd: '/home/a/gone (deleted)');
    expect(processes().viewerWord(201), '');
    expect(processes().shellFolder(201), isNull);
  });
}
