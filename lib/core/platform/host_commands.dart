import 'dart:io';

import 'package:xterm2/xterm.dart';

import 'places.dart';

/// The system's commands where macOS and Linux differ (task 111, design §2):
/// which program opens a file, shows one in the file manager, is the shell
/// by default, has git; which locales there are.
class HostCommands {
  const HostCommands(this.system);

  /// The commands of this window's system.
  static HostCommands get current => HostCommands(PlacesSystem.current);

  final PlacesSystem system;

  /// The program and its arguments that open [name], a path or an address,
  /// the way the system opens one double-clicked: `open` on macOS,
  /// `xdg-open` on Linux. Neither reads an absolute path or an address as
  /// an option.
  (String, List<String>) open(String name) => switch (system) {
    PlacesSystem.macos => ('/usr/bin/open', [name]),
    PlacesSystem.linux => ('xdg-open', [name]),
  };

  /// The program and its arguments that show [path] selected in the file
  /// manager: `open -R` on macOS; on Linux the freedesktop call
  /// `org.freedesktop.FileManager1.ShowItems`, which Dolphin answers, sent
  /// with `gdbus`.
  (String, List<String>) reveal(String path) => switch (system) {
    PlacesSystem.macos => ('/usr/bin/open', ['-R', path]),
    PlacesSystem.linux => (
      'gdbus',
      [
        'call',
        '--session',
        '--dest',
        'org.freedesktop.FileManager1',
        '--object-path',
        '/org/freedesktop/FileManager1',
        '--method',
        'org.freedesktop.FileManager1.ShowItems',
        "['${_gvariantString(Uri.file(path).toString())}']",
        "''",
      ],
    ),
  };

  /// Whether a new folder takes an access list from the one it is in, to be
  /// cleared with `chmod -N`: macOS alone. A Linux folder takes a default
  /// one only where someone set it, and `chmod -N` is not there.
  bool get foldersInheritAccessLists => system == PlacesSystem.macos;

  /// The owner's shell by [environment]'s `SHELL`, or the system's default:
  /// zsh on macOS, `sh` on Linux, which every system has.
  String shell(Map<String, String> environment) {
    final named = environment['SHELL'];
    if (named != null && named.isNotEmpty) return named;
    return switch (system) {
      PlacesSystem.macos => '/bin/zsh',
      PlacesSystem.linux => '/bin/sh',
    };
  }

  /// The keyboard of the terminals, as xterm encodes keys for it.
  TerminalTargetPlatform get terminalPlatform => switch (system) {
    PlacesSystem.macos => TerminalTargetPlatform.macos,
    PlacesSystem.linux => TerminalTargetPlatform.linux,
  };

  /// Whether a folder lies on a disk that is not mounted: macOS mounts disks
  /// under `/Volumes/<name>`. Linux mounts them anywhere, and a folder there
  /// is only missing.
  bool onAnAbsentVolume(String folder) {
    if (system != PlacesSystem.macos) return false;
    final parts = folder.split('/');
    if (parts.length < 3 || parts[0].isNotEmpty || parts[1] != 'Volumes') {
      return false;
    }
    return !Directory('/Volumes/${parts[2]}').existsSync();
  }

  /// The candidates for git, in order, on Linux: the system's, then the one
  /// in `/usr/local`, then each folder of [path]. macOS has its own list
  /// (`findGit`), which never takes `/usr/bin/git`.
  List<String> linuxGitCandidates(String path) => [
    '/usr/bin/git',
    '/usr/local/bin/git',
    for (final folder in path.split(':'))
      if (folder.startsWith('/')) '$folder/git',
  ];

  /// Whether the system has the locale [name], `en_US.UTF-8`: on macOS
  /// `/usr/share/locale/<name>` is there; on Linux [installed], the lines
  /// of `locale -a`, has it in any of its spellings (`en_US.utf8`).
  bool hasLocale(String name, {List<String> Function()? installed}) {
    switch (system) {
      case PlacesSystem.macos:
        return FileSystemEntity.typeSync('/usr/share/locale/$name') !=
            FileSystemEntityType.notFound;
      case PlacesSystem.linux:
        final wanted = _localeKey(name);
        return (installed ?? _linuxLocales)().any(
          (line) => _localeKey(line) == wanted,
        );
    }
  }

  static List<String>? _linuxLocalesRead;

  static List<String> _linuxLocales() {
    final read = _linuxLocalesRead;
    if (read != null) return read;
    List<String> lines;
    try {
      final result = Process.runSync('locale', ['-a']);
      lines = result.exitCode == 0
          ? '${result.stdout}'.split('\n').map((line) => line.trim()).toList()
          : const [];
    } on ProcessException {
      lines = const [];
    }
    return _linuxLocalesRead = lines;
  }

  /// `en_US.UTF-8` and `en_US.utf8` as one: the codeset without case or
  /// dashes, as glibc normalises it.
  static String _localeKey(String name) {
    final dot = name.indexOf('.');
    if (dot < 0) return name;
    final codeset = name
        .substring(dot + 1)
        .toLowerCase()
        .replaceAll('-', '')
        .replaceAll('_', '');
    return '${name.substring(0, dot)}.$codeset';
  }

  /// [text] inside a GVariant string in single quotes.
  static String _gvariantString(String text) =>
      text.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
}
