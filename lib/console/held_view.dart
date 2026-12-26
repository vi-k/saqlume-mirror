/// How the tasks a session holds are drawn at the top of its Conversation
/// (`TrackerBoard`, task 237), and an epic's on its tab and on the page of its
/// project: [full], each task's stages as pills under its title, the epic's
/// under its band; [compact], a task in one line, the stages as cells after
/// its title, the epic in its band alone. One button turns one into the
/// other. What the owner turned to nothing stands in [compact], but for a
/// Conversation's tasks of no epic (the centre says so), and a third
/// view, a task in a few letters of one wrapping line, is gone: «режим
/// "В строку" больше не нужен - убери его везде. по умолчанию режим
/// "Компактно"» (the owner, 2026-12-26, task 539).
enum HeldView {
  full,
  compact;

  /// The view the button goes to from this one.
  HeldView get next => values[(index + 1) % values.length];

  /// The view a file of the window's layout names; [compact], which is not
  /// written, for none and for a word this build does not know, «line» of
  /// the builds before task 539 among them.
  static HeldView of(Object? name) =>
      values.asNameMap()[name] ?? HeldView.compact;
}
