import 'package:flutter/foundation.dart';

import '../core/model/conversation.dart' show HistoryFilter;

/// How History of the agents' consoles was left: its tab shown or not, and
/// its filter. One for every session (`WindowLayout.historyDrawerOf`).
/// History stood as a drawer under the console as well, open or not and at
/// its share of the height, «иметь перед собой одновременно всегда готовую
/// сводку и часть консоли» (the owner, 2026-11-12), until «убери Беседу
/// из Консоли» (2026-12-04): what a build before it wrote of the drawer
/// is read as nothing. It kept when the owner was last told what History
/// is, and whether to tell again, till «Беседу хранить всегда на диске»
/// (the owner's task 296, 2026-12-13) took the telling away: what a build
/// before it wrote of that is read as nothing too.
@immutable
final class HistoryDrawerPlace {
  const HistoryDrawerPlace({
    this.filter = HistoryFilter.all,
    this.full = false,
  });

  /// Which entries its page shows, chosen in the row of filters in its
  /// header or in its menu.
  final HistoryFilter filter;

  /// Whether History's tab is shown, over the whole agent, its console
  /// under it unseen: «беседу сделать отдельной вкладкой наравне
  /// с Консолью» (the owner's task 74, 2026-12-03). ⌘Y and «View →
  /// Conversation» turn it on and off; a file shown over it keeps it, to
  /// come back to.
  final bool full;

  HistoryDrawerPlace copyWith({HistoryFilter? filter, bool? full}) =>
      HistoryDrawerPlace(
        filter: filter ?? this.filter,
        full: full ?? this.full,
      );

  Map<String, Object?> toJson() => {
    if (filter != HistoryFilter.all) 'filter': filter.name,
    if (full) 'full': true,
  };

  /// What was written, or History as it starts. «Сводка» written as its
  /// filter, before 2026-11-28, is «Всё».
  static HistoryDrawerPlace fromJson(Object? value) {
    if (value is! Map) return const HistoryDrawerPlace();
    return HistoryDrawerPlace(
      filter: HistoryFilter.fromName(value['filter']),
      full: value['full'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HistoryDrawerPlace &&
      other.filter == filter &&
      other.full == full;

  @override
  int get hashCode => Object.hash(filter, full);

  @override
  String toString() => 'HistoryDrawerPlace(filter: $filter, full: $full)';
}
