/// The workflow files as the owner sees and changes them: the card of
/// Settings over his own file and the standard, and the dialog of the
/// tracker block's ⋯ over a project's copy. Both are [TrackerWorkflowPanel];
/// see «Окно» of `docs/records/2026-11-30-tracker-stages-design.md`.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../core/ipc/helper_client.dart';
import '../l10n/app_localizations.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerRefusalReason;

/// One `tracker_workflow` request: [action], with [scope] for
/// `replace_with_standard`; answers the files after it.
typedef TrackerWorkflowCall = Future<TrackerWorkflowState> Function(
  String action, {
  String? scope,
});

/// Which workflow file the panel is about: the owner's own (Settings) or a
/// project's copy (the tracker's ⋯).
enum TrackerWorkflowScope { user, project }

/// What applies, why a file is passed over, a newer standard, and the
/// presses over the files of [scope]. Asks `describe` once it is shown,
/// and again whenever [mark] moves, as [changes] tell; every press answers
/// the files again. A refusal stays as a line under the presses until the
/// next press.
class TrackerWorkflowPanel extends StatefulWidget {
  const TrackerWorkflowPanel({
    super.key,
    required this.scope,
    required this.call,
    this.viewFile,
    this.editFile,
    this.changes,
    this.mark,
  });

  final TrackerWorkflowScope scope;
  final TrackerWorkflowCall call;

  /// Shows a file to be looked at, in a tab of the window when it takes
  /// it (true then), else as the system opens it; none where nothing can,
  /// and the presses that show one are then off. Task 77: «почему
  /// открываем файлы настроек во внешнем редакторе, если можем открывать
  /// для просмотра у себя?» (the owner, 2026-12-03).
  final Future<bool> Function(String path)? viewFile;

  /// Opens a file to be edited, in the code editor when it takes it; none
  /// where nothing can, and the presses that edit one are then off.
  final Future<void> Function(String path)? editFile;

  /// Tells when [mark] may have moved.
  final Listenable? changes;

  /// What the files are read again by: the snapshot's workflow mark — the
  /// owner's file or the language changed — and, in the ⋯ dialog, the
  /// project tracker's revision, which moves with its own file. An edit in
  /// the editor shows here without a press (task 9, fix round 1).
  final Object? Function()? mark;

  @override
  State<TrackerWorkflowPanel> createState() => _TrackerWorkflowPanelState();
}

/// What a press does with the file its answer names: shows it to be
/// looked at, or opens it to be edited.
enum _Then { view, edit }

class _TrackerWorkflowPanelState extends State<TrackerWorkflowPanel> {
  TrackerWorkflowState? _state;

  /// The words of the last refusal, or of a describe that failed.
  String? _line;

  /// [_line] says a read failed: the next read that goes through takes it
  /// away. A press's refusal stays until the next press.
  bool _lineFromRead = false;
  bool _busy = false;

  /// [TrackerWorkflowPanel.mark] as the files were last read by.
  Object? _mark;

  /// The mark moved while a request was under way: read again after it.
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    _mark = widget.mark?.call();
    widget.changes?.addListener(_onChanges);
    // After the first frame: the words are the context's, and the state
    // is not to be set while it is first made.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_ask('describe', read: true));
    });
  }

  @override
  void didUpdateWidget(TrackerWorkflowPanel old) {
    super.didUpdateWidget(old);
    if (!identical(old.changes, widget.changes)) {
      old.changes?.removeListener(_onChanges);
      widget.changes?.addListener(_onChanges);
    }
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_onChanges);
    super.dispose();
  }

  void _onChanges() {
    final mark = widget.mark?.call();
    if (mark == _mark) return;
    _mark = mark;
    if (_busy) {
      _stale = true;
      return;
    }
    unawaited(_ask('describe', read: true));
  }

  /// Sends [action]; then shows or edits the file its answer names. A
  /// refusal is said by its code ([trackerWorkflowRefusal]); a read again
  /// ([read]) keeps the line of the last press unless it fails itself, and
  /// takes away the line of a read that failed when it goes through.
  Future<void> _ask(
    String action, {
    String? scope,
    _Then? then,
    bool read = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      if (!read) {
        _line = null;
        _lineFromRead = false;
      }
    });
    String? opened;
    try {
      final state = await widget.call(action, scope: scope);
      if (!mounted) return;
      setState(() {
        _state = state;
        if (_lineFromRead) {
          _line = null;
          _lineFromRead = false;
        }
      });
      if (then != null) opened = state.path;
    } on Object catch (error) {
      if (!mounted) return;
      final words = AppLocalizations.of(context)!;
      setState(() {
        _line = read
            ? words.trackerWorkflowUnread(trackerRefusalReason(words, error))
            : trackerWorkflowRefusal(words, error, widget.scope);
        _lineFromRead = read;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // The change went through whether the file opens or not.
    if (opened != null && then != null && mounted) await _open(opened, then);
    if (_stale && mounted) {
      _stale = false;
      await _ask('describe', read: true);
    }
  }

  /// Shows or edits [path], as [then] says; a failure is its own line, not
  /// a refused change.
  Future<void> _open(String path, _Then then) async {
    try {
      switch (then) {
        case _Then.view:
          await widget.viewFile?.call(path);
        case _Then.edit:
          await widget.editFile?.call(path);
      }
    } on Object catch (error) {
      if (!mounted) return;
      final words = AppLocalizations.of(context)!;
      setState(() {
        _line = words.trackerWorkflowOpenFailed(
          trackerRefusalReason(words, error),
        );
        _lineFromRead = false;
      });
    }
  }

  /// Asks [title] with [body] first; sends [action] only on yes.
  Future<void> _askFirst(
    String title,
    String body,
    String confirm,
    String action, {
    String? scope,
  }) async {
    final yes = await confirmTrackerWorkflow(
      context,
      title: title,
      body: body,
      confirm: confirm,
    );
    if (yes && mounted) await _ask(action, scope: scope);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = _state;
    final view = widget.viewFile;
    final edit = widget.editFile;
    final small = theme.textTheme.bodySmall;
    final buttons = <Widget>[];
    if (state != null) {
      switch (widget.scope) {
        case TrackerWorkflowScope.user:
          buttons.addAll([
            OutlinedButton(
              onPressed: acted(
                const Act(OwnerAction.workflowPress, what: ActOf.editUser),
                _busy || edit == null
                    ? null
                    : () => _ask('edit_user', then: _Then.edit),
              ),
              child: Text(words.trackerWorkflowEdit),
            ),
            TextButton(
              onPressed: acted(
                const Act(OwnerAction.workflowPress, what: ActOf.viewStandard),
                _busy || view == null
                    ? null
                    : () => _ask('show_standard', then: _Then.view),
              ),
              child: Text(words.trackerWorkflowViewStandard),
            ),
            if (!state.has('user'))
              OutlinedButton(
                onPressed: acted(
                  const Act(OwnerAction.workflowPress, what: ActOf.copyUser),
                  _busy || edit == null
                      ? null
                      : () => _ask('copy_user', then: _Then.edit),
                ),
                child: Text(words.trackerWorkflowCopyFull),
              ),
            TextButton(
              onPressed: acted(
                const Act(OwnerAction.workflowPress, what: ActOf.viewEffective),
                _busy || view == null
                    ? null
                    : () => _ask('show_effective', then: _Then.view),
              ),
              child: Text(words.trackerWorkflowViewEffective),
            ),
            if (state.has('user'))
              TextButton(
                onPressed: acted(
                  const Act(OwnerAction.workflowPress, what: ActOf.resetUser),
                  _busy
                      ? null
                      : () => _askFirst(
                          words.trackerWorkflowRestoreTitle,
                          words.trackerWorkflowRestoreBody,
                          words.trackerWorkflowRestoreConfirm,
                          'reset_user',
                        ),
                ),
                child: Text(words.trackerWorkflowRestore),
              ),
          ]);
        case TrackerWorkflowScope.project:
          final own = state.fileOf('project');
          if (own == null || !own.exists) {
            buttons.addAll([
              OutlinedButton(
                onPressed: acted(
                  const Act(
                    OwnerAction.workflowPress,
                    what: ActOf.extendProject,
                  ),
                  _busy || edit == null
                      ? null
                      : () => _ask('extend_project', then: _Then.edit),
                ),
                child: Text(words.trackerWorkflowExtend),
              ),
              OutlinedButton(
                onPressed: acted(
                  const Act(
                    OwnerAction.workflowPress,
                    what: ActOf.copyToProject,
                  ),
                  _busy
                      ? null
                      : () => _ask('copy_to_project', then: _Then.edit),
                ),
                child: Text(words.trackerWorkflowCopyFull),
              ),
            ]);
          } else {
            buttons.addAll([
              OutlinedButton(
                onPressed: acted(
                  const Act(OwnerAction.workflowPress, what: ActOf.open),
                  _busy || view == null
                      ? null
                      : () => unawaited(_open(own.path, _Then.view)),
                ),
                child: Text(words.trackerWorkflowOpen),
              ),
              TextButton(
                onPressed: acted(
                  const Act(
                    OwnerAction.workflowPress,
                    what: ActOf.forgetProject,
                  ),
                  _busy
                      ? null
                      : () => _askFirst(
                          words.trackerWorkflowForgetTitle,
                          words.trackerWorkflowForgetBody,
                          words.trackerWorkflowForgetConfirm,
                          'forget_project',
                        ),
                ),
                child: Text(words.trackerWorkflowForget),
              ),
            ]);
          }
          buttons.add(
            TextButton(
              onPressed: acted(
                const Act(OwnerAction.workflowPress, what: ActOf.viewEffective),
                _busy || view == null
                    ? null
                    : () => _ask('show_effective', then: _Then.view),
              ),
              child: Text(words.trackerWorkflowViewEffective),
            ),
          );
      }
    }
    // The file a newer standard is offered over is the one the helper calls
    // outdated: under an addition that is its base, not the addition. An
    // answer that says only «newer» means the copy that applies.
    final replaced =
        state?.outdated ??
        (state != null && state.standardIsNewer
            ? (state.origin == 'project' ? 'project' : 'user')
            : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (state != null)
          Text(
            state.base == null
                ? words.trackerWorkflowOrigin(state.origin)
                : words.trackerWorkflowOriginExtends(switch ((
                    state.origin,
                    state.base,
                  )) {
                    ('user', 'standard') => 'userOverStandard',
                    ('project', 'user') => 'projectOverUser',
                    _ => 'other',
                  }),
          ),
        if (state != null)
          for (final problem in state.problems)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                words.trackerWorkflowProblem(
                  _fileWords(words, problem),
                  problem.line,
                  problem.message,
                ),
                style: small?.copyWith(color: theme.colorScheme.error),
              ),
            ),
        if (state != null) ..._warningLines(state, words, small),
        if (replaced != null) ...[
          const SizedBox(height: 8),
          Text(words.trackerWorkflowNewer, style: small),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: acted(
                  const Act(
                    OwnerAction.workflowPress,
                    what: ActOf.viewStandard,
                  ),
                  _busy || view == null
                      ? null
                      : () => _ask('show_standard', then: _Then.view),
                ),
                child: Text(words.trackerWorkflowView),
              ),
              TextButton(
                onPressed: acted(
                  const Act(OwnerAction.workflowPress, what: ActOf.replaceUser),
                  _busy
                      ? null
                      : () => _askFirst(
                          words.trackerWorkflowReplaceTitle,
                          words.trackerWorkflowReplaceBody(replaced),
                          words.trackerWorkflowReplaceConfirm,
                          'replace_with_standard',
                          scope: replaced,
                        ),
                ),
                child: Text(words.trackerWorkflowReplace),
              ),
            ],
          ),
        ],
        if (buttons.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: buttons),
        ],
        if (_line case final line?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              line,
              style: small?.copyWith(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}

/// The most warning lines the card shows; the rest is counted.
const _shownWarnings = 5;

/// What the files are read with despite, under the problems: a stage
/// the addition names that the base lacks is how a typo in an `id` shows.
List<Widget> _warningLines(
  TrackerWorkflowState state,
  AppLocalizations words,
  TextStyle? style,
) {
  final warnings = state.warnings;
  return [
    for (final warning in warnings.take(_shownWarnings))
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          words.trackerWorkflowWarning(
            _fileWords(words, warning),
            warning.line,
            warning.message,
          ),
          style: style,
        ),
      ),
    if (warnings.length > _shownWarnings)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          words.trackerWorkflowMoreWarnings(warnings.length - _shownWarnings),
          style: style,
        ),
      ),
  ];
}

/// The file [issue] is of, in the owner's words: a workflow file by its
/// origin, a file of types by its name too (task 424).
String _fileWords(AppLocalizations words, TrackerWorkflowProblem issue) =>
    switch (issue.name) {
      final name? => words.trackerWorkflowTypeFile(issue.origin, name),
      null => words.trackerWorkflowFile(issue.origin),
    };

/// Why a change of a workflow file did not go through, in the owner's
/// words ([trackerRefusalSaid]), a few of them as they are of this file.
String trackerWorkflowRefusal(
  AppLocalizations words,
  Object error,
  TrackerWorkflowScope scope,
) => words.trackerWorkflowRefused(switch (error) {
  HelperProtocolException(code: 'tracker_exists') =>
    scope == TrackerWorkflowScope.user
        ? words.trackerWorkflowWhyExistsUser
        : words.trackerWorkflowWhyExists,
  HelperProtocolException(code: 'tracker_missing') =>
    words.trackerWorkflowWhyNoTracker,
  HelperProtocolException(code: 'tracker_not_a_file') =>
    words.trackerWorkflowWhyALink,
  _ => trackerRefusalReason(words, error),
});

/// The question before a workflow file is deleted or written over: true
/// only on [confirm] (`tracker-workflow-confirm`).
Future<bool> confirmTrackerWorkflow(
  BuildContext context, {
  required String title,
  required String body,
  required String confirm,
}) async {
  final words = AppLocalizations.of(context)!;
  final yes = await showAppDialog<bool>(
    dialog: ActOf.workflowConfirm,
    context: context,
    builder: (context) => AppDialog(
      title: title,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('tracker-workflow-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirm),
        ),
      ],
      children: [Text(body)],
    ),
  );
  return yes ?? false;
}

/// «Project workflow…» of the tracker block's ⋯: the panel over the
/// project's copy, with «Close». A file shown in a tab of the window closes
/// it, for the tab under it to be seen; one opened anywhere else leaves it
/// standing. How the stages go is the project page's now (task 269).
Future<void> showTrackerWorkflowDialog(
  BuildContext context, {
  required TrackerWorkflowCall call,
  Future<bool> Function(String path)? viewFile,
  Future<void> Function(String path)? editFile,
  Listenable? changes,
  Object? Function()? mark,
}) {
  final words = AppLocalizations.of(context)!;
  return showAppDialog<void>(
    dialog: ActOf.workflowProject,
    context: context,
    builder: (dialog) => AppDialog(
      title: words.trackerWorkflowProjectTitle,
      actions: [
        TextButton(
          key: const Key('tracker-workflow-close'),
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text(words.trackerWorkflowClose),
        ),
      ],
      children: [
        TrackerWorkflowPanel(
          scope: TrackerWorkflowScope.project,
          call: call,
          viewFile: switch (viewFile) {
            final view? => (path) async {
              final inTab = await view(path);
              if (inTab && dialog.mounted) Navigator.of(dialog).pop();
              return inTab;
            },
            null => null,
          },
          editFile: editFile,
          changes: changes,
          mark: mark,
        ),
      ],
    ),
  );
}
