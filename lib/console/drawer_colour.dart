import 'package:flutter/foundation.dart';

import '../panel/blocks/section_colours.dart';

/// The drawers around an agent's console whose handles wear a colour the
/// owner can choose from their menu: «добавь контекстное меню для ручек.
/// там выбор цвета из палитры» (TODO.md, the owner's, 2026-11-13).
///
/// History and its tasks chose theirs there too, and the session's colour
/// besides, till «закрепи цвета Беседы и Задач и убери настройки из меню»
/// (the owner's task 74, 2026-12-04): they wear [historyPaint] and
/// [tasksPaint] for good.
enum DrawerKind {
  /// The bottom terminal's strip, by default in the colour of the Agents
  /// block's section of terminals.
  terminal,

  /// The console's tab over the centre and the line under the tabs while it
  /// is shown, by default [consolePaint]. The three tabs' colours are the
  /// window's, one for every session: «по правой кнопке на табе дай меню,
  /// где можно будет поменять цвет таба. цвет таба влияет на обе
  /// разделительные полосы (над шапкой и под шапкой), на цвет табов
  /// фильтров» (the owner's task 115, 2026-12-05). Not `history` or `tasks`,
  /// the names of the colours chosen before task 74, which do not come
  /// back.
  consoleTab,

  /// The Conversation's tab, the lines over and under its header and its
  /// filters' tabs, by default [historyPaint].
  historyTab,

  /// A tracker task's tab, the lines over and under its page's header, by
  /// default [trackerTaskPaint]; a tab with a close wears the hue's muted
  /// one ([SectionHue.mutedOne]), as [trackerTaskClosedPaint] the sky's.
  taskTab,
}

/// The paint of the Conversation's tasks and steps, its Task and Now: the
/// palette's green, «цвет Задачи и Сейчас (сводка) - зелёным из палитры»
/// (the owner's task 115, 2026-12-05), everywhere they stand. Sky from
/// «сделать цвет Задач и Сейчас по умолчанию небесным» (task 74,
/// 2026-12-03) till then.
const tasksPaint = SectionPaint(hue: SectionHue.green, step: 0, byOwner: false);

/// The paint of the console's tab over the centre: the palette's indigo,
/// «таб Консоли - индиго» (the owner's task 115, 2026-12-05). Sky from
/// «табу Консоли назначь Небесный цвет» (task 74, 2026-12-04) till then.
const consolePaint = SectionPaint(
  hue: SectionHue.indigo,
  step: 0,
  byOwner: false,
);

/// The paint of a tracker's task: its tab over the centre, the first line
/// of a session's summary, which names the task it holds, and the title on
/// the task's page. The palette's sky, a feature's sign's
/// (`trackerTypeHue`): «табы вкладок задач сделать небесного цвета», «цвет
/// задачи во вкладке Беседы - небесного цвета, как задача в шапке Задачи
/// и как значок фичи» (the owner's task 115, 2026-12-05). The summary's line
/// wore violet from task 80 till then, the page's title the tasks' sky.
const trackerTaskPaint = SectionPaint(
  hue: SectionHue.sky,
  step: 0,
  byOwner: false,
);

/// The paint of a tracker task's tab with a close over the centre, one
/// the session no longer holds, and of the group of those done: the
/// palette's muted sky, «цвет у табов задач с крестиком сделай приглушённым
/// небесным» (the owner's task 115, 2026-12-05). The tasks held keep
/// [trackerTaskPaint].
const trackerTaskClosedPaint = SectionPaint(
  hue: SectionHue.mutedSky,
  step: 0,
  byOwner: false,
);

/// The paint of the Conversation, its tab, its filters and the owner's
/// prompts on its page: the palette's orange, fixed from «закрепи цвета
/// Беседы и Задач» (the owner's task 74, 2026-12-04).
const historyPaint = SectionPaint(
  hue: SectionHue.orange,
  step: 0,
  byOwner: false,
);

/// The paint of the pickers' questions on the Conversation's page, in
/// place of bold: the palette's teal. «сами названия вопросов, которые
/// сейчас жирным. жирный можно будет тогда убрать. предложи цвет», and of
/// magenta, pink, violet and teal shown him, «teal, только Беседа» (the
/// owner's task 100, 2026-12-04).
const questionPaint = SectionPaint(
  hue: SectionHue.teal,
  step: 0,
  byOwner: false,
);

/// A colour the owner chose for a drawer, or for a block of the panels
/// (`blockColours`): one of the sections' palette, the colour of the
/// section the session shown stands in, or, for a block that tells of the
/// machine, the colour of the machine's state. No choice at all is the
/// drawer's own default, the block's grey, and is not one of these.
@immutable
final class DrawerColour {
  /// [hue] of the sections' palette.
  const DrawerColour.hue(SectionHue this.hue)
    : session = false,
      machine = false;

  /// The colour of the section the session shown stands in, in the Agents
  /// block.
  const DrawerColour.session() : hue = null, session = true, machine = false;

  /// Red, orange or grey as the machine's state goes: the incidents
  /// open (`machineHue`). Only a block's: «добавь графикам, происшествиям
  /// и процессам возможность автоматически менять цвет в зависимости
  /// от состояния машины: красный, оранжевый, серый» (task 54, the owner,
  /// 2026-12-03).
  const DrawerColour.machine() : hue = null, session = false, machine = true;

  final SectionHue? hue;
  final bool session;
  final bool machine;

  /// What the layout keeps: `session`, `machine`, or the hue's name.
  String get wire => session
      ? _sessionWire
      : machine
      ? _machineWire
      : hue!.name;

  static const _sessionWire = 'session';
  static const _machineWire = 'machine';

  /// The colour [value] names, or `null` for anything this build does not
  /// know, which reads as no choice.
  static DrawerColour? fromWire(Object? value) {
    if (value is! String) return null;
    if (value == _sessionWire) return const DrawerColour.session();
    if (value == _machineWire) return const DrawerColour.machine();
    return switch (sectionHueNamed(value)) {
      final hue? => DrawerColour.hue(hue),
      null => null,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is DrawerColour &&
      other.hue == hue &&
      other.session == session &&
      other.machine == machine;

  @override
  int get hashCode => Object.hash(hue, session, machine);
}

/// The drawers' colours kept in a layout, read from [value]: a drawer this
/// build does not know, a colour it does not know, and the session's and
/// the machine's, which no drawer wears, are dropped. Among the drawers no
/// longer known is `summary`, whose handle went with the summary's own
/// line, «надо убрать эту настройку для сводки» (the owner, 2026-11-28),
/// and `history` and `tasks`, whose colours are fixed: «закрепи цвета
/// Беседы и Задач и убери настройки из меню» (task 74, 2026-12-04).
Map<DrawerKind, DrawerColour> drawerColoursFromJson(Object? value) {
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final MapEntry(:key, :value) in value.entries)
      if (DrawerKind.values.where((kind) => kind.name == key).firstOrNull
          case final kind?)
        if (DrawerColour.fromWire(value) case final colour?
            when !colour.session && !colour.machine)
          kind: colour,
  });
}

/// [colours] as a layout keeps them.
Map<String, String> drawerColoursToJson(
  Map<DrawerKind, DrawerColour> colours,
) => {
  for (final MapEntry(:key, :value) in colours.entries) key.name: value.wire,
};
