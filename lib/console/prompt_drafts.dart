import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// What History's own prompt held and did not send: its text, and where its
/// cursor stood — the end the selection grew from ([base]) and the one it
/// grew to ([extent]), equal where nothing was selected. «позицию курсора
/// тоже надо сохранять» (the owner's task 119, 2026-12-05).
@immutable
final class PromptDraft {
  const PromptDraft(this.text, {required this.base, required this.extent});

  /// [text] with the cursor after it.
  factory PromptDraft.atEnd(String text) =>
      PromptDraft(text, base: text.length, extent: text.length);

  final String text;
  final int base;
  final int extent;

  Map<String, Object?> toJson() => {
    'text': text,
    'selection': [base, extent],
  };

  /// Null where [json] is no draft, or holds no words. A cursor past the
  /// text goes to its end.
  static PromptDraft? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final text = json['text'];
    if (text is! String || text.trim().isEmpty) return null;
    int at(Object? offset) =>
        offset is int && offset >= 0 && offset <= text.length
        ? offset
        : text.length;
    return switch (json['selection']) {
      [final base, final extent] => PromptDraft(
        text,
        base: at(base),
        extent: at(extent),
      ),
      _ => PromptDraft.atEnd(text),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is PromptDraft &&
      other.text == text &&
      other.base == base &&
      other.extent == extent;

  @override
  int get hashCode => Object.hash(text, base, extent);

  @override
  String toString() => 'PromptDraft(${jsonEncode(text)}, $base, $extent)';
}

/// The drafts of History's prompts for as long as the window lives, by the
/// key a draft goes by (`promptDraftKey`): «неотправленное живёт по сессии»
/// (the design of the owner's task 74, 2026-12-03). It knows which it has
/// changed since the window started and hands those to the disk as the
/// window quits ([saveTo]), not as each letter is typed: «можно
/// не сохранять на каждой правке, а только при выходе?» (the owner's task
/// 119, 2026-12-05).
final class PromptDraftBook {
  /// The drafts known, by key; null for one known to be empty: emptied
  /// this run, or read from the disk and found none there.
  final _drafts = <String, PromptDraft?>{};

  /// The keys whose draft this run has changed, the disk's to follow.
  final _changed = <String>{};

  /// Whether the draft by [key] is known this run: none, if so, is no
  /// reason to ask the disk.
  bool knows(String key) => _drafts.containsKey(key);

  /// The draft by [key]; null for none, or one not known.
  PromptDraft? operator [](String key) => _drafts[key];

  /// The draft by [key] as the field holds it now; one with no words is
  /// none.
  void put(String key, PromptDraft? draft) {
    final kept = draft == null || draft.text.trim().isEmpty ? null : draft;
    if (knows(key) && _drafts[key] == kept) return;
    _drafts[key] = kept;
    _changed.add(key);
  }

  /// The draft by [key] as the disk had it, [draft] being null for none:
  /// known now, and nothing for the disk to follow.
  void read(String key, PromptDraft? draft) => _drafts[key] = draft;

  /// Hands the drafts changed this run to [store]: each kept, or, emptied,
  /// dropped. A draft read and not changed stays on the disk as it is.
  void saveTo(PromptDrafts store, {DateTime? now}) {
    for (final key in _changed) {
      switch (_drafts[key]) {
        case final draft?:
          store.keep(key, draft, now: now);
        case null:
          store.drop(key);
      }
    }
    _changed.clear();
  }

  /// Forgets every draft: a window started anew, in tests.
  void clear() {
    _drafts.clear();
    _changed.clear();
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
  const PromptDrafts(this.directory);

  final String directory;

  /// How long a draft neither written to nor read is kept: long past a
  /// restart, short of piling up the drafts of conversations long gone.
  static const kept = Duration(days: 30);

  static final _id = RegExp(r'^[A-Za-z0-9._-]{1,128}$');

  File? _file(String id) => _id.hasMatch(id) && !id.startsWith('.')
      ? File('$directory/$id.json')
      : null;

  /// The folders swept in this run: once each, the first time a draft is
  /// kept there.
  static final _swept = <String>{};

  /// Keeps [draft] as the one by [id]; one with no words drops it.
  void keep(String id, PromptDraft draft, {DateTime? now}) {
    final file = _file(id);
    if (file == null) return;
    if (draft.text.trim().isEmpty) return drop(id);
    try {
      Directory(directory).createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(draft.toJson()));
      if (_swept.add(directory)) {
        _sweep(now ?? DateTime.now(), except: file.path);
      }
    } on FileSystemException {
      // Not kept: the draft is lost with the window, as it was before.
    }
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
