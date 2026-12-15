import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../l10n/app_localizations.dart';
import 'tracker_model.dart';

// The owner's «Waits on…» of a task (task 135): a dialog with a field of task
// numbers, which the helper checks; its refusal stays under the field.

/// The task numbers typed in [text]: each run of digits once, in the order
/// typed, with `#`, commas and spaces between them; null when something else
/// stands there, or a number is zero.
List<int>? trackerWaitNumbers(String text) {
  if (!RegExp(r'^[\s,#0-9]*$').hasMatch(text)) return null;
  final numbers = <int>[];
  for (final match in RegExp(r'[0-9]+').allMatches(text)) {
    final number = int.tryParse(match[0]!);
    if (number == null || number <= 0) return null;
    if (!numbers.contains(number)) numbers.add(number);
  }
  return numbers;
}

/// Asks which tasks [item] is to wait on and sends them by [send], which
/// answers the helper's refusal or null once it took them. The dialog stays
/// open with the refusal under the field until a list goes through or the
/// owner leaves.
Future<void> trackerAskWaits(
  BuildContext context,
  TrackerItem item,
  Future<String?> Function(List<int> waits) send,
) => showAppDialog<void>(
  dialog: ActOf.itemWait,
  context: context,
  builder: (context) => _WaitDialog(item: item, send: send),
);

class _WaitDialog extends StatefulWidget {
  const _WaitDialog({required this.item, required this.send});

  final TrackerItem item;
  final Future<String?> Function(List<int> waits) send;

  @override
  State<_WaitDialog> createState() => _WaitDialogState();
}

class _WaitDialogState extends State<_WaitDialog> {
  late final _field = TextEditingController(
    text: widget.item.waits.isEmpty
        ? ''
        : trackerTaskNumbers(widget.item.waits).replaceAll('#', ''),
  );
  String? _refused;
  bool _sending = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _wait() async {
    if (_sending) return;
    final words = AppLocalizations.of(context)!;
    final numbers = trackerWaitNumbers(_field.text);
    if (numbers == null || numbers.isEmpty) {
      setState(() => _refused = words.trackerWaitHint);
      return;
    }
    setState(() => _sending = true);
    final refused = await widget.send(numbers);
    if (!mounted) return;
    if (refused == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _sending = false;
      _refused = refused;
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final refused = _refused;
    return AppDialog(
      title: words.trackerWaitTitle(widget.item.number),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const ValueKey('tracker-wait-set'),
          onPressed: _sending ? null : () => _wait(),
          child: Text(words.trackerWaitSet),
        ),
      ],
      children: [
        TextField(
          key: const ValueKey('tracker-wait-field'),
          controller: _field,
          autofocus: true,
          decoration: InputDecoration(hintText: words.trackerWaitHint),
          onSubmitted: (_) => _wait(),
        ),
        if (refused != null) ...[
          const SizedBox(height: 6),
          Text(
            refused,
            key: const ValueKey('tracker-wait-refused'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
      ],
    );
  }
}
