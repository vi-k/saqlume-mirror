import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../core/model/agent_session.dart' show AgentVendor;
import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart' show panelRule;
import '../panel/hover_card.dart';
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/whole_commands.dart' show wholeCommands;
import '../shared/window_measure.dart';
import 'tracker_field_line.dart';
import 'tracker_model.dart';
import 'tracker_page.dart' show trackerWhen;
import 'tracker_pill.dart';
import 'tracker_release_parts.dart';
import 'tracker_row_parts.dart'
    show
        TrackerEpicChoice,
        trackerBarDone,
        TrackerHolderLine,
        TrackerTags,
        TrackerTypeSign,
        trackerCardTheme,
        trackerTypeColumn,
        trackerTypeSignSize;
import 'tracker_stage_actions.dart';
import 'tracker_stage_strip.dart' show trackerItemLimitCounts;

/// The statuses the owner sets from a task's card, in the order they stand:
/// «in progress» and «review» are a session's to set (the redesign's design,
/// «Нажатия», 2026-11-30); «deferred» after «open» (task 76).
const trackerOwnersStatuses = [
  TrackerStatus.open,
  TrackerStatus.deferred,
  TrackerStatus.returned,
  TrackerStatus.done,
  TrackerStatus.dropped,
];

/// The statuses a task's card offers from [status]: the owner's but the one
/// it has; a deferred task goes back into the plan or closes, as the helper
/// lets it (task 76). [TrackerStatus.waiting], «Waits on…», asks for the
/// tasks to wait on first, offered to a task not closed; a waiting task
/// gets it too, to change what it waits on in one change, never opened in
/// between for a lead to take (the codex review of task 135, finding M8),
/// and is lifted (open), deferred or closed (task 135).
List<TrackerStatus> trackerOwnersStatusesFrom(TrackerStatus? status) => [
  for (final offered in trackerOwnersStatuses)
    if (offered != status &&
        (status != TrackerStatus.deferred && status != TrackerStatus.waiting ||
            offered != TrackerStatus.returned))
      offered,
  if (!trackerStatusClosed(status)) TrackerStatus.waiting,
];

/// The words of the owner's press [offered] on a task now [status], as a
/// menu says them: «Waits on…» and, on a waiting task, «Lift the wait» for
/// open (task 135).
String trackerOwnersStatusWords(
  AppLocalizations words,
  TrackerStatus? status,
  TrackerStatus offered,
) => offered == TrackerStatus.waiting
    ? words.trackerCardWaitOn
    : status == TrackerStatus.waiting && offered == TrackerStatus.open
    ? words.trackerCardLiftWait
    : words.trackerStatus(offered.name);

/// «Waits on #10, #12» of a waiting task, a link on each number to its task
/// through [onOpen] (task 135); keyed `<keyPrefix>-<number>`.
Widget trackerWaitsLinks(
  AppLocalizations words,
  List<int> waits, {
  required TextStyle? style,
  required TextStyle? quiet,
  required TextStyle? link,
  required ValueChanged<int>? onOpen,
  required String keyPrefix,
}) => Wrap(
  key: ValueKey(keyPrefix),
  spacing: 4,
  children: [
    Text(words.trackerWaitsOn, style: quiet),
    for (final (place, number) in waits.indexed)
      MouseRegion(
        cursor: onOpen == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onOpen == null ? null : () => onOpen(number),
          child: Text(
            '#$number${place < waits.length - 1 ? ',' : ''}',
            key: ValueKey('$keyPrefix-$number'),
            style: onOpen == null ? style : link,
          ),
        ),
      ),
  ],
);

/// What the panel's card beside a tracker task's row says of it, as column А
/// of the fourth mock the owner approved shows (2026-11-30): its whole title,
/// its number and folder, its status on its pill and who holds it, its mode,
/// when it was created, how many entries its feed has and files its folder; at its foot «Set the status» with a pill for each status the
/// owner sets but the current one, a press on it setting that one. Without
/// [onStatus] — two folders carry the number, or the header does not read,
/// and the helper writes to neither — that line is not there. Under its
/// stage, with releases on, «Release: … ▾» and «Found in release ▾»
/// ([TrackerTaskReleaseButtons]). Over them, for a live task while the
/// helper writes to it and [epics] are given, «Epic: … ▾»
/// ([TrackerEpicChoice]), which moves it into an epic or out of epics
/// (task 82). The buttons are the row's to hand the panel
/// ([TrackerRows.onHover]).
class TrackerTaskCard extends StatelessWidget {
  const TrackerTaskCard({
    super.key,
    required this.item,
    required this.holderName,
    required this.holderVendor,
    this.holderRow,
    this.holderOpen,
    this.heardLive = true,
    required this.onStatus,
    this.shownTags = const {},
    this.onTag,
    this.workflow,
    this.onChange,
    this.returnMenu,
    this.releases,
    this.onNewRelease,
    this.releaseMenu,
    this.foundInMenu,
    this.readOnly = false,
    this.epics,
    this.epicMenu,
    this.onOpenTask,
    this.onOffers,
    this.onQuestion,
    this.onAddress,
    this.tint,
    this.ground,
  });

  /// Opens a page of the web a field's value links (task 492); none, the
  /// values are no links.
  final ValueChanged<Uri>? onAddress;

  /// The colour of the section of the row the card is of, and the ground
  /// of that row, which the card stands on ([HoverCardSurface.ground]); a
  /// grey card in the window's theme with none (task 265).
  final Color? tint;
  final Color? ground;

  final TrackerItem item;

  /// Whether the card only says, with no button of the owner's word on the
  /// stage even with [onChange] gone: what waits for them is said all the
  /// same, as the row's card says it. A card the window shows away from the
  /// tracker's block, over a task a session holds (`trackerTabCard`).
  final bool readOnly;

  /// The open epics of the project, for «Epic ▾»; none, and the line is not
  /// there.
  final List<TrackerItem>? epics;
  final MenuController? epicMenu;

  /// The releases the task chooses among; none, the card offers no release.
  /// Its moves go to [onChange]: without it, none either.
  final TrackerTaskReleases? releases;

  /// «New release…» pressed: the owner names it, then the task goes into it.
  final VoidCallback? onNewRelease;

  /// The controllers of the «Release ▾» and «Found in release ▾» menus, for
  /// the rows to know one is open; none, the card's own.
  final MenuController? releaseMenu;
  final MenuController? foundInMenu;

  /// The workflow the list says; none from a helper from before the
  /// stages, and the card says no stage and offers no stage's button.
  final TrackerWorkflowRef? workflow;

  /// Makes the owner's word on the stage ([trackerStageActions]); none, the
  /// card offers none.
  final void Function(TrackerChange change)? onChange;

  /// The controller of the «Return ▾» menu, for the rows to know it is
  /// open; none, the card's own.
  final MenuController? returnMenu;

  /// The tags ticked in the tracker's filter, marked among the task's tags.
  final Set<String> shownTags;

  /// A press on one of the task's tags; none, they are not pressed.
  final void Function(String tag)? onTag;

  /// The name of the session that holds the task, as the panel names it;
  /// none, no holder is said.
  final String? holderName;
  final AgentVendor? holderVendor;

  /// The id of the holder's row on the panel, for the colour of its name;
  /// none once the panel has no row for it.
  final String? holderRow;

  /// A press on the holder's name: what a press on its row does; none, the
  /// name is no link.
  final VoidCallback? holderOpen;

  /// Whether the session that holds the task lives, as the window's
  /// sessions judge it: a last stage accepted while it lives offers no
  /// second «Accept» ([trackerStageActions]).
  final bool heardLive;

  /// Sets the task's status; none, the card offers none.
  final void Function(TrackerStatus status)? onStatus;

  /// Opens the task of a number the card links: a waiting task's «Waits
  /// on #10» (task 135). None, the numbers are no links.
  final ValueChanged<int>? onOpenTask;

  /// Opens the task at its first open offer: its offers pill pressed
  /// (task 167).
  final VoidCallback? onOffers;

  /// Opens the item at question [number], which its «Answer first» names
  /// (codex review of task 267, finding 5); none, it opens at the first
  /// that waits ([onOffers]).
  final ValueChanged<int>? onQuestion;

  /// The card in its plate's theme ([trackerCardTheme]), as the Agents
  /// block's card draws itself in its section's ([cardTheme]): its paths,
  /// buttons and rule in the plate's quiet colour. Its pills take the theme
  /// [outer] to it and [tint]: under the card's theme `onSurfaceVariant` is
  /// already the plate's, and a grey state's pill would lean twice (task 265).
  @override
  Widget build(BuildContext context) {
    final outer = Theme.of(context);
    return Theme(
      data: trackerCardTheme(outer, tint),
      child: Builder(builder: (context) => _build(context, outer)),
    );
  }

  Widget _build(BuildContext context, ThemeData outer) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final body = theme.textTheme.bodySmall;
    final quiet = body?.copyWith(color: cardQuietColour(theme));
    final status = item.shownStatus;
    final created = item.created;
    final holder = switch ((holderVendor, holderName)) {
      (final vendor?, final name?) => TrackerHolderLine(
        vendor: vendor,
        name: name,
        rowId: holderRow,
        onPressed: holderOpen,
        style: body,
        tint: tint,
      ),
      _ => null,
    };
    final onStatus = this.onStatus;
    final onChange = this.onChange;
    final releases = this.releases;
    final stage = trackerStatusClosed(status)
        ? null
        : trackerStageName(item, workflow);
    final titleStyle = theme.textTheme.titleSmall;
    return HoverCardSurface(
      ground: ground,
      children: [
        // The sign of its kind before the title, a press turning it to the
        // next (task 82).
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buttons(
              TrackerTypeSign(
                type: item.type,
                workflow: workflow,
                keyPrefix: 'tracker-card-type',
                cell: Size(
                  trackerTypeColumn,
                  (titleStyle?.fontSize ?? 14) * (titleStyle?.height ?? 1.43),
                ),
                onChange: onChange == null
                    ? null
                    : (type) => onChange(
                        TrackerSetType(number: item.number, type: type),
                      ),
              ),
            ),
            const SizedBox(width: 2),
            // A command in it whole where it wraps (the owner's task 257).
            Expanded(child: Text(wholeCommands(item.title), style: titleStyle)),
          ],
        ),
        Text('#${item.number} · ${item.folder}', style: cardPathStyle(theme)),
        if (item.tags.isNotEmpty) ...[
          const SizedBox(height: 3),
          TrackerTags(
            key: const ValueKey('tracker-card-tags'),
            tags: item.tags,
            style: body,
            colour: cardQuietColour(theme),
            shownColour: theme.colorScheme.primary,
            shown: shownTags,
            onTag: onTag,
            keyOf: (tag) => ValueKey('tracker-card-tag-$tag'),
          ),
        ],
        ?_cardFields(context, words, workflow, item, body, onAddress),
        const SizedBox(height: 6),
        if (status != null || holder != null) ...[
          Row(
            children: [
              if (status != null)
                Flexible(
                  child: TrackerPill.status(
                    outer,
                    words,
                    status,
                    stage: stage,
                    waits: item.waits,
                    accepted: trackerAcceptedLast(
                      item,
                      workflow,
                      heardLive: heardLive,
                    ),
                    onPlate: true,
                    tint: tint,
                    key: const ValueKey('tracker-card-pill'),
                  ),
                ),
              if (status != null && holder != null) const SizedBox(width: 6),
              if (holder != null) Flexible(child: holder),
            ],
          ),
          const SizedBox(height: 3),
        ],
        // Its counts on a stage with limits (task 72); a stop says them over
        // its buttons.
        if (!item.stoppedAtLimit && !trackerStatusClosed(status))
          if (trackerItemLimitCounts(words, item, workflow)
              case final counts?) ...[
            Text(
              counts,
              key: const ValueKey('tracker-card-stage-limits'),
              style: quiet,
            ),
            const SizedBox(height: 3),
          ],
        // What it waits on, each a link to its task (task 135).
        if (status == TrackerStatus.waiting && item.waits.isNotEmpty) ...[
          trackerWaitsLinks(
            words,
            item.waits,
            style: body,
            quiet: quiet,
            link: body?.copyWith(color: theme.colorScheme.primary),
            onOpen: onOpenTask,
            keyPrefix: 'tracker-card-waits',
          ),
          const SizedBox(height: 3),
        ],
        // Its open offers wait for the owner (task 167).
        if (item.waitingOffers.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TrackerOffersPill(
              key: const ValueKey('tracker-card-offers-pill'),
              count: trackerToDecide(item, workflow, heardLive: heardLive),
              onPressed: onOffers,
            ),
          ),
          const SizedBox(height: 3),
        ],
        ..._stageLines(
          context,
          item,
          workflow,
          onChange,
          returnMenu,
          heardLive: heardLive,
          readOnly: readOnly,
          onAsked: switch (onQuestion) {
            final question? => question,
            null => switch (onOffers) {
              final offers? => (_) => offers(),
              null => null,
            },
          },
          // Its epic may take the owner's words naming none as well.
          around: epics ?? const [],
        ),
        if (epics case final epics?
            when onChange != null && !trackerIsClosedItem(item)) ...[
          _buttons(
            TrackerEpicChoice(
              epic: item.epic,
              epics: epics,
              keyPrefix: 'tracker-card',
              menu: epicMenu,
              onChoose: (epic) =>
                  onChange(TrackerPlace(number: item.number, epic: epic)),
            ),
          ),
          const SizedBox(height: 6),
        ],
        if (releases != null && releases.on && onChange != null) ...[
          _buttons(
            TrackerTaskReleaseButtons(
              task: item,
              releases: releases,
              onChange: onChange,
              onNewRelease: onNewRelease,
              keyPrefix: 'tracker-card',
              releaseMenu: releaseMenu,
              foundInMenu: foundInMenu,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Text(words.trackerCardMode(item.mode.name), style: body),
        const SizedBox(height: 6),
        if (created != null) ...[
          Text(
            words.trackerCardCreated('task', trackerWhen(words, created)),
            style: body,
          ),
          const SizedBox(height: 3),
        ],
        Text(words.trackerCardFeed(item.entries, item.images), style: body),
        if (onStatus != null) ...[
          const SizedBox(height: 6),
          Text(words.trackerCardSetStatus, style: quiet),
          const SizedBox(height: 3),
          _buttons(
            Wrap(
              children: [
                for (final offered in trackerOwnersStatusesFrom(status))
                  Padding(
                    padding: const EdgeInsets.only(right: 4, bottom: 4),
                    child: PlainPress(
                      key: ValueKey('tracker-card-status-${offered.name}'),
                      // The tracker's book writes it down.
                      act: null,
                      onPressed: () => onStatus(offered),
                      child:
                          offered == TrackerStatus.waiting ||
                              status == TrackerStatus.waiting &&
                                  offered == TrackerStatus.open
                          ? TrackerPill(
                              words: trackerOwnersStatusWords(
                                words,
                                status,
                                offered,
                              ).toUpperCase(),
                              colour: trackerStatusColour(
                                outer,
                                offered,
                                tint: tint,
                              ),
                              outlined: true,
                            )
                          : TrackerPill.status(
                              outer,
                              words,
                              offered,
                              tint: tint,
                            ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Every field of [item]'s type, or of an epic, with a value (task 425), a
/// line each, «Name · value», in the order declared; a value that does not
/// do as written, after a warning, and why; a number that opens a page a
/// link to it ([TrackerFieldLine], task 492). None when none has a value.
Widget? _cardFields(
  BuildContext context,
  AppLocalizations words,
  TrackerWorkflowRef? workflow,
  TrackerItem item,
  TextStyle? body,
  ValueChanged<Uri>? onAddress,
) {
  final shown = trackerFieldsWithValues(
    workflow,
    item.type,
    item.fields,
    epic: item.isEpic,
  );
  if (shown.isEmpty) return null;
  final quiet = cardQuietColour(Theme.of(context));
  final today = clock.now();
  return Column(
    key: const ValueKey('tracker-card-fields'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (:field, :reading) in shown)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: TrackerFieldLine(
            textKey: ValueKey('tracker-card-field-${field.key}'),
            onAddress: onAddress,
            closed: item.closed != null,
            style: body,
            spans: (linked) => [
              TextSpan(
                text: '${field.name} · ',
                style: TextStyle(color: quiet),
              ),
              if (reading is TrackerFieldBad) ...[
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: AgentMark(
                      AgentSign.warning,
                      size: (body?.fontSize ?? 12) - 1,
                      color: quiet,
                    ),
                  ),
                ),
                TextSpan(
                  text: '${reading.raw}  ',
                  style: TextStyle(color: quiet),
                ),
                TextSpan(
                  text: words.trackerFieldProblem(reading.problem),
                  style: TextStyle(color: quiet.withValues(alpha: 0.8)),
                ),
              ] else
                ...linked(
                  field,
                  trackerFieldShown(
                    field,
                    reading,
                    locale: words.localeName,
                    today: today,
                  ),
                ),
            ],
          ),
        ),
    ],
  );
}

/// The statuses the breakdown of an epic's card counts, in the order it says
/// them: what is not done yet, the most under way first, the deferred last
/// (task 76): they count in no bar, but keep the epic open. Done ones the
/// line over the bar counts; dropped ones count nowhere.
const _epicBreakdown = [
  TrackerStatus.working,
  TrackerStatus.review,
  TrackerStatus.returned,
  TrackerStatus.open,
  TrackerStatus.waiting,
  TrackerStatus.deferred,
];

/// What the panel's card beside a tracker epic's heading says of it, as
/// column Б of the fourth mock the owner approved shows (2026-11-30): its
/// whole title, its number and folder, its state on its pill and its lead,
/// its mode, «Done 3 of 7» over a bar of the same share ([count], of its
/// tasks live and archived, as the heading's), then how many of its live
/// tasks stand at each status left, in the words of the statuses in small
/// letters, none for a status no task has; when it was created. A [count]
/// of no task says neither the line nor the bar. The buttons are the
/// heading's to hand the panel ([TrackerRows.onHover]).
class TrackerEpicCard extends StatelessWidget {
  const TrackerEpicCard({
    super.key,
    required this.epic,
    required this.tasks,
    required this.count,
    this.onOffers,
    this.onQuestion,
    this.onAddress,
    required this.leadName,
    required this.leadVendor,
    this.leadRow,
    this.leadOpen,
    this.workflow,
    this.onChange,
    this.returnMenu,
    this.readOnly = false,
    this.tint,
    this.ground,
  });

  /// See [TrackerTaskCard.onAddress].
  final ValueChanged<Uri>? onAddress;

  /// See [TrackerTaskCard.tint] and [TrackerTaskCard.ground]: the section
  /// of the heading the card is of.
  final Color? tint;
  final Color? ground;

  final TrackerItem epic;

  /// See [TrackerTaskCard.readOnly].
  final bool readOnly;

  /// See [TrackerTaskCard.workflow].
  final TrackerWorkflowRef? workflow;

  /// See [TrackerTaskCard.onChange].
  final void Function(TrackerChange change)? onChange;

  /// See [TrackerTaskCard.returnMenu].
  final MenuController? returnMenu;

  /// Every live task of the epic, closed ones too.
  final List<TrackerItem> tasks;

  /// Opens the epic at its first open offer: its offers pill pressed
  /// (task 167).
  final VoidCallback? onOffers;

  /// Opens the item at question [number], which its «Answer first» names
  /// (codex review of task 267, finding 5); none, it opens at the first
  /// that waits ([onOffers]).
  final ValueChanged<int>? onQuestion;

  /// The tasks of the epic done of all counted, live and archived
  /// ([TrackerList.epicCount]).
  final ({int done, int total}) count;

  /// The name of the session that leads the epic, as the panel names it;
  /// none, no lead is said.
  final String? leadName;
  final AgentVendor? leadVendor;

  /// The id of the lead's row on the panel, for the colour of its name;
  /// none once the panel has no row for it.
  final String? leadRow;

  /// A press on the lead's name: what a press on its row does; none, the
  /// name is no link.
  final VoidCallback? leadOpen;

  /// The card in its plate's theme ([trackerCardTheme]), as the Agents
  /// block's card draws itself in its section's ([cardTheme]): its paths,
  /// buttons and rule in the plate's quiet colour. Its pills take the theme
  /// [outer] to it and [tint]: under the card's theme `onSurfaceVariant` is
  /// already the plate's, and a grey state's pill would lean twice (task 265).
  @override
  Widget build(BuildContext context) {
    final outer = Theme.of(context);
    return Theme(
      data: trackerCardTheme(outer, tint),
      child: Builder(builder: (context) => _build(context, outer)),
    );
  }

  Widget _build(BuildContext context, ThemeData outer) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final body = theme.textTheme.bodySmall;
    final quiet = body?.copyWith(color: cardQuietColour(theme));
    final state = trackerEpicState(epic);
    final created = epic.created;
    final (:done, :total) = count;
    final lead = switch ((leadVendor, leadName)) {
      (final vendor?, final name?) => TrackerHolderLine(
        vendor: vendor,
        name: name,
        rowId: leadRow,
        onPressed: leadOpen,
        style: body,
        tint: tint,
      ),
      _ => null,
    };
    final breakdown = [
      for (final status in _epicBreakdown)
        if (tasks.where((task) => task.status == status).length case final count
            when count > 0)
          '${words.trackerStatus(status.name).toLowerCase()} $count',
    ].join(' · ');
    final measure = WindowMeasure.of(context);
    return HoverCardSurface(
      ground: ground,
      children: [
        // The epic's peak before the title, where a task's card has the sign
        // of its kind; it takes no press (task 245).
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: measure(trackerTypeColumn),
              height: measure(
                (theme.textTheme.titleSmall?.fontSize ?? 14) *
                    (theme.textTheme.titleSmall?.height ?? 1.43),
              ),
              child: Center(
                child: AgentMark(
                  AgentSign.peak,
                  key: const ValueKey('tracker-card-epic-sign'),
                  size: trackerTypeSignSize,
                  color: tint ?? cardQuietColour(theme),
                ),
              ),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Text(
                wholeCommands(epic.title),
                style: theme.textTheme.titleSmall,
              ),
            ),
          ],
        ),
        Text('#${epic.number} · ${epic.folder}', style: cardPathStyle(theme)),
        const SizedBox(height: 6),
        Row(
          children: [
            Flexible(
              child: TrackerPill.epic(
                outer,
                words,
                epic,
                stage: state == TrackerEpicState.closed
                    ? null
                    : trackerStageName(epic, workflow),
                onPlate: true,
                tint: tint,
                key: const ValueKey('tracker-card-pill'),
              ),
            ),
            if (lead != null) ...[
              const SizedBox(width: 6),
              Flexible(child: lead),
            ],
          ],
        ),
        const SizedBox(height: 3),
        // Its own open offers wait for the owner, as a task's do (task 167).
        if (epic.waitingOffers.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TrackerOffersPill(
              key: const ValueKey('tracker-card-offers-pill'),
              count: trackerToDecide(epic, workflow),
              onPressed: onOffers,
            ),
          ),
          const SizedBox(height: 3),
        ],
        ..._stageLines(
          context,
          epic,
          workflow,
          onChange,
          returnMenu,
          readOnly: readOnly,
          onAsked: switch (onQuestion) {
            final question? => question,
            null => switch (onOffers) {
              final offers? => (_) => offers(),
              null => null,
            },
          },
          // A task of it on review may take the owner's words naming none
          // as well.
          around: tasks,
        ),
        Text(words.trackerCardMode(epic.mode.name), style: body),
        ?_cardFields(context, words, workflow, epic, body, onAddress),
        if (total > 0) ...[
          const SizedBox(height: 6),
          Text(words.trackerCardEpicDone(done, total), style: body),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(1),
            child: LinearProgressIndicator(
              key: const ValueKey('tracker-card-epic-bar'),
              value: done / total,
              minHeight: 3,
              // Task 273: the plate's loud words, as the row's bar.
              color: trackerBarDone(outer, tint),
              // Task 265: the card's rule, which under its plate's theme
              // ([trackerCardTheme]) is the plate's, as the row's bar.
              backgroundColor: panelRule(theme),
            ),
          ),
        ],
        if (breakdown.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            breakdown,
            key: const ValueKey('tracker-card-epic-breakdown'),
            style: quiet,
          ),
        ],
        if (created != null) ...[
          const SizedBox(height: 6),
          Text(
            words.trackerCardCreated('epic', trackerWhen(words, created)),
            style: body,
          ),
        ],
      ],
    );
  }
}

/// What the panel's card beside a tracker release's heading says of it, as
/// an epic's card does ([TrackerEpicCard]): its name ([trackerReleaseName]),
/// its number and folder, its state on its pill with its stage, and its
/// lead; at a gate, that it waits for the owner, with «Accept stage» and
/// «Return ▾». At its gate before publishing it lists its [composition],
/// the very tasks «Accept stage» sends ([TrackerStageActions.composition]);
/// while the window does not know them «Accept stage» is not offered, and
/// while a task of it is not done ([unfinished]) «Move the unfinished to the
/// next» stands in its place ([onMoves]). Then its mode, how many tasks it
/// has ([count]) and when it was made. With releases off it says so and
/// offers nothing: the helper refuses every change of a release then. The
/// buttons are the heading's to hand the panel ([TrackerRows.onHover]).
class TrackerReleaseCard extends StatelessWidget {
  const TrackerReleaseCard({
    super.key,
    required this.release,
    required this.count,
    required this.leadName,
    required this.leadVendor,
    this.leadRow,
    this.leadOpen,
    this.workflow,
    this.composition,
    this.unfinished = const [],
    this.onChange,
    this.onMoves,
    this.returnMenu,
    this.readOnly = false,
    this.tint,
    this.ground,
  });

  /// See [TrackerTaskCard.tint] and [TrackerTaskCard.ground]: the section
  /// of the heading the card is of.
  final Color? tint;
  final Color? ground;

  final TrackerItem release;

  /// See [TrackerTaskCard.readOnly].
  final bool readOnly;

  /// See [TrackerTaskCard.workflow]. Its [TrackerWorkflowRef.releasesOn]
  /// says whether the release can be changed at all.
  final TrackerWorkflowRef? workflow;

  /// The tasks of the release, live and archived, by number
  /// ([trackerReleaseComposition]); none while the archive is not read
  /// whole.
  final List<TrackerReleaseTask>? composition;

  /// Its live tasks not done, by number ([trackerReleaseUnfinished]).
  final List<int> unfinished;

  /// See [TrackerTaskCard.onChange].
  final void Function(TrackerChange change)? onChange;

  /// Makes the moves of the unfinished to the next release, one after
  /// another ([TrackerStageButtons.onMoves]).
  final void Function(List<TrackerChange> changes)? onMoves;

  /// See [TrackerTaskCard.returnMenu].
  final MenuController? returnMenu;

  /// Its tasks, done of all counted ([TrackerList.releaseCount]).
  final ({int done, int total}) count;

  /// See [TrackerEpicCard.leadName].
  final String? leadName;
  final AgentVendor? leadVendor;

  /// See [TrackerEpicCard.leadRow].
  final String? leadRow;

  /// See [TrackerEpicCard.leadOpen].
  final VoidCallback? leadOpen;

  /// The card in its plate's theme ([trackerCardTheme]), as the Agents
  /// block's card draws itself in its section's ([cardTheme]): its paths,
  /// buttons and rule in the plate's quiet colour. Its pills take the theme
  /// [outer] to it and [tint]: under the card's theme `onSurfaceVariant` is
  /// already the plate's, and a grey state's pill would lean twice (task 265).
  @override
  Widget build(BuildContext context) {
    final outer = Theme.of(context);
    return Theme(
      data: trackerCardTheme(outer, tint),
      child: Builder(builder: (context) => _build(context, outer)),
    );
  }

  Widget _build(BuildContext context, ThemeData outer) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final body = theme.textTheme.bodySmall;
    final quiet = body?.copyWith(color: cardQuietColour(theme));
    final created = release.created;
    final on = workflow?.releasesOn ?? false;
    final lead = switch ((leadVendor, leadName)) {
      (final vendor?, final name?) => TrackerHolderLine(
        vendor: vendor,
        name: name,
        rowId: leadRow,
        onPressed: leadOpen,
        style: body,
        tint: tint,
      ),
      _ => null,
    };
    return HoverCardSurface(
      ground: ground,
      children: [
        Text(
          // A command in it whole where it wraps (the owner's task 257).
          wholeCommands(trackerReleaseName(words, release)),
          style: theme.textTheme.titleSmall,
        ),
        Text(
          '#${release.number} · ${release.folder}',
          style: cardPathStyle(theme),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Flexible(
              child: TrackerPill.epic(
                outer,
                words,
                release,
                stage: release.closed != null
                    ? null
                    : trackerStageName(release, workflow),
                onPlate: true,
                tint: tint,
                key: const ValueKey('tracker-card-pill'),
              ),
            ),
            if (lead != null) ...[
              const SizedBox(width: 6),
              Flexible(child: lead),
            ],
          ],
        ),
        const SizedBox(height: 3),
        if (!on) ...[
          Text(
            words.trackerReleasesOff,
            key: const ValueKey('tracker-card-releases-off'),
            style: quiet,
          ),
          const SizedBox(height: 6),
        ] else
          ..._stageLines(
            context,
            release,
            workflow,
            onChange,
            returnMenu,
            composition: composition,
            unfinished: unfinished,
            onMoves: onMoves,
            readOnly: readOnly,
          ),
        Text(words.trackerCardMode(release.mode.name), style: body),
        const SizedBox(height: 6),
        Text(
          words.trackerReleaseCount(count.total),
          key: const ValueKey('tracker-card-release-count'),
          style: body,
        ),
        if (created != null) ...[
          const SizedBox(height: 6),
          Text(
            words.trackerCardCreated('release', trackerWhen(words, created)),
            style: body,
          ),
        ],
      ],
    );
  }
}

/// The lines of a card under its pill that say [item]'s stage to the owner:
/// that it waits for them, or that its stage is no longer in the workflow,
/// then the buttons of the owner's word on it ([trackerStageActions]), the
/// stage and the wait of [item], the row the card is drawn from, in each
/// press. None while there is nothing to say. A release at its gate before
/// publishing lists its [composition] over the buttons, the tasks «Accept
/// stage» sends, and offers to move the [unfinished] ones ([onMoves]).
/// With no [onChange] nothing is said, the item being one the owner cannot
/// change; [readOnly], all is said, with no button. [around], the items the
/// owner's words naming none might go to besides [item], as
/// [trackerStageActions] takes them.
List<Widget> _stageLines(
  BuildContext context,
  TrackerItem item,
  TrackerWorkflowRef? workflow,
  void Function(TrackerChange change)? onChange,
  MenuController? returnMenu, {
  bool heardLive = true,
  List<TrackerReleaseTask>? composition,
  List<int> unfinished = const [],
  void Function(List<TrackerChange> changes)? onMoves,
  ValueChanged<int>? onAsked,
  bool readOnly = false,
  Iterable<TrackerItem> around = const [],
}) {
  final theme = Theme.of(context);
  final words = AppLocalizations.of(context)!;
  final actions = (onChange == null && !readOnly) || trackerIsClosedItem(item)
      ? TrackerStageActions.none
      : trackerStageActions(
          item,
          workflow,
          heardLive: heardLive,
          composition: composition == null
              ? null
              : [for (final task in composition) task.number],
          unfinished: unfinished,
          around: around,
        );
  final gone = trackerStageGone(item, workflow) && !trackerIsClosedItem(item);
  final waits = actions.accept || actions.acceptStage || actions.heldBack;
  final listed = actions.publishes ? composition : null;
  final said = switch ((gone, waits, actions.stage)) {
    (true, _, _) => words.trackerStageGone(trackerStageOf(item)!),
    // The buttons say what they wait for (task 267).
    _ when actions.held => null,
    (false, true, final key?) => words.trackerStageWaits(actions.nameOf(key)),
    _ when actions.acceptedLast => words.trackerStageAcceptedLast,
    _ => null,
  };
  final buttons = !actions.isEmpty && onChange != null && !readOnly;
  if (said == null && !buttons && (listed == null || listed.isEmpty)) {
    return const [];
  }
  return [
    if (said != null)
      Text(
        said,
        key: const ValueKey('tracker-card-stage-said'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: gone ? cardQuietColour(theme) : null,
        ),
      ),
    if (listed != null && listed.isNotEmpty) ...[
      const SizedBox(height: 3),
      for (final task in listed)
        Text(
          '#${task.number} ${task.title}',
          key: ValueKey('tracker-card-release-task-${task.number}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall,
        ),
    ],
    if (buttons) ...[
      const SizedBox(height: 4),
      _buttons(
        TrackerStageButtons(
          actions: actions,
          onChange: onChange,
          keyPrefix: 'tracker-card',
          menu: returnMenu,
          onMoves: onMoves,
          onAsked: switch ((onAsked, actions.asked.firstOrNull)) {
            (final asked?, final question?) => () => asked(question),
            _ => null,
          },
        ),
      ),
      if (actions.openCommentsSaid(words) case final open?) ...[
        const SizedBox(height: 3),
        Text(
          open,
          key: const ValueKey('tracker-card-open-comments'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: cardQuietColour(theme),
          ),
        ),
      ],
    ],
    const SizedBox(height: 6),
  ];
}

/// [buttons] of a card out of the words it lets the mouse select: the panel
/// draws a card in a [SelectionArea] (`compact_panel.dart`), and a button's
/// words there were selected and copied with the card's; a status pill's
/// wore the text cursor over its hand too. The owner's word on task 52
/// (2026-12-01): «текст на кнопках смены статуса сейчас можно выделить. надо
/// убрать, чтобы кнопки стали кнопками». The «Return ▾» menu goes along: its
/// items are built under its button.
Widget _buttons(Widget buttons) => SelectionContainer.disabled(child: buttons);
