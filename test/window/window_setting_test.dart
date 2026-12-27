import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/window/window_layout.dart';
import 'package:saqlume/window/window_settings.dart';

/// The window's own settings as the settings file has them (task 561): the
/// keys, the values and the names in the lists are the helper's, whose tests
/// read the same fixtures.
void main() {
  final first = (layout: WindowLayout.initial, pollLimits: true);
  final sent = {
    for (final line in File(
      'protocol/fixtures/requests/change_setting.jsonl',
    ).readAsLinesSync())
      if ((jsonDecode(line) as Map)['payload']
          case {'key': final String key, 'value': final Object value}
          when WindowSetting.named(key) != null)
        key: value,
  };

  test('the first layout has what the helper has by default', () {
    expect(
      {
        for (final setting in WindowSetting.all)
          setting.key: setting.read(first),
      },
      jsonDecode(
        File('protocol/fixtures/window-setting-defaults.json')
            .readAsStringSync(),
      ),
    );
  });

  test('each value of the helper is laid and read back as it was', () {
    expect(sent.keys.toSet(), {
      for (final setting in WindowSetting.all) setting.key,
    });
    for (final MapEntry(:key, :value) in sent.entries) {
      final setting = WindowSetting.named(key)!;
      final laid = setting.laid(first, value);
      expect(setting.read(laid), value, reason: key);
      expect(setting.differs(first, laid), isTrue, reason: key);
      for (final other in WindowSetting.all) {
        if (other.key != key) {
          expect(other.differs(first, laid), isFalse, reason: other.key);
        }
      }
      // Kept in the layout as it stands, and laid again it is no change.
      final stored = (
        layout: WindowLayout.decode(laid.layout.encode())!,
        pollLimits: laid.pollLimits,
      );
      expect(setting.read(stored), value, reason: key);
      expect(identical(setting.laid(laid, value), laid), isTrue, reason: key);
    }
  });

  test('they stand where the window reads them', () {
    var copy = first;
    for (final MapEntry(:key, :value) in sent.entries) {
      copy = WindowSetting.named(key)!.laid(copy, value);
    }
    final layout = copy.layout;
    expect(copy.pollLimits, isFalse);
    expect(layout.sendDelay, const Duration(seconds: 5));
    expect(layout.signsMove, isFalse);
    expect(layout.signStyle, SignStyle.cups);
    expect(layout.consoleFont, 'Fira Code');
    expect((layout.consoleWeight, layout.consoleBold), (300, 700));
    expect(layout.codeEditor, 'zed');
    expect(layout.actionLog, isFalse);
    expect(layout.sessionHeading.shown.first, SessionHeadingPart.branch);
    expect(
      layout.sessionHeading.shown,
      isNot(contains(SessionHeadingPart.process)),
    );
    expect(layout.sessionHeading.hiddenItems, {
      StatusBarItem.limits,
      StatusBarItem.heat,
    });
    expect(layout.sessionHeading.exactTimes, isTrue);
    expect(
      [
        for (final row in layout.chartRows)
          (row.id, row.shown, row.charts?.left, row.charts?.right),
      ],
      [
        ('charts3', true, 'lid', 'thermal'),
        ('charts1', true, 'processor', null),
        ('charts2', false, 'network', 'swap'),
        ('charts4', true, 'memory', 'swap'),
        ('charts5', false, null, null),
        ('charts6', false, null, null),
      ],
    );
  });

  test('what is no value of a setting changes nothing', () {
    for (final setting in WindowSetting.all) {
      for (final odd in [
        null,
        'neither',
        77,
        3.5,
        -1,
        {},
        [1],
      ]) {
        if (odd is String &&
            setting.read(first) is String &&
            setting != WindowSetting.signStyle) {
          continue;
        }
        expect(
          identical(setting.laid(first, odd), first),
          isTrue,
          reason: '${setting.key} $odd',
        );
      }
    }
    expect(
      WindowSetting.sendDelay.read(WindowSetting.sendDelay.laid(first, 2.0)),
      2,
    );
  });

  /// A part of a later helper is passed over, one it leaves out stands where
  /// it does for everybody.
  test('a list of another build is read by what is known of it', () {
    final laid = WindowSetting.headingParts.laid(first, [
      'branch',
      'mood',
      '-state',
    ]);
    expect(laid.layout.sessionHeading.shown.first, SessionHeadingPart.branch);
    expect(laid.layout.sessionHeading.parts, hasLength(8));
  });

  /// The settings page names a fraction of a second rounded up.
  test('a fraction of a second is said as the settings page says it', () {
    expect(
      WindowSetting.sendDelay.read((
        layout: WindowLayout.initial.withSendDelay(
          const Duration(milliseconds: 1500),
        ),
        pollLimits: true,
      )),
      2,
    );
  });
}
