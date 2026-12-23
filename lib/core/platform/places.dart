import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart' show visibleForTesting;

/// The system the window runs on, as far as where things live goes.
enum PlacesSystem {
  macos,
  linux;

  /// The one this window runs on: Linux there, macOS everywhere else, as the
  /// window was built for nothing else before task 111.
  static PlacesSystem get current =>
      Platform.isLinux ? PlacesSystem.linux : PlacesSystem.macos;
}

/// Where the window finds what it shares with the helper, and keeps its own
/// files, on each system (task 111, design §2).
///
/// The one place in the window that knows the paths of both systems. On
/// macOS everything lies under `~/Library/Application Support/Saqlume`, as it
/// always has. On Linux the helper's data lies under
/// `$XDG_DATA_HOME/saqlume` and the helper writes the rest into
/// `places.json` there when it is installed (task 110); without that file
/// the window takes the XDG defaults, as the helper itself does
/// (`HelperPlaces.fromEnvironment`).
class Places {
  Places._({
    required this.system,
    required this.data,
    required this.helperLogs,
    required this.socketFolder,
    required this.windowLog,
    required this.crashReports,
  });

  /// The places on [system] for the user [environment] describes:
  /// `HOME`, and on Linux the XDG folders. [placesJson] is the text of the
  /// helper's `places.json` when the caller has it; by default it is read
  /// from the data folder. [uid] is the user's number, for the runtime
  /// folder when `XDG_RUNTIME_DIR` is not set.
  factory Places.of({
    Map<String, String>? environment,
    PlacesSystem? system,
    String? placesJson,
    int? uid,
  }) {
    final env = environment ?? Platform.environment;
    final home = env['HOME'] ?? '';
    switch (system ?? PlacesSystem.current) {
      case PlacesSystem.macos:
        final data = '$home/Library/Application Support/Saqlume';
        return Places._(
          system: PlacesSystem.macos,
          data: data,
          helperLogs: '$data/logs',
          socketFolder: '$data/run',
          windowLog: '$home/Library/Logs/Saqlume',
          crashReports: '$home/Library/Logs/DiagnosticReports',
        );
      case PlacesSystem.linux:
        String folder(String variable, String fallback) {
          final value = env[variable];
          return value != null && value.startsWith('/') ? value : fallback;
        }

        final data =
            '${folder('XDG_DATA_HOME', '$home/.local/share')}/$linuxFolderName';
        final stateHome = folder('XDG_STATE_HOME', '$home/.local/state');
        final written = _PlacesFile.parse(
          placesJson ?? _readPlacesFile('$data/places.json'),
        );
        return Places._(
          system: PlacesSystem.linux,
          data: data,
          helperLogs: written?.logs ?? '$stateHome/$linuxFolderName',
          socketFolder:
              written?.socketFolder ??
              '${folder('XDG_RUNTIME_DIR', '/run/user/${uid ?? _linuxUid()}')}'
                  '/$linuxFolderName',
          windowLog: '$stateHome/$linuxFolderName/window',
          crashReports: null,
        );
    }
  }

  /// The places of this window's user on this system.
  static Places get current => Places.of();

  /// The places of this window's user with [home] for `HOME`: the tests give
  /// a folder of their own. The user's `XDG_DATA_HOME` and `XDG_STATE_HOME`
  /// are of their own `HOME`: under another one they are left out, or a case
  /// would write over the programs of the helper installed on the machine
  /// (review of task 456).
  factory Places.forHome(
    String home, {
    @visibleForTesting Map<String, String>? environment,
    @visibleForTesting PlacesSystem? system,
  }) {
    final env = environment ?? Platform.environment;
    return Places.of(
      environment: {
        for (final MapEntry(:key, :value) in env.entries)
          if (home == env['HOME'] ||
              (key != 'XDG_DATA_HOME' && key != 'XDG_STATE_HOME'))
            key: value,
        'HOME': home,
      },
      system: system,
    );
  }

  /// The folder name under the XDG folders, as the helper names it
  /// (`HelperPlaces.linuxFolderName`).
  static const linuxFolderName = 'saqlume';

  final PlacesSystem system;

  /// The helper's data: its settings, `bin`, the window's own stores.
  final String data;

  /// The helper's journal, `saqlume.log` and the older `.1` to `.4`.
  final String helperLogs;

  /// The folder of the helper's socket.
  final String socketFolder;

  /// The window's own journal of errors.
  final String windowLog;

  /// Where the system puts the report of a program that crashed; nil on
  /// Linux, which keeps them in the journal of systemd, not in files.
  final String? crashReports;

  /// The socket the window reaches the helper by.
  String get socket => '$socketFolder/helper.sock';

  /// The helper's programs, laid out out of the bundle so that a
  /// configuration naming them survives the app being moved.
  String get bin => '$data/bin';
  String get mcpServer => '$bin/saqlume-mcp';
  String get runBin => '$bin/saqlume-run';
  String get helperProgram => '$bin/saqlume-helper';

  /// The journal of the owner's actions in the window.
  String get actions => '$data/actions';

  /// The world the window remembers between launches.
  String get world => '$data/world';

  /// An agent's runs, in a folder only the owner can open.
  String get runs => '$data/runs';

  /// The pictures an agent asks the window to take.
  String get captures => '$data/captures';

  /// The pictures pasted into a task's conversation.
  String get trackerPaste => '$data/tracker-paste';

  /// What the shells of the bottom terminals keep: places and history.
  String get shellRoot => data;

  /// The bundle's script of the versions of Claude Code and Codex, by the
  /// window's own program [executable]: `Contents/Resources` of the app on
  /// macOS, `data` beside the program on Linux.
  String versionsScript([String? executable]) {
    final program = File(executable ?? Platform.resolvedExecutable);
    return switch (system) {
      PlacesSystem.macos =>
        '${program.parent.parent.path}/Resources/agent-versions.sh',
      PlacesSystem.linux => '${program.parent.path}/data/agent-versions.sh',
    };
  }

  /// The data folder as the owner reads it in the window, `~` for home.
  String shownData(String home) =>
      data.startsWith('$home/') ? '~${data.substring(home.length)}' : data;

  /// The folder the data folder lies in, as the owner reads it:
  /// `~/Library/Application Support`, `~/.local/share`.
  String shownDataParent(String home) {
    final shown = shownData(home);
    return shown.substring(0, shown.lastIndexOf('/'));
  }

  static String? _readPlacesFile(String path) {
    try {
      final file = File(path);
      // A file of a few hundred bytes; anything much larger is not the one
      // the helper wrote.
      if (!file.existsSync() || file.lengthSync() > 65536) return null;
      return file.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  static int _linuxUid() {
    try {
      for (final line in File('/proc/self/status').readAsLinesSync()) {
        if (line.startsWith('Uid:')) {
          final real = line.substring(4).trim().split(RegExp(r'\s+')).first;
          return int.tryParse(real) ?? 0;
        }
      }
    } on FileSystemException {
      // Not Linux, or no /proc: the default below says nothing true either
      // way, and XDG_RUNTIME_DIR is set in every session that has a socket.
    }
    return 0;
  }
}

/// The folders of the helper installed on Linux, as `saqlume-helper status`
/// names them. The status finds the installation by its service, so they are
/// the helper's own even where this window's XDG folders are others (task
/// 456).
class HelperFolders {
  const HelperFolders({required this.data, required this.logs});

  /// The folders [status], the answer of `status --json`, names; null when
  /// it names none, as with nothing installed.
  static HelperFolders? of(Map<String, Object?> status) =>
      switch ((status['data'], status['logs'])) {
        (final String data, final String logs)
            when data.startsWith('/') && logs.startsWith('/') =>
          HelperFolders(data: data, logs: logs),
        _ => null,
      };

  /// The helper's data, its programs in `bin` there.
  final String data;

  /// The helper's journal, as [Places.helperLogs].
  final String logs;

  String get runBin => '$data/bin/saqlume-run';
}

/// What the helper's `places.json` says (format 1): the folders outside the
/// data. Anything else reads as no file, as the helper reads it.
class _PlacesFile {
  const _PlacesFile(this.logs, this.socketFolder);

  final String logs;
  final String socketFolder;

  static _PlacesFile? parse(String? text) {
    if (text == null) return null;
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> || json['format'] != 1) return null;
    final logs = json['logs'];
    final socketFolder = json['socketFolder'];
    final cache = json['cache'];
    if (logs is! String || socketFolder is! String || cache is! String) {
      return null;
    }
    if (![logs, socketFolder, cache].every((path) => path.startsWith('/'))) {
      return null;
    }
    return _PlacesFile(logs, socketFolder);
  }
}
