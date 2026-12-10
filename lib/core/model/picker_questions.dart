/// What opens the question of a picker answer in the owner's message the
/// helper makes of Claude Code's picker (`AskUserQuestion`): the file
/// separator, the helper's `SessionSummary.questionStart`. No message the
/// owner types holds it: the helper drops every control character of
/// theirs. «в истории и сводке в строке после пикера сделай вопрос со
/// стрелкой другим цветом» (the owner, 2026-11-13).
const pickerQuestionStart = '\u001C';

/// What closes it: the group separator, the helper's
/// `SessionSummary.questionEnd`.
const pickerQuestionEnd = '\u001D';

/// [marked] with each question of a picker answer named «question:» where
/// the helper names it «question →»: «в Промпте сводки ответ пикера записан
/// так: «краткий вопрос: ответ», пары разделены «; »» (the owner's task
/// 209, 2026-12-08). The helper and the book of summaries keep the arrow,
/// and [pickerAnswers] reads it there: only what the window shows changes,
/// the answers of before with it. An arrow in an answer, outside the
/// marks, stays.
String pickerColons(String marked) {
  if (!marked.contains(pickerQuestionEnd)) return marked;
  return marked.replaceAllMapped(
    _arrowedName,
    (match) => '${match[1]}:$pickerQuestionEnd',
  );
}

/// A question's name with the helper's arrow at its end, up to its close.
final _arrowedName = RegExp(
  '([^$pickerQuestionStart$pickerQuestionEnd]*) →$pickerQuestionEnd',
);

/// [marked] without the marks of its picker questions, and where each
/// question with its arrow stands in what is left, [start, end) in UTF-16
/// units.
///
/// The helper cuts a long message: from its start when it glues the
/// messages of a turn, from its end when it keeps one. A close with no
/// open before it, as the first mark, is a question whose start was cut,
/// and it reaches back to the text's start; an open never closed reaches
/// to its end.
({String text, List<({int start, int end})> questions}) unmarkQuestions(
  String marked,
) {
  if (!marked.contains(pickerQuestionStart) &&
      !marked.contains(pickerQuestionEnd)) {
    return (text: marked, questions: const []);
  }
  final text = StringBuffer();
  final questions = <({int start, int end})>[];
  int? open;
  var marksBefore = false;
  for (var i = 0; i < marked.length; i++) {
    final unit = marked[i];
    if (unit == pickerQuestionStart) {
      open ??= text.length;
      marksBefore = true;
    } else if (unit == pickerQuestionEnd) {
      final from = open ?? (marksBefore ? null : 0);
      if (from != null && text.length > from) {
        questions.add((start: from, end: text.length));
      }
      open = null;
      marksBefore = true;
    } else {
      text.write(unit);
    }
  }
  if (open != null && text.length > open) {
    questions.add((start: open, end: text.length));
  }
  return (text: '$text', questions: List.unmodifiable(questions));
}

/// A picker answer [unmarked] by [unmarkQuestions], each question after
/// the first on a line of its own: the «; » the helper glues them with
/// made [lineBreak], the questions moved with it. «в промптах из ответа
/// пикера пусть каждый вопрос/ответ будут на новой строке, но разбивать на
/// разные пузыри не надо» (the owner, 2026-11-23), and of History «в обычной
/// истории данные пикера как и в Истории 2 - несколько строк».
({String text, List<({int start, int end})> questions}) pickerLines(
  ({String text, List<({int start, int end})> questions}) unmarked, {
  String lineBreak = '\n',
}) {
  final (:text, :questions) = unmarked;
  if (questions.isEmpty) return unmarked;
  final page = StringBuffer();
  final moved = <({int start, int end})>[];
  var at = 0;
  for (final question in questions) {
    var before = text.substring(at, question.start);
    if (moved.isNotEmpty && before.endsWith('; ')) {
      before = '${before.substring(0, before.length - 2)}$lineBreak';
    }
    page.write(before);
    final start = page.length;
    page.write(text.substring(question.start, question.end));
    moved.add((start: start, end: page.length));
    at = question.end;
  }
  page.write(text.substring(at));
  return (text: '$page', questions: List.unmodifiable(moved));
}

/// The lines of a picker answer [picked] by [pickerLines], blank ones left
/// out, each trimmed, with the part of each question that stands in it:
/// for a header that draws the answer a line at a time and keeps its
/// questions bold, «жирный при переходе в шапку не должен пропадать»
/// (the owner, 2026-11-23).
List<({String text, List<({int start, int end})> questions})> pickerLineParts(
  ({String text, List<({int start, int end})> questions}) picked,
) {
  final parts = <({String text, List<({int start, int end})> questions})>[];
  var at = 0;
  for (final raw in picked.text.split('\n')) {
    final start = at + raw.length - raw.trimLeft().length;
    at += raw.length + 1;
    final text = raw.trim();
    if (text.isEmpty) continue;
    final end = start + text.length;
    parts.add((
      text: text,
      questions: [
        for (final question in picked.questions)
          if (question.start < end && question.end > start)
            (
              start: (question.start < start ? start : question.start) - start,
              end: (question.end > end ? end : question.end) - start,
            ),
      ],
    ));
  }
  return parts;
}

/// The answers of a picker answer [marked] as the helper makes it, in
/// order: each question's short name, as the helper names it, and the way
/// the owner picked for it, for each to stand under its question in the
/// conversation: «а если написать ответы на своих местах? т.е. сразу после
/// вопроса. соответственно, без "Следующее →"» (the owner's task 75,
/// 2026-12-03). Null when [marked] is not a whole one: no marks, or a mark
/// or a name's arrow cut away.
List<({String name, String answer})>? pickerAnswers(String marked) {
  final parts = marked.split(pickerQuestionStart);
  if (parts.length < 2 || parts.first.isNotEmpty) return null;
  final answers = <({String name, String answer})>[];
  for (final (index, part) in parts.indexed.skip(1)) {
    final closed = part.indexOf(pickerQuestionEnd);
    if (closed < 0 || part.indexOf(pickerQuestionEnd, closed + 1) >= 0) {
      return null;
    }
    final name = part.substring(0, closed);
    if (!name.endsWith(' →')) return null;
    var answer = part.substring(closed + 1);
    if (index < parts.length - 1) {
      if (!answer.endsWith('; ')) return null;
      answer = answer.substring(0, answer.length - 2);
    }
    answers.add((
      name: name.substring(0, name.length - 2),
      answer: answer.startsWith(' ') ? answer.substring(1) : answer,
    ));
  }
  return answers;
}
