import 'package:flutter/foundation.dart';

import 'picker_questions.dart';

/// Which conversation of a session's own history its row is, and how long
/// it is now: the window asks for it by [key] (`describe_conversation`) and
/// asks again when [length] or [dropped] changes. See
/// `docs/records/2026-11-12-conversation-history-design.md`.
@immutable
final class ConversationMark {
  const ConversationMark({
    required this.key,
    required this.length,
    this.dropped = 0,
  });

  final String key;
  final int length;

  /// How many of its oldest entries went past the most the helper keeps: a
  /// conversation kept at its most is as long after one more entry.
  final int dropped;

  /// The mark the helper sent, or nothing when it is not whole.
  static ConversationMark? fromJson(Object? json) => switch (json) {
    {'key': final String key, 'length': final int length} when key.isNotEmpty =>
      ConversationMark(
        key: key,
        length: length,
        dropped: switch (json['dropped']) {
          final int dropped => dropped,
          _ => 0,
        },
      ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is ConversationMark &&
      other.key == key &&
      other.length == length &&
      other.dropped == dropped;

  @override
  int get hashCode => Object.hash(key, length, dropped);

  @override
  String toString() => 'ConversationMark($key, $length, $dropped)';
}

/// What one entry of a conversation is: the owner's message, the agent's
/// answer at the end of its turn, the picker's [question] with its ways
/// right before the owner's answer to it, «сейчас в беседе мы показываем
/// только ответы. нужен вопрос» (the owner's task 75, 2026-12-03), or what
/// the session says of its work (`set_summary`): its [task] and what it does
/// [now], «Задача» and «Сейчас» (the owner, 2026-11-12), and the ways to go
/// on it gave, a line each, after the answer that ends its turn
/// ([suggestions]): «добавь подсказки в историю» (the owner, 2026-11-26).
/// And the error an API failure ended a turn on, as Claude Code wrote it
/// ([failure]): its words, not the session's, «мне было бы интересно
/// увидеть саму ошибку в Беседе» (the owner's task 130, 2026-12-06).
/// And the question of permission the session waits on now ([permission]),
/// the window's own entry from its row (`AgentSession.permissionAsk`), at
/// the end of the page while it stands: the helper's book never holds it,
/// for it goes with the answer (the owner's task 195). And under it, while
/// Saqlume's guard holds the question, the answers the window may give
/// ([permissionAnswers]), the window's own too: «список с ответом из
/// Беседы, как у пикера» (the owner on the trial of task 195, 2026-12-09).
/// And in place of the answer to a picker's question the owner sent no
/// answer to ([unanswered]), the window's own as well, of the helper's
/// entries ([pickerAnswersInPlace]): «сейчас в ленте во втором вопросе
/// непонятно, что я не ответил. ответа нет, но это не сразу видно. нужно
/// что-то явно написать» (the owner's task 209, 2026-12-10).
enum ConversationEntryKind {
  prompt,
  answer,

  /// A text of the agent's written before a tool call of its turn shown
  /// as an answer, whole and with its time: the one right before the
  /// turn's last text when it is the longer of the two
  /// ([turnTextsInPlace]). «давай показывать весь текст хода» (the owner's
  /// task 340, 2026-12-14). The helper wrote it by length for a day; the
  /// page decides it again.
  interim,

  /// A text of the agent's written before a tool call of its turn, «Читаю…»:
  /// quiet as the ways spent, «Тише, серым, как отработанные подсказки»
  /// (the owner's answer on task 340), with its time, «время у серых
  /// ставь» (the owner on the trial of task 340).
  aside,

  /// What the agent sent the owner on purpose while its turn went on: a
  /// message of codex's, or a question of its with the ways under it, a
  /// list, answered in words as any prompt is. Shown as an answer is, and
  /// no end of the turn (task 400).
  message,
  question,
  task,
  now,
  suggestions,
  failure,

  /// A turn Claude Code cut itself, where it was cut: the helper keeps
  /// who cut it as the row's kind (`interrupt.permission_denied`,
  /// `interrupt.other`, [turnCutByPermission]), and the page says it in
  /// the window's language as an error that ended the turn, red, with the
  /// window's ways under it ([turnCutsInPlace]). «в истории Беседы на
  /// месте обрыва остаётся запись с причиной» (task 344).
  cut,
  permission,
  permissionAnswers,

  /// A tracker decision shown only until delivery. It does not spend
  /// suggestions addressed to the owner by the agent.
  decision,
  unanswered;

  /// Whether an entry of this kind says what ended a turn that went wrong,
  /// red: an API error's words, or a cut by Claude Code itself (task 344).
  bool get brokeATurn => this == failure || this == cut;

  /// Whether the window makes entries of this kind itself, from the row or
  /// of the helper's entries: the helper's book never holds them.
  bool get isWindows =>
      this == permission ||
      this == permissionAnswers ||
      this == decision ||
      this == unanswered;
}

/// Which of a conversation's entries History shows: «добавить в Историю
/// фильтрацию: вся переписка / только сводка сессии / только задачи
/// сессии», and «промпты четвёртым фильтром» (the owner, 2026-11-16). Then
/// «убери фильтр "Задачи", а Сводку переименуй в "Задачи". перед "Всё"
/// добавь "Сводка" - теперь это будет режим показа только сводки без
/// истории. любой другой фильтр включает в себя сводку» (2026-11-27).
/// «Сводка» left the filters for a height of History's drawer of its own
/// by «из фильтров убери кнопку сводки» (the owner, 2026-11-28), and went
/// with the drawer (2026-12-04).
enum HistoryFilter {
  /// Every entry: the whole conversation.
  all,

  /// What the session says of its work, its tasks and its steps
  /// (`set_summary`): «Задачи». Where «Сводка» was before 2026-11-27, as
  /// the tasks alone were.
  tasks,

  /// The owner's prompts, and a picker's questions the answers to which
  /// they are: «нужно вопросы перенести и в фильтр промптов. без вопросов
  /// ответы непонятны» (the owner's task 75, 2026-12-03), with the word
  /// that one was sent with no answer. And the question of permission he
  /// is asked now with the answers to it (the owner's task 195).
  prompts;

  /// Whether an entry of [kind] is shown.
  bool shows(ConversationEntryKind kind) => switch (this) {
    all => true,
    tasks =>
      kind == ConversationEntryKind.task || kind == ConversationEntryKind.now,
    prompts =>
      kind == ConversationEntryKind.prompt ||
          kind == ConversationEntryKind.question ||
          kind.isWindows,
  };

  /// The filter written as [name]; [all] for anything else, «Сводка» of
  /// a build before 2026-11-28 too.
  static HistoryFilter fromName(Object? name) =>
      values.where((filter) => filter.name == name).firstOrNull ?? all;
}

/// The texts of each turn as the page shows them, «последний всегда белый.
/// если перед ним ответ больше его по длине, то тоже белый» (the owner on
/// the trial of task 340, 2026-12-14): the turn's last text, its answer,
/// white; the text the agent wrote right before it, before a tool call,
/// white too ([ConversationEntryKind.interim]) when it is longer; every
/// other text of the turn quiet ([ConversationEntryKind.aside]). A text
/// right before an answer that says the same is the answer said once: the
/// turn ended right after it, before a call, and the helper wrote it as
/// both. A turn still at work has no answer yet: all its texts quiet. A
/// [ConversationEntryKind.message] sent mid-turn is white by itself, and
/// the text before it is not the one right before the answer.
///
/// [entries] itself when nothing changes.
List<ConversationEntry> turnTextsInPlace(List<ConversationEntry> entries) {
  bool text(ConversationEntryKind kind) =>
      kind == ConversationEntryKind.aside ||
      kind == ConversationEntryKind.interim;
  bool bound(ConversationEntryKind kind) =>
      kind == ConversationEntryKind.prompt ||
      kind == ConversationEntryKind.answer ||
      kind == ConversationEntryKind.message ||
      kind == ConversationEntryKind.decision ||
      kind == ConversationEntryKind.question ||
      kind == ConversationEntryKind.failure ||
      kind == ConversationEntryKind.cut;
  final white = <int>{};
  final said = <int>{};
  for (final (index, entry) in entries.indexed) {
    if (entry.kind != ConversationEntryKind.answer) continue;
    for (var before = index - 1; before >= 0; before--) {
      final kind = entries[before].kind;
      if (bound(kind)) break;
      if (!text(kind)) continue;
      final words = entries[before].text.trim();
      final answer = entry.text.trim();
      if (words == answer) {
        said.add(before);
      } else if (words.length > answer.length) {
        white.add(before);
      }
      break;
    }
  }
  List<ConversationEntry>? placed;
  for (final (index, entry) in entries.indexed) {
    final ConversationEntryKind? kind = said.contains(index)
        ? null
        : white.contains(index)
        ? ConversationEntryKind.interim
        : text(entry.kind)
        ? ConversationEntryKind.aside
        : entry.kind;
    if (kind == entry.kind && placed == null) continue;
    placed ??= [...entries.take(index)];
    if (kind == null) continue;
    placed.add(
      kind == entry.kind
          ? entry
          : ConversationEntry(
              kind: kind,
              text: entry.text,
              at: entry.at,
              place: entry.place,
            ),
    );
  }
  return placed == null ? entries : List.unmodifiable(placed);
}

/// One message of a session's conversation, as its hook gave it.
@immutable
final class ConversationEntry {
  const ConversationEntry({
    required this.kind,
    required this.text,
    required this.at,
    this.pictures = const [],
    this.place,
  });

  final ConversationEntryKind kind;
  final String text;
  final DateTime at;

  /// The pictures sent with a prompt, the whole paths of the helper's copies
  /// in the order of their marks (task 405). Not part of what the entry is
  /// ([==]): they are put to it, and a prompt the helper put codex's
  /// pictures to after it was read is the same prompt (`SentPrompts`, the
  /// review of task 405, round 1, finding 6).
  final List<String> pictures;

  /// Its number in the whole conversation, those gone past the helper's
  /// most counted: what `said_of` of a session's changes names (task 453).
  /// Null for one the window made, and from a helper too old to say. No part
  /// of what the entry is, as [pictures].
  final int? place;

  /// This entry with [pictures].
  ConversationEntry withPictures(List<String> pictures) => ConversationEntry(
    kind: kind,
    text: text,
    at: at,
    pictures: pictures,
    place: place,
  );

  /// This entry at [place].
  ConversationEntry placed(int place) => ConversationEntry(
    kind: kind,
    text: text,
    at: at,
    pictures: pictures,
    place: place,
  );

  /// Whether this is a prompt that is not the owner's message to the
  /// session, which the helper keeps out of the summary: its prompts are
  /// the owner's alone, and such a prompt clears neither its answers nor its
  /// suggestions. Nor does it stand in the header over the Conversation's
  /// page. «промпты окна и не надо писать в сводку» (the owner,
  /// 2026-12-16). Two kinds:
  ///
  /// - a line the window typed into the session's console, a note of what
  ///   the owner did in the tracker or with a phone, `Saqlume: …`
  ///   (`trackerToldMark`), bare or as an event of the tracker's stages,
  ///   `[event 3-1] Saqlume: …`, read as the helper reads it, trimmed
  ///   (`LiveHelperDaemon.isWindowsLine`);
  /// - a command the owner ran in the agent's console, `!pwd`, which the
  ///   helper reads from the agent's own file (`takeOwnerCommands`): no
  ///   hook brings it.
  ///
  /// A picker's answer is the owner's message whatever its words: the page
  /// tells it by its place (`ConversationSections`).
  bool get notInTheHeader =>
      kind == ConversationEntryKind.prompt &&
      (text.startsWith('!') || isWindowsLine(text));

  /// Whether [text], a prompt, is a line the window typed.
  static bool isWindowsLine(String text) => _windowsLine.hasMatch(text.trim());

  /// The packet of the owner's comments on what the session changed this
  /// prompt is, which the window typed into its console (task 453): how many
  /// there are, the name the helper keeps those changes under, and the
  /// packet's number. Null for any other entry.
  ({int count, String record, int number})? get commentsPacket {
    if (kind != ConversationEntryKind.prompt) return null;
    final found = _commentsPacket.firstMatch(text.trimLeft());
    if (found == null) return null;
    return (
      count: int.parse(found[1]!),
      record: found[2]!,
      number: int.parse(found[3]!),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ConversationEntry &&
      other.kind == kind &&
      other.text == text &&
      other.at == at;

  @override
  int get hashCode => Object.hash(kind, text, at);

  @override
  String toString() => 'ConversationEntry(${kind.name}, $text, $at)';
}

/// The entries of the helper's answer to `describe_conversation`, in order;
/// one of a kind this build cannot name, the window's own
/// ([ConversationEntryKind.isWindows]), or not whole, is left out. A
/// prompt's text pasted in it stands without the marks Claude Code puts
/// round it ([unmarkPasted]).
List<ConversationEntry> conversationEntriesFromJson(
  Map<String, Object?> json,
) => conversationEntriesInPlace(json).nonNulls.toList();

/// The entries of the helper's answer as [conversationEntriesFromJson]
/// reads them, each in its place: null for one left out. A reader going
/// on from where the helper's last page stopped counts these places, not
/// the entries it knows: counting those, a window older than a kind of
/// entry asked again for what it had and showed it twice (the codex review
/// of task 130, 2026-12-06).
List<ConversationEntry?> conversationEntriesInPlace(
  Map<String, Object?> json,
) => [
  if (json['entries'] case final List entries)
    for (final entry in entries)
      switch (entry) {
        {
          'kind': final String kind,
          'text': final String text,
          'at': final String at,
        } =>
          switch ((
            ConversationEntryKind.values.asNameMap()[kind],
            DateTime.tryParse(at),
          )) {
            (final kind?, final at?) when !kind.isWindows => ConversationEntry(
              kind: kind,
              text: kind == ConversationEntryKind.prompt
                  ? unmarkPasted(text)
                  : text,
              at: at,
              pictures: kind == ConversationEntryKind.prompt
                  ? _picturePaths(entry['pictures'])
                  : const [],
            ),
            _ => null,
          },
        _ => null,
      },
];

/// The entries of pictures of the helper's answer, each in its place as
/// [conversationEntriesInPlace] counts them, null for any other: the place
/// of the prompt they are put to in the whole conversation (`of`) and their
/// paths. Codex gives its pictures in its own file alone, which the helper
/// reads after the prompt (task 405); [conversationEntriesInPlace] leaves
/// such an entry out, and the reader of the conversation puts the pictures
/// to their prompt (`ConversationReader`).
List<({int of, List<String> pictures})?> conversationPicturesInPlace(
  Map<String, Object?> json,
) => [
  if (json['entries'] case final List entries)
    for (final entry in entries)
      switch (entry) {
        {'kind': 'pictures', 'of': final num of}
            when of >= 0 && of == of.roundToDouble() =>
          switch (_picturePaths(entry['pictures'])) {
            final pictures when pictures.isNotEmpty => (
              of: of.toInt(),
              pictures: pictures,
            ),
            _ => null,
          },
        _ => null,
      },
];

/// The whole paths of the pictures of an entry's field: strings that are
/// absolute paths, the rest left out.
List<String> _picturePaths(Object? field) => switch (field) {
  final List paths => List.unmodifiable([
    for (final path in paths)
      if (path case final String path when path.startsWith('/')) path,
  ]),
  _ => const [],
};

/// [entries] with each answer to a picker under its question: «а если
/// написать ответы на своих местах? т.е. сразу после вопроса.
/// соответственно, без "Следующее →"» (the owner's task 75, 2026-12-03).
///
/// The helper keeps a picker's questions, a paragraph each, right before
/// the owner's answer to them, one prompt naming each question
/// ([pickerAnswers]). Here they part: each question its own entry, and
/// under it the way picked for it, a prompt of the same moment, with no
/// name before it. A question is named as the helper names it: its short
/// name in bold over it, or the question itself. When an answer finds no
/// question of that name left, two questions of one name are not each
/// answered, or the answer was cut so that a question lost its answer, the
/// pair stays as the helper keeps it. Done for the page alone: where an
/// entry stands in the helper's conversation counts the entries as it
/// keeps them.
///
/// A question the answer names none for, sent unanswered, has in place of
/// its answer the window's [ConversationEntryKind.unanswered]: «нужно
/// что-то явно написать» (the owner's task 209, 2026-12-10). So has each
/// of the questions the helper keeps with no prompt of their moment after
/// them: the picker was sent with none answered (`answers` empty, «The user
/// did not answer the questions.»). The helper keeps a picker's questions
/// only once it is sent: one still asked is the card's under the page, and
/// one taken back with Esc stands nowhere.
///
/// [entries] itself when there is nothing to place.
List<ConversationEntry> pickerAnswersInPlace(List<ConversationEntry> entries) {
  List<ConversationEntry>? placed;
  for (var index = 0; index < entries.length; index++) {
    final entry = entries[index];
    final next = index + 1 < entries.length ? entries[index + 1] : null;
    final List<ConversationEntry>? parts;
    var taken = 1;
    if (entry.kind != ConversationEntryKind.question) {
      parts = null;
    } else if (next != null &&
        next.kind == ConversationEntryKind.prompt &&
        next.at == entry.at) {
      parts = _answeredInPlace(entry, next);
      taken = 2;
    } else {
      parts = _questionsInPlace(entry, const []);
    }
    if (parts == null) {
      placed?.add(entry);
      continue;
    }
    (placed ??= [...entries.take(index)]).addAll(parts);
    index += taken - 1;
  }
  return placed == null ? entries : List.unmodifiable(placed);
}

/// The questions of [asked] each with its answer of [picked] under it;
/// null when [picked] is no answer to [asked].
List<ConversationEntry>? _answeredInPlace(
  ConversationEntry asked,
  ConversationEntry picked,
) {
  final answers = pickerAnswers(picked.text);
  if (answers == null) return null;
  final questions = _questionsOf(asked);
  final names = [
    for (final question in questions)
      switch (_named.firstMatch(question)) {
        final named? => named.group(1)!,
        null => question.split('\n').first,
      },
  ];
  // Two questions of one name, not each answered: whose answer is whose,
  // nobody knows.
  for (final name in names.toSet()) {
    if (names.where((each) => each == name).length > 1 &&
        answers.where((each) => each.name == name).length !=
            names.where((each) => each == name).length) {
      return null;
    }
  }
  final answerOf = List<String?>.filled(questions.length, null);
  for (final (:name, :answer) in answers) {
    final at = names.indexed
        .where((each) => each.$2 == name && answerOf[each.$1] == null)
        .firstOrNull
        ?.$1;
    if (at == null) return null;
    answerOf[at] = answer;
  }
  // Cut in an answer, the helper's ellipsis in place of the rest: the
  // questions after it lost theirs, and would stand as if left unanswered.
  if (answerOf.contains(null) && answers.last.answer.endsWith('…')) {
    return null;
  }
  return _questionsInPlace(asked, answerOf);
}

/// The questions of [asked], each its own entry, and under each its answer
/// of [answers], in their order, a prompt of the same moment; under one
/// [answers] has none for, the window's [ConversationEntryKind.unanswered].
List<ConversationEntry> _questionsInPlace(
  ConversationEntry asked,
  List<String?> answers,
) => [
  for (final (index, question) in _questionsOf(asked).indexed) ...[
    ConversationEntry(kind: asked.kind, text: question, at: asked.at),
    switch (answers.elementAtOrNull(index)) {
      final answer? => ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: answer,
        at: asked.at,
      ),
      null => ConversationEntry(
        kind: ConversationEntryKind.unanswered,
        text: '',
        at: asked.at,
      ),
    },
  ],
];

/// The questions of a picker's [asked], a paragraph each, as the helper
/// writes them.
List<String> _questionsOf(ConversationEntry asked) => asked.text.split('\n\n');

/// A question's short name in bold, on its first line.
final _named = RegExp(r'^\*\*(.+)\*\*(?:\n|$)');

/// [prompt] without the marks Claude Code puts round a text pasted into it,
/// `<pasted_content id="…">` on a line before it and `</pasted_content
/// id="…">` on one after: the text alone, as it was pasted. «после
/// вставки в промпт в истории появляется <\pasted_content id="8897">»
/// (the owner, 2026-11-26).
String unmarkPasted(String prompt) {
  if (!prompt.contains('pasted_content')) return prompt;
  return prompt.replaceAll(_pastedStart, '').replaceAll(_pastedEnd, '').trim();
}

/// How `SessionCommentDesk.text` of the helper begins.
final _commentsPacket = RegExp(
  r'^Saqlume: the owner sent ([0-9]{1,6}) comments? on your changes '
  r'([A-Za-z0-9]+), packet ([0-9]{1,9})\.',
);

/// How a line the window typed starts ([ConversationEntry.notInTheHeader]):
/// the helper's `windowsMark` and `windowsEventMark`.
final _windowsLine = RegExp(r'^(?:\[event [0-9]+-[0-9]+\] )?Saqlume: ');

final _pastedStart = RegExp(r'<pasted_content(?: id="[^"\n]*")?>[ \t]*\n?');
final _pastedEnd = RegExp(r'\n?[ \t]*</pasted_content(?: id="[^"\n]*")?>');
