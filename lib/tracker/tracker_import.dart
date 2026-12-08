import '../todo/todo_text.dart';
import 'tracker_model.dart';

/// What moving a to-do file's [text] into a tracker imports: each section
/// that has open tasks is an epic, an open task is a task of the epic of the
/// section it stands in, and its comment is the task's body. A task nested
/// under another follows it in the same epic. A title heading naming the
/// file is no epic, and tasks before the first heading are loose. Done tasks
/// stay behind.
TrackerImportTodo trackerImportFromTodo(String text) {
  final title = todoTitleHeading(text);
  final headings = [
    for (final heading in todoHeadings(text))
      if (heading.line != title?.line) heading,
  ];
  final loose = <TrackerImportTask>[];
  final grouped = <int, List<TrackerImportTask>>{};
  for (final item in todoItems(text)) {
    if (item.done || item.text.isEmpty) continue;
    final task = TrackerImportTask(
      title: item.text,
      body: item.note.isEmpty ? null : item.note,
    );
    final section = headings.where((heading) => heading.line < item.line);
    if (section.isEmpty) {
      loose.add(task);
    } else {
      grouped.putIfAbsent(section.last.line, () => []).add(task);
    }
  }
  return TrackerImportTodo(
    tasks: loose,
    epics: [
      for (final heading in headings)
        if (grouped[heading.line] case final tasks?)
          TrackerImportEpic(title: heading.text, tasks: tasks),
    ],
  );
}
