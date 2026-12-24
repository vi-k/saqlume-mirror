import 'dart:async';

import 'package:flutter/foundation.dart';

import '../console/console_link.dart' show consoleLinkIsImage;
import '../markdown/md_diff.dart';
import '../tracker/tracker_offers.dart' show trackerCommentsThatFit;
import 'line_comments.dart';
import 'line_drafts.dart';
import 'line_place.dart';
import 'task_changes.dart';
import 'task_changes_book.dart';

/// What the tracker says of a task's comments: those sent, whether more are
/// taken — a closed or a deferred task takes none — and whether their file
/// cannot be read.
/// [there] are the packets its feed has.
typedef LineCommentsRead = ({
  LineComments comments,
  Set<int> there,
  bool takes,
  bool unread,
});

/// Whom the comments sent now reach.
enum LineCommentsTo {
  /// A live session, at once.
  session,

  /// Of a task no live session is at work on: the next one.
  next,

  /// The session whose changes they are on, which the window has no console
  /// to type into: it reads the helper's note as it works.
  noteAtWork,

  /// The same, idle: when the owner writes to it.
  noteWhenWritten,

  /// The session whose changes they are on does not run: they cannot go.
  nobody,
}

/// Whom the comments sent now reach; whether the session whose changes they
/// are on is at work; the stage the task is at; and those it may be returned
/// to with them, that one too, none but at a gate. A stage is its key and
/// name.
typedef LineCommentsReader = ({
  LineCommentsTo to,
  bool working,
  (String, String)? stage,
  List<(String, String)> stages,
});

/// A comment as it stands in the open file: one sent, with the words added
/// to it and not sent, or a draft alone.
@immutable
final class StandingComment {
  const StandingComment({
    this.sent,
    this.draft,
    required this.line,
    required this.first,
    required this.changed,
  });

  final LineComment? sent;

  /// The draft of a new comment, or of more words to [sent].
  final LineDraft? draft;

  /// The line of the changes shown it stands under, 0 for the first; null
  /// for one that stands over them.
  final int? line;

  /// The first line it is on, where all of them are there.
  final int? first;

  /// Its lines are not there as they were.
  final bool changed;

  LinePlace get place => sent?.place ?? draft!.place!;

  /// What it is, among the comments of the task.
  String get key => sent?.id ?? draft!.id;
}

/// The comments of the open file: under its lines, by line, and over them.
/// [left] are words left in a field at a line, not shown.
typedef StandingComments = ({
  Map<int, List<StandingComment>> under,
  List<StandingComment> over,
  List<StandingComment> left,
});

/// The owner's comments on the changes of one task (task 382), or of one
/// session (task 453), for their tab: those sent and those not yet, where
/// each stands in the file open, which field is open, and the way from one
/// to the next.
///
/// It asks the tracker while a view attends to it, again whenever [mark]
/// moves. Where the lines of a comment are in the texts shown is found by
/// comparing its own text with them, each pair of texts once.
class LineCommentsBook extends ChangeNotifier {
  LineCommentsBook({
    required this.changes,
    required this.drafts,
    required this._read,
    required this._keep,
    required this._close,
    required this._send,
    required this._reader,
    required this._helper,
    required this._mark,
    required this._now,
  });

  final TaskChangesBook changes;
  final LineDrafts drafts;
  final Future<LineCommentsRead> Function() _read;

  /// Keeps the texts of these blobs with the task's changes.
  final Future<void> Function(List<String> blobs) _keep;
  final Future<void> Function(int comment, {required bool closed}) _close;

  /// Sends these drafts in one packet, the task returned to a stage with it.
  final Future<void> Function(List<String> drafts, {String? returning}) _send;
  final LineCommentsReader Function() _reader;
  final Listenable _helper;
  final Object? Function() _mark;
  final DateTime Function() _now;

  LineComments _sent = LineComments.none;
  bool _takes = false, _unread = false, _known = false;
  Object? _problem;

  /// The comments sent.
  LineComments get sent => _sent;

  /// Whether a comment may be written: the helper knows of them and the
  /// task takes them.
  bool get takes => _takes && (changes.changes?.takesComments ?? false);

  /// Whether a new comment may be put on what is shown: not on the time a
  /// session held a task, whose comments go to the task's feed.
  bool get adds =>
      takes &&
      switch ((changes.changes, changes.choice)) {
        (final all?, final ChangesStretches choice) =>
          all.chosen(choice).every((stretch) => stretch.tasks.isEmpty),
        _ => true,
      };

  /// Whether the packet [number] of a session's comments has not reached it.
  bool isOnTheWay(int number) =>
      changes.of is ChangesOfSession &&
      _sent.packet(number)?.delivered == false;

  /// Whether the tracker said what it has. Before it did, a task that takes
  /// no comments is not known for one.
  bool get known => _known;

  /// The file of the comments sent is there and cannot be read.
  bool get unread => _unread;

  /// Why the last asking or closing failed.
  Object? get problem => _problem;

  var _views = 0;
  bool _disposed = false, _asking = false, _again = false;
  Object? _heard;

  void attend() {
    if (_views++ > 0) return;
    _heard = _mark();
    _helper.addListener(_helperMoved);
    changes.addListener(_changesMoved);
    drafts.addListener(_draftsMoved);
    unawaited(_ask());
    _wantRenames();
    _keepTexts();
  }

  void leave() {
    if (--_views > 0) return;
    _helper.removeListener(_helperMoved);
    changes.removeListener(_changesMoved);
    drafts
      ..removeListener(_draftsMoved)
      ..save();
  }

  void _helperMoved() {
    final mark = _mark();
    if (mark == _heard) return;
    _heard = mark;
    unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_asking) {
      _again = true;
      return;
    }
    _asking = true;
    try {
      final read = await _read();
      if (_disposed) return;
      _sent = read.comments;
      _takes = read.takes;
      _unread = read.unread;
      _known = true;
      _problem = null;
      _wantRenames();
      drafts.reconcile(_sent, read.there);
      if (_wantedPacket case final packet?) {
        _wantedPacket = null;
        _wanted ??= _firstSentIn(packet)?.id;
      }
      if (_wanted case final wanted?) {
        _wanted = null;
        if (_all.any((one) => _keyOf(one) == wanted)) show(wanted);
      }
      _touch();
    } on Object catch (error) {
      if (_disposed) return;
      _problem = error;
      _touch();
    } finally {
      _asking = false;
      if (_again && !_disposed && _views > 0) {
        _again = false;
        unawaited(_ask());
      }
    }
  }

  void _wantRenames() {
    if (_sent.comments.isNotEmpty || drafts.ready.isNotEmpty) {
      changes.wantRenames();
    }
  }

  void _draftsMoved() {
    _wantRenames();
    if (_field case final field? when drafts[field] == null) _field = null;
    _touch();
  }

  void _changesMoved() {
    _keepTexts();
    _follow();
    _touch();
  }

  void _touch() {
    if (_disposed) return;
    _standing = null;
    notifyListeners();
  }

  // --- Where they stand -----------------------------------------------------

  /// Every comment as a list has it: a draft of more words with its comment.
  Iterable<(LineComment?, LineDraft?)> get _all sync* {
    for (final comment in _sent.comments) {
      yield (comment, drafts.moreTo(comment.number));
    }
    for (final draft in drafts.all) {
      if (draft.place != null) yield (null, draft);
    }
  }

  /// The boundary the part shown ends at, null for now.
  int? get _edge {
    final range = changes.changes?.rangeOf(changes.choice);
    return changes.choice is ChangesUncommitted ? null : range?.to;
  }

  /// The [ChangedFile.key] the file of [place] has in the part shown.
  String fileOf(LinePlace place) => fileOfPlace(
    place,
    changes.changes?.bounds ?? const [],
    changes.changes?.renames ?? const [],
    to: _edge,
  );

  bool _reached(LinePlace place) =>
      placeReached(place, changes.changes?.bounds ?? const [], to: _edge);

  /// The comparisons made: from the text of a blob to another, null for one
  /// that is not there. A null one: the text is gone.
  final _compared = <(String, String?), MdDiff?>{};
  final _comparing = <(String, String?)>{};

  /// A text from which on it is compared away from the window.
  static const _awayFrom = 256 * 1024;

  /// Whether the comparison of [from] with [to] is made; begins it if not.
  bool _compare(String from, String? to) {
    final pair = (from, to);
    if (_compared.containsKey(pair)) return true;
    if (!_comparing.add(pair)) return false;
    unawaited(() async {
      final base = await changes.textOf(from);
      final file = to == null ? '' : await changes.textOf(to);
      final diff = base == null || file == null
          ? null
          : base.length + file.length < _awayFrom
          ? MdDiff.of(base, file)
          : await mdDiffAway(base, file);
      if (_disposed) return;
      _comparing.remove(pair);
      _compared[pair] = diff;
      _touch();
    }());
    return false;
  }

  ({MdDiff? diff, ShownChange shown, StandingComments all})? _standing;

  /// The comments of the file [shown], whose changes are [diff], null for a
  /// file with no lines. One whose text is still being compared is not
  /// there yet: listeners are told once it is.
  StandingComments standing(ShownChange shown, MdDiff? diff) {
    if (_standing case final last?
        when identical(last.diff, diff) && identical(last.shown, shown)) {
      return last.all;
    }
    final file = shown.file;
    final texts = {
      file.old,
      file.now,
      for (final one in changes.files ?? const <ChangedFile>[]) ...[
        one.old,
        one.now,
      ],
    };
    _compared.removeWhere((pair, _) => !texts.contains(pair.$2));
    final under = <int, List<StandingComment>>{};
    final over = <StandingComment>[], left = <StandingComment>[];
    for (final (sent, draft) in _all) {
      final place = sent?.place ?? draft!.place!;
      if (fileOf(place) != file.key) continue;
      final found = _find(place, file, diff);
      if (found == null) continue;
      final standing = StandingComment(
        sent: sent,
        draft: draft,
        line: found.line,
        first: found.line == null || found.changed || diff == null
            ? null
            : _firstOf(place, file, diff),
        changed: found.changed,
      );
      if (sent == null && !draft!.ready && draft.id != _field) {
        left.add(standing);
      } else if (found.line case final line?) {
        (under[line] ??= []).add(standing);
      } else {
        over.add(standing);
      }
    }
    final all = (under: under, over: over, left: left);
    _standing = (diff: diff, shown: shown, all: all);
    return all;
  }

  /// Whether the text [anchor] is of is compared with both of [file]'s, or
  /// is one of them; begins the comparisons if not.
  bool _isCompared(BlobLines anchor, ChangedFile file) {
    if (anchor.blob == file.now || anchor.blob == file.old) return true;
    final now = _compare(anchor.blob, file.now);
    return _compare(anchor.blob, file.old) && now;
  }

  /// Whether a comment on [place] stands in [file] of the part shown, as its
  /// lines open would show it: one put in a later part does while its lines
  /// are there already.
  bool _standsIn(LinePlace place, ChangedFile file) {
    final anchor = place.anchor;
    if (anchor == null ||
        file.binary ||
        file.large ||
        consoleLinkIsImage(file.path) ||
        _reached(place)) {
      return true;
    }
    return _isCompared(anchor, file) &&
        areLinesThere(
          anchor,
          old: file.old,
          now: file.now,
          toNow: _compared[(anchor.blob, file.now)],
          toOld: _compared[(anchor.blob, file.old)],
        );
  }

  FoundPlace? _find(LinePlace place, ChangedFile file, MdDiff? diff) {
    final anchor = place.anchor;
    if (anchor == null) return (line: null, changed: false);
    if (diff == null) return (line: null, changed: true);
    if (!_isCompared(anchor, file)) return null;
    return findLines(
      place,
      shown: diff,
      old: file.old,
      now: file.now,
      toNow: _compared[(anchor.blob, file.now)],
      toOld: _compared[(anchor.blob, file.old)],
      reached: _reached(place),
    );
  }

  /// The first line of [place] in [diff], where one of its texts is shown.
  static int? _firstOf(LinePlace place, ChangedFile file, MdDiff diff) {
    final now = place.now != null && place.now!.blob == file.now
        ? diff.jointOfFileLine(place.now!.from)
        : null;
    final old = place.old != null && place.old!.blob == file.old
        ? diff.jointOfBaseLine(place.old!.from)
        : null;
    if (now == null || old == null) return now ?? old;
    return now < old ? now : old;
  }

  // --- The field ------------------------------------------------------------

  String? _field;

  /// The draft whose field is open; one at a time.
  LineDraft? get field => switch (_field) {
    final id? => drafts[id],
    null => null,
  };

  void _open(String id) {
    if (_field == id) return;
    final before = _field;
    _field = id;
    if (before != null) drafts.leave(before);
    _touch();
  }

  /// The file open, when [of], whose lines the owner sees, is still it.
  ShownChange? _still(ShownChange of) => switch (changes.shown) {
    final shown?
        when shown.file.key == of.file.key &&
            shown.file.old == of.file.old &&
            shown.file.now == of.file.now =>
      shown,
    _ => null,
  };

  /// Opens a field for a comment on the lines [first] to [last] of [diff],
  /// the changes of the file [of], with the words left at the last of them.
  void write(ShownChange of, MdDiff diff, int first, int last) {
    final shown = _still(of);
    if (!adds || shown == null) return;
    final place = _placeAt(shown, diff, first, last);
    if (place == null) return;
    final left = standing(
      shown,
      diff,
    ).left.where((one) => one.line == last).firstOrNull?.draft;
    if (left != null) {
      _open(left.id);
      drafts.move(left.id, place);
    } else {
      _open(drafts.begin(place: place).id);
    }
  }

  /// Takes the lines from those of the open field to [line] of [diff], the
  /// changes of the file [of], into it. False
  /// when there is no field of a new comment on these lines.
  bool extend(ShownChange of, MdDiff diff, int line) {
    final shown = _still(of), field = this.field;
    if (shown == null || field?.place == null) return false;
    final at = standing(shown, diff).under.values
        .expand((all) => all)
        .where((one) => one.sent == null && one.draft!.id == field!.id)
        .firstOrNull;
    if (at?.first == null) return false;
    final place = _placeAt(
      shown,
      diff,
      line < at!.first! ? line : at.first!,
      line > at.line! ? line : at.line!,
    );
    if (place != null) drafts.move(field!.id, place);
    return place != null;
  }

  LinePlace? _placeAt(ShownChange shown, MdDiff diff, int first, int last) {
    final part = _part;
    if (first < 0 || last >= diff.kinds.length) return null;
    return placeOfLines(
      diff,
      shown.file,
      first: first,
      last: last,
      at: _now(),
      from: part.from,
      to: part.to,
      uncommitted: part.uncommitted,
    );
  }

  ({int? from, int? to, bool uncommitted}) get _part {
    final range = changes.changes?.rangeOf(changes.choice);
    return (
      from: range?.from,
      to: range?.to,
      uncommitted: changes.choice is ChangesUncommitted,
    );
  }

  /// Opens a field for a comment on the open file as a whole.
  void writeOnFile() {
    final shown = changes.shown;
    if (!adds || shown == null) return;
    final left = drafts.all
        .where(
          (draft) =>
              !draft.ready &&
              draft.place != null &&
              !draft.place!.onLines &&
              fileOf(draft.place!) == shown.file.key,
        )
        .firstOrNull;
    if (left != null) return _open(left.id);
    final part = _part;
    _open(
      drafts
          .begin(
            place: LinePlace(
              file: shown.file.key,
              at: _now(),
              from: part.from,
              to: part.to,
              uncommitted: part.uncommitted,
            ),
          )
          .id,
    );
  }

  /// Opens a field for more words to the comment sent as [comment].
  void writeMore(int comment) {
    if (!takes) return;
    _open((drafts.moreTo(comment) ?? drafts.begin(comment: comment)).id);
  }

  /// Opens the field of the draft [id], its words in it.
  void edit(String id) {
    if (takes && drafts[id] != null) _open(id);
  }

  /// Keeps the words of the open field, and closes it; false when they are
  /// too long.
  bool save() {
    final id = _field;
    if (id == null) return true;
    if (!drafts.accept(id)) {
      _touch();
      return false;
    }
    _field = null;
    _touch();
    _keepTexts();
    return true;
  }

  /// Closes the open field; words not saved wait in it.
  void dismiss() {
    final id = _field;
    if (id == null) return;
    _field = null;
    drafts.leave(id);
    _touch();
  }

  /// The blobs known to be kept with the task's changes.
  final _kept = <String>{};
  bool _keeping = false;

  /// Has the texts the drafts stand on kept: a state of the copy not
  /// committed goes from the helper's store within the hour.
  void _keepTexts() {
    if (_keeping || !(changes.changes?.takesComments ?? false)) return;
    final blobs = {for (final draft in drafts.ready) ...?draft.place?.blobs}
        .difference(_kept);
    if (blobs.isEmpty) return;
    _keeping = true;
    // As many as the helper takes at once.
    final some = blobs.take(200).toList();
    unawaited(() async {
      try {
        await _keep(some);
        _kept.addAll(some);
      } on Object {
        // Asked again as the changes are read anew.
        _keeping = false;
        return;
      }
      _keeping = false;
      if (!_disposed) _keepTexts();
    }());
  }

  /// Closes the comment sent as [comment], or opens it again.
  Future<void> close(int comment, {required bool closed}) async {
    try {
      await _close(comment, closed: closed);
      if (_disposed) return;
      _problem = null;
      // The tracker's mark moves too; the answer may be here before it.
      unawaited(_ask());
    } on Object catch (error) {
      if (_disposed) return;
      _problem = error;
      _touch();
    }
  }

  // --- Sending --------------------------------------------------------------

  bool _sending = false;
  int? _fits;
  Object? _refused;

  /// The drafts the next packet takes: all to be sent, or as many of the
  /// first as the helper said fit in one.
  List<LineDraft> get toSend => [
    ...drafts.ready.take(_fits ?? drafts.all.length),
  ];

  LineCommentsReader get reader => _reader();
  bool get sending => _sending;

  /// Why the last packet did not go.
  Object? get refused => _refused;

  /// Sends [toSend] with the owner's words to all of them, the task returned
  /// to stage [returning] with them; true once they went.
  Future<bool> send({String? returning}) async {
    if (_sending || !takes || reader.to == LineCommentsTo.nobody) return false;
    _sending = true;
    _refused = null;
    _touch();
    try {
      await _send([for (final draft in toSend) draft.id], returning: returning);
      _fits = null;
      return true;
    } on Object catch (error) {
      _refused = error;
      _fits = trackerCommentsThatFit(error);
      return false;
    } finally {
      _sending = false;
      if (!_disposed) {
        _touch();
        unawaited(_ask());
      }
    }
  }

  // --- The count, and the way from one to the next --------------------------

  /// How many comments are open, how many of them wait for an answer, and
  /// how many drafts are to be sent.
  ({int open, int due, int unsent}) get counts {
    final open = _sent.comments.where((comment) => !comment.closed);
    return (
      open: open.length,
      due: open.where((comment) => comment.due).length,
      unsent: drafts.ready.length,
    );
  }

  /// How many comments, open or not sent, each file of the part shown has.
  Map<String, int> get perFile {
    final files = {
      for (final file in changes.files ?? const <ChangedFile>[]) file.key: file,
    };
    final count = <String, int>{};
    for (final one in _stops) {
      final place = _placeOf(one), file = files[fileOf(place)];
      if (file == null || !_standsIn(place, file)) continue;
      count[file.key] = (count[file.key] ?? 0) + 1;
    }
    return count;
  }

  /// The comments gone through: those open and those not sent.
  Iterable<(LineComment?, LineDraft?)> get _stops => _all.where(
    (one) => switch (one) {
      (final sent?, final more) => !sent.closed || (more?.ready ?? false),
      (_, final draft) => draft!.ready,
    },
  );

  static String _keyOf((LineComment?, LineDraft?) one) =>
      one.$1?.id ?? one.$2!.id;

  static LinePlace _placeOf((LineComment?, LineDraft?) one) =>
      one.$1?.place ?? one.$2!.place!;

  /// [_stops] in order: by the files as their list has them, by the lines in
  /// each, and then those of files the part shown has not, by their names.
  List<(LineComment?, LineDraft?)> get _way {
    final files = changes.files ?? const <ChangedFile>[];
    final lines = <String, int>{
      if (_standing?.all case final all?)
        for (final MapEntry(key: line, value: here) in all.under.entries)
          for (final one in here) one.key: line,
    };
    final way =
        [
          for (final (index, one) in _stops.indexed)
            (
              one: one,
              file: switch (files.indexWhere(
                (file) => file.key == fileOf(_placeOf(one)),
              )) {
                -1 => files.length,
                final at => at,
              },
              name: fileOf(_placeOf(one)),
              line: lines[_keyOf(one)] ?? _placeOf(one).anchor?.to ?? -1,
              index: index,
            ),
        ]..sort((a, b) {
          final byFile = a.file.compareTo(b.file);
          if (byFile != 0) return byFile;
          final byName = a.name.compareTo(b.name);
          if (byName != 0) return byName;
          final byLine = a.line.compareTo(b.line);
          return byLine != 0 ? byLine : a.index.compareTo(b.index);
        });
    return [for (final stop in way) stop.one];
  }

  /// The comment last gone to ([StandingComment.key]).
  String? get at => _at;
  String? _at;

  /// The comment on its way to being shown: its file is not open yet, or
  /// its place is not found.
  String? get aim => _aim;
  String? _aim;

  /// The way being gone, by [StandingComment.key], and the part of the work
  /// its last step left shown. A step to another part would order the
  /// comments anew and pass some by: the way holds until the owner chooses
  /// a part, or there are other comments.
  List<String> _walk = const [];
  ChangesChoice? _walkIn;

  /// To the next comment or the one before, from the last to the first.
  void step({required bool forward}) {
    final stops = {for (final one in _stops) _keyOf(one)};
    if (stops.isEmpty) return;
    if (_walkIn != changes.choice || !setEquals(stops, _walk.toSet())) {
      _walk = [for (final one in _way) _keyOf(one)];
    }
    final here = _walk.indexOf(_at ?? '');
    final to = here < 0
        ? (forward ? 0 : _walk.length - 1)
        : (here + (forward ? 1 : -1)) % _walk.length;
    show(_walk[to]);
    _walkIn = changes.choice;
  }

  /// The comment to be shown once the tracker says what it has.
  String? _wanted;

  /// Opens the file the comment [key] is on, and brings it into sight: the
  /// view sees [aim] and tells [landed]. One not known yet is waited for.
  void show(String key) {
    final one = _all.where((one) => _keyOf(one) == key).firstOrNull;
    if (one == null) {
      _wanted = key;
      // Sent since this was last read, while its tab was not shown.
      if (_views > 0) unawaited(_ask());
      return;
    }
    _at = _aim = key;
    _tried.clear();
    _follow(asked: true);
    _touch();
  }

  /// Shows the first comment of packet [number], once it is known.
  void showPacket(int number) {
    if (_firstSentIn(number) case final first?) return show(first.id);
    _wantedPacket = number;
    if (_views > 0) unawaited(_ask());
  }

  int? _wantedPacket;

  LineComment? _firstSentIn(int packet) => _sent.comments
      .where((one) => one.thread.any((said) => said.packet == packet))
      .firstOrNull;

  /// The file of the part shown a comment on [place] stands in, or null.
  ChangedFile? _fileWith(LinePlace place) {
    final key = fileOf(place);
    final file = changes.files?.where((file) => file.key == key).firstOrNull;
    return file != null && _standsIn(place, file) ? file : null;
  }

  /// The parts of the work [one] may be shown in, the best first: the one it
  /// was put in, that up to when it was sent, and the whole. One put on what
  /// was there then has its file no more once that was taken back: the state
  /// it was sent on was kept, and a part ends there.
  List<ChangesChoice> _partsOf((LineComment?, LineDraft?) one) {
    final said = changes.changes!, place = _placeOf(one);
    final from = place.from ?? said.total?.from ?? said.bounds.firstOrNull?.id;
    final packet = one.$1?.thread.firstOrNull?.packet;
    final sent = packet == null
        ? null
        : said.stretches
              .where((stretch) => stretch.start.packet == packet)
              .lastOrNull
              ?.from;
    // One not sent, or sent when no state was kept: the next one kept.
    final next = said.bounds
        .where((bound) => !bound.at.isBefore(place.at))
        .firstOrNull
        ?.id;
    return [
      if (place.uncommitted && said.uncommitted != null)
        const ChangesUncommitted(),
      if (from != null) ...[
        if (!place.uncommitted) ?said.choiceBetween(from, place.to),
        if (place.to == null)
          for (final edge in {?sent, ?next}) ?said.choiceBetween(from, edge),
      ],
      const ChangesWhole(),
    ];
  }

  /// The parts [_aim] was looked for in, and whether that was in what was
  /// known before the changes were asked for ([TaskChangesBook.isKept]).
  final _tried = <ChangesChoice>{};
  bool _triedKept = false;

  /// Opens the file [_aim] is on, once the part it is in has its files;
  /// where the part shown does not have it, the next that may is chosen.
  /// With [asked] the files of the part shown are not waited for.
  void _follow({bool asked = false}) {
    while (true) {
      final aim = _aim, said = changes.changes;
      if (aim == null || said == null) return;
      final one = _all.where((one) => _keyOf(one) == aim).firstOrNull;
      if (one == null) {
        _aim = null;
        return;
      }
      if (changes.files == null && !asked) return;
      asked = false;
      if (_fileWith(_placeOf(one)) case final file?) {
        if (changes.chosenFile != file.key || changes.gone) changes.open(file);
        return;
      }
      if (_triedKept && !changes.isKept) {
        _triedKept = false;
        _tried.clear();
      }
      final next = _partsOf(one)
          .where((part) => !_tried.contains(part))
          .firstOrNull;
      if (next == null) {
        if (changes.isKept) {
          _triedKept = true;
        } else {
          // Its file is in none of them: there is nowhere to show it.
          _aim = null;
          changes.choose(const ChangesWhole());
          _walkIn = changes.choice;
        }
        return;
      }
      _tried.add(next);
      changes.choose(next);
      _walkIn = changes.choice;
    }
  }

  /// The view brought [aim] into sight.
  void landed() => _aim = null;

  /// The words of every draft, each under its place: for the owner to paste
  /// where the task takes them no more.
  String copied(String Function(LinePlace place) said) => [
    for (final draft in drafts.ready)
      [
        if (draft.place ?? _sent.comment(draft.comment!)?.place
            case final place?)
          said(place),
        draft.text,
      ].join('\n'),
  ].join('\n\n');

  @override
  void dispose() {
    if (_views > 0) {
      _views = 1;
      leave();
    }
    _disposed = true;
    super.dispose();
  }
}
