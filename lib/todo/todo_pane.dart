import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../window/window_controller.dart';
import 'todo_book.dart';
import 'todo_finder.dart';
import 'todo_offer.dart';

/// The host's panels for a task file: [file] picks one that is there,
/// starting at the folder it is given; [newFile] names a new one, starting at
/// the folder with the name. Null: cancelled.
typedef TodoChooser = ({
  Future<String?> Function(String startingAt) file,
  Future<String?> Function(String startingAt, String name) newFile,
});

/// The line of what the last move of [project]'s file to `TODO.md` left to
/// say ([TodoBook.moveNote]), in small print; nothing when there is none.
/// The To Do block shows it over its rows.
class TodoMoveNoteLine extends StatelessWidget {
  const TodoMoveNoteLine({
    super.key,
    required this.book,
    required this.project,
  });

  final TodoBook book;

  /// The project's folder; the path is shown relative to it.
  final String project;

  @override
  Widget build(BuildContext context) {
    final note = book.moveNote(project);
    if (note == null) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final from = note.from.startsWith('$project/')
        ? note.from.substring(project.length + 1)
        : note.from;
    return Text(key: const Key('todo-move-note'), switch (note.trouble) {
      TodoMoveTrouble.notDeleted => words.todoMoveKeptBoth(from),
      TodoMoveTrouble.changed => words.todoMoveChanged(from),
      TodoMoveTrouble.taken => words.todoMoveTaken(from),
      TodoMoveTrouble.failed => words.todoMoveFailed(from),
      TodoMoveTrouble.gone => words.todoFileMissing(from),
    }, style: Theme.of(context).textTheme.bodySmall);
  }
}

/// The offer of the task files found in [project] ([findTodoFiles]), read
/// afresh each time it comes up, and what its buttons do: Take, and the file
/// the owner picks with Choose file… or names with Create…, become the
/// project's file in [window]; Close is «no tasks in this project». Move to
/// TODO.md, offered for a file found that [TodoBook.canMove] lets go, moves
/// it ([moveTodoFile]) and takes the `TODO.md` written. The choice is told
/// [onChosen] once it is remembered.
///
/// The To Do block offers it; [notice] and [compact] are [TodoOffer]'s.
class TodoProjectOffer extends StatefulWidget {
  const TodoProjectOffer({
    super.key,
    required this.book,
    required this.window,
    required this.project,
    required this.choose,
    this.notice,
    this.onChosen,
    this.onCancel,
    this.onStartTracker,
    this.compact = false,
  });

  /// The documents a move lets go of and opens.
  final TodoBook book;

  final WindowController window;

  /// The project's folder, as `projectOf` gives it.
  final String project;

  final TodoChooser choose;
  final String? notice;

  /// The file chosen, or null for «no tasks in this project».
  final ValueChanged<String?>? onChosen;

  /// [TodoOffer.onCancel]: given while the offer stands over a file the
  /// project has.
  final VoidCallback? onCancel;

  /// Start a tracker for the project, which the offer then gives way to;
  /// null, no such button. Given the file the offer lists first, whose tasks
  /// go into the tracker, or null when it found none.
  final ValueChanged<String?>? onStartTracker;

  final bool compact;

  @override
  State<TodoProjectOffer> createState() => _TodoProjectOfferState();
}

class _TodoProjectOfferState extends State<TodoProjectOffer> {
  /// What the book's finder found for [_foundFor], with the files the disk
  /// lets be moved: the build asks the book alone. Null while it looks for
  /// a project it has not found for: the offer stands meanwhile with its
  /// buttons and without the files.
  TodoFound? _found;

  /// The project [_found] is of.
  String? _foundFor;

  /// Which look is the last one asked: an answer to an earlier one, for a
  /// project the offer may no longer stand for, is dropped.
  var _looks = 0;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(TodoProjectOffer old) {
    super.didUpdateWidget(old);
    if (old.project != widget.project) _find();
  }

  /// Looks again; until the answer comes, the files of the last look stay
  /// for the same project and none stand for another. A finder that fails
  /// found nothing.
  void _find() {
    final look = ++_looks;
    final project = widget.project;
    if (_foundFor != project) _found = null;
    void found(TodoFound found) {
      if (!mounted || look != _looks) return;
      setState(() {
        _found = found;
        _foundFor = project;
      });
    }

    unawaited(
      widget.book
          .find(project)
          .then(
            found,
            onError: (Object _, StackTrace _) =>
                found((files: const <String>[], free: const <String>{})),
          ),
    );
  }

  @override
  Widget build(BuildContext context) => TodoOffer(
    found: _found?.files,
    project: widget.project,
    notice: widget.notice,
    compact: widget.compact,
    onTake: _take,
    movable: {
      for (final path in _found?.free ?? const <String>{})
        if (widget.book.mayMove(
          widget.project,
          path,
          kept: widget.window.layout.todoFiles,
        ))
          path,
    },
    onMove: (path) => unawaited(_move(path)),
    onChoose: _choose,
    onCreate: _create,
    onDecline: _decline,
    onCancel: widget.onCancel,
    onTracker: switch (widget.onStartTracker) {
      final start? => () => start(_found?.files.firstOrNull),
      null => null,
    },
  );

  /// The `TODO.md` written is taken; a file not moved stays offered, and the
  /// pane says why ([TodoBook.moveNote]).
  Future<void> _move(String path) async {
    final moved = await moveTodoFile(
      widget.book,
      widget.window,
      widget.project,
      path,
    );
    if (moved != TodoMoved.notMoved) {
      widget.onChosen?.call(todoFileOf(widget.project));
    } else if (mounted) {
      _find();
    }
  }

  /// Remembered even if the offer went while a panel was open: the owner
  /// chose all the same.
  void _take(String path) {
    widget.window.setTodoFile(widget.project, path);
    widget.onChosen?.call(path);
  }

  Future<void> _choose() async {
    final path = await widget.choose.file(widget.project);
    if (path != null) _take(path);
  }

  /// A file that is there is the one the panel asked «Replace?» about: it is
  /// taken as it is, never written. One that is not is made empty.
  Future<void> _create() async {
    final path = await widget.choose.newFile(widget.project, todoFileName);
    if (path == null) return;
    final file = File(path);
    if (!file.existsSync()) {
      try {
        file.createSync(recursive: true);
      } on FileSystemException {
        // The pane says the file is not there.
      }
    }
    _take(path);
  }

  void _decline() {
    widget.window.setTodoFile(widget.project, null);
    widget.onChosen?.call(null);
  }
}

/// Moves the task file [from] to [project]'s own `TODO.md` ([TodoBook.move]),
/// unless another project of [window] keeps it; once written, `TODO.md` is
/// the project's file in [window].
Future<TodoMoved> moveTodoFile(
  TodoBook book,
  WindowController window,
  String project,
  String from,
) => book.move(
  project: project,
  from: from,
  kept: window.layout.todoFiles,
  onWritten: (to) => window.setTodoFile(project, to),
);

/// Whether [from] may be moved to [project]'s `TODO.md` now, by [book] and
/// by the disk ([TodoBook.canMove]), with the other projects' files kept
/// in [window]. Reads the disk: asked when a menu opens, not in a build.
bool todoCanMove(
  TodoBook book,
  WindowController window,
  String project,
  String from,
) => book.canMove(project, from, kept: window.layout.todoFiles);

/// A strip's grip: two rows of six dots, the way a handle is knurled. The
/// dots are 2 points, not 3, by the owner's word of 2026-10-21, «сделай точки
/// тоньше»; the pitch stays.
///
/// The grip on the tab of a To Do row has three dots a row, of the same size:
/// the owner's word of 2026-10-30, «по ручку нужны точки, чтобы было
/// единообразно с нижним терминалом и ToDo»; and closer together, by the
/// next, «точки на ручке сделай компактнее - ближе друг к другу».
class StripGrip extends StatelessWidget {
  const StripGrip({
    super.key,
    required this.colour,
    this.dots = 6,
    this.across = 4,
    this.down = 3,
  });

  final Color colour;

  /// How many dots stand in a row.
  final int dots;

  /// The room between two dots of a row, and between the rows.
  final double across, down;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var row = 0; row < 2; row++)
        Padding(
          padding: EdgeInsets.symmetric(vertical: down / 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var dot = 0; dot < dots; dot++)
                Container(
                  width: 2,
                  height: 2,
                  margin: EdgeInsets.symmetric(horizontal: across / 2),
                  decoration: BoxDecoration(
                    color: colour,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
    ],
  );
}
