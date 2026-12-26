import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../l10n/app_localizations.dart';
import '../../panel/blocks/agent_marks.dart';
import '../../shared/section_page.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_offers.dart'
    show trackerRefusalReason, trackerRefusalSaid;
import '../../tracker/tracker_row_parts.dart' show TrackerTypeGlyph;
import '../../tracker/tracker_type_dialog.dart';
import '../../tracker/tracker_type_drop_dialog.dart';
import 'project_short_name.dart' show ProjectPageLine;

/// The card of the types of task on the page of the project in [project]
/// (task 534): each with its sign, name and file, the star that makes it the
/// type of a new task, the bin that takes it out of the choice, and under
/// them those out of it with their way back.
class ProjectTypesCard extends StatefulWidget {
  const ProjectTypesCard({
    super.key,
    required this.project,
    required this.tracker,
    required this.workflow,
    required this.links,
    required this.why,
  });

  final String project;
  final TrackerBook tracker;
  final TrackerWorkflowRef workflow;
  final ConsoleLinks links;

  /// Why nothing of the tracker can be changed now, null while it can.
  final String? why;

  @override
  State<ProjectTypesCard> createState() => _ProjectTypesCardState();
}

class _ProjectTypesCardState extends State<ProjectTypesCard> {
  /// The type whose place in the list the helper changes now.
  TrackerTypeKey? _listing;

  /// Why the last press on a type did not come out.
  String? _refusal;

  TrackerTypeAccess get _access => TrackerTypeAccess.of(
    widget.tracker,
    widget.project,
    editFile: widget.links.editFile,
  );

  /// Has the helper write the project's list anew by [action] on [type].
  Future<void> _list(String action, TrackerTypeKey type) async {
    final words = AppLocalizations.of(context)!;
    setState(() {
      _listing = type;
      _refusal = null;
    });
    String? refusal;
    try {
      await widget.tracker.workflow(
        widget.project,
        action,
        fields: {'key': type.key},
      );
    } on Object catch (error) {
      refusal = trackerRefusalSaid(words, error);
    }
    if (!mounted) return;
    setState(() {
      _listing = null;
      _refusal = refusal;
    });
  }

  Future<void> _open(String file) async {
    final words = AppLocalizations.of(context)!;
    setState(() => _refusal = null);
    try {
      await widget.links.editFile(file);
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _refusal = words.trackerWorkflowOpenFailed(
          trackerRefusalReason(words, error),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final workflow = widget.workflow;
    final able = widget.why == null;
    final types = workflow.types ?? const <TrackerTypeInfo>[];
    final listed = [
      for (final type in types)
        if (type.inList) type,
    ];
    final rest = [
      for (final type in types)
        if (!type.inList) type,
    ];
    final offered = listed.where((type) => type.offered).length;
    Widget row(TrackerTypeInfo type) {
      // The helper changes the look of a type that applies by a file it can
      // read alone.
      final problem = type.problem ?? type.fileProblem;
      final byDefault = type.offered && type.key == workflow.defaultType;
      final last = type.offered ? offered == 1 : listed.length == 1;
      return _TypeRow(
        key: ValueKey('project-page-type-${type.key.key}'),
        workflow: workflow,
        type: type,
        byDefault: byDefault,
        problem: problem,
        onLook: able && problem == null
            ? () => unawaited(
                showTrackerTypeLookDialog(
                  context,
                  workflow: workflow,
                  type: type.key,
                  access: _access,
                ),
              )
            : null,
        actions: [
          if (type.file case final file?)
            TextButton(
              key: Key('project-page-type-file-${type.key.key}'),
              onPressed: acted(
                Act(
                  OwnerAction.workflowPress,
                  what: ActOf.typeFile,
                  toType: type.key,
                ),
                () => unawaited(_open(file)),
              ),
              child: Text(words.projectPageTypeOpen),
            ),
          // A helper of before says no list, and changes none.
          if (type.listed == true && type.offered && !byDefault)
            IconButton(
              key: Key('project-page-type-default-${type.key.key}'),
              tooltip: words.projectPageTypeMakeDefault,
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: acted(
                Act(
                  OwnerAction.workflowPress,
                  what: ActOf.typeDefault,
                  toType: type.key,
                ),
                able && _listing == null
                    ? () => unawaited(_list('default_type', type.key))
                    : null,
              ),
              icon: const Icon(Icons.star_outline, size: 16),
            ),
          if (type.listed == true)
            IconButton(
              key: Key('project-page-type-drop-${type.key.key}'),
              tooltip: last
                  ? words.projectPageTypeLast
                  : words.projectPageTypeDrop,
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: acted(
                Act(
                  OwnerAction.workflowPress,
                  what: ActOf.typeDrop,
                  toType: type.key,
                ),
                able && !last
                    ? () => unawaited(
                        showTrackerTypeDropDialog(
                          context,
                          workflow: workflow,
                          type: type,
                          call: (action, fields) => widget.tracker.typeAnswer(
                            widget.project,
                            action,
                            fields: fields,
                          ),
                        ),
                      )
                    : null,
              ),
              icon: const AgentMark(AgentSign.bin, size: 16),
            )
          else if (type.listed == false)
            TextButton(
              key: Key('project-page-type-return-${type.key.key}'),
              onPressed: acted(
                Act(
                  OwnerAction.workflowPress,
                  what: ActOf.typeReturn,
                  toType: type.key,
                ),
                able && _listing == null
                    ? () => unawaited(_list('offer_type', type.key))
                    : null,
              ),
              child: Text(words.projectPageTypeReturn),
            ),
        ],
      );
    }

    return SectionCard(
      title: words.projectPageTypes,
      children: [
        for (final type in listed) row(type),
        const SizedBox(height: 6),
        FilledButton.tonalIcon(
          key: const Key('project-page-new-type'),
          onPressed: acted(
            const Act(OwnerAction.workflowPress, what: ActOf.newType),
            able
                ? () => unawaited(
                    showTrackerNewTypeDialog(
                      context,
                      workflow: workflow,
                      access: _access,
                    ),
                  )
                : null,
          ),
          icon: const Icon(Icons.add, size: 18),
          label: Text(words.trackerTypeNewTitle),
        ),
        if (widget.why case final why?) ProjectPageLine(why),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            words.projectPageTypesOff,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          for (final type in rest) row(type),
        ],
        if (_refusal case final refusal?) ProjectPageLine.failed(refusal),
      ],
    );
  }
}

class _TypeRow extends StatelessWidget {
  const _TypeRow({
    super.key,
    required this.workflow,
    required this.type,
    required this.byDefault,
    required this.problem,
    required this.onLook,
    required this.actions,
  });

  final TrackerWorkflowRef workflow;
  final TrackerTypeInfo type;

  /// Whether a new task is given the type.
  final bool byDefault;

  /// What is wrong with the type or with the project's file of it.
  final String? problem;

  final VoidCallback? onLook;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(type.name),
            if (byDefault)
              Text(
                words.projectPageTypeDefault,
                style: small?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        if (problem case final problem?)
          Text(problem, style: small?.copyWith(color: theme.colorScheme.error)),
      ],
    );
    final look = InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: acted(
        Act(OwnerAction.workflowPress, what: ActOf.typeLook, toType: type.key),
        onLook,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            TrackerTypeGlyph(type: type.key, workflow: workflow, size: 16),
            const SizedBox(width: 10),
            Flexible(child: name),
          ],
        ),
      ),
    );
    return ConstrainedBox(
      // As high with the buttons as without them.
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(
        children: [
          Expanded(
            child: onLook == null
                ? look
                : Tooltip(
                    message: words.trackerTypeLookMenu,
                    waitDuration: const Duration(milliseconds: 600),
                    child: look,
                  ),
          ),
          ...actions,
        ],
      ),
    );
  }
}
