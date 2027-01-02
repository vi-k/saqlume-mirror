import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/localized_app.dart';
import '../console/bottom_memory.dart';
import '../console/console_conductor.dart';
import '../console/console_link.dart';
import '../console/session_heading.dart';
import '../core/model/settings.dart';
import '../dashboard/dashboard_theme.dart';
import '../launch/launch_controller.dart';
import '../launch/limits_poller.dart';
import '../panel/blocks/agent_marks.dart';
import '../project/git_presence.dart';
import '../project/git_watch.dart';
import '../project/review_states.dart';
import '../project/saqlume_folder.dart';
import '../project/watched_file.dart';
import '../tracker/review_mark.dart' show ReviewsHost;
import '../tracker/tracker_saving.dart';
import 'agent_versions.dart';
import 'saqlume_window.dart';
import 'shown_project.dart';
import 'window_controller.dart';

/// The application: one window in the language and the theme the owner
/// chose. The centre has the dashboard's theme, the sides the panel's.
class SaqlumeApp extends StatelessWidget {
  const SaqlumeApp({
    super.key,
    required this.controller,
    required this.window,
    required this.consoles,
    required this.links,
    required this.bottoms,
    required this.shownProject,
    required this.watchedFiles,
    required this.untrack,
    this.watchGit,
    this.watchRepository,
    required this.launches,
    required this.chooseFolder,
    this.initialTheme,
    this.builtAt,
    this.showBuildMoments = true,
    this.signsFollowView = false,
    this.signsMayMove = true,
    this.agentVersions,
    this.trackerSaving,
    this.limits,
    this.reviews,
  });

  final AppController controller;
  final WindowController window;

  /// The window's consoles, and what opens the links in them.
  final ConsoleConductor consoles;
  final ConsoleLinks links;

  /// How each agent's bottom terminal was left.
  final BottomMemory bottoms;

  /// The task files of the projects, one live document each.
  final ShownProject shownProject;
  final WatchedFiles watchedFiles;
  final SaqlumeFolderUntracker untrack;

  /// Makes the window's own watch of the console's checkout; none, a real
  /// one.
  final GitWatch Function()? watchGit;

  /// See [SaqlumeWindow.watchRepository].
  final GitPresence Function()? watchRepository;

  /// What new sessions are launched with and remembered by, and how they
  /// ask for a folder.
  final LaunchController launches;
  final FolderChooser chooseFolder;

  /// The saving of the centre's project's tracker to its repository, on the
  /// status bar (task 88); none in the tests and without git.
  final TrackerSaving? trackerSaving;

  /// See [SaqlumeWindow.limits].
  final LimitsPoller? limits;

  /// The states of the merge and pull requests the tracker links to; none in
  /// the tests, whose links have no sign.
  final ReviewStates? reviews;

  /// What to paint in until the helper has said which theme the owner chose.
  final AppTheme? initialTheme;
  final DateTime? builtAt;
  final bool showBuildMoments;

  /// Whether the signs follow the owner's «View» menu: drawn as «View →
  /// Signs» says, and moving while «View → Animation» is on, both kept in the
  /// layout. The app's own window says yes; a test leaves it off, so that its
  /// signs are robots and still, and its panel settles.
  final bool signsFollowView;

  /// Whether the signs may move at all, whatever «View → Animation» says.
  ///
  /// Every step of a moving sign is a frame, and on macOS a frame clears and
  /// draws the whole window: the embedder renders through its compositor,
  /// which paints the full scene into a fresh surface
  /// (`EmbedderExternalView::Render`), and only its GL surfaces can repaint a
  /// part. Measured idle on 2026-11-21: the window at 10% of a core with the
  /// signs moving, 4% with them still. The owner's word that day: «просто
  /// отключи анимацию и убери из меню. код на будущее оставь, когда появится
  /// частичная прорисовка». The app's own window says no; the motion and its
  /// menu item stay for the day Flutter repaints a part on Metal.
  final bool signsMayMove;

  /// The unused old versions of Claude Code and Codex, for the Health tab's
  /// line; none, no line.
  final AgentVersions? agentVersions;

  @override
  Widget build(BuildContext context) => LocalizedApp(
    controller: controller,
    initialTheme: initialTheme,
    theme: dashboardLightTheme,
    darkTheme: dashboardDarkTheme,
    values: window.values,
    home: _moving(
      _reviewed(
        SaqlumeWindow(
          controller: controller,
          window: window,
          consoles: consoles,
          links: links,
          bottoms: bottoms,
          shownProject: shownProject,
          watchedFiles: watchedFiles,
          untrack: untrack,
          watchGit: watchGit,
          watchRepository: watchRepository,
          launches: launches,
          chooseFolder: chooseFolder,
          trackerSaving: trackerSaving,
          limits: limits,
          reviews: reviews,
          builtAt: builtAt,
          showBuildMoments: showBuildMoments,
          agentVersions: agentVersions,
        ),
      ),
    ),
  );

  /// [child] under the states of the requests its links name, while the owner
  /// has them shown (`reviews.show`).
  Widget _reviewed(Widget child) => switch (reviews) {
    final states? => ListenableBuilder(
      listenable: window,
      builder: (context, child) => ReviewsHost(
        states: states,
        shown: window.layout.reviewsShown,
        child: child!,
      ),
      child: child,
    ),
    null => child,
  };

  /// The window's own widget stays where it is when the owner switches: only
  /// the [SignStyleScope] and [SignMotion] above it are rebuilt, or the
  /// consoles in it would be built anew.
  Widget _moving(Widget child) => signsFollowView
      ? ListenableBuilder(
          listenable: window,
          builder: (context, child) => SignStyleScope(
            style: window.layout.signStyle,
            child: SignMotion(
              moves: signsMayMove && window.layout.signsMove,
              child: SessionHeadingScope(
                heading: window.layout.sessionHeading,
                child: child!,
              ),
            ),
          ),
          child: child,
        )
      : child;
}
