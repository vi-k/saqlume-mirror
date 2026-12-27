import 'dart:io';

import 'package:flutter/foundation.dart';

import '../console/project_history.dart' show projectOf;
import '../tracker/task_send.dart';

/// The project of the session the centre shows, and where that session is:
/// the console or the page in the centre says it ([show]), and the blocks of
/// the panels follow it.
final class ShownProject extends ChangeNotifier {
  String? _project;
  String? _folder;
  String? _job;
  TaskSend? _send;

  /// Records that the centre shows a console of an agent's job in
  /// [project], whose session [send] takes a task to; null when it shows no
  /// such console. The panel's blocks follow only the open session: the
  /// owner's word of 2026-10-30, «ToDo должен показывать только из открытой
  /// сессии».
  ///
  /// [folder] is the console's own, which may be a worktree of [project],
  /// and [job] its background job of Claude Code: the Git block follows the
  /// checkout the session is in. See
  /// `docs/records/2026-11-06-git-block-design.md`.
  void show(String? project, {String? folder, String? job, TaskSend? send}) {
    if (project == null) {
      send = null;
      folder = null;
      job = null;
    }
    if (_project == project &&
        _folder == folder &&
        _job == job &&
        _send == send) {
      return;
    }
    _project = project;
    _folder = folder;
    _job = job;
    _send = send;
    notifyListeners();
  }

  /// The project of the console the centre shows.
  String? get project => _project;

  /// [project] as the helper names the project of a queue (`QueueProject`
  /// there): its main checkout with no link on the way (task 544).
  String? get queueProject {
    final project = _project;
    if (project == null) return null;
    if (_queueProject case (:final of, :final root) when of == project) {
      return root;
    }
    final root = _realPath(projectOf(_realPath(project)));
    _queueProject = (of: project, root: root);
    return root;
  }

  ({String of, String root})? _queueProject;

  static String _realPath(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return path;
    }
  }

  /// The folder of the console the centre shows, as the console read it:
  /// where the session started, or the folder of the conversation shown.
  String? get folder => _folder;

  /// The background job of Claude Code the console the centre shows
  /// attaches to; null for codex.
  String? get job => _job;

  /// Takes a task to the session of [project], as `TrackerRows.onSend`.
  TaskSend? get send => _send;
}
