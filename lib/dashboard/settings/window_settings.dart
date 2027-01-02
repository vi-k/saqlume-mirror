import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../core/model/settings.dart';
import '../../l10n/app_localizations.dart';
import '../../panel/block_arrangement.dart';
import '../../panel/blocks/agent_marks.dart';
import '../../window/window_controller.dart';
import '../desktop_controls.dart';

/// The rows of the charts block: which stand, in what order, and the two
/// charts in each.
///
/// Written to the window's layout rather than to the helper: the charts block
/// is the window's now. Every row is listed, on or off, so an arrow moves the
/// row it is on by one place — no row is passed over here.
class ChartRows extends StatelessWidget {
  const ChartRows({super.key, required this.window});

  final WindowController window;

  void _change(String id, {bool? shown, bool? leftSlot, String? chart}) =>
      window.setChartRows([
        for (final row in window.layout.chartRows)
          if (row.id == id)
            CompactBlockChoice(
              id: row.id,
              shown: shown ?? row.shown,
              charts: leftSlot == null
                  ? row.charts
                  : CompactChartChoice(
                      left: leftSlot ? chart : row.charts?.left,
                      right: leftSlot ? row.charts?.right : chart,
                    ),
            )
          else
            row,
      ]);

  void _move(int index, {required bool up}) {
    final rows = [...window.layout.chartRows];
    final to = up ? index - 1 : index + 1;
    if (to < 0 || to >= rows.length) return;
    rows.insert(to, rows.removeAt(index));
    window.setChartRows(rows);
  }

  Widget _chartChoice(
    BuildContext context,
    AppLocalizations words,
    CompactBlockChoice row, {
    required bool left,
  }) {
    final selected = left ? row.charts?.left : row.charts?.right;
    final side = left ? 'left' : 'right';
    return InputDecorator(
      decoration: InputDecoration(
        labelText: left ? words.compactChartLeft : words.compactChartRight,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        border: const OutlineInputBorder(),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: Key('chart-choice-${row.id}-$side'),
          value: selected ?? '',
          isExpanded: true,
          isDense: true,
          itemHeight: null,
          iconSize: 16,
          style: Theme.of(context).textTheme.bodySmall,
          items: [
            DesktopMenuItem(value: '', child: Text(words.compactChartNone)),
            for (final kind in PanelChartKind.values)
              if (kind.shown)
                DesktopMenuItem(
                  value: kind.name,
                  child: Text(
                    kind.label(words),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            // A chart this build does not know or does not draw here.
            if (selected != null &&
                selected.isNotEmpty &&
                PanelChartKind.shownNamed(selected) == null)
              DesktopMenuItem(
                value: selected,
                child: Text(words.compactChartNone),
              ),
          ],
          onChanged: actedOn(
            (v) => Act(
              OwnerAction.settingChange,
              what: ActOf.chart,
              on: v != null && v != '',
            ),
            (value) => _change(
              row.id,
              leftSlot: left,
              chart: value == '' ? null : value,
            ),
          ),
        ),
      ),
    );
  }

  Widget _chartTitle(AppLocalizations words, CompactBlockChoice row) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final selectors = Row(
            children: [
              Expanded(child: _chartChoice(context, words, row, left: true)),
              const SizedBox(width: 8),
              Expanded(child: _chartChoice(context, words, row, left: false)),
            ],
          );
          final title = Text(_label(words, row.id));
          if (constraints.maxWidth < 320) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, const SizedBox(height: 8), selectors],
            );
          }
          return Row(
            children: [
              SizedBox(width: 96, child: title),
              Expanded(child: selectors),
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: window,
      builder: (context, _) {
        final rows = window.layout.chartRows;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, row) in rows.indexed)
              DesktopSwitchTile(
                key: Key('chart-row-${row.id}'),
                value: row.shown,
                title: _chartTitle(words, row),
                // Once, at the top of the card the hint is about: it explains
                // the two choices on every row below it.
                subtitle: index == 0 ? Text(words.compactChartRowHint) : null,
                secondary: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Press(
                      key: Key('chart-row-${row.id}-up'),
                      sign: AgentSign.up,
                      tooltip: words.blockMenuUp,
                      onPressed: acted(
                        const Act(
                          OwnerAction.settingChange,
                          what: ActOf.chartOrder,
                          to: ActOf.up,
                        ),
                        index > 0 ? () => _move(index, up: true) : null,
                      ),
                    ),
                    _Press(
                      key: Key('chart-row-${row.id}-down'),
                      sign: AgentSign.down,
                      tooltip: words.blockMenuDown,
                      onPressed: acted(
                        const Act(
                          OwnerAction.settingChange,
                          what: ActOf.chartOrder,
                          to: ActOf.down,
                        ),
                        index < rows.length - 1
                            ? () => _move(index, up: false)
                            : null,
                      ),
                    ),
                  ],
                ),
                act: (v) =>
                    Act(OwnerAction.settingChange, what: ActOf.chart, on: v),
                onChanged: (shown) => _change(row.id, shown: shown),
              ),
          ],
        );
      },
    );
  }

  /// A row is called what the panel calls it. One catalogue, because a second
  /// name for the same thing is a second thing to keep in step.
  String _label(AppLocalizations words, String id) {
    for (final kind in compactBlockOrder) {
      if (kind.name == id) return kind.label(words);
    }
    return id;
  }
}

/// How long a send from a Conversation is held before it goes: at once, or
/// a second, two or three (the owner's task 317).
///
/// Written to the window's layout, as the rows above: the book that holds
/// the sends is the window's. A time a later build stored is offered beside
/// the rest rather than snapped to the nearest, as the lid's limit is.
class SendDelayChoice extends StatelessWidget {
  const SendDelayChoice({super.key, required this.window});

  final WindowController window;

  static const _offered = <Duration>[
    Duration.zero,
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 3),
  ];

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: window,
      builder: (context, _) {
        final chosen = window.layout.sendDelay;
        final choices = [..._offered, if (!_offered.contains(chosen)) chosen]
          ..sort();
        return DesktopSegments<Duration>(
          key: const Key('setting-send-delay'),
          segments: [
            for (final delay in choices)
              ButtonSegment(
                value: delay,
                label: Text(
                  delay == Duration.zero
                      ? words.settingsSendDelayNow
                      : words.settingsSendDelaySeconds(
                          (delay.inMilliseconds / 1000).ceil(),
                        ),
                ),
              ),
          ],
          selected: {chosen},
          act: (v) => Act(
            OwnerAction.settingChange,
            what: ActOf.sendDelay,
            count: v.inSeconds,
          ),
          onSelectionChanged: (selection) =>
              window.setSendDelay(selection.first),
        );
      },
    );
  }
}

/// Whether links to merge and pull requests in the tracker say how those are
/// (task 645): the window's own, for it is the window that asks the sites.
class ReviewsShownSwitch extends StatelessWidget {
  const ReviewsShownSwitch({super.key, required this.window});

  final WindowController window;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: window,
    builder: (context, _) => DesktopSwitch(
      key: const Key('setting-reviews-shown'),
      value: window.layout.reviewsShown,
      act: (on) =>
          Act(OwnerAction.settingChange, what: ActOf.reviewsShown, on: on),
      onChanged: window.setReviewsShown,
    ),
  );
}

/// Whether the window writes down the owner's actions (`ActionLog`): the
/// switch of its own card, kept in the window's layout, whose journal it is.
class ActionLogSwitch extends StatelessWidget {
  const ActionLogSwitch({super.key, required this.window});

  final WindowController window;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: window,
    builder: (context, _) => DesktopSwitch(
      key: const Key('setting-action-log'),
      value: window.layout.actionLog,
      act: null,
      // Both presses are in the journal: the one that turns it off before it
      // is, the one that turns it on after.
      onChanged: (on) {
        final turned = Act(
          OwnerAction.settingChange,
          what: ActOf.actionLog,
          on: on,
        );
        if (!on) act(turned);
        window.setActionLog(on);
        if (on) act(turned);
      },
    ),
  );
}

/// An arrow in the hand of the panel's own signs. The sign takes its
/// colour from the button, so a press that would change nothing is greyed by
/// the button itself.
class _Press extends StatelessWidget {
  const _Press({
    super.key,
    required this.sign,
    required this.tooltip,
    required this.onPressed,
  });

  final AgentSign sign;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    visualDensity: VisualDensity.compact,
    iconSize: 18,
    onPressed: onPressed,
    icon: AgentMark(sign, size: 18),
  );
}
