import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../console/project_history.dart';
import '../l10n/app_localizations.dart';
import '../shared/path_names.dart';
import 'tracker_book.dart';

/// Asks the owner, then deletes [project]'s tracker: its folder goes to the
/// Trash ([TrackerBook.remove]). «Tools → Delete the Tracker of …» of the
/// menu bar, for a tracker made by mistake (2026-11-20); in the backlog's ⋯
/// till «"Удалить трекер" перенеси в Инструменты» (the owner, task 125).
/// What went wrong, in the owner's words; none when it went or the owner
/// cancelled.
Future<String?> askToRemoveTracker(
  BuildContext context,
  String project,
  TrackerBook tracker,
) async {
  final words = AppLocalizations.of(context)!;
  final name = pathBaseName(projectOf(project));
  final removes = await showAppDialog<bool>(
    dialog: ActOf.removeTracker,
    context: context,
    builder: (context) => AppDialog(
      title: words.trackerRemoveTitle(name),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('remove-tracker-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.trackerRemoveConfirm),
        ),
      ],
      children: [Text(words.trackerRemoveBody)],
    ),
  );
  if (removes != true) return null;
  try {
    await tracker.remove(project);
    return null;
  } on Object catch (error) {
    final why = switch (error) {
      PlatformException(:final message?) => message,
      _ => '$error',
    };
    return words.trackerRemoveFailed(why);
  }
}
