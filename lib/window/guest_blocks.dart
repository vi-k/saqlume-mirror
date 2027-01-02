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

/// The panels [stored] has [kind] on, the left as null.
Iterable<PanelTab?> _placesOf(TabBlocks stored, CompactBlockKind kind) => [
  if (stored.left.contains(kind)) null,
  for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
    if (blocks.contains(kind)) tab,
];

/// Whether [kind] is a guest in its home tab in some project, by where [stored]
/// has it: only on tabs that hold nothing there while that one does
/// ([canBeGuest]).
bool mayBeGuest(CompactBlockKind kind, TabBlocks stored) {
  final places = _placesOf(stored, kind);
  return places.isNotEmpty &&
      places.every((tab) => tab != null && canBeGuest(kind, tab));
}

/// The guests of [stored] while the project has none of [missing], in the order
/// they are stored, each with the tab it is a guest from, the first of its own:
/// the blocks that stand nowhere else now, by the owner's word of 2026-12-27,
/// «показать на родных вкладках». One on the left or in another tab on show
/// does not ask to its home tab (task 662).
Map<CompactBlockKind, PanelTab> guestsOf(
  TabBlocks stored,
  Set<TabNeed> missing,
) {
  final standing = {
    ...stored.left,
    for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
      if (!_shut(tab, missing)) ...blocks,
  };
  final guests = <CompactBlockKind, PanelTab>{};
  for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries) {
    if (!_shut(tab, missing)) continue;
    for (final kind in blocks) {
      if (standing.contains(kind) || _shut(PanelTab.homeOf(kind), missing)) {
        continue;
      }
      guests.putIfAbsent(kind, () => tab);
    }
  }
  return guests;
}

/// [stored] as the panels show it while the project has none of [missing], a
/// tracker or a repository (tasks 588, 591 and 593): the tabs that need it
/// hold nothing, and the blocks the owner carried to them from elsewhere are
/// guests in their home tabs ([guestsOf]). Those whose home holds nothing
/// either stand nowhere.
///
/// A guest stands under the block [under] names, while that one is there.
/// Otherwise beside its partner ([blockPartner]), in the order they are
/// stored in, or where a fresh layout has it ([freshPlace]). A pair stands side
/// by side whatever [under] says: the partner may have been put there since.
TabBlocks shownWithout(
  TabBlocks stored,
  GuestUnder under,
  Set<TabNeed> missing,
) {
  final guests = [...guestsOf(stored, missing).keys];
  final tabs = {
    for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
      tab: _shut(tab, missing) ? <CompactBlockKind>[] : [...blocks],
  };
  final waiting = [...guests];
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
      final there = guests.indexOf(partner!);
      final over = there < 0
          ? guest == CompactBlockKind.mainFiles
          : guests.indexOf(guest) < there;
      home.insert(over ? beside : beside + 1, guest);
      continue;
    }
    home.insert(freshPlace(home, guest), guest);
  }
  for (final guest in guests) {
    _besidePartner(homeOf(guest), guest, guests);
  }
  return (left: stored.left, tabs: tabs);
}

/// [guest] and its partner side by side in [home], the one over the other as
/// they stand: the guest goes to the block that stands there by itself, and
/// with both of them [guests] the lower goes to the upper.
void _besidePartner(
  List<CompactBlockKind> home,
  CompactBlockKind guest,
  List<CompactBlockKind> guests,
) {
  final partner = blockPartner(guest);
  if (partner == null) return;
  final at = home.indexOf(guest);
  final there = home.indexOf(partner);
  if (there < 0 || (there - at).abs() == 1) return;
  final over = at < there;
  final moved = guests.contains(partner) && over ? partner : guest;
  final stays = moved == guest ? partner : guest;
  home.remove(moved);
  final to = home.indexOf(stays);
  home.insert((moved == guest) == over ? to : to + 1, moved);
}

/// What the owner's change left to store: [after] is [shown], which
/// [shownWithout] made of [stored] and [missing], with a block carried in it,
/// or put on a panel or taken off one.
///
/// A guest still in its home tab stays where it is stored, moved there or
/// not, and so do the blocks that stand nowhere; a guest gone from there
/// leaves the one tab it was a guest from, and stays in any other ([guestsOf]).
/// So a guest put on one more panel is stored in both, and is a guest no more
/// while that one is on show.
/// Where the guests of a tab the change touched stand in it is what `under`
/// says: the list stored for that tab does not name them. What [under] says
/// of the others stays, for the projects that miss something else.
({TabBlocks blocks, GuestUnder under}) storedAfterCarry(
  TabBlocks stored, {
  required TabBlocks shown,
  required TabBlocks after,
  required GuestUnder under,
  required Set<TabNeed> missing,
}) {
  final from = guestsOf(stored, missing);
  bool home(CompactBlockKind kind) =>
      (after.tabs[PanelTab.homeOf(kind)] ?? const []).contains(kind);
  final guests = {...from.keys.where(home)};
  // The blocks that are guests in [tab] in another project and not here:
  // each will stand there again.
  Set<CompactBlockKind> awayFrom(PanelTab tab) => {
    for (final blocks in stored.tabs.values)
      for (final kind in blocks)
        if (PanelTab.homeOf(kind) == tab &&
            !from.containsKey(kind) &&
            mayBeGuest(kind, stored))
          kind,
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
              if (!guests.contains(kind) || PanelTab.homeOf(kind) != tab) kind,
          ],
      for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
        if (_shut(tab, missing))
          tab: [
            for (final kind in blocks)
              if (from[kind] != tab || home(kind)) kind,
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
    for (final guest in put.where(
      (kind) => guests.contains(kind) && PanelTab.homeOf(kind) == tab,
    )) {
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

/// [stored] with [kind], which the owner took off its home tab, gone from the
/// tabs that hold nothing now as well, when it would come straight back from
/// them as a guest (task 662).
TabBlocks withoutComingBack(
  TabBlocks stored,
  CompactBlockKind kind,
  Set<TabNeed> missing,
) => !guestsOf(stored, missing).containsKey(kind)
    ? stored
    : (
        left: stored.left,
        tabs: {
          for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
            tab: [
              for (final other in blocks)
                if (other != kind || !_shut(tab, missing)) other,
            ],
        },
      );

/// What a layout wrote of its guests' places; an entry that names a block
/// this build does not know is left out.
GuestUnder guestUnderFromJson(Object? value) => Map.unmodifiable({
  if (value is Map)
    for (final MapEntry(key: name, value: over) in value.entries)
      if (panelBlockNamed(name) case final guest?)
        if (over == null) guest: null else guest: ?panelBlockNamed(over),
});
