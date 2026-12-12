import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'tracker_model.dart';

/// What a task's tab held in its field and did not send, whole: «для
/// комментария — текст, картинки, файлы, курсор и выделение. Для правки
/// записи — то же и то, какая запись правится. Для ответа — на какую запись
/// он пишется» (the owner's task 209, 2026-12-08).
///
/// [text], [pictures] and [files] are the comment's: the pictures are
/// copies the window made in the paste folder, deleted with the draft,
/// the files the owner's own, by their paths, never deleted. [base] and
/// [extent] are where the comment's cursor stood, null for its end. With
/// [replying] the comment answers an entry; with [edit] the field holds an
/// entry's words being edited, and the comment waits. [answers] are the
/// owner's own answers typed under the item's questions and not sent, by
/// question (task 267).
@immutable
final class TrackerDraft {
  const TrackerDraft({
    this.text = '',
    this.pictures = const [],
    this.files = const [],
    this.base,
    this.extent,
    this.replying,
    this.edit,
    this.answers = const {},
  });

  final String text;
  final List<String> pictures;
  final List<String> files;
  final int? base;
  final int? extent;
  final TrackerDraftReply? replying;
  final TrackerDraftEdit? edit;
  final Map<int, String> answers;

  /// Nothing typed, nothing pasted, no entry or question answered, no entry
  /// edited.
  bool get isEmpty =>
      answers.isEmpty &&
      text.isEmpty &&
      pictures.isEmpty &&
      files.isEmpty &&
      replying == null &&
      edit == null;

  /// This draft with the comment's words, pictures and files in place of
  /// its own, its reply and its edit kept.
  TrackerDraft withComment({
    required String text,
    List<String> pictures = const [],
    List<String> files = const [],
    int? base,
    int? extent,
  }) => TrackerDraft(
    text: text,
    pictures: List.unmodifiable(pictures),
    files: List.unmodifiable(files),
    base: base,
    extent: extent,
    replying: replying,
    edit: edit,
    answers: answers,
  );

  /// This draft with [answers] in place of its own.
  TrackerDraft withAnswers(Map<int, String> answers) => TrackerDraft(
    text: text,
    pictures: pictures,
    files: files,
    base: base,
    extent: extent,
    replying: replying,
    edit: edit,
    answers: Map.unmodifiable(answers),
  );

  /// This draft with [replying] and [edit] in place of its own.
  TrackerDraft withMode({
    TrackerDraftReply? replying,
    TrackerDraftEdit? edit,
  }) => TrackerDraft(
    text: text,
    pictures: pictures,
    files: files,
    base: base,
    extent: extent,
    replying: replying,
    edit: edit,
    answers: answers,
  );

  Map<String, Object?> toJson() => {
    'text': text,
    if (pictures.isNotEmpty) 'pictures': pictures,
    if (files.isNotEmpty) 'files': files,
    if (base != null && extent != null) 'selection': [base, extent],
    if (replying case final replying?) 'reply': replying.toJson(),
    if (edit case final edit?) 'edit': edit.toJson(),
    if (answers.isNotEmpty)
      'answers': {
        for (final MapEntry(:key, :value) in answers.entries) '$key': value,
      },
  };

  /// Null where [json] is no draft, or an empty one.
  static TrackerDraft? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final text = json['text'];
    if (text is! String) return null;
    final (base, extent) = _selection(json['selection'], text);
    final draft = TrackerDraft(
      text: text,
      pictures: _paths(json['pictures']),
      files: _paths(json['files']),
      base: base,
      extent: extent,
      replying: TrackerDraftReply.fromJson(json['reply']),
      edit: TrackerDraftEdit.fromJson(json['edit']),
      answers: _answers(json['answers']),
    );
    return draft.isEmpty ? null : draft;
  }

  @override
  bool operator ==(Object other) =>
      other is TrackerDraft &&
      other.text == text &&
      listEquals(other.pictures, pictures) &&
      listEquals(other.files, files) &&
      other.base == base &&
      other.extent == extent &&
      other.replying == replying &&
      other.edit == edit &&
      mapEquals(other.answers, answers);

  @override
  int get hashCode => Object.hash(
    text,
    Object.hashAll(pictures),
    Object.hashAll(files),
    base,
    extent,
    replying,
    edit,
    Object.hashAllUnordered(answers.values),
  );

  @override
  String toString() => 'TrackerDraft(${jsonEncode(toJson())})';
}

/// The entry a comment answers ([TrackerDraft.replying]) and the first
/// line of its words, said over the field.
@immutable
final class TrackerDraftReply {
  const TrackerDraftReply({required this.entry, required this.line});

  final TrackerEntryName entry;
  final String line;

  Map<String, Object?> toJson() => {'entry': entry.toJson(), 'line': line};

  static TrackerDraftReply? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final entry = _entryOf(json['entry']);
    final line = json['line'];
    if (entry == null || line is! String) return null;
    return TrackerDraftReply(entry: entry, line: line);
  }

  @override
  bool operator ==(Object other) =>
      other is TrackerDraftReply &&
      _sameEntry(other.entry, entry) &&
      other.line == line;

  @override
  int get hashCode => Object.hash(entry.entry, entry.at, entry.author, line);
}

/// An entry of the owner's being edited in the field ([TrackerDraft.edit]),
/// the request among them: which one, the words it took into the field
/// ([base]), its pictures it keeps ([kept]), the title and line said over
/// the field, and what the field holds now — its words, the pictures and
/// files pasted for it, its cursor.
@immutable
final class TrackerDraftEdit {
  const TrackerDraftEdit({
    required this.entry,
    required this.base,
    this.kept = const [],
    this.title = '',
    this.line = '',
    this.text = '',
    this.pictures = const [],
    this.files = const [],
    this.selectionBase,
    this.selectionExtent,
  });

  final TrackerEntryName entry;
  final String base;
  final List<String> kept;
  final String title;
  final String line;
  final String text;
  final List<String> pictures;
  final List<String> files;
  final int? selectionBase;
  final int? selectionExtent;

  Map<String, Object?> toJson() => {
    'entry': entry.toJson(),
    'base': base,
    if (kept.isNotEmpty) 'kept': kept,
    'title': title,
    'line': line,
    'text': text,
    if (pictures.isNotEmpty) 'pictures': pictures,
    if (files.isNotEmpty) 'files': files,
    if (selectionBase != null && selectionExtent != null)
      'selection': [selectionBase, selectionExtent],
  };

  static TrackerDraftEdit? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final entry = _entryOf(json['entry']);
    final base = json['base'];
    final text = json['text'];
    if (entry == null || base is! String || text is! String) return null;
    final (from, to) = _selection(json['selection'], text);
    return TrackerDraftEdit(
      entry: entry,
      base: base,
      kept: _paths(json['kept']),
      title: switch (json['title']) {
        final String title => title,
        _ => '',
      },
      line: switch (json['line']) {
        final String line => line,
        _ => '',
      },
      text: text,
      pictures: _paths(json['pictures']),
      files: _paths(json['files']),
      selectionBase: from,
      selectionExtent: to,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TrackerDraftEdit &&
      _sameEntry(other.entry, entry) &&
      other.base == base &&
      listEquals(other.kept, kept) &&
      other.title == title &&
      other.line == line &&
      other.text == text &&
      listEquals(other.pictures, pictures) &&
      listEquals(other.files, files) &&
      other.selectionBase == selectionBase &&
      other.selectionExtent == selectionExtent;

  @override
  int get hashCode => Object.hash(
    entry.entry,
    entry.at,
    base,
    Object.hashAll(kept),
    text,
    Object.hashAll(pictures),
    Object.hashAll(files),
    selectionBase,
    selectionExtent,
  );
}

bool _sameEntry(TrackerEntryName a, TrackerEntryName b) =>
    a.entry == b.entry && a.at == b.at && a.author == b.author;

TrackerEntryName? _entryOf(Object? json) {
  if (json is! Map<String, Object?>) return null;
  return switch ((json['entry'], json['at'], json['author'])) {
    (final int entry, final String at, final String author) => TrackerEntryName(
      entry: entry,
      at: at,
      author: author,
    ),
    _ => null,
  };
}

Map<int, String> _answers(Object? json) => Map.unmodifiable({
  if (json is Map<String, Object?>)
    for (final MapEntry(:key, :value) in json.entries)
      if ((int.tryParse(key), value) case (final question?, final String text)
          when text.isNotEmpty)
        question: text,
});

List<String> _paths(Object? json) => json is List
    ? List.unmodifiable(json.whereType<String>())
    : const <String>[];

/// The cursor [json] says in [text], null for none: one past the text goes
/// to its end.
(int?, int?) _selection(Object? json, String text) {
  int at(Object? offset) =>
      offset is int && offset >= 0 && offset <= text.length
      ? offset
      : text.length;
  return switch (json) {
    [final base, final extent] => (at(base), at(extent)),
    _ => (null, null),
  };
}

/// The drafts of the tasks' tabs kept over a closed tab and a restart:
/// «сохранять… при переключении вкладок и перезагрузке» (the owner's task
/// 209). `<name>-<number>.json` in [directory], `<root>/tracker-drafts/`:
/// the name is the project's main checkout made safe for a file's name,
/// its last folder and a hash of the whole path; the file holds the path
/// too, for a hash two paths share.
///
/// A draft neither written to nor read for more than [kept] is swept as
/// the first draft of a run is kept, and with it the pictures of
/// [pasteFolder] older than that which no draft left names: a picture
/// pasted for a draft is deleted with it.
final class TrackerDrafts {
  const TrackerDrafts(this.directory, {this.pasteFolder});

  final String directory;

  /// Where the tabs copy pasted pictures (`trackerPasteFolder`); none to
  /// sweep when null.
  final String? pasteFolder;

  /// How long a draft neither written to nor read is kept, as History's
  /// prompts' (`PromptDrafts.kept`).
  static const kept = Duration(days: 30);

  /// The folders swept in this run: once each.
  static final _swept = <String>{};

  File _file(String project, int number) =>
      File('$directory/${_nameOf(project)}-$number.json');

  /// [project] as a file's name: its last folder, letters, digits, dots,
  /// dashes and underscores kept, at most 40 of them, and the FNV-1a hash
  /// of its whole path.
  static String _nameOf(String project) {
    final trimmed = project.endsWith('/') && project.length > 1
        ? project.substring(0, project.length - 1)
        : project;
    final last = trimmed.substring(trimmed.lastIndexOf('/') + 1);
    var safe = last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (safe.startsWith('.')) safe = '_${safe.substring(1)}';
    if (safe.length > 40) safe = safe.substring(0, 40);
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(trimmed)) {
      hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
    }
    return '$safe-${hash.toRadixString(16).padLeft(8, '0')}';
  }

  /// Keeps [draft] as task [number]'s of [project]; an empty one drops it.
  /// Written whole to a file beside it, then put in its place: a window
  /// that falls meanwhile leaves the draft before.
  void keep(String project, int number, TrackerDraft draft, {DateTime? now}) {
    if (draft.isEmpty) return drop(project, number);
    final file = _file(project, number);
    try {
      Directory(directory).createSync(recursive: true);
      final next = File('${file.path}.next');
      next.writeAsStringSync(
        jsonEncode({'project': project, 'number': number, ...draft.toJson()}),
        flush: true,
      );
      next.renameSync(file.path);
      if (_swept.add(directory)) _sweep(now ?? DateTime.now());
    } on FileSystemException {
      // Not kept: the draft is lost with the window, as it was before.
    }
  }

  /// The draft kept for task [number] of [project], or null. Read, it is
  /// marked as of [now]: not swept for [kept] more.
  TrackerDraft? of(String project, int number, {DateTime? now}) {
    final file = _file(project, number);
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, Object?> ||
          json['project'] != project ||
          json['number'] != number) {
        return null;
      }
      final draft = TrackerDraft.fromJson(json);
      if (draft == null) return null;
      try {
        file.setLastModifiedSync(now ?? DateTime.now());
      } on FileSystemException {
        // Read all the same; swept a little sooner.
      }
      return draft;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Forgets task [number]'s draft of [project]: sent, or emptied.
  void drop(String project, int number) {
    try {
      _file(project, number).deleteSync();
    } on FileSystemException {
      // None was kept.
    }
  }

  /// Drops the drafts untouched for more than [kept], and the pictures
  /// pasted for none of those left that are as old.
  void _sweep(DateTime now) {
    final named = <String>{};
    for (final file in Directory(directory).listSync().whereType<File>()) {
      if (!file.path.endsWith('.json')) continue;
      try {
        if (now.difference(file.lastModifiedSync()) > kept) {
          file.deleteSync();
          continue;
        }
        final draft = TrackerDraft.fromJson(
          jsonDecode(file.readAsStringSync()),
        );
        named
          ..addAll(draft?.pictures ?? const [])
          ..addAll(draft?.edit?.pictures ?? const []);
      } on FileSystemException {
        // Gone already.
      } on FormatException {
        // Not a draft: it names no picture.
      }
    }
    final paste = pasteFolder;
    if (paste == null) return;
    try {
      for (final file in Directory(paste).listSync().whereType<File>()) {
        if (named.contains(file.path)) continue;
        if (now.difference(file.lastModifiedSync()) > kept) file.deleteSync();
      }
    } on FileSystemException {
      // No pictures pasted, or gone already.
    }
  }

  /// Forgets which folders were swept: a run started anew, in tests.
  @visibleForTesting
  static void forgetSwept() => _swept.clear();
}
