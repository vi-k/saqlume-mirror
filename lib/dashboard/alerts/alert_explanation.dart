import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_dialog.dart';
import '../../app/formatting.dart';
import '../../app/phrases.dart';
import '../../core/model/incident.dart';
import '../../core/model/rule_catalogue.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/rules/rule_copy.dart';

/// What an alert means, for a reader who has met it once and will not remember.
///
/// The rule and its numbers come from the helper, which is the one measuring by
/// them; the sentences are built here. What is said about this particular
/// incident comes from the incident itself — including what it opened with, which
/// is the only thing that explains why it ever fired.
Future<void> showAlertExplanation(
  BuildContext context, {
  required AppController controller,
  required Incident incident,
}) async {
  // Asked for only when someone wants to read one. The rules change when the
  // owner changes them and not otherwise, so there is nothing to stream.
  if (controller.rules.isEmpty && controller.knowsRules) {
    await controller.refreshRules();
  }
  if (!context.mounted) return;
  final rule = controller.rules
      .where((candidate) => candidate.id == incident.ruleId)
      .firstOrNull;
  await showAppDialog<void>(
    dialog: ActOf.alertExplanation,
    context: context,
    builder: (context) => _AlertExplanationDialog(
      incident: incident,
      rule: rule,
      knowsRules: controller.knowsRules,
    ),
  );
}

class _AlertExplanationDialog extends StatelessWidget {
  const _AlertExplanationDialog({
    required this.incident,
    required this.rule,
    required this.knowsRules,
  });

  final Incident incident;
  final RuleDescription? rule;
  final bool knowsRules;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final copy = ruleCopy(words)[incident.ruleId];
    final lines = _lines(words);
    return AppDialog(
      title: copy?.title ?? incident.ruleId,
      actions: [
        TextButton(
          onPressed: acted(
            const Act(OwnerAction.copyPress, what: ActOf.alert),
            () async {
              final messenger = ScaffoldMessenger.of(context);
              final navigator = Navigator.of(context);
              await Clipboard.setData(
                ClipboardData(
                  text: '${copy?.title ?? incident.ruleId}\n\n$lines',
                ),
              );
              // The dialog may be gone by now — Escape, the barrier, a second
              // press — and this navigator is the root one, with a single route
              // under the dialog: popping into that gap takes the window itself
              // away and nothing brings it back short of a restart.
              if (!context.mounted) return;
              navigator.pop();
              messenger.showSnackBar(
                SnackBar(content: Text(words.explanationCopied)),
              );
            },
          ),
          child: Text(words.explanationCopy),
        ),
        TextButton(
          // On a desktop a dialog with nothing focused answers no key at all:
          // Escape closes it because the framework says so, and Enter did
          // nothing until something was reached with Tab. The safe button takes
          // the focus — here, the one that only closes.
          autofocus: true,
          onPressed: Navigator.of(context).pop,
          child: Text(words.explanationClose),
        ),
      ],
      children: [Text(lines, style: theme.textTheme.bodySmall)],
    );
  }

  /// One block of text rather than a column of widgets: it is meant to be read,
  /// selected and carried off whole, and a column selects a paragraph at a time.
  String _lines(AppLocalizations words) {
    final copy = ruleCopy(words)[incident.ruleId];
    final parts = <String>[
      if (copy != null) copy.watches,
      ..._whatFiresIt(words),
      _thisAlert(words),
    ];
    return parts.join('\n\n');
  }

  List<String> _whatFiresIt(AppLocalizations words) {
    final rule = this.rule;
    if (rule == null) {
      return [
        knowsRules ? words.explanationUnknownRule : words.explanationCannotSay,
      ];
    }
    if (rule.sensitivity == RuleSensitivity.off) {
      return [words.explanationRuleOff];
    }
    final sentences = thresholdSentences(words, rule.thresholds);
    return [
      [
        words.explanationSensitivity(switch (rule.sensitivity) {
          final known? => sensitivityLabel(words, known),
          // A level this build has no word for is said as the helper said it.
          // «Medium» in its place is a fact invented in the one place whose
          // whole job is to state facts — and the thresholds printed under it
          // belong to the level actually in force, not to that one.
          _ => rule.sensitivityName,
        }),
        ...sentences,
        if (rule.hold > Duration.zero)
          words.explanationHold(formatDuration(words, rule.hold)),
        // A rule that repeats nothing by itself, or an owner who wants no
        // repeats: each mark is called about once.
        if (rule.cooldown == Duration.zero)
          words.explanationEachMarkOnce
        else
          words.explanationCooldown(formatDuration(words, rule.cooldown)),
      ].join(' '),
    ];
  }

  /// What the incident measured, said in the units its thresholds are said in —
  /// or, for an incident recorded before the helper carried measurements, the
  /// sentence the helper wrote at the time. There is nothing else for those, and
  /// nothing else is invented.
  String _said(
    AppLocalizations words,
    List<RuleMeasurement> measurements,
    String sentence,
  ) {
    final said = measurementSentence(words, measurements);
    return said.isEmpty ? sentence : '$said.';
  }

  String _thisAlert(AppLocalizations words) {
    final closedAt = incident.closedAt;
    // How long the trouble ran, not how long the incident was open: the two
    // differ by the wait the rule made, and the message the owner already has
    // about this incident counts from the earlier moment.
    final held = closedAt?.difference(conditionTrueSince(incident, rule));
    // A rule with a hold opens at the end of it, not at the start. Saying only
    // when the alert opened leaves the reader to subtract one number in the
    // paragraph above from another — which is a thing readers do not do, and the
    // moment the trouble actually started is what a reader is looking for.
    //
    // Not `rule.hold`: that is the rule's fallback wait, and one whose wait moves
    // with its setting states the real one elsewhere. `stuck_process` declares an
    // hour there and waits fifteen minutes at the sensitivity it runs at, so this
    // line used to put the start of the trouble three quarters of an hour early.
    final hold = incident.openedAt.difference(
      conditionTrueSince(incident, rule),
    );
    final trueSince = conditionTrueSince(incident, rule);
    // How long an interrupted incident really held is not known: the run stopped
    // watching before the rule could close it. What the closing time holds is a
    // lower bound, and the sentence has to say so rather than name a number the
    // reader would take for the answer.
    final interrupted = incident.status == IncidentStatus.interrupted;
    return [
      words.explanationOpenedAt(
        formatClockTime(words, incident.openedAt.toLocal()),
      ),
      if (held != null)
        interrupted
            ? words.explanationAndHeldAtLeast(formatDuration(words, held))
            : words.explanationAndHeldFor(formatDuration(words, held)),
      '.',
      if (hold > Duration.zero)
        words.explanationTrueSince(formatClockTime(words, trueSince.toLocal())),
      '\n\n',
      words.explanationWhenItOpened(
        _said(
          words,
          incident.openedMeasurements,
          incidentSentence(
            words,
            incident.openedReason,
            incident.openedMeasurements,
            incident.openedMessage,
          ),
        ),
      ),
      // Worth saying only when it is not the same sentence twice.
      if (incident.message != incident.openedMessage) ...[
        '\n',
        words.explanationWhenItClosed(
          _said(
            words,
            incident.measurements,
            incidentSentence(
              words,
              incident.reason,
              incident.measurements,
              incident.message,
            ),
          ),
        ),
      ],
    ].join();
  }
}
