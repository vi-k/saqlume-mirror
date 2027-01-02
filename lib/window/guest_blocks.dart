import 'package:flutter/foundation.dart';

import '../panel/block_arrangement.dart';
import 'panel_tab.dart';
import 'tab_blocks.dart';

/// The block each guest stands under in its home tab, by the guest; null for
/// one that stands first there. See [shownWithout].
typedef GuestUnder = Map<CompactBlockKind, CompactBlockKind?>;

/// Whether [kind] is a guest in its home tab in some project, by where [stored]
/// has it: neither there nor on the left, and only on panels that hold nothing
/// in some project ([shuts]). One the owner took off its home tab while it stood
/// on such a panel ([notAtHome]) is a guest in none.
bool mayBeGuest(
  CompactBlockKind kind,
  TabBlocks stored, {
  required bool Function(SidePanel panel) shuts,
  required Set<CompactBlockKind> notAtHome,
}) {
  if (notAtHome.contains(kind) || stored.left.contains(kind)) return false;
  final panels = [
    for (final MapEntry(key: panel, value: blocks) in stored.tabs.entries)
      if (blocks.contains(kind)) panel,
  ];
  return panels.isNotEmpty &&
      panels.every((panel) => panel != PanelTab.homeOf(kind) && shuts(panel));
}

/// The guests of [stored] while the panels of [shut] hold nothing, each with the
/// panel it is a guest from: the blocks that stand nowhere else now, by the
/// owner's word of 2026-12-27, «показать на родных вкладках». One on the left or
/// on another panel on show does not ask to its home tab (task 662), nor does
/// one of [notAtHome].
///
/// They come in the order they are stored, and a block shut on several panels
/// is the first one's, the tabs in the order of [PanelTab.values] before the
/// owner's own by their ids: whose folds a guest has is not for the order of
/// the buttons to say.
Map<CompactBlockKind, SidePanel> guestsOf(
  TabBlocks stored,
  Set<SidePanel> shut, {
  Set<CompactBlockKind> notAtHome = const {},
}) {
  final away = {
    ...notAtHome,
    ...stored.left,
    for (final MapEntry(key: panel, value: blocks) in stored.tabs.entries)
      if (!shut.contains(panel)) ...blocks,
  };
  final guests = <CompactBlockKind, SidePanel>{};
  for (final panel in _byThemselves(stored.tabs.keys.where(shut.contains))) {
    for (final kind in stored.tabs[panel]!) {
      if (away.contains(kind) || shut.contains(PanelTab.homeOf(kind))) continue;
      guests.putIfAbsent(kind, () => panel);
    }
  }
  return guests;
}

List<SidePanel> _byThemselves(Iterable<SidePanel> panels) => [
  for (final tab in PanelTab.values)
    if (panels.contains(tab)) tab,
  ...panels.whereType<OwnPanel>().toList()
    ..sort((a, b) => a.id.compareTo(b.id)),
];

/// [stored] as the panels show it while those of [shut] hold nothing: the tabs
/// that need what the project has not (tasks 588, 591 and 593) and the panels
/// not seen in it (task 663). The blocks the owner carried to them from
/// elsewhere are guests in their home tabs ([guestsOf]). Those whose home holds
/// nothing either stand nowhere.
///
/// A guest stands under the block [under] names, while that one is there.
/// Otherwise beside its partner ([blockPartner]), in the order they are
/// stored in, or where a fresh layout has it ([freshPlace]). A pair stands side
/// by side whatever [under] says: the partner may have been put there since.
TabBlocks shownWithout(
  TabBlocks stored,
  GuestUnder under,
  Set<SidePanel> shut, {
  Set<CompactBlockKind> notAtHome = const {},
}) {
  final guests = [...guestsOf(stored, shut, notAtHome: notAtHome).keys];
  final tabs = {
    for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
      tab: shut.contains(tab) ? <CompactBlockKind>[] : [...blocks],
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
/// [shownWithout] made of [stored] and [shut], with a block carried in it, or
/// put on a panel or taken off one.
///
/// The panels of [shut] stay as they are stored, whatever was done here: a block
/// taken off a tab in this project would else go from a panel of another, which
/// the owner does not see now (task 663). A guest still in its home tab, moved
/// there or not, is theirs and is not stored there. So a guest put on one more
/// panel is stored on both, and is a guest no more while that one is on show.
/// Where the guests of a tab the change touched stand in it is what `under`
/// says: the list stored for that tab does not name them. What [under] says
/// of the others stays, for the projects that shut something else
/// ([elsewhere], whether a block is a guest in some).
({TabBlocks blocks, GuestUnder under}) storedAfterCarry(
  TabBlocks stored, {
  required TabBlocks shown,
  required TabBlocks after,
  required GuestUnder under,
  required Set<SidePanel> shut,
  required Set<CompactBlockKind> notAtHome,
  required bool Function(CompactBlockKind kind) elsewhere,
}) {
  final from = guestsOf(stored, shut, notAtHome: notAtHome);
  bool home(CompactBlockKind kind) =>
      (after.tabs[PanelTab.homeOf(kind)] ?? const []).contains(kind);
  final guests = {...from.keys.where(home)};
  // The blocks that are guests in [tab] in another project and not here:
  // each will stand there again.
  Set<CompactBlockKind> awayFrom(SidePanel tab) => {
    for (final blocks in stored.tabs.values)
      for (final kind in blocks)
        if (PanelTab.homeOf(kind) == tab &&
            !from.containsKey(kind) &&
            elsewhere(kind))
          kind,
  };
  CompactBlockKind? over(List<CompactBlockKind> blocks, CompactBlockKind of) {
    final at = blocks.indexOf(of);
    return at < 1 ? null : blocks[at - 1];
  }

  final blocks = (
    left: after.left,
    tabs: {
      for (final MapEntry(key: tab, value: blocks) in stored.tabs.entries)
        tab: shut.contains(tab)
            ? blocks
            : [
                for (final kind in after.tabs[tab] ?? blocks)
                  if (!guests.contains(kind) || PanelTab.homeOf(kind) != tab)
                    kind,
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
      final now = shownWithout(blocks, places, shut, notAtHome: notAtHome);
      if (listEquals(now.tabs[tab], put)) break;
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
      if (panelBlockNamed(name) case final guest?)
        if (over == null) guest: null else guest: ?panelBlockNamed(over),
});
