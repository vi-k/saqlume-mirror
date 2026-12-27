import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../l10n/app_localizations.dart';

/// Asks the owner before queue [name] of a project is removed (task 544):
/// there is no way to bring it back from the window. The focus goes to the
/// way out. True when the owner agreed.
Future<bool> askQueueRemove(
  BuildContext context, {
  required String name,
}) async {
  final agreed = await showAppDialog<bool>(
    dialog: ActOf.queueRemove,
    context: context,
    builder: (context) {
      final words = AppLocalizations.of(context)!;
      final theme = Theme.of(context);
      return AppDialog(
        title: words.queueRemoveTitle(name),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.queueRemove),
          ),
        ],
        children: [Text(words.queueRemoveBody(name))],
      );
    },
  );
  return agreed ?? false;
}
