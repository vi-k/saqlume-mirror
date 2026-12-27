import 'package:flutter/foundation.dart';

import '../panel/block_arrangement.dart';
import 'panel_tab.dart';
import 'tab_blocks.dart';

/// The block each guest stands under in its home tab, by the guest; null for
/// one that stands first there. See [shownWithout].
typedef GuestUnder = Map<CompactBlockKind, CompactBlockKind?>;

/// Whether [kind], put in [tab], is a guest in its home tab while what [tab]
/// needs is missing ([PanelTab.need]). A block whose home needs the same is
/// none: with [tab] its home holds nothing too.
bool canBeGuest(CompactBlockKind kind, PanelTab tab) =>
    tab.need != null && PanelTab.homeOf(kind).need != tab.need;

/// Whether [tab] holds nothing while the project has none of [missing].
bool _shut(PanelTab tab, Set<TabNeed> missing) => missing.contains(tab.need);

/// [stored] as the panels show it while the project has none of [missing], a
/// tracker or a repository (tasks 588, 591 and 593): the tabs that need it
/// hold nothing, and the blocks the owner carried to them from elsewhere are
/// guests in their home tabs, by the owner's word of 2026-12-27, «показать
/// на родных вкладках». Those whose home holds nothing either stand nowhere.
///
/// A guest stands under the block [under] names, while that one is there.
/// Otherwise beside its partner ([blockPartner]), in the order they are
/// stored in, or where a fresh layout has it ([initialTabBlocks]): under the
/// last of the blocks that come before it there.
TabBlocks shownWithout(
  TabBlocks stored,
  GuestUnder under,
  Set<TabNeed> missing,
) {
  final kept = [
    for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
      if (_shut(tab, missing)) ...blocks,
  ];
  final tabs = {
    for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
      tab: _shut(tab, missing) ? <CompactBlockKind>[] : [...blocks],
  };
  final waiting = [
    for (final kind in kept)
      if (!_shut(PanelTab.homeOf(kind), missing)) kind,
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
/// [shownWithout] made of [stored] and [missing], with a block carried in it.
///
/// A guest still in its home tab stays where it is stored, moved there or
/// not, and so do the blocks that stand nowhere; a guest carried anywhere
/// else leaves it.
/// Where the guests of a tab the carry changed stand in it is what `under`
/// says: the list stored for that tab does not name them. What [under] says
/// of the others stays, for the projects that miss something else.
({TabBlocks blocks, GuestUnder under}) storedAfterCarry(
  TabBlocks stored, {
  required TabBlocks shown,
  required TabBlocks after,
  required GuestUnder under,
  required Set<TabNeed> missing,
}) {
  final guests = {
    for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
      if (_shut(tab, missing))
        for (final kind in blocks)
          if (!_shut(PanelTab.homeOf(kind), missing) &&
              (after.tabs[PanelTab.homeOf(kind)] ?? const []).contains(kind))
            kind,
  };
  final placed = {...after.left, for (final tab in after.tabs.values) ...tab};
  // The blocks that are guests in [tab] in another project and not here:
  // each will stand there again.
  Set<CompactBlockKind> awayFrom(PanelTab tab) => {
    for (final MapEntry(key: other, value: blocks) in stored.tabs.entries)
      if (!_shut(other, missing))
        for (final kind in blocks)
          if (PanelTab.homeOf(kind) == tab && canBeGuest(kind, other)) kind,
  };
  CompactBlockKind? over(List<CompactBlockKind> blocks, CompactBlockKind of) {
    final at = blocks.indexOf(of);
    return at < 1 ? null : blocks[at - 1];
  }

  final blocks = (
    left: after.left,
    tabs: {
      for (final MapEntry(key: tab, value: blocks) in after.tabs.entries)
        if (!_shut(tab, missing))
          tab: [
            for (final kind in blocks)
              if (!guests.contains(kind)) kind,
          ],
      for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
        if (_shut(tab, missing))
          tab: [
            for (final kind in blocks)
              if (guests.contains(kind) || !placed.contains(kind)) kind,
          ],
    },
  );

  final places = {...under};
  for (final MapEntry(key: tab, value: put) in after.tabs.entries) {
    final before = shown.tabs[tab] ?? const [];
    if (listEquals(put, before)) continue;
    final away = awayFrom(tab);
    // Under a block that is not here now, and not touched by the carry: the
    // owner's order with that one stands.
    final kept = <CompactBlockKind>[];
    for (final guest in put.where(guests.contains)) {
      if (away.contains(under[guest]) &&
          over(put, guest) == over(before, guest)) {
        kept.add(guest);
      } else {
        places[guest] = over(put, guest);
      }
    }
    // But only while the tab shows what the owner put there: without its
    // neighbour a guest may stand elsewhere once the others have moved (the
    // review of task 593).
    for (final guest in kept) {
      if (listEquals(shownWithout(blocks, places, missing).tabs[tab], put)) {
        break;
      }
      places[guest] = over(put, guest);
    }
  }
  return (blocks: blocks, under: places);
}

/// What a layout wrote of its guests' places; an entry that names a block
/// this build does not know is left out.
GuestUnder guestUnderFromJson(Object? value) => Map.unmodifiable({
  if (value is Map)
    for (final MapEntry(key: name, value: over) in value.entries)
      if (movableNamed(name) case final guest?)
        if (over == null) guest: null else guest: ?movableNamed(over),
});
