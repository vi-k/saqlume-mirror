import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../core/ipc/helper_client.dart' show HelperProtocolException;
import '../l10n/app_localizations.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerRefusalSaid;
import 'tracker_row_parts.dart' show TrackerTypeGlyph, trackerTypeName;

/// One `tracker_workflow` request about taking a type away: [action]
/// `type_use` or `drop_type` with its [fields]; answers what the helper
/// said. Refusals are thrown as [HelperProtocolException].
typedef TrackerTypeDropCall = Future<Map<String, Object?>> Function(
  String action,
  Map<String, Object?> fields,
);

/// What taking a type away would do, as the helper's `type_use` says it
/// (task 534).
final class TrackerTypeUse {
  const TrackerTypeUse({
    required this.live,
    required this.closed,
    required this.erases,
    required this.nextDefault,
    required this.targets,
  });

  factory TrackerTypeUse.fromJson(Map<String, Object?> json) {
    int count(Object? value) => (value as num?)?.toInt() ?? 0;
    return TrackerTypeUse(
      live: count(json['live']),
      closed: count(json['closed']),
      erases: json['erases'] == true,
      nextDefault: TrackerTypeKey.fromWire(json['next_default']),
      targets: [
        for (final target in json['targets'] as List<Object?>? ?? const [])
          if (target is Map<String, Object?>)
            if (TrackerTypeKey.fromWire(target['key']) case final key?)
              (
                key: key,
                stages: count(target['stages']),
                fields: count(target['fields']),
              ),
      ],
    );
  }

  /// The tasks not closed that have the type, and the closed ones.
  final int live;
  final int closed;

  /// Whether the type's own file goes too.
  final bool erases;

  /// The type new tasks get in its place, null when it was not theirs.
  final TrackerTypeKey? nextDefault;

  /// The types the tasks may take: how many of them stand on a stage it has
  /// not, and how many have a value of a field it does not show.
  final List<({TrackerTypeKey key, int stages, int fields})> targets;
}

/// Asks whether to take [type] out of the choice of [workflow]'s project,
/// and which type its open tasks are to get, and does it (task 534).
Future<void> showTrackerTypeDropDialog(
  BuildContext context, {
  required TrackerWorkflowRef workflow,
  required TrackerTypeInfo type,
  required TrackerTypeDropCall call,
}) => showAppDialog<bool>(
  dialog: ActOf.typeDrop,
  context: context,
  builder: (context) =>
      TrackerTypeDropDialog(workflow: workflow, type: type, call: call),
);

class TrackerTypeDropDialog extends StatefulWidget {
  const TrackerTypeDropDialog({
    super.key,
    required this.workflow,
    required this.type,
    required this.call,
  });

  final TrackerWorkflowRef workflow;
  final TrackerTypeInfo type;
  final TrackerTypeDropCall call;

  @override
  State<TrackerTypeDropDialog> createState() => _TrackerTypeDropDialogState();
}

class _TrackerTypeDropDialogState extends State<TrackerTypeDropDialog> {
  /// What the helper said of the type, null till it does.
  TrackerTypeUse? _use;

  /// The type the owner gives the open tasks.
  TrackerTypeKey? _to;

  var _sending = false;
  String? _refused;

  String get _key => widget.type.key.key;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  /// Asks the helper what the type is used by; a refusal said already stays
  /// over the answer.
  Future<void> _ask() async {
    try {
      final answer = await widget.call('type_use', {'key': _key});
      if (!mounted) return;
      setState(() {
        final use = _use = TrackerTypeUse.fromJson(answer);
        final keys = [for (final target in use.targets) target.key];
        // The only one left is no choice; one of several is the owner's.
        if (keys.length == 1) {
          _to = keys.single;
        } else if (!keys.contains(_to)) {
          _to = null;
        }
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _use = null;
        _refused = trackerRefusalSaid(AppLocalizations.of(context), error);
      });
    }
  }

  bool get _ready => switch (_use) {
    final use? => !_sending && (use.live == 0 || _to != null),
    null => false,
  };

  Future<void> _send() async {
    final use = _use;
    if (use == null || !_ready) return;
    setState(() {
      _sending = true;
      _refused = null;
    });
    try {
      await widget.call('drop_type', {
        'key': _key,
        'to': use.live == 0 ? null : _to?.key,
        'erase': use.erases,
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () =>
            _refused = trackerRefusalSaid(AppLocalizations.of(context), error),
      );
      // A task of the type came meanwhile: the question is another now.
      if (error case HelperProtocolException(code: 'tracker_type_in_use')) {
        await _ask();
      }
      if (mounted) setState(() => _sending = false);
      return;
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final workflow = widget.workflow;
    final name = widget.type.name;
    final use = _use;
    final target = use?.targets.where((each) => each.key == _to).firstOrNull;
    final lines = <String>[
      if (use != null) ...[
        if (use.live > 0 && target != null) ...[
          if (target.stages > 0) words.trackerTypeDropStages(target.stages),
          if (target.fields > 0) words.trackerTypeDropFields(target.fields),
        ],
        if (use.nextDefault case final next?)
          words.trackerTypeDropDefault(trackerTypeName(words, workflow, next)),
        if (use.erases) words.trackerTypeDropErases('types/$_key.md'),
        // What stays of the type, in one paragraph.
        [
          if (use.closed > 0) words.trackerTypeDropClosed(use.closed, name),
          // A key no file gives has nothing to come back to.
          if (!use.erases && !widget.type.missing)
            use.live > 0
                ? words.trackerTypeDropBackAlone(use.live)
                : words.trackerTypeDropBack,
        ].join(' '),
      ],
    ];
    return AppDialog(
      title: words.trackerTypeDropTitle(name),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const ValueKey('tracker-type-drop'),
          style: _ready
              ? FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                )
              : null,
          onPressed: acted(
            Act(
              OwnerAction.workflowPress,
              what: ActOf.typeDrop,
              toType: use?.live == 0 ? null : _to,
            ),
            _ready ? () => unawaited(_send()) : null,
          ),
          child: Text(words.settingsRemove),
        ),
      ],
      children: [
        if (use != null && use.live > 0) ...[
          Text(words.trackerTypeDropAsk(use.live)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final target in use.targets)
                ChoiceChip(
                  key: ValueKey('tracker-type-drop-to-${target.key.key}'),
                  visualDensity: VisualDensity.compact,
                  showCheckmark: false,
                  avatar: TrackerTypeGlyph(
                    type: target.key,
                    workflow: workflow,
                    size: 14,
                  ),
                  label: Text(trackerTypeName(words, workflow, target.key)),
                  selected: target.key == _to,
                  onSelected: _sending
                      ? null
                      : (_) {
                          act(
                            Act(
                              OwnerAction.workflowPress,
                              what: ActOf.type,
                              toType: target.key,
                            ),
                          );
                          setState(() => _to = target.key);
                        },
                ),
            ],
          ),
          const SizedBox(height: 4),
        ],
        for (final line in lines)
          if (line.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(line, style: small),
            ),
        if (_refused case final refused?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              refused,
              key: const ValueKey('tracker-type-drop-refused'),
              style: small?.copyWith(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}
