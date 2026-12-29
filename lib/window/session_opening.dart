import '../console/console_conductor.dart';
import '../console/shell_terminal.dart';
import '../core/model/agent_session.dart';
import 'centre.dart' show codexThreadOn, consoleRow;
import 'window_controller.dart';

/// Which tab a session the owner never turned stands on beside what the
/// setting says (`sessions.open_on`, task 565).
///
/// A session just launched has no Conversation yet and may ask whether its
/// folder is trusted: it stands on its console, and goes on to its
/// Conversation once it is up, unless the owner typed into the console
/// meanwhile. Codex the owner started by hand in a terminal of the window
/// stays there.
final class SessionOpenings {
  SessionOpenings({required this.window, required this.note});

  final WindowController window;
  final void Function(String line) note;

  /// The launches whose session is up: decided once each.
  final _up = Expando<bool>();

  /// The terminals codex was launched into, till its session is up.
  final _launched = <ShellTerminal>{};

  /// The terminals codex runs in by the owner's hand.
  final _byHand = <String>{};

  /// [shown] is the key of the session the centre shows (`centreTabsKey`).
  void follow({
    required String? shown,
    required ConsoleConductor consoles,
    required List<AgentSession> rows,
  }) {
    final terminals = consoles.shellTerminals;
    // One codex window by another key, once its conversation has a name.
    final was = window.shownSession;
    window.showSession(
      shown,
      same: terminals.any(
        (terminal) =>
            was == 'terminal:${terminal.id}' &&
            shown == 'thread:${codexThreadOn(terminal, rows)}',
      ),
    );
    for (final console in consoles.consoles) {
      if (console.launch == null || _up[console] == true) continue;
      final job = console.job;
      if (job == null) continue;
      _settle(
        console,
        key: 'job:$job',
        shown: shown,
        up:
            consoleRow(console, rows)?.conversationId != null &&
            console.promptStands,
        typed: console.ownerTyped,
      );
    }
    _launched
      ..addAll(terminals.where((terminal) => terminal.launching != null))
      ..retainAll(terminals.where((terminal) => _up[terminal] != true));
    for (final terminal in _launched) {
      final thread = codexThreadOn(terminal, rows);
      _settle(
        terminal,
        key: thread == null ? 'terminal:${terminal.id}' : 'thread:$thread',
        shown: shown,
        // Codex names no conversation before its first turn, and takes what
        // is written in the Conversation without it.
        up:
            rows.any(terminal.holdsCodex) &&
            (terminal.launching?.named ?? true) &&
            !terminal.codexQuestion.value,
        typed: terminal.ownerTyped,
      );
    }
    final byHand = <String>{};
    for (final terminal in terminals) {
      if (terminal.forCodex || !rows.any(terminal.holdsCodex)) continue;
      byHand.add(terminal.id);
      if (_byHand.contains(terminal.id)) continue;
      final key = switch (codexThreadOn(terminal, rows)) {
        final thread? => 'thread:$thread',
        null => 'terminal:${terminal.id}',
      };
      // Whatever the setting says now: it may change while codex runs there.
      if (!window.hasTurned(key)) {
        window.setHistoryDrawerOf(
          key,
          window.historyDrawerOf(key).copyWith(full: false),
          turned: true,
        );
        note('$key: codex started by hand, stays on its terminal');
      }
    }
    _byHand
      ..clear()
      ..addAll(byHand);
  }

  void _settle(
    Object launch, {
    required String key,
    required String? shown,
    required bool up,
    required bool typed,
  }) {
    if (up) _up[launch] = true;
    if (key != shown || window.hasTurned(key)) return;
    if (!up) return window.holdConsole();
    if (!window.layout.opensOnConversation) return window.letOpen();
    if (typed) return note('$key: typed into, stays on its console');
    window.letOpen();
    note('$key: up, opens on its Conversation');
  }
}
