import 'package:flutter/foundation.dart';

/// A task of To Do taken to a session's console (`WindowLayout.todoSent`):
/// the task's words and line, the session's id among the panel's rows and
/// its name then, none when the panel had no row for what the centre
/// showed, and when.
@immutable
final class TodoSent {
  const TodoSent({
    required this.words,
    this.line,
    this.session,
    this.name,
    required this.at,
  });

  /// The task's words where it was last found.
  final String words;

  /// The task's 0-based line in [TodoMarks.text], or null for a mark whose
  /// task is not there: gone, or read from a build that kept no lines.
  final int? line;

  /// The id of the session's row, `AgentSession.id`.
  final String? session;

  /// The name its row bore at the time.
  final String? name;

  final DateTime at;

  /// The same mark on the task of [words] at [line].
  TodoSent placed({required String words, int? line}) =>
      TodoSent(words: words, line: line, session: session, name: name, at: at);

  Map<String, Object?> toJson() => {
    'words': words,
    'line': ?line,
    'session': ?session,
    'name': ?name,
    'at': at.toUtc().toIso8601String(),
  };

  /// One a build wrote, or null for what it did not. A build that kept the
  /// marks by their words ([words]) wrote neither words nor line.
  static TodoSent? fromJson(Object? value, {String? words}) {
    if (value is! Map) return null;
    final session = value['session'];
    final name = value['name'];
    final line = value['line'];
    final task = value['words'] is String ? value['words'] as String : words;
    if (task == null) return null;
    if (value['at'] case final String at) {
      if (DateTime.tryParse(at) case final moment?) {
        return TodoSent(
          words: task,
          line: line is int && line >= 0 ? line : null,
          session: session is String ? session : null,
          name: name is String ? name : null,
          at: moment,
        );
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is TodoSent &&
      other.words == words &&
      other.line == line &&
      other.session == session &&
      other.name == name &&
      other.at == at;

  @override
  int get hashCode => Object.hash(words, line, session, name, at);

  @override
  String toString() => 'TodoSent($words @$line, $session, $name, $at)';
}

/// The marks of one task file's tasks taken to a session
/// (`WindowLayout.todoSent`), and the text of the file their lines are lines
/// of: a change made while no view of the file is open is followed from it
/// when one opens.
@immutable
final class TodoMarks {
  const TodoMarks({this.text, this.marks = const []});

  /// The text of the file [marks] were last placed in, or null for marks
  /// read from a build that kept none.
  final String? text;

  final List<TodoSent> marks;

  Map<String, Object?> toJson() => {
    'text': ?text,
    'marks': [for (final mark in marks) mark.toJson()],
  };

  /// One a build wrote, or null for what it did not or one with no mark.
  static TodoMarks? fromJson(Object? value) {
    if (value is! Map || value['marks'] is! List) return null;
    final text = value['text'];
    final marks = [
      for (final mark in value['marks'] as List) ?TodoSent.fromJson(mark),
    ];
    if (marks.isEmpty) return null;
    return TodoMarks(
      text: text is String ? text : null,
      marks: List.unmodifiable(marks),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TodoMarks &&
      other.text == text &&
      listEquals(other.marks, marks);

  @override
  int get hashCode => Object.hash(text, Object.hashAll(marks));

  @override
  String toString() => 'TodoMarks($marks)';
}
