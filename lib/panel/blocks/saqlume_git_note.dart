import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/project_history.dart';
import '../../l10n/app_localizations.dart';
import '../../project/saqlume_folder.dart';
import '../../shared/row_parts.dart';
import '../../tracker/tracker_book.dart';

/// That the git of [project] holds its `.saqlume`, whose own history cannot be
/// kept then, and «Untrack», which takes the folder off that git
/// ([untrackSaqlumeFolder]). The helper reads the git again with the list; a
/// refusal of git is said under the button.
class SaqlumeUntrackNote extends StatefulWidget {
  const SaqlumeUntrackNote({
    super.key,
    required this.project,
    required this.tracker,
    required this.untrack,
  });

  final String project;
  final TrackerBook tracker;
  final SaqlumeFolderUntracker untrack;

  @override
  State<SaqlumeUntrackNote> createState() => _SaqlumeUntrackNoteState();
}

class _SaqlumeUntrackNoteState extends State<SaqlumeUntrackNote> {
  /// While git runs, a second press starts no second one.
  var _untracking = false;

  /// The project git refused; the state may outlive the project shown.
  String? _refused;

  Future<void> _untrack() async {
    if (_untracking) return;
    final SaqlumeUntrackNote(:project, :tracker) = widget;
    setState(() => _refused = null);
    _untracking = true;
    final bool done;
    try {
      done = await widget.untrack(projectOf(project));
    } finally {
      _untracking = false;
    }
    if (!mounted) return;
    if (done) {
      unawaited(tracker.watch(project));
    } else {
      setState(() => _refused = project);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        BlockNote(words.trackerInProjectGit),
        TextButton(
          key: const Key('tracker-untrack'),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            textStyle: theme.textTheme.bodySmall,
          ),
          onPressed: acted(
            const Act(OwnerAction.trackerPress, what: ActOf.untrack),
            () => unawaited(_untrack()),
          ),
          child: Text(words.trackerUntrack),
        ),
        if (_refused == widget.project)
          Text(
            words.trackerUntrackFailed,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
      ],
    );
  }
}
