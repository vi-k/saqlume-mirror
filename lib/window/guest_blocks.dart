import 'package:flutter/foundation.dart';

import '../panel/block_arrangement.dart';
import 'panel_tab.dart';
import 'tab_blocks.dart';

/// The block each guest stands under in its home tab, by the guest; null for
/// one that stands first there. See [withoutTracker].
typedef GuestUnder = Map<CompactBlockKind, CompactBlockKind?>;

/// Whether [kind], put in the Tracker tab, is none of the tab's own: with no
/// tracker it is a guest in its home tab.
bool isTrackerGuest(CompactBlockKind kind) =>
    PanelTab.homeOf(kind) != PanelTab.tracker;

/// [stored] as the panels show it while the project has no tracker (task
/// 588): the Tracker tab holds nothing, and the blocks the owner carried to
/// it from elsewhere are guests in their home tabs, by the owner's word of
/// 2026-12-27, «показать на родных вкладках». The tab's own stand nowhere.
///
/// A guest stands under the block [under] names, while that one is there.
/// Otherwise beside its partner ([blockPartner]), in the order they are
/// stored in, or where a fresh layout has it ([initialTabBlocks]): under the
/// last of the blocks that come before it there.
TabBlocks withoutTracker(TabBlocks stored, GuestUnder under) {
  final kept = stored.tabs[PanelTab.tracker] ?? const [];
  final tabs = {
    for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
      tab: tab == PanelTab.tracker ? <CompactBlockKind>[] : [...blocks],
  };
  final waiting = [
    for (final kind in kept)
      if (isTrackerGuest(kind)) kind,
  ];
  List<CompactBlockKind> homeOf(CompactBlockKind guest) =>
      tabs.putIfAbsent(PanelTab.homeOf(guest), () => []);

  bool placedUnder(CompactBlockKind guest) {
    if (!under.containsKey(guest)) return false;
    final home = homeOf(guest);
    final over = under[guest];
    final at = over == null ? -1 : home.indexOf(over);
    if (over != null && at < 0) return false;
    home.insert(at + 1, guest);
    return true;
  }

  while (waiting.isNotEmpty) {
    // A guest under another guest waits for that one, however they are
    // stored; those left name a block that is not there, or each other.
    final next = waiting.where(placedUnder).firstOrNull;
    if (next != null) {
      waiting.remove(next);
      continue;
    }
    // First the one that waits for no other: placed after it, the other
    // still finds the place it is to stand under.
    final guest = waiting.firstWhere(
      (kind) => !waiting.contains(under[kind]),
      orElse: () => waiting.first,
    );
    waiting.remove(guest);
    final home = homeOf(guest);
    final partner = blockPartner(guest);
    final beside = partner == null ? -1 : home.indexOf(partner);
    if (beside >= 0) {
      final over = kept.indexOf(guest) < kept.indexOf(partner!);
      home.insert(over ? beside : beside + 1, guest);
      continue;
    }
    final fresh = initialTabBlocks[PanelTab.homeOf(guest)] ?? const [];
    final before = fresh.take(fresh.indexOf(guest).clamp(0, fresh.length));
    home.insert(home.lastIndexWhere(before.contains) + 1, guest);
  }
  return (left: stored.left, tabs: tabs);
}

/// What the owner's carry left to store: [after] is [shown], which
/// [withoutTracker] made of [stored], with a block carried in it.
///
/// A guest still in its home tab stays the Tracker tab's, moved there or
/// not, and so do the tab's own; a guest carried anywhere else leaves it.
/// Where the guests of a tab the carry changed stand in it is what `under`
/// says: the list stored for that tab does not name them.
({TabBlocks blocks, GuestUnder under}) storedAfterCarry(
  TabBlocks stored, {
  required TabBlocks shown,
  required TabBlocks after,
  required GuestUnder under,
}) {
  final kept = stored.tabs[PanelTab.tracker] ?? const [];
  final guests = {
    for (final kind in kept)
      if (isTrackerGuest(kind) &&
          (after.tabs[PanelTab.homeOf(kind)] ?? const []).contains(kind))
        kind,
  };
  final placed = {...after.left, for (final tab in after.tabs.values) ...tab};
  return (
    blocks: (
      left: after.left,
      tabs: {
        for (final MapEntry(key: tab, value: blocks) in after.tabs.entries)
          if (tab != PanelTab.tracker)
            tab: [
              for (final kind in blocks)
                if (!guests.contains(kind)) kind,
            ],
        PanelTab.tracker: [
          for (final kind in kept)
            if (guests.contains(kind) || !placed.contains(kind)) kind,
        ],
      },
    ),
    under: {
      for (final MapEntry(key: guest, value: over) in under.entries)
        if (guests.contains(guest)) guest: over,
      for (final MapEntry(key: tab, value: blocks) in after.tabs.entries)
        if (!listEquals(blocks, shown.tabs[tab]))
          for (final (at, kind) in blocks.indexed)
            if (guests.contains(kind)) kind: at == 0 ? null : blocks[at - 1],
    },
  );
}

/// What a layout wrote of its guests' places; an entry that names a block
/// this build does not know is left out.
GuestUnder guestUnderFromJson(Object? value) => Map.unmodifiable({
  if (value is Map)
    for (final MapEntry(key: name, value: over) in value.entries)
      if (movableNamed(name) case final guest?)
        if (over == null) guest: null else guest: ?movableNamed(over),
});
