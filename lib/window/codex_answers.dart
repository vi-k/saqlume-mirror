import 'dart:async';

import '../console/conversation_prompt.dart' show wordsBackToPrompt;
import '../console/shell_terminal.dart';
import '../core/model/agent_session.dart';
import '../core/model/codex_question.dart';

/// Sends the owner's [answers] to [question], which codex asked in
/// [terminal] while it works on, as the message codex takes them by
/// ([CodexQuestion.replyTo]): pasted into its composer and sent, as a prompt
/// of the Conversation is. True once the Return was pressed.
///
/// Null where they did not go: codex's console has something else in the
/// composer's place, a question raised there or an approval, or a line of
/// the owner's, which would go with them. Nothing is typed then, and the
/// card keeps what was marked.
///
/// False where codex asks [question] no more, as [now], its row, says: the
/// turn ended while the answers were held, or they were given in the
/// console. The answers go into the Conversation's own field, each under its
/// question, for the owner to send or not: sent by itself, they would start
/// a turn. Asked again as the Return is due, the answers in codex's composer
/// by then: they are wiped off it ([ShellTerminal.sendTask]). The field is
/// the one of the conversation it was asked in, [draft] (`promptDraftKey`):
/// the terminal may show another by then.
Future<bool?> answerCodexQuestion(
  ShellTerminal terminal,
  AgentSession? Function() now,
  CodexQuestion question,
  List<String?> answers, {
  required String draft,
}) async {
  if (answers.every((answer) => answer == null)) return null;
  bool stands() => now()?.codexQuestions.contains(question) ?? true;
  bool? notSent() {
    if (stands()) return null;
    wordsBackToPrompt(draft, question.wordsOf(answers));
    return false;
  }

  if (!stands()) return notSent();
  final screen = terminal.shell.terminal;
  if (terminal.taskWaits || showsCodexDraft(screen)) return null;
  final went = Completer<bool?>();
  if (!terminal.sendTask(
    question.replyTo(answers),
    stands: stands,
    onSent: () => went.complete(true),
    onDropped: () => went.complete(notSent()),
  )) {
    return null;
  }
  return went.future;
}

/// The owner took back the [answers] held, with no card left to have them
/// again: into the Conversation's field, as [answerCodexQuestion] puts them,
/// where codex asks [question] no more, as [now], its row, says. False
/// where some of it stands: its card, shown again, has them from its draft.
bool codexAnswersBack(
  AgentSession? now,
  CodexQuestion question,
  List<String?> answers, {
  required String draft,
}) {
  if (now == null ||
      now.codexQuestions.any((each) => each.draftKey == question.draftKey)) {
    return false;
  }
  wordsBackToPrompt(draft, question.wordsOf(answers));
  return true;
}
