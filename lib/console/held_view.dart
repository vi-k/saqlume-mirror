/// How the tasks a session holds are drawn at the top of its Conversation
/// (`TrackerBoard`, task 237), and an epic's on its tab and on the page of its
/// project: [full], each task's stages as pills under its title, the epic's
/// under its band; [compact], a task in one line, the stages as cells after
/// its title, the epic in its band alone; [line], a task's number and its
/// stage now, one task after another in a line that wraps. One button goes
/// round those of the place it stands in ([after]).
///
/// The line is a Conversation's alone ([ofSession]): «режим "В строку" больше
/// не нужен - убери его везде» (the owner, 2026-12-26, task 539), then «в
/// Беседе нужно вернуть режим "В строку". только в Беседе» (2026-12-29, task
/// 608). What the owner turned to nothing stands in [compact], but for a
/// Conversation's tasks of no epic (the centre says so).
enum HeldView {
  full,
  compact,
  line;

  /// The views of the tab «In progress» of a project's page and of an epic's
  /// tab.
  static const ofProject = [full, compact];

  /// The views of the top of a session's Conversation.
  static const ofSession = values;

  /// The view the button goes to from this one, round [views].
  HeldView after(List<HeldView> views) =>
      views[(views.indexOf(this) + 1) % views.length];

  /// The view of a project's page a file of the window's layout names;
  /// [compact], which is not written, for none and for a word that is none of
  /// [ofProject], «line» of the builds before task 539 among them.
  static HeldView of(Object? name) =>
      ofProject.asNameMap()[name] ?? HeldView.compact;
}
