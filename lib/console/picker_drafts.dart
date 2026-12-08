import 'dart:convert';
import 'dart:io';

/// What the owner marked and typed on a picker's card before sending it.
final class PickerDraft {
  const PickerDraft({
    required this.questions,
    required this.picked,
    required this.own,
    this.focus,
    this.selection,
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

  /// Nothing to come back to: no mark, no word, and the keys elsewhere.
  /// The keys in an empty field come back too (codex's review of
  /// 2026-12-03, finding 12).
  bool get isEmpty =>
      focus == null &&
      picked.every((marks) => marks.isEmpty) &&
      own.every((words) => words.isEmpty);

  Map<String, Object?> toJson() => {
    'questions': questions,
    'focus': ?focus,
    if (selection case (:final base, :final extent))
      'selection': [base, extent],
    'picked': [for (final marks in picked) (marks.toList()..sort())],
    'own': own,
  };

  /// Null when [json] is not a draft of [questions].
  static PickerDraft? fromJson(Object? json, List<String> questions) {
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
    );
  }
}

/// The pickers' drafts kept over a restart of the window, by session:
/// `<session id>.json` in [directory], `<root>/picker-drafts/`, a session
/// waiting on one picker at a time. The owner on
/// 2026-12-02, answering a picker from the window: «набирал текст, при
/// рестарте приложения он не сохранился. надо сделать сохранение
/// и восстановление». The helper keeps the picker over the window's
/// restart, and the guard asks it again over the helper's, under a new id:
/// the draft goes by the session and the questions' texts. One outlives
/// its picker only until the next draft is kept, a day at most, as long as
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
  PickerDraft? of(String id, List<String> questions, {DateTime? now}) {
    final file = _file(id);
    if (file == null) return null;
    try {
      if ((now ?? DateTime.now()).difference(file.lastModifiedSync()) > kept) {
        return null;
      }
      return PickerDraft.fromJson(
        jsonDecode(file.readAsStringSync()),
        questions,
      );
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
