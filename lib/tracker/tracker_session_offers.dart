import 'dart:async';

import 'package:flutter/foundation.dart';

import 'tracker_edits.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart';
import 'tracker_questions.dart';
import 'tracker_row_parts.dart' show trackerTasksIn;
import 'tracker_stage_actions.dart';

// The offers a session's Conversation lists under its prompt (task 219):
// «нужен где-то в Беседе в одном месте список предложений, чтобы не искать
// их по задачам» (the owner, 2026-12-08). Of the items it holds or leads,
// and of every live task of the epic it leads, whoever holds that one: the
// owner's answer (б) to the requirements' first question.

/// What of an item waits for the owner's decision (task 267).
enum SessionOfferKind {
  /// A session's question, to be answered.
  question,

  /// A finding beyond the task, offered to the owner.
  finding,

  /// The stage the item was handed over at, to be accepted.
  acceptance,

  /// A session's edit of a periodic task, to be accepted or rejected (task
  /// 334): the session that proposed it lists it, holding the task or not.
  edit,
}

/// An offer by where it lies: the project of the item's tab, the item's
/// number and the offer's; 0 for the acceptance of the item's stage.
typedef SessionOfferKey = ({String project, TrackerRef item, int offer});

/// What waits for the owner on an item a session holds or leads, for its
/// Conversation to list ([trackerSessionOffers]), of one [kind]: the [project] as the item's tab names
/// it, the [item]'s number and [itemTitle], the [offer]'s number among the
/// item's, the item's [stamp] as the list said it, and the offer's [note]
/// as its feed says it, none while the feed is not read or does not read;
/// a [question]'s the same, [optional] when it may be left. An acceptance
/// has the item's [actions], and the name of the session that handed it
/// over, [by], when the window knows it.
@immutable
final class SessionOffer {
  const SessionOffer({
    required this.project,
    required this.item,
    required this.itemTitle,
    required this.offer,
    this.kind = SessionOfferKind.finding,
    this.stamp = '',
    this.note,
    this.question,
    this.optional = false,
    this.actions,
    this.by,
    this.edit,
    this.editStale = false,
    this.reason,
  });

  final SessionOfferKind kind;

  final String project;

  /// The item it is of: a routine's edit by its key (task 426).
  final TrackerRef item;
  final String itemTitle;
  final int offer;
  final String stamp;
  final TrackerOffer? note;
  final TrackerQuestion? question;
  final bool optional;
  final TrackerStageActions? actions;
  final String? by;

  /// An edit's note as its feed says it (task 334); none while the feed is
  /// not read.
  final TrackerRoutineEdit? edit;

  /// An edit's reason as the list's row carries it
  /// ([TrackerItem.editOpen]): its title while the feed is not read.
  final String? reason;

  /// Whether the edit was written over a task changed since, as the helper
  /// said when its feed was read: it can only be rejected.
  final bool editStale;

  SessionOfferKey get key => (project: project, item: item, offer: offer);

  @override
  bool operator ==(Object other) =>
      other is SessionOffer &&
      other.project == project &&
      other.item == item &&
      other.itemTitle == itemTitle &&
      other.offer == offer &&
      other.stamp == stamp &&
      other.kind == kind &&
      other.optional == optional &&
      other.by == by &&
      other.actions?.stage == actions?.stage &&
      other.actions?.openComments == actions?.openComments &&
      identical(other.question, question) &&
      identical(other.note, note) &&
      identical(other.edit, edit) &&
      other.editStale == editStale &&
      other.reason == reason;

  @override
  int get hashCode =>
      Object.hash(project, item, itemTitle, offer, stamp, note, question, kind);

  @override
  String toString() => 'SessionOffer($project #$item/$offer)';
}

/// What waits for the owner's decision on the items the tabs [held] name — the tasks a session
/// holds and the epics it leads ([FileTabs.held]), in the order of their
/// tabs — and, after each epic, of every live task in it as its list has
/// them, whoever holds it. An item named twice — a task the session holds
/// in the epic it leads — counts once, where it came first. Each item's
/// questions by number, then its findings, then the acceptance of the stage it
/// was handed over at (task 267), which its card's «Accept» is too
/// ([trackerStageActions]): [heardLive] says whether the session that heard
/// the last one lives, [nameOf] names the one that holds the item. Their
/// notes are [notes]' (`TrackerOfferNotes.of`). A list [listOf] has
/// not read yet names none.
///
/// Last, the edits of periodic tasks of [editsIn] — the list of the
/// session's folder — that wait for the owner and were proposed by the
/// session [proposed] says is this one (task 334): it may hold no task,
/// and the list's row names the edit's session, with no feed read.
List<SessionOffer> trackerSessionOffers({
  required TrackerList? Function(String project) listOf,
  required List<String> held,
  TrackerOfferNotes? notes,
  bool Function(TrackerItem item)? heardLive,
  String? Function(TrackerItem item)? nameOf,
  TrackerList? editsIn,
  bool Function(String session)? proposed,
}) {
  final seen = <(String, TrackerRef)>{};
  final offers = <SessionOffer>[];
  void take(String project, TrackerList list, TrackerItem item) {
    if (!seen.add((list.project, item.ref))) return;
    for (final number in [...item.askedQuestions]..sort()) {
      offers.add(
        SessionOffer(
          project: project,
          item: item.ref,
          itemTitle: item.title,
          offer: number,
          kind: SessionOfferKind.question,
          stamp: item.stamp,
          question: notes?.questionOf(project, item.ref, number),
          optional: item.offerState(number) == TrackerOfferState.may,
        ),
      );
    }
    for (final number in [...item.openOffers]..sort()) {
      offers.add(
        SessionOffer(
          project: project,
          item: item.ref,
          itemTitle: item.title,
          offer: number,
          stamp: item.stamp,
          note: notes?.of(project, item.ref, number),
        ),
      );
    }
    // A release goes to everyone who uses the app: it is accepted where its
    // whole composition stands, on its tab.
    if (item.isRelease ||
        item.duplicate ||
        item.headerBroken ||
        trackerIsClosedItem(item)) {
      return;
    }
    final actions = trackerStageActions(
      item,
      list.workflow,
      heardLive: heardLive?.call(item) ?? true,
      around: list.items,
    );
    if (!actions.accepts) return;
    offers.add(
      SessionOffer(
        project: project,
        item: item.ref,
        itemTitle: item.title,
        offer: 0,
        kind: SessionOfferKind.acceptance,
        stamp: item.stamp,
        actions: actions,
        by: nameOf?.call(item),
      ),
    );
  }

  for (final path in held) {
    final tab = trackerTabOf(path);
    if (tab == null) continue;
    final list = listOf(tab.project);
    if (list == null) continue;
    final item = list.itemOf(tab.ref);
    if (item == null) continue;
    take(tab.project, list, item);
    if (item.isEpic) {
      for (final task in trackerTasksIn(list, item)) {
        take(tab.project, list, task);
      }
    }
  }
  if ((editsIn, proposed) case (final list?, final proposed?)) {
    for (final item in list.routines) {
      final open = item.editOpen;
      final session = open?.session;
      if (open == null || session == null || !proposed(session)) continue;
      if (item.offerState(open.number) != TrackerOfferState.edit) continue;
      final read = notes?.editOf(list.project, item.ref, open.number);
      offers.add(
        SessionOffer(
          project: list.project,
          item: item.ref,
          itemTitle: item.title,
          offer: open.number,
          kind: SessionOfferKind.edit,
          stamp: item.stamp,
          reason: open.reason,
          edit: read?.edit,
          editStale: read?.stale ?? false,
        ),
      );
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

  final Future<TrackerTask> Function(String project, TrackerRef ref) _read;

  final _kept =
      <
        (String, TrackerRef),
        ({
          String stamp,
          Map<int, TrackerOffer> notes,
          Map<int, TrackerQuestion> questions,
          Map<int, ({TrackerRoutineEdit edit, bool stale})> edits,
        })
      >{};
  final _reading = <(String, TrackerRef)>{};
  var _disposed = false;

  /// Offer [offer] of item [item] of [project], as its feed said it last;
  /// none before it is read, or when it does not read.
  TrackerOffer? of(String project, TrackerRef item, int offer) =>
      _kept[(project, item)]?.notes[offer];

  /// Question [question] of item [item] of [project], the same.
  TrackerQuestion? questionOf(String project, TrackerRef item, int question) =>
      _kept[(project, item)]?.questions[question];

  /// Edit [edit] of periodic task [item] of [project], and whether it was
  /// stale when read (task 334), the same.
  ({TrackerRoutineEdit edit, bool stale})? editOf(
    String project,
    TrackerRef item,
    int edit,
  ) => _kept[(project, item)]?.edits[edit];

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
    final items = <(String, TrackerRef), String>{
      for (final offer in offers)
        if (offer.kind != SessionOfferKind.acceptance)
          (offer.project, offer.item): offer.stamp,
    };
    _kept.removeWhere((item, _) {
      if (items.containsKey(item)) return false;
      if (listOf == null) return true;
      final list = listOf(item.$1);
      if (list == null) return false;
      final listed = list.itemOf(item.$2);
      return listed == null || listed.waitingOffers.isEmpty;
    });
    for (final MapEntry(key: item, value: stamp) in items.entries) {
      if (_reading.contains(item) || _kept[item]?.stamp == stamp) continue;
      _reading.add(item);
      scheduleMicrotask(() => unawaited(_readOne(item, stamp)));
    }
  }

  Future<void> _readOne((String, TrackerRef) item, String stamp) async {
    Map<int, TrackerOffer>? notes;
    Map<int, TrackerQuestion>? questions;
    Map<int, ({TrackerRoutineEdit edit, bool stale})>? edits;
    try {
      final task = await _read(item.$1, item.$2);
      notes = {
        for (final offer in trackerOffersOf(task))
          offer.offer.number: offer.offer,
      };
      questions = trackerQuestionsOf(task);
      edits = {
        for (final entry in task.entries)
          if (entry.author == 'note')
            if (trackerRoutineEditOf(entry.text) case final edit?)
              edit.number: (
                edit: edit,
                stale: task.editFacts(edit.number)?.stale ?? false,
              ),
      };
    } on Object {
      // What was read before, or the numbers alone, till the next stamp.
    }
    if (_disposed) return;
    _reading.remove(item);
    final was = _kept[item];
    _kept[item] = (
      stamp: stamp,
      notes: notes ?? was?.notes ?? const {},
      questions: questions ?? was?.questions ?? const {},
      edits: edits ?? was?.edits ?? const {},
    );
    if (notes != null) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
