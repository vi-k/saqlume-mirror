import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/model/window_values.dart';
import '../marks/marked_picture.dart';
import '../marks/marked_words.dart';

/// What History's own prompt held and did not send: its text, and where its
/// cursor stood — the end the selection grew from ([base]) and the one it
/// grew to ([extent]), equal where nothing was selected. «позицию курсора
/// тоже надо сохранять» (the owner's task 119, 2026-12-05). And the
/// pictures waiting over it, by the paths of their copies (task 282), and
/// the frames remarks put on some of them ([marked]; task 647).
@immutable
final class PromptDraft {
  const PromptDraft(
    this.text, {
    required this.base,
    required this.extent,
    this.images = const [],
    this.marked = const [],
  });

  /// [text] with the cursor after it.
  factory PromptDraft.atEnd(
    String text, {
    List<String> images = const [],
    List<MarkedPicture> marked = const [],
  }) => PromptDraft(
    text,
    base: text.length,
    extent: text.length,
    images: images,
    marked: marked,
  );

  final String text;
  final int base;
  final int extent;

  /// The pictures waiting to go with [text], the first first.
  final List<String> images;

  /// The pictures remarks were made on, those none of whose lines is in
  /// [text] now too: a line come back brings its frame.
  final List<MarkedPicture> marked;

  /// Whether it holds neither words nor pictures nor frames to come back:
  /// no draft at all.
  bool get isEmpty => isBlank && marked.isEmpty;

  /// Whether it has neither words nor pictures: nothing for the disk.
  bool get isBlank => text.trim().isEmpty && images.isEmpty;

  /// What the draft holds but its cursor.
  MarkedWords get words =>
      MarkedWords(text: text, images: images, marked: marked);

  /// This draft with [words] for its own: the cursor where it stood while
  /// the text is the same, else after it.
  PromptDraft withWords(MarkedWords words) => PromptDraft(
    words.text,
    base: words.text == text ? base : words.text.length,
    extent: words.text == text ? extent : words.text.length,
    images: words.images,
    marked: words.marked,
  );

  Map<String, Object?> toJson() => {
    'text': text,
    'selection': [base, extent],
    if (images.isNotEmpty) 'images': images,
    if (marked.isNotEmpty)
      'marked': [for (final picture in marked) picture.toJson()],
  };

  /// Null where [json] is no draft, or holds neither words nor pictures. A
  /// cursor past the text goes to its end; a picture whose copy is gone
  /// meanwhile goes too. A draft of a window before task 282 has no
  /// pictures.
  static PromptDraft? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final text = json['text'];
    if (text is! String) return null;
    final images = switch (json['images']) {
      final List<Object?> paths => List<String>.unmodifiable([
        for (final path in paths)
          if (path is String && File(path).existsSync()) path,
      ]),
      _ => const <String>[],
    };
    if (text.trim().isEmpty && images.isEmpty) return null;
    final marked = MarkedPicture.listOf(json['marked']);
    int at(Object? offset) =>
        offset is int && offset >= 0 && offset <= text.length
        ? offset
        : text.length;
    return switch (json['selection']) {
      [final base, final extent] => PromptDraft(
        text,
        base: at(base),
        extent: at(extent),
        images: images,
        marked: marked,
      ),
      _ => PromptDraft.atEnd(text, images: images, marked: marked),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is PromptDraft &&
      other.text == text &&
      other.base == base &&
      other.extent == extent &&
      listEquals(other.images, images) &&
      listEquals(other.marked, marked);

  @override
  int get hashCode => Object.hash(
    text,
    base,
    extent,
    Object.hashAll(images),
    Object.hashAll(marked),
  );

  @override
  String toString() =>
      'PromptDraft(${jsonEncode(text)}, $base, $extent, $images)';
}

/// Told by [PromptDraftBook] that the draft by a key changed, and by whom:
/// the field that put it, or null.
typedef PromptDraftHeard = void Function(Object? by);

/// The drafts of History's prompts for as long as the window lives, by the
/// key a draft goes by (`promptDraftKey`): «неотправленное живёт по сессии»
/// (the design of the owner's task 74, 2026-12-03). It knows which it has
/// changed since the window started and hands those to the disk as the
/// window quits ([saveTo]), not as each letter is typed: «можно
/// не сохранять на каждой правке, а только при выходе?» (the owner's task
/// 119, 2026-12-05).
///
/// It is the one owner of a key's draft: a field showing a key hears each
/// change of its draft another made ([listen]) — a prompt come back to a
/// field gone, or to a second row of the same conversation — and takes it,
/// rather than wipe it with its next letter (task 282).
final class PromptDraftBook {
  /// The drafts known, by key; null for one known to be empty: emptied
  /// this run, or read from the disk and found none there.
  final _drafts = <String, PromptDraft?>{};

  /// The keys whose draft this run has changed, the disk's to follow.
  final _changed = <String>{};

  /// The keys whose draft went to another's ([move]): their file goes only
  /// once that one is written.
  final _movedTo = <String, String>{};

  final _heard = <String, List<PromptDraftHeard>>{};

  /// Whether the draft by [key] is known this run: none, if so, is no
  /// reason to ask the disk.
  bool knows(String key) => _drafts.containsKey(key);

  /// The drafts the last run kept, for a key nothing has read yet
  /// ([find]): the window sets it as it starts.
  PromptDrafts? disk;

  /// The draft by [key], read from [disk], or from [PromptDraftBook.disk],
  /// where this run does not know it yet.
  PromptDraft? find(String key, {PromptDrafts? disk}) {
    if (!knows(key)) {
      final from = disk ?? this.disk;
      if (from == null) return null;
      read(key, from.of(key));
    }
    return _drafts[key];
  }

  /// The draft by [key]; null for none, or one not known.
  PromptDraft? operator [](String key) => _drafts[key];

  /// Every picture a draft known holds.
  Iterable<String> get images sync* {
    for (final draft in _drafts.values) {
      if (draft != null) yield* draft.images;
    }
  }

  /// The clean copy of every picture of a draft known that remarks were made
  /// on.
  Iterable<String> get cleanPictures sync* {
    for (final draft in _drafts.values) {
      for (final picture in draft?.marked ?? const <MarkedPicture>[]) {
        yield picture.clean;
      }
    }
  }

  /// The files remarks were made on moved where [to] says, null for one that
  /// did not: a tracker's folder was renamed (task 647).
  void moveMarked(String? Function(String source) to) {
    for (final MapEntry(:key, value: draft) in [..._drafts.entries]) {
      if (draft == null) continue;
      final words = draft.words, moved = words.moved(to);
      if (!identical(moved, words)) put(key, draft.withWords(moved));
    }
  }

  /// [heard] is told of each change of the draft by [key].
  void listen(String key, PromptDraftHeard heard) =>
      (_heard[key] ??= []).add(heard);

  /// [heard] is told no more of [key].
  void unlisten(String key, PromptDraftHeard heard) {
    final all = _heard[key];
    all?.remove(heard);
    if (all != null && all.isEmpty) _heard.remove(key);
  }

  /// The draft by [key] as the field [by] holds it now; one with neither
  /// words nor pictures nor frames is none. Those listening to [key] hear it.
  void put(String key, PromptDraft? draft, {Object? by}) {
    final kept = draft == null || draft.isEmpty ? null : draft;
    if (knows(key) && _drafts[key] == kept) return;
    _drafts[key] = kept;
    _changed.add(key);
    _movedTo.remove(key);
    for (final heard in [...?_heard[key]]) {
      heard(by);
    }
  }

  /// The draft by [from] gone into [to]'s, which is [draft] now: [from]'s
  /// file goes once [to]'s is written ([saveTo]).
  void move(String from, String to, PromptDraft? draft, {Object? by}) {
    put(from, null, by: by);
    put(to, draft, by: by);
    _movedTo[from] = to;
  }

  /// The words of [from] going on in [to] from now on, as [move] has
  /// them: [to]'s draft is [draft] now, told to [to]'s listeners alone, so
  /// a field still showing [from] keeps its words until it shows [to] — a
  /// launch's Conversation as the helper's row of it comes (task 384). With
  /// no [draft], [to]'s stays as it is, and only [keyNow] knows of it: a
  /// prompt sent from [from] and coming back finds [to].
  void carry(String from, String to, PromptDraft? draft) {
    if (from == to) return;
    if (draft != null) {
      _drafts[from] = null;
      _changed.add(from);
      put(to, draft);
    }
    _movedTo[from] = to;
  }

  /// The key [key]'s draft is by now: the one it went on into ([move],
  /// [carry]), and so on; [key] itself where it went nowhere.
  String keyNow(String key) {
    final seen = {key};
    var now = key;
    for (
      var to = _movedTo[now];
      to != null && seen.add(to);
      to = _movedTo[now]
    ) {
      now = to;
    }
    return now;
  }

  /// The draft by [key] as the disk had it, [draft] being null for none:
  /// known now, and nothing for the disk to follow.
  void read(String key, PromptDraft? draft) => _drafts[key] = draft;

  /// Hands the drafts changed this run to [store]: each kept, or, emptied,
  /// dropped. A draft read and not changed stays on the disk as it is; one
  /// moved into another's stays there until that one is written.
  void saveTo(PromptDrafts store, {DateTime? now}) {
    final failed = <String>{};
    for (final key in _changed) {
      if (_drafts[key] case final draft?) {
        if (!store.keep(key, draft, now: now)) failed.add(key);
      }
    }
    for (final key in _changed) {
      if (_drafts[key] != null) continue;
      if (failed.contains(_movedTo[key])) {
        failed.add(key);
        continue;
      }
      store.drop(key);
      _movedTo.remove(key);
    }
    _changed
      ..clear()
      ..addAll(failed);
  }

  /// Forgets every draft: a window started anew, in tests.
  void clear() {
    disk = null;
    _drafts.clear();
    _changed.clear();
    _movedTo.clear();
  }
}

/// History's prompts' drafts kept over a restart of the window: «промпт
/// в Беседе не сохраняется после рестарта saqlume» (the owner's task 119,
/// 2026-12-05). `<key>.json` in [directory], `<root>/prompt-drafts/`, the
/// key being the conversation's id as its agent names it, or the session's
/// where the helper does not say it (`promptDraftKey`): a window started
/// again finds the draft under the same key, the agent's process resumed
/// anew or not.
///
/// A draft neither written to nor read for more than [kept] is swept as
/// the first draft of a run is kept: its conversation is long gone. Reading
/// one marks it anew, so a draft the window shows stays.
final class PromptDrafts {
  const PromptDrafts(this.directory, {this.values = WindowValues.defaults});

  final String directory;

  /// The window's numbers in force, asked each time.
  final WindowValues Function() values;

  /// How long a draft neither written to nor read is kept: long past a
  /// restart, short of piling up the drafts of conversations long gone.
  Duration get kept => values().time(WindowNumber.draftsKept);

  static final _id = RegExp(r'^[A-Za-z0-9._-]{1,128}$');

  File? _file(String id) => _id.hasMatch(id) && !id.startsWith('.')
      ? File('$directory/$id.json')
      : null;

  /// The folders swept in this run: once each, the first time a draft is
  /// kept there.
  static final _swept = <String>{};

  /// Keeps [draft] as the one by [id]; one with neither words nor pictures
  /// drops it. Written whole to a file beside it, then put in its place, as
  /// the tracker's drafts are: a window that falls meanwhile leaves the
  /// draft before. True once it is on the disk.
  bool keep(String id, PromptDraft draft, {DateTime? now}) {
    final file = _file(id);
    if (file == null) return false;
    if (draft.isBlank) {
      drop(id);
      return true;
    }
    try {
      Directory(directory).createSync(recursive: true);
      final next = File('${file.path}.next');
      next.writeAsStringSync(jsonEncode(draft.toJson()), flush: true);
      next.renameSync(file.path);
      if (_swept.add(directory)) {
        _sweep(now ?? DateTime.now(), except: file.path);
      }
      return true;
    } on FileSystemException {
      // Not kept: the draft is lost with the window, as it was before.
      return false;
    }
  }

  /// Every picture a draft on the disk holds, as it is written: one gone
  /// meanwhile too.
  Set<String> get images => _named(
    (draft) => switch (draft['images']) {
      final List<Object?> paths => paths.whereType<String>(),
      _ => const [],
    },
  );

  /// The clean copy of every picture of a draft on the disk that remarks
  /// were made on.
  Set<String> get cleanPictures => _named(
    (draft) => switch (draft['marked']) {
      final List<Object?> marked => [
        for (final picture in marked)
          if (picture case {'clean': final String clean}) clean,
      ],
      _ => const [],
    },
  );

  Set<String> _named(
    Iterable<String> Function(Map<String, Object?> draft) paths,
  ) {
    final named = <String>{};
    try {
      for (final file in Directory(directory).listSync().whereType<File>()) {
        if (!file.path.endsWith('.json')) continue;
        try {
          if (jsonDecode(file.readAsStringSync())
              case final Map<String, Object?> draft) {
            named.addAll(paths(draft));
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

  /// The draft kept by [id], or null. Read, it is marked as of [now]: not
  /// swept for [kept] more.
  PromptDraft? of(String id, {DateTime? now}) {
    final file = _file(id);
    if (file == null) return null;
    try {
      final draft = PromptDraft.fromJson(jsonDecode(file.readAsStringSync()));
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

  /// Forgets the draft by [id]: sent, or emptied.
  void drop(String id) {
    try {
      _file(id)?.deleteSync();
    } on FileSystemException {
      // None was kept.
    }
  }

  /// Drops the drafts untouched for more than [kept]: their conversations
  /// are gone.
  void _sweep(DateTime now, {required String except}) {
    final kept = this.kept;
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
