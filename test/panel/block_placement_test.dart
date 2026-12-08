import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/block_arrangement.dart';

/// Where a block a list never named ends up.
///
/// The four placements are exercised with a table of their own rather than
/// through the panel: no block declares an anchor yet, and the rule that reads
/// one has to work before the first that does — otherwise the first block to
/// declare one discovers the rule and the bug in the same afternoon.
void main() {
  const all = CompactBlockKind.values;
  const anchor = CompactBlockKind.agents;

  List<CompactBlockKind> place(
    List<CompactBlockKind> standing,
    List<CompactBlockKind> unnamed, {
    required BlockPlacement placement,
    bool drop = true,
  }) => placeUnnamed(
    standing,
    unnamed,
    dropWhenAnchorMissing: drop,
    placementOf: (kind) => placement,
  );

  test('the top goes above everything the owner arranged', () {
    expect(
      place(
        [anchor, CompactBlockKind.alerts],
        [CompactBlockKind.devices],
        placement: const PanelTop(),
      ),
      [CompactBlockKind.devices, anchor, CompactBlockKind.alerts],
    );
  });

  /// Several of them keep the order they are declared in rather than arriving
  /// reversed, which is what inserting each at nought would have done.
  test('several tops keep the order they are declared in', () {
    expect(
      place(
        [anchor],
        [CompactBlockKind.devices, CompactBlockKind.charts1],
        placement: const PanelTop(),
      ),
      [CompactBlockKind.devices, CompactBlockKind.charts1, anchor],
    );
  });

  test('the bottom goes under everything he arranged', () {
    expect(
      place(
        [anchor],
        [CompactBlockKind.devices],
        placement: const PanelBottom(),
      ),
      [anchor, CompactBlockKind.devices],
    );
  });

  test('an anchored block stands beside the block it names', () {
    expect(
      place(
        [CompactBlockKind.alerts, anchor, CompactBlockKind.processes],
        [CompactBlockKind.devices],
        placement: const AboveBlock(anchor),
      ),
      [
        CompactBlockKind.alerts,
        CompactBlockKind.devices,
        anchor,
        CompactBlockKind.processes,
      ],
    );
    expect(
      place(
        [CompactBlockKind.alerts, anchor, CompactBlockKind.processes],
        [CompactBlockKind.devices],
        placement: const BelowBlock(anchor),
      ),
      [
        CompactBlockKind.alerts,
        anchor,
        CompactBlockKind.devices,
        CompactBlockKind.processes,
      ],
    );
  });

  /// A block that names another has nothing to say without it: it is placed by
  /// where that one stands, and with that one gone there is no such place.
  test('an anchored block is left out when its anchor is not there', () {
    expect(
      place(
        [CompactBlockKind.alerts],
        [CompactBlockKind.devices],
        placement: const BelowBlock(anchor),
      ),
      [CompactBlockKind.alerts],
    );
  });

  /// The page that arranges the panel must show it anyway. A row he cannot see
  /// is a row he cannot switch on — and the anchor he would switch on to bring
  /// it back is on that same page.
  test('the arranging page keeps a block whose anchor is not there', () {
    expect(
      place(
        [CompactBlockKind.alerts],
        [CompactBlockKind.devices],
        placement: const AboveBlock(anchor),
        drop: false,
      ),
      [CompactBlockKind.alerts, CompactBlockKind.devices],
    );
  });

  /// One anchored block may hang off another, so the passes go on while any of
  /// them found its place.
  test('a block anchored to an anchored block still lands', () {
    final order = placeUnnamed(
      [anchor],
      [CompactBlockKind.devices, CompactBlockKind.charts1],
      dropWhenAnchorMissing: true,
      placementOf: (kind) => switch (kind) {
        CompactBlockKind.charts1 => const BelowBlock(CompactBlockKind.devices),
        _ => const BelowBlock(anchor),
      },
    );

    expect(order, [anchor, CompactBlockKind.devices, CompactBlockKind.charts1]);
  });

  /// Every block has to say where it goes, and a new one cannot be added
  /// without answering. The switch in `declaredPlacement` is what makes that a
  /// compile error; this is what makes it a true answer.
  test('every block this build has declares a placement', () {
    for (final kind in all) {
      expect(declaredPlacement(kind), isA<BlockPlacement>(), reason: kind.name);
    }
  });
}
