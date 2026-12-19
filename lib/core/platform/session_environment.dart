import 'dart:async';
import 'dart:io';

import 'places.dart';

/// The variables the login gives a Linux session, not the shell's profile,
/// without which a terminal's `xdg-open`, clipboard, graphical programs and
/// `systemctl --user` do not work; and the ssh agent (task 111, design §2).
const linuxSessionVariables = [
  'XDG_RUNTIME_DIR',
  'WAYLAND_DISPLAY',
  'DISPLAY',
  'XAUTHORITY',
  'DBUS_SESSION_BUS_ADDRESS',
  'XDG_SESSION_TYPE',
  'XDG_CURRENT_DESKTOP',
  'XDG_DATA_DIRS',
  'XDG_CONFIG_DIRS',
  'SSH_AUTH_SOCK',
];

/// The session's variables ([linuxSessionVariables]) as the user's services
/// have them: `systemctl --user show-environment`, where Plasma puts them
/// at login — the Linux of `launchctl getenv`, and for the same reason: the
/// window may have been started by an agent, whose own are not passed on.
/// No answer within [patience] takes them from [own], the window's
/// environment. Nothing on macOS, where a terminal needs none of them.
Future<Map<String, String>> loginSessionEnvironment({
  PlacesSystem? system,
  Future<ProcessResult> Function(String executable, List<String> arguments)
      run =
      Process.run,
  Duration patience = const Duration(seconds: 2),
  Map<String, String>? own,
}) async {
  if ((system ?? PlacesSystem.current) != PlacesSystem.linux) return const {};
  Map<String, String>? said;
  try {
    final result = await run('systemctl', [
      '--user',
      'show-environment',
    ]).timeout(patience);
    if (result.exitCode == 0) said = parseShownEnvironment('${result.stdout}');
  } on Exception {
    said = null;
  }
  final from = said ?? own ?? Platform.environment;
  return {
    for (final name in linuxSessionVariables)
      if (from[name] case final value? when value.isNotEmpty) name: value,
  };
}

/// The lines `systemctl show-environment` prints, `NAME=value` each, as a
/// map. A value with characters a shell reads specially comes quoted as
/// `$'…'`, its escapes C's; anything else is taken as it stands.
Map<String, String> parseShownEnvironment(String shown) {
  final variables = <String, String>{};
  for (final line in shown.split('\n')) {
    final equals = line.indexOf('=');
    if (equals <= 0) continue;
    final name = line.substring(0, equals);
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name)) continue;
    final raw = line.substring(equals + 1);
    variables[name] =
        raw.startsWith(r"$'") && raw.endsWith("'") && raw.length >= 3
        ? _unescaped(raw.substring(2, raw.length - 1))
        : raw;
  }
  return variables;
}

String _unescaped(String quoted) {
  final out = StringBuffer();
  for (var i = 0; i < quoted.length; i++) {
    final char = quoted[i];
    if (char != r'\' || i + 1 == quoted.length) {
      out.write(char);
      continue;
    }
    final next = quoted[++i];
    switch (next) {
      case 'n':
        out.write('\n');
      case 't':
        out.write('\t');
      case 'r':
        out.write('\r');
      case 'a':
        out.write('\x07');
      case 'b':
        out.write('\b');
      case 'f':
        out.write('\f');
      case 'v':
        out.write('\v');
      case 'x' when i + 2 < quoted.length:
        final code = int.tryParse(quoted.substring(i + 1, i + 3), radix: 16);
        if (code == null) {
          out.write(r'\x');
        } else {
          out.writeCharCode(code);
          i += 2;
        }
      default:
        out.write(next);
    }
  }
  return out.toString();
}
