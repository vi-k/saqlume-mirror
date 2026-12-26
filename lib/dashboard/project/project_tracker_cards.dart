import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../console/project_history.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/section_page.dart';
import '../../todo/todo_book.dart';
import '../../todo/todo_text.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_start.dart';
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
    required this.todo,
    required this.window,
    required this.links,
  });

  /// The project's folder, whole.
  final String project;

  final TrackerBook tracker;

  /// The window's task files: a tracker takes the open tasks of the
  /// project's.
  final TodoBook todo;

  final WindowController window;
  final ConsoleLinks links;

  @override
  State<ProjectTrackerCards> createState() => _ProjectTrackerCardsState();
}

class _ProjectTrackerCardsState extends State<ProjectTrackerCards> {
  /// The window's files of To Do, as the owner chose them.
  late final ValueListenable<Map<String, String?>> _files = widget.window.watch(
    (layout) => layout.todoFiles,
  );

  /// The project as To Do and the tracker key it: its main checkout.
  late final String _main = projectOf(widget.project);

  /// The first task file found where the owner chose none, null for none;
  /// [_looked] once the search is over.
  String? _found;
  var _looked = false;
  var _looking = false;

  /// The document of the file the owner chose, held while the card asks it
  /// where it stands.
  TodoDocument? _held;

  var _starting = false;

  /// Why the last start of a tracker did not go all the way.
  String? _refusal;

  @override
  void initState() {
    super.initState();
    widget.tracker.addListener(_changed);
    _files.addListener(_changed);
    _follow();
  }

  @override
  void dispose() {
    widget.tracker.removeListener(_changed);
    _files.removeListener(_changed);
    _hold(null);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(_follow);
  }

  /// The file found, while the owner chose nothing: «no tasks here» is a
  /// choice too, and brings none.
  String? get _foundFile => _files.value.containsKey(_main) ? null : _found;

  bool get _offers =>
      !widget.tracker.hasFolder(widget.project) &&
      widget.tracker.canKeep(widget.project);

  /// Holds the file chosen, or looks for one, while a tracker is offered.
  void _follow() {
    final files = _files.value;
    final offers = _offers;
    _hold(offers ? files[_main] : null);
    if (!offers || files.containsKey(_main) || _looked || _looking) return;
    _looking = true;
    void found(List<String> files) {
      if (!mounted) return;
      setState(() {
        _looking = false;
        _looked = true;
        _found = files.firstOrNull;
      });
    }

    unawaited(
      widget.todo
          .find(_main)
          .then(
            (answer) => found(answer.files),
            // One that fails found nothing, as in To Do's offer.
            onError: (Object _, StackTrace _) => found(const []),
          ),
    );
  }

  void _hold(String? path) {
    if (_held?.path == path) return;
    if (_held case final old?) {
      old.removeListener(_changed);
      widget.todo.release(old.path);
    }
    _held = path == null
        ? null
        : (widget.todo.hold(path)..addListener(_changed));
  }

  /// Makes the tracker, with the open tasks of the project's file. The file
  /// chosen gives the text it is edited in, which may not be written yet.
  Future<void> _start() async {
    if (_starting) return;
    final words = AppLocalizations.of(context)!;
    final tracker = widget.tracker, project = widget.project;
    setState(() {
      _starting = true;
      _refusal = null;
    });
    final held = _held;
    final refusal = held == null
        ? await startTrackerFrom(tracker, project, words, _foundFile)
        : await startTracker(tracker, project, words, todo: held.text);
    if (!mounted) return;
    setState(() {
      _starting = false;
      _refusal = refusal;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tracker = widget.tracker;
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
    if (!widget.tracker.connected) return words.todoTrackerNeedsHelper;
    return switch (list?.git) {
      TrackerGitState.missing =>
        keysAreLinux ? words.trackerGitMissingLinux : words.trackerGitMissing,
      TrackerGitState.inProjectGit => words.trackerInProjectGit,
      _ => null,
    };
  }

  Widget _offer(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final chosen = _held;
    final file = chosen?.path ?? _foundFile;
    final name = file == null ? null : todoBaseName(file);
    final broken = switch (chosen?.state) {
      TodoMissing() || TodoNotUtf8() || TodoConflict() => true,
      _ => false,
    };
    final connected = widget.tracker.connected;
    final known = chosen == null
        ? _looked || _files.value.containsKey(_main)
        : chosen.state is TodoReady;
    return SectionCard(
      title: words.projectPageTracker,
      description: name == null
          ? words.projectPageTrackerNone
          : words.projectPageTrackerFrom(name),
      children: [
        FilledButton.tonal(
          key: const Key('project-page-start-tracker'),
          onPressed: connected && known && !_starting
              ? () => unawaited(_start())
              : null,
          child: Text(
            name == null ? words.todoTrackerStart : words.todoTrackerMove,
          ),
        ),
        if (!connected)
          ProjectPageLine(words.todoTrackerNeedsHelper)
        else if (broken)
          ProjectPageLine(words.projectPageTrackerFileOff(name!)),
        if (_refusal case final refusal?) ProjectPageLine.failed(refusal),
      ],
    );
  }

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
    final main = list?.project ?? _main;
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
