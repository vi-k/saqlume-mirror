import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/model/agent_session.dart';
import '../tracker/tracker_model.dart' show TrackerTypeKey;

export 'action_log_files.dart';

part 'owner_action.dart';

/// Puts one line of the journal where it is kept.
typedef ActionLogWriter = FutureOr<void> Function(String line);

/// The window's journal of the owner's actions (tasks 355 and 356): what they
/// pressed and opened, when and over which session, so that a session that
/// looks for the cause of a bug reads what came before it, and «did I type
/// this or press a suggestion?» is answered by a file. No text the owner
/// typed and no name of theirs is in it but at a press on a suggestion
/// ([Act]). It goes nowhere until the app gives it a writer ([writeTo]): a
/// test writes nothing of the user's.
final actionLog = ActionLog();

/// See [actionLog].
///
/// A line is taken at the press and written in the background, one after
/// another in the order of the presses. A line that cannot be written is
/// dropped: the press it tells of has worked all the same.
final class ActionLog {
  ActionLog({this._clock = DateTime.now});

  final DateTime Function() _clock;

  /// Whether the owner keeps the journal (`WindowLayout.actionLog`). What was
  /// pressed before it was turned off is still written.
  bool enabled = true;

  /// The longest text a field keeps; the rest is cut, with `…` after it. One
  /// line is so never longer than a file of the journal.
  static const longest = 16000;

  ActionLogWriter? _write;
  void Function(Object error)? _onFailure;

  /// The lines taken and not handed to [_write] yet, oldest first.
  var _waiting = Queue<String>();

  /// Their writing, while it goes.
  Future<void>? _writing;

  /// Writes from now on with [write], or nowhere with null. [onFailure] hears
  /// of the first failure after a line that was written, not of each one
  /// a full disk gives.
  void writeTo(
    ActionLogWriter? write, {
    void Function(Object error)? onFailure,
  }) {
    _write = write;
    _onFailure = onFailure;
    _waiting = Queue();
    _writing = null;
  }

  /// What the centre shows now, written under every line; the window says it
  /// ([ActScene]). Asked at each action and of nothing else.
  ActScene? Function()? scene;

  /// Writes [action] down, as it happens now.
  void acted(Act action) => _take(action.action.event, () => action._fields);

  /// Writes down a press on a suggestion, the one line with the owner's
  /// words in it: the name of [session] and the suggestion's [text] (task
  /// 355). [how] says whether it was sent or put into the prompt, and
  /// [offeredBy] whose it was.
  void suggestionPressed(
    AgentSession session,
    String text, {
    required Enum place,
    required Enum how,
    required Enum offeredBy,
  }) => _take(
    'suggestion_pressed',
    () => {
      'place': ?_word(place),
      'how': ?_word(how),
      'offered_by': ?_word(offeredBy),
      'agent': agentVendorToJson(session.vendor),
      'session_id': session.knownConversationId ?? session.threadId,
      'row_id': session.id,
      // As the window shows it, and nothing for a session with no name.
      'session_name': session.forgottenName ?? session.name,
      'text': text,
    },
  );

  /// Writes down that [event] happened now, with what [fields] say of it.
  /// For the cases of the journal itself: the app's lines come by [acted]
  /// and [suggestionPressed], which take no loose word.
  @visibleForTesting
  void record(String event, Map<String, Object?> fields) =>
      _take(event, () => fields);

  /// The line of [event], with the words, whole numbers, yes and no of
  /// [fields]. Anything else is left out, and what throws as it is read
  /// leaves the line without it: nothing here can fail the press it tells
  /// of.
  ///
  /// Every line has `timestamp` and `event`. The names the fields share:
  /// `place`, where in the window it was pressed; `session_id`, the
  /// conversation as its agent names it, and `row_id`, the session's row
  /// (`AgentSession.id`).
  void _take(String event, Map<String, Object?> Function() fields) {
    if (!enabled || _write == null) return;
    Map<String, Object?> read(Map<String, Object?>? Function() from) {
      try {
        return from() ?? const {};
      } on Object {
        return const {};
      }
    }

    _waiting.add(
      jsonEncode({
        'timestamp': _clock().toUtc().toIso8601String(),
        'event': event,
        for (final MapEntry(:key, :value) in [
          ...read(fields).entries,
          ...read(() => scene?.call()?._fields).entries,
        ])
          if (value is String)
            key: _cut(value)
          else if (value is int || value is bool)
            key: value,
      }),
    );
    _writing ??= _writeWaiting();
  }

  static String _cut(String text) {
    if (text.length <= longest) return text;
    // Never between the two halves of one character.
    final pair = text.codeUnitAt(longest - 1) & 0xFC00 == 0xD800;
    return '${text.substring(0, pair ? longest - 1 : longest)}…';
  }

  Future<void> _writeWaiting() async {
    // Its own, not those [writeTo] put in their place since.
    final (waiting, write, onFailure) = (_waiting, _write!, _onFailure);
    while (waiting.isNotEmpty) {
      final line = waiting.removeFirst();
      try {
        // Waited for even when it throws at once: [_writing] is set by then.
        await Future.sync(() => write(line));
        _failing = false;
      } on Object catch (error) {
        if (!_failing) onFailure?.call(error);
        _failing = true;
      }
    }
    if (identical(waiting, _waiting)) _writing = null;
  }

  /// Whether the last line written failed.
  var _failing = false;

  /// Once everything recorded so far is written, or has failed to be.
  Future<void> flush() => _writing ?? Future.value();

  /// [flush], and nothing more is written for good: the app's data goes to
  /// the Trash, and the folder must not come back with a line.
  Future<void> stop() {
    final written = flush();
    _write = null;
    return written;
  }
}
