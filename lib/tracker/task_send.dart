/// Takes [task] to a session, saying whether it took it: a console takes
/// every task, a codex only with its composer on the screen. The row of a
/// task not taken wears no sign of a send (`TrackerRows.onSend`). With [send]
/// Enter follows; without it the task is only put into the prompt, after
/// what was put there before: a Command-click on the row's ▶. A task taken
/// may still never go — the owner went to the list of conversations or
/// answered a dialog before it was typed: [onDropped] says so then, once.
typedef TaskSend = bool Function(
  String task, {
  required bool send,
  void Function()? onDropped,
});
