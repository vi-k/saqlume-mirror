import 'package:flutter/foundation.dart';

/// The picker a Claude Code session waits on while Saqlume's picker guard
/// holds it (`PickerDesk` in the native core): shown at the foot of the
/// session's conversation and answered from there. The owner's word of
/// 2026-12-02, «можем мы ловить вопросы пикера с вариантами ответов
/// и показывать сами в Беседе?», then «заведи задачу: показ и ответ пикера
/// в беседе». See `docs/records/2026-12-02-picker-in-conversation-design.md`.
@immutable
final class PendingPicker {
  const PendingPicker({
    required this.id,
    required this.sessionId,
    required this.since,
    required this.questions,
  });

  /// What the window's answer names: a later picker of the same session
  /// is not answered by it.
  final String id;

  /// The session that asked, as its agent names it: what the answer is
  /// addressed to.
  final String sessionId;

  /// When the session asked.
  final DateTime since;

  final List<PickerQuestion> questions;

  /// The picker the helper sent, or nothing when it is not whole.
  static PendingPicker? fromJson(Object? json) {
    if (json
        case {
          'id': final String id,
          'session_id': final String sessionId,
          'since': final String since,
          'questions': final List<Object?> questions,
        }
        when id.isNotEmpty && sessionId.isNotEmpty && questions.isNotEmpty) {
      final at = DateTime.tryParse(since);
      final read = [
        for (final question in questions) PickerQuestion.fromJson(question),
      ];
      if (at == null || read.contains(null)) return null;
      return PendingPicker(
        id: id,
        sessionId: sessionId,
        since: at,
        questions: [for (final question in read) question!],
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is PendingPicker &&
      other.id == id &&
      other.sessionId == sessionId &&
      other.since == since &&
      listEquals(other.questions, questions);

  @override
  int get hashCode =>
      Object.hash(id, sessionId, since, Object.hashAll(questions));

  @override
  String toString() => 'PendingPicker($id, ${questions.length})';
}

/// One question of a picker: its short name, its text, its options, and
/// whether more than one of them may be picked.
@immutable
final class PickerQuestion {
  const PickerQuestion({
    required this.question,
    this.header,
    required this.options,
    this.multiSelect = false,
  });

  /// The question whole, its lines as the agent broke them.
  final String question;

  /// The chip over it in the picker; nothing when the agent gave none.
  final String? header;

  final List<PickerOption> options;

  /// Whether more than one option may be picked: the answer then names them
  /// joined by ", ", as the picker itself answers.
  final bool multiSelect;

  /// The longest of the owner's own words, in characters: the helper's
  /// `PickerQuestion.longestText`. The helper takes them after every option
  /// of a question of several choices (`PickerQuestion.longestAnswer`).
  static const longestAnswer = 2000;

  /// The questions of [json], or none when any of them is not whole.
  static List<PickerQuestion> listFromJson(Object? json) {
    if (json is! List<Object?>) return const [];
    final read = [for (final question in json) fromJson(question)];
    if (read.contains(null)) return const [];
    return [for (final question in read) question!];
  }

  static PickerQuestion? fromJson(Object? json) {
    if (json
        case {
          'question': final String question,
          'options': final List<Object?> options,
        }
        when question.isNotEmpty) {
      final read = [
        for (final option in options) PickerOption.fromJson(option),
      ];
      if (read.contains(null)) return null;
      return PickerQuestion(
        question: question,
        header: switch (json['header']) {
          final String header when header.isNotEmpty => header,
          _ => null,
        },
        options: [for (final option in read) option!],
        multiSelect: json['multi_select'] == true,
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is PickerQuestion &&
      other.question == question &&
      other.header == header &&
      listEquals(other.options, options) &&
      other.multiSelect == multiSelect;

  @override
  int get hashCode =>
      Object.hash(question, header, Object.hashAll(options), multiSelect);
}

/// An option of a [PickerQuestion]: what the answer says when it is picked,
/// and what the picker writes under it.
@immutable
final class PickerOption {
  const PickerOption({required this.label, this.description});

  final String label;
  final String? description;

  static PickerOption? fromJson(Object? json) => switch (json) {
    {'label': final String label} when label.isNotEmpty => PickerOption(
      label: label,
      description: switch (json['description']) {
        final String description when description.isNotEmpty => description,
        _ => null,
      },
    ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is PickerOption &&
      other.label == label &&
      other.description == description;

  @override
  int get hashCode => Object.hash(label, description);
}
