/// How the tasks a session holds are drawn at the top of its Conversation
/// (`TrackerBoard`, task 237), and an epic's on its tab and on the page of its
/// project: [full], each task's stages as pills under its title, the epic's
/// under its band; [compact], a task in one line, the stages as cells after
/// its title, the epic in its band alone, a release's stages as cells on its
/// band (task 659); [line], a task's number and its
/// stage now, one task after another in a line that wraps. The tabs of the
/// views turn it (`HeldViewTabs`), in this order.
///
/// Every place has all three: the line was a Conversation's alone from task
/// 539 to task 619, «Добавь "В строку" на страницу "В работе"» (the owner,
/// 2026-12-29).
enum HeldView { full, compact, line }

/// The places the tasks are drawn in by [HeldView], each with a setting of
/// the view it starts with, for as long as the owner chose none there: «Добавь
/// настройки для изменения, какой режим включается по умолчанию отдельно для
/// каждого использования из трёх» (2026-12-29, task 619). A Conversation has
/// two: «две настройки для Беседы: отдельно для задачи, отдельно для эпика»
/// (2026-12-29).
enum HeldPlace {
  /// The top of a session's Conversation with no epic nor release on it.
  conversationTasks('tracker.view_in_conversation_tasks', HeldView.full),

  /// The top of a session's Conversation with an epic or a release on it.
  conversationEpic('tracker.view_in_conversation_epic', HeldView.compact),

  /// The tab «In progress» of a project's page.
  inProgress('tracker.view_in_progress', HeldView.compact),

  /// The tab «Tasks» of an epic's page.
  epic('tracker.view_in_epic', HeldView.compact);

  const HeldPlace(this.key, this.byDefault);

  /// The setting's key.
  final String key;

  /// The view with the setting not turned.
  final HeldView byDefault;
}
