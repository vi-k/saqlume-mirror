import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'pending_picker.dart';

/// The questions codex asked the owner at once while its turn goes on
/// (`request_user_input_async`), those of them still open: shown in the
/// session's Conversation and answered from there (the owner's task 518).
/// Codex does not wait on them as Claude Code waits on its picker
/// ([PendingPicker]): it works on, and takes the answer as a message
/// ([replyTo]).
@immutable
final class CodexQuestion {
  const CodexQuestion({required this.picker, required this.names});

  /// What the card shows: a question of one choice each, with no short name.
  final PendingPicker picker;

  /// What codex knows each question by, in their order
  /// (`questionItemId`).
  final List<String> names;

  /// The questions of the session [sessionId] in [json], or none when any of
  /// them is not whole.
  static List<CodexQuestion> listFromJson(Object? json) {
    if (json is! List<Object?>) return const [];
    final read = [for (final each in json) _fromJson(each)];
    if (read.contains(null)) return const [];
    return [for (final each in read) each!];
  }

  static CodexQuestion? _fromJson(Object? json) {
    final picker = PendingPicker.fromJson(json);
    if (picker == null || json is! Map<String, Object?>) return null;
    final names = [
      if (json['names'] case final List<Object?> names)
        for (final name in names)
          if (name is String && name.isNotEmpty) name,
    ];
    if (names.length != picker.questions.length) return null;
    return CodexQuestion(picker: picker, names: names);
  }

  /// What the card's draft is kept by (`PickerDrafts`): codex may ask again
  /// while these questions stand. The same once a part of them is answered:
  /// the id's end names those still open.
  String get draftKey {
    final key = picker.id
        .replaceFirst(RegExp(r':[0-9,]+$'), '')
        .replaceAll(RegExp('[^A-Za-z0-9]'), '-');
    return key.length > 64 ? key.substring(key.length - 64) : key;
  }

  /// [answers] as the message codex takes them by, the ones left null not
  /// among them, which stay open: what codex's own window sends
  /// (`codex-rs/context-fragments/src/answered_question.rs`, 0.180.0). Codex
  /// finds the questions by it in a message that has nothing else, and lets
  /// go of them. With a name too long for it all go as codex sends such one:
  /// the question quoted, the answer under it.
  String replyTo(List<String?> answers) {
    final entries = <String>[];
    for (final (index, answer) in answers.indexed) {
      if (answer == null) continue;
      if (utf8.encode(names[index]).length > _longest) return wordsOf(answers);
      final question = _asked(picker.questions[index].question);
      entries.add(
        '{"answer":${jsonEncode(answer)},"question":${_inert(question)},'
        '"questionItemId":${_inert(names[index])}}',
      );
    }
    return '$_open\n[${entries.join(',')}]\n$_close';
  }

  /// [answers] in the owner's words, each under its question quoted: for the
  /// prompt's field once codex asks no more.
  String wordsOf(List<String?> answers) => [
    for (final (index, answer) in answers.indexed)
      if (answer != null)
        '${_quoted(picker.questions[index].question)}\n\n$answer',
  ].join('\n\n');

  static const _open = '<send_user_message_question_reply>';
  static const _close = '</send_user_message_question_reply>';

  /// The most bytes of a question, and of a name, that codex's reply takes.
  static const _longest = 512;

  /// [question] as the reply says it: its first [_longest] bytes, no
  /// character cut, on one line.
  static String _asked(String question) {
    final kept = StringBuffer();
    var bytes = 0;
    for (final rune in question.runes) {
      final character = String.fromCharCode(rune);
      bytes += utf8.encode(character).length;
      if (bytes > _longest) break;
      kept.write(character);
    }
    return '$kept'.replaceAll(RegExp(r'[\n\r]'), ' ');
  }

  /// [question] quoted as codex quotes it (`quoted_question`): one with a
  /// sign it reads as a skill's or a file's behind `> Re: `, by which codex
  /// takes the line for a quote and calls nothing.
  static String _quoted(String question) {
    final lines = const LineSplitter().convert(question);
    final mark = question.contains(RegExp(r'[$@]')) ? '> Re: ' : '> ';
    return [
      '$mark${lines.firstOrNull ?? ''}',
      for (final line in lines.skip(1)) line.isEmpty ? '>' : '> $line',
    ].join('\n');
  }

  /// [value] in JSON with the signs codex reads as a skill's or a file's
  /// spelled out: the model wrote it, not the owner.
  static String _inert(String value) =>
      jsonEncode(value).replaceAll(r'$', r'\u0024').replaceAll('@', r'\u0040');

  @override
  bool operator ==(Object other) =>
      other is CodexQuestion &&
      other.picker == picker &&
      listEquals(other.names, names);

  @override
  int get hashCode => Object.hash(picker, Object.hashAll(names));

  @override
  String toString() => 'CodexQuestion(${picker.id}, ${names.length})';
}
