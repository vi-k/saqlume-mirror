import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_scope.dart' show Same;
import '../../app/formatting.dart';
import '../../app/phrases.dart';
import '../../core/model/incident.dart';
import '../../l10n/app_localizations.dart';
import '../../panel/blocks/agent_marks.dart';
import '../../shared/charts/metric_chart.dart';
import '../../shared/rules/rule_copy.dart';
import '../../shared/section_page.dart';
import 'alert_explanation.dart';

/// What the rules have to say: what is open now, and what opened earlier.
class AlertsPage extends StatefulWidget {
  const AlertsPage({super.key, required this.controller});

  final AppController controller;

  /// How many of the incidents over the page shows.
  static const _earlierMost = 50;

  /// What the page draws of [controller], compared by `==`. The hour of the
  /// snapshot is in it only while an incident is open, whose age is counted
  /// from it; of those over, the words it gives.
  static Object shownOf(BuildContext context, AppController controller) {
    final words = AppLocalizations.of(context)!;
    final snapshot = controller.snapshot;
    final active = snapshot?.incidents ?? const <Incident>[];
    return (
      active: Same(active),
      now: active.isEmpty ? null : snapshot?.capturedAt,
      past: controller.pastIncidents,
      periods: Same([
        for (final incident in controller.pastIncidents.take(
          _earlierMost + active.length,
        ))
          incidentPeriod(words, incident, snapshot?.capturedAt),
      ]),
      knowsPast: controller.knowsPastIncidents,
      rules: Same(controller.rules),
      asked: controller.incidentAsked,
      asks: controller.pageAsks,
    );
  }

  @override
  State<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends State<AlertsPage> {
  AppController get controller => widget.controller;

  /// The incident the panel's row was pressed for, lit for as long as the
  /// page stands: the owner came for it, and among cards alike it is the
  /// one to find. «при нажатии на происшествие переходи на соответствующее
  /// происшествие» (the owner, 2026-11-12).
  String? _lit;

  /// The card of [_lit], to scroll to.
  final _litCard = GlobalKey();

  /// Scrolls to the incident the panel asked for, once, after the frame that
  /// drew it — as the Overview goes to its anchor. An incident not drawn yet
  /// (the earlier ones come with an answer) keeps the address for the build
  /// that draws it.
  void _goToTheIncidentIfAsked() {
    final asked = controller.incidentAsked;
    if (asked == null) return;
    _lit = asked;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final card = _litCard.currentContext;
      if (card == null) return;
      controller.incidentShown();
      Scrollable.ensureVisible(
        card,
        duration: const Duration(milliseconds: 200),
        alignment: 0.1,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    // What a finished incident says needs the rule it was judged by: the card
    // names the threshold the streak stayed above. Asked for here rather than
    // streamed, the way the explanation dialog asks — the rules change when the
    // owner changes them and not otherwise.
    if (controller.rules.isEmpty && controller.knowsRules) {
      unawaited(controller.refreshRules());
    }
  }

  @override
  Widget build(BuildContext context) {
    _goToTheIncidentIfAsked();
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final active = controller.snapshot?.incidents ?? const <Incident>[];
    final activeIDs = active.map((incident) => incident.id).toSet();
    // The snapshot drops an incident the moment it recovers, so the incident
    // page is the only place a recovered one can be read at all. It arrives
    // newest first and stays that way.
    final earlier = controller.pastIncidents
        .where((incident) => !activeIDs.contains(incident.id))
        .toList();
    return SectionPage(
      title: words.sectionAlerts,
      children: [
        if (active.isEmpty)
          EmptySectionNote(words.alertsEmpty)
        else
          for (final incident in active) _row(incident),
        if (earlier.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(words.alertsEarlier, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final incident in earlier.take(AlertsPage._earlierMost))
            _row(incident),
          // The cut stays — thirty days of incidents is a page nobody scrolls —
          // but it says so. Silently, «Earlier» read as «and that is all there
          // was», which is a different sentence about the same machine.
          if (earlier.length > AlertsPage._earlierMost) ...[
            const SizedBox(height: 8),
            Text(
              words.alertsAndMore(
                '${earlier.length - AlertsPage._earlierMost}',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
        if (!controller.knowsPastIncidents) ...[
          const SizedBox(height: 8),
          Text(
            words.alertsNoPastIncidents,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget _row(Incident incident) {
    final lit = incident.id == _lit;
    return KeyedSubtree(
      key: ValueKey('alerts-incident-${incident.id}'),
      child: _IncidentRow(
        key: lit ? _litCard : null,
        incident: incident,
        age: _age(incident),
        controller: controller,
        lit: lit,
      ),
    );
  }

  Duration _age(Incident incident) {
    final capturedAt = controller.snapshot?.capturedAt;
    if (capturedAt == null) return Duration.zero;
    final age = capturedAt.difference(incident.openedAt);
    return age.isNegative ? Duration.zero : age;
  }
}

class _IncidentRow extends StatelessWidget {
  const _IncidentRow({
    super.key,
    required this.incident,
    required this.age,
    required this.controller,
    this.lit = false,
  });

  final Incident incident;
  final Duration age;
  final AppController controller;

  /// Whether the panel's row was pressed for this one: drawn in a line of
  /// the accent.
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final critical = incident.severity.isCritical;
    final rule = controller.rules
        .where((candidate) => candidate.id == incident.ruleId)
        .firstOrNull;
    final recovered = incident.status == IncidentStatus.recovered;
    // Closed too, but by nothing that looked at the condition: the run that owned
    // it ended. It is read like a recovery — the last thing known about it is why
    // it opened — and named like what it is.
    final interrupted = incident.status == IncidentStatus.interrupted;
    final closed = recovered || interrupted;
    // A closed incident's own message is the reading that cleared it, and a
    // healthy reading explains nothing about why it fired. While it is open the
    // current measurement is the thing that matters: it says it is still bad now.
    // Built here rather than shown as stored: what the helper stored is English,
    // because `incident.message` is the canonical record and does not move with
    // the reader. An incident from before reasons existed has only that record.
    final headline = closed
        ? closedIncidentSentence(words, incident, rule)
        : incidentSentence(
            words,
            incident.reason,
            incident.measurements,
            incident.message,
            // The clock [age] is counted by.
            now: controller.snapshot?.capturedAt,
          );
    // Built once: it is read on the card and carried off it, and those must not
    // be allowed to drift into two different sentences.
    // The rule by the name the owner reads it under. The identifier is what it
    // travels as, and a card is not the wire. A rule this build cannot name is
    // shown as it came.
    final ruleName = ruleCopy(words)[incident.ruleId]?.title ?? incident.ruleId;
    // How long ago it opened belongs to an incident that is still open. A
    // finished one says instead when it ran, from when to when: «two hours ago»
    // on something that lasted a minute is a fact about the reading rather than
    // about the trouble, and the owner asked to see the stretch itself.
    final period = closed
        ? incidentPeriod(words, incident, controller.snapshot?.capturedAt)
        : null;
    final meta =
        '${severityLabel(words, incident.severity, name: incident.severityName)} · $ruleName'
        '${closed ? '' : ' · ${words.alertOpened(formatAge(words, age))}'}'
        '${recovered ? ' · ${words.alertsRecovered}' : ''}'
        '${interrupted ? ' · ${words.alertsInterrupted}' : ''}'
        '${period == null ? '' : ' · $period'}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: theme.colorScheme.surfaceContainerLow,
        // The line is there unlit too, in the card's own colour, so lighting
        // it moves nothing on the page.
        border: Border.all(
          color: lit
              ? theme.colorScheme.primary
              : theme.colorScheme.surfaceContainerLow,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AgentMark(
            // A pause rather than a tick: a tick is the rule saying the condition
            // ended, and that is the one thing an interrupted incident cannot say.
            interrupted
                ? AgentSign.pauseRing
                : recovered
                ? AgentSign.tickRing
                : critical
                ? AgentSign.error
                : AgentSign.warning,
            size: 24,
            color: closed
                ? theme.colorScheme.onSurfaceVariant
                : critical
                // One red with the status bar's sign of it on a light ground.
                ? theme.brightness == Brightness.light
                      ? MetricChart.hotWords(theme.brightness)
                      : theme.colorScheme.error
                : MetricChart.warmWords(theme.brightness),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Selectable rather than a label: an alert names a rule and a
                // measurement, and both are things the owner takes elsewhere.
                SelectableText(headline, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                SelectableText(
                  meta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          // A button rather than a tap on the card. The card's text is
          // selectable, and a selection gesture and an opening gesture on the
          // same words fight each other.
          //
          // The same sign as the one beside a chart's title, by the owner's
          // word: both open what is on the screen rather than help with using
          // the application, and two signs for one meaning is one sign too
          // many.
          IconButton(
            onPressed: acted(
              const Act(OwnerAction.alertPress, what: ActOf.explain),
              () => showAlertExplanation(
                context,
                controller: controller,
                incident: incident,
              ),
            ),
            icon: const AgentMark(AgentSign.info, size: 18),
            color: theme.colorScheme.onSurfaceVariant,
            tooltip: words.alertsWhatThisMeans,
            visualDensity: VisualDensity.compact,
          ),
          // Unlike the notices, every alert earns this: the measurement is only
          // half of it, and the rule name that explains the threshold sits on
          // the second line. Selecting both by hand is the thing worth sparing.
          IconButton(
            onPressed: acted(
              const Act(OwnerAction.copyPress, what: ActOf.alert),
              () async {
                // Taken before the await rather than after it: the context this
                // came from may be gone by then.
                final messenger = ScaffoldMessenger.of(context);
                await Clipboard.setData(
                  ClipboardData(text: '$headline\n$meta'),
                );
                messenger.showSnackBar(
                  SnackBar(content: Text(words.alertsCopied)),
                );
              },
            ),
            icon: const AgentMark(AgentSign.copy, size: 18),
            color: theme.colorScheme.onSurfaceVariant,
            tooltip: words.alertsCopy,
            // The card is selectable too, so this is a shortcut rather than the
            // only way in; it should not shout.
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
