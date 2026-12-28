import 'dart:convert';
import 'dart:io';

import '../core/model/pending_picker.dart' show PendingPicker;

/// What the owner marked and typed on a picker's card before sending it.
final class PickerDraft {
  const PickerDraft({
    required this.questions,
    required this.picked,
    required this.own,
    this.focus,
    this.selection,
    this.tab,
    this.at,
    this.since,
  });

  /// The texts of the picker's questions: a draft comes back only to the
  /// same questions, the guard may ask them again under a new id.
  final List<String> questions;

  /// The options marked, by question, in the question's order: their
  /// labels. A picker asked again with its question's text may have other
  /// options, or the same in another order; a mark by its place came back
  /// on another option (codex's review of 2026-12-03, finding 3).
  final List<Set<String>> picked;

  /// The owner's own words, by question; empty where none.
  final List<String> own;

  /// The question whose field had the keys, if any: it gets them back.
  final int? focus;

  /// Where the cursor stood in that field, and the end the selection grew
  /// from; equal when nothing was selected. It comes back there, «хорошо
  /// бы его вернуть на место, где он был, а не поставить в конец» (the
  /// owner, 2026-12-02).
  final ({int base, int extent})? selection;

  /// The tab shown: a question's index, or the questions' count for
  /// «Submit»; none in a draft kept before task 209. «Карточка встаёт как
  /// была: та же вкладка пикера, тот же текущий пункт» (the owner's task
  /// 209, 2026-12-08).
  final int? tab;

  /// The item the pointer stands on, by question: an option's index, or
  /// the options' count for the field of the owner's own words; none in a
  /// draft kept before task 209.
  final List<int>? at;

  /// When the picker was asked ([PendingPicker.since]): the start of its
  /// guard's process, the same when the guard asks a restarted helper
  /// again under a new id, another for the next picker. A draft comes back
  /// only to its own picker: the picker the terminal answered, its turn
  /// ended or Esc took back left its marks on the next one of the same
  /// questions (task 209, 2026-12-10). None in a draft kept before it.
  final DateTime? since;

  /// Nothing to come back to: no mark, no word, the keys elsewhere, the
  /// first tab shown and the pointer on each first item. The keys in an
  /// empty field come back too (codex's review of 2026-12-03, finding 12).
  bool get isEmpty =>
      focus == null &&
      (tab ?? 0) == 0 &&
      (at ?? const []).every((item) => item == 0) &&
      picked.every((marks) => marks.isEmpty) &&
      own.every((words) => words.isEmpty);

  Map<String, Object?> toJson() => {
    'questions': questions,
    'focus': ?focus,
    'tab': ?tab,
    'at': ?at,
    if (selection case (:final base, :final extent))
      'selection': [base, extent],
    'picked': [for (final marks in picked) (marks.toList()..sort())],
    'own': own,
    'since': ?since?.toUtc().toIso8601String(),
  };

  /// When the picker of the draft [json] was asked; null for none, as in
  /// a draft kept before task 209, or one not read.
  static DateTime? sinceOf(Object? json) => switch (json) {
    {'since': final String since} => DateTime.tryParse(since),
    _ => null,
  };

  /// Null when [json] is not a draft of [questions]; with [part], nor of
  /// more questions with these among them.
  static PickerDraft? fromJson(
    Object? json,
    List<String> questions, {
    bool part = false,
  }) {
    if (part) json = _partOf(json, questions);
    if (json is! Map<String, Object?>) return null;
    final texts = json['questions'];
    final picked = json['picked'];
    final own = json['own'];
    final focus = json['focus'];
    if (texts is! List || picked is! List || own is! List) return null;
    final count = questions.length;
    if (texts.length != count ||
        picked.length != count ||
        own.length != count) {
      return null;
    }
    for (var index = 0; index < count; index++) {
      if (texts[index] != questions[index]) return null;
    }
    if (focus != null && (focus is! int || focus < 0 || focus >= count)) {
      return null;
    }
    final marks = <Set<String>>[];
    for (final some in picked) {
      if (some is! List || some.any((label) => label is! String)) return null;
      marks.add({...some.cast<String>()});
    }
    if (own.any((words) => words is! String)) return null;
    final words = own.cast<String>();
    // Where the card stood, read only whole: a draft of before has none.
    final tab = switch (json['tab']) {
      final int tab when tab >= 0 && tab <= count => tab,
      _ => null,
    };
    final at = switch (json['at']) {
      final List<Object?> at
          when at.length == count &&
              at.every((item) => item is int && item >= 0) =>
        at.cast<int>(),
      _ => null,
    };
    return PickerDraft(
      questions: questions,
      picked: marks,
      own: words,
      focus: focus as int?,
      // A cursor off the words is none: the words come back all the same.
      selection: switch ((focus, json['selection'])) {
        (final int at, [final int base, final int extent])
            when base >= 0 &&
                extent >= 0 &&
                base <= words[at].length &&
                extent <= words[at].length =>
          (base: base, extent: extent),
        _ => null,
      },
      tab: tab,
      at: at,
      since: sinceOf(json),
    );
  }

  /// The draft [json] with [questions] alone, each with what it had; [json]
  /// itself where it has no others, or not all of these.
  static Object? _partOf(Object? json, List<String> questions) {
    if (json is! Map<String, Object?>) return json;
    final all = json['questions'];
    if (all is! List || all.length <= questions.length) return json;
    final places = [for (final each in questions) all.indexOf(each)];
    if (places.contains(-1)) return json;
    List<Object?>? some(Object? list) =>
        list is List && list.length == all.length
        ? [for (final place in places) list[place]]
        : null;
    int? now(Object? place) {
      final at = place is int ? places.indexOf(place) : -1;
      return at < 0 ? null : at;
    }

    final focus = now(json['focus']);
    return {
      ...json,
      'questions': questions,
      'picked': some(json['picked']),
      'own': some(json['own']),
      'at': some(json['at']),
      'tab': now(json['tab']),
      'focus': focus,
      if (focus == null) 'selection': null,
    };
  }
}

/// The pickers' drafts kept over a restart of the window, by session:
/// `<session id>.json` in [directory], `<root>/picker-drafts/`, a session
/// waiting on one picker at a time. The owner on
/// 2026-12-02, answering a picker from the window: «набирал текст, при
/// рестарте приложения он не сохранился. надо сделать сохранение
/// и восстановление». The helper keeps the picker over the window's
/// restart, and the guard asks it again over the helper's, under a new id:
/// the draft goes by the session, the questions' texts and when the
/// picker was asked. One outlives its picker only until the session's next
/// picker comes or the next draft is kept, a day at most, as long as
/// Claude Code lets a picker wait; older, it is not read either.
final class PickerDrafts {
  const PickerDrafts(this.directory);

  final String directory;

  /// How long a draft is kept: the picker guard's timeout.
  static const kept = Duration(days: 1);

  static final _id = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  File? _file(String id) =>
      _id.hasMatch(id) ? File('$directory/$id.json') : null;

  /// Keeps [draft] as session [id]'s; an empty one drops it.
  void keep(String id, PickerDraft draft, {DateTime? now}) {
    final file = _file(id);
    if (file == null) return;
    if (draft.isEmpty) return drop(id);
    try {
      Directory(directory).createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(draft.toJson()));
      _sweep(now ?? DateTime.now(), except: file.path);
    } on FileSystemException {
      // Not kept: the draft is lost as it was before.
    }
  }

  /// Session [id]'s kept draft of [questions], or null; null for one kept
  /// more than [kept] before [now], whose picker is gone, and none was
  /// kept since to sweep it (codex's review of 2026-12-03, finding 10).
  /// With [since], the picker's ([PendingPicker.since]), a draft of
  /// another picker of the session is none, and goes: its picker is gone,
  /// answered in the terminal, its turn ended or taken back by Esc. [part]:
  /// see [PickerDraft.fromJson].
  PickerDraft? of(
    String id,
    List<String> questions, {
    DateTime? since,
    DateTime? now,
    bool part = false,
  }) {
    final file = _file(id);
    if (file == null) return null;
    try {
      if ((now ?? DateTime.now()).difference(file.lastModifiedSync()) > kept) {
        return null;
      }
      final json = jsonDecode(file.readAsStringSync());
      final asked = PickerDraft.sinceOf(json);
      if (since != null && asked != null && !asked.isAtSameMomentAs(since)) {
        drop(id);
        return null;
      }
      return PickerDraft.fromJson(json, questions, part: part);
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Forgets session [id]'s draft: sent, or the picker is gone.
  void drop(String id) {
    try {
      _file(id)?.deleteSync();
    } on FileSystemException {
      // None was kept.
    }
  }

  /// Drops the drafts older than [kept]: their pickers are gone.
  void _sweep(DateTime now, {required String except}) {
    for (final file in Directory(directory).listSync().whereType<File>()) {
      if (file.path == except || !file.path.endsWith('.json')) continue;
      try {
        if (now.difference(file.lastModifiedSync()) > kept) file.deleteSync();
      } on FileSystemException {
        // Gone already.
      }
    }
  }
}
