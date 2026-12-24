import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart' show ActOf;
import '../app/app_dialog.dart';
import '../changes/line_drafts.dart';
import '../l10n/app_localizations.dart';
import 'tracker_book.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerRefusalSaid;

/// The task whose stage [change] accepts, or that it closes as done; null
/// for any other change.
int? _acceptedBy(TrackerChange change) => switch (change) {
  TrackerAcceptStage(:final number) => number,
  TrackerSetStatus(:final number, status: TrackerStatus.done) => number,
  _ => null,
};

/// The owner accepts with [change] a task whose changes they commented on
/// and did not send the comments: asks whether to go on (task 382), before
/// anything else a close asks. True when [change] is to go. Null, and
/// nothing is asked, when there is nothing to ask about.
///
/// The owner's words «accept» to a session are not held: the window does
/// not hear them.
Future<bool>? trackerSendCommentsFirst(
  BuildContext context, {
  required TrackerBook book,
  required String project,
  required TrackerChange change,
}) {
  final number = _acceptedBy(change);
  if (number == null) return null;
  final drafts = book.lineDrafts(project, number);
  if (drafts.ready.isEmpty) return null;
  final words = AppLocalizations.of(context);
  return showAppDialog<bool>(
    dialog: ActOf.lineComments,
    context: context,
    builder: (context) => _CommentsDialog(
      number: number,
      drafts: drafts,
      open: () async {
        final task = await book.task(project, TrackerNumber(number));
        return task.lineComments.comments
            .where((comment) => !comment.closed)
            .length;
      },
      send: () => book.sendLineComments(project, number, words: words),
    ),
  ).then((accept) => accept ?? false);
}

class _CommentsDialog extends StatefulWidget {
  const _CommentsDialog({
    required this.number,
    required this.drafts,
    required this.open,
    required this.send,
  });

  final int number;
  final LineDrafts drafts;

  /// How many of those sent before are open.
  final Future<int> Function() open;
  final Future<void> Function() send;

  @override
  State<_CommentsDialog> createState() => _CommentsDialogState();
}

class _CommentsDialogState extends State<_CommentsDialog> {
  /// Fixed while it is asked: those sent leave the drafts at once.
  late final _count = widget.drafts.ready.length;
  int _open = 0;
  bool _sending = false;
  String? _refused;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final int open;
    try {
      open = await widget.open();
    } on Object {
      // The question stands without them.
      return;
    }
    if (mounted) setState(() => _open = open);
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _refused = null;
    });
    try {
      await widget.send();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _refused = trackerRefusalSaid(AppLocalizations.of(context), error);
      });
      return;
    }
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final refused = _refused;
    return AppDialog(
      key: const ValueKey('comments-first-dialog'),
      title: words.lineCommentsFirstTitle(_count, widget.number),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        TextButton(
          key: const ValueKey('comments-first-without'),
          onPressed: _sending ? null : () => Navigator.of(context).pop(true),
          child: Text(words.lineCommentsFirstWithout(_count)),
        ),
        FilledButton(
          key: const ValueKey('comments-first-send'),
          onPressed: _sending ? null : () => unawaited(_send()),
          child: Text(words.lineCommentsFirstSend),
        ),
      ],
      children: [
        Text(
          [
            words.lineCommentsFirstUnseen(_count),
            if (_open > 0) words.lineCommentsFirstOpen(_open),
          ].join(' '),
        ),
        if (refused != null) ...[
          const SizedBox(height: 8),
          Text(
            refused,
            key: const ValueKey('comments-first-refused'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }
}
