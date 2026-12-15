import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../window/file_drop.dart';
import 'dragged_files.dart';

/// A console that takes files let go over it, from the Explorer's rows
/// ([DraggedFiles]) and from the Finder ([FileDrop]) alike, and types their
/// paths into its line as Terminal does ([droppedPaths]). From the
/// backlog's second round of the Explorer, agreed 2026-11-30: «да, всё
/// по рекомендации». A ring around the console says it takes the rows
/// carried over it.
class ConsoleFileDrop extends StatelessWidget {
  const ConsoleFileDrop({
    super.key,
    required this.folder,
    required this.onPaste,
    required this.child,
  });

  /// The folder the console works in now: paths in it are typed from it.
  final String? Function() folder;

  /// Types [text] into the console's line.
  final ValueChanged<String> onPaste;

  final Widget child;

  void _take(List<String> paths) {
    if (paths.isEmpty) return;
    onPaste(droppedPaths(paths, folder: folder()));
  }

  @override
  Widget build(BuildContext context) => FileDrop(
    onDrop: _take,
    child: DragTarget<DraggedFiles>(
      onAcceptWithDetails: (details) {
        final paths = details.data.paths;
        act(
          Act(
            OwnerAction.consolePaste,
            by: ActBy.drag,
            what: ActOf.files,
            count: paths.length,
          ),
        );
        _take(paths);
      },
      builder: (context, carried, _) => DecoratedBox(
        key: const ValueKey('console-file-drop'),
        position: DecorationPosition.foreground,
        decoration: carried.isEmpty
            ? const BoxDecoration()
            : BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                ),
              ),
        child: child,
      ),
    ),
  );
}
