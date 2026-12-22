import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../core/model/settings.dart';
import '../core/platform/system_parts.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';

/// Keep awake's choices: the three modes and, apart from them, the closed
/// lid — a subordinate axis rather than a fourth mode, which is why a rule
/// stands between them in the menu. The time limit is set in Settings.
///
/// The status bar's robot opens the menu and its red robot holds the lid.
/// A line of their own under the Agents block did it before, from 2026-10-18
/// to 2026-11-11, when the owner took it off: «убери строку сна из панели
/// агентов - достачно в строке статуса и в настройках».
abstract final class SleepMenu {
  /// Weakest first: the Mac sleeps, the Mac sleeps unless agents are working,
  /// the Mac does not sleep. Read top to bottom it is one scale rather than
  /// three unrelated choices.
  ///
  /// Each a robot whose eyes say which, the owner's «сон - вариант А» of
  /// 2026-10-18: asleep with its eyes shut, the robot at work, and wide
  /// awake with big staring eyes. A moon, the robot and a sun before them,
  /// his pick of 2026-10-13.
  static const _modes = <(SleepMode, AgentSign)>[
    (SleepMode.off, AgentSign.robotAsleep),
    (SleepMode.agentsOnly, AgentSign.robot),
    (SleepMode.always, AgentSign.robotStaring),
  ];

  /// The robot of [mode]: the one its item wears in the menu.
  static AgentSign signOf(SleepMode mode) =>
      _modes.firstWhere((m) => m.$1 == mode).$2;

  /// The words of [mode], as its item says it.
  static String modeLabel(AppLocalizations words, SleepMode mode) =>
      switch (mode) {
        SleepMode.off => words.settingsSleepNever,
        SleepMode.agentsOnly => words.settingsSleepAgents,
        SleepMode.always => words.settingsSleepAlways,
      };

  /// Whether the lid is held at [settings]: asked for, and reachable at all
  /// — sleep never prevented leaves nothing to hold it for.
  static bool lidHeldAt(Settings settings) =>
      lidShown &&
      settings.sleepMode != SleepMode.off &&
      settings.lidHoldEnabled;

  /// The menu: the three modes, then the lid. The status bar opens it from
  /// its robot: «при нажатии на "Спать" соответствующее меню» (the owner,
  /// 2026-11-11).
  ///
  /// [onChoose] sends only what was pressed. The window is not allowed to
  /// write the whole settings object: a second writer would race the one
  /// that owns it, which is why muting and pinning each have a narrow route
  /// of their own too.
  static List<Widget> menuItems(
    BuildContext context,
    Settings settings,
    void Function({SleepMode? mode, bool? lidHoldEnabled}) onChoose,
  ) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colours = theme.colorScheme;
    final item = panelMenuItemStyle(theme);
    final lidReachable = settings.sleepMode != SleepMode.off;
    final lidHeld = lidHeldAt(settings);
    return [
      for (final (mode, sign) in _modes)
        MenuItemButton(
          key: Key('sleep-mode-${mode.name}'),
          style: item,
          leadingIcon: AgentMark(
            sign,
            color: settings.sleepMode == mode
                ? colours.primary
                : colours.onSurfaceVariant,
          ),
          trailingIcon: settings.sleepMode == mode
              ? AgentMark(AgentSign.tick, size: 12, color: colours.primary)
              : const SizedBox(width: 12),
          onPressed: acted(
            Act(OwnerAction.sleepChoice, what: ActOf.mode, to: mode),
            () => onChoose(mode: mode),
          ),
          child: Text(modeLabel(words, mode)),
        ),
      // On Linux only where the helper found a lid (tasks 421 and 113).
      if (lidShown) ...[
        panelMenuDivider(theme),
        // Red is a warning rather than a state: it says the Mac will keep
        // running with its lid shut and eat the battery doing it. Offered
        // switched off while sleep is never prevented: there is nothing
        // for the lid to be subordinate to.
        MenuItemButton(
          key: const Key('sleep-lid-hold'),
          style: item,
          leadingIcon: AgentMark(
            AgentSign.lid,
            color: lidHeld ? colours.error : null,
          ),
          trailingIcon: lidHeld
              ? AgentMark(AgentSign.tick, size: 12, color: colours.error)
              : const SizedBox(width: 12),
          onPressed: acted(
            Act(
              OwnerAction.sleepChoice,
              what: ActOf.lid,
              on: !settings.lidHoldEnabled,
            ),
            lidReachable
                ? () => onChoose(lidHoldEnabled: !settings.lidHoldEnabled)
                : null,
          ),
          child: Text(_lidLabel(words, settings)),
        ),
      ],
    ];
  }

  /// The lid's item and, under it, how long the hold may stand.
  ///
  /// The limit lives in the settings and nowhere else on screen; a warning that
  /// says «this Mac will keep running» without saying for how long is half the
  /// sentence, and this is the one place the owner is looking when he decides
  /// whether to shut the lid.
  ///
  /// Only a limit there is: «without a limit» is what the button says by
  /// itself, by the owner's word of 2026-10-13 — «в кнопке про крышку, если
  /// выбрано "Без ограничения" не пиши "Без ограничения"».
  static String _lidLabel(AppLocalizations words, Settings settings) {
    final limit = settings.lidHoldTimeLimit;
    if (limit == Duration.zero) return words.settingsLidHold;
    final until = words.sleepLidHoldReleasesAfter(formatDuration(words, limit));
    return '${words.settingsLidHold}\n$until';
  }
}
