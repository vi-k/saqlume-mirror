import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/formatting.dart';
import '../../core/model/host_sample.dart';
import '../../core/model/host_series.dart';
import '../../core/model/rule_catalogue.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/charts/chart_time_axis.dart';
import '../../shared/charts/metric_chart.dart';
import '../compact_block.dart';

/// How tall a chart stands in the panel, and how big the print around it is.
///
/// One size, by the owner's word of 2026-11-06: «графики остановить в одном
/// виде: самый компактный вариант, но размер всех графиков как у первых
/// двух». The three sizes he could step through before — fifty points with a
/// clock (2026-09-08), half the drawing (2026-09-22), and that half with no
/// clock and the stepped charts thinner again (2026-10-14) — gave way to the
/// smallest look with every chart as tall as the processor's.
///
/// One object rather than loose numbers because the charts have to agree — two
/// charts of different heights read as two different kinds of thing, which is
/// why the height is stated once.
enum PanelChartSize {
  /// No clock under the axis: the ten-minute lines stay, and the right edge is
  /// now, so an hour is still read off the grid and the card under the pointer
  /// says the moment. Seven-point print for the lane names, nine for the
  /// chart's own heading and its value.
  compact(labelFontSize: 7, titleFontSize: 9);

  const PanelChartSize({
    required this.labelFontSize,
    required this.titleFontSize,
  });

  /// How tall every chart stands, a reading or a state alike.
  ///
  /// Half the drawing the fifty-point chart with its eight-point clock had —
  /// the owner's «половина» of 2026-09-22, honestly measured on the ink rather
  /// than on the whole — with no clock under it to add.
  double get height => (50 - chartTimeInset(8)) / 2;

  /// The lane names beside a state chart.
  final double labelFontSize;

  /// The chart's own heading, inside the block, and its value beside it.
  final double titleFontSize;

  /// How tall the block leaves a slot the owner emptied: a row of charts holds
  /// its height whether or not both halves are filled, so the ones below it do
  /// not move when he changes his mind about one.
  double get emptySlotHeight => height + titleFontSize + 14;
}

/// What the number right of a chart's name is: the average of [series]'s last
/// interval, which began on the clock's own mark and is still filling, where
/// the Overview's tile says the last reading (task 515). Nothing for the
/// series of a helper that answers none, a single reading an interval.
String? _valueTip(AppLocalizations words, HostSeries series) {
  final interval = Duration(seconds: series.bucketSeconds);
  return interval < const Duration(minutes: 1)
      ? null
      : words.chartValueTip(formatDuration(words, interval));
}

/// What the number beside a chart's name is read from.
HostSeriesBucket? _last(HostSeries series, HostSample? reading) =>
    reading == null
    ? series.buckets.lastOrNull
    : HostSeriesBucket.ofSample(reading);

/// The last hour of the machine's processor, in the height a glance can spare.
///
/// The same chart the dashboard draws — not a second one written for a narrow
/// column. What differs is the window it is asked for, and that is the
/// controller's business rather than this widget's.
class ProcessorBlock extends StatelessWidget {
  const ProcessorBlock({
    super.key,
    required this.series,
    required this.now,
    this.reading,
    this.bands = LoadBands.fallback,
    this.padding = const EdgeInsets.symmetric(
      horizontal: panelSidePadding,
      vertical: 2,
    ),
  });

  final EdgeInsets padding;
  final HostSeries series;
  final DateTime? now;

  /// The last reading of the machine, which the number beside the name says:
  /// the last interval of a week is a quarter of an hour (task 565). Without
  /// one it is of that interval.
  final HostSample? reading;
  final LoadBands bands;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final last = _last(series, reading);
    return ChartFrame(
      title: words.blockProcessor,
      padding: padding,
      series: series,
      now: now,
      // The Overview tile's number, said of the last bucket, in the colour the
      // line ends in.
      valueTooltip: reading == null ? _valueTip(words, series) : null,
      value: last == null
          ? null
          : (
              text: formatMachineCPU(MetricChart.cpuAverage(last)),
              colour: MetricChart.endColour(
                last: last,
                calm: Theme.of(context).colorScheme.primary,
                ground: Theme.of(context).brightness,
                bands: bands,
              ),
            ),
      chart: (at, grid) => MetricChart(
        series: series,
        now: at,
        // Shorter than the dashboard's, by the owner's word: the panel is read
        // down its whole length at a glance, and a chart tall enough to study
        // pushed the blocks under it off the screen. What it carries is a
        // shape, not a value. See [PanelChartSize].
        height: PanelChartSize.compact.height,
        showValueLabels: false,
        showTimeLabels: false,
        labelFontSize: PanelChartSize.compact.labelFontSize,
        timeLabelStep: grid.step,
        emphasizedTimeStep: grid.emphasis,
        timeGridStep: grid.step,
        timeMarks: grid.marks,
        bands: bands,
      ),
    );
  }
}

/// The last hour of the machine's memory: its own block, by the owner's word,
/// so it can be turned off and moved apart from the processor.
class MemoryBlock extends StatelessWidget {
  const MemoryBlock({
    super.key,
    required this.series,
    required this.now,
    this.reading,
    this.memoryTotalBytes = 0,
    this.padding = const EdgeInsets.symmetric(
      horizontal: panelSidePadding,
      vertical: 2,
    ),
  });

  final EdgeInsets padding;
  final HostSeries series;
  final DateTime? now;

  /// The last reading of the machine: see [ProcessorBlock.reading].
  final HostSample? reading;

  /// All the memory the machine has, which the chart draws against.
  final int memoryTotalBytes;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final last = _last(series, reading);
    return ChartFrame(
      title: words.tileMemory,
      padding: padding,
      series: series,
      now: now,
      // The memory in use, as the Overview tile says it, coloured by how hard
      // the machine was pressed for it at the end of the line.
      valueTooltip: reading == null ? _valueTip(words, series) : null,
      value: last == null
          ? null
          : (
              text: formatBytes(words, last.memoryUsedBytesAverage),
              colour: MetricChart.endColour(
                last: last,
                calm: Theme.of(context).colorScheme.primary,
                ground: Theme.of(context).brightness,
                pressure: MetricChart.memoryPressure,
              ),
            ),
      chart: (at, grid) => MetricChart.memory(
        series: series,
        now: at,
        totalBytes: memoryTotalBytes,
        height: PanelChartSize.compact.height,
        showValueLabels: false,
        showTimeLabels: false,
        labelFontSize: PanelChartSize.compact.labelFontSize,
        timeLabelStep: grid.step,
        emphasizedTimeStep: grid.emphasis,
        timeGridStep: grid.step,
        timeMarks: grid.marks,
      ),
    );
  }
}

/// A block title over one chart, or over the word that says nothing has been
/// measured: an empty chart would read as an idle machine, and nothing measured
/// yet is a different claim.
///
/// Shared by all three drawn blocks rather than private to the two that carry
/// readings: the machine's states are a chart in this panel too, and a block
/// that framed itself would sooner or later frame itself differently.
///
/// The strip of incidents is no longer its business: it is drawn inside the
/// chart now, in the room kept under the floor, by the owner's word
/// (2026-09-08).
class ChartFrame extends StatelessWidget {
  const ChartFrame({
    super.key,
    required this.title,
    this.titleTooltip,
    required this.series,
    required this.now,
    required this.chart,
    this.value,
    this.valueTooltip,
    this.valueIsWord = false,
    this.padding = const EdgeInsets.symmetric(
      horizontal: panelSidePadding,
      vertical: 2,
    ),
  });

  final String title;
  final String? titleTooltip;
  final EdgeInsets padding;

  /// What the chart reads now, said right of its name in the colour its line
  /// ends in: the owner's word of 2026-11-06, «напротив названия графика — с
  /// правой стороны — текущее значение. тем же цветом, что и линия графика».
  /// Nothing when there is nothing to say.
  final ({String text, Color colour})? value;

  /// What [value] is, said over it.
  final String? valueTooltip;

  /// Whether [value] is a word rather than a number. A word gives way to the
  /// name past the name's floor, cut short with an ellipsis; a number never
  /// does, because a number cut short is a different number. See [nameFloor].
  final bool valueIsWord;

  /// The least of the line a name keeps beside a word: a third of it, or the
  /// whole name when that is shorter. The owner asked for the value opposite
  /// the name, and a value with no name before it is opposite nothing.
  static const double nameFloor = 1 / 3;

  final HostSeries series;
  final DateTime? now;
  final Widget Function(DateTime now, ChartTimeGrid grid) chart;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final at = now;
    if (at == null || series.buckets.isEmpty) {
      return CompactBlock(
        title: title,
        titleFontSize: PanelChartSize.compact.titleFontSize,
        // A block draws a one-point border and takes the room for it out of its
        // own padding, so the word inside lines up with the chart it stands in
        // for. Inside the charts block there is no side padding left to take it
        // out of — and a negative padding is an assertion rather than a layout.
        padding: EdgeInsets.fromLTRB(
          padding.left > 0 ? padding.left - 1 : 0,
          2,
          padding.right > 0 ? padding.right - 1 : 0,
          2,
        ),
        empty: words.compactNoHistory,
        rows: const [],
      );
    }
    final theme = Theme.of(context);
    final heading = theme.textTheme.labelSmall?.copyWith(
      fontSize: PanelChartSize.compact.titleFontSize,
    );
    final nameStyle = heading?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // How wide the whole name is drawn, for the floor it keeps beside a word.
    double nameWidth() {
      final painter = TextPainter(
        text: TextSpan(
          text: title,
          style: DefaultTextStyle.of(context).style.merge(nameStyle),
        ),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A number has the first claim on the line and the name what is
          // left: a name cut short is still read, and a number cut short is
          // a different number. Only a number wider than the whole chart is
          // cut itself. A word gives way once the name is down to its floor.
          LayoutBuilder(
            builder: (context, line) => Row(
              children: [
                Expanded(
                  // Aligned rather than stretched, so the card under the
                  // pointer belongs to the name and not to the room beside it.
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Tooltip(
                      message: titleTooltip ?? '',
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: nameStyle,
                      ),
                    ),
                  ),
                ),
                if (value case final value?)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: valueIsWord
                          ? math.max(
                              0,
                              line.maxWidth -
                                  math.min(
                                    nameWidth(),
                                    line.maxWidth * nameFloor,
                                  ),
                            )
                          : line.maxWidth,
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 4),
                      child: Tooltip(
                        message: valueTooltip ?? '',
                        child: Text(
                          value.text,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: heading?.copyWith(color: value.colour),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          chart(at, chartTimeGrid(MetricChart.windowStart(series)!, at)),
        ],
      ),
    );
  }
}
