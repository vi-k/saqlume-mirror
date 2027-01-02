import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart' show kPrimaryMouseButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../app/dashboard_section.dart';
import '../app/formatting.dart';
import '../console/console_conductor.dart';
import '../console/session_heading.dart';
import '../console/session_words.dart';
import '../core/model/agent_session.dart' show AgentVendor;
import '../core/model/helper_setting.dart';
import '../core/model/host_sample.dart';
import '../core/model/rate_limits.dart';
import '../core/model/rule_catalogue.dart' show LoadBands;
import '../core/model/settings.dart' show SleepMode;
import '../core/model/window_values.dart';
import '../core/native/native_control.dart' show StatusAgents;
import '../core/platform/system_parts.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show machineHue;
import '../panel/block_menu.dart'
    show panelMenuDivider, panelMenuItemStyle, panelMenuStyle;
import '../panel/block_state.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/agents_block.dart'
    show
        markCalling,
        markDrop,
        markDropAsleep,
        markLamp,
        markMoving,
        markRings,
        markSleeping,
        markWaitingSeen;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart' show quietIn;
import '../shared/charts/machine_lanes.dart' show thermalFairWords;
import '../shared/charts/metric_chart.dart';
import '../shared/sign_beside.dart';
import '../shared/window_measure.dart';
import '../tracker/tracker_saving.dart';
import 'centre.dart';
import 'heat_sign.dart';
import 'sleep_menu.dart';
import 'status_bar_limits.dart';
import 'status_bar_row.dart';
import 'status_bar_saving.dart';
import 'window_controller.dart';

/// The line under the whole window, from its left edge to its right, under
/// both panels and the column of tab buttons: the name and state of the
/// session the centre shows on the left; on the right the limits of Claude
/// of each login, the owner's agents, the helper and the machine
/// ([StatusBarItem]) in the owner's order, a dot between each two
/// ([StatusBarRow]).
///
/// The owner's task of 2026-11-11: «перенеси строку статуса вниз на всю
/// ширину приложения. фон такой же как у панелей. цвета текста обычные
/// (не из палитры разделов). название сессии на обычном фоне, но цветом
/// раздела (как названия сессий в карточках). добавь туда (справа) значение
/// нагрузки процессора со значком и нагрев в виде какого-нибудь значка -
/// например, цветного термометра». Until then the session's line stood in
/// the centre, under its console's field, on its section's ground.
///
/// The right button anywhere on the bar opens its menu, where every part of
/// the line is shown or taken off with a tick: «настройки сделай сразу
/// в контекстном меню (только показать/убрать). из окна настроек их убери»
/// (the owner, 2026-11-11). A card of Settings set them before, and the menu
/// led to it. A press anywhere else on the bar, or Esc, closes it: «при
/// нажатии в другом месте строки и по Esc меню должно закрываться».
///
/// The items open what they speak of: the robot the session that first
/// showed its sign, keep awake its menu, the memory, the processor and the
/// heat the block of charts.
///
/// Drawn in the panels' theme, which the window hands down: their words, and
/// the ground of the column of tab buttons, «цвет фона как фон, где
/// размещены вкладки правой панели»; the line over it is [rule].
final class WindowStatusBar extends StatefulWidget {
  const WindowStatusBar({
    super.key,
    required this.controller,
    required this.conductor,
    required this.window,
    required this.rule,
    required this.onSession,
    required this.onPage,
    this.saving,
    this.repository,
  });

  /// The bar's height: its line over the session's line.
  static double heightOf(BuildContext context) =>
      _rule + WindowMeasure.of(context)(SessionStatusLine.height);

  /// The line between the window's areas and the bar, as thin as a divider's.
  static const _rule = 1.0;

  /// The side of the bar's type: the session line's.
  static const _size = 11.0;

  /// [_size], for the items drawn in files of their own.
  static const textSize = _size;

  /// [_signSize], for the items drawn in files of their own.
  static const signSize = _signSize;

  /// The side of the small signs, the chip and the stick of memory.
  static const _signSize = 12.0;

  /// The side of the tall ones, the robots and the thermometer, whose
  /// squares hold air the small ones do not.
  static const _tallSignSize = 14.0;

  final AppController controller;
  final ConsoleConductor conductor;

  /// Where the menu writes what the owner shows and takes off.
  final WindowController window;

  /// The colour of the line over the bar: the dividers' between the
  /// window's areas.
  final Color rule;

  /// Opens the session of this id as a press on its row does.
  final void Function(String id) onSession;

  /// Opens a section's page itself, not a file shown over it.
  final ValueChanged<DashboardSection> onPage;

  /// The saving of the centre's project's tracker ([StatusBarSaving]); none
  /// in the tests of the rest.
  final TrackerSaving? saving;

  /// See [SessionStatusLine.repository].
  final Listenable? repository;

  @override
  State<WindowStatusBar> createState() => _WindowStatusBarState();
}

/// Which menu the bar's one anchor holds open.
enum _Menu { parts, sleep }

final class _WindowStatusBarState extends State<WindowStatusBar> {
  final _menu = MenuController();
  final _bar = GlobalKey();

  /// What the menu holds: the parts on the right button, keep awake's
  /// choices from its robot.
  var _holds = _Menu.parts;

  /// The menu a press on the bar has just closed, so that the press on the
  /// item that opened it closes it rather than opening it again.
  _Menu? _closedByPress;

  @override
  void dispose() {
    _limitsTick?.cancel();
    HardwareKeyboard.instance.removeHandler(_escape);
    super.dispose();
  }

  /// Esc closes the menu wherever the focus is: the console the owner was
  /// typing in keeps it, and would take Esc for itself.
  bool _escape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_menu.isOpen) {
      return false;
    }
    _menu.close();
    return true;
  }

  /// Opens [holds] at [global], a point on the screen.
  void _open(_Menu holds, Offset global) {
    final box = _bar.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    setState(() => _holds = holds);
    _menu.open(position: box.globalToLocal(global));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = SessionHeadingScope.of(context);
    final bar = DecoratedBox(
      key: const ValueKey('window-status-bar'),
      decoration: BoxDecoration(
        color: statusBarGround(theme),
        border: Border(top: BorderSide(color: widget.rule)),
      ),
      child: SizedBox(
        height: WindowStatusBar.heightOf(context),
        child: Padding(
          padding: const EdgeInsets.only(
            left: 8,
            right: 8,
            top: WindowStatusBar._rule,
          ),
          child: ListenableBuilder(
            listenable: Listenable.merge([
              widget.controller,
              widget.conductor,
              ?widget.saving,
            ]),
            builder: (context, _) {
              final session = sessionInCentre(
                widget.controller,
                widget.conductor,
              );
              // A dot between each two, as between the session's facts:
              // «между cpu и термометром нужна средняя точка» (the owner,
              // 2026-11-11).
              return StatusBarRow(
                line: session == null
                    ? null
                    : SessionStatusLine(
                        key: const ValueKey('session-status-line'),
                        session: session,
                        repository: widget.repository,
                      ),
                items: _items(context, heading),
                dot: () => Text(
                  '  ·  ',
                  style: TextStyle(
                    fontSize: WindowStatusBar._size,
                    color: statusBarQuiet(theme),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    final controller = widget.controller;
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      onOpen: () => HardwareKeyboard.instance.addHandler(_escape),
      onClose: () => HardwareKeyboard.instance.removeHandler(_escape),
      menuChildren: switch (_holds) {
        _Menu.parts => _menuItems(context, heading),
        _Menu.sleep => SleepMenu.menuItems(context, controller.settings, ({
          mode,
          lidHoldEnabled,
        }) {
          if (mode != null) {
            unawaited(controller.changeSetting(HelperSetting.sleepMode, mode));
          }
          if (lidHoldEnabled != null) {
            unawaited(
              controller.changeSetting(HelperSetting.lidHold, lidHoldEnabled),
            );
          }
        }),
      },
      child: Listener(
        // A press inside the anchor is not outside the menu: it is the bar's
        // to close it.
        onPointerDown: (event) {
          _closedByPress = null;
          if (event.buttons == kPrimaryMouseButton && _menu.isOpen) {
            _closedByPress = _holds;
            _menu.close();
          }
        },
        child: GestureDetector(
          key: _bar,
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: (details) =>
              _open(_Menu.parts, details.globalPosition),
          // The items' presses ink over the bar's ground, not under it.
          child: Material(type: MaterialType.transparency, child: bar),
        ),
      ),
    );
  }

  /// The block of [kind] in sight, on the panel [WindowLayout.panelToOpen]
  /// names and unfolded there; [page] when the owner took it off every panel
  /// (task 662). The charts by «при нажатии на память, процессор, нагрев
  /// открывать блок с графиками», the incidents by «при нажатии на происшествия
  /// в статусе открывать блок происшествий» (the owner, 2026-11-11).
  void _openBlock(CompactBlockKind kind, {required DashboardSection page}) {
    act(Act(OwnerAction.pageOpen, place: ActOf.statusBar, what: kind));
    final window = widget.window;
    final on = window.layout.panelToOpen(kind);
    if (on == null) return widget.onPage(page);
    final (:panel) = on;
    if (panel != null) window.openTab(panel);
    // Another block tall there would leave it its heading alone.
    window.makeRoomFor(kind, panel);
    leaveBlockFolded(widget.controller, window, kind, panel, folded: false);
  }

  /// The limits of every login in sight ([limitsInSight]), whichever session
  /// the centre shows, by whose they are: of Claude's logins but those the
  /// owner took off alone, and codex's by the same rule (task 79); none while
  /// no login has a window running on numbers of the last day, as with a
  /// helper that sends no limits, or while [heading] has them taken off; and
  /// the moment they are read at.
  ///
  /// The bar is drawn again when what it says of them changes with the
  /// clock alone ([limitsNextChange]): a helper that sends no new snapshot,
  /// as with monitoring off, would leave hour-old numbers in full and
  /// day-old ones in sight.
  ({Map<AgentVendor, List<LoginRateLimits>> logins, DateTime now}) _limits(
    SessionHeading heading,
  ) {
    final now = clock.now();
    final values = WindowValues.of(context);
    final snapshot = widget.controller.snapshot;
    final logins = {
      if (heading.shows(StatusBarItem.limits))
        AgentVendor.claude: [
          for (final login in limitsInSight(
            snapshot?.rateLimits ?? const [],
            now,
            values,
          ))
            if (heading.showsAccount(login.accountSlot)) login,
        ],
      if (heading.shows(StatusBarItem.codexLimits))
        AgentVendor.codex: limitsInSight(
          [?snapshot?.codexRateLimits],
          now,
          values,
        ),
    };
    _limitsTick?.cancel();
    _limitsTick = switch (limitsNextChange(
      [for (final of in logins.values) ...of],
      now,
      values,
    )) {
      final next? => Timer(next.difference(now), () {
        if (mounted) setState(() {});
      }),
      null => null,
    };
    return (logins: logins, now: now);
  }

  /// Draws the bar again when what it says of the limits changes with the
  /// clock ([_limits]).
  Timer? _limitsTick;

  /// The tracker's saving of the centre's project, unless [heading] has it
  /// taken off or its tracker has no repository to save to.
  ({TrackerSavingView view, VoidCallback press})? _saving(
    SessionHeading heading,
  ) {
    final saving = widget.saving;
    final project = saving?.shown;
    if (saving == null ||
        project == null ||
        !heading.shows(StatusBarItem.trackerSaving)) {
      return null;
    }
    final view = saving.viewOf(project);
    if (view == null) return null;
    return (view: view, press: () => unawaited(saving.save(project)));
  }

  /// What stands at the right end, in the owner's order: each they did not
  /// take off and that has something to say. In a narrow window the limits
  /// leave first, then the tracker's saving, wherever they stand.
  List<({Widget child, StatusBarLeave leave})> _items(
    BuildContext context,
    SessionHeading heading,
  ) {
    final controller = widget.controller;
    final host = controller.snapshot?.host;
    final limits = _limits(heading);
    // Keyed by login, so that an item, its card open, stays its login's when
    // the logins before it come and go.
    Iterable<({Widget child, StatusBarLeave leave})> logins(
      AgentVendor vendor,
    ) => [
      for (final login in limits.logins[vendor] ?? const <LoginRateLimits>[])
        (
          child: KeyedSubtree(
            key: ValueKey(('limits', vendor, login.accountSlot)),
            child: StatusBarLimits(
              login: login,
              now: limits.now,
              vendor: vendor,
              pace: heading.limitPace,
            ),
          ),
          leave: StatusBarLeave.first,
        ),
    ];
    Widget? alone(StatusBarItem item) => switch (item) {
      StatusBarItem.trackerSaving => switch (_saving(heading)) {
        (:final view, :final press) => StatusBarSaving(
          view: view,
          onPress: press,
        ),
        null => null,
      },
      StatusBarItem.limits || StatusBarItem.codexLimits => null,
      StatusBarItem.agents => _agents(context, controller.statusAgents),
      StatusBarItem.incidents => switch (controller.snapshot) {
        final snapshot? => _incidents(
          context,
          count: snapshot.incidents.length,
          critical: snapshot.incidents.any(
            (incident) => incident.severity.isCritical,
          ),
          machine: machineHue(controller.machineAppearance),
        ),
        null => null,
      },
      StatusBarItem.sleep => _sleep(context, controller.settings.sleepMode),
      StatusBarItem.lid => _lid(context),
      StatusBarItem.helper => _helper(
        context,
        connected: controller.isConnected,
        silent: controller.isStale || controller.helperSilence != null,
      ),
      StatusBarItem.memory => host == null ? null : _memory(context, host),
      StatusBarItem.processor =>
        host == null ? null : _processor(context, host, controller.loadBands),
      StatusBarItem.heat => host == null ? null : _heat(context, host),
    };
    return [
      for (final item in heading.shownItems)
        ...switch (item) {
          StatusBarItem.limits => logins(AgentVendor.claude),
          StatusBarItem.codexLimits => logins(AgentVendor.codex),
          _ => [
            if (alone(item) case final child?)
              (
                child: KeyedSubtree(key: ValueKey(item), child: child),
                leave: item == StatusBarItem.trackerSaving
                    ? StatusBarLeave.last
                    : StatusBarLeave.never,
              ),
          ],
        },
    ];
  }

  /// The menu of the right button, left open for the next press: the
  /// session's parts in the owner's order, then whether times keep their
  /// minutes past a day, then the right end's items, in their order too, each
  /// login of Claude under the limits of them all, and after an account's
  /// whether a limit says when it runs out. What stands has an open
  /// eye before its words, what is taken off a shut one in grey, and a press
  /// takes it off or puts it back: «в меню сделай открытый глаз/закрытый
  /// глаз. закрытый серым». The switches among them have a tick, before
  /// the words as well: «галочка для переключателей пусть будет все-таки
  /// слева» (the owner, 2026-11-11).
  List<Widget> _menuItems(BuildContext context, SessionHeading heading) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final style = panelMenuItemStyle(theme);
    Widget sign(AgentSign sign, {Color? colour}) =>
        AgentMark(sign, size: 12, color: colour ?? theme.colorScheme.primary);
    // A switch that is off keeps the column, so that the words of all the
    // items start at one edge.
    final none = SizedBox(width: WindowMeasure.of(context)(12));
    Widget item(
      String key,
      String label, {
      required bool on,
      required Enum part,
      required SessionHeading Function() then,
      bool isSwitch = false,
      bool enabled = true,
      double indent = 0,
    }) => MenuItemButton(
      key: ValueKey(key),
      style: indent == 0
          ? style
          : style.copyWith(
              padding: WidgetStatePropertyAll(
                EdgeInsets.fromLTRB(8 + indent, 2, 8, 2),
              ),
            ),
      closeOnActivate: false,
      leadingIcon: switch ((isSwitch, on)) {
        (true, true) => sign(AgentSign.tick),
        (true, false) => none,
        (false, true) => sign(
          AgentSign.eye,
          colour: enabled ? null : statusBarQuiet(theme),
        ),
        (false, false) => sign(
          AgentSign.eyeShut,
          colour: statusBarQuiet(theme),
        ),
      },
      onPressed: enabled
          ? acted(
              Act(
                OwnerAction.settingChange,
                place: ActOf.statusBar,
                what: part,
                on: !on,
              ),
              () => widget.window.setSessionHeading(then()),
            )
          : null,
      child: Text(label),
    );
    // A group's name over its items, in the quiet words of a closed eye:
    // words to read, not an item — no press, no focus.
    Widget groupHeading(StatusBarGroup group) => Semantics(
      header: true,
      child: Padding(
        key: ValueKey('status-bar-group-${group.name}'),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
        child: Text(
          statusBarGroupLabel(words, group),
          style: theme.textTheme.bodySmall?.copyWith(
            color: statusBarQuiet(theme),
          ),
        ),
      ),
    );
    // Each login on its own, once there are two to choose from; one alone too
    // while it is taken off, or nothing here would bring it back.
    final logins = [
      for (final login
          in widget.controller.snapshot?.rateLimits ??
              const <LoginRateLimits>[])
        login.accountSlot,
    ];
    final eachLogin =
        logins.length > 1 || logins.any((slot) => !heading.showsAccount(slot));
    Iterable<Widget> items(StatusBarGroup group) => [
      for (final (item: bar, :shown) in heading.items)
        // The lid's robot has no line where it never stands (task 421).
        if (bar.group == group && (bar != StatusBarItem.lid || lidShown)) ...[
          item(
            'status-bar-item-${bar.name}',
            statusBarItemLabel(words, bar),
            on: shown,
            part: bar,
            then: () => heading.withItem(bar, !shown),
          ),
          if (bar == StatusBarItem.limits && eachLogin)
            for (final slot in logins)
              item(
                'status-bar-account-${SessionHeading.accountName(slot)}',
                slot ?? words.loginShared,
                on: heading.showsAccount(slot),
                part: ActOf.loginShown,
                then: () =>
                    heading.withAccount(slot, !heading.showsAccount(slot)),
                // With the limits of them all taken off it changes nothing.
                enabled: shown,
                indent: 16,
              ),
        ],
      if (group == StatusBarGroup.account)
        item(
          'status-bar-limit-pace',
          words.statusBarLimitPace,
          on: heading.limitPace,
          part: ActOf.limitPace,
          then: () => heading.withLimitPace(!heading.limitPace),
          enabled:
              heading.shows(StatusBarItem.limits) ||
              heading.shows(StatusBarItem.codexLimits),
          isSwitch: true,
        ),
    ];
    return [
      groupHeading(StatusBarGroup.session),
      for (final choice in heading.parts)
        item(
          'status-bar-part-${choice.part.name}',
          sessionPartLabel(words, choice.part),
          on: choice.shown,
          part: choice.part,
          then: () => heading.withShown(choice.part, !choice.shown),
        ),
      item(
        'status-bar-exact-times',
        words.sessionHeadingExactTimes,
        on: heading.exactTimes,
        part: ActOf.exactTimes,
        then: () => heading.withExactTimes(!heading.exactTimes),
        isSwitch: true,
      ),
      ...items(StatusBarGroup.session),
      for (final group in [StatusBarGroup.account, StatusBarGroup.machine]) ...[
        panelMenuDivider(theme),
        groupHeading(group),
        ...items(group),
      ],
    ];
  }

  /// [sign] beside [text], level with its letters, in [colour]; the sign
  /// alone without it.
  ///
  /// [onPress] makes it a button, given where on the screen it was pressed.
  Widget _reading(
    String key, {
    required String tip,
    required Widget sign,
    String? text,
    Color? colour,
    void Function(Offset at)? onPress,
  }) {
    final style = TextStyle(fontSize: WindowStatusBar._size, color: colour);
    final row = Row(
      key: ValueKey(key),
      mainAxisSize: MainAxisSize.min,
      children: [
        SignBeside(style: style, child: sign),
        if (text != null) ...[
          const SizedBox(width: 3),
          Text(text, style: style),
        ],
      ],
    );
    return Tooltip(
      message: tip,
      child: onPress == null
          ? row
          : InkWell(
              key: ValueKey('$key-press'),
              borderRadius: BorderRadius.circular(4),
              onTapUp: (details) => onPress(details.globalPosition),
              onTap: () {},
              child: row,
            ),
    );
  }

  /// The robot of the owner's agents, in the colours of a row of the Agents
  /// block: «ждущие сессии (одним значком как в системном статусе)» (the
  /// owner, 2026-11-11).
  Widget _agents(BuildContext context, StatusAgents agents) {
    final words = AppLocalizations.of(context)!;
    final b = Theme.of(context).brightness;
    const size = WindowStatusBar._tallSignSize;
    final (sign, tip) = switch (agents) {
      StatusAgents.none => (
        AgentMark(
          AgentSign.asleep,
          size: size,
          color: markSleeping(b),
          accent: markDropAsleep(b),
        ),
        words.statusBarAgentsResting,
      ),
      StatusAgents.working => (
        AgentMark(
          AgentSign.cup,
          size: size,
          color: markMoving(b),
          accent: markLamp(b),
        ),
        words.menuTooltipAgentsWorking,
      ),
      StatusAgents.waiting => (
        AgentMark(
          AgentSign.waiting,
          size: size,
          color: markWaitingSeen(b),
          accent: markDrop(b),
        ),
        words.menuTooltipAgentWaiting,
      ),
      StatusAgents.calling => (
        AgentMark(
          AgentSign.ringing,
          size: size,
          color: markCalling(b),
          accent: markRings(b),
          lamp: markLamp(b),
        ),
        words.menuTooltipAgentCalling,
      ),
    };
    final id = widget.controller.statusAgentsSession;
    return _reading(
      'status-bar-agents',
      tip: capitalized(tip),
      sign: sign,
      onPress: id == null
          ? null
          : (_) {
              act(
                Act(OwnerAction.sessionOpen, place: ActOf.statusBar, row: id),
              );
              widget.onSession(id);
            },
    );
  }

  /// How many incidents are open, the sign of the worst in the colour
  /// [machine] the blocks that wear the machine's colour wear: red, orange,
  /// and the quiet grey while the machine is not watched; a quiet tick when
  /// none is open. «привести в соответствие цвета блоков и значка в
  /// статусе» (task 85, the owner, 2026-12-04): the sign stood in the
  /// theme's error and tertiary, amber in the dark theme and grey-blue in
  /// the light, beside an orange block.
  Widget _incidents(
    BuildContext context, {
    required int count,
    required bool critical,
    required SectionHue machine,
  }) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    if (count == 0) {
      return _reading(
        'status-bar-incidents',
        tip: words.statusBarIncidentsNone,
        sign: AgentMark(
          AgentSign.tickRing,
          size: WindowStatusBar._signSize,
          color: statusBarQuiet(theme),
        ),
        onPress: (_) =>
            _openBlock(CompactBlockKind.alerts, page: DashboardSection.alerts),
      );
    }
    // On the light bar the sign wears the shades its neighbours there say a
    // warning in, of the blocks' hues, so that the bar has one orange and one
    // red (task 506).
    final colour = switch ((machine, theme.brightness)) {
      (SectionHue.grey, _) => statusBarQuiet(theme),
      (SectionHue.red, Brightness.light) => MetricChart.hotWords(
        Brightness.light,
      ),
      (SectionHue.orange, Brightness.light) => MetricChart.warmWords(
        Brightness.light,
      ),
      (final hue, final ground) => sectionHueColour(hue, ground),
    };
    return _reading(
      'status-bar-incidents',
      tip: words.statusBarIncidentsOpen('$count'),
      sign: AgentMark(
        critical ? AgentSign.error : AgentSign.warning,
        size: WindowStatusBar._signSize,
        color: colour,
      ),
      text: '$count',
      colour: colour,
      onPress: (_) =>
          _openBlock(CompactBlockKind.alerts, page: DashboardSection.alerts),
    );
  }

  /// The mode of «Не спать» by its robot: in the accent while it keeps the
  /// Mac awake at all. A press opens its menu: «при нажатии на "Спать"
  /// соответствующее меню» (the owner, 2026-11-11).
  Widget _sleep(BuildContext context, SleepMode mode) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return _reading(
      'status-bar-sleep',
      tip: SleepMenu.modeLabel(words, mode),
      sign: AgentMark(
        SleepMenu.signOf(mode),
        size: WindowStatusBar._tallSignSize,
        color: mode == SleepMode.off
            ? statusBarQuiet(theme)
            : theme.colorScheme.primary,
      ),
      onPress: (at) {
        if (_closedByPress == _Menu.sleep) return;
        _open(_Menu.sleep, at);
      },
    );
  }

  /// The robot of the lid, as on the panel's Sleep line: red while a closed
  /// lid is held, grey when let go, a press holding it or letting it go:
  /// «при нажатии на красного робота выключать/включать. у каждого свой
  /// тултип». Its tooltip says what is so now, not what the press will do:
  /// «показывай актуально состояние, а не то, которое будет при нажатии»
  /// (the owner, 2026-11-11).
  /// None while sleep is never prevented: there is nothing to hold it for.
  Widget? _lid(BuildContext context) {
    final controller = widget.controller;
    final settings = controller.settings;
    if (!lidShown || settings.sleepMode == SleepMode.off) return null;
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final held = SleepMenu.lidHeldAt(settings);
    return _reading(
      'status-bar-lid',
      tip: held ? words.settingsLidHold : words.sleepLidLetGo,
      sign: AgentMark(
        AgentSign.lid,
        size: WindowStatusBar._tallSignSize,
        color: held ? theme.colorScheme.error : statusBarQuiet(theme),
      ),
      onPress: (_) {
        act(
          Act(
            OwnerAction.sleepChoice,
            place: ActOf.statusBar,
            what: ActOf.lid,
            on: !settings.lidHoldEnabled,
          ),
        );
        unawaited(
          controller.changeSetting(
            HelperSetting.lidHold,
            !settings.lidHoldEnabled,
          ),
        );
      },
    );
  }

  /// A plug, quiet while the helper answers; orange while it is silent, and
  /// crossed out in red while the window has no helper at all.
  Widget _helper(
    BuildContext context, {
    required bool connected,
    required bool silent,
  }) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final (sign, colour, tip) = !connected && !silent
        ? (
            AgentSign.plugCrossed,
            MetricChart.hotWords(theme.brightness),
            words.statusBarHelperGone,
          )
        : silent
        ? (
            AgentSign.plug,
            MetricChart.warmWords(theme.brightness),
            words.statusBarHelperSilent,
          )
        : (AgentSign.plug, statusBarQuiet(theme), words.statusBarHelperLinked);
    return _reading(
      'status-bar-helper',
      tip: tip,
      sign: AgentMark(
        sign,
        size: WindowStatusBar._signSize,
        color: colour,
        accent: colour,
      ),
      // «при нажатии на helper открыть настройки с Helper» (the owner,
      // 2026-11-11).
      onPress: (_) {
        act(
          const Act(
            OwnerAction.pageOpen,
            place: ActOf.statusBar,
            what: DashboardSection.settings,
            to: DashboardAnchor.helper,
          ),
        );
        widget.controller.openSection(
          DashboardSection.settings,
          anchor: DashboardAnchor.helper,
        );
      },
    );
  }

  /// How much of the memory is in use, its stick and its share in the
  /// colour of the kernel's pressure as the memory chart draws it, grey
  /// where the chart is calm.
  Widget _memory(BuildContext context, HostSample host) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colour = MetricChart.pressureColour(
      host.memoryPressure,
      calm: statusBarQuiet(theme),
      ground: theme.brightness,
    );
    final total = host.memoryTotalBytes;
    return _reading(
      'status-bar-memory',
      tip: words.statusBarMemoryTip(
        memoryPressureLabel(words, host.memoryPressure),
      ),
      // The sign in its number's colour: «в статусбаре пусть значки памяти
      // и cpu тоже меняют цвет» (the owner's TODO.md, 2026-11-16).
      sign: AgentMark(
        AgentSign.memory,
        size: WindowStatusBar._signSize,
        color: colour,
      ),
      text: total <= 0
          ? '—'
          : formatMachineCPU(host.memoryUsedBytes * 100 / total),
      colour: colour,
      onPress: (_) =>
          _openBlock(CompactBlockKind.charts, page: DashboardSection.overview),
    );
  }

  /// The processor's chip and its share of the whole machine in the colour
  /// the processor's chart draws that load in.
  Widget _processor(BuildContext context, HostSample host, LoadBands bands) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final load = formatMachineCPU(host.cpuPercent);
    final colour = loadColour(theme, host.cpuPercent, bands);
    return _reading(
      'status-bar-cpu',
      // «у процессора "Процессор: 33%"» (the owner, 2026-11-11).
      tip: words.statusBarProcessorTip(load),
      // The chip in its load's colour too, as the memory's stick.
      sign: AgentMark(
        AgentSign.chip,
        size: WindowStatusBar._signSize,
        color: colour,
      ),
      text: load,
      colour: colour,
      onPress: (_) =>
          _openBlock(CompactBlockKind.charts, page: DashboardSection.overview),
    );
  }

  /// The thermometer, its column as high and in the colour of the level.
  Widget _heat(BuildContext context, HostSample host) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return _reading(
      'status-bar-heat',
      // The level agreeing with «нагрев»: «на нагреве надпись: "Нагрев:
      // умеренный" - в мужском роде» (the owner, 2026-11-11).
      tip: words.statusBarHeatTip(heatLabel(words, host.thermalState)),
      sign: HeatSign(
        level: host.thermalState,
        size: WindowStatusBar._tallSignSize,
        glass: statusBarQuiet(theme),
        fill: heatColour(theme, host.thermalState),
      ),
      onPress: (_) =>
          _openBlock(CompactBlockKind.charts, page: DashboardSection.overview),
    );
  }
}

/// The words for a part of the session's line in the bar's menu.
String sessionPartLabel(AppLocalizations words, SessionHeadingPart part) =>
    switch (part) {
      SessionHeadingPart.state => words.sessionHeadingState,
      SessionHeadingPart.conversation => words.sessionHeadingConversation,
      SessionHeadingPart.process => words.sessionHeadingProcess,
      SessionHeadingPart.folder => words.sessionHeadingFolder,
      SessionHeadingPart.branch => words.sessionHeadingBranch,
      SessionHeadingPart.pushed => words.sessionHeadingPushed,
      SessionHeadingPart.againstMain => words.sessionHeadingAgainstMain,
      SessionHeadingPart.context => words.sessionHeadingContext,
    };

/// The heading of a group of the bar's menu.
String statusBarGroupLabel(AppLocalizations words, StatusBarGroup group) =>
    switch (group) {
      StatusBarGroup.session => words.statusBarGroupSession,
      StatusBarGroup.account => words.statusBarGroupAccount,
      StatusBarGroup.machine => words.statusBarGroupMachine,
    };

/// The words for an item of the bar's right end in its menu.
String statusBarItemLabel(AppLocalizations words, StatusBarItem item) =>
    switch (item) {
      StatusBarItem.trackerSaving => words.statusBarTrackerSaving,
      StatusBarItem.limits => words.statusBarLimits,
      StatusBarItem.codexLimits => words.statusBarCodexLimits,
      StatusBarItem.agents => words.statusBarAgents,
      StatusBarItem.incidents => words.statusBarIncidents,
      StatusBarItem.sleep => words.statusBarSleep,
      StatusBarItem.lid => words.statusBarLid,
      StatusBarItem.helper => words.statusBarHelper,
      StatusBarItem.memory => words.statusBarMemory,
      StatusBarItem.processor => words.sessionHeadingProcessor,
      StatusBarItem.heat => words.sessionHeadingHeat,
    };

/// The bar's ground in [theme].
Color statusBarGround(ThemeData theme) => theme.colorScheme.surfaceDim;

/// The quiet grey of the bar's words in [theme], the panels' own.
Color statusBarQuiet(ThemeData theme) =>
    quietIn(theme, theme.textTheme.bodySmall, null)?.color ??
    theme.colorScheme.onSurfaceVariant;

/// The colour of the machine's load [percent]: the colours of the processor's
/// chart at that height, orange and red by the load rule's [bands], but the
/// bar's quiet grey where the chart is green: «процент нагрузки делай цветом
/// как на графике. только вместо зеленого серый» (the owner, 2026-11-11).
Color loadColour(ThemeData theme, double percent, LoadBands bands) =>
    MetricChart.loadColour(
      percent,
      bands,
      calm: statusBarQuiet(theme),
      ground: theme.brightness,
    );

/// The colour of the machine's heat at [level]: the colours its lane on the
/// chart of states wears ([MachineLane.thermal]), calm to hot, but the bar's
/// quiet grey where the lane is green: «и вместо зеленого серый» (the owner,
/// 2026-11-11).
Color heatColour(ThemeData theme, ThermalLevel level) => switch (level) {
  ThermalLevel.unknown || ThermalLevel.nominal => statusBarQuiet(theme),
  ThermalLevel.fair => thermalFairWords(theme.brightness),
  ThermalLevel.serious => MetricChart.warmWords(theme.brightness),
  ThermalLevel.critical => MetricChart.hotWords(theme.brightness),
};
