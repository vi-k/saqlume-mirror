import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/model/agent_session.dart';
import '../core/model/window_values.dart';
import 'launch_login.dart';

/// One launch from the window: where, when, and the login Claude Code was
/// last launched with there ([login] is a [LaunchLogin.key]). A launch of
/// codex, which has no logins, keeps the login of the record it replaces,
/// and has none in a folder Claude Code was never launched in.
@immutable
final class LaunchRecord {
  const LaunchRecord({required this.folder, required this.at, this.login});

  final String folder;
  final DateTime at;
  final String? login;

  Map<String, Object?> toJson() => {
    'folder': folder,
    'at': at.toUtc().toIso8601String(),
    'login': ?login,
  };

  /// A record of the shape this build writes, or null: a folder from the
  /// root, a moment and a login's key, or no login at all.
  static LaunchRecord? fromJson(Object? value) {
    if (value is! Map) return null;
    final folder = value['folder'];
    final at = value['at'];
    final login = value['login'];
    if (folder is! String || !folder.startsWith('/')) return null;
    if (at is! String || (login != null && login is! String)) return null;
    final moment = DateTime.tryParse(at);
    if (moment == null) return null;
    return LaunchRecord(
      folder: folder,
      at: moment.toUtc(),
      login: login as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LaunchRecord &&
      other.folder == folder &&
      other.at == at &&
      other.login == login;

  @override
  int get hashCode => Object.hash(folder, at, login);

  @override
  String toString() =>
      'LaunchRecord($folder, $at, ${switch (login) {
        null => 'no login',
        '' => 'shared',
        final login => login,
      }})';
}

/// What the app remembers of launches, as one JSON string in the host's
/// defaults.
///
/// The app's own, like the window's layout: the logins the owner keeps, the
/// folders they launched in, the login they launched with last and the
/// agent. A value: every change makes a new one.
@immutable
final class LaunchMemory {
  const LaunchMemory({
    this.seeded = false,
    this.logins = const [],
    this.launches = const [],
    this.lastLogin,
    this.lastAgent = AgentVendor.claude,
    this.pollLimits = true,
  });

  /// Whether the logins were taken from the home once. They are never taken
  /// again: a login the owner removed stays removed.
  final bool seeded;
  final List<LaunchLogin> logins;

  /// Newest first, a folder once; how many, the owner sets
  /// ([WindowNumber.recentLaunches]).
  final List<LaunchRecord> launches;

  /// A [LaunchLogin.key].
  final String? lastLogin;

  /// The agent the window launched last: Claude Code or codex, what the
  /// dialog offers first next time. Claude Code until the first codex.
  final AgentVendor lastAgent;

  /// Whether the window has the logins' limits asked of `claude` and `codex`
  /// (task 385), and not only heard from the sessions.
  final bool pollLimits;

  Map<String, Object?> toJson() => {
    'seeded': seeded,
    'logins': [
      for (final login in logins)
        {'directory': login.directory, 'hidden': login.hidden},
    ],
    'launches': [for (final launch in launches) launch.toJson()],
    'last_login': ?lastLogin,
    if (lastAgent != AgentVendor.claude) 'last_agent': lastAgent.name,
    if (!pollLimits) 'poll_limits': false,
  };

  String encode() => jsonEncode(toJson());

  /// Null, garbage or another shape → an empty, unseeded memory.
  ///
  /// Never throws: the window has to come up whatever was written last time.
  /// An empty memory is seeded again, which is all a lost one can be.
  static LaunchMemory decode(String? text) {
    if (text == null || text.isEmpty) return const LaunchMemory();
    try {
      return fromJson(jsonDecode(text));
    } on FormatException {
      return const LaunchMemory();
    }
  }

  /// As much of a stored memory as this build understands.
  ///
  /// A login or a launch of another shape is dropped, and so is one said
  /// twice: a folder a second time, a login whose word another login already
  /// has. A seeded memory always has the shared login, and shows it when it
  /// would show nothing else, since a launch needs one login to start with.
  static LaunchMemory fromJson(Object? value) {
    if (value is! Map) return const LaunchMemory();
    final seeded = value['seeded'];
    final storedLogins = value['logins'];
    final storedLaunches = value['launches'];
    if (seeded is! bool || storedLogins is! List || storedLaunches is! List) {
      return const LaunchMemory();
    }
    final logins = <LaunchLogin>[];
    final words = <String>{};
    for (final stored in storedLogins) {
      final login = _loginFromJson(stored);
      if (login == null || logins.any((kept) => kept.key == login.key)) {
        continue;
      }
      final word = login.word;
      if (word != null && !words.add(word)) continue;
      logins.add(login);
    }
    if (seeded) {
      if (!logins.any((login) => login.isShared)) {
        logins.add(LaunchLogin.shared);
      }
      if (logins.every((login) => login.hidden)) {
        final shared = logins.indexWhere((login) => login.isShared);
        logins[shared] = LaunchLogin.shared;
      }
    }
    final launches = <LaunchRecord>[];
    for (final stored in storedLaunches) {
      final launch = LaunchRecord.fromJson(stored);
      if (launch == null ||
          launches.any((kept) => kept.folder == launch.folder)) {
        continue;
      }
      launches.add(launch);
      if (launches.length == WindowNumber.recentLaunches.most) break;
    }
    final lastLogin = value['last_login'];
    return LaunchMemory(
      seeded: seeded,
      logins: List.unmodifiable(logins),
      launches: List.unmodifiable(launches),
      lastLogin: lastLogin is String ? lastLogin : null,
      // An agent this build does not launch is Claude Code.
      lastAgent: value['last_agent'] == AgentVendor.codex.name
          ? AgentVendor.codex
          : AgentVendor.claude,
      pollLimits: value['poll_limits'] != false,
    );
  }

  static LaunchLogin? _loginFromJson(Object? value) {
    if (value is! Map) return null;
    final directory = value['directory'];
    final hidden = value['hidden'];
    if (hidden is! bool) return null;
    if (directory == null) return LaunchLogin(hidden: hidden);
    if (directory is! String || !directory.startsWith('/')) return null;
    if (loginWord(directory) == null) return null;
    return LaunchLogin(directory: directory, hidden: hidden);
  }

  /// Claude Code launched in [folder] [at] under [login]: first in
  /// [launches], its older record gone, the list cut to [most];
  /// [lastLogin] = login.key, [lastAgent] Claude Code.
  LaunchMemory launched(
    String folder,
    LaunchLogin login,
    DateTime at, {
    int? most,
  }) => _first(
    LaunchRecord(folder: folder, at: at.toUtc(), login: login.key),
    most: most,
    lastLogin: login.key,
    lastAgent: AgentVendor.claude,
  );

  /// Codex launched in [folder] [at]: first in [launches] as [launched]
  /// puts Claude Code, with the login of the folder's older record, and
  /// [lastAgent] codex. [lastLogin] stays: codex has no logins.
  LaunchMemory launchedCodex(String folder, DateTime at, {int? most}) => _first(
    LaunchRecord(
      folder: folder,
      at: at.toUtc(),
      login: launches
          .where((launch) => launch.folder == folder)
          .firstOrNull
          ?.login,
    ),
    most: most,
    lastLogin: lastLogin,
    lastAgent: AgentVendor.codex,
  );

  LaunchMemory _first(
    LaunchRecord record, {
    int? most,
    required String? lastLogin,
    required AgentVendor lastAgent,
  }) => LaunchMemory(
    seeded: seeded,
    logins: logins,
    launches: List.unmodifiable(
      [
        record,
        for (final launch in launches)
          if (launch.folder != record.folder) launch,
      ].take(most ?? WindowNumber.recentLaunches.byDefault),
    ),
    lastLogin: lastLogin,
    lastAgent: lastAgent,
    pollLimits: pollLimits,
  );

  LaunchMemory withLogins(List<LaunchLogin> logins, {bool? seeded}) =>
      LaunchMemory(
        seeded: seeded ?? this.seeded,
        logins: List.unmodifiable(logins),
        launches: launches,
        lastLogin: lastLogin,
        lastAgent: lastAgent,
        pollLimits: pollLimits,
      );

  LaunchMemory pollingLimits(bool polls) => LaunchMemory(
    seeded: seeded,
    logins: logins,
    launches: launches,
    lastLogin: lastLogin,
    lastAgent: lastAgent,
    pollLimits: polls,
  );
}

/// Recent folders for a new session: the folders of [launches], the ones
/// the owner chose for a session started from the window, newest first, a
/// folder once, those [exists] denies left out, at most [limit]. [exists]
/// is asked once a folder, and only until [limit] folders are found.
///
/// The folders of the panel's rows are not among them: a session moves
/// into a worktree of its own, and the list filled with them. The owner on
/// 2026-11-22: «сейчас вижу, что в списке последних папок много worktree.
/// добавляй туда только папки, которые пользователь сам выбирает».
List<String> recentFolders({
  required List<LaunchRecord> launches,
  required bool Function(String folder) exists,
  int limit = 10,
}) {
  // By time, newest first, and by place in the list where two say the same:
  // the sort does not keep an order of its own.
  final order = [for (var index = 0; index < launches.length; index++) index]
    ..sort((a, b) {
      final byTime = launches[b].at.compareTo(launches[a].at);
      return byTime != 0 ? byTime : a.compareTo(b);
    });
  final seen = <String>{};
  final folders = <String>[];
  for (final index in order) {
    if (folders.length == limit) break;
    final folder = launches[index].folder;
    if (!seen.add(folder) || !exists(folder)) continue;
    folders.add(folder);
  }
  return folders;
}
