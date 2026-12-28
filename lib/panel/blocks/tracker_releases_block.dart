import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/row_parts.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_offers.dart' show trackerRefusalSaid;
import '../../tracker/tracker_release_parts.dart' show trackerAskReleaseName;
import '../../tracker/tracker_rows.dart';
import '../../window/shown_project.dart';
import '../../window/window_controller.dart';
import '../compact_block.dart';
import 'agent_marks.dart';

/// The releases of the project whose console the centre shows, beside the
/// tracker block (task 82, «Блок „Выпуски“» of
/// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`): the
/// open ones as the tracker block drew them, with their count, stage, pill
/// and card. The tick in the heading adds the closed ones of the archive's
/// index under them, newest first, a choice for the project
/// ([WindowLayout.trackerAllReleases]); a press on one opens its tab. The
/// plus asks a name and makes an empty release; a workflow without
/// releases has no plus and says so.
class TrackerReleasesBlock extends StatefulWidget {
  const TrackerReleasesBlock({
    super.key,
    required this.shown,
    required this.window,
    this.links,
    this.tracker,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  /// Says whose console the centre shows.
  final ShownProject shown;
  final WindowController window;

  /// Opens a row's tab beside the console.
  final ConsoleLinks? links;

  /// The trackers; none without a helper.
  final TrackerBook? tracker;

  /// As the tracker block's: see [TrackerRows.onHover].
  final void Function(
    String? id,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;
  final String? cardFor;
  final VoidCallback? onCardChanged;
  final VoidCallback? onCloseCard;

  @override
  State<TrackerReleasesBlock> createState() => _TrackerReleasesBlockState();
}

class _TrackerReleasesBlockState extends State<TrackerReleasesBlock> {
  /// The projects showing all their releases: the block is built again when
  /// they change, not on every fold and drag of the window.
  late ValueListenable<Set<String>> _all = _watchAll();

  /// What the helper said to the last new release it refused.
  String? _refused;

  ValueListenable<Set<String>> _watchAll() =>
      widget.window.watch((layout) => layout.trackerAllReleases);

  @override
  void didUpdateWidget(TrackerReleasesBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.window, widget.window)) _all = _watchAll();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.shown, _all, ?widget.tracker]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.shown.project;
      final tracker = widget.tracker;
      // As the tracker block says it: no console, no helper, no tracker.
      final note = project == null
          ? words.blockNoConsole
          : tracker == null || !tracker.connected
          ? words.trackerNeedsHelper
          : !tracker.hasFolder(project)
          ? words.trackerWorkingNoTracker
          : null;
      if (note != null || project == null || tracker == null) {
        return CompactBlock.body(
          title: words.blockTrackerReleases,
          body: BlockNote(note!),
        );
      }
      return _block(context, words, project, tracker);
    },
  );

  /// Asks the name of a new release and makes it, moving no task; a refusal
  /// stays over the rows till the next release made.
  Future<void> _newRelease(TrackerBook tracker, String project) async {
    widget.onCloseCard?.call();
    final title = await trackerAskReleaseName(context);
    if (title == null || !mounted) return;
    final words = AppLocalizations.of(context);
    try {
      await tracker.add(project, TrackerNewRelease(title: title), words: words);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _refused = trackerRefusalSaid(words, error));
      }
      return;
    }
    if (mounted && _refused != null) setState(() => _refused = null);
  }

  Widget _block(
    BuildContext context,
    AppLocalizations words,
    String project,
    TrackerBook tracker,
  ) {
    final list = tracker.list(project);
    final main = list?.project ?? project;
    final all = _all.value.contains(main);
    final on = list?.workflow?.releasesOn ?? false;
    final open = list?.releases() ?? const <TrackerItem>[];
    final closed = all
        ? (tracker.archive(main)?.rows ?? const <TrackerArchiveRow>[])
              .where((row) => row.isRelease)
              .length
        : 0;
    final theme = Theme.of(context);
    final refused = _refused;
    return CompactBlock.body(
      title: list == null
          ? words.blockTrackerReleases
          : words.trackerReleasesBlock(open.length),
      titleAction: list == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                BlockAction.sign(
                  key: const Key('tracker-releases-all'),
                  sign: AgentMark(
                    AgentSign.tickRing,
                    size: 12,
                    color: all ? theme.colorScheme.primary : null,
                  ),
                  tooltip: all
                      ? words.trackerReleasesShowOpen
                      : words.trackerReleasesShowAll,
                  toggle: (name: words.trackerReleasesShowAll, on: all),
                  act: Act(
                    OwnerAction.trackerView,
                    what: ActOf.allReleases,
                    on: !all,
                  ),
                  onPressed: () =>
                      widget.window.setTrackerAllReleases(main, !all),
                ),
                if (on)
                  BlockAction.sign(
                    key: const Key('tracker-releases-add'),
                    sign: const AgentMark(AgentSign.plus, size: 12),
                    tooltip: words.trackerReleaseNewTitle,
                    act: const Act(OwnerAction.itemNew, what: ActOf.release),
                    onPressed: () => _newRelease(tracker, main),
                  ),
              ],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (refused != null) BlockNote(refused),
          if (list != null && !on) BlockNote(words.trackerReleasesOffNote),
          // The rows stand before the list comes: they are what asks the
          // book for it ([TrackerBook.watch]).
          if (list != null && open.isEmpty && closed == 0) ...[
            // Off, the line above says why there is none.
            if (on) BlockNote(words.trackerReleasesNone),
          ] else
            TrackerRows(
              project: project,
              book: tracker,
              window: widget.window,
              view: TrackerRowsView.releases,
              closedReleases: all,
              // At its place in the centre (task 125), the leading
              // session's Conversation first (task 238).
              onOpen: (number) => widget.links?.pressNumber(main, number),
              onHover: widget.onHover,
              cardFor: widget.cardFor,
              onCardChanged: widget.onCardChanged,
              onOpenItem: widget.links?.trackerNumber,
              onAddress: switch (widget.links) {
                final links? => (address) => unawaited(links.open('$address')),
                null => null,
              },
              onCloseCard: widget.onCloseCard,
            ),
        ],
      ),
    );
  }
}
