import 'dart:convert';
import 'dart:io';

import '../console/session_heading.dart';
import '../core/model/settings.dart';
import '../core/model/sign_style.dart';
import '../panel/block_arrangement.dart';
import 'colour_words.dart';
import 'window_layout.dart';

/// Where the window keeps its copy of its settings: the layout, but for the
/// check of the limits, which the launch memory keeps.
typedef WindowSettingsCopy = ({WindowLayout layout, bool pollLimits});

/// A setting of the settings file the window itself lives by (task 561): its
/// key in the helper's catalogue, and how its value is read from the window's
/// copy and laid over it.
///
/// The keys, the values and the names in the lists are checked against the
/// helper's by `protocol/fixtures/requests/change_setting.jsonl` and
/// `protocol/fixtures/window-setting-defaults.json`.
final class WindowSetting {
  const WindowSetting._(this.key, this._read, this._lay);

  final String key;
  final Object Function(WindowSettingsCopy copy) _read;
  final WindowSettingsCopy? Function(WindowSettingsCopy copy, Object value)
  _lay;

  /// Its value in [copy], as the settings file has it.
  Object read(WindowSettingsCopy copy) => _read(copy);

  /// [copy] with this one at [value]; as it was when that is no value of it,
  /// or the same as it has.
  WindowSettingsCopy laid(WindowSettingsCopy copy, Object? value) {
    if (value == null) return copy;
    final next = _lay(copy, value);
    return next != null && differs(copy, next) ? next : copy;
  }

  /// Whether it is one thing in [a] and another in [b].
  bool differs(WindowSettingsCopy a, WindowSettingsCopy b) =>
      jsonEncode(_read(a)) != jsonEncode(_read(b));

  /// In whole seconds, as the settings page names it: a fraction of an
  /// earlier build is shown there rounded up.
  static final sendDelay = WindowSetting._(
    'conversation.send_delay',
    (copy) => (copy.layout.sendDelay.inMilliseconds / 1000).ceil(),
    (copy, value) => switch (_whole(value)) {
      final seconds?
          when seconds >= 0 &&
              seconds <= WindowLayout.sendDelayMost.inSeconds =>
        copy._with(copy.layout.withSendDelay(Duration(seconds: seconds))),
      _ => null,
    },
  );

  static final signsMove = _flag(
    'signs.move',
    (layout) => layout.signsMove,
    (layout, on) => layout.withSignsMove(on),
  );

  static final reviewsShown = _flag(
    'reviews.show',
    (layout) => layout.reviewsShown,
    (layout, on) => layout.withReviewsShown(on),
  );

  static final signStyle = WindowSetting._(
    'signs.style',
    (copy) => copy.layout.signStyle.name,
    (copy, value) => switch (SignStyle.values.asNameMap()[value]) {
      final style? => copy._with(copy.layout.withSignStyle(style)),
      null => null,
    },
  );

  static final consoleFont = _text(
    'console.font',
    (layout) => layout.consoleFont,
    (layout, font) => layout.withConsoleFont(font),
  );

  static final consoleWeight = _weight(
    'console.weight',
    unset: 400,
    (layout) => layout.consoleWeight,
    (layout, weight) => layout.withConsoleWeight(weight),
  );

  static final consoleBold = _weight(
    'console.bold_weight',
    unset: 0,
    (layout) => layout.consoleBold,
    (layout, weight) => layout.withConsoleBold(weight),
  );

  static final codeEditor = _text(
    'code.editor',
    (layout) => layout.codeEditor,
    (layout, id) => layout.withCodeEditor(id),
  );

  static final actionLog = _flag(
    'actions.journal',
    (layout) => layout.actionLog,
    (layout, on) => layout.withActionLog(on),
  );

  static final pollLimits = WindowSetting._(
    'limits.check',
    (copy) => copy.pollLimits,
    (copy, value) =>
        value is bool ? (layout: copy.layout, pollLimits: value) : null,
  );

  static final headingParts = _list(
    'status_bar.session',
    (layout) => [
      for (final choice in layout.sessionHeading.parts)
        _said(_partNames[choice.part]!, shown: choice.shown),
    ],
    (layout, words) => layout.withSessionHeading(
      layout.sessionHeading.copyWith(
        parts: [
          for (final word in words)
            if (_partNames.keyOf(_named(word)) case final part?)
              (part: part, shown: _isShown(word)),
        ],
      ),
    ),
  );

  static final statusItems = _list(
    'status_bar.right',
    (layout) => [
      for (final choice in layout.sessionHeading.items)
        _said(_itemNames[choice.item]!, shown: choice.shown),
    ],
    (layout, words) => layout.withSessionHeading(
      layout.sessionHeading.copyWith(
        items: [
          for (final word in words)
            if (_itemNames.keyOf(_named(word)) case final item?)
              (item: item, shown: _isShown(word)),
        ],
      ),
    ),
  );

  static final hiddenAccounts = _list(
    'status_bar.hidden_accounts',
    (layout) => layout.sessionHeading.hiddenAccounts,
    (layout, words) => layout.withSessionHeading(
      layout.sessionHeading.copyWith(hiddenAccounts: words),
    ),
  );

  static final exactTimes = _flag(
    'status_bar.exact_times',
    (layout) => layout.sessionHeading.exactTimes,
    (layout, on) =>
        layout.withSessionHeading(layout.sessionHeading.withExactTimes(on)),
  );

  static final limitPace = _flag(
    'status_bar.limit_pace',
    (layout) => layout.sessionHeading.limitPace,
    (layout, on) =>
        layout.withSessionHeading(layout.sessionHeading.withLimitPace(on)),
  );

  /// `1 processor memory`, `-4 none none`: the row's number, which it carries
  /// wherever it stands, its charts, and `-` before a hidden one.
  static final chartRows = _list(
    'charts.rows',
    (layout) => [
      for (final row in layout.chartRows)
        _said(
          '${row.id.substring(_rowPrefix.length)} '
          '${row.charts?.left ?? _noChart} ${row.charts?.right ?? _noChart}',
          shown: row.shown,
        ),
    ],
    (layout, words) => layout.copyWith(
      chartRows: arrangedChartRows([
        for (final word in words)
          if (_named(word).split(' ') case [
            final number,
            final left,
            final right,
          ])
            CompactBlockChoice(
              id: '$_rowPrefix$number',
              shown: _isShown(word),
              charts: CompactChartChoice(
                left: PanelChartKind.named(left)?.name,
                right: PanelChartKind.named(right)?.name,
              ),
            ),
      ]),
    ),
  );

  static final blockColours = _list(
    'panel.block_colours',
    (layout) => blockColourWords(layout.blockColours),
    (layout, words) => layout.withBlockColours(blockColoursOf(words)),
  );

  static final queueColours = _list(
    'queues.colours',
    (layout) => queueColourWords(layout.keptQueues, home: _home),
    (layout, words) => layout.withKeptQueues(
      queuesInColours(layout.keptQueues, words, home: _home),
    ),
  );

  static final _home = Platform.environment['HOME'] ?? '';

  /// Those the menu of the status bar changes at once.
  static final ofHeading = [
    headingParts,
    statusItems,
    hiddenAccounts,
    exactTimes,
    limitPace,
  ];

  static final all = [
    sendDelay,
    signsMove,
    signStyle,
    consoleFont,
    consoleWeight,
    consoleBold,
    codeEditor,
    actionLog,
    pollLimits,
    ...ofHeading,
    reviewsShown,
    chartRows,
    blockColours,
    queueColours,
  ];

  static WindowSetting? named(String key) => _byKey[key];
  static final _byKey = {for (final setting in all) setting.key: setting};

  static const _rowPrefix = 'charts';
  static const _noChart = 'none';

  static final _partNames = {
    for (final part in SessionHeadingPart.values)
      part: switch (part) {
        SessionHeadingPart.againstMain => 'against_main',
        _ => part.name,
      },
  };
  static final _itemNames = {
    for (final item in StatusBarItem.values)
      item: switch (item) {
        StatusBarItem.trackerSaving => 'tracker_saving',
        StatusBarItem.limits => 'claude_limits',
        StatusBarItem.codexLimits => 'codex_limits',
        _ => item.name,
      },
  };

  static String _said(String name, {required bool shown}) =>
      shown ? name : '-$name';
  static bool _isShown(String word) => !word.startsWith('-');
  static String _named(String word) =>
      _isShown(word) ? word : word.substring(1);

  /// JSON has one kind of number, and the helper's may come as `3.0`.
  static int? _whole(Object? value) =>
      value is num && value == value.roundToDouble() ? value.round() : null;

  static WindowSetting _flag(
    String key,
    bool Function(WindowLayout layout) read,
    WindowLayout Function(WindowLayout layout, bool on) lay,
  ) => WindowSetting._(
    key,
    (copy) => read(copy.layout),
    (copy, value) => value is bool ? copy._with(lay(copy.layout, value)) : null,
  );

  static WindowSetting _text(
    String key,
    String? Function(WindowLayout layout) read,
    WindowLayout Function(WindowLayout layout, String? text) lay,
  ) => WindowSetting._(
    key,
    (copy) => read(copy.layout) ?? '',
    (copy, value) => value is String
        ? copy._with(lay(copy.layout, value.isEmpty ? null : value))
        : null,
  );

  static WindowSetting _weight(
    String key,
    int? Function(WindowLayout layout) read,
    WindowLayout Function(WindowLayout layout, int? weight) lay, {
    required int unset,
  }) => WindowSetting._(
    key,
    (copy) => read(copy.layout) ?? unset,
    (copy, value) => switch (_whole(value)) {
      final weight? when weight == unset => copy._with(lay(copy.layout, null)),
      final weight? when weight >= 100 && weight <= 900 && weight % 100 == 0 =>
        copy._with(lay(copy.layout, weight)),
      _ => null,
    },
  );

  static WindowSetting _list(
    String key,
    List<String> Function(WindowLayout layout) read,
    WindowLayout Function(WindowLayout layout, List<String> words) lay,
  ) => WindowSetting._(
    key,
    (copy) => read(copy.layout),
    (copy, value) => value is List && value.every((word) => word is String)
        ? copy._with(lay(copy.layout, value.cast()))
        : null,
  );
}

extension on WindowSettingsCopy {
  WindowSettingsCopy _with(WindowLayout layout) =>
      (layout: layout, pollLimits: pollLimits);
}

extension<K> on Map<K, String> {
  K? keyOf(String name) {
    for (final MapEntry(:key, :value) in entries) {
      if (value == name) return key;
    }
    return null;
  }
}
