import 'package:material_ui/material_ui.dart';

import '../../core/model/host_sample.dart';
import '../../core/model/host_series.dart';
import '../../core/model/incident.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/charts/machine_lanes.dart';
import '../../shared/charts/state_chart.dart';
import '../compact_block.dart';
import 'chart_block.dart';

/// One state with its own heading, clock and navigation target.
class MachineStateBlock extends StatelessWidget {
  const MachineStateBlock({
    super.key,
    required this.kind,
    required this.series,
    required this.now,
    this.reading,
    this.incidents = const [],
    this.padding = const EdgeInsets.symmetric(
      horizontal: panelSidePadding,
      vertical: 2,
    ),
  });

  final EdgeInsets padding;
  final MachineChartKind kind;
  final HostSeries series;
  final DateTime? now;

  /// The last reading of the machine: see [ProcessorBlock.reading].
  final HostSample? reading;
  final List<Incident> incidents;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final at = now;
    // The word for the state it stands in now, in its lane's colour. The lid
    // chart says none: whoever reads it knows where their lid is.
    final value = at == null || kind == MachineChartKind.lid
        ? null
        : kind
              .lane(context, series: series, now: at, incidents: incidents)
              .now(
                series,
                last: switch (reading) {
                  final reading? => HostSeriesBucket.ofSample(reading),
                  null => null,
                },
              );
    return ChartFrame(
      padding: padding,
      title: kind.label(words),
      titleTooltip: kind.meaning(words),
      series: series,
      now: now,
      value: value == null
          ? null
          : (
              text: value.text,
              colour: laneWords(value.colour, Theme.of(context).brightness),
            ),
      valueIsWord: true,
      chart: (at, grid) => StateChart(
        key: Key('${kind.name}-chart'),
        series: series,
        now: at,
        height: PanelChartSize.compact.height,
        showTimeLabels: false,
        labelFontSize: PanelChartSize.compact.labelFontSize,
        timeLabelStep: grid.step,
        emphasizedTimeStep: grid.emphasis,
        timeGridStep: grid.step,
        timeMarks: grid.marks,
        showLaneNames: false,
        uniformSteps: kind == MachineChartKind.lid,
        lanes: kind.lanes(
          context,
          series: series,
          now: at,
          incidents: incidents,
        ),
      ),
    );
  }
}
