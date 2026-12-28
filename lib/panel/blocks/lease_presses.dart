import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../core/model/device_lease.dart';
import '../../core/model/helper_numbers.dart';
import '../../l10n/app_localizations.dart';
import '../compact_block.dart';
import 'agent_marks.dart';

/// The presses on a held phone, as its card has them in the devices block and
/// in the block of the device queues.
///
/// A live session's phone has the three ways to take it back
/// (`rowActionSeizeLease`, `rowActionHandOverLease`,
/// `rowActionHandOverToQueue`), and the first alone while a hand-over runs: the
/// owner may still change his mind and take it now. The owner's own lease, a
/// session that ended (nobody is left to finish) and a panel that wired none of
/// the three have the plain release.
///
/// [press] makes a button's press of an act, or nothing while a press on the
/// phone is on its way: the button then rests.
List<Widget> leasePresses(
  BuildContext context,
  DeviceLease lease, {
  required VoidCallback? Function(VoidCallback act) press,
  required VoidCallback? onDrop,
  required VoidCallback? onSeize,
  required void Function(HandoverTarget to)? onHandOver,
}) {
  final words = AppLocalizations.of(context)!;
  final ink = Theme.of(context).colorScheme.onSurfaceVariant;
  Widget button(
    String key,
    ActOf what,
    AgentSign sign,
    String tip,
    VoidCallback act,
  ) => RowAction.sign(
    key: Key('$key-${lease.device}'),
    sign: AgentMark(sign, color: ink),
    tooltip: tip,
    act: Act(OwnerAction.devicePress, what: what),
    onPressed: press(act),
  );
  final live = switch (lease.holder) {
    SessionHolder(:final live) => live,
    OwnerHolder() => false,
  };
  if (!live || onSeize == null || onHandOver == null) {
    return [
      if (onDrop != null)
        button(
          'lease-drop',
          ActOf.leaseDrop,
          AgentSign.padlockCrossed,
          words.rowActionReleaseLease,
          onDrop,
        ),
    ];
  }
  final handover = HelperNumbers.of(context, HelperNumber.handoverMinutes);
  return [
    button(
      'lease-seize',
      ActOf.leaseSeize,
      AgentSign.padlockSolid,
      words.rowActionSeizeLease,
      onSeize,
    ),
    if (lease.handover == null) ...[
      button(
        'lease-hand-over',
        ActOf.leaseHandOver,
        AgentSign.hourglass,
        words.rowActionHandOverLease(handover),
        () => onHandOver(HandoverTarget.owner),
      ),
      button(
        'lease-release-after',
        ActOf.leaseToQueue,
        AgentSign.padlockCrossed,
        words.rowActionHandOverToQueue(handover),
        () => onHandOver(HandoverTarget.queue),
      ),
    ],
  ];
}
