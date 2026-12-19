import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/shell_place.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/session_environment.dart';

/// The login session's variables a terminal of the window gets on Linux
/// (task 111, design §2).
void main() {
  const shown =
      'HOME=/home/a\n'
      'XDG_RUNTIME_DIR=/run/user/1000\n'
      'WAYLAND_DISPLAY=wayland-0\n'
      'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus\n'
      r"XDG_DATA_DIRS=$'/home/a/.local/share/flatpak/exports/share:/usr/share\x20x'"
      '\n'
      'SSH_AUTH_SOCK=/run/user/1000/ssh-agent.socket\n'
      'CLAUDECODE=1\n';

  Future<ProcessResult> Function(String, List<String>) answering(
    String out, {
    int code = 0,
    List<List<String>>? ran,
  }) => (program, arguments) async {
    ran?.add([program, ...arguments]);
    return ProcessResult(1, code, out, '');
  };

  test('the session variables are the services\', and only they', () async {
    final ran = <List<String>>[];
    final session = await loginSessionEnvironment(
      system: PlacesSystem.linux,
      run: answering(shown, ran: ran),
      own: {'WAYLAND_DISPLAY': 'wayland-agent', 'CLAUDECODE': '1'},
    );
    expect(ran.single, ['systemctl', '--user', 'show-environment']);
    expect(session, {
      'XDG_RUNTIME_DIR': '/run/user/1000',
      'WAYLAND_DISPLAY': 'wayland-0',
      'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus',
      'XDG_DATA_DIRS':
          '/home/a/.local/share/flatpak/exports/share:/usr/share x',
      'SSH_AUTH_SOCK': '/run/user/1000/ssh-agent.socket',
    });
  });

  test('no answer in time takes the window\'s own', () async {
    final session = await loginSessionEnvironment(
      system: PlacesSystem.linux,
      run: (_, _) => Completer<ProcessResult>().future,
      patience: const Duration(milliseconds: 10),
      own: {'DISPLAY': ':0', 'CLAUDECODE': '1', 'XAUTHORITY': ''},
    );
    expect(session, {'DISPLAY': ':0'});
    final failed = await loginSessionEnvironment(
      system: PlacesSystem.linux,
      run: answering('', code: 1),
      own: {'WAYLAND_DISPLAY': 'wayland-1'},
    );
    expect(failed, {'WAYLAND_DISPLAY': 'wayland-1'});
  });

  test('macOS asks nothing and gets nothing', () async {
    final ran = <List<String>>[];
    expect(
      await loginSessionEnvironment(
        system: PlacesSystem.macos,
        run: answering(shown, ran: ran),
      ),
      isEmpty,
    );
    expect(ran, isEmpty);
  });

  test('on Linux the ssh agent is the session\'s', () async {
    expect(
      await launchdSshAgent(system: PlacesSystem.linux, run: answering(shown)),
      '/run/user/1000/ssh-agent.socket',
    );
  });

  test('a terminal and a viewer get the session, the agent said once', () {
    const session = {
      'WAYLAND_DISPLAY': 'wayland-0',
      'SSH_AUTH_SOCK': '/run/user/1000/ssh-agent.socket',
    };
    final shell = shellEnvironment(
      home: '/home/a',
      user: 'a',
      shell: '/bin/bash',
      path: '/usr/bin',
      language: 'C.UTF-8',
      temporary: '/tmp/',
      sshAgent: '/run/user/1000/gpg-agent.ssh',
      session: session,
    );
    expect(shell['WAYLAND_DISPLAY'], 'wayland-0');
    expect(shell['SSH_AUTH_SOCK'], '/run/user/1000/gpg-agent.ssh');
    final viewer = consoleEnvironment(
      home: '/home/a',
      user: 'a',
      path: '/usr/bin',
      language: 'C.UTF-8',
      session: session,
    );
    expect(viewer['WAYLAND_DISPLAY'], 'wayland-0');
    expect(viewer.containsKey('SSH_AUTH_SOCK'), isFalse);
  });

  test('a value that is not quoted stays as it stands', () {
    expect(parseShownEnvironment("A=b'c\nB=\$'q\\'r'\n=x\n1A=y"), {
      'A': "b'c",
      'B': "q'r",
    });
  });
}
