import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/platform/host_commands.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/project/worktree_facts.dart';
import 'package:xterm2/xterm.dart';

/// The system's commands where macOS and Linux differ (task 111, design §2).
void main() {
  const mac = HostCommands(PlacesSystem.macos);
  const linux = HostCommands(PlacesSystem.linux);

  test('opening and showing a file go to each system its own program', () {
    void command(
      (String, List<String>) actual,
      String program,
      List<String> arguments,
    ) {
      expect(actual.$1, program);
      expect(actual.$2, arguments);
    }

    command(mac.open('/a b/c.txt'), '/usr/bin/open', ['/a b/c.txt']);
    command(linux.open('https://x.org/'), 'xdg-open', ['https://x.org/']);
    command(mac.reveal('/a/c.txt'), '/usr/bin/open', ['-R', '/a/c.txt']);
    final (program, arguments) = linux.reveal("/home/a/it's here.txt");
    expect(program, 'gdbus');
    expect(arguments, [
      'call',
      '--session',
      '--dest',
      'org.freedesktop.FileManager1',
      '--object-path',
      '/org/freedesktop/FileManager1',
      '--method',
      'org.freedesktop.FileManager1.ShowItems',
      "['file:///home/a/it\\'s%20here.txt']",
      "''",
    ]);
  });

  test('the shell, the keyboard and the access lists are each system own', () {
    expect(mac.shell({}), '/bin/zsh');
    expect(linux.shell({}), '/bin/sh');
    expect(linux.shell({'SHELL': '/usr/bin/fish'}), '/usr/bin/fish');
    expect(mac.terminalPlatform, TerminalTargetPlatform.macos);
    expect(linux.terminalPlatform, TerminalTargetPlatform.linux);
    expect(mac.foldersInheritAccessLists, isTrue);
    expect(linux.foldersInheritAccessLists, isFalse);
    expect(linux.onAnAbsentVolume('/Volumes/Gone/project'), isFalse);
    expect(
      mac.onAnAbsentVolume(
        '/Volumes/Gone-${DateTime.now().microsecondsSinceEpoch}/p',
      ),
      isTrue,
    );
  });

  test('a Linux locale is found in any spelling locale -a gives it', () {
    List<String> installed() => [
      'C',
      'C.utf8',
      'POSIX',
      'en_US.utf8',
      'ru_RU.UTF-8',
    ];
    expect(linux.hasLocale('en_US.UTF-8', installed: installed), isTrue);
    expect(linux.hasLocale('ru_RU.UTF-8', installed: installed), isTrue);
    expect(linux.hasLocale('kk_KZ.UTF-8', installed: installed), isFalse);
  });

  test('git on Linux is the system one first, then PATH', () {
    final present = {'/home/a/bin/git', '/usr/bin/git'};
    expect(
      findGit(
        host: linux,
        path: '/home/a/bin:/usr/bin',
        isExecutable: present.contains,
      ),
      '/usr/bin/git',
    );
    expect(
      findGit(
        host: linux,
        path: 'relative:/home/a/bin',
        isExecutable: {'/home/a/bin/git'}.contains,
      ),
      '/home/a/bin/git',
    );
    expect(findGit(host: linux, path: '', isExecutable: (_) => false), isNull);
    expect(
      findGit(
        host: mac,
        isExecutable: {'/usr/bin/git'}.contains,
        linkTarget: (_) => null,
      ),
      isNull,
      reason: 'never /usr/bin/git on a Mac',
    );
  });
}
