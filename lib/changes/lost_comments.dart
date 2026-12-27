import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../core/model/helper_numbers.dart';
import '../l10n/app_localizations.dart';
import '../panel/compact_block.dart' show quietIn;
import 'line_comment_card.dart' show lineCommentPlace;
import 'line_drafts.dart';
import 'line_place.dart';

/// Shows the owner's comments on what sessions changed that were never sent
/// and whose changes are kept no more (task 453): to copy them all, or to
/// delete them. True once they are deleted.
Future<bool> showLostComments(
  BuildContext context,
  List<LineDrafts> lost,
) async {
  final comments = [for (final drafts in lost) ...drafts.written];
  // Its place gone with the changes, more words to one sent has none.
  String whereOf(AppLocalizations words, LinePlace? place) => place == null
      ? ''
      : '${place.file.replaceFirst('task:', '')}, '
            '${lineCommentPlace(words, place)}';
  final deletes = await showAppDialog<bool>(
    context: context,
    dialog: ActOf.lineComments,
    builder: (context) {
      final words = AppLocalizations.of(context)!;
      final theme = Theme.of(context);
      final small = theme.textTheme.bodySmall;
      return AppDialog(
        title: words.lineCommentsLost(comments.length),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(words.stopClose),
          ),
          TextButton(
            key: const ValueKey('lost-comments-delete'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.lineCommentsLostDelete),
          ),
          FilledButton(
            key: const ValueKey('lost-comments-copy'),
            onPressed: () {
              unawaited(
                Clipboard.setData(
                  ClipboardData(
                    text: [
                      for (final draft in comments)
                        [
                          if (whereOf(words, draft.place) case final where
                              when where.isNotEmpty)
                            where,
                          draft.text,
                        ].join('\n'),
                    ].join('\n\n'),
                  ),
                ),
              );
              Navigator.of(context).pop(false);
            },
            child: Text(words.lineCommentsCopy),
          ),
        ],
        children: [
          Text(
            words.lineCommentsLostBody(
              HelperNumbers.of(context, HelperNumber.summaryKeptDays),
            ),
          ),
          for (final draft in comments) ...[
            const SizedBox(height: 10),
            if (whereOf(words, draft.place) case final where
                when where.isNotEmpty)
              Text(where, style: quietIn(theme, small, null)),
            Text(draft.text),
          ],
        ],
      );
    },
  );
  if (deletes != true) return false;
  for (final drafts in lost) {
    drafts.forget();
  }
  return true;
}
