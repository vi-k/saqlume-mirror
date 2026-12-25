import 'package:material_ui/material_ui.dart';

import '../../app/formatting.dart';
import '../../core/model/host_sample.dart';
import '../../core/model/host_series.dart';
import '../../core/model/incident.dart';
import '../../core/platform/platform_keys.dart';
import '../../core/platform/system_parts.dart';
import '../../l10n/app_localizations.dart';
import 'metric_chart.dart';
import 'state_chart.dart';
import 'state_points.dart';

const Color thermalFairColour = Color(0xFFE8B517);

/// [thermalFairColour] for a word or a small sign on a [ground] of the theme:
/// the line's yellow stands 1.4 from the light status bar, so there a deep one
/// of its hue, 4.9 (task 506).
Color thermalFairWords(Brightness ground) =>
    ground == Brightness.dark ? thermalFairColour : const Color(0xFF6E5712);

/// The colour to say in words, on a [ground] of the theme, what a lane draws
/// in [line]: the lanes' yellow, orange and red have deeper shades for words
/// on a light ground, the rest are said in their own.
Color laneWords(Color line, Brightness ground) => switch (line) {
  thermalFairColour => thermalFairWords(ground),
  MetricChart.warmColour => MetricChart.warmWords(ground),
  MetricChart.hotColour => MetricChart.hotWords(ground),
  _ => line,
};

/// The step of the machine's heat, coolest first; nothing where there was
/// no reading ([ThermalLevel.unknown], Linux without thermal zones), as the
/// screen and the network leave a gap where they were not read.
int? thermalStep(HostSeriesBucket bucket) => switch (bucket.thermalState) {
  ThermalLevel.unknown => null,
  final level => level.index - ThermalLevel.nominal.index,
};
int lidStep(HostSeriesBucket bucket) =>
    (bucket.lidDisplayState?.lidClosed ?? bucket.lidClosed) ? 0 : 1;
int? screenStep(HostSeriesBucket bucket) =>
    switch (bucket.lidDisplayState?.screenOn) {
      true => 1,
      false => 0,
      null => null,
    };
int? networkStep(HostSeriesBucket bucket) => switch (bucket.hasNameService) {
  true => 1,
  false => 0,
  null => null,
};

/// The same independent state charts in the panel and dashboard.
enum MachineChartKind {
  thermal,
  lid,
  network,
  swap;

  /// Whether the window draws it on the system it answers: on Linux the
  /// helper does not read the lid yet (task 421).
  bool get shown => switch (this) {
    lid => lidShown,
    thermal || network || swap => true,
  };

  String label(AppLocalizations words) => switch (this) {
    thermal => words.machineRowThermal,
    lid => words.machineRowLid,
    network => words.machineRowNetwork,
    swap => words.machineRowSwap,
  };

  String meaning(AppLocalizations words) => switch (this) {
    thermal => words.machineRowThermalMeans,
    lid => words.machineRowLidMeans,
    network => words.machineRowNetworkMeans,
    swap => words.machineRowSwapMeans,
  };

  String explanation(AppLocalizations words) => switch (this) {
    thermal =>
      keysAreLinux
          ? words.machineRowThermalExplanationLinux
          : words.machineRowThermalExplanation,
    lid =>
      keysAreLinux
          ? words.machineRowLidExplanationLinux
          : words.machineRowLidExplanation,
    network =>
      keysAreLinux
          ? words.machineRowNetworkExplanationLinux
          : words.machineRowNetworkExplanation,
    swap =>
      keysAreLinux
          ? words.machineRowSwapExplanationLinux
          : words.machineRowSwapExplanation,
  };

  List<StateLane> lanes(
    BuildContext context, {
    required HostSeries series,
    required DateTime now,
    List<Incident> incidents = const [],
  }) => [
    lane(context, series: series, now: now, incidents: incidents),
    if (this == lid)
      StateLane(
        name: AppLocalizations.of(context)!.chartScreenName,
        colours: [
          Theme.of(context).colorScheme.primary,
          Theme.of(context).colorScheme.primary,
        ],
        stepOf: screenStep,
        stepLabels: [
          AppLocalizations.of(context)!.chartScreenOff,
          AppLocalizations.of(context)!.chartScreenOn,
        ],
        colourOf: (bucket) => _lidScreenColour(context, bucket),
        colourPriority: [
          Theme.of(context).colorScheme.primary,
          MetricChart.hotColour,
        ],
      ),
  ];

  Color _lidScreenColour(BuildContext context, HostSeriesBucket bucket) =>
      bucket.lidDisplayState?.isAbnormal == true
      ? MetricChart.hotColour
      : Theme.of(context).colorScheme.primary;

  StateLane lane(
    BuildContext context, {
    required HostSeries series,
    required DateTime now,
    List<Incident> incidents = const [],
  }) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final severityColours = [
      theme.colorScheme.primary,
      thermalFairColour,
      MetricChart.warmColour,
      MetricChart.hotColour,
    ];
    return StateLane(
      name: this == lid ? words.chartLidName : label(words),
      colourPriority: severityColours,
      colourOf: this == lid
          ? (bucket) => _lidScreenColour(context, bucket)
          : null,
      stepLabels: switch (this) {
        thermal => [
          for (final level in ThermalLevel.values)
            if (level != ThermalLevel.unknown) heatLabel(words, level),
        ],
        lid => [words.chartLidClosed, words.chartLidOpen],
        network => [words.chartNetworkUnavailable, words.chartNetworkAvailable],
        swap => [
          words.chartSwapNormal,
          words.chartSwapWarning,
          words.chartSwapCritical,
        ],
      },
      colours: switch (this) {
        thermal => severityColours,
        lid => [theme.colorScheme.primary, theme.colorScheme.primary],
        network => [MetricChart.hotColour, theme.colorScheme.primary],
        swap => [
          theme.colorScheme.primary,
          MetricChart.warmColour,
          MetricChart.hotColour,
        ],
      },
      stepOf: switch (this) {
        thermal => thermalStep,
        lid => lidStep,
        network => networkStep,
        swap => (_) => null,
      },
      points: this == swap
          ? incidentStatePoints(
              series: series,
              now: now,
              incidents: incidents,
              ruleId: 'swap_growth',
            )
          : null,
    );
  }
}
