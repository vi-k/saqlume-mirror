import 'dart:async';

import 'package:flutter/foundation.dart';

import 'tracker_model.dart';
import 'tracker_offers.dart';
import 'tracker_row_parts.dart' show trackerTasksIn;

// The offers a session's Conversation lists under its prompt (task 219):
// «нужен где-то в Беседе в одном месте список предложений, чтобы не искать
// их по задачам» (the owner, 2026-12-08). Of the items it holds or leads,
// and of every live task of the epic it leads, whoever holds that one: the
// owner's answer (б) to the requirements' first question.

/// An offer by where it lies: the project of the item's tab, the item's
/// number and the offer's.
typedef SessionOfferKey = ({String project, int item, int offer});

/// An open offer of an item a session holds or leads, for its Conversation
/// to list ([trackerSessionOffers]): the [project] as the item's tab names
/// it, the [item]'s number and [itemTitle], the [offer]'s number among the
/// item's, the item's [stamp] as the list said it, and the offer's [note]
/// as its feed says it, none while the feed is not read or does not read.
@immutable
final class SessionOffer {
  const SessionOffer({
    required this.project,
    required this.item,
    required this.itemTitle,
    required this.offer,
    this.stamp = '',
    this.note,
  });

  final String project;
  final int item;
  final String itemTitle;
  final int offer;
  final String stamp;
  final TrackerOffer? note;

  SessionOfferKey get key => (project: project, item: item, offer: offer);

  @override
  bool operator ==(Object other) =>
      other is SessionOffer &&
      other.project == project &&
      other.item == item &&
      other.itemTitle == itemTitle &&
      other.offer == offer &&
      other.stamp == stamp &&
      identical(other.note, note);

  @override
  int get hashCode => Object.hash(project, item, itemTitle, offer, stamp, note);

  @override
  String toString() => 'SessionOffer($project #$item/$offer)';
}

/// The open offers of the items the tabs [held] name — the tasks a session
/// holds and the epics it leads ([FileTabs.held]), in the order of their
/// tabs — and, after each epic, of every live task in it as its list has
/// them, whoever holds it. An item named twice — a task the session holds
/// in the epic it leads — counts once, where it came first. Each item's
/// offers by number: as many as the offers pills of those items count.
/// Their notes are [notes]' (`TrackerOfferNotes.of`). A list [listOf] has
/// not read yet names none.
List<SessionOffer> trackerSessionOffers({
  required TrackerList? Function(String project) listOf,
  required List<String> held,
  TrackerOfferNotes? notes,
}) {
  final seen = <(String, int)>{};
  final offers = <SessionOffer>[];
  void take(String project, TrackerList list, TrackerItem item) {
    if (!seen.add((list.project, item.number))) return;
    for (final number in [...item.openOffers]..sort()) {
      offers.add(
        SessionOffer(
          project: project,
          item: item.number,
          itemTitle: item.title,
          offer: number,
          stamp: item.stamp,
          note: notes?.of(project, item.number, number),
        ),
      );
    }
  }

  for (final path in held) {
    final tab = trackerTabOf(path);
    if (tab == null) continue;
    final list = listOf(tab.project);
    if (list == null) continue;
    final item = list.items
        .where((item) => item.number == tab.number)
        .firstOrNull;
    if (item == null) continue;
    take(tab.project, list, item);
    if (item.isEpic) {
      for (final task in trackerTasksIn(list, item)) {
        take(tab.project, list, task);
      }
    }
  }
  return offers;
}

/// Whether [listOf] has read the list of the project of each of the tabs
/// [held]: no offer of [trackerSessionOffers] then is none left, not none
/// read yet. The rule that folds them for the next («Н-А») waits for it
/// (requirement 13).
bool trackerSessionOffersKnown({
  required TrackerList? Function(String project) listOf,
  required List<String> held,
}) => held.every(
  (path) => switch (trackerTabOf(path)) {
    final tab? => listOf(tab.project) != null,
    null => true,
  },
);

/// The notes of the offers a Conversation lists, read from their items'
/// feeds ([read], `TrackerBook.task`): the list says only an offer's
/// number and where it stands, its title, session, project, advice and
/// text are its feed's. An item's feed is read again only when its stamp
/// changed ([want]), one read an item at a time; a feed that does not read
/// keeps what was read before, or the numbers alone, till the next stamp.
/// Tells its listeners when a read came.
final class TrackerOfferNotes extends ChangeNotifier {
  TrackerOfferNotes(this._read);

  final Future<TrackerTask> Function(String project, int number) _read;

  final _kept =
      <(String, int), ({String stamp, Map<int, TrackerOffer> notes})>{};
  final _reading = <(String, int)>{};
  var _disposed = false;

  /// Offer [offer] of item [item] of [project], as its feed said it last;
  /// none before it is read, or when it does not read.
  TrackerOffer? of(String project, int item, int offer) =>
      _kept[(project, item)]?.notes[offer];

  /// Reads the feeds of the items of [offers] whose stamps are not the ones
  /// read, after the current task: asked from a build. Forgets those of the
  /// other items with no open offer as [listOf] lists them, or gone from
  /// their list; of the items none of [offers] is of, with no [listOf]. One
  /// window's Conversations share the notes: another session's are not
  /// forgotten for not being this one's.
  void want(
    List<SessionOffer> offers, {
    TrackerList? Function(String project)? listOf,
  }) {
    final items = <(String, int), String>{
      for (final offer in offers) (offer.project, offer.item): offer.stamp,
    };
    _kept.removeWhere((item, _) {
      if (items.containsKey(item)) return false;
      if (listOf == null) return true;
      final list = listOf(item.$1);
      if (list == null) return false;
      final listed = list.items
          .where((each) => each.number == item.$2)
          .firstOrNull;
      return listed == null || listed.openOffers.isEmpty;
    });
    for (final MapEntry(key: item, value: stamp) in items.entries) {
      if (_reading.contains(item) || _kept[item]?.stamp == stamp) continue;
      _reading.add(item);
      scheduleMicrotask(() => unawaited(_readOne(item, stamp)));
    }
  }

  Future<void> _readOne((String, int) item, String stamp) async {
    Map<int, TrackerOffer>? notes;
    try {
      final task = await _read(item.$1, item.$2);
      notes = {
        for (final offer in trackerOffersOf(task))
          offer.offer.number: offer.offer,
      };
    } on Object {
      // What was read before, or the numbers alone, till the next stamp.
    }
    if (_disposed) return;
    _reading.remove(item);
    final was = _kept[item];
    _kept[item] = (stamp: stamp, notes: notes ?? was?.notes ?? const {});
    if (notes != null) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
