import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_dialog.dart';
import '../../app/dashboard_section.dart';
import '../../app/formatting.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/sleep_state.dart';
import '../../core/model/snapshot.dart';
import '../../core/platform/platform_keys.dart';
import '../../core/platform/system_parts.dart';
import '../../l10n/app_localizations.dart';
import '../../panel/blocks/agent_marks.dart';
import '../../shared/charts/chart_cursor.dart';
import '../../shared/charts/machine_lanes.dart';
import '../../shared/charts/metric_chart.dart';
import '../../shared/charts/state_chart.dart';
import '../../shared/section_page.dart';

/// What the machine is doing right now, and what it has been doing all day.
///
/// The page the compact panel opens most often, and the reason a section is not
/// address enough: three of the panel's blocks are drawn here, and the one the
/// owner clicked can be a screen down. Each of them is marked, and a click that
/// named a place scrolls to it.
class OverviewPage extends StatefulWidget {
  const OverviewPage({super.key, required this.controller});

  final AppController controller;

  /// What the page draws of [controller], compared by `==`: the readings,
  /// new at every snapshot, which is what the page is for, how old they are
  /// in words, the charts, and the place it is opened at.
  static Object shownOf(BuildContext context, AppController controller) => (
    snapshot: controller.snapshot,
    age: formatAge(
      AppLocalizations.of(context)!,
      controller.snapshotAge ?? Duration.zero,
    ),
    charts: controller.chartsDrawnFrom,
    bands: controller.loadBands,
    anchor: controller.anchor,
    asks: controller.pageAsks,
  );

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  /// How many clock labels a full-width chart has room for. Eight, which is
  /// what it was before memory took half the line.
  static const labelsAcross = 8;

  /// The places this page holds, by the name the panel uses for them.
  final _places = {
    for (final anchor in DashboardAnchor.values) anchor: GlobalKey(),
  };

  /// Scrolls to the place the owner asked for, once, after the frame that drew
  /// it. Called from `build` because that is where the address is read, and the
  /// scrolling itself has to wait for the layout it scrolls through.
  ///
  /// The address is given up only once it has been used. This page is drawn
  /// from a snapshot, and a window that has not had one yet shows a line of
  /// text holding none of the places: reading the address there and marking it
  /// shown left the owner at the top of a page that arrived a moment later,
  /// which used to leave a click in the panel without its destination.
  void _goToTheAnchorIfAsked() {
    final anchor = widget.controller.anchor;
    if (anchor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final place =
          _places[anchor == DashboardAnchor.machine
                  ? DashboardAnchor.thermal
                  : anchor]
              ?.currentContext;
      // Nothing drawn under that name yet. The address stands, and the build
      // that does draw it will ask again.
      if (place == null) return;
      widget.controller.anchorShown();
      Scrollable.ensureVisible(
        place,
        duration: const Duration(milliseconds: 200),
        alignment: 0.1,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _goToTheAnchorIfAsked();
    final controller = widget.controller;
    final words = AppLocalizations.of(context)!;
    final snapshot = controller.snapshot;
    if (snapshot == null) {
      return SectionPage(
        title: words.sectionOverview,
        scrollKey: const PageStorageKey('overview-scroll'),
        children: [EmptySectionNote(words.overviewEmpty)],
      );
    }
    final host = snapshot.host;
    final theme = Theme.of(context);
    final agents = snapshot.agents;
    final series = controller.chartSeries;
    return ChartCursorScope(
      child: SectionPage(
        title: words.sectionOverview,
        scrollKey: const PageStorageKey('overview-scroll'),
        trailing: _IncidentBadge(count: snapshot.incidents.length),
        children: [
          Text(
            words.overviewUpdated(
              formatAge(words, controller.snapshotAge ?? Duration.zero),
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              MetricTile(
                title: words.tileProcessor,
                value: formatMachineCPU(host.cpuPercent),
                valueTooltip: words.tileReadingTip,
                footnote: words.tileProcessCount(host.userProcessCount),
              ),
              MetricTile(
                title: words.tileMemory,
                value: formatBytes(words, host.memoryUsedBytes),
                valueTooltip: words.tileReadingTip,
                footnote: words.tileOfTotal(
                  formatBytes(words, host.memoryTotalBytes),
                ),
              ),
              MetricTile(
                title: words.tileMemoryPressure,
                value: capitalized(
                  memoryPressureLabel(words, host.memoryPressure),
                ),
                footnote: words.tileThermal(
                  heatLabel(words, host.thermalState),
                ),
              ),
              MetricTile(
                title: words.tileDiskFree,
                value: formatBytes(words, host.diskFreeBytes),
                footnote: words.ofTheVolume(
                  '${host.diskFreePercent.toStringAsFixed(0)}%',
                ),
              ),
              MetricTile.counted(
                title: words.tileActiveAgents,
                value: '${agents.length}',
                counts: _agentCounts(words, agents),
              ),
              // What is being held rather than what was asked for. The mode is a
              // wish, and the tile used to show it: a lid hold that had been let
              // go for heat or charge looked exactly like one that was standing.
              MetricTile(
                title: words.tileSleep,
                value: switch (snapshot.sleep) {
                  final sleep when lidShown && sleep.isHoldingLid =>
                    words.sleepHeldWithLid,
                  final sleep when sleep.isPreventingSystemSleep =>
                    words.sleepHeldAwake,
                  _ => words.sleepFreeToSleep,
                },
                footnote: _sleepFootnote(words, snapshot),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Each on its own line, by the owner's word: the compact panel takes
          // him to one of them by name, and a chart that shares a line with
          // another is half a chart to arrive at. Full width is also what the
          // clock labels were counted for — eight of them, back from the five a
          // half-width chart had room for.
          _ChartCard(
            key: _places[DashboardAnchor.processor],
            title: words.chartTitle(
              formatSpan(words, MetricChart.span(series, host.capturedAt)),
            ),
            legend: words.chartLegend,
            explanation: words.chartExplanation,
            chart: MetricChart(
              series: series,
              now: host.capturedAt,
              bands: controller.loadBands,
              labelsAcross: labelsAcross,
              emphasizedTimeStep: const Duration(hours: 3),
            ),
          ),
          const SizedBox(height: 12),
          _ChartCard(
            key: _places[DashboardAnchor.memory],
            title: words.memoryChartTitle(
              formatSpan(words, MetricChart.span(series, host.capturedAt)),
            ),
            legend: words.memoryChartLegend,
            explanation: keysAreLinux
                ? words.memoryChartExplanationLinux
                : words.memoryChartExplanation,
            chart: MetricChart.memory(
              series: series,
              now: host.capturedAt,
              totalBytes: controller.chartMemoryTotalBytes,
              labelsAcross: labelsAcross,
              emphasizedTimeStep: const Duration(hours: 3),
            ),
          ),
          const SizedBox(height: 12),
          for (final kind in const [
            MachineChartKind.network,
            MachineChartKind.swap,
            MachineChartKind.lid,
            MachineChartKind.thermal,
          ].where((kind) => kind.shown)) ...[
            _ChartCard(
              key:
                  _places[switch (kind) {
                    MachineChartKind.thermal => DashboardAnchor.thermal,
                    MachineChartKind.lid => DashboardAnchor.lid,
                    MachineChartKind.network => DashboardAnchor.network,
                    MachineChartKind.swap => DashboardAnchor.swap,
                  }],
              title: words.stateChartTitle(
                kind.label(words),
                formatSpan(words, MetricChart.span(series, host.capturedAt)),
              ),
              legend: kind.meaning(words),
              explanation: kind.explanation(words),
              chart: StateChart(
                key: Key('${kind.name}-chart'),
                series: series,
                now: host.capturedAt,
                height: 100,
                labelsAcross: labelsAcross,
                emphasizedTimeStep: const Duration(hours: 3),
                showLaneNames: false,
                uniformSteps: kind == MachineChartKind.lid,
                lanes: kind.lanes(
                  context,
                  series: series,
                  now: host.capturedAt,
                  incidents: controller.chartIncidents,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

/// The line under the sleep tile.
///
/// Three refusals are worth a line of their own, because they are the ones the
/// owner would not have guessed: he asked for the lid and is not getting it. The
/// rest — he never asked, or the agents have finished — are already the whole of
/// what the value above says, so the line goes back to what it always carried.
///
/// A held lid gets a line of its own only when the hold is the fragile kind: the
/// tile above says it is held, and «held» alone would hide that powerd can end
/// it seventy seconds after the charger goes in.
/// One line per vendor that is running something, counted, in the order the
/// owner names them.
///
/// The tile used to list the agents themselves — vendor, a dot, the folder —
/// and two of those never fit 160 points, so what arrived on screen was half a
/// folder name. The question this tile answers at a glance is how many of each
/// are running; which folder each one sits in is the panel's job, and it has
/// the room for it. A vendor nobody is running is not an answer to that
/// question and keeps no line: by the owner's word, 2026-09-19. When none of
/// them is running the number above says so on its own.
List<(String, int)> _agentCounts(
  AppLocalizations words,
  List<AgentSession> agents,
) => const [AgentVendor.claude, AgentVendor.codex, AgentVendor.agy]
    .map(
      (vendor) => (
        vendorLabel(words, vendor),
        agents.where((agent) => agent.vendor == vendor).length,
      ),
    )
    .where((counted) => counted.$2 > 0)
    .toList();

String _sleepFootnote(AppLocalizations words, Snapshot snapshot) {
  // A hold weaker than the one he asked for is worth the line too, and unlike
  // heat or a low battery it is something he can act on: the privileged grant is
  // installed by hand, once. The command itself is in the README rather than
  // here — a footnote is no place for a path.
  // On Linux only where the helper found a lid to hold (task 113), and
  // logind's hold is firm by itself: no grant to speak of there.
  final lid = lidShown && snapshot.settings.lidHoldEnabled;
  if (lid && !keysAreLinux && snapshot.sleep.isHoldingLid) {
    final fragile = switch (snapshot.sleep.lidHoldFirmness) {
      LidHoldFirmness.fragileNoGrant => words.sleepLidFragileNoGrant,
      LidHoldFirmness.fragileFailed => words.sleepLidFragileFailed,
      LidHoldFirmness.firm || null => null,
    };
    if (fragile != null) return fragile;
  }
  if (lid && !snapshot.sleep.isHoldingLid) {
    final named = switch (snapshot.sleep.lidRefusal) {
      LidRefusal.thermal => words.sleepLidTooHot,
      LidRefusal.battery => words.sleepLidLowBattery,
      LidRefusal.unsupported =>
        keysAreLinux
            ? words.sleepLidUnsupportedLinux
            : words.sleepLidUnsupported,
      LidRefusal.timeLimit => words.sleepLidTimeSpent,
      LidRefusal.notEnabled || LidRefusal.noAgents || null => null,
    };
    if (named != null) return named;
  }
  return snapshot.settings.monitoringEnabled
      ? words.monitoringOn
      : words.monitoringOff;
}

/// One measurement, stated in the unit it was measured in.
class MetricTile extends StatelessWidget {
  /// The ordinary tile, whose small line is a sentence.
  const MetricTile({
    super.key,
    required this.title,
    required this.value,
    required String this.footnote,
    this.valueTooltip,
  }) : counts = null;

  /// A tile whose small line is a short table instead: a name on the left and
  /// its number against the right edge, one row each. Names and numbers strung
  /// along one after another read as prose, and the eye looking for a number
  /// wants to find them under each other.
  const MetricTile.counted({
    super.key,
    required this.title,
    required this.value,
    required List<(String, int)> this.counts,
  }) : footnote = null,
       valueTooltip = null;

  final String title;
  final String value;

  /// What [value] is, said over it.
  final String? valueTooltip;
  final String? footnote;
  final List<(String, int)>? counts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // One height for every tile: a ragged row reads as a layout accident, and
    // the numbers are what the eye should be comparing.
    return Container(
      width: 160,
      // Room for three lines of footnote: one line holds about sixteen Russian
      // characters at this width, and every sentence the sleep tile has to say
      // is longer than that — the owner read «Наблюдение включ…» off the screen
      // on 2026-09-19. Cutting the line was silent, because the text was there
      // and only the pixels were missing. The third line is the agents tile's:
      // it counts three vendors, one per line.
      height: MediaQuery.textScalerOf(context)
          .scale(128)
          .clamp(128, double.infinity),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: theme.colorScheme.surfaceContainerLow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Shrunk on the same terms as the value below: a title that wraps
          // takes its second line out of the footnote's room, and the tile has
          // exactly as much room as it was measured for.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              title,
              maxLines: 1,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 4),
          // Shrunk to fit rather than cut: the tile is 160 wide and its value is
          // the whole point of it, and «Пока работают агенты» came out as «Пока
          // работа…». Nothing shrinks that already fits, so every short value —
          // a percentage, a size — stays the size it was.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message: valueTooltip ?? '',
              child: Text(
                value,
                maxLines: 1,
                style: theme.textTheme.headlineSmall,
              ),
            ),
          ),
          const Spacer(),
          if (counts case final rows?)
            for (final (name, number) in rows)
              Row(
                children: [
                  // Expanded rather than a Flexible beside a Spacer: those two
                  // share the free space half each, which left every number
                  // floating in the middle of the tile and cut «Antigravity»
                  // to «Antigravi…» with room to spare. The name gives way
                  // first when there is genuinely not enough: a name cut short
                  // is still recognisable, a number cut short is a different
                  // number.
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('$number', style: small),
                ],
              )
          else
            Text(
              footnote!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
        ],
      ),
    );
  }
}

class _IncidentBadge extends StatelessWidget {
  const _IncidentBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final quiet = count == 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: quiet ? scheme.surfaceContainerHighest : scheme.errorContainer,
      ),
      child: Text(
        words.alertCount(count),
        style: TextStyle(
          color: quiet ? scheme.onSurfaceVariant : scheme.onErrorContainer,
        ),
      ),
    );
  }
}

/// How far under the floor the strip of incidents runs in this window: minus a
/// tenth of the readings' range, by the owner's word (2026-09-08).
const double windowFloorRoom = 10;

/// A titled card around one chart: the same frame for the processor and for
/// memory, so the two read as a pair.
class _ChartCard extends StatelessWidget {
  const _ChartCard({
    super.key,
    required this.title,
    required this.legend,
    required this.explanation,
    required this.chart,
  });

  final String title;
  final String legend;

  /// The whole of what the chart shows, for the button beside the title. The
  /// legend is one line and cannot hold what the colours mean, what a break in
  /// the line means and what the strip below is; the owner asked for a place
  /// that can.
  final String explanation;
  final Widget chart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                if (explanation.trim().isNotEmpty &&
                    explanation.trim() != legend.trim())
                  IconButton(
                    icon: const AgentMark(AgentSign.info, size: 18),
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    tooltip: words.chartExplain,
                    onPressed: acted(
                      const Act(
                        OwnerAction.pageOpen,
                        place: ActOf.overview,
                        what: ActOf.chartHelp,
                      ),
                      () => showAppDialog<void>(
                        dialog: ActOf.chartHelp,
                        context: context,
                        builder: (context) => AppDialog(
                          title: title,
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text(words.explanationClose),
                            ),
                          ],
                          children: [Text(explanation)],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              legend,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            // Where the layer ends. The scroll view puts up no boundary of its
            // own and neither does the chart library, so the drawing shared one
            // layer with the whole page: a turn of the wheel, or the «updated N
            // ago» line ticking over, redrew both charts whole. This is the
            // expensive drawing on the page, so this is what gets its own.
            RepaintBoundary(child: chart),
          ],
        ),
      ),
    );
  }
}
