import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app/app_controller.dart';
import '../core/ipc/helper_client.dart';
import '../core/model/window_values.dart';
import '../launch/launch_controller.dart';
import 'window_controller.dart';
import 'window_settings.dart';

/// Holds the window's copy of its settings and the settings file together
/// (task 561).
///
/// The window draws by its copy alone, so it comes up right with no helper
/// and goes on without one. On each connection the two settle what each has:
/// the presses made meanwhile are written, what somebody else changed comes
/// back, and the first time ever the file takes over what the window kept.
/// Then a press goes to the file at once, and a change by a session or a hand
/// in the file comes with a snapshot.
///
/// A press is owed ([WindowLayout.settingsOwed]) until the helper says it is
/// written, and nothing the helper says is laid over one that is.
final class WindowSettingsSync {
  WindowSettingsSync({
    required this._client,
    required this._controller,
    required this._window,
    required this._launches,
    required this._note,
    this._again = const Duration(minutes: 1),
  }) {
    _sources = Listenable.merge([_controller, _window, _launches])
      ..addListener(_follow);
    _follow();
  }

  final HelperClient _client;
  final AppController _controller;
  final WindowController _window;
  final LaunchController _launches;

  /// Where a refusal is told, once for as long as it stays the same.
  final void Function(String line) _note;

  /// How long after a refusal the two settle again. By the clock: with the
  /// monitoring off no snapshot comes to try again on.
  final Duration _again;

  late final Listenable _sources;

  /// Goes up with each connection lost, so an answer of one says nothing of
  /// the next.
  var _connection = 0;
  var _connected = false;

  /// The helper on this connection has said what is in force.
  var _settled = false;
  var _settling = false;

  /// The helper is of before the settings file kept these.
  var _unknown = false;
  Timer? _retry;
  String? _noted;

  /// The keys whose press is on its way.
  final _sending = <String>{};

  /// What the last snapshot read said, itself: it is laid once, or a press
  /// written since would be taken back by it.
  Map<String, Object?>? _heard;

  void dispose() {
    _sources.removeListener(_follow);
    _lost();
  }

  void _lost() {
    _connection += 1;
    _connected = _settled = _settling = _unknown = false;
    _sending.clear();
    _retry?.cancel();
    _retry = null;
  }

  void _follow() {
    if (!_controller.isConnected) {
      if (_connected) _lost();
      return;
    }
    _connected = true;
    // A layout nobody arranged yet takes its rows of charts from the first
    // snapshot (`WindowController.seedFrom`): settled before, they would be
    // moved into the file as the defaults they are not.
    if (_unknown || !_window.layout.arranged) return;
    if (!_settled) {
      if (!_settling && _retry == null) unawaited(_settle());
      return;
    }
    final said = _controller.snapshot?.windowSettings;
    if (said != null && !identical(said, _heard)) {
      _heard = said;
      _lay(said, _controller.snapshot?.windowValues);
    }
    if (_settling || _retry != null) return;
    for (final key in _window.layout.settingsOwed.keys) {
      if (!_sending.contains(key)) unawaited(_send(key));
    }
  }

  WindowSettingsCopy get _copy =>
      (layout: _window.layout, pollLimits: _launches.memory.pollLimits);

  Future<void> _settle() async {
    final connection = _connection;
    _settling = true;
    final copy = _copy;
    final owed = copy.layout.settingsOwed;
    // A memory that could not be read holds nobody's choice to move.
    final remembers = _window.remembers && _launches.remembers;
    try {
      final answer = await _client.request<Map<String, Object?>>(
        type: 'settle_window_settings',
        payload: {
          if (remembers)
            'values': {
              for (final setting in WindowSetting.all)
                setting.key: setting.read(copy),
            },
          'owed': [
            for (final MapEntry(:key, value: at) in owed.entries)
              if (WindowSetting.named(key) case final setting?)
                {'key': key, 'value': setting.read(copy), 'at_ms': at},
          ],
        },
      );
      if (connection != _connection) return;
      _settling = false;
      _settled = true;
      _noted = null;
      // What it had said before this answer is older than the answer.
      _heard = _controller.snapshot?.windowSettings;
      if (answer['values'] case final Map<String, Object?> values) {
        _lay(
          values,
          WindowValues.fromJson(answer['window_values']),
          paid: owed,
        );
      }
      _follow();
    } on Object catch (error) {
      if (connection != _connection) return;
      _settling = false;
      if (error is HelperProtocolException && error.code == 'unknown_request') {
        _unknown = true;
        return;
      }
      _refused(error);
    }
  }

  Future<void> _send(String key) async {
    final setting = WindowSetting.named(key);
    final connection = _connection;
    _sending.add(key);
    // The switch of the limits is owed before it is turned
    // (`WindowController.owePollLimits`): read now, it is what it was.
    await null;
    if (connection != _connection) return;
    final at = _window.layout.settingsOwed[key];
    if (at == null || setting == null) {
      _sending.remove(key);
      // Of a later build that was here: nobody else will take it off.
      if (at != null) {
        _window.takeSettings((layout) => layout, paid: {key: at});
      }
      return;
    }
    try {
      await _client.request<Map<String, Object?>>(
        type: 'change_setting',
        payload: {'key': key, 'value': setting.read(_copy)},
      );
      if (connection != _connection) return;
      _sending.remove(key);
      _noted = null;
      _window.takeSettings((layout) => layout, paid: {key: at});
      // Pressed again meanwhile.
      _follow();
    } on Object catch (error) {
      if (connection != _connection) return;
      _sending.remove(key);
      _refused(error);
    }
  }

  /// The press stays owed and the setting works in the window; the two
  /// settle again in a while, which writes it unless it was changed since.
  void _refused(Object error) {
    final why = error is HelperProtocolException ? error.code : '$error';
    if (why != _noted) _note('window settings not written: $why');
    _noted = why;
    final connection = _connection;
    _retry ??= Timer(_again, () {
      _retry = null;
      if (connection == _connection) unawaited(_settle());
    });
  }

  /// [settings] over the copy, but for the presses still owed once [paid] are
  /// taken off, and [values], which nobody presses; none from a helper that
  /// has none, and the window keeps its own.
  void _lay(
    Map<String, Object?> settings,
    WindowValues? values, {
    Map<String, int> paid = const {},
  }) {
    final owed = _window.layout.paid(paid).settingsOwed;
    var next = _copy;
    for (final MapEntry(:key, :value) in settings.entries) {
      if (owed.containsKey(key)) continue;
      next = WindowSetting.named(key)?.laid(next, value) ?? next;
    }
    final pollLimits = next.pollLimits;
    final layout = values == null || values == next.layout.values
        ? next.layout
        : next.layout.withValues(values);
    // Each snapshot comes here, and nearly none says anything new.
    if (paid.isNotEmpty || !identical(layout, _window.layout)) {
      _window.takeSettings((_) => layout, paid: paid);
    }
    _launches.takePollLimits(pollLimits);
  }
}
