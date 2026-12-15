import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';

/// Which file to keep a project's tasks in: each task file [found] in the
/// [project] with a Take button, and always Choose file…, Create… and Close.
/// Those of them in [movable] have Move to TODO.md beside Take.
///
/// [notice] stands above, when there is something to say about the file the
/// project had: that it is gone, not UTF-8, or written as todo.txt.
///
/// [compact] is the panel's: small print and buttons, no padding of its own,
/// and no scrolling, in a list that scrolls already.
class TodoOffer extends StatelessWidget {
  const TodoOffer({
    super.key,
    required this.found,
    required this.project,
    required this.onTake,
    required this.onChoose,
    required this.onCreate,
    required this.onDecline,
    this.onCancel,
    this.onTracker,
    this.movable = const {},
    this.onMove,
    this.notice,
    this.compact = false,
  });

  /// The absolute paths of the task files found, in the order to offer them;
  /// null while they are being looked for: the buttons stand, and neither
  /// the files nor «no file» do.
  final List<String>? found;

  /// The project's folder; the paths are shown relative to it.
  final String project;

  /// Takes one of [found].
  final ValueChanged<String> onTake;

  /// Choose file…: any file the owner picks.
  final VoidCallback onChoose;

  /// Create…: a new file the owner names.
  final VoidCallback onCreate;

  /// Close: the project needs no tasks.
  final VoidCallback onDecline;

  /// Cancel, in place of Close, while the owner changes the file the
  /// project has: back to it, as it was. «No tasks here» stays in the ⋯.
  /// What a person expects of the last button of «Change file…».
  final VoidCallback? onCancel;

  /// Start a tracker: the project keeps its tasks in a `.tracker` folder
  /// instead of a file. No button without it. With a file among [found] the
  /// button says «Move to a tracker», and what the host does with it moves
  /// that file's tasks over; with none, «Start a tracker».
  final VoidCallback? onTracker;

  /// Those of [found] that may be moved to the project's own `TODO.md`.
  final Set<String> movable;

  /// Move to TODO.md: one of [movable] becomes the project's `TODO.md`, its
  /// list items made tasks.
  final ValueChanged<String>? onMove;

  final String? notice;

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final text = Theme.of(context).textTheme;
    final style = compact ? text.bodySmall : text.bodyMedium;
    final button = compact
        ? TextButton.styleFrom(
            textStyle: text.bodySmall,
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: Size.zero,
          )
        : null;
    final notice = this.notice;
    final found = this.found;
    final offer = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (notice != null) Text(notice, style: style),
        if (found != null && found.isEmpty && notice == null)
          Text(words.todoNoFile(_name(project)), style: style),
        // The buttons go under the words where the pane is narrow: it stands
        // on the right of the console, never across under it.
        for (final path in found ?? const <String>[])
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(words.todoFound(_relative(path)), style: style),
              TextButton(
                style: button,
                onPressed: acted(
                  const Act(OwnerAction.todoPress, what: ActOf.takeFile),
                  () => onTake(path),
                ),
                child: Text(words.todoTake),
              ),
              if (onMove case final onMove? when movable.contains(path))
                TextButton(
                  style: button,
                  onPressed: acted(
                    const Act(OwnerAction.todoPress, what: ActOf.moveFile),
                    () => onMove(path),
                  ),
                  child: Text(words.todoMoveToTodoFile),
                ),
            ],
          ),
        const SizedBox(height: 4),
        // One under another, by the owner's word of 2026-11-01: «когда файл
        // не найден, сделай список доступных операций в колонку».
        Column(
          key: const Key('todo-offer-actions'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton(
              style: button,
              onPressed: acted(
                const Act(OwnerAction.todoPress, what: ActOf.chooseFile),
                onChoose,
              ),
              child: Text(words.todoChoose),
            ),
            TextButton(
              style: button,
              onPressed: acted(
                const Act(OwnerAction.todoPress, what: ActOf.createFile),
                onCreate,
              ),
              child: Text(words.todoCreate),
            ),
            if (onTracker case final tracker?)
              TextButton(
                key: const Key('todo-offer-tracker'),
                style: button,
                onPressed: tracker,
                child: Text(
                  found?.isNotEmpty ?? false
                      ? words.todoTrackerMove
                      : words.todoTrackerStart,
                ),
              ),
            if (onCancel case final cancel?)
              TextButton(
                key: const Key('todo-offer-cancel'),
                style: button,
                onPressed: acted(
                  const Act(OwnerAction.todoPress, what: ActOf.cancel),
                  cancel,
                ),
                child: Text(words.todoChangeCancel),
              )
            else
              TextButton(
                style: button,
                onPressed: acted(
                  const Act(OwnerAction.todoPress, what: ActOf.decline),
                  onDecline,
                ),
                child: Text(words.todoDecline),
              ),
          ],
        ),
      ],
    );
    if (compact) return offer;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: offer,
    );
  }

  String _relative(String path) =>
      path.startsWith('$project/') ? path.substring(project.length + 1) : path;
}

String _name(String path) {
  final trimmed = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  return trimmed.substring(trimmed.lastIndexOf('/') + 1);
}
