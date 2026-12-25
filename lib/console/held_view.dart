/// How the tasks a session holds are drawn at the top of its Conversation
/// (`HeldHeader`, task 237): [full], each task's stages as pills under its
/// title, the epic's under its band; [compact], a task in one line, the
/// stages as cells after its title, the epic in its band alone; [line], a task's number and
/// its stage now, all in one wrapping line with the tasks closed. One button
/// goes round them, 1 → 2 → 3 → 1: «три вида по кругу одной кнопкой» (the
/// owner, 2026-12-09). A session starts with [full]: «вид 1. с остальным
/// согласен» (the owner, 2026-12-09 22:03).
enum HeldView {
  full,
  compact,
  line;

  /// The view the button goes to from this one.
  HeldView get next => values[(index + 1) % values.length];
}
