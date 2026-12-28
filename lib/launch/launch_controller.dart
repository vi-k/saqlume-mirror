import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../console/console_link.dart' as console_link show mainFolderOf;
import '../core/model/agent_session.dart';
import '../core/model/window_values.dart';
import '../core/native/native_control.dart';
import 'claude_trust.dart'
    show claudeTrustsFolder, realFolder, writeClaudeTrust;
import 'launch_login.dart';
import 'launch_memory.dart';
// The method of the same name below would hide the function.
import 'launch_memory.dart' as launch_memory show recentFolders;
import 'new_session_rules.dart' show isProjectFolder;

/// Where the launch memory is kept between runs: the app's defaults through
/// the host in the app, a fake in a case.
abstract interface class LaunchStore {
  Future<String?> read();
  Future<void> write(String memory);
}

/// The launch memory kept in the app's defaults, through the host. A
/// refusal is let through: [LaunchController.load] is where it is caught.
final class NativeLaunchStore implements LaunchStore {
  const NativeLaunchStore(this._native);

  final NativeControl _native;

  @override
  Future<String?> read() => _native.launchMemory();

  @override
  Future<void> write(String memory) => _native.rememberLaunchMemory(memory);
}

/// `NativeControl.chooseFolder`, or a fake in the cases: [startingAt] is the
/// folder the panel opens at, from the root.
typedef FolderChooser = Future<String?> Function({
  required bool hidden,
  String? startingAt,
});

/// What came of a folder offered as a login.
enum LoginAddition {
  added,

  /// Its name gives no word: the rule of [loginWord] says nothing for it.
  noWord,

  /// Another login on the list goes by the same word, and a row could not
  /// tell the two apart.
  taken,
}

/// Holds the launch memory: the logins, seeded once from the home, and the
/// folders launched from the window.
///
/// Every change is written whole, like the window's layout. A write the
/// store refuses costs the next run that change and nothing now. A memory
/// that could not be read is not written at all in that run: it may still
/// be there, and written over it would be lost.
final class LaunchController extends ChangeNotifier {
  LaunchController({
    required this._store,
    required this._home,
    required this._listHome,
    this._folderExists = _exists,
    this._mainFolderOf = _mainFolder,
    this._pathExists = _anyAt,
    this._clock = DateTime.now,
    this._agents = _claudeOnly,
    this._missing = _noneMissing,
    this._claudeTrust = _trustUnknown,
    this._trustClaude = _trustNotWritten,
    this._realFolder = realFolder,
    this._owePollLimits = _oweNothing,
    this._values = WindowValues.defaults,
  });

  static void _oweNothing() {}

  /// The window's numbers in force, asked each time.
  final WindowValues Function() _values;
  int get _mostLaunches => _values()[WindowNumber.recentLaunches];

  final LaunchStore _store;
  final String _home;

  /// Told before the press on [setPollLimits] is written: the switch is a
  /// setting of the settings file too (`WindowController.owePollLimits`).
  final void Function() _owePollLimits;

  /// Names of the directories in [_home], dot ones included.
  final Future<List<String>> Function() _listHome;
  final bool Function(String folder) _folderExists;
  final String? Function(String folder) _mainFolderOf;

  /// Whether anything, a file or a folder, is at a path from the root.
  final bool Function(String path) _pathExists;
  final DateTime Function() _clock;
  final Future<List<AgentVendor>> Function() _agents;
  final Future<List<AgentVendor>> Function() _missing;

  /// [readClaudeTrust] in the app: whether Claude Code trusts a folder, null
  /// when that cannot be read.
  final Future<bool?> Function(String folder) _claudeTrust;

  /// [writeClaudeTrust] in the app: writes Claude Code's trust of a folder,
  /// true once it is written.
  final Future<bool> Function(String folder) _trustClaude;

  /// [realFolder] in the app: a folder with its links followed.
  final Future<String> Function(String folder) _realFolder;

  LaunchMemory _memory = const LaunchMemory();
  bool _writes = true;

  /// Whether the memory was read: when it was not, what stands here is
  /// nobody's choice.
  bool get remembers => _writes;

  /// Reads the memory; once ever, seeds the logins from the home and writes.
  /// A store that throws leaves an empty memory, seeded in this run only.
  Future<void> load() async {
    String? stored;
    try {
      stored = await _store.read();
    } catch (_) {
      _writes = false;
    }
    final memory = LaunchMemory.decode(stored);
    if (memory.seeded) {
      _memory = memory;
      notifyListeners();
    } else {
      _change(memory.withLogins(await _seed(), seeded: true));
    }
  }

  /// The home the window writes `~` for, as the helper writes a row's folder.
  String get home => _home;

  /// Whether [folder], from the root, is on the disk: asked of the folder a
  /// picker would open at, which may have gone since it was remembered.
  bool folderExists(String folder) => _folderExists(folder);

  /// The same folder in the main checkout when [folder], from the root, is
  /// in a linked git worktree; null outside one.
  String? mainFolderOf(String folder) => _mainFolderOf(folder);

  /// Whether [folder], from the root, is a project's own folder: see
  /// [isProjectFolder].
  bool isProject(String folder) =>
      isProjectFolder(folder, home: _home, exists: _pathExists);

  /// Whether Claude Code trusts [folder], from the root; null when its
  /// global file cannot say. See [claudeTrustsFolder].
  Future<bool?> claudeTrusts(String folder) => _claudeTrust(folder);

  /// Whether [folder], from the root, is the home, links followed and a
  /// slash at the end or not: the one folder Claude Code keeps no trust of.
  Future<bool> isHome(String folder) async =>
      await _realFolder(folder) == await _realFolder(_home);

  /// Writes Claude Code's trust of [folder], from the root, on the owner's
  /// press; true once Claude Code's file says it trusts it, read anew.
  /// False for the home, whose trust Claude Code does not keep. See
  /// [writeClaudeTrust].
  Future<bool> trustClaude(String folder) async =>
      !await isHome(folder) &&
      await _trustClaude(folder) &&
      await _claudeTrust(folder) == true;

  LaunchMemory get memory => _memory;

  List<LaunchLogin> get logins => _memory.logins;

  List<LaunchLogin> get shownLogins => [
    for (final login in _memory.logins)
      if (!login.hidden) login,
  ];

  /// Takes [directory] as the owner chose it, a slash at its end left off,
  /// and puts it before the shared login. Throws ArgumentError for a path
  /// that is not from the root.
  LoginAddition addLogin(String directory) {
    var path = directory;
    while (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (!path.startsWith('/')) {
      throw ArgumentError.value(directory, 'directory', 'not a path');
    }
    final login = LaunchLogin(directory: path);
    final word = login.word;
    if (word == null) return LoginAddition.noWord;
    if (_memory.logins.any((kept) => kept.word == word)) {
      return LoginAddition.taken;
    }
    final logins = [..._memory.logins];
    final shared = logins.indexWhere((kept) => kept.isShared);
    logins.insert(shared < 0 ? logins.length : shared, login);
    _change(_memory.withLogins(logins));
    return LoginAddition.added;
  }

  /// Not the shared one: there would be nothing to bring it back with. When
  /// [login] was the last one shown, the shared one is shown again.
  void removeLogin(LaunchLogin login) {
    if (login.isShared) return;
    final logins = [
      for (final kept in _memory.logins)
        if (kept.key != login.key) kept,
    ];
    if (logins.length == _memory.logins.length) return;
    if (logins.every((kept) => kept.hidden)) {
      final shared = logins.indexWhere((kept) => kept.isShared);
      if (shared >= 0) logins[shared] = LaunchLogin.shared;
    }
    _change(_memory.withLogins(logins));
  }

  /// Not the last shown one: a launch needs a login to start with.
  void setHidden(LaunchLogin login, bool hidden) {
    final index = _memory.logins.indexWhere((kept) => kept.key == login.key);
    if (index < 0 || _memory.logins[index].hidden == hidden) return;
    if (hidden && shownLogins.every((shown) => shown.key == login.key)) return;
    final logins = [..._memory.logins];
    logins[index] = logins[index].hiding(hidden);
    _change(_memory.withLogins(logins));
  }

  /// The owner's switch of [LaunchMemory.pollLimits].
  void setPollLimits(bool polls) {
    if (_memory.pollLimits == polls) return;
    _owePollLimits();
    _change(_memory.pollingLimits(polls));
  }

  /// The same as the settings file has it: nobody's press.
  void takePollLimits(bool polls) {
    if (_memory.pollLimits != polls) _change(_memory.pollingLimits(polls));
  }

  /// The recent folders of a new session: the folders launched in, as
  /// [launch_memory.recentFolders] gives them, at most [limit].
  List<String> recentFolders({int? limit}) => launch_memory.recentFolders(
    launches: _memory.launches,
    exists: _folderExists,
    limit: limit ?? _mostLaunches,
  );

  /// The owner launched Claude Code in [folder] under [login] now.
  void remember(String folder, LaunchLogin login) =>
      _change(_memory.launched(folder, login, _clock(), most: _mostLaunches));

  /// The owner launched codex in [folder] now.
  void rememberCodex(String folder) =>
      _change(_memory.launchedCodex(folder, _clock(), most: _mostLaunches));

  /// The agents a new session can start, Claude Code first: those whose
  /// program is on this Mac now, asked anew for every launch.
  Future<List<AgentVendor>> agents() => _agents();

  /// The agents looked for on this Mac and not found there now: see
  /// [missingAgents].
  Future<List<AgentVendor>> missing() => _missing();

  /// `.claude-auth-*` of the home by their word, a number read as a number,
  /// then the shared login. A home that cannot be listed gives the shared
  /// login alone.
  Future<List<LaunchLogin>> _seed() async {
    List<String> names;
    try {
      names = await _listHome();
    } catch (_) {
      names = const [];
    }
    final found = [
      for (final name in names)
        if (name.startsWith('.claude-auth-'))
          LaunchLogin(directory: _inHome(name)),
    ]..removeWhere((login) => login.word == null);
    found.sort((a, b) {
      final byWord = _naturally(a.word!, b.word!);
      return byWord != 0 ? byWord : a.key.compareTo(b.key);
    });
    final words = <String>{};
    return [
      for (final login in found)
        if (words.add(login.word!)) login,
      LaunchLogin.shared,
    ];
  }

  String _inHome(String name) =>
      _home.endsWith('/') ? '$_home$name' : '$_home/$name';

  void _change(LaunchMemory next) {
    _memory = next;
    notifyListeners();
    if (!_writes) return;
    unawaited(_store.write(next.encode()).onError((_, _) {}));
  }
}

bool _exists(String folder) => Directory(folder).existsSync();

bool _anyAt(String path) =>
    FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

String? _mainFolder(String folder) => console_link.mainFolderOf(
  folder,
  exists: _anyAt,
  read: (path) {
    try {
      return File(path).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  },
);

/// [a] before [b] as a person orders them: `c2` before `c10`.
int _naturally(String a, String b) {
  final left = _runs.allMatches(a).map((run) => run[0]!).toList();
  final right = _runs.allMatches(b).map((run) => run[0]!).toList();
  for (var index = 0; index < left.length && index < right.length; index++) {
    final order = _compareRuns(left[index], right[index]);
    if (order != 0) return order;
  }
  return left.length.compareTo(right.length);
}

int _compareRuns(String a, String b) {
  if (!_digits.hasMatch(a) || !_digits.hasMatch(b)) return a.compareTo(b);
  final x = a.replaceFirst(_leadingZeros, '');
  final y = b.replaceFirst(_leadingZeros, '');
  if (x.length != y.length) return x.length.compareTo(y.length);
  return x.compareTo(y);
}

final _runs = RegExp(r'[0-9]+|[^0-9]+');
final _digits = RegExp(r'^[0-9]+$');
final _leadingZeros = RegExp(r'^0+(?=[0-9])');

/// The names of the directories in [folder], dot ones included: what the
/// app hands [LaunchController] as `listHome`. A link to a directory
/// counts as one.
Future<List<String>> directoryNames(String folder) async => [
  await for (final entity in Directory(folder).list())
    if (entity is Directory) entity.path.split('/').last,
];

Future<List<AgentVendor>> _claudeOnly() async => const [AgentVendor.claude];

Future<List<AgentVendor>> _noneMissing() async => const [];

Future<bool?> _trustUnknown(String folder) async => null;

Future<bool> _trustNotWritten(String folder) async => false;

/// The agents whose program is on this Mac, Claude Code first: both are
/// asked at once, and only those found are offered, by the owner's word of
/// 2026-10-22, «claude / codex (только те, что есть на машине)». Neither
/// found leaves Claude Code: it is the launch the window always had, and
/// its console says why it failed.
Future<List<AgentVendor>> foundAgents({
  required Future<String?> Function() claude,
  required Future<String?> Function() codex,
}) async {
  final (inClaude, inCodex) = await (claude(), codex()).wait;
  final found = [
    if (inClaude != null) AgentVendor.claude,
    if (inCodex != null) AgentVendor.codex,
  ];
  return found.isEmpty ? const [AgentVendor.claude] : found;
}

/// The agents whose program is not on this Mac, of the two [foundAgents]
/// looks for. Unlike it, with neither found both are: «Settings → Agent
/// hooks» says so of their rows rather than «Installed», as the first launch
/// writes their hooks all the same.
Future<List<AgentVendor>> missingAgents({
  required Future<String?> Function() claude,
  required Future<String?> Function() codex,
}) async {
  final (inClaude, inCodex) = await (claude(), codex()).wait;
  return [
    if (inClaude == null) AgentVendor.claude,
    if (inCodex == null) AgentVendor.codex,
  ];
}
