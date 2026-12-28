import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/hook_state.dart';
import '../../core/model/incident.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/rules/rule_copy.dart';
import '../compact_block.dart';
import 'agent_marks.dart';

/// What the rules have open right now.
///
/// The rule that opened it in the row, and the sentence it wrote under the
/// pointer: a sentence does not fit a column this narrow, and the rule name is
/// enough to know whether this is the thing the owner already knows about. The
/// owner asked for the sentence within reach all the same — the dashboard is
/// a window away, and «forgotten process in an agent's tree» says which rule,
/// not which process.
///
/// The name it is called by, not the identifier it travels as. The catalogue
/// that names the rules in the owner's language already exists — the dashboard
/// and the settings page both read it — and the panel was the one place still
/// showing him `memory_pressure`. An identifier this build has no name for is
/// shown as it came, which is better than an empty row.
///
/// Its rows are live under the pointer: incidents open and close seldom, and
/// the owner's word of 2026-11-09 left the holding of rows to the processes
/// alone.
///
/// A block of the Health tab, first there by default, carried and folded as
/// any other: «происшествия из панели агентов перенеси отдельным блоком
/// в Здоровье. блок можно как и другие переносить и разворачивать» (the
/// owner, 2026-11-11). From 2026-11-06 it stood over the agents, always in
/// sight; the status bar says the count now, and its press opens this block.
/// While none is open it says so in a line, as the agents' and the devices'
/// blocks do: «пусть в происшествиях будет написано, что нет происшествий»
/// (the owner, 2026-11-11). Its heading has no count since that night: the
/// status bar says how many.
/// See `docs/records/2026-11-06-right-panel-tabs-design.md`.
class IncidentsBlock extends StatefulWidget {
  const IncidentsBlock({
    super.key,
    required this.incidents,
    this.unshownHooks = const [],
    this.hooksNeedRepair = false,
    this.onHover,
    this.onHoverHook,
    this.onHoverRepair,
    this.onRepairHooks,
    this.onOpenHooks,
    this.hookFolders = const [],
    this.home = '',
    this.onHoverHookFolder,
    this.onDeclineHookFolder,
    this.onOpenIncident,
  });

  final List<Incident> incidents;

  /// Agents whose hook will not run until the owner trusts it in the agent
  /// itself — Codex's `/hooks`. No rule opened these and the helper stores
  /// nothing about them: they come from the answer about hook configurations.
  /// They stand here because the banner that says it comes and goes before
  /// the owner has read it, and this is where he looks for what needs him.
  final List<AgentVendor> unshownHooks;

  /// Whether a press would repair the agents' hooks. One row for all of them:
  /// the bridge is one file, and one press writes every standing
  /// configuration again. It stands here for the reason the unshown hook
  /// does — the settings page, which said it alone, is a page nobody opens
  /// on the day it becomes true.
  final bool hooksNeedRepair;

  /// The pointer came over a row, or left every row. The card that says what
  /// the incident was stands beside the side, with the agent's.
  final void Function(Incident? incident, Rect row)? onHover;

  /// The same for a hook row.
  final void Function(AgentVendor? vendor, Rect row)? onHoverHook;

  /// The same for the repair row.
  final void Function(bool inside, Rect row)? onHoverRepair;

  /// The press on the repair row. On the row rather than in the card: the card
  /// beside the side has no buttons for a hook row, and the press is the row's
  /// own.
  final VoidCallback? onRepairHooks;

  /// The agents' folders of settings of their own with no hooks of saqlume's
  /// ([AppController.hookFoldersOffered], task 590), and the owner's home,
  /// which their paths are said from.
  final List<HookState> hookFolders;
  final String home;
  final void Function(HookState? folder, Rect row)? onHoverHookFolder;

  /// The × on such a row: hooks are not wanted there.
  final void Function(HookState folder)? onDeclineHookFolder;

  /// A click on the repair row anywhere but its wrench: where the hooks are
  /// said, rather than the section of this block. No rule opened that row, and
  /// the alerts page has nothing about it (the owner's word, 2026-10-05).
  final VoidCallback? onOpenHooks;

  /// A press on an incident's row: the Alerts page, at that incident; and on
  /// the line saying there are none, with null: the page, at its top. «при
  /// нажатии на происшествие переходи на соответствующее происшествие.
  /// также и при нажатии на "Происшествий нет" тоже переходи» (the owner,
  /// 2026-11-12). A hook's row opens where the hooks are said, as the
  /// repair row does: the Alerts page has nothing about it.
  final void Function(Incident? incident)? onOpenIncident;

  @override
  State<IncidentsBlock> createState() => _IncidentsBlockState();
}

class _IncidentsBlockState extends State<IncidentsBlock> {
  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return _rows(words, widget.onHover, widget.onHoverHook);
  }

  Widget _rows(
    AppLocalizations words,
    void Function(Incident?, Rect)? onHover,
    void Function(AgentVendor?, Rect)? onHoverHook,
  ) {
    final onRepairHooks = widget.onRepairHooks;
    final rows = <CompactEntry>[
      for (final incident in widget.incidents)
        CompactRow(
          // Newest first, so an incident opening moves every row below it.
          key: ValueKey('incident-row-${incident.id}'),
          label: ruleCopy(words)[incident.ruleId]?.title ?? incident.ruleId,
          onTap: acted(
            const Act(OwnerAction.alertPress, what: ActOf.open),
            switch (widget.onOpenIncident) {
              final open? => () => open(incident),
              null => null,
            },
          ),
          onHover: onHover == null
              ? null
              : (inside, row) => onHover(inside ? incident : null, row),
          // The bot's own light, by the owner's request: he reads the two in
          // turn and wanted one to look like the other.
          mark: severityMarkWidget(
            incident.severity,
            key: Key('incident-${incident.id}'),
          ),
        ),
      // After the rules' rows: those are ordered by the moment they opened,
      // and a hook has no such moment to take its place by. The repair
      // first: its press can be what leaves a hook waiting to be shown.
      if (widget.hooksNeedRepair)
        CompactRow(
          key: const ValueKey('hook-repair-row'),
          label: words.panelHooksNeedRepair,
          onHover: widget.onHoverRepair,
          onTap: acted(
            const Act(OwnerAction.alertPress, what: ActOf.hooks),
            widget.onOpenHooks,
          ),
          mark: severityMarkWidget(
            IncidentSeverity.warning,
            key: const Key('hook-repair'),
          ),
          trailing: switch (onRepairHooks) {
            // The wrench the iPhone's preparation wears: one thing done to
            // set something right, one sign for it in the whole panel.
            final repair? => RowAction.sign(
              key: const Key('hook-repair-press'),
              sign: AgentMark(
                AgentSign.wrench,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              tooltip: words.rowActionRepairHooks,
              act: const Act(OwnerAction.alertPress, what: ActOf.hooksRepair),
              onPressed: repair,
            ),
            null => null,
          },
        ),
      for (final vendor in widget.unshownHooks)
        CompactRow(
          key: ValueKey('hook-row-${vendor.name}'),
          label: words.panelHookAwaitsTrust(vendorLabel(words, vendor)),
          onTap: acted(
            const Act(OwnerAction.alertPress, what: ActOf.hooks),
            widget.onOpenHooks,
          ),
          onHover: onHoverHook == null
              ? null
              : (inside, row) => onHoverHook(inside ? vendor : null, row),
          mark: severityMarkWidget(
            IncidentSeverity.warning,
            key: Key('hook-${vendor.name}'),
          ),
        ),
      for (final folder in widget.hookFolders)
        CompactRow(
          key: ValueKey(('hook-folder-row', folder.vendor, folder.folder)),
          label: words.panelHookFolderBare(
            formatHomePath(folder.folder!, home: widget.home),
          ),
          onTap: acted(
            const Act(OwnerAction.alertPress, what: ActOf.hooks),
            widget.onOpenHooks,
          ),
          onHover: switch (widget.onHoverHookFolder) {
            final hover? => (inside, row) => hover(inside ? folder : null, row),
            null => null,
          },
          mark: severityMarkWidget(
            IncidentSeverity.warning,
            key: Key('hook-folder-${folder.folder}'),
          ),
          trailing: switch (widget.onDeclineHookFolder) {
            final decline? => RowAction.sign(
              key: Key('hook-folder-decline-${folder.folder}'),
              sign: AgentMark(
                AgentSign.cross,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              tooltip: words.rowActionHookFolderDecline,
              act: const Act(OwnerAction.alertPress, what: ActOf.dismiss),
              onPressed: () => decline(folder),
            ),
            null => null,
          },
        ),
    ];
    // No count on the heading: the rows are the count, the line under it
    // says none, and the status bar says how many. «счётчик происшествий
    // в блоке теперь не нужен» (the owner, 2026-11-11).
    return CompactBlock(
      title: words.sectionAlerts,
      empty: words.compactNoIncidents,
      onEmptyPress: switch (widget.onOpenIncident) {
        final open? => () => open(null),
        null => null,
      },
      rows: rows,
    );
  }
}
