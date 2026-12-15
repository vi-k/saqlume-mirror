import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// A part of the heading over what a session says of its work, after its
/// name. The owner's word of 2026-11-07: «нужны настройки этой линии со
/// всеми возможными параметрами, чтобы пользователь сам мог выбрать».
enum SessionHeadingPart {
  /// The state and how long the session has been in it: «работает 3 мин».
  state,

  /// How long ago its conversation began, which a resumed session began
  /// before its process: «нужно и время от начала беседы».
  conversation,

  /// How long its process has lived: «покажи полное время жизни сессии
  /// в заголовке».
  process,

  /// Its folder, the main checkout's for a worktree.
  folder,

  /// Its branch, or its commit when on none.
  branch,

  /// What the branch has that its upstream lacks, and the other way: `↑N ↓M`.
  pushed,

  /// A worktree's commits that main lacks, `+N`, or «влита».
  againstMain,

  /// How full the session's context is before Claude Code compacts it,
  /// «контекст 41%». Last, as it is about the session and not its checkout:
  /// «контекст к левому списку, в конец. т.к. относится к сессии» (the
  /// owner, 2026-12-07, task 94).
  context,
}

/// What the owner may take off the window's status bar besides the parts of
/// the session's line: what stands at its right end, in the order it stands
/// there. The limits of Claude first, where they came to the right end from
/// the bar's middle; then the incidents, «происшествия пусть будут первыми
/// в строке» (the owner, 2026-11-11), then the owner's agents, then the
/// helper and the machine. The processor and
/// the heat by the owner's task of 2026-11-11, the rest by the word of that
/// evening, «ждущие сессии (одним значком как в системном статусе), добавь
/// происшествия, память, не спать, связь с helper».
///
/// Stored by name ([SessionHeading.toJson]): a store from before an item
/// does not name it, and the item stands.
enum StatusBarItem {
  /// Whether the tracker of the centre's project is saved to its repository,
  /// and a press that saves it: left of the limits, in the menu's session
  /// group (the owner's choice of 2026-12-15, task 88).
  trackerSaving,

  /// How much of the Claude subscription's limits the login of the session
  /// in the centre has used: «перемести индикатор к правой группе, также
  /// через среднюю точку» (the owner, 2026-12-04).
  limits,

  /// How much of the codex subscription's limits the owner has used, as
  /// codex's conversations last said (task 79), standing after Claude's.
  codexLimits,

  /// The incidents open now, or a tick for none.
  incidents,

  /// The robot of the status bar: whether the owner's agents work, wait or
  /// call.
  agents,

  /// The mode of «Не спать».
  sleep,

  /// Whether a closed lid is held too: a red robot, grey when let go. «раздели значки "Спать" средней точкой» (the owner,
  /// 2026-11-11).
  lid,

  /// Whether the helper answers.
  helper,

  /// How much of the machine's memory is used, in the colour of its
  /// pressure.
  memory,

  /// The machine's processor: its share of the whole machine.
  processor,

  /// The machine's heat, a thermometer.
  heat,
}

/// The groups the bar's menu puts its items under, in its order: «в
/// контекстном меню панели разбей всё по группам: Сессия, Аккаунт, Машина»
/// (the owner, 2026-12-07, task 94). The session's parts are all
/// [session]'s, the items of the right edge are each one's [StatusBarItem.group],
/// the tracker's saving the session's too.
enum StatusBarGroup { session, account, machine }

/// Where each item of the right edge stands in the bar's menu. Every item
/// named, none by default: a new one has to be given its group.
extension StatusBarItemGroup on StatusBarItem {
  StatusBarGroup get group => switch (this) {
    StatusBarItem.trackerSaving => StatusBarGroup.session,
    StatusBarItem.limits || StatusBarItem.codexLimits => StatusBarGroup.account,
    StatusBarItem.incidents ||
    StatusBarItem.agents ||
    StatusBarItem.sleep ||
    StatusBarItem.lid ||
    StatusBarItem.helper ||
    StatusBarItem.memory ||
    StatusBarItem.processor ||
    StatusBarItem.heat => StatusBarGroup.machine,
  };
}

/// One part of the heading, and whether it stands.
typedef SessionHeadingChoice = ({SessionHeadingPart part, bool shown});

/// The window's status line as the owner set it: which parts stand after the
/// session's name, in what order, whether a time says its minutes past a day,
/// and which [StatusBarItem]s stand beside it.
@immutable
final class SessionHeading {
  /// Every part once, in [parts]'s order; a part [parts] leaves out stands
  /// where it stands in [initial], shown as it is there.
  factory SessionHeading({
    List<SessionHeadingChoice> parts = const [],
    bool exactTimes = false,
    Set<StatusBarItem> hiddenItems = const {},
  }) {
    final kept = <SessionHeadingChoice>[];
    for (final choice in parts) {
      if (kept.every((have) => have.part != choice.part)) kept.add(choice);
    }
    for (final (index, part) in SessionHeadingPart.values.indexed) {
      if (kept.any((have) => have.part == part)) continue;
      kept.insert(math.min(index, kept.length), (part: part, shown: true));
    }
    return SessionHeading._(
      List.unmodifiable(kept),
      exactTimes,
      Set.unmodifiable(hiddenItems),
    );
  }

  const SessionHeading._(this.parts, this.exactTimes, this.hiddenItems);

  /// The heading before the owner says anything: every part, in the order of
  /// [SessionHeadingPart], each shown.
  static final initial = SessionHeading();

  /// Every part, in the owner's order, hidden ones included.
  final List<SessionHeadingChoice> parts;

  /// A time of a day or more says its minutes too: «2 д 3 ч 14 мин» rather
  /// than «2 д 3 ч».
  final bool exactTimes;

  /// The [StatusBarItem]s the owner took off; everything else stands.
  final Set<StatusBarItem> hiddenItems;

  /// Whether [item] stands on the bar.
  bool shows(StatusBarItem item) => !hiddenItems.contains(item);

  /// The parts that stand, in order.
  Iterable<SessionHeadingPart> get shown => [
    for (final choice in parts)
      if (choice.shown) choice.part,
  ];

  /// The same heading with [part] shown or not.
  SessionHeading withShown(SessionHeadingPart part, bool shown) =>
      SessionHeading(
        parts: [
          for (final choice in parts)
            choice.part == part ? (part: part, shown: shown) : choice,
        ],
        exactTimes: exactTimes,
        hiddenItems: hiddenItems,
      );

  /// The same heading with the part at [index] moved one place up or down;
  /// itself at either end.
  SessionHeading moved(int index, {required bool up}) {
    final to = up ? index - 1 : index + 1;
    if (index < 0 || index >= parts.length || to < 0 || to >= parts.length) {
      return this;
    }
    final order = [...parts];
    order[to] = parts[index];
    order[index] = parts[to];
    return SessionHeading(
      parts: order,
      exactTimes: exactTimes,
      hiddenItems: hiddenItems,
    );
  }

  SessionHeading withExactTimes(bool exact) =>
      SessionHeading(parts: parts, exactTimes: exact, hiddenItems: hiddenItems);

  /// The same heading with [item] standing on the bar or not.
  SessionHeading withItem(StatusBarItem item, bool shown) => SessionHeading(
    parts: parts,
    exactTimes: exactTimes,
    hiddenItems: shown
        ? hiddenItems.difference({item})
        : hiddenItems.union({item}),
  );

  Map<String, Object?> toJson() => {
    'parts': [
      for (final choice in parts)
        {'part': choice.part.name, 'shown': choice.shown},
    ],
    'exact_times': exactTimes,
    'hidden_items': [
      for (final item in StatusBarItem.values)
        if (hiddenItems.contains(item)) item.name,
    ],
  };

  /// A stored heading; a part this build does not know is dropped, one it
  /// knows and the store does not stands where [initial] has it. Anything
  /// else reads as [initial].
  static SessionHeading fromJson(Object? json) {
    if (json is! Map) return initial;
    return SessionHeading(
      parts: [
        if (json['parts'] case final List stored)
          for (final entry in stored)
            if (entry case {
              'part': final String name,
              'shown': final bool shown,
            })
              if (SessionHeadingPart.values.asNameMap()[name] case final part?)
                (part: part, shown: shown),
      ],
      exactTimes: json['exact_times'] == true,
      // Shown unless the store says otherwise. A store of the day the
      // processor and the heat stood alone at the line's end says them as
      // two flags of their own.
      hiddenItems: {
        if (json['hidden_items'] case final List hidden)
          for (final name in hidden) ?StatusBarItem.values.asNameMap()[name],
        if (json['processor'] == false) StatusBarItem.processor,
        if (json['heat'] == false) StatusBarItem.heat,
      },
    );
  }
}

/// Tells the fields under the consoles below it how the owner set their
/// heading.
class SessionHeadingScope extends InheritedWidget {
  const SessionHeadingScope({
    super.key,
    required this.heading,
    required super.child,
  });

  final SessionHeading heading;

  /// The heading below [context]: [SessionHeading.initial] with no scope
  /// above it.
  static SessionHeading of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SessionHeadingScope>()
          ?.heading ??
      SessionHeading.initial;

  @override
  bool updateShouldNotify(SessionHeadingScope oldWidget) =>
      !identical(heading, oldWidget.heading);
}
