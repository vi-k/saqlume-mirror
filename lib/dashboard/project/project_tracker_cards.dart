import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../console/project_history.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/section_page.dart';
import '../../tracker/todo_file.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_page_shown.dart';
import '../../tracker/tracker_start_offer.dart';
import '../../tracker/tracker_workflow_view.dart';
import '../../window/window_controller.dart';
import 'project_short_name.dart' show ProjectPageLine;
import 'project_types_card.dart';

/// The card of the tracker on the page of the project in [project] (task
/// 533): a button for each thing to make in it and the project's order of
/// work, or the button that starts a tracker; under it the card of its
/// types of task (task 534). No card at all where no tracker
/// may be kept.
///
/// Give it a key of the project: the line of a refusal is the project's.
class ProjectTrackerCards extends StatefulWidget {
  const ProjectTrackerCards({
    super.key,
    required this.project,
    required this.tracker,
    required this.window,
    required this.links,
    this.findImport = findTodoImport,
  });

  /// The project's folder, whole.
  final String project;

  final TrackerBook tracker;

  final WindowController window;
  final ConsoleLinks links;

  /// Finds the file whose tasks a new tracker takes ([TrackerStartOffer]).
  final TodoImportFinder findImport;

  @override
  State<ProjectTrackerCards> createState() => _ProjectTrackerCardsState();
}

class _ProjectTrackerCardsState extends State<ProjectTrackerCards> {
  /// Why the last start of a tracker did not go all the way.
  String? _refusal;

  @override
  void initState() {
    super.initState();
    widget.tracker.addListener(_changed);
  }

  @override
  void dispose() {
    widget.tracker.removeListener(_changed);
    super.dispose();
  }

  /// What the cards were built with.
  Object? _shown;

  void _changed() {
    if (!mounted) return;
    if (projectTrackerShown(widget.tracker, widget.project) != _shown) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracker = widget.tracker;
    _shown = projectTrackerShown(tracker, widget.project);
    if (!tracker.hasFolder(widget.project)) {
      return tracker.canKeep(widget.project)
          ? _offer(context)
          : const SizedBox.shrink();
    }
    final list = tracker.list(widget.project);
    final why = _whyOff(AppLocalizations.of(context)!, list);
    final able = why == null && list != null;
    final card = _tracker(context, list, able: able, why: why);
    // The types a helper of before task 424 does not say.
    final workflow = list?.workflow;
    if (workflow?.types == null) return card;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        ProjectTypesCard(
          project: widget.project,
          tracker: tracker,
          workflow: workflow!,
          links: widget.links,
          why: why,
        ),
      ],
    );
  }

  /// Why the buttons are off, in words the panel says too; null while they
  /// are not, and while the list is not read yet.
  String? _whyOff(AppLocalizations words, TrackerList? list) {
    if (!widget.tracker.connected) return words.trackerNeedsHelper;
    return switch (list?.git) {
      TrackerGitState.missing =>
        keysAreLinux ? words.trackerGitMissingLinux : words.trackerGitMissing,
      TrackerGitState.inProjectGit => words.trackerInProjectGit,
      _ => null,
    };
  }

  Widget _offer(BuildContext context) => TrackerStartOffer(
    project: widget.project,
    tracker: widget.tracker,
    chosen: widget.window.layout.todoFiles,
    find: widget.findImport,
    onRefused: (text) {
      if (!mounted) return false;
      setState(() => _refusal = text);
      return true;
    },
    builder: (context, start) => SectionCard(
      title: AppLocalizations.of(context)!.projectPageTracker,
      description: switch (start.missing) {
        final missing? => '$missing\n${start.says}',
        null => start.says,
      },
      children: [
        FilledButton.tonal(
          key: const Key('project-page-start-tracker'),
          onPressed: start.onPressed,
          child: Text(start.label),
        ),
        if (start.why case final why?) ProjectPageLine(why),
        if (_refusal case final refusal?) ProjectPageLine.failed(refusal),
      ],
    ),
  );

  /// The project's tracker: what can be made in it, and its order of work,
  /// open at once: «порядок работы тоже можно сразу раскрыть» (the owner,
  /// 2026-12-26).
  Widget _tracker(
    BuildContext context,
    TrackerList? list, {
    required bool able,
    required String? why,
  }) {
    final words = AppLocalizations.of(context)!;
    final tracker = widget.tracker, project = widget.project;
    final links = widget.links;
    final tab = links.tab;
    final main = list?.project ?? projectOf(project);
    Widget create(
      String key,
      ActOf what,
      String label,
      String Function(String draft) path,
    ) => FilledButton.tonalIcon(
      key: Key('project-page-create-$key'),
      onPressed: acted(
        Act(OwnerAction.itemNew, what: what, place: ActOf.project),
        able && tab != null
            ? () {
                // The Backlog shows the whole of itself again: a new item
                // carries no tag, and rows narrowed to one would not show it.
                if (what != ActOf.routine) tracker.setTags(project, const {});
                tab(path(tracker.newDraftId()));
              }
            : null,
      ),
      icon: const Icon(Icons.add, size: 18),
      label: Text(label),
    );
    return SectionCard(
      title: words.projectPageTracker,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            create(
              'task',
              ActOf.task,
              words.projectPageCreateTask,
              (draft) => trackerNewTabPath(main, draft),
            ),
            create(
              'epic',
              ActOf.epic,
              words.projectPageCreateEpic,
              (draft) => trackerNewTabPath(main, draft, isEpic: true),
            ),
            create(
              'scenario',
              ActOf.routine,
              words.projectPageCreateScenario,
              (draft) =>
                  trackerNewTabPath(main, draft, routine: RoutineKind.manual),
            ),
          ],
        ),
        if (why != null) ProjectPageLine(why),
        if (_refusal case final refusal?) ProjectPageLine.failed(refusal),
        // Not shown with no helper: it is the helper that reads the files.
        if (tracker.connected) ...[
          const SizedBox(height: 14),
          TrackerWorkflowPanel(
            scope: TrackerWorkflowScope.project,
            call: (action, {scope}) =>
                tracker.workflow(project, action, scope: scope),
            viewFile: links.viewFile,
            editFile: links.editFile,
            takesChange: why == null,
            // The owner's file or the language, and the project's own file,
            // which its tracker's revision moves with.
            changes: tracker,
            mark: () => (tracker.workflowMark, tracker.list(project)?.revision),
          ),
        ],
      ],
    );
  }
}
