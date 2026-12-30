import 'package:material_ui/material_ui.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;

import '../app/action_log.dart';
import '../console/console_link.dart';
import '../console/project_history.dart';
import '../l10n/app_localizations.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_model.dart';
import 'shown_project.dart';
import 'tab_offer.dart';

/// The Routines tab of a project with no routine and no tracker, in place of
/// its blocks: that there is none, what one is, and the button that opens the
/// tab of a new one. A routine needs no tracker, by the owner's word of
/// 2026-12-30, «трекер отдельной кнопкой, сценарии разреши без трекера» (task
/// 616). Where none may be made it says why, and with no session's console in
/// the centre it says that alone.
class RoutinesTabOffer extends StatelessWidget {
  const RoutinesTabOffer({
    super.key,
    required this.shown,
    required this.tracker,
    required this.links,
  });

  final ShownProject shown;
  final TrackerBook tracker;

  /// What opens the tab of a new routine.
  final ConsoleLinks links;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: shown,
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = shown.project;
      if (project == null) return TabOfferSaid(title: words.blockNoConsole);
      final main = projectOf(project);
      if (!tracker.canKeep(project)) {
        return TabOfferSaid(
          title: words.trackerRoutineNone,
          children: [
            TabOfferLine(
              main == '/' ? words.routinesNotAtRoot : words.routinesNotAtHome,
            ),
          ],
        );
      }
      return ListenableSelector(
        listenable: tracker,
        selector: (tracker) => tracker.connected,
        builder: (context, _, connected, _) {
          final tab = links.tab;
          return TabOfferSaid(
            title: words.trackerRoutineNone,
            children: [
              TabOfferLine(words.routinesTabSays),
              const SizedBox(height: 14),
              FilledButton.tonal(
                key: const Key('routines-tab-new'),
                style: tabOfferButton(context),
                onPressed: acted(
                  const Act(OwnerAction.itemNew, what: ActOf.routine),
                  connected && tab != null
                      ? () => tab(
                          trackerNewTabPath(
                            main,
                            tracker.newDraftId(),
                            routine: RoutineKind.manual,
                          ),
                        )
                      : null,
                ),
                child: Text(words.trackerAddRoutine),
              ),
              if (!connected) TabOfferLine(words.routinesNeedHelper),
            ],
          );
        },
      );
    },
  );
}
