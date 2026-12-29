import 'agent_session.dart';

/// Why «Make it Saqlume's» on a row is dead, as its tooltip says.
///
/// A session is Saqlume's in Saqlume's own terminal only: the owner's word of
/// 2026-10-20, «признак своей сессии - это наш терминал». The console shows a
/// background job of Claude Code, and a terminal of the window may run a
/// codex window. See
/// `docs/records/2026-10-20-own-means-our-terminal-design.md` and
/// `docs/records/2026-10-22-own-codex-session-design.md`.
enum OwnRefusal {
  /// A job that another terminal watches: closed there, it opens here.
  inAnotherTerminal,

  /// Claude Code not in the background: sent there, it opens here.
  notInBackground,

  /// A codex window in no terminal of the window: started or resumed in one,
  /// it can be.
  codexElsewhere,

  /// A session of another agent, which has no background job at all.
  notClaude,
}

/// Why the session cannot be made Saqlume's, or null when it can: a job of
/// Claude Code that no terminal shows, or that one of the app's consoles,
/// [consoleTerminals], shows; a codex window in one of the window's
/// terminals, [windowTerminals], and a codex thread gone on in the
/// background with no window, as a job of Claude Code with no terminal. A
/// terminal is another program's while the window has not said which are
/// its own: the press would hand the tools to a session the owner cannot see
/// here.
///
/// Even one in a console's own shell is refused: it lives in that terminal,
/// and the owner's word of 2026-10-20 has it foreign, «так может жить только
/// чужая сессия». Codex is to work as Claude Code does, as far as it can: the
/// owner's word of 2026-10-22, 18:55.
OwnRefusal? whyNotOwn(
  AgentSession session,
  Set<String>? consoleTerminals, {
  Set<String>? windowTerminals,
}) {
  if (session.vendor == AgentVendor.codex) {
    if (session.isThreadRow) return null;
    final tty = session.tty;
    return tty != null && (windowTerminals?.contains(tty) ?? false)
        ? null
        : OwnRefusal.codexElsewhere;
  }
  if (session.vendor != AgentVendor.claude) return OwnRefusal.notClaude;
  if (session.jobId == null) return OwnRefusal.notInBackground;
  final tty = session.reachableTty;
  if (tty != null && !(consoleTerminals?.contains(tty) ?? false)) {
    return OwnRefusal.inAnotherTerminal;
  }
  return null;
}

/// Whether a press on the row asks before it shows the session: a foreign
/// job of the owner's that no terminal shows can open only in the app's
/// console, and that makes it Saqlume's. The owner's word of 2026-10-20:
/// «давать ей наш терминал и этим самым делать своей можем только после
/// согласия пользователя». A live row the helper said nothing of opens as
/// before; an unloaded one asks, since only a helper too old to say whose it
/// is says nothing, and woken in the console it would come back foreign and
/// close it under the owner's hands.
///
/// A foreign codex thread no window shows asks too: it goes on in a terminal
/// of the window, which makes it Saqlume's. The owner's word of 2026-10-22,
/// 18:55, «работу с codex надо сделать ровно как работу с claude, насколько
/// это возможно».
///
/// [terminalGone] says the row's terminal is a console of the app's that
/// shows another job by now: while the helper is down the row keeps the last
/// snapshot's terminal, and a viewer that left gave it to the next console.
/// Such a row has no terminal to go to and asks as one with none does; see
/// [terminalGoneTo].
bool asksBeforeShowing(AgentSession session, {bool terminalGone = false}) =>
    session.own != true &&
    ((session.jobId != null &&
            hasNoConsole(session, terminalGone: terminalGone) &&
            (session.own == false || session.unloaded != null)) ||
        (session.isThreadRow && session.own == false));

/// Whether a press on the row opens the app's console on its job rather than
/// raising the terminal that watches it: a job of Saqlume's is shown by
/// Saqlume's terminal only, by the owner's word of 2026-10-20, «если мы её по
/// кнопке делаем своей, то открываем её только в нашем терминале».
bool opensInOwnConsole(AgentSession session, Set<String>? consoleTerminals) =>
    session.own == true &&
    session.jobId != null &&
    inForeignTerminal(session, consoleTerminals);

/// Whether the row is a window of codex: a process, not a conversation codex's
/// server keeps with no window. Its card deletes as a job's does — the window
/// closes, and codex deletes its conversation — and stops nothing: the
/// owner's word of 2026-10-26, «у сессий claude есть кнопки "выгрузить"
/// и "удалить", а у сессий codex - "остановить". хочется единообразия». It
/// has no unload: codex cannot unload a conversation at once, see
/// `docs/records/2026-10-26-codex-cannot-unload-report.md`.
bool isCodexWindow(AgentSession session) =>
    session.vendor == AgentVendor.codex &&
    !session.isThreadRow &&
    session.jobId == null &&
    session.unloaded == null &&
    session.viewer == null;

/// Whether the session is ended by stopping its processes. A job of Claude
/// Code is unloaded and deleted by Claude Code, a conversation of codex is
/// deleted by codex, in a window or without one, and one that is unloaded has
/// nothing to stop: see the owner's words by the buttons of «Agents».
bool stopsWithItsTree(AgentSession session) =>
    session.unloaded == null &&
    session.jobId == null &&
    !session.isThreadRow &&
    !isCodexWindow(session);

/// The same for codex: a window showing a conversation of Saqlume's in a
/// terminal none of the window's own runs on, [windowTerminals]. A press on
/// it continues the conversation in a terminal of the window, `codex resume`,
/// rather than raising that one, as [opensInOwnConsole] says of a job. The
/// owner's word of 2026-10-22, «работу с codex надо сделать ровно как работу
/// с claude, насколько это возможно».
bool resumesInOwnTerminal(AgentSession session, Set<String>? windowTerminals) =>
    session.own == true &&
    session.vendor == AgentVendor.codex &&
    session.threadId != null &&
    !session.isThreadRow &&
    inForeignTerminal(session, windowTerminals);

/// Whether a row stands for work of the owner's with no console to come back
/// to: no terminal holds it, and none holds a session that started it. One
/// Claude Code runs in the background, and one it unloaded, which has no
/// process at all. A press on such a row opens it in the app's own console.
/// The robot ghost by its name said so first, by the owner's word of
/// 2026-10-15, «надо добавить какое-то различие фоновым агентам и агентам
/// с консолью»; since his word of 2026-10-19, «убери призрака и у фоновых
/// тоже ... просто терминалы надо выделить», the rows told apart are the
/// other ones: see `isForeign` in `lib/panel/blocks/agents_block.dart`.
///
/// A session a program started is left out: it never had a console of its
/// own to miss, and the service section is full of them.
///
/// [terminalGone] counts a terminal gone to another job's console as none:
/// see [asksBeforeShowing].
bool hasNoConsole(AgentSession session, {bool terminalGone = false}) =>
    session.startedBy == AgentSessionOrigin.owner &&
    (terminalGone || session.reachableTty == null);

/// Whether the row's terminal is a console of the app's that shows another
/// job than the row's, as [showsAnotherJob] answers for a terminal and a job:
/// the `terminalGone` of [asksBeforeShowing]. Never for a row with no job or
/// no terminal.
bool terminalGoneTo(
  AgentSession session,
  bool Function(String tty, String job) showsAnotherJob,
) => switch ((session.reachableTty, session.jobId)) {
  (final tty?, final job?) => showsAnotherJob(tty, job),
  _ => false,
};

/// Whether a row's work runs in a terminal none of the app's consoles runs
/// on, [consoleTerminals]: another program's window, which the app can bring
/// forward and cannot show. Nothing is, before the window has said which
/// terminals are its own.
bool inForeignTerminal(AgentSession session, Set<String>? consoleTerminals) =>
    switch ((session.reachableTty, consoleTerminals)) {
      (final tty?, final own?) => !own.contains(tty),
      _ => false,
    };

/// Whether the unload and the bin of [session]'s card take a press only while
/// the centre shows it, task 395: a live session the window shows in its own
/// centre. The owner's word of 2026-12-16, «давай сделаем запрет на выгрузку
/// и удаление сессии, если она сейчас не в центре», came after a bin meant for
/// one row took the next one's session mid-turn.
///
/// Not an unloaded conversation, not a codex thread no window shows, not
/// a session in another program's terminal: those keep their bin, by the
/// owner's answers of 2026-12-16, «как сейчас». While the window has not said
/// its terminals ([consoleTerminals], [windowTerminals] null) a terminal
/// counts as the window's: a refusal for a moment beats a deletion.
///
/// A codex window counts by its own terminal only: a codex a program started
/// has none, and its parent's terminal ([AgentSession.ancestorTty]) is no way
/// into the centre for it.
bool endsFromCentreOnly(
  AgentSession session, {
  Set<String>? consoleTerminals,
  Set<String>? windowTerminals,
}) {
  if (session.unloaded != null || session.isThreadRow) return false;
  if (isCodexWindow(session)) {
    final tty = session.tty;
    return tty != null &&
        (windowTerminals == null || windowTerminals.contains(tty));
  }
  if (session.jobId == null) return false;
  return session.own == true || !inForeignTerminal(session, consoleTerminals);
}
