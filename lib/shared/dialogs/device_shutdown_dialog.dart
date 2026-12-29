import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_dialog.dart';
import '../../app/formatting.dart';
import '../../core/model/device_lease.dart';
import '../../l10n/app_localizations.dart';

/// Asks the owner before a simulator or an emulator is turned off (task 606):
/// whose it is and until when, the runs its holder has going, and who gets it
/// next. [name] is what it is called with its kind, «simulator iPhone 17».
///
/// The question follows the lease while it is open, and what comes back is the
/// lease it named as the owner agreed: the helper refuses once another stands
/// there. Null for the way out. [runsOf] names the runs a session of that row
/// has going, on the device or not, and [isOn] says whether the device still runs.
Future<({DeviceLease? lease})?> askDeviceShutDown(
  BuildContext context,
  AppController controller, {
  required String device,
  required String name,
  required List<String> Function(String session) runsOf,
  required bool Function() isOn,
}) => showAppDialog<({DeviceLease? lease})>(
  dialog: ActOf.shutDown,
  context: context,
  builder: (context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => _ShutDownDialog(
      name: name,
      lease: controller.snapshot?.deviceLeases[device],
      runsOf: runsOf,
      isOn: isOn(),
    ),
  ),
);

class _ShutDownDialog extends StatelessWidget {
  const _ShutDownDialog({
    required this.name,
    required this.lease,
    required this.runsOf,
    required this.isOn,
  });

  final String name;
  final DeviceLease? lease;
  final List<String> Function(String session) runsOf;
  final bool isOn;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final lease = this.lease;
    final facts = <String>[
      if (!isOn)
        words.shutDownGone
      else ...[
        if (lease == null)
          words.shutDownNobodys
        else
          switch (lease.holder) {
            OwnerHolder() => words.shutDownYours(
              formatClockTimeAhead(words, lease.until, now: clock.now()),
            ),
            final SessionHolder holder => words.shutDownHeld(
              leaseHolderName(words, holder),
              formatClockTimeAhead(words, lease.until, now: clock.now()),
            ),
          },
        if (lease?.holder case final SessionHolder holder)
          if (holder.rowId case final id?)
            if (runsOf(id) case final runs when runs.isNotEmpty)
              words.shutDownHeldRuns(
                runs.length,
                leaseHolderName(words, holder),
                runs.join(', '),
              ),
        if (_next(lease) case final next?)
          words.shutDownNext(leaseHolderName(words, next)),
      ],
    ];
    return AppDialog(
      title: words.shutDownTitle(name),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('shut-down-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: isOn
              ? () => Navigator.of(context).pop((lease: lease))
              : null,
          child: Text(words.shutDownConfirm),
        ),
      ],
      children: [
        for (final (index, fact) in facts.indexed) ...[
          if (index > 0) const SizedBox(height: 8),
          Text(fact),
        ],
      ],
    );
  }

  /// The first in the line: the device is its once it is off.
  static SessionHolder? _next(DeviceLease? lease) {
    for (final waiter in lease?.waiting ?? const <LeaseWaiterView>[]) {
      if (waiter.holder case final SessionHolder session) return session;
    }
    return null;
  }
}
