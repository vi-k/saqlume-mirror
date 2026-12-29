import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/shortcut.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';

/// The window and the helper know the same values by the same defaults and
/// limits: the helper's tests hold its catalogue to these files (task 564).
void main() {
  Map<String, Object?> fixture(String name) =>
      jsonDecode(File('protocol/fixtures/$name').readAsStringSync())
          as Map<String, Object?>;

  test('the numbers are the helper\'s', () {
    expect({
      for (final number in WindowNumber.values)
        number.key: {
          'default': number.byDefault,
          'from': number.least,
          'to': number.most,
        },
      AnalyticsPeriod.key: {
        'default': AnalyticsPeriod.byDefault.word,
        'options': [for (final period in AnalyticsPeriod.values) period.word],
      },
      WindowDensity.key: {
        'default': WindowDensity.byDefault.name,
        'options': [for (final density in WindowDensity.values) density.name],
      },
      SessionOpening.key: {
        'default': SessionOpening.byDefault.name,
        'options': [for (final opening in SessionOpening.values) opening.name],
      },
      for (final place in HeldPlace.values)
        place.key: {
          'default': place.byDefault.name,
          'options': [for (final view in HeldView.values) view.name],
        },
    }, fixture('window-values.json'));
  });

  group('the shortcuts are the helper\'s', () {
    for (final (name, system) in [
      ('mac', PlacesSystem.macos),
      ('linux', PlacesSystem.linux),
    ]) {
      test('on $name', () {
        debugKeysSystem = system;
        addTearDown(() => debugKeysSystem = null);
        final defaults =
            (fixture('shortcuts.json')[name]! as Map)['defaults'] as Map;
        expect({
          for (final action in WindowAction.values) action.key,
        }, defaults.keys.toSet());
        for (final action in WindowAction.values) {
          expect(
            action.byDefault,
            Shortcut.parse(defaults[action.key]! as String),
            reason: action.key,
          );
        }
      });
    }
  });

  test('what is said is in force, and the default for the rest', () {
    final values = WindowValues.fromJson({
      'pointer.tip_wait': 0,
      'limits.every': 30,
      'tracker.analytics_period': 'all',
      'window.density': 'tight',
      'sessions.open_on': 'conversation',
      'tracker.view_in_conversation_tasks': 'line',
      'tracker.view_in_conversation_epic': 'full',
      'tracker.view_in_progress': 'full',
      'tracker.view_in_epic': 'line',
      'keys.new_session': 'shift+cmd+f3',
      'keys.terminal': '',
    })!;
    expect(values[WindowNumber.tipWait], 0);
    expect(values.time(WindowNumber.limitsEvery), const Duration(minutes: 30));
    expect(values[WindowNumber.cardWait], 250);
    expect(values.analyticsPeriod, AnalyticsPeriod.all);
    expect(values.density, WindowDensity.tight);
    expect(values.sessionOpening, SessionOpening.conversation);
    expect(values.conversationView(epic: false), HeldView.line);
    expect(values.conversationView(epic: true), HeldView.full);
    expect(values.workingView, HeldView.full);
    expect(values.epicView, HeldView.line);
    expect(
      values.keys(WindowAction.newSession),
      const Shortcut('f3', shift: true, command: true),
    );
    expect(values.keys(WindowAction.terminal), isNull);
    expect(values.keys(WindowAction.history), WindowAction.history.byDefault);
  });

  test('a value of another helper that is none here leaves the default', () {
    final values = WindowValues.fromJson({
      'pointer.tip_wait': 3001,
      'pointer.card_wait': '100',
      'limits.every': 4,
      'limits.on_return': 7,
      'tracker.analytics_period': 'a_year',
      'window.density': 'airy',
      'sessions.open_on': 1,
      'tracker.view_in_conversation_tasks': 'grid',
      'tracker.view_in_conversation_epic': 1,
      'tracker.view_in_progress': 'by_tasks',
      'tracker.view_in_epic': 2,
      'keys.new_session': 'cmd+home',
      'keys.new_terminal': 5,
      'keys.of_later': 'cmd+l',
    })!;
    expect(values[WindowNumber.tipWait], 600);
    expect(values[WindowNumber.cardWait], 250);
    expect(values[WindowNumber.limitsEvery], 14);
    expect(values[WindowNumber.limitsOnReturn], 7);
    expect(values.analyticsPeriod, AnalyticsPeriod.month);
    expect(values.density, WindowDensity.usual);
    expect(values.sessionOpening, SessionOpening.console);
    expect(values.conversationView(epic: false), HeldView.full);
    expect(values.conversationView(epic: true), HeldView.compact);
    expect(values.workingView, HeldView.compact);
    expect(values.epicView, HeldView.compact);
    for (final action in [WindowAction.newSession, WindowAction.newTerminal]) {
      expect(values.keys(action), action.byDefault);
    }
    expect(WindowValues.fromJson(null), isNull);
    expect(WindowValues.fromJson(const <Object?>[]), isNull);
  });

  test('a shortcut is said in the system\'s own way', () {
    const shortcut = Shortcut('r', control: true, alt: true, shift: true);
    const command = Shortcut('f3', alt: true, command: true);
    addTearDown(() => debugKeysSystem = null);
    debugKeysSystem = PlacesSystem.macos;
    expect(shortcut.said, '⌃⌥⇧R');
    expect(command.said, '⌥⌘F3');
    debugKeysSystem = PlacesSystem.linux;
    expect(shortcut.said, 'Ctrl+Alt+Shift+R');
  });

  test('every key a shortcut may have is on the keyboard', () {
    final keys = [
      for (var letter = 0; letter < 26; letter++)
        String.fromCharCode('a'.codeUnitAt(0) + letter),
      for (var digit = 0; digit < 10; digit++) '$digit',
      for (var number = 1; number <= 12; number++) 'f$number',
    ];
    for (final key in keys) {
      final shortcut = Shortcut.parse('cmd+$key')!;
      expect(shortcut.logical.keyLabel, key.toUpperCase());
      expect(shortcut.physical.debugName, switch (key) {
        _ when key.length > 1 => key.toUpperCase(),
        _ when int.tryParse(key) != null => 'Digit $key',
        _ => 'Key ${key.toUpperCase()}',
      });
    }
  });
}
