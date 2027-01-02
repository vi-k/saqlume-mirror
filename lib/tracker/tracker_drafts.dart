import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../changes/line_drafts.dart' show LineDraftStore;
import '../core/model/load_pause.dart';
import '../core/model/window_values.dart';
import '../marks/marked_picture.dart';
import '../marks/marked_words.dart';
import 'tracker_model.dart';

/// The pictures a comment takes at most, its own kept and new together, as
/// the helper counts them (`mostCommentPictures`): past it the helper read
/// no request at all (the owner's word of 2026-11-20: «подними до 64
/// и пусть окно само говорит про предел»).
const trackerMostPictures = 64;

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
/// question (task 267). [marked] are the comment's pictures remarks on a
/// place were made on, as [MarkedWords] has them (task 647).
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
    this.marked = const [],
  });

  final String text;
  final List<String> pictures;
  final List<String> files;
  final int? base;
  final int? extent;
  final TrackerDraftReply? replying;
  final TrackerDraftEdit? edit;
  final Map<int, String> answers;
  final List<MarkedPicture> marked;

  /// Nothing typed, nothing pasted, no entry or question answered, no entry
  /// edited, no frames to come back.
  bool get isEmpty => isBlank && marked.isEmpty;

  /// What the comment holds but its files and its cursor.
  MarkedWords get words =>
      MarkedWords(text: text, images: pictures, marked: marked);

  /// This draft with [words] for its comment's: the cursor where it stood
  /// while the text is the same, else after it.
  TrackerDraft withWords(MarkedWords words) => withComment(
    text: words.text,
    pictures: words.images,
    files: files,
    base: words.text == text ? base : null,
    extent: words.text == text ? extent : null,
    marked: words.marked,
  );

  /// Empty but for the frames whose lines were wiped: nothing for the disk.
  bool get isBlank =>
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
    List<MarkedPicture> marked = const [],
  }) => TrackerDraft(
    text: text,
    pictures: List.unmodifiable(pictures),
    files: List.unmodifiable(files),
    base: base,
    extent: extent,
    replying: replying,
    edit: edit,
    answers: answers,
    marked: List.unmodifiable(marked),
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
    marked: marked,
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
    marked: marked,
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
    if (marked.isNotEmpty)
      'marked': [for (final picture in marked) picture.toJson()],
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
      marked: MarkedPicture.listOf(json['marked']),
    );
    return draft.isBlank ? null : draft;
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
      mapEquals(other.answers, answers) &&
      listEquals(other.marked, marked);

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
    Object.hashAll(marked),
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

  /// This edit, written on since [sent] went to the helper: it is a change
  /// from those words now.
  TrackerDraftEdit since(String sent) => TrackerDraftEdit(
    entry: entry,
    base: sent,
    kept: kept,
    title: title,
    line: line,
    text: text,
    pictures: pictures,
    files: files,
    selectionBase: selectionBase,
    selectionExtent: selectionExtent,
  );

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

/// A new task or epic written in its tab and not yet made: its title, what
/// needs doing, the name of its folder after the number as the owner wrote
/// it, null while it follows the title, its tags as typed, comma between
/// them, and for a task its kind, none till one is chosen, which makes it
/// of the project's default type (tasks 82 and 424), whether it is put off
/// (task 76), the epic it goes into, none outside epics, its release, none
/// for the next, and the release it was found in (task 160); for a periodic
/// task, its settings as typed (task 84).
typedef TrackerNewDraft = ({
  String title,
  String body,
  String? folder,
  String tags,
  TrackerTypeKey? type,
  bool deferred,
  int? epic,
  int? release,
  int? foundIn,
  RoutineFormText? routine,
});

/// [draft] as [TrackerDrafts.keepNew] writes it.
Map<String, Object?> _newDraftJson(TrackerNewDraft draft) => {
  'title': draft.title,
  'body': draft.body,
  'folder': ?draft.folder,
  'tags': draft.tags,
  'type': ?draft.type?.key,
  'deferred': draft.deferred,
  'epic': draft.epic,
  'release': ?draft.release,
  'found_in': ?draft.foundIn,
  if (draft.routine case final routine?)
    'routine': {
      'runner': routine.runner.wire,
      'agent': routine.agent,
      'rule': routine.rule,
      'command': routine.command,
      'login': routine.login,
      'model': routine.model,
      'limit': routine.limit,
      'away': routine.away,
      if (routine.onReturn case final way?) 'on_return': way.wire,
      'place': ?routine.place.wire,
    },
};

/// The draft [json] holds ([_newDraftJson]), or null for one of another
/// form. A field this build does not know reads as a new tab has it.
TrackerNewDraft? _newDraftOf(Map<String, Object?> json) {
  String text(Object? value) => value is String ? value : '';
  int? number(Object? value) => value is int ? value : null;
  final title = json['title'], body = json['body'];
  if (title is! String || body is! String) return null;
  // `periodic`: kept by a build before task 393.
  final routine = switch (json['routine'] ?? json['periodic']) {
    final Map<String, Object?> settings => (
      runner: RoutineRunner.fromWire(settings['runner']) ?? RoutineRunner.agent,
      agent: text(settings['agent']),
      rule: text(settings['rule']),
      command: text(settings['command']),
      login: text(settings['login']),
      model: text(settings['model']),
      limit: text(settings['limit']),
      away: settings['away'] == true,
      onReturn: AwayReturn.fromWire(settings['on_return']),
      place: RoutinePlace.fromWire(settings['place']),
    ),
    _ => null,
  };
  return (
    title: title,
    body: body,
    folder: switch (json['folder']) {
      final String folder => folder,
      _ => null,
    },
    tags: text(json['tags']),
    type: TrackerTypeKey.fromWire(json['type']),
    deferred: json['deferred'] == true,
    epic: number(json['epic']),
    release: number(json['release']),
    foundIn: number(json['found_in']),
    routine: routine,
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
/// too, for a hash two paths share. A new item written in its tab and not
/// made waits as `<name>-new-<id>.json`, holding its tab's path (the owner's
/// task 336: «черновик новой задачи переживает выход»).
///
/// A draft neither written to nor read for more than [kept] is swept as
/// the first draft of a run is kept, and with it the pictures of
/// [pasteFolder] older than that which no draft left names: a picture
/// pasted for a draft is deleted with it.
final class TrackerDrafts {
  const TrackerDrafts(
    this.directory, {
    this.pasteFolder,
    this.values = WindowValues.defaults,
  });

  final String directory;

  /// Where the tabs copy pasted pictures (`trackerPasteFolder`); none to
  /// sweep when null.
  final String? pasteFolder;

  /// The window's numbers in force, asked each time.
  final WindowValues Function() values;

  /// How long a draft neither written to nor read is kept.
  Duration get kept => values().time(WindowNumber.trackerDraftsKept);

  /// The folders swept in this run: once each.
  static final _swept = <String>{};

  /// `<project>-<N>.json` for a numbered item, `<project>-@<key>.json` for
  /// a routine (task 426).
  File _file(String project, TrackerRef ref) => File(
    '$directory/${_nameOf(project)}-${switch (ref) {
      TrackerNumber(:final value) => '$value',
      TrackerRoutineKey(:final value) => '@$value',
    }}.json',
  );

  /// What a kept draft's [json] names it by: its `number`, or a routine's
  /// `routine` (task 426).
  static TrackerRef? _refOf(Map<String, Object?> json) => switch (json) {
    {'routine': final String key} => TrackerRoutineKey(key),
    {'number': final int number} => TrackerNumber(number),
    _ => null,
  };

  static Map<String, Object?> _refJson(TrackerRef ref) => switch (ref) {
    TrackerNumber(:final value) => {'number': value},
    TrackerRoutineKey(:final value) => {'routine': value},
  };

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

  /// Keeps [draft] as [ref]'s of [project]; an empty one drops it. Written
  /// whole to a file beside it, then put in its place: a window that falls
  /// meanwhile leaves the draft before. False when it was not written.
  bool keep(
    String project,
    TrackerRef ref,
    TrackerDraft draft, {
    DateTime? now,
  }) {
    if (draft.isBlank) {
      drop(project, ref);
      return true;
    }
    final file = _file(project, ref);
    try {
      Directory(directory).createSync(recursive: true);
      final next = File('${file.path}.next');
      next.writeAsStringSync(
        jsonEncode({'project': project, ..._refJson(ref), ...draft.toJson()}),
        flush: true,
      );
      next.renameSync(file.path);
      if (_swept.add(directory)) _sweep(now ?? DateTime.now());
      return true;
    } on FileSystemException {
      // Not kept: the draft is lost with the window, as it was before.
      return false;
    }
  }

  /// The draft kept for [ref] of [project], or null. Read, it is marked as
  /// of [now]: not swept for [kept] more.
  TrackerDraft? of(String project, TrackerRef ref, {DateTime? now}) {
    final file = _file(project, ref);
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, Object?> ||
          json['project'] != project ||
          _refOf(json) != ref) {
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

  /// The draft kept for [from] of [project] kept for [to] instead: its
  /// routine moved apart from the tasks, its number now its key (task
  /// 426). A draft [to] has already stays, and [from]'s goes; none for
  /// [from] changes nothing, so a move told again does nothing more. One
  /// not written at [to] stays at [from]: the owner's words are not lost
  /// with a full disk.
  void move(String project, TrackerRef from, TrackerRef to) {
    final draft = of(project, from);
    if (draft == null) return;
    if (!_file(project, to).existsSync() && !keep(project, to, draft)) return;
    drop(project, from);
  }

  /// Forgets [ref]'s draft of [project]: sent, or emptied.
  void drop(String project, TrackerRef ref) {
    try {
      _file(project, ref).deleteSync();
    } on FileSystemException {
      // None was kept.
    }
  }

  /// The file of the new item whose tab is [path] (`trackerNewTabPath`),
  /// or null for a path of another kind.
  File? _newFile(String path) {
    final tab = trackerNewTabOf(path);
    if (tab == null) return null;
    final id = tab.id.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
    return File('$directory/${_nameOf(tab.project)}-new-$id.json');
  }

  /// Keeps [draft] as the new item's of the tab [path]: written whole
  /// beside its place, then put there, as [keep] writes.
  void keepNew(String path, TrackerNewDraft draft, {DateTime? now}) {
    final file = _newFile(path);
    if (file == null) return;
    try {
      Directory(directory).createSync(recursive: true);
      final next = File('${file.path}.next');
      next.writeAsStringSync(
        jsonEncode({'path': path, ..._newDraftJson(draft)}),
        flush: true,
      );
      next.renameSync(file.path);
      if (_swept.add(directory)) _sweep(now ?? DateTime.now());
    } on FileSystemException {
      // Not kept: the draft is lost with the window, as it was before.
    }
  }

  /// The new item's draft kept for the tab [path], or null. Read, it is
  /// marked as of [now]: not swept for [kept] more.
  TrackerNewDraft? newOf(String path, {DateTime? now}) {
    final file = _newFile(path);
    if (file == null) return null;
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, Object?> || json['path'] != path) return null;
      final draft = _newDraftOf(json);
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

  /// Forgets the new item's draft of the tab [path]: made, thrown away, or
  /// emptied.
  void dropNew(String path) {
    try {
      _newFile(path)?.deleteSync();
    } on FileSystemException {
      // None was kept.
    }
  }

  /// The largest number of the draft ids `d<N>` (`TrackerBook.newDraftId`)
  /// that wait here, 0 for none: a new tab of the next run takes none of
  /// theirs.
  int lastNewId() {
    final id = RegExp(r'-new-d([0-9]+)\.json$');
    var last = 0;
    try {
      for (final file in Directory(directory).listSync().whereType<File>()) {
        final number = int.tryParse(id.firstMatch(file.path)?.group(1) ?? '');
        if (number != null && number > last) last = number;
      }
    } on FileSystemException {
      // Nothing kept yet.
    }
    return last;
  }

  /// Where the comments on what task [number] of [project] changed wait to
  /// be sent (task 382): `<project>-<N>.lines.json`. They are never swept:
  /// there may be a dozen of them, and they go with their task.
  LineDraftStore lines(String project, int number) => _LinesFile(
    File('$directory/${_nameOf(project)}-$number.lines.json'),
    {'project': project, 'number': number},
  );

  static final _sessionLines = RegExp(r'^session-([A-Za-z0-9]+)\.lines\.json$');

  /// Where the comments on what is kept of session [session] under the name
  /// [record] wait to be sent (task 453): `session-<record>.lines.json`.
  /// They outlive what they are on ([sessionsLines]), and go [kept] after they
  /// were last touched.
  /// Looking for the lost ones is no touch: [looks].
  LineDraftStore sessionLines(
    String project,
    String session,
    String record, {
    bool looks = false,
  }) => _LinesFile(File('$directory/session-$record.lines.json'), {
    'project': project,
    'session': session,
  }, reads: !looks);

  /// The kept comments on the changes of sessions of [project]: the session
  /// and the name of its changes of each.
  List<({String session, String record})> sessionsLines(
    String project, {
    DateTime? now,
  }) {
    try {
      if (!Directory(directory).existsSync()) return const [];
      if (_swept.add(directory)) _sweep(now ?? DateTime.now());
      final found = <({String session, String record})>[];
      for (final file in Directory(directory).listSync().whereType<File>()) {
        final name = file.path.substring(file.path.lastIndexOf('/') + 1);
        final record = _sessionLines.firstMatch(name)?[1];
        if (record == null) continue;
        try {
          if (jsonDecode(file.readAsStringSync())
              case {'project': final String of, 'session': final String session}
              when of == project) {
            found.add((session: session, record: record));
          }
        } on FileSystemException {
          // Gone already.
        } on FormatException {
          // Not the window's.
        }
      }
      return found..sort((a, b) => a.record.compareTo(b.record));
    } on FileSystemException {
      return const [];
    }
  }

  /// Drops the drafts untouched for more than [kept], and the pictures
  /// pasted for none of those left that are as old.
  void _sweep(DateTime now) {
    final named = <String>{};
    for (final file in Directory(directory).listSync().whereType<File>()) {
      if (!file.path.endsWith('.json')) continue;
      final isLines = file.path.endsWith('.lines.json');
      if (isLines &&
          !_sessionLines.hasMatch(
            file.path.substring(file.path.lastIndexOf('/') + 1),
          )) {
        continue;
      }
      try {
        if (now.difference(file.lastModifiedSync()) > kept) {
          file.deleteSync();
          continue;
        }
        if (isLines) continue;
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

  /// The clean copy of every picture of a draft on the disk that remarks
  /// were made on ([MarkedPicture.clean]).
  Set<String> get cleanPictures {
    final named = <String>{};
    try {
      for (final file in Directory(directory).listSync().whereType<File>()) {
        if (!file.path.endsWith('.json')) continue;
        try {
          if (jsonDecode(file.readAsStringSync()) case {
            'marked': final List<Object?> marked,
          }) {
            for (final picture in marked) {
              if (picture case {'clean': final String clean}) named.add(clean);
            }
          }
        } on FileSystemException {
          // Gone already.
        } on FormatException {
          // Not a draft: it names no picture.
        }
      }
    } on FileSystemException {
      // No drafts kept.
    }
    return named;
  }

  /// Forgets which folders were swept: a run started anew, in tests.
  @visibleForTesting
  static void forgetSwept() => _swept.clear();
}

final class _LinesFile implements LineDraftStore {
  _LinesFile(this.file, this.of, {this.reads = false});

  final File file;

  /// What the file says it is of, beside the drafts.
  final Map<String, Object> of;

  /// Whether reading it puts off its sweep.
  final bool reads;

  @override
  Map<String, Object?>? read() {
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, Object?> ||
          of.entries.any((one) => json[one.key] != one.value)) {
        return null;
      }
      if (reads) {
        try {
          file.setLastModifiedSync(DateTime.now());
        } on FileSystemException {
          // Read all the same; swept a little sooner.
        }
      }
      return json;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  bool write(Map<String, Object?>? json) {
    try {
      if (json == null) {
        if (file.existsSync()) file.deleteSync();
        return true;
      }
      file.parent.createSync(recursive: true);
      final next = File('${file.path}.next')
        ..writeAsStringSync(jsonEncode({...of, ...json}), flush: true);
      next.renameSync(file.path);
      return true;
    } on FileSystemException {
      return false;
    }
  }
}
