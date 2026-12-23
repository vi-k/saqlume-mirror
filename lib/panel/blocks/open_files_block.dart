import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_file_menu.dart';
import '../../console/console_link.dart';
import '../../console/dragged_files.dart';
import '../../l10n/app_localizations.dart';
import '../../todo/todo_book.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_row_parts.dart'
    show trackerRoutineColour, trackerRoutineSign;
import '../../tracker/tracker_task_view.dart';
import '../../window/tab_act.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart' show CompactBlockKind;
import '../compact_block.dart';
import 'agent_marks.dart';
import 'files_block.dart' show fileKindSign;

/// The files open in tabs beside the console in the centre, or over its
/// page (task 77), as VS Code's Open Editors, first in the Explorer tab: the
/// owner's word of 2026-11-29, «добавь во вкладку файлов блок открытых
/// файлов. первым блоком».
///
/// A row a tab, in the tabs' order: the sign of the file's kind and its
/// name, slanted while the tab is fleeting, the whole path in a tooltip,
/// the one shown lit. A press shows its tab, as a press on the
/// tab does; the cross closes it, and a task the session holds has none, as
/// its tab has not; the right button offers what the tree's does. Empty
/// over a launch, which has no tabs.
class OpenFilesBlock extends StatefulWidget {
  const OpenFilesBlock({
    super.key,
    required this.book,
    required this.window,
    required this.links,
    this.tracker,
  });

  /// The To Do's book, which follows the project of the console in the
  /// centre: the block is built again as the centre changes.
  final TodoBook book;
  final WindowController window;
  final ConsoleLinks? links;

  /// The window's task trackers, which name a task's tab `#13 Title`.
  final TrackerBook? tracker;

  @override
  State<OpenFilesBlock> createState() => _OpenFilesBlockState();
}

class _OpenFilesBlockState extends State<OpenFilesBlock> {
  final _menu = ConsoleFileMenuController();

  late final ValueListenable<Object> _tabs = widget.window.watch(
    (layout) => layout.fileTabs,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.book,
      _tabs,
      ?widget.tracker,
      ?widget.links?.openFilesChanged,
    ]),
    builder: (context, _) => _block(context),
  );

  Widget _block(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final links = widget.links;
    final open = links?.openFiles?.call();
    if (links == null || open == null) {
      return CompactBlock(
        title: words.blockOpenFiles,
        empty: words.todoBlockNoConsole,
        rows: const [],
      );
    }
    final colour = theme.colorScheme.onSurfaceVariant;
    final block = CompactBlock(
      title: words.blockOpenFiles,
      empty: words.openFilesNone,
      rows: [
        for (final path in open.files) _row(path, open, links, words, colour),
      ],
    );
    return ConsoleFileMenu(links: links, controller: _menu, child: block);
  }

  CompactRow _row(
    String path,
    CentreFiles open,
    ConsoleLinks links,
    AppLocalizations words,
    Color colour,
  ) {
    // A tab of the tracker's own — a task's, the archive's, a new item's —
    // is no file.
    final task = isTrackerTab(path);
    // A periodic task's tab wears its alarm clock, open or closed (task
    // 324); another task's, the list.
    final item = task ? trackerTabAnyItem(widget.tracker, path) : null;
    final routine = item?.isRoutine ?? false;
    return CompactRow(
      key: ValueKey('open-file:$path'),
      label: task
          ? trackerTabLabel(words, widget.tracker, path)
          : path.split('/').last,
      // The name alone, the whole path over it: the owner's word of
      // 2026-11-30, «достаточно имён файлов. а путь можно показывать через
      // тултип».
      hint: task ? null : homeAsTilde(path, links.home),
      // In the narrow column the tree's sign of a file's kind stands in, so
      // that the name keeps the same gap from it as in the tree; without the
      // column of the first mark, which stood empty before it: the owner's
      // word of 2026-11-30, «а что за отступ слева от файлов? он зачем?».
      markColumn: false,
      secondMark: routine
          ? AgentMark(
              trackerRoutineSign(once: item?.routineOnce ?? false),
              key: ValueKey('open-file-periodic:$path'),
              size: 13,
              color: trackerRoutineColour(Theme.of(context).brightness),
            )
          : Icon(
              trackerChangesTabOf(path) != null
                  ? Icons.difference_outlined
                  : task
                  ? Icons.checklist
                  : fileKindSign(path),
              size: 13,
              color: colour,
            ),
      here: path == open.shown,
      slanted: open.fleeting.contains(path),
      // Let go over a console, the path goes into its line; a task's tab is
      // no file.
      carries: task ? null : DraggedFiles([path]),
      // Every tab has its close, a task the session holds too: task 238,
      // requirement 6.
      trailing: HoverGround(
        child: BlockAction.sign(
          key: ValueKey('open-file-close:$path'),
          sign: const AgentMark(AgentSign.cross, size: 10),
          tooltip: words.fileTabClose,
          act: tabAct(
            OwnerAction.tabClose,
            path,
            place: CompactBlockKind.openFiles,
          ),
          onPressed: () => links.closeOpenFile?.call(path),
        ),
      ),
      onTap: acted(
        tabAct(OwnerAction.tabOpen, path, place: CompactBlockKind.openFiles),
        () => links.showOpenFile?.call(path),
      ),
      // A task's tab has no file of its own to offer.
      onSecondaryTap: task ? null : (position) => _menu.offer(path, position),
    );
  }
}
