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
/// there until they ask for another ([SessionHeading.items]). The limits of Claude first, where they came to the right end from
/// the bar's middle; then the incidents, «происшествия пусть будут первыми
/// в строке» (the owner, 2026-11-11), then the owner's agents, then the
/// helper and the machine. The processor and
/// the heat by the owner's task of 2026-11-11, the rest by the word of that
/// evening, «ждущие сессии (одним значком как в системном статусе), добавь
/// происшествия, память, не спать, связь с helper».
///
/// Stored by name ([SessionHeading.toJson]): a store from before an item
/// does not name it, and the item stands at its own place.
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

/// One item of the bar's right end, and whether it stands.
typedef StatusBarItemChoice = ({StatusBarItem item, bool shown});

/// The window's status line as the owner set it: which parts stand after the
/// session's name, in what order, whether a time says its minutes past a day,
/// which [StatusBarItem]s stand beside it and in what order, and whose limits
/// are left out.
@immutable
final class SessionHeading {
  /// Every part once, in [parts]'s order; a part [parts] leaves out stands
  /// where it stands in [initial], shown as it is there. The same of [items].
  factory SessionHeading({
    List<SessionHeadingChoice> parts = const [],
    bool exactTimes = false,
    bool limitPace = true,
    List<StatusBarItemChoice> items = const [],
    List<String> hiddenAccounts = const [],
  }) => SessionHeading._(
    [
      for (final (part, shown) in _each(SessionHeadingPart.values, [
        for (final (:part, :shown) in parts) (part, shown),
      ]))
        (part: part, shown: shown),
    ],
    exactTimes,
    limitPace,
    [
      for (final (item, shown) in _each(StatusBarItem.values, [
        for (final (:item, :shown) in items) (item, shown),
      ]))
        (item: item, shown: shown),
    ],
    List.unmodifiable({...hiddenAccounts}),
  );

  SessionHeading._(
    List<SessionHeadingChoice> parts,
    this.exactTimes,
    this.limitPace,
    List<StatusBarItemChoice> items,
    this.hiddenAccounts,
  ) : parts = List.unmodifiable(parts),
      items = List.unmodifiable(items);

  /// Each of [all] once, in the order of [chosen], one it leaves out shown at
  /// its own place.
  static List<(T, bool)> _each<T>(List<T> all, List<(T, bool)> chosen) {
    final kept = <(T, bool)>[];
    for (final choice in chosen) {
      if (kept.every((have) => have.$1 != choice.$1)) kept.add(choice);
    }
    for (final (index, one) in all.indexed) {
      if (kept.any((have) => have.$1 == one)) continue;
      kept.insert(math.min(index, kept.length), (one, true));
    }
    return kept;
  }

  /// The heading before the owner says anything: every part, in the order of
  /// [SessionHeadingPart], each shown.
  static final initial = SessionHeading();

  /// Every part, in the owner's order, hidden ones included.
  final List<SessionHeadingChoice> parts;

  /// A time of a day or more says its minutes too: «2 д 3 ч 14 мин» rather
  /// than «2 д 3 ч».
  final bool exactTimes;

  /// A limit that runs out before its reset says when beside its number, «7д
  /// 80%, до ~пт»: the owner has it off where the bar is short of room (task
  /// 648).
  final bool limitPace;

  /// Every [StatusBarItem], in the owner's order, hidden ones included.
  final List<StatusBarItemChoice> items;

  /// The logins of Claude whose limits the owner took off, by the names the
  /// settings file has them under ([accountName]). A login of no name here
  /// stands, a new one too.
  final List<String> hiddenAccounts;

  /// The name of the login of [slot] there. No folder has a slash in its name,
  /// so none is taken for the shared login, `.claude-shared` neither.
  static String accountName(String? slot) => slot ?? '/shared';

  /// Whether [item] stands on the bar.
  bool shows(StatusBarItem item) => shownItems.contains(item);

  /// The items that stand, in order.
  Iterable<StatusBarItem> get shownItems => [
    for (final choice in items)
      if (choice.shown) choice.item,
  ];

  /// Whether the limits of the login of [slot] stand while those of Claude do.
  bool showsAccount(String? slot) =>
      !hiddenAccounts.contains(accountName(slot));

  /// The parts that stand, in order.
  Iterable<SessionHeadingPart> get shown => [
    for (final choice in parts)
      if (choice.shown) choice.part,
  ];

  /// The same heading with [part] shown or not.
  SessionHeading withShown(SessionHeadingPart part, bool shown) => copyWith(
    parts: [
      for (final choice in parts)
        choice.part == part ? (part: part, shown: shown) : choice,
    ],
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
    return copyWith(parts: order);
  }

  SessionHeading withExactTimes(bool exact) => copyWith(exactTimes: exact);

  SessionHeading withLimitPace(bool shown) => copyWith(limitPace: shown);

  /// The same heading with [item] standing on the bar or not.
  SessionHeading withItem(StatusBarItem item, bool shown) => copyWith(
    items: [
      for (final choice in items)
        choice.item == item ? (item: item, shown: shown) : choice,
    ],
  );

  /// The same heading with the limits of the login of [slot] shown or not.
  SessionHeading withAccount(String? slot, bool shown) {
    final name = accountName(slot);
    return copyWith(
      hiddenAccounts: [
        for (final hidden in hiddenAccounts)
          if (hidden != name) hidden,
        if (!shown) name,
      ],
    );
  }

  SessionHeading copyWith({
    List<SessionHeadingChoice>? parts,
    bool? exactTimes,
    bool? limitPace,
    List<StatusBarItemChoice>? items,
    List<String>? hiddenAccounts,
  }) => SessionHeading(
    parts: parts ?? this.parts,
    exactTimes: exactTimes ?? this.exactTimes,
    limitPace: limitPace ?? this.limitPace,
    items: items ?? this.items,
    hiddenAccounts: hiddenAccounts ?? this.hiddenAccounts,
  );

  Map<String, Object?> toJson() => {
    'parts': [
      for (final choice in parts)
        {'part': choice.part.name, 'shown': choice.shown},
    ],
    'exact_times': exactTimes,
    'limit_pace': limitPace,
    'items': [
      for (final choice in items)
        {'item': choice.item.name, 'shown': choice.shown},
    ],
    'hidden_accounts': hiddenAccounts,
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
      // A layout of a window before task 648 has no word of it: shown.
      limitPace: json['limit_pace'] != false,
      items: switch (json['items']) {
        final List stored => [
          for (final entry in stored)
            if (entry case {
              'item': final String name,
              'shown': final bool shown,
            })
              if (StatusBarItem.values.asNameMap()[name] case final item?)
                (item: item, shown: shown),
        ],
        // A store from before they had an order says the hidden ones alone;
        // one of the day the processor and the heat stood alone at the line's
        // end, two flags of their own.
        _ => [
          for (final item in StatusBarItem.values)
            (
              item: item,
              shown: switch (json['hidden_items']) {
                final List hidden when hidden.contains(item.name) => false,
                _ => switch (item) {
                  StatusBarItem.processor => json['processor'] != false,
                  StatusBarItem.heat => json['heat'] != false,
                  _ => true,
                },
              },
            ),
        ],
      },
      hiddenAccounts: [
        if (json['hidden_accounts'] case final List hidden)
          ...hidden.whereType<String>(),
      ],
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
