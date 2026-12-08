import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart';
import '../panel/palette_strip.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart' show DrawerLine, DrawerMenuBuilder;

/// The window's choices of the drawers' colours ([WindowLayout.drawerColours])
/// and how to change one, handed down to the handles that wear them and
/// offer them in their menu. With no scope above, a drawer wears its default
/// and its handle has no menu.
final class DrawerColoursScope extends InheritedWidget {
  const DrawerColoursScope({
    super.key,
    required this.chosen,
    required this.onChoose,
    required super.child,
  });

  final Map<DrawerKind, DrawerColour> chosen;

  /// Takes a choice for a drawer; `null` puts its default back.
  final void Function(DrawerKind kind, DrawerColour? colour) onChoose;

  static DrawerColoursScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DrawerColoursScope>();

  @override
  bool updateShouldNotify(DrawerColoursScope oldWidget) =>
      !mapEquals(chosen, oldWidget.chosen) || onChoose != oldWidget.onChoose;
}

/// The paint [kind]'s handle and line wear: the owner's choice, or
/// [byDefault].
SectionPaint drawerPaint(
  BuildContext context,
  DrawerKind kind, {
  required SectionPaint byDefault,
}) => switch (DrawerColoursScope.of(context)?.chosen[kind]) {
  DrawerColour(:final hue?) => SectionPaint(hue: hue, step: 0, byOwner: true),
  _ => byDefault,
};

/// The paint of a tracker task's tab and of the lines its page wears
/// ([DrawerKind.taskTab]): the owner's choice or a tracker task's sky
/// ([trackerTaskPaint]) on a tab [held] by the session, its muted one on
/// a tab with a close ([trackerTaskClosedPaint] the sky's).
SectionPaint trackerTaskTabPaint(BuildContext context, {required bool held}) {
  final paint = drawerPaint(
    context,
    DrawerKind.taskTab,
    byDefault: trackerTaskPaint,
  );
  if (held) return paint;
  if (!paint.byOwner) return trackerTaskClosedPaint;
  return SectionPaint(hue: paint.hue.mutedOne, step: 0, byOwner: true);
}

/// An item of a handle's menu over its colours: what the drawer does, with
/// the key that does it too, a tick before a switch that is on. With no
/// [onPressed] it stands greyed out.
typedef DrawerAction = ({
  String key,
  String label,
  MenuSerializableShortcut? shortcut,
  bool? on,
  VoidCallback? onPressed,
});

/// The menu of [kind]'s handle on the right button ([DrawerLine.menu]), or
/// none with no [DrawerColoursScope] above: see [drawerMenu]. [actions] are
/// asked as the menu is drawn.
DrawerMenuBuilder? drawerMenuOf(
  BuildContext context,
  DrawerKind kind, {
  required SectionPaint byDefault,
  List<DrawerAction> Function()? actions,
}) => DrawerColoursScope.of(context) == null
    ? null
    : (context, close) =>
          drawerMenu(
            context,
            kind,
            byDefault: byDefault,
            actions: actions?.call() ?? const [],
            close: close,
          ) ??
          const [];

/// The items of [kind]'s handle's menu, or none with no
/// [DrawerColoursScope] above: [actions] first, then its colours in a
/// [PaletteStrip]: the sections' palette (the colour worn ringed, the
/// default's while none is chosen), and «↺» back to its default while a
/// colour is chosen. [close] closes the menu after a colour is pressed, as
/// an item's press does.
///
/// TODO.md, the owner's, 2026-11-13: «добавь контекстное меню для ручек.
/// там выбор цвета из палитры. для терминала - по умолчанию берёт цвет
/// терминалов. у сводки и истории можно также выбрать цвет сессии»; the
/// actions by «добавь пункты как рекомендуешь» (2026-11-13), of the drawer's
/// press and key, the terminal's folder and shell. History's colours and
/// the session's went from it with «закрепи цвета Беседы и Задач и убери
/// настройки из меню» (task 74, 2026-12-04).
List<Widget>? drawerMenu(
  BuildContext context,
  DrawerKind kind, {
  required SectionPaint byDefault,
  List<DrawerAction> actions = const [],
  required VoidCallback close,
}) {
  final scope = DrawerColoursScope.of(context);
  if (scope == null) return null;
  final words = AppLocalizations.of(context)!;
  final theme = Theme.of(context);
  final chosen = scope.chosen[kind];

  return [
    for (final each in actions) drawerActionItem(context, kind.name, each),
    if (actions.isNotEmpty) panelMenuDivider(theme),
    // One strip: the palette, and «↺» back to the default while a colour
    // is chosen, as a section's card has it; the session's colour stood
    // first in History's and its tasks' till «закрепи цвета Беседы и Задач
    // и убери настройки из меню» (the owner's task 74, 2026-12-04): «при
    // выборе цвета у нас сейчас многословность. значение по умолчанию,
    // кажется, можно сделать как при выборе цвета у агентов - кнопкой "Как
    // было" ... если сделать что-то похожее для выборе цвета сессии, то
    // выбор цвета можно будет сделать одной полоской без лишних пунктов
    // меню» (the owner, 2026-11-22). The first colour stands where the ticks
    // of the items over it do.
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: PaletteStrip(
        hueKey: (hue) => Key('${kind.name}-colour-${hue.name}'),
        ringed: switch (chosen) {
          DrawerColour(:final hue?) => hue,
          _ => byDefault.hue,
        },
        onHue: (hue) {
          scope.onChoose(kind, DrawerColour.hue(hue));
          close();
        },
        reset: chosen == null
            ? null
            : (
                key: Key('${kind.name}-colour-default'),
                // The terminal's strip goes back to the terminals'
                // section's, a tab to its own.
                tooltip: kind == DrawerKind.terminal
                    ? words.drawerColourTerminals
                    : words.drawerColourDefault,
                onPressed: () {
                  scope.onChoose(kind, null);
                  close();
                },
              ),
      ),
    ),
  ];
}

/// [action] as an item of the menu of the handle or tab [name],
/// `terminal` or `history`, keyed `<name>-menu-<key>`: a tick before it
/// while it is on, its key after it.
Widget drawerActionItem(
  BuildContext context,
  String name,
  DrawerAction action,
) {
  final theme = Theme.of(context);
  return MenuItemButton(
    key: Key('$name-menu-${action.key}'),
    style: panelMenuItemStyle(theme),
    leadingIcon: action.on ?? false
        ? AgentMark(AgentSign.tick, size: 12, color: theme.colorScheme.primary)
        : const SizedBox(width: 12),
    shortcut: action.shortcut,
    onPressed: action.onPressed,
    child: Text(action.label),
  );
}
