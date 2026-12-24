import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'line_comments.dart';
import 'line_place.dart';

/// A comment on a task's changes the owner has not sent (task 382): a new
/// one at [place], or more words to the one sent as [comment].
@immutable
final class LineDraft {
  const LineDraft({
    required this.id,
    this.place,
    this.comment,
    this.text = '',
    this.typed,
  }) : assert((place == null) != (comment == null));

  static LineDraft? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final place = LinePlace.tryFromJson(json['place']);
    final comment = switch (json['comment']) {
      final int comment => comment,
      _ => null,
    };
    if ((place == null) == (comment == null)) return null;
    final draft = LineDraft(
      id: id,
      place: place,
      comment: comment,
      text: switch (json['text']) {
        final String text => text,
        _ => '',
      },
      typed: switch (json['typed']) {
        final String typed => typed,
        _ => null,
      },
    );
    return draft._empty ? null : draft;
  }

  /// The window's own, by which a packet sent twice is known.
  final String id;
  final LinePlace? place;
  final int? comment;

  /// The words to be sent; none while its field was never saved.
  final String text;

  /// What its field holds, not saved; null when that is [text].
  final String? typed;

  /// Whether it is to be sent.
  bool get ready => text.isNotEmpty;
  bool get _empty => !ready && (typed ?? '').trim().isEmpty;

  /// What its field opens with.
  String get inField => typed ?? text;

  LineDraft _with({LinePlace? place, String? text, required String? typed}) =>
      LineDraft(
        id: id,
        place: place ?? this.place,
        comment: comment,
        text: text ?? this.text,
        typed: typed,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'place': ?place?.toJson(),
    'comment': ?comment,
    'text': text,
    'typed': ?typed,
  };
}

/// The comments sent together, as they went (task 382). Kept with the drafts
/// until the tracker is known to have it: sent once more after an answer that
/// did not come, it is the same packet by its [id].
@immutable
final class LinePack {
  const LinePack({
    required this.id,
    this.words = '',
    this.returning,
    required this.comments,
  });

  static LinePack? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    return LinePack(
      id: id,
      words: switch (json['words']) {
        final String words => words,
        _ => '',
      },
      returning: switch (json['returning']) {
        final String stage => stage,
        _ => null,
      },
      comments: List.unmodifiable([
        if (json['comments'] case final List<Object?> comments)
          for (final comment in comments) ?LineDraft.tryFromJson(comment),
      ]),
    );
  }

  final String id;

  /// The owner's words to all of them.
  final String words;

  /// The stage the task is returned to with them; none when it stays.
  final String? returning;
  final List<LineDraft> comments;

  Map<String, Object?> toJson() => {
    'id': id,
    if (words.isNotEmpty) 'words': words,
    'returning': ?returning,
    'comments': [for (final comment in comments) comment.toJson()],
  };

  /// Whether [other] says the same, whatever its [id].
  bool _says(LinePack other) =>
      jsonEncode({...toJson(), 'id': ''}) ==
      jsonEncode({...other.toJson(), 'id': ''});
}

/// Where the drafts of one task's comments are kept over a restart.
abstract interface class LineDraftStore {
  /// What was kept, null for nothing.
  Map<String, Object?>? read();

  /// Keeps [json], or nothing with null; false when it was not written.
  bool write(Map<String, Object?>? json);
}

/// The comments on one task's changes not sent yet. They are written
/// [settle] after a change, and by [save] when their tab or the window goes:
/// a fall would take a dozen of them written in a row, where the feed's one
/// comment waits for its tab to go.
final class LineDrafts extends ChangeNotifier {
  LineDrafts(
    this._store, {
    this.settle = const Duration(milliseconds: 300),
    math.Random? random,
  }) : _random = random ?? math.Random.secure() {
    final kept = _store?.read();
    _drafts = [
      if (kept?['comments'] case final List<Object?> comments)
        for (final draft in comments) ?LineDraft.tryFromJson(draft),
    ];
    if (kept?['words'] case final String words) _words = words;
    _pending = LinePack.tryFromJson(kept?['packet']);
  }

  final LineDraftStore? _store;
  final Duration settle;
  final math.Random _random;

  /// The longest words of a comment, as the helper takes them.
  static const longestWords = 10000;

  late List<LineDraft> _drafts;
  String _words = '';
  LinePack? _pending;
  Timer? _due;
  bool _changed = false;

  /// All of them, in the order they were begun; those not [LineDraft.ready]
  /// are words left in a field.
  List<LineDraft> get all => List.unmodifiable(_drafts);

  /// Those to be sent.
  Iterable<LineDraft> get ready => _drafts.where((draft) => draft.ready);

  /// Everything the owner wrote here, the words left in a field too; those
  /// to all of them last, with no place, as more words to one sent have none.
  List<({LinePlace? place, String text})> get written => [
    for (final draft in _drafts)
      if (draft.inField.trim().isNotEmpty)
        (place: draft.place, text: draft.inField),
    if (_words.trim().isNotEmpty) (place: null, text: _words),
  ];

  LineDraft? operator [](String id) =>
      _drafts.where((draft) => draft.id == id).firstOrNull;

  /// The one with more words to the comment sent as [comment].
  LineDraft? moreTo(int comment) =>
      _drafts.where((draft) => draft.comment == comment).firstOrNull;

  /// The words to all of them, as they are typed. No one is told: only their
  /// field draws them.
  String get words => _words;
  set words(String words) {
    if (_words == words) return;
    _words = words;
    _write();
  }

  /// The packet that went last and is not known to have got there.
  LinePack? get pending => _pending;

  /// Makes a packet of [words] and the drafts [ids], those of them that are
  /// still [LineDraft.ready], and keeps it as [pending], on the disk too. The
  /// one pending already, when it says the same.
  LinePack pack(Iterable<String> ids, {String? returning}) {
    final pack = LinePack(
      id: _newId(),
      words: _words.trim(),
      returning: returning,
      comments: List.unmodifiable([
        for (final id in ids)
          if (this[id] case final draft? when draft.ready)
            LineDraft(
              id: draft.id,
              place: draft.place,
              comment: draft.comment,
              text: draft.text,
            ),
      ]),
    );
    if (_pending case final pending? when pending._says(pack)) return pending;
    _pending = pack;
    _write();
    save();
    return pack;
  }

  /// The tracker took [pack]: its drafts go. Words changed since it went stay,
  /// as more to the comment sent, once [sent] says its number; till then the
  /// packet is still [pending].
  void arrived(LinePack pack, [LineComments sent = LineComments.none]) {
    var whole = true;
    for (final one in pack.comments) {
      final number =
          one.comment ??
          sent.comments
              .where((comment) => comment.id == one.id)
              .firstOrNull
              ?.number;
      whole = _taken(one.id, one.text, number) && whole;
    }
    if (_words.trim() == pack.words) _words = '';
    if (whole && _pending?.id == pack.id) _pending = null;
    _tell();
  }

  /// Takes away what the tracker has, as [sent] says it: a packet whose
  /// answer was lost got there all the same. [there] are the packets the
  /// feed has; one written halfway is still to be sent.
  void reconcile(LineComments sent, Set<int> there) {
    if (_pending case final pending?) {
      final packet = sent.packets
          .where((packet) => packet.id == pending.id)
          .firstOrNull;
      if (packet == null || !there.contains(packet.number)) return;
      return arrived(pending, sent);
    }
    // Sent by a window that did not write so down.
    final before = jsonEncode(_kept);
    for (final comment in sent.comments) {
      if (this[comment.id]?.place == null) continue;
      _taken(comment.id, comment.thread.firstOrNull?.text, comment.number);
    }
    if (jsonEncode(_kept) != before) _tell();
  }

  /// The draft [id] was sent with [text]. False when it has other words since
  /// and the comment's [number] is not known: it stays as it is.
  bool _taken(String id, String? text, int? number) {
    final at = _drafts.indexWhere((draft) => draft.id == id);
    if (at < 0) return true;
    final draft = _drafts[at];
    final left = draft.text == text ? '' : draft.text;
    if (left.isEmpty && (draft.typed ?? '').trim().isEmpty) {
      _drafts.removeAt(at);
      return true;
    }
    if (number == null) return false;
    _drafts[at] = LineDraft(
      id: id,
      comment: number,
      text: left,
      typed: draft.typed,
    );
    return true;
  }

  /// Begins one, with nothing in it yet.
  LineDraft begin({LinePlace? place, int? comment}) {
    final draft = LineDraft(id: _newId(), place: place, comment: comment);
    _drafts.add(draft);
    _tell();
    return draft;
  }

  String _newId() => [
    for (var i = 0; i < 4; i++)
      _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ].join();

  /// Keeps what the field of [id] holds. No one is told: only the field
  /// draws it.
  void type(String id, String text) {
    final draft = this[id];
    if (draft == null || draft.inField == text) return;
    _put(draft._with(typed: text == draft.text ? null : text));
  }

  /// Whether what the field of [id] holds is longer than the helper takes.
  bool tooLong(String id) =>
      (this[id]?.inField.trim().length ?? 0) > longestWords;

  /// Makes what the field of [id] holds its words. An empty field takes
  /// nothing: a comment never saved goes, one saved keeps its words. False
  /// when the words are too long.
  bool accept(String id) {
    final draft = this[id];
    if (draft == null) return true;
    if (tooLong(id)) return false;
    final text = draft.inField.trim();
    _put(
      draft._with(text: text.isEmpty ? draft.text : text, typed: null),
      tell: true,
    );
    return true;
  }

  /// The field of [id] closed with its words not saved: they wait there.
  void leave(String id) {
    final draft = this[id];
    if (draft == null) return;
    final typed = draft.typed;
    _put(
      draft._with(typed: (typed ?? '').trim().isEmpty ? null : typed),
      tell: true,
    );
  }

  /// Puts [id] at [place].
  void move(String id, LinePlace place) {
    final draft = this[id];
    if (draft == null || draft.place == null) return;
    _put(draft._with(place: place, typed: draft.typed), tell: true, keep: true);
  }

  void remove(String id) => removeAll({id});

  /// Takes away the drafts [ids]: sent, or not wanted.
  void removeAll(Set<String> ids) {
    final before = _drafts.length;
    _drafts.removeWhere((draft) => ids.contains(draft.id));
    if (_drafts.length != before) _tell();
  }

  // An empty one goes, unless [keep]: its field is open.
  void _put(LineDraft draft, {bool tell = false, bool keep = false}) {
    final at = _drafts.indexWhere((one) => one.id == draft.id);
    if (at < 0) return;
    // While it is typed in, an empty field stays.
    if (draft._empty && tell && !keep) {
      _drafts.removeAt(at);
    } else {
      _drafts[at] = draft;
    }
    tell ? _tell() : _write();
  }

  void _tell() {
    _write();
    notifyListeners();
  }

  void _write() {
    _changed = true;
    if (_store == null) return;
    _due ??= Timer(settle, save);
  }

  /// Writes them now, if they changed since they were last written.
  void save() {
    _due?.cancel();
    _due = null;
    if (!_changed) return;
    final kept = _kept;
    _changed = !(_store?.write(kept.isEmpty ? null : kept) ?? true);
  }

  Map<String, Object?> get _kept {
    final kept = [
      for (final draft in _drafts)
        if (!draft._empty) draft.toJson(),
    ];
    return {
      if (kept.isNotEmpty) 'comments': kept,
      if (_words.trim().isNotEmpty) 'words': _words,
      'packet': ?_pending?.toJson(),
    };
  }

  /// Forgets them all, on the disk too: their task is gone.
  void forget() {
    _drafts.clear();
    _words = '';
    _pending = null;
    _tell();
    save();
  }

  @override
  void dispose() {
    save();
    super.dispose();
  }
}
